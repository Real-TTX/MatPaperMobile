import MatTestSupport
import XCTest

/// The iPad's layout against the test MatPaper (`SCREENSHOT_CLASS=IPadScreenshotTests`, on an iPad simulator of its own; `MATPAPER_SERVER` +
/// `MATPAPER_TOKEN`): the sidebar, the documents with the one chosen beside the list, the tasks, the scanner held across (`MATPAPER_FAKE_CAMERA=1`),
/// the inbox with its review beside the list and alone – the file large beside the facts –, held across and upright, light and dark, and a narrow
/// window with the tabs of the phone (`MATPAPER_NARROW=1`). It decides nothing: the inbox stays as it is.
final class IPadScreenshotTests: IPadScreenshotCase {
    override var prefix: String { "MATPAPER_" }

    override func setUpWithError() throws {
        _ = XCUIApplication.noWaitForCrashReports // MatTestSupport starts the app
        try super.setUpWithError()
        try XCTSkipIf((environment["MATPAPER_SERVER"] ?? "").isEmpty || (environment["MATPAPER_TOKEN"] ?? "").isEmpty, "no MatPaper to show")
    }

    private func launchPaper(_ look: String, narrow: Bool = false) -> XCUIApplication {
        launch(look, narrow: narrow, extra: ["MATPAPER_FAKE_CAMERA": "1", "MATPAPER_DRAFTS": "clear"])
    }

    func test1Light() throws {
        tour("light")
    }

    func test2Dark() throws {
        tour("dark")
    }

    /// Every page from every kind of page: the split view of two columns (Scannen, Aufgaben, Einstellungen) and of three (Dokumente, Eingang).
    func test4Sidebar() throws {
        let app = launchPaper("light")
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(item(app, "document").waitForExistence(timeout: 30))
        item(app, "sidebar.settings").tap()
        sleep(1)
        item(app, "sidebar.inbox").tap()
        XCTAssertTrue(item(app, "inboxDocument").waitForExistence(timeout: 8), "Einstellungen → Eingang")
        item(app, "sidebar.documents").tap()
        XCTAssertTrue(item(app, "document").waitForExistence(timeout: 8), "Eingang → Dokumente")
        item(app, "sidebar.inbox").tap()
        XCTAssertTrue(item(app, "inboxDocument").waitForExistence(timeout: 8), "Dokumente → Eingang")
        item(app, "sidebar.settings").tap()
        sleep(1)
        item(app, "sidebar.documents").tap()
        XCTAssertTrue(item(app, "document").waitForExistence(timeout: 8), "Einstellungen → Dokumente")
    }

    func test3Narrow() throws {
        let app = launchPaper("light", narrow: true)
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 30), "a narrow window shows the tabs")
        XCTAssertFalse(item(app, "sidebar.documents").exists)
        XCTAssertTrue(item(app, "document").waitForExistence(timeout: 30))
        sleep(2)
        shot(app, "ipad-30-narrow")
    }

    private func tour(_ look: String) {
        let app = launchPaper(look)
        XCUIDevice.shared.orientation = .landscapeLeft

        // the documents: the list in the middle, the document chosen at the right
        expect(item(app, "document"), in: app, "ipad-01-documents-across-\(look)", timeout: 30)
        XCTAssertTrue(item(app, "sidebar.documents").waitForExistence(timeout: 5), "held across, the sidebar is shown")
        sleep(2)
        item(app, "document").tap()
        XCTAssertTrue(item(app, "openFile").waitForExistence(timeout: 10), "the document shows beside the list")
        sleep(3)
        // (with two connections: the sidebar has the switch, the page beside it the room for its title)
        XCTAssertLessThanOrEqual(app.buttons.matching(identifier: "switcher").count, 1, "one switch between the connections is enough")
        shot(app, "ipad-01-documents-across-\(look)")
        XCUIDevice.shared.orientation = .portrait
        sleep(3)
        shot(app, "ipad-02-documents-upright-\(look)")
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)

        // the tasks, a page wide
        if item(app, "sidebar.tasks").exists {
            item(app, "sidebar.tasks").tap()
            sleep(3)
            shot(app, "ipad-03-tasks-across-\(look)")
        }

        // the scanner held across (the simulated camera)
        item(app, "sidebar.scan").tap()
        let close = app.buttons["scannerClose"]
        if close.waitForExistence(timeout: 8) {
            sleep(1)
            shot(app, "ipad-04-scanner-across-\(look)")
            close.tap()
            let discard = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "verwerfen")).firstMatch
            if discard.waitForExistence(timeout: 2) {
                discard.tap()
            }
            XCTAssertTrue(close.waitForNonExistence(timeout: 5), "the scanner closes")
        }

        // the inbox: a waiting document opens its review beside the list
        sleep(2) // the scanner's cover goes
        let waiting = item(app, "inboxDocument")
        item(app, "sidebar.inbox").tap()
        if !waiting.waitForExistence(timeout: 5) {
            item(app, "sidebar.inbox").tap()
        }
        expect(waiting, in: app, "ipad-05-inbox-across-\(look)")
        waiting.tap()
        sleep(3)
        shot(app, "ipad-05-inbox-across-\(look)")

        // one by one: the sidebar and the list aside, the file large beside the facts and the decisions
        let all = app.buttons["reviewAll"]
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        all.tap()
        sleep(4)
        shot(app, "ipad-06-review-across-\(look)")
        expectReadableNot(app)
        XCUIDevice.shared.orientation = .portrait
        sleep(3)
        shot(app, "ipad-07-review-upright-\(look)")
    }

    /// The review alone has the width for the file: it is not a form a page wide.
    private func expectReadableNot(_ app: XCUIApplication) {
        XCTAssertTrue(item(app, "openFile").exists, "the review shows the file")
    }
}
