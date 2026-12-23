import Foundation
import MatKit
import os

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

/// A place of documents the app works with: a **MatPaper** (its address and the account that allowed this iPhone; the key of the device `mp_…` is
/// in the keychain) or a **library on a NAS** – a folder of a share over SMB in MatPaper Desktop's format (`.matpaper.json` beside each file,
/// `.thixpaper/`), no server (the password is in the keychain). Never a secret in this record.
struct Connection: Codable, Identifiable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable {
        case matpaper
        case nas
    }

    let id: String
    /// nil = a MatPaper (the connections of 0.1 had no kind)
    var kind: Kind?
    /// What the person calls it ("MatPaper zu Hause", "Familienablage"); the host or the library's name by default.
    var name: String
    var server: String
    var accountName: String?

    // NAS
    /// The NAS with an optional port (`nas.local`, `192.168.1.5:4450`).
    var host: String?
    var share: String?
    /// The folder of the library in the share (`Dokumente/Familienablage`; empty = the top of the share).
    var folder: String?
    var user: String?

    var isNAS: Bool { kind == .nas }
    var serverURL: URL? { isNAS ? nil : URL(string: server) }

    var detail: String {
        if isNAS {
            let path = [share ?? "", folder ?? ""].filter { !$0.isEmpty }.joined(separator: "/")
            return "smb://\(host ?? "")/\(path)"
        }
        return serverURL.map(MatServer.display) ?? server
    }
}

/// The connections, kept in the app group (the share extension and the widgets read them too).
enum Connections {
    private static let key = "connections"
    private static let currentKey = "connections.current"
    /// Lists this version of the app could not read when it had to write a new one, each as it was.
    private static let unreadableKey = "connections.unreadable"

    static func all() -> [Connection] { read() ?? [] }

    /// Nil: nobody can tell. There was never one – or iOS started the app before the iPhone was unlocked for the first time since its start (it warms apps up after
    /// a restart), and neither the list nor the keychain can be read yet. Nothing is changed or cleaned up on that ground.
    static func read() -> [Connection]? {
        #if DEBUG
        if isListLocked { return nil }
        if let memory { return memory }
        return withTestConnection(stored())
        #else
        return stored()
        #endif
    }

