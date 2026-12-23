import Foundation
import MatKit
import Observation

/// Sends the outbox (`Outbox`) into the inboxes of the MatPapers through a background `URLSession`: an upload goes on after the app was left, and
/// one queued without network waits in the session until there is one. MatPaper's answer marks the item done (with the document) or refused
/// (with the message). A lost connection puts it back into the queue: sent again on the next start, the return to the app or after a minute while the app is open.
/// So do 408/429/5xx and an answer that is none of MatPaper's, but with a pause that grows (`Outbox.pause`); after ten errors of the server the item is refused.
///
/// Each time an item is sent is an attempt with a number (`UploadAttempt`): one at a time (`UploadClaims`), booked in the list before it starts, and only the
/// last one says what becomes of the item.
final class UploadService: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    static let shared = UploadService()
    static let sessionIdentifier = "info.schmoldt.matpaper.upload"
    /// An item the share extension is sending right now is left to it for this long.
    static let shareGrace: TimeInterval = 10 * 60

    /// The system's handler of the events of the session (the app was woken in the background); called when they are handled.
    var backgroundCompletion: (() -> Void)?
    /// An item MatPaper took (on the main actor): the inbox of its MatPaper loads again.
    @MainActor var onFinished: ((OutboxItem) -> Void)?

    private let lock = NSLock()
    private var received: [Int: Data] = [:]
    private let claims = UploadClaims()
    /// The configuration of the session: in the tests one that ends in the test.
    private let configuration: URLSessionConfiguration

    /// What a scan's sidecar names as its writer.
    static var generator: String { "MatPaper iOS \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0")" }
    private var retry: Task<Void, Never>?

    lazy var session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)

    init(configuration: URLSessionConfiguration? = nil) {
        self.configuration = configuration ?? {
            let configuration = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
            configuration.sharedContainerIdentifier = AppGroup.identifier
            configuration.sessionSendsLaunchEvents = true
            configuration.isDiscretionary = false
            configuration.httpAdditionalHeaders = ["User-Agent": PaperAPI.userAgent]
            return configuration
        }()
    }

    /// Files the queue lost sight of come back into it (once, when the app starts).
    func recover() {
        Task.detached(priority: .utility) {
            if let found = try? Outbox.recover(), found > 0 { self.notify() }
        }
    }

    /// Puts a file into the queue; `resume` sends it – once all files chosen are in. Throws when it could not be kept there: the file is where it was then.
    @discardableResult
    func add(file: URL, fileName: String, connectionID: String, title: String?, recipient: Named? = nil, move: Bool) throws -> OutboxItem {
        let item = try Outbox.add(file: file, fileName: fileName, connectionID: connectionID, title: title, recipient: recipient, move: move)
        notify()
        return item
    }

    /// Hands every waiting item to the session (and those of an earlier start the session no longer has). One MatPaper could not take waits until its pause is over,
    /// unless somebody asks for it.
    func resume(asked: Bool = false) {
        session.getAllTasks { [weak self] tasks in
            // a queue that cannot be read now (the iPhone was not unlocked since its start) is no empty one: the return to the app comes back to it
            guard let self, let items = try? Outbox.load() else { return }
            let running = Self.running(tasks)
            let now = Date()
            var pauses: [TimeInterval] = []
            for item in items where [.waiting, .uploading].contains(item.state) && !self.claims.holds(item.id) {
                // asking again without a new sign-in gets the same answer
                if item.needsSignIn, !asked { continue }
                if item.byShare, let handed = item.handedAt, now.timeIntervalSince(handed) < Self.shareGrace {
                    // iOS may have ended the share extension: what it left behind goes once its time is over
                    pauses.append(Self.interval)
                } else if !asked, let pause = item.pause(at: now) {
                    pauses.append(pause)
                } else if item.state == .waiting || !running.contains(item.id) {
                    self.start(item)
                }
            }
            if let next = pauses.min() { self.scheduleRetry(in: next) }
            self.notify()
        }
    }

    /// The items of the uploads the session holds.
    private static func running(_ tasks: [URLSessionTask]) -> Set<String> {
        Set(tasks.filter { $0.state != .canceling }.compactMap { UploadAttempt($0.taskDescription)?.id })
    }

    /// Sends a refused item again.
    func retryItem(_ id: String) {
        Outbox.set(id) {
            $0.startOver()
            $0.byShare = false
        }
        resume()
    }

    /// Sends an item through another connection: its own was removed, or the person wants it elsewhere.
    func send(_ id: String, to connection: Connection) {
        Outbox.set(id) {
            $0.connectionID = connection.id
            // the recipients of one place are none of another's
            if $0.target != OutboxTarget(connection) { $0.recipient = nil }
            $0.target = OutboxTarget(connection)
            // what is still on its way to the first place says nothing about it any more
            $0.attempts += 1
        }
        session.getAllTasks { tasks in
            self.drop([id], of: tasks)
            self.retryItem(id)
        }
    }

    /// Ends the uploads of these items: they would arrive all the same.
    private func drop(_ ids: Set<String>, of tasks: [URLSessionTask]) {
        for task in tasks {
            guard let attempt = UploadAttempt(task.taskDescription), ids.contains(attempt.id) else { continue }
            task.cancel()
            claims.free(attempt)
        }
    }

    /// The file of an item under its real name, for another app (the queue calls it by its id).
    func copy(of item: OutboxItem) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appendingPathComponent(item.fileName)
        try FileManager.default.copyItem(at: Outbox.file(of: item), to: copy)
        return copy
    }

    /// A connection is there (again) or signed in anew: what waited for its place and what was refused while it was signed out goes now – and what the session
    /// holds goes with the new key.
    func connected(_ connection: Connection) {
        takeBack(from: connection.id) {
            _ = try? Outbox.update { $0 = Outbox.adopted($0, by: connection, among: Connections.all()) }
        }
    }

    /// A connection was removed: nothing goes through it any more, not even what the session holds while it waits for the network – and what arrived through it leaves
    /// the queue.
    func disconnected(_ connectionID: String) {
        takeBack(from: connectionID) { Outbox.forgetArrived { $0 == connectionID } }
    }

    private func takeBack(from connectionID: String, then change: @escaping () -> Void) {
        session.getAllTasks { tasks in
            var back: Set<String> = []
            _ = try? Outbox.update { list in
                let changed = Outbox.takenBack(list, from: connectionID, running: Self.running(tasks))
                back = Set(zip(list, changed).filter { $0.state != $1.state }.map { $0.0.id })
                list = changed
            }
            self.drop(back, of: tasks)
            change()
            self.notify()
            self.resume()
        }
    }

    func cancel(_ id: String) {
        // one that nobody could take out of the list goes on
        guard Outbox.remove(id) else { return }
        notify()
        session.getAllTasks { self.drop([id], of: $0) }
    }

    private func start(_ item: OutboxItem) {
        let connections = Connections.all()
        // none at all may only mean that they cannot be read yet: the item waits then
        guard !connections.isEmpty else { return }
        // its own may be gone: another one leads to the same place
        let connection = Outbox.connection(of: item, in: connections)
        // the same goes for its key
        if let connection, Connections.isLocked(connection) {
            scheduleRetry()
            return
        }
        let attempt = UploadAttempt(after: item)
        guard claims.take(attempt) else { return }
        guard let item = Outbox.begin(attempt, through: connection?.id) else {
            claims.free(attempt)
            return
        }
        // how far an earlier attempt got says nothing about this one
        Task { @MainActor in UploadQueue.shared.progress[item.id] = nil }

        guard let connection else {
            refuse(attempt, item.target?.isLibrary == true ? String(localized: "This library is no longer connected.")
                                                           : String(localized: "This server is no longer connected."))
            return
        }
        if connection.isNAS {
            putIntoLibrary(item, attempt, connection)
        } else {
            upload(item, attempt, connection)
        }
    }

    private func upload(_ item: OutboxItem, _ attempt: UploadAttempt, _ connection: Connection) {
        guard let account = Connections.account(connection) else {
            refuse(attempt, ErrorText.of(MatProblem.signedOut), needsSignIn: true)
            return
        }
        do {
            let body = try Outbox.writeBody(of: item, sendTitle: ConnectionFeatures.takesTitle(connection.id))
            let task = session.uploadTask(with: account.api.uploadRequest(contentType: body.contentType), fromFile: body.url)
            task.taskDescription = attempt.description
            task.resume()
        } catch {
            refuse(attempt, OutboxError.from(error).localizedDescription)
        }
    }

    /// An attempt is over: what became of it goes into the list. Answers the item, nil when it counts for nothing – the item was sent elsewhere or deleted
    /// meanwhile.
    @discardableResult
    private func end(_ attempt: UploadAttempt, _ change: (inout OutboxItem) -> Void) -> OutboxItem? {
        let item = Outbox.finish(attempt, change)
        claims.free(attempt)
        // the item may have waited for the end of this one
        if item == nil { scheduleRetry() }
        notify()
        return item
    }

    /// The item stays with its file until the person sends it again; with `needsSignIn` it waits for the next sign-in.
    private func refuse(_ attempt: UploadAttempt, _ message: String?, needsSignIn: Bool = false) {
        end(attempt) {
            $0.state = needsSignIn ? .waiting : .failed
            $0.message = message
            $0.needsSignIn = needsSignIn
        }
    }

    /// Nobody answered: back into the queue, and once more in a while.
    private func postpone(_ attempt: UploadAttempt, _ message: String?) {
        end(attempt) {
            $0.state = .waiting
            $0.message = message
        }
        scheduleRetry()
    }

    /// Into the folder `Eingang/` of a library (over SMB, while the app is open – no background session for that): the file under a free name and its sidecar
    /// (title, not reviewed); MatPaper Desktop takes it over from there. The id of the item goes along, so an attempt that broke off is completed, never made a second
    /// document.
    private func putIntoLibrary(_ item: OutboxItem, _ attempt: UploadAttempt, _ connection: Connection) {
        guard let account = Connections.nas(connection) else {
            refuse(attempt, String(localized: "This library is no longer connected."))
            return
        }
        notify()
        Task {
            await BackgroundTime.with("A scan for the NAS") { await self.putIntoLibrary(item, attempt, account) }
        }
    }

    private func putIntoLibrary(_ item: OutboxItem, _ attempt: UploadAttempt, _ account: NASAccount) async {
        do {
            let file = Outbox.file(of: item)
            _ = try await NASShare.with(account) { share in
                try await share.putIntoInbox(file, name: item.fileName, title: item.title, recipient: item.recipient?.name, token: item.id, again: item.attempts > 1,
                                             generator: Self.generator) { fraction in
                    Task { @MainActor in UploadQueue.shared.progress[item.id] = fraction }
                }
            }
            if let arrived = end(attempt, { Outbox.Outcome(state: .done, result: "created").write(into: &$0) }) {
                Task { @MainActor in self.onFinished?(arrived) }
            }
        } catch {
            let failure = NASError.from(error)
            if failure.isTransient {
                postpone(attempt, failure.localizedDescription)
            } else {
                refuse(attempt, failure.localizedDescription, needsSignIn: failure.kind == .signIn)
            }
        }
    }

    // MARK: - the session

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        received[dataTask.taskIdentifier, default: Data()].append(data)
        lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard let id = UploadAttempt(task.taskDescription)?.id, totalBytesExpectedToSend > 0 else { return }
        let fraction = Double(totalBytesSent) / Double(totalBytesExpectedToSend)
        Task { @MainActor in
            UploadQueue.shared.progress[id] = fraction
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let data = received.removeValue(forKey: task.taskIdentifier) ?? Data()
        lock.unlock()
        guard let attempt = UploadAttempt(task.taskDescription) else { return }

        if let error {
            if error.isMatCancelled {
                // by this app: the item waits already, or it is gone. By iOS (the app was swiped away): it waits again
                end(attempt) { if $0.state == .uploading { $0.state = .waiting } }
                scheduleRetry()
            } else {
                // the connection was lost on the way
                postpone(attempt, ErrorText.of(error))
            }
            return
        }
        let outcome = Outbox.answer(task.response, data: data)
        // also when only a part of an archive arrived: that part is in the inbox
        let item = end(attempt) { outcome.write(into: &$0) }
        if let item, outcome.documentID != nil {
            Task { @MainActor in self.onFinished?(item) }
        }
        if outcome.refusesRecipient, item?.state == .waiting { scheduleRetry(in: 1) }
        if outcome.state == .waiting, !outcome.needsSignIn { scheduleRetry() }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async {
            self.backgroundCompletion?()
            self.backgroundCompletion = nil
        }
    }

    /// How long until the next look at the queue, in seconds.
    private static let interval: TimeInterval = 60

    /// The queue once more, while the app is open: in a minute, or earlier when a pause ends before that.
    private func scheduleRetry(in seconds: TimeInterval = UploadService.interval) {
        DispatchQueue.main.async {
            self.retry?.cancel()
            self.retry = Task {
                try? await Task.sleep(for: .seconds(min(max(seconds, 1), Self.interval)))
                if !Task.isCancelled { self.resume() }
            }
        }
    }

    private func notify() {
        Task { @MainActor in UploadQueue.shared.reload() }
    }
}

/// The queue as the views show it: the items (newest first) and how far each upload got.
@MainActor
@Observable
final class UploadQueue {
    static let shared = UploadQueue()

    private(set) var items: [OutboxItem] = []
    var progress: [String: Double] = [:]

    private init() {
        reload()
    }

    func reload() {
        // a queue that cannot be read now is no empty one: what was shown stays
        guard let list = try? Outbox.load() else { return }
        items = list.sorted { $0.created > $1.created }
        let ids = Set(items.filter { $0.state == .uploading }.map(\.id))
        progress = progress.filter { ids.contains($0.key) }
    }

    var open: [OutboxItem] { items.filter { $0.state != .done } }
    var done: [OutboxItem] { items.filter { $0.state == .done } }

    /// What still waits to go through a connection.
    func open(for connectionID: String) -> [OutboxItem] { open.filter { $0.connectionID == connectionID } }
    func openCount(for connectionID: String) -> Int { open(for: connectionID).count }

    func clearDone() {
        _ = try? Outbox.update { $0.removeAll { $0.state == .done } }
        reload()
    }
}
