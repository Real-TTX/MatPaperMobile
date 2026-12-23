import MatKit
import SwiftUI

/// Not connected: the welcome; else the tabs of the MatPaper shown.
struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        #if DEBUG
        if ProcessInfo.processInfo.environment["MATPAPER_WIDGET_GALLERY"] == "1" {
            WidgetGallery()
        } else if ProcessInfo.processInfo.environment["MATPAPER_NARROW"] == "1" {
            // the screenshots of a narrow window on the iPad (Slide Over, a third of the screen): XCUITest cannot make one
            content.environment(\.horizontalSizeClass, .compact)
        } else {
            content
        }
        #else
        content
        #endif
    }

    @ViewBuilder
    private var content: some View {
        if model.connections.isEmpty {
            WelcomeView()
        } else {
            main.modifier(LeftScanOffer())
                .modifier(ReconnectSheet())
        }
    }

    @ViewBuilder
    private var main: some View {
        if let library = model.currentLibrary {
            LibraryMainView(store: library)
                .id(ObjectIdentifier(library))
        } else if let store = model.current {
            // a new sign-in makes a new store: a page would go on with the old one, for which nobody is signed in
            MainView(store: store)
                .id(ObjectIdentifier(store))
        } else {
            ProgressView()
        }
    }
}

/// A scan that was begun and not uploaded when the app ended (iOS needed its memory, the battery was empty): asked about once per start. "Später" leaves it on
/// the page Scan.
struct LeftScanOffer: ViewModifier {
    @Environment(AppModel.self) private var model
    @State private var offered: ScanDraft?
    private static var hasAsked = false

    func body(content: Content) -> some View {
        content
            .task {
                guard !Self.hasAsked else { return }
                Self.hasAsked = true
                // opened by a widget or a link: that goes first, and the page Scan offers the scan as well
                try? await Task.sleep(nanoseconds: 500_000_000)
                await ScanDrafts.shared.refresh()
                guard model.tab == .documents, model.pendingRoute == nil else { return }
                offered = ScanDrafts.shared.left.first
            }
            .alert(Text("Continue the scan?"), isPresented: Binding(get: { offered != nil }, set: { if !$0 { offered = nil } }), presenting: offered) { draft in
                Button("Continue the scan") { model.route(.scanned(draft.id)) }
                Button("Discard \(draft.pages.count) pages", role: .destructive) { ScanDrafts.shared.discard(draft) }
                Button("Later", role: .cancel) {}
            } message: { draft in
                Text(verbatim: draft.facts + "\n") + Text("Not uploaded yet")
            }
    }
}

/// "Neu verbinden", from wherever it was asked: a server signs in through the browser again; a library on a NAS shows its page with the field for the new password.
struct ReconnectSheet: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        @Bindable var model = model
        content.sheet(item: $model.reconnecting) { connection in
            if connection.isNAS {
                NavigationStack {
                    ConnectionView(connectionID: connection.id)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { model.reconnecting = nil }
                                    .accessibilityIdentifier("reconnectDone")
                            }
                        }
                }
            } else {
                SignInView(server: connection.serverURL) { model.reconnecting = nil }
            }
        }
    }
}

/// The tabs: Documents · Inbox · Scan · Tasks (an administrator of a MatPaper with `tasks`) · Settings; on a wide screen (an iPad) the sidebar of
/// `PaperSplitView` instead.
struct MainView: View {
    @Environment(AppModel.self) private var model
    @WideLayout private var wide
    let store: PaperStore

    var body: some View {
        Group {
            if wide {
                PaperSplitView(store: store)
                    .task { await store.refresh() }
            } else {
                tabs
            }
        }
        // MatPaper took the right away while the page was open
        .onChange(of: store.me?.managesTasks) { model.leaveTasksIfGone() }
    }

