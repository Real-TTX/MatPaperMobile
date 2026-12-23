import XCTest

/// Walks through MatPaper against a TEST MatPaper (`MATPAPER_SERVER` + `MATPAPER_TOKEN`, the throwaway stack with invented letters; never a real one)
/// and keeps a screenshot of every screen in `SCREENSHOT_DIR`. The tour in light WRITES: it scans a drawn letter (the simulated camera, `MATPAPER_FAKE_CAMERA`), confirms it
/// in the inbox and moves it into MatPaper's trash at the end. `test1SignIn` allows a new device on the test MatPaper as the test account.
final class ScreenshotTests: XCTestCase {
    private var environment: [String: String] { ProcessInfo.processInfo.environment }
    private var server: String? { environment["MATPAPER_SERVER"].flatMap { $0.isEmpty ? nil : $0 } }

    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(reset: Bool = false, appearance: String = "light", gallery: Bool = false, library: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(\(environment["SCREENSHOT_LANGUAGE"] ?? "de"))", "-AppleLocale", environment["SCREENSHOT_LOCALE"] ?? "de_DE"]
        if reset {
            app.launchEnvironment["MATPAPER_RESET"] = "1"
        } else {
            for (name, value) in environment where name.hasPrefix("MATPAPER_") {
                app.launchEnvironment[name] = value
            }
        }
        app.launchEnvironment["MATPAPER_APPEARANCE"] = appearance
        app.launchEnvironment["MATPAPER_FAKE_CAMERA"] = "1"
        app.launchEnvironment["MATPAPER_NO_BROWSER"] = "1"
        // a scan an earlier run left behind would ask at the start whether to go on with it (ScanSafetyTests shows that)
        app.launchEnvironment["MATPAPER_DRAFTS"] = "clear"
        if gallery {
            app.launchEnvironment["MATPAPER_WIDGET_GALLERY"] = "1"
        }
        if library {
            app.launchEnvironment["MATPAPER_NAS_SHOW"] = "1"
        }
        app.launch()
        return app
    }

    // MARK: - the first start

