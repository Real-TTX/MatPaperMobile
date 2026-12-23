import Foundation

/// A queue in a folder: its list (`outbox.json`) and the files beside it. The app and its share extension both write it, through a file coordinator. Whatever
/// happens to the list – no space left, a broken entry, the app ended in between –, a file goes only after the list said that nobody needs it any more.
struct OutboxFolder: Sendable {
    let url: URL

    var listURL: URL { url.appendingPathComponent("outbox.json") }
    func file(of item: OutboxItem) -> URL { url.appendingPathComponent(item.storedName) }

    /// What is sent of an item: another file for each attempt, so none is written over while the session still reads it.
    func body(of attempt: UploadAttempt) -> URL {
        url.appendingPathComponent(attempt.number.map { "\(attempt.id).\($0).body" } ?? "\(attempt.id).body")
    }

    /// Every file of the folder is called by the id of its item, whatever follows.
    private static func id(of file: URL) -> String { String(file.lastPathComponent.prefix { $0 != "." }) }

    func items() throws -> [OutboxItem] {
        try coordinate(writing: false) { try read($0).items }
    }

    func update<T>(_ change: (inout [OutboxItem]) -> T) throws -> T {
        try coordinate(writing: true) { list in
            let before = try read(list)
            var items = before.items
            let answer = change(&items)
            try write(items, over: before, to: list)
            return answer
        }
    }

    /// The file and its entry in one step: when the list cannot be written, the file goes back where it was.
    func add(_ item: OutboxItem, file: URL, move: Bool) throws -> OutboxItem {
        try coordinate(writing: true) { list in
            let before = try read(list)
            let target = self.file(of: item)
            do {
                if move {
                    try FileManager.default.moveItem(at: file, to: target)
                } else {
                    try FileManager.default.copyItem(at: file, to: target)
                }
            } catch {
                throw OutboxError.from(error)
            }
            var item = item
            item.bytes = size(of: target)
            do {
                try write(before.items + [item], over: before, to: list)
            } catch {
                if move {
                    try? FileManager.default.moveItem(at: target, to: file)
                } else {
                    try? FileManager.default.removeItem(at: target)
                }
                throw error
            }
            return item
        }
    }

    /// The beginning of an attempt, in the list before anything is sent: the next look at the queue finds it there. Nil when the item is not waiting any more as
    /// whoever begins knew it: gone, arrived, or somebody else was quicker.
    func begin(_ attempt: UploadAttempt, through connectionID: String?, byShare: Bool) throws -> OutboxItem? {
        try update { list in
            guard let index = list.firstIndex(where: { UploadAttempt(after: $0) == attempt }), [.waiting, .uploading].contains(list[index].state) else { return nil }
            list[index].connectionID = connectionID ?? list[index].connectionID
            list[index].state = .uploading
            list[index].attempts += 1
            list[index].message = nil
            list[index].byShare = byShare
            list[index].handedAt = Date()
            return list[index]
        }
    }

    /// What became of an attempt; answers the item with it. Nil when that counts for nothing: a later attempt is on its way, or the item is gone or has arrived.
    func finish(_ attempt: UploadAttempt, _ change: (inout OutboxItem) -> Void) throws -> OutboxItem? {
        try update { list in
            guard let index = list.firstIndex(where: attempt.isLast), list[index].state != .done else { return nil }
            change(&list[index])
            return list[index]
        }
    }

