import MatTestSupport
import UIKit
import XCTest

/// What the pages show with long names, large text, without an answer and when something does not work (`SCREENSHOT_CLASS=StatesTests`, on an iPhone or an iPad).
/// Needs no server: `SmallPaper` answers from inside the test, and nobody is behind the NAS.
final class StatesTests: XCTestCase {
    private var environment: [String: String] { ProcessInfo.processInfo.environment }
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    private var paper: SmallPaper!

    override func setUpWithError() throws {
        continueAfterFailure = false
        paper = try SmallPaper()
        if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
    }

    override func tearDown() {
        paper?.stop()
        XCUIDevice.shared.orientation = .portrait
    }

    override func record(_ issue: XCTIssue) {
        shot("failed-" + name.filter { $0.isLetter || $0.isNumber })
        super.record(issue)
    }

    private func launch(new: Bool = false, library: Bool = false, both: Bool = false, camera: String? = nil, dark: Bool = false, size: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(\(environment["SCREENSHOT_LANGUAGE"] ?? "de"))", "-AppleLocale", environment["SCREENSHOT_LOCALE"] ?? "de_DE"]
        if let size { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(size)"] }
        if new {
            app.launchEnvironment = ["MATPAPER_RESET": "1", "MATPAPER_NO_BROWSER": "1"]
        } else if !library || both {
            app.launchEnvironment = ["MATPAPER_SERVER": paper.address, "MATPAPER_TOKEN": "mp_tour", "MATPAPER_NAME": "Zuhause"]
        }
        if library || both {
            app.launchEnvironment["MATPAPER_NAS_HOST"] = "127.0.0.1:1"
            app.launchEnvironment["MATPAPER_NAS_SHARE"] = "Ablage"
            app.launchEnvironment["MATPAPER_NAS_USER"] = "kim"
            if !both { app.launchEnvironment["MATPAPER_NAS_SHOW"] = "1" }
        }
        app.launchEnvironment["MATPAPER_FAKE_CAMERA"] = camera
        app.launchEnvironment["MATPAPER_APPEARANCE"] = dark ? "dark" : "light"
        app.launchEnvironment["MATPAPER_DRAFTS"] = "clear"
        app.launchEnvironment["MATPAPER_SHELF"] = "clear"
        app.launch()
        return app
    }

    /// Long names, many tags and amounts in the rows; a filter; what the page of a document says when its file does not come.
    func test1Documents() {
        paper.failing = ["documents/1/file", "GET documents/1/file"]
        let app = launch()
        let document = item(app, "document")
        XCTAssertTrue(document.waitForExistence(timeout: 20))
        sleep(2)
        shot("a1-documents")
        let chip = app.buttons.matching(identifier: "quickTag").firstMatch
        XCTAssertGreaterThanOrEqual(chip.frame.height, 44, "a finger hits it")
        document.tap()
        let share = more(app, "shareOriginal")
        share.tap()
        XCTAssertTrue(item(app, "pageError").waitForExistence(timeout: 10))
        XCTAssertTrue(item(app, "pageError").isHittable, "in sight, not at the end of the page")
        sleep(1)
        shot("a2-document-error")
        if isPad {
            // marked in the list: one that waits in the inbox says so in white
            app.descendants(matching: .any).matching(identifier: "document").matching(NSPredicate(format: "label CONTAINS %@", "Küchentisch")).firstMatch.tap()
            sleep(2)
            shot("a3-document-chosen")
        }
    }

    func test2LargeText() {
        var app = launch(size: "AccessibilityL")
        XCTAssertTrue(item(app, "document").waitForExistence(timeout: 20))
        sleep(2)
        shot("b1-documents-large")
        open(app, "Aufgaben", "tasks")
        XCTAssertTrue(item(app, "importRule").waitForExistence(timeout: 10))
        sleep(1)
        shot("b2a-rules-large")
        app.segmentedControls.buttons["Verlauf"].tap()
        XCTAssertTrue(item(app, "taskRun").waitForExistence(timeout: 10))
        sleep(1)
        shot("b2-history-large")
        guard isPad else { return }
        app.terminate()

        // the largest size of all: the sidebar comes in by its button
        app = launch(size: "AccessibilityXXXL")
        XCTAssertTrue(item(app, "document").waitForExistence(timeout: 20))
        sleep(2)
        shot("b3-documents-largest")
        if !item(app, "sidebar.settings").isHittable { app.buttons["ToggleSidebar"].firstMatch.tap() }
        sleep(1)
        shot("b4-sidebar-largest")
        open(app, "Einstellungen", "settings")
        sleep(1)
        shot("b5-settings-largest")
    }

    /// The review with all tags of a document, and a decision that does not work.
    func test3Inbox() {
        paper.failing = ["DELETE documents/", "PATCH documents/"]
        let app = launch(dark: true)
        open(app, "Eingang", "inbox")
        let waiting = item(app, "inboxDocument")
        XCTAssertTrue(waiting.waitForExistence(timeout: 20))
        sleep(2)
        shot("c1-inbox")
        waiting.swipeRight()
        app.buttons["Übernehmen"].firstMatch.tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 10), "it says that it did not work")
        sleep(1)
        shot("c2-inbox-alert")
        app.alerts.firstMatch.buttons["OK"].tap()
        waiting.tap()
        XCTAssertTrue(app.buttons["confirmNow"].waitForExistence(timeout: 10))
        app.buttons["confirmNow"].tap()
        XCTAssertTrue(item(app, "pageError").waitForExistence(timeout: 10))
        sleep(1)
        shot("c3-review-error")
    }

    func test4Tasks() {
        paper.failing = ["POST tasks/"]
        let app = launch()
        open(app, "Aufgaben", "tasks")
        let rule = item(app, "importRule")
        XCTAssertTrue(rule.waitForExistence(timeout: 20))
        rule.tap()
        let start = app.buttons["runTask"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        sleep(1)
        shot("d1-rule")
        start.tap()
        XCTAssertTrue(start.waitForExistence(timeout: 5) && paper.isAsked("POST tasks/imports/1/run"), "the tap arrives")
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        // the refresh after it, and those that follow, leave the reason
        sleep(4)
        XCTAssertTrue(alert.exists)
        shot("d2-task-alert")
        alert.buttons["OK"].tap()
        back(app, "Rechnungen aus dem Postfach")
        app.segmentedControls.buttons["Verlauf"].tap()
        XCTAssertTrue(item(app, "taskRun").waitForExistence(timeout: 10))
        sleep(1)
        shot("d3-history")
        app.buttons.matching(identifier: "taskRun").firstMatch.tap()
        sleep(2)
        shot("d4-run")
        back(app, "Rechnungen aus dem Postfach")
        app.buttons["historyState"].firstMatch.tap()
        app.buttons["Fehler"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Keine fehlgeschlagenen Läufe"].waitForExistence(timeout: 10))
        shot("d5-no-failed-runs")
    }

    /// The first start, an address that is none, the code – and the same way back in once the server knows this iPhone no longer.
    func test0SignIn() {
        let app = launch(new: true)
        let connect = app.buttons["connectMatPaper"]
        XCTAssertTrue(connect.waitForExistence(timeout: 20))
        sleep(1)
        shot("h1-welcome")
        connect.tap()
        let field = app.textFields["server"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("mein server")
        XCTAssertTrue(item(app, "addressProblem").waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["connect"].isEnabled)
        shot("h2-no-address")
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 11) + paper.address)
        XCTAssertFalse(item(app, "addressProblem").exists)
        allow(app, "h3-code")
        XCTAssertTrue(item(app, "document").waitForExistence(timeout: 20))

        paper.isAllowed = false
        paper.isSignedOut = true
        let list = app.coordinate(withNormalizedOffset: CGVector(dx: isPad ? 0.4 : 0.5, dy: 0.4))
        list.press(forDuration: 0.1, thenDragTo: list.withOffset(CGVector(dx: 0, dy: 450)), withVelocity: .slow, thenHoldForDuration: 0.3) // pulled down: it asks anew
        let banner = item(app, "signedOut")
        XCTAssertTrue(banner.waitForExistence(timeout: 20))
        sleep(2)
        shot("h4-signed-out")
        app.buttons["Neu verbinden"].firstMatch.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, paper.address, "the server is known")
        paper.isSignedOut = false
        allow(app, "h5-code-again")
        XCTAssertTrue(banner.waitForNonExistence(timeout: 20))
        XCTAssertTrue(item(app, "document").waitForExistence(timeout: 20))

        // the tasks were never read here: nothing to see but the way back in, and after it they are there
        paper.isAllowed = false
        paper.isSignedOut = true
        open(app, "Aufgaben", "tasks")
        XCTAssertTrue(app.buttons["connectAgain"].waitForExistence(timeout: 20))
        sleep(1)
        shot("h6-tasks-signed-out")
        app.buttons["connectAgain"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        paper.isSignedOut = false
        allow(app, "h7-code-from-tasks")
        XCTAssertTrue(item(app, "importRule").waitForExistence(timeout: 20))
    }

    private func allow(_ app: XCUIApplication, _ name: String) {
        app.buttons["connect"].tap()
        XCTAssertTrue(app.staticTexts["userCode"].waitForExistence(timeout: 15))
        sleep(1)
        shot(name)
        paper.isAllowed = true
    }

    /// The connections: whether they work, a password the NAS does not take, the question before one is disconnected.
    func test5Settings() {
        let app = launch(both: true)
        open(app, "Einstellungen", "settings")
        let rows = app.buttons.matching(identifier: "connection")
        XCTAssertTrue(rows.element(boundBy: 1).waitForExistence(timeout: 20))
        sleep(2)
        shot("e1-settings")
        app.swipeUp()
        let about = app.buttons["about"]
        XCTAssertTrue(about.waitForExistence(timeout: 5))
        sleep(1)
        shot("e1b-settings-end")
        about.tap()
        XCTAssertTrue(item(app, "privacyPolicy").waitForExistence(timeout: 5))
        sleep(1)
        shot("e1c-about")
        back(app, "Über")
        app.swipeDown()
        sleep(1)
        rows.element(boundBy: 0).tap()
        sleep(2)
        shot("e2-server")
        app.buttons["removeConnection"].tap()
        sleep(1)
        shot("e3-disconnect-question")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)).tap() // beside it
        sleep(1)
        back(app, "Zuhause")
        XCTAssertTrue(rows.element(boundBy: 1).waitForExistence(timeout: 5))
        rows.element(boundBy: 1).tap()
        let password = app.secureTextFields["newPassword"]
        XCTAssertTrue(password.waitForExistence(timeout: 10))
        password.tap()
        password.typeText("Tour12345")
        app.buttons["savePassword"].tap()
        XCTAssertTrue(item(app, "passwordError").waitForExistence(timeout: 40))
        sleep(1)
        shot("e4-nas-password")
    }

    /// Nothing has ever come: no page says that there is nothing.
    func test6WithoutAnAnswer() {
        paper.failing = [""]
        var app = launch(dark: true)
        XCTAssertTrue(app.buttons["tryAgain"].waitForExistence(timeout: 20))
        XCTAssertGreaterThanOrEqual(app.buttons["tryAgain"].frame.height, 44)
        shot("f1-documents-failed")
        open(app, "Eingang", "inbox")
        XCTAssertTrue(app.buttons["tryAgain"].waitForExistence(timeout: 20))
        shot("f2-inbox-failed")
        paper.failing = []
        app.buttons["tryAgain"].tap()
        XCTAssertTrue(item(app, "inboxDocument").waitForExistence(timeout: 20), "it goes on")
        app.terminate()

        app = launch(library: true)
        XCTAssertTrue(app.buttons["tryAgain"].waitForExistence(timeout: 60))
        shot("f3-library-failed")
        open(app, "Scannen", "scan")
        sleep(1)
        shot("f4-library-scan")
    }

    func test7Camera() {
        var app = launch(library: true, camera: "denied")
        open(app, "Scannen", "scan")
        app.buttons["scan"].tap()
        XCTAssertTrue(app.buttons["openCameraSettings"].waitForExistence(timeout: 10))
        shot("g1-camera-denied")
        app.terminate()
        app = launch(library: true, camera: "interrupted")
        open(app, "Scannen", "scan")
        app.buttons["scan"].tap()
        XCTAssertTrue(app.buttons["shutter"].waitForExistence(timeout: 10))
        sleep(1)
        XCTAssertFalse(app.buttons["shutter"].isEnabled)
        shot("g2-camera-interrupted")
    }

    /// The iPad: the document tapped in the list is the one beside it – also the one the review began with, once the review has gone on from it.
    func test8ReviewBesideTheList() throws {
        try XCTSkipUnless(isPad, "the iPhone has the list and the review on pages of their own")
        let app = launch()
        open(app, "Eingang", "inbox")
        let first = item(app, "inboxDocument")
        XCTAssertTrue(first.waitForExistence(timeout: 20))
        first.tap()
        shows(app, "1 ")
        app.buttons["reviewNext"].firstMatch.tap()
        shows(app, "2 ")
        first.tap()
        shows(app, "1 ")
        sleep(1)
        shot("i1-first-again")

        let filter = app.segmentedControls.firstMatch.buttons
        filter.element(boundBy: 1).tap()
        XCTAssertTrue(app.staticTexts["reviewPosition"].firstMatch.exists, "the review stays until another one is chosen")
        sleep(1)
        first.tap()
        XCTAssertTrue(app.staticTexts["reviewPosition"].firstMatch.waitForNonExistence(timeout: 10), "an ignored one has its page")
        sleep(1)
        shot("i2-ignored")
        filter.element(boundBy: 0).tap()
        sleep(1)
        first.tap()
        shows(app, "1 ")
        app.buttons["reviewNext"].firstMatch.tap()
        shows(app, "2 ")
        app.buttons["reviewAll"].firstMatch.tap()
        shows(app, "1 ")
        sleep(1)
        shot("i3-one-by-one")
    }

    /// On the iPad: decided by a swipe in the list, a document goes from the review beside it too.
    func test10SwipeBesideTheReview() throws {
        try XCTSkipUnless(isPad, "the iPhone has the list and the review on pages of their own")
        let app = launch()
        open(app, "Eingang", "inbox")
        let first = item(app, "inboxDocument")
        XCTAssertTrue(first.waitForExistence(timeout: 20))
        first.tap()
        shows(app, "1 von 2")
        swipeAway(app, first, "Endgültig löschen")
        shows(app, "1 von 1")
        sleep(1)
        shot("k1-next-one")
        swipeAway(app, first, "In den Papierkorb")
        XCTAssertTrue(app.staticTexts["reviewPosition"].firstMatch.waitForNonExistence(timeout: 10), "none is left")
        sleep(1)
        shot("k2-none-left")
    }

    private func swipeAway(_ app: XCUIApplication, _ row: XCUIElement, _ answer: String) {
        row.swipeLeft()
        let delete = app.buttons["swipeDelete"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        let button = app.buttons[answer].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), answer)
        button.tap()
    }

    /// The line after a decision with the way back, and the end of the review: both can be hit with a finger.
    func test9Decisions() {
        let app = launch()
        open(app, "Eingang", "inbox")
        XCTAssertTrue(item(app, "inboxDocument").waitForExistence(timeout: 20))
        item(app, "inboxDocument").tap()
        shows(app, "1 ")
        app.buttons["reviewNext"].firstMatch.tap()
        shows(app, "2 ")
        sleep(1)
        delete(app, "In den Papierkorb")
        let notice = item(app, "reviewNotice")
        XCTAssertTrue(notice.waitForExistence(timeout: 10))
        shot("j1-undo")
        XCTAssertGreaterThanOrEqual(notice.frame.height, 44)
        // the upper edge of the line belongs to the button too
        notice.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.12)).tap()
        shows(app, "2 ")
        sleep(1)
        delete(app, "In den Papierkorb")
        shows(app, "1 ")
        sleep(1)
        delete(app, "Endgültig löschen")
        let end = app.buttons["reviewDone"]
        XCTAssertTrue(end.waitForExistence(timeout: 10))
        XCTAssertGreaterThanOrEqual(end.frame.height, 44)
        sleep(5) // the line is gone
        shot("j2-all-done")
        end.tap()
        XCTAssertTrue(end.waitForNonExistence(timeout: 10))
    }

    /// By the menu of the page, with this answer to its question.
    private func delete(_ app: XCUIApplication, _ answer: String) {
        more(app, "delete").tap()
        let button = app.buttons[answer].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), answer)
        button.tap()
    }

    /// Where the review is ("1 von 2").
    private func shows(_ app: XCUIApplication, _ position: String, line: UInt = #line) {
        let isThere = NSPredicate(format: "label BEGINSWITH %@", position)
        let found = app.staticTexts.matching(identifier: "reviewPosition").matching(isThere).firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 10), position, line: line)
    }

    // MARK: - helpers

    private func item(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    /// A page of the app: a tab of the iPhone, a row in the sidebar of the iPad.
    private func open(_ app: XCUIApplication, _ tab: String, _ row: String) {
        let page = isPad ? item(app, "sidebar.\(row)") : app.tabBars.buttons[tab].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 20), tab)
        page.tap()
        sleep(1)
    }

    /// From the page with this title; the bar of the sidebar has buttons of its own.
    private func back(_ app: XCUIApplication, _ title: String) { app.navigationBars[title].buttons.firstMatch.tap() }

    private func more(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        let menu = app.buttons["more"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        menu.tap()
        let entry = app.buttons[id]
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        return entry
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