    /// Welcome, the address, the code – allowed on the test MatPaper by the test (as a person would in the browser), then the documents.
    func test1SignIn() throws {
        guard let server else { throw XCTSkip("no test MatPaper") }
        let app = launch(reset: true)
        let connect = app.buttons["connectMatPaper"]
        XCTAssertTrue(connect.waitForExistence(timeout: 10))
        sleep(1)
        shot(app, "01-welcome")
        connect.tap()

        let field = app.textFields["server"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(server)
        shot(app, "02-sign-in")
        app.buttons["connect"].tap()

        let code = app.staticTexts["userCode"]
        XCTAssertTrue(code.waitForExistence(timeout: 15), "MatPaper answers device/start")
        sleep(1)
        shot(app, "03-sign-in-code")
        try WebSignIn(base: server).allow(code: code.label)

        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "document").firstMatch.waitForExistence(timeout: 30),
                      "the app polls, gets its key and shows the documents")
        sleep(2)
        shot(app, "04-connected")
    }

    // MARK: - the tour

    func test2Tour() throws {
        try tour(appearance: "light", suffix: "", writes: true)
    }

    func test3TourDark() throws {
        try tour(appearance: "dark", suffix: "-dark", writes: false)
    }

    private func tour(appearance: String, suffix: String, writes: Bool) throws {
        guard server != nil else { throw XCTSkip("no test MatPaper") }
        let app = launch(appearance: appearance)
        let firstDocument = app.descendants(matching: .any).matching(identifier: "document").firstMatch
        XCTAssertTrue(firstDocument.waitForExistence(timeout: 20))
        sleep(2)
        shot(app, "10-documents" + suffix)

        // the search
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("Rechnung")
        sleep(2)
        shot(app, "11-search" + suffix)
        closeSearch(app)
        sleep(1)

        // a tag by typing: the names that match are offered above the results, a tap filters by it
        app.searchFields.firstMatch.tap()
        app.searchFields.firstMatch.typeText("Steu")
        let suggestion = app.buttons.matching(NSPredicate(format: "identifier == 'nameSuggestion' AND label CONTAINS 'Steuer'")).firstMatch
        XCTAssertTrue(suggestion.waitForExistence(timeout: 5), "Steuer is offered as a tag")
        sleep(1)
        shot(app, "11b-search-names" + suffix)
        suggestion.tap()
        let tagChip = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Filter Steuer'")).firstMatch
        XCTAssertTrue(tagChip.waitForExistence(timeout: 5), "the tag became a filter")
        sleep(2)
        shot(app, "11c-tag-filtered" + suffix)
        tagChip.tap()
        closeSearch(app)
        sleep(1)

        // browsing the tags: every tag with its number of documents
        let browse = app.buttons["browse-tag"].firstMatch
        XCTAssertTrue(browse.waitForExistence(timeout: 5), "the bar above the list")
        browse.tap()
        let tagRow = app.buttons.matching(NSPredicate(format: "identifier == 'browseName' AND label CONTAINS 'Haus'")).firstMatch
        XCTAssertTrue(tagRow.waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "12a-browse-tags" + suffix)
        tagRow.tap()
        let hausChip = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Filter Haus'")).firstMatch
        XCTAssertTrue(hausChip.waitForExistence(timeout: 5))
        hausChip.tap()
        sleep(1)

        // the filter: a correspondent
        app.buttons["filter"].tap()
        XCTAssertTrue(app.navigationBars["Filter"].waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "12-filter" + suffix)
        app.staticTexts["Korrespondenten"].firstMatch.tap()
        let stadtwerke = app.buttons.matching(NSPredicate(format: "identifier == 'name' AND label CONTAINS 'Stadtwerke'")).firstMatch
        XCTAssertTrue(stadtwerke.waitForExistence(timeout: 5))
        stadtwerke.tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["applyFilter"].tap()
        sleep(2)
        shot(app, "13-filtered" + suffix)
        let chip = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Filter Stadtwerke'")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "the chip of the filter")
        chip.tap()
        sleep(1)

        // a document: its page, the file in QuickLook, the editor
        app.searchFields.firstMatch.tap()
        app.searchFields.firstMatch.typeText("Stromabrechnung")
        let strom = app.buttons.matching(NSPredicate(format: "identifier == 'document' AND label CONTAINS 'Stromabrechnung'")).firstMatch
        XCTAssertTrue(strom.waitForExistence(timeout: 10))
        strom.tap()
        XCTAssertTrue(app.buttons["openFile"].waitForExistence(timeout: 10))
        sleep(2)
        shot(app, "14-document" + suffix)
        app.swipeUp()
        sleep(1)
        shot(app, "14b-document-details" + suffix)
        app.swipeDown()
        app.buttons["openFile"].tap()
        sleep(4)
        let done = [app.buttons["Fertig"], app.buttons["Schließen"], app.buttons["Done"], app.buttons["Close"]].map(\.firstMatch).first { $0.exists } ?? app.buttons["Fertig"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 15), "QuickLook shows the PDF")
        sleep(2)
        shot(app, "15-quicklook" + suffix)
        done.tap()
        XCTAssertTrue(app.buttons["edit"].waitForExistence(timeout: 5))
        app.buttons["edit"].tap()
        XCTAssertTrue(app.buttons["save"].waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "16-edit" + suffix)
        app.buttons["Abbrechen"].firstMatch.tap()
        sleep(1)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        closeSearch(app)
        sleep(1)

        // the inbox and one of its documents with MatPaper's suggestions
        tab(app, "Eingang")
        let waiting = app.descendants(matching: .any).matching(identifier: "inboxDocument").firstMatch
        XCTAssertTrue(waiting.waitForExistence(timeout: 10))
        sleep(1)
        shot(app, "20-inbox" + suffix)
        waiting.tap()
        // the review: one document after the other, the decisions in the bar at the bottom
        XCTAssertTrue(app.buttons["confirmNow"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["confirm"].exists && app.buttons["block"].exists, "the bar of the review")
        let position = app.staticTexts["reviewPosition"]
        XCTAssertTrue(position.waitForExistence(timeout: 5))
        XCTAssertTrue(position.label.hasPrefix("1 von"), position.label)
        sleep(2)
        shot(app, "21-inbox-review" + suffix)
        app.buttons["reviewNext"].tap()
        expectation(for: NSPredicate(format: "label BEGINSWITH '2 von'"), evaluatedWith: position)
        waitForExpectations(timeout: 5)
        if writes {
            // MatPaper's suggestions (user 11.12.2026: a tapped one must show it was chosen): the Quittung's letterhead suggests the bakery – a
            // tap takes it (checked, and "Übernehmen legt es so ab" names it), a second tap puts it back (made once, it is MatPaper's correspondent
            // from then on, which it enters by itself since 1.0.228: the name in its web address is suggested then). The Abschlagsplan gets the Stadtwerke by itself: nothing to suggest there.
            app.buttons["reviewPrevious"].tap()
            expectation(for: NSPredicate(format: "label BEGINSWITH '1 von'"), evaluatedWith: position)
            waitForExpectations(timeout: 5)
            let bakery = app.buttons.matching(NSPredicate(format: "identifier == 'suggestion' AND label CONTAINS 'Sonnenschein'")).firstMatch
            var steps = 0
            while !bakery.waitForExistence(timeout: 4) && steps < 2 {
                app.buttons["reviewNext"].tap()
                steps += 1
            }
            XCTAssertTrue(bakery.exists, "MatPaper suggests the bakery for the Quittung")
            XCTAssertFalse(bakery.isSelected)
            // a short drag: the suggestions and "Übernehmen legt es so ab" below the first page, the row still clear of the bar at the top
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
            sleep(1)
            XCTAssertTrue(bakery.isHittable, "the suggestion can be tapped")
            shot(app, "21a-inbox-suggestion")
            bakery.tap()
            expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: bakery)
            waitForExpectations(timeout: 10)
            let name = bakery.label.components(separatedBy: CharacterSet(charactersIn: ",\n"))[0]
            let outcome = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'outcomeCorrespondent' AND label CONTAINS %@", name)).firstMatch
            XCTAssertTrue(outcome.waitForExistence(timeout: 5), "what confirming files names the correspondent taken")
            sleep(1)
            shot(app, "21b-inbox-suggestion-taken")
            bakery.tap()
            expectation(for: NSPredicate(format: "isSelected == false"), evaluatedWith: bakery)
            waitForExpectations(timeout: 10)
            XCTAssertTrue(outcome.waitForNonExistence(timeout: 5), "a second tap puts the correspondent back")
        }
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // scanning: the tab opens the scanner, which takes two sheets by itself
        scanWithTheCamera(app, suffix: suffix, shots: true)
        let title = app.descendants(matching: .any).matching(identifier: "uploadTitle").firstMatch
        // the title Vision read on the device from the first page
        expectation(for: NSPredicate(format: "value CONTAINS 'Grünfink'"), evaluatedWith: title)
        waitForExpectations(timeout: 15)
        sleep(1)
        shot(app, "31-upload" + suffix)
        // a page in the editor: its corners, then its look
        app.buttons.matching(identifier: "scanPage").firstMatch.tap()
        XCTAssertTrue(app.buttons["pageDone"].waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "31b-page-editor" + suffix)
        app.buttons["pagePreview"].tap()
        sleep(2)
        shot(app, "31c-page-preview" + suffix)
        app.buttons["pageDone"].tap()
        sleep(1)

        if writes {
            app.buttons["upload"].tap()
            let row = app.descendants(matching: .any).matching(identifier: "outboxItem").firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 10))
            let inInbox = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Im Eingang'")).firstMatch
            XCTAssertTrue(inInbox.waitForExistence(timeout: 60), "the background session uploaded it")
            sleep(1)
            shot(app, "32-queue" + suffix)

            // confirmed in the inbox: a correspondent from the list, then into the archive
            tab(app, "Eingang")
            let scanned = app.buttons.matching(NSPredicate(format: "identifier == 'inboxDocument' AND label CONTAINS 'Grünfink'")).firstMatch
            for _ in 0..<10 where !scanned.exists {
                app.swipeDown()
                sleep(2)
            }
            XCTAssertTrue(scanned.waitForExistence(timeout: 20))
            scanned.tap()
            let confirm = app.buttons["confirm"]
            XCTAssertTrue(confirm.waitForExistence(timeout: 10), "the review opens on it")
            for _ in 0..<30 where !confirm.isEnabled {
                sleep(1)
                app.swipeDown()
            }
            confirm.tap()
            XCTAssertTrue(app.buttons["save"].waitForExistence(timeout: 5))
            sleep(1)
            shot(app, "33-confirm" + suffix)
            app.buttons["Abbrechen"].firstMatch.tap()
            sleep(1)
            app.navigationBars.buttons.element(boundBy: 0).tap()

            // the most used action of the inbox: a swipe offers "Löschen und sperren" (photographed, the question cancelled) …
            let waiting = app.buttons.matching(NSPredicate(format: "identifier == 'inboxDocument' AND label CONTAINS 'Grünfink'")).firstMatch
            XCTAssertTrue(waiting.waitForExistence(timeout: 10))
            waiting.swipeLeft()
            let block = app.buttons["swipeBlock"].firstMatch
            XCTAssertTrue(block.waitForExistence(timeout: 5), "the swipe offers Löschen und sperren")
            sleep(1)
            shot(app, "34-swipe-block" + suffix)
            block.tap()
            let sure = app.buttons["confirmBlock"].firstMatch
            XCTAssertTrue(sure.waitForExistence(timeout: 5), "the question")
            sleep(1)
            shot(app, "35-block-question" + suffix)
            // iOS 26 asks in a popover without Abbrechen: a tap beside it closes it
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8)).tap()
            XCTAssertFalse(sure.waitForExistence(timeout: 2), "the question is closed")
            sleep(1)

            // … and in the review it is the first button of the bar: deleted and blocked, the next document comes at once with a line
            let scans = app.buttons.matching(NSPredicate(format: "identifier == 'inboxDocument' AND label CONTAINS 'Grünfink'"))
            let before = scans.count
            waiting.tap()
            XCTAssertTrue(app.buttons["block"].waitForExistence(timeout: 10))
            XCTAssertFalse(app.buttons["ignore"].exists, "an upload waits in the staging area: MatPaper cannot ignore it")
            let count = app.staticTexts["reviewPosition"].label
            // a tap asks (the question says the long press), a long press does it without the question
            app.buttons["block"].tap()
            let blockSure = app.buttons["confirmBlock"].firstMatch
            XCTAssertTrue(blockSure.waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'gedrückt'")).firstMatch.exists, "the question tells of the long press")
            sleep(1)
            shot(app, "35b-review-block-question" + suffix)
            // the question stands at the button of the bar (low on the screen): a tap high above closes it
            let screen = app.frame
            XCTAssertGreaterThan(blockSure.frame.midY, screen.midY, "the question is at the button, not at the top of the page")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: blockSure.frame.midY > screen.midY ? 0.12 : 0.6)).tap()
            XCTAssertFalse(blockSure.waitForExistence(timeout: 2), "the question is closed")
            app.buttons["block"].press(forDuration: 1.2)
            XCTAssertFalse(blockSure.exists, "a long press asks nothing")
            let notice = app.descendants(matching: .any).matching(identifier: "reviewNotice").firstMatch
            if !notice.waitForExistence(timeout: 15) { shot(app, "22-failed") }
            XCTAssertTrue(notice.exists, "the line after a decision")
            sleep(1)
            shot(app, "22-inbox-review-next" + suffix)
            XCTAssertNotEqual(app.staticTexts["reviewPosition"].firstMatch.exists ? app.staticTexts["reviewPosition"].label : "", count, "one fewer: the next document")
            app.navigationBars.buttons.element(boundBy: 0).tap()
            sleep(1)
            XCTAssertEqual(scans.count, before - 1, "gone from the inbox (the test MatPaper keeps it on its blocklist)")
        } else {
            // the pages are nowhere else: Abbrechen asks before it throws them away
            app.buttons["Abbrechen"].firstMatch.tap()
            let discard = app.buttons.matching(NSPredicate(format: "label CONTAINS 'verwerfen'")).firstMatch
            XCTAssertTrue(discard.waitForExistence(timeout: 5))
            discard.tap()
            XCTAssertTrue(app.buttons["upload"].waitForNonExistence(timeout: 5), "the sheet closes")
        }

        // the settings: the app at the very top
        tab(app, "Einstellungen")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "appHeader").firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "40-settings" + suffix)
        app.descendants(matching: .any).matching(identifier: "connection").firstMatch.tap()
        sleep(2)
        shot(app, "41-connection" + suffix)
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // MatPaper's tasks (an administrator): the rules, one of them, the history with a log, the exports
        tab(app, "Aufgaben")
        let scanner = app.buttons.matching(NSPredicate(format: "identifier == 'importRule' AND label CONTAINS 'Scanner'")).firstMatch
        XCTAssertTrue(scanner.waitForExistence(timeout: 10), "the seeded rules")
        sleep(1)
        shot(app, "70-tasks" + suffix)
        scanner.tap()
        XCTAssertTrue(app.buttons["runTask"].waitForExistence(timeout: 10))
        sleep(1)
        shot(app, "71-task-rule" + suffix)
        if writes {
            app.buttons["runTask"].tap()
            sleep(3)
        }
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.segmentedControls["tasksPart"].buttons["Verlauf"].tap()
        let run = app.buttons.matching(identifier: "taskRun").firstMatch
        XCTAssertTrue(run.waitForExistence(timeout: 10), "the history")
        sleep(1)
        shot(app, "72-task-history" + suffix)
        run.tap()
        sleep(2)
        shot(app, "73-task-log" + suffix)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.segmentedControls["tasksPart"].buttons["Export"].tap()
        XCTAssertTrue(app.buttons.matching(identifier: "exportTask").firstMatch.waitForExistence(timeout: 10))
        sleep(1)
        shot(app, "74-task-exports" + suffix)
    }

    /// The label of a paper original (the test MatPaper has archive numbers and ASN 00001 – 00008 on its filed letters; the simulated camera holds
    /// `ASN00003` = "Einkommensteuerbescheid 2025" into the picture): from the page Scannen it opens the document; the scanner switches between
    /// Dokument and Etikett; in the editor of ANOTHER document the number is not offered (it belongs to the Einkommensteuerbescheid). Writes nothing.
    func test7Labels() throws {
        guard server != nil else { throw XCTSkip("no test MatPaper") }
        for (appearance, suffix) in [("light", ""), ("dark", "-dark")] {
            let app = launch(appearance: appearance)
            XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "document").firstMatch.waitForExistence(timeout: 20))
            // Dokumente: the scan symbol at the top right asks what – Dokument or Barcode
            app.buttons["scanMenu"].tap()
            XCTAssertTrue(app.buttons["scanDocument"].waitForExistence(timeout: 5), "the menu offers the document")
            XCTAssertTrue(app.buttons["scanLabel"].exists, "and the barcode (archive numbers are on)")
            sleep(1)
            shot(app, "32a-scan-menu" + suffix)
            app.buttons["scanLabel"].tap()
            let fromMenu = app.descendants(matching: .any).matching(identifier: "labelDocument").firstMatch
            XCTAssertTrue(fromMenu.waitForExistence(timeout: 15), "the barcode scanner finds the label's document")
            app.buttons["scannerClose"].tap()
            XCTAssertTrue(app.buttons["scanMenu"].waitForExistence(timeout: 5))
            sleep(1)
            app.buttons["scanMenu"].tap()
            if !app.buttons["scanDocument"].waitForExistence(timeout: 5) { shot(app, "32a-menu-failed" + suffix) }
            app.buttons["scanDocument"].tap()
            XCTAssertTrue(app.buttons["shutter"].waitForExistence(timeout: 10), "Dokument opens the document camera")
            app.buttons["scannerClose"].tap()
            // the simulated camera may have taken a page already: closing asks to discard it
            let discardPages = app.buttons.matching(NSPredicate(format: "label CONTAINS 'verwerfen'")).firstMatch
            if discardPages.waitForExistence(timeout: 2) { discardPages.tap() }
            XCTAssertFalse(app.buttons["shutter"].waitForExistence(timeout: 3), "the camera closed")

            tab(app, "Scannen")
            let label = app.buttons["scanLabel"]
            XCTAssertTrue(label.waitForExistence(timeout: 10), "the page Scannen offers the label (archive numbers are on)")
            shot(app, "32-scan-page-label" + suffix)
            label.tap()

            let found = app.descendants(matching: .any).matching(identifier: "labelDocument").firstMatch
            XCTAssertTrue(found.waitForExistence(timeout: 15), "the label's document is found")
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Einkommensteuerbescheid'")).firstMatch.exists)
            XCTAssertTrue(app.staticTexts["labelNumber"].label.contains("ASN 00003"))
            sleep(1)
            shot(app, "32b-label-found" + suffix)

            // the scanner switches to documents and back
            app.buttons["modeDocument"].tap()
            XCTAssertTrue(app.buttons["shutter"].waitForExistence(timeout: 5))
            sleep(1)
            shot(app, "32c-scanner-modes" + suffix)
            app.buttons["modeLabel"].tap()
            XCTAssertTrue(found.waitForExistence(timeout: 15))

            // Öffnen: the document in Dokumente
            // the document mode took a page meanwhile (the simulated camera holds still): Öffnen asks first
            app.buttons["labelPrimary"].tap()
            let discard = app.buttons.matching(NSPredicate(format: "label CONTAINS 'verwerfen'")).firstMatch
            if discard.waitForExistence(timeout: 3) {
                shot(app, "32x-label-discard" + suffix)
                discard.tap()
            }
            let edit = app.buttons["edit"]
            XCTAssertTrue(edit.waitForExistence(timeout: 10), "the document opened")
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Einkommensteuerbescheid'")).firstMatch.waitForExistence(timeout: 5))
            sleep(1)
            shot(app, "32d-label-document" + suffix)
            app.navigationBars.buttons.element(boundBy: 0).tap()

            // the editor of another document: the number read belongs to the Einkommensteuerbescheid
            let search = app.searchFields.firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            search.tap()
            search.typeText("Mietvertrag")
            let other = app.descendants(matching: .any).matching(identifier: "document").firstMatch
            XCTAssertTrue(other.waitForExistence(timeout: 10))
            sleep(2)
            other.tap()
            XCTAssertTrue(edit.waitForExistence(timeout: 10))
            edit.tap()
            let scanNumber = app.buttons["scanArchiveLabel"]
            if !scanNumber.waitForExistence(timeout: 5) { app.swipeUp() }
            XCTAssertTrue(scanNumber.waitForExistence(timeout: 5), "the editor reads the label")
            // a MatPaper with several number ranges (System → Archive numbers): the range is chosen beside the number
            let range = app.descendants(matching: .any).matching(identifier: "numberRange").firstMatch
            if range.exists { shot(app, "32f-number-range" + suffix) }
            scanNumber.tap()
            let taken = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'gehört schon'")).firstMatch
            XCTAssertTrue(taken.waitForExistence(timeout: 15), "a number of another document is not offered")
            XCTAssertFalse(app.buttons["labelPrimary"].exists)
            XCTAssertFalse(app.buttons["modeDocument"].exists, "reading a number has no switch")
            sleep(1)
            shot(app, "32e-label-taken" + suffix)
            app.buttons["scannerClose"].tap()
            app.terminate()
        }
    }

    /// The widgets in their sizes (the gallery of the app: the simulator cannot place widgets by script).
    func test4Widgets() throws {
        for (appearance, suffix) in [("light", ""), ("dark", "-dark")] {
            let app = launch(appearance: appearance, gallery: true)
            XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "widgetGallery").firstMatch.waitForExistence(timeout: 10))
            sleep(1)
            shot(app, "50-widgets" + suffix)
            app.terminate()
        }
    }

    // MARK: - a library on a NAS

    /// MatPaper Desktop's sample library on the test NAS (`MATPAPER_NAS_*`): the documents, the search in the recognised text, a saved search, a document,
    /// QuickLook, the inbox; in light a scan goes into Eingang (it stays there: the library is a throwaway).
    func test5Library() throws {
        try libraryTour(appearance: "light", suffix: "", writes: true)
    }

    func test6LibraryDark() throws {
        try libraryTour(appearance: "dark", suffix: "-dark", writes: false)
    }

    private func libraryTour(appearance: String, suffix: String, writes: Bool) throws {
        guard environment["MATPAPER_NAS_HOST"]?.isEmpty == false else { throw XCTSkip("no test NAS") }
        let app = launch(appearance: appearance, library: true)
        let first = app.buttons.matching(identifier: "document").firstMatch
        let isRead = first.waitForExistence(timeout: 30)
        if !isRead { shot(app, "60-library-failed" + suffix) }
        XCTAssertTrue(isRead, "the library is read")
        sleep(3)
        shot(app, "60-library" + suffix)

        // the search finds a word of the text MatPaper Desktop recognised (the texts come after the documents and their pictures)
        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("GOZ")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == 'document' AND label CONTAINS 'Zahnreinigung'")).firstMatch.waitForExistence(timeout: 30))
        sleep(1)
        shot(app, "61-library-search" + suffix)
        closeSearch(app)
        sleep(1)

        // a saved search of the library
        app.buttons["searches"].tap()
        let steuer = app.buttons["Steuer 2026"].firstMatch
        XCTAssertTrue(steuer.waitForExistence(timeout: 5))
        steuer.tap()
        sleep(1)
        shot(app, "62-library-saved-search" + suffix)

        // a document: its page and the file
        let strom = app.buttons.matching(NSPredicate(format: "identifier == 'document' AND label CONTAINS 'Stromabrechnung'")).firstMatch
        XCTAssertTrue(strom.waitForExistence(timeout: 5))
        strom.tap()
        XCTAssertTrue(app.buttons["openFile"].waitForExistence(timeout: 10))
        sleep(2)
        shot(app, "63-library-document" + suffix)
        app.buttons["openFile"].tap()
        sleep(4)
        let done = [app.buttons["Fertig"], app.buttons["Schließen"], app.buttons["Done"], app.buttons["Close"]].map(\.firstMatch).first { $0.exists } ?? app.buttons["Fertig"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 15), "QuickLook shows the PDF of the NAS")
        shot(app, "64-library-quicklook" + suffix)
        done.tap()
        sleep(1)

        tab(app, "Eingang")
        XCTAssertTrue(app.buttons.matching(identifier: "inboxDocument").firstMatch.waitForExistence(timeout: 5))
        sleep(2)
        shot(app, "65-library-inbox" + suffix)

        if writes {
            scanWithTheCamera(app, suffix: suffix, shots: false)
            let title = app.descendants(matching: .any).matching(identifier: "uploadTitle").firstMatch
            expectation(for: NSPredicate(format: "value CONTAINS 'Grünfink'"), evaluatedWith: title)
            waitForExpectations(timeout: 15)
            app.buttons["upload"].tap()
            let inInbox = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Im Eingang'")).firstMatch
            XCTAssertTrue(inInbox.waitForExistence(timeout: 60), "the scan is in Eingang of the library")
            sleep(1)
            shot(app, "66-library-queue" + suffix)
            tab(app, "Eingang")
            let scanned = app.buttons.matching(NSPredicate(format: "identifier == 'inboxDocument' AND label CONTAINS 'Grünfink'")).firstMatch
            for _ in 0..<5 where !scanned.exists {
                app.swipeDown()
                sleep(2)
            }
            XCTAssertTrue(scanned.waitForExistence(timeout: 10), "the scan with its title in the inbox of the library")
            shot(app, "67-library-inbox-scan" + suffix)
            let scans = app.buttons.matching(NSPredicate(format: "identifier == 'inboxDocument' AND label CONTAINS 'Grünfink'"))
            let before = scans.count
            scanned.swipeLeft()
            let block = app.buttons["swipeBlock"].firstMatch
            XCTAssertTrue(block.waitForExistence(timeout: 5), "Löschen und sperren in the inbox of the library")
            block.tap()
            let sure = app.buttons["confirmBlock"].firstMatch
            XCTAssertTrue(sure.waitForExistence(timeout: 5))
            sure.tap()
            expectation(for: NSPredicate(format: "count == %d", before - 1), evaluatedWith: scans)
            waitForExpectations(timeout: 15)

            tab(app, "Einstellungen")
            sleep(1)
            shot(app, "68-library-settings" + suffix)
            app.buttons["addLibrary"].tap()
            XCTAssertTrue(app.textFields["nasHost"].waitForExistence(timeout: 5))
            sleep(1)
            shot(app, "69-library-setup" + suffix)
        }
    }

    // MARK: - helpers

    /// The tab "Scannen" shows its ways in; "Dokument scannen" opens the scanner; the simulated camera's sheet is outlined, taken by itself once it
    /// holds still, the next sheet too; Fertig.
    private func scanWithTheCamera(_ app: XCUIApplication, suffix: String, shots: Bool, pages: Int = 2) {
        tab(app, "Scannen")
        let start = app.buttons["scan"]
        XCTAssertTrue(start.waitForExistence(timeout: 10), "the page Scannen, not the camera")
        XCTAssertFalse(app.buttons["shutter"].exists, "the camera opens only on a tap")
        if shots {
            shot(app, "29-scan-page" + suffix)
        }
        start.tap()
        let shutter = app.buttons["shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 10), "Dokument scannen opens the scanner")
        if shots {
            Thread.sleep(forTimeInterval: 0.6)
            shot(app, "30-scanner" + suffix)
        }
        let counter = app.buttons["scannerPages"]
        expectation(for: NSPredicate(format: "label BEGINSWITH '\(pages) '"), evaluatedWith: counter)
        waitForExpectations(timeout: 25)
        if shots {
            shot(app, "30b-scanner-pages" + suffix)
        }
        app.buttons["scannerDone"].tap()
        XCTAssertTrue(app.buttons["upload"].waitForExistence(timeout: 10))
    }

    /// The search ends with "Abbrechen" (iOS 18) or the X beside the field (iOS 26).
    private func closeSearch(_ app: XCUIApplication) {
        for label in ["Abbrechen", "Schließen", "Close", "Cancel"] where app.buttons[label].firstMatch.exists {
            app.buttons[label].firstMatch.tap()
            return
        }
        let field = app.searchFields.firstMatch.frame
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: field.maxX + 40, dy: field.midY)).tap()
    }

    private func tab(_ app: XCUIApplication, _ label: String) {
        let button = app.tabBars.buttons[label].firstMatch.exists ? app.tabBars.buttons[label].firstMatch : app.buttons[label].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "the tab \(label)")
        button.tap()
        sleep(1)
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = environment["SCREENSHOT_DIR"], !dir.isEmpty {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
    }
}

