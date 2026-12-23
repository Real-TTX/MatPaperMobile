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

    /// Each kind counts its names on its own, and a library makes the number from the name: a tag and a project of the same name have the same one.
    func testTheNamesThatMatchTheSearchAreToldApart() {
        let names = NameLists(correspondents: [NameEntry(id: 5, name: "Haushaltswaren Kern", documentCount: 40)],
                              tags: [NameEntry(id: 1, name: "Haus", documentCount: 2), NameEntry(id: 2, name: "Gartenhaus", documentCount: 90),
                                     NameEntry(id: 3, name: "Auto", documentCount: 7)],
                              projects: [NameEntry(id: 1, name: "Haus", documentCount: 3)])
        let matches = NameMatch.find(" haus", in: names)
        XCTAssertEqual(matches.map(\.kind), [.correspondent, .project, .tag, .tag], "what begins with it first, then the one with the most documents")
        XCTAssertEqual(matches.map(\.entry.name), ["Haushaltswaren Kern", "Haus", "Haus", "Gartenhaus"])
        XCTAssertEqual(Set(matches.map(\.id)).count, 4)
        XCTAssertTrue(NameMatch.find("  ", in: names).isEmpty)
        let many = NameLists(tags: (0..<30).map { NameEntry(id: $0, name: "Haus \($0)") })
        XCTAssertEqual(NameMatch.find("haus", in: many).count, 10)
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

    /// The form of a task in the browser; a MatPaper may lie below another address.
    func testTheFormOfATask() {
        for server in ["https://paper.example.com", "https://example.com/paper"] {
            let connection = Connection(id: "a", name: "MatPaper", server: server, accountName: nil)
            XCTAssertEqual(connection.editPage(.import, 4)?.absoluteString, "\(server)/System/ImportTasks/Edit?id=4")
            XCTAssertEqual(connection.editPage(.importGroup, 3)?.absoluteString, "\(server)/System/ImportGroups/Edit?id=3")
            XCTAssertEqual(connection.editPage(.export, 7)?.absoluteString, "\(server)/System/ExportTasks/Edit?id=7")
            XCTAssertNil(connection.editPage(.scan, 1))
        }
    }

    private func rule(_ type: String, mail: String = "null", _ fields: String = #""priority": 0"#) throws -> ImportRule {
        let text = #"{"id": 1, "name": "Post", "type": "\#(type)", "enabled": true, "mail": \#(mail), \#(fields)}"#
        return try MatClient.decoder.decode(ImportRule.self, from: Data(text.utf8))
    }

    /// MatPaper marks a mail as read unless it is told otherwise: whoever wonders about that finds it here. Only an IMAP mailbox can mark or move one.
    func testWhatHappensToAMail() throws {
        let seen = String(localized: "Marked as read"), important = String(localized: "Marked as important")
        let left = String(localized: "Left as it is"), deleted = String(localized: "Deleted at the source"), moved = String(localized: "Moved to \("Archiv")")
        let table: [(type: String, mail: String, text: String)] = [
            ("imap", #"{"markSeen": true, "flag": true, "postAction": "none"}"#, "\(seen), \(important)"),
            ("imap", #"{"markSeen": true, "flag": false, "postAction": "none"}"#, seen),
            ("imap", #"{"markSeen": false, "flag": false, "postAction": "none"}"#, left),
            ("imap", #"{"markSeen": true, "postAction": "move", "moveToFolder": "Archiv"}"#, "\(seen), \(moved)"),
            ("imap", #"{"markSeen": false, "postAction": "move", "moveToFolder": "Archiv"}"#, moved),
            ("imap", #"{"markSeen": true, "flag": true, "postAction": "delete"}"#, deleted),
            ("imap", #"{"postAction": "none"}"#, left),
            ("pop3", #"{"markSeen": true, "flag": true, "postAction": "none"}"#, left),
            ("pop3", #"{"markSeen": true, "postAction": "delete"}"#, deleted),
        ]
        for (type, mail, text) in table {
            let rule = try rule(type, mail: mail)
            XCTAssertEqual(TaskTexts.afterwards(try XCTUnwrap(rule.mail), type: rule.type), text, "\(type) \(mail)")
        }
        let mail = try XCTUnwrap(try rule("imap", mail: #"{"toFilter": "scan@", "senderRegex": "@bank\\.de$", "subjectRegex": "^Rechnung"}"#).mail)
        XCTAssertEqual([mail.toFilter, mail.senderRegex, mail.subjectRegex], ["scan@", #"@bank\.de$"#, "^Rechnung"])
    }

    func testHowFarARuleLooksBack() throws {
        XCTAssertEqual(TaskTexts.period(try rule("filesystem", #""lookbackMode": "days", "lookbackDays": 7"#)), String(localized: "The last \(7) days"))
        XCTAssertEqual(TaskTexts.period(try rule("smb", #""lookbackMode": "date", "lookbackDate": "2026-01-15""#))?.contains("2026"), true)
        XCTAssertNil(TaskTexts.period(try rule("imap", #""lookbackMode": "all", "lookbackDays": 7"#)))
        XCTAssertNil(TaskTexts.period(try rule("imap")))
    }

    /// The dry run shows everything that matches, also what the rule has brought in long ago, and looks only at a part of a large source.
    func testADryRunPromisesNothing() {
        func note(_ total: Int, of scanned: Int, isPart: Bool = false, hasSyncState: Bool = false) -> String {
            TaskTexts.previewNote(ImportPreview(ok: true, total: total, scanned: scanned, truncated: isPart), hasSyncState: hasSyncState)
        }
        let more = String(localized: "There are more that were not checked.")
        let again = String(localized: "What it has brought in already, it does not bring in again.")
        let nothing = note(0, of: 20), nothingYet = note(0, of: 500, isPart: true)
        let some = note(3, of: 20), part = note(3, of: 500, isPart: true, hasSyncState: true)
        XCTAssertNotEqual(nothing, nothingYet, "behind the part it looked at there may be some")
        XCTAssertTrue(nothingYet.contains("500"))
        XCTAssertTrue(some.contains("3") && some.contains("20"), some)
        XCTAssertFalse(some.contains(more) || some.contains(again))
        XCTAssertTrue(part.contains(more) && part.contains(again), part)
        for text in [nothing, nothingYet, some, part] {
            for promise in ["now", "jetzt", "gerade", "Nothing new", "Nichts Neues"] { XCTAssertFalse(text.contains(promise), text) }
        }
    }

    /// A backup is one archive: "1 document" would say that it holds a single one of two thousand.
    func testWhatARunHasWorkedOn() {
        let documents = String(localized: "\(3) documents"), entries = String(localized: "\(3) entries")
        XCTAssertNotEqual(documents, entries)
        for kind in ["import", "importgroup"] { XCTAssertEqual(TaskTexts.amount(3, kind: kind), documents, kind) }
        XCTAssertEqual(TaskTexts.amount(3, kind: "export", exportType: "export"), documents)
        XCTAssertNil(TaskTexts.amount(1, kind: "export", exportType: "backup"))
        // the history does not say what kind of export it was
        for kind in ["export", "scan", "align"] { XCTAssertEqual(TaskTexts.amount(3, kind: kind), entries, kind) }
        XCTAssertNil(TaskTexts.amount(nil, kind: "import"))
    }

    func testWhereABackupGoes() throws {
        func backup(_ json: String) throws -> ExportTask.Backup { try MatClient.decoder.decode(ExportTask.Backup.self, from: Data(json.utf8)) }
        let cloud = try backup(#"{"toMatCloud": true, "targetPath": "/data/backup", "retention": 30}"#)
        XCTAssertEqual(TaskTexts.target(of: cloud)?.target, "MatCloud", "not the folder it went into before")
        XCTAssertEqual(TaskTexts.kept(of: cloud), 10, "more MatCloud does not keep")
        let folder = try backup(#"{"toMatCloud": false, "targetPath": "/data/backup", "retention": 30}"#)
        XCTAssertEqual(TaskTexts.target(of: folder)?.target, "/data/backup")
        XCTAssertEqual(TaskTexts.kept(of: folder), 30)
        let older = try backup(#"{"targetPath": "", "retention": 7}"#)
        XCTAssertNil(TaskTexts.target(of: older), "a MatPaper that does not say where it goes")
        XCTAssertEqual(TaskTexts.kept(of: older), 7)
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
