import Foundation

/// What deleting does to a document of a MatPaper, in the words of the questions: on its page, in the review, at the swipes of the inbox. A filed document goes
/// into the trash. One that still waits to be filed (`losesFile`: a scan, an upload, an import) loses its file for good, so no trash is promised and nothing to undo.
enum DeleteText {
    static func button(_ document: PaperDocument) -> String {
        document.losesFile ? String(localized: "Delete for good") : String(localized: "Move to the trash")
    }

    /// VoiceOver's name of the long press.
    static func now(_ document: PaperDocument) -> String {
        document.losesFile ? String(localized: "Delete for good now") : String(localized: "Move to the trash now")
    }

    static func question(_ document: PaperDocument, canBlock: Bool) -> String {
        if document.losesFile {
            return canBlock
                ? String(localized: "This document has not been filed yet, so its file is deleted for good. “Delete and block” also keeps an import from bringing the same file in again.")
                : String(localized: "This document has not been filed yet, so its file is deleted for good.")
        }
        return canBlock
            ? String(localized: "It goes into MatPaper's trash. “Delete and block” also keeps an import from bringing the same file in again.")
            : String(localized: "It goes into MatPaper's trash.")
    }

    static func blockQuestion(_ document: PaperDocument) -> String {
        document.losesFile
            ? String(localized: "This document has not been filed yet, so its file is deleted for good. An import skips the same file from now on.")
            : String(localized: "It goes into MatPaper's trash, and an import skips the same file from now on.")
    }
}
