import Foundation
import MatKit

/// What the app, its share extension and its widgets keep together: the app group (the connections, the outbox, the widgets' summary) and the keychain
/// group (the keys of the device sign-in).
enum AppGroup {
    static let identifier = "group.info.schmoldt.matpaper"
    static let keychainService = "info.schmoldt.matpaper"

    static var defaults: UserDefaults { UserDefaults(suiteName: identifier) ?? .standard }

    /// The folder of the group; the app's own Application Support where the group is not granted (a build signed to run locally).
    static var container: URL {
        if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier) {
            return url
        }

        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        return support
    }

    static var keychain: KeychainStore { KeychainStore(service: keychainService, accessGroup: identifier) }
}

/// A MatPaper the app is connected to: its address and the account that allowed this iPhone. The key of the device (`mp_…`) is in the keychain,
/// never in this record.
struct Connection: Codable, Identifiable, Hashable, Sendable {
    let id: String
    /// What the person calls it ("MatPaper zu Hause"); the host by default.
    var name: String
    var server: String
    var accountName: String?

    var serverURL: URL? { URL(string: server) }

    var detail: String { serverURL.map(MatServer.display) ?? server }
}

/// The connections, kept in the app group (the share extension and the widgets read them too).
enum Connections {
    private static let key = "connections"
    private static let currentKey = "connections.current"

    static func all() -> [Connection] {
        #if DEBUG
        if ProcessInfo.processInfo.environment["MATPAPER_RESET"] == "1" {
            return resetList
        }
        #endif

        var list = stored()
        #if DEBUG
        list = withTestConnection(list)
        #endif
        return list
    }

    private static func stored() -> [Connection] {
        guard let data = AppGroup.defaults.data(forKey: key), let list = try? JSONDecoder().decode([Connection].self, from: data) else {
            return []
        }

        return list
    }

    static func save(_ list: [Connection]) {
        #if DEBUG
        if ProcessInfo.processInfo.environment["MATPAPER_RESET"] == "1" {
            resetList = list
            return
        }
        #endif
        if let data = try? JSONEncoder().encode(list) {
            AppGroup.defaults.set(data, forKey: key)
        }
    }

    /// Adds a connection or replaces the one with its id.
    static func put(_ connection: Connection) {
        var list = all()
        if let index = list.firstIndex(where: { $0.id == connection.id }) {
            list[index] = connection
        } else {
            list.append(connection)
        }

        save(list)
    }

    /// Removes a connection and its key.
    static func remove(_ id: String) {
        save(all().filter { $0.id != id })
        AppGroup.keychain.delete(tokenKey(id))
        if currentID == id {
            currentID = nil
        }
    }

    /// The MatPaper the documents and the inbox show.
    static var currentID: String? {
        get { AppGroup.defaults.string(forKey: currentKey) }
        set { AppGroup.defaults.set(newValue, forKey: currentKey) }
    }

    // MARK: - the key of the device

    private static func tokenKey(_ id: String) -> String { "token.\(id)" }

    static func setToken(_ token: String, for id: String) {
        #if DEBUG
        if ProcessInfo.processInfo.environment["MATPAPER_RESET"] == "1" {
            testSecrets[tokenKey(id)] = token
            return
        }
        #endif
        AppGroup.keychain.write(token, account: tokenKey(id))
    }

    static func token(for id: String) -> String? {
        #if DEBUG
        if let test = testSecrets[tokenKey(id)] { return test }
        #endif
        return AppGroup.keychain.read(tokenKey(id))
    }

    /// The MatPaper of a connection with its key (nil: the key is gone – signed out).
    static func account(_ connection: Connection) -> PaperAccount? {
        guard let server = connection.serverURL, let token = token(for: connection.id) else {
            return nil
        }

        return PaperAccount(connectionID: connection.id, server: server, token: token)
    }

    /// A name for a new MatPaper: its host (`paper.example.com`).
    static func suggestedName(for server: URL) -> String {
        server.host() ?? MatServer.display(server)
    }

    // MARK: - tests

    #if DEBUG
    static let testID = "test-matpaper"

    /// Secrets the tests hand over in the environment (never written into the keychain unless `MATPAPER_KEEP=1`).
    private nonisolated(unsafe) static var testSecrets: [String: String] = [:]
    /// What a first start of the tests adds (`MATPAPER_RESET=1`): kept only in memory.
    private nonisolated(unsafe) static var resetList: [Connection] = []

    /// Tests and screenshots start connected: `MATPAPER_SERVER` + `MATPAPER_TOKEN` (the key of a device sign-in of a TEST MatPaper with
    /// admin@example.com) = the connection `test-matpaper`. With `MATPAPER_KEEP=1` (`build.sh run`) it is saved, so the app stays connected when
    /// started from the home screen (and the share extension and the widgets see it).
    private static func withTestConnection(_ stored: [Connection]) -> [Connection] {
        let environment = ProcessInfo.processInfo.environment
        guard let text = environment["MATPAPER_SERVER"], !text.isEmpty, let server = MatServer.normalize(text),
              let token = environment["MATPAPER_TOKEN"], !token.isEmpty else {
            return stored
        }

        var list = stored
        let connection = Connection(id: testID, name: environment["MATPAPER_NAME"] ?? "MatPaper", server: server.absoluteString,
                                    accountName: environment["MATPAPER_ACCOUNT"] ?? "admin@example.com")
        list.removeAll { $0.id == testID }
        list.insert(connection, at: 0)
        testSecrets[tokenKey(testID)] = token
        if environment["MATPAPER_KEEP"] == "1" {
            AppGroup.keychain.write(token, account: tokenKey(testID))
            if let data = try? JSONEncoder().encode(list) {
                AppGroup.defaults.set(data, forKey: key)
            }
        }
        if currentID == nil || !list.contains(where: { $0.id == currentID }) {
            currentID = testID
        }

        return list
    }
    #endif
}

/// The connection of this device to a MatPaper: its address and the key of the device sign-in.
struct PaperAccount: Equatable, Sendable {
    let connectionID: String
    let server: URL
    let token: String

    /// The name MatPaper knows the app by ("MatPaper (iOS)" on its confirm page and under Account → Connected apps).
    static let client = "matpaper-ios"

    var api: PaperAPI { PaperAPI(client: MatClient(baseURL: Self.apiBase(server), token: token, session: PaperAPI.session)) }

    /// `https://paper.example.com` → `https://paper.example.com/api/v1`
    static func apiBase(_ server: URL) -> URL {
        server.appendingPathComponent("api").appendingPathComponent("v1")
    }
}
