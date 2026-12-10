import AppIntents
import MatKit
import SwiftUI
import WidgetKit

@main
struct MatPaperWidgets: WidgetBundle {
    var body: some Widget {
        InboxWidget()
        ScanWidget()
        ScanControl()
    }
}

/// The summary the app wrote; refreshed every half hour (the app reloads the timelines whenever the inbox changes).
struct InboxProvider: TimelineProvider {
    func placeholder(in context: Context) -> InboxEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (InboxEntry) -> Void) {
        completion(context.isPreview ? .sample : entry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<InboxEntry>) -> Void) {
        completion(Timeline(entries: [entry()], policy: .after(Date().addingTimeInterval(30 * 60))))
    }

    private func entry() -> InboxEntry {
        InboxEntry(date: Date(), summary: InboxSummary.read() ?? .empty)
    }
}

struct InboxWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "info.schmoldt.matpaper.inbox", provider: InboxProvider()) { entry in
            InboxEntryView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Inbox")
        .description("How many documents wait in MatPaper's inbox.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct ScanProvider: TimelineProvider {
    func placeholder(in context: Context) -> InboxEntry { .sample }
    func getSnapshot(in context: Context, completion: @escaping (InboxEntry) -> Void) { completion(.sample) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<InboxEntry>) -> Void) {
        completion(Timeline(entries: [.sample], policy: .never))
    }
}

struct ScanWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "info.schmoldt.matpaper.scan", provider: ScanProvider()) { _ in
            ScanEntryView()
                .containerBackground(MatTheme.paperGreen, for: .widget)
        }
        .configurationDisplayName("Scan")
        .description("Opens the document camera: the scan goes into MatPaper's inbox.")
        .supportedFamilies([.systemSmall, .accessoryCircular])
    }
}

struct ScanControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "info.schmoldt.matpaper.control.scan") {
            ControlWidgetButton(action: OpenScanIntent()) {
                Label("Scan", systemImage: "doc.viewfinder")
            }
        }
        .displayName("Scan")
        .description("Opens MatPaper's document camera.")
    }
}
