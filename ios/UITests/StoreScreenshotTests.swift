import MatTestSupport
import XCTest

/// The raw pictures of the App Store (`scripts/store-shots.sh`, on an iPhone Pro Max and an iPad Pro 13"): the same scenes in German and English against the demo
/// server of the App Review (invented data only; `MATPAPER_SERVER` + `MATPAPER_TOKEN`). `store/render.mjs` puts their headings above them.
final class StoreScreenshotTests: XCTestCase {
    private var environment: [String: String] { ProcessInfo.processInfo.environment }
    private var isEnglish: Bool { environment["SCREENSHOT_LANGUAGE"] == "en" }
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipUnless(environment["SCREENSHOT_CLASS"] == "StoreScreenshotTests", "the pictures of the App Store: only when asked for")
        // XCTest waits five minutes at the end of every UI test for crash reports that never come on the Mac mini
        let nothing: @convention(block) (AnyObject) -> Void = { _ in }
        if let method = class_getClassMethod(XCTestCase.self, NSSelectorFromString("waitForPendingCrashReports")) {
            method_setImplementation(method, imp_implementationWithBlock(nothing))
        }
        XCUIDevice.shared.orientation = isPad ? .landscapeLeft : .portrait
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
    }

    private func text(_ german: String, _ english: String) -> String { isEnglish ? english : german }

    private func launch(_ variables: [String: String] = [:], look: String = "light", arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(\(environment["SCREENSHOT_LANGUAGE"] ?? "de"))", "-AppleLocale", environment["SCREENSHOT_LOCALE"] ?? "de_DE"] + arguments
        for (name, value) in environment where name.hasPrefix("MATPAPER_") { app.launchEnvironment[name] = value }
        for (name, value) in variables { app.launchEnvironment[name] = value.isEmpty ? nil : value }
        app.launchEnvironment["MATPAPER_APPEARANCE"] = look
        app.launchEnvironment["MATPAPER_NO_BROWSER"] = "1"
        app.launch()
        return app
    }

    private func item(_ app: XCUIApplication, _ identifier: String, _ label: String? = nil) -> XCUIElement {
        let all = app.descendants(matching: .any).matching(identifier: identifier)
        return label.map { all.matching(NSPredicate(format: "label CONTAINS %@", $0)).firstMatch } ?? all.firstMatch
    }

    private func expect(_ element: XCUIElement, _ app: XCUIApplication, _ name: String, timeout: TimeInterval = 40) {
        guard !element.waitForExistence(timeout: timeout) else { return }
        shot(name + "-failed")
        if let folder = environment["SCREENSHOT_DIR"] { try? app.debugDescription.write(toFile: folder + "/\(name)-failed.txt", atomically: true, encoding: .utf8) }
        XCTFail("\(name): \(element) did not appear")
    }

    private func page(_ app: XCUIApplication, _ index: Int, _ name: String) {
        if isPad { item(app, "sidebar.\(name)").tap() } else { app.tabBars.buttons.element(boundBy: index).tap() }
    }

    private func shot(_ name: String) {
        guard let folder = environment["SCREENSHOT_DIR"], !folder.isEmpty else { return XCTFail("SCREENSHOT_DIR is missing") }
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let file = URL(fileURLWithPath: folder).appendingPathComponent("store-\(isPad ? "ipad" : "iphone")-\(isEnglish ? "en" : "de")-\(name).png")
        XCTAssertNoThrow(try IPadScreenshotCase.upright(XCUIScreen.main.screenshot()).write(to: file), "the picture was not saved: is the disk full?")
    }

    private let clean = ["MATPAPER_DRAFTS": "clear"]

    /// Opens a letter of the list, further down if need be.
    private func choose(_ app: XCUIApplication, _ title: String, _ name: String) {
        let row = item(app, "document", title)
        for _ in 0..<5 where !(row.exists && row.isHittable) {
            // (the list: the whole iPhone, the second column of the iPad)
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: isPad ? 0.33 : 0.5, dy: 0.72))
            from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: isPad ? 0.33 : 0.5, dy: 0.34)))
            sleep(1)
        }
        expect(row, app, name)
        row.tap()
        expect(item(app, "openFile"), app, name)
    }

    func test1Documents() throws {
        let app = launch(clean)
        expect(item(app, "document"), app, "1-documents")
        if isPad {
            // the letter chosen stands beside the list
            choose(app, text("Wartung der Heizung", "Boiler service"), "1-documents")
        }
        sleep(4)
        shot("1-documents")
    }

    /// The scanner has found the letter and outlines it (the simulated camera; `slow`: a page takes five seconds).
    func test2Scan() throws {
        let app = launch(clean.merging(["MATPAPER_FAKE_CAMERA": "slow"]) { $1 })
        expect(item(app, "document"), app, "2-scan")
        page(app, 2, "scan")
        let start = app.buttons["scan"].firstMatch
        if start.waitForExistence(timeout: 5) { start.tap() }
        expect(app.buttons["shutter"], app, "2-scan")
        Thread.sleep(forTimeInterval: 2.2)
        shot("2-scan")
    }

    func test3Review() throws {
        let app = launch(clean)
        expect(item(app, "document"), app, "3-review")
        page(app, 1, "inbox")
        expect(item(app, "inboxDocument"), app, "3-review")
        item(app, "inboxDocument", text("Abschlagsplan", "Payment plan")).tap()
        expect(app.buttons["confirmNow"], app, "3-review")
        if isPad, app.buttons["reviewAll"].waitForExistence(timeout: 5) {
            // one by one, the file large: it begins with the first letter
            app.buttons["reviewAll"].tap()
            for _ in 0..<3 where !app.navigationBars.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", text("Abschlagsplan", "Payment plan"))).firstMatch.waitForExistence(timeout: 3) {
                app.buttons["reviewNext"].tap()
            }
        }
        sleep(4)
        shot("3-review")
    }

    func test4Search() throws {
        let app = launch(clean)
        expect(item(app, "document"), app, "4-search")
        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText(text("Rechnung", "Invoice") + "\n")
        sleep(3)
        if isPad { choose(app, text("Inspektion", "Car service"), "4-search") }
        sleep(3)
        shot("4-search")
    }

    func test5Document() throws {
        try XCTSkipIf(isPad, "the iPad shows the document beside the list")
        let app = launch(clean)
        expect(item(app, "document"), app, "5-document")
        choose(app, text("Kfz-Versicherung", "Car insurance"), "5-document")
        sleep(3)
        shot("5-document")
    }

    func test6Dark() throws {
        let app = launch(clean, look: "dark")
        expect(item(app, "document"), app, "6-inbox")
        page(app, 1, "inbox")
        expect(item(app, "inboxDocument"), app, "6-inbox")
        if isPad { item(app, "inboxDocument", text("Fahrrad", "Bike")).tap() }
        sleep(4)
        shot("6-inbox")
    }
}
