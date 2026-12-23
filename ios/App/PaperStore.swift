import Foundation
import MatKit

/// One MatPaper: who the key is (`me`), its names, its storage locations, the inbox, the ignored documents and the newest documents of the archive –
/// kept on the device (`PaperShelf`), so the app opens with the last state and works offline. Every change goes to MatPaper first; its answer goes into the
/// lists, and no list MatPaper sent before that undoes it.
@MainActor
@Observable
final class PaperStore {
    enum Status: Equatable {
        case idle
        case loading
        /// no network or MatPaper not reachable: the lists are the last state
        case offline(String)
        /// the key was revoked (Account › Connected apps) or the device signed in again elsewhere
        case signedOut
        case failed(String)
    }

    /// The two lists of the inbox: what waits for a decision and what was ignored, by the `review` of MatPaper. It hands them out in pages, the newest first,
    /// and a storage search over an old archive puts thousands into them: the app has the first page, and the next one when somebody gets there (`loadMore`).
    enum Pile: String, CaseIterable, Sendable {
        case waiting = "pending"
        case ignored
    }

    /// What is kept on the device.
    struct Snapshot: Codable, Sendable {
        var me: PaperMe?
        var correspondents: [NameEntry] = []
        var types: [NameEntry] = []
        var tags: [NameEntry] = []
        var projects: [NameEntry] = []
        /// Nil: kept by an older version of this app.
        var recipients: [NameEntry]?
        var storageLocations: [StorageLocation] = []
        var inbox: [PaperDocument] = []
        var ignored: [PaperDocument] = []
        /// How many MatPaper has behind these; nil: kept by an older version of this app.
        var inboxMore: Int?
        var ignoredMore: Int?
        var recent: [PaperDocument] = []
        var archiveTotal = 0
        var refreshed: Date?

        subscript(pile: Pile) -> Loaded {
            get {
                switch pile {
                case .waiting: Loaded(documents: inbox, more: inboxMore ?? 0)
                case .ignored: Loaded(documents: ignored, more: ignoredMore ?? 0)
                }
            }
            set {
                switch pile {
                case .waiting: (inbox, inboxMore) = (newValue.documents, newValue.more)
                case .ignored: (ignored, ignoredMore) = (newValue.documents, newValue.more)
                }
            }
        }
    }

    /// The documents of a pile the app has, and how many MatPaper has behind them.
    struct Loaded: Sendable {
        var documents: [PaperDocument] = []
        var more = 0
        var total: Int { documents.count + more }

        /// The next page behind them; what is on it already – a decision or a new document moves everything – does not come twice.
        mutating func add(_ page: DocumentPage) {
            let known = Set(documents.map(\.id))
            documents += page.items.filter { !known.contains($0.id) }
            more = max(0, page.total - documents.count)
        }

        func first(_ count: Int) -> Loaded { Loaded(documents: Array(documents.prefix(count)), more: total - min(count, documents.count)) }
    }

    /// How many of the newest documents are kept for the list offline.
    static let recentCount = 200
    /// The most MatPaper hands out at once.
    nonisolated static let pageSize = 500

    var connection: Connection
    private(set) var snapshot: Snapshot
    private(set) var status = Status.idle
    /// The server has answered in this run of the app: `idle` alone is also the state before anybody asked.
    private(set) var isReached = false
    private(set) var pictureRound = 0
    /// The connection was removed: what still comes of it is kept nowhere.
    private(set) var isForgotten = false
    private var refreshing: Task<Void, Never>?
    @ObservationIgnored private var loadingMore: [Pile: Task<Void, Error>] = [:]
    private let pageSize: Int
    private let shelf: PaperShelf
    /// Counts the states given to the shelf.
    @ObservationIgnored private var saves = 0
    /// Counts every change of the lists, whoever made it (`current`).
    @ObservationIgnored private var revision = 0
    /// Public links somebody may have by now (`sheetEnded`).
    @ObservationIgnored private var handedOn: Set<Int64> = []
    /// In the tests: a MatPaper that is not behind the connection.
    private let otherAPI: PaperAPI?

