import CryptoKit
import Foundation
import MatKit
import SwiftUI
import UIKit

/// The files of the documents opened (Caches/Files/<connection>), of a MatPaper as of a library on a NAS: an opened document opens again offline; a change of the
/// document (another content hash) makes a new file. At most `limit` bytes: the files opened longest ago go first.
enum FileCache {
    static let limit: Int64 = 400 * 1024 * 1024

    static var root: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Files", isDirectory: true)
    }

    private static func folder(_ connection: String) -> URL { root.appendingPathComponent(connection, isDirectory: true) }

    /// `<id>-<hash of the version>/<the file name>`: the name of the original, as Files and the share sheet show it.
    static func url(of document: PaperDocument, connection: String) -> URL {
        let name = safeName(document.fileName ?? "\(document.title).pdf")
        return folder(connection).appendingPathComponent("\(document.id)-\(short(document.version))", isDirectory: true).appendingPathComponent(name)
    }

    static func cached(_ document: PaperDocument, connection: String) -> URL? {
        let url = url(of: document, connection: connection)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return url
    }

    /// The file of a document of a MatPaper: from the cache, else downloaded.
    @MainActor
    static func file(of document: PaperDocument, store: PaperStore) async throws -> URL {
        if let url = cached(document, connection: store.connection.id) {
            return url
        }
        guard let api = store.api else {
            throw MatProblem.signedOut
        }

        let (temporary, response) = try await api.client.session.download(for: api.fileRequest(document.id))
        defer { try? FileManager.default.removeItem(at: temporary) }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let data = (try? Data(contentsOf: temporary)) ?? Data()
            throw MatAPIError.from(status: http.statusCode, data: data)
        }
        return try keep(temporary, of: document, from: store)
    }

    /// Moves a file just brought to where `cached` finds it. The older versions of the document go, and what was opened longest ago beyond the limit. Throws when
    /// the connection was removed meanwhile: nothing of it comes back.
    @MainActor
    static func keep(_ file: URL, of document: PaperDocument, from source: any DocumentSource) throws -> URL {
        guard !source.isForgotten else { throw CancellationError() }
        // its picture may have brought it meanwhile
        if let url = cached(document, connection: source.sourceID) { return url }
        let target = url(of: document, connection: source.sourceID)
        for old in (try? FileManager.default.contentsOfDirectory(at: folder(source.sourceID), includingPropertiesForKeys: nil)) ?? []
        where old.lastPathComponent.hasPrefix("\(document.id)-") {
            try? FileManager.default.removeItem(at: old)
        }
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: file, to: target)
        Task.detached(priority: .utility) { prune(keeping: target) }
        return target
    }

    /// Goes through the whole cache: never on the main thread.
    static func size() -> Int64 {
        files(in: root).reduce(0) { $0 + $1.size }
    }

    static func clear(connection: String? = nil) {
        try? FileManager.default.removeItem(at: connection.map(folder) ?? root)
        try? FileManager.default.removeItem(at: Thumbnails.root)
        Thumbnails.memory.removeAllObjects()
    }

    /// Never the file `kept`, however large it is: somebody is about to see it.
    static func prune(_ root: URL = FileCache.root, to limit: Int64 = FileCache.limit, keeping kept: URL) {
        // the walk may spell the way to the cache differently ("/private/var"), what lies in it has one name
        func name(_ url: URL) -> [String] { Array(url.pathComponents.suffix(3)) }
        let all = files(in: root)
        var total = all.reduce(0) { $0 + $1.size }
        for file in all.sorted(by: { $0.used < $1.used }) where total > limit && name(file.url) != name(kept) {
            try? FileManager.default.removeItem(at: file.url.deletingLastPathComponent())
            total -= file.size
        }
    }

    private static func files(in root: URL) -> [(url: URL, size: Int64, used: Date)] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys) else { return [] }
        var result: [(URL, Int64, Date)] = []
        for case let url as URL in walker {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            result.append((url, Int64(values.fileSize ?? 0), values.contentModificationDate ?? .distantPast))
        }
        return result
    }

    static func short(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    /// A file name without what a file system refuses.
    static func safeName(_ name: String) -> String {
        let cleaned = name.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
        return cleaned.isEmpty ? "document" : cleaned
    }
}

