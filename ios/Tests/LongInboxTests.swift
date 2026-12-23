import MatKit
import XCTest
@testable import MatPaper

/// An inbox that is longer than what MatPaper hands out at once, as after a storage search over an old archive: every number counts all of it, and the review
/// is done only when nothing waits any more.
@MainActor
final class LongInboxTests: XCTestCase {
    private var server: StubServer!
    private var paper: StubPaper!
    private var store: PaperStore!

    override func tearDown() async throws { store?.forget() }

    private static func documents(_ ids: ClosedRange<Int64>, _ review: String = "pending") -> [PaperDocument] {
        ids.reversed().map { PaperDocument(id: $0, title: "Brief \($0)", review: review) }
    }

    /// The documents 1 to `count` wait, and as many are ignored; the newest first, as MatPaper hands them out.
    private func open(_ count: Int64, pageSize: Int) async {
        store?.forget()
        server = StubServer()
        paper = StubPaper(Self.documents(1...count) + Self.documents(1_001...(1_000 + count), "ignored"))
        server.answer = { [paper] in try await paper!.answer($0) }
        store = PaperStore(connection: server.connection(), api: server.api, pageSize: pageSize)
        await store.refresh()
    }

    private var waiting: [Int64] { store.inbox.map(\.id) }

    /// The pages of the inbox that were asked for so far.
    private var pages: [String?] { server.asked("documents").filter { $0["review"] == "pending" }.map { $0["page"] } }

    func testTheNumbersCountWhatIsNotHereYet() async throws {
        await open(501, pageSize: PaperStore.pageSize)
        for pile in PaperStore.Pile.allCases {
            XCTAssertEqual(store.snapshot[pile].documents.count, 500, "\(pile)")
            XCTAssertEqual(store.total(of: pile), 501, "\(pile)")
            try await store.loadMore(pile)
            XCTAssertEqual(store.snapshot[pile].documents.count, 501, "\(pile)")
            XCTAssertEqual(store.total(of: pile), 501, "\(pile)")
        }
        XCTAssertEqual([waiting.first, waiting.last], [501, 1])
        XCTAssertEqual(pages, ["1", "2"])
    }

    /// Whoever has scrolled down does not lose the place when the lists come anew.
    func testARefreshReadsAsFarAsBefore() async throws {
        await open(5, pageSize: 2)
        try await store.loadMore(.waiting)
        XCTAssertEqual(waiting, [5, 4, 3, 2])
        await paper.set(Self.documents(1...6))
        await store.refreshInbox()
        XCTAssertEqual(waiting, [6, 5, 4, 3])
        XCTAssertEqual(store.total(of: .waiting), 6)
        XCTAssertEqual(store.total(of: .ignored), 0)
        await store.refresh()
        XCTAssertEqual(waiting, [6, 5, 4, 3])
    }

    func testTwoWhoNeedTheNextPageAskOnce() async throws {
        await open(4, pageSize: 2)
        let store = store!
        async let list: Void = store.loadMore(.waiting)
        async let review: Void = store.loadMore(.waiting)
        _ = try await (list, review)
        XCTAssertEqual(waiting, [4, 3, 2, 1])
        XCTAssertEqual(pages, ["1", "2"])
    }

    /// Somebody decides in the browser as well: what stood on the next page stands on another one now.
    func testNothingIsLeftOutWhenTheInboxChangesInTheBrowser() async throws {
        await open(5, pageSize: 2)
        await paper.set(Self.documents(1...4))
        try await store.loadMore(.waiting)
        XCTAssertEqual(waiting, [4, 3, 2, 1], "3 would be missing behind 5 and 4")
        XCTAssertEqual(store.total(of: .waiting), 4)

        await open(5, pageSize: 2)
        await paper.set(Self.documents(1...2))
        try await store.loadMore(.waiting)
        XCTAssertEqual(waiting, [2, 1])
        XCTAssertEqual(store.total(of: .waiting), 2)
    }

    /// MatPaper has confirmed a document already, but its answer is still on its way – it may take long for the file – while the next page comes.
    func testNothingIsLeftOutWhileADecisionIsOnItsWay() async throws {
        await open(5, pageSize: 2)
        let gate = Gate()
        server.answer = { [paper] request in
            let answer = try await paper!.answer(request)
            if request.method == "PATCH" { await gate.pass() }
            return answer
        }
        let store = store!, newest = store.inbox[0]
        let confirming = Task { try await store.confirm(newest) }
        try await until("MatPaper is asked") { server.requests.contains { $0.method == "PATCH" } }
        try await store.loadMore(.waiting)
        await gate.open()
        _ = try await confirming.value
        XCTAssertEqual(waiting, [4, 3, 2, 1])
        XCTAssertEqual(store.total(of: .waiting), 4)
    }

    // MARK: - on the device

    /// Every decision writes the state: of an inbox somebody has scrolled through the first page is enough.
    func testTheFirstPageStaysOnTheDevice() async throws {
        await open(5, pageSize: 2)
        try await store.loadMore(.waiting)
        _ = try await store.confirm(store.inbox[0])
        XCTAssertEqual(waiting, [4, 3, 2])
        let shelf = PaperShelf(store.connection.id)
        try await until("the state is kept") { shelf.snapshot()?.inbox.first?.id == 4 }
        let next = PaperStore(connection: store.connection, api: server.api, pageSize: 2)
        XCTAssertEqual(next.inbox.map(\.id), [4, 3])
        XCTAssertEqual(next.total(of: .waiting), 4)
    }

