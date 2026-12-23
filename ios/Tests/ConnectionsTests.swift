import MatKit
import UIKit
import XCTest
@testable import MatPaper

/// The list of the connections: on an iPhone that was not unlocked since its start, from another version of the app, and what is left of those that are gone.
@MainActor
final class ConnectionsTests: XCTestCase {
    private let home = Connection(id: "home-\(UUID().uuidString)", name: "Zu Hause", server: "https://home.test", accountName: "admin@example.com")
    private let office = Connection(id: "office-\(UUID().uuidString)", name: "Büro", server: "https://office.test", accountName: "admin@example.com")
    /// What a MatPaper that takes the title of an upload says of itself.
    private let me = PaperMe(id: 1, username: "a", displayName: nil, role: nil, isAdmin: nil, canWrite: true, keyName: nil, features: ["upload-filing"],
                             archiveNumbers: nil)
    private var memory: [Connection]?
    private var currentID: String?

    override func setUp() async throws {
        memory = Connections.memory
        currentID = Connections.currentID
    }

    override func tearDown() async throws {
        Connections.memory = memory
        Connections.isListLocked = false
        Connections.currentID = currentID
    }

    private func start() -> AppModel { AppModel(uploads: UploadService(configuration: StubServer.configuration)) }

    /// The app that runs the tests has no connections: a test would write them into the list of the simulator, and the next tour would find them there.
    func testTheTestsHaveAListOfTheirOwn() {
        XCTAssertEqual(memory, [])
    }

    /// iOS starts apps again after an update of itself, before anybody unlocked the iPhone: neither the list nor a key can be read then.
    func testAStartBeforeTheFirstUnlockForgetsNothing() async throws {
        Connections.memory = [home, office]
        Connections.currentID = office.id
        Connections.isListLocked = true
        let warmedUp = start(), opened = start()
        for model in [warmedUp, opened] {
            XCTAssertFalse(model.isLoaded)
            XCTAssertEqual(model.connections, [])
            model.reload()
        }
        XCTAssertEqual(Connections.currentID, office.id, "what was chosen stays chosen")

        // the person unlocks the iPhone and opens the app
        Connections.isListLocked = false
        opened.ensureLoaded()
        XCTAssertEqual(opened.connections, [home, office])
        XCTAssertEqual(opened.currentID, office.id)
        XCTAssertNotNil(opened.current)

        // or unlocks it while the app waits in the background
        XCTAssertFalse(warmedUp.isLoaded)
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        try await until("the connections are there") { warmedUp.isLoaded }
        XCTAssertEqual(warmedUp.connections, [home, office])
        XCTAssertEqual(warmedUp.currentID, office.id)

        // one that was read stays when it cannot be read for a moment
        Connections.isListLocked = true
        opened.reload()
        XCTAssertEqual(opened.connections, [home, office])
    }

    /// A connection whose name was taken away gets the one it had at first: nobody called his NAS "matpaper".
    func testAConnectionWithoutANameGetsItsOwn() {
        func library(_ folder: String?, _ share: String) -> Connection {
            Connection(id: "nas", kind: .nas, name: "", server: "", host: "nas.local", share: share, folder: folder)
        }
        XCTAssertEqual(Connections.suggestedName(for: home), "home.test")
        XCTAssertEqual(Connections.suggestedName(for: library("Dokumente/Ablage/", "Daten"), library: "Familie"), "Familie")
        XCTAssertEqual(Connections.suggestedName(for: library("Dokumente/Ablage/", "Daten"), library: ""), "Ablage")
        XCTAssertEqual(Connections.suggestedName(for: library("", "Daten")), "Daten")
        XCTAssertEqual(Connections.suggestedName(for: library(nil, "")), "nas.local")

        let nas = library("Dokumente/Ablage", "Daten")
        Connections.memory = [nas]
        let model = start()
        model.rename(nas.id, to: "  ")
        XCTAssertEqual(model.connections.first?.name, "Ablage")
        model.rename(nas.id, to: " Zu Hause ")
        XCTAssertEqual(model.connections.first?.name, "Zu Hause")
    }

