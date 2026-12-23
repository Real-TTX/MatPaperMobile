import CoreImage
import XCTest
@testable import MatPaper

/// The scanner: the outline of a document, when it takes a page by itself, the straightening and the looks.
final class ScannerTests: XCTestCase {
    func testFourPointsBecomeTheirCorners() {
        let quad = Quad(points: [CGPoint(x: 0.9, y: 0.85), CGPoint(x: 0.1, y: 0.1), CGPoint(x: 0.85, y: 0.12), CGPoint(x: 0.15, y: 0.9)])
        XCTAssertEqual(quad.topLeft, CGPoint(x: 0.1, y: 0.1))
        XCTAssertEqual(quad.topRight, CGPoint(x: 0.85, y: 0.12))
        XCTAssertEqual(quad.bottomRight, CGPoint(x: 0.9, y: 0.85))
        XCTAssertEqual(quad.bottomLeft, CGPoint(x: 0.15, y: 0.9))
        XCTAssertTrue(quad.isConvex)
        XCTAssertEqual(Quad.full.area, 1, accuracy: 0.0001)
        XCTAssertEqual(quad.distance(to: quad), 0)

        // a corner dragged across: inside out, refused by the editor
        var crossed = quad
        crossed.topLeft = CGPoint(x: 0.95, y: 0.95)
        XCTAssertFalse(crossed.isConvex)
    }

    func testThePictureMappingGoesThereAndBack() {
        let fill = PictureMapping(frame: CGSize(width: 1080, height: 1440), view: CGSize(width: 440, height: 956))
        let point = CGPoint(x: 0.3, y: 0.7)
        let back = fill.normalised(fill.point(point))
        XCTAssertEqual(back.x, point.x, accuracy: 0.0001)
        XCTAssertEqual(back.y, point.y, accuracy: 0.0001)
        // aspect fill: the picture is wider than the view, its sides are cut off
        XCTAssertLessThan(fill.point(CGPoint(x: 0, y: 0)).x, 0)
        let fit = PictureMapping(frame: CGSize(width: 1080, height: 1440), view: CGSize(width: 440, height: 956), fit: true)
        XCTAssertEqual(fit.point(CGPoint(x: 0, y: 0)).x, 0, accuracy: 0.001)
        XCTAssertGreaterThan(fit.point(CGPoint(x: 0, y: 0)).y, 0)
    }

    func testAPageIsTakenWhenItHoldsStillAndTheNextOnlyAfterAChange() {
        var auto = AutoCapture()
        let quad = Quad(points: [CGPoint(x: 0.1, y: 0.1), CGPoint(x: 0.9, y: 0.1), CGPoint(x: 0.9, y: 0.9), CGPoint(x: 0.1, y: 0.9)])
        let print = [UInt8](repeating: 200, count: 256)
        let start = Date()
        XCTAssertFalse(auto.observe(quad, print: print, at: start))
        XCTAssertFalse(auto.observe(quad, print: print, at: start.addingTimeInterval(0.4)))
        XCTAssertGreaterThan(auto.progress(at: start.addingTimeInterval(0.4)), 0.4)
        XCTAssertTrue(auto.observe(quad, print: print, at: start.addingTimeInterval(0.85)), "held still 0.85 s")

        auto.took(quad, print: print)
        // the same sheet lies there: nothing more, however long
        XCTAssertFalse(auto.observe(quad, print: print, at: start.addingTimeInterval(2)))
        XCTAssertFalse(auto.observe(quad, print: print, at: start.addingTimeInterval(5)))
        XCTAssertEqual(auto.progress(at: start.addingTimeInterval(5)), 0)

        // the sheet taken away (nothing found), the next one put down and held
        XCTAssertFalse(auto.observe(nil, print: print, at: start.addingTimeInterval(5.5)))
        XCTAssertFalse(auto.observe(quad, print: print, at: start.addingTimeInterval(6)))
        XCTAssertTrue(auto.observe(quad, print: print, at: start.addingTimeInterval(6.9)))

        // a shaky hand: the hold starts again
        var shaky = AutoCapture()
        var moved = quad
        XCTAssertFalse(shaky.observe(quad, print: print, at: start))
        moved.topLeft.x += 0.05
        XCTAssertFalse(shaky.observe(moved, print: print, at: start.addingTimeInterval(0.6)))
        XCTAssertFalse(shaky.observe(moved, print: print, at: start.addingTimeInterval(1.0)))
        XCTAssertTrue(shaky.observe(moved, print: print, at: start.addingTimeInterval(1.5)))

        // another picture inside the same outline (the next sheet of a stack) re-arms too
        var stack = AutoCapture()
        stack.took(quad, print: print)
        let other = [UInt8](repeating: 120, count: 256)
        XCTAssertFalse(stack.observe(quad, print: other, at: start))
        XCTAssertTrue(stack.observe(quad, print: other, at: start.addingTimeInterval(0.9)))
    }

