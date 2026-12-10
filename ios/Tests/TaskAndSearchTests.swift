import MatKit
import XCTest
@testable import MatPaper

/// The words of a schedule, the filters made from a name, the decoding of MatPaper's task API and the place of a document in the inbox.
@MainActor
final class TaskAndSearchTests: XCTestCase {
    func testASchedulesInWords() {
        XCTAssertEqual(CronText.describe(nil), String(localized: "Only by hand"))
        XCTAssertEqual(CronText.describe("  "), String(localized: "Only by hand"))
        XCTAssertEqual(CronText.describe("*/15 * * * *"), String(localized: "Every \(15) minutes"))
        XCTAssertEqual(CronText.describe("5 * * * *"), String(localized: "Hourly at minute \(5)"))
        XCTAssertTrue(CronText.describe("0 8 * * *").contains("8"), "daily at 08:00")
        XCTAssertNotEqual(CronText.describe("0 8 * * 1"), "0 8 * * 1", "a weekday has a name")
        XCTAssertTrue(CronText.describe("30 6 15 * *").contains("15"), "monthly on day 15")
        XCTAssertEqual(CronText.describe("0 8 1-5 */2 *"), "0 8 1-5 */2 *", "what it cannot say stays as it is")
    }

    func testANameBecomesAFilter() {
        let steuer = Named(id: 3, name: "Steuer", color: "#c0392b")
        let haus = Named(id: 4, name: "Haus", color: nil)
        var filter = DocumentFilter.only(.tag, steuer)
        XCTAssertEqual(filter.tags.map(\.id), [3])
        filter.add(.tag, haus)
        filter.add(.tag, steuer)
        XCTAssertEqual(filter.tags.map(\.id), [3, 4], "a tag only once")
        filter.add(.type, Named(id: 1, name: "Rechnung"))
        filter.add(.type, Named(id: 2, name: "Vertrag"))
        XCTAssertEqual(filter.type?.id, 2, "one type: the new one")
        filter.add(.correspondent, Named(id: 9, name: "Stadtwerke"))
        filter.add(.project, Named(id: 5, name: "Umbau"))
        let query = filter.query(review: "archive", web: true)
        XCTAssertEqual(query.filter { $0.name == "tag" }.compactMap(\.value), ["3", "4"])
        XCTAssertTrue(query.contains(URLQueryItem(name: "correspondent", value: "9")))
        XCTAssertTrue(query.contains(URLQueryItem(name: "project", value: "5")))
    }

    func testTheTasksOfMatPaperAreRead() throws {
        let rules = #"""
        [{"id":2,"name":"Rechnungen Postfach","type":"imap","enabled":false,"cron":"0 8 * * *","group":null,"priority":0,"busy":false,"lastRun":null,"nextRun":null},
         {"id":1,"name":"Scanner Flur","type":"filesystem","enabled":true,"cron":"*/15 * * * *","group":{"id":3,"name":"Büro"},"priority":0,"busy":true,
          "lastRun":{"id":881,"state":"success","startedAt":"2026-12-06T09:45:00.12Z","finishedAt":"2026-12-06T09:45:04.5Z","itemsProcessed":2},"nextRun":"2026-12-06T10:00:00Z",
          "filesystem":{"sourcePath":"/data/scanner","pattern":"*.pdf","recursive":false,"postAction":"move","moveToPath":"/data/done"},"mail":null,"smb":null,"unknown":1}]
        """#
        let decoded = try MatClient.decoder.decode([ImportRule].self, from: Data(rules.utf8))
        XCTAssertEqual(decoded.count, 2)
        XCTAssertFalse(decoded[0].enabled)
        XCTAssertNil(decoded[0].lastRun)
        XCTAssertTrue(decoded[1].isBusy)
        XCTAssertEqual(decoded[1].group?.name, "Büro")
        XCTAssertEqual(decoded[1].lastRun?.itemsProcessed, 2)
        XCTAssertNotNil(decoded[1].lastRun?.started)
        XCTAssertEqual(decoded[1].filesystem?.moveToPath, "/data/done")

        let history = #"""
        {"items":[{"id":870,"kind":"import","taskId":12,"taskName":"#12 (deleted)","state":"failed","startedAt":"2026-12-06T09:30:00Z","finishedAt":null,
          "durationSeconds":null,"itemsProcessed":0,"log":null}],"total":1,"page":1,"pageSize":50}
        """#
        let page = try MatClient.decoder.decode(TaskRunPage.self, from: Data(history.utf8))
        XCTAssertEqual(page.items.first?.state, "failed")
        XCTAssertNil(page.items.first?.durationSeconds)

        let export = #"""
        {"id":7,"name":"Steuer-Kopie","type":"export","enabled":true,"cron":"0 3 * * *","busy":false,"lastRun":null,"nextRun":"2026-12-07T02:00:00Z",
         "backup":null,"export":{"tags":[{"id":3,"name":"Finanzamt"}],"targetLocation":{"id":2,"name":"Steuerberater"},"pathTemplate":"{Year}/{Title}{Ext}"}}
        """#
        let task = try MatClient.decoder.decode(ExportTask.self, from: Data(export.utf8))
        XCTAssertEqual(task.export?.targetLocation?.name, "Steuerberater")
        XCTAssertEqual(task.export?.tags?.first?.name, "Finanzamt")

        XCTAssertTrue(try MatClient.decoder.decode(PaperMe.self, from: Data(#"{"id":1,"username":"a","canWrite":true,"features":["filing","tasks"]}"#.utf8)).managesTasks)
        XCTAssertFalse(try MatClient.decoder.decode(PaperMe.self, from: Data(#"{"id":1,"username":"a","canWrite":true,"features":["filing"]}"#.utf8)).managesTasks)
    }

    func testADocumentChangedInTheInboxKeepsItsPlace() {
        let store = PaperStore(connection: Connection(id: "place-test", name: "Test", server: "http://localhost:1", accountName: nil))
        defer { store.forget() }
        for id in [Int64(1), 2, 3] {
            store.take(PaperDocument(id: id, title: "Brief \(id)", review: "pending"))
        }
        XCTAssertEqual(store.inbox.map(\.id), [3, 2, 1], "a new one comes first")
        store.take(PaperDocument(id: 2, title: "Brief 2, geändert", review: "pending"))
        XCTAssertEqual(store.inbox.map(\.id), [3, 2, 1], "a change keeps the place: the review goes on below it")
        XCTAssertEqual(store.inbox[1].title, "Brief 2, geändert")
        store.take(PaperDocument(id: 2, title: "Brief 2", review: "reviewed"))
        XCTAssertEqual(store.inbox.map(\.id), [3, 1], "confirmed: out of the inbox, the one below moves up")
    }
}
