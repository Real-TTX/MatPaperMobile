import MatKit
import XCTest
@testable import MatPaper

/// The lists of a MatPaper while somebody works with them: what was decided here stays decided, whatever was on its way meanwhile.
@MainActor
final class PaperStoreTests: XCTestCase {
    private let letter = PaperDocument(id: 1, title: "Brief", review: "pending")
    private let bill = PaperDocument(id: 2, title: "Rechnung", review: "pending")
    private var server: StubServer!
    private var paper: StubPaper!
    private var store: PaperStore!

    override func setUp() async throws {
        server = StubServer()
        paper = StubPaper([letter, bill])
        server.answer = { [paper] in try await paper!.answer($0) }
        store = PaperStore(connection: server.connection(), api: server.api)
        await store.refresh()
        XCTAssertEqual(store.inbox.map(\.id), [1, 2])
    }

    override func tearDown() async throws { store.forget() }

    private var askedForTheInbox: Int { server.asked("documents").filter { $0["review"] == "pending" }.count }

    /// The inbox was on its way when the letter was confirmed: it says the letter still waits.
    func testADecisionOutlastsAnOlderAnswer() async throws {
        let ways: [(PaperStore) async -> Void] = [{ await $0.refresh() }, { await $0.refreshInbox() }]
        for refresh in ways {
            await paper.set([letter, bill])
            await store.refresh()
            XCTAssertEqual(store.inbox.map(\.id), [1, 2])

            let gate = Gate()
            server.answer = { [paper] request in
                let answer = try await paper!.answer(request)
                if request.path == "documents" { await gate.pass() }
                return answer
            }
            let before = askedForTheInbox
            let refreshing = Task { await refresh(store) }
            try await until("MatPaper is asked") { askedForTheInbox > before }
            var filed = letter
            filed.review = "reviewed"
            await paper.set([filed, bill])
            store.take(filed)
            await gate.open()
            await refreshing.value

            XCTAssertEqual(store.inbox.map(\.id), [2])
            XCTAssertEqual(askedForTheInbox, before + 2, "once more after the decision")
            XCTAssertEqual(store.status, .idle)
        }
    }

    /// Filed with a correspondent that was not there before, while MatPaper still hands out its names from before that.
    func testANewNameOutlastsAnOlderAnswer() async throws {
        let gate = Gate()
        let made = NameEntry(id: 7, name: "Stadtwerke")
        let before = server.asked("correspondents").count
        server.answer = { [server, paper] request in
            if request.path == "correspondents" { return try .json(server!.asked(request.path).count == before + 1 ? [] : [made]) }
            if request.method == "GET", request.path == "documents" { await gate.pass() }
            return try await paper!.answer(request)
        }
        let refreshing = Task { await store.refresh() }
        try await until("MatPaper is asked") { server.asked("correspondents").count > before }

        var change = DocumentChange()
        change.set("correspondent", .string(made.name))
        change.set("createNames", .bool(true))
        _ = try await store.change(letter, change)
        XCTAssertEqual(store.correspondents, [made])
        await gate.open()
        await refreshing.value
        XCTAssertEqual(store.correspondents, [made])
    }

    /// Somebody works through the inbox faster than MatPaper answers.
    func testTheListsOfTheAppStayWhenItIsAlwaysAhead() async throws {
        let before = askedForTheInbox
        server.answer = { [paper, store] request in
            await MainActor.run { store!.dropped(1) }
            return try await paper!.answer(request)
        }
        await store.refreshInbox()
        XCTAssertEqual(askedForTheInbox, before + 3)
        XCTAssertEqual(store.inbox.map(\.id), [2])
        XCTAssertEqual(store.status, .idle)
    }

    /// The inbox was left before MatPaper answered: that is no error.
    func testAPageThatWasLeftSaysNothing() async throws {
        let gate = Gate()
        server.answer = { _ in
            await gate.pass()
            return .missing
        }
        let before = askedForTheInbox
        let page = Task { await store.refreshInbox() }
        try await until("MatPaper is asked") { askedForTheInbox > before }
        page.cancel()
        await page.value
        XCTAssertEqual(store.status, .idle)
        XCTAssertEqual(store.inbox.map(\.id), [1, 2])
        await gate.open()
    }