    func testFingerprintsTellAnEmptyDeskFromASheet() throws {
        #if DEBUG
        let desk = try XCTUnwrap(FakeCamera.frame(sheet: nil).cgImage)
        let sheet = try XCTUnwrap(FakeCamera.frame(sheet: 0).cgImage)
        let a = Fingerprint.of(CIImage(cgImage: desk))
        let b = Fingerprint.of(CIImage(cgImage: sheet))
        XCTAssertEqual(a.count, 256)
        XCTAssertEqual(Fingerprint.difference(b, b), 0)
        XCTAssertGreaterThan(Fingerprint.difference(a, b), 0.15)
        #endif
    }

    func testTheDocumentOnTheDeskIsFoundAndStraightened() async throws {
        #if DEBUG
        let frame = FakeCamera.frame(sheet: 0)
        let quad = try XCTUnwrap(DocumentDetector.detect(in: XCTUnwrap(frame.cgImage), orientation: .up), "the sheet on the desk")
        // the sheet: 760 × 1074 of 1080 × 1440, turned 4°
        XCTAssertEqual(quad.area, (760.0 * 1074) / (1080 * 1440), accuracy: 0.08)
        XCTAssertTrue(quad.isConvex)
        let emptyDesk = try XCTUnwrap(FakeCamera.frame(sheet: nil).cgImage)
        XCTAssertNil(DocumentDetector.detect(in: emptyDesk, orientation: .up), "an empty desk")

        let folder = DraftFolder.new(in: FileManager.default.temporaryDirectory.appendingPathComponent("desk-\(UUID().uuidString)", isDirectory: true))
        defer { folder.remove() }
        let draft = await ScanDraft(folder: folder)
        try await draft.add(frame)
        let pages = await draft.pages
        var page = try XCTUnwrap(pages.first)
        XCTAssertNotEqual(page.settings.quad, .full)
        let size = try page.rendered().size
        XCTAssertEqual(size.width / size.height, 760.0 / 1074, accuracy: 0.06, "straightened to the shape of the sheet")

        // turned and looked at otherwise, from the same original
        let found = page.settings
        page.settings.rotation = 1
        XCTAssertEqual(try page.rendered().size.width, size.height, accuracy: 2)
        let original = try page.picture()
        for filter in PageFilter.allCases {
            XCTAssertNotNil(PageRenderer.render(original, quad: found.quad, rotation: 0, filter: filter), filter.rawValue)
        }
        page.settings = ScanPage.Settings(quad: .full)
        XCTAssertEqual(try page.rendered().size.width, frame.size.width, accuracy: 2, "the whole photo")
        #endif
    }

    /// Vision refuses the picture (this one is too small, on a full iPhone it may be any): there is no suggestion then, and the scan goes on.
    func testAPictureVisionCannotReadHasNoTitle() async {
        let title = await TitleSuggestion.suggest(from: TestPicture.image(CGSize(width: 1, height: 1)))
        XCTAssertNil(title)
    }

    func testAPhotoTakenSidewaysIsMadeUpright() throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 300)).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
        }
        let sideways = UIImage(cgImage: try XCTUnwrap(image.cgImage), scale: 1, orientation: .right)
        let upright = PageRenderer.upright(sideways, maxSide: 3000)
        XCTAssertEqual(upright.imageOrientation, .up)
        XCTAssertEqual(upright.size.width, sideways.size.width, accuracy: 1)
        XCTAssertEqual(upright.size.height, sideways.size.height, accuracy: 1)
    }
}
