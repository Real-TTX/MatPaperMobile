import Foundation
import PDFKit
import UIKit

/// A library on a NAS (ThixPaper's format, no server): what the walk of the share found – every document with its `.matpaper.json`, the manifest,
/// the catalog, the saved searches – and the recognised texts of ThixPaper's shared cache, kept on the device (`snapshot.json` per connection), so the
/// library opens with the last state and searches offline. Read-only here; scans go into `Eingang/` through the queue.
@MainActor
@Observable
final class NASStore: DocumentSource {
    struct Snapshot: Codable {
        var manifest: LibraryManifest?
        var catalog: LibraryCatalog?
        var numberRanges: [NumberRange]?
        var searches: [LibrarySearch] = []
        var files: [LibraryFile] = []
        /// content hash → the text ThixPaper recognised
        var texts: [String: String] = [:]
        var refreshed: Date?
    }

    /// How many texts one refresh reads at most (a large library takes a few refreshes; the search works with what is there).
    static let textsPerRefresh = 400

    var connection: Connection
    private(set) var snapshot: Snapshot
    private(set) var status = PaperStore.Status.idle
    private(set) var documents: [PaperDocument] = []
    private(set) var names = NameLists()
    private var refreshing: Task<Void, Never>?
    private var share: NASShare?
    private var tail: Task<Void, Never>?

    var account: NASAccount? { Connections.nas(connection) }
    var sourceID: String { connection.id }
    var refreshed: Date? { snapshot.refreshed }
    var libraryName: String? { snapshot.manifest?.name }
    var searches: [LibrarySearch] { snapshot.searches }
    /// A library of a newer format: shown, nothing written into it.
    var isNewerFormat: Bool { (snapshot.manifest?.formatVersion ?? 1) > LibraryLayout.formatVersion }
    var archive: [PaperDocument] { documents.filter { !$0.isPending } }
    var inbox: [PaperDocument] { documents.filter(\.isPending) }

    init(connection: Connection) {
        self.connection = connection
        snapshot = Self.read(connection.id) ?? Snapshot()
        rebuild()
    }

    // MARK: - the share, one thing at a time

    /// Runs on the one connection of this library, after whatever runs on it now (SMB answers in order).
    func run<T>(_ body: @escaping (NASShare) async throws -> T) async throws -> T {
        let previous = tail
        let task = Task { () async throws -> T in
            await previous?.value
            guard let account = self.account else { throw NASError(kind: .signIn, detail: "") }
            do {
                if self.share == nil {
                    let share = NASShare(account: account)
                    try await share.open()
                    self.share = share
                }
                return try await body(self.share!)
            } catch {
                await self.share?.close()
                self.share = nil
                throw NASError.from(error)
            }
        }
        tail = Task { _ = try? await task.value }
        return try await task.value
    }

    /// The app went into the background: the connection is closed (it opens again on the next call).
    func closeConnection() {
        let share = share
        self.share = nil
        Task { await share?.close() }
    }

    // MARK: - loading

    func refresh() async {
        if let refreshing {
            await refreshing.value
            return
        }
        let task = Task { await load() }
        refreshing = task
        await task.value
        refreshing = nil
    }

