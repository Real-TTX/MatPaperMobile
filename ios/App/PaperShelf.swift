import Foundation

/// What this iPhone keeps of a MatPaper in `MatPaper/<connection>/snapshot.json`: its lists and names, which the app opens with and shows offline. One change after
/// the other, off the main thread.
actor PaperShelf {
    /// A folder for each connection.
    static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MatPaper", isDirectory: true)
    }

    private let folder: URL
    /// The number of the state written last: the tasks that bring them may overtake each other.
    private var last = 0
    /// The connection was removed: nothing of it comes back.
    private var isGone = false

    init(_ connectionID: String) {
        folder = Self.root.appendingPathComponent(connectionID, isDirectory: true)
    }

    nonisolated private var file: URL { folder.appendingPathComponent("snapshot.json") }

    /// What the app opens with: read at once, it is small.
    nonisolated func snapshot() -> PaperStore.Snapshot? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder.outbox.decode(PaperStore.Snapshot.self, from: data)
    }

    /// `number` counts the states of the store: an older one never takes the place of a newer one.
    func keep(_ snapshot: PaperStore.Snapshot, number: Int) {
        guard !isGone, number > last, let data = try? JSONEncoder.outbox.encode(snapshot) else { return }
        last = number
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    func clear() {
        isGone = true
        try? FileManager.default.removeItem(at: folder)
    }
}