    private var tabs: some View {
        @Bindable var model = model
        return TabView(selection: $model.tab) {
            DocumentsView(store: store)
                .tabItem { Label("Documents", systemImage: "doc.text") }
                .tag(MainTab.documents)
            InboxView(store: store)
                .tabItem { Label("Inbox", systemImage: "tray") }
                .badge(store.total(of: .waiting))
                .tag(MainTab.inbox)
            ScanView(connectionID: store.connection.id)
                .tabItem { Label("Scan", systemImage: "doc.viewfinder") }
                .tag(MainTab.scan)
            if store.me?.managesTasks == true {
                // MatPaper's imports and exports – for an administrator (MatPaper Desktop's page Aufgaben › In MatPaper)
                TasksView(store: store)
                    .tabItem { Label("Tasks", systemImage: "arrow.triangle.2.circlepath") }
                    .tag(MainTab.tasks)
            }
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(MainTab.settings)
        }
        .task { await store.refresh() }
    }
}

/// Offline, signed out or a failure of MatPaper: a line above the list (the list shows the last state).
struct StatusBanner: View {
    @Environment(AppModel.self) private var model
    let connection: Connection
    let status: PaperStore.Status
    let refreshed: Date?

    init(store: PaperStore) {
        (connection, status, refreshed) = (store.connection, store.status, store.refreshed)
    }

    init(store: NASStore) {
        (connection, status, refreshed) = (store.connection, store.status, store.refreshed)
    }

    var body: some View {
        switch status {
        case .offline:
            row(MatBanner(offlineText, symbol: "wifi.slash", kind: .note))
                .accessibilityIdentifier("offline")
        case .signedOut:
            row(MatBanner(String(localized: "Signed out."), symbol: "person.crop.circle.badge.exclamationmark", button: String(localized: "Connect again")) {
                model.reconnecting = connection
            })
            .accessibilityIdentifier("signedOut")
        case .failed(let message):
            row(MatBanner(message, symbol: "exclamationmark.triangle", kind: .problem))
                .accessibilityIdentifier("failed")
        default:
            EmptyView()
        }
    }

    private func row(_ banner: MatBanner) -> some View {
        banner
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }

    private var offlineText: String {
        if let refreshed {
            return String(localized: "Offline – as of \(refreshed.formatted(.relative(presentation: .named)))")
        }
        return String(localized: "Offline")
    }
}

/// A document in a list: its first page, title, correspondent and day, for whom it is, the tags, the amount.
struct DocumentRow: View {
    let document: PaperDocument
    let store: any DocumentSource
    /// "Im Eingang" – not in the inbox itself, where every row is.
    var marksInbox = true
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The largest sizes of the text take the whole width: the picture stands above it, and the amount below the title.
    private var isLarge: Bool { typeSize.isAccessibilitySize }

