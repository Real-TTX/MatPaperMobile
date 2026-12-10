import Foundation
import MatKit
import UniformTypeIdentifiers

/// A file waiting to go into the inbox of a MatPaper: a scan, a file of Files, photos made a PDF, something shared from another app.
struct OutboxItem: Codable, Identifiable, Hashable, Sendable {
    enum State: String, Codable, Sendable {
        /// in the queue (also while there is no network: the background session waits for it)
        case waiting
        /// handed to the background session
        case uploading
        /// in MatPaper (`result` says how)
        case done
        /// refused by MatPaper (`message` says why) – sent again only by hand
        case failed
    }

    let id: String
    let connectionID: String
    /// The name the file is uploaded with (`Scan 2026-12-10 14.32.pdf`).
    var fileName: String
    var contentType: String
    /// The title of the new document (MatPaper with `upload-filing`; else the file name counts).
    var title: String?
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

    /// The file in the outbox folder (`<id>.<ext>`).
    var storedName: String {
        let ext = (fileName as NSString).pathExtension
        return ext.isEmpty ? id : "\(id).\(ext)"
    }
}

/// The queue of uploads, a JSON file in the app group (`Outbox/outbox.json`) next to the files: the app and the share extension both write it,
/// through a file coordinator. Done items stay a while as the history (the newest 40).
enum Outbox {
    static let keepDone = 40

    static var folder: URL {
        let url = AppGroup.container.appendingPathComponent("Outbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static var listURL: URL { folder.appendingPathComponent("outbox.json") }

    static func file(of item: OutboxItem) -> URL { folder.appendingPathComponent(item.storedName) }
    static func body(of item: OutboxItem) -> URL { folder.appendingPathComponent("\(item.id).body") }

    static func items() -> [OutboxItem] {
        var result: [OutboxItem] = []
        coordinate(writing: false) { url in
            result = read(url)
        }
        return result
    }

    /// Changes the list under the coordinator (another process may write it at the same moment); answers what the change answered.
    @discardableResult
    static func update<T>(_ change: (inout [OutboxItem]) -> T) -> T? {
        var answer: T?
        coordinate(writing: true) { url in
            var list = read(url)
            answer = change(&list)
            prune(&list)
            if let data = try? JSONEncoder.outbox.encode(list) {
                try? data.write(to: url, options: .atomic)
            }
        }
        return answer
    }

    /// Puts a file into the queue: it is moved (or copied) into the outbox folder.
    @discardableResult
    static func add(file: URL, fileName: String, connectionID: String, title: String?, move: Bool) throws -> OutboxItem {
        var item = OutboxItem(id: UUID().uuidString.lowercased(), connectionID: connectionID, fileName: fileName,
                              contentType: contentType(of: fileName), title: title, created: Date())
        let target = Self.file(of: item)
        try? FileManager.default.removeItem(at: target)
        if move {
            try FileManager.default.moveItem(at: file, to: target)
        } else {
            try FileManager.default.copyItem(at: file, to: target)
        }
        item.bytes = (try? FileManager.default.attributesOfItem(atPath: target.path)[.size] as? Int64) ?? 0
        update { $0.append(item) }
        return item
    }

    static func set(_ id: String, _ change: (inout OutboxItem) -> Void) {
        update { list in
            if let index = list.firstIndex(where: { $0.id == id }) {
                change(&list[index])
            }
        }
    }

    /// Takes an item out of the list (its files too).
    static func remove(_ id: String) {
        update { list in
            if let item = list.first(where: { $0.id == id }) {
                removeFiles(of: item)
            }
            list.removeAll { $0.id == id }
        }
    }

    /// Done items lose their files; the oldest done ones go.
    private static func prune(_ list: inout [OutboxItem]) {
        let done = list.filter { $0.state == .done }.sorted { $0.created > $1.created }
        for item in done {
            removeFiles(of: item)
        }
        if done.count > keepDone {
            let gone = Set(done.dropFirst(keepDone).map(\.id))
            list.removeAll { gone.contains($0.id) }
        }
    }

    static func removeFiles(of item: OutboxItem) {
        try? FileManager.default.removeItem(at: file(of: item))
        try? FileManager.default.removeItem(at: body(of: item))
    }

    private static func read(_ url: URL) -> [OutboxItem] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder.outbox.decode([OutboxItem].self, from: data)) ?? []
    }

    private static func coordinate(writing: Bool, _ body: (URL) -> Void) {
        let coordinator = NSFileCoordinator()
        var error: NSError?
        if writing {
            coordinator.coordinate(writingItemAt: listURL, options: [], error: &error) { body($0) }
        } else {
            coordinator.coordinate(readingItemAt: listURL, options: [], error: &error) { body($0) }
        }
        if error != nil {
            body(listURL)
        }
    }

    /// The MIME type MatPaper is told (it reads the content itself).
    static func contentType(of fileName: String) -> String {
        let ext = (fileName as NSString).pathExtension
        return UTType(filenameExtension: ext)?.preferredMIMEType ?? "application/octet-stream"
    }

    /// The multipart body of an item (`file`, and `title` where MatPaper takes it) written next to its file: a background upload sends files only.
    static func writeBody(of item: OutboxItem, sendTitle: Bool) throws -> (url: URL, contentType: String) {
        let body = MultipartBody()
        var fields: [(name: String, value: String)] = []
        if sendTitle, let title = item.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            fields.append((name: "title", value: title))
        }
        let url = Self.body(of: item)
        try body.write(fields: fields, fileField: "file", fileName: item.fileName, mimeType: item.contentType, file: file(of: item), to: url)
        return (url, body.contentType)
    }

    /// Reads MatPaper's answer to an upload: done (with the document) or refused (with the message); nil = try again later (network, 5xx, 429).
    static func outcome(status: Int, data: Data) -> (state: OutboxItem.State, result: String?, documentID: Int64?, message: String?)? {
        switch status {
        case 200..<300:
            let answer = try? JSONDecoder().decode(UploadAnswer.self, from: data)
            let entry = answer?.documents.first
            if entry == nil, let failed = answer?.failed?.first {
                return (.failed, nil, nil, failed)
            }
            return (.done, entry?.status ?? "created", entry?.id, nil)
        case 408, 429, 500...:
            return nil
        default:
            return (.failed, nil, nil, MatAPIError.from(status: status, data: data).message)
        }
    }

    /// A file name for a scan: `Scan 2026-12-10 14.32.pdf`.
    static func scanName(_ date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm"
        return "Scan \(formatter.string(from: date)).pdf"
    }
}

/// What the app keeps of a MatPaper for the share extension and the queue: whether it takes the title of an upload (`upload-filing`).
enum ConnectionFeatures {
    private static func key(_ id: String) -> String { "features.\(id)" }

    static func save(_ me: PaperMe, for id: String) {
        AppGroup.defaults.set(me.features ?? [], forKey: key(id))
    }

    static func takesTitle(_ id: String) -> Bool {
        // a library on a NAS: the title goes into the sidecar of the scan
        if Connections.all().first(where: { $0.id == id })?.isNAS == true { return true }
        return (AppGroup.defaults.stringArray(forKey: key(id)) ?? []).contains(PaperMe.Feature.uploadFiling.rawValue)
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
