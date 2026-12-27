import MatTestSupport
import UIKit
import XCTest

/// No scan gets lost by a slip of the finger, by the end of the app or with its connection (`SCREENSHOT_CLASS=ScanSafetyTests`, on an iPhone or an iPad). It
/// needs no server: a library on a NAS that is never reachable, so a scan stays in the queue, the drawn pages of `MATPAPER_FAKE_SCAN` and the simulated
/// camera (`MATPAPER_FAKE_CAMERA`).
final class ScanSafetyTests: XCTestCase {
    private var environment: [String: String] { ProcessInfo.processInfo.environment }
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    override func setUp() {
        continueAfterFailure = false
        if isPad { XCUIDevice.shared.orientation = .landscapeLeft } // held across, the sidebar is always there
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
    }

    /// With a picture of what was there instead.
    override func record(_ issue: XCTIssue) {
        shot("failed-" + name.filter { $0.isLetter || $0.isNumber })
        super.record(issue)
    }

    /// `again`: with the scans and the queue the run before it left behind – a start ends the app that still runs, as iOS does –; without the `library` a MatPaper
    /// that is never reachable either; `camera`: the simulated one (`1` or `slow`), else drawn pages.
    private func launch(again: Bool = false, appearance: String = "light", library: Bool = true, camera: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(\(environment["SCREENSHOT_LANGUAGE"] ?? "de"))", "-AppleLocale", environment["SCREENSHOT_LOCALE"] ?? "de_DE"]
        app.launchEnvironment = library
            ? ["MATPAPER_NAS_HOST": "127.0.0.1:1", "MATPAPER_NAS_SHARE": "Ablage", "MATPAPER_NAS_SHOW": "1"]
            : ["MATPAPER_SERVER": "http://127.0.0.1:1", "MATPAPER_TOKEN": "none", "MATPAPER_NAME": "Büro"]
        app.launchEnvironment[camera == nil ? "MATPAPER_FAKE_SCAN" : "MATPAPER_FAKE_CAMERA"] = camera ?? "1"
        app.launchEnvironment["MATPAPER_APPEARANCE"] = appearance
        if !again { app.launchEnvironment["MATPAPER_DRAFTS"] = "clear" }
        app.launch(for: self)
        return app
    }

    /// Before the upload: the sheet does not go with a swipe, "Abbrechen" asks. In the queue: a swipe asks.
    func test1NothingGoesWithoutAQuestion() {
        let app = launch()
        scan(app)
        shot("80-upload")
        let upload = app.buttons["upload"]
        app.navigationBars.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
        sleep(1)
        XCTAssertTrue(upload.exists, "a swipe down does not close the sheet")

        let discard = question(app, "verwerfen") { app.buttons["Abbrechen"].firstMatch.tap() }
        shot("81-discard-question")
        XCTAssertTrue(discard.label.hasPrefix("2 "), "it says how many pages")
        closeQuestion(app, discard)
        XCTAssertTrue(upload.waitForExistence(timeout: 5), "only the question went")
        beside(app).tap() // on the iPad beside the sheet, which would close another one
        sleep(1)
        XCTAssertTrue(upload.exists, "a tap beside the sheet does not close it")
        XCTAssertEqual(pages(app).count, 2)

        // into the queue; the NAS cannot be reached
        upload.tap()
        let row = item(app)
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        XCTAssertTrue(waits(app).waitForExistence(timeout: 60), "it waits for the NAS")
        XCTAssertFalse(app.buttons["continueScan"].waitForExistence(timeout: 2), "what is in the queue is no scan left behind")

        let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: row.coordinate(withNormalizedOffset: CGVector(dx: -0.5, dy: 0.5)))
        sleep(1)
        XCTAssertTrue(row.exists, "a full swipe only offers to delete")
        shot("82-queue-swipe")
        var delete = question(app, "Löschen", title: "noch nicht hochgeladen") { app.buttons["Löschen"].firstMatch.tap() }
        shot("83-queue-question")
        closeQuestion(app, delete)
        XCTAssertTrue(row.exists)