/// What a person does in the browser of the TEST MatPaper: sign in as the test account and allow the device with its code.
private struct WebSignIn {
    let base: String
    let user = "admin@example.com"
    let password = "Start12345"

    func allow(code: String) throws {
        let session = URLSession(configuration: .ephemeral)
        try post(session, "/Account/Login", ["Input.Username": user, "Input.Password": password])
        let path = "/Account/Apps/Link?code=\(code.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? code)"
        try post(session, path, ["Code": code], handler: "Allow")
    }

    private func post(_ session: URLSession, _ path: String, _ fields: [String: String], handler: String? = nil) throws {
        let page = try load(session, URLRequest(url: URL(string: base + path)!))
        guard let range = page.range(of: #"name="__RequestVerificationToken"[^>]*value="([^"]+)""#, options: .regularExpression) else {
            throw NSError(domain: "WebSignIn", code: 1, userInfo: [NSLocalizedDescriptionKey: "no form on \(path)"])
        }
        let match = String(page[range])
        let token = match.components(separatedBy: "value=\"").last?.dropLast() ?? ""
        var all = fields
        all["__RequestVerificationToken"] = String(token)
        let target = handler.map { path + (path.contains("?") ? "&" : "?") + "handler=\($0)" } ?? path
        var request = URLRequest(url: URL(string: base + target)!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        request.httpBody = all.map { "\($0.key.addingPercentEncoding(withAllowedCharacters: allowed)!)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed)!)" }
            .joined(separator: "&").data(using: .utf8)
        _ = try load(session, request)
    }

    private func load(_ session: URLSession, _ request: URLRequest) throws -> String {
        var result: Result<String, Error> = .success("")
        let done = DispatchSemaphore(value: 0)
        session.dataTask(with: request) { data, _, error in
            result = error.map { .failure($0) } ?? .success(String(decoding: data ?? Data(), as: UTF8.self))
            done.signal()
        }.resume()
        done.wait()
        return try result.get()
    }
}
