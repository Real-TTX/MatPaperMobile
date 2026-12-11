import MatKit
import SwiftUI

/// MatPaper on a wide screen (an iPad, its app in a large window), as Files and Mail on the iPad: a sidebar – Dokumente, Eingang, Scannen, Aufgaben
/// (an administrator), Einstellungen – and for the documents and the inbox three columns: the list and the document beside it. A document waiting in
/// the inbox opens the review there; "Review one by one" puts the sidebar and the list aside, so the review has the width: the file large on the left,
/// MatPaper's suggestions and the decisions beside it.
struct PaperSplitView: View {
    let store: PaperStore
    @Environment(AppModel.self) private var model
    @State private var documentID: Int64?
    @State private var inboxID: Int64?
    /// The document the review started at (its page is made anew only when another one is chosen in the list).
    @State private var reviewStart: Int64?
    /// The document the review shows now (marked in the list).
    @State private var reviewShown: Int64?
    @State private var columns = NavigationSplitViewVisibility.all
    @State private var width: CGFloat = 0

    /// The columns shown: held across (1100 points or more) the sidebar, the list and the document; upright the list and the document (the sidebar
    /// comes in by its button). iPadOS's own choice showed only the empty document across.
    private var standard: NavigationSplitViewVisibility {
        width >= 1100 ? .all : .doubleColumn
    }

    var body: some View {
        Group {
            if model.tab == .documents || model.tab == .inbox {
                NavigationSplitView(columnVisibility: $columns) {
                    sidebar
                } content: {
                    if model.tab == .inbox {
                        InboxView(store: store, selection: $inboxID) { first in
                            inboxID = first
                            reviewStart = first
                            withAnimation { columns = .detailOnly }
                        }
                    } else {
                        DocumentsView(store: store, selection: $documentID)
                    }
                } detail: {
                    NavigationStack {
                        if model.tab == .inbox {
                            inboxDetail
                        } else {
                            documentDetail
                        }
                    }
                }
            } else {
                NavigationSplitView {
                    sidebar
                } detail: {
                    switch model.tab {
                    case .scan: ScanView(connectionID: store.connection.id)
                    case .tasks: TasksView(store: store)
                    default: SettingsView()
                    }
                }
            }
        }
        .onChange(of: inboxID) { _, id in
            // a document chosen in the list (not the one the review moved on to): a waiting one starts the review there, an ignored one its page
            guard id != reviewShown else { return }
            reviewStart = id.flatMap { id in store.inbox.contains { $0.id == id } ? id : nil }
        }
        .onChange(of: model.tab) { _, _ in columns = standard }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { new in
            width = new
            // the review one by one keeps the whole width
            if columns != .detailOnly { columns = standard }
        }
    }

    private var sidebar: some View {
        PaperSidebar(inboxCount: store.inbox.count, managesTasks: store.me?.managesTasks == true)
    }

    @ViewBuilder
    private var documentDetail: some View {
        if let documentID {
            DocumentLoader(id: documentID, store: store)
                .id(documentID)
                .environment(\.closeDocument) { self.documentID = nil }
        } else {
            ContentUnavailableView("No document chosen", systemImage: "doc.text", description: Text("Choose a document in the list."))
        }
    }

    @ViewBuilder
    private var inboxDetail: some View {
        if let reviewStart {
            InboxReviewView(store: store, start: store.inbox.first { $0.id == reviewStart } ?? store.inbox.first) { shown in
                reviewShown = shown
                if let shown { inboxID = shown }
            }
            .id(reviewStart)
            .environment(\.closeDocument) {
                inboxID = nil
                self.reviewStart = nil
                withAnimation { columns = standard }
            }
        } else if let inboxID, let document = store.ignored.first(where: { $0.id == inboxID }) {
            DocumentView(document: document, store: store)
                .id(inboxID)
                .environment(\.closeDocument) { self.inboxID = nil }
        } else {
            ContentUnavailableView("No document chosen", systemImage: "tray", description: Text("Choose a document in the list."))
        }
    }
}

/// The pages of MatPaper (and of a library on a NAS): the tabs of the phone as the rows of a sidebar.
struct PaperSidebar: View {
    @Environment(AppModel.self) private var model
    let inboxCount: Int
    var managesTasks = false

    var body: some View {
        @Bindable var model = model
        List(selection: Binding<MainTab?>(get: { model.tab }, set: { if let tab = $0 { model.tab = tab } })) {
            Section {
                row("Documents", "doc.text", .documents)
                row("Inbox", "tray", .inbox, badge: inboxCount)
                row("Scan", "doc.viewfinder", .scan)
                if managesTasks {
                    row("Tasks", "arrow.triangle.2.circlepath", .tasks)
                }
            }
            Section {
                row("Settings", "gearshape", .settings)
            }
        }
        // never the name of a connection here: it is often the address of a server
        .navigationTitle(Text(verbatim: "MatPaper"))
        .toolbar {
            if model.connections.count > 1 {
                ToolbarItem(placement: .topBarLeading) {
                    ConnectionSwitcher()
                }
            }
        }
    }

    /// A row: the badge before the tag – a tag inside a badge is no longer the row's, and the row cannot be chosen.
    private func row(_ title: LocalizedStringKey, _ symbol: String, _ tab: MainTab, badge: Int = 0) -> some View {
        Label(title, systemImage: symbol)
            .badge(badge)
            .tag(tab)
            .accessibilityIdentifier("sidebar.\(tab.rawValue)")
    }
}

/// A library on a NAS on a wide screen: the same sidebar beside its pages (each with its own stack: a document is pushed beside the sidebar).
struct LibrarySplitView: View {
    let store: NASStore
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationSplitView {
            PaperSidebar(inboxCount: store.inbox.count)
        } detail: {
            switch model.tab {
            case .inbox: LibraryInboxView(store: store)
            case .scan: ScanView(connectionID: store.connection.id)
            case .settings: SettingsView()
            default: LibraryDocumentsView(store: store)
            }
        }
    }
}
