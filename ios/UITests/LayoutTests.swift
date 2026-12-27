import MatTestSupport
import XCTest

/// Every page of the app, on the iPhone and on the iPad, at its top and with its rows scrolled under the bar: no two controls lie over one another, none is cut off
/// at the edge, nothing of a row shows between the buttons of the bar (user 26.12.2026, first in MatDo: "teilweise sind die buttons in der ios app übereinander
/// oder an der falschen stelle"). What is wrong is said by `LayoutCheck`; all of it at the end, not only the first. No server: `SmallPaper` with what `FullPaper` knows.
final class LayoutTests: XCTestCase {
    private var environment: [String: String] { ProcessInfo.processInfo.environment }
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    private var paper: SmallPaper!
    private var wrong: [String] = []
    private var prefix = ""

    override func setUpWithError() throws {
        continueAfterFailure = true
        wrong = []
        paper = try SmallPaper(more: FullPaper.answers)
    }

    override func tearDown() {
        paper?.stop()
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(wrong.isEmpty, "\n" + wrong.joined(separator: "\n"))
    }

    // each a start of its own: together they would take longer than a test may on a busy Mac
    func test1Documents() { documents("a", Self.usual) }
    func test2Filter() { filter("a", Self.usual) }
    func test3Document() { document("a", Self.usual) }
    func test4Inbox() { inbox("a", Self.usual) }
    func test5Scan() { scan("a", Self.usual) }
    func test6Scanner() { scanner("a", Self.usual) }
    func test7Tasks() { tasks("a", Self.usual) }
    func test8Settings() { settings("a", Self.usual) }
    func test9Questions() { questions("a", Self.usual) }
    func test10Library() { library("a", Self.usual) }
    func test11LongNames() { longNames("a", Self.usual) }
    func test12FirstStart() { firstStart("a", Self.usual) }
    func test13Turned() { turned("a", Self.usual) }
    func test21DocumentsLargeLetters() { documents("b", Self.large) }
    func test22FilterLargeLetters() { filter("b", Self.large) }
    func test23DocumentLargeLetters() { document("b", Self.large) }
    func test24InboxLargeLetters() { inbox("b", Self.large) }
    func test25ScanLargeLetters() { scan("b", Self.large) }
    func test26ScannerLargeLetters() { scanner("b", Self.large) }
    func test27TasksLargeLetters() { tasks("b", Self.large) }
    func test28SettingsLargeLetters() { settings("b", Self.large) }
    func test29QuestionsLargeLetters() { questions("b", Self.large) }
    func test30LibraryLargeLetters() { library("b", Self.large) }
    func test31LongNamesLargeLetters() { longNames("b", Self.large) }
    func test32FirstStartLargeLetters() { firstStart("b", Self.large) }
    func test33TurnedLargeLetters() { turned("b", Self.large) }

    private static let usual = "UICTContentSizeCategoryL", large = "UICTContentSizeCategoryAccessibilityM"

    private enum Connected { case server, library, both, nothing }

    private func launch(_ size: String, _ connected: Connected = .server, upright: Bool = false, waits: Bool = true, more: [String: String] = [:]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE", "-UIPreferredContentSizeCategoryName", size]
        var given = ["MATPAPER_APPEARANCE": environment["MATPAPER_APPEARANCE"] ?? "light", "MATPAPER_NO_BROWSER": "1", "MATPAPER_DRAFTS": "clear", "MATPAPER_SHELF": "clear"]
        if connected == .nothing { given["MATPAPER_RESET"] = "1" }
        if [.server, .both].contains(connected) {
            given.merge(["MATPAPER_SERVER": paper.address, "MATPAPER_TOKEN": "mp_tour", "MATPAPER_NAME": "Zuhause"]) { $1 }
        }
        if [.library, .both].contains(connected) {
            // nobody is behind it: the app shows what it kept
            given.merge(["MATPAPER_NAS_HOST": "127.0.0.1:1", "MATPAPER_NAS_SHARE": "Ablage", "MATPAPER_NAS_USER": "kim", "MATPAPER_NAS_SNAPSHOT": FullPaper.library]) { $1 }
        }
        if connected == .library { given["MATPAPER_NAS_SHOW"] = "1" }
        given.merge(more) { $1 }
        app.launchEnvironment = given
        app.launch(for: self)
        if isPad, !upright { XCUIDevice.shared.orientation = .landscapeLeft }
        if connected != .nothing, waits { XCTAssertTrue(item(app, "document").waitForExistence(timeout: 40)) }
        sleep(2)
        return app
    }

