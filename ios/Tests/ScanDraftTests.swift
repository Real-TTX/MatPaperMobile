import PDFKit
import XCTest
@testable import MatPaper

/// A scan is on the disk from its first page on: iOS may end the app at any moment, and the paper is often gone by then.
@MainActor
final class ScanDraftTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("drafts-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// A page of its own size, so that it is known again.
    private func picture(_ width: CGFloat, _ height: CGFloat = 300) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    private func draft(pages: Int) async throws -> ScanDraft {
        let draft = ScanDraft(folder: .new(in: root))
        for page in 0..<pages { try await draft.add(picture(200 + CGFloat(page) * 10), quad: .full, filter: .color) }
        return draft
    }

    private func files(_ draft: ScanDraft) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: draft.folder.url.path)) ?? []).sorted()
    }

    func testAScanIsReadAsItWasLeft() async throws {
        let edges = Quad(points: [CGPoint(x: 0.1, y: 0.1), CGPoint(x: 0.9, y: 0.12), CGPoint(x: 0.88, y: 0.9), CGPoint(x: 0.12, y: 0.95)])
        let left = try await draft(pages: 3)
        await left.change(left.pages[1].id) { settings in
            settings.quad = edges
            settings.rotation = 1
            settings.filter = .gray
        }
        left.swapPages(0, 1)
        left.note("one photo is missing")

        // as after a start: from the disk alone
        let found = DraftFolder.all(in: root)
        XCTAssertEqual(found.count, 1)
        let read = ScanDraft(folder: try XCTUnwrap(found.first?.folder), scan: found.first?.scan)
        XCTAssertEqual(read.id, left.id)
        XCTAssertEqual(read.created.timeIntervalSince(left.created), 0, accuracy: 1)
        XCTAssertEqual(read.problem, "one photo is missing")
        XCTAssertEqual(read.pages.map(\.id), left.pages.map(\.id), "their order")
        XCTAssertEqual(read.pages.map(\.settings), left.pages.map(\.settings), "edges, turns and looks")
        XCTAssertEqual(read.pages[0].settings, ScanPage.Settings(quad: edges, rotation: 1, filter: .gray))
        XCTAssertEqual(try read.pages.map { try $0.picture().size.width }, [210, 200, 220], "every page has its own picture")

        XCTAssertNil(read.pages[0].preview)
        await read.drawPreviews(first: true)
        XCTAssertNotNil(read.pages[0].preview)
        XCTAssertNil(read.pages[1].preview)
        await read.drawPreviews()
        XCTAssertFalse(read.pages.contains { $0.preview == nil || $0.isUnreadable })

        // a page more goes behind them and takes no other one's file
        try await read.add(picture(500), quad: .full, filter: .color)
        XCTAssertEqual(files(read), ["0001.jpg", "0002.jpg", "0003.jpg", "0004.jpg", "draft.json"])
        XCTAssertEqual(try read.pages.last?.picture().size.width, 500)
    }

    /// Whoever adds pages, and be it at once: none takes the file of another one.
    func testPagesMadeAtOnceKeepTheirOwnPictures() async throws {
        let draft = ScanDraft(folder: .new(in: root))
        let widths = (0..<12).map { 200 + CGFloat($0) * 10 }
        await withTaskGroup(of: Void.self) { group in
            for width in widths {
                group.addTask { @MainActor in try? await draft.add(self.picture(width), quad: .full, filter: .color) }
            }
        }
        XCTAssertEqual(draft.working, 0)
        XCTAssertEqual(draft.pages.map(\.id).sorted(), Array(1...12))
        XCTAssertEqual(try draft.pages.map { try $0.picture().size.width }.sorted(), widths)
        XCTAssertEqual(try XCTUnwrap(draft.folder.read()).pages.map(\.id), draft.pages.map(\.id), "in the order they came")
    }

    /// The app ended before the list was written, or an entry of it cannot be read: that costs a page its edges, never the page.
    func testAPictureWithoutAnEntryIsStillAPage() async throws {
        let left = try await draft(pages: 2)
        let list = left.folder.url.appendingPathComponent("draft.json")
        try Data(#"{"created": "2026-12-22T04:00:00Z", "pages": [{"number": 2, "rotation": 3, "filter": "from a later version"}, {"number": "one"}]}"#.utf8)
            .write(to: list)
        var read = try XCTUnwrap(left.folder.read())
        XCTAssertEqual(read.pages.map(\.id), [2, 1])
        XCTAssertEqual(read.pages.map(\.settings), [ScanPage.Settings(rotation: 3), ScanPage.Settings()])
        XCTAssertEqual(read.created, ISO8601DateFormatter().date(from: "2026-12-22T04:00:00Z"))

        try FileManager.default.removeItem(at: list)
        read = try XCTUnwrap(left.folder.read())
        XCTAssertEqual(read.pages.map(\.id), [1, 2])
    }

    func testOnlyItsEndTakesAScanFromTheDisk() async throws {
        let draft = try await draft(pages: 3)
        draft.remove([draft.pages[1].id])
        XCTAssertEqual(files(draft), ["0001.jpg", "0003.jpg", "draft.json"])
        XCTAssertEqual(try XCTUnwrap(draft.folder.read()).pages.map(\.id), [1, 3])
        draft.remove(Set(draft.pages.map(\.id)))
        XCTAssertEqual(DraftFolder.all(in: root).count, 0, "without a page there is no scan")

        let other = try await self.draft(pages: 1)
        other.discard()
        XCTAssertEqual(files(other), [])
        other.note("late")
        XCTAssertEqual(files(other), [], "nothing is written for it any more")
        do {
            try await other.add(picture(200), quad: .full)
            XCTFail("a page of a scan that was given up")
        } catch {}
        XCTAssertEqual(files(other), [], "what was given up does not come back")
    }

    /// The list is read whenever the page Scannen shows: its row keeps the scan with the picture drawn of it.
    func testTheListKeepsTheScansItShows() async throws {
        let first = try await draft(pages: 1)
        let drafts = ScanDrafts(root: root)
        await drafts.refresh()
        let listed = try XCTUnwrap(drafts.left.first)
        XCTAssertEqual(listed.id, first.id)
        await listed.drawPreviews(first: true)

        let other = try await draft(pages: 1)
        drafts.inTheMaking = [other.id]
        await drafts.refresh()
        XCTAssertEqual(drafts.left.map(\.id), [first.id], "photos are still made pages of the other one")
        XCTAssertTrue(drafts.left.first === listed)
        XCTAssertNotNil(drafts.left.first?.pages.first?.preview)

        drafts.inTheMaking = []
        await drafts.refresh()
        XCTAssertEqual(Set(drafts.left.map(\.id)), [first.id, other.id])
        drafts.discard(listed)
        await drafts.refresh()
        XCTAssertEqual(drafts.left.map(\.id), [other.id])
    }

    func testAPageThatCannotBeWrittenIsNone() async throws {
        // its folder takes nothing more
        let begun = try await draft(pages: 1)
        let folder = begun.folder.url.path
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder) }
        await refuses(begun)
        XCTAssertEqual(begun.pages.map(\.id), [1], "the camera says it, and the person takes the page again")

        // a file where the folder of the scans belongs
        let elsewhere = root.appendingPathComponent("file")
        try Data().write(to: elsewhere)
        let new = ScanDraft(folder: .new(in: elsewhere))
        await refuses(new)
        XCTAssertTrue(new.pages.isEmpty)
    }

    private func refuses(_ draft: ScanDraft, line: UInt = #line) async {
        do {
            try await draft.add(picture(200), quad: .full)
            XCTFail("nothing was written", line: line)
        } catch {}
        XCTAssertEqual(draft.working, 0, line: line)
    }

    func testThePDFHasEveryPageOrThereIsNone() async throws {
        let draft = try await draft(pages: 3)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        try ScanPDF.make(draft.pages, to: url)
        let document = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertEqual(document.pageCount, 3)
        let shapes = (0..<3).compactMap { document.page(at: $0)?.bounds(for: .mediaBox) }.map { $0.width / $0.height }
        XCTAssertEqual(shapes.count, 3)
        for (shape, width) in zip(shapes, [200.0, 210, 220]) { XCTAssertEqual(shape, width / 300, accuracy: 0.01, "in their order") }

        try FileManager.default.removeItem(at: url)
        try Data("no picture".utf8).write(to: draft.pages[1].file)
        XCTAssertThrowsError(try ScanPDF.make(draft.pages, to: url)) { XCTAssertEqual($0 as? ScanPDF.MissingPage, ScanPDF.MissingPage(number: 2)) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    /// A page is as large as the paper – a letter of 62 cm takes MatPaper twice as long to read, and a printer cuts it off – and loses nothing of its picture.
    func testAPageOfThePDFHasTheSizeOfThePaper() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        try ScanPDF.make([picture(1240, 1754), picture(620, 877), picture(2480, 3508)], to: url)
        let document = try XCTUnwrap(PDFDocument(url: url))
        let pages = (0..<document.pageCount).compactMap(document.page(at:))
        XCTAssertEqual(pages.count, 3)
        // A4 is 595 × 842 points; a smaller picture is a smaller sheet, a larger one was scaled down to 150 dots an inch
        for (page, (points, pixels)) in zip(pages, [(595.2, 1240), (297.6, 620), (595.2, 1240)] as [(CGFloat, Int)]) {
            let box = page.bounds(for: .mediaBox)
            XCTAssertEqual(box.width, points, accuracy: 0.5)
            XCTAssertEqual(box.height, points * 1754 / 1240, accuracy: 0.5)
            XCTAssertEqual(Self.pictureWidth(in: try XCTUnwrap(page.pageRef?.dictionary)), pixels, "the picture keeps its pixels")
        }
    }

    /// How many pixels wide the picture is that a page of a PDF shows; PDFKit may wrap it.
    private static func pictureWidth(in page: CGPDFDictionaryRef) -> Int {
        var resources: CGPDFDictionaryRef?, objects: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(page, "Resources", &resources), let resources,
              CGPDFDictionaryGetDictionary(resources, "XObject", &objects), let objects else { return 0 }
        var widest = 0
        CGPDFDictionaryApplyBlock(objects, { _, object, _ in
            var stream: CGPDFStreamRef?
            guard CGPDFObjectGetValue(object, .stream, &stream), let stream, let facts = CGPDFStreamGetDictionary(stream) else { return true }
            var width: CGPDFInteger = 0
            widest = max(widest, CGPDFDictionaryGetInteger(facts, "Width", &width) ? width : pictureWidth(in: facts))
            return true
        }, nil)
        return widest
    }

    /// Photos that lie only in iCloud, without a network: the others become pages, and how many are missing is known.
    func testMissingPhotosAreCounted() async throws {
        struct Gone: Error {}
        let draft = ScanDraft(folder: .new(in: root))
        let result = await PhotoPages.add(Array(0..<5)) { number in
            if number % 2 == 1 { throw Gone() }
            return self.picture(200 + CGFloat(number) * 10)
        } add: { picture in
            try await draft.add(picture, quad: .full, filter: .color)
        }
        XCTAssertEqual(result.missing, 2)
        XCTAssertFalse(result.isFull)
        XCTAssertEqual(try draft.pages.map { try $0.picture().size.width }, [200, 220, 240])

        let full = await PhotoPages.add([1]) { _ in self.picture(200) } add: { _ in throw CocoaError(.fileWriteOutOfSpace) }
        XCTAssertEqual(full.missing, 1)
        XCTAssertTrue(full.isFull, "the reason is the space on this iPhone")
    }

    func testAPhotoIsReadUprightAndNotLargerThanAPageKeeps() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 4000, height: 1000)
        let large = UIGraphicsImageRenderer(size: size, format: format).image { $0.fill(CGRect(origin: .zero, size: size)) }
        let sideways = UIImage(cgImage: try XCTUnwrap(large.cgImage), scale: 1, orientation: .right)
        let read = try PhotoPages.picture(of: try XCTUnwrap(sideways.jpegData(compressionQuality: 0.8)))
        XCTAssertEqual(read.imageOrientation, .up)
        XCTAssertEqual(read.size, CGSize(width: 750, height: 3000))
        XCTAssertThrowsError(try PhotoPages.picture(of: Data("no picture".utf8)))
    }
}
