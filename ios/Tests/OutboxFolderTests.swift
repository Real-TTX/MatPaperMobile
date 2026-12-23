import XCTest
@testable import MatPaper

/// The queue on the disk, in a folder of the test: whatever happens to its list, no file gets lost.
final class OutboxFolderTests: XCTestCase {
    private var folder: OutboxFolder!
    private var elsewhere: URL!

    override func setUpWithError() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("queue-\(UUID().uuidString)", isDirectory: true)
        folder = OutboxFolder(url: root.appendingPathComponent("Outbox", isDirectory: true))
        elsewhere = root.appendingPathComponent("elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: folder.url, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? protect(folder.listURL, false)
        try FileManager.default.removeItem(at: folder.url.deletingLastPathComponent())
    }

    private func protect(_ url: URL, _ on: Bool) throws {
        try FileManager.default.setAttributes([.immutable: on], ofItemAtPath: url.path)
    }

    private func item(_ id: String, _ fileName: String = "Brief.pdf") -> OutboxItem {
        OutboxItem(id: id, connectionID: "home", fileName: fileName, contentType: "application/pdf", title: nil,
                   created: Date(timeIntervalSince1970: 1_765_000_000))
    }

    private func document(_ name: String, _ text: String = "%PDF-1.4") throws -> URL {
        let url = elsewhere.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    private func spares() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: folder.url, includingPropertiesForKeys: nil).filter { $0.lastPathComponent.hasPrefix("outbox.broken-") }
    }

    func testAnEntryOfAnotherVersionIsStillADocumentThatHasToArrive() throws {
        // no content type, no attempts, a state nobody knows yet, a field too many
        try Data(#"[{"id": "a", "fileName": "Brief.pdf", "state": "paused", "connectionID": "home", "colour": 5}]"#.utf8).write(to: folder.listURL)
        let read = try XCTUnwrap(try folder.items().first)
        XCTAssertEqual(read.id, "a")
        XCTAssertEqual(read.state, .waiting)
        XCTAssertEqual(read.contentType, "application/pdf")
        XCTAssertEqual(read.attempts, 0)
        XCTAssertNil(read.target)
        XCTAssertNil(read.pause(at: Date()), "it may go at once")

        let later = Date(timeIntervalSince1970: 1_798_000_000)
        try folder.update {
            $0[0].needsSignIn = true
            $0[0].delays = 3
            $0[0].problems = 2
            $0[0].notBefore = later
        }
        let again = try XCTUnwrap(try folder.items().first)
        XCTAssertEqual(again.needsSignIn, true, "written and read again")
        XCTAssertEqual([again.delays, again.problems], [3, 2])
        XCTAssertEqual(again.notBefore, later)
        XCTAssertTrue(try spares().isEmpty, "nothing was broken")

        // what an earlier version called refused because the iPhone was signed out waits for the sign-in
        try folder.update { $0[0].state = .failed }
        XCTAssertEqual(try folder.items().first?.state, .waiting)
        try folder.update {
            $0[0].state = .failed
            $0[0].needsSignIn = false
        }
        XCTAssertEqual(try folder.items().first?.state, .failed)
    }

    func testABrokenEntryTakesNoOtherWithItAndItsFileComesBack() throws {
        let good = #"{"id": "%", "fileName": "Brief.pdf", "connectionID": "home"}"#
        let list = "[\(good.replacingOccurrences(of: "%", with: "a")), {\"id\": 5}, \(good.replacingOccurrences(of: "%", with: "c"))]"
        try Data(list.utf8).write(to: folder.listURL)
        for name in ["a.pdf", "b.jpg", "b.body", "c.pdf"] { try Data(name.utf8).write(to: folder.url.appendingPathComponent(name)) }
        XCTAssertEqual(try folder.items().map(\.id), ["a", "c"])

        let found = try folder.recover(connectionID: "home", target: nil, message: "found again")
        XCTAssertEqual(found, 1)
        let items = try folder.items()
        XCTAssertEqual(items.map(\.id), ["a", "c", "b"])
        XCTAssertEqual(items.last?.state, .failed, "the person says where it goes")
        XCTAssertEqual(items.last?.message, "found again")
        XCTAssertEqual(items.last?.contentType, "image/jpeg")
        for item in items { XCTAssertTrue(exists(folder.file(of: item)), item.id) }
        XCTAssertFalse(exists(folder.url.appendingPathComponent("b.body")), "only the copy that was being sent")
        XCTAssertEqual(try spares().map { try String(contentsOf: $0, encoding: .utf8) }, [list], "the list as it was is kept")
        XCTAssertEqual(try folder.recover(connectionID: "home", target: nil, message: ""), 0, "once")
    }

    func testAListNobodyCanReadIsKeptAndItsFilesComeBack() throws {
        try Data("not a list".utf8).write(to: folder.listURL)
        try Data("%PDF".utf8).write(to: folder.url.appendingPathComponent("a.pdf"))
        XCTAssertEqual(try folder.items(), [])
        XCTAssertEqual(try folder.recover(connectionID: "", target: nil, message: "found again"), 1)
        XCTAssertEqual(try folder.items().map(\.id), ["a"])
        XCTAssertEqual(try spares().count, 1)

        // another change of a broken list keeps it as well
        try Data("{".utf8).write(to: folder.listURL)
        try folder.update { $0.append(self.item("b")) }
        XCTAssertEqual(try spares().count, 2)
    }

    /// The iPhone was not unlocked since its start, or something else keeps the list closed: that is no empty queue.
    func testAListThatCannotBeOpenedIsNoEmptyOne() throws {
        try folder.update { $0.append(self.item("a")) }
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: folder.listURL.path)
        XCTAssertThrowsError(try folder.items()) { XCTAssertEqual($0 as? OutboxError, .unreadable) }
        XCTAssertThrowsError(try folder.update { $0.append(self.item("b")) })
        XCTAssertThrowsError(try folder.recover(connectionID: "", target: nil, message: ""))
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: folder.listURL.path)
        XCTAssertEqual(try folder.items().map(\.id), ["a"])
    }

    /// No space left: the queue refuses the file, and it lies where it was.
    func testAFileGoesBackWhenTheListCannotBeWritten() throws {
        try folder.update { $0.append(self.item("a")) }
        try protect(folder.listURL, true)
        let moved = try document("Scan.pdf")
        XCTAssertThrowsError(try folder.add(item("b"), file: moved, move: true))
        XCTAssertTrue(exists(moved), "moved back")
        XCTAssertThrowsError(try folder.add(item("c"), file: moved, move: false))
        XCTAssertTrue(exists(moved))
        try protect(folder.listURL, false)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.url.path), ["outbox.json"], "nothing half done")

        let added = try folder.add(item("b"), file: moved, move: true)
        XCTAssertEqual(added.bytes, 8)
        XCTAssertFalse(exists(moved))
        XCTAssertEqual(try folder.items().map(\.id), ["a", "b"])
    }

    func testAFileThatIsNotThereIsSaid() {
        XCTAssertThrowsError(try folder.add(item("a"), file: elsewhere.appendingPathComponent("gone.pdf"), move: true)) {
            XCTAssertEqual($0 as? OutboxError, .missingFile)
        }
        XCTAssertEqual(try folder.items(), [])
    }

    /// Arrived – but when that cannot be written down, the item is sent once more, and it needs its file for that.
    func testAFileGoesOnlyAfterTheListSaidSo() throws {
        let added = try folder.add(item("a"), file: try document("Scan.pdf"), move: true)
        try protect(folder.listURL, true)
        XCTAssertThrowsError(try folder.update { $0[0].state = .done })
        XCTAssertThrowsError(try folder.update { $0.removeAll() })
        XCTAssertTrue(exists(folder.file(of: added)))
        try protect(folder.listURL, false)
        try folder.update { $0[0].state = .done }
        XCTAssertFalse(exists(folder.file(of: added)))
        XCTAssertEqual(try folder.items().map(\.state), [.done])
    }

    func testTheReasonIsSaidInWordsForPeople() {
        XCTAssertEqual(OutboxError.from(CocoaError(.fileWriteOutOfSpace)), .full)
        XCTAssertEqual(OutboxError.from(NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))), .full)
        XCTAssertEqual(OutboxError.from(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError,
                                                userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))])), .full)
        XCTAssertEqual(OutboxError.from(CocoaError(.fileNoSuchFile)), .missingFile)
        XCTAssertEqual(OutboxError.from(CocoaError(.fileWriteNoPermission)), .unwritable)
    }
}

