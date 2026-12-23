import Foundation
import PDFKit
import UIKit

/// A library on a NAS (MatPaper Desktop's format, no server): what the walk of the share found – every document with its `.matpaper.json`, the manifest,
/// the catalog, the saved searches – and the recognised texts of MatPaper Desktop's shared cache, kept on the device (`LibraryShelf`), so the library opens with
/// the last state and searches offline. Read-only here, but for deleting; scans go into `Eingang/` through the queue.
@MainActor
@Observable
final class NASStore: DocumentSource {
    /// What the library opens with. Its texts lie apart: they are large.
    struct Snapshot: Codable, Sendable {
        var manifest: LibraryManifest?
        var catalog: LibraryCatalog?
        var recipients: [LibraryCatalog.Entry]?
        var numberRanges: [NumberRange]?
        var searches: [LibrarySearch] = []
        var files: [LibraryFile] = []
        var refreshed: Date?
    }

    /// How long nobody tries again after the NAS could not be reached, in seconds – only a refresh does. Each picture of a list would wait for it on its own.
    static let pause: TimeInterval = 30

    var connection: Connection
    private(set) var snapshot: Snapshot
    private(set) var status = PaperStore.Status.idle
    /// The library was read in this run of the app: `idle` alone is also the state before anybody asked.
    private(set) var isReached = false
    /// The documents as the views take them, the newest first: all of them, what is filed, what waits in the inbox.
    private(set) var documents: [PaperDocument] = []
    private(set) var archive: [PaperDocument] = []
    private(set) var inbox: [PaperDocument] = []
    private(set) var names = NameLists()
    private(set) var texts = RecognisedTexts()
    /// Counts what changed in the documents and their texts: an open list looks them up again.
    private(set) var changes = 0
    private(set) var pictureRound = 0
    private(set) var isForgotten = false

    private var refreshing: Task<Void, Never>?
    /// The texts are read after a refresh, which does not wait for them.
    private(set) var readingTexts: Task<Void, Never>?
    @ObservationIgnored private var index = Task { LibraryIndex([], texts: [:]) }
    @ObservationIgnored private var share: NASShare?
    @ObservationIgnored private var failure: (error: NASError, at: Date)?
    private let line = NASLine()
    private let shelf: LibraryShelf
    /// The way to the share: over SMB, in the tests to one in the memory.
    private let reach: (NASAccount) -> NASShare

    var account: NASAccount? { Connections.nas(connection) }
    /// A password that cannot be read yet (`Connections.isLocked`) is none that is gone.
    var isSignedOut: Bool { account == nil && !Connections.isLocked(connection) }
    var state: ConnectionState { ConnectionState(status, isSignedOut: isSignedOut, isReached: isReached) }
    var sourceID: String { connection.id }
    var refreshed: Date? { snapshot.refreshed }
    var libraryName: String? { snapshot.manifest?.name }
    var searches: [LibrarySearch] { snapshot.searches.filter(\.isKnown) }
    /// A library of a newer format: shown, nothing written into it.
    var isNewerFormat: Bool { snapshot.manifest?.isNewerFormat == true }

    init(connection: Connection, reach: @escaping (NASAccount) -> NASShare = { NASShare(account: $0) }) {
        self.connection = connection
        self.reach = reach
        let shelf = LibraryShelf(connection.id)
        self.shelf = shelf
        snapshot = shelf.snapshot() ?? Snapshot()
        rebuild()
        readingTexts = Task {
            texts = RecognisedTexts(await shelf.texts())
            if !texts.found.isEmpty { reindex() }
        }
    }

    // MARK: - the share, one thing at a time

    /// Runs on the one connection of this library when it is its turn (SMB answers in order). `body` runs in the task of the caller: cancelled before its turn it
    /// never starts, after that it goes on to where it looks for that itself (the walk of the library does, nothing that writes).
    func run<T>(_ turn: NASLine.Turn = .asked, _ body: (NASShare) async throws -> T) async throws -> T {
        try await line.enter(turn)
        defer { line.leave() }
        let share = try await open(turn)
        try Task.checkCancellation()
        do {
            return try await body(share)
        } catch {
            if error is CancellationError { throw error }
            let error = NASError.from(error)
            // a file that is not there or may not be written says nothing against the connection: signing in anew takes longer than the question did
            if [.unreachable, .signIn, .other].contains(error.kind) {
                self.share = nil
                await share.close()
            }
            throw error
        }
    }

