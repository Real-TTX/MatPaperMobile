import XCTest
@testable import MatPaper

/// Pages that wait for MatPaper: the end of what it does brings everything of the page. SwiftUI ends the task that follows at the very moment the page shows that
/// end – as the tests do.
@MainActor
final class FollowingPagesTests: XCTestCase {
    private let scan = PaperDocument(id: 1, title: "Scan 2026-12-22 10.15", review: "pending", processing: "queued")
    private var server: StubServer!
    private var paper: StubPaper!
    private var store: PaperStore!

    override func setUp() async throws {
        server = StubServer()
        paper = StubPaper([scan])
        server.answer = { [paper] in try await paper!.answer($0) }
        store = PaperStore(connection: server.connection(), api: server.api)
        await store.refresh()
    }

    override func tearDown() async throws { store.forget() }

    /// The scan once MatPaper has read it.
    private var read: PaperDocument {
        var read = scan
        read.title = "Stromabrechnung 2026"
        read.processing = "done"
        return read
    }

    private func finishReading() async {
        await paper.set([read], suggestions: Suggestions(correspondents: ["Stadtwerke"], existingCorrespondent: nil, archiveSerialNumber: 118))
    }

    /// Follows as the page does: until it shows the end.
    private func whileThePageIsOpen(_ isBusy: () -> Bool, follow: @escaping @MainActor () async -> Void) async throws {
        let task = Task { await follow() }
        for _ in 0..<2_000 {
            guard isBusy() else { break }
            try await Task.sleep(for: .milliseconds(2))
        }
        let isOver = !isBusy()
        task.cancel()
        await task.value
        XCTAssertTrue(isOver)
    }

    func testADocumentIsReadWhileItsPageIsOpen() async throws {
        let page = ShownDocument(scan, store: store, pause: .milliseconds(20))
        await page.reload()
        XCTAssertTrue(page.document.isReading)
        XCTAssertEqual(server.asked("documents/1/suggestions").count, 0, "there are none yet")

        let asked = server.asked("documents/1").count
        let end = Task {
            try await until("it asks again by itself") { server.asked("documents/1").count > asked + 1 }
            await finishReading()
        }
        try await whileThePageIsOpen({ page.document.isReading }, follow: page.follow)
        try await end.value
        XCTAssertEqual(page.document.title, "Stromabrechnung 2026")
        XCTAssertEqual(page.original, page.document)
        XCTAssertEqual(page.suggestions?.correspondents, ["Stadtwerke"], "together with the end of the reading")
        XCTAssertEqual(store.inbox.map(\.title), ["Stromabrechnung 2026"], "the list knows it too")
    }

    func testWhatIsChosenOnThePageIsNotUndoneByAnOlderAnswer() async throws {
        await finishReading()
        let gate = Gate()
        server.answer = { [paper] request in
            let answer = try await paper!.answer(request)
            if request.path == "documents/1" { await gate.pass() }
            return answer
        }
        let page = ShownDocument(scan, store: store)
        let loading = Task { await page.reload() }
        try await until("MatPaper is asked") { server.asked("documents/1").count == 1 }
        var chosen = read
        chosen.correspondent = Named(id: 7, name: "Stadtwerke")
        page.document = chosen
        await paper.set([chosen])
        await gate.open()
        await loading.value
        XCTAssertEqual(page.document.correspondent?.name, "Stadtwerke")
        XCTAssertEqual(server.asked("documents/1").count, 2)
        XCTAssertNil(page.original.correspondent, "a second tap takes the suggestion back")
    }

    func testTheInboxFollowsWhatMatPaperReads() async throws {
        XCTAssertEqual(store.inbox.map(\.isReading), [true])
        let end = Task {
            try await until("it asks again by itself") { server.asked("documents").filter { $0["review"] == "pending" }.count > 2 }
            await finishReading()
        }
        await store.followInbox(every: .milliseconds(20))
        try await end.value
        XCTAssertEqual(store.inbox.map(\.title), ["Stromabrechnung 2026"])

        // decided meanwhile: what a page still learns about it does not bring it back
        var filed = read
        filed.review = "reviewed"
        store.take(filed)
        store.finishedReading(read)
        XCTAssertTrue(store.inbox.isEmpty)
    }

