import Foundation

/// The items on their way right now. Many looks at the queue run at the same time – each file added, the return to the app, a minute that passed – and each
/// sees it as it was a moment ago: only the one that gets hold of an item sends it.
final class UploadClaims: @unchecked Sendable {
    private let lock = NSLock()
    private var held: [String: UploadAttempt] = [:]

    /// False: somebody sends the item already.
    func take(_ attempt: UploadAttempt) -> Bool {
        lock.withLock {
            guard held[attempt.id] == nil else { return false }
            held[attempt.id] = attempt
            return true
        }
    }

    /// The attempt is over. The end of an older one lets nobody else at an item that is on its way again.
    func free(_ attempt: UploadAttempt) {
        lock.withLock {
            if held[attempt.id] == attempt { held[attempt.id] = nil }
        }
    }

    func holds(_ id: String) -> Bool { lock.withLock { held[id] != nil } }
}