    private func open(_ turn: NASLine.Turn) async throws -> NASShare {
        if let share { return share }
        if let failure, Date().timeIntervalSince(failure.at) < Self.pause { throw failure.error }
        guard let account else { throw NASError(kind: isSignedOut ? .signIn : .unreachable, detail: "") }
        let share = reach(account)
        do {
            // the walk ends at once when the app is left; what a picture began the next one can use
            try await withTaskCancellationHandler { try await share.open() } onCancel: { if turn == .asked { share.abort() } }
        } catch {
            if turn == .asked { try Task.checkCancellation() }
            let error = NASError.from(error)
            failure = (error, Date())
            throw error
        }
        self.share = share
        return share
    }

    /// Whether the NAS takes another password: signs in with it on a connection of its own and leaves the one that is open alone.
    func check(_ password: String) async throws {
        let account = NASAccount(connectionID: connection.id, host: connection.host ?? "", share: connection.share ?? "", folder: connection.folder ?? "",
                                 user: connection.user ?? "", password: password)
        let share = reach(account)
        try await withTaskCancellationHandler { try await share.open() } onCancel: { share.abort() }
        await share.close()
    }

    /// The app went into the background: the connection closes once everything that runs on it is done – a document on its way into the trash gets there with
    /// its sidecar. The walk of the library is broken off, it starts anew on the return, and with it the pictures and the texts. The next call opens the
    /// connection again.
    func closeConnection() async {
        refreshing?.cancel()
        readingTexts?.cancel()
        line.dismiss(.picture)
        line.dismiss(.text)
        await Task {
            guard (try? await line.enter(.asked)) != nil else { return }
            let share = share
            self.share = nil
            await share?.close()
            line.leave()
        }.value
    }

    // MARK: - loading

    func refresh() async {
        while let running = refreshing {
            // broken off already – the app was left, and is back: it brings nothing, so a new one starts. Whoever waited for it before that lets it be
            let isBrokenOff = running.isCancelled
            await running.value
            guard isBrokenOff else { return }
            if refreshing == running { refreshing = nil }
        }
        let task = Task { await load() }
        refreshing = task
        await task.value
        if refreshing == task { refreshing = nil }
    }