    var me: PaperMe? { snapshot.me }
    /// What waits, as far as the app has it (`total(of:)` counts all of it).
    var inbox: [PaperDocument] { snapshot.inbox }
    var ignored: [PaperDocument] { snapshot.ignored }
    var recent: [PaperDocument] { snapshot.recent }
    var correspondents: [NameEntry] { snapshot.correspondents }
    var types: [NameEntry] { snapshot.types }
    var tags: [NameEntry] { snapshot.tags }
    var projects: [NameEntry] { snapshot.projects }
    /// The companies and persons of this MatPaper; empty when it has none, or knows no recipients yet: then nothing says anything about them.
    var recipients: [NameEntry] { snapshot.recipients ?? [] }
    var storageLocations: [StorageLocation] { snapshot.storageLocations }
    var refreshed: Date? { snapshot.refreshed }

    var account: PaperAccount? { Connections.account(connection) }
    var api: PaperAPI? { otherAPI ?? account?.api }
    var isOffline: Bool { if case .offline = status { return true } else { return false } }
    /// A key that cannot be read yet (`Connections.isLocked`) is none that is gone.
    var isSignedOut: Bool { status == .signedOut || api == nil && !Connections.isLocked(connection) }
    var state: ConnectionState { ConnectionState(status, isSignedOut: isSignedOut, isReached: isReached) }

    init(connection: Connection, api: PaperAPI? = nil, pageSize: Int = PaperStore.pageSize) {
        self.connection = connection
        self.pageSize = pageSize
        otherAPI = api
        let shelf = PaperShelf(connection.id)
        self.shelf = shelf
        snapshot = shelf.snapshot() ?? Snapshot()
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
            // nothing is known while the key cannot be read: the return to the app comes back here
            if isSignedOut { status = .signedOut }
            return
        }

