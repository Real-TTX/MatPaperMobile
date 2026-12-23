import MatKit
import PDFKit
import XCTest
@testable import MatPaper

/// The contract with MatPaper (docs/API.md of MatPaper): what the app reads and what it sends.
final class PaperAPITests: XCTestCase {
    /// The example of `GET /documents` in MatPaper's docs/API.md.
    static let documentJSON = """
    { "id": 412, "title": "Stromabrechnung 2025", "date": "2025-03-14", "added": "2025-03-16T08:12:44Z", "modified": "2025-03-17T19:02:10Z",
      "correspondent": { "id": 7, "name": "Stadtwerke" }, "documentType": { "id": 1, "name": "Rechnung" }, "project": null,
      "tags": [ { "id": 3, "name": "Finanzamt", "color": "#c0392b" } ], "review": "reviewed", "archiveSerialNumber": 117,
      "fileName": "stadtwerke-2025.pdf", "contentType": "application/pdf", "fileSize": 182231, "pageCount": 2, "contentHash": "9f2c",
      "invoice": { "number": "2025-0815", "net": 100.00, "tax": 19.00, "gross": 119.00, "currency": "EUR", "dueDate": "2025-03-28",
                   "fromEInvoice": true, "hasXml": false, "sellerVatId": "DE123456789", "sellerIban": null, "buyerName": null, "buyerReference": null },
      "processing": "done", "storageLocation": { "id": 1, "name": "NAS Archiv" }, "owner": { "id": 2, "name": "Alice" },
      "isCommon": false, "canEdit": true, "isOwner": true, "deleted": false }
    """

    func testADocumentOfTheDocsIsReadWithEveryField() throws {
        let document = try JSONDecoder().decode(PaperDocument.self, from: Data(Self.documentJSON.utf8))
        XCTAssertEqual(document.id, 412)
        XCTAssertEqual(document.correspondent?.name, "Stadtwerke")
        XCTAssertEqual(document.tagList.first?.color, "#c0392b")
        XCTAssertEqual(document.invoice?.gross, Decimal(string: "119"))
        XCTAssertEqual(document.invoice?.currency, "EUR")
        XCTAssertEqual(document.archiveSerialNumber, 117)
        XCTAssertEqual(document.storageLocation?.name, "NAS Archiv")
        XCTAssertTrue(document.isPDF)
        XCTAssertFalse(document.isPending)
        XCTAssertEqual(document.day.map(PaperDate.text), "2025-03-14")
    }

    func testAnOlderMatPaperWithoutTheNewFieldsIsReadToo() throws {
        let old = #"{ "id": 5, "title": "Alt", "review": "pending", "tags": [] }"#
        let document = try JSONDecoder().decode(PaperDocument.self, from: Data(old.utf8))
        XCTAssertTrue(document.isPending)
        XCTAssertNil(document.processing)
        XCTAssertTrue(document.editable, "an older MatPaper says nothing: the server decides")
        XCTAssertFalse(document.isReading)
    }

    /// MatPaper's trash keeps the file of a document that was filed; one that still waits in the staging area is deleted for good.
    func testDeletingADocumentThatWasNeverFiledTakesItsFile() {
        var document = PaperDocument(id: 1, title: "Scan", review: "pending")
        XCTAssertTrue(document.losesFile, "an older MatPaper does not say it: the inbox")
        document.isStaged = false
        XCTAssertFalse(document.losesFile, "found by a storage search, its file is in the archive")
        document.isStaged = true
        XCTAssertTrue(document.losesFile)
        let filed = PaperDocument(id: 2, title: "Brief", review: "reviewed")
        XCTAssertFalse(filed.losesFile)
        XCTAssertNotEqual(DeleteText.question(document, canBlock: false), DeleteText.question(filed, canBlock: false))
    }

