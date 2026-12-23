import MatKit
import XCTest
@testable import MatPaper

/// The tab Tasks: what a button could not do is said and stays, and a history shows only the runs of the filter chosen.
@MainActor
final class TaskBoardTests: XCTestCase {
    private var server: StubServer!
    private var store: PaperStore!
    private var board: TaskBoard!

    override func setUp() async throws {
        server = StubServer()
        server.answer = { try Self.answer($0) }
        store = PaperStore(connection: server.connection(), api: server.api)
        board = TaskBoard(store: store)
    }

    override func tearDown() async throws { store.forget() }

    /// A MatPaper with one rule and one run of each state.
    private nonisolated static func answer(_ request: StubServer.Request) throws -> StubServer.Answer {
        switch request.path {
        case "tasks/imports":
            return .json(#"[{"id": 1, "name": "Rechnungen", "type": "imap", "enabled": true}]"#)
        case "tasks/import-groups", "tasks/exports":
            return .json("[]")
        case "tasks/runs":
            return runs(request.query["state"])
        default:
            return .missing
        }
    }

    private nonisolated static func runs(_ state: String?) -> StubServer.Answer {
        let all = [(1, "success"), (2, "failed")].filter { state == nil || $0.1 == state }
        let items = all.map { #"{"id": \#($0.0), "kind": "import", "state": "\#($0.1)"}"# }.joined(separator: ",")
        return .json(#"{"items": [\#(items)], "total": \#(all.count)}"#)
    }

    /// Every action asks for the lists again: its success took the reason away before anybody could read it.
    func testWhatAButtonCouldNotDoStays() async {
        await board.reload()
        XCTAssertEqual(board.importState, .filled)
        server.answer = { request in
            request.method == "POST" ? .json(#"{"message": "Die Regel läuft schon."}"#, status: 409) : try Self.answer(request)
        }
        await board.runOrStop(.import, 1, busy: false)
        XCTAssertEqual(board.actionError, "Die Regel läuft schon.")
        await board.reload(quiet: true)
        XCTAssertEqual(board.actionError, "Die Regel läuft schon.", "until it was read")
        XCTAssertNil(board.error, "the lists are fine")
        XCTAssertFalse(board.isActing)

        server.answer = { request in request.method == "POST" ? .json(#"{"ok": true}"#) : try Self.answer(request) }
        await board.act { try await $0.cancelRun(2) }
        XCTAssertNil(board.actionError)
        XCTAssertEqual(server.requests.filter { $0.method == "POST" }.last?.path, "tasks/runs/2/cancel")
    }

    /// While something runs the lists come anew every three seconds: whoever reads an older page of the history stays there.
    func testAQuietReloadKeepsThePagesLoaded() async {
        func answer(newest: Int, _ first: String = "success") -> @Sendable (StubServer.Request) async throws -> StubServer.Answer {
            { request in
                guard request.path == "tasks/runs" else { return try Self.answer(request) }
                let top = newest - (request.query["page"] == "2" ? 3 : 0)
                let items = stride(from: top, to: max(0, top - 3), by: -1).map { #"{"id": \#($0), "kind": "import", "state": "\#($0 == newest ? first : "success")"}"# }
                return .json(#"{"items": [\#(items.joined(separator: ","))], "total": \#(newest)}"#)
            }
        }
        server.answer = answer(newest: 7)
        await board.reload()
        await board.loadMoreRuns()
        XCTAssertEqual(board.runs.map(\.id), [7, 6, 5, 4, 3, 2])

        server.answer = answer(newest: 8, "running")
        await board.reload(quiet: true)
        XCTAssertEqual(board.runs.map(\.id), [8, 7, 6, 5, 4, 3, 2])
        XCTAssertEqual(board.runsTotal, 8)
        server.answer = answer(newest: 8, "failed")
        await board.reload(quiet: true)
        XCTAssertEqual(board.runs.first?.state, "failed", "what is on the first page is as MatPaper has it now")
        XCTAssertEqual(board.runs.count, 7)

        // somebody has deleted some of them: what is here does not fit behind the first page any more
        server.answer = answer(newest: 5)
        await board.reload(quiet: true)
        XCTAssertEqual(board.runs.map(\.id), [5, 4, 3])
        await board.loadMoreRuns()
        XCTAssertEqual(board.runs.map(\.id), [5, 4, 3, 2, 1])
        await board.reload()
        XCTAssertEqual(board.runs.map(\.id), [5, 4, 3], "pulled down: everything anew")
    }

    /// A history of five runs, three on a page; the second page waits for the gate.
    private nonisolated static func history(_ gate: Gate) -> @Sendable (StubServer.Request) async throws -> StubServer.Answer {
        { request in
            guard request.path == "tasks/runs" else { return try answer(request) }
            let isSecond = request.query["page"] == "2"
            if isSecond { await gate.pass() }
            return .json(#"{"items": [\#((isSecond ? [2, 1] : [5, 4, 3]).map { #"{"id": \#($0), "kind": "import", "state": "success"}"# }.joined(separator: ","))], "total": 5}"#)
        }
    }

    private func pages(_ number: String) -> Int { server.asked("tasks/runs").filter { $0["page"] == number }.count }

    /// The end of the list asks for the next page once, when it comes in sight. Read anew every three seconds, a slow answer never fitted, and the list just ended.
    func testThePageOnItsWayArrivesAlthoughTheListsComeAnew() async throws {
        let gate = Gate()
        server.answer = Self.history(gate)
        await board.reload()
        let more = Task { await board.loadMoreRuns() }
        try await until("the next page is asked for") { pages("2") == 1 }
        await board.reload(quiet: true)
        XCTAssertEqual(pages("1"), 1, "the history waits for the next refresh")
        await gate.open()
        await more.value
        XCTAssertEqual(board.runs.map(\.id), [5, 4, 3, 2, 1])
        XCTAssertEqual(pages("2"), 1)
        await board.reload(quiet: true)
        XCTAssertEqual(pages("1"), 2)
        XCTAssertEqual(board.runs.count, 5)
    }

    /// Pulled down meanwhile: everything is new, and the page is asked for once more.
    func testThePageOnItsWayIsAskedForAgainBehindANewList() async throws {
        let gate = Gate()
        server.answer = Self.history(gate)
        await board.reload()
        let more = Task { await board.loadMoreRuns() }
        try await until("the next page is asked for") { pages("2") == 1 }
        await board.reload()
        XCTAssertEqual(board.runs.count, 3)
        await gate.open()
        await more.value
        XCTAssertEqual(board.runs.map(\.id), [5, 4, 3, 2, 1])
        XCTAssertEqual(pages("2"), 2)
    }

    /// The first page comes anew by itself: that the next one did not come stays true, and the button beside it stays.
    func testAFailedPageStaysSaid() async {
        let gate = Gate()
        await gate.open()
        let all = Self.history(gate)
        server.answer = all
        await board.reload()
        server.answer = { request in
            if request.query["page"] == "2" { throw URLError(.timedOut) }
            return try await all(request)
        }
        await board.loadMoreRuns()
        let reason = ErrorText.of(URLError(.timedOut))
        XCTAssertEqual(board.runsError, reason)
        await board.reload(quiet: true)
        XCTAssertEqual(board.runsError, reason)
        server.answer = all
        await board.loadMoreRuns()
        XCTAssertNil(board.runsError)
        XCTAssertEqual(board.runs.count, 5)
    }

    /// The key was revoked on the server: trying again changes nothing, so the page offers the sign-in, and every other page knows it too.
    func testASignedOutIPhoneConnectsAgain() async {
        server.answer = { _ in .json("{}", status: 401) }
        await board.reload()
        XCTAssertTrue(store.isSignedOut)
        for state in [board.importState, board.exportState, board.historyListState] { XCTAssertEqual(state, .signedOut) }

        server.answer = { try Self.answer($0) }
        store = PaperStore(connection: server.connection(), api: server.api)
        board = TaskBoard(store: store)
        await board.reload()
        server.answer = { _ in .json("{}", status: 401) }
        await board.runOrStop(.import, 1, busy: false)
        XCTAssertTrue(store.isSignedOut)
        XCTAssertEqual(board.importState, .filled, "what is here stays")
        XCTAssertEqual(board.exportState, .empty)

        store = PaperStore(connection: server.connection(), api: server.api)
        let page = TaskPage<ImportRule>(store: store, id: 1)
        await page.load()
        XCTAssertTrue(store.isSignedOut)
    }

    func testASecondTapWaitsForTheFirst() async throws {
        await board.reload()
        let gate = Gate()
        server.answer = { request in
            guard request.method == "POST" else { return try Self.answer(request) }
            await gate.pass()
            return .json(#"{"ok": true}"#)
        }
        let first = Task { await board.runOrStop(.import, 1, busy: false) }
        try await until("it is at work") { board.isActing }
        await board.runOrStop(.import, 1, busy: false)
        await gate.open()
        await first.value
        XCTAssertEqual(server.requests.filter { $0.method == "POST" }.count, 1)
    }

    /// Without a server nobody knows whether there are tasks.
    func testTasksThatDoNotComeAreNoEmptyList() async {
        XCTAssertEqual(board.importState, .loading)
        server.answer = { _ in throw URLError(.cannotConnectToHost) }
        await board.reload()
        let text = ErrorText.of(URLError(.cannotConnectToHost))!
        for state in [board.importState, board.exportState, board.historyListState] { XCTAssertEqual(state, .failed(text)) }
        server.answer = { try Self.answer($0) }
        await board.reload()
        XCTAssertEqual(board.importState, .filled)
        XCTAssertEqual(board.exportState, .empty)
        XCTAssertEqual(board.historyListState, .filled)
    }

    func testAnotherFilterNeverShowsTheRunsOfTheLastOne() async throws {
        await board.reload()
        XCTAssertEqual(board.runs.count, 2)

        // the answer for "running" is on its way when somebody chooses "failed"
        let gate = Gate()
        server.answer = { request in
            if request.query["state"] == "running" { await gate.pass() }
            return try Self.answer(request)
        }
        board.historyState = "running"
        XCTAssertEqual(board.historyListState, .loading, "not the runs from before")
        let late = Task { await board.reloadRuns() }
        try await until("MatPaper is asked") { server.asked("tasks/runs").last?["state"] == "running" }
        board.historyState = "failed"
        await board.reloadRuns()
        XCTAssertEqual(board.runs.map(\.id), [2])
        await gate.open()
        await late.value
        XCTAssertEqual(board.runs.map(\.id), [2], "too late")

        server.answer = { _ in .json("", status: 500) }
        board.historyState = "running"
        await board.reloadRuns()
        guard case .failed = board.historyListState else { return XCTFail("\(board.historyListState)") }
        server.answer = { try Self.answer($0) }
        await board.reloadRuns()
        XCTAssertEqual(board.historyListState, .empty)
        XCTAssertEqual(Set([nil, "failed", "running"].map(TaskTexts.noRuns)).count, 3, "each filter has its own words")
    }
}
