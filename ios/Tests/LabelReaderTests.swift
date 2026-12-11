import UIKit
import XCTest
@testable import MatPaper

/// The label scanner: the number of a label read as MatPaper's `ParseAsnLoosely`, the codes found by Vision, and what the scanner shows and waits for.
@MainActor
final class LabelReaderTests: XCTestCase {
    func testTheNumberOfALabelIsReadAsMatPaperReadsIt() {
        XCTAssertEqual(ArchiveLabel.number(in: "ASN00017", prefix: "ASN"), 17)
        XCTAssertEqual(ArchiveLabel.number(in: "asn 17", prefix: "ASN"), 17)
        XCTAssertEqual(ArchiveLabel.number(in: "ASN-17", prefix: "ASN"), 17)
        XCTAssertEqual(ArchiveLabel.number(in: " ASN:00117 ", prefix: "ASN"), 117)
        // a bare number, the default letters after the letters were changed
        XCTAssertEqual(ArchiveLabel.number(in: "00017", prefix: "ARCH"), 17)
        XCTAssertEqual(ArchiveLabel.number(in: "ARCH 5", prefix: "ARCH"), 5)
        XCTAssertEqual(ArchiveLabel.number(in: "ASN00005", prefix: "ARCH"), 5)
        XCTAssertEqual(ArchiveLabel.number(in: "ASN 1", prefix: nil), 1)
        // no number
        XCTAssertNil(ArchiveLabel.number(in: "PATCHT", prefix: "ASN"))
        XCTAssertNil(ArchiveLabel.number(in: "https://example.com/17", prefix: "ASN"))
        XCTAssertNil(ArchiveLabel.number(in: "ASN 0", prefix: "ASN"))
        XCTAssertNil(ArchiveLabel.number(in: "", prefix: "ASN"))
    }

    func testVisionFindsTheQRCodeOfALabel() throws {
        #if DEBUG
        let frame = try XCTUnwrap(FakeCamera.labelFrame().cgImage)
        let codes = LabelDetector.detect(in: frame, orientation: .up)
        let code = try XCTUnwrap(codes.first)
        XCTAssertEqual(code.payload, "ASN00003")
        // the label lies at the top right of the sheet
        XCTAssertGreaterThan(code.box.midX, 0.5)
        XCTAssertLessThan(code.box.midY, 0.5)
        #endif
    }

    func testALabelIsLookedUpShownAndWaitsUntilItIsTurnedDown() async throws {
        let document = PaperDocument(id: 9, title: "Stromabrechnung", date: "2026-01-02", added: "2026-12-01T10:00:00.000Z", review: "reviewed",
                                     archiveSerialNumber: 3)
        var asked: [Int64] = []
        let reader = LabelReader(prefix: "ASN") { number in
            asked.append(number)
            return number == 3 ? document : nil
        }
        let label = FoundCode(payload: "ASN00003", box: CGRect(x: 0.6, y: 0.1, width: 0.2, height: 0.15))
        reader.observe([label])
        XCTAssertEqual(reader.result, .looking(3))
        try await settle { reader.result == .found(3, document) }

        // it waits: the same label, another one – nothing changes until "Nochmal scannen"
        reader.observe([label, FoundCode(payload: "ASN00004", box: .zero)])
        XCTAssertEqual(reader.result, .found(3, document))
        XCTAssertEqual(asked, [3])

        // turned down: the label still in the picture is not offered again, the other one is
        reader.again()
        reader.observe([label])
        XCTAssertNil(reader.result)
        reader.observe([label, FoundCode(payload: "ASN00004", box: .zero)])
        XCTAssertEqual(reader.result, .looking(4))
        try await settle { reader.result == .missing(4) }

        // once it left the picture, the label turned down may come again
        reader.again()
        reader.observe([])
        reader.observe([label])
        XCTAssertEqual(reader.result, .looking(3))
    }

    func testACodeThatIsNoLabelIsSaidButNotLookedUp() {
        var asked = 0
        let reader = LabelReader(prefix: "ASN") { _ in
            asked += 1
            return nil
        }
        reader.observe([FoundCode(payload: "https://example.com", box: .zero)])
        XCTAssertEqual(reader.result, .other("https://example.com"))
        // a label beside it wins at once
        reader.observe([FoundCode(payload: "https://example.com", box: .zero), FoundCode(payload: "ASN 7", box: .zero)])
        XCTAssertEqual(reader.result, .looking(7))
        XCTAssertEqual(asked, 0, "asked only after the task ran")
    }

    private func settle(_ done: () -> Bool) async throws {
        for _ in 0..<100 where !done() {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(done())
    }
}
