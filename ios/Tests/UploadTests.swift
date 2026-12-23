import MatKit
import XCTest
@testable import MatPaper

/// Attempts to send an item of the queue: one at a time, and only the last one says what becomes of it.
final class UploadAttemptTests: XCTestCase {
    private var folder: OutboxFolder!

    override func setUpWithError() throws {
        folder = OutboxFolder(url: FileManager.default.temporaryDirectory.appendingPathComponent("queue-\(UUID().uuidString)", isDirectory: true))
        try FileManager.default.createDirectory(at: folder.url, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder.url) }

    private func item(_ id: String) -> OutboxItem {
        OutboxItem(id: id, connectionID: "home", fileName: "Brief.pdf", contentType: "application/pdf", title: nil, created: Date())
    }

    private func files() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.url.path).filter { $0 != "outbox.json" }.sorted()
    }

    private let arrived: (inout OutboxItem) -> Void = { Outbox.Outcome(state: .done, result: "created", documentID: 7).write(into: &$0) }

    func testATaskOfTheSessionSaysWhichAttemptItIs() throws {
        var item = item("a1b2")
        XCTAssertEqual(UploadAttempt(after: item).description, "a1b2#1")
        item.attempts = 3
        XCTAssertEqual(UploadAttempt("a1b2#3"), UploadAttempt(of: item))
        XCTAssertTrue(try XCTUnwrap(UploadAttempt("a1b2#3")).isLast(of: item))
        XCTAssertFalse(try XCTUnwrap(UploadAttempt("a1b2#2")).isLast(of: item))
        XCTAssertFalse(try XCTUnwrap(UploadAttempt("c3#3")).isLast(of: item))
        // begun by a version of the app that did not count them
        let old = try XCTUnwrap(UploadAttempt("a1b2"))
        XCTAssertEqual(old.id, "a1b2")
        XCTAssertTrue(old.isLast(of: item))
        XCTAssertNil(UploadAttempt(nil))
        XCTAssertNil(UploadAttempt(""))
    }

    func testAnItemIsSentByOneAtATime() {
        let claims = UploadClaims()
        let first = UploadAttempt(after: item("a"))
        XCTAssertTrue(claims.take(first))
        XCTAssertFalse(claims.take(first), "another look at the queue, a moment later")
        XCTAssertTrue(claims.holds("a"))
        XCTAssertTrue(claims.take(UploadAttempt(after: item("b"))), "the others go on")

        claims.free(first)
        XCTAssertFalse(claims.holds("a"))
        var again = item("a")
        again.attempts = 1
        let second = UploadAttempt(after: again)
        XCTAssertTrue(claims.take(second))
        // the end of the first one comes late
        claims.free(first)
        XCTAssertTrue(claims.holds("a"))
    }

    func testAnAttemptIsBookedOnce() throws {
        try folder.update { $0 = [self.item("a")] }
        let attempt = UploadAttempt(after: item("a"))
        let begun = try XCTUnwrap(try folder.begin(attempt, through: "office", byShare: false))
        XCTAssertEqual(begun.state, .uploading)
        XCTAssertEqual(begun.attempts, 1)
        XCTAssertEqual(begun.connectionID, "office")
        XCTAssertNil(try folder.begin(attempt, through: nil, byShare: false), "somebody was quicker")

        try folder.update { $0[0].state = .failed }
        XCTAssertNil(try folder.begin(UploadAttempt(after: begun), through: nil, byShare: false), "refused: the person decides")
        try folder.update { $0 = [] }
        XCTAssertNil(try folder.begin(UploadAttempt(after: begun), through: nil, byShare: false), "deleted meanwhile")
    }

    func testOnlyTheLastAttemptCounts() throws {
        try folder.update { $0 = [self.item("a")] }
        let first = UploadAttempt(after: item("a"))
        let begun = try XCTUnwrap(try folder.begin(first, through: nil, byShare: false))
        // taken back, and on its way again
        try folder.update { $0[0].state = .waiting }
        let second = UploadAttempt(after: begun)
        XCTAssertNotNil(try folder.begin(second, through: nil, byShare: false))

        XCTAssertNil(try folder.finish(first) { $0.state = .failed })
        XCTAssertEqual(try folder.items().map(\.state), [.uploading])
        XCTAssertEqual(try folder.finish(second, arrived)?.documentID, 7)
        // whatever comes now: its file is gone, it arrived
        XCTAssertNil(try folder.finish(second) { $0.state = .failed })
        XCTAssertNil(try folder.finish(XCTUnwrap(UploadAttempt("a"))) { $0.state = .waiting })
        XCTAssertEqual(try folder.items().map(\.state), [.done])

        var item = try XCTUnwrap(try folder.items().first)
        Outbox.Outcome(state: .failed, message: "The connection was lost.").write(into: &item)
        XCTAssertEqual(item.state, .done)
        XCTAssertNil(item.message)
    }

    /// The session still reads the body of an attempt that was cancelled while the next one is written.
    func testEachAttemptHasItsOwnBody() throws {
        try folder.update { $0 = [self.item("a"), self.item("b")] }
        let bodies = ["a", "a#1", "a#2", "b#1"].map { folder.body(of: UploadAttempt($0)!) }
        XCTAssertEqual(Set(bodies).count, 4)
        for name in bodies.map(\.lastPathComponent) + ["a.pdf", "b.pdf", "gone.2.body"] { try Data(name.utf8).write(to: folder.url.appendingPathComponent(name)) }

        XCTAssertEqual(try folder.recover(connectionID: "home", target: nil, message: ""), 0)
        XCTAssertEqual(try files(), ["a.1.body", "a.2.body", "a.body", "a.pdf", "b.1.body", "b.pdf"], "what belongs to an item stays")
        try folder.update { $0[0].state = .done }
        XCTAssertEqual(try files(), ["b.1.body", "b.pdf"], "with the item go all of its bodies, also the one of an older version")
        try folder.update { $0.removeAll() }
        XCTAssertEqual(try files(), [])
    }
}

