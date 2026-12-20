import Foundation
import MatKit

/// One MatPaper: who the key is (`me`), its names, its storage locations, the inbox, the ignored documents and the newest documents of the archive –
/// kept on the device (`snapshot.json` in Application Support per connection), so the app opens with the last state and works offline. Every change
/// goes to MatPaper first; its answer goes into the lists.
@MainActor
@Observable
final class PaperStore {
    enum Status: Equatable {
        case idle
        case loading
        /// no network or MatPaper not reachable: the lists are the last state
        case offline(String)
        /// the key was revoked (Account → Connected apps) or the device signed in again elsewhere
        case signedOut
        case failed(String)
    }

    /// What is kept on the device.
    struct Snapshot: Codable {
        var me: PaperMe?
        var correspondents: [NameEntry] = []
        var types: [NameEntry] = []
        var tags: [NameEntry] = []
        var projects: [NameEntry] = []
        var storageLocations: [StorageLocation] = []
        var inbox: [PaperDocument] = []
        var ignored: [PaperDocument] = []
        var recent: [PaperDocument] = []
        var archiveTotal = 0
        var refreshed: Date?
    }

    /// How many of the newest documents are kept for the list offline.
    static let recentCount = 200

    var connection: Connection
    private(set) var snapshot: Snapshot
    private(set) var status = Status.idle
    private var refreshing: Task<Void, Never>?

    var me: PaperMe? { snapshot.me }
    var inbox: [PaperDocument] { snapshot.inbox }
    var ignored: [PaperDocument] { snapshot.ignored }
    var recent: [PaperDocument] { snapshot.recent }
    var correspondents: [NameEntry] { snapshot.correspondents }
    var types: [NameEntry] { snapshot.types }
    var tags: [NameEntry] { snapshot.tags }
    var projects: [NameEntry] { snapshot.projects }
    var storageLocations: [StorageLocation] { snapshot.storageLocations }
    var refreshed: Date? { snapshot.refreshed }

    var account: PaperAccount? { Connections.account(connection) }
    var api: PaperAPI? { account?.api }
    var isOffline: Bool { if case .offline = status { return true } else { return false } }
    var isSignedOut: Bool { status == .signedOut || account == nil }

    init(connection: Connection) {
        self.connection = connection
        snapshot = Self.read(connection.id) ?? Snapshot()
    }

    // MARK: - loading

    /// Everything anew from MatPaper (one refresh at a time; a second call waits for the running one).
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
        guard let api else {
            status = .signedOut
            return
        }

