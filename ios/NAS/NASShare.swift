import Foundation
import MatKit
import SMBClient

/// Errors of a NAS in words for people (the SMB library answers NT status sentences in English).
struct NASError: LocalizedError, Sendable {
    enum Kind: Sendable {
        case signIn, unreachable, notFound, readOnly, full, other
    }

    let kind: Kind
    let detail: String

    var errorDescription: String? {
        switch kind {
        case .signIn: String(localized: "The NAS does not accept the name or the password.")
        case .unreachable: String(localized: "The NAS cannot be reached. Is the iPhone in the same network?")
        case .notFound: String(localized: "The share or the folder is not on the NAS.")
        case .readOnly: String(localized: "This account may not write into the folder on the NAS.")
        case .full: String(localized: "The NAS is full.")
        case .other: detail
        }
    }

    /// Worth trying again later (the network), not a matter of the settings.
    var isTransient: Bool { kind == .unreachable }

    static func from(_ error: Error) -> NASError {
        if let error = error as? NASError { return error }
        let text = String(describing: error)
        let lower = text.lowercased()
        if lower.contains("logon") || lower.contains("account restriction") || lower.contains("password") {
            return NASError(kind: .signIn, detail: text)
        }
        if lower.contains("share name cannot be found") || lower.contains("bad_network_name") || lower.contains("object name is not found")
            || lower.contains("path to the directory specified was not found") || lower.contains("not_found") {
            return NASError(kind: .notFound, detail: text)
        }
        if lower.contains("required permission") || lower.contains("access_denied") || lower.contains("write protect") || lower.contains("read-only") {
            return NASError(kind: .readOnly, detail: text)
        }
        if lower.contains("disk is full") || lower.contains("disk_full") || lower.contains("not enough space") || lower.contains("quota") {
            return NASError(kind: .full, detail: text)
        }
        if error is URLError || lower.contains("posix") || lower.contains("connection") || lower.contains("timed out") || lower.contains("network")
            || lower.contains("refused") || lower.contains("unreachable") {
            return NASError(kind: .unreachable, detail: text)
        }
        return NASError(kind: .other, detail: text)
    }
}

/// One connection to the share of a library: paths are paths of the LIBRARY (`Eingang/Scan.pdf`); the folder of the library goes in front. Not thread
/// safe: one task uses it, and closes it.
final class NASShare: @unchecked Sendable {
    let account: NASAccount
    private let client: SMBClient
    private var connected = false

    init(account: NASAccount) {
        self.account = account
        let address = account.address
        client = SMBClient(host: address.host, port: address.port)
    }

    func open() async throws {
        guard !connected else { return }
        do {
            try await client.login(username: account.user.isEmpty ? "guest" : account.user, password: account.password)
            try await client.connectShare(account.share)
            connected = true
        } catch {
            throw NASError.from(error)
        }
    }

    func close() async {
        guard connected else { return }
        connected = false
        _ = try? await client.disconnectShare()
        _ = try? await client.logoff()
    }

    /// Opens, runs, closes.
    static func with<T>(_ account: NASAccount, _ body: (NASShare) async throws -> T) async throws -> T {
        let share = NASShare(account: account)
        try await share.open()
        do {
            let result = try await body(share)
            await share.close()
            return result
        } catch {
            await share.close()
            throw NASError.from(error)
        }
    }

    private func full(_ path: String) -> String { account.sharePath(path) }

    struct Entry: Sendable {
        let name: String
        let isFolder: Bool
        let size: Int64
        let modified: Date
    }

    /// What lies in a folder of the library (`.` and `..` left out).
    func list(_ path: String) async throws -> [Entry] {
        do {
            return try await client.listDirectory(path: full(path))
                .filter { $0.name != "." && $0.name != ".." }
                .map { Entry(name: $0.name, isFolder: $0.isDirectory, size: Int64($0.size), modified: $0.lastWriteTime) }
        } catch {
            throw NASError.from(error)
        }
    }

    func exists(_ path: String) async -> Bool {
        (try? await client.existFile(path: full(path))) == true
    }

    func read(_ path: String) async throws -> Data {
        do {
            return try await client.download(path: full(path))
        } catch {
            throw NASError.from(error)
        }
    }

    /// Reads a file into a local file (a document opened).
    func download(_ path: String, to url: URL) async throws {
        do {
            try? FileManager.default.removeItem(at: url)
            try await client.download(path: full(path), localPath: url, overwrite: true)
        } catch {
            throw NASError.from(error)
        }
    }

    func delete(_ path: String) async throws {
        do {
            try await client.deleteFile(path: full(path))
        } catch {
            throw NASError.from(error)
        }
    }

