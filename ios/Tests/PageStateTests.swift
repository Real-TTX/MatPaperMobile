import AVFoundation
import MatKit
import XCTest
@testable import MatPaper

/// What a page says while nothing is known, when something did not work, and only then that there is nothing.
@MainActor
final class PageStateTests: XCTestCase {
    private var server: StubServer!
    private var paper: StubPaper!
    private var store: PaperStore!

    override func setUp() async throws {
        server = StubServer()
        paper = StubPaper([])
        server.answer = { [paper] in try await paper!.answer($0) }
        store = PaperStore(connection: server.connection(), api: server.api)
    }

    override func tearDown() async throws { store.forget() }

    // MARK: - lists

    func testNothingThereIsSaidOnlyOnceSomebodyHasLooked() {
        let message = "Der Server ist nicht erreichbar."
        let table: [(count: Int, isKnown: Bool, status: PaperStore.Status, state: ListState)] = [
            (0, false, .idle, .loading), (0, false, .loading, .loading),
            (0, false, .offline(message), .failed(message)), (0, false, .failed(message), .failed(message)), (0, false, .signedOut, .signedOut),
            // it was empty the last time, and the line above the list says that this is a while ago
            (0, true, .offline(message), .empty), (0, true, .loading, .empty), (0, true, .idle, .empty),
            (3, false, .offline(message), .filled), (3, true, .idle, .filled),
        ]
        for (count, isKnown, status, state) in table {
            XCTAssertEqual(ListState(count: count, isKnown: isKnown, status: status), state, "\(count) \(isKnown) \(status)")
        }
        XCTAssertTrue(ListState.failed(message).isProblem)
        XCTAssertFalse(ListState.empty.isProblem)
    }

    func testTheDocumentsOfANewConnectionThatDoNotCome() async throws {
        let query = DocumentQuery(store: store)
        XCTAssertEqual(query.state, .loading, "nobody has asked yet")

        server.answer = { _ in throw URLError(.cannotConnectToHost) }
        await query.reload()
        XCTAssertEqual(query.state, .failed(try XCTUnwrap(ErrorText.of(URLError(.cannotConnectToHost)))), "this iPhone never had them")

        server.answer = { _ in .json("", status: 500) }
        await query.retry()
        XCTAssertEqual(query.state, .failed(try XCTUnwrap(ErrorText.of(MatAPIError.from(status: 500, data: Data())))))

        server.answer = { [paper] in try await paper!.answer($0) }
        await query.retry()
        XCTAssertEqual(query.state, .empty)
    }

    /// The key was revoked: every try would end the same way.
    func testAnEmptyListOffersTheSignIn() async {
        let query = DocumentQuery(store: store)
        server.answer = { _ in .json("{}", status: 401) }
        await query.reload()
        XCTAssertEqual(query.state, .signedOut)
        XCTAssertTrue(store.isSignedOut)
        // another error of a single page says nothing about the others
        let other = PaperStore(connection: server.connection(), api: server.api)
        for error in [URLError(.timedOut), MatAPIError.from(status: 500, data: Data()), CancellationError()] as [Error] { other.noticeSignOut(error) }
        XCTAssertEqual(other.status, .idle)
        other.noticeSignOut(MatAPIError.from(status: 401, data: Data()))
        XCTAssertEqual(other.status, .signedOut)
    }

    /// The list of a tag opens with the documents this iPhone has of it, not with every one.
    func testAFilteredListBeginsWithItsOwnDocuments() async throws {
        let tag = Named(id: 4, name: "Steuer")
        await paper.set([PaperDocument(id: 1, title: "Bescheid", tags: [tag], review: "reviewed"), PaperDocument(id: 2, title: "Brief", review: "reviewed")])
        await store.refresh()
        XCTAssertEqual(DocumentQuery(store: store, filter: .only(.tag, tag)).items.map(\.id), [1])
        XCTAssertEqual(DocumentQuery(store: store).items.count, 2)
    }

    // MARK: - connections

    func testAConnectionSaysWhetherItWorks() async {
        XCTAssertEqual(store.state, .unknown, "idle is also the state before anybody asked")
        XCTAssertNil(store.state.text)
        XCTAssertTrue(store.state.isWorthAsking)
        await store.refresh()
        XCTAssertEqual(store.state, .connected)
        XCTAssertFalse(store.state.isWorthAsking)

        server.answer = { _ in throw URLError(.timedOut) }
        await store.refresh()
        XCTAssertEqual(store.state, .offline)
        XCTAssertTrue(store.state.isWorthAsking && store.state.isProblem)

        server.answer = { _ in .json("", status: 401) }
        await store.refresh()
        XCTAssertEqual(store.state, .signedOut)
        XCTAssertFalse(store.state.isWorthAsking, "asking again changes nothing: the person connects anew")
        XCTAssertEqual(ConnectionState(.failed("Voll."), isSignedOut: false, isReached: true).text, "Voll.")
        XCTAssertEqual(ConnectionState(.idle, isSignedOut: true, isReached: true), .signedOut)
    }

