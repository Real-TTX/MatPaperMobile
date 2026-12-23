import MatKit
import XCTest
@testable import MatPaper

private let firmA = NameEntry(id: 1, name: "Firma A", documentCount: 3), firmB = NameEntry(id: 2, name: "Firma B", documentCount: 1)
private let tagA = Named(id: 31, name: "A-Steuer"), tagB = Named(id: 32, name: "B-Steuer"), house = Named(id: 3, name: "Haus")

/// For whom a document is, against a MatPaper that knows recipients – and one that does not.
@MainActor
final class RecipientTests: XCTestCase {
    private var stores: [PaperStore] = []

    override func tearDown() async throws { stores.forEach { $0.forget() } }

    private func letter(_ recipient: NameEntry? = nil, tags: [Named] = []) -> PaperDocument {
        PaperDocument(id: 1, title: "Brief", recipient: recipient?.named, tags: tags, review: "pending")
    }

    private func open(_ documents: [PaperDocument], recipients: [NameEntry]? = [firmA, firmB], presets: [Int64: [Named]] = [:]) async
        -> (store: PaperStore, server: StubServer, paper: StubPaper) {
        let server = StubServer(), paper = StubPaper(documents, recipients: recipients, presets: presets)
        server.answer = { try await paper.answer($0) }
        let store = PaperStore(connection: server.connection(), api: server.api)
        stores.append(store)
        await store.refresh()
        return (store, server, paper)
    }

    private func sent(_ server: StubServer) -> [[String: JSONValue]] { server.requests.filter { $0.method == "PATCH" }.map(\.fields) }

    func testTheListComesOnlyFromAMatPaperThatHasOne() async {
        let new = await open([letter(firmA)])
        XCTAssertEqual(new.store.recipients, [firmA, firmB])
        XCTAssertEqual(new.store.nameLists.recipients, [firmA, firmB])
        XCTAssertTrue(new.store.showsRecipient(of: letter()))
        XCTAssertEqual(ConnectionFeatures.recipients(new.store.connection.id), [firmA.named, firmB.named], "for the page before an upload")

        let old = await open([letter()], recipients: nil)
        XCTAssertEqual(old.store.recipients, [])
        XCTAssertTrue(old.server.asked("recipients").isEmpty)
        XCTAssertFalse(old.store.showsRecipient(of: letter()), "no page says a word about them")

        let empty = await open([letter()], recipients: [])
        XCTAssertFalse(empty.store.showsRecipient(of: letter()))
    }

    /// MatPaper takes a recipient as confirmed only when it is named.
    func testConfirmingNamesTheRecipient() async throws {
        let new = await open([letter(firmA)])
        _ = try await new.store.confirm(new.store.inbox[0])
        XCTAssertEqual(sent(new.server), [["review": .string("reviewed"), "recipient": .int(1)]])

        // recognised meanwhile, it would be taken away again
        let none = await open([letter()])
        _ = try await none.store.confirm(none.store.inbox[0])
        XCTAssertEqual(sent(none.server), [["review": .string("reviewed")]])

        // taken away by the person
        let cleared = await open([letter(firmA)])
        var change = DocumentChange()
        change.set("recipient", .null)
        _ = try await cleared.store.confirm(cleared.store.inbox[0], change)
        XCTAssertEqual(sent(cleared.server), [["review": .string("reviewed"), "recipient": .null]])

        let old = await open([letter()], recipients: nil)
        _ = try await old.store.confirm(old.store.inbox[0])
        XCTAssertEqual(sent(old.server), [["review": .string("reviewed")]])
    }

    /// Another recipient in the inbox: MatPaper puts in what is set up for it, and takes back what the one before had brought.
    func testAnotherRecipientBringsItsTags() async throws {
        let (store, server, _) = await open([letter(firmA, tags: [house, tagA])], presets: [1: [tagA], 2: [tagB]])
        let answer = try await store.setRecipient(2, of: store.inbox[0])
        XCTAssertEqual(sent(server), [["recipient": .int(2)]])
        XCTAssertEqual(answer.recipient, firmB.named)
        XCTAssertEqual(answer.tagList, [house, tagB])
        XCTAssertEqual(store.inbox.first?.tagList, [house, tagB], "the list has it too")

        let none = try await store.setRecipient(nil, of: answer)
        XCTAssertNil(none.recipient)
        XCTAssertEqual(none.tagList, [house])
    }