    /// Makes a folder of the library and the ones above it where they are missing.
    func ensureFolder(_ path: String) async throws {
        var current = ""
        for part in full(path).split(separator: "/") {
            current = current.isEmpty ? String(part) : "\(current)/\(part)"
            if (try? await client.existDirectory(path: current)) == true { continue }
            do {
                try await client.createDirectory(path: current)
            } catch {
                if (try? await client.existDirectory(path: current)) != true { throw NASError.from(error) }
            }
        }
    }

    /// Writes data under a hidden name and renames it when it is whole: a scan of ThixPaper never reads half a file.
    func write(_ data: Data, to path: String) async throws {
        let target = full(path)
        let part = ((target as NSString).deletingLastPathComponent as NSString).appendingPathComponent(".\(UUID().uuidString.prefix(8)).part")
        do {
            try await client.upload(content: data, path: part)
            if (try? await client.existFile(path: target)) == true {
                try await client.deleteFile(path: target)
            }
            try await client.rename(from: part, to: target)
        } catch {
            _ = try? await client.deleteFile(path: part)
            throw NASError.from(error)
        }
    }

    /// Puts a local file into a folder of the library under a free name (`Scan.pdf`, `Scan (2).pdf` …); answers its path.
    func put(_ file: URL, folder: String, name: String, progress: @escaping (Double) -> Void = { _ in }) async throws -> String {
        try await ensureFolder(folder)
        var target = ""
        for attempt in 1...200 {
            let candidate = folder.isEmpty ? Self.numbered(name, attempt) : "\(folder)/\(Self.numbered(name, attempt))"
            if await !exists(candidate) {
                target = candidate
                break
            }
        }
        guard !target.isEmpty else {
            throw NASError(kind: .other, detail: String(localized: "Too many files of this name in the folder."))
        }

        let part = "\(folder)/.\(UUID().uuidString.prefix(8)).part"
        do {
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            try await client.upload(fileHandle: handle, path: full(part), progressHandler: progress)
            try await client.rename(from: full(part), to: full(target))
        } catch {
            _ = try? await client.deleteFile(path: full(part))
            throw NASError.from(error)
        }
        return target
    }

    /// `Scan.pdf`, `Scan (2).pdf`, `Scan (3).pdf` … (ThixPaper's "a taken name gets (2)").
    static func numbered(_ name: String, _ attempt: Int) -> String {
        guard attempt > 1 else { return name }
        let ext = (name as NSString).pathExtension
        let stem = (name as NSString).deletingPathExtension
        return ext.isEmpty ? "\(stem) (\(attempt))" : "\(stem) (\(attempt)).\(ext)"
    }

    // MARK: - the library

