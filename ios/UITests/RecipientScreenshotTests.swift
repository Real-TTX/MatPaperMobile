import MatTestSupport
import UIKit
import XCTest

/// For whom a document is, against the seeded test MatPaper (`SCREENSHOT_CLASS=RecipientScreenshotTests`, `MATPAPER_SERVER` + `MATPAPER_TOKEN`; on an iPhone or an iPad,
/// in German or English): the rows, the filter, a document, the inbox with the reasons, another recipient and what it brings, the editor, the page before an upload.
/// What it chooses it puts back. `test5Library`: the same in a library on the test NAS (`MATPAPER_NAS_…`, a folder with recipients): it puts a scan into Eingang.
final class RecipientScreenshotTests: XCTestCase {
    private var environment: [String: String] { ProcessInfo.processInfo.environment }
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    private var isEnglish: Bool { environment["SCREENSHOT_LANGUAGE"] == "en" }
    private var app: XCUIApplication!
    private var suffix = ""
    private let craft = "Muster Handwerk GmbH", homes = "Beispiel Immobilien GmbH"

    override func setUpWithError() throws {
        continueAfterFailure = false
        _ = XCUIApplication.noWaitForCrashReports // also of a test that is left out
        let needed = name.contains("Library") ? "MATPAPER_NAS_HOST" : "MATPAPER_TOKEN"
        try XCTSkipIf((environment[needed] ?? "").isEmpty, "nothing to show: \(needed)")
        if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
    }

    override func tearDown() { XCUIDevice.shared.orientation = .portrait }

    override func record(_ issue: XCTIssue) {
        shot("failed-" + name.filter { $0.isLetter || $0.isNumber })
        super.record(issue)
    }

    private func launch(_ look: String, library: Bool = false) {
        app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(\(environment["SCREENSHOT_LANGUAGE"] ?? "de"))", "-AppleLocale", environment["SCREENSHOT_LOCALE"] ?? "de_DE"]
        for (name, value) in environment where name.hasPrefix(library ? "MATPAPER_NAS_" : "MATPAPER_") && (library || !name.hasPrefix("MATPAPER_NAS_")) {
            app.launchEnvironment[name] = value
        }
        if library { app.launchEnvironment["MATPAPER_NAS_SHOW"] = "1" }
        for (name, value) in ["APPEARANCE": look, "FAKE_SCAN": "1", "DRAFTS": "clear", "SHELF": "clear"] { app.launchEnvironment["MATPAPER_" + name] = value }
        suffix = look == "dark" ? "-dark" : ""
        app.launch(for: self)
        XCTAssertTrue(item("document").waitForExistence(timeout: 30))
        sleep(2)
    }

