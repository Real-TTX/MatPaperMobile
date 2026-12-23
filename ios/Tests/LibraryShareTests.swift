import MatKit
import XCTest
@testable import MatPaper

/// What this iPhone writes into a library on a NAS while the connection breaks off: whole or not at all, and never in the place of something nobody has read.
final class LibraryShareTests: XCTestCase {
    private var disk: FakeShare!
    private var share: NASShare!
    private let account = NASAccount(connectionID: "x", host: "nas.local", share: "Daten", folder: "Ablage", user: "", password: "")

    override func setUp() async throws {
        disk = FakeShare()
        share = NASShare(account: account, files: disk)
        try await share.open()
    }

    private func block(_ hash: String) -> LibraryBlock { LibraryBlock(contentHash: hash, name: "Werbung", blockedBy: "MatPaper iOS") }

    /// The contents on the blocklist of the library.
    private func blocked() throws -> [String] {
        let list = try JSONValue.parse(try XCTUnwrap(disk.files["Ablage/" + LibraryLayout.blocklist]))
        return try XCTUnwrap(list.object?["blocked"]?.array).compactMap { $0.object?["contentHash"]?.string }
    }

    /// Everything in Eingang, hidden files too.
    private func inbox() -> [String] { disk.files.keys.filter { $0.hasPrefix("Ablage/Eingang/") }.map { String($0.dropFirst("Ablage/Eingang/".count)) }.sorted() }

    private func hidden() -> [String] { disk.files.keys.filter { $0.hasSuffix(".part") || $0.hasSuffix(".old") } }

