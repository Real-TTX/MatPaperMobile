import Foundation

/// What this iPhone still keeps of connections that are gone: earlier versions of the app brought some of it back while they removed it. Nobody would see the titles,
/// names and texts in it any more, and the backup of the iPhone would still have them.
enum Leftovers {
    /// The files and folders in `roots` that belong to none of the `known` connections: each is called by the id of its connection, alone or with a "_" behind it.
    static func strays(in roots: [URL], known: Set<String>) -> [URL] {
        roots.flatMap { root in
            ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [])
                .filter { !known.contains(String($0.prefix { $0 != "_" })) }
                .map { root.appendingPathComponent($0) }
        }
    }

    /// `known` are all connections there are – never what could be read of them (`Connections.read`). Looks at once, so nothing of a connection made after it is a
    /// stray; the files go off the main thread.
    static func clear(known: Set<String>) {
        ConnectionFeatures.forget { !known.contains($0) }
        Outbox.forgetArrived { !known.contains($0) }
        let strays = strays(in: [PaperShelf.root, LibraryShelf.root, FileCache.root, Thumbnails.root], known: known)
        Task.detached(priority: .utility) {
            for stray in strays { try? FileManager.default.removeItem(at: stray) }
        }
    }
}
