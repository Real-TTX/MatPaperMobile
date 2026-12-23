import Foundation
import ImageIO
import Observation
import UIKit

/// A page of a scan: the upright picture as the camera took it (≤ 3000 px) in the folder of its draft, how the page is made of it – and small, how it will
/// look. The picture is read only while something is drawn of it: thirty of them would not fit into the memory of an iPhone. Everything stays changeable until
/// the upload.
struct ScanPage: Identifiable {
    /// Where the document lies in the picture, how it is turned and looked at.
    struct Settings: Hashable, Sendable {
        var quad = Quad.full
        /// quarter turns clockwise
        var rotation = 0
        var filter = PageFilter.document
    }

    /// The largest side of a picture kept.
    static let maxSide = 3000

    /// Its number in the draft, the name of its file (`0001.jpg`); the order of the pages is another matter.
    let id: Int
    let file: URL
    var settings: Settings
    /// Small, for the tiles and the scanner; nil until it was drawn.
    var preview: UIImage?
    /// Its picture could not be read: the upload would say so too.
    var isUnreadable = false

    /// The picture, `maxSide` large at most; throws when it cannot be read (any more).
    func picture(maxSide: Int = Self.maxSide) throws -> UIImage {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil), let image = UploadFile.upright(source, maxSide: maxSide) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return UIImage(cgImage: image)
    }

    /// The page as it goes into the PDF.
    func rendered() throws -> UIImage {
        try autoreleasepool {
            let picture = try picture()
            return PageRenderer.render(picture, settings) ?? picture
        }
    }

    /// Drawn from a small version of the picture: enough for a tile, and done at once.
    func drawnSmall() -> UIImage? {
        autoreleasepool {
            guard let picture = try? picture(maxSide: 1200) else { return nil }
            return PageRenderer.render(picture, settings, maxSide: 480)
        }
    }
}

/// A scan on the disk: `Application Support/Drafts/<id>/` with the picture of every page (`0001.jpg` …) and `draft.json` – when it was begun, the order
/// of the pages, their edges, turns and looks.
struct DraftFolder: Hashable, Sendable {
    let url: URL

    static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Drafts", isDirectory: true)
    }

    /// One for a new scan; it is made with the first page.
    static func new(in root: URL = root) -> DraftFolder {
        DraftFolder(url: root.appendingPathComponent(UUID().uuidString.lowercased(), isDirectory: true))
    }

    /// Every scan on the disk, the newest first.
    static func all(in root: URL = root) -> [(folder: DraftFolder, scan: Scan)] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return folders.map(DraftFolder.init(url:))
            .compactMap { folder in folder.read().map { (folder: folder, scan: $0) } }
            .sorted { $0.scan.created > $1.scan.created }
    }

    struct Scan {
        var created: Date
        /// What is missing in it (photos that could not be loaded), said until the upload.
        var problem: String?
        var pages: [ScanPage]
    }

    /// The scan in it, nil without a page. Every picture is a page: one `draft.json` does not name (the app ended before it was written) comes at the end, and an
    /// entry the app cannot read costs a page its edges, never the page.
    func read() -> Scan? {
        let files = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
        var pictures: [Int: URL] = [:]
        for file in files where file.pathExtension == "jpg" {
            if let number = Int(file.deletingPathExtension().lastPathComponent) { pictures[number] = file }
        }
        guard !pictures.isEmpty else { return nil }
        let list = (try? Data(contentsOf: listURL)).flatMap { try? JSONDecoder.outbox.decode(Listing.self, from: $0) }
        var pages: [ScanPage] = []
        for entry in (list?.pages ?? []).compactMap(\.entry) {
            if let file = pictures.removeValue(forKey: entry.number) { pages.append(ScanPage(id: entry.number, file: file, settings: entry.settings)) }
        }
        for (number, file) in pictures.sorted(by: { $0.key < $1.key }) {
            pages.append(ScanPage(id: number, file: file, settings: ScanPage.Settings()))
        }
        return Scan(created: list?.created ?? Date(), problem: list?.problem, pages: pages)
    }

    /// Writes the picture of page `number` into it.
    func store(_ picture: UIImage, number: Int) throws -> URL {
        guard let data = picture.jpegData(compressionQuality: 0.9) else { throw CocoaError(.fileWriteUnknown) }
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let file = url.appendingPathComponent(String(format: "%04d.jpg", number))
        try data.write(to: file, options: .atomic)
        return file
    }

    func write(_ scan: Scan) throws {
        let list = Listing(created: scan.created, problem: scan.problem,
                           pages: scan.pages.map { page in Slot(entry: Entry(number: page.id, settings: page.settings)) })
        try JSONEncoder.outbox.encode(list).write(to: listURL, options: .atomic)
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
    }

    // MARK: - draft.json

    private var listURL: URL { url.appendingPathComponent("draft.json") }

    private struct Listing: Codable {
        var version: Int? = 1
        var created: Date?
        var problem: String?
        var pages: [Slot]
    }

    /// An entry read on its own: a broken one does not take the others with it.
    private struct Slot: Codable {
        let entry: Entry?

        init(entry: Entry) { self.entry = entry }
        init(from decoder: Decoder) throws { entry = try? Entry(from: decoder) }
        func encode(to encoder: Encoder) throws { try entry?.encode(to: encoder) }
    }

    private struct Entry: Codable {
        let number: Int
        var settings: ScanPage.Settings

        enum CodingKeys: String, CodingKey { case number, quad, rotation, filter }

        init(number: Int, settings: ScanPage.Settings) {
            self.number = number
            self.settings = settings
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            number = try values.decode(Int.self, forKey: .number)
            settings = ScanPage.Settings()
            if let quad = try? values.decode(Quad.self, forKey: .quad) { settings.quad = quad }
            if let rotation = try? values.decode(Int.self, forKey: .rotation) { settings.rotation = rotation }
            if let filter = try? values.decode(PageFilter.self, forKey: .filter) { settings.filter = filter }
        }

        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(number, forKey: .number)
            try values.encode(settings.quad, forKey: .quad)
            try values.encode(settings.rotation, forKey: .rotation)
            try values.encode(settings.filter, forKey: .filter)
        }
    }
}

