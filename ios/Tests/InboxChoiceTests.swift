import XCTest
@testable import MatPaper

/// The inbox on the iPad: the document marked in the list is the one that lies open beside it, for the decisions there are about that one.
final class InboxChoiceTests: XCTestCase {
    private var choice = InboxChoice()

    func testTheDocumentTheReviewBeganWithOpensAgain() {
        choice.choose(1, isWaiting: true)
        XCTAssertEqual([choice.id, choice.start], [1, 1])
        let first = choice.round
        choice.shows(1)
        XCTAssertEqual(choice.round, first, "the page that has just opened stays")
        choice.shows(2)
        XCTAssertEqual(choice.id, 2, "the list goes along")
        XCTAssertEqual(choice.round, first)

        choice.choose(1, isWaiting: true)
        XCTAssertEqual([choice.id, choice.start], [1, 1])
        XCTAssertNotEqual(choice.round, first, "a page of its own: the old one shows the second document")
        let second = choice.round
        choice.choose(1, isWaiting: true)
        XCTAssertEqual(choice.round, second, "it is open already")
    }

    func testBackFromAnIgnoredOne() {
        choice.choose(1, isWaiting: true)
        let first = choice.round
        choice.choose(7, isWaiting: false)
        XCTAssertEqual([choice.id, choice.start], [7, nil], "its page, no review")
        choice.choose(1, isWaiting: true)
        XCTAssertEqual([choice.id, choice.start], [1, 1])
        XCTAssertNotEqual(choice.round, first)

        // the ignored one that is open is put back into the inbox
        choice.choose(7, isWaiting: false)
        choice.choose(7, isWaiting: true)
        XCTAssertEqual(choice.start, 7)
    }

    func testOneByOneBeginsAtTheTop() {
        choice.review(from: 1)
        choice.shows(3)
        let first = choice.round
        choice.review(from: 1)
        XCTAssertEqual([choice.id, choice.start], [1, 1])
        XCTAssertNotEqual(choice.round, first)
    }

    /// The last one was ignored: it is not marked any more, so a tap on it among the ignored ones opens it.
    func testNothingIsMarkedOnceAllIsDecided() {
        choice.choose(1, isWaiting: true)
        choice.shows(nil)
        XCTAssertEqual([choice.id, choice.start], [nil, 1], "the review says that it is done")
        choice.choose(1, isWaiting: false)
        XCTAssertEqual([choice.id, choice.start], [1, nil])
        choice.close()
        XCTAssertEqual([choice.id, choice.start], [nil, nil])
    }

    /// Deleted, ignored or confirmed by a swipe in the list while it lay open beside it.
    func testASwipeOnTheOneThatIsOpenLeadsToTheNextOne() {
        choice.choose(1, isWaiting: true)
        let first = choice.round
        choice.decided(5, next: 6)
        XCTAssertEqual([choice.id, choice.start], [1, 1], "it was another one")
        XCTAssertEqual(choice.round, first)
        choice.shows(2)
        choice.decided(2, next: 3)
        XCTAssertEqual([choice.id, choice.start], [3, 3])
        XCTAssertNotEqual(choice.round, first)
        choice.decided(3, next: nil)
        XCTAssertEqual([choice.id, choice.start], [nil, nil], "none is left")

        choice.choose(7, isWaiting: false)
        choice.decided(7, next: 1)
        XCTAssertEqual([choice.id, choice.start], [7, nil], "an ignored one has a page of its own")
    }

    /// An iPad 11" is 1210 points wide held across and 834 upright, one of 13" 1376.
    func testTheSidebarGrowsWithTheLargestText() {
        XCTAssertEqual(SidebarWidth.points(scaled: 300), 320)
        XCTAssertEqual(SidebarWidth.points(scaled: 360), 360)
        XCTAssertEqual(SidebarWidth.points(scaled: 514), 390, "the page beside it needs its room too")
        XCTAssertTrue(SidebarWidth.showsAll(in: 1210, isLarge: false, scaled: 165))
        XCTAssertFalse(SidebarWidth.showsAll(in: 834, isLarge: false, scaled: 165))
        XCTAssertTrue(SidebarWidth.showsAll(in: 1210, isLarge: true, scaled: 320))
        XCTAssertTrue(SidebarWidth.showsAll(in: 1210, isLarge: true, scaled: 514))
        XCTAssertFalse(SidebarWidth.showsAll(in: 1133, isLarge: true, scaled: 320), "an iPad mini")
        XCTAssertFalse(SidebarWidth.showsAll(in: 834, isLarge: true, scaled: 320))
    }
}
