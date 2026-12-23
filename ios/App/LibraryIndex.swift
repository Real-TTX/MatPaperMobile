import Foundation

/// The documents of a library, ready to be searched: the words of each one with the text MatPaper Desktop recognised in it, written small once and not for every letter
/// typed. It is made and asked off the main thread.
struct LibraryIndex: Sendable {
    private struct Entry: Sendable {
        let document: PaperDocument
        let words: [UInt8]
    }

    private let entries: [Entry]

    init(_ documents: [PaperDocument], texts: [String: String]) {
        entries = documents.map { document in
            let words = [document.title, document.correspondent?.name ?? "", document.recipient?.name ?? "", document.documentType?.name ?? "",
                         document.fileName ?? "",
                         document.tagList.map(\.name).joined(separator: " "), document.archiveSerialNumber.map(String.init) ?? "",
                         document.contentHash.flatMap { texts[$0] } ?? ""]
            return Entry(document: document, words: Self.letters(words.joined(separator: " ")))
        }
    }

    /// The documents filtered and ordered as MatPaper's list would: every word has to be somewhere, an archive number counts as a whole. `pending`: only what
    /// waits in the inbox, or only what is filed – unless the filter itself looks into the inbox.
    func find(_ filter: DocumentFilter, pending: Bool? = nil) -> [PaperDocument] {
        let pending = filter.part == .inbox ? true : pending
        let words = filter.text.split(separator: " ").map { Self.letters(String($0)) }
        let label = ArchiveNumber.label(filter.text)
        let found = entries.filter { entry in
            if let pending, entry.document.isPending != pending { return false }
            return words.isEmpty || label?.matches(entry.document.archiveNumber) == true || words.allSatisfy { Self.contains(entry.words, $0) }
        }
        var rest = filter
        rest.text = ""
        return NASStore.sorted(DocumentQuery.filtered(found.map(\.document), rest), filter.sort)
    }

    /// Small letters, an umlaut always in one piece: names of a Mac have it in two, nobody types it that way.
    private static func letters(_ text: String) -> [UInt8] { Array(text.lowercased().precomposedStringWithCanonicalMapping.utf8) }

    private static func contains(_ text: [UInt8], _ word: [UInt8]) -> Bool {
        text.withUnsafeBytes { text in
            word.withUnsafeBytes { word in memmem(text.baseAddress!, text.count, word.baseAddress!, word.count) != nil }
        }
    }
}

/// The texts MatPaper Desktop recognised, by the hash of the content. One that is not there is never noted as empty: the computer may read the document any minute.
struct RecognisedTexts: Sendable {
    /// How many texts one refresh asks for at most (a large library takes a few of them; the search works with what is there).
    static let perRefresh = 400
    /// How long a text that was not there is left alone, in seconds.
    static let pause: TimeInterval = 120

    /// An empty one: the document was read and has no text.
    private(set) var found: [String: String]
    /// When the NAS said that there is none (yet).
    private var missing: [String: Date] = [:]

    init(_ found: [String: String] = [:]) {
        self.found = found
    }

    /// What to ask for now: what nobody asked for yet, the newest documents first – then what was not there before, the longest ago first.
    func wanted(for files: [LibraryFile], now: Date = Date()) -> [String] {
        var seen: Set<String> = []
        let open = files.sorted { $0.modified > $1.modified }.compactMap(\.meta?.contentHash).filter { found[$0] == nil && seen.insert($0).inserted }
        let again = missing.filter { now.timeIntervalSince($0.value) >= Self.pause && seen.contains($0.key) }.sorted { $0.value < $1.value }.map(\.key)
        return Array((open.filter { missing[$0] == nil } + again).prefix(Self.perRefresh))
    }

    /// The answer of the NAS: the text, or nil while it has none.
    mutating func note(_ text: String?, for hash: String, now: Date = Date()) {
        found[hash] = text
        missing[hash] = text == nil ? now : nil
    }

    /// Lets go of the texts whose document is not in the library any more.
    mutating func keep(for files: [LibraryFile]) {
        let hashes = Set(files.compactMap(\.meta?.contentHash))
        found = found.filter { hashes.contains($0.key) }
        missing = missing.filter { hashes.contains($0.key) }
    }
}