    // MARK: the pages

    private func documents(_ prefix: String, _ size: String) {
        self.prefix = prefix
        let app = launch(size)
        look(app, "10-documents", x: Self.list)
        toTop(app, x: Self.list)
        for (id, name) in [("scanMenu", "11-scan-menu"), ("sort", "12-sort-menu")] {
            item(app, id).tap()
            look(app, name, steps: 1)
            beside(app)
        }
        app.searchFields.firstMatch.tap()
        app.searchFields.firstMatch.typeText("Haus")
        look(app, "13-search", steps: 1)
        let suggestion = item(app, "nameSuggestion")
        if suggestion.waitForExistence(timeout: 5) { suggestion.tap() }
        look(app, "14-filtered", steps: 1)
        endSearch(app)
        let chip = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Filter '")).firstMatch
        if chip.waitForExistence(timeout: 5) { chip.tap() }
        sleep(1)
        item(app, "browse-tag").tap()
        XCTAssertTrue(item(app, "browseName").waitForExistence(timeout: 5))
        look(app, "15-browse", x: Self.list, steps: 2)
    }

    private func filter(_ prefix: String, _ size: String) {
        self.prefix = prefix
        let app = launch(size)
        item(app, "filter").tap()
        XCTAssertTrue(app.buttons["applyFilter"].waitForExistence(timeout: 5))
        for name in ["Von", "Bis"] {
            let day = app.switches[name].firstMatch
            reach(app, day)
            day.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
            sleep(1)
        }
        let names = item(app, "filterCorrespondents")
        toTop(app, until: names)
        look(app, "20-filter")
        toTop(app, until: names)
        names.tap()
        XCTAssertTrue(item(app, "name").waitForExistence(timeout: 5))
        look(app, "21-names", steps: 2)
        toTop(app, until: item(app, "name"))
        item(app, "name").tap()
        app.buttons.matching(NSPredicate(format: "identifier == 'name'")).element(boundBy: 1).tap()
        back(app)
        look(app, "22-filter-chosen", steps: 1)
        app.buttons["applyFilter"].tap()
        sleep(2)
        look(app, "23-chips", steps: 1)
    }

    private func document(_ prefix: String, _ size: String) {
        self.prefix = prefix
        let app = launch(size)
        item(app, "document").tap()
        XCTAssertTrue(item(app, "openFile").waitForExistence(timeout: 10))
        look(app, "30-document", x: Self.page)
        toTop(app, x: Self.page)
        app.buttons["more"].firstMatch.tap()
        look(app, "31-more", steps: 1)
        beside(app)
        app.buttons["edit"].firstMatch.tap()
        XCTAssertTrue(app.buttons["save"].waitForExistence(timeout: 5))
        look(app, "32-edit")
        app.navigationBars.buttons["Abbrechen"].firstMatch.tap()
        XCTAssertTrue(app.buttons["save"].waitForNonExistence(timeout: 5))
        let link = item(app, "link-correspondent")
        reach(app, link, x: Self.page)
        link.tap()
        sleep(2)
        look(app, "33-documents-of", x: Self.page, steps: 2)
        back(app)
        let text = item(app, "text")
        reach(app, text, x: Self.page)
        text.tap()
        look(app, "34-text", x: Self.page, steps: 2)
    }

