import MatKit
import SwiftUI

/// One walk through the inbox, document by document: which one is shown, and what comes after a step or a decision. MatPaper hands a long inbox out in pages,
/// so the walk fetches the next one shortly before it gets there – and is done only when nothing waits in MatPaper either.
@MainActor
@Observable
final class InboxRound {
    /// So many documents before the end of what is here, the next page is fetched.
    private static let ahead = 20

    private let store: PaperStore
    private(set) var shown: PaperDocument?
    /// The place of the document shown; after a decision about it the next one moves up into it.
    private(set) var place: Int
    private(set) var isForward = true
    /// The line after a decision.
    var notice: ReviewNotice?
    /// Counts the decisions, each of them is felt.
    private(set) var decisions = 0
    /// MatPaper is asked for the next page, and the walk waits for it.
    private(set) var isFetching = false
    /// Why the next document could not be had.
    var problem: String?
    var undoError: String?

    init(store: PaperStore, start: PaperDocument?) {
        self.store = store
        shown = start
        place = start.flatMap { document in store.inbox.firstIndex { $0.id == document.id } } ?? 0
    }

    var count: Int { store.total(of: .waiting) }
    var position: Int { current + 1 }
    private var current: Int { shown.flatMap { shown in store.inbox.firstIndex { $0.id == shown.id } } ?? place }
    private var hasMore: Bool { count > store.inbox.count }

    /// The inbox has changed: the document shown may stand elsewhere in it.
    func follow() { place = current }

    /// The previous or the next document.
    func step(_ by: Int) {
        if by > 0, current + by >= store.inbox.count, hasMore {
            fetch(for: by)
        } else {
            go(by)
        }
    }

    private func go(_ by: Int) {
        let (list, index) = (store.inbox, current + by)
        guard list.indices.contains(index) else { return }
        isForward = by > 0
        withAnimation(.snappy) {
            place = index
            shown = list[index]
        }
        fetchAhead()
    }

    /// A decision was made: the next document (the one that moved up into its place), a line to undo it.
    func finished(_ outcome: InboxFlow.Outcome) {
        isForward = true
        decisions += 1
        withAnimation(.snappy) {
            // where it stood: an undo puts it back there
            notice = ReviewNotice(outcome, place: place)
            shown = nil
            showPlace()
        }
        if shown == nil, hasMore { fetch() } else { fetchAhead() }
    }

    /// The document at the place, behind the last one of all the one before it. Nothing while MatPaper has to be asked for it.
    private func showPlace() {
        let list = store.inbox
        if !list.indices.contains(place) {
            guard !hasMore, !list.isEmpty else { return }
            place = list.count - 1
        }
        shown = list[place]
    }

    /// The next page from MatPaper: with it comes the document a step leads to, or the one that moves up after a decision.
    func fetch(for step: Int = 0) {
        guard !isFetching else { return }
        isFetching = true
        problem = nil
        Task {
            defer { isFetching = false }
            do {
                try await store.loadMore(.waiting)
                if shown == nil {
                    withAnimation(.snappy) { showPlace() }
                } else if step != 0 {
                    go(step)
                }
            } catch {
                problem = ErrorText.of(error)
            }
        }
    }

    private func fetchAhead() {
        guard hasMore, place + Self.ahead >= store.inbox.count else { return }
        // without it the walk says so when it gets to the end
        Task { try? await store.loadMore(.waiting) }
    }

    func undo(_ notice: ReviewNotice) {
        guard let undo = notice.undo else { return }
        withAnimation { self.notice = nil }
        Task {
            do {
                let back = try await undo(store)
                store.moveInInbox(back.id, to: notice.place)
                isForward = false
                withAnimation(.snappy) {
                    shown = back
                    follow()
                }
            } catch {
                undoError = ErrorText.of(error)
            }
        }
    }
}