/// Connections come and go, what waits for them stays: a connection removed and added again has a new id, its place is the same.
final class OutboxTargetTests: XCTestCase {
    private func paper(_ id: String, _ server: String, _ account: String?) -> Connection {
        Connection(id: id, name: "MatPaper", server: server, accountName: account)
    }

    private func library(_ id: String, _ host: String, _ share: String, _ folder: String) -> Connection {
        Connection(id: id, kind: .nas, name: "Ablage", server: "", accountName: nil, host: host, share: share, folder: folder, user: "anna")
    }

    private func item(_ id: String, _ connection: Connection, _ state: OutboxItem.State = .waiting) -> OutboxItem {
        var item = OutboxItem(id: id, connectionID: connection.id, target: OutboxTarget(connection), fileName: "\(id).pdf", contentType: "application/pdf",
                              title: nil, created: Date())
        item.state = state
        item.message = state == .failed ? "no longer connected" : nil
        return item
    }

    func testTheSamePlaceIsRecognised() {
        XCTAssertEqual(OutboxTarget(paper("a", "https://Paper.example.com", "Anna")), OutboxTarget(paper("b", "https://paper.example.com/", "anna")))
        XCTAssertEqual(OutboxTarget(paper("a", "https://paper.example.com:443", "Anna")), OutboxTarget(paper("b", "https://paper.example.com", "Anna")))
        XCTAssertEqual(OutboxTarget(paper("a", "http://192.168.1.20:80", "Anna")), OutboxTarget(paper("b", "http://192.168.1.20", "Anna")))
        XCTAssertNotEqual(OutboxTarget(paper("a", "https://paper.example.com", "Anna")), OutboxTarget(paper("b", "https://paper.example.com", "Ben")))
        XCTAssertNotEqual(OutboxTarget(paper("a", "https://paper.example.com", "Anna")), OutboxTarget(paper("b", "https://paper.example.com:8443", "Anna")))
        XCTAssertNotEqual(OutboxTarget(paper("a", "https://example.com/paper", "Anna")), OutboxTarget(paper("b", "https://example.com/other", "Anna")))
        XCTAssertEqual(OutboxTarget(library("a", "nas.local", "Daten", "/Ablage/")), OutboxTarget(library("b", "NAS.local:445", "daten", "Ablage")))
        XCTAssertNotEqual(OutboxTarget(library("a", "nas.local", "Daten", "Ablage")), OutboxTarget(library("b", "nas.local", "Daten", "Archiv")))
    }