    func testARecipientThatIsGoneIsRefusedInWords() async throws {
        let (store, _, _) = await open([letter()])
        do {
            _ = try await store.setRecipient(9, of: store.inbox[0])
            XCTFail("MatPaper has no such recipient")
        } catch {
            XCTAssertEqual(ErrorText.of(error), "There is no recipient of that name.")
        }
        XCTAssertNil(store.inbox[0].recipient)
    }

    // MARK: - the draft

    func testTheDraftSendsARecipientLikeEveryField() {
        var draft = FilingDraft(letter(firmA))
        XCTAssertTrue(draft.changes.isEmpty)
        draft.recipient = 2
        XCTAssertEqual(draft.changes.fields, ["recipient": .int(2)])
        draft.recipient = nil
        XCTAssertEqual(draft.changes.fields, ["recipient": .null])
    }

    /// The person has taken a tag away and added two when they choose the recipient: that stays, and what it brings comes beside it.
    func testWhatARecipientBringsComesBesideTheInput() {
        let opened = FilingDraft(letter(firmA, tags: [house, tagA]))
        var draft = opened
        draft.title = "Bescheid"
        draft.tags = [.existing(tagA), .existing(Named(id: 8, name: "Eilig")), .new("Neu")]
        draft.recipient = 2
        let moved = draft.moved(from: opened, to: FilingDraft(letter(firmB, tags: [house, tagB])))
        XCTAssertEqual(moved.tags.map(\.name), ["B-Steuer", "Eilig", "Neu"])
        XCTAssertEqual(moved.recipient, 2)
        XCTAssertEqual(moved.changes.fields, ["title": .string("Bescheid"), "addTags": .array([.string("8"), .string("Neu")]), "removeTags": .array([.string("3")]),
                                              "createNames": .bool(true)])
    }

    // MARK: - the lists

    func testTheFilterAsksForRecipients() {
        var filter = DocumentFilter()
        XCTAssertTrue(filter.isEmpty)
        filter.add(.recipient, firmA.named)
        filter.add(.recipient, firmA.named)
        filter.withoutRecipient = true
        XCTAssertEqual(filter.activeCount, 1)
        XCTAssertEqual(filter.query(review: "any", web: false).filter { $0.name == "recipient" }.map(\.value), ["1", "none"])
    }

    func testWithoutTheServerTheFilterFindsTheSame() {
        let documents = [firmA, firmB, nil].enumerated().map { PaperDocument(id: Int64($0), title: "\($0)", recipient: $1?.named, review: "reviewed") }
        func found(_ recipients: [NameEntry], without: Bool = false) -> [Int64] {
            var filter = DocumentFilter()
            filter.recipients = recipients.map(\.named)
            filter.withoutRecipient = without
            return DocumentQuery.filtered(documents, filter).map(\.id)
        }
        XCTAssertEqual(found([]), [0, 1, 2])
        XCTAssertEqual(found([firmA]), [0])
        XCTAssertEqual(found([firmA, firmB]), [0, 1])
        XCTAssertEqual(found([], without: true), [2])
        XCTAssertEqual(found([firmB], without: true), [1, 2])
        var search = DocumentFilter()
        search.text = "firma b"
        XCTAssertEqual(DocumentQuery.filtered(documents, search).map(\.id), [1])
    }

    func testARecipientIsFoundByItsName() {
        let names = NameLists(isKnown: true, correspondents: [NameEntry(id: 1, name: "Firma A")], recipients: [firmA, firmB])
        XCTAssertEqual(NameMatch.find("firma", in: names).map(\.id).sorted(), ["correspondent-1", "recipient-1", "recipient-2"])
        XCTAssertEqual(DocumentFilter.only(.recipient, firmB.named).recipients, [firmB.named])
    }