    private func inbox(_ prefix: String, _ size: String) {
        self.prefix = prefix
        let app = launch(size)
        open(app, "Eingang", "inbox")
        let waiting = item(app, "inboxDocument")
        XCTAssertTrue(waiting.waitForExistence(timeout: 10))
        look(app, "40-inbox", x: Self.list, steps: 2)
        toTop(app, x: Self.list)
        app.segmentedControls.firstMatch.buttons.element(boundBy: 1).tap()
        look(app, "41-ignored", steps: 1)
        waiting.tap()
        sleep(2)
        look(app, "42-ignored-document", x: Self.page, steps: 2)
        if !isPad { back(app) }
        app.segmentedControls.firstMatch.buttons.element(boundBy: 0).tap()
        sleep(1)
        // beside the list first, then one by one: the iPad has the file large beside the facts there
        waiting.tap()
        XCTAssertTrue(app.buttons["confirmNow"].waitForExistence(timeout: 10))
        look(app, "43-review", x: Self.page)
        if isPad {
            app.buttons["reviewAll"].firstMatch.tap()
            sleep(3)
            look(app, "44-one-by-one", x: 0.85)
        }
        app.buttons["confirm"].firstMatch.tap()
        XCTAssertTrue(app.buttons["save"].waitForExistence(timeout: 5))
        look(app, "45-check")
        app.navigationBars.buttons["Abbrechen"].firstMatch.tap()
        XCTAssertTrue(app.buttons["save"].waitForNonExistence(timeout: 5))
        // the line after a decision, above the bar
        app.buttons["reviewNext"].firstMatch.tap()
        sleep(1)
        app.buttons["ignore"].firstMatch.tap()
        XCTAssertTrue(item(app, "reviewNotice").waitForExistence(timeout: 10))
        look(app, "46-decided", steps: 1)
    }

    /// The page Scannen with a scan left behind, one refused, one that arrived; the pages before the upload, the editor of a page.
    private func scan(_ prefix: String, _ size: String) {
        self.prefix = prefix
        let drawn = ["MATPAPER_FAKE_SCAN": "1"]
        var app = launch(size, more: drawn)
        for refused in [false, true] {
            takePages(app)
            paper.failing = refused ? ["POST documents"] : []
            if !refused {
                look(app, "50-upload", steps: 2)
                app.buttons["scanPage"].firstMatch.tap()
                XCTAssertTrue(app.buttons["pageDone"].waitForExistence(timeout: 10))
                sleep(2)
                look(app, "51-page", steps: 1)
                app.buttons["pagePreview"].firstMatch.tap()
                sleep(2)
                look(app, "52-page-result", steps: 1)
                app.navigationBars["Seite bearbeiten"].buttons["Abbrechen"].tap()
                XCTAssertTrue(app.buttons["pageDone"].waitForNonExistence(timeout: 5))
            }
            app.buttons["upload"].tap()
            XCTAssertTrue(app.buttons["upload"].waitForNonExistence(timeout: 20))
            sleep(5)
        }
        paper.failing = []
        takePages(app)
        // the app ends with pages that were not uploaded: the next start offers them
        app = launch(size, more: drawn.merging(["MATPAPER_DRAFTS": ""]) { $1 })
        let later = app.alerts.buttons["Später"].firstMatch
        XCTAssertTrue(later.waitForExistence(timeout: 10))
        look(app, "53-continue", steps: 1)
        later.tap()
        open(app, "Scannen", "scan")
        look(app, "54-scan")
    }

    private func takePages(_ app: XCUIApplication) {
        open(app, "Scannen", "scan")
        reach(app, app.buttons["scan"])
        app.buttons["scan"].firstMatch.tap()
        XCTAssertTrue(app.buttons["upload"].waitForExistence(timeout: 15))
        sleep(2)
    }

    private func scanner(_ prefix: String, _ size: String) {
        self.prefix = prefix
        let app = launch(size, more: ["MATPAPER_FAKE_CAMERA": "slow"])
        open(app, "Scannen", "scan")
        app.buttons["scan"].firstMatch.tap()
        XCTAssertTrue(app.buttons["shutter"].waitForExistence(timeout: 10))
        look(app, "55-scanner", steps: 1)
        sleep(8)
        look(app, "56-scanner-page", steps: 1)
        XCUIDevice.shared.orientation = isPad ? .portrait : .landscapeLeft
        sleep(3)
        look(app, "57-scanner-turned", steps: 1)
        app.buttons["modeLabel"].tap()
        XCTAssertTrue(item(app, "labelDocument").waitForExistence(timeout: 20))
        look(app, "58-label-turned", steps: 1)
        XCUIDevice.shared.orientation = isPad ? .landscapeLeft : .portrait
        sleep(3)
        look(app, "59-label", steps: 1)
    }

