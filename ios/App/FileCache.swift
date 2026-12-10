import CryptoKit
import Foundation
import MatKit
import SwiftUI
import UIKit

/// The files of the documents opened (Caches/Files/<connection>): an opened document opens again offline; a change of the document (another
/// content hash) makes a new file. At most `limit` bytes: the files opened longest ago go first.
enum FileCache {
    static let limit: Int64 = 400 * 1024 * 1024

    static var root: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Files", isDirectory: true)
    }

    static func folder(_ connection: String) -> URL {
        let url = root.appendingPathComponent(connection, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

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

    /// The file of a document: from the cache, else downloaded (the older versions of it go).
    @MainActor
    static func file(of document: PaperDocument, store: PaperStore) async throws -> URL {
        let connection = store.connection.id
        if let url = cached(document, connection: connection) {
            return url
        }
        guard let api = store.api else {
            throw URLError(.userAuthenticationRequired)
        }

        let (temporary, response) = try await PaperAPI.session.download(for: api.fileRequest(document.id))
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let data = (try? Data(contentsOf: temporary)) ?? Data()
            throw MatAPIError.from(status: http.statusCode, data: data)
        }

        let target = url(of: document, connection: connection)
        for old in (try? FileManager.default.contentsOfDirectory(at: folder(connection), includingPropertiesForKeys: nil)) ?? []
        where old.lastPathComponent.hasPrefix("\(document.id)-") {
            try? FileManager.default.removeItem(at: old)
        }
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: temporary, to: target)
        prune()
        return target
    }

    static func size() -> Int64 {
        files().reduce(0) { $0 + $1.size }
    }

    static func clear(connection: String? = nil) {
        try? FileManager.default.removeItem(at: connection.map(folder) ?? root)
        try? FileManager.default.removeItem(at: Thumbnails.root)
        Thumbnails.memory.removeAllObjects()
    }

    private static func prune() {
        var all = files().sorted { $0.used < $1.used }
        var total = all.reduce(0) { $0 + $1.size }
        while total > limit, let oldest = all.first {
            try? FileManager.default.removeItem(at: oldest.url.deletingLastPathComponent())
            total -= oldest.size
            all.removeFirst()
        }
    }

    private static func files() -> [(url: URL, size: Int64, used: Date)] {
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

/// The pictures of the first pages (`GET /documents/{id}/thumbnail`, WebP): memory, then Caches/Thumbnails, then MatPaper.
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

    @MainActor
    static func image(_ document: PaperDocument, store: PaperStore) async -> UIImage? {
        let key = key(document, connection: store.connection.id)
        if let image = memory.object(forKey: key as NSString) {
            return image
        }

        let file = root.appendingPathComponent(key.replacingOccurrences(of: "/", with: "_"))
        if let data = try? Data(contentsOf: file), let image = await decode(data) {
            memory.setObject(image, forKey: key as NSString)
            return image
        }

        guard store.me?.hasThumbnails ?? true, let api = store.api,
              let answer = try? await PaperAPI.session.data(for: api.thumbnailRequest(document.id)),
              (answer.1 as? HTTPURLResponse)?.statusCode == 200, let image = await decode(answer.0) else {
            return nil
        }

        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? answer.0.write(to: file)
        memory.setObject(image, forKey: key as NSString)
        return image
    }

    /// Decoded off the main thread, ready to draw.
    private static func decode(_ data: Data) async -> UIImage? {
        await Task.detached(priority: .userInitiated) {
            UIImage(data: data)?.preparingForDisplay()
        }.value
    }
}

/// Where the documents of a list come from (a MatPaper, a library on a NAS): their pictures and their files.
@MainActor
protocol DocumentSource: AnyObject {
    /// The connection: pictures and files are kept per source.
    var sourceID: String { get }
    func thumbnail(of document: PaperDocument) async -> UIImage?
    func file(of document: PaperDocument) async throws -> URL
}

extension PaperStore: DocumentSource {
    var sourceID: String { connection.id }
    func thumbnail(of document: PaperDocument) async -> UIImage? { await Thumbnails.image(document, store: self) }
    func file(of document: PaperDocument) async throws -> URL { try await FileCache.file(of: document, store: self) }
}

/// The first page of a document, or the symbol of its kind while there is none.
struct ThumbnailView: View {
    let document: PaperDocument
    let store: any DocumentSource
    var corner: CGFloat = 6
    @State private var image: UIImage?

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
        .task(id: "\(store.sourceID)/\(document.id)-\(document.version)") {
            image = await store.thumbnail(of: document)
        }
        .accessibilityHidden(true)
    }
}
