import AppIntents
import MatKit
import SwiftUI
import WidgetKit

/// An entry of the widgets: the summary the app wrote.
struct InboxEntry: TimelineEntry {
    let date: Date
    let summary: InboxSummary

    static let sample = InboxEntry(date: Date(), summary: InboxSummary(connectionID: "sample", name: "MatPaper", inbox: 3,
                                                                       newest: [String(localized: "Electricity bill 2026"), String(localized: "Bakery receipt"),
                                                                                String(localized: "Delivery note")],
                                                                       waitingUploads: 0, signedOut: false, updated: Date()))
}

/// "Inbox": how many documents wait (the newest titles in the medium size); a tap opens the inbox. On the lock screen the number alone.
struct InboxEntryView: View {
    let entry: InboxEntry
    var forcedFamily: WidgetFamily?
    @Environment(\.widgetFamily) private var environmentFamily

    private var family: WidgetFamily { forcedFamily ?? environmentFamily }
    private var summary: InboxSummary { entry.summary }

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: "tray")
                        .font(.caption)
                    Text(verbatim: "\(summary.inbox)")
                        .font(.title3.bold())
                        .minimumScaleFactor(0.6)
                }
            }
            // "3" alone says nothing
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: countText))
            .widgetURL(WidgetLink.inbox)
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Label("Inbox", systemImage: "tray")
                    .font(.headline)
                Text(countText)
                    .font(.subheadline)
                if let first = summary.newest.first {
                    Text(verbatim: first)
                        .font(.caption)
                        .lineLimit(1)
                        .privacySensitive()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .widgetURL(WidgetLink.inbox)
        case .accessoryInline:
            Label(countText, systemImage: "tray")
                .widgetURL(WidgetLink.inbox)
        case .systemMedium:
            HStack(alignment: .top, spacing: 14) {
                small
                VStack(alignment: .leading, spacing: 6) {
                    if summary.newest.isEmpty {
                        Text("Nothing waits.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    // two documents may have the same title
                    ForEach(Array(summary.newest.enumerated()), id: \.offset) { _, title in
                        Label {
                            Text(verbatim: title).lineLimit(1)
                        } icon: {
                            Image(systemName: "doc.text")
                                .foregroundStyle(MatTheme.paperGreenText)
                        }
                        .font(.subheadline)
                        .privacySensitive()
                    }
                    Spacer(minLength: 0)
                    Link(destination: WidgetLink.scan) {
                        Label("Scan", systemImage: "doc.viewfinder")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(MatTheme.paperGreen, in: Capsule())
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .widgetURL(WidgetLink.inbox)
        default:
            small
                .widgetURL(WidgetLink.inbox)
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: "tray.full")
                    .foregroundStyle(MatTheme.paperGreenText)
                Spacer()
                if summary.waitingUploads > 0 {
                    Label("\(summary.waitingUploads)", systemImage: "arrow.up.circle")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            Text(verbatim: "\(summary.inbox)")
                .font(.system(size: 44, weight: .bold, design: .rounded))
                .minimumScaleFactor(0.5)
                .contentTransition(.numericText())
            Text(summary.isConnected ? String(localized: "in the inbox") : String(localized: "Not connected"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if summary.signedOut {
                Text("Signed out")
                    .font(.caption2)
                    .foregroundStyle(MatTheme.warningText)
            } else if let name = summary.name {
                Text(verbatim: name)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private var countText: String {
        summary.isConnected ? String(localized: "\(summary.inbox) in the inbox") : String(localized: "Not connected")
    }
}

/// "Scan": one tap opens the document camera of the app.
struct ScanEntryView: View {
    var forcedFamily: WidgetFamily?
    @Environment(\.widgetFamily) private var environmentFamily

    private var family: WidgetFamily { forcedFamily ?? environmentFamily }

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "doc.viewfinder")
                    .font(.title2)
            }
            .widgetURL(WidgetLink.scan)
            .accessibilityLabel(Text("Scan"))
        default:
            VStack(alignment: .leading) {
                Image(systemName: "doc.viewfinder")
                    .font(.system(size: 38, weight: .medium))
                Spacer(minLength: 0)
                Text("Scan")
                    .font(.title3.bold())
                Text("into the inbox")
                    .font(.subheadline)
                    .opacity(0.85)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .widgetURL(WidgetLink.scan)
        }
    }
}

/// Opens the document camera of the app (the control of iOS 18, Shortcuts).
struct OpenScanIntent: AppIntent {
    static var title: LocalizedStringResource = "Scan a document"
    static var description = IntentDescription("Opens MatPaper's document camera; the scan goes into the inbox.")
    static var openAppWhenRun = true

    init() {}

    func perform() async throws -> some IntentResult {
        #if !MATPAPER_WIDGETS
        await MainActor.run { AppModel.shared.route(.scan) }
        #endif
        return .result()
    }
}

#if DEBUG && !MATPAPER_WIDGETS
/// `MATPAPER_WIDGET_GALLERY=1` (DEBUG): the widgets drawn in their sizes with the real summary – the simulator cannot place widgets by script.
struct WidgetGallery: View {
    var body: some View {
        let entry = InboxEntry(date: Date(), summary: InboxSummary.read() ?? InboxEntry.sample.summary)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(verbatim: "Widgets").font(.title.bold())
                HStack(spacing: 16) {
                    tile(InboxEntryView(entry: entry, forcedFamily: .systemSmall), width: 170)
                    tile(ScanEntryView(forcedFamily: .systemSmall), width: 170, green: true)
                }
                tile(InboxEntryView(entry: entry, forcedFamily: .systemMedium), width: 356)
                HStack(spacing: 16) {
                    InboxEntryView(entry: entry, forcedFamily: .accessoryCircular)
                        .frame(width: 72, height: 72)
                    ScanEntryView(forcedFamily: .accessoryCircular)
                        .frame(width: 72, height: 72)
                    InboxEntryView(entry: entry, forcedFamily: .accessoryRectangular)
                        .frame(width: 170, height: 72)
                }
                .padding(14)
                .background(Color(white: 0.15), in: RoundedRectangle(cornerRadius: 20))
                .environment(\.colorScheme, .dark)
            }
            .padding()
        }
        .accessibilityIdentifier("widgetGallery")
    }

    private func tile(_ content: some View, width: CGFloat, green: Bool = false) -> some View {
        content
            .padding(16)
            .frame(width: width, height: 170)
            .background(green ? AnyShapeStyle(MatTheme.paperGreen) : AnyShapeStyle(Color(.secondarySystemGroupedBackground)),
                        in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
    }
}
#endif
