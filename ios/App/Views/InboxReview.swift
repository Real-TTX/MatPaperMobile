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
    /// The next document comes from MatPaper: no further step until it is here.
    var isFetching = false
    let step: (Int) -> Void
    let done: (Outcome) -> Void
}

/// The review of the inbox (user 10.12.2026: "Wenn man eins abhakt, sollte das nächste kommen"): one document after the other with its first page,
/// MatPaper's filing and suggestions, and the decisions in a bar at the bottom – Übernehmen, Bearbeiten, Ignorieren, Löschen und sperren. A decision
/// shows the next document at once (with a line to undo it for a while); the last one leads to "Alles erledigt". What comes next is up to `InboxRound`.
struct InboxReviewView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.closeDocument) private var closeDocument
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    let store: PaperStore
    /// The document shown (the iPad's split view marks it in the list beside the review).
    var onShow: ((Int64?) -> Void)?
    @State private var round: InboxRound

    init(store: PaperStore, start: PaperDocument?, onShow: ((Int64?) -> Void)? = nil) {
        self.store = store
        self.onShow = onShow
        _round = State(initialValue: InboxRound(store: store, start: start))
    }

    var body: some View {
        ZStack {
            if let shown = round.shown {
                DocumentView(document: shown, store: store,
                             flow: InboxFlow(position: round.position, count: round.count, isFetching: round.isFetching, step: round.step, done: round.finished))
                    .id(shown.id)
                    .transition(reduceMotion ? .opacity : .asymmetric(insertion: .move(edge: round.isForward ? .trailing : .leading).combined(with: .opacity),
                                                                      removal: .move(edge: round.isForward ? .leading : .trailing).combined(with: .opacity)))
            } else {
                Group {
                    if round.isFetching {
                        ProgressView()
                    } else if round.count > 0 {
                        ContentUnavailableView {
                            Label("Not available", systemImage: "wifi.exclamationmark")
                        } description: {
                            Text(verbatim: round.problem ?? "")
                        } actions: {
                            Button("Try again") { round.fetch() }
                                .buttonStyle(.borderedProminent)
                                .tint(MatTheme.paperGreen)
                                .controlSize(.large)
                        }
                    } else {
                        ContentUnavailableView {
                            Label("All done", systemImage: "checkmark.circle")
                        } description: {
                            Text("The inbox is empty.")
                        } actions: {
                            Button("Show the inbox") { if let closeDocument { closeDocument() } else { dismiss() } }
                                .buttonStyle(.borderedProminent)
                                .tint(MatTheme.paperGreen)
                                .controlSize(.large)
                                .accessibilityIdentifier("reviewDone")
                        }
                    }
                }
                .navigationTitle(Text("Inbox"))
                .navigationBarTitleDisplayMode(.inline)
            }
        }
        .overlay(alignment: .bottom) {
            if let notice = round.notice {
                ReviewNoticeBar(notice: notice, undo: notice.undo == nil ? nil : { round.undo(notice) })
                    .padding(.horizontal, 16)
                    .padding(.bottom, 70)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .sensoryFeedback(.success, trigger: round.decisions)
        .onChange(of: round.shown?.id, initial: true) { _, id in onShow?(id) }
        .onChange(of: store.inbox.map(\.id)) { round.follow() }
        .task(id: round.notice?.id) {
            guard let notice = round.notice else { return }
            // the next document takes the attention of VoiceOver: what happened is said, and the line with "Undo" stays until the next decision – four seconds are too
            // short to find it
            if voiceOver {
                AccessibilityNotification.Announcement(notice.text).post()
                return
            }
            // the line to undo stays a few seconds
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation { round.notice = nil }
        }
        .alert(Text("Not undone"), isPresented: Binding(get: { round.undoError != nil }, set: { if !$0 { round.undoError = nil } })) {
            Button("OK") { round.undoError = nil }
        } message: {
            Text(verbatim: round.undoError ?? "")
        }
        // a step beyond the last document that is here; after a decision the page itself says it
        .alert(Text("Not available"), isPresented: Binding(get: { round.shown != nil && round.problem != nil }, set: { if !$0 { round.problem = nil } })) {
            Button("OK") { round.problem = nil }
        } message: {
            Text(verbatim: round.problem ?? "")
        }
    }
}

/// The line after a decision: what happened, and – for ignoring and for deleting into the trash – a button to undo it. A document that was never filed does not
/// go into the trash: its file is gone.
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
            if blocked {
                text = String(localized: "Deleted and blocked: \(document.title)")
            } else {
                text = document.losesFile ? String(localized: "Deleted: \(document.title)") : String(localized: "Into the trash: \(document.title)")
            }
            symbol = blocked ? "hand.raised.slash" : "trash"
            undo = blocked || document.losesFile ? nil : { store in try await store.restore(document) }
        }
    }
}

struct ReviewNoticeBar: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let notice: ReviewNotice
    let undo: (() -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: notice.symbol)
                .foregroundStyle(MatTheme.paperGreenText)
            Text(verbatim: notice.text)
                .font(.subheadline)
                .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                .padding(.vertical, 8)
            Spacer(minLength: 8)
            if let undo {
                Button(action: undo) {
                    Text("Undo")
                        .font(.subheadline.weight(.semibold))
                        .fixedSize()
                        .chipTarget()
                }
                .accessibilityIdentifier("undo")
            }
        }
        .frame(minHeight: 44)
        .padding(.horizontal, 16)
        // as the bar below it: with the largest letters the word of its button was broken
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
        .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("reviewNotice")
    }
}