        // the long press offers the way out for the file itself, too
        row.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Datei teilen"].waitForExistence(timeout: 5))
        shot("84-queue-menu")
        delete = question(app, "Löschen", title: "noch nicht hochgeladen") { app.buttons["Löschen"].firstMatch.tap() }
        delete.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 10), "deleted once the person said so")
    }

    /// The connection a scan waits for was removed: it stays in the queue and finds another way.
    func test3TheQueueOutlivesItsConnection() {
        var app = launch()
        scan(app)
        app.buttons["upload"].tap()
        XCTAssertTrue(item(app).waitForExistence(timeout: 20))
        XCTAssertTrue(waits(app).waitForExistence(timeout: 60))

        // the question before the connection goes: how many files wait, and a way out for them
        (isPad ? app.descendants(matching: .any).matching(identifier: "sidebar.settings").firstMatch : app.tabBars.buttons["Einstellungen"].firstMatch).tap()
        let connection = app.buttons.matching(identifier: "connection").firstMatch
        XCTAssertTrue(connection.waitForExistence(timeout: 10))
        connection.tap()
        XCTAssertTrue(app.buttons["removeConnection"].waitForExistence(timeout: 10))
        app.buttons["removeConnection"].tap()
        let share = app.alerts.buttons["Scans zuerst teilen"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 5))
        sleep(1)
        shot("88a-disconnect-with-scans")
        share.tap()
        sleep(3)
        shot("88b-share-the-scans")
        XCTAssertFalse(app.alerts.firstMatch.exists, "the files could be handed over")

        app = launch(again: true, library: false)
        openScan(app)
        let sendTo = app.buttons["sendTo"].firstMatch
        let isOffered = sendTo.waitForExistence(timeout: 20)
        shot("88-queue-without-connection")
        XCTAssertTrue(isOffered, "trying again would only fail again")
        sendTo.tap()
        let other = app.buttons["Büro"].firstMatch
        XCTAssertTrue(other.waitForExistence(timeout: 5), "the other connection")
        XCTAssertTrue(app.buttons["Datei teilen"].exists)
        shot("89-queue-send-to")
        other.tap()
        XCTAssertTrue(sendTo.waitForNonExistence(timeout: 10))
        XCTAssertTrue(waits(app).waitForExistence(timeout: 30), "it waits for that one now")

        // the background session waits for the network with it: still in the hands of the person
        let row = item(app)
        row.press(forDuration: 1.2)
        let delete = question(app, "Löschen", title: "noch nicht hochgeladen") { app.buttons["Löschen"].firstMatch.tap() }
        delete.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 10))
    }

    /// iOS ended the app while the pages waited for the upload: the next start offers them.
    func test2AScanOutlivesTheApp() {
        var app = launch()
        scan(app)

        app = launch(again: true)
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 15), "the start offers the scan")
        shot("85-continue-question")
        app.alerts.firstMatch.buttons["Scan fortsetzen"].tap()
        XCTAssertTrue(app.buttons["upload"].waitForExistence(timeout: 10))
        XCTAssertEqual(pages(app).count, 2, "both pages are there")
        sleep(2)
        shot("86-continued")

        // later: the page Scannen keeps it
        app = launch(again: true, appearance: "dark")
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 15))
        app.alerts.firstMatch.buttons["Später"].tap()
        openScan(app)
        XCTAssertTrue(app.buttons["continueScan"].waitForExistence(timeout: 10))
        sleep(3)
        shot("87-scan-left-dark")
        app.buttons["continueScan"].tap()
        XCTAssertTrue(app.buttons["upload"].waitForExistence(timeout: 10))
        question(app, "verwerfen") { app.buttons["Abbrechen"].firstMatch.tap() }.tap()
        XCTAssertTrue(app.buttons["upload"].waitForNonExistence(timeout: 10))
        XCTAssertFalse(app.buttons["continueScan"].waitForExistence(timeout: 2), "given up, it is gone")

        // given up on the page Scannen itself
        app = launch()
        scan(app)
        app = launch(again: true)
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 15))
        app.alerts.firstMatch.buttons["Später"].tap()
        openScan(app)
        XCTAssertTrue(app.buttons["discardScan"].waitForExistence(timeout: 10))
        question(app, "verwerfen") { app.buttons["discardScan"].tap() }.tap()
        XCTAssertTrue(app.buttons["continueScan"].waitForNonExistence(timeout: 5))
    }

    /// iOS ended the app in the middle of a scan: the next start offers the pages the camera took so far, and each of them can still be changed.
    func test4TheCameraLosesNothing() {
        var app = launch(camera: "1")
        openScan(app)
        app.buttons["scan"].tap()
        let counter = app.buttons["scannerPages"]
        XCTAssertTrue(counter.waitForExistence(timeout: 10))
        // the simulated camera takes the sheets by itself
        expectation(for: NSPredicate(format: "label BEGINSWITH '2 '"), evaluatedWith: counter)
        waitForExpectations(timeout: 30)

        app = launch(again: true)
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 15), "the start offers the scan")
        app.alerts.firstMatch.buttons["Scan fortsetzen"].tap()
        XCTAssertTrue(app.buttons["upload"].waitForExistence(timeout: 10))
        XCTAssertGreaterThanOrEqual(pages(app).count, 2)
        pages(app).firstMatch.tap()
        let done = app.buttons["pageDone"]
        XCTAssertTrue(done.waitForExistence(timeout: 10))
        expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: done)
        waitForExpectations(timeout: 10)
        app.buttons["turnRight"].tap()
        sleep(1)
        shot("90-page-editor")
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 10))
        sleep(1)
        shot("91-page-turned")
        question(app, "verwerfen") { app.buttons["Abbrechen"].firstMatch.tap() }.tap()
        XCTAssertTrue(app.buttons["upload"].waitForNonExistence(timeout: 10))
    }

    /// The scanner closed while its first page is being taken: that page counts too, and with the answer it is gone.
    func test5ThePageBeingTakenIsAskedAboutToo() {
        let app = launch(camera: "slow")
        openScan(app)
        app.buttons["scan"].tap()
        let shutter = app.buttons["shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 10))
        // the simulated camera takes the sheet by itself, and that takes a while
        expectation(for: NSPredicate(format: "isEnabled == false"), evaluatedWith: shutter)
        waitForExpectations(timeout: 20)
        let discard = question(app, "verwerfen") { app.buttons["scannerClose"].tap() }
        shot("92-scanner-question")
        XCTAssertTrue(discard.label.hasPrefix("1 "), "it says how many pages")
        discard.tap()
        XCTAssertTrue(shutter.waitForNonExistence(timeout: 10))
        XCTAssertFalse(app.buttons["continueScan"].waitForExistence(timeout: 3), "given up, it is gone")
    }

    // MARK: - helpers

    private func scan(_ app: XCUIApplication) {
        openScan(app)
        let start = app.buttons["scan"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.tap()
        XCTAssertTrue(app.buttons["upload"].waitForExistence(timeout: 15), "two drawn pages")
        XCTAssertEqual(pages(app).count, 2)
        sleep(1)
    }

    private func pages(_ app: XCUIApplication) -> XCUIElementQuery { app.buttons.matching(identifier: "scanPage") }

    /// The scan in the queue: its row.
    private func item(_ app: XCUIApplication) -> XCUIElement { app.cells.containing(.any, identifier: "outboxItem").firstMatch }

    private func waits(_ app: XCUIApplication) -> XCUIElement { app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Wartet'")).firstMatch }

    /// Does what asks and answers the button of the question (iOS 26 asks beside the button, iOS 17 at the bottom); `title`: what the question says.
    @discardableResult
    private func question(_ app: XCUIApplication, _ button: String, title: String? = nil, _ ask: () -> Void) -> XCUIElement {
        ask()
        if let title {
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch.waitForExistence(timeout: 5), "the question")
        }
        // in the middle
        let places = [app.alerts.firstMatch, app.popovers.firstMatch, app.sheets.firstMatch]
        _ = places[0].waitForExistence(timeout: 2) || places[1].waitForExistence(timeout: 2) || places[2].waitForExistence(timeout: 1)
        let place = places.first { $0.exists } ?? app
        let answer = place.buttons.matching(NSPredicate(format: "label CONTAINS %@", button)).firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: 5), "the question offers \(button)")
        return answer
    }

    /// With its "Abbrechen", or – iOS 26 has none in a popover – with a tap beside it.
    private func closeQuestion(_ app: XCUIApplication, _ answer: XCUIElement) {
        let cancel = [app.alerts, app.sheets].map { $0.buttons["Abbrechen"].firstMatch }.first { $0.exists }
        if let cancel {
            cancel.tap()
        } else {
            beside(app).tap()
        }
        XCTAssertTrue(answer.waitForNonExistence(timeout: 5), "the question is closed")
    }

    /// Below everything the pages and the sheets show: on the iPhone an empty part of the sheet, on the iPad beside it.
    private func beside(_ app: XCUIApplication) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.93))
    }

    /// The page Scannen: a tab of the iPhone, a row in the sidebar of the iPad.
    private func openScan(_ app: XCUIApplication) {
        let page = isPad ? app.descendants(matching: .any)["sidebar.scan"].firstMatch : app.tabBars.buttons["Scannen"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 15), "the page Scannen")
        page.tap()
        sleep(1)
    }

    private func shot(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = environment["SCREENSHOT_DIR"], !dir.isEmpty {
            try? IPadScreenshotCase.upright(screenshot).write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
    }
}
