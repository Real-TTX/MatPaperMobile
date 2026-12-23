import MatKit
import XCTest
@testable import MatPaper

/// The app's calls against a real TEST MatPaper (`MATPAPER_SERVER` + `MATPAPER_TOKEN`, the key of a device sign-in of admin@example.com –
/// `node scripts/matpaper-test-token.mjs`; build.sh hands both to the tests). Skipped without them. It uploads a drawn letter, files it, ignores
/// another and moves both into MatPaper's trash at the end – never a real document.
@MainActor
final class LiveMatPaperTests: XCTestCase {
    private var store: PaperStore!

    override func setUp() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let server = environment["MATPAPER_SERVER"].flatMap({ $0.isEmpty ? nil : MatServer.normalize($0) }),
              let token = environment["MATPAPER_TOKEN"], !token.isEmpty else {
            throw XCTSkip("no test MatPaper")
        }
        Connections.setToken(token, for: "live-matpaper")
        store = PaperStore(connection: Connection(id: "live-matpaper", name: "Test", server: server.absoluteString, accountName: nil))
    }

    override func tearDown() async throws {
        store?.forget()
        AppGroup.keychain.delete("token.live-matpaper")
    }

    func testTheStoreLoadsWhatTheKeySees() async throws {
        await store.refresh()
        XCTAssertEqual(store.status, .idle)
        let me = try XCTUnwrap(store.me)
        XCTAssertTrue(me.canFile, "a device key may write")
        XCTAssertTrue(me.has(.webView))
        XCTAssertFalse(store.recent.isEmpty, "the test MatPaper has sample letters")
        XCTAssertFalse(store.correspondents.isEmpty)
        XCTAssertFalse(store.storageLocations.isEmpty)
        XCTAssertTrue(ConnectionFeatures.takesTitle("live-matpaper"))

        // the search of the list, the thumbnail, the file kept for offline
        let query = DocumentQuery(store: store)
        query.filter.text = "Stromabrechnung"
        await query.reload()
        let strom = try XCTUnwrap(query.items.first)
        XCTAssertTrue(strom.title.contains("Strom"))
        let image = await store.thumbnail(of: strom)
        XCTAssertNotNil(image, "MatPaper draws the first page")
        let file = try await FileCache.file(of: strom, store: store)
        XCTAssertEqual(String(decoding: try Data(contentsOf: file).prefix(5), as: UTF8.self), "%PDF-")
        XCTAssertNotNil(FileCache.cached(strom, connection: store.connection.id))
        let text = try await XCTUnwrap(store.api).text(strom.id)
        XCTAssertTrue(text.contains("Stadtwerke"))
    }

    func testAScanGoesIntoTheInboxIsFiledAndDeleted() async throws {
        await store.refresh()
        let api = try XCTUnwrap(store.api)
        let marker = "Test-Scan \(Int(Date().timeIntervalSince1970))"

        // the scan as the app makes it: drawn pages → PDF → the body of the queue → POST /documents
        let pdf = FileManager.default.temporaryDirectory.appendingPathComponent("\(marker).pdf")
        #if DEBUG
        try ScanPDF.make(FakeScan.images, to: pdf)
        #endif
        let item = try Outbox.add(file: pdf, fileName: "\(marker).pdf", connectionID: store.connection.id, title: marker, move: true)
        defer { Outbox.remove(item.id) }
        let body = try Outbox.writeBody(of: item, sendTitle: true)
        let (data, response) = try await PaperAPI.session.upload(for: api.uploadRequest(contentType: body.contentType), fromFile: body.url)
        let outcome = try XCTUnwrap(Outbox.outcome(status: (response as? HTTPURLResponse)?.statusCode ?? 0, data: data))
        XCTAssertEqual(outcome.state, .done, outcome.message ?? "")
        XCTAssertEqual(outcome.result, "created")
        let id = try XCTUnwrap(outcome.documentID)

        // in the inbox with its title, once MatPaper has read it
        var document = try await api.document(id)
        for _ in 0..<60 where document.isReading {
            try await Task.sleep(nanoseconds: 1_000_000_000)
            document = try await api.document(id)
        }
        XCTAssertTrue(document.isPending)
        XCTAssertEqual(document.title, marker)
        await store.refreshInbox()
        XCTAssertTrue(store.inbox.contains { $0.id == id })
        _ = try await api.suggestions(id)

        // the filing: a new correspondent and tag, a date – then confirmed into the default location
        var draft = FilingDraft(document)
        draft.correspondent = [.new("Gartenbau Grünfink")]
        draft.tags = [.new("Garten")]
        draft.hasDate = true
        draft.date = try XCTUnwrap(PaperDate.day("2026-12-01"))
        let location = store.storageLocations.first { $0.isDefault == true }?.id
        document = try await store.confirm(document, draft.changes, location: location)
        XCTAssertEqual(document.review, "reviewed")
        XCTAssertEqual(document.correspondent?.name, "Gartenbau Grünfink")
        XCTAssertEqual(document.tagList.map(\.name), ["Garten"])
        XCTAssertEqual(document.date, "2026-12-01")
        XCTAssertNotNil(document.storageLocation)
        XCTAssertFalse(store.inbox.contains { $0.id == id })
        XCTAssertTrue(store.correspondents.contains { $0.name == "Gartenbau Grünfink" }, "the names load again after createNames")

        // a title only
        var change = DocumentChange()
        change.set("title", .string(marker + " (geändert)"))
        document = try await store.change(document, change)
        XCTAssertEqual(document.title, marker + " (geändert)")

        // the tag taken off and put on again, by its number
        let tags = document.tagList
        draft = FilingDraft(document)
        draft.tags = []
        document = try await store.change(document, draft.changes)
        XCTAssertEqual(document.tagList, [])
        draft = FilingDraft(document)
        draft.tags = tags.map(NameChoice.existing)
        document = try await store.change(document, draft.changes)
        XCTAssertEqual(document.tagList.map(\.name), ["Garten"])

        // into MatPaper's trash; back and away again
        try await store.delete(document, block: false)
        let restored = try await store.restore(document)
        XCTAssertNotEqual(restored.deleted, true)
        try await store.delete(restored, block: false)
        XCTAssertFalse(store.recent.contains { $0.id == id })
    }

    /// The recipients of the seed: what one brings to a scan that waits, another one, confirmed as by the swipe, and the filter.
    func testAScanAndItsRecipient() async throws {
        await store.refresh()
        let api = try XCTUnwrap(store.api)
        try XCTSkipUnless(store.me?.has(.recipients) == true, "an older MatPaper")
        func recipient(_ name: String) throws -> Named { try XCTUnwrap(store.recipients.first { $0.name.hasPrefix(name) }, "seed the test MatPaper").named }
        let (craft, family) = (try recipient("Muster Handwerk"), try recipient("Familie Mustermann"))

        let marker = "Test-Empfänger \(Int(Date().timeIntervalSince1970))"
        let pdf = FileManager.default.temporaryDirectory.appendingPathComponent("\(marker).pdf")
        #if DEBUG
        try ScanPDF.make(FakeScan.images, to: pdf)
        #endif
        let item = try Outbox.add(file: pdf, fileName: "\(marker).pdf", connectionID: store.connection.id, title: marker, recipient: craft, move: true)
        defer { Outbox.remove(item.id) }
        let body = try Outbox.writeBody(of: item, sendTitle: true)
        let (data, response) = try await PaperAPI.session.upload(for: api.uploadRequest(contentType: body.contentType), fromFile: body.url)
        let id = try XCTUnwrap(Outbox.outcome(status: (response as? HTTPURLResponse)?.statusCode ?? 0, data: data)?.documentID)
        var document = try await api.document(id)
        for _ in 0..<60 where document.isReading {
            try await Task.sleep(for: .seconds(1))
            document = try await api.document(id)
        }
        XCTAssertEqual(document.recipient?.id, craft.id, "the choice before the upload")
        XCTAssertTrue(document.tagList.contains { $0.name == "Handwerk" }, "\(document.tagList)")

        let page = ShownDocument(document, store: store)
        await page.reload()
        XCTAssertTrue(page.reasons.ofTags(in: page.document).contains { $0.about == "Handwerk" && $0.reason.source == "preset" })
        document = try await store.setRecipient(family.id, of: document)
        XCTAssertEqual(document.tagList.map(\.name).filter { ["Handwerk", "Privat"].contains($0) }, ["Privat"], "the preset follows it")

        document = try await store.confirm(document)
        XCTAssertEqual(document.review, "reviewed")
        XCTAssertEqual(document.recipient?.id, family.id)
        document = try await store.setRecipient(craft.id, of: document)
        XCTAssertTrue(document.tagList.contains { $0.name == "Privat" }, "in the archive nothing else changes")

        func found(_ change: (inout DocumentFilter) -> Void) async throws -> Bool {
            var filter = DocumentFilter()
            filter.text = marker
            change(&filter)
            return try await api.documents(filter, web: true, page: 1, pageSize: 50).items.contains { $0.id == id }
        }
        let table: [(Bool, (inout DocumentFilter) -> Void)] = [
            (true, { $0.recipients = [craft] }), (false, { $0.recipients = [family] }), (true, { $0.recipients = [family, craft] }),
            (false, { $0.withoutRecipient = true }), (true, { $0.recipients = [craft]; $0.withoutRecipient = true }),
        ]
        for (index, (expected, change)) in table.enumerated() {
            let isThere = try await found(change)
            XCTAssertEqual(isThere, expected, "filter \(index)")
        }
        try await store.delete(document, block: false)
    }

    func testIgnoredAndBackIntoTheInbox() async throws {
        await store.refresh()
        let api = try XCTUnwrap(store.api)
        let marker = "Test-Ignorieren \(Int(Date().timeIntervalSince1970))"
        let pdf = FileManager.default.temporaryDirectory.appendingPathComponent("ignore.pdf")
        #if DEBUG
        try ScanPDF.make([FakeScan.images[1]], to: pdf)
        #endif
        let item = try Outbox.add(file: pdf, fileName: "\(marker).pdf", connectionID: store.connection.id, title: marker, move: true)
        defer { Outbox.remove(item.id) }
        let body = try Outbox.writeBody(of: item, sendTitle: true)
        let (data, response) = try await PaperAPI.session.upload(for: api.uploadRequest(contentType: body.contentType), fromFile: body.url)
        let id = try XCTUnwrap(Outbox.outcome(status: (response as? HTTPURLResponse)?.statusCode ?? 0, data: data)?.documentID)
        var document = try await api.document(id)
        for _ in 0..<60 where document.isReading {
            try await Task.sleep(nanoseconds: 1_000_000_000)
            document = try await api.document(id)
        }

        // a file that still waits in the staging area cannot be ignored (MatPaper: 409) – the message is MatPaper's
        do {
            try await store.ignore(document)
            XCTAssertTrue(store.ignored.contains { $0.id == id })
            try await store.backToInbox(document)
            XCTAssertTrue(store.inbox.contains { $0.id == id })
        } catch let error as MatAPIError {
            XCTAssertEqual(error.status, 409)
            XCTAssertFalse(error.message.isEmpty)
        }
        try await store.delete(document, block: false)
        XCTAssertFalse(store.inbox.contains { $0.id == id })
    }
}