    /// The rows, the filter, the names to browse, the page of a document.
    func test1Documents() {
        launch("light")
        shot("r01-documents")
        app.buttons["browse-recipient"].tap()
        XCTAssertTrue(button("browseName", homes).waitForExistence(timeout: 5))
        sleep(1)
        shot("r02-browse")
        button("browseName", homes).tap()
        let chip = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'filter' AND label CONTAINS %@", homes)).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "the chip of the filter")
        sleep(2)
        app.buttons["filter"].tap()
        XCTAssertTrue(item("filterRecipients").waitForExistence(timeout: 5))
        sleep(1)
        shot("r03-filter")
        item("filterRecipients").tap()
        XCTAssertTrue(button("name", craft).waitForExistence(timeout: 5))
        button("name", craft).tap()
        app.navigationBars[isEnglish ? "Recipients" : "Empfänger"].buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["applyFilter"].waitForExistence(timeout: 5))
        app.buttons["applyFilter"].tap()
        sleep(2)
        shot("r04-filtered")
        row("document", "Mietvertrag").tap()
        sleep(3)
        // the facts are below the first page, and a list makes them when they come in sight
        for _ in 0..<3 where !(item("link-recipient").exists && item("link-recipient").isHittable) { drag() }
        XCTAssertTrue(item("link-recipient").exists, "the recipient opens the documents that have it")
        sleep(1)
        shot("r05-document")
    }

    func test2Inbox() { inbox("light") }
    func test3InboxDark() { inbox("dark") }

    private func inbox(_ look: String) {
        launch(look)
        open(isPad ? "sidebar.inbox" : "", tab: 1)
        XCTAssertTrue(row("inboxDocument", "abschlagsplan").waitForExistence(timeout: 10))
        sleep(1)
        shot("r10-inbox")

        // recognised by the address, and only by a name: that is a guess
        for (letter, page) in [("abschlagsplan", "r11-review-address"), ("lieferschein", "r12-review-guess")] {
            review(letter)
            shot(page)
            leave()
        }

        // none: chosen in the review it brings its tag, and takes it along again
        review("quittung")
        shot("r13-review-none")
        pick(craft)
        XCTAssertTrue(waitFor("Handwerk", isThere: true), "the tag set up for it")
        XCTAssertTrue(item("reason").waitForExistence(timeout: 10))
        sleep(2)
        shot("r14-review-chosen")
        pick(nil)
        XCTAssertTrue(waitFor("Handwerk", isThere: false), "taken back")

        // the same in the editor, and Cancel puts it back
        app.buttons["confirm"].tap()
        XCTAssertTrue(app.buttons["save"].waitForExistence(timeout: 5))
        sleep(1)
        shot("r15-editor")
        pick(homes)
        XCTAssertTrue(waitFor("Immobilien", isThere: true), "its tag and its project stand in the editor")
        sleep(2)
        shot("r16-editor-chosen")
        app.navigationBars.containing(.button, identifier: "save").buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["save"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(waitFor("Immobilien", isThere: false), "Cancel puts the recipient back, and what it brought")
        sleep(1)
        shot("r17-review-put-back")
    }

    /// Before the upload: MatPaper finds out, or the person says it.
    func test4Upload() {
        launch("light")
        open(isPad ? "sidebar.scan" : "", tab: 2)
        XCTAssertTrue(app.buttons["scan"].waitForExistence(timeout: 10))
        app.buttons["scan"].tap()
        XCTAssertTrue(app.buttons["upload"].waitForExistence(timeout: 15))
        sleep(3)
        shot("r20-upload")
        pick(craft)
        sleep(1)
        shot("r21-upload-chosen")
    }

    func test5Library() {
        launch("light", library: true)
        shot("r30-library")
        app.buttons["browse-recipient"].tap()
        XCTAssertTrue(button("browseName", homes).waitForExistence(timeout: 5))
        sleep(1)
        shot("r31-library-browse")
        button("browseName", homes).tap()
        sleep(2)
        shot("r32-library-filtered")
        item("document").tap()
        XCTAssertTrue(item("link-recipient").waitForExistence(timeout: 10))
        sleep(1)
        shot("r33-library-document")
        if !isPad { app.navigationBars.buttons.element(boundBy: 0).tap() }

        open(isPad ? "sidebar.scan" : "", tab: 2)
        XCTAssertTrue(app.buttons["scan"].waitForExistence(timeout: 10))
        app.buttons["scan"].tap()
        XCTAssertTrue(app.buttons["upload"].waitForExistence(timeout: 15))
        sleep(3)
        pick(craft)
        shot("r34-library-upload")
        app.buttons["upload"].tap()
        XCTAssertTrue(app.buttons["upload"].waitForNonExistence(timeout: 10))
        sleep(4)
        open(isPad ? "sidebar.inbox" : "", tab: 1)
        let scan = row("inboxDocument", craft)
        for _ in 0..<10 where !scan.exists {
            app.swipeDown()
            sleep(2)
        }
        XCTAssertTrue(scan.exists, "the scan waits with its recipient")
        shot("r35-library-inbox")
    }

    // MARK: - helpers

    private func item(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
    private func button(_ id: String, _ text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS[c] %@", id, text)).firstMatch
    }

    /// A document in a list; beside the page of an iPad it is no button.
    private func row(_ id: String, _ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@ AND label CONTAINS[c] %@", id, text)).firstMatch
    }

    /// Waits until a text stands on the page, or no longer does – not in the list beside it on an iPad, whose rows have tags too.
    private func waitFor(_ text: String, isThere: Bool) -> Bool {
        for _ in 0..<15 {
            let found = app.staticTexts.matching(NSPredicate(format: "label == %@", text)).allElementsBoundByIndex
            if found.contains(where: { !isPad || $0.frame.minX > app.frame.width * 0.55 }) == isThere { return true }
            sleep(1)
        }
        return false
    }

    /// A page of the app: a tab of the iPhone by its place, a row in the sidebar of the iPad.
    private func open(_ row: String, tab: Int) {
        let page = isPad ? item(row) : app.tabBars.buttons.element(boundBy: tab)
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        page.tap()
        sleep(1)
    }

    private func review(_ letter: String) {
        row("inboxDocument", letter).tap()
        XCTAssertTrue(app.buttons["confirmNow"].waitForExistence(timeout: 10))
        sleep(3)
        // the facts are below the page, beside the list of an iPad too; a list makes them when they come in sight
        let recipient = app.buttons["recipient"]
        for _ in 0..<4 where !(recipient.exists && recipient.isHittable && recipient.frame.maxY < app.frame.maxY * 0.62) { drag() }
        XCTAssertTrue(recipient.exists, "for whom it is, in the review")
        sleep(1)
    }

    private func leave() {
        if !isPad { app.navigationBars.buttons.element(boundBy: 0).tap() }
        sleep(1)
    }

    /// Chooses in the menu of the recipient; nil: none.
    private func pick(_ name: String?) {
        let pickers = app.buttons.matching(identifier: "recipient")
        let picker = pickers.allElementsBoundByIndex.last { $0.isHittable } ?? pickers.firstMatch
        XCTAssertTrue(picker.isHittable)
        picker.tap()
        let none = isEnglish ? "No recipient" : "Ohne Empfänger"
        let choice = app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != 'recipient'", name ?? none)).firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 5), name ?? none)
        choice.tap()
        sleep(1)
    }

    /// A short way up the page (of the iPad: the column at the right).
    private func drag() {
        let x = isPad ? 0.8 : 0.5
        app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.75)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.42)))
    }

    private func shot(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name + suffix
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = environment["SCREENSHOT_DIR"], !dir.isEmpty {
            try? IPadScreenshotCase.upright(screenshot).write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name + suffix).png"))
        }
    }
}