    func testWhatWaitedGoesThroughTheNewConnectionToTheSamePlace() {
        let old = paper("old", "https://paper.example.com", "Anna")
        let new = paper("new", "https://paper.example.com/", "Anna")
        let ben = paper("ben", "https://paper.example.com", "Ben")
        let list = [item("waits", old), item("refused", old, .failed), item("arrived", old, .done), item("other", ben, .failed)]

        let adopted = Outbox.adopted(list, by: new, among: [new])
        XCTAssertEqual(adopted.map(\.connectionID), ["new", "new", "new", "ben"], "never into the inbox of somebody else")
        XCTAssertEqual(adopted.map(\.state), [.waiting, .waiting, .done, .failed])
        XCTAssertNil(adopted[1].message)

        // a second connection to the same place takes nothing from one that is still there
        XCTAssertEqual(Outbox.adopted(list, by: new, among: [old, new, ben]).map(\.connectionID), ["old", "old", "old", "ben"])
    }

    /// The background session waits for the network with an upload, for days if it has to: with the connection gone (or a new key) it must not go on.
    func testWhatTheSessionHoldsForAConnectionComesBack() {
        let home = paper("home", "https://paper.example.com", "Anna"), office = paper("office", "https://office.example.com", "Anna")
        var byShare = item("by-share", home, .uploading)
        byShare.byShare = true
        let list = [item("held", home, .uploading), item("elsewhere", office, .uploading), byShare, item("refused", home, .failed), item("arrived", home, .done)]
        let back = Outbox.takenBack(list, from: "home", running: ["held", "elsewhere", "arrived"])
        XCTAssertEqual(back.map(\.state), [.waiting, .uploading, .uploading, .failed, .done], "not what the share sheet sends itself")
        XCTAssertEqual(back.map(\.id), list.map(\.id))
    }

    func testANewSignInSendsWhatWaitedForIt() {
        let home = paper("home", "https://paper.example.com", "Anna")
        var signedOut = item("signed-out", home, .waiting)
        signedOut.needsSignIn = true
        let refused = item("refused", home, .failed)
        let adopted = Outbox.adopted([signedOut, refused], by: home, among: [home])
        XCTAssertEqual(adopted.map(\.state), [.waiting, .failed], "MatPaper's other refusals stay: the person decides")
        XCTAssertFalse(adopted[0].needsSignIn)
    }

    func testAnItemFindsItsWay() {
        let home = paper("home", "https://paper.example.com", "Anna")
        let again = paper("again", "https://paper.example.com", "Anna")
        let nas = library("nas", "nas.local", "Daten", "Ablage")
        XCTAssertEqual(Outbox.connection(of: item("a", home), in: [nas, home])?.id, "home")
        XCTAssertEqual(Outbox.connection(of: item("a", home), in: [nas, again])?.id, "again")
        XCTAssertNil(Outbox.connection(of: item("a", home), in: [nas]))
        var older = item("a", home)
        older.target = nil
        XCTAssertNil(Outbox.connection(of: older, in: [again]), "an older version did not note the place: the person chooses")
    }
}