    func testAStateOfAnOlderVersionIsRead() throws {
        var old = PaperStore.Snapshot()
        old.inbox = Self.documents(1...3)
        old.inboxMore = 7
        var fields = try XCTUnwrap(try JSONValue.parse(try JSONEncoder.outbox.encode(old)).object)
        XCTAssertNotNil(fields.removeValue(forKey: "inboxMore"))
        let read = try JSONDecoder.outbox.decode(PaperStore.Snapshot.self, from: JSONValue.object(fields).encoded())
        XCTAssertEqual(read.inbox.map(\.id), [3, 2, 1])
        XCTAssertEqual(read[.waiting].total, 3)
        XCTAssertEqual(read[.ignored].total, 0)
    }

    // MARK: - the review

    /// Decision by decision down to a document MatPaper had not even handed out at the beginning.
    func testTheReviewEndsOnlyWhenNothingWaitsAnyMore() async throws {
        await open(5, pageSize: 2)
        let round = InboxRound(store: store, start: store.inbox.first)
        for id in [5, 4, 3, 2, 1] as [Int64] {
            try await until("document \(id)") { round.shown?.id == id }
            XCTAssertEqual(round.position, 1)
            XCTAssertEqual(round.count, Int(id))
            round.finished(.confirmed(try await store.confirm(try XCTUnwrap(round.shown))))
            round.follow()
        }
        XCTAssertNil(round.shown)
        XCTAssertEqual(round.count, 0, "all done")
        XCTAssertFalse(round.isFetching)
        XCTAssertEqual(round.decisions, 5)
    }

    func testAStepGoesOnBehindThePage() async throws {
        await open(4, pageSize: 2)
        let round = InboxRound(store: store, start: store.inbox.last)
        XCTAssertEqual([round.position, round.count], [2, 4])
        round.step(1)
        XCTAssertTrue(round.isFetching)
        round.step(1)
        try await until("the next document") { round.shown?.id == 2 }
        XCTAssertEqual([round.position, round.count], [3, 4], "a second tap meanwhile does not leave one out")
        XCTAssertFalse(round.isFetching)
        round.step(1)
        XCTAssertEqual(round.shown?.id, 1)
        round.step(1)
        XCTAssertEqual(round.shown?.id, 1, "the last one of all")
        XCTAssertFalse(round.isFetching)
        round.step(-1)
        XCTAssertEqual(round.shown?.id, 2)
        XCTAssertFalse(round.isForward)
    }

    /// The next page does not come: something still waits, so the review is not done – and says why it does not go on.
    func testTheReviewSaysWhenTheNextDocumentDoesNotCome() async throws {
        await open(2, pageSize: 1)
        let away: @Sendable (StubServer.Request) async throws -> StubServer.Answer = { [paper] request in
            if request.path == "documents" { throw URLError(.notConnectedToInternet) }
            return try await paper!.answer(request)
        }
        server.answer = away
        let round = InboxRound(store: store, start: store.inbox.first)
        round.step(1)
        try await until("the step ends") { !round.isFetching }
        XCTAssertEqual(round.shown?.id, 2, "the page stays")
        XCTAssertEqual(round.problem, ErrorText.of(URLError(.notConnectedToInternet)))
        round.problem = nil

        round.finished(.confirmed(try await store.confirm(try XCTUnwrap(round.shown))))
        round.follow()
        try await until("the walk waits no longer") { !round.isFetching }
        XCTAssertNil(round.shown)
        XCTAssertEqual(round.count, 1)
        XCTAssertNotNil(round.problem)

        server.answer = { [paper] in try await paper!.answer($0) }
        round.fetch()
        XCTAssertNil(round.problem)
        try await until("it goes on") { round.shown?.id == 1 }
    }

    /// Ignored, and taken back from the line below: the document is shown again where it stood.
    func testAnUndoneDecisionIsShownAgain() async throws {
        await open(5, pageSize: 5)
        let round = InboxRound(store: store, start: store.inbox[1])
        let shown = try XCTUnwrap(round.shown)
        try await store.ignore(shown)
        round.finished(.ignored(shown))
        round.follow()
        XCTAssertEqual(round.shown?.id, 3, "the one that moved up")
        XCTAssertEqual(waiting, [5, 3, 2, 1])
        round.undo(try XCTUnwrap(round.notice))
        try await until("it is back") { round.shown?.id == 4 }
        XCTAssertEqual(waiting, [5, 4, 3, 2, 1])
        XCTAssertEqual([round.position, round.count], [2, 5])
        XCTAssertNil(round.notice)
    }

    /// Behind the last document comes the one before it.
    func testTheLastDocumentOfTheInboxLeadsBack() async throws {
        await open(2, pageSize: 5)
        let round = InboxRound(store: store, start: store.inbox.last)
        try await store.delete(try XCTUnwrap(round.shown), block: false)
        round.finished(.deleted(try XCTUnwrap(round.shown), blocked: false))
        round.follow()
        XCTAssertEqual(round.shown?.id, 2)
        XCTAssertEqual([round.position, round.count], [1, 1])
    }
}
