import MatKit
import SwiftUI

/// Where the review of the inbox starts: the document tapped.
struct InboxReviewRoute: Hashable {
    let id: Int64
}

/// What the page of a document does inside the review of the inbox: it says where it is ("2 of 7"), steps to the previous or next one, and hands
/// every decision (confirmed, ignored, deleted) to the review, which shows the next document at once.
struct InboxFlow {
    enum Outcome {
        case confirmed(PaperDocument)
        case ignored(PaperDocument)
        case deleted(PaperDocument, blocked: Bool)
    }

    let position: Int
    let count: Int
    let step: (Int) -> Void
    let done: (Outcome) -> Void
}

/// The review of the inbox (user 10.12.2026: "Wenn man eins abhakt, sollte das nächste kommen"): one document after the other with its first page,
/// MatPaper's filing and suggestions, and the decisions in a bar at the bottom – Übernehmen, Bearbeiten, Ignorieren, Löschen und sperren. A decision
/// shows the next document at once (with a line to undo it for a while); the last one leads to "Alles erledigt".
struct InboxReviewView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.closeDocument) private var closeDocument
    let store: PaperStore
    /// The document shown (the iPad's split view marks it in the list beside the review).
    var onShow: ((Int64?) -> Void)?
    @State private var shown: PaperDocument?
    @State private var place = 0
    @State private var forward = true
    @State private var notice: ReviewNotice?
    @State private var decisions = 0
    @State private var undoError: String?

    init(store: PaperStore, start: PaperDocument?, onShow: ((Int64?) -> Void)? = nil) {
        self.store = store
        self.onShow = onShow
        _shown = State(initialValue: start)
        _place = State(initialValue: start.flatMap { document in store.inbox.firstIndex { $0.id == document.id } } ?? 0)
    }

    private var position: Int {
        guard let shown, let index = store.inbox.firstIndex(where: { $0.id == shown.id }) else { return place + 1 }
        return index + 1
    }

    var body: some View {
        ZStack {
            if let shown {
                DocumentView(document: shown, store: store,
                             flow: InboxFlow(position: position, count: store.inbox.count, step: step, done: finished))
                    .id(shown.id)
                    .transition(.asymmetric(insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                                            removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity)))
            } else {
                ContentUnavailableView {
                    Label("All done", systemImage: "checkmark.circle")
                } description: {
                    Text("The inbox is empty.")
                } actions: {
                    Button("Show the inbox") { if let closeDocument { closeDocument() } else { dismiss() } }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("reviewDone")
                }
                .navigationTitle(Text("Inbox"))
                .navigationBarTitleDisplayMode(.inline)
            }
        }
        .overlay(alignment: .bottom) {
            if let notice {
                ReviewNoticeBar(notice: notice, undo: notice.undo == nil ? nil : { undo(notice) })
                    .padding(.horizontal, 16)
                    .padding(.bottom, 70)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .sensoryFeedback(.success, trigger: decisions)
        .onChange(of: shown?.id, initial: true) { _, id in onShow?(id) }
        .onChange(of: store.inbox.map(\.id)) { _, ids in
            // the place of the document shown, for the one that moves up after a decision
            if let shown, let index = ids.firstIndex(of: shown.id) { place = index }
        }
        .task(id: notice?.id) {
            // the line to undo stays a few seconds
            guard notice != nil else { return }
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation { notice = nil }
        }
        .alert(Text("Not undone"), isPresented: Binding(get: { undoError != nil }, set: { if !$0 { undoError = nil } })) {
            Button("OK") { undoError = nil }
        } message: {
            Text(verbatim: undoError ?? "")
        }
    }

    /// The previous or next document of the inbox.
    private func step(_ by: Int) {
        let list = store.inbox
        guard !list.isEmpty else { return }
        let index = (shown.flatMap { document in list.firstIndex { $0.id == document.id } } ?? place) + by
        guard list.indices.contains(index) else { return }
        forward = by > 0
        withAnimation(.snappy) {
            place = index
            shown = list[index]
        }
    }

    /// A decision was made: the next document (the one that moved up into its place), a line to undo it.
    private func finished(_ outcome: InboxFlow.Outcome) {
        let list = store.inbox
        let id: Int64
        switch outcome {
        case .confirmed(let document), .ignored(let document), .deleted(let document, _): id = document.id
        }
        let next = list.filter { $0.id != id }
        // where it stood: an undo puts it back there
        let decided = place
        forward = true
        decisions += 1
        withAnimation(.snappy) {
            if next.isEmpty {
                shown = nil
            } else {
                place = min(place, next.count - 1)
                shown = next[place]
            }
            notice = ReviewNotice(outcome, place: decided)
        }
    }

    private func undo(_ notice: ReviewNotice) {
        guard let undo = notice.undo else { return }
        withAnimation { self.notice = nil }
        Task {
            do {
                let back = try await undo(store)
                store.moveInInbox(back.id, to: notice.place)
                forward = false
                withAnimation(.snappy) {
                    shown = back
                    place = store.inbox.firstIndex { $0.id == back.id } ?? place
                }
            } catch {
                undoError = error.localizedDescription
            }
        }
    }
}

/// The line after a decision: what happened, and – for ignoring and deleting into the bin – a button to undo it.
struct ReviewNotice: Identifiable {
    let id = UUID()
    let text: String
    let symbol: String
    let undo: ((PaperStore) async throws -> PaperDocument)?
    /// The place in the inbox it had.
    let place: Int

    @MainActor
    init(_ outcome: InboxFlow.Outcome, place: Int) {
        self.place = place
        switch outcome {
        case .confirmed(let document):
            text = String(localized: "Confirmed: \(document.title)")
            symbol = "checkmark.circle.fill"
            undo = nil
        case .ignored(let document):
            text = String(localized: "Ignored: \(document.title)")
            symbol = "eye.slash"
            undo = { store in
                var change = DocumentChange()
                change.set("review", .string("pending"))
                return try await store.change(document, change)
            }
        case .deleted(let document, let blocked):
            text = blocked ? String(localized: "Deleted and blocked: \(document.title)") : String(localized: "Into the bin: \(document.title)")
            symbol = blocked ? "hand.raised.slash" : "trash"
            undo = blocked ? nil : { store in try await store.restore(document) }
        }
    }
}

struct ReviewNoticeBar: View {
    let notice: ReviewNotice
    let undo: (() -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: notice.symbol)
                .foregroundStyle(MatTheme.paperGreenText)
            Text(verbatim: notice.text)
                .font(.subheadline)
                .lineLimit(1)
            Spacer(minLength: 8)
            if let undo {
                Button("Undo", action: undo)
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("undo")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("reviewNotice")
    }
}