    private func load() async {
        guard account != nil else {
            status = .signedOut
            return
        }

        status = .loading
        // a file with a number whose letters an older version of this app did not read is read again
        let current = snapshot.files.filter { $0.meta?.archiveSerialNumber == nil || $0.meta?.archiveNumberPrefix != nil }
        let known = Dictionary(current.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        do {
            let found = try await run { share in
                (await share.manifest(), await share.catalog(), await share.searches(), try await share.scan(known: known), await share.numberRanges())
            }
            var next = snapshot
            next.manifest = found.0 ?? snapshot.manifest
            next.catalog = found.1 ?? snapshot.catalog
            next.searches = found.2
            next.files = found.3
            next.numberRanges = found.4
            next.refreshed = Date()
            snapshot = next
            rebuild()
            status = .idle
            save()
            WidgetSummary.publish()
            await loadTexts()
        } catch {
            let failure = NASError.from(error)
            status = failure.isTransient ? .offline(failure.localizedDescription) : .failed(failure.localizedDescription)
        }
    }

    /// The texts ThixPaper recognised (`.thixpaper/cache/<xx>/<hash>.text.json`) of the documents that have none here yet.
    private func loadTexts() async {
        let hashes = Set(snapshot.files.compactMap { $0.meta?.contentHash }).subtracting(snapshot.texts.keys)
        guard !hashes.isEmpty else { return }
        let wanted = Array(hashes.prefix(Self.textsPerRefresh))
        let texts: [String: String] = (try? await run { share -> [String: String] in
            var found: [String: String] = [:]
            for hash in wanted {
                if let data = try? await share.read(LibraryLayout.text(hash)),
                   let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let text = object.first(where: { $0.key.lowercased() == "text" })?.value as? String {
                    found[hash] = text
                } else {
                    // none (yet): remembered as empty, asked again when the file changes
                    found[hash] = ""
                }
            }
            return found
        }) ?? [:]
        snapshot.texts.merge(texts) { _, new in new }
        save()
    }

    /// The documents and names as the views take them.
    private func rebuild() {
        var colors: [String: String] = [:]
        for tag in snapshot.catalog?.tags ?? [] {
            if let color = tag.color { colors[tag.name.lowercased()] = color }
        }
        documents = snapshot.files.map { $0.document(colors: colors) }
        var lists = NameLists()
        func entries(_ catalog: [LibraryCatalog.Entry]?, _ used: [String?]) -> [NameEntry] {
            var counts: [String: Int] = [:]
            for name in used.compactMap({ $0 }) { counts[name.lowercased(), default: 0] += 1 }
            var result = (catalog ?? []).map { NameEntry(id: LibraryID.name($0.name), name: $0.name, color: $0.color, documentCount: counts[$0.name.lowercased()] ?? 0) }
            let listed = Set(result.map { $0.name.lowercased() })
            for name in Set(used.compactMap { $0 }) where !listed.contains(name.lowercased()) {
                result.append(NameEntry(id: LibraryID.name(name), name: name, color: nil, documentCount: counts[name.lowercased()] ?? 0))
            }
            return result
        }
        let metas = snapshot.files.compactMap(\.meta)
        lists.correspondents = entries(snapshot.catalog?.correspondents, metas.map(\.correspondent))
        lists.types = entries(snapshot.catalog?.documentTypes, metas.map(\.documentType))
        lists.tags = entries(snapshot.catalog?.tags, metas.flatMap(\.tags))
        lists.projects = entries(snapshot.catalog?.projects, metas.map(\.project))
        names = lists
    }

    /// The number ranges of the library, the default one first.
    var numberRanges: [NumberRange] {
        snapshot.numberRanges.flatMap { $0.isEmpty ? nil : $0 } ?? [.standard]
    }

    // MARK: - search

    func text(of document: PaperDocument) -> String? {
        snapshot.files.first { $0.path == document.path }?.meta?.contentHash.flatMap { snapshot.texts[$0] }
    }

    /// The documents of a list filtered and ordered as MatPaper's list would, here on the device: the text also in what ThixPaper recognised.
    func query(_ filter: DocumentFilter, pending: Bool?) -> [PaperDocument] {
        var source = documents
        if let pending { source = source.filter { $0.isPending == pending } }
        var withoutText = filter
        withoutText.text = ""
        var result = DocumentQuery.filtered(source, withoutText)
        let words = filter.text.lowercased().split(separator: " ").map(String.init)
        if !words.isEmpty {
            let hashes = Dictionary(snapshot.files.map { ($0.path, $0.meta?.contentHash) }, uniquingKeysWith: { first, _ in first })
            let label = ArchiveNumber.label(filter.text)
            result = result.filter { document in
                if label?.matches(document.archiveNumber) == true { return true }
                var haystack = [document.title, document.correspondent?.name ?? "", document.documentType?.name ?? "", document.fileName ?? "",
                                document.tagList.map(\.name).joined(separator: " "), document.archiveSerialNumber.map(String.init) ?? ""]
                if let hash = document.path.flatMap({ hashes[$0] }) ?? nil, let text = snapshot.texts[hash] { haystack.append(text) }
                let joined = haystack.joined(separator: " ").lowercased()
                return words.allSatisfy(joined.contains)
            }
        }
        return Self.sorted(result, filter.sort)
    }

    nonisolated static func sorted(_ documents: [PaperDocument], _ sort: DocumentFilter.Sort) -> [PaperDocument] {
        let distant = Date.distantPast
        switch sort {
        case .added: return documents.sorted { ($0.added ?? "") > ($1.added ?? "") }
        case .newest: return documents.sorted { ($0.day ?? distant) > ($1.day ?? distant) }
        case .oldest: return documents.sorted { ($0.day ?? distant) < ($1.day ?? distant) }
        case .title: return documents.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .amount: return documents.sorted { ($0.invoice?.gross ?? .greatestFiniteMagnitude) < ($1.invoice?.gross ?? .greatestFiniteMagnitude) }
        case .amountDesc: return documents.sorted { ($0.invoice?.gross ?? -.greatestFiniteMagnitude) > ($1.invoice?.gross ?? -.greatestFiniteMagnitude) }
        case .asn: return byNumber(documents, descending: false)
        case .asnDesc: return byNumber(documents, descending: true)
        }
    }

    /// As the papers lie in the folders (MatPaper's order): range by range, in the order of their numbers, those without one at the end.
    nonisolated private static func byNumber(_ documents: [PaperDocument], descending: Bool) -> [PaperDocument] {
        documents.sorted { a, b in
            guard let first = a.archiveNumber else { return false }
            guard let second = b.archiveNumber else { return true }
            let (letters, others) = ((first.prefix ?? "").uppercased(), (second.prefix ?? "").uppercased())
            if letters != others { return letters < others }
            return descending ? first.number > second.number : first.number < second.number
        }
    }

    /// A saved search of the library as the filter of the list (names looked up in the names of the library; unknown ones left out).
    func filter(of search: LibrarySearch) -> DocumentFilter {
        var filter = DocumentFilter()
        guard let saved = search.filter else { return filter }
        func find(_ list: [NameEntry], _ name: String?) -> Named? {
            guard let name else { return nil }
            return list.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.named
        }
        filter.text = saved.text ?? ""
        filter.correspondents = ((saved.correspondents ?? []) + [saved.correspondent].compactMap { $0 }).compactMap { find(names.correspondents, $0) }
        filter.type = find(names.types, saved.documentType ?? saved.documentTypes?.first)
        filter.tags = (saved.tags ?? []).compactMap { find(names.tags, $0) }
        filter.project = find(names.projects, saved.project)
        filter.from = saved.from.flatMap(PaperDate.day)
        filter.to = saved.to.flatMap(PaperDate.day)
        return filter
    }

    // MARK: - delete and block (as ThixPaper)

    /// ThixPaper's delete: the file with its sidecar into the trash of the library – with `block` its content first onto the blocklist, so a scan or
    /// an import with the same file is left out from now on (ThixPaper's "Löschen und sperren"). A line in this iPhone's journal tells the computers.
    func delete(_ document: PaperDocument, block: Bool) async throws {
        guard !isNewerFormat else {
            throw NASError(kind: .other, detail: String(localized: "This library has a newer format: update ThixPaper and this app."))
        }
        guard let path = document.path, let file = snapshot.files.first(where: { $0.path == path }) else { return }
        var hash = file.meta?.contentHash
        if block && (hash?.count ?? 0) != 64 {
            hash = try ContentHash.of(try await self.file(of: document))
        }
        let entry = hash.map { LibraryBlock(contentHash: $0, name: document.title, originalFileName: file.meta?.originalFileName ?? file.name, blockedBy: LibraryDevice.name) }
        let stamp = LibraryLayout.trashStamp()
        let device = LibraryDevice.id
        try await run { share in
            if block, let entry { try await share.block([entry]) }
            try await share.trash(path, stamp: stamp)
            try? await share.journal([LibraryJournalLine(change: .trashed, path: path, device: LibraryDevice.name)], device: device)
        }
        snapshot.files.removeAll { $0.path == path }
        rebuild()
        save()
        WidgetSummary.publish()
    }

    // MARK: - files and pictures

    /// The file of a document: kept on the device once opened (a change of the file makes a new copy).
    func file(of document: PaperDocument) async throws -> URL {
        if let url = FileCache.cached(document, connection: connection.id) { return url }
        guard let path = document.path else { throw NASError(kind: .notFound, detail: "") }
        let target = FileCache.url(of: document, connection: connection.id)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let partial = target.appendingPathExtension("part")
        try await run { share in try await share.download(path, to: partial) }
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: partial, to: target)
        return target
    }