    private func load() async {
        guard account != nil else {
            // nothing is known while the password cannot be read: the return to the app comes back here
            if isSignedOut { status = .signedOut }
            return
        }

        let before = status
        status = .loading
        // somebody asked: the NAS may be back
        failure = nil
        let known = Dictionary(snapshot.files.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        do {
            let found = try await run { share in
                // the list of blocked contents, should a change of this iPhone have broken off in the middle
                _ = try? await share.putBack(LibraryLayout.blocklist)
                // the walk comes last: a connection that broke off before it ends it too, and nothing is taken away because it could not be read
                return (await share.manifest(), await share.catalog(), await share.searches(), await share.numberRanges(), await share.recipients(),
                        try await share.scan(known: known))
            }
            let old = snapshot
            var next = snapshot
            next.manifest = found.0 ?? snapshot.manifest
            next.catalog = found.1 ?? snapshot.catalog
            next.searches = found.2
            next.numberRanges = found.3
            next.recipients = found.4 ?? snapshot.recipients
            next.files = found.5
            next.refreshed = Date()
            snapshot = next
            // most of the time nothing changed: the lists stay as they are
            if next.files != old.files || next.catalog != old.catalog || next.recipients != old.recipients { rebuild() }
            status = .idle
            isReached = true
            pictureRound += 1
            keep()
            WidgetSummary.publish()
            readTexts()
        } catch is CancellationError {
            // the app was left: nothing is known that was not known before
            status = before
        } catch {
            let failure = NASError.from(error)
            status = failure.isTransient ? .offline(failure.localizedDescription) : .failed(failure.localizedDescription)
        }
    }

    /// The texts MatPaper Desktop recognised (`.thixpaper/cache/<xx>/<hash>.text.json`) of the documents that have none here yet – after everything somebody waits for.
    private func readTexts() {
        let last = readingTexts
        last?.cancel()
        readingTexts = Task {
            await last?.value
            var texts = texts
            texts.keep(for: snapshot.files)
            var isNew = texts.found.count < self.texts.found.count
            for hash in texts.wanted(for: snapshot.files) {
                do {
                    let text = try await run(.text) { try await $0.recognisedText(hash) }
                    texts.note(text, for: hash)
                    isNew = isNew || text != nil
                } catch {
                    // the connection broke off, or the app was left: nothing is known about the others
                    break
                }
            }
            self.texts = texts
            guard isNew else { return }
            reindex()
            await shelf.keep(texts.found)
        }
    }

    /// The documents and names as the views take them.
    private func rebuild() {
        var colors: [String: String] = [:]
        for tag in snapshot.catalog?.tags ?? [] {
            if let color = tag.color { colors[tag.name.lowercased()] = color }
        }
        documents = Self.sorted(snapshot.files.map { $0.document(colors: colors) }, .added)
        archive = documents.filter { !$0.isPending }
        inbox = documents.filter(\.isPending)
        var lists = NameLists(isKnown: snapshot.refreshed != nil)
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
        lists.recipients = entries(snapshot.recipients, metas.map(\.recipient))
        names = lists
        if !isForgotten { ConnectionFeatures.save(recipients: lists.recipients.map(\.named), for: connection.id) }
        reindex()
    }

    /// Off the main thread, which has a keyboard to serve.
    private func reindex() {
        let documents = documents
        let texts = texts.found
        index = Task.detached(priority: .userInitiated) { LibraryIndex(documents, texts: texts) }
        changes += 1
    }

    /// The number ranges of the library, the default one first.
    var numberRanges: [NumberRange] {
        snapshot.numberRanges.flatMap { $0.isEmpty ? nil : $0 } ?? [.standard]
    }

    // MARK: - search

    /// What MatPaper Desktop recognised in a document: an empty text when there is nothing to read in it, nil while nobody has read it yet.
    func text(of document: PaperDocument) -> String? { document.contentHash.flatMap { texts.found[$0] } }

    /// The documents of a list filtered and ordered as MatPaper's list would, here on the device: the text also in what MatPaper Desktop recognised. `pending`: only
    /// what waits in the inbox, or only what is filed.
    func query(_ filter: DocumentFilter, pending: Bool? = nil) async -> [PaperDocument] {
        let index = index
        return await Task.detached(priority: .userInitiated) { await index.value.find(filter, pending: pending) }.value
    }

    nonisolated static func sorted(_ documents: [PaperDocument], _ sort: DocumentFilter.Sort) -> [PaperDocument] {
        switch sort {
        case .added: return documents.sorted { ($0.added ?? "") > ($1.added ?? "") }
        case .newest: return byDay(documents, >)
        case .oldest: return byDay(documents, <)
        case .title: return documents.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .amount: return documents.sorted { ($0.invoice?.gross ?? .greatestFiniteMagnitude) < ($1.invoice?.gross ?? .greatestFiniteMagnitude) }
        case .amountDesc: return documents.sorted { ($0.invoice?.gross ?? -.greatestFiniteMagnitude) > ($1.invoice?.gross ?? -.greatestFiniteMagnitude) }
        case .asn: return byNumber(documents, descending: false)
        case .asnDesc: return byNumber(documents, descending: true)
        }
    }

    /// The day of each document read once, not for every comparison: a library has thousands of them.
    nonisolated private static func byDay(_ documents: [PaperDocument], _ isFirst: (Date, Date) -> Bool) -> [PaperDocument] {
        documents.map { (day: $0.day ?? .distantPast, document: $0) }.sorted { isFirst($0.day, $1.day) }.map(\.document)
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

    /// A saved search of the library as the filter of the list, with the names of the library. One that is gone from it stays in the filter: no document has
    /// it, so nothing is found – without it everything would be.
    func filter(of search: LibrarySearch) -> DocumentFilter {
        var filter = DocumentFilter()
        filter.part = search.part
        guard let saved = search.filter else { return filter }
        func find(_ list: [NameEntry], _ name: String?) -> Named? {
            guard let name else { return nil }
            return list.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.named ?? Named(id: LibraryID.name(name), name: name)
        }
        filter.text = saved.text ?? ""
        filter.correspondents = ((saved.correspondents ?? []) + [saved.correspondent].compactMap { $0 }).compactMap { find(names.correspondents, $0) }
        filter.recipients = [find(names.recipients, saved.recipient)].compactMap { $0 }
        filter.withoutRecipient = saved.withoutRecipient == true
        filter.type = find(names.types, saved.documentType ?? saved.documentTypes?.first)
        filter.tags = (saved.tags ?? []).compactMap { find(names.tags, $0) }
        filter.allTags = true
        filter.project = find(names.projects, saved.project)
        filter.from = saved.from.flatMap(PaperDate.day)
        filter.to = saved.to.flatMap(PaperDate.day)
        return filter
    }

    // MARK: - delete and block (as MatPaper Desktop)

    /// MatPaper Desktop's delete: the file with its sidecar into the trash of the library – with `block` its content first onto the blocklist, so a scan or
    /// an import with the same file is left out from now on (MatPaper Desktop's "Löschen und sperren"). A line in this iPhone's journal tells the computers. The page may
    /// show a document a computer moved meanwhile: that is said, for the document lies elsewhere now, neither deleted nor blocked.
    func delete(_ document: PaperDocument, block: Bool) async throws {
        guard !isNewerFormat else { throw NASError.newerFormat }
        guard let path = document.path, let file = snapshot.files.first(where: { $0.path == path }) else { throw NASError.documentGone }
        var hash = file.meta?.contentHash
        if block && (hash?.count ?? 0) != 64 {
            let url = try await self.file(of: document)
            hash = try await Task.detached { try ContentHash.of(url) }.value
        }
        let entry = hash.map { LibraryBlock(contentHash: $0, name: document.title, originalFileName: file.meta?.originalFileName ?? file.name, blockedBy: LibraryDevice.name) }
        let stamp = LibraryLayout.trashStamp()
        let device = LibraryDevice.id
        // confirmed and the app left at once: the document still gets there with everything that belongs to it
        try await BackgroundTime.with("A document into the trash") {
            try await self.run { share in
                guard try await share.exists(path) else { throw NASError.documentGone }
                if block, let entry { try await share.block([entry]) }
                do {
                    try await share.trash(path, stamp: stamp)
                } catch let error as NASError where error.kind == .notFound {
                    throw NASError.documentGone
                }
                // the document is in the trash: without its line the computers find out on their next walk
                try? await share.journal([LibraryJournalLine(change: .trashed, path: path, device: LibraryDevice.name)], device: device)
                await share.removeEmptyFolders(from: file.folder)
            }
        }
        snapshot.files.removeAll { $0.path == path }
        rebuild()
        keep()
        WidgetSummary.publish()
    }

    // MARK: - files and pictures

    /// The file of a document: kept on the device once opened (a change of the file makes a new copy).
    func file(of document: PaperDocument) async throws -> URL { try await file(of: document, .asked) }

    private func file(of document: PaperDocument, _ turn: NASLine.Turn) async throws -> URL {
        if let url = FileCache.cached(document, connection: connection.id) { return url }
        guard let path = document.path else { throw NASError.documentGone }
        return try await run(turn) { share in
            // its picture may have brought it while this one waited
            if let url = FileCache.cached(document, connection: connection.id) { return url }
            let partial = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("part")
            defer { try? FileManager.default.removeItem(at: partial) }
            do {
                try await share.download(path, to: partial)
            } catch let error as NASError where error.kind == .notFound {
                throw NASError.documentGone
            }
            return try FileCache.keep(partial, of: document, from: self)
        }
    }

    func thumbnail(of document: PaperDocument) async -> UIImage? {
        await Thumbnails.image(document, of: self) { await self.picture(of: document) }
    }

    /// MatPaper Desktop's thumbnail of the content (the shared cache), else drawn here from the file (a PDF up to 4 MB is fetched for it).
    private func picture(of document: PaperDocument) async -> Data? {
        // without the NAS only what lies here; the list asks again once it is back (`pictureRound`)
        let isThere = status == .idle || status == .loading
        if isThere, let hash = snapshot.files.first(where: { $0.path == document.path })?.meta?.contentHash,
           let data = try? await run(.picture, { try await $0.read(LibraryLayout.thumbnail(hash)) }) {
            return data
        }
        guard !Task.isCancelled, FileCache.cached(document, connection: connection.id) != nil || isThere && (document.fileSize ?? .max) <= 4_000_000,
              let url = try? await file(of: document, .picture) else { return nil }
        return await Task.detached(priority: .utility) { Self.render(url, contentType: document.contentType) }.value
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

    private func keep() {
        let snapshot = snapshot
        Task { await shelf.keep(snapshot) }
    }

    /// The connection was removed: what the device kept of the library goes.
    func forget() {
        isForgotten = true
        Task {
            await shelf.clear()
            await closeConnection()
        }
        FileCache.clear(connection: connection.id)
    }
}

/// The names of a MatPaper or a library, for the filters and the editor.
struct NameLists {
    /// They were read, now or at an earlier start: a kind without names has none.
    var isKnown = false
    var correspondents: [NameEntry] = []
    var types: [NameEntry] = []
    var tags: [NameEntry] = []
    var projects: [NameEntry] = []
    /// Empty: nobody has set up any, and no page says a word about them.
    var recipients: [NameEntry] = []
}

extension PaperStore {
    var nameLists: NameLists {
        NameLists(isKnown: refreshed != nil, correspondents: correspondents, types: types, tags: tags, projects: projects, recipients: recipients)
    }
}
