import MatKit
import SwiftUI

/// MatPaper on a wide screen (an iPad, its app in a large window), as Files and Mail on the iPad: a sidebar – Dokumente, Eingang, Scannen, Aufgaben
/// (an administrator), Einstellungen – and for the documents and the inbox three columns: the list and the document beside it. A document waiting in
/// the inbox opens the review there; "Review one by one" puts the sidebar and the list aside, so the review has the width: the file large on the left,
/// MatPaper's suggestions and the decisions beside it.
struct PaperSplitView: View {
    let store: PaperStore
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var sidebarWidth = SidebarWidth.usual
    @State private var documentID: Int64?
    @State private var choice = InboxChoice()
    @State private var columns = NavigationSplitViewVisibility.all
    @State private var width: CGFloat = 0

    /// The columns shown: held across (1100 points or more) the sidebar, the list and the document; upright the list and the document (the sidebar
    /// comes in by its button). iPadOS's own choice showed only the empty document across.
    private var standard: NavigationSplitViewVisibility {
        SidebarWidth.showsAll(in: width, isLarge: typeSize.isAccessibilitySize, scaled: sidebarWidth) ? .all : .doubleColumn
    }

    var body: some View {
        Group {
            if model.tab == .documents || model.tab == .inbox {
                NavigationSplitView(columnVisibility: $columns) {
                    sidebar
                } content: {
                    Group {
                        if model.tab == .inbox {
                            InboxView(store: store, selection: chosen, decided: { choice.decided($0, next: $1) }) { first in
                                choice.review(from: first)
                                withAnimation { columns = .detailOnly }
                            }
                        } else {
                            DocumentsView(store: store, selection: $documentID)
                        }
                    }
                    // iPadOS gives it 340 points: upright "Dokumente" was cut off between the button of the sidebar and the three of the list
                    .navigationSplitViewColumnWidth(min: 320, ideal: 360, max: 420)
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
                    case .tasks where store.me?.managesTasks == true: TasksView(store: store)
                    default: SettingsView()
                    }
                }
            }
        }
        .environment(\.isBesideSidebar, true)
        .onChange(of: model.tab) { _, _ in columns = standard }
        .onChange(of: typeSize) { if columns != .detailOnly { columns = standard } }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { new in
            width = new
            // the review one by one keeps the whole width
            if columns != .detailOnly { columns = standard }
        }
    }

    /// The row marked in the inbox.
    private var chosen: Binding<Int64?> {
        Binding(get: { choice.id }, set: { id in choice.choose(id, isWaiting: store.inbox.contains { $0.id == id }) })
    }

    private var sidebar: some View {
        PaperSidebar(inboxCount: store.total(of: .waiting), managesTasks: store.me?.managesTasks == true)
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
        if let start = choice.start {
            InboxReviewView(store: store, start: store.inbox.first { $0.id == start } ?? store.inbox.first) { choice.shows($0) }
                .id(choice.round)
                .environment(\.closeDocument) {
                    choice.close()
                    withAnimation { columns = standard }
                }
        } else if let id = choice.id, let document = store.ignored.first(where: { $0.id == id }) {
            DocumentView(document: document, store: store)
                .id(id)
                .environment(\.closeDocument) { choice.close() }
        } else {
            ContentUnavailableView("No document chosen", systemImage: "tray", description: Text("Choose a document in the list."))
                // the ignored one that was open went back into the inbox: marked there, a tap would not open it
                .onAppear { choice.close() }
        }
    }
}

/// How wide the sidebar is with the largest sizes of the text: iPadOS leaves it as it is, and "Einstellungen" was broken off in the middle of the word. Its text grows
/// up to the third of these sizes – 40 points –, for which that word has just enough room.
enum SidebarWidth {
    /// Grows with the text.
    static let usual: CGFloat = 165

    /// More than 390 points would leave the page beside it too little.
    static func points(scaled: CGFloat) -> CGFloat { min(390, max(320, scaled)) }

    /// Whether the sidebar, a list and a document have room beside each other.
    static func showsAll(in width: CGFloat, isLarge: Bool, scaled: CGFloat) -> Bool {
        isLarge ? width - points(scaled: scaled) >= 820 : width >= 1100
    }
}

private struct SidebarColumn: ViewModifier {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var width = SidebarWidth.usual

    func body(content: Content) -> some View {
        if typeSize.isAccessibilitySize {
            content.navigationSplitViewColumnWidth(SidebarWidth.points(scaled: width))
        } else {
            content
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
        .matSidebar(fill: MatTheme.paperGreen, symbols: MatTheme.paperGreenText)
        .modifier(SidebarColumn())
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        // never the name of a connection here: it is often the address of a server
        .navigationTitle(Text(verbatim: "MatPaper"))
        .toolbar {
            if model.connections.count > 1 {
                ToolbarItem(placement: .topBarLeading) {
                    ConnectionSwitcher()
                        .environment(\.isBesideSidebar, false)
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
        .environment(\.isBesideSidebar, true)
    }
}
