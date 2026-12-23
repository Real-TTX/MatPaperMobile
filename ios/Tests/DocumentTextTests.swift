import XCTest
@testable import MatPaper

/// What the page of a document says about its file and its text: nothing that does not happen, and no text missing that only nobody has read yet.
final class DocumentTextTests: XCTestCase {
    func testAMissingTextSaysWhy() {
        XCTAssertEqual(DocumentText.recognised("Rechnung", processing: "running"), "Rechnung")
        let nothing = DocumentText.recognised("", processing: "done")
        XCTAssertEqual(DocumentText.recognised("", processing: nil), nothing, "an older MatPaper does not say it")
        for state in ["queued", "running"] { XCTAssertEqual(DocumentText.recognised("", processing: state), DocumentText.reading) }
        XCTAssertEqual(DocumentText.recognised("", processing: "deferred"), DocumentText.unread)
        let failed = DocumentText.recognised("", processing: "failed")
        XCTAssertEqual(Set([nothing, DocumentText.reading, DocumentText.unread, failed]).count, 4)
    }

    /// Confirmed, a found file stays where it is; an upload is filed and named.
    func testWhereTheFileGoes() {
        var found = PaperDocument(id: 1, title: "Fund", review: "pending")
        found.isStaged = false
        var upload = found
        upload.isStaged = true
        let older = PaperDocument(id: 2, title: "Scan", review: "pending")
        XCTAssertEqual(DocumentText.confirming(older), DocumentText.confirming(upload))
        XCTAssertEqual(DocumentText.location(older), DocumentText.location(upload))
        XCTAssertNotEqual(DocumentText.confirming(found), DocumentText.confirming(upload))
        XCTAssertNotEqual(DocumentText.location(found), DocumentText.location(upload))
        var filed = found
        filed.review = "reviewed"
        XCTAssertEqual(Set([found, upload, filed].map(DocumentText.location)).count, 3)
    }

    /// An amount put right by hand is lost with it, and this app has no field to put it right again.
    func testTheQuestionBeforeAnAnalysisNamesWhatIsReplaced() {
        let question = DocumentText.analyzing
        XCTAssertTrue(["amounts", "Beträge"].contains(where: question.contains), question)
        XCTAssertTrue(["replaces what", "also replaces", "ersetzt auch"].contains(where: question.contains), question)
    }
}