    /// The pictures that could not be had without network are asked for again once MatPaper is back.
    func testThePicturesComeOnceMatPaperIsBack() async throws {
        let round = store.pictureRound
        server.answer = { _ in throw URLError(.notConnectedToInternet) }
        await store.refresh()
        XCTAssertTrue(store.isOffline)
        XCTAssertEqual(store.inbox.map(\.id), [1, 2], "the last state")
        XCTAssertEqual(store.pictureRound, round)

        server.answer = { [paper] in try await paper!.answer($0) }
        await store.refreshInbox()
        XCTAssertEqual(store.status, .idle)
        XCTAssertEqual(store.pictureRound, round + 1)
        await store.refresh()
        XCTAssertEqual(store.pictureRound, round + 1, "nothing was missing")
    }

    /// MatPaper read the document while it was being edited here: what it entered is none of the person's changes.
    func testOnlyWhatThePersonChangedGoesToMatPaper() async throws {
        var draft = FilingDraft(letter)
        var read = letter
        read.title = "Stromabrechnung 2026"
        read.date = "2026-11-30"
        read.correspondent = Named(id: 7, name: "Stadtwerke")
        store.take(read)
        server.answer = { [read] _ in try .json(read) }

        draft.tags = [.existing(Named(id: 5, name: "Haus"))]
        _ = try await store.change(try XCTUnwrap(store.cached(1)), draft.changes)
        let request = try XCTUnwrap(server.requests.last)
        XCTAssertEqual(request.method, "PATCH")
        XCTAssertEqual(request.fields, ["addTags": .array([.string("5")])])
    }

    // MARK: - filing

    /// A file a storage search has found lies in its location already. It stays there as it is, unless the person has it filed anew; a location without that
    /// would do nothing in MatPaper.
    func testAFoundFileStaysWhereItIs() async throws {
        var found = letter
        found.isStaged = false
        _ = try await store.confirm(found, location: 2)
        XCTAssertEqual(server.requests.last?.fields, ["review": .string("reviewed"), "filingMode": .string("keep")])
        _ = try await store.confirm(found, location: 2, refile: true)
        XCTAssertEqual(server.requests.last?.fields, ["review": .string("reviewed"), "filingMode": .string("refile"), "storageLocation": .int(2)])

        // an upload is filed in any case; an older MatPaper does not say what it is
        for isStaged in [true, nil] as [Bool?] {
            var upload = bill
            upload.isStaged = isStaged
            _ = try await store.confirm(upload, location: 2)
            XCTAssertEqual(server.requests.last?.fields, ["review": .string("reviewed"), "storageLocation": .int(2)])
            _ = try await store.confirm(upload)
            XCTAssertEqual(server.requests.last?.fields, ["review": .string("reviewed")])
        }
    }