/// A scan from its first page to the upload. A page is on the disk before it counts (`DraftFolder`): iOS may end the app at any moment, and the paper is often
/// gone by then. It goes only when it is in the queue, or when the person gives it up.
@MainActor
@Observable
final class ScanDraft: Identifiable {
    nonisolated let folder: DraftFolder
    nonisolated let created: Date
    private(set) var pages: [ScanPage]
    /// What is missing in it: photos that could not be loaded.
    private(set) var problem: String?
    /// Pages just being made of a picture: the upload waits for them.
    private(set) var working = 0
    /// The last number given to a page: two made at once never share a file.
    @ObservationIgnored private var lastNumber: Int
    @ObservationIgnored private var isDiscarded = false

    nonisolated var id: String { folder.url.lastPathComponent }

    init(folder: DraftFolder = .new(), scan: DraftFolder.Scan? = nil) {
        self.folder = folder
        created = scan?.created ?? Date()
        pages = scan?.pages ?? []
        problem = scan?.problem
        lastNumber = scan?.pages.map(\.id).max() ?? 0
    }

    /// Makes a page of a picture (a photo, a frame of the camera): upright, the document in it found – else `live`, the outline the camera had shown – and
    /// written down. Throws when it could not be written: there is no page then.
    func add(_ picture: UIImage, quad: Quad? = nil, live: Quad? = nil, filter: PageFilter = .document) async throws {
        working += 1
        defer { working -= 1 }
        lastNumber += 1
        let number = lastNumber
        let folder = folder
        let page = try await Task.detached(priority: .userInitiated) {
            try autoreleasepool {
                let upright = PageRenderer.upright(picture, maxSide: CGFloat(ScanPage.maxSide))
                let found = quad ?? upright.cgImage.flatMap { DocumentDetector.detect(in: $0, orientation: .up) } ?? live ?? .full
                let file = try folder.store(upright, number: number)
                var page = ScanPage(id: number, file: file, settings: ScanPage.Settings(quad: found, filter: filter))
                page.preview = page.drawnSmall()
                return page
            }
        }.value
        guard !isDiscarded else {
            // given up while the page was made
            folder.remove()
            throw CancellationError()
        }
        pages.append(page)
        save()
    }