/// How long the queue waits after an answer that decided nothing.
final class UploadPauseTests: XCTestCase {
    private var item = OutboxItem(id: "a", connectionID: "home", fileName: "Brief.pdf", contentType: "application/pdf", title: nil, created: Date())
    private let start = Date(timeIntervalSince1970: 1_798_000_000)

    private func answer(_ status: Int, _ body: String = "", _ headers: [String: String] = [:]) throws -> Outbox.Outcome {
        let url = try XCTUnwrap(URL(string: "https://paper.test/api/v1/documents"))
        return Outbox.answer(HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers), data: Data(body.utf8))
    }

    func testThePauseGrows() {
        XCTAssertEqual((1...8).map { Outbox.pause(after: $0) / 60 }, [1, 2, 4, 8, 16, 30, 30, 30])
    }

    /// A document MatPaper fails at each time would go up again and again, maybe through a mobile network.
    func testAfterTenErrorsOfTheServerThePersonIsTold() throws {
        var now = start
        for attempt in 1..<Outbox.maxProblems {
            try answer(500).write(into: &item, now: now)
            XCTAssertEqual(item.state, .waiting, "\(attempt)")
            let pause = try XCTUnwrap(item.pause(at: now), "\(attempt)")
            XCTAssertEqual(pause, Outbox.pause(after: attempt), accuracy: 0.01)
            now += pause
            XCTAssertNil(item.pause(at: now), "its time has come")
        }
        XCTAssertGreaterThan(now.timeIntervalSince(start), 2 * 60 * 60, "a restart of the server takes nobody's scan out of the queue")
        try answer(500).write(into: &item, now: now)
        XCTAssertEqual(item.state, .failed)
        XCTAssertFalse((item.message ?? "").isEmpty)

        // "Try again"
        item.startOver()
        XCTAssertEqual(item.state, .waiting)
        XCTAssertNil(item.message)
        XCTAssertNil(item.pause(at: now))
        try answer(500).write(into: &item, now: now)
        XCTAssertEqual(item.state, .waiting, "ten more")
        XCTAssertEqual(try XCTUnwrap(item.pause(at: now)), 60, accuracy: 0.01)
    }

    /// The server is busy, or the sign-in page of a Wi-Fi answered: that says nothing about the document.
    func testPatienceNeverEndsInARefusal() throws {
        for (status, body) in [(429, ""), (408, ""), (200, "<html>Willkommen im WLAN</html>")] {
            var item = item
            for _ in 1...50 { try answer(status, body).write(into: &item, now: start) }
            XCTAssertEqual(item.state, .waiting, "\(status)")
            XCTAssertEqual(try XCTUnwrap(item.pause(at: start)), 30 * 60, accuracy: 0.01)
        }
    }

    func testTheServerSaysHowLong() throws {
        XCTAssertEqual(Outbox.retryAfter(" 120 "), 120)
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-10-21T07:26:00Z"))
        XCTAssertEqual(Outbox.retryAfter("Wed, 21 Oct 2026 07:28:00 GMT", now: now), 120)
        for nonsense in [nil, "", "soon", "0", "-5", "Wed, 21 Oct 2026 07:25:00 GMT"] { XCTAssertNil(Outbox.retryAfter(nonsense, now: now), nonsense ?? "nothing") }
        XCTAssertEqual(Outbox.retryAfter("99999999999", now: now), Outbox.longestPause)

        try answer(503, "", ["Retry-After": "300"]).write(into: &item, now: start)
        XCTAssertEqual(item.pause(at: start), 300)
        XCTAssertEqual(item.pause(at: start.addingTimeInterval(200)), 100)
        XCTAssertNil(item.pause(at: start.addingTimeInterval(-2 * Outbox.longestPause)), "the clock of the iPhone was wrong")
    }

    /// MatPaper is back and refuses the file: the pause of the answers before has no meaning any more.
    func testAnAnswerThatDecidedLeavesNoPause() throws {
        try answer(503).write(into: &item, now: start)
        XCTAssertNotNil(item.pause(at: start))
        try answer(400, #"{"message": "Diese Datei kann MatPaper nicht lesen."}"#).write(into: &item, now: start)
        XCTAssertEqual(item.state, .failed)
        XCTAssertNil(item.pause(at: start), "the person decides")
    }
}