    /// One that was deleted in the browser is offered as long as the document has it, or the choice would show nothing.
    func testTheChoiceHasTheRecipientOfTheDocument() {
        let gone = Named(id: 9, name: "Alte GmbH")
        XCTAssertEqual(RecipientPicker.choices([firmB.named, firmA.named], gone).map(\.name), ["Alte GmbH", "Firma A", "Firma B"])
        XCTAssertEqual(RecipientPicker.choices([firmB.named, firmA.named], firmA.named).map(\.name), ["Firma A", "Firma B"])
    }

    // MARK: - the reasons

    func testThePageKnowsWhy() async throws {
        let (store, _, paper) = await open([letter(firmA)])
        let reasons = #"[{"field": "recipient", "source": "marks", "kind": "vat", "value": "DE1", "unsure": true}]"#
        let known = try JSONDecoder().decode([FieldReason].self, from: Data(reasons.utf8))
        await paper.set([letter(firmA)], suggestions: Suggestions(correspondents: [], existingCorrespondent: nil, archiveSerialNumber: nil, reasons: known))
        let page = ShownDocument(store.inbox[0], store: store)
        XCTAssertNil(page.reasons.of(.recipient, in: page.document))
        await page.reload()
        XCTAssertEqual(page.reasons.of(.recipient, in: page.document)?.isUnsure, true)

        page.document = try await store.setRecipient(2, of: page.document)
        XCTAssertNil(page.reasons.of(.recipient, in: page.document), "the reason was the other one's")

        // confirmed: nothing is asked any more
        page.document = try await store.confirm(page.document)
        await page.reload()
        XCTAssertNil(page.reasons.of(.recipient, in: letter(firmA)))
    }
}

/// What the fields were recognised by, in the words of MatPaper in the browser.
final class FieldReasonTests: XCTestCase {
    private func reason(_ field: String = "correspondent", _ source: String, _ kind: String? = nil, _ value: String? = nil, unsure: Bool? = nil) -> FieldReason {
        FieldReason(field: field, source: source, kind: kind, value: value, unsure: unsure)
    }