        let before = status
        status = .loading
        do {
            let me = try await api.me()
            guard !isForgotten else { throw CancellationError() }
            ConnectionFeatures.save(me, for: connection.id)
            let lists = try await current {
                async let names = self.names(api, me)
                async let recent = api.documents(DocumentFilter(), web: me.has(.webView), page: 1, pageSize: Self.recentCount)
                async let piles = self.piles(api, me)
                return (names: await names, recent: try await recent, piles: try await piles)
            }

            // built once everything is there: what changed here meanwhile is in it
            var next = snapshot
            next.me = me
            if let lists {
                next.correspondents = lists.names.correspondents ?? next.correspondents
                next.types = lists.names.types ?? next.types
                next.tags = lists.names.tags ?? next.tags
                next.projects = lists.names.projects ?? next.projects
                next.recipients = me.has(.recipients) ? lists.names.recipients ?? next.recipients : []
                next.storageLocations = lists.names.locations ?? next.storageLocations
                next.recent = lists.recent.items
                next.archiveTotal = lists.recent.total
                lists.piles.forEach { next[$0] = $1 }
                revision += 1
            }
            next.refreshed = Date()
            snapshot = next
            ConnectionFeatures.save(recipients: recipients.map(\.named), for: connection.id)
            reached(after: before)
            save()
            WidgetSummary.publish()
        } catch {
            status = before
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
            try await readPiles(api, me)
            // a refresh of everything says itself when it is done
            if status != .loading { reached(after: status) }
        } catch {
            fail(error)
        }
    }

    private func readPiles(_ api: PaperAPI, _ me: PaperMe) async throws {
        guard let piles = try await current({ try await self.piles(api, me) }) else { return }
        piles.forEach { snapshot[$0] = $1 }
        pilesChanged()
    }

    /// How many documents of a pile MatPaper has, those included that are not here yet.
    func total(of pile: Pile) -> Int { snapshot[pile].total }

    /// The next documents of a pile, for whoever gets to the end of the ones that are here. One question at a time: a second caller waits for the answer to the
    /// first.
    func loadMore(_ pile: Pile) async throws {
        if let running = loadingMore[pile] { return try await running.value }
        let task = Task { try await readMore(pile) }
        loadingMore[pile] = task
        defer { loadingMore[pile] = nil }
        try await task.value
    }

    private func readMore(_ pile: Pile) async throws {
        guard let api, let me else { throw MatProblem.signedOut }
        let loaded = try await current { () -> Loaded in
            let known = self.snapshot[pile]
            let count = known.documents.count
            let page = try await self.page(count / self.pageSize + 1, of: pile, api, me)
            var loaded = known
            loaded.add(page)
            // a list MatPaper has changed meanwhile – somebody decides in the browser, a scan has arrived, or it is at a decision whose answer is still on its
            // way – does not go on behind what is here: one of its documents would be missing, and the review done without it
            return page.total == known.total && loaded.documents.count > count ? loaded : try await self.read(pile, count + 1, api, me)
        }
        guard let loaded else { return }
        snapshot[pile] = loaded
        pilesChanged()
    }

    private func pilesChanged() {
        revision += 1
        save()
        WidgetSummary.publish()
    }

    /// While the inbox is shown and MatPaper still reads a document in it: looks for the end of that.
    func followInbox(every pause: Duration = .seconds(5)) async {
        await Reading.follow(every: pause, while: { inbox.contains(where: \.isReading) }, refreshInbox)
    }

    /// MatPaper has read a document its page asked for: the lists show what it recognised. Only where they still wait for that – a decision made meanwhile counts.
    func finishedReading(_ document: PaperDocument) {
        guard !document.isReading, let kept = cached(document.id), kept.isReading, kept.review == document.review else { return }
        take(document)
    }

    /// The names of MatPaper and where it files; nil: an older MatPaper does not hand them out (feature `names`), the app keeps what it had.
    private func names(_ api: PaperAPI, _ me: PaperMe) async
        -> (correspondents: [NameEntry]?, types: [NameEntry]?, tags: [NameEntry]?, projects: [NameEntry]?, recipients: [NameEntry]?,
            locations: [StorageLocation]?) {
        async let correspondents = api.names(.correspondents)
        async let types = api.names(.documentTypes)
        async let tags = api.names(.tags)
        async let projects = api.names(.projects)
        async let recipients = me.has(.recipients) ? api.names(.recipients) : nil
        async let locations = me.hasInbox ? api.storageLocations() : nil
        return (try? await correspondents, try? await types, try? await tags, try? await projects, try? await recipients, try? await locations)
    }

    /// Both piles anew, as far as they were here: whoever has scrolled down does not lose the place. What was ignored is left out where MatPaper does not say
    /// it.
    private func piles(_ api: PaperAPI, _ me: PaperMe) async throws -> [Pile: Loaded] {
        async let waiting = read(.waiting, snapshot.inbox.count, api, me)
        async let ignored = me.hasInbox ? read(.ignored, snapshot.ignored.count, api, me) : Loaded()
        var piles = [Pile.waiting: try await waiting]
        piles[.ignored] = try? await ignored
        return piles
    }

    /// A pile from its beginning, page by page until so many documents are here.
    private func read(_ pile: Pile, _ count: Int, _ api: PaperAPI, _ me: PaperMe) async throws -> Loaded {
        var loaded = Loaded()
        var number = 0
        repeat {
            number += 1
            let page = try await self.page(number, of: pile, api, me)
            // changed between two pages: a document may stand on neither of them. The rest comes when somebody gets there.
            if number > 1, page.total != loaded.total || page.items.isEmpty { break }
            loaded.add(page)
        } while loaded.more > 0 && loaded.documents.count < count
        return loaded
    }

    private func page(_ number: Int, of pile: Pile, _ api: PaperAPI, _ me: PaperMe) async throws -> DocumentPage {
        try await api.documents(DocumentFilter(), review: pile.rawValue, web: me.has(.webView), page: number, pageSize: pageSize)
    }

    /// Lists of MatPaper that are not older than what the app shows. One that was on its way while somebody decided about a document would bring it back into the
    /// inbox: MatPaper is asked once more then. Nil when the decisions come faster than its answers – the lists of the app know them all.
    private func current<Lists>(_ ask: () async throws -> Lists) async throws -> Lists? {
        for _ in 1...3 {
            let asked = revision
            let lists = try await ask()
            if asked == revision { return lists }
        }
        return nil
    }

    private func reached(after before: Status) {
        status = .idle
        isReached = true
        // the pictures of the lists that could not be had while it was away
        if before != .idle { pictureRound += 1 }
    }

    func fail(_ error: Error) {
        // nil: the page was left, or the app – nothing is known that was not known before
        guard let message = ErrorText.of(error) else { return }
        if let failure = error as? MatAPIError, failure.needsSignIn {
            status = .signedOut
        } else if Self.isOffline(error) {
            status = .offline(message)
        } else {
            status = .failed(message)
        }
    }

    /// A page asked MatPaper for something of its own and says itself what went wrong. That the key of this iPhone is no longer taken concerns every page: each offers
    /// to connect again.
    func noticeSignOut(_ error: Error) {
        if (error as? MatAPIError)?.needsSignIn == true { fail(error) }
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
        revision += 1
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
        revision += 1
        let document = snapshot.inbox.remove(at: index)
        snapshot.inbox.insert(document, at: min(max(place, 0), snapshot.inbox.count))
        save()
    }

    func dropped(_ id: Int64) {
        revision += 1
        snapshot.inbox.removeAll { $0.id == id }
        snapshot.ignored.removeAll { $0.id == id }
        snapshot.recent.removeAll { $0.id == id }
        save()
        WidgetSummary.publish()
        changed &+= 1
    }

    func change(_ document: PaperDocument, _ change: DocumentChange) async throws -> PaperDocument {
        guard let api else { throw MatProblem.signedOut }
        let answer = try await api.change(document.id, change)
        take(answer)
        if change.fields["createNames"] != nil {
            await refreshNames()
        }
        return answer
    }

    /// "Confirm" of the inbox: filed into the storage location (nil: the one it is meant for, else the default) with the fields of the change. A file that lies
    /// in one already stays there as it is, unless `refile`: then MatPaper moves and names it as it does with an upload.
    func confirm(_ document: PaperDocument, _ change: DocumentChange = DocumentChange(), location: Int64? = nil,
                 refile: Bool = false) async throws -> PaperDocument {
        var change = change
        change.set("review", .string("reviewed"))
        // MatPaper takes the recipient as confirmed only when it is named: an app that does not show it confirms none. Without one nothing is said: MatPaper may have
        // recognised it meanwhile.
        if change.fields["recipient"] == nil, me?.has(.recipients) == true, let recipient = document.recipient {
            change.set("recipient", .int(recipient.id))
        }
        if document.isInPlace {
            change.set("filingMode", .string(refile ? "refile" : "keep"))
        }
        if let location, refile || !document.isInPlace {
            change.set("storageLocation", .int(location))
        }
        return try await self.change(document, change)
    }

    func ignore(_ document: PaperDocument) async throws {
        var change = DocumentChange()
        change.set("review", .string("ignored"))
        _ = try await self.change(document, change)
    }

    /// Another recipient (nil: none). MatPaper answers at once: while the document waits in the inbox it gives it the tags, the project and the storage location
    /// set up for this one, and takes back what the one before had brought.
    func setRecipient(_ id: Int64?, of document: PaperDocument) async throws -> PaperDocument {
        var change = DocumentChange()
        change.set("recipient", id.map(JSONValue.int) ?? .null)
        return try await self.change(document, change)
    }

    /// Whether a page of the document has a word about its recipient: with none set up there is nothing to say.
    func showsRecipient(of document: PaperDocument) -> Bool { !recipients.isEmpty || document.recipient != nil }

    func backToInbox(_ document: PaperDocument) async throws {
        var change = DocumentChange()
        change.set("review", .string("pending"))
        _ = try await self.change(document, change)
    }

    func delete(_ document: PaperDocument, block: Bool) async throws {
        guard let api else { throw MatProblem.signedOut }
        try await api.delete(document.id, block: block)
        dropped(document.id)
    }

    /// The document as MatPaper has it after it refused to file it: it had saved the fields of the change before that, and has made the names it was to make.
    /// Nil when it does not answer.
    func reread(_ document: PaperDocument, after change: DocumentChange) async -> PaperDocument? {
        guard let api, let fresh = try? await api.document(document.id) else { return nil }
        take(fresh)
        if change.fields["createNames"] != nil {
            await refreshNames()
        }
        return fresh
    }

    func restore(_ document: PaperDocument) async throws -> PaperDocument {
        guard let api else { throw MatProblem.signedOut }
        let answer = try await api.restore(document.id)
        take(answer)
        return answer
    }

    func analyze(_ document: PaperDocument, overwrite: Bool) async throws -> PaperDocument {
        guard let api else { throw MatProblem.signedOut }
        let answer = try await api.analyze(document.id, overwrite: overwrite)
        take(answer)
        return answer
    }

    /// Has a found file read that MatPaper has left alone (`isUnread`); its answer is reading already.
    func process(_ document: PaperDocument) async throws -> PaperDocument {
        guard let api else { throw MatProblem.signedOut }
        let answer = try await api.process(document.id)
        take(answer)
        return answer
    }

    /// The share sheet of a public link has ended. MatPaper makes the link before anybody has chosen where it goes: closed without a choice it is with nobody,
    /// and is withdrawn. Once something was chosen it stays, also when the sheet is closed later.
    func sheetEnded(of link: ShareLink, isChosen: Bool) {
        if isChosen { handedOn.insert(link.id) }
        guard !handedOn.contains(link.id), let api else { return }
        Task { try? await api.deleteShareLink(link.id) }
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

    private func save() {
        saves += 1
        var kept = snapshot
        // every decision writes it: of an inbox somebody has scrolled through the first page is enough
        Pile.allCases.forEach { kept[$0] = kept[$0].first(pageSize) }
        let (snapshot, number, shelf) = (kept, saves, shelf)
        Task.detached(priority: .utility) { await shelf.keep(snapshot, number: number) }
    }

    /// The connection was removed: what the device kept of it goes, and what is still on its way does not bring it back.
    func forget() {
        isForgotten = true
        refreshing?.cancel()
        Task { await shelf.clear() }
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
    /// Somebody has looked, with or without a result: only then "nothing there" is true.
    private var isAnswered = false
    /// Why the documents of the iPhone are shown.
    private var offlineReason = ""
    private var page = 0
    private var generation = 0
    /// The end of the list came in sight and asked for the next page, which is not here yet. It asks only once: when the list is read anew meanwhile, or that page
    /// did not come, the new list gets it by itself.
    @ObservationIgnored private var isMoreWanted = false

    init(store: PaperStore, review: String = "archive", filter: DocumentFilter = DocumentFilter()) {
        self.store = store
        self.review = review
        self.filter = filter
        if review == "archive" {
            items = filter == DocumentFilter() ? store.recent : Self.filtered(store.recent, filter)
            total = filter == DocumentFilter() ? store.snapshot.archiveTotal : items.count
        }
    }

    var hasMore: Bool { !offline && items.count < total }

    var state: ListState {
        guard items.isEmpty else { return .filled }
        if loading || !isAnswered { return .loading }
        if let error { return store.isSignedOut ? .signedOut : .failed(error) }
        // the iPhone has never had the documents of this server: what it keeps says nothing
        if offline, store.refreshed == nil { return store.isSignedOut ? .signedOut : .failed(offlineReason) }
        return .empty
    }

    /// Why the end of the list is not there; what goes wrong with the whole list stands above it (`StatusBanner`).
    var endError: String? { page > 0 && !items.isEmpty ? error : nil }

    /// After a failure: the page that did not come.
    func retry() async {
        if page > 0 { await loadMore() } else { await reload() }
    }

    func reload() async {
        generation += 1
        let mine = generation
        page = 0
        loading = true
        defer { if mine == generation { loading = false } }
        guard let api = store.api else {
            showOffline(MatProblem.unreachable)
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
            isAnswered = true
            if isMoreWanted {
                loading = false
                await loadMore()
            }
        } catch {
            // nil: the page was left, or another filter is asked for already
            guard mine == generation, let message = ErrorText.of(error) else { return }
            if PaperStore.isOffline(error) {
                showOffline(error)
            } else {
                store.fail(error)
                self.error = message
                isAnswered = true
            }
        }
    }

    func loadMore() async {
        isMoreWanted = hasMore
        guard hasMore, !loading, let api = store.api else { return }
        loading = true
        let mine = generation
        // a filter set meanwhile is loading on its own
        defer { if mine == generation { loading = false } }
        do {
            let answer = try await api.documents(filter, review: review, web: store.me?.has(.webView) ?? true, page: page + 1, pageSize: 50)
            guard mine == generation else { return }
            let known = Set(items.map(\.id))
            items.append(contentsOf: answer.items.filter { !known.contains($0.id) })
            total = answer.total
            page += 1
            error = nil
            isMoreWanted = false
        } catch {
            store.noticeSignOut(error)
            guard mine == generation, let message = ErrorText.of(error) else { return }
            self.error = message
        }
    }

    /// Without MatPaper: the newest documents kept on the device, filtered here (text in the title, the correspondent, the type, a tag).
    private func showOffline(_ reason: Error) {
        offline = true
        isAnswered = true
        offlineReason = ErrorText.of(reason) ?? ""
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
        let calendar = Calendar.current
        let first = filter.from.map(calendar.startOfDay(for:))
        let end = filter.to.flatMap { calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: $0)) }
        let recent = Date().addingTimeInterval(-30 * 24 * 60 * 60)
        return documents.filter { document in
            switch filter.part {
            case .inbox where !document.isPending: return false
            case .recent where (document.added.flatMap(ISODate.parse) ?? .distantPast) < recent: return false
            case .withAmount where document.invoice?.gross == nil: return false
            default: break
            }
            if !text.isEmpty, label?.matches(document.archiveNumber) != true {
                let haystack = [document.title, document.correspondent?.name ?? "", document.recipient?.name ?? "", document.documentType?.name ?? "",
                                document.archiveSerialNumber.map(String.init) ?? ""].joined(separator: " ").lowercased()
                if !text.split(separator: " ").allSatisfy({ haystack.contains($0) }) { return false }
            }
            if !filter.correspondents.isEmpty, !filter.correspondents.contains(where: { $0.id == document.correspondent?.id }) { return false }
            if !filter.recipients.isEmpty || filter.withoutRecipient {
                guard document.recipient.map({ recipient in filter.recipients.contains { $0.id == recipient.id } }) ?? filter.withoutRecipient else { return false }
            }
            if let type = filter.type, document.documentType?.id != type.id { return false }
            if let project = filter.project, document.project?.id != project.id { return false }
            if !filter.tags.isEmpty {
                let ids = Set(document.tagList.map(\.id))
                let wanted = filter.tags.map(\.id)
                if filter.allTags ? !wanted.allSatisfy(ids.contains) : !wanted.contains(where: ids.contains) { return false }
            }
            if first != nil || end != nil, let day = document.day {
                if let first, day < first { return false }
                if let end, day >= end { return false }
            }
            return true
        }
    }
}