    /// `defaults`: where they are kept (the tests have a place of their own).
    static func stored(in defaults: UserDefaults = AppGroup.defaults) -> [Connection]? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([Connection].self, from: $0) }
    }

    static func save(_ list: [Connection], in defaults: UserDefaults = AppGroup.defaults) {
        #if DEBUG
        if memory != nil {
            memory = list
            return
        }
        #endif
        if let old = defaults.data(forKey: key), stored(in: defaults) == nil {
            defaults.set((defaults.array(forKey: unreadableKey) as? [Data] ?? []) + [old], forKey: unreadableKey)
        }
        if let data = try? JSONEncoder().encode(list) {
            defaults.set(data, forKey: key)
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
        if let list = read() { save(list.filter { $0.id != id }) }
        for account in [tokenKey(id), passwordKey(id)] {
            #if DEBUG
            testSecrets[account] = nil
            #endif
            AppGroup.keychain.delete(account)
        }
        if currentID == id {
            currentID = nil
        }
    }

    /// The MatPaper the documents and the inbox show.
    static var currentID: String? {
        get { AppGroup.defaults.string(forKey: currentKey) }
        set { AppGroup.defaults.set(newValue, forKey: currentKey) }
    }

    // MARK: - the key of the device, the password of a NAS

    private static func tokenKey(_ id: String) -> String { "token.\(id)" }
    private static func passwordKey(_ id: String) -> String { "password.\(id)" }

    static func setToken(_ token: String, for id: String) { keep(token, as: tokenKey(id)) }
    static func setPassword(_ password: String, for id: String) { keep(password, as: passwordKey(id)) }

    private static func keep(_ secret: String, as account: String) {
        #if DEBUG
        if memory != nil {
            testSecrets[account] = secret
            return
        }
        #endif
        AppGroup.keychain.write(secret, account: account)
    }

    private static func kept(_ account: String) -> KeychainStore.Kept {
        #if DEBUG
        if isKeychainLocked { return .unreadable }
        if let test = testSecrets[account] { return .value(test) }
        #endif
        return AppGroup.keychain.kept(account)
    }

    /// The key or the password of a connection cannot be read yet (`read`): it has no account then, but it is not signed out either. Whoever needs it waits.
    static func isLocked(_ connection: Connection) -> Bool {
        kept(connection.isNAS ? passwordKey(connection.id) : tokenKey(connection.id)) == .unreadable
    }

    /// The library on a NAS of a connection with its password (empty: none is kept; nil: it cannot be read yet).
    static func nas(_ connection: Connection) -> NASAccount? {
        guard connection.isNAS, let host = connection.host, !host.isEmpty, let share = connection.share, !share.isEmpty else {
            return nil
        }

        let password: String
        switch kept(passwordKey(connection.id)) {
        case .value(let text): password = text
        case .nothing: password = ""
        case .unreadable: return nil
        }
        return NASAccount(connectionID: connection.id, host: host, share: share, folder: connection.folder ?? "", user: connection.user ?? "", password: password)
    }

    /// The MatPaper of a connection with its key (nil: the key is gone – signed out – or it cannot be read yet, `isLocked`).
    static func account(_ connection: Connection) -> PaperAccount? {
        guard let server = connection.serverURL, case .value(let token) = kept(tokenKey(connection.id)) else {
            return nil
        }

        return PaperAccount(connectionID: connection.id, server: server, token: token)
    }

    /// A name for a new MatPaper: its host (`paper.example.com`).
    static func suggestedName(for server: URL) -> String {
        server.host() ?? MatServer.display(server)
    }

    /// The name of a connection whose own was taken away: the host of a server; of a NAS the name in the library, else its folder, else the share.
    static func suggestedName(for connection: Connection, library: String? = nil) -> String {
        if let server = connection.serverURL { return suggestedName(for: server) }
        let folder = (connection.folder ?? "").split(separator: "/").last.map(String.init)
        return [library, folder, connection.share, connection.host].compactMap { $0 }.first { !$0.isEmpty } ?? "MatPaper"
    }

    // MARK: - tests

    #if DEBUG
    static let testID = "test-matpaper"
    static let testNASID = "test-nas"

    /// Secrets the tests hand over in the environment (never written into the keychain unless `MATPAPER_KEEP=1`).
    private static let testSecrets = TestSecrets()
    /// The connections of a test, which nobody writes down. Empty at a first start of the tours (`MATPAPER_RESET=1`) and in the app that runs the unit tests: they
    /// neither use nor change what the simulator has.
    static var memory: [Connection]? {
        get { inMemory.withLock { $0 } }
        set { inMemory.withLock { $0 = newValue } }
    }
    private static let inMemory = OSAllocatedUnfairLock<[Connection]?>(initialState: {
        let environment = ProcessInfo.processInfo.environment
        return environment["MATPAPER_RESET"] == "1" || environment["XCTestConfigurationFilePath"] != nil ? [] : nil
    }())
    /// The iPhone as it is before it was unlocked for the first time.
    nonisolated(unsafe) static var isListLocked = false
    nonisolated(unsafe) static var isKeychainLocked = false

    /// Tests and screenshots start connected: `MATPAPER_SERVER` + `MATPAPER_TOKEN` (the key of a device sign-in of a TEST MatPaper with
    /// admin@example.com) = the connection `test-matpaper`. With `MATPAPER_KEEP=1` (`build.sh run`) it is saved, so the app stays connected when
    /// started from the home screen (and the share extension and the widgets see it).
    private static func withTestConnection(_ stored: [Connection]?) -> [Connection]? {
        let environment = ProcessInfo.processInfo.environment
        func isGiven(_ name: String) -> Bool { environment[name]?.isEmpty == false }
        var stored = stored
        // a start that names its connections has no other ones of the tests: an earlier one may have left them in the list (`MATPAPER_KEEP`)
        if environment["MATPAPER_KEEP"] != "1", isGiven("MATPAPER_SERVER") || isGiven("MATPAPER_NAS_HOST") {
            stored?.removeAll { [testID, testNASID].contains($0.id) }
        }
        // `MATPAPER_NAS_HOST` (with :port) + `_SHARE` + `_FOLDER` + `_USER` + `_PASSWORD` = a library on a test NAS (`test-nas`); `MATPAPER_NAS_SHOW=1` shows it
        if let host = environment["MATPAPER_NAS_HOST"], !host.isEmpty, let share = environment["MATPAPER_NAS_SHARE"], !share.isEmpty {
            let nas = Connection(id: testNASID, kind: .nas, name: environment["MATPAPER_NAS_NAME"] ?? "Familienablage", server: "", accountName: nil,
                                 host: host, share: share, folder: environment["MATPAPER_NAS_FOLDER"] ?? "", user: environment["MATPAPER_NAS_USER"] ?? "")
            stored = (stored ?? []).filter { $0.id != testNASID } + [nas]
            testSecrets[passwordKey(testNASID)] = environment["MATPAPER_NAS_PASSWORD"] ?? ""
            if environment["MATPAPER_KEEP"] == "1" {
                AppGroup.keychain.write(environment["MATPAPER_NAS_PASSWORD"] ?? "", account: passwordKey(testNASID))
                if let data = try? JSONEncoder().encode(stored) { AppGroup.defaults.set(data, forKey: key) }
            }
            if environment["MATPAPER_NAS_SHOW"] == "1" { currentID = testNASID }
        }
        guard let text = environment["MATPAPER_SERVER"], !text.isEmpty, let server = MatServer.normalize(text),
              let token = environment["MATPAPER_TOKEN"], !token.isEmpty else {
            return stored
        }

        var list = stored ?? []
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
        // the test MatPaper is shown, unless the tests ask for the test library (an earlier run may have left that one shown)
        if currentID == nil || !list.contains(where: { $0.id == currentID }) || (currentID == testNASID && environment["MATPAPER_NAS_SHOW"] != "1") {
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

    /// The name MatPaper knows the app by ("MatPaper (iOS)" on its confirm page and under Account › Connected apps).
    static let client = "matpaper-ios"

    var api: PaperAPI { PaperAPI(client: MatClient(baseURL: Self.apiBase(server), token: token, session: PaperAPI.session)) }

    /// `https://paper.example.com` → `https://paper.example.com/api/v1`
    static func apiBase(_ server: URL) -> URL {
        server.appendingPathComponent("api").appendingPathComponent("v1")
    }
}

/// A library on a NAS: the share, the folder of the library in it and how to sign in.
struct NASAccount: Equatable, Sendable {
    let connectionID: String
    let host: String
    let share: String
    let folder: String
    let user: String
    let password: String

    /// The host without a port, and the port (445 unless one is given: `nas:4450`). Nil: what stands behind the colon is no port.
    var address: (host: String, port: Int)? { Self.split(host) }

    static func split(_ text: String) -> (host: String, port: Int)? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "smb://", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if trimmed.hasPrefix("["), let close = trimmed.firstIndex(of: "]") {
            let host = String(trimmed[trimmed.index(after: trimmed.startIndex)..<close])
            let rest = trimmed[trimmed.index(after: close)...]
            return rest.hasPrefix(":") ? port(rest.dropFirst()).map { (host: host, port: $0) } : (host: host, port: 445)
        }

        // an IPv6 address has more than one colon, and without its brackets no port
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return (host: trimmed, port: 445) }
        return port(parts[1]).map { (host: String(parts[0]), port: $0) }
    }

    /// A slip of the finger makes a number that is no port ("99999"), and the SMB library ends the whole app with one.
    private static func port(_ digits: Substring) -> Int? {
        Int(digits).flatMap { (1...65_535).contains($0) ? $0 : nil }
    }

    /// A path of the library (`Eingang/Scan.pdf`) as a path of the share (`Dokumente/Familienablage/Eingang/Scan.pdf`).
    func sharePath(_ libraryPath: String) -> String {
        [folder, libraryPath].map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "/")) }.filter { !$0.isEmpty }.joined(separator: "/")
    }
}

#if DEBUG
/// The secrets the tests hand over. Every thread that asks for the connections writes them (the views and the uploads at once): a bare dictionary ended the app.
final class TestSecrets: Sendable {
    private let secrets = OSAllocatedUnfairLock<[String: String]>(initialState: [:])

    subscript(account: String) -> String? {
        get { secrets.withLock { $0[account] } }
        set { secrets.withLock { $0[account] = newValue } }
    }
}
#endif