    func testTheQuestionBeforeADisconnectSaysWhatStays() {
        XCTAssertNotEqual(DisconnectText.question(isNAS: true, waiting: 0), DisconnectText.question(isNAS: false, waiting: 0))
        let waiting = String(localized: "\(3) files have not been uploaded yet. They stay in the queue, and you can send them to another connection.")
        XCTAssertTrue(DisconnectText.question(isNAS: true, waiting: 3).hasSuffix(waiting))
        XCTAssertFalse(DisconnectText.question(isNAS: true, waiting: 0).contains("\n"))
    }

    /// A library is no server: the computer takes the scan over there.
    func testAScanSaysWhoTakesItOver() {
        let server = Connection(id: "a", name: "Zuhause", server: "https://paper.example.com")
        let library = Connection(id: "b", kind: .nas, name: "Ablage", server: "", host: "nas.local", share: "Daten")
        XCTAssertTrue(ScanText.destination(server).contains("Zuhause") && ScanText.destination(library).contains("Ablage"))
        XCTAssertTrue(ScanText.destination(library).contains("Eingang"))
        XCTAssertNotEqual(ScanText.destination(server), ScanText.destination(library).replacingOccurrences(of: "Ablage", with: "Zuhause"))
        XCTAssertNotEqual(ScanText.missing(1, of: 5), String(localized: "\(1) of \(5) photos could not be loaded."), "one could, five could")
    }

    // MARK: - rows

    func testAMomentHasItsYearOnlyWhenItIsAnotherOne() throws {
        let calendar = Calendar.current
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 9)))
        let lately = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 22, minute: 45)))
        let once = try XCTUnwrap(calendar.date(from: DateComponents(year: 2025, month: 12, day: 10, hour: 22, minute: 45)))
        XCTAssertFalse(Format.moment(lately, now: now).contains("26"))
        XCTAssertTrue(Format.moment(once, now: now).contains("25"))
        XCTAssertTrue(Format.moment(lately, now: now).contains("45"))
    }

    func testTagsGoOnInTheNextRow() {
        let sizes = [CGSize(width: 60, height: 20), CGSize(width: 50, height: 20), CGSize(width: 40, height: 24), CGSize(width: 300, height: 20)]
        let (places, size) = FlowLayout.arrange(sizes, spacing: 4, width: 120)
        XCTAssertEqual(places, [CGPoint(x: 0, y: 0), CGPoint(x: 64, y: 0), CGPoint(x: 0, y: 24), CGPoint(x: 0, y: 52)])
        XCTAssertEqual(size, CGSize(width: 120, height: 72), "one that is too wide is cut, it does not make the row wider")
        XCTAssertEqual(FlowLayout.arrange([], spacing: 4, width: 120).size, .zero)
    }

    // MARK: - the camera

    /// iPadOS takes the camera away beside another app: standing still without a word was all one saw.
    func testAnInterruptedCameraSaysWhatToDo() {
        let reasons: [AVCaptureSession.InterruptionReason?] = [
            .videoDeviceNotAvailableWithMultipleForegroundApps, .videoDeviceInUseByAnotherClient, .videoDeviceNotAvailableDueToSystemPressure, nil,
        ]
        XCTAssertEqual(Set(reasons.map(ScanCamera.text(of:))).count, reasons.count, "each has its own words")
        XCTAssertFalse(reasons.map(ScanCamera.text(of:)).contains(""))
    }

    /// Said for a moment: the camera goes on, and so do its hints.
    func testAPageThatWasNotTakenIsSaidForAMoment() async throws {
        let camera = ScanCamera(draft: ScanDraft(), problemStays: .milliseconds(100))
        camera.failCapture("Die Seite konnte nicht aufgenommen werden.")
        XCTAssertNotNil(camera.problem)
        try await until("the hint is back") { camera.problem == nil }
    }

    // MARK: - the page editor

    /// Every tool shows what it did.
    func testTheEditorShowsWhatAToolDid() {
        var edit = PageEdit(ScanPage.Settings())
        XCTAssertFalse(edit.showsResult, "it opens with the edges")
        edit.turn(1)
        XCTAssertTrue(edit.showsResult)
        XCTAssertEqual(edit.settings.rotation, 1)
        edit.turn(-2)
        XCTAssertEqual(edit.settings.rotation, 3)

        let quad = Quad(topLeft: CGPoint(x: 0.1, y: 0.1), topRight: CGPoint(x: 0.9, y: 0.1), bottomRight: CGPoint(x: 0.9, y: 0.9), bottomLeft: CGPoint(x: 0.1, y: 0.9))
        XCTAssertTrue(edit.found(quad))
        XCTAssertFalse(edit.showsResult)
        XCTAssertEqual(edit.settings.quad, quad)
        edit.filter = .gray
        XCTAssertTrue(edit.showsResult)
        XCTAssertFalse(edit.found(nil), "said, or the tool seems to do nothing")
        XCTAssertEqual(edit.settings.quad, quad, "the outline stays")
        XCTAssertFalse(edit.showsResult)
        edit.showsResult = true
        edit.outline(.full)
        XCTAssertEqual(edit.settings, ScanPage.Settings(quad: .full, rotation: 3, filter: .gray))
        XCTAssertFalse(edit.showsResult)
    }
}
