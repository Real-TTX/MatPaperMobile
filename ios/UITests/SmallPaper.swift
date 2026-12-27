import Foundation
import Network
import UIKit

/// A MatPaper as small as a tour needs it, inside the test: a person's documents, an inbox and the tasks, all invented. It answers on this simulator only, and what
/// `failing` names it refuses – what a page shows then no real server shows on demand.
final class SmallPaper: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "smallpaper")
    private let lock = NSLock()
    /// What a test wants answered besides or otherwise: JSON by its path (`tasks/exports/1`), a list by `documents?pending`, with the method `POST documents`.
    private let more: [String: String]
    private var refused: [String] = []
    private var asked: [String] = []
    private var allows = false
    private var knowsNobody = false

    /// The person has allowed the iPhone in the browser: the next poll of the app gets its key.
    var isAllowed: Bool {
        get { lock.withLock { allows } }
        set { lock.withLock { allows = newValue } }
    }

    /// The key of the iPhone was revoked: everything but a sign-in is answered with 401.
    var isSignedOut: Bool {
        get { lock.withLock { knowsNobody } }
        set { lock.withLock { knowsNobody = newValue } }
    }

    /// Beginnings of paths below `/api/v1/` (`POST tasks/` with the method) answered with an error.
    var failing: [String] {
        get { lock.withLock { refused } }
        set { lock.withLock { refused = newValue } }
    }

    /// Whether this question (`POST tasks/imports/1/run`) has come, or comes within some seconds.
    func isAsked(_ question: String) -> Bool {
        for _ in 0..<50 {
            if lock.withLock({ asked.contains(question) }) { return true }
            usleep(100_000)
        }
        return false
    }

    var address: String { "http://127.0.0.1:\(listener.port?.rawValue ?? 0)" }

    init(more: [String: String] = [:]) throws {
        self.more = more
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        let isReady = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { isReady.signal() } }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            connection.start(queue: self.queue)
            self.read(connection, Data())
        }
        listener.start(queue: queue)
        guard isReady.wait(timeout: .now() + 10) == .success else { throw CocoaError(.fileNoSuchFile) }
    }

    func stop() { listener.cancel() }

    private func read(_ connection: NWConnection, _ before: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isOver, error in
            guard let self else { return }
            let all = before + (data ?? Data())
            guard let end = all.range(of: Data("\r\n\r\n".utf8)) else {
                if error == nil, !isOver { self.read(connection, all) } else { connection.cancel() }
                return
            }
            // the body of a question is not looked at: a tour asks for what the server knows already. But all of it has to be here: hung up on before, an upload waits
            let lines = String(decoding: all[..<end.lowerBound], as: UTF8.self).split(separator: "\r\n")
            let length = lines.first { $0.lowercased().hasPrefix("content-length:") }.flatMap { Int($0.dropFirst(15).trimmingCharacters(in: .whitespaces)) } ?? 0
            guard all.count >= end.upperBound + length else {
                if error == nil, !isOver { self.read(connection, all) } else { connection.cancel() }
                return
            }
            let line = lines.first?.split(separator: " ").map(String.init) ?? []
            let (status, type, body) = self.answer(line.first ?? "GET", line.count > 1 ? line[1] : "/")
            let head = "HTTP/1.1 \(status) \(status == 200 ? "OK" : "No")\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
            connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
        }
    }

    private func answer(_ method: String, _ target: String) -> (Int, String, Data) {
        let parts = URLComponents(string: target)
        let path = (parts?.path ?? "").replacingOccurrences(of: "/api/v1/", with: "")
        lock.withLock { self.asked.append("\(method) \(path)") }
        func asked(_ name: String) -> String? { parts?.queryItems?.first { $0.name == name }?.value }
        if failing.contains(where: { path.hasPrefix($0) || "\(method) \(path)".hasPrefix($0) }) {
            return (409, "application/json", Data(#"{"message": "Der Dienst ist gerade nicht bereit."}"#.utf8))
        }
        if path == "device/start" { return (200, "application/json", Data(Self.start.utf8)) }
        if path == "device/poll" {
            return isAllowed ? (200, "application/json", Data(#"{"token": "mp_tour", "accountName": "admin@example.com"}"#.utf8)) : (428, "application/json", Data("{}".utf8))
        }
        if isSignedOut { return (401, "application/json", Data("{}".utf8)) }
        if path.hasSuffix("/thumbnail") { return (200, "image/png", Self.page) }
        if let own = more["\(method) \(path)"] ?? more["\(path)?\(asked("review") ?? "")"] ?? more[path] {
            return (200, path.hasSuffix("/text") ? "text/plain" : "application/json", Data(own.utf8))
        }
        let text: String? = switch path {
        case "me": Self.me
        case "documents": Self.list(review: asked("review") ?? "archive")
        case "correspondents", "document-types", "projects", "tags": Self.names(path)
        case "storage-locations", "tasks/import-groups", "tasks/exports": "[]"
        case "tasks/imports": "[\(Self.rule)]"
        case "tasks/imports/1": Self.rule
        case "tasks/imports/1/runs": "[\(Self.run(1))]"
        case "tasks/imports/1/documents": #"{"total": 0, "items": []}"#
        case "tasks/runs": Self.runs(asked("state"))
        case "tasks/runs/1", "tasks/runs/2": Self.run(path.hasSuffix("1") ? 1 : 2)
        default: path.hasPrefix("documents/") ? Self.document(path.split(separator: "/").map(String.init)) : nil
        }
        return text.map { (200, "application/json", Data($0.utf8)) } ?? (404, "application/json", Data(#"{"message": "Not Found"}"#.utf8))
    }

    // MARK: - what it knows

    /// Nobody opens the page: the tours start the app with `MATPAPER_NO_BROWSER`.
    private static let start = """
    {"deviceCode": "secret", "userCode": "KLMN-4729", "verificationUrl": "https://paper.example.com/connect", "interval": 1, "expiresIn": 600}
    """
    private static let me = """
    {"id": 1, "username": "admin@example.com", "displayName": "Kim Beispiel", "role": "Admin", "isAdmin": true, "canWrite": true, "keyName": "MatPaper (iOS)",
     "features": ["filing", "delete", "thumbnail", "inbox", "block", "trash", "names", "share", "tasks"]}
    """
    private static let tags = [(1, "Steuer", "#c0392b"), (2, "Haus und Garten", "#27ae60"), (3, "Versicherung", "#2980b9"), (4, "Gewährleistung", "#8e44ad"),
                               (5, "Nebenkosten 2026", "#d35400"), (6, "Zur Wiedervorlage", "#16a085")]

    private static func tag(_ numbers: ClosedRange<Int>) -> String {
        "[" + tags.filter { numbers.contains($0.0) }.map { #"{"id": \#($0.0), "name": "\#($0.1)", "color": "\#($0.2)"}"# }.joined(separator: ",") + "]"
    }

    /// Number 5 was found by a storage search: deleted it goes into the trash, and comes back.
    private static let documents: [(id: Int, review: String, json: String)] = [
        (1, "archive", #""title": "Jahresabrechnung Strom und Gas", "date": "2026-12-10", "correspondent": {"id": 1, "name": "Stadtwerke Musterstadt Energie und Wasser GmbH"}, "tags": \#(tag(1...6)), "invoice": {"gross": 1248.5, "currency": "EUR"}"#),
        (2, "archive", #""title": "Police Hausrat", "date": "2026-11-02", "correspondent": {"id": 2, "name": "Beispiel Versicherung"}, "tags": \#(tag(3...3))"#),
        (3, "archive", #""title": "Garantieschein Waschmaschine", "date": "2025-05-17", "tags": []"#),
        (4, "pending", #""title": "Scan vom Küchentisch", "date": "2026-12-21", "correspondent": {"id": 1, "name": "Stadtwerke Musterstadt Energie und Wasser GmbH"}, "tags": \#(tag(1...6))"#),
        (5, "pending", #""title": "Einladung zur Versammlung", "date": "2026-12-20", "tags": []"#),
        (6, "ignored", #""title": "Werbung vom Baumarkt", "date": "2026-12-18", "tags": []"#),
    ]

    private static func full(_ document: (id: Int, review: String, json: String)) -> String {
        let review = document.review == "archive" ? "reviewed" : document.review
        return #"{"id": \#(document.id), \#(document.json), "review": "\#(review)", "added": "2026-12-21T09:12:00Z", "fileName": "Dokument \#(document.id).pdf", "#
            + #""contentType": "application/pdf", "fileSize": 184320, "pageCount": 2, "contentHash": "h\#(document.id)", "isStaged": \#(review == "pending" && document.id != 5), "canEdit": true, "isOwner": true, "processing": "done"}"#
    }

    private static func list(review: String) -> String {
        // as MatPaper's list does, the archive also has what waits in the inbox (one of them is enough here)
        let found = documents.filter { $0.review == review || review == "archive" && $0.id == 4 }
        return #"{"items": [\#(found.map(full).joined(separator: ","))], "total": \#(found.count), "page": 1, "pageSize": 50}"#
    }

    private static func document(_ parts: [String]) -> String? {
        guard parts.count > 1, let document = documents.first(where: { String($0.id) == parts[1] }) else { return nil }
        if parts.count == 2 { return full(document) }
        switch parts[2] {
        case "suggestions": return #"{"correspondents": []}"#
        case "restore": return full(document)
        default: return nil
        }
    }

    private static func names(_ list: String) -> String {
        switch list {
        case "tags": return "[" + tags.map { #"{"id": \#($0.0), "name": "\#($0.1)", "color": "\#($0.2)", "documentCount": \#($0.0)}"# }.joined(separator: ",") + "]"
        case "correspondents": return #"[{"id": 1, "name": "Stadtwerke Musterstadt Energie und Wasser GmbH", "documentCount": 2}, {"id": 2, "name": "Beispiel Versicherung", "documentCount": 1}]"#
        default: return "[]"
        }
    }

    private static let rule = """
    {"id": 1, "name": "Rechnungen aus dem Postfach", "type": "imap", "enabled": true, "cron": "0 8 * * *", "busy": false, "hasSyncState": true, "tags": \(tag(1...6)),
     "lastRun": {"id": 1, "state": "success", "startedAt": "2026-12-10T22:45:00Z", "itemsProcessed": 3}, "documentCount": 12}
    """

    private static func run(_ id: Int) -> String {
        id == 1
            ? #"{"id": 1, "kind": "import", "taskId": 1, "taskName": "Rechnungen aus dem Postfach", "state": "success", "startedAt": "2026-12-10T22:45:00Z", "durationSeconds": 72, "itemsProcessed": 128, "log": "3 neue Nachrichten\n128 Anhänge"}"#
            : #"{"id": 2, "kind": "scan", "taskName": "Archiv auf dem Server", "state": "running", "startedAt": "2025-12-09T21:05:00Z", "log": "liest …"}"#
    }

    private static func runs(_ state: String?) -> String {
        let found = [(1, "success"), (2, "running")].filter { state == nil || $0.1 == state }
        return #"{"items": [\#(found.map { run($0.0) }.joined(separator: ","))], "total": \#(found.count)}"#
    }

    /// The first page of every document: a letter nobody can read.
    private static let page = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 283)).pngData { context in
        UIColor.white.setFill()
        context.fill(CGRect(x: 0, y: 0, width: 200, height: 283))
        UIColor(white: 0.75, alpha: 1).setFill()
        for row in 0..<16 { context.fill(CGRect(x: 20, y: 40 + row * 13, width: row % 5 == 4 ? 90 : 160, height: 4)) }
    }
}