        status = .loading
        do {
            let me = try await api.me()
            ConnectionFeatures.save(me, for: connection.id)
            async let correspondents = api.names(.correspondents)
            async let types = api.names(.documentTypes)
            async let tags = api.names(.tags)
            async let projects = api.names(.projects)
            async let recent = api.documents(DocumentFilter(), web: me.has(.webView), page: 1, pageSize: Self.recentCount)
            async let inbox = api.documents(DocumentFilter(), review: "pending", web: me.has(.webView), page: 1, pageSize: 500)

            var next = snapshot
            next.me = me
            // the names are MatPaper's (feature `names`); an older MatPaper without them keeps what it had
            next.correspondents = (try? await correspondents) ?? snapshot.correspondents
            next.types = (try? await types) ?? snapshot.types
            next.tags = (try? await tags) ?? snapshot.tags
            next.projects = (try? await projects) ?? snapshot.projects
            if me.hasInbox {
                next.storageLocations = (try? await api.storageLocations()) ?? snapshot.storageLocations
            }
            let page = try await recent
            next.recent = page.items
            next.archiveTotal = page.total
            next.inbox = (try await inbox).items
            next.ignored = me.hasInbox
                ? ((try? await api.documents(DocumentFilter(), review: "ignored", web: me.has(.webView), page: 1, pageSize: 500).items) ?? [])
                : []
            next.refreshed = Date()
            snapshot = next
            status = .idle
            save()
            WidgetSummary.publish()
        } catch {
            fail(error)
        }
    }

    /// Only the inbox (after an upload, on returning to the inbox).
    func refreshInbox() async {
        guard let api, let me else {
            await refresh()
            return
        }

        do {
            snapshot.inbox = try await api.documents(DocumentFilter(), review: "pending", web: me.has(.webView), page: 1, pageSize: 500).items
            if me.hasInbox {
                snapshot.ignored = try await api.documents(DocumentFilter(), review: "ignored", web: me.has(.webView), page: 1, pageSize: 500).items
            }
            status = .idle
            save()
            WidgetSummary.publish()
        } catch {
            fail(error)
        }
    }

    func fail(_ error: Error) {
        if let failure = error as? MatAPIError, failure.needsSignIn {
            status = .signedOut
        } else if Self.isOffline(error) {
            status = .offline(error.localizedDescription)
        } else {
            status = .failed(error.localizedDescription)
        }
    }

    static func isOffline(_ error: Error) -> Bool {
        if let error = error as? URLError {
            return [.notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed,
                    .dataNotAllowed, .internationalRoamingOff, .secureConnectionFailed].contains(error.code)
        }
        if let failure = error as? MatAPIError {
            return failure.status == 502 || failure.status == 503 || failure.status == 504
        }
        return false
    }

    // MARK: - changes

    /// A document as MatPaper answered it: into every list it belongs to, out of the others.
    func take(_ document: PaperDocument) {
        // a document changed in the inbox keeps its place there (the review goes on with the one below it)
        let place = snapshot.inbox.firstIndex { $0.id == document.id }
        snapshot.inbox.removeAll { $0.id == document.id }
        snapshot.ignored.removeAll { $0.id == document.id }
        if document.deleted == true {
            snapshot.recent.removeAll { $0.id == document.id }
        } else if document.isPending {
            snapshot.inbox.insert(document, at: min(place ?? 0, snapshot.inbox.count))
            replaceInRecent(document)
        } else if document.isIgnored {
            snapshot.ignored.insert(document, at: 0)
            snapshot.recent.removeAll { $0.id == document.id }
        } else {
            if !replaceInRecent(document) {
                snapshot.recent.insert(document, at: 0)
            }
        }
        save()
        WidgetSummary.publish()
        changed &+= 1
    }

    /// Counts every change, so open lists of a filter load again.
    private(set) var changed = 0

    @discardableResult
    private func replaceInRecent(_ document: PaperDocument) -> Bool {
        guard let index = snapshot.recent.firstIndex(where: { $0.id == document.id }) else { return false }
        snapshot.recent[index] = document
        return true
    }

    /// A document of the inbox put at a place (an undo of the review puts it back where it stood).
    func moveInInbox(_ id: Int64, to place: Int) {
        guard let index = snapshot.inbox.firstIndex(where: { $0.id == id }) else { return }
        let document = snapshot.inbox.remove(at: index)
        snapshot.inbox.insert(document, at: min(max(place, 0), snapshot.inbox.count))
        save()
    }

    func dropped(_ id: Int64) {
        snapshot.inbox.removeAll { $0.id == id }
        snapshot.ignored.removeAll { $0.id == id }
        snapshot.recent.removeAll { $0.id == id }
        save()
        WidgetSummary.publish()
        changed &+= 1
    }

    func change(_ document: PaperDocument, _ change: DocumentChange) async throws -> PaperDocument {
        guard let api else { throw MatAPIError(status: 401, message: String(localized: "Sign in to this MatPaper again.")) }
        let answer = try await api.change(document.id, change)
        take(answer)
        if change.fields["createNames"] != nil {
            await refreshNames()
        }
        return answer
    }

    /// "Confirm" of the inbox: filed into the storage location (nil: the one it is meant for, else the default) with the fields of the change.
    func confirm(_ document: PaperDocument, _ change: DocumentChange = DocumentChange(), location: Int64?) async throws -> PaperDocument {
        var change = change
        change.set("review", .string("reviewed"))
        if let location {
            change.set("storageLocation", .int(location))
        }
        return try await self.change(document, change)
    }

    func ignore(_ document: PaperDocument) async throws {
        var change = DocumentChange()
        change.set("review", .string("ignored"))
        _ = try await self.change(document, change)
    }

    func backToInbox(_ document: PaperDocument) async throws {
        var change = DocumentChange()
        change.set("review", .string("pending"))
        _ = try await self.change(document, change)
    }

    func delete(_ document: PaperDocument, block: Bool) async throws {
        guard let api else { throw MatAPIError(status: 401, message: String(localized: "Sign in to this MatPaper again.")) }
        try await api.delete(document.id, block: block)
        dropped(document.id)
    }

    func restore(_ document: PaperDocument) async throws -> PaperDocument {
        guard let api else { throw MatAPIError(status: 401, message: String(localized: "Sign in to this MatPaper again.")) }
        let answer = try await api.restore(document.id)
        take(answer)
        return answer
    }

    func analyze(_ document: PaperDocument, overwrite: Bool) async throws -> PaperDocument {
        guard let api else { throw MatAPIError(status: 401, message: String(localized: "Sign in to this MatPaper again.")) }
        let answer = try await api.analyze(document.id, overwrite: overwrite)
        take(answer)
        return answer
    }

    func refreshNames() async {
        guard let api else { return }
        if let list = try? await api.names(.correspondents) { snapshot.correspondents = list }
        if let list = try? await api.names(.documentTypes) { snapshot.types = list }
        if let list = try? await api.names(.tags) { snapshot.tags = list }
        if let list = try? await api.names(.projects) { snapshot.projects = list }
        save()
    }

    /// The document as the lists have it (the inbox, the newest), for a link of a widget.
    func cached(_ id: Int64) -> PaperDocument? {
        inbox.first { $0.id == id } ?? recent.first { $0.id == id } ?? ignored.first { $0.id == id }
    }

    // MARK: - on the device

    private static func folder(_ id: String) -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = support.appendingPathComponent("MatPaper", isDirectory: true).appendingPathComponent(id, isDirectory: true)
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

    /// The connection was removed: what the device kept of it goes.
    func forget() {
        try? FileManager.default.removeItem(at: Self.folder(connection.id))
        FileCache.clear(connection: connection.id)
    }
}

