import MatKit
import SwiftUI

/// MatPaper's inbox: what waits to be confirmed (with MatPaper's suggestions on the page of each), and the ignored ones. A swipe confirms (into the
/// location it is meant for), ignores or deletes – as the inbox of the browser and ThixPaper do.
struct InboxView: View {
    let store: PaperStore
    /// The middle column of the iPad's split view: a tap chooses the document shown beside the list (a waiting one in the review); `reviewAll` is
    /// "Review one by one" there.
    var selection: Binding<Int64?>?
    var reviewAll: ((Int64) -> Void)?
    @State private var showIgnored = false
    @State private var deleting: PaperDocument?
    @State private var blocking: PaperDocument?
    @State private var error: String?

    private var me: PaperMe? { store.me }
    private var list: [PaperDocument] { showIgnored ? store.ignored : store.inbox }

    var body: some View {
        if let selection {
            decorated(List(selection: selection) { rows(selectable: true) })
        } else {
            NavigationStack {
                decorated(List { rows(selectable: false) })
            }
        }
    }

    @ViewBuilder
    private func rows(selectable: Bool) -> some View {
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
                    // a document waiting opens the review: after each decision the next one comes
                    Group {
                        if selectable {
                            DocumentRow(document: document, store: store, marksInbox: false)
                                .tag(document.id)
                        } else if document.isPending {
                            NavigationLink(value: InboxReviewRoute(id: document.id)) {
                                DocumentRow(document: document, store: store, marksInbox: false)
                            }
                        } else {
                            NavigationLink(value: document) {
                                DocumentRow(document: document, store: store, marksInbox: false)
                            }
                        }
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
                        // the most used action of the inbox: delete and block in one swipe (and one question)
                        if (me?.canBlock ?? false) && document.ownerActions {
                            Button {
                                blocking = document
                            } label: {
                                Label("Delete and block", systemImage: "hand.raised.slash")
                            }
                            .tint(.indigo)
                            .accessibilityIdentifier("swipeBlock")
                        }
                        if (me?.canDelete ?? false) && document.ownerActions {
                            // no destructive role: the list would take the row away before the question is answered
                            Button {
                                deleting = document
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                            .tint(.red)
                        }
                        if canFile(document) && document.mayBeIgnored && me?.hasInbox == true {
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

    private func decorated<Content: View>(_ content: Content) -> some View {
            content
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
            .navigationDestination(for: InboxReviewRoute.self) { route in
                InboxReviewView(store: store, start: store.inbox.first { $0.id == route.id } ?? store.inbox.first)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    ConnectionSwitcher()
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if !showIgnored, let first = store.inbox.first {
                        if let reviewAll {
                            Button {
                                reviewAll(first.id)
                            } label: {
                                Label("Review one by one", systemImage: "play.rectangle.on.rectangle")
                            }
                            .accessibilityIdentifier("reviewAll")
                        } else {
                            NavigationLink(value: InboxReviewRoute(id: first.id)) {
                                Label("Review one by one", systemImage: "play.rectangle.on.rectangle")
                            }
                            .accessibilityIdentifier("reviewAll")
                        }
                    }
                }
            }
            .refreshable { await store.refreshInbox() }
            .task { await store.refreshInbox() }
            .confirmationDialog(questionTitle, isPresented: Binding(get: { deleting != nil || blocking != nil },
                                                                   set: { if !$0 { deleting = nil; blocking = nil } }),
                                titleVisibility: .visible) {
                if let document = blocking {
                    Button("Delete and block", role: .destructive) { run { try await store.delete(document, block: true) } }
                        .accessibilityIdentifier("confirmBlock")
                } else if let document = deleting {
                    Button("Move to the bin", role: .destructive) { run { try await store.delete(document, block: false) } }
                    if me?.canBlock == true {
                        Button("Delete and block", role: .destructive) { run { try await store.delete(document, block: true) } }
                    }
                }
            } message: {
                if blocking != nil {
                    Text("It goes into MatPaper's bin, and an import or upload of the same file is left out from now on.")
                } else {
                    Text(me?.canBlock == true
                         ? String(localized: "It goes into MatPaper's bin. “Delete and block” also keeps an import from bringing the same file in again.")
                         : String(localized: "It goes into MatPaper's bin."))
                }
            }
    }

    private var questionTitle: String {
        if let blocking { return String(localized: "Delete and block “\(blocking.title)”?") }
        return String(localized: "Delete “\(deleting?.title ?? "")”?")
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