    /// Every document of the library with its metadata: the folders walked one after the other (`.thixpaper`, hidden and NAS folders skipped), a
    /// sidecar read only when it is new or changed against `known` (path → the file as it was).
    func scan(known: [String: LibraryFile]) async throws -> [LibraryFile] {
        var result: [LibraryFile] = []
        var folders = [""]
        while let folder = folders.popLast() {
            let entries = try await list(folder)
            let sidecars = Dictionary(entries.filter { !$0.isFolder && $0.name.lowercased().hasSuffix(LibraryLayout.sidecarSuffix) }
                .map { ($0.name.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
            for entry in entries {
                let path = folder.isEmpty ? entry.name : "\(folder)/\(entry.name)"
                if entry.isFolder {
                    if !LibraryLayout.skipsFolder(entry.name) { folders.append(path) }
                    continue
                }
                guard LibraryLayout.isDocument(entry.name) else { continue }
                var file = LibraryFile(path: path, size: entry.size, modified: entry.modified)
                if let sidecar = sidecars[(entry.name + LibraryLayout.sidecarSuffix).lowercased()] {
                    file.sidecarModified = sidecar.modified
                    if let old = known[path], old.sidecarModified == sidecar.modified, old.meta != nil {
                        file.meta = old.meta
                    } else if let data = try? await read(path + LibraryLayout.sidecarSuffix) {
                        file.meta = LibraryMeta.parse(data)
                    }
                }
                result.append(file)
            }
        }
        return result
    }

    func manifest() async -> LibraryManifest? {
        guard let data = try? await read(LibraryLayout.manifest) else { return nil }
        return try? JSONDecoder().decode(LibraryManifest.self, from: data)
    }

    func catalog() async -> LibraryCatalog? {
        guard let data = try? await read(LibraryLayout.catalog) else { return nil }
        return try? JSONDecoder().decode(LibraryCatalog.self, from: data)
    }

    func numberRanges() async -> [NumberRange]? {
        guard let data = try? await read(LibraryLayout.numberRanges) else { return nil }
        return try? JSONDecoder().decode(LibraryNumberRanges.self, from: data).ranges
    }

    func searches() async -> [LibrarySearch] {
        guard let entries = try? await list(LibraryLayout.searches) else { return [] }
        var result: [LibrarySearch] = []
        for entry in entries where !entry.isFolder && entry.name.hasSuffix(".json") {
            if let data = try? await read("\(LibraryLayout.searches)/\(entry.name)"), let search = try? JSONDecoder().decode(LibrarySearch.self, from: data) {
                result.append(search)
            }
        }
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Moves a file of the library (and its sidecar, when it has one) to another path, making the folders it needs.
    func move(_ path: String, to target: String) async throws {
        try await ensureFolder((target as NSString).deletingLastPathComponent)
        do {
            try await client.rename(from: full(path), to: full(target))
            if await exists(path + LibraryLayout.sidecarSuffix) {
                try await client.rename(from: full(path + LibraryLayout.sidecarSuffix), to: full(target + LibraryLayout.sidecarSuffix))
            }
        } catch {
            throw NASError.from(error)
        }
    }

    /// ThixPaper's delete: the file with its sidecar into `.thixpaper/trash/<yyyy-MM-dd HHmmss>/<its path>` (until someone empties the trash in ThixPaper).
    func trash(_ path: String, stamp: String) async throws {
        try await move(path, to: "\(LibraryLayout.trash)/\(stamp)/\(path)")
    }

    /// Puts contents onto the blocklist of the library (`.thixpaper/blocklist.json`, ThixPaper's `LibraryFiles.WriteBlocklist`): an import or the inbox
    /// of ThixPaper leaves such a file out from now on. What the file had besides stays.
    func block(_ entries: [LibraryBlock]) async throws {
        var root = (try? await read(LibraryLayout.blocklist)).flatMap { try? JSONValue.parse($0).object } ?? [:]
        var list = root["blocked"]?.array ?? []
        let known = Set(list.compactMap { $0.object?["contentHash"]?.string?.lowercased() })
        for entry in entries where !known.contains(entry.contentHash) {
            list.append(entry.json)
        }
        root["version"] = root["version"] ?? .int(1)
        root["blocked"] = .array(list)
        try await write(JSONValue.object(root).encoded(), to: LibraryLayout.blocklist)
    }

    /// Lines of THIS device's journal (`.thixpaper/journal/<device>.jsonl`): the computers of the library look at those files again.
    func journal(_ lines: [LibraryJournalLine], device: String) async throws {
        let path = "\(LibraryLayout.journal)/\(device).jsonl"
        var data = (try? await read(path)) ?? Data()
        for line in lines {
            data.append(line.json.encoded())
            data.append(0x0A)
        }
        try await ensureFolder(LibraryLayout.journal)
        try await write(data, to: path)
    }

    /// A scan into the inbox: the file under a free name in `Eingang/`, and its sidecar (title, not reviewed); answers the path.
    func putIntoInbox(_ file: URL, name: String, title: String?, generator: String, progress: @escaping (Double) -> Void = { _ in }) async throws -> String {
        let hash = try ContentHash.of(file)
        let path = try await put(file, folder: LibraryLayout.inboxFolder, name: name, progress: progress)
        let sidecar = LibraryMeta.inboxSidecar(title: title, originalFileName: name, contentHash: hash, generator: generator)
        try await write(sidecar, to: path + LibraryLayout.sidecarSuffix)
        return path
    }
}

/// What the setup of a library asks before there is a connection: the shares of the NAS, the folders of a share, whether a folder is a library.
enum NASProbe {
    static func shares(host: String, user: String, password: String) async throws -> [String] {
        let address = NASAccount.split(host)
        let client = SMBClient(host: address.host, port: address.port)
        do {
            try await client.login(username: user.isEmpty ? "guest" : user, password: password)
            let shares = try await client.listShares()
            _ = try? await client.logoff()
            return shares
                .filter { !$0.type.contains(.printQueue) && !$0.type.contains(.device) && !$0.type.contains(.ipc) && !$0.type.contains(.special) && !$0.name.hasSuffix("$") }
                .map(\.name)
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        } catch {
            throw NASError.from(error)
        }
    }

    /// The folders in a folder of the share (`account.folder` is the folder looked into).
    static func folders(_ account: NASAccount) async throws -> [String] {
        try await NASShare.with(account) { share in
            try await share.list("").filter { $0.isFolder && !LibraryLayout.skipsFolder($0.name) }.map(\.name)
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        }
    }

    /// The library in the folder (its manifest), nil when the folder is no ThixPaper library (yet).
    static func library(_ account: NASAccount) async throws -> LibraryManifest? {
        try await NASShare.with(account) { await $0.manifest() }
    }
}
