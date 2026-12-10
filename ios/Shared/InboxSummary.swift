import Foundation

/// What the widgets show, written by the app into the app group (`Widgets/summary.json`): the inbox of the MatPaper shown and the queue of uploads.
/// The widgets never ask the network.
struct InboxSummary: Codable, Equatable, Sendable {
    var connectionID: String?
    /// The name of the MatPaper ("MatPaper zu Hause").
    var name: String?
    var inbox: Int
    /// The titles of the newest documents waiting (at most 3).
    var newest: [String]
    /// Uploads not yet in MatPaper.
    var waitingUploads: Int
    var signedOut: Bool
    var updated: Date

    static let empty = InboxSummary(connectionID: nil, name: nil, inbox: 0, newest: [], waitingUploads: 0, signedOut: false, updated: .distantPast)

    var isConnected: Bool { connectionID != nil }

    private static var url: URL {
        let folder = AppGroup.container.appendingPathComponent("Widgets", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("summary.json")
    }

    static func read() -> InboxSummary? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder.outbox.decode(InboxSummary.self, from: data)
    }

    /// Writes it; true when it changed (then the widgets are reloaded).
    @discardableResult
    func write() -> Bool {
        var compared = self
        compared.updated = .distantPast
        if var old = Self.read() {
            old.updated = .distantPast
            if old == compared { return false }
        }
        if let data = try? JSONEncoder.outbox.encode(self) {
            try? data.write(to: Self.url, options: .atomic)
        }
        return true
    }
}

/// The links of the widgets and the control.
enum WidgetLink {
    static let scan = URL(string: "matpaper://scan")!
    static let inbox = URL(string: "matpaper://inbox")!
}
