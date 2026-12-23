import Foundation
import MatKit
import UniformTypeIdentifiers

/// A file waiting to go into the inbox of a MatPaper: a scan, a file of Files, photos made a PDF, something shared from another app.
struct OutboxItem: Codable, Identifiable, Hashable, Sendable {
    enum State: String, Codable, Sendable {
        /// in the queue
        case waiting
        /// handed to the background session, which waits for the network by itself – that may take days –, or on its way into a library
        case uploading
        /// in MatPaper (`result` says how)
        case done
        /// refused by MatPaper, not all of it arrived, or MatPaper fails at it every time (`message` says why) – sent again only by hand
        case failed
    }

    let id: String
    /// The connection it goes through; another one once the person sends it elsewhere, or once a connection that was removed is back (`target`).
    var connectionID: String
    /// The place behind the connection: a connection removed and added again has a new id, its place is the same. Nil from a version that did not note it.
    var target: OutboxTarget?
    /// The name the file is uploaded with (`Scan 2026-12-10 14.32.pdf`).
    var fileName: String
    var contentType: String
    /// The title of the new document (MatPaper with `upload-filing`; else the file name counts).
    var title: String?
    /// For whom it is, chosen by the person: one of the recipients of that MatPaper (its id), or of that library (its name).
    var recipient: Named?
    var created: Date
    var state: State = .waiting
    var message: String?
    /// `created`, `duplicate`, `blocked`, `nostorage` – MatPaper's word for what became of it.
    var result: String?
    var documentID: Int64?
    var attempts = 0
    var bytes: Int64 = 0
    /// The share extension sends it right now (the app leaves it alone a while), handed over at `handedAt`.
    var byShare = false
    var handedAt: Date?
    /// It waits because this iPhone is signed out there: nobody tries again before the next sign-in, which sends it.
    var needsSignIn = false
    /// How many answers decided nothing (`Outbox.pause`), and how many of them were errors of the server (`Outbox.maxProblems`). A lost connection is no answer.
    var delays = 0
    var problems = 0
    /// Not sent by itself before this time.
    var notBefore: Date?

    /// The file in the outbox folder (`<id>.<ext>`).
    var storedName: String {
        let ext = (fileName as NSString).pathExtension
        return ext.isEmpty ? id : "\(id).\(ext)"
    }
}

extension OutboxItem {
    /// Read leniently: an entry of another version of the app (a field more or less, a state it does not know) still is a document that has to arrive. Only
    /// without its id and its name there is no way to its file.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func read<Value: Decodable>(_ type: Value.Type, _ key: CodingKeys) -> Value? { try? values.decodeIfPresent(type, forKey: key) }
        id = try values.decode(String.self, forKey: .id)
        fileName = try values.decode(String.self, forKey: .fileName)
        connectionID = read(String.self, .connectionID) ?? ""
        target = read(OutboxTarget.self, .target)
        contentType = read(String.self, .contentType) ?? Outbox.contentType(of: fileName)
        title = read(String.self, .title)
        recipient = read(Named.self, .recipient)
        created = read(Date.self, .created) ?? Date()
        state = read(State.self, .state) ?? .waiting
        message = read(String.self, .message)
        result = read(String.self, .result)
        documentID = read(Int64.self, .documentID)
        attempts = read(Int.self, .attempts) ?? 0
        bytes = read(Int64.self, .bytes) ?? 0
        byShare = read(Bool.self, .byShare) ?? false
        handedAt = read(Date.self, .handedAt)
        needsSignIn = read(Bool.self, .needsSignIn) ?? false
        // an earlier version called that refused
        if needsSignIn, state == .failed { state = .waiting }
        delays = read(Int.self, .delays) ?? 0
        problems = read(Int.self, .problems) ?? 0
        notBefore = read(Date.self, .notBefore)
    }

    /// It goes at once, whatever was before: the person asks for it, or its way is another one now.
    mutating func startOver() {
        state = .waiting
        message = nil
        needsSignIn = false
        delays = 0
        problems = 0
        notBefore = nil
    }

    /// How long it still waits before it goes by itself, in seconds; nil: it may go. A time further away than any pause comes from a clock that was wrong.
    func pause(at now: Date) -> TimeInterval? {
        guard state == .waiting, let left = notBefore?.timeIntervalSince(now), left > 0, left <= Outbox.longestPause else { return nil }
        return left
    }
}

