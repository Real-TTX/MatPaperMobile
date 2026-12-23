import XCTest
@testable import MatPaper

/// The day on a paper stays the day on the paper, wherever the iPhone goes with the app open.
final class JourneyTests: XCTestCase {
    /// The zone of the iPhone. `NSTimeZone.default` does not change `TimeZone.current`.
    private func fly(to zone: String?) {
        if let zone {
            setenv("TZ", zone, 1)
        } else {
            unsetenv("TZ")
        }
        NSTimeZone.resetSystemTimeZone()
        if let zone { XCTAssertEqual(TimeZone.current.identifier, zone) }
    }

    override func setUp() {
        let home = ProcessInfo.processInfo.environment["TZ"]
        addTeardownBlock { self.fly(to: home) }
    }

    func testADayStaysTheSameAfterAFlight() throws {
        fly(to: "Europe/Berlin")
        let document = PaperDocument(id: 1, title: "Brief", date: "2026-12-10", review: "reviewed")
        let shown = Format.day(try XCTUnwrap(document.day))
        XCTAssertTrue(shown.contains("10"), shown)
        var draft = FilingDraft(document)
        var filter = DocumentFilter()
        filter.from = PaperDate.day("2026-12-10")
        filter.to = PaperDate.day("2026-12-10")

        for zone in ["Europe/London", "America/New_York", "Pacific/Kiritimati"] {
            fly(to: zone)
            let day = try XCTUnwrap(document.day)
            XCTAssertEqual(Format.day(day), shown, zone)
            XCTAssertEqual(PaperDate.text(day), "2026-12-10", zone)

            // the editor that stayed open: nobody changed anything, and the day chosen now is the one that is sent
            XCTAssertEqual(Format.day(draft.date), shown, zone)
            XCTAssertTrue(draft.changes.isEmpty, zone)
            var chosen = draft
            chosen.date = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: chosen.date))
            XCTAssertEqual(chosen.changes.fields, ["date": .string("2026-12-11")], zone)

            // the filter of a list that stayed open
            XCTAssertEqual(filter.query(review: "archive", web: false).compactMap(\.value), ["archive", "2026-12-10", "2026-12-10"], zone)
            XCTAssertEqual(DocumentQuery.filtered([document], filter).count, 1, zone)
        }
        draft.hasDate = false
        XCTAssertEqual(draft.changes.fields, ["date": .null])
    }
}
