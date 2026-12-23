import UIKit
import XCTest
@testable import MatPaper

/// The label scanner: the number of a label read as MatPaper's `ParseAsnLoosely`, the codes found by Vision, and what the scanner shows and waits for.
@MainActor
final class LabelReaderTests: XCTestCase {
    func testTheNumberOfALabelIsReadAsMatPaperReadsIt() {
        XCTAssertEqual(ArchiveLabel.number(in: "ASN00017", ranges: [NumberRange(prefix: "ASN")]), ArchiveNumber("ASN", 17))
        XCTAssertEqual(ArchiveLabel.number(in: "asn 17", ranges: [NumberRange(prefix: "ASN")]), ArchiveNumber("ASN", 17))
        XCTAssertEqual(ArchiveLabel.number(in: "ASN-17", ranges: [NumberRange(prefix: "ASN")]), ArchiveNumber("ASN", 17))
        XCTAssertEqual(ArchiveLabel.number(in: " ASN:00117 ", ranges: [NumberRange(prefix: "ASN")]), ArchiveNumber("ASN", 117))
        // a bare number, the default letters after the letters were changed
        XCTAssertEqual(ArchiveLabel.number(in: "00017", ranges: [NumberRange(prefix: "ARCH")]), ArchiveNumber(nil, 17))
        XCTAssertEqual(ArchiveLabel.number(in: "ARCH 5", ranges: [NumberRange(prefix: "ARCH")]), ArchiveNumber("ARCH", 5))
        XCTAssertEqual(ArchiveLabel.number(in: "ASN00005", ranges: [NumberRange(prefix: "ARCH")]), ArchiveNumber(nil, 5))
        XCTAssertEqual(ArchiveLabel.number(in: "ASN 1", ranges: []), ArchiveNumber(nil, 1))
        // no number
        XCTAssertNil(ArchiveLabel.number(in: "PATCHT", ranges: [NumberRange(prefix: "ASN")]))
        XCTAssertNil(ArchiveLabel.number(in: "https://example.com/17", ranges: [NumberRange(prefix: "ASN")]))
        XCTAssertNil(ArchiveLabel.number(in: "ASN 0", ranges: [NumberRange(prefix: "ASN")]))
        XCTAssertNil(ArchiveLabel.number(in: "", ranges: [NumberRange(prefix: "ASN")]))
    }

    func testALabelSaysItsNumberRange() {
        let ranges = [NumberRange(prefix: "ASN"), NumberRange(prefix: "RE", name: "Rechnungen", digits: 4)]
        XCTAssertEqual(ArchiveLabel.number(in: "re0017", ranges: ranges), ArchiveNumber("RE", 17))
        XCTAssertEqual(ArchiveLabel.number(in: "ASN00017", ranges: ranges), ArchiveNumber("ASN", 17))
        XCTAssertEqual(ArchiveLabel.number(in: "17", ranges: ranges), ArchiveNumber(nil, 17))
        XCTAssertNil(ArchiveLabel.number(in: "KV17", ranges: ranges), "letters no range has")
        XCTAssertEqual(ArchiveNumber("RE", 17).text(in: ranges), "RE 0017")
        XCTAssertEqual(ArchiveNumber(nil, 17).text(in: ranges), "ASN 00017")
        XCTAssertTrue(ArchiveNumber("re", 17).matches(ArchiveNumber("RE", 17)))
        XCTAssertFalse(ArchiveNumber("ASN", 17).matches(ArchiveNumber("RE", 17)))
        XCTAssertTrue(ArchiveNumber(nil, 17).matches(ArchiveNumber("RE", 17)))
    }

    func testABareNumberShowsTheRangeOfTheDocumentFound() async throws {
        let invoice = PaperDocument(id: 4, title: "Rechnung", review: "reviewed", archiveSerialNumber: 17, archiveNumberPrefix: "RE")
        let reader = LabelReader(ranges: [NumberRange(prefix: "ASN"), NumberRange(prefix: "RE")]) { _ in invoice }
        reader.observe([FoundCode(payload: "00017", box: .zero)])
        try await settle { reader.result == .found(ArchiveNumber("RE", 17), invoice) }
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
        var asked: [ArchiveNumber] = []
        let reader = LabelReader(ranges: [NumberRange(prefix: "ASN")]) { number in
            asked.append(number)
            return number.number == 3 ? document : nil
        }
        let label = FoundCode(payload: "ASN00003", box: CGRect(x: 0.6, y: 0.1, width: 0.2, height: 0.15))
        reader.observe([label])
        XCTAssertEqual(reader.result, .looking(ArchiveNumber("ASN", 3)))
        try await settle { reader.result == .found(ArchiveNumber("ASN", 3), document) }

        // it waits: the same label, another one – nothing changes until "Nochmal scannen"
        reader.observe([label, FoundCode(payload: "ASN00004", box: .zero)])
        XCTAssertEqual(reader.result, .found(ArchiveNumber("ASN", 3), document))
        XCTAssertEqual(asked, [ArchiveNumber("ASN", 3)])

        // turned down: the label still in the picture is not offered again, the other one is
        reader.again()
        reader.observe([label])
        XCTAssertNil(reader.result)
        reader.observe([label, FoundCode(payload: "ASN00004", box: .zero)])
        XCTAssertEqual(reader.result, .looking(ArchiveNumber("ASN", 4)))
        try await settle { reader.result == .missing(ArchiveNumber("ASN", 4)) }

        // once it left the picture, the label turned down may come again
        reader.again()
        reader.observe([])
        reader.observe([label])
        XCTAssertEqual(reader.result, .looking(ArchiveNumber("ASN", 3)))
    }

    func testACodeThatIsNoLabelIsSaidButNotLookedUp() {
        var asked = 0
        let reader = LabelReader(ranges: [NumberRange(prefix: "ASN")]) { _ in
            asked += 1
            return nil
        }
        reader.observe([FoundCode(payload: "https://example.com", box: .zero)])
        XCTAssertEqual(reader.result, .other("https://example.com"))
        // a label beside it wins at once
        reader.observe([FoundCode(payload: "https://example.com", box: .zero), FoundCode(payload: "ASN 7", box: .zero)])
        XCTAssertEqual(reader.result, .looking(ArchiveNumber("ASN", 7)))
        XCTAssertEqual(asked, 0, "asked only after the task ran")
    }

    /// Nobody waits for the answer any more: that is no error, and a label that stays in the picture is not looked up over and over.
    func testALookupThatWasBrokenOffSaysNothing() async throws {
        var asked = 0
        let reader = LabelReader(ranges: [NumberRange(prefix: "ASN")]) { _ in
            asked += 1
            throw URLError(.cancelled)
        }
        let label = FoundCode(payload: "ASN00003", box: .zero)
        reader.observe([label])
        try await settle { reader.result == nil }
        reader.observe([label])
        XCTAssertNil(reader.result)
        XCTAssertEqual(asked, 1)
    }

    func testALookupThatFailedSaysWhy() async throws {
        let reader = LabelReader(ranges: [NumberRange(prefix: "ASN")]) { _ in throw URLError(.timedOut) }
        reader.observe([FoundCode(payload: "ASN00003", box: .zero)])
        let text = try XCTUnwrap(ErrorText.of(URLError(.timedOut)))
        try await settle { reader.result == .failed(ArchiveNumber("ASN", 3), text) }
    }

    private func settle(_ done: () -> Bool) async throws {
        for _ in 0..<100 where !done() {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(done())
    }
}