    private func tasks(_ prefix: String, _ size: String) {
        self.prefix = prefix
        let app = launch(size)
        open(app, "Aufgaben", "tasks")
        XCTAssertTrue(app.staticTexts["Büro"].firstMatch.waitForExistence(timeout: 10)) // the rules may lie below the edge
        look(app, "60-imports", steps: 2)
        toTop(app)
        let part = app.segmentedControls["tasksPart"].firstMatch
        app.staticTexts["Büro"].firstMatch.tap()
        look(app, "61-group", x: Self.wide)
        back(app)
        reach(app, item(app, "importRule"))
        item(app, "importRule").tap()
        XCTAssertTrue(app.buttons["runTask"].waitForExistence(timeout: 10))
        look(app, "62-rule", x: Self.wide)
        toTop(app)
        reach(app, app.buttons["previewRule"])
        app.buttons["previewRule"].tap()
        sleep(2)
        look(app, "63-preview", x: Self.wide, steps: 2)
        back(app)
        back(app)
        toTop(app)
        part.buttons["Export"].tap()
        look(app, "64-exports", steps: 1)
        item(app, "exportTask").tap()
        sleep(2)
        look(app, "65-export", x: Self.wide, steps: 2)
        back(app)
        part.buttons["Verlauf"].tap()
        XCTAssertTrue(item(app, "taskRun").waitForExistence(timeout: 10))
        look(app, "66-history", steps: 2)
        toTop(app)
        app.buttons.matching(identifier: "taskRun").element(boundBy: 1).tap()
        sleep(2)
        look(app, "67-run", x: Self.wide, steps: 2)
    }

    private func settings(_ prefix: String, _ size: String) {
        self.prefix = prefix
        let app = launch(size, .both)
        open(app, "Einstellungen", "settings")
        look(app, "70-settings")
        toTop(app)
        let rows = app.buttons.matching(identifier: "connection")
        for (index, name) in ["71-server", "72-nas"].enumerated() {
            reach(app, rows.element(boundBy: index))
            rows.element(boundBy: index).tap()
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Adresse'")).firstMatch.waitForExistence(timeout: 8))
            look(app, name, x: Self.wide, steps: 2)
            back(app)
            toTop(app)
        }
        reach(app, item(app, "addConnection"))
        item(app, "addConnection").tap()
        XCTAssertTrue(app.textFields["server"].waitForExistence(timeout: 5))
        look(app, "73-sign-in", steps: 1)
        app.navigationBars.buttons["Abbrechen"].firstMatch.tap()
        sleep(1)
        item(app, "addLibrary").tap()
        XCTAssertTrue(app.textFields["nasHost"].waitForExistence(timeout: 5))
        look(app, "74-add-nas", steps: 2)
        app.navigationBars.buttons["Abbrechen"].firstMatch.tap()
        sleep(1)
        reach(app, item(app, "about"))
        item(app, "about").tap()
        XCTAssertTrue(item(app, "privacyPolicy").waitForExistence(timeout: 5))
        look(app, "75-about", x: Self.wide, steps: 2)
    }

    /// A question is in the middle with its own way back, whatever it was asked from.
    private func questions(_ prefix: String, _ size: String) {
        self.prefix = prefix
        let app = launch(size)
        func ask(_ name: String) {
            let no = app.alerts.buttons["Abbrechen"].firstMatch
            XCTAssertTrue(no.waitForExistence(timeout: 5), "\(name): a question with a way back")
            look(app, name, steps: 1)
            if no.exists { no.tap() } else { beside(app) }
            sleep(1)
        }

        item(app, "document").tap()
        for (row, name) in [("delete", "80-delete"), ("Neu analysieren", "81-analyse")] {
            app.buttons["more"].firstMatch.tap()
            XCTAssertTrue(app.buttons[row].firstMatch.waitForExistence(timeout: 5), row)
            app.buttons[row].firstMatch.tap()
            ask(name)
        }
        if !isPad { back(app) }

        open(app, "Eingang", "inbox")
        let waiting = item(app, "inboxDocument")
        XCTAssertTrue(waiting.waitForExistence(timeout: 10))
        for (id, name) in [("swipeBlock", "82-swipe-block"), ("swipeDelete", "83-swipe-delete")] {
            waiting.swipeLeft()
            XCTAssertTrue(app.buttons[id].firstMatch.waitForExistence(timeout: 5))
            if id == "swipeBlock" {
                look(app, "82a-swiped", steps: 1)
                // the row that was swiped is moved off the screen by iOS, to make room for its buttons; everything else there is measured
                wrong.removeAll { $0.contains("82a-swiped – OUT OF THE SCREEN: button “inboxDocument") }
            }
            app.buttons[id].firstMatch.tap()
            ask(name)
        }
        waiting.tap()
        XCTAssertTrue(app.buttons["block"].waitForExistence(timeout: 10))
        app.buttons["block"].firstMatch.tap()
        ask("84-review-block")
        if !isPad { back(app) }

        open(app, "Aufgaben", "tasks")
        reach(app, item(app, "importRule"))
        item(app, "importRule").tap()
        let anew = app.buttons["Neu beginnen"].firstMatch
        reach(app, anew)
        anew.tap()
        ask("85-start-over")

        open(app, "Einstellungen", "settings")
        item(app, "connection").tap()
        reach(app, app.buttons["removeConnection"])
        app.buttons["removeConnection"].firstMatch.tap()
        ask("86-disconnect")
    }

