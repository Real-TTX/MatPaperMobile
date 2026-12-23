import Foundation
import WidgetKit

/// Writes what the widgets show (`InboxSummary`) after every change of the inbox or the queue, and reloads them when it changed.
@MainActor
enum WidgetSummary {
    static func publish() {
        let model = AppModel.shared
        // the connections cannot be read yet: what the widgets show stays as it is
        guard model.isLoaded else { return }
        let summary: InboxSummary
        if let library = model.currentLibrary, let connection = model.currentConnection {
            let inbox = library.inbox
            summary = InboxSummary(connectionID: connection.id, name: connection.name, inbox: inbox.count, newest: inbox.prefix(3).map(\.title),
                                   waitingUploads: UploadQueue.shared.open.count, signedOut: library.isSignedOut, updated: Date())
        } else if let store = model.current, let connection = model.currentConnection {
            summary = InboxSummary(connectionID: connection.id, name: connection.name, inbox: store.total(of: .waiting),
                                   newest: store.inbox.prefix(3).map(\.title), waitingUploads: UploadQueue.shared.open.count,
                                   signedOut: store.isSignedOut, updated: Date())
        } else {
            summary = .empty
        }

        if summary.write() {
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
}
