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
    private(set) var currentID: String?
    private(set) var stores: [String: PaperStore] = [:]
    private(set) var libraries: [String: NASStore] = [:]
    var tab: MainTab = .documents
    /// A route the views follow once (a widget opened the scanner).
    var pendingRoute: AppRoute?

    let uploads = UploadService.shared

    var current: PaperStore? { currentID.flatMap { stores[$0] } }
    /// The library on a NAS shown (nil when a MatPaper is shown).
    var currentLibrary: NASStore? { currentID.flatMap { libraries[$0] } }
    var currentConnection: Connection? { connections.first { $0.id == currentID } }

    private init() {
        reload()
        uploads.onFinished = { [weak self] item in
            guard let self else { return }
            if let store = self.stores[item.connectionID] {
                Task { await store.refreshInbox() }
            } else if let library = self.libraries[item.connectionID] {
                Task { await library.refresh() }
            }
        }
    }

    /// The connections as they are stored (the app group), a store for each.
    func reload() {
        connections = Connections.all()
        for connection in connections {
            if connection.isNAS {
                if libraries[connection.id] == nil { libraries[connection.id] = NASStore(connection: connection) }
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
    }

    func select(_ id: String) {
        guard connections.contains(where: { $0.id == id }) else { return }
        currentID = id
        Connections.currentID = id
        Task { await refreshCurrent() }
        WidgetSummary.publish()
    }

    /// A sign-in: a new connection, or the one of that server and account gets the new key.
    func connected(server: URL, token: String, accountName: String) {
        let existing = connections.first { $0.serverURL == server && ($0.accountName ?? "") == accountName }
        let connection = existing ?? Connection(id: UUID().uuidString.lowercased(), name: Connections.suggestedName(for: server),
                                                server: server.absoluteString, accountName: accountName)
        Connections.setToken(token, for: connection.id)
        Connections.put(connection)
        stores[connection.id] = nil
        reload()
        select(connection.id)
    }

    func rename(_ id: String, to name: String) {
        guard var connection = connections.first(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        connection.name = trimmed.isEmpty ? Connections.suggestedName(for: connection.serverURL ?? URL(string: "https://matpaper")!) : trimmed
        Connections.put(connection)
        reload()
    }

    func remove(_ id: String) {
        stores[id]?.forget()
        libraries[id]?.forget()
        Connections.remove(id)
        reload()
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
    }

    func refreshCurrent() async {
        if let library = currentLibrary {
            await library.refresh()
        } else {
            await current?.refresh()
        }
    }

    func becameActive() {
        uploads.resume()
        Task {
            await refreshCurrent()
            WidgetSummary.publish()
        }
    }

    func wentToBackground() {
        WidgetSummary.publish()
        libraries.values.forEach { $0.closeConnection() }
    }

    /// `matpaper://scan`, `matpaper://inbox`, `matpaper://documents`, `matpaper://document/<id>?connection=<id>`.
    func open(_ url: URL) {
        guard url.scheme == "matpaper" else { return }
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
        case .scan:
            tab = .scan
            pendingRoute = .scan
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