    private func fails(_ kind: NASError.Kind? = nil, _ work: () async throws -> Void, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            try await work()
            XCTFail("came through", file: file, line: line)
        } catch {
            if let kind { XCTAssertEqual((error as? NASError)?.kind, kind, "\(error)", file: file, line: line) }
        }
    }

    private static let list = #"{"version": 1, "note": "from the computer", "blocked": [{"id": "aa", "contentHash": "AA", "name": "Prospekt", "by": 7}]}"#

    // MARK: - the blocklist and the journal

    func testABlocklistNobodyCouldReadIsNeverReplaced() async throws {
        disk.put(Self.list, "Ablage/" + LibraryLayout.blocklist)
        for kind in [NASError.Kind.unreachable, .readOnly, .other] {
            disk.refuse(.read, times: 1, kind)
            await fails(kind) { try await share.block([block("bb")]) }
        }
        XCTAssertEqual(disk.text("Ablage/" + LibraryLayout.blocklist), Self.list)

        disk.put("{ \"blocked\": [", "Ablage/" + LibraryLayout.blocklist)
        await fails(.message) { try await share.block([block("bb")]) }
        XCTAssertEqual(disk.text("Ablage/" + LibraryLayout.blocklist), "{ \"blocked\": [", "half a text: the computer may still mend it")
        XCTAssertEqual(disk.files.count, 1, "nothing else was written")
    }

    func testABlocklistGetsItsNewContent() async throws {
        try await share.block([block("bb")])
        XCTAssertEqual(try blocked(), ["bb"], "a library without one")
        try await share.block([block("cc"), block("BB")])
        XCTAssertEqual(try blocked(), ["bb", "cc"], "each content once")
        XCTAssertEqual(hidden(), [])
    }

    func testTheOldBlocklistIsBackWhenTheNewOneDoesNotGetThere() async throws {
        disk.put(Self.list, "Ablage/" + LibraryLayout.blocklist)
        disk.refuse(.rename, times: 1) { $0.hasSuffix("/blocklist.json") }
        await fails(.unreachable) { try await share.block([block("bb")]) }
        XCTAssertEqual(disk.text("Ablage/" + LibraryLayout.blocklist), Self.list)
        XCTAssertEqual(hidden(), [])
        try await share.block([block("bb")])
        XCTAssertEqual(try blocked(), ["AA", "bb"])
    }

    /// The connection is gone between the two renames, and with it the way back: the next change and the next visit find the old text where it waits.
    func testAWriteThatBrokeOffInTheMiddleIsMended() async throws {
        let list = "Ablage/" + LibraryLayout.blocklist, aside = "Ablage/" + NASShare.aside(LibraryLayout.blocklist)
        disk.put(Self.list, list)
        disk.refuse(.rename) { $0.hasSuffix("/blocklist.json") }
        await fails(.unreachable) { try await share.block([block("bb")]) }
        XCTAssertNil(disk.text(list))
        XCTAssertEqual(disk.text(aside), Self.list, "nothing is lost")

        disk.work()
        let isBack = try await share.putBack(LibraryLayout.blocklist)
        XCTAssertTrue(isBack)
        XCTAssertEqual(disk.text(list), Self.list)
        XCTAssertNil(disk.text(aside))

        disk.refuse(.rename) { $0.hasSuffix("/blocklist.json") }
        await fails(.unreachable) { try await share.block([block("bb")]) }
        disk.work()
        try await share.block([block("bb")])
        XCTAssertEqual(try blocked(), ["AA", "bb"])
        XCTAssertNil(disk.text(aside))
    }

    /// The new text got there, only the old one could not be taken away: that stops no later change.
    func testAnOldTextLeftAsideStopsNothing() async throws {
        disk.put(Self.list, "Ablage/" + LibraryLayout.blocklist)
        disk.refuse(.delete, times: 1) { $0.hasSuffix(".old") }
        try await share.block([block("bb")])
        XCTAssertEqual(hidden().count, 1)
        try await share.block([block("cc")])
        XCTAssertEqual(try blocked(), ["AA", "bb", "cc"])
        XCTAssertEqual(hidden(), [])
    }

    /// A list that is there is never replaced by what lies beside it.
    func testOnlyAMissingFileIsPutBack() async throws {
        disk.put(Self.list, "Ablage/" + LibraryLayout.blocklist)
        disk.put("{}", "Ablage/" + NASShare.aside(LibraryLayout.blocklist))
        let isBack = try await share.putBack(LibraryLayout.blocklist)
        XCTAssertFalse(isBack)
        XCTAssertEqual(disk.text("Ablage/" + LibraryLayout.blocklist), Self.list)
    }

    func testTheJournalKeepsItsLines() async throws {
        let path = "\(LibraryLayout.journal)/iphone-1.jsonl"
        disk.put("{\"c\":\"Trashed\",\"p\":\"a.pdf\"}", "Ablage/" + path)
        let line = LibraryJournalLine(change: .trashed, path: "b.pdf", device: "MatPaper iOS")
        disk.refuse(.read, times: 1)
        await fails(.unreachable) { try await share.journal([line], device: "iphone-1") }
        XCTAssertEqual(disk.text("Ablage/" + path), "{\"c\":\"Trashed\",\"p\":\"a.pdf\"}")

        try await share.journal([line], device: "iphone-1")
        let lines = try XCTUnwrap(disk.text("Ablage/" + path)).split(separator: "\n")
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines.last?.contains("b.pdf"), true)
    }

    func testTheTextsThemselves() throws {
        XCTAssertNil(try LibraryTexts.blocklist(Data(Self.list.utf8), adding: [block("aa")]), "on it already, in other letters")
        let added = try XCTUnwrap(try LibraryTexts.blocklist(Data(Self.list.utf8), adding: [block("bb"), block("bb")]))
        let object = try XCTUnwrap(try JSONValue.parse(added).object)
        XCTAssertEqual(object["note"], .string("from the computer"), "what the app does not know stays")
        XCTAssertEqual(object["blocked"]?.array?.count, 2)
        XCTAssertEqual(object["blocked"]?.array?.first?.object?["by"], .int(7))
        for empty in [nil, Data(), Data(" \n".utf8), Data("{}".utf8)] {
            let list = try JSONValue.parse(try XCTUnwrap(try LibraryTexts.blocklist(empty, adding: [block("bb")])))
            XCTAssertEqual(list.object?["blocked"]?.array?.count, 1)
            XCTAssertEqual(list.object?["version"], .int(1))
        }
        for broken in ["nothing", "[]", #"{"blocked": "all"}"#, #"{"blocked": [}"#] {
            XCTAssertThrowsError(try LibraryTexts.blocklist(Data(broken.utf8), adding: [block("bb")]), broken)
        }

        let line = LibraryJournalLine(change: .trashed, path: "b.pdf", device: "MatPaper iOS")
        let cutOff = String(decoding: LibraryTexts.journal(Data("{\"c\":\"Tra".utf8), adding: [line]), as: UTF8.self)
        XCTAssertEqual(cutOff.split(separator: "\n").count, 2, "a line that was cut off spoils no other")
        XCTAssertTrue(cutOff.hasSuffix("\n"))
    }

    // MARK: - the walk of the library

    private func walk(_ known: [LibraryFile] = []) async throws -> [String] {
        try await share.scan(known: Dictionary(uniqueKeysWithValues: known.map { ($0.path, $0) })).map(\.path).sorted()
    }

    /// Somebody's own folder in the library, which this account may not open: everything else is read, and what is known of the folder stays.
    func testAFolderThatCannotBeOpenedCostsNoOther() async throws {
        let all = ["2026/Brief.pdf", "Privat/Alt/Police.pdf", "Privat/Vertrag.pdf", "Privatfotos/Haus.pdf"], others = ["2026/Brief.pdf", "Privatfotos/Haus.pdf"]
        for path in all { disk.put("%PDF", "Ablage/" + path) }
        let known = try await share.scan(known: [:])
        XCTAssertEqual(known.map(\.path).sorted(), all)
        func refuse(_ kind: NASError.Kind) {
            disk.work()
            disk.refuse(.list, kind) { $0 == "Ablage/Privat" }
        }
        for kind in [NASError.Kind.readOnly, .other] {
            refuse(kind)
            let again = try await walk(known)
            XCTAssertEqual(again, all, "\(kind)")
            let first = try await walk()
            XCTAssertEqual(first, others, "\(kind)")
        }
        // a computer has just taken it away
        refuse(.notFound)
        let rest = try await walk(known)
        XCTAssertEqual(rest, others)
        // these say nothing about the folder
        for kind in [NASError.Kind.unreachable, .signIn] {
            refuse(kind)
            await fails(kind) { _ = try await walk(known) }
        }
    }

    /// The library itself: nothing was to be written, so nothing is said about writing.
    func testALibraryThatCannotBeOpenedSaysSo() async throws {
        disk.put("%PDF", "Ablage/Brief.pdf")
        disk.refuse(.list, .readOnly)
        disk.refuse(.write, .readOnly)
        func text(_ work: () async throws -> Void) async -> String? {
            do {
                try await work()
                return nil
            } catch {
                return error.localizedDescription
            }
        }
        let looking = await text { _ = try await walk() }
        XCTAssertEqual(looking, String(localized: "This account may not open the folder on the NAS."))
        disk.work()
        disk.refuse(.write, .readOnly)
        let file = try scan()
        let writing = await text { _ = try await send(file) }
        XCTAssertEqual(writing, String(localized: "This account may not write into the folder on the NAS."))
    }

    // MARK: - moving

    func testADocumentMovesWithItsSidecarOrNotAtAll() async throws {
        disk.put("%PDF", "Ablage/Eingang/Scan.pdf")
        disk.put("{}", "Ablage/Eingang/Scan.pdf.matpaper.json")
        let before = disk.files
        disk.refuse(.rename, times: 1) { $0.hasSuffix(LibraryLayout.sidecarSuffix) }
        await fails(.unreachable) { try await share.trash("Eingang/Scan.pdf", stamp: "2026-12-22 040000") }
        XCTAssertEqual(disk.files, before, "the file went back")

        // whether there is a sidecar is not known: nothing moves
        disk.refuse(.look, times: 1)
        await fails(.unreachable) { try await share.trash("Eingang/Scan.pdf", stamp: "2026-12-22 040000") }
        XCTAssertEqual(disk.files, before)

        try await share.trash("Eingang/Scan.pdf", stamp: "2026-12-22 040000")
        XCTAssertEqual(disk.files.keys.sorted(), ["", LibraryLayout.sidecarSuffix].map { "Ablage/.thixpaper/trash/2026-12-22 040000/Eingang/Scan.pdf\($0)" })
    }

    // MARK: - the folder it leaves

    func testAFolderLeftEmptyGoesAndSoDoTheOnesAboveIt() async throws {
        disk.put("", "Ablage/Stadtwerke/2026/Rechnung/.DS_Store")
        disk.put("", "Ablage/Stadtwerke/2026/Rechnung/Thumbs.db")
        disk.put("%PDF", "Ablage/Stadtwerke/Vertrag.pdf")
        await share.removeEmptyFolders(from: "Stadtwerke/2026/Rechnung")
        XCTAssertEqual(disk.folders, ["Ablage", "Ablage/Stadtwerke"])
        XCTAssertEqual(disk.files.keys.sorted(), ["Ablage/Stadtwerke/Vertrag.pdf"])
    }

    func testAFolderWithSomethingInItStays() async throws {
        disk.put("", "Ablage/Notizen/.DS_Store")
        disk.put("x", "Ablage/Notizen/notes.pages")
        disk.put("x", "Ablage/Fotos/@eaDir/a.jpg")
        disk.put("", "Ablage/Eingang/.DS_Store")
        let (files, folders) = (disk.files, disk.folders)
        // a file this app does not know, a folder of the NAS, the inbox, the library itself
        for folder in ["Notizen", "Fotos", "Eingang", ""] { await share.removeEmptyFolders(from: folder) }
        XCTAssertEqual(disk.files, files)
        XCTAssertEqual(disk.folders, folders)

        // somebody puts a file there at that very moment: the NAS keeps the folder
        disk.put("", "Ablage/2026/.DS_Store")
        let isAsked = expectation(description: "the folder is about to go")
        disk.stop(.delete, reached: isAsked) { $0 == "Ablage/2026" }
        let share = share!
        let tidying = Task { await share.removeEmptyFolders(from: "2026") }
        await fulfillment(of: [isAsked], timeout: 5)
        disk.put("%PDF", "Ablage/2026/Brief.pdf")
        disk.goOn()
        await tidying.value
        XCTAssertEqual(disk.text("Ablage/2026/Brief.pdf"), "%PDF")
        XCTAssertTrue(disk.folders.contains("Ablage/2026"))
    }

    // MARK: - a scan into the inbox

    private func scan(_ text: String = "%PDF-1.4 Brief") throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).pdf")
        try Data(text.utf8).write(to: url)
        return url
    }

    private func send(_ file: URL, _ name: String = "Scan.pdf", token: String = "11111111-aaaa", again: Bool = false) async throws -> String {
        try await share.putIntoInbox(file, name: name, title: "Brief", token: token, again: again, generator: "MatPaper iOS Test")
    }

    /// Sent again after every step that can break off, a scan is one document in the end.
    func testAScanSentAgainStaysOneDocument() async throws {
        let file = try scan()
        // the hidden file of the first attempt could not be taken away again: the next one does it
        disk.refuse(.rename, times: 1) { $0.hasSuffix("/Scan.pdf") }
        disk.refuse(.delete, times: 1) { $0.hasSuffix(".part") }
        await fails(.unreachable) { _ = try await send(file) }
        XCTAssertEqual(inbox().count, 1)

        let steps: [(FakeShare.Step, String)] = [(.write, ".part"), (.rename, "/Scan.pdf"), (.rename, "/Scan.pdf.matpaper.json"), (.write, ".part")]
        for step in steps {
            disk.refuse(step.0, times: 1) { $0.hasSuffix(step.1) }
            await fails(.unreachable) { _ = try await send(file, again: true) }
            XCTAssertLessThanOrEqual(inbox().filter { $0.hasSuffix(".pdf") }.count, 1, "after \(step)")
        }
        let path = try await send(file, again: true)
        XCTAssertEqual(path, "Eingang/Scan.pdf")
        XCTAssertEqual(inbox(), ["Scan.pdf", "Scan.pdf.matpaper.json"])
        let sidecar = try XCTUnwrap(LibraryMeta.parse(try XCTUnwrap(disk.files["Ablage/Eingang/Scan.pdf.matpaper.json"])))
        XCTAssertEqual(sidecar.title, "Brief")
        XCTAssertEqual(sidecar.token, "11111111-aaaa")

        // it had arrived, only the answer got lost
        let again = try await send(file, again: true)
        XCTAssertEqual(again, path)
        XCTAssertEqual(inbox().filter { $0.hasSuffix(".pdf") }.count, 1)
    }

    /// Two scans of the same minute have the same name – and may even be of the same length.
    func testAnotherScanOfTheSameNameGetsANumber() async throws {
        let first = try await send(try scan("%PDF-1.4 A"), token: "a")
        let second = try await send(try scan("%PDF-1.4 B"), token: "b")
        XCTAssertEqual([first, second], ["Eingang/Scan.pdf", "Eingang/Scan (2).pdf"])
        XCTAssertEqual(disk.text("Ablage/Eingang/Scan.pdf"), "%PDF-1.4 A")
        XCTAssertEqual(disk.text("Ablage/Eingang/Scan (2).pdf"), "%PDF-1.4 B")

        // a file somebody else put there without a description, of the same length
        disk.put("%PDF-1.4 C", "Ablage/Eingang/Brief.pdf")
        let third = try await send(try scan("%PDF-1.4 D"), "Brief.pdf", token: "d")
        XCTAssertEqual(third, "Eingang/Brief (2).pdf")
        XCTAssertEqual(disk.text("Ablage/Eingang/Brief.pdf"), "%PDF-1.4 C")
    }

    func testALibraryTakesOnlyWhatItCanShow() async throws {
        for name in ["Belege.zip", "IMG_0001.heic"] {
            await fails(.message) { _ = try await send(try scan(), name) }
        }
        XCTAssertTrue(disk.files.isEmpty)
    }

    /// A later version of MatPaper made the library: this app would put files of an old format into it.
    func testAScanDoesNotGoIntoALibraryOfANewerFormat() async throws {
        let manifest = "Ablage/" + LibraryLayout.manifest
        disk.put(#"{"id": "x", "name": "Ablage", "formatVersion": \#(LibraryLayout.formatVersion + 1)}"#, manifest)
        await fails(.message) { _ = try await send(try scan()) }

        // which one it is cannot be read now: the scan waits
        disk.put(#"{"id": "x", "name": "Ablage", "formatVersion": \#(LibraryLayout.formatVersion)}"#, manifest)
        disk.refuse(.read, times: 1) { $0 == manifest }
        await fails(.unreachable) { _ = try await send(try scan()) }
        XCTAssertEqual(disk.files.keys.sorted(), [manifest], "nothing was written")
        XCTAssertFalse(disk.folders.contains("Ablage/Eingang"))

        _ = try await send(try scan(), "A.pdf", token: "a")
        // half a manifest says nothing about a newer format
        disk.put("{", manifest)
        _ = try await send(try scan(), "B.pdf", token: "b")
        XCTAssertEqual(inbox().filter { $0.hasSuffix(".pdf") }, ["A.pdf", "B.pdf"])
    }

    func testAPortThatIsNoneNeverReachesTheNetwork() async throws {
        let disk = FakeShare()
        let account = NASAccount(connectionID: "x", host: "nas.local:99999", share: "Daten", folder: "", user: "", password: "")
        await fails(.message) { try await NASShare(account: account, files: disk).open() }
        XCTAssertEqual(disk.connects, 0)
        await fails(.message) { _ = try await NASProbe.shares(host: "nas.local:99999", user: "", password: "") }
    }
}

/// The app is left while something runs in a library: what was begun gets done, only the walk of the library ends.
@MainActor
final class LibraryLeftTests: XCTestCase {
    private var disk: FakeShare!
    private var store: NASStore!

    override func setUp() async throws {
        let disk = FakeShare()
        disk.put("%PDF", "Ablage/Eingang/Scan.pdf")
        disk.put(#"{"version": 1, "title": "Brief", "reviewed": false}"#, "Ablage/Eingang/Scan.pdf.matpaper.json")
        let connection = Connection(id: "test-\(UUID().uuidString)", kind: .nas, name: "Ablage", server: "", accountName: nil, host: "nas.local", share: "Daten",
                                    folder: "Ablage", user: "")
        self.disk = disk
        store = NASStore(connection: connection) { NASShare(account: $0, files: disk) }
        await store.refresh()
        XCTAssertEqual(store.inbox.map(\.title), ["Brief"])
    }

    override func tearDown() async throws {
        store.forget()
    }

    /// Runs `work` until the share gets to `step`, leaves the app there and lets the share go on.
    private func leave(at step: FakeShare.Step, _ isMeant: @escaping (String) -> Bool, during work: @escaping @MainActor () async throws -> Void) async throws {
        let isThere = expectation(description: "the share got to the step")
        disk.stop(step, reached: isThere, isMeant)
        let working = Task { try await work() }
        await fulfillment(of: [isThere], timeout: 10)

        let store = store!
        let closing = Task { await store.closeConnection() }
        // long enough for a connection that would not wait
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertTrue(disk.isConnected, "something still runs on it")
        disk.goOn()
        try await working.value
        await closing.value
        XCTAssertFalse(disk.isConnected)
    }

    /// "Löschen" confirmed and the app left at once: the document does not get into the trash without its title and its filing.
    func testADocumentOnItsWayIntoTheTrashGetsThere() async throws {
        let store = store!
        let document = try XCTUnwrap(store.inbox.first)
        try await leave(at: .rename, { _ in true }) { try await store.delete(document, block: false) }
        XCTAssertTrue(store.inbox.isEmpty)
        let scans = disk.files.keys.filter { $0.contains("/Scan.pdf") }
        XCTAssertEqual(scans.count, 2)
        XCTAssertTrue(scans.allSatisfy { $0.hasPrefix("Ablage/.thixpaper/trash/") }, "\(scans)")
    }

    func testTheWalkOfTheLibraryEndsAndStartsAnew() async throws {
        disk.put("%PDF", "Ablage/2026/Strom.pdf")
        let store = store!
        try await leave(at: .list, { $0.hasSuffix("/2026") }) { await store.refresh() }
        XCTAssertEqual(store.status, .idle, "that is no error")
        XCTAssertEqual(store.documents.count, 1, "as it was before")

        await store.refresh()
        XCTAssertEqual(store.documents.count, 2)
    }
}