/// "Delete and block" from the inbox against the test MatPaper: the document into the trash, its content on MatPaper's blocklist (lifted again after).
@MainActor
final class LiveBlockTests: XCTestCase {
    func testDeleteAndBlockPutsTheContentOnTheBlocklist() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let server = environment["MATPAPER_SERVER"].flatMap({ $0.isEmpty ? nil : MatServer.normalize($0) }),
              let token = environment["MATPAPER_TOKEN"], !token.isEmpty else {
            throw XCTSkip("no test MatPaper")
        }
        Connections.setToken(token, for: "live-block")
        let store = PaperStore(connection: Connection(id: "live-block", name: "Test", server: server.absoluteString, accountName: nil))
        defer {
            store.forget()
            AppGroup.keychain.delete("token.live-block")
        }
        await store.refresh()
        let me = try XCTUnwrap(store.me)
        XCTAssertTrue(me.canBlock, "MatPaper offers block")
        let api = try XCTUnwrap(store.api)

        let pdf = FileManager.default.temporaryDirectory.appendingPathComponent("block.pdf")
        #if DEBUG
        try ScanPDF.make(FakeScan.images, to: pdf)
        #endif
        let item = try Outbox.add(file: pdf, fileName: "Block-Test \(Int(Date().timeIntervalSince1970)).pdf", connectionID: "live-block", title: "Werbung", move: true)
        defer { Outbox.remove(item.id) }
        let body = try Outbox.writeBody(of: item, sendTitle: true)
        let (data, response) = try await PaperAPI.session.upload(for: api.uploadRequest(contentType: body.contentType), fromFile: body.url)
        let id = try XCTUnwrap(Outbox.outcome(status: (response as? HTTPURLResponse)?.statusCode ?? 0, data: data)?.documentID)
        var document = try await api.document(id)
        for _ in 0..<60 where document.isReading {
            try await Task.sleep(nanoseconds: 1_000_000_000)
            document = try await api.document(id)
        }
        await store.refreshInbox()
        XCTAssertTrue(store.inbox.contains { $0.id == id })

