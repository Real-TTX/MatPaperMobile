import Foundation
import MatKit

/// One connection to the share of a library: paths are paths of the LIBRARY (`Eingang/Scan.pdf`); the folder of the library goes in front. Not thread
/// safe: one task uses it, and closes it. What it changes is whole or not at all: a connection may break off after every single step.
final class NASShare: @unchecked Sendable {
    let account: NASAccount
    private let files: NASFiles
    private var connected = false

    /// `files`: another share than the one over SMB (the tests).
    init(account: NASAccount, files: NASFiles? = nil, patience: Patience = Patience()) {
        self.account = account
        let address = account.address
        self.files = PatientFiles(files ?? SMBConnection(host: address?.host ?? account.host, port: address?.port ?? 445), patience)
    }

    func open() async throws {
        guard !connected else { return }
        guard account.address != nil else { throw NASError.invalidPort }
        do {
            try await files.connect(user: account.user.isEmpty ? "guest" : account.user, password: account.password, share: account.share)
            connected = true
        } catch {
            // refused only after it was let in half (the password, the share): nothing of that stays open
            files.abort()
            throw NASError.from(error)
        }
    }

    func close() async {
        guard connected else { return }
        connected = false
        await files.disconnect()
    }

    /// Breaks off at once what runs on it, from any thread: only for something that changes nothing on the NAS.
    func abort() { files.abort() }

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
            if error is CancellationError { throw error }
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
            return try await files.list(full(path)).filter { $0.name != "." && $0.name != ".." }
        } catch {
            throw NASError.onLooking(error)
        }
    }

    /// Whether a file lies there. Only a clear answer is a no: a connection that breaks off says nothing about the file.
    func exists(_ path: String) async throws -> Bool {
        do {
            return try await files.isFile(full(path))
        } catch {
            let error = NASError.onLooking(error)
            if error.kind == .notFound { return false }
            throw error
        }
    }

    func read(_ path: String) async throws -> Data {
        do {
            return try await files.read(full(path))
        } catch {
            throw NASError.onLooking(error)
        }
    }

    /// Reads a file into a local file (a document opened).
    func download(_ path: String, to url: URL) async throws {
        do {
            try? FileManager.default.removeItem(at: url)
            try await files.read(full(path), to: url) { _ in }
        } catch {
            throw NASError.onLooking(error)
        }
    }

    func delete(_ path: String) async throws {
        do {
            try await files.delete(full(path))
        } catch {
            throw NASError.from(error)
        }
    }

    private func rename(_ path: String, to target: String) async throws {
        do {
            try await files.rename(full(path), to: full(target))
        } catch {
            throw NASError.from(error)
        }
    }

    /// Makes a folder of the library and the ones above it where they are missing.
    func ensureFolder(_ path: String) async throws {
        var current = ""
        for part in full(path).split(separator: "/") {
            current = current.isEmpty ? String(part) : "\(current)/\(part)"
            if (try? await files.isFolder(current)) == true { continue }
            do {
                try await files.makeFolder(current)
            } catch {
                if (try? await files.isFolder(current)) != true { throw NASError.from(error) }
            }
        }
    }

    /// Writes a file of the library whole or not at all: under a hidden name first, so a computer never reads half of it, then in the place of the old one.
    /// SMB puts nothing in the place of another file, so the old one steps aside for a moment – and back, when the new one does not get there.
    func write(_ data: Data, to path: String) async throws {
        let part = Self.hidden(path, "\(UUID().uuidString.prefix(8)).part")
        let aside = Self.aside(path)
        // neither text is in its place: both stay, `textForChange` puts the old one back
        var stranded = false
        do {
            try await files.write(data, to: full(part))
            let replaces = try await exists(path)
            if replaces {
                // one that is still there belongs to a write that came through and could not tidy up
                if try await exists(aside) { try await delete(aside) }
                try await rename(path, to: aside)
            }
            do {
                try await rename(part, to: path)
            } catch {
                if replaces, (try? await rename(aside, to: path)) == nil { stranded = true }
                throw error
            }
            if replaces { try? await delete(aside) }
        } catch {
            if !stranded { try? await delete(part) }
            throw NASError.from(error)
        }
    }

    /// The text of a file that is about to be changed, nil only where there really is none: any other error ends the change, or the new text would take the
    /// place of one that nobody has read.
    func textForChange(_ path: String) async throws -> Data? {
        do {
            return try await read(path)
        } catch let error as NASError where error.kind == .notFound {
            return try await putBack(path) ? try await read(path) : nil
        }
    }

    /// A write that broke off between its two renames left the old text of a file aside: puts it back, and answers whether there was one. The next visit does
    /// that too, not only the next change: until then the computers of the library would find no file.
    @discardableResult
    func putBack(_ path: String) async throws -> Bool {
        let aside = Self.aside(path)
        guard try await exists(aside), try await !exists(path) else { return false }
        try await rename(aside, to: path)
        return true
    }

    /// A name beside a file that every program of the library passes over (`.<ending>`).
    private static func hidden(_ path: String, _ ending: String) -> String {
        let folder = (path as NSString).deletingLastPathComponent
        return folder.isEmpty ? ".\(ending)" : "\(folder)/.\(ending)"
    }

    /// Where the old text of a file waits while the new one takes its place: always the same name, so a later change finds it.
    static func aside(_ path: String) -> String { hidden(path, "\((path as NSString).lastPathComponent).old") }

    /// `Scan.pdf`, `Scan (2).pdf`, `Scan (3).pdf` … (MatPaper Desktop's "a taken name gets (2)").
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
            // the app was left: the walk ends here and starts anew when it is back
            try Task.checkCancellation()
            let entries: [Entry]
            do {
                entries = try await list(folder)
            } catch let error as NASError where !folder.isEmpty && !error.isTransient && error.kind != .signIn {
                try Task.checkCancellation()
                // this folder alone cannot be read – somebody's own one, or a computer has just taken it away –, and the others are not to miss for that: what
                // is known of it stays, unless it is gone
                if error.kind != .notFound { result += known.values.filter { $0.path.hasPrefix(folder + "/") }.sorted { $0.path < $1.path } }
                continue
            }
            let sidecars = Dictionary(entries.filter { !$0.isFolder && $0.name.lowercased().hasSuffix(LibraryLayout.sidecarSuffix) }
                .map { ($0.name.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
            for entry in entries {
                let path = folder.isEmpty ? entry.name : "\(folder)/\(entry.name)"
                if entry.isFolder {
                    if !LibraryLayout.skipsFolder(entry.name) { folders.append(path) }
                    continue
                }
                guard LibraryLayout.isDocument(entry.name) else { continue }
                try Task.checkCancellation()
                var file = LibraryFile(path: path, size: entry.size, modified: entry.modified)
                if let sidecar = sidecars[(entry.name + LibraryLayout.sidecarSuffix).lowercased()] {
                    let old = known[path]
                    file.sidecarModified = sidecar.modified
                    if let old, LibraryFile.isSame(old.sidecarModified, sidecar.modified), old.isComplete {
                        file.meta = old.meta
                    } else {
                        do {
                            file.meta = LibraryMeta.parse(try await read(path + LibraryLayout.sidecarSuffix))
                        } catch let error as NASError where !error.isTransient {
                            // this one alone cannot be read, a computer may just be writing it: what is known of the document stays, with the time of then – so the
                            // next walk asks again
                            file.meta = old?.meta
                            file.sidecarModified = old?.sidecarModified
                        }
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

    /// Refuses to write into a library of a newer format. A folder no computer made a library yet has no manifest; one that cannot be read now is no answer.
    private func expectKnownFormat() async throws {
        let data: Data
        do {
            data = try await read(LibraryLayout.manifest)
        } catch let error as NASError where error.kind == .notFound {
            return
        }
        if (try? JSONDecoder().decode(LibraryManifest.self, from: data))?.isNewerFormat == true { throw NASError.newerFormat }
    }

    func catalog() async -> LibraryCatalog? {
        guard let data = try? await read(LibraryLayout.catalog) else { return nil }
        return try? JSONDecoder().decode(LibraryCatalog.self, from: data)
    }

    /// The recipients of the library; nil: it has no such list, or it cannot be read now.
    func recipients() async -> [LibraryCatalog.Entry]? {
        guard let data = try? await read(LibraryLayout.recipients) else { return nil }
        return try? JSONDecoder().decode(LibraryRecipients.self, from: data).recipients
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

    /// The text MatPaper Desktop recognised in a content (its cache on the share); nil while there is none, or only half of it.
    func recognisedText(_ hash: String) async throws -> String? {
        do {
            return LibraryTexts.recognised(try await read(LibraryLayout.text(hash)))
        } catch let error as NASError where error.kind == .notFound {
            return nil
        }
    }

    /// Moves a file of the library with its sidecar to another path, making the folders it needs. Both or none: a document without its title and its filing
    /// is worth little, so when the sidecar does not get there, the file goes back (as MatPaper on the computer does).
    func move(_ path: String, to target: String) async throws {
        // SMB makes new names in one piece (NFC): the way back needs the name as it is there then
        let target = target.precomposedStringWithCanonicalMapping
        let sidecar = path + LibraryLayout.sidecarSuffix
        let hasSidecar = try await exists(sidecar)
        try await ensureFolder((target as NSString).deletingLastPathComponent)
        try await rename(path, to: target)
        guard hasSidecar else { return }
        do {
            try await rename(sidecar, to: target + LibraryLayout.sidecarSuffix)
        } catch {
            try? await rename(target, to: path)
            throw error
        }
    }

    /// MatPaper Desktop's delete: the file with its sidecar into `.thixpaper/trash/<yyyy-MM-dd HHmmss>/<its path>` (until someone empties the trash in MatPaper Desktop).
    func trash(_ path: String, stamp: String) async throws {
        try await move(path, to: "\(LibraryLayout.trash)/\(stamp)/\(path)")
    }

    /// Takes a folder away that a move left empty, and the ones above it that are empty then (as MatPaper on the computer does): never the inbox and never the
    /// library itself. What a system left in it goes with it, anything else keeps it. A folder that stays is no error.
    func removeEmptyFolders(from path: String) async {
        var folder = path
        while !folder.isEmpty, folder.caseInsensitiveCompare(LibraryLayout.inboxFolder) != .orderedSame {
            guard let entries = try? await list(folder), entries.allSatisfy({ !$0.isFolder && LibraryLayout.isSystemFile($0.name) }) else { return }
            do {
                for entry in entries { try await delete("\(folder)/\(entry.name)") }
                try await files.removeFolder(full(folder))
            } catch {
                return
            }
            folder = (folder as NSString).deletingLastPathComponent
        }
    }

    /// Puts contents onto the blocklist of the library (`.thixpaper/blocklist.json`, MatPaper Desktop's `LibraryFiles.WriteBlocklist`): an import or the inbox
    /// of MatPaper Desktop leaves such a file out from now on. What the file had besides stays.
    func block(_ entries: [LibraryBlock]) async throws {
        guard let text = try LibraryTexts.blocklist(try await textForChange(LibraryLayout.blocklist), adding: entries) else { return }
        try await ensureFolder(LibraryLayout.dataFolder)
        try await write(text, to: LibraryLayout.blocklist)
    }

    /// Lines of THIS device's journal (`.thixpaper/journal/<device>.jsonl`): the computers of the library look at those files again.
    func journal(_ lines: [LibraryJournalLine], device: String) async throws {
        let path = "\(LibraryLayout.journal)/\(device).jsonl"
        let text = LibraryTexts.journal(try await textForChange(path), adding: lines)
        try await ensureFolder(LibraryLayout.journal)
        try await write(text, to: path)
    }

    /// A scan into the inbox: the file under a free name in `Eingang/`, and its sidecar (title, not reviewed); answers the path. One scan stays one document
    /// however often it is sent: `token` is the same each time, `again` says that there was an attempt before – what that one left is only completed.
    func putIntoInbox(_ file: URL, name: String, title: String?, recipient: String? = nil, token: String = UUID().uuidString.lowercased(),
                      again: Bool = false, generator: String,
                      progress: @escaping (Double) -> Void = { _ in }) async throws -> String {
        let name = name.precomposedStringWithCanonicalMapping
        if let refusal = UploadFile.libraryRefusal(of: name) { throw NASError(kind: .message, detail: refusal) }
        let scan: InboxScan
        do {
            let size = try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int64
            scan = InboxScan(file: file, size: size ?? 0, hash: try ContentHash.of(file), token: token, again: again)
        } catch {
            throw NASError(kind: .message, detail: UploadFile.problem(with: name, error))
        }

        try await expectKnownFormat()
        let folder = LibraryLayout.inboxFolder
        try await ensureFolder(folder)
        let entries = Dictionary(try await list(folder).map { ($0.name.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        // half a file of an earlier attempt
        for entry in entries.values where entry.name.hasPrefix(scan.partPrefix) && entry.name.hasSuffix(".part") {
            try? await delete("\(folder)/\(entry.name)")
        }

        var target: String?
        var isThere = false
        for attempt in 1...200 where target == nil {
            let candidate = "\(folder)/\(Self.numbered(name, attempt))"
            switch try await self.found(scan, at: candidate, among: entries) {
            case .nothing:
                target = candidate
            case .file:
                target = candidate
                isThere = true
            case .document:
                return candidate
            case .another:
                break
            }
        }
        guard let target else {
            throw NASError(kind: .message, detail: String(localized: "Too many files of this name in the folder."))
        }

        if !isThere {
            let part = "\(folder)/\(scan.partPrefix)\(UUID().uuidString.prefix(4)).part"
            do {
                let handle = try FileHandle(forReadingFrom: file)
                defer { try? handle.close() }
                try await files.write(handle, to: full(part), progress: progress)
                try await rename(part, to: target)
            } catch {
                try? await delete(part)
                throw NASError.from(error)
            }
        }
        let sidecar = LibraryMeta.inboxSidecar(title: title, recipient: recipient, originalFileName: name, contentHash: scan.hash, token: token,
                                               generator: generator)
        try await write(sidecar, to: target + LibraryLayout.sidecarSuffix)
        return target
    }

    /// The file on its way into the inbox, and what tells it from another one.
    private struct InboxScan {
        let file: URL
        let size: Int64
        let hash: String
        let token: String
        let again: Bool

        /// The hidden files of its attempts.
        var partPrefix: String { ".\(token.prefix(8))-" }
    }

    /// What lies under a name the scan would take.
    private enum Found {
        case nothing
        /// The file alone: an attempt broke off before its sidecar.
        case file
        /// The scan as a whole: an attempt came through, only its answer got lost.
        case document
        case another
    }

    private func found(_ scan: InboxScan, at path: String, among entries: [String: Entry]) async throws -> Found {
        let name = (path as NSString).lastPathComponent.lowercased()
        guard let entry = entries[name] else { return .nothing }
        guard !entry.isFolder, entry.size == scan.size else { return .another }
        guard entries[name + LibraryLayout.sidecarSuffix] == nil else {
            let meta = LibraryMeta.parse(try await read(path + LibraryLayout.sidecarSuffix))
            // a computer may have described the file before this iPhone came back to it
            let isOurs = meta?.token == scan.token || (scan.again && meta?.contentHash == scan.hash)
            return isOurs ? .document : .another
        }
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: copy) }
        try await download(path, to: copy)
        return try ContentHash.of(copy) == scan.hash ? .file : .another
    }
}

/// What the setup of a library asks before there is a connection: the shares of the NAS, the folders of a share, whether a folder is a library.
enum NASProbe {
    static func shares(host: String, user: String, password: String) async throws -> [String] {
        guard let address = NASAccount.split(host) else { throw NASError.invalidPort }
        do {
            return try await firstContact {
                try await SMBConnection.shares(host: address.host, port: address.port, user: user.isEmpty ? "guest" : user, password: password)
            }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        } catch {
            throw NASError.from(error)
        }
    }

    /// iOS asks the person whether the app may use the local network when it does so for the first time, and keeps it out while it asks: once more every two
    /// seconds, five times at most (`MatServer.reach` of MatKit does the same for a server).
    static func firstContact<T>(pause: Duration = .seconds(2), _ attempt: () async throws -> T) async throws -> T {
        var left = 5
        while true {
            do {
                return try await attempt()
            } catch where left > 0 && NASError.isKeptOutByiOS(error) {
                left -= 1
                try await Task.sleep(for: pause)
            }
        }
    }

    /// The folders in a folder of the share (`account.folder` is the folder looked into).
    static func folders(_ account: NASAccount) async throws -> [String] {
        try await NASShare.with(account) { share in
            try await share.list("").filter { $0.isFolder && !LibraryLayout.skipsFolder($0.name) }.map(\.name)
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        }
    }

    /// The library in the folder (its manifest), nil when the folder is no MatPaper Desktop library (yet).
    static func library(_ account: NASAccount) async throws -> LibraryManifest? {
        try await NASShare.with(account) { await $0.manifest() }
    }
}
