import Foundation

/// Who uses the one connection of a library next: one thing at a time, and first what the person asked for, then the pictures of the lists, then the texts for
/// the search. A caller that is cancelled while it waits – its row was scrolled away – never gets its turn.
@MainActor
final class NASLine {
    enum Turn: Int {
        case asked, picture, text
    }

    private struct Waiting {
        let number: Int
        let turn: Turn
        let go: CheckedContinuation<Void, Error>
    }

    private var isTaken = false
    private var waiting: [Waiting] = []
    private var last = 0

    /// Waits for the turn; whoever got it calls `leave` once done. Throws `CancellationError` when it never came.
    func enter(_ turn: Turn) async throws {
        try Task.checkCancellation()
        guard isTaken else {
            isTaken = true
            return
        }
        last += 1
        let number = last
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (go: CheckedContinuation<Void, Error>) in
                if Task.isCancelled {
                    // just now: the handler below has looked already and found nobody
                    go.resume(throwing: CancellationError())
                } else {
                    waiting.append(Waiting(number: number, turn: turn, go: go))
                }
            }
        } onCancel: {
            Task { @MainActor in self.sendAway { $0.number == number } }
        }
    }

    func leave() {
        guard let next = waiting.min(by: { ($0.turn.rawValue, $0.number) < ($1.turn.rawValue, $1.number) }) else {
            isTaken = false
            return
        }
        waiting.removeAll { $0.number == next.number }
        next.go.resume()
    }

    /// Nobody needs them any more: those that wait for this turn are sent away.
    func dismiss(_ turn: Turn) { sendAway { $0.turn == turn } }

    private func sendAway(_ isMeant: (Waiting) -> Bool) {
        let gone = waiting.filter(isMeant)
        waiting.removeAll(where: isMeant)
        for one in gone { one.go.resume(throwing: CancellationError()) }
    }
}
