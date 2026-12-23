import UIKit
import XCTest
@testable import MatPaper

/// How the share sheet of iOS is shown: only as a sheet UIKit presents does it say every end, also a tap beside it.
@MainActor
final class ShareSheetTests: XCTestCase {
    private let link = Sharing(items: [URL(string: "https://paper.test/s/6")!],
                               link: ShareLink(id: 6, url: "https://paper.test/s/6", expires: nil, created: nil))
    private var ends: [(id: Int64?, isChosen: Bool)] = []

    private func onEnd(_ sharing: Sharing, _ isChosen: Bool) { ends.append((sharing.link?.id, isChosen)) }

    func testIOSPresentsTheSheetItselfAndItsEndArrives() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let presenter = ShareSheet.Presenter()
        window.rootViewController = presenter
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        presenter.show(link, onEnd: onEnd)
        try await until("the sheet is there") { presenter.presentedViewController != nil }
        let sheet = try XCTUnwrap(presenter.presentedViewController as? UIActivityViewController, "not inside another sheet")
        XCTAssertTrue(ends.isEmpty)
        let handler = try XCTUnwrap(sheet.completionWithItemsHandler)
        handler(nil, false, nil, nil)
        handler(.copyToPasteboard, true, nil, nil)
        handler(.message, false, nil, nil)
        XCTAssertEqual(ends.map(\.isChosen), [false, true, true], "closed, copied, broken off in a message")

        // a second one while the first is still open
        ends = []
        presenter.show(link, onEnd: onEnd)
        XCTAssertEqual(ends.map(\.isChosen), [false], "nobody sees it")
        await withCheckedContinuation { done in presenter.dismiss(animated: false) { done.resume() } }
    }

    /// The link came when the page was closed already.
    func testWithoutAPageNobodyGetsTheLink() {
        let presenter = ShareSheet.Presenter()
        XCTAssertTrue(presenter.isNew(link))
        XCTAssertFalse(presenter.isNew(link), "drawn again")
        presenter.show(link, onEnd: onEnd)
        XCTAssertEqual(ends.map(\.id), [6])
        XCTAssertEqual(ends.map(\.isChosen), [false])
    }
}
