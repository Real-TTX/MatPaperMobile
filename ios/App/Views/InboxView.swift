import MatKit
import SwiftUI

/// MatPaper's inbox: what waits to be confirmed (with MatPaper's suggestions on the page of each), and the ignored ones. A swipe confirms (into the
/// location it is meant for), ignores or deletes – as the inbox of the browser and ThixPaper do.
struct InboxView: View {
    let store: PaperStore
    @State private var showIgnored = false
    @State private var deleting: PaperDocument?
    @State private var error: String?

    private var me: PaperMe? { store.me }
    private var list: [PaperDocument] { showIgnored ? store.ignored : store.inbox }

    var body: some View {
        NavigationStack {
            List {
                StatusBanner(store: store)
                if me?.hasInbox == true {
                    Picker("Show", selection: $showIgnored) {
                        Text("Waiting (\(store.inbox.count))").tag(false)
                        Text("Ignored (\(store.ignored.count))").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .listRowSeparator(.hidden)
                    .accessibilityIdentifier("inboxFilter")
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
                ForEach(list) { document in
                    NavigationLink(value: document) {
                        DocumentRow(document: document, store: store)
                    }
                    .accessibilityIdentifier("inboxDocument")
                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                        if canFile(document) && document.isPending && !document.isReading {
                            Button {
                                run { _ = try await store.confirm(document, location: nil) }
                            } label: {
                                Label("Confirm", systemImage: "checkmark")
                            }
                            .tint(MatTheme.paperGreen)
                        }
                        if canFile(document) && document.isIgnored {
                            Button {
                                run { try await store.backToInbox(document) }
                            } label: {
                                Label("Back to the inbox", systemImage: "tray.and.arrow.down")
                            }
                            .tint(MatTheme.paperGreen)
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        if (me?.canDelete ?? false) && document.ownerActions {
                            // no destructive role: the list would take the row away before the question is answered
                            Button {
                                deleting = document
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                            .tint(.red)
                        }
                        if canFile(document) && document.isPending && me?.hasInbox == true {
                            Button {
                                run { try await store.ignore(document) }
                            } label: {
                                Label("Ignore", systemImage: "eye.slash")
                            }
                            .tint(.orange)
                        }
                    }
                }
            }
            .listStyle(.plain)
            .overlay {
                if list.isEmpty {
                    if showIgnored {
                        ContentUnavailableView("Nothing ignored", systemImage: "eye.slash")
                    } else {
                        ContentUnavailableView("The inbox is empty", systemImage: "tray",
                                               description: Text("Scanned letters and uploaded files wait here until you confirm them."))
                    }
                }
            }
            .navigationTitle(Text("Inbox"))
            .navigationDestination(for: PaperDocument.self) { document in
                DocumentView(document: document, store: store)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    ConnectionSwitcher()
                }
            }
            .refreshable { await store.refreshInbox() }
            .task { await store.refreshInbox() }
            .confirmationDialog(Text("Delete “\(deleting?.title ?? "")”?"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible) {
                if let document = deleting {
                    Button("Move to the bin", role: .destructive) { run { try await store.delete(document, block: false) } }
                    if me?.canBlock == true {
                        Button("Delete and block", role: .destructive) { run { try await store.delete(document, block: true) } }
                    }
                }
            } message: {
                Text(me?.canBlock == true
                     ? String(localized: "It goes into MatPaper's bin. “Delete and block” also keeps an import from bringing the same file in again.")
                     : String(localized: "It goes into MatPaper's bin."))
            }
        }
    }

    private func canFile(_ document: PaperDocument) -> Bool {
        (me?.canFile ?? false) && document.editable
    }

    private func run(_ action: @escaping () async throws -> Void) {
        error = nil
        Task {
            do {
                try await action()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