    /// Files without an entry become entries again, refused with `message`: the name they had is lost, the document is not. Answers how many.
    func recover(connectionID: String, target: OutboxTarget?, message: String) throws -> Int {
        try coordinate(writing: true) { list in
            let before = try read(list)
            let known = Set(before.items.map(\.id))
            var found: [OutboxItem] = []
            for file in try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) {
                let id = Self.id(of: file)
                guard !file.lastPathComponent.hasPrefix("outbox."), !file.hasDirectoryPath, !known.contains(id) else { continue }
                // only the copy that was being sent, never the document itself
                guard file.pathExtension != "body" else {
                    try? FileManager.default.removeItem(at: file)
                    continue
                }
                let name = Outbox.scanName(extension: file.pathExtension)
                var item = OutboxItem(id: id, connectionID: connectionID, target: target, fileName: name, contentType: Outbox.contentType(of: name),
                                      title: nil, created: Date())
                item.state = .failed
                item.message = message
                item.bytes = size(of: file)
                found.append(item)
            }
            if !found.isEmpty || before.isDamaged {
                try write(before.items + found, over: before, to: list)
            }
            return found.count
        }
    }

    // MARK: - the list

    private struct Listing {
        var items: [OutboxItem] = []
        /// Something in it could not be read (a broken entry, no list at all): it is kept aside before a new one takes its place.
        var isDamaged = false
    }

    /// An entry read on its own: a broken one does not take the others with it.
    private struct Entry: Decodable {
        let item: OutboxItem?

        init(from decoder: Decoder) throws {
            item = try? OutboxItem(from: decoder)
        }
    }

    private func read(_ list: URL) throws -> Listing {
        let data: Data
        do {
            data = try Data(contentsOf: list)
        } catch {
            guard OutboxError.from(error) == .missingFile else { throw OutboxError.unreadable }
            return Listing()
        }
        guard let entries = try? JSONDecoder.outbox.decode([Entry].self, from: data) else { return Listing(isDamaged: true) }
        let items = entries.compactMap(\.item)
        return Listing(items: items, isDamaged: items.count < entries.count)
    }

    /// Writes the list and only then lets go of the files nobody needs any more: those of done items (the oldest of them leave the list too) and of items
    /// taken out of it.
    private func write(_ items: [OutboxItem], over before: Listing, to list: URL) throws {
        let done = items.filter { $0.state == .done }.sorted { $0.created > $1.created }
        let old = Set(done.dropFirst(Outbox.keepDone).map(\.id))
        let kept = items.filter { !old.contains($0.id) }
        do {
            if before.isDamaged {
                try FileManager.default.copyItem(at: list, to: spare(for: list))
            }
            try JSONEncoder.outbox.encode(kept).write(to: list, options: .atomic)
        } catch {
            throw OutboxError.from(error)
        }
        let open = Set(kept.filter { $0.state != .done }.map(\.id))
        let gone = (before.items + items).filter { !open.contains($0.id) }
        guard !gone.isEmpty else { return }
        for item in gone { try? FileManager.default.removeItem(at: file(of: item)) }
        let ids = Set(gone.map(\.id))
        for file in (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
        where file.pathExtension == "body" && ids.contains(Self.id(of: file)) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// `outbox.broken-2026-12-22 143205.json`: a list that could not be read is kept.
    private func spare(for list: URL) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HHmmss"
        return UploadFile.free(url.appendingPathComponent("outbox.broken-\(formatter.string(from: Date())).json"))
    }

    private func size(of file: URL) -> Int64 {
        (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int64) ?? 0
    }

    private func coordinate<T>(writing: Bool, _ body: (URL) throws -> T) throws -> T {
        let coordinator = NSFileCoordinator()
        var refused: NSError?
        var result: Result<T, Error>?
        let access: (URL) -> Void = { list in result = Result { try body(list) } }
        if writing {
            coordinator.coordinate(writingItemAt: listURL, options: [], error: &refused, byAccessor: access)
        } else {
            coordinator.coordinate(readingItemAt: listURL, options: [], error: &refused, byAccessor: access)
        }
        // the coordinator itself failed: the list is only the app's own, so it is read and written without
        return try (result ?? Result { try body(listURL) }).get()
    }
}

/// What keeps a file out of the queue, in words for people.
enum OutboxError: LocalizedError, Equatable {
    /// The list is there, but the iPhone does not let it be read now (not unlocked since its start).
    case unreadable
    case full
    case missingFile
    case unwritable

    var errorDescription: String? {
        switch self {
        case .unreadable: String(localized: "The queue cannot be read right now. Please try again.")
        case .full: String(localized: "There is not enough space left on this iPhone.")
        case .missingFile: String(localized: "The file is no longer there.")
        case .unwritable: String(localized: "The file could not be put into the queue. Please try again.")
        }
    }

    static func from(_ error: Error) -> OutboxError {
        if let error = error as? OutboxError { return error }
        let error = error as NSError
        let system = error.domain == NSPOSIXErrorDomain ? error : error.userInfo[NSUnderlyingErrorKey] as? NSError
        let posix = system?.domain == NSPOSIXErrorDomain ? system?.code : nil
        if error.domain == NSCocoaErrorDomain && error.code == NSFileWriteOutOfSpaceError || posix == Int(ENOSPC) || posix == Int(EDQUOT) {
            return .full
        }
        if error.domain == NSCocoaErrorDomain && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code) || posix == Int(ENOENT) {
            return .missingFile
        }
        return .unwritable
    }
}