    /// The answers about a task, before its run is over and after it.
    private func run(_ path: String, _ item: @escaping @Sendable (_ busy: Bool) -> String) -> @Sendable (StubServer.Request) async throws -> StubServer.Answer {
        { [server] request in
            let isOver = server!.asked(path).count > 3
            switch request.path {
            case path: return .json(item(!isOver))
            case "\(path)/runs": return .json(isOver ? #"[{"id": 9, "kind": "import", "state": "success", "itemsProcessed": 2}]"# : "[]")
            case "\(path)/documents": return .json(isOver ? #"{"total": 1, "items": [{"id": 21, "title": "Rechnung"}]}"# : #"{"total": 0, "items": []}"#)
            default: return .missing
            }
        }
    }

    func testTheEndOfARunShowsWhatItDid() async throws {
        server.answer = run("tasks/imports/4") { #"{"id": 4, "name": "Scanner", "type": "folder", "enabled": true, "busy": \#($0)}"# }
        let rule = TaskPage<ImportRule>(store: store, id: 4, pause: .milliseconds(20))
        await rule.load()
        XCTAssertEqual(rule.item?.isBusy, true)
        XCTAssertTrue(rule.runs.isEmpty)
        try await whileThePageIsOpen({ rule.item?.isBusy == true }, follow: rule.follow)
        XCTAssertEqual(rule.runs.map(\.id), [9])
        XCTAssertEqual(rule.documents?.items.map(\.title), ["Rechnung"])

        server.answer = run("tasks/import-groups/5") { #"{"id": 5, "name": "Post", "enabled": true, "busy": \#($0)}"# }
        let group = TaskPage<ImportGroup>(store: store, id: 5, pause: .milliseconds(20))
        await group.load()
        try await whileThePageIsOpen({ group.item?.isBusy == true }, follow: group.follow)
        XCTAssertEqual(group.runs.map(\.id), [9])
        XCTAssertEqual(group.documents?.total, 1)

        server.answer = run("tasks/exports/6") { #"{"id": 6, "name": "Sicherung", "type": "backup", "enabled": true, "busy": \#($0)}"# }
        let export = TaskPage<ExportTask>(store: store, id: 6, pause: .milliseconds(20))
        await export.load()
        try await whileThePageIsOpen({ export.item?.isBusy == true }, follow: export.follow)
        XCTAssertEqual(export.runs.map(\.id), [9])
        XCTAssertNil(export.documents)
        XCTAssertEqual(server.asked("tasks/exports/6/documents").count, 0, "an export brings nothing in")
    }

    /// What cannot be had now stays as it was; leaving the page is no error.
    func testATaskPageKeepsWhatItHas() async throws {
        let rule = #"{"id": 4, "name": "Scanner", "type": "folder", "enabled": true, "busy": false}"#
        server.answer = { request in
            switch request.path {
            case "tasks/imports/4": return .json(rule)
            case "tasks/imports/4/runs": return .json(#"[{"id": 9, "kind": "import", "state": "success"}]"#)
            default: return .json(#"{"total": 1, "items": [{"id": 21, "title": "Rechnung"}]}"#)
            }
        }
        let page = TaskPage<ImportRule>(store: store, id: 4)
        await page.load()
        XCTAssertEqual(page.runs.map(\.id), [9])

        server.answer = { $0.path == "tasks/imports/4" ? .json(rule) : .json(#"{"message": "Later."}"#, status: 500) }
        await page.load()
        XCTAssertEqual(page.runs.map(\.id), [9])
        XCTAssertEqual(page.documents?.total, 1)
        XCTAssertNil(page.error)

        let gate = Gate()
        server.answer = { _ in
            await gate.pass()
            return .missing
        }
        let asked = server.requests.count
        let leaving = Task { await page.load() }
        try await until("MatPaper is asked") { server.requests.count > asked }
        leaving.cancel()
        await leaving.value
        XCTAssertNil(page.error)
        await gate.open()

        server.answer = { _ in .json(#"{"message": "This rule is gone."}"#, status: 404) }
        await page.load()
        XCTAssertNotNil(page.error)
        XCTAssertEqual(page.runs.map(\.id), [9])
    }
}