/// Where a file of the queue goes, whatever the connection to it is called: the address and the account of a MatPaper, the share and the folder of a
/// library – written so that two of them compare.
struct OutboxTarget: Codable, Hashable, Sendable {
    /// `paper.example.com/`, `smb://nas.local:445/daten/dokumente`
    let place: String
    /// Whose inbox it is. An unknown account is nobody else's: a scan never goes into the inbox of another person by itself.
    let account: String?

    /// A folder on a NAS, no MatPaper.
    var isLibrary: Bool { place.hasPrefix("smb://") }

    init(_ connection: Connection) {
        func trimmed(_ text: String?) -> String { (text ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/ ")).lowercased() }
        if connection.isNAS {
            let address = NASAccount.split(connection.host ?? "") ?? (host: connection.host ?? "", port: 445)
            place = "smb://\(address.host.lowercased()):\(address.port)/\(trimmed(connection.share))/\(trimmed(connection.folder))"
            account = nil
        } else {
            let url = connection.serverURL
            let usual = url?.scheme?.lowercased() == "http" ? 80 : 443
            let port = url?.port.flatMap { $0 == usual ? nil : ":\($0)" } ?? ""
            place = url?.host().map { "\($0.lowercased())\(port)/\(trimmed(url?.path()))" } ?? trimmed(connection.server)
            account = connection.accountName.map { trimmed($0) }
        }
    }
}

/// The queue of uploads in the app group (`Outbox/`), the one the app and its share extension work with. Done items stay a while as the history (the
/// newest 40).
enum Outbox {
    static let keepDone = 40

    static var folder: URL {
        let url = AppGroup.container.appendingPathComponent("Outbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static var queue: OutboxFolder { OutboxFolder(url: folder) }

    static func file(of item: OutboxItem) -> URL { queue.file(of: item) }

    /// The queue. Throws while it is there but cannot be read (the iPhone was not unlocked since its start): that is no empty queue.
    static func load() throws -> [OutboxItem] { try queue.items() }

    /// The queue to look at, empty while it cannot be read – never the ground to throw something away.
    static func items() -> [OutboxItem] { (try? load()) ?? [] }

    /// Changes the list (another process may write it at the same moment); answers what the change answered. Throws when the list could not be written:
    /// nothing changed then.
    @discardableResult
    static func update<T>(_ change: (inout [OutboxItem]) -> T) throws -> T { try queue.update(change) }

    /// Puts a file into the queue: it is moved (or copied) into the outbox folder. Throws when that did not work; a file to be moved is where it was then.
    /// `byShare`: the share extension is about to send it.
    @discardableResult
    static func add(file: URL, fileName: String, connectionID: String, title: String?, recipient: Named? = nil, move: Bool,
                    byShare: Bool = false) throws -> OutboxItem {
        var item = OutboxItem(id: UUID().uuidString.lowercased(), connectionID: connectionID,
                              target: Connections.all().first { $0.id == connectionID }.map(OutboxTarget.init), fileName: whole(fileName),
                              contentType: contentType(of: fileName), title: title.map(whole), recipient: recipient, created: Date())
        if byShare {
            item.byShare = true
            item.handedAt = Date()
        }
        return try queue.add(item, file: file, move: move)
    }

    /// Changes one item, never one that arrived (its file is gone); false when the list could not be written.
    @discardableResult
    static func set(_ id: String, _ change: (inout OutboxItem) -> Void) -> Bool {
        let written: Void? = try? update { list in
            if let index = list.firstIndex(where: { $0.id == id && $0.state != .done }) {
                change(&list[index])
            }
        }
        return written != nil
    }

    /// Begins an attempt to send an item (`OutboxFolder.begin`); nil: there is nothing to send, or the list cannot be written.
    static func begin(_ attempt: UploadAttempt, through connectionID: String?, byShare: Bool = false) -> OutboxItem? {
        try? queue.begin(attempt, through: connectionID, byShare: byShare)
    }

    /// Ends it (`OutboxFolder.finish`), and lets go of what was made for it; nil: what became of it counts for nothing.
    @discardableResult
    static func finish(_ attempt: UploadAttempt, _ change: (inout OutboxItem) -> Void) -> OutboxItem? {
        defer { try? FileManager.default.removeItem(at: queue.body(of: attempt)) }
        return try? queue.finish(attempt, change)
    }

    /// Takes an item out of the list, its file with it; false when the list could not be written (the item stays then).
    @discardableResult
    static func remove(_ id: String) -> Bool {
        let written: Void? = try? update { list in list.removeAll { $0.id == id } }
        return written != nil
    }

    /// Files the list does not know (the app ended before it was written, or it could not be read): back into the queue as refused, so the person sees them
    /// and says where they go. Answers how many.
    @discardableResult
    static func recover() throws -> Int {
        let connection = Connections.currentID.flatMap { id in Connections.all().first { $0.id == id } }
        return try queue.recover(connectionID: connection?.id ?? "", target: connection.map(OutboxTarget.init),
                                 message: String(localized: "Found again: this file was still on this iPhone. Send it or delete it."))
    }

    // MARK: - connections that come and go

    /// The connection an item goes through: its own, or the one to the same place once its own is gone.
    static func connection(of item: OutboxItem, in connections: [Connection]) -> Connection? {
        connections.first { $0.id == item.connectionID } ?? item.target.flatMap { target in connections.first { OutboxTarget($0) == target } }
    }

    /// The queue once `connection` is there (again): what went to the same place through a connection that is gone goes through this one, and what waited for the
    /// sign-in goes at once. `connections` are all there are now.
    static func adopted(_ items: [OutboxItem], by connection: Connection, among connections: [Connection]) -> [OutboxItem] {
        let ids = Set(connections.map(\.id))
        let target = OutboxTarget(connection)
        return items.map { item in
            var item = item
            if item.connectionID != connection.id {
                guard !ids.contains(item.connectionID), item.target == target else { return item }
                item.connectionID = connection.id
            } else if !item.needsSignIn {
                return item
            }
            if item.state == .failed || item.state == .waiting { item.startOver() }
            item.needsSignIn = false
            return item
        }
    }

    /// The queue once the background session gives back what it holds (`running`) for a connection: it waits, and the next look at the queue says where it goes.
    static func takenBack(_ items: [OutboxItem], from connectionID: String, running: Set<String>) -> [OutboxItem] {
        items.map { item in
            guard item.state == .uploading, item.connectionID == connectionID, running.contains(item.id) else { return item }
            var item = item
            item.state = .waiting
            return item
        }
    }

    /// Before a connection goes: its place is noted on what still waits for it (an item of an older version has none), so the queue finds its way when it
    /// is back.
    static func noteTarget(of connection: Connection) {
        let target = OutboxTarget(connection)
        _ = try? update { list in
            for index in list.indices where list[index].connectionID == connection.id {
                list[index].target = target
            }
        }
    }

    /// Takes out what arrived through connections that are gone: the names of their documents have no place on this iPhone any more. What did not arrive stays.
    static func forgetArrived(through isGone: (String) -> Bool) {
        let gone = Set(items().filter { $0.state == .done && isGone($0.connectionID) }.map(\.id))
        guard !gone.isEmpty else { return }
        _ = try? update { $0.removeAll { gone.contains($0.id) } }
    }

    // MARK: - the upload

    /// The MIME type MatPaper is told (it reads the content itself).
    static func contentType(of fileName: String) -> String {
        let ext = (fileName as NSString).pathExtension
        return UTType(filenameExtension: ext)?.preferredMIMEType ?? "application/octet-stream"
    }

    /// A name with every umlaut in one piece. Files an iPhone or a Mac named itself have it in two (a "u" and its dots): MatPaper would not find the document
    /// by its title, for nobody types it that way. Both look the same here, and Swift calls them equal.
    private static func whole(_ name: String) -> String { name.precomposedStringWithCanonicalMapping }

    /// The multipart body of an item (`file`, the `recipient` chosen, and `title` where MatPaper takes it) written next to its file: a background upload sends files only.
    static func writeBody(of item: OutboxItem, sendTitle: Bool) throws -> (url: URL, contentType: String) {
        let body = MultipartBody()
        var fields: [(name: String, value: String)] = []
        if sendTitle, let title = item.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            // an earlier version of this app put it into the queue as it was
            fields.append((name: "title", value: whole(title)))
        }
        if let recipient = item.recipient {
            fields.append((name: "recipient", value: String(recipient.id)))
        }
        let url = queue.body(of: UploadAttempt(of: item))
        try body.write(fields: fields, fileField: "file", fileName: whole(item.fileName), mimeType: item.contentType, file: file(of: item), to: url)
        return (url, body.contentType)
    }

    /// What an answer to an upload makes of its item.
    struct Outcome: Equatable, Sendable {
        var state: OutboxItem.State
        var result: String?
        var documentID: Int64?
        var message: String?
        var needsSignIn = false
        /// MatPaper has the recipient chosen no longer: the document goes once more without one.
        var refusesRecipient = false
        /// The answer decided nothing: the item waits a while.
        var delay: Delay?

        func write(into item: inout OutboxItem, now: Date = Date()) {
            // what arrived stays arrived
            guard item.state != .done else { return }
            item.state = state
            item.result = result
            item.documentID = documentID
            item.message = message
            item.needsSignIn = needsSignIn
            item.byShare = false
            if refusesRecipient, item.recipient != nil {
                item.recipient = nil
                item.state = .waiting
                item.message = nil
            }
            guard let delay else { return }
            item.delays += 1
            item.problems += delay.isProblem ? 1 : 0
            item.notBefore = now.addingTimeInterval(delay.asked ?? Outbox.pause(after: item.delays))
            if item.problems >= Outbox.maxProblems { item.state = .failed }
        }
    }

    struct Delay: Equatable, Sendable {
        /// The server failed (5xx) – not: it is busy, or somebody else answered.
        let isProblem: Bool
        /// The pause it asked for, in seconds.
        var asked: TimeInterval?
    }

    /// After so many errors of the server the person is told: a document it fails at each time would go up again and again, also through a mobile network.
    static let maxProblems = 10
    static let longestPause: TimeInterval = 24 * 60 * 60

    /// The pause after so many answers that decided nothing, in seconds: 1, 2, 4, 8, 16 minutes, then half an hour each time.
    static func pause(after delays: Int) -> TimeInterval { 60 * min(30, pow(2, Double(max(delays, 1) - 1))) }

    /// What a server asks for in `Retry-After` – seconds, or a time –, in seconds. Nil when it asks for nothing, or for nothing that makes sense.
    static func retryAfter(_ text: String?, now: Date = Date()) -> TimeInterval? {
        guard let text = text?.trimmingCharacters(in: .whitespaces) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        guard let seconds = Int(text).map(TimeInterval.init) ?? formatter.date(from: text)?.timeIntervalSince(now), seconds > 0 else { return nil }
        return min(seconds, longestPause)
    }

    /// Reads the answer to an upload, also one that decided nothing (`outcome`): then the item waits.
    static func answer(_ response: URLResponse?, data: Data) -> Outcome {
        let response = response as? HTTPURLResponse
        let status = response?.statusCode ?? 0
        return outcome(status: status, data: data)
            ?? Outcome(state: .waiting, message: delay(status: status, data: data),
                       delay: Delay(isProblem: status >= 500, asked: retryAfter(response?.value(forHTTPHeaderField: "Retry-After"))))
    }

    /// Reads the answer to an upload. `.done` – the file then leaves this iPhone – only for MatPaper's own answer, and only when everything arrived: anything
    /// may say 200 (the sign-in page of a Wi-Fi, another device at the address), and of an archive a part may be missing. Nil: nobody decided (no answer of
    /// MatPaper, a server with a problem), the item waits and `delay` says why. Sending again does no harm: MatPaper knows what it has (`duplicate`).
    static func outcome(status: Int, data: Data) -> Outcome? {
        switch status {
        case 200..<300:
            guard let answer = try? JSONDecoder().decode(UploadAnswer.self, from: data) else { return nil }
            // a word of a later MatPaper this app does not know may mean anything: in doubt the file stays
            let unknown = answer.documents.filter { !["created", "duplicate", "blocked", "nostorage"].contains($0.status) }
            let missing = (answer.failed ?? []) + unknown.map(\.name)
            guard let entry = answer.documents.first(where: { $0.status == "created" }) ?? answer.documents.first else {
                return Outcome(state: .failed, message: missing.isEmpty ? String(localized: "The archive contains no documents.") : notTaken(missing))
            }
            var reasons = missing.isEmpty ? [] : [notTaken(missing)]
            if answer.documents.contains(where: { $0.status == "nostorage" }) {
                reasons.append(String(localized: "MatPaper has no storage location"))
            }
            return Outcome(state: reasons.isEmpty ? .done : .failed, result: entry.status, documentID: entry.id ?? answer.documents.compactMap(\.id).first,
                           message: reasons.isEmpty ? nil : reasons.joined(separator: "\n"))
        case 408, 429:
            return nil
        case 400..<500:
            let error = MatAPIError.from(status: status, data: data)
            return Outcome(state: error.needsSignIn ? .waiting : .failed, message: ErrorText.of(error), needsSignIn: error.needsSignIn,
                           refusesRecipient: status == 400 && error.field == "recipient")
        default:
            return nil
        }
    }

    /// MatPaper names each file with its reason (`brief.pdf: …`), one to a line.
    private static func notTaken(_ files: [String]) -> String {
        let list = files.joined(separator: "\n")
        return String(localized: "Not taken over: \(list)")
    }

    /// Why an item still waits after an answer that decided nothing (`outcome` was nil).
    static func delay(status: Int, data: Data) -> String? {
        status < 400 ? ErrorText.of(MatProblem.otherService) : ErrorText.of(MatAPIError.from(status: status, data: data))
    }

    /// A file name for a scan: `Scan 2026-12-10 14.32.pdf`.
    static func scanName(_ date: Date = Date(), extension ext: String = "pdf") -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm"
        return ext.isEmpty ? "Scan \(formatter.string(from: date))" : "Scan \(formatter.string(from: date)).\(ext)"
    }
}

/// What the app keeps of a connection for the share extension, the queue and the page before an upload: whether it takes the title of a file (`upload-filing`), and for whom
/// a document can be.
enum ConnectionFeatures {
    private static let prefix = "features."
    private static let recipientsPrefix = "recipients."
    private static func key(_ id: String) -> String { prefix + id }

    static func save(_ me: PaperMe, for id: String) {
        AppGroup.defaults.set(me.features ?? [], forKey: key(id))
    }

    static func takesTitle(_ id: String) -> Bool {
        // a library on a NAS: the title goes into the sidecar of the scan
        if Connections.all().first(where: { $0.id == id })?.isNAS == true { return true }
        return (AppGroup.defaults.stringArray(forKey: key(id)) ?? []).contains(PaperMe.Feature.uploadFiling.rawValue)
    }

    static func save(recipients: [Named], for id: String) {
        guard recipients != self.recipients(id) else { return }
        AppGroup.defaults.set(recipients.isEmpty ? nil : try? JSONEncoder().encode(recipients), forKey: recipientsPrefix + id)
    }

    /// The recipients of a connection as they were last read; empty: it has none.
    static func recipients(_ id: String) -> [Named] {
        AppGroup.defaults.data(forKey: recipientsPrefix + id).flatMap { try? JSONDecoder().decode([Named].self, from: $0) } ?? []
    }

    /// Of connections that are gone.
    static func forget(_ isGone: (String) -> Bool) {
        for key in AppGroup.defaults.dictionaryRepresentation().keys {
            guard let prefix = [prefix, recipientsPrefix].first(where: key.hasPrefix), isGone(String(key.dropFirst(prefix.count))) else { continue }
            AppGroup.defaults.removeObject(forKey: key)
        }
    }
}

extension JSONEncoder {
    static let outbox: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()
}

extension JSONDecoder {
    static let outbox: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
