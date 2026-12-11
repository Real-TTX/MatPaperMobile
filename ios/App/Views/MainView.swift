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
        } else if let library = model.currentLibrary {
            LibraryMainView(store: library)
                .id(library.connection.id)
        } else if let store = model.current {
            MainView(store: store)
                .id(store.connection.id)
        } else {
            ProgressView()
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
        if wide {
            PaperSplitView(store: store)
                .task { await store.refresh() }
        } else {
            tabs
        }
    }

    private var tabs: some View {
        @Bindable var model = model
        return TabView(selection: $model.tab) {
            DocumentsView(store: store)
                .tabItem { Label("Documents", systemImage: "doc.text") }
                .tag(MainTab.documents)
            InboxView(store: store)
                .tabItem { Label("Inbox", systemImage: "tray") }
                .badge(store.inbox.count)
                .tag(MainTab.inbox)
            ScanView(connectionID: store.connection.id)
                .tabItem { Label("Scan", systemImage: "doc.viewfinder") }
                .tag(MainTab.scan)
            if store.me?.managesTasks == true {
                // MatPaper's imports and exports – for an administrator (ThixPaper's page Aufgaben › In MatPaper)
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
    let status: PaperStore.Status
    let refreshed: Date?

    init(store: PaperStore) {
        status = store.status
        refreshed = store.refreshed
    }

    init(status: PaperStore.Status, refreshed: Date?) {
        self.status = status
        self.refreshed = refreshed
    }

    var body: some View {
        switch status {
        case .offline:
            Label(offlineText, systemImage: "wifi.slash")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("offline")
        case .signedOut:
            Button {
                model.tab = .settings
            } label: {
                Label("Signed out of this MatPaper – sign in again in the settings.", systemImage: "person.crop.circle.badge.exclamationmark")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .foregroundStyle(.red)
        default:
            EmptyView()
        }
    }

    private var offlineText: String {
        if let refreshed {
            return String(localized: "Offline – as of \(refreshed.formatted(.relative(presentation: .named)))")
        }
        return String(localized: "Offline")
    }
}

/// A document in a list: its first page, title, correspondent and day, the tags, the amount.
struct DocumentRow: View {
    let document: PaperDocument
    let store: any DocumentSource
    /// "Im Eingang" – not in the inbox itself, where every row is.
    var marksInbox = true

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ThumbnailView(document: document, store: store)
                .frame(width: 56, height: 76)
            VStack(alignment: .leading, spacing: 3) {
                Text(document.title)
                    .font(.headline)
                    .lineLimit(2)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if !document.tagList.isEmpty {
                    TagChips(tags: document.tagList, limit: 3)
                }
                if document.isPending && marksInbox {
                    HStack(spacing: 4) {
                        Image(systemName: "tray")
                        Text("In the inbox")
                    }
                    .font(.caption)
                    .foregroundStyle(MatTheme.paperGreenText)
                }
                if document.isReading {
                    HStack(spacing: 4) {
                        Image(systemName: "text.viewfinder")
                        Text("Reading the text …")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if let amount = Format.amount(document.invoice) {
                Text(amount)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var subtitle: String {
        [document.correspondent?.name, document.day.map(Format.day)].compactMap { $0 }.joined(separator: " · ")
    }
}

/// The tags of a document as small coloured capsules.
struct TagChips: View {
    let tags: [Named]
    var limit = 99

    var body: some View {
        HStack(spacing: 4) {
            ForEach(tags.prefix(limit)) { tag in
                Text(tag.name)
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Format.color(tag.color).opacity(0.18), in: Capsule())
                    .foregroundStyle(.primary)
            }
            if tags.count > limit {
                Text(verbatim: "+\(tags.count - limit)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

enum Format {
    static func day(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .omitted)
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