    private func library(_ prefix: String, _ size: String) {
        self.prefix = prefix
        let app = launch(size, .library, more: ["MATPAPER_FAKE_SCAN": "1"])
        look(app, "90-library")
        toTop(app)
        item(app, "searches").tap()
        look(app, "91-searches", steps: 1)
        beside(app)
        item(app, "document").tap()
        XCTAssertTrue(item(app, "openFile").waitForExistence(timeout: 10))
        look(app, "92-library-document", x: Self.wide)
        let block = item(app, "block")
        reach(app, block)
        block.tap()
        let no = app.alerts.buttons["Abbrechen"].firstMatch
        XCTAssertTrue(no.waitForExistence(timeout: 5), "a question with a way back")
        look(app, "93-library-question", steps: 1)
        if no.exists { no.tap() } else { beside(app) }
        sleep(1)
        back(app)
        open(app, "Eingang", "inbox")
        XCTAssertTrue(item(app, "inboxDocument").waitForExistence(timeout: 10))
        look(app, "94-library-inbox", steps: 2)
        // a scan waits for the NAS, and its two questions
        takePages(app)
        app.navigationBars.buttons["Abbrechen"].firstMatch.tap()
        let keep = app.alerts.buttons["Abbrechen"].firstMatch
        XCTAssertTrue(keep.waitForExistence(timeout: 5), "a question with a way back")
        look(app, "95-discard", steps: 1)
        if keep.exists { keep.tap() } else { beside(app) }
        sleep(1)
        app.buttons["upload"].tap()
        let row = app.cells.containing(.any, identifier: "outboxItem").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        look(app, "96-queue", steps: 2)
        toTop(app)
        reach(app, row)
        row.swipeLeft()
        app.buttons["Löschen"].firstMatch.tap()
        sleep(1)
        look(app, "97-queue-question", steps: 1)
    }

    /// Two connections, called as people call them, often by their address: the bars keep their buttons and their titles.
    private func longNames(_ prefix: String, _ size: String) {
        self.prefix = prefix
        let names = ["MATPAPER_NAME": "paper.buero-mustermann.example.com", "MATPAPER_NAS_NAME": "Familienablage auf dem NAS im Keller"]
        var app = launch(size, .both, more: names)
        look(app, "100-documents", x: Self.list, steps: 2)
        for id in ["scanMenu", "sort", "filter"] { XCTAssertTrue(app.buttons[id].firstMatch.isHittable, "\(id) has its place in the bar") }
        let switcher = item(app, "switcher")
        XCTAssertTrue(switcher.waitForExistence(timeout: 5))
        switcher.tap()
        look(app, "101-switcher", steps: 1)
        beside(app)
        for (index, (tab, row)) in [("Eingang", "inbox"), ("Scannen", "scan"), ("Aufgaben", "tasks")].enumerated() {
            open(app, tab, row)
            sleep(1)
            look(app, "\(102 + index)-\(row)", steps: 1)
        }
        open(app, "Einstellungen", "settings")
        reach(app, item(app, "connection"))
        look(app, "105-settings", steps: 1)
        item(app, "connection").tap()
        look(app, "106-connection", x: Self.wide, steps: 1)

        app = launch(size, .both, more: names.merging(["MATPAPER_NAS_SHOW": "1", "MATPAPER_FAKE_SCAN": "1"]) { $1 })
        look(app, "107-library", steps: 2)
        for id in ["searches", "filter"] { XCTAssertTrue(app.buttons[id].firstMatch.isHittable, "\(id) has its place in the bar") }
        open(app, "Eingang", "inbox")
        look(app, "108-library-inbox", steps: 1)
        takePages(app)
        look(app, "109-upload", steps: 2)
    }