/// The queue on its way to a MatPaper.
final class UploadServiceTests: XCTestCase {
    private var server: StubServer!
    private var connection: Connection!
    private var service: UploadService!

    override func setUpWithError() throws {
        server = StubServer()
        connection = server.connection()
        Connections.put(connection)
        Connections.setToken("mp_test", for: connection.id)
        service = UploadService(configuration: StubServer.configuration)
    }

    override func tearDownWithError() throws {
        service?.session.invalidateAndCancel()
        for item in items() { Outbox.remove(item.id) }
        Connections.remove(connection.id)
    }

    private func items() -> [OutboxItem] { Outbox.items().filter { $0.connectionID == connection.id } }

    private func add(_ name: String) throws -> OutboxItem {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).pdf")
        try Data("%PDF \(name)".utf8).write(to: file)
        return try service.add(file: file, fileName: name, connectionID: connection.id, title: nil, move: true)
    }

    /// The name of the file in a request.
    private static func name(_ request: StubServer.Request) -> String {
        String(decoding: request.body, as: UTF8.self).components(separatedBy: "filename=\"").dropFirst().first?.components(separatedBy: "\"").first ?? "?"
    }

    /// Many looks at the queue at the same moment: each took its picture of what is on its way before the first one had sent anything.
    func testEachFileIsSentOnce() async throws {
        let gate = Gate()
        server.answer = { request in
            await gate.pass()
            return .json(#"{"documents": [{"name": "\#(Self.name(request))", "status": "created", "id": 11}], "failed": []}"#, status: 201)
        }
        for name in ["a.pdf", "b.pdf", "c.pdf"] { _ = try add(name) }
        for _ in 1...5 { service.resume() }
        try await until("all three are on their way") { server.requests.count >= 3 }
        for _ in 1...3 { service.resume() }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(server.requests.map(Self.name).sorted(), ["a.pdf", "b.pdf", "c.pdf"])
        XCTAssertEqual(items().map(\.attempts), [1, 1, 1])

        await gate.open()
        try await until("all three arrived") { items().allSatisfy { $0.state == .done } }
        XCTAssertEqual(server.requests.count, 3)
    }

    /// Sent elsewhere while it is on its way: only the second place gets it, whatever the first one still says.
    func testAnItemSentElsewhereGoesThere() async throws {
        let other = StubServer()
        let office = other.connection()
        Connections.put(office)
        Connections.setToken("mp_test", for: office.id)
        defer { Connections.remove(office.id) }
        let gate = Gate()
        server.answer = { _ in
            await gate.pass()
            return .json(#"{"message": "This MatPaper takes no more files."}"#, status: 400)
        }
        other.answer = { _ in .json(#"{"documents": [{"name": "a.pdf", "status": "created", "id": 12}], "failed": []}"#, status: 201) }

        let item = try add("a.pdf")
        defer { Outbox.remove(item.id) }
        service.resume()
        try await until("on its way") { server.requests.count == 1 }
        service.send(item.id, to: office)
        try await until("arrived there") { Outbox.items().first { $0.id == item.id }?.state == .done }
        await gate.open()
        try await Task.sleep(for: .milliseconds(200))
        let sent = try XCTUnwrap(Outbox.items().first { $0.id == item.id })
        XCTAssertEqual(sent.state, .done)
        XCTAssertEqual(sent.documentID, 12)
        XCTAssertEqual(sent.connectionID, office.id)
        XCTAssertEqual(other.requests.count, 1)
    }

    /// The share extension sends it itself, for a while.
    func testWhatTheShareSheetSendsIsLeftToIt() async throws {
        server.answer = { _ in .json(#"{"documents": [{"name": "a.pdf", "status": "created", "id": 11}], "failed": []}"#, status: 201) }
        let item = try add("a.pdf")
        Outbox.set(item.id) {
            $0.byShare = true
            $0.handedAt = Date()
        }
        service.resume()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(server.requests.count, 0)

        // iOS ended the extension
        Outbox.set(item.id) { $0.handedAt = Date().addingTimeInterval(-UploadService.shareGrace - 1) }
        service.resume()
        try await until("the app sends it") { items().first?.state == .done }
        XCTAssertEqual(server.requests.count, 1)
    }

    private static func arrived(_ request: StubServer.Request) -> StubServer.Answer {
        .json(#"{"documents": [{"name": "\#(name(request))", "status": "created", "id": 11}], "failed": []}"#, status: 201)
    }

    /// MatPaper has a problem: a file does not go up again each time somebody opens the app – unless the person asks for it.
    func testAFileMatPaperCouldNotTakeWaitsAWhile() async throws {
        server.answer = { _ in StubServer.Answer(status: 503, headers: ["Retry-After": "600"]) }
        let item = try add("a.pdf")
        service.resume()
        try await until("not now") { items().first?.delays == 1 }
        XCTAssertEqual(try XCTUnwrap(items().first?.pause(at: Date())), 600, accuracy: 30)
        XCTAssertFalse((items().first?.message ?? "").isEmpty, "the queue says why")
        for _ in 1...3 {
            try await Task.sleep(for: .milliseconds(100))
            service.resume()
        }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(server.requests.count, 1)

        // the page of the queue pulled down
        service.resume(asked: true)
        try await until("once more") { items().first?.delays == 2 }
        XCTAssertEqual(server.requests.count, 2)
        try await Task.sleep(for: .milliseconds(100))

        server.answer = { Self.arrived($0) }
        service.retryItem(item.id)
        try await until("arrived") { items().first?.state == .done }
    }

    /// MatPaper no longer knows this iPhone: the file waits, nobody asks in vain, and the next sign-in sends it.
    func testAFileWaitsForTheNextSignIn() async throws {
        server.answer = { _ in .json("", status: 401) }
        _ = try add("a.pdf")
        service.resume()
        try await until("it waits for the sign-in") { items().first?.needsSignIn == true }
        XCTAssertEqual(items().map(\.state), [.waiting])
        XCTAssertEqual(items().first?.message, ErrorText.of(MatProblem.signedOut), "and the queue says why")
        for _ in 1...3 {
            service.resume()
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(server.requests.count, 1)

        server.answer = { Self.arrived($0) }
        Connections.setToken("mp_new", for: connection.id)
        service.connected(connection)
        try await until("arrived") { items().first?.state == .done }
    }

    /// iOS started the app before the iPhone was unlocked for the first time: the key cannot be read yet, but nobody signed out.
    func testAFileWaitsWhileTheKeyCannotBeRead() async throws {
        server.answer = { Self.arrived($0) }
        _ = try add("a.pdf")
        Connections.isKeychainLocked = true
        defer { Connections.isKeychainLocked = false }
        service.resume()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(items().map(\.state), [.waiting])
        XCTAssertEqual(items().map(\.attempts), [0])

        Connections.isKeychainLocked = false
        service.resume()
        try await until("arrived") { items().first?.state == .done }
    }

    /// The connection is removed: the names of the documents that arrived through it have no place on this iPhone any more. What did not arrive stays.
    func testARemovedConnectionLeavesOnlyWhatDidNotArrive() async throws {
        server.answer = { Self.name($0) == "a.pdf" ? Self.arrived($0) : .json(#"{"message": "Diese Datei kann MatPaper nicht lesen."}"#, status: 400) }
        for name in ["a.pdf", "b.pdf"] { _ = try add(name) }
        service.resume()
        try await until("both are answered") { Set(items().map(\.state)) == [.done, .failed] }
        service.disconnected(connection.id)
        try await until("only one is left") { items().map(\.fileName) == ["b.pdf"] }
        let left = try XCTUnwrap(items().first)
        XCTAssertEqual(left.state, .failed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: Outbox.file(of: left).path))
    }
}
