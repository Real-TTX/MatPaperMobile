import Foundation

/// One attempt to send an item of the queue. An upload may still answer after the item was sent elsewhere or begun anew: only the answer to its last attempt
/// says something about it.
struct UploadAttempt: Hashable, Sendable {
    let id: String
    /// `OutboxItem.attempts` once it has begun; nil for one an older version of this app handed to the background session.
    let number: Int?

    /// The attempt an item is in (or was in last).
    init(of item: OutboxItem) {
        id = item.id
        number = item.attempts
    }

    /// The next one of an item.
    init(after item: OutboxItem) {
        id = item.id
        number = item.attempts + 1
    }

    /// Of a task of the background session, which keeps nothing but a text: `<id>#<number>`.
    init?(_ description: String?) {
        let parts = (description ?? "").split(separator: "#", maxSplits: 1).map(String.init)
        guard let id = parts.first else { return nil }
        self.id = id
        number = parts.count > 1 ? Int(parts[1]) : nil
    }

    var description: String { number.map { "\(id)#\($0)" } ?? id }

    func isLast(of item: OutboxItem) -> Bool { id == item.id && (number == nil || number == item.attempts) }
}