/// The pictures of the first pages: from the memory, from Caches/Thumbnails, else from where the documents are.
enum Thumbnails {
    nonisolated(unsafe) static let memory: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 400
        return cache
    }()

    static var root: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Thumbnails", isDirectory: true)
    }

    static func key(_ document: PaperDocument, connection: String) -> String {
        "\(connection)/\(document.id)-\(FileCache.short(document.version))"
    }

    /// The picture of a document; `load` brings it while it is not kept yet.
    @MainActor
    static func image(_ document: PaperDocument, of source: any DocumentSource, load: () async -> Data?) async -> UIImage? {
        let key = key(document, connection: source.sourceID)
        if let image = memory.object(forKey: key as NSString) {
            return image
        }

        let file = root.appendingPathComponent(key.replacingOccurrences(of: "/", with: "_"))
        if let image = await decode({ try? Data(contentsOf: file) }) {
            memory.setObject(image, forKey: key as NSString)
            return image
        }

        // the connection may be removed meanwhile: nothing of it comes back
        guard let data = await load(), let image = await decode({ data }), !source.isForgotten else { return nil }
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? data.write(to: file)
        memory.setObject(image, forKey: key as NSString)
        return image
    }

    /// Read and decoded off the main thread, ready to draw.
    private static func decode(_ data: @escaping @Sendable () -> Data?) async -> UIImage? {
        await Task.detached(priority: .userInitiated) {
            data().flatMap { UIImage(data: $0) }?.preparingForDisplay()
        }.value
    }
}

/// Where the documents of a list come from (a MatPaper, a library on a NAS): their pictures and their files.
@MainActor
protocol DocumentSource: AnyObject {
    /// The connection: pictures and files are kept per source.
    var sourceID: String { get }
    /// Goes up when pictures that could not be had before may be there now (the source can be reached again): the lists ask once more for those they miss.
    var pictureRound: Int { get }
    /// The connection was removed: what is still on its way is kept nowhere.
    var isForgotten: Bool { get }
    func thumbnail(of document: PaperDocument) async -> UIImage?
    func file(of document: PaperDocument) async throws -> URL
}

extension PaperStore: DocumentSource {
    var sourceID: String { connection.id }

    /// `GET /documents/{id}/thumbnail` (WebP).
    func thumbnail(of document: PaperDocument) async -> UIImage? {
        await Thumbnails.image(document, of: self) {
            guard self.me?.hasThumbnails ?? true, let api = self.api, let answer = try? await api.client.session.data(for: api.thumbnailRequest(document.id)),
                  (answer.1 as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return answer.0
        }
    }

    func file(of document: PaperDocument) async throws -> URL { try await FileCache.file(of: document, store: self) }
}

/// The first page of a document, or the symbol of its kind while there is none.
struct ThumbnailView: View {
    let document: PaperDocument
    let store: any DocumentSource
    var corner: CGFloat = 6
    @State private var image: UIImage?
    /// What the image shows: a document in one of its versions.
    @State private var shown: String?

    private var wanted: String { "\(store.sourceID)/\(document.id)-\(document.version)" }

    var body: some View {
        ZStack {
            Rectangle().fill(Color(.secondarySystemBackground))
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: document.isPDF ? "doc.text" : "doc")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
        // MatPaper may draw it only while it reads the document
        .task(id: "\(wanted)/\(store.pictureRound)/\(document.isReading)") {
            guard image == nil || shown != wanted else { return }
            let found = await store.thumbnail(of: document)
            // the row was scrolled away, or another document took its place
            guard !Task.isCancelled else { return }
            image = found
            shown = wanted
        }
        .accessibilityHidden(true)
    }
}
