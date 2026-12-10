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

/// A place of documents the app works with: a **MatPaper** (its address and the account that allowed this iPhone; the key of the device `mp_…` is
/// in the keychain) or a **library on a NAS** – a folder of a share over SMB in ThixPaper's format (`.matpaper.json` beside each file,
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
        AppGroup.keychain.delete(passwordKey(id))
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

    private static func passwordKey(_ id: String) -> String { "password.\(id)" }

    static func setPassword(_ password: String, for id: String) {
        #if DEBUG
        if ProcessInfo.processInfo.environment["MATPAPER_RESET"] == "1" {
            testSecrets[passwordKey(id)] = password
            return
        }
        #endif
        AppGroup.keychain.write(password, account: passwordKey(id))
    }

    static func password(for id: String) -> String? {
        #if DEBUG
        if let test = testSecrets[passwordKey(id)] { return test }
        #endif
        return AppGroup.keychain.read(passwordKey(id))
    }

    /// The library on a NAS of a connection with its password.
    static func nas(_ connection: Connection) -> NASAccount? {
        guard connection.isNAS, let host = connection.host, !host.isEmpty, let share = connection.share, !share.isEmpty else {
            return nil
        }

        return NASAccount(connectionID: connection.id, host: host, share: share, folder: connection.folder ?? "", user: connection.user ?? "",
                          password: password(for: connection.id) ?? "")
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
    static let testNASID = "test-nas"

    /// Secrets the tests hand over in the environment (never written into the keychain unless `MATPAPER_KEEP=1`).
    private nonisolated(unsafe) static var testSecrets: [String: String] = [:]
    /// What a first start of the tests adds (`MATPAPER_RESET=1`): kept only in memory.
    private nonisolated(unsafe) static var resetList: [Connection] = []

    /// Tests and screenshots start connected: `MATPAPER_SERVER` + `MATPAPER_TOKEN` (the key of a device sign-in of a TEST MatPaper with
    /// admin@example.com) = the connection `test-matpaper`. With `MATPAPER_KEEP=1` (`build.sh run`) it is saved, so the app stays connected when
    /// started from the home screen (and the share extension and the widgets see it).
    private static func withTestConnection(_ stored: [Connection]) -> [Connection] {
        let environment = ProcessInfo.processInfo.environment
        var stored = stored
        // `MATPAPER_NAS_HOST` (with :port) + `_SHARE` + `_FOLDER` + `_USER` + `_PASSWORD` = a library on a test NAS (`test-nas`); `MATPAPER_NAS_SHOW=1` shows it
        if let host = environment["MATPAPER_NAS_HOST"], !host.isEmpty, let share = environment["MATPAPER_NAS_SHARE"], !share.isEmpty {
            let nas = Connection(id: testNASID, kind: .nas, name: environment["MATPAPER_NAS_NAME"] ?? "Familienablage", server: "", accountName: nil,
                                 host: host, share: share, folder: environment["MATPAPER_NAS_FOLDER"] ?? "", user: environment["MATPAPER_NAS_USER"] ?? "")
            stored.removeAll { $0.id == testNASID }
            stored.append(nas)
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

    /// The name MatPaper knows the app by ("MatPaper (iOS)" on its confirm page and under Account → Connected apps).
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

    /// The host without a port, and the port (445 unless one is given: `nas:4450`).
    var address: (host: String, port: Int) { Self.split(host) }

    static func split(_ text: String) -> (host: String, port: Int) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "smb://", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if trimmed.hasPrefix("["), let close = trimmed.firstIndex(of: "]") {
            let host = String(trimmed[trimmed.index(after: trimmed.startIndex)..<close])
            let rest = trimmed[trimmed.index(after: close)...]
            return (host, rest.hasPrefix(":") ? Int(rest.dropFirst()) ?? 445 : 445)
        }

        let parts = trimmed.split(separator: ":")
        if parts.count == 2, let port = Int(parts[1]) {
            return (String(parts[0]), port)
        }

        return (trimmed, 445)
    }

    /// A path of the library (`Eingang/Scan.pdf`) as a path of the share (`Dokumente/Familienablage/Eingang/Scan.pdf`).
    func sharePath(_ libraryPath: String) -> String {
        [folder, libraryPath].map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "/")) }.filter { !$0.isEmpty }.joined(separator: "/")
    }
}
