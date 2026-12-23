import Foundation

/// Which document of the inbox lies open beside the list on the iPad, and which one the list marks – always the same one. A document waiting opens the review, which
/// goes on by itself from there; one that is ignored opens its page.
struct InboxChoice: Equatable {
    /// The one marked in the list.
    private(set) var id: Int64?
    /// Where the review began; nil: none is open.
    private(set) var start: Int64?
    /// Counts the reviews begun: each one is a page of its own, also when it begins where the last one did – that one may have gone on to another document.
    private(set) var round = 0

    /// Somebody chose a row of the list.
    mutating func choose(_ id: Int64?, isWaiting: Bool) {
        // the one that is open; put back into the inbox it opens anew, as a review
        guard id != self.id || isWaiting && start == nil else { return }
        self.id = id
        guard let id, isWaiting else {
            start = nil
            return
        }
        review(from: id)
    }

    /// "Review one by one", or a tap on a document that waits.
    mutating func review(from id: Int64) {
        self.id = id
        start = id
        round += 1
    }

    /// The review has gone on to this document; nil: to none, everything is decided.
    mutating func shows(_ id: Int64?) { self.id = id }

    /// This one was decided by a swipe in the list. Is it the one that lies open, the review goes on with `next`, which moved up into its place (nil: none is left):
    /// its buttons would be about a document that is gone.
    mutating func decided(_ id: Int64, next: Int64?) {
        guard id == self.id, start != nil else { return }
        guard let next else { return close() }
        review(from: next)
    }

    mutating func close() { (id, start) = (nil, nil) }
}