    /// ThixPaper's thumbnail of the content (the shared cache), else drawn here from the file (a PDF up to 4 MB is fetched for it) – kept in Caches.
    func thumbnail(of document: PaperDocument) async -> UIImage? {
        let key = "\(connection.id)/\(document.id)-\(FileCache.short(document.version))"
        if let image = Thumbnails.memory.object(forKey: key as NSString) { return image }
        let local = Thumbnails.root.appendingPathComponent(key.replacingOccurrences(of: "/", with: "_"))
        if let data = try? Data(contentsOf: local), let image = UIImage(data: data) {
            Thumbnails.memory.setObject(image, forKey: key as NSString)
            return image
        }

        var data: Data?
        if let hash = snapshot.files.first(where: { $0.path == document.path })?.meta?.contentHash {
            data = try? await run { share in try await share.read(LibraryLayout.thumbnail(hash)) }
        }
        if data == nil, FileCache.cached(document, connection: connection.id) != nil || (document.fileSize ?? .max) <= 4_000_000 {
            if let url = try? await file(of: document) {
                data = await Task.detached(priority: .utility) { Self.render(url, contentType: document.contentType) }.value
            }
        }
        guard let data, let image = UIImage(data: data)?.preparingForDisplay() else { return nil }
        try? FileManager.default.createDirectory(at: Thumbnails.root, withIntermediateDirectories: true)
        try? data.write(to: local)
        Thumbnails.memory.setObject(image, forKey: key as NSString)
        return image
    }

