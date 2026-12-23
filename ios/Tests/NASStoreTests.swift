import MatKit
import XCTest
@testable import MatPaper

/// A library on a NAS as the lists of the app use it: one connection for everything, what is kept on the iPhone, the texts and the search.
@MainActor
final class NASStoreTests: XCTestCase {
    private var disk: FakeShare!
    private var store: NASStore!
    private var connection: Connection!

    override func setUp() async throws {
        disk = FakeShare()
        connection = Connection(id: "test-\(UUID().uuidString)", kind: .nas, name: "Ablage", server: "", accountName: nil, host: "nas.local", share: "Daten",
                                folder: "Ablage", user: "")
        store = open()
    }

    override func tearDown() async throws {
        store.forget()
        store = nil
    }

    /// The library as a start of the app opens it.
    private func open(_ patience: Patience = Patience()) -> NASStore {
        let disk = disk!
        return NASStore(connection: connection) { NASShare(account: $0, files: disk, patience: patience) }
    }

    /// A document of the library with its sidecar, as the computer writes it.
    private func put(_ name: String, title: String, hash: String? = nil, at date: Date = Date()) {
        disk.put("%PDF \(name)", "Ablage/2026/\(name).pdf", at: date)
        disk.put(#"{"version": 1, "title": "\#(title)", "reviewed": true, "contentHash": "\#(hash ?? name)"}"#, "Ablage/2026/\(name).pdf.matpaper.json", at: date)
    }

    private func putText(_ text: String, _ hash: String) { disk.put(#"{"version": 1, "text": "\#(text)"}"#, "Ablage/" + LibraryLayout.text(hash)) }

    private func refresh(_ store: NASStore) async {
        await store.refresh()
        await store.readingTexts?.value
    }

    /// What the person reads when something does not work.
    private func refusal(_ work: () async throws -> Void) async -> String? {
        do {
            try await work()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// The sidecars read since the last look.
    private func sidecarsRead() -> Int {
        defer { disk.forgetReads() }
        return disk.reads.filter { $0.hasSuffix(LibraryLayout.sidecarSuffix) }.count
    }

    // MARK: - the password and the state

    /// A slip in a new password replaced the one that worked, and nothing said so.
    func testANewPasswordIsKeptOnlyOnceTheNASHasTakenIt() async throws {
        Connections.memory = [connection]
        defer { Connections.memory = [] }
        Connections.setPassword("Alt", for: connection.id)
        let store = store!
        let model = AppModel(uploads: UploadService(configuration: StubServer.configuration)) { _ in store }
        put("aa", title: "Brief")
        await model.refresh(connection.id)
        XCTAssertEqual(model.state(of: connection.id), .connected)

        disk.refuse(.connect, .signIn)
        let text = await refusal { try await model.changePassword("Falsch", for: self.connection.id) }
        XCTAssertEqual(text, NASError(kind: .signIn, detail: "").localizedDescription)
        XCTAssertEqual(Connections.nas(connection)?.password, "Alt")
        XCTAssertEqual(store.state, .connected, "the library is open as before")

        disk.work()
        try await model.changePassword("Neu", for: connection.id)
        XCTAssertEqual(Connections.nas(connection)?.password, "Neu")
        XCTAssertEqual(store.state, .connected)
    }

    func testALibrarySaysWhetherItWorks() async {
        put("aa", title: "Brief")
        XCTAssertEqual(store.state, .unknown)
        disk.refuse(.connect)
        await store.refresh()
        XCTAssertEqual(store.state, .offline)
        disk.work()
        disk.refuse(.connect, .signIn)
        await store.refresh()
        XCTAssertEqual(store.state, .failed(NASError(kind: .signIn, detail: "").localizedDescription))
        disk.work()
        await store.refresh()
        XCTAssertEqual(store.state, .connected)
    }

    func testWhatWasBrokenOffHasNothingToSay() {
        XCTAssertNil(NASError.text(CancellationError()))
        XCTAssertNil(NASError.text(URLError(.cancelled)))
        XCTAssertEqual(NASError.text(NASError.documentGone), NASError.documentGone.localizedDescription)
        let refused = NASError(kind: .readOnly, detail: "")
        XCTAssertNotEqual(NASError.text(refused, onLooking: true), NASError.text(refused))
    }

    // MARK: - one connection

    /// A NAS says "not found" for a document without a thumbnail; that costs no new sign-in.
    func testTenMissingThumbnailsAreOneSignIn() async throws {
        for number in 1...10 { put("aa\(number)", title: "Brief \(number)") }
        await refresh(store)
        XCTAssertEqual(store.documents.count, 10)
        await withTaskGroup(of: Void.self) { group in
            for document in store.documents { group.addTask { _ = await self.store.thumbnail(of: document) } }
        }
        XCTAssertEqual(disk.reads.filter { $0.hasSuffix(".png") }.count, 10, "each was asked for")
        XCTAssertEqual(disk.connects, 1)
        XCTAssertTrue(disk.isConnected)
    }

    func testTheNextOneDoesNotTryAgainRightAway() async throws {
        disk.refuse(.connect)
        await store.refresh()
        guard case .offline = store.status else { return XCTFail("\(store.status)") }
        XCTAssertEqual(disk.connects, 1)
        for _ in 1...5 {
            do {
                try await store.run { _ in XCTFail("there is no connection") }
                XCTFail("came through")
            } catch {
                XCTAssertEqual((error as? NASError)?.kind, .unreachable)
            }
        }
        XCTAssertEqual(disk.connects, 1, "it fails at once")

        disk.work()
        disk.put("%PDF", "Ablage/Brief.pdf")
        let round = store.pictureRound
        await store.refresh()
        XCTAssertEqual(disk.connects, 2, "a refresh does try")
        XCTAssertEqual(store.documents.count, 1)
        XCTAssertGreaterThan(store.pictureRound, round, "the lists ask for their pictures again")
    }

    /// Ten rows of a list, each of them with its picture, while the NAS is far away.
    func testNoPicturesAreAskedForWithoutTheNAS() async throws {
        put("aa", title: "Brief")
        await refresh(store)
        disk.refuse(.list)
        await store.refresh()
        guard case .offline = store.status else { return XCTFail("\(store.status)") }
        let connects = disk.connects
        disk.forgetReads()
        let picture = await store.thumbnail(of: store.documents[0])
        XCTAssertNil(picture)
        XCTAssertEqual(disk.reads, [])
        XCTAssertEqual(disk.connects, connects)
    }

    func testANASThatNeverAnswersIsOffline() async throws {
        store = open(Patience(opening: 0.2))
        disk.stop(.connect, reached: XCTestExpectation(description: "asked"))
        await store.refresh()
        guard case .offline = store.status else { return XCTFail("\(store.status)") }
    }

    /// The app is left while it still tries to reach the NAS: nothing waits for that.
    func testLeavingTheAppEndsTheConnecting() async throws {
        let isAsked = expectation(description: "asked")
        disk.stop(.connect, reached: isAsked)
        let store = store!
        let walk = Task { await store.refresh() }
        let other = Task { await store.refresh() }
        await fulfillment(of: [isAsked], timeout: 5)
        await store.closeConnection()
        await walk.value
        await other.value
        XCTAssertEqual(store.status, .idle, "that is no error")
        XCTAssertFalse(disk.isConnected)
        XCTAssertEqual(disk.connects, 1, "nobody tries again in the background")
    }

    /// Back in the app before the NAS answered the question of the walk that was left: that one brings nothing any more.
    func testBackInTheAppTheWalkStartsAnew() async throws {
        put("aa", title: "Brief")
        let isAsked = expectation(description: "asked")
        disk.stop(.list, reached: isAsked)
        let store = store!
        let walk = Task { await store.refresh() }
        await fulfillment(of: [isAsked], timeout: 5)
        let leaving = Task { await store.closeConnection() }
        try await until("the app is left") { store.readingTexts?.isCancelled == true }
        let back = Task { await store.refresh() }
        try await Task.sleep(for: .milliseconds(20))
        disk.goOn()
        await leaving.value
        await walk.value
        await back.value
        XCTAssertEqual(store.documents.count, 1)
        XCTAssertEqual(store.status, .idle)
        XCTAssertEqual(disk.connects, 2, "the one that was left, and one more")
    }

    /// A document tapped waits for one picture at most, not for all of them; a row that was scrolled away costs nothing.
    func testWhatIsAskedForGoesBeforeThePictures() async throws {
        disk.put("%PDF", "Ablage/Brief.pdf")
        let store = store!
        await refresh(store)
        disk.forgetReads()

        let isBusy = expectation(description: "the first picture is on its way")
        disk.stop(.read, reached: isBusy)
        func read(_ name: String, _ turn: NASLine.Turn) -> Task<Void, Error> {
            Task { _ = try await store.run(turn) { try await $0.read(name) } }
        }
        for name in ["1.png", "2.png", "3.png", "text", "Brief.pdf"] { disk.put(name, "Ablage/" + name) }
        let first = read("1.png", .picture)
        await fulfillment(of: [isBusy], timeout: 5)
        let text = read("text", .text)
        try await Task.sleep(for: .milliseconds(20))
        let second = read("2.png", .picture)
        let third = read("3.png", .picture)
        try await Task.sleep(for: .milliseconds(20))
        let tapped = read("Brief.pdf", .asked)
        try await Task.sleep(for: .milliseconds(20))
        second.cancel()
        try await Task.sleep(for: .milliseconds(20))
        disk.goOn()

        try await first.value
        try await tapped.value
        try await third.value
        try await text.value
        XCTAssertEqual(disk.reads, ["1.png", "Brief.pdf", "3.png", "text"].map { "Ablage/" + $0 })
        do {
            try await second.value
            XCTFail("it was cancelled")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
    }

    // MARK: - what is kept on the iPhone

    /// The connection breaks off while the small files of the library are read: that refresh brought nothing, so everything stays as it was.
    func testARefreshThatBreaksOffTakesNothingAway() async throws {
        put("aa", title: "Strom")
        disk.put(#"{"version": 1, "ranges": [{"prefix": "RE", "name": "Rechnungen", "digits": 5}]}"#, "Ablage/" + LibraryLayout.numberRanges)
        disk.put(#"{"id": "s1", "name": "Steuer", "filter": {}}"#, "Ablage/\(LibraryLayout.searches)/s1.json")
        let store = store!
        func expectEverything(_ when: String) {
            XCTAssertEqual(store.numberRanges.map(\.prefix), ["RE"], when)
            XCTAssertEqual(store.searches.map(\.name), ["Steuer"], when)
            XCTAssertEqual(store.documents.map(\.title), ["Strom"], when)
        }
        await refresh(store)
        expectEverything("at first")

        for name in ["s1.json", LibraryLayout.numberRanges] {
            let isAsked = expectation(description: name)
            disk.stop(.read, reached: isAsked) { $0.hasSuffix(name) }
            let walk = Task { await store.refresh() }
            await fulfillment(of: [isAsked], timeout: 5)
            disk.abort()
            await walk.value
            guard case .offline = store.status else { return XCTFail("\(name): \(store.status)") }
            expectEverything("broken off at \(name)")
        }
    }

    /// The NAS says when a sidecar was written to a fraction of a second, and so does the state on the iPhone: a start of the app reads only what is new.
    func testAStartReadsNoSidecarAgain() async throws {
        let written = Date(timeIntervalSinceReferenceDate: 820_000_000.123_456_7)
        put("aa", title: "Strom", at: written)
        put("bb", title: "Gas", at: written)
        await refresh(store)
        XCTAssertEqual(sidecarsRead(), 2)
        // written off the main thread
        try await Task.sleep(for: .milliseconds(200))

        let again = open()
        XCTAssertEqual(again.documents.map(\.title).sorted(), ["Gas", "Strom"], "it opens with the last state")
        await refresh(again)
        XCTAssertEqual(sidecarsRead(), 0)

        put("aa", title: "Strom und Wasser", at: written.addingTimeInterval(2))
        await refresh(again)
        XCTAssertEqual(sidecarsRead(), 1)
        XCTAssertEqual(again.documents.map(\.title).sorted(), ["Gas", "Strom und Wasser"])
    }

    /// A computer writes a sidecar at that very moment: what is known of the document stays, and the next refresh reads it.
    func testASidecarThatCannotBeReadTakesNothingAway() async throws {
        let written = Date(timeIntervalSinceReferenceDate: 820_000_000.25)
        put("aa", title: "Strom", at: written)
        await refresh(store)
        put("aa", title: "Strom und Wasser", at: written.addingTimeInterval(60))
        for kind in [NASError.Kind.other, .readOnly, .notFound] {
            disk.refuse(.read, times: 1, kind) { $0.hasSuffix(LibraryLayout.sidecarSuffix) }
            await refresh(store)
            XCTAssertEqual(store.status, .idle, "\(kind)")
            XCTAssertEqual(store.documents.map(\.title), ["Strom"], "\(kind)")
            XCTAssertEqual(store.archive.count, 1, "\(kind)")
        }
        // without the NAS nothing is known about the others either
        disk.refuse(.read, times: 1) { $0.hasSuffix(LibraryLayout.sidecarSuffix) }
        await refresh(store)
        guard case .offline = store.status else { return XCTFail("\(store.status)") }
        XCTAssertEqual(store.documents.map(\.title), ["Strom"])

        await refresh(store)
        XCTAssertEqual(store.documents.map(\.title), ["Strom und Wasser"])
    }

    /// The state of 0.4 and before: whole seconds, and the texts in it – an empty one for each document the computer had not read by then.
    func testTheStateOfAnOlderVersionIsTakenOver() async throws {
        let written = Date(timeIntervalSince1970: 1_798_000_000.75)
        put("aa", title: "Strom", at: written)
        put("bb", title: "Gas", at: written)
        putText("Abschlag", "bb")
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Libraries/\(connection.id)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func file(_ name: String, _ title: String) -> String {
            """
            {"path": "2026/\(name).pdf", "size": 8, "modified": "2026-12-23T04:26:40Z", "sidecarModified": "2026-12-23T04:26:40Z",
             "meta": {"title": "\(title)", "reviewed": true, "contentHash": "\(name)", "tags": [], "isEInvoice": false}}
            """
        }
        let old = """
        {"searches": [], "files": [\(file("aa", "Strom")), \(file("bb", "Gas"))], "texts": {"aa": "Zählerstand", "bb": ""}, "refreshed": "2026-12-23T05:00:00Z"}
        """
        try Data(old.utf8).write(to: folder.appendingPathComponent("snapshot.json"))

        let store = open()
        XCTAssertEqual(store.documents.count, 2)
        await store.readingTexts?.value
        XCTAssertEqual(store.texts.found, ["aa": "Zählerstand"], "an empty one says nothing")

        await refresh(store)
        XCTAssertEqual(sidecarsRead(), 0, "a whole second stands for the time in it")
        XCTAssertEqual(store.texts.found, ["aa": "Zählerstand", "bb": "Abschlag"])

        // both files are written anew, each on its own
        try await Task.sleep(for: .milliseconds(200))
        let kept = String(decoding: try Data(contentsOf: folder.appendingPathComponent("snapshot.json")), as: UTF8.self)
        XCTAssertFalse(kept.contains("Zählerstand"), "the state the app opens with stays small")
        let again = open()
        await again.readingTexts?.value
        XCTAssertEqual(again.texts.found, ["aa": "Zählerstand", "bb": "Abschlag"])
    }

    func testARemovedLibraryStaysRemoved() async throws {
        let shelf = LibraryShelf(connection.id)
        await shelf.keep(["aa": "Zählerstand"])
        await shelf.clear()
        await shelf.keep(["aa": "Zählerstand"])
        await shelf.keep(NASStore.Snapshot())
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Libraries/\(connection.id)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    /// iOS started the app before the iPhone was unlocked for the first time: the password cannot be read yet, but nobody signed out.
    func testALockedIPhoneIsNotSignedOut() async throws {
        put("aa", title: "Strom")
        await refresh(store)
        try await Task.sleep(for: .milliseconds(200))
        Connections.isKeychainLocked = true
        defer { Connections.isKeychainLocked = false }
        let again = open()
        await again.refresh()
        XCTAssertFalse(again.isSignedOut)
        XCTAssertEqual(again.status, .idle)
        XCTAssertEqual(again.documents.map(\.title), ["Strom"], "the last state")
        let text = await refusal { _ = try await again.file(of: again.documents[0]) }
        XCTAssertEqual(text, NASError(kind: .unreachable, detail: "").localizedDescription)
        XCTAssertEqual(disk.connects, 1, "nobody tries without the password")

        Connections.isKeychainLocked = false
        await refresh(again)
        XCTAssertEqual(again.status, .idle)
        XCTAssertEqual(disk.connects, 2)
    }

    // MARK: - the documents themselves

    /// Opened once it opens without the NAS; changed at a computer, it is brought anew and the older one goes.
    func testAnOpenedDocumentStaysOnTheIPhone() async throws {
        put("aa", title: "Strom", hash: "1")
        await refresh(store)
        let first = try await store.file(of: store.documents[0])
        XCTAssertEqual(try String(contentsOf: first, encoding: .utf8), "%PDF aa")
        XCTAssertEqual(first.lastPathComponent, "aa.pdf")

        put("aa", title: "Strom", hash: "2", at: Date().addingTimeInterval(60))
        await refresh(store)
        let second = try await store.file(of: store.documents[0])
        XCTAssertNotEqual(first, second)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        disk.refuse(.read)
        let again = try await store.file(of: store.documents[0])
        XCTAssertEqual(again, second)
    }

    /// The library is removed while one of its documents is on its way here: nothing of it comes back onto this iPhone.
    func testADocumentOnItsWayIsNotKeptOnceTheLibraryIsRemoved() async throws {
        put("aa", title: "Strom")
        await refresh(store)
        let store = store!, document = store.documents[0]
        let isAsked = expectation(description: "asked")
        disk.stop(.read, reached: isAsked) { $0.hasSuffix("/aa.pdf") }
        let opening = Task { try await store.file(of: document) }
        await fulfillment(of: [isAsked], timeout: 5)
        store.forget()
        disk.goOn()
        do {
            _ = try await opening.value
            XCTFail("kept")
        } catch {
            XCTAssertTrue(error.isMatCancelled, "\(error)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: FileCache.root.appendingPathComponent(connection.id).path))
    }

    /// The page still shows a document a computer took over meanwhile: it lies elsewhere now, neither deleted nor blocked, and the page says so.
    func testADocumentMovedMeanwhileIsNeitherDeletedNorBlocked() async throws {
        put("aa", title: "Strom", hash: String(repeating: "a", count: 64))
        await refresh(store)
        let document = store.documents[0]
        let gone = NASError.documentGone.localizedDescription

        // the list still has it
        try await disk.rename("Ablage/2026/aa.pdf", to: "Ablage/Strom.pdf")
        try await disk.rename("Ablage/2026/aa.pdf.matpaper.json", to: "Ablage/Strom.pdf.matpaper.json")
        var text = await refusal { try await store.delete(document, block: true) }
        XCTAssertEqual(text, gone)
        text = await refusal { _ = try await store.file(of: document) }
        XCTAssertEqual(text, gone)
        // refreshed: the list has it at its new place
        await refresh(store)
        text = await refusal { try await store.delete(document, block: true) }
        XCTAssertEqual(text, gone)

        XCTAssertNil(disk.text("Ablage/" + LibraryLayout.blocklist))
        XCTAssertEqual(disk.text("Ablage/Strom.pdf"), "%PDF aa")
        XCTAssertEqual(store.documents.count, 1)
        XCTAssertEqual(disk.connects, 1, "that says nothing against the connection")
    }

    func testDeletingTheLastDocumentOfAFolderTakesTheFolder() async throws {
        put("aa", title: "Strom")
        put("bb", title: "Gas")
        await refresh(store)
        for title in ["Strom", "Gas"] {
            let document = try XCTUnwrap(store.documents.first { $0.title == title })
            XCTAssertTrue(disk.folders.contains("Ablage/2026"), title)
            try await store.delete(document, block: false)
        }
        XCTAssertFalse(disk.folders.contains("Ablage/2026"))
        XCTAssertTrue(disk.folders.contains("Ablage"))
        XCTAssertEqual(store.documents, [])
        XCTAssertEqual(disk.files.keys.filter { $0.hasPrefix("Ablage/.thixpaper/trash/") && $0.hasSuffix(".pdf") }.count, 2)
    }

    func testNothingIsDeletedInALibraryOfANewerFormat() async throws {
        put("aa", title: "Strom")
        disk.put(#"{"id": "x", "formatVersion": \#(LibraryLayout.formatVersion + 1)}"#, "Ablage/" + LibraryLayout.manifest)
        await refresh(store)
        XCTAssertTrue(store.isNewerFormat)
        let text = await refusal { try await store.delete(store.documents[0], block: true) }
        XCTAssertEqual(text, NASError.newerFormat.localizedDescription)
        XCTAssertEqual(store.documents.map(\.title), ["Strom"], "shown it is")
        XCTAssertNotNil(disk.text("Ablage/2026/aa.pdf"))
    }

    // MARK: - the texts

    /// A scan is there before the computer has read it: its text comes with a later refresh.
    func testATextIsAskedForUntilItIsThere() async throws {
        put("aa", title: "Strom")
        await refresh(store)
        XCTAssertNil(store.text(of: store.documents[0]), "nobody has read it yet")
        XCTAssertEqual(store.texts.wanted(for: store.snapshot.files), [], "just asked")
        XCTAssertEqual(store.texts.wanted(for: store.snapshot.files, now: Date().addingTimeInterval(RecognisedTexts.pause + 1)), ["aa"])

        // the same document in a start of the app after the computer was there
        putText("Zählerstand 4711", "aa")
        try await Task.sleep(for: .milliseconds(200))
        let again = open()
        await refresh(again)
        XCTAssertEqual(again.text(of: again.documents[0]), "Zählerstand 4711")
        var filter = DocumentFilter()
        filter.text = "zählerstand"
        let found = await again.query(filter)
        XCTAssertEqual(found.map(\.title), ["Strom"])
    }

    /// The connection breaks off in the middle: what was found stays, about the others nothing is known.
    func testABrokenConnectionSaysNothingAboutAText() async throws {
        let now = Date()
        for (place, name) in ["aa", "bb", "cc"].enumerated() {
            put(name, title: name, at: now.addingTimeInterval(-Double(place)))
            putText("Text \(name)", name)
        }
        disk.refuse(.read) { $0.hasSuffix("/bb.text.json") }
        await refresh(store)
        XCTAssertEqual(store.texts.found, ["aa": "Text aa"], "the newest first")
        disk.work()
        await refresh(store)
        XCTAssertEqual(store.texts.found.count, 3, "nothing was noted as missing")
    }

    func testWhatIsAskedForAndWhatIsLetGo() {
        func file(_ hash: String?, _ age: TimeInterval) -> LibraryFile {
            var meta = LibraryMeta()
            meta.contentHash = hash
            return LibraryFile(path: "\(age).pdf", size: 1, modified: Date(timeIntervalSinceReferenceDate: 1000 - age), meta: meta)
        }
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let files = [file("old", 30), file("new", 0), file("twice", 10), file("twice", 20), file("known", 5), file(nil, 1)]
        var texts = RecognisedTexts(["known": "", "gone": "Text"])
        XCTAssertEqual(texts.wanted(for: files, now: start), ["new", "twice", "old"], "the newest first, a content once, never one that is there")

        texts.note(nil, for: "new", now: start)
        texts.note("Text", for: "twice", now: start)
        XCTAssertEqual(texts.wanted(for: files, now: start.addingTimeInterval(60)), ["old"])
        texts.note(nil, for: "old", now: start.addingTimeInterval(60))
        XCTAssertEqual(texts.wanted(for: files, now: start.addingTimeInterval(150)), ["new"])
        XCTAssertEqual(texts.wanted(for: files, now: start.addingTimeInterval(500)), ["new", "old"], "the longest ago first")

        texts.note("Endlich", for: "new", now: start.addingTimeInterval(500))
        XCTAssertEqual(texts.found, ["known": "", "gone": "Text", "twice": "Text", "new": "Endlich"])
        texts.keep(for: files)
        XCTAssertEqual(texts.found, ["known": "", "twice": "Text", "new": "Endlich"])

        let many = (0..<1000).map { file("\($0)", Double($0)) }
        XCTAssertEqual(texts.wanted(for: many).count, RecognisedTexts.perRefresh)
    }

    // MARK: - the search

    private func document(_ id: Int64, _ title: String, _ change: (inout PaperDocument) -> Void = { _ in }) -> PaperDocument {
        var document = PaperDocument(id: id, title: title, review: "reviewed", contentHash: "\(id)")
        change(&document)
        return document
    }

    func testTheSearchFindsWhatItSays() {
        let water = document(1, "Wasser") { $0.correspondent = Named(id: 9, name: "Stadtwerke Köln"); $0.fileName = "scan-17.pdf"; $0.added = "2026-01-01T00:00:00Z" }
        // a name of a Mac: its umlaut in two pieces
        let doctor = document(2, "U\u{308}berweisung Zahnarzt") { $0.tags = [Named(id: 3, name: "Gesundheit")]; $0.added = "2026-02-01T00:00:00Z" }
        let letter = document(3, "Brief") { $0.archiveSerialNumber = 117; $0.archiveNumberPrefix = "RE"; $0.review = "pending"; $0.added = "2026-03-01T00:00:00Z" }
        let index = LibraryIndex([water, doctor, letter], texts: ["1": "Zählerstand 4711", "2": "GOZ 0010"])
        func find(_ text: String, pending: Bool? = nil) -> [Int64] {
            var filter = DocumentFilter()
            filter.text = text
            return index.find(filter, pending: pending).map(\.id)
        }
        XCTAssertEqual(find(""), [3, 2, 1], "the newest first")
        XCTAssertEqual(find("", pending: true), [3])
        XCTAssertEqual(find("", pending: false), [2, 1])
        XCTAssertEqual(find("KÖLN wass"), [1], "every word, in any of the fields")
        XCTAssertEqual(find("köln zahnarzt"), [])
        XCTAssertEqual(find("überweisung"), [2])
        XCTAssertEqual(find("U\u{308}ber"), [2])
        XCTAssertEqual(find("gesund"), [2])
        XCTAssertEqual(find("goz"), [2], "in the text")
        XCTAssertEqual(find("scan-17"), [1], "in the name of the file")
        XCTAssertEqual(find("RE 00117"), [3], "an archive number as it stands on the label")
        XCTAssertEqual(find("RE 00118"), [])

        var filter = DocumentFilter()
        filter.text = "0010"
        filter.tags = [Named(id: 3, name: "Gesundheit")]
        XCTAssertEqual(index.find(filter).map(\.id), [2])
        filter.tags = [Named(id: 4, name: "Steuer")]
        XCTAssertEqual(index.find(filter).map(\.id), [])
    }

    /// A letter typed asks a library of 2,000 documents with their texts: well below the time between two letters.
    func testALargeLibraryIsSearchedQuickly() {
        let page = (0..<60).map { "Zeile \($0): Vertrag über die Lieferung von Strom und Gas, Abschlag und Zählerstand." }.joined(separator: "\n")
        let documents = (0..<2000).map { number in document(Int64(number), "Brief \(number)") { $0.added = "2026-01-01T00:00:00Z" } }
        let texts = Dictionary(uniqueKeysWithValues: (0..<2000).map { ("\($0)", page + ($0 % 100 == 0 ? " Versicherung" : "")) })
        let index = LibraryIndex(documents, texts: texts)
        var filter = DocumentFilter()
        filter.text = "versicherung"
        let start = ContinuousClock.now
        XCTAssertEqual(index.find(filter).count, 20)
        let time = start.duration(to: .now)
        XCTAssertLessThan(time, .milliseconds(500), "\(time)")
    }
}