    var body: some View {
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        layout {
            ThumbnailView(document: document, store: store)
                .frame(width: 56, height: 76)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(document.title)
                        .font(.headline)
                        .lineLimit(isLarge ? 4 : 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !isLarge { amount }
                }
                if isLarge { amount }
                facts
                if let recipient = document.recipient {
                    Text("For \(recipient.name)")
                        .font(.caption)
                        .lineLimit(1)
                        .modifier(RowText(.secondary))
                }
                if !document.tagList.isEmpty {
                    TagChips(tags: document.tagList, limit: 3)
                }
                if document.isPending && marksInbox {
                    HStack(spacing: 4) {
                        Image(systemName: "tray")
                        Text("In the inbox")
                    }
                    .font(.caption)
                    .modifier(RowText(MatTheme.paperGreenText))
                }
                if document.isReading {
                    HStack(spacing: 4) {
                        Image(systemName: "text.viewfinder")
                        Text("Reading the text …")
                    }
                    .font(.caption)
                    .modifier(RowText(.secondary))
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var amount: some View {
        if let amount = Format.amount(document.invoice) {
            Text(amount)
                .font(.subheadline.monospacedDigit())
                .modifier(RowText(.secondary))
                .lineLimit(1)
        }
    }

    /// The correspondent and the day: a long name is cut, the day never.
    @ViewBuilder
    private var facts: some View {
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            if let name = document.correspondent?.name {
                Text(verbatim: name)
                    .lineLimit(1)
            }
            if let day = document.day {
                Text(verbatim: (document.correspondent == nil || isLarge ? "" : " · ") + Format.day(day))
                    .lineLimit(1)
                    .layoutPriority(1)
            }
        }
        .font(.subheadline)
        .modifier(RowText(.secondary))
    }
}

/// What stands in a row in a colour of its own, or paler than the title. On the green of the row chosen (the iPad) neither can be read: there it is white. A modifier,
/// for the row itself does not know that it is chosen – only what lies inside it.
private struct RowText: ViewModifier {
    @Environment(\.backgroundProminence) private var ground
    private let style: AnyShapeStyle

    init(_ style: some ShapeStyle) { self.style = AnyShapeStyle(style) }

    func body(content: Content) -> some View { content.foregroundStyle(ground == .increased ? AnyShapeStyle(.white) : style) }
}

/// The tags of a document as small coloured capsules: in a list in one line, on the page of a document (`wraps`) in as many as they need.
struct TagChips: View {
    let tags: [Named]
    var limit = 99
    var wraps = false
    @Environment(\.backgroundProminence) private var ground

    var body: some View {
        // on the green of the row chosen their own colours would not be seen: a darker shade of it
        let isChosen = ground == .increased
        let layout = wraps ? AnyLayout(FlowLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
        layout {
            ForEach(tags.prefix(limit)) { tag in
                Text(tag.name)
                    .lineLimit(1)
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(isChosen ? Color.black.opacity(0.22) : Format.color(tag.color).opacity(0.18), in: Capsule())
                    .foregroundStyle(isChosen ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            }
            if tags.count > limit {
                Text(verbatim: "+\(tags.count - limit)")
                    .font(.caption2)
                    .foregroundStyle(isChosen ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                    .fixedSize()
            }
        }
    }
}

extension View {
    /// Right behind a `List(selection:)` of documents: iOS fills the row chosen with the tint and writes on it in white, and the tint of the app is a light green in
    /// the dark appearance. What is no document in the list takes the usual tint back. The fill ends with the column: iPadOS 26 draws it on below the sidebar,
    /// whose glass showed it as a green patch behind other pages.
    func chosenRowFill() -> some View {
        tint(MatTheme.paperGreen)
            .clipShape(ColumnShape())
    }
}

/// As wide as its view and without an end above and below, where a list goes on under the bars.
private struct ColumnShape: Shape {
    func path(in rect: CGRect) -> Path { Path(rect.insetBy(dx: 0, dy: -4000)) }
}

enum Format {
    static func day(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .omitted)
    }

    /// A day with its time, as short as a row needs it: the year only when it is another one.
    static func moment(_ date: Date, now: Date = Date()) -> String {
        let style = Date.FormatStyle.dateTime.day(.twoDigits).month(.twoDigits).hour().minute()
        let isThisYear = Calendar.current.isDate(date, equalTo: now, toGranularity: .year)
        return date.formatted(isThisYear ? style : style.year(.twoDigits))
    }

    static func amount(_ invoice: InvoiceFacts?) -> String? {
        guard let gross = invoice?.gross else { return nil }
        return money(gross, currency: invoice?.currency)
    }

    static func money(_ value: Decimal, currency: String?) -> String {
        value.formatted(.currency(code: currency ?? "EUR"))
    }

    static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }

    /// `#rrggbb` of MatPaper; grey without one.
    static func color(_ hex: String?) -> Color {
        guard var text = hex?.trimmingCharacters(in: .whitespaces), text.hasPrefix("#") else { return .gray }
        text.removeFirst()
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return .gray }
        return Color(hex: value)
    }
}