    /// Only an administrator of a MatPaper has the page of the tasks: chosen there, another connection showed an empty page.
    func testTheTasksAreLeftWithTheConnectionThatHasThem() async throws {
        Connections.memory = [home, office]
        Connections.currentID = home.id
        let admin = try JSONDecoder().decode(PaperMe.self, from: Data(#"{"id": 1, "username": "a", "isAdmin": true, "canWrite": true, "features": ["tasks"]}"#.utf8))
        var known = PaperStore.Snapshot()
        known.me = admin
        let shelf = PaperShelf(home.id)
        await shelf.keep(known, number: 1)
        let model = start()
        XCTAssertEqual(model.current?.me?.managesTasks, true)
        model.tab = .tasks
        model.select(home.id)
        XCTAssertEqual(model.tab, .tasks, "the same connection")
        model.select(office.id)
        XCTAssertEqual(model.tab, .documents)
        model.tab = .settings
        model.select(home.id)
        XCTAssertEqual(model.tab, .settings, "every other page is there for both")
        await shelf.clear()
    }

    /// The last connection was removed: an empty list is an answer, too.
    func testAnEmptyListIsNothingToWaitFor() {
        Connections.memory = []
        let model = start()
        XCTAssertTrue(model.isLoaded)
        XCTAssertNil(model.currentConnection)
    }

    /// An address an older version kept has the capital letters it was typed with, or the usual port: it is no other server.
    func testASignInAtTheSameServerOnlyReplacesTheKey() throws {
        let typed = Connection(id: home.id, name: home.name, server: "https://Home.test:443", accountName: home.accountName)
        Connections.memory = [typed, office]
        Connections.setToken("mp_old", for: typed.id)
        let model = start()
        let server = try XCTUnwrap(URL(string: "https://home.test"))
        model.connected(server: server, token: "mp_new", accountName: "admin@example.com")
        XCTAssertEqual(model.connections, [typed, office])
        XCTAssertEqual(Connections.account(typed)?.token, "mp_new")

        model.connected(server: server, token: "mp_other", accountName: "anna@example.com")
        XCTAssertEqual(model.connections.count, 3, "another account is another connection")
        XCTAssertEqual(Connections.account(typed)?.token, "mp_new")
    }

    func testARemovedConnectionIsForgotten() {
        Connections.memory = [home, office]
        Connections.currentID = home.id
        Connections.setToken("mp_test", for: home.id)
        ConnectionFeatures.save(me, for: home.id)
        ConnectionFeatures.save(recipients: [Named(id: 1, name: "Firma A")], for: home.id)
        let model = start()
        XCTAssertNotNil(Connections.account(home))
        XCTAssertTrue(ConnectionFeatures.takesTitle(home.id))

        model.remove(home.id)
        XCTAssertEqual(model.connections, [office])
        XCTAssertEqual(model.currentID, office.id)
        XCTAssertNil(Connections.account(home))
        XCTAssertFalse(ConnectionFeatures.takesTitle(home.id))
        XCTAssertEqual(ConnectionFeatures.recipients(home.id), [])
    }

    /// A list this version cannot read – a later one wrote it – is kept aside when a new one takes its place.
    func testAListOfAnotherVersionIsNotLost() throws {
        Connections.memory = nil
        let suite = "connections-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertNil(Connections.stored(in: defaults), "there was never one")
        Connections.save([home], in: defaults)
        XCTAssertEqual(Connections.stored(in: defaults), [home])
        XCTAssertNil(defaults.array(forKey: "connections.unreadable"))

        let foreign = Data(#"[{"id": {"value": 5}}]"#.utf8)
        defaults.set(foreign, forKey: "connections")
        XCTAssertNil(Connections.stored(in: defaults))
        Connections.save([office], in: defaults)
        XCTAssertEqual(Connections.stored(in: defaults), [office])
        XCTAssertEqual(defaults.array(forKey: "connections.unreadable") as? [Data], [foreign])
    }

    // MARK: - what is left of a connection that is gone

    func testWhatBelongsToNoConnectionIsFound() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("strays-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = root.appendingPathComponent("Files", isDirectory: true), pictures = root.appendingPathComponent("Thumbnails", isDirectory: true)
        for folder in [files.appendingPathComponent("home"), files.appendingPathComponent("gone"), pictures] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        for name in ["home_12-ab", "gone_12-ab"] { try Data().write(to: pictures.appendingPathComponent(name)) }
        let strays = Leftovers.strays(in: [files, pictures, root.appendingPathComponent("missing")], known: ["home"])
        XCTAssertEqual(strays.map { $0.pathComponents.suffix(2).joined(separator: "/") }.sorted(), ["Files/gone", "Thumbnails/gone_12-ab"])
    }

    /// Earlier versions of the app wrote the lists of a connection once more while they removed it.
    func testWhatIsLeftOfAConnectionThatIsGoneGoes() async throws {
        let gone = "gone-\(UUID().uuidString)"
        // whatever else lies in this simulator belongs to somebody
        let known = Set((Connections.stored() ?? []).map(\.id) + Outbox.items().map(\.connectionID) + [home.id])
        for id in [gone, home.id] {
            await PaperShelf(id).keep(PaperStore.Snapshot(), number: 1)
            ConnectionFeatures.save(me, for: id)
        }
        defer {
            ConnectionFeatures.forget { $0 == home.id }
            try? FileManager.default.removeItem(at: PaperShelf.root.appendingPathComponent(home.id))
            for item in Outbox.items() where item.connectionID == gone { Outbox.remove(item.id) }
        }
        try Outbox.update { list in
            for state in [OutboxItem.State.done, .waiting, .failed] {
                var item = OutboxItem(id: "\(gone)-\(state.rawValue)", connectionID: gone, fileName: "Brief.pdf", contentType: "application/pdf", title: nil,
                                      created: Date())
                item.state = state
                list.append(item)
            }
        }

        Leftovers.clear(known: known)
        let files = FileManager.default
        try await until("its folder is gone") { !files.fileExists(atPath: PaperShelf.root.appendingPathComponent(gone).path) }
        XCTAssertFalse(ConnectionFeatures.takesTitle(gone))
        XCTAssertEqual(Outbox.items().filter { $0.connectionID == gone }.map(\.state), [.waiting, .failed], "what did not arrive stays")

        XCTAssertTrue(files.fileExists(atPath: PaperShelf.root.appendingPathComponent(home.id).path))
        XCTAssertTrue(ConnectionFeatures.takesTitle(home.id))
    }
}