    /// The review offers to undo only what MatPaper can bring back.
    @MainActor
    func testOnlyWhatIsInTheBinCanBeBroughtBack() {
        let filed = PaperDocument(id: 2, title: "Brief", review: "reviewed")
        var staged = PaperDocument(id: 1, title: "Scan", review: "pending")
        staged.isStaged = true
        XCTAssertNotNil(ReviewNotice(.deleted(filed, blocked: false), place: 0).undo)
        XCTAssertNil(ReviewNotice(.deleted(staged, blocked: false), place: 0).undo)
        XCTAssertNil(ReviewNotice(.deleted(filed, blocked: true), place: 0).undo)
        XCTAssertNotNil(ReviewNotice(.ignored(staged), place: 0).undo)
    }

    /// MatPaper blocks a content by its checksum: a found file it has not read yet has none, and would only be deleted.
    func testAFoundFileIsBlockedOnlyOnceItWasRead() throws {
        let admin = try JSONDecoder().decode(PaperMe.self, from: Data(#"{"id": 1, "username": "a", "canWrite": true, "features": ["delete", "block"]}"#.utf8))
        let user = try JSONDecoder().decode(PaperMe.self, from: Data(#"{"id": 2, "username": "b", "canWrite": true, "features": ["delete"]}"#.utf8))
        let word = String(localized: "Delete and block")
        let table: [(isStaged: Bool?, hash: String?, canBlock: Bool)] = [
            (false, nil, false), (false, "", false), (false, "9f2c", true), (true, nil, true),
            // an older MatPaper does not say it
            (nil, nil, true),
        ]
        for (isStaged, hash, canBlock) in table {
            var document = PaperDocument(id: 1, title: "Scan", review: "pending")
            document.isStaged = isStaged
            document.contentHash = hash
            XCTAssertEqual(admin.mayBlock(document), canBlock, "\(document)")
            XCTAssertEqual(DeleteText.question(document, canBlock: admin.mayBlock(document)).contains(word), canBlock, "it promises what it does")
            XCTAssertFalse(user.mayBlock(document))
        }
    }

    func testMeSaysWhatTheKeyMayDo() throws {
        let json = """
        { "id": 2, "username": "alice", "displayName": "Alice", "role": "User", "isAdmin": false, "canWrite": true, "keyName": "MatPaper (iOS) · iPhone",
          "features": ["filing", "delete", "thumbnail", "inbox", "upload-filing", "web-view"],
          "archiveNumbers": { "enabled": true, "format": "ASN 00000", "prefix": "ASN", "digits": 5 } }
        """
        var me = try JSONDecoder().decode(PaperMe.self, from: Data(json.utf8))
        XCTAssertTrue(me.canFile)
        XCTAssertTrue(me.canDelete)
        XCTAssertFalse(me.canBlock)
        XCTAssertFalse(me.canShare)
        XCTAssertTrue(me.has(.uploadFiling))
        XCTAssertEqual(me.archiveText(ArchiveNumber(nil, 117)), "ASN 00117")
        XCTAssertFalse(me.has(.numberRanges))

        // several number ranges: each with its letters and digits
        let several = json.replacingOccurrences(of: "\"web-view\"", with: "\"web-view\", \"number-ranges\"").replacingOccurrences(of: "\"digits\": 5",
            with: "\"digits\": 5, \"ranges\": [ { \"prefix\": \"ASN\", \"name\": \"\", \"digits\": 5, \"format\": \"ASN 00000\" }, { \"prefix\": \"RE\", \"name\": \"Rechnungen\", \"digits\": 4, \"format\": \"RE 0000\" } ]")
        let ranges = try JSONDecoder().decode(PaperMe.self, from: Data(several.utf8))
        XCTAssertTrue(ranges.has(.numberRanges))
        XCTAssertEqual(ranges.numberRanges.map(\.title), ["ASN", "RE – Rechnungen"])
        XCTAssertEqual(ranges.archiveText(ArchiveNumber("RE", 117)), "RE 0117")
        XCTAssertEqual(me.name, "Alice")

        // a key that may only read files nothing, whatever the features say
        let readOnly = json.replacingOccurrences(of: "\"canWrite\": true", with: "\"canWrite\": false")
        me = try JSONDecoder().decode(PaperMe.self, from: Data(readOnly.utf8))
        XCTAssertFalse(me.canFile)
        XCTAssertFalse(me.canDelete)

        // an older MatPaper: no features, read-only here
        let older = try JSONDecoder().decode(PaperMe.self, from: Data(#"{ "id": 1, "username": "a", "canWrite": true }"#.utf8))
        XCTAssertFalse(older.canFile)
        XCTAssertFalse(older.hasInbox)
    }

    func testTheFilterAsksByIdsAndSendsOnlyWhatIsSet() {
        XCTAssertEqual(DocumentFilter().query(review: "archive", web: true).map(\.description), ["view=web", "review=archive"])

        var filter = DocumentFilter()
        filter.text = "  Strom  "
        filter.correspondents = [Named(id: 7, name: "Stadtwerke"), Named(id: 9, name: "Müller, Hans")]
        filter.type = Named(id: 1, name: "Rechnung")
        filter.tags = [Named(id: 3, name: "Finanzamt"), Named(id: 4, name: "Haus")]
        filter.allTags = true
        filter.project = Named(id: 2, name: "Haus")
        filter.from = PaperDate.day("2025-01-01")
        filter.to = PaperDate.day("2025-12-31")
        filter.sort = .amountDesc
        let query = filter.query(review: "pending", web: false).map(\.description)
        XCTAssertEqual(query, ["review=pending", "q=Strom", "correspondent=7", "correspondent=9", "type=1", "tag=3", "tag=4", "tagMatch=all",
                               "project=2", "from=2025-01-01", "to=2025-12-31", "sort=amount_desc"])
        XCTAssertEqual(filter.activeCount, 5)
    }

    func testPaperDaysAreTheDaysTheyName() {
        let day = PaperDate.day("2026-12-10")
        XCTAssertNotNil(day)
        XCTAssertEqual(day.map(PaperDate.text), "2026-12-10")
        XCTAssertEqual(PaperDate.day("2026-12-10T08:00:00Z").map(PaperDate.text), "2026-12-10")
        XCTAssertNil(PaperDate.day("bald"))
    }

    func testTheRefusalsOfMatPaperAreItsMessages() {
        let error = MatAPIError.from(status: 409, data: Data(#"{"errors": {"review": "Es ist kein Speicherort eingerichtet."}}"#.utf8))
        XCTAssertEqual(error.message, "Es ist kein Speicherort eingerichtet.")
        XCTAssertEqual(error.field, "review")
    }
}

/// The draft of the filing: one `PATCH` with only what changed.
final class FilingDraftTests: XCTestCase {
    private func document() throws -> PaperDocument {
        try JSONDecoder().decode(PaperDocument.self, from: Data(PaperAPITests.documentJSON.utf8))
    }

    func testNothingChangedSendsNothing() throws {
        let document = try document()
        XCTAssertTrue(FilingDraft(document).changes.isEmpty)
    }

    func testEveryFieldThatChangedAndOnlyThose() throws {
        let document = try document()
        var draft = FilingDraft(document)
        draft.title = "  Strom 2025 "
        draft.hasDate = false
        draft.correspondent = [.new("Stadtwerke Köln")]
        draft.type = []
        draft.project = [.existing(Named(id: 4, name: "Haus"))]
        draft.tags = [.existing(Named(id: 5, name: "Haus")), .new("Steuer 2025")]
        draft.archiveNumber = "ASN 00118"
        let fields = draft.changes.fields
        XCTAssertEqual(fields["title"], .string("Strom 2025"))
        XCTAssertEqual(fields["date"], .null)
        XCTAssertEqual(fields["correspondent"], .string("Stadtwerke Köln"))
        XCTAssertEqual(fields["type"], .null)
        XCTAssertEqual(fields["project"], .int(4))
        XCTAssertEqual(fields["addTags"], .array([.string("5"), .string("Steuer 2025")]), "MatPaper takes a tag by its name or its number, but only as a text")
        XCTAssertEqual(fields["removeTags"], .array([.string("3")]))
        XCTAssertEqual(fields["archiveSerialNumber"], .int(118))
        XCTAssertEqual(fields["createNames"], .bool(true))
        XCTAssertEqual(fields.count, 9)
    }

    func testANewDateAndNoArchiveNumber() throws {
        let document = try document()
        var draft = FilingDraft(document)
        draft.date = try XCTUnwrap(PaperDate.day("2025-04-01"))
        draft.archiveNumber = ""
        let fields = draft.changes.fields
        XCTAssertEqual(fields["date"], .string("2025-04-01"))
        XCTAssertEqual(fields["archiveSerialNumber"], .null)
        XCTAssertNil(fields["createNames"])
    }

    /// The document has changed while its editor is open: what the person typed stays, the rest is no change of theirs.
    func testADraftGoesOnWithANewerDocument() throws {
        let document = try document()
        let opened = FilingDraft(document)
        var draft = opened
        draft.title = "Strom"
        draft.tags = []
        draft.archiveNumber = "118"
        var newer = document
        newer.title = "Strom"
        newer.date = nil
        newer.correspondent = Named(id: 9, name: "Netze")
        let moved = draft.moved(from: opened, to: FilingDraft(newer))
        XCTAssertEqual(moved.changes.fields, ["removeTags": .array([.string("3")]), "archiveSerialNumber": .int(118)])
        XCTAssertEqual(moved.correspondent.map(\.name), ["Netze"])
        XCTAssertFalse(moved.hasDate)

        draft = opened
        draft.hasDate = false
        draft.correspondent = []
        let cleared = draft.moved(from: opened, to: FilingDraft(document))
        XCTAssertEqual(cleared.changes.fields, ["date": .null, "correspondent": .null])
    }

    func testTheNumberGoesWithItsRange() throws {
        let ranges = [NumberRange(prefix: "ASN"), NumberRange(prefix: "RE", name: "Rechnungen")]
        var document = try document()
        document.archiveNumberPrefix = "RE"
        var draft = FilingDraft(document, ranges: ranges)
        XCTAssertEqual(draft.numberRange, "RE")
        XCTAssertTrue(draft.changes.isEmpty)
        draft.archiveNumber = "118"
        XCTAssertEqual(draft.changes.fields, ["archiveSerialNumber": .int(118), "archiveNumberPrefix": .string("RE")])

        // the same number in another range is another number
        draft.archiveNumber = "117"
        draft.numberRange = "ASN"
        XCTAssertEqual(draft.changes.fields, ["archiveSerialNumber": .int(117), "archiveNumberPrefix": .string("ASN")])

        // without a number the range alone changes nothing; a new number starts in the default range
        document.archiveSerialNumber = nil
        document.archiveNumberPrefix = nil
        draft = FilingDraft(document, ranges: ranges)
        XCTAssertEqual(draft.numberRange, "ASN")
        draft.numberRange = "RE"
        XCTAssertTrue(draft.changes.isEmpty)
    }

    /// The label typed as it stands on the paper, or pasted whole: its letters say the range. Filed in the one that happened to be chosen, the paper would never be
    /// found by its label.
    func testTheLettersOfALabelChooseTheRange() throws {
        let ranges = [NumberRange(prefix: "ASN"), NumberRange(prefix: "RE", name: "Rechnungen")]
        var document = try document()
        document.archiveSerialNumber = nil
        for text in ["RE00017", "re 17", " RE-17", "RE:0017 "] {
            var draft = FilingDraft(document, ranges: ranges)
            XCTAssertEqual(draft.numberRange, "ASN")
            draft.archiveNumber = text
            XCTAssertEqual(draft.numberRange, "RE", text)
            XCTAssertEqual(draft.changes.fields, ["archiveSerialNumber": .int(17), "archiveNumberPrefix": .string("RE")], text)
        }

        var draft = FilingDraft(document, ranges: ranges)
        draft.archiveNumber = "RE00017"
        XCTAssertEqual(draft.archiveNumber, "00017", "the digits stay in the field")
        draft.numberRange = "ASN"
        XCTAssertEqual(draft.changes.fields["archiveNumberPrefix"], .string("ASN"), "the person chose another one after that")
        for text in ["XY17", "RE", "RE 0", "17a"] {
            draft.archiveNumber = text
            XCTAssertFalse(draft.isValid, text)
        }

        // letters of a range MatPaper has no longer: the document is still in it
        document.archiveSerialNumber = 17
        document.archiveNumberPrefix = "KV"
        draft = FilingDraft(document, ranges: ranges)
        draft.archiveNumber = "kv 18"
        XCTAssertEqual(draft.changes.fields, ["archiveSerialNumber": .int(18), "archiveNumberPrefix": .string("KV")])
    }

    /// An older MatPaper has one range with letters of its own, but takes only the number.
    func testAnOlderMatPaperGetsNoLetters() throws {
        var document = try document()
        document.archiveSerialNumber = nil
        for text in ["ARCH 5", "5", "ASN00005"] {
            var draft = FilingDraft(document, ranges: [NumberRange(prefix: "ARCH")], takesLetters: false)
            XCTAssertNil(draft.numberRange)
            draft.archiveNumber = text
            XCTAssertEqual(draft.changes.fields, ["archiveSerialNumber": .int(5)], text)
        }
    }

    func testAnArchiveNumberMustBeAWholeNumberFromOne() throws {
        var draft = FilingDraft(try document())
        draft.archiveNumber = "abc"
        XCTAssertFalse(draft.isValid)
        draft.archiveNumber = "0"
        XCTAssertFalse(draft.isValid)
        draft.archiveNumber = " 42 "
        XCTAssertTrue(draft.isValid)
        draft.title = "   "
        XCTAssertFalse(draft.isValid)
    }
}

/// The queue of uploads in the app group.
final class OutboxTests: XCTestCase {
    override func setUpWithError() throws {
        // the history counts the done items of every MatPaper: the test starts without any (the tour leaves some in the simulator)
        try Outbox.update { $0.removeAll { $0.connectionID == "outbox-test" || $0.state == .done } }
    }

    override func tearDown() {
        for item in Outbox.items() where item.connectionID == "outbox-test" {
            Outbox.remove(item.id)
        }
    }

    func testMatPapersAnswersBecomeTheStateOfAnItem() {
        let created = Outbox.outcome(status: 201, data: Data(#"{"documents": [{"name": "a.pdf", "status": "created", "id": 913}], "failed": []}"#.utf8))
        XCTAssertEqual(created?.state, .done)
        XCTAssertEqual(created?.result, "created")
        XCTAssertEqual(created?.documentID, 913)

        let duplicate = Outbox.outcome(status: 200, data: Data(#"{"documents": [{"name": "a.pdf", "status": "duplicate", "id": 7}], "failed": []}"#.utf8))
        XCTAssertEqual(duplicate?.result, "duplicate")

        let refused = Outbox.outcome(status: 400, data: Data(#"{"errors": {"file": "Diese Datei kann MatPaper nicht lesen."}}"#.utf8))
        XCTAssertEqual(refused?.state, .failed)
        XCTAssertEqual(refused?.message, "Diese Datei kann MatPaper nicht lesen.")

        let nothing = Outbox.outcome(status: 200, data: Data(#"{"documents": [], "failed": ["kaputt.pdf"]}"#.utf8))
        XCTAssertEqual(nothing?.state, .failed)

        XCTAssertNil(Outbox.outcome(status: 503, data: Data()), "later again")
        XCTAssertNil(Outbox.outcome(status: 429, data: Data()))
    }

    /// Anything may say 200 at an address – the sign-in page of a Wi-Fi, another device in the same network. The file leaves this iPhone only when MatPaper
    /// answered.
    func testOnlyAnAnswerOfMatPaperCountsAsArrived() {
        for (status, body) in [(200, "<html><body>Willkommen im WLAN</body></html>"), (201, ""), (200, "{}"), (200, #"{"ok": true}"#), (204, ""), (302, "")] {
            XCTAssertNil(Outbox.outcome(status: status, data: Data(body.utf8)), "\(status) \(body)")
            XCTAssertFalse((Outbox.delay(status: status, data: Data(body.utf8)) ?? "").isEmpty, "the queue says why it waits")
        }
        let other = Outbox.delay(status: 200, data: Data("<html>".utf8))
        XCTAssertNotEqual(other, Outbox.delay(status: 503, data: Data()), "a server with a problem is no other server")
    }

    /// An archive arrives as a whole, or it stays on this iPhone.
    func testAnArchiveCountsOnlyAsAWhole() {
        func outcome(_ documents: String, _ failed: String) -> Outbox.Outcome? {
            Outbox.outcome(status: 200, data: Data(#"{"documents": [\#(documents)], "failed": [\#(failed)]}"#.utf8))
        }
        let created = #"{"name": "a.pdf", "status": "created", "id": 11}"#
        let duplicate = #"{"name": "b.pdf", "status": "duplicate", "id": 7}"#

        let empty = outcome("", "")
        XCTAssertEqual(empty?.state, .failed, "nothing in it")
        XCTAssertEqual(empty?.message, String(localized: "The archive contains no documents."))

        let partly = outcome(created, #""c.pdf: damaged""#)
        XCTAssertEqual(partly?.state, .failed, "a part of it is missing")
        XCTAssertEqual(partly?.documentID, 11, "the part that arrived opens")
        XCTAssertEqual(partly?.message?.contains("c.pdf: damaged"), true, "what is missing is named")

        let nowhere = outcome(#"{"name": "a.pdf", "status": "nostorage"}"#, "")
        XCTAssertEqual(nowhere?.state, .failed, "MatPaper stored nothing")
        XCTAssertFalse((nowhere?.message ?? "").isEmpty)

        let later = outcome("\(created), " + #"{"name": "d.pdf", "status": "of a later version", "id": 12}"#, "")
        XCTAssertEqual(later?.state, .failed, "in doubt the file stays")
        XCTAssertEqual(later?.message?.contains("d.pdf"), true)
        XCTAssertEqual(outcome(#"{"name": "a.pdf", "status": "blocked"}"#, "")?.state, .done, "the person gave it up in MatPaper")

        let whole = outcome("\(duplicate), \(created)", "")
        XCTAssertEqual(whole?.state, .done)
        XCTAssertEqual(whole?.result, "created", "one of them is new")
        XCTAssertEqual(whole?.documentID, 11)
        XCTAssertNil(whole?.message)
    }

    func testASignedOutIPhoneKeepsTheFileForTheNextSignIn() {
        let refused = Outbox.outcome(status: 401, data: Data())
        XCTAssertEqual(refused?.state, .waiting, "nobody refused the document")
        XCTAssertEqual(refused?.needsSignIn, true)
        XCTAssertEqual(refused?.message, ErrorText.of(MatProblem.signedOut))
        XCTAssertEqual(Outbox.outcome(status: 400, data: Data())?.needsSignIn, false)
    }

    func testAFileGoesIntoTheQueueWithItsBodyAndLeavesItWhenDone() throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("brief.pdf")
        try Data("%PDF-1.4 test".utf8).write(to: source)
        let item = try Outbox.add(file: source, fileName: "Brief.pdf", connectionID: "outbox-test", title: "Brief vom Amt", move: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path), "moved into the outbox")
        XCTAssertTrue(FileManager.default.fileExists(atPath: Outbox.file(of: item).path))
        XCTAssertEqual(item.contentType, "application/pdf")
        XCTAssertEqual(item.bytes, 13)
        XCTAssertEqual(Outbox.items().first { $0.id == item.id }?.state, .waiting)

        let body = try Outbox.writeBody(of: item, sendTitle: true)
        let text = String(decoding: try Data(contentsOf: body.url), as: UTF8.self)
        XCTAssertTrue(body.contentType.hasPrefix("multipart/form-data; boundary="))
        XCTAssertTrue(text.contains("name=\"title\"\r\n\r\nBrief vom Amt\r\n"))
        XCTAssertTrue(text.contains("name=\"file\"; filename=\"Brief.pdf\""))
        XCTAssertTrue(text.contains("%PDF-1.4 test"))

        let withoutTitle = String(decoding: try Data(contentsOf: try Outbox.writeBody(of: item, sendTitle: false).url), as: UTF8.self)
        XCTAssertFalse(withoutTitle.contains("name=\"title\""), "an older MatPaper gets no title")

        Outbox.set(item.id) {
            $0.state = .done
            $0.documentID = 99
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: Outbox.file(of: item).path), "a done item keeps no file")
        XCTAssertEqual(Outbox.items().first { $0.id == item.id }?.documentID, 99)
        Outbox.remove(item.id)
        XCTAssertNil(Outbox.items().first { $0.id == item.id })
    }

    /// A file an iPhone or a Mac named itself has its umlauts in two pieces: nobody types them that way, and MatPaper would not find the document by its title.
    func testAnUmlautGoesToMatPaperInOnePiece() throws {
        let apart = "Mu\u{308}llgebu\u{308}hren 2026", whole = "M\u{FC}llgeb\u{FC}hren 2026"
        func letters(_ text: String?) -> [Unicode.Scalar] { text.map { Array($0.unicodeScalars) } ?? [] }
        XCTAssertNotEqual(letters(apart), letters(whole), "for Swift both texts are equal")

        let source = FileManager.default.temporaryDirectory.appendingPathComponent("umlaut.pdf")
        try Data("%PDF-1.4 test".utf8).write(to: source)
        var item = try Outbox.add(file: source, fileName: apart + ".pdf", connectionID: "outbox-test", title: apart, move: true)
        XCTAssertEqual(letters(item.title), letters(whole))
        XCTAssertEqual(letters(item.fileName), letters(whole + ".pdf"))

        // in the queue since an earlier version of the app
        item.title = apart
        item.fileName = apart + ".pdf"
        let body = try Data(contentsOf: Outbox.writeBody(of: item, sendTitle: true).url)
        XCTAssertNil(body.range(of: Data([0xCC, 0x88])), "the title")
        XCTAssertNotNil(body.range(of: Data("filename*=UTF-8''M%C3%BCllgeb%C3%BChren%202026.pdf".utf8)))
    }

    func testOnlyTheNewestDoneItemsStay() throws {
        try Outbox.update { list in
            for index in 0..<(Outbox.keepDone + 5) {
                var item = OutboxItem(id: "done-\(index)", connectionID: "outbox-test", fileName: "\(index).pdf", contentType: "application/pdf",
                                      title: nil, created: Date(timeIntervalSince1970: TimeInterval(index)))
                item.state = .done
                list.append(item)
            }
        }
        let done = Outbox.items().filter { $0.connectionID == "outbox-test" }
        XCTAssertEqual(done.count, Outbox.keepDone)
        XCTAssertNil(done.first { $0.id == "done-0" }, "the oldest went")
    }

    func testAScanIsNamedByItsTime() {
        let date = Calendar(identifier: .gregorian).date(from: DateComponents(timeZone: .current, year: 2026, month: 12, day: 10, hour: 14, minute: 32))!
        XCTAssertEqual(Outbox.scanName(date), "Scan 2026-12-10 14.32.pdf")
    }
}

/// The title read on the device and the PDF of a scan.
final class ScanTests: XCTestCase {
    func testTheTallestLineAtTheTopIsTheTitle() {
        let lines: [(text: String, height: CGFloat, top: CGFloat)] = [
            ("Stadtwerke Musterstadt", 0.03, 0.05),
            ("Jahresabrechnung Strom 2026", 0.045, 0.15),
            ("14.11.2026", 0.06, 0.1),
            ("info@stadtwerke.example", 0.05, 0.02),
            ("Seite 1 von 2 und noch sehr viel mehr Text der viel zu lang für einen Titel ist und weiter geht", 0.05, 0.2),
            ("Gesamtbetrag 412,80 €", 0.08, 0.8),
        ]
        XCTAssertEqual(TitleSuggestion.pick(lines), "Jahresabrechnung Strom 2026")
        XCTAssertNil(TitleSuggestion.pick([("12.03.2026", 0.05, 0.1)]))
    }

    func testVisionReadsTheTitleOfADrawnPage() async throws {
        #if DEBUG
        let title = await TitleSuggestion.suggest(from: FakeScan.images[0])
        XCTAssertEqual(title, "Gartenbau Grünfink")
        #endif
    }

    func testPagesBecomeOnePDFOfSmallPages() throws {
        #if DEBUG
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("scan-test.pdf")
        try ScanPDF.make(FakeScan.images, to: url)
        let pdf = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertEqual(pdf.pageCount, 2)
        let size = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64)
        XCTAssertLessThan(size, 1_500_000)
        try? FileManager.default.removeItem(at: url)
        #endif
    }

    /// Rather no PDF than one without its second page: that would only be missed once the paper is gone.
    func testAPageThatCannotBeDrawnStopsThePDF() throws {
        let page = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 60)).image { $0.fill(CGRect(x: 0, y: 0, width: 40, height: 60)) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).pdf")
        XCTAssertThrowsError(try ScanPDF.make([page, UIImage(), page], to: url)) { error in
            XCTAssertEqual(error as? ScanPDF.MissingPage, ScanPDF.MissingPage(number: 2))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertThrowsError(try ScanPDF.make([UIImage](), to: url), "nothing is no document")
    }
}

/// The list offline: the newest documents kept, filtered on the device.
final class OfflineFilterTests: XCTestCase {
    private func doc(_ id: Int64, _ title: String, correspondent: Named? = nil, tags: [Named] = [], date: String? = nil) -> PaperDocument {
        PaperDocument(id: id, title: title, date: date, correspondent: correspondent, tags: tags, review: "reviewed")
    }

    func testTextCorrespondentTagsAndDays() {
        let stadtwerke = Named(id: 1, name: "Stadtwerke")
        let haus = Named(id: 3, name: "Haus")
        let auto = Named(id: 4, name: "Auto")
        let documents = [
            doc(1, "Stromabrechnung 2026", correspondent: stadtwerke, tags: [haus], date: "2026-11-14"),
            doc(2, "Inspektion", tags: [auto], date: "2026-10-02"),
            doc(3, "Mietvertrag", tags: [haus, auto], date: "2024-03-01"),
        ]
        var filter = DocumentFilter()
        filter.text = "strom stadtwerke"
        XCTAssertEqual(DocumentQuery.filtered(documents, filter).map(\.id), [1])

        filter = DocumentFilter()
        filter.tags = [haus, auto]
        XCTAssertEqual(DocumentQuery.filtered(documents, filter).map(\.id), [1, 2, 3])
        filter.allTags = true
        XCTAssertEqual(DocumentQuery.filtered(documents, filter).map(\.id), [3])

        filter = DocumentFilter()
        filter.from = PaperDate.day("2026-01-01")
        filter.to = PaperDate.day("2026-10-02")
        XCTAssertEqual(DocumentQuery.filtered(documents, filter).map(\.id), [2])
    }
}
