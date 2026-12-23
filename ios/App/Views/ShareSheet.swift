import SwiftUI
import UIKit

/// Something for the share sheet of iOS: the file of a document or its public link.
struct Sharing: Identifiable {
    let id = UUID()
    let items: [Any]
    /// Only for the link: MatPaper has made it before anybody chose where it goes.
    var link: ShareLink?
}

/// Presents the share sheet of iOS, as a background of the page, and says how it ended. UIKit presents it, not `.sheet`: iOS reports the end only of a sheet
/// it presented itself – of one inside a sheet of SwiftUI, a tap beside it or a swipe closed it without a word (and a link nobody got stayed public).
struct ShareSheet: UIViewControllerRepresentable {
    let sharing: Sharing?
    /// It was closed, or something of it was chosen – also when it was broken off there. May come more than once: a sheet stays open after some of them.
    let onEnd: (_ sharing: Sharing, _ isChosen: Bool) -> Void

    func makeUIViewController(context: Context) -> Presenter { Presenter() }

    func updateUIViewController(_ presenter: Presenter, context: Context) {
        guard let sharing, presenter.isNew(sharing) else { return }
        // not in the middle of an update of SwiftUI
        Task { presenter.show(sharing, onEnd: onEnd) }
    }

    @MainActor
    final class Presenter: UIViewController {
        private var last: UUID?

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .clear
            view.isUserInteractionEnabled = false
        }

        /// Every sharing is shown once, however often the page is drawn meanwhile.
        func isNew(_ sharing: Sharing) -> Bool {
            defer { last = sharing.id }
            return last != sharing.id
        }

        func show(_ sharing: Sharing, onEnd: @escaping (_ sharing: Sharing, _ isChosen: Bool) -> Void) {
            // the page is gone, or something else lies over it: nobody would see the sheet. Asked before, for iOS puts it up a moment later.
            guard view.window != nil, presentedViewController == nil else { return onEnd(sharing, false) }
            let sheet = UIActivityViewController(activityItems: sharing.items, applicationActivities: nil)
            sheet.completionWithItemsHandler = { activity, isDone, _, _ in onEnd(sharing, isDone || activity != nil) }
            // on the iPad it hangs below the buttons at the top right
            sheet.popoverPresentationController?.sourceView = view
            sheet.popoverPresentationController?.sourceRect = CGRect(x: max(0, view.bounds.maxX - 36), y: view.bounds.minY, width: 1, height: 1)
            present(sheet, animated: true)
        }
    }
}