        try await store.delete(document, block: true)
        XCTAssertFalse(store.inbox.contains { $0.id == id }, "out of the inbox at once")
        let blocked = try await api.blocklist()
        let entry = try XCTUnwrap(blocked.first { $0.contentHash == document.contentHash }, "the content is blocked")
        try await api.unblock(entry.id)
    }
}

/// MatPaper's tasks against the test MatPaper (the key of admin@example.com, an administrator): a rule of its own is made, switched off and on,
/// run, found in the history with its log, tried dry, started over and deleted again.
@MainActor
final class LiveTaskTests: XCTestCase {
    func testARuleIsRunSwitchedAndFoundInTheHistory() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let server = environment["MATPAPER_SERVER"].flatMap({ $0.isEmpty ? nil : MatServer.normalize($0) }),
              let token = environment["MATPAPER_TOKEN"], !token.isEmpty else {
            throw XCTSkip("no test MatPaper")
        }
        let api = PaperAccount(connectionID: "live-tasks", server: server, token: token).api
        let me = try await api.me()
        guard me.managesTasks else { throw XCTSkip("the test MatPaper has no task API") }

        // a rule of the test's own (MatPaper's create is not in the app: the forms stay in the browser)
        let body = JSONValue.object([
            "name": .string("Live-Test \(UUID().uuidString.prefix(6))"), "type": .string("filesystem"), "enabled": .bool(true), "cron": .string("0 4 * * *"),
            "filesystem": .object(["sourcePath": .string("/data/live-test-empty"), "pattern": .string("*.pdf"), "postAction": .string("none")]),
        ]).encoded()
        let (data, _) = try await api.client.send(api.client.request("tasks/imports", method: "POST", json: body))
        let made = try MatClient.decoder.decode(ImportRule.self, from: data)
        addTeardownBlock { _ = try? await api.client.send(api.client.request("tasks/imports/\(made.id)", method: "DELETE")) }

