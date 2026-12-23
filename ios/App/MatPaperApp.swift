import MatKit
import SwiftUI
import UIKit

@main
struct MatPaperApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.scenePhase) private var phase
    @State private var model = AppModel.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .tint(MatTheme.paperGreenText)
                .modifier(DebugAppearance())
                .onOpenURL { model.open($0) }
        }
        .onChange(of: phase) { _, phase in
            switch phase {
            case .active: model.becameActive()
            case .background: model.wentToBackground()
            default: break
            }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    /// The background session of the uploads woke the app: its events go to `UploadService`, which calls this when they are handled.
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
        if identifier == UploadService.sessionIdentifier {
            UploadService.shared.backgroundCompletion = completionHandler
            _ = UploadService.shared.session
        } else {
            completionHandler()
        }
    }
}

/// Where a link (a widget, the control, `matpaper://…`) leads.
enum AppRoute: Equatable {
    case tab(MainTab)
    case scan
    /// Pages taken elsewhere (the label scanner of the documents, switched to documents): their draft, to be uploaded on the page Scan.
    case scanned(String)
    case document(Int64)
}

enum MainTab: String, Hashable {
    case documents, inbox, scan, tasks, settings
}

/// The connections, the MatPaper shown with its store, the queue of uploads and where the links lead.
@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    private(set) var connections: [Connection] = []
    /// The connections are known. iOS may start the app before the iPhone was unlocked for the first time, and none can be read then (`Connections.read`): that is no
    /// reason to change what is chosen, what the widgets show or what is kept of them.
    private(set) var isLoaded = false
    private(set) var currentID: String?
    private(set) var stores: [String: PaperStore] = [:]
    private(set) var libraries: [String: NASStore] = [:]
    var tab: MainTab = .documents
    /// The connection the person connects again: its sheet lies over everything (`ReconnectSheet`), for the line that offers it goes with the next answer.
    var reconnecting: Connection?
    /// A route the views follow once (a widget opened the scanner).
    var pendingRoute: AppRoute?

    let uploads: UploadService

    var current: PaperStore? { currentID.flatMap { stores[$0] } }
    /// The library on a NAS shown (nil when a MatPaper is shown).
    var currentLibrary: NASStore? { currentID.flatMap { libraries[$0] } }
    /// The MatPaper shown no longer takes the key of this iPhone, or a library its password.
    var isSignedOut: Bool { currentID.map(state(of:)) == .signedOut }
    var currentConnection: Connection? { connections.first { $0.id == currentID } }

    /// A library of a connection: in the tests one whose share lies in the memory.
    private let makeLibrary: @MainActor (Connection) -> NASStore

    init(uploads: UploadService = .shared, library: @escaping @MainActor (Connection) -> NASStore = { NASStore(connection: $0) }) {
        self.uploads = uploads
        makeLibrary = library
        PaperAPI.forgetKeptAnswers()
        #if DEBUG
        FakeScan.forgetLists()
        #endif
        reload()
        uploads.onFinished = { [weak self] item in
            guard let self else { return }
            if let store = self.stores[item.connectionID] {
                Task { await store.refreshInbox() }
            } else if let library = self.libraries[item.connectionID] {
                Task { await library.refresh() }
            }
        }
        #if DEBUG
        FakeScan.startOver()
        #endif
        tidyUp()
        NotificationCenter.default.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.ensureLoaded() }
        }
    }

    /// What earlier starts of the app left behind: files the queue lost sight of, and what is kept of connections that are gone.
    private func tidyUp() {
        uploads.recover()
        guard isLoaded else { return }
        #if DEBUG
        // those of a test say nothing about what lies here
        if Connections.memory != nil { return }
        #endif
        Leftovers.clear(known: Set(connections.map(\.id)))
    }

    /// Reads the connections once more when they could not be read at the start: the iPhone was unlocked, or somebody opens the app.
    func ensureLoaded() {
        guard !isLoaded else { return }
        AppGroup.defaults.synchronize()
        reload()
        if isLoaded { tidyUp() }
    }

    /// The connections as they are stored (the app group), a store for each. While they cannot be read, what is known stays.
    func reload() {
        guard let kept = Connections.read() else { return }
        isLoaded = true
        connections = kept
        for connection in connections {
            if connection.isNAS {
                if libraries[connection.id] == nil { libraries[connection.id] = makeLibrary(connection) }
                libraries[connection.id]?.connection = connection
            } else {
                if stores[connection.id] == nil { stores[connection.id] = PaperStore(connection: connection) }
                stores[connection.id]?.connection = connection
            }
        }
        for id in stores.keys where !connections.contains(where: { $0.id == id && !$0.isNAS }) {
            stores[id] = nil
        }
        for id in libraries.keys where !connections.contains(where: { $0.id == id && $0.isNAS }) {
            libraries[id] = nil
        }
        if let id = Connections.currentID, connections.contains(where: { $0.id == id }) {
            currentID = id
        } else {
            currentID = connections.first?.id
            Connections.currentID = currentID
        }
        leaveTasksIfGone()
    }

    /// The tasks belong to an administrator of a MatPaper: another connection, or rights that are gone, and there is no such page any more.
    func leaveTasksIfGone() {
        if tab == .tasks, current?.me?.managesTasks != true { tab = .documents }
    }

    func select(_ id: String) {
        guard connections.contains(where: { $0.id == id }) else { return }
        currentID = id
        Connections.currentID = id
        leaveTasksIfGone()
        Task { await refreshCurrent() }
        WidgetSummary.publish()
    }

    /// A sign-in: a new connection, or the one of that server and account gets the new key.
    func connected(server: URL, token: String, accountName: String) {
        let existing = connections.first { connection in
            connection.serverURL.map { MatServer.same($0, server) } == true && (connection.accountName ?? "") == accountName
        }
        let connection = existing ?? Connection(id: UUID().uuidString.lowercased(), name: Connections.suggestedName(for: server),
                                                server: server.absoluteString, accountName: accountName)
        Connections.setToken(token, for: connection.id)
        Connections.put(connection)
        stores[connection.id] = nil
        reload()
        select(connection.id)
        uploads.connected(connection)
    }

    func rename(_ id: String, to name: String) {
        guard var connection = connections.first(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        connection.name = trimmed.isEmpty ? Connections.suggestedName(for: connection, library: libraries[id]?.libraryName) : trimmed
        Connections.put(connection)
        reload()
    }

    /// Forgets a connection. What still waits for it stays in the queue: it goes on when the same place is connected again, or the person sends it elsewhere.
    func remove(_ id: String) {
        if let connection = connections.first(where: { $0.id == id }) { Outbox.noteTarget(of: connection) }
        stores[id]?.forget()
        libraries[id]?.forget()
        Connections.remove(id)
        ConnectionFeatures.forget { $0 == id }
        reload()
        uploads.disconnected(id)
        Task { await refreshCurrent() }
        WidgetSummary.publish()
    }

    /// A library on a NAS: a new connection (with its password in the keychain), shown at once.
    func connectedLibrary(_ connection: Connection, password: String) {
        Connections.setPassword(password, for: connection.id)
        Connections.put(connection)
        libraries[connection.id] = nil
        reload()
        select(connection.id)
        uploads.connected(connection)
    }

    /// The new password of a library on a NAS. It is kept only once the NAS has taken it – a slip in it would replace the one that works –, and what was refused
    /// with the old one goes again.
    func changePassword(_ password: String, for id: String) async throws {
        guard let library = libraries[id] else { return }
        try await library.check(password)
        guard let connection = connections.first(where: { $0.id == id }) else { return }
        Connections.setPassword(password, for: id)
        // the one that is open was signed in with the old password
        await library.closeConnection()
        uploads.connected(connection)
        await library.refresh()
    }

    /// Asks one connection anew, shown or not.
    func refresh(_ id: String) async {
        await stores[id]?.refresh()
        await libraries[id]?.refresh()
    }

    func state(of id: String) -> ConnectionState { stores[id]?.state ?? libraries[id]?.state ?? .unknown }

    func refreshCurrent() async {
        if let library = currentLibrary {
            await library.refresh()
        } else {
            await current?.refresh()
        }
    }

    func becameActive() {
        ensureLoaded()
        uploads.resume()
        Task {
            await refreshCurrent()
            WidgetSummary.publish()
        }
    }

    func wentToBackground() {
        WidgetSummary.publish()
        let libraries = Array(libraries.values)
        guard !libraries.isEmpty else { return }
        Task {
            await BackgroundTime.with("The end of what runs on the NAS") {
                // all at once: the walk of one library ends while another one still writes
                let closing = libraries.map { library in Task { await library.closeConnection() } }
                for task in closing { await task.value }
            }
        }
    }

    /// `matpaper://scan`, `matpaper://inbox`, `matpaper://documents`, `matpaper://document/<id>?connection=<id>`.
    func open(_ url: URL) {
        guard url.scheme == "matpaper" else { return }
        // the link may come before the app is told that it is in front
        ensureLoaded()
        let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        if let connection = parts?.queryItems?.first(where: { $0.name == "connection" })?.value, connection != currentID {
            select(connection)
        }
        switch url.host() {
        case "scan": route(.scan)
        case "inbox": route(.tab(.inbox))
        case "documents": route(.tab(.documents))
        case "document":
            if let id = Int64(url.lastPathComponent) { route(.document(id)) }
        default: break
        }
    }

    func route(_ route: AppRoute) {
        switch route {
        case .tab(let tab):
            self.tab = tab
        case .scan, .scanned:
            tab = .scan
            pendingRoute = route
        case .document:
            tab = .documents
            pendingRoute = route
        }
    }
}

/// `MATPAPER_APPEARANCE=dark|light` (DEBUG, the screenshots): the appearance whatever the simulator is set to.
struct DebugAppearance: ViewModifier {
    func body(content: Content) -> some View {
        #if DEBUG
        switch ProcessInfo.processInfo.environment["MATPAPER_APPEARANCE"] {
        case "dark": content.preferredColorScheme(.dark)
        case "light": content.preferredColorScheme(.light)
        default: content
        }
        #else
        content
        #endif
    }
}