    /// MatPaper saves the fields before it files the document. It refuses that – and the new title is in it all the same.
    func testARefusedFilingIsReadAnew() async throws {
        let opened = FilingDraft(letter)
        var draft = opened
        draft.title = "Stromabrechnung 2026"
        var saved = letter
        saved.title = draft.title
        server.answer = { [saved] request in
            guard request.method == "PATCH" else { return try .json(saved) }
            return .json(#"{"errors": {"review": "Der Speicherort ist nicht erreichbar."}}"#, status: 409)
        }
        do {
            _ = try await store.confirm(letter, draft.changes)
            XCTFail("filed")
        } catch {
            XCTAssertEqual((error as? MatAPIError)?.field, "review")
        }
        let answer = await store.reread(letter, after: draft.changes)
        let fresh = try XCTUnwrap(answer)
        XCTAssertEqual(store.inbox.map(\.title), ["Stromabrechnung 2026", "Rechnung"], "it still waits")

        // the same title again is no change any more, the one from before is
        draft = draft.moved(from: opened, to: FilingDraft(fresh))
        XCTAssertTrue(draft.changes.isEmpty)
        draft.title = letter.title
        XCTAssertEqual(draft.changes.fields, ["title": .string("Brief")])

        server.answer = { _ in throw URLError(.notConnectedToInternet) }
        let nothing = await store.reread(letter, after: draft.changes)
        XCTAssertNil(nothing)
        XCTAssertEqual(store.inbox.map(\.title), ["Stromabrechnung 2026", "Rechnung"])
    }

    /// MatPaper leaves a found file unread until somebody asks for it.
    func testAFoundFileIsReadOnDemand() async throws {
        var found = letter
        found.isStaged = false
        found.processing = "deferred"
        XCTAssertTrue(found.isUnread)
        XCTAssertFalse(found.isReading, "nobody waits for that")
        await paper.set([found, bill])
        await store.refresh()
        var queued = found
        queued.processing = "queued"
        server.answer = { [queued] request in
            guard request.method == "POST", request.path == "documents/1/process" else { return .missing }
            return try .json(queued)
        }
        let answer = try await store.process(found)
        XCTAssertTrue(answer.isReading)
        XCTAssertEqual(store.inbox.map(\.isReading), [true, false], "the page and the list wait for it now")
    }

    /// The page is closed while MatPaper still makes the link: no sheet will ever come, and with it nobody who would say how it ended.
    func testALinkForAPageThatIsClosedIsWithdrawn() async throws {
        let gate = Gate()
        server.answer = { request in
            guard request.method == "POST" else { return StubServer.Answer(status: 204) }
            await gate.pass()
            return .json(#"{"id": 8, "url": "https://paper.test/s/8"}"#)
        }
        func withdrawn() -> [String] { server.requests.filter { $0.method == "DELETE" }.map(\.path) }
        let page = ShownDocument(PaperDocument(id: 1, title: "Brief", review: "reviewed"), store: store)
        let late = Task { try await page.publicLink(until: Date()) }
        try await until("MatPaper is asked") { server.requests.last?.path == "documents/1/share-links" }
        page.isOpen = false
        await gate.open()
        let nothing = try await late.value
        XCTAssertNil(nothing)
        try await until("the link is withdrawn") { withdrawn() == ["share-links/8"] }

        page.isOpen = true
        let sharing = try await page.publicLink(until: Date())
        XCTAssertEqual(sharing?.link?.id, 8)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(withdrawn().count, 1, "the share sheet decides about this one")
    }

    /// An address nobody could open.
    func testALinkWithoutAnAddressIsWithdrawnAndSaid() async throws {
        server.answer = { request in request.method == "POST" ? .json(#"{"id": 9, "url": ""}"#) : StubServer.Answer(status: 204) }
        let page = ShownDocument(PaperDocument(id: 1, title: "Brief", review: "reviewed"), store: store)
        do {
            _ = try await page.publicLink(until: nil)
            XCTFail("nothing to share")
        } catch {
            XCTAssertNotNil(ErrorText.of(error))
        }
        try await until("the link is withdrawn") { server.requests.contains { $0.method == "DELETE" && $0.path == "share-links/9" } }
    }

    /// MatPaper makes a public link before anybody has chosen where it goes.
    func testALinkNobodyGotIsWithdrawn() async throws {
        server.answer = { request in request.method == "DELETE" ? StubServer.Answer(status: 204) : .missing }
        func link(_ id: Int64) -> ShareLink { ShareLink(id: id, url: "https://paper.test/s/\(id)", expires: nil, created: nil) }
        func withdrawn() -> [String] { server.requests.filter { $0.method == "DELETE" }.map(\.path) }
        store.sheetEnded(of: link(5), isChosen: true)
        // copied, and the sheet closed after that
        store.sheetEnded(of: link(5), isChosen: false)
        store.sheetEnded(of: link(6), isChosen: false)
        try await until("the link is withdrawn") { !withdrawn().isEmpty }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(withdrawn(), ["share-links/6"])
    }

    // MARK: - what an error says

    func testWhatAnErrorSaysAboutMatPaper() {
        store.fail(URLError(.cancelled))
        XCTAssertEqual(store.status, .idle, "the page was left")
        store.fail(CancellationError())
        XCTAssertEqual(store.status, .idle)
        store.fail(URLError(.timedOut))
        XCTAssertTrue(store.isOffline)
        store.fail(MatAPIError(status: 500, message: "Es ist kein Platz mehr frei."))
        XCTAssertEqual(store.status, .failed("Es ist kein Platz mehr frei."))
        store.fail(MatAPIError(status: 401, message: "Unauthorized"))
        XCTAssertEqual(store.status, .signedOut)
    }

    /// iOS started the app before the iPhone was unlocked for the first time: the key cannot be read yet, but nobody signed out.
    func testALockedIPhoneIsNotSignedOut() async throws {
        let store = PaperStore(connection: server.connection())
        defer { store.forget() }
        Connections.isKeychainLocked = true
        defer { Connections.isKeychainLocked = false }
        await store.refresh()
        XCTAssertFalse(store.isSignedOut)
        XCTAssertEqual(store.status, .idle)

        Connections.isKeychainLocked = false
        await store.refresh()
        XCTAssertTrue(store.isSignedOut, "there is no key")
        XCTAssertEqual(store.status, .signedOut)
    }

    /// The documents were left while MatPaper looked for them: that is no error.
    func testAListThatWasLeftSaysNothing() async throws {
        let query = DocumentQuery(store: store)
        let gate = Gate()
        server.answer = { _ in
            await gate.pass()
            return .missing
        }
        let before = server.asked("documents").count
        let page = Task { await query.reload() }
        try await until("MatPaper is asked") { server.asked("documents").count > before }
        page.cancel()
        await page.value
        XCTAssertNil(query.error)
        XCTAssertFalse(query.offline)
        XCTAssertFalse(query.loading)
        XCTAssertEqual(store.status, .idle)
        await gate.open()

        server.answer = { _ in .json("", status: 500) }
        await query.reload()
        XCTAssertEqual(query.error, ErrorText.of(MatAPIError.from(status: 500, data: Data())))
    }

    /// The next page does not come: the list says why, in words for people, and goes on where it was.
    func testAPageThatDoesNotComeIsSaid() async throws {
        let archive = (1...60).map { PaperDocument(id: $0, title: "Brief \($0)", review: "reviewed") }
        let answer: @Sendable (StubServer.Request) throws -> StubServer.Answer = { request in
            let first = 50 * ((Int(request.query["page"] ?? "") ?? 1) - 1)
            return try .json(DocumentPage(items: Array(archive.dropFirst(first).prefix(50)), total: archive.count, page: 1, pageSize: 50))
        }
        server.answer = answer
        let query = DocumentQuery(store: store)
        await query.reload()
        XCTAssertEqual(query.items.count, 50)

        server.answer = { _ in throw URLError(.timedOut) }
        await query.loadMore()
        XCTAssertEqual(query.endError, ErrorText.of(URLError(.timedOut)))
        XCTAssertEqual(query.items.count, 50)
        server.answer = answer
        await query.loadMore()
        XCTAssertNil(query.error)
        XCTAssertEqual(query.items.map(\.id), archive.map(\.id))

        // the whole list does not come: that stands above it, once
        server.answer = { _ in .json("", status: 500) }
        await query.reload()
        XCTAssertNotNil(query.error)
        XCTAssertNil(query.endError)
        XCTAssertEqual(query.items.count, 60)
    }

    /// The end of the list asks for the next page once. When the list is read anew meanwhile – a scan was filed –, or that page did not come, the new list brings it.
    func testTheNextPageComesWithTheListReadAnew() async throws {
        let archive = (1...60).map { PaperDocument(id: $0, title: "Brief \($0)", review: "reviewed") }
        let gate = Gate()
        let answer: @Sendable (StubServer.Request) async throws -> StubServer.Answer = { request in
            let page = Int(request.query["page"] ?? "") ?? 1
            if page == 2 { await gate.pass() }
            return try .json(DocumentPage(items: Array(archive.dropFirst(50 * (page - 1)).prefix(50)), total: archive.count, page: page, pageSize: 50))
        }
        server.answer = answer
        let query = DocumentQuery(store: store)
        await query.reload()
        let more = Task { await query.loadMore() }
        try await until("the next page is asked for") { server.asked("documents").last?["page"] == "2" }
        let anew = Task { await query.reload() }
        try await until("and once more behind the new list") { server.asked("documents").filter { $0["page"] == "2" }.count == 2 }
        await gate.open()
        await more.value
        await anew.value
        XCTAssertEqual(query.items.count, 60)
        XCTAssertFalse(query.loading)

        await query.reload()
        XCTAssertEqual(query.items.count, 50, "nobody has scrolled down again")
        server.answer = { _ in throw URLError(.timedOut) }
        await query.loadMore()
        XCTAssertNotNil(query.endError)
        server.answer = answer
        await query.reload()
        XCTAssertNil(query.endError)
        XCTAssertEqual(query.items.count, 60)
    }

    // MARK: - a connection that is removed

    private var kept: URL { PaperShelf.root.appendingPathComponent(store.connection.id) }

    /// The connection is removed while MatPaper still answers: nothing of it comes back onto this iPhone, where nobody would see it any more.
    func testARemovedConnectionLeavesNothingBehind() async throws {
        try await until("the lists are kept") { FileManager.default.fileExists(atPath: kept.path) }
        let gate = Gate()
        server.answer = { [paper] request in
            await gate.pass()
            return try await paper!.answer(request)
        }
        let before = server.requests.count
        let store = store!
        let everything = Task { await store.refresh() }
        let inbox = Task { await store.refreshInbox() }
        try await until("both are asked for") { server.requests.count >= before + 2 }
        store.forget()
        ConnectionFeatures.forget { $0 == store.connection.id }
        await gate.open()
        await everything.value
        await inbox.value
        // a page that is still there asks once more
        await store.refresh()
        store.take(bill)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertFalse(FileManager.default.fileExists(atPath: kept.path))
        XCTAssertNil(AppGroup.defaults.object(forKey: "features.\(store.connection.id)"))
    }

    func testAFileOnItsWayIsNotKeptOnceTheConnectionIsRemoved() async throws {
        let picture = try XCTUnwrap(TestPicture.image().pngData())
        let gate = Gate()
        server.answer = { [paper] request in
            if request.path == "me" { return .json(#"{"id": 1, "username": "a", "canWrite": true, "features": ["inbox", "thumbnail"]}"#) }
            guard request.path.hasPrefix("documents/1/") else { return try await paper!.answer(request) }
            if request.path.hasSuffix("/file") { await gate.pass() }
            return StubServer.Answer(body: picture)
        }
        await store.refresh()
        let store = store!, letter = letter, id = store.connection.id
        func pictures() -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: Thumbnails.root.path)) ?? []).filter { $0.hasPrefix(id) }
        }
        let shown = await store.thumbnail(of: letter)
        XCTAssertNotNil(shown)
        XCTAssertEqual(pictures().count, 1)

        let opening = Task { try await store.file(of: letter) }
        try await until("the file is on its way") { !server.asked("documents/1/file").isEmpty }
        store.forget()
        await gate.open()
        do {
            _ = try await opening.value
            XCTFail("kept")
        } catch {
            XCTAssertTrue(error.isMatCancelled, "\(error)")
        }
        let again = await store.thumbnail(of: letter)
        XCTAssertNil(again)
        XCTAssertEqual(pictures(), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: FileCache.root.appendingPathComponent(id).path))
    }

    /// Each state of the lists goes onto the disk in a task of its own, and those may overtake each other.
    func testTheNewestStateIsTheOneThatStays() async {
        func state(_ total: Int) -> PaperStore.Snapshot {
            var state = PaperStore.Snapshot()
            state.archiveTotal = total
            return state
        }
        let shelf = PaperShelf("test-\(UUID().uuidString)")
        await shelf.keep(state(2), number: 2)
        await shelf.keep(state(1), number: 1)
        XCTAssertEqual(shelf.snapshot()?.archiveTotal, 2)
        await shelf.keep(state(3), number: 3)
        XCTAssertEqual(shelf.snapshot()?.archiveTotal, 3)
        await shelf.clear()
        await shelf.keep(state(4), number: 4)
        XCTAssertNil(shelf.snapshot())
    }

    // MARK: - the document of a label

    /// An archive as MatPaper hands it out for a number looked for (`sort=asn`): range by range, and then what only has the number in its text.
    private func answer(_ archive: [PaperDocument], ranges: [NumberRange]? = nil) {
        let numbers = PaperMe.ArchiveNumbers(enabled: true, format: nil, prefix: "ASN", digits: 5, ranges: ranges)
        let me = PaperMe(id: 1, username: "a", displayName: nil, role: nil, isAdmin: nil, canWrite: true, keyName: nil,
                         features: ranges == nil ? [] : ["number-ranges"], archiveNumbers: numbers)
        server.answer = { request in
            if request.path == "me" { return try .json(me) }
            guard request.path == "documents" else { return .json("[]") }
            guard request.query["q"] != nil else { return try .json(DocumentPage(items: [], total: 0, page: 1, pageSize: 1)) }
            let page = Int(request.query["page"] ?? "") ?? 1, size = Int(request.query["pageSize"] ?? "") ?? 50
            return try .json(DocumentPage(items: Array(archive.dropFirst((page - 1) * size).prefix(size)), total: archive.count, page: page, pageSize: size))
        }
    }

    private func documents(_ ids: ClosedRange<Int64>, _ letters: String?) -> [PaperDocument] {
        ids.map { PaperDocument(id: $0, title: "\($0)", review: "reviewed", archiveSerialNumber: letters == nil ? nil : $0, archiveNumberPrefix: letters) }
    }

    /// "17" stands in a thousand texts: the paper of the label is found all the same, and only a number nobody has is free.
    func testALabelIsFoundHoweverManyDocumentsNameItsNumber() async throws {
        let paper = PaperDocument(id: 7, title: "Vertrag", review: "reviewed", archiveSerialNumber: 17, archiveNumberPrefix: "ASN")
        answer(documents(1001...1600, "ASN") + [paper] + documents(3000...4200, nil))
        await store.refresh()
        func asked() -> [[String: String]] { server.asked("documents").filter { $0["q"] != nil } }
        let found = try await store.document(archiveNumber: ArchiveNumber("ASN", 17))
        XCTAssertEqual(found?.id, 7)
        XCTAssertEqual(asked().map { $0["page"] }, ["1", "2"])
        let question = try XCTUnwrap(asked().first)
        XCTAssertEqual([question["q"], question["review"], question["sort"], question["pageSize"]], ["17", "any", "asn", "500"])

        let free = try await store.document(archiveNumber: ArchiveNumber("ASN", 18))
        XCTAssertNil(free)
        XCTAssertEqual(asked().count, 4, "behind the first one without a number there is none any more")
    }

    /// An old label without letters: its number may be there in several ranges, and the first one counts.
    func testABareNumberIsTheOneOfTheFirstRange() async throws {
        let bill = PaperDocument(id: 8, title: "Rechnung", review: "reviewed", archiveSerialNumber: 17, archiveNumberPrefix: "RE")
        let contract = PaperDocument(id: 7, title: "Vertrag", review: "reviewed", archiveSerialNumber: 17, archiveNumberPrefix: "ASN")
        let ranges = [NumberRange(prefix: "RE", name: "Rechnungen"), NumberRange(prefix: "ASN")]
        answer([contract] + documents(1001...1600, "ASN") + [bill] + documents(3000...3010, nil), ranges: ranges)
        await store.refresh()
        var found = try await store.document(archiveNumber: ArchiveNumber(nil, 17))
        XCTAssertEqual(found?.id, 8)
        found = try await store.document(archiveNumber: ArchiveNumber("ASN", 17))
        XCTAssertEqual(found?.id, 7)
        XCTAssertEqual(server.asked("documents").compactMap { $0["q"] }, ["17", "17", "ASN 17"])

        answer([contract] + documents(1001...1600, "ASN") + documents(3000...3010, nil), ranges: ranges)
        found = try await store.document(archiveNumber: ArchiveNumber(nil, 17))
        XCTAssertEqual(found?.id, 7, "no other range has it")
    }
}

/// What the app asks of a MatPaper.
final class PaperQuestionTests: XCTestCase {
    func testTheNextNumberIsAskedOfItsRange() async throws {
        let server = StubServer()
        server.answer = { _ in .json(#"{"number": 118, "text": "RE 00118"}"#) }
        let next = try await server.api.nextArchiveNumber(prefix: "RE")
        XCTAssertEqual(next.number, 118)
        _ = try await server.api.nextArchiveNumber(prefix: nil)
        XCTAssertEqual(server.requests.map(\.path), ["archive-numbers/next", "archive-numbers/next"])
        XCTAssertEqual(server.asked("archive-numbers/next"), [["prefix": "RE"], [:]])
    }

    /// Before some answers MatPaper has to work: it moves the file of a changed document into a cloud, or waits half a minute itself for a share that does not
    /// answer.
    func testHowLongTheAppWaits() {
        for (method, path) in [("PATCH", "documents/5"), ("POST", "documents/5/analyze"), ("POST", "tasks/imports/3/preview")] {
            XCTAssertEqual(PaperAPI.limit(method, path), 300, path)
        }
        for (method, path) in [("GET", "me"), ("GET", "documents"), ("GET", "documents/5"), ("DELETE", "documents/5"), ("POST", "documents/5/restore"),
                               ("POST", "documents/5/process"), ("GET", "tasks/imports/3"), ("POST", "tasks/imports/3/run")] {
            XCTAssertEqual(PaperAPI.limit(method, path), 30, path)
        }
        XCTAssertEqual(PaperAPI.session.configuration.timeoutIntervalForRequest, 30)
        XCTAssertEqual(PaperAPI.patientSession.configuration.timeoutIntervalForRequest, 300)
    }

    /// The same with small limits: an answer that comes behind the short one and before the long one.
    func testOnlyALongWorkIsWaitedFor() async throws {
        let server = StubServer()
        server.answer = { request in
            try await Task.sleep(for: .seconds(2))
            if request.path.hasSuffix("/preview") { return .json(#"{"ok": false, "error": "Die Freigabe antwortet nicht."}"#) }
            return try .json(PaperDocument(id: 5, title: "Brief", review: "reviewed"))
        }
        func session(_ limit: TimeInterval) -> URLSession {
            let configuration = StubServer.configuration
            configuration.timeoutIntervalForRequest = limit
            return URLSession(configuration: configuration)
        }
        let api = server.api(session: session(1), patientSession: session(30))
        do {
            _ = try await api.document(5)
            XCTFail("waited")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .timedOut)
        }
        let changed = try await api.change(5, DocumentChange())
        XCTAssertEqual(changed.id, 5)
        let read = try await api.analyze(5, overwrite: false)
        XCTAssertEqual(read.id, 5)
        let preview = try await api.previewImport(3)
        XCTAssertEqual(preview.error, "Die Freigabe antwortet nicht.", "the reason is the share, not MatPaper")
    }

    /// Titles and texts lie nowhere but where the app put them – and what earlier versions left to iOS goes once.
    func testiOSKeepsNoAnswers() throws {
        XCTAssertNil(PaperAPI.session.configuration.urlCache)
        XCTAssertNil(PaperAPI.patientSession.configuration.urlCache)

        let cache = URLCache(memoryCapacity: 1_000_000, diskCapacity: 0)
        let request = URLRequest(url: try XCTUnwrap(URL(string: "https://paper.test/api/v1/documents")))
        func keepAnAnswer() throws {
            let response = try XCTUnwrap(HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: "HTTP/1.1",
                                                         headerFields: ["Cache-Control": "max-age=3600"]))
            cache.storeCachedResponse(CachedURLResponse(response: response, data: Data(#"{"items": []}"#.utf8)), for: request)
            XCTAssertNotNil(cache.cachedResponse(for: request))
        }
        let suite = "answers-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        try keepAnAnswer()
        PaperAPI.forgetKeptAnswers(in: cache, defaults: defaults)
        XCTAssertNil(cache.cachedResponse(for: request))
        try keepAnAnswer()
        PaperAPI.forgetKeptAnswers(in: cache, defaults: defaults)
        XCTAssertNotNil(cache.cachedResponse(for: request), "once per installation")
    }
}
