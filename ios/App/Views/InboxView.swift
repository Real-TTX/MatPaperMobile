import MatKit
import SwiftUI

/// MatPaper's inbox: what waits to be confirmed (with MatPaper's suggestions on the page of each), and the ignored ones. A swipe confirms (into the
/// location it is meant for), ignores or deletes – as the inbox of the browser and MatPaper Desktop do.
struct InboxView: View {
    let store: PaperStore
    /// The middle column of the iPad's split view: a tap chooses the document shown beside the list (a waiting one in the review); `reviewAll` is
    /// "Review one by one" there, `decided` hears of a document decided by a swipe and of the one that moved up into its place.
    var selection: Binding<Int64?>?
    var decided: ((Int64, Int64?) -> Void)?
    var reviewAll: ((Int64) -> Void)?
    @State private var showIgnored = false
    @State private var deleting: PaperDocument?
    @State private var blocking: PaperDocument?
    @State private var error: String?

    private var me: PaperMe? { store.me }
    private var pile: PaperStore.Pile { showIgnored ? .ignored : .waiting }
    private var list: [PaperDocument] { store.snapshot[pile].documents }
    private var state: ListState { ListState(count: store.total(of: pile), isKnown: store.refreshed != nil, status: store.status) }

    var body: some View {
        if let selection {
            decorated(List(selection: selection) { rows(selectable: true) }.chosenRowFill())
        } else {
            NavigationStack {
                decorated(List { rows(selectable: false) })
            }
        }
    }

    @ViewBuilder
    private func rows(selectable: Bool) -> some View {
                if !state.isProblem {
                    StatusBanner(store: store)
                        .tint(MatTheme.paperGreenText)
                }
                if me?.hasInbox == true {
                    Picker("Show", selection: $showIgnored) {
                        Text("Waiting (\(store.total(of: .waiting)))").tag(false)
                        Text("Ignored (\(store.total(of: .ignored)))").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .listRowSeparator(.hidden)
                    .accessibilityIdentifier("inboxFilter")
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
                                decide(document) { _ = try await store.confirm(document, location: nil) }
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
                        if canBlock(document) && document.ownerActions {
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
                            .accessibilityIdentifier("swipeDelete")
                        }
                        if canFile(document) && document.mayBeIgnored && me?.hasInbox == true {
                            Button {
                                decide(document) { try await store.ignore(document) }
                            } label: {
                                Label("Ignore", systemImage: "eye.slash")
                            }
                            .tint(.orange)
                        }
                    }
                }
                if store.snapshot[pile].more > 0 {
                    MoreDocuments(store: store, pile: pile)
                        .tint(MatTheme.paperGreenText)
                        .id(pile)
                }
    }

    private func decorated<Content: View>(_ content: Content) -> some View {
            content
            .listStyle(.plain)
            .overlay {
                ListPlaceholder(state: state, retry: { await store.refreshInbox() }) {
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
                    .matPushedPage()
            }
            .navigationDestination(for: InboxReviewRoute.self) { route in
                InboxReviewView(store: store, start: store.inbox.first { $0.id == route.id } ?? store.inbox.first)
                    .matPushedPage()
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
            .task(id: store.inbox.contains(where: \.isReading)) { await store.followInbox() }
            .actionError($error)
            .confirmationDialog(questionTitle, isPresented: Binding(get: { deleting != nil || blocking != nil },
                                                                   set: { if !$0 { deleting = nil; blocking = nil } }),
                                titleVisibility: .visible) {
                if let document = blocking {
                    Button("Delete and block", role: .destructive) { decide(document) { try await store.delete(document, block: true) } }
                        .accessibilityIdentifier("confirmBlock")
                } else if let document = deleting {
                    Button(DeleteText.button(document), role: .destructive) { decide(document) { try await store.delete(document, block: false) } }
                    if canBlock(document) {
                        Button("Delete and block", role: .destructive) { decide(document) { try await store.delete(document, block: true) } }
                    }
                }
            } message: {
                if let blocking {
                    Text(verbatim: DeleteText.blockQuestion(blocking))
                } else if let deleting {
                    Text(verbatim: DeleteText.question(deleting, canBlock: canBlock(deleting)))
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

    private func canBlock(_ document: PaperDocument) -> Bool {
        me?.mayBlock(document) ?? false
    }

    /// What the list does with a document that waits; the page beside the list hears of it.
    private func decide(_ document: PaperDocument, _ action: @escaping () async throws -> Void) {
        let place = store.inbox.firstIndex { $0.id == document.id }
        run {
            try await action()
            guard let place else { return }
            let left = store.inbox
            decided?(document.id, left.isEmpty ? nil : left[min(place, left.count - 1)].id)
        }
    }

    private func run(_ action: @escaping () async throws -> Void) {
        error = nil
        Task {
            do {
                try await action()
            } catch {
                store.noticeSignOut(error)
                self.error = ErrorText.of(error)
            }
        }
    }
}

/// The end of a list MatPaper has more of: the next documents come when somebody scrolls down to it.
private struct MoreDocuments: View {
    let store: PaperStore
    let pile: PaperStore.Pile
    @State private var error: String?

    var body: some View {
        Group {
            if let error {
                LoadFailure(message: error) { await load() }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        }
        .listRowSeparator(.hidden)
        // it may still be in sight with them
        .task(id: store.snapshot[pile].documents.count) { await load() }
    }

    private func load() async {
        error = nil
        do {
            try await store.loadMore(pile)
        } catch {
            store.noticeSignOut(error)
            self.error = ErrorText.of(error)
        }
    }
}
