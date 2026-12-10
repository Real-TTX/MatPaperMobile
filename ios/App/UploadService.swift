import Foundation
import MatKit
import Observation

/// Sends the outbox (`Outbox`) into the inboxes of the MatPapers through a background `URLSession`: an upload goes on after the app was left, and
/// one queued without network waits in the session until there is one. MatPaper's answer marks the item done (with the document) or refused
/// (with the message); 408/429/5xx and a lost connection put it back into the queue (sent again on the next start, return to the app or after a
/// minute while the app is open).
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
    /// Items going into a library on a NAS right now (over SMB, while the app is open – no background session for SMB).
    private var nasRunning: Set<String> = []

    /// What a scan's sidecar names as its writer.
    static var generator: String { "MatPaper iOS \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0")" }
    private var retry: Task<Void, Never>?

    lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        configuration.sharedContainerIdentifier = AppGroup.identifier
        configuration.sessionSendsLaunchEvents = true
        configuration.isDiscretionary = false
        configuration.httpAdditionalHeaders = ["User-Agent": PaperAPI.userAgent]
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()

    /// Puts a file into the queue and starts sending.
    @discardableResult
    func enqueue(file: URL, fileName: String, connectionID: String, title: String?, move: Bool) throws -> OutboxItem {
        let item = try Outbox.add(file: file, fileName: fileName, connectionID: connectionID, title: title, move: move)
        notify()
        resume()
        return item
    }

    /// Hands every waiting item to the session (and those of an earlier start the session no longer has).
    func resume() {
        session.getAllTasks { [weak self] tasks in
            guard let self else { return }
            let running = Set(tasks.compactMap(\.taskDescription))
            let now = Date()
            self.lock.lock()
            let nas = self.nasRunning
            self.lock.unlock()
            for item in Outbox.items() where !nas.contains(item.id) {
                switch item.state {
                case .waiting:
                    if item.byShare, let handed = item.handedAt, now.timeIntervalSince(handed) < Self.shareGrace { continue }
                    self.start(item)
                case .uploading where !running.contains(item.id):
                    if item.byShare, let handed = item.handedAt, now.timeIntervalSince(handed) < Self.shareGrace { continue }
                    self.start(item)
                default:
                    break
                }
            }
            self.notify()
        }
    }

    /// Sends a refused item again.
    func retryItem(_ id: String) {
        Outbox.set(id) {
            $0.state = .waiting
            $0.message = nil
            $0.byShare = false
        }
        resume()
    }

    func cancel(_ id: String) {
        session.getAllTasks { tasks in
            tasks.filter { $0.taskDescription == id }.forEach { $0.cancel() }
            Outbox.remove(id)
            self.notify()
        }
    }

    private func start(_ item: OutboxItem) {
        guard let connection = Connections.all().first(where: { $0.id == item.connectionID }) else {
            Outbox.set(item.id) {
                $0.state = .failed
                $0.message = String(localized: "This MatPaper is no longer connected.")
            }
            return
        }
        if connection.isNAS {
            startNAS(item, connection)
            return
        }
        guard let account = Connections.account(connection) else {
            Outbox.set(item.id) {
                $0.state = .failed
                $0.message = String(localized: "Sign in to this MatPaper again.")
            }
            return
        }

        do {
            let body = try Outbox.writeBody(of: item, sendTitle: ConnectionFeatures.takesTitle(connection.id))
            let task = session.uploadTask(with: account.api.uploadRequest(contentType: body.contentType), fromFile: body.url)
            task.taskDescription = item.id
            Outbox.set(item.id) {
                $0.state = .uploading
                $0.attempts += 1
                $0.message = nil
                $0.byShare = false
                $0.handedAt = Date()
            }
            task.resume()
        } catch {
            Outbox.set(item.id) {
                $0.state = .failed
                $0.message = error.localizedDescription
            }
        }
    }

    /// Into the folder `Eingang/` of a library: the file under a free name and its sidecar (title, not reviewed); ThixPaper takes it over from there.
    private func startNAS(_ item: OutboxItem, _ connection: Connection) {
        guard let account = Connections.nas(connection) else {
            Outbox.set(item.id) {
                $0.state = .failed
                $0.message = String(localized: "This library is no longer connected.")
            }
            return
        }

        lock.lock()
        guard nasRunning.insert(item.id).inserted else {
            lock.unlock()
            return
        }
        lock.unlock()
        Outbox.set(item.id) {
            $0.state = .uploading
            $0.attempts += 1
            $0.message = nil
            $0.byShare = false
            $0.handedAt = Date()
        }
        notify()
        Task {
            do {
                let file = Outbox.file(of: item)
                _ = try await NASShare.with(account) { share in
                    try await share.putIntoInbox(file, name: item.fileName, title: item.title, generator: Self.generator) { fraction in
                        Task { @MainActor in UploadQueue.shared.progress[item.id] = fraction }
                    }
                }
                Outbox.set(item.id) {
                    $0.state = .done
                    $0.result = "created"
                    $0.message = nil
                }
                Outbox.removeFiles(of: item)
                Task { @MainActor in self.onFinished?(item) }
            } catch {
                let failure = NASError.from(error)
                Outbox.set(item.id) {
                    $0.state = failure.isTransient ? .waiting : .failed
                    $0.message = failure.localizedDescription
                }
                if failure.isTransient { scheduleRetry() }
            }
            self.finishedNAS(item.id)
            notify()
        }
    }

    private func finishedNAS(_ id: String) {
        lock.lock()
        nasRunning.remove(id)
        lock.unlock()
    }

    // MARK: - the session

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        received[dataTask.taskIdentifier, default: Data()].append(data)
        lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard let id = task.taskDescription, totalBytesExpectedToSend > 0 else { return }
        let fraction = Double(totalBytesSent) / Double(totalBytesExpectedToSend)
        Task { @MainActor in
            UploadQueue.shared.progress[id] = fraction
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let data = received.removeValue(forKey: task.taskIdentifier) ?? Data()
        lock.unlock()
        guard let id = task.taskDescription else { return }

        if let error {
            if (error as? URLError)?.code == .cancelled { return }
            // the connection was lost on the way: into the queue again
            Outbox.set(id) {
                $0.state = .waiting
                $0.message = error.localizedDescription
            }
            scheduleRetry()
        } else {
            let status = (task.response as? HTTPURLResponse)?.statusCode ?? 0
            if let outcome = Outbox.outcome(status: status, data: data) {
                Outbox.set(id) {
                    $0.state = outcome.state
                    $0.result = outcome.result
                    $0.documentID = outcome.documentID
                    $0.message = outcome.message
                }
                if outcome.state == .done, let item = Outbox.items().first(where: { $0.id == id }) {
                    Outbox.removeFiles(of: item)
                    Task { @MainActor in self.onFinished?(item) }
                }
            } else {
                Outbox.set(id) {
                    $0.state = .waiting
                    $0.message = MatAPIError.from(status: status, data: data).message
                }
                scheduleRetry()
            }
        }
        notify()
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async {
            self.backgroundCompletion?()
            self.backgroundCompletion = nil
        }
    }

    /// A minute later, while the app is open: the queue once more.
    private func scheduleRetry() {
        DispatchQueue.main.async {
            self.retry?.cancel()
            self.retry = Task {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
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
        items = Outbox.items().sorted { $0.created > $1.created }
        let ids = Set(items.filter { $0.state == .uploading }.map(\.id))
        progress = progress.filter { ids.contains($0.key) }
    }

    var open: [OutboxItem] { items.filter { $0.state != .done } }
    var done: [OutboxItem] { items.filter { $0.state == .done } }

    func clearDone() {
        Outbox.update { $0.removeAll { $0.state == .done } }
        reload()
    }
}