    private func firstStart(_ prefix: String, _ size: String) {
        self.prefix = prefix
        var app = launch(size, .nothing)
        let connect = app.buttons["connectMatPaper"]
        XCTAssertTrue(connect.waitForExistence(timeout: 20))
        look(app, "110-welcome", steps: 2)
        toTop(app)
        reach(app, connect)
        connect.tap()
        let field = app.textFields["server"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(paper.address)
        look(app, "111-address", steps: 1)
        app.buttons["connect"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["userCode"].waitForExistence(timeout: 15))
        look(app, "112-code", steps: 1)

        // no answer, and no key any more
        paper.failing = [""]
        app = launch(size, waits: false)
        XCTAssertTrue(app.buttons["tryAgain"].waitForExistence(timeout: 20))
        look(app, "113-failed", steps: 1)
        paper.failing = []
        paper.isSignedOut = true
        app = launch(size, waits: false)
        XCTAssertTrue(app.buttons["connectAgain"].firstMatch.waitForExistence(timeout: 20) || item(app, "signedOut").waitForExistence(timeout: 5))
        look(app, "114-signed-out", steps: 1)
        let again = app.buttons["Neu verbinden"].firstMatch
        if again.exists { again.tap() }
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        look(app, "115-sign-in-again", steps: 1)
    }

    /// The iPhone held across, the iPad held upright.
    private func turned(_ prefix: String, _ size: String) {
        self.prefix = prefix
        let app = launch(size, .both, upright: true)
        XCUIDevice.shared.orientation = isPad ? .portrait : .landscapeLeft
        sleep(3)
        look(app, "120-documents", x: isPad ? 0.6 : 0.5, steps: 2)
        toTop(app, x: isPad ? 0.6 : 0.5)
        item(app, "document").tap()
        XCTAssertTrue(item(app, "openFile").waitForExistence(timeout: 10))
        look(app, "121-document", x: 0.75, steps: 2)
        if !isPad { back(app) }
        openTurned(app, "Eingang", "inbox")
        XCTAssertTrue(item(app, "inboxDocument").waitForExistence(timeout: 10))
        look(app, "122-inbox", steps: 1)
        item(app, "inboxDocument").tap()
        XCTAssertTrue(app.buttons["confirmNow"].waitForExistence(timeout: 10))
        look(app, "123-review", x: 0.75, steps: 2)
        if isPad, app.buttons["reviewAll"].firstMatch.exists {
            app.buttons["reviewAll"].firstMatch.tap()
            sleep(3)
            look(app, "124-one-by-one", x: 0.75, steps: 1)
        }
        if !isPad { back(app) }
        openTurned(app, "Scannen", "scan")
        look(app, "125-scan", steps: 1)
        openTurned(app, "Aufgaben", "tasks")
        look(app, "126-tasks", steps: 1)
        openTurned(app, "Einstellungen", "settings")
        look(app, "127-settings", steps: 1)
    }

    /// Upright the sidebar of the iPad may be put aside.
    private func openTurned(_ app: XCUIApplication, _ tab: String, _ row: String) {
        // its button is the first one of the bar and has no name of its own; from a page that stands alone it brings the list first, then the sidebar
        for _ in 0..<2 where isPad && !(item(app, "sidebar.\(row)").exists && item(app, "sidebar.\(row)").isHittable) {
            app.navigationBars.buttons.allElementsBoundByIndex.filter { $0.isHittable }.min { $0.frame.minX < $1.frame.minX }?.tap()
            sleep(1)
        }
        open(app, tab, row)
    }

    // MARK: helpers

    /// Where to draw a page on the iPad held across: the list in the middle, the page beside it, the one page beside the sidebar.
    private static let list: CGFloat = 0.42, page: CGFloat = 0.8, wide: CGFloat = 0.6

    private func item(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// A page of the app: a tab of the iPhone, a row in the sidebar of the iPad.
    private func open(_ app: XCUIApplication, _ tab: String, _ row: String) {
        let page = isPad ? item(app, "sidebar.\(row)") : app.tabBars.buttons[tab].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 20), tab)
        page.tap()
        sleep(1)
    }

