import Foundation

/// What the page of a document says about its file, its text and the analysis, by what MatPaper knows of it.
enum DocumentText {
    /// Stands before the name of its storage location.
    static func location(_ document: PaperDocument) -> String {
        guard document.isPending else { return String(localized: "Storage location") }
        return document.isInPlace ? String(localized: "Lies in") : String(localized: "Will be filed in")
    }

    /// What confirming does with the file (`PaperStore.confirm`).
    static func confirming(_ document: PaperDocument) -> String {
        document.isInPlace
            ? String(localized: "The file stays where it is.")
            : String(localized: "Confirming files it into its storage location; MatPaper names and sorts the file by the fields.")
    }

    /// The question before an analysis. An amount put right by hand is read anew as well, and this app has no field to put it right again.
    static var analyzing: String {
        String(localized: "MatPaper reads the type, correspondent, date, invoice number and amounts again. “Read everything anew” also replaces what you entered yourself.")
    }

    /// The recognised text, or why there is none (`processing` of the document; an older MatPaper does not say).
    static func recognised(_ text: String, processing: String?) -> String {
        guard text.isEmpty else { return text }
        switch processing {
        case "queued", "running": return reading
        case "deferred": return unread
        case "failed": return String(localized: "The text could not be read.")
        default: return String(localized: "No text was recognised.")
        }
    }

    static var reading: String { String(localized: "MatPaper is still reading the text …") }
    static var unread: String { String(localized: "MatPaper has not read this file yet.") }
}