    func testTheyAreReadAsMatPaperSendsThem() throws {
        let json = """
        { "correspondents": [], "existingCorrespondent": null, "archiveSerialNumber": null, "reasons": [
          { "field": "recipient", "source": "marks", "kind": "vat", "value": "DE123456789", "unsure": false, "confirmed": false, "count": null, "percent": null,
            "identifiers": [], "similarDocument": null, "recipient": null },
          { "field": "tag:12", "source": "preset", "kind": null, "value": null, "unsure": false, "confirmed": false, "recipient": { "id": 1, "name": "Firma A" } },
          { "field": "amount", "source": "learned", "kind": "similar", "unsure": true, "count": 4, "percent": 91, "identifiers": ["iban", "vat"],
            "similarDocument": { "id": 7, "name": "Strom" } } ] }
        """
        let reasons = try XCTUnwrap(try JSONDecoder().decode(Suggestions.self, from: Data(json.utf8)).reasons)
        XCTAssertEqual(reasons.map(\.field), ["recipient", "tag:12", "amount"])
        XCTAssertEqual(reasons[1].tagID, 12)
        XCTAssertEqual(reasons[1].recipient?.name, "Firma A")
        XCTAssertEqual(reasons.map(\.isUnsure), [false, false, true])

        let old = try JSONDecoder().decode(Suggestions.self, from: Data(#"{"correspondents": [], "existingCorrespondent": null, "archiveSerialNumber": null}"#.utf8))
        XCTAssertNil(old.reasons)
    }

    func testEachIsOneSentence() {
        var learned = reason("type", "learned", "similar")
        learned.count = 4
        learned.identifiers = ["iban", "vat", "iban", "colour"]
        var preset = reason("project", "preset")
        XCTAssertEqual(preset.text, String(localized: "Preset of the recipient"))
        preset.recipient = firmA.named
        let same = [String(localized: "IBAN"), String(localized: "VAT ID")].joined(separator: ", ")
        let table: [(FieldReason, String)] = [
            (preset, String(localized: "Preset of \("Firma A")")),
            (learned, String(localized: "As with \(4) confirmed documents") + " (" + String(localized: "same \(same)") + ")"),
            (reason("recipient", "marks", "vat", "DE1"), String(localized: "VAT ID \("DE1") found")),
            (reason("recipient", "marks", "iban"), String(localized: "IBAN found")),
            (reason("recipient", "text", "address"), String(localized: "Name and address in the address field")),
            (reason("recipient", "text", "sender"), String(localized: "Is the sender of this letter")),
            (reason("correspondent", "text", "sender"), String(localized: "This letter was written to them")),
            (reason("title", "text", "position", "Rechnung"), String(localized: "Subject line of the letter")),
            (reason("correspondent", "text", "position", "Stadtwerke"), String(localized: "At the top of the letter: \("Stadtwerke")")),
            (reason("correspondent", "ai", nil, "Netze AG"), String(localized: "Suggested by MatAi: \("Netze AG")")),
            // of a later MatPaper: said by the source
            (reason("correspondent", "einvoice", "peppol", "9930"), String(localized: "From the e-invoice")),
            (reason("correspondent", "stars", "moon"), String(localized: "Read from the text")),
        ]
        for (reason, text) in table { XCTAssertEqual(reason.text, text, "\(reason)") }
    }

    func testAGuessSaysSo() {
        let guess = reason("recipient", "text", "address", unsure: true)
        XCTAssertEqual(ReasonLine.sentence(guess), String(localized: "Please check: \(guess.text)"))
        XCTAssertTrue(reason("amount", "text", "label", unsure: true).isSaidAtOnce)
        XCTAssertFalse(reason("amount", "text", "label").isSaidAtOnce, "behind a tap")
        XCTAssertTrue(reason("tag:3", "preset").isSaidAtOnce)
    }

    /// What a person entered or has confirmed needs no reason, and a reason is none for another value.
    func testAReasonBelongsToItsValue() {
        var document = PaperDocument(id: 1, title: "Brief", correspondent: Named(id: 7, name: "Netze"), recipient: firmA.named, tags: [tagA, tagB, house],
                                     review: "pending")
        var confirmed = reason("title", "text", "position")
        confirmed.confirmed = true
        var ofA = reason("tag:31", "preset"), ofB = reason("tag:32", "preset")
        ofA.recipient = firmA.named
        ofB.recipient = firmA.named
        let reasons = DocumentReasons([reason("recipient", "marks", "vat"), reason("correspondent", "user"), confirmed, ofA, ofB, reason("tag:3", "learned", "similar"),
                                       reason("type", "text", "keyword")], about: document)
        XCTAssertNotNil(reasons.of(.recipient, in: document))
        XCTAssertNil(reasons.of(.correspondent, in: document))
        XCTAssertNil(reasons.of(.title, in: document))
        XCTAssertNil(reasons.of(.type, in: document), "there is no value")
        XCTAssertEqual(reasons.ofTags(in: document).map(\.about), ["A-Steuer, B-Steuer", "Haus"], "one line for what one recipient brought")

        document.recipient = firmB.named
        document.tags = [tagB]
        XCTAssertNil(reasons.of(.recipient, in: document))
        XCTAssertEqual(reasons.ofTags(in: document).map(\.about), ["B-Steuer"])
    }

    /// MatAi read a name nobody has yet: the field is empty, and the name stands in the reason.
    func testANameMatAiReadIsProposed() {
        let empty = PaperDocument(id: 1, title: "Brief", review: "pending")
        let reasons = DocumentReasons([reason("correspondent", "ai", "ai", "Netze AG")], about: empty)
        XCTAssertEqual(reasons.proposedCorrespondent(in: empty), "Netze AG")
        var filled = empty
        filled.correspondent = Named(id: 7, name: "Netze AG")
        XCTAssertNil(reasons.proposedCorrespondent(in: filled))
    }
}

/// The recipient chosen before an upload.
final class RecipientUploadTests: XCTestCase {
    private func queued(_ recipient: Named?) throws -> OutboxItem {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).pdf")
        try Data("%PDF-1.4 test".utf8).write(to: source)
        let item = try Outbox.add(file: source, fileName: "Brief.pdf", connectionID: "recipient-test", title: nil, recipient: recipient, move: true)
        addTeardownBlock { Outbox.remove(item.id) }
        return item
    }

    func testItGoesAlongWithTheFile() throws {
        let item = try queued(firmB.named)
        XCTAssertEqual(Outbox.items().first { $0.id == item.id }?.recipient, firmB.named, "it is in the queue on the disk")
        func body(_ item: OutboxItem) throws -> String { String(decoding: try Data(contentsOf: Outbox.writeBody(of: item, sendTitle: true).url), as: UTF8.self) }
        XCTAssertTrue(try body(item).contains("name=\"recipient\"\r\n\r\n2\r\n"))
        XCTAssertFalse(try body(try queued(nil)).contains("name=\"recipient\""), "MatPaper finds out")
    }

    /// Deleted in the browser while the scan waited: the document arrives all the same.
    func testARecipientThatIsGoneKeepsNothingBack() throws {
        let data = Data(#"{"errors": {"recipient": "There is no recipient \"2\"."}}"#.utf8)
        let outcome = try XCTUnwrap(Outbox.outcome(status: 400, data: data))
        XCTAssertTrue(outcome.refusesRecipient)
        var item = try queued(firmB.named)
        outcome.write(into: &item)
        XCTAssertNil(item.recipient)
        XCTAssertEqual(item.state, .waiting)
        XCTAssertNil(item.message)

        // it had none: then MatPaper means something else, and asking again would never end
        outcome.write(into: &item)
        XCTAssertEqual(item.state, .failed)
        XCTAssertEqual(Outbox.outcome(status: 400, data: Data(#"{"errors": {"file": "?"}}"#.utf8))?.refusesRecipient, false)
    }
}

/// The recipient in a library on a NAS: in the sidecar as MatPaper and MatPaper Desktop write it, and in a list of its own.
@MainActor
final class LibraryRecipientTests: XCTestCase {
    private var disk: FakeShare!
    private var store: NASStore!
    private var connection: Connection!

    override func setUp() async throws {
        disk = FakeShare()
        connection = Connection(id: "test-\(UUID().uuidString)", kind: .nas, name: "Ablage", server: "", accountName: nil, host: "nas.local", share: "Daten",
                                folder: "Ablage", user: "")
        store = open()
    }

    override func tearDown() async throws { store.forget() }

    private func open() -> NASStore {
        let disk = disk!
        return NASStore(connection: connection) { NASShare(account: $0, files: disk) }
    }

    private func put(_ name: String, recipient: String?, at date: Date = Date()) {
        let field = recipient.map { #", "recipient": "\#($0)""# } ?? ""
        disk.put("%PDF \(name)", "Ablage/2026/\(name).pdf", at: date)
        disk.put(#"{"version": 1, "title": "\#(name)", "reviewed": true, "contentHash": "\#(name)"\#(field)}"#, "Ablage/2026/\(name).pdf.matpaper.json", at: date)
    }

    func testTheRecipientsOfALibrary() async throws {
        put("Strom", recipient: "Firma A GmbH")
        put("Gas", recipient: "Privat")
        put("Alt", recipient: nil)
        disk.put(#"{"version": 1, "recipients": [{"name": "Firma A GmbH", "kind": "company", "otherNames": ["Firma A"]}, {"name": "Firma B GmbH"}]}"#,
                 "Ablage/" + LibraryLayout.recipients)
        await store.refresh()
        XCTAssertEqual(store.names.recipients.map(\.name).sorted(), ["Firma A GmbH", "Firma B GmbH", "Privat"], "one that only a document names is there too")
        XCTAssertEqual(store.names.recipients.first { $0.name == "Firma A GmbH" }?.documentCount, 1)
        XCTAssertEqual(ConnectionFeatures.recipients(connection.id).count, 3)

        let company = try XCTUnwrap(store.names.recipients.first { $0.name == "Firma A GmbH" })
        let found = await store.query(.only(.recipient, company.named), pending: false)
        XCTAssertEqual(found.map(\.title), ["Strom"])
        XCTAssertEqual(found.first?.recipient, company.named)

        // the list cannot be read now: what is known of it stays
        disk.refuse(.read, times: 1, .other) { $0.hasSuffix("recipients.json") }
        await store.refresh()
        XCTAssertEqual(store.names.recipients.count, 3)
    }

    func testASavedSearchForARecipient() async throws {
        put("Strom", recipient: "Firma A GmbH")
        put("Gas", recipient: "Privat")
        put("Alt", recipient: nil)
        for (name, filter) in [("Firma", #""recipient": "Firma A GmbH""#), ("Ohne", #""withoutRecipient": true"#), ("Weg", #""recipient": "Niemand""#)] {
            disk.put(#"{"id": "\#(name)", "name": "\#(name)", "scope": "all", "filter": {"text": "", "tags": [], \#(filter)}}"#,
                     "Ablage/\(LibraryLayout.searches)/\(name).json")
        }
        await store.refresh()
        for (name, titles) in [("Firma", ["Strom"]), ("Ohne", ["Alt"]), ("Weg", [])] {
            let search = try XCTUnwrap(store.searches.first { $0.name == name })
            let found = await store.query(store.filter(of: search), pending: false).map(\.title)
            XCTAssertEqual(found, titles, name)
        }
    }

    /// An older version of the app has read the sidecars without a word about the recipient: those that may have one are read once more, and only those.
    func testAnOlderStateIsReadOnceMoreWhereThereMayBeARecipient() async throws {
        let before = Date(timeIntervalSince1970: 1_790_000_000), after = Date(timeIntervalSince1970: 1_798_100_000)
        put("Alt", recipient: nil, at: before)
        put("Neu", recipient: "Privat", at: after)
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Libraries/\(connection.id)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func file(_ name: String, _ date: Date) -> String {
            let time = ISO8601DateFormatter().string(from: date)
            return """
            {"path": "2026/\(name).pdf", "size": 8, "modified": "\(time)", "sidecarModified": "\(time)",
             "meta": {"title": "\(name)", "reviewed": true, "contentHash": "\(name)", "tags": [], "isEInvoice": false}}
            """
        }
        let old = #"{"searches": [], "files": [\#(file("Alt", before)), \#(file("Neu", after))], "refreshed": "2026-12-24T05:00:00Z"}"#
        try Data(old.utf8).write(to: folder.appendingPathComponent("snapshot.json"))

        let store = open()
        XCTAssertEqual(store.documents.count, 2)
        disk.forgetReads()
        await store.refresh()
        XCTAssertEqual(disk.reads.filter { $0.hasSuffix(LibraryLayout.sidecarSuffix) }, ["Ablage/2026/Neu.pdf.matpaper.json"])
        XCTAssertEqual(store.documents.first { $0.title == "Neu" }?.recipient?.name, "Privat")

        disk.forgetReads()
        await store.refresh()
        XCTAssertEqual(disk.reads.filter { $0.hasSuffix(LibraryLayout.sidecarSuffix) }, [], "once")
    }

    func testAScanTakesTheRecipientAlong() throws {
        func sidecar(_ recipient: String?) throws -> LibraryMeta {
            try XCTUnwrap(LibraryMeta.parse(LibraryMeta.inboxSidecar(title: "Brief", recipient: recipient, originalFileName: "Scan.pdf", contentHash: "9f", token: "t",
                                                                     generator: "MatPaper iOS Test")))
        }
        XCTAssertEqual(try sidecar("Firma A GmbH").recipient, "Firma A GmbH")
        XCTAssertFalse(try sidecar("Firma A GmbH").reviewed)
        XCTAssertNil(try sidecar(nil).recipient)
        XCTAssertNil(try sidecar("  ").recipient)
    }
}