    private func back(_ app: XCUIApplication) {
        let own = app.navigationBars.buttons.matching(identifier: "BackButton").allElementsBoundByIndex.last { $0.isHittable }
        (own ?? app.navigationBars.element(boundBy: max(app.navigationBars.count - 1, 0)).buttons.firstMatch).tap()
        sleep(1)
    }

    /// Closes a menu, or a question that has no way back: a tap where nothing is.
    private func beside(_ app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.97)).tap()
        sleep(1)
    }

    private func endSearch(_ app: XCUIApplication) {
        for label in ["Abbrechen", "Schließen", "Close"] where app.buttons[label].firstMatch.exists {
            app.buttons[label].firstMatch.tap()
            return
        }
        app.typeText("\n")
    }

    private func toTop(_ app: XCUIApplication, x: CGFloat = 0.5) {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: isPad ? x : 0.5, dy: 0.35))
        for _ in 0..<4 { from.press(forDuration: 0.02, thenDragTo: from.withOffset(CGVector(dx: 0, dy: 400)), withVelocity: .fast, thenHoldForDuration: 0) }
        sleep(1)
    }

    /// The same in a sheet, which closes when it is drawn down at its top: only until its first row stands clear of the bar (half behind it, a tap went to the bar).
    private func toTop(_ app: XCUIApplication, until first: XCUIElement) {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        let bar = app.navigationBars.allElementsBoundByIndex.map(\.frame.maxY).max() ?? 0
        for _ in 0..<8 where !(first.exists && first.isHittable && first.frame.minY >= bar) {
            from.press(forDuration: 0.02, thenDragTo: from.withOffset(CGVector(dx: 0, dy: 110)), withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        sleep(1)
    }

    /// Draws the page up until the element stands clear of the bars.
    private func reach(_ app: XCUIApplication, _ element: XCUIElement, x: CGFloat = 0.5) {
        let height = app.windows.firstMatch.frame.height
        _ = element.waitForExistence(timeout: 2)
        for _ in 0..<12 where !(element.exists && element.isHittable && element.frame.maxY < height * 0.86) {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: isPad ? x : 0.5, dy: 0.6))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -height * 0.3)), withVelocity: .slow, thenHoldForDuration: 0.2)
        }
    }

    /// The page as it opens, a little scrolled (the rows under the bar) and at its end.
    private func look(_ app: XCUIApplication, _ name: String, x: CGFloat = 0.6, steps: Int = 3) {
        sleep(1)
        check(app, name)
        guard steps > 1 else { return }
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: isPad ? x : 0.5, dy: 0.62))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -150)), withVelocity: .slow, thenHoldForDuration: 0.3)
        sleep(1)
        check(app, name + "-scrolled")
        guard steps > 2 else { return }
        for _ in 0..<3 { from.press(forDuration: 0.02, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -420)), withVelocity: .fast, thenHoldForDuration: 0) }
        sleep(1)
        check(app, name + "-end")
    }

    private func check(_ app: XCUIApplication, _ name: String) {
        let name = "\(isPad ? "ipad-" : "")\(environment["MATPAPER_APPEARANCE"] == "dark" ? "dark-" : "")\(prefix)\(name)"
        let picture = XCUIScreen.main.screenshot()
        if let folder = environment["SCREENSHOT_DIR"], !folder.isEmpty {
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try? IPadScreenshotCase.upright(picture).write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
            LayoutCheck.write(app, name, to: folder)
        }
        guard let findings = try? LayoutCheck.findings(in: app) else { return XCTFail("\(name): no snapshot") }
        wrong += findings.filter(\.isWrong).map { "\(name) – \($0)" }
    }
}