/// A list of documents with a filter (the archive, the search): page by page from MatPaper; offline the newest the store kept, filtered on the device
/// as far as it can.
@MainActor
@Observable
final class DocumentQuery {
    let store: PaperStore
    let review: String
    var filter = DocumentFilter()
    private(set) var items: [PaperDocument] = []
    private(set) var total = 0
    private(set) var loading = false
    private(set) var error: String?
    private(set) var offline = false
    private var page = 0
    private var generation = 0

    init(store: PaperStore, review: String = "archive") {
        self.store = store
        self.review = review
        if review == "archive" {
            items = store.recent
            total = store.snapshot.archiveTotal
        }
    }

    var hasMore: Bool { !offline && items.count < total }

    func reload() async {
        generation += 1
        let mine = generation
        page = 0
        loading = true
        defer { if mine == generation { loading = false } }
        guard let api = store.api else {
            showOffline()
            return
        }

        do {
            let answer = try await api.documents(filter, review: review, web: store.me?.has(.webView) ?? true, page: 1, pageSize: 50)
            guard mine == generation else { return }
            items = answer.items
            total = answer.total
            page = 1
            error = nil
            offline = false
        } catch is CancellationError {
            return
        } catch let failure as URLError where failure.code == .cancelled {
            return
        } catch {
            guard mine == generation else { return }
            if PaperStore.isOffline(error) {
                showOffline()
            } else {
                store.fail(error)
                self.error = error.localizedDescription
            }
        }
    }

    func loadMore() async {
        guard hasMore, !loading, let api = store.api else { return }
        loading = true
        let mine = generation
        defer { loading = false }
        do {
            let answer = try await api.documents(filter, review: review, web: store.me?.has(.webView) ?? true, page: page + 1, pageSize: 50)
            guard mine == generation else { return }
            let known = Set(items.map(\.id))
            items.append(contentsOf: answer.items.filter { !known.contains($0.id) })
            total = answer.total
            page += 1
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Without MatPaper: the newest documents kept on the device, filtered here (text in the title, the correspondent, the type, a tag).
    private func showOffline() {
        offline = true
        error = nil
        guard review == "archive" else {
            items = []
            total = 0
            return
        }
        items = Self.filtered(store.recent, filter)
        total = items.count
    }

    nonisolated static func filtered(_ documents: [PaperDocument], _ filter: DocumentFilter) -> [PaperDocument] {
        let text = filter.text.trimmingCharacters(in: .whitespaces).lowercased()
        let label = ArchiveNumber.label(text)
        return documents.filter { document in
            if !text.isEmpty, label?.matches(document.archiveNumber) != true {
                let haystack = [document.title, document.correspondent?.name ?? "", document.documentType?.name ?? "",
                                document.archiveSerialNumber.map(String.init) ?? ""].joined(separator: " ").lowercased()
                if !text.split(separator: " ").allSatisfy({ haystack.contains($0) }) { return false }
            }
            if !filter.correspondents.isEmpty, !filter.correspondents.contains(where: { $0.id == document.correspondent?.id }) { return false }
            if let type = filter.type, document.documentType?.id != type.id { return false }
            if let project = filter.project, document.project?.id != project.id { return false }
            if !filter.tags.isEmpty {
                let ids = Set(document.tagList.map(\.id))
                let wanted = filter.tags.map(\.id)
                if filter.allTags ? !wanted.allSatisfy(ids.contains) : !wanted.contains(where: ids.contains) { return false }
            }
            if let from = filter.from, let day = document.day, day < Calendar.current.startOfDay(for: from) { return false }
            if let to = filter.to, let day = document.day, day >= Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: to))! { return false }
            return true
        }
    }
}