        let rules = try await api.importRules()
        XCTAssertTrue(rules.contains { $0.id == made.id && $0.enabled })
        XCTAssertEqual(CronText.describe(made.cron), String(localized: "Daily at \(Self.time(4, 0))"))

        try await api.setEnabled(.import, made.id, false)
        let off = try await api.importRule(made.id)
        XCTAssertFalse(off.enabled)
        try await api.setEnabled(.import, made.id, true)
        let on = try await api.importRule(made.id)
        XCTAssertTrue(on.enabled)

        try await api.runTask(.import, made.id)
        var rule = try await api.importRule(made.id)
        for _ in 0..<30 where rule.isBusy || rule.lastRun == nil {
            try await Task.sleep(nanoseconds: 1_000_000_000)
            rule = try await api.importRule(made.id)
        }
        let last = try XCTUnwrap(rule.lastRun, "the run is recorded")
        XCTAssertNotEqual(last.state, "running")

        let runs = try await api.taskRuns(of: .import, made.id)
        let run = try XCTUnwrap(runs.first)
        let history = try await api.history(page: 1, pageSize: 50)
        XCTAssertTrue(history.items.contains { $0.id == run.id }, "the history has the run")
        let detail = try await api.taskRun(run.id)
        XCTAssertEqual(detail.taskName, made.name)
        XCTAssertNotNil(detail.started)

        let preview = try await api.previewImport(made.id)
        XCTAssertTrue(preview.ok || preview.error != nil, "the dry run answers (the folder may not exist)")
        _ = try? await api.resetTask(.import, made.id)
        let documents = try await api.importedDocuments(of: .import, made.id)
        XCTAssertEqual(documents.total, 0)
        _ = try await api.importGroups()
        _ = try await api.exportTasks()
    }

    private static func time(_ hour: Int, _ minute: Int) -> String {
        let date = Calendar.current.date(from: DateComponents(hour: hour, minute: minute)) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }
}
