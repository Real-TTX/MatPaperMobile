import Foundation
import MatKit

/// The document a page shows, as MatPaper has it: read when the page opens, and again while MatPaper still reads its text – what it recognises and suggests
/// comes to the page by itself.
@MainActor
@Observable
final class ShownDocument {
    private let store: PaperStore
    private let pause: Duration
    var document: PaperDocument
    private(set) var suggestions: Suggestions?
    /// What the fields of a document that waits were recognised by.
    private(set) var reasons: DocumentReasons
    /// The document before a suggestion was taken: a second tap on a taken suggestion puts its field back to this.
    private(set) var original: PaperDocument
    /// The page is in sight. What it has begun goes on without it, but nobody waits for the result any more.
    @ObservationIgnored var isOpen = true

    /// `pause`: how long MatPaper is left alone while it reads.
    init(_ document: PaperDocument, store: PaperStore, pause: Duration = .seconds(3)) {
        self.store = store
        self.pause = pause
        self.document = document
        original = document
        reasons = DocumentReasons(nil, about: document)
    }

    /// The document and MatPaper's suggestions, taken over together: the end of the reading ends the task that asks for it (`follow`), and with a document alone
    /// the suggestions would never come.
    func reload() async {
        guard let api = store.api else { return }
        for _ in 1...3 {
            let shown = document
            guard let fresh = try? await api.document(shown.id) else { return }
            var suggestions = suggestions
            var reasons = fresh.isPending ? reasons : DocumentReasons(nil, about: fresh)
            // while it reads there are none yet
            if fresh.isPending, !fresh.isReading, store.me?.hasInbox == true, let read = try? await api.suggestions(fresh.id) {
                suggestions = read
                reasons = DocumentReasons(read.reasons, about: fresh)
            }
            guard !Task.isCancelled else { return }
            // changed on this page meanwhile, a suggestion taken: this answer is older than that
            guard document == shown else { continue }
            let isUntouched = document.correspondent?.id == original.correspondent?.id && document.archiveNumber == original.archiveNumber
            document = fresh
            self.suggestions = suggestions
            self.reasons = reasons
            if isUntouched { original = fresh }
            store.finishedReading(fresh)
            return
        }
    }

    /// A public link of the document for the share sheet. MatPaper makes it before anybody has seen that sheet: when the page is closed meanwhile it would be with
    /// nobody and still open to everybody, so it is withdrawn at once. Nil: that happened.
    func publicLink(until end: Date?) async throws -> Sharing? {
        guard let api = store.api else { throw MatProblem.signedOut }
        let link = try await api.createShareLink(document.id, expires: end)
        guard isOpen, let url = URL(string: link.url) else {
            store.sheetEnded(of: link, isChosen: false)
            if isOpen { throw MatProblem.otherService }
            return nil
        }
        return Sharing(items: [url], link: link)
    }

    /// While MatPaper reads the document: looks for the end of it.
    func follow() async {
        await Reading.follow(every: pause, while: { document.isReading }, reload)
    }
}

/// Asks MatPaper again and again while it still reads: every `pause`, and less often once a minute or so has passed (a long scan, a full inbox).
enum Reading {
    @MainActor
    static func follow(every pause: Duration, while isReading: () -> Bool, _ look: () async -> Void) async {
        var looks = 0
        while isReading() {
            // cancelled: the page is gone
            guard (try? await Task.sleep(for: looks < 20 ? pause : pause * 5)) != nil else { return }
            looks += 1
            await look()
        }
    }
}