    /// Other edges, another turn, another look.
    func change(_ id: ScanPage.ID, _ change: (inout ScanPage.Settings) -> Void) async {
        guard let index = pages.firstIndex(where: { $0.id == id }) else { return }
        change(&pages[index].settings)
        save()
        await draw(id)
    }

    func swapPages(_ index: Int, _ other: Int) {
        pages.swapAt(index, other)
        save()
    }

    func note(_ problem: String?) {
        self.problem = problem
        save()
    }

    /// Takes pages out for good; with the last one the scan is gone.
    func remove(_ ids: Set<ScanPage.ID>) {
        guard pages.contains(where: { !ids.contains($0.id) }) else {
            discard()
            return
        }
        // the pictures first: one without its entry would come back as a page
        for page in pages where ids.contains(page.id) { try? FileManager.default.removeItem(at: page.file) }
        pages.removeAll { ids.contains($0.id) }
        save()
    }

    /// In the queue, or given up: nothing of it stays on the disk.
    func discard() {
        isDiscarded = true
        folder.remove()
    }

    /// The small pictures that are missing (a scan read from the disk), one after the other; `first` only that of the first page.
    func drawPreviews(first: Bool = false) async {
        for page in first ? Array(pages.prefix(1)) : pages where page.preview == nil {
            await draw(page.id)
        }
    }

    private func draw(_ id: ScanPage.ID) async {
        guard let page = pages.first(where: { $0.id == id }) else { return }
        let preview = await Task.detached(priority: .userInitiated) { page.drawnSmall() }.value
        // changed once more meanwhile: that change draws its own
        guard let index = pages.firstIndex(where: { $0.id == id }), pages[index].settings == page.settings else { return }
        pages[index].preview = preview
        pages[index].isUnreadable = preview == nil
    }

    /// Without this list a scan still has all its pages, only their edges, turns and order would be lost: no reason to stop the person.
    private func save() {
        guard !isDiscarded else { return }
        try? folder.write(DraftFolder.Scan(created: created, problem: problem, pages: pages))
    }
}

/// The scans that were begun and not uploaded: the app ended in between, or the window they were open in is gone. The page Scan offers them.
@MainActor
@Observable
final class ScanDrafts {
    static let shared = ScanDrafts()

    /// The newest first.
    private(set) var left: [ScanDraft] = []
    /// Being made of photos right now: not offered before all of its pages are there.
    @ObservationIgnored var inTheMaking: Set<ScanDraft.ID> = []
    private let root: URL

    init(root: URL = DraftFolder.root) {
        self.root = root
    }

    /// Reads them anew. Only while no scan is open: an open one is on the disk as well. One listed already stays what it is, with the small pictures drawn of it.
    func refresh() async {
        let root = root
        let found = await Task.detached(priority: .userInitiated) { DraftFolder.all(in: root) }.value
        let known = Dictionary(left.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        left = found.map { ScanDraft(folder: $0.folder, scan: $0.scan) }.filter { !inTheMaking.contains($0.id) }.map { known[$0.id] ?? $0 }
    }

    func discard(_ draft: ScanDraft) {
        draft.discard()
        left.removeAll { $0.id == draft.id }
    }
}

/// Photos made the pages of a scan one after the other: a contract of thirty photos would not fit into the memory at once.
enum PhotoPages {
    /// Answers how many could not be taken (one that lies only in iCloud, without a network) – the person has to know that a page is missing – and why, when
    /// it is the space of the iPhone.
    static func add<Photo>(_ photos: [Photo], load: (Photo) async throws -> UIImage,
                           add: (UIImage) async throws -> Void) async -> (missing: Int, isFull: Bool) {
        var missing = 0
        var isFull = false
        for photo in photos {
            do {
                try await add(try await load(photo))
            } catch {
                missing += 1
                if OutboxError.from(error) == .full { isFull = true }
            }
        }
        return (missing, isFull)
    }

    /// The picture of a photo's data, read at the size a page keeps.
    static func picture(of data: Data) throws -> UIImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = UploadFile.upright(source, maxSide: ScanPage.maxSide) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return UIImage(cgImage: image)
    }
}
