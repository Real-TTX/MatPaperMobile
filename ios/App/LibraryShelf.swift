import Foundation
import MatKit

/// What this iPhone keeps of a library in `Libraries/<connection>/`: `snapshot.json` with its files and names, which the app opens with, and `texts.json`, the
/// recognised texts – many times as large, so they come after the start. One change after the other, off the main thread.
actor LibraryShelf {
    /// A folder for each connection.
    static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Libraries", isDirectory: true)
    }

    private let folder: URL
    private var hasMoved = false
    /// The connection was removed: nothing of it comes back.
    private var isGone = false

    init(_ connectionID: String) {
        folder = Self.root.appendingPathComponent(connectionID, isDirectory: true)
    }

    nonisolated private var snapshotFile: URL { folder.appendingPathComponent("snapshot.json") }
    nonisolated private var textsFile: URL { folder.appendingPathComponent("texts.json") }

    /// What the app opens with: read at once, it is small.
    nonisolated func snapshot() -> NASStore.Snapshot? {
        #if DEBUG
        // `MATPAPER_NAS_SNAPSHOT=<JSON>`: a tour without a NAS hands over what the library opens with (`LayoutTests`)
        if let given = ProcessInfo.processInfo.environment["MATPAPER_NAS_SNAPSHOT"] {
            return try? JSONDecoder.library.decode(NASStore.Snapshot.self, from: Data(given.utf8))
        }
        #endif
        guard let data = try? Data(contentsOf: snapshotFile) else { return nil }
        return try? JSONDecoder.library.decode(NASStore.Snapshot.self, from: data)
    }

    func texts() -> [String: String] {
        moveTexts()
        guard let data = try? Data(contentsOf: textsFile) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }

    func keep(_ snapshot: NASStore.Snapshot) {
        // before the file they still lie in is written over
        moveTexts()
        write(snapshot, to: snapshotFile)
    }

    func keep(_ texts: [String: String]) {
        hasMoved = true
        write(texts, to: textsFile)
    }

    func clear() {
        isGone = true
        try? FileManager.default.removeItem(at: folder)
    }

    /// An older version of this app kept the texts in the snapshot – and an empty one for each it had not found, which nobody asked for again: those stay behind.
    private func moveTexts() {
        guard !hasMoved else { return }
        hasMoved = true
        struct Old: Decodable { var texts: [String: String]? }
        guard !FileManager.default.fileExists(atPath: textsFile.path), let data = try? Data(contentsOf: snapshotFile),
              let texts = try? JSONDecoder().decode(Old.self, from: data).texts else { return }
        write(texts.filter { !$0.value.isEmpty }, to: textsFile)
    }

    private func write(_ value: some Encodable, to file: URL) {
        guard !isGone, let data = try? JSONEncoder().encode(value) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}

private extension JSONDecoder {
    /// Times as this version writes them, exact to the fraction of a second (a number), and the whole seconds of an older one (a text).
    static let library: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer()
            if let seconds = try? value.decode(Double.self) { return Date(timeIntervalSinceReferenceDate: seconds) }
            guard let date = ISODate.parse(try value.decode(String.self)) else {
                throw DecodingError.dataCorruptedError(in: value, debugDescription: "not a time")
            }
            return date
        }
        return decoder
    }()
}