    /// The first page of a PDF or a picture as a PNG 400 px wide.
    nonisolated static func render(_ url: URL, contentType: String?) -> Data? {
        let size = CGSize(width: 400, height: 566)
        if contentType == "application/pdf" {
            guard let page = PDFDocument(url: url)?.page(at: 0) else { return nil }
            return page.thumbnail(of: size, for: .mediaBox).pngData()
        }
        if contentType?.hasPrefix("image/") == true, let image = UIImage(contentsOfFile: url.path) {
            let factor = size.width / max(image.size.width, 1)
            let target = CGSize(width: size.width, height: (image.size.height * factor).rounded())
            return UIGraphicsImageRenderer(size: target).image { _ in image.draw(in: CGRect(origin: .zero, size: target)) }.pngData()
        }
        return nil
    }

    // MARK: - on the device

    private static func folder(_ id: String) -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = support.appendingPathComponent("Libraries", isDirectory: true).appendingPathComponent(id, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func read(_ id: String) -> Snapshot? {
        guard let data = try? Data(contentsOf: folder(id).appendingPathComponent("snapshot.json")) else { return nil }
        return try? JSONDecoder.outbox.decode(Snapshot.self, from: data)
    }

    private func save() {
        let snapshot = snapshot
        let url = Self.folder(connection.id).appendingPathComponent("snapshot.json")
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder.outbox.encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    func forget() {
        closeConnection()
        try? FileManager.default.removeItem(at: Self.folder(connection.id))
        FileCache.clear(connection: connection.id)
    }
}

/// The names of a MatPaper or a library, for the filters and the editor.
struct NameLists {
    var correspondents: [NameEntry] = []
    var types: [NameEntry] = []
    var tags: [NameEntry] = []
    var projects: [NameEntry] = []
}

extension PaperStore {
    var nameLists: NameLists { NameLists(correspondents: correspondents, types: types, tags: tags, projects: projects) }
}
