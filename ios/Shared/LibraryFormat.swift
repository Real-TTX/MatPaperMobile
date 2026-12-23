import CryptoKit
import Foundation
import MatKit

// MatPaper Desktop's library format (MatPaper Desktop docs/FORMAT.md): plain files in readable folders, MatPaper's metadata file `<file>.matpaper.json` beside each
// document (its DocumentSidecar, version 1 – names, never ids), `.thixpaper/` with library.json, catalog.json, searches/, cache/<xx>/<sha256>.png and
// .text.json. New documents wait in `Eingang/`. The phone reads all of it and puts scans into `Eingang/`; filing stays with MatPaper Desktop (for now).

enum LibraryLayout {
    static let dataFolder = ".thixpaper"
    static let inboxFolder = "Eingang"
    static let sidecarSuffix = ".matpaper.json"
    static let formatVersion = 1

    static let manifest = ".thixpaper/library.json"
    static let catalog = ".thixpaper/catalog.json"
    static let numberRanges = ".thixpaper/number-ranges.json"
    static let recipients = ".thixpaper/recipients.json"
    static let searches = ".thixpaper/searches"
    static let trash = ".thixpaper/trash"
    static let blocklist = ".thixpaper/blocklist.json"
    static let journal = ".thixpaper/journal"

    /// The folder of one delete in the trash (MatPaper Desktop's `TrashStampFormat`, the local time).
    static func trashStamp(_ date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HHmmss"
        return formatter.string(from: date)
    }

    /// `.thixpaper/cache/6d/6d20….png` – MatPaper Desktop's thumbnail of a content, shared by every computer.
    static func thumbnail(_ hash: String) -> String { "\(dataFolder)/cache/\(hash.prefix(2))/\(hash).png" }
    static func text(_ hash: String) -> String { "\(dataFolder)/cache/\(hash.prefix(2))/\(hash).text.json" }

    static func isInInbox(_ path: String) -> Bool { path.lowercased().hasPrefix(inboxFolder.lowercased() + "/") }

    /// The files a library takes as documents (MatPaper Desktop's DocumentFormats: no HEIC, `UploadFile` makes it a JPEG, and no archives).
    static let documentTypes: [String: String] = [
        "pdf": "application/pdf", "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "tif": "image/tiff", "tiff": "image/tiff",
        "webp": "image/webp", "gif": "image/gif", "bmp": "image/bmp", "txt": "text/plain", "md": "text/markdown", "csv": "text/csv",
        "xml": "application/xml", "eml": "message/rfc822",
        "docx": "application/vnd.openxmlformats-officedocument.wordprocessingml.document", "doc": "application/msword",
        "xlsx": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", "xls": "application/vnd.ms-excel",
        "pptx": "application/vnd.openxmlformats-officedocument.presentationml.presentation", "odt": "application/vnd.oasis.opendocument.text",
        "ods": "application/vnd.oasis.opendocument.spreadsheet", "rtf": "application/rtf",
    ]

    static func isDocument(_ name: String) -> Bool {
        let lower = name.lowercased()
        guard !lower.hasSuffix(sidecarSuffix), !isLeftover(name) else { return false }
        return documentTypes[(lower as NSString).pathExtension] != nil
    }

    static func contentType(_ name: String) -> String {
        documentTypes[(name.lowercased() as NSString).pathExtension] ?? "application/octet-stream"
    }

    /// What a system or a half-written copy leaves: never a document.
    static func isLeftover(_ name: String) -> Bool {
        name.hasPrefix(".") || name.hasPrefix("~$") || name.lowercased() == "thumbs.db" || name.hasSuffix(".part") || name.contains(".tmp-")
    }

    /// Files a system leaves in a folder by itself: they keep no folder (MatPaper Desktop's `IsSystemLeftover`; the folders it names stay here, their content is unknown).
    static func isSystemFile(_ name: String) -> Bool {
        name.hasPrefix("._") || name.hasPrefix("~$") || [".ds_store", "thumbs.db", "desktop.ini"].contains(name.lowercased())
    }

    /// Folders the walk skips: MatPaper Desktop's own, hidden ones, what a NAS keeps (Synology `@eaDir`, `#recycle`) or the disk behind the share.
    static func skipsFolder(_ name: String) -> Bool {
        name.hasPrefix(".") || name.hasPrefix("@") || name.hasPrefix("#") || ["$RECYCLE.BIN", "System Volume Information", "lost+found"].contains(name)
    }
}

/// The metadata of a document as its `.matpaper.json` says (read loosely: a missing field is nil, an unknown one ignored).
struct LibraryMeta: Codable, Hashable, Sendable {
    var token: String?
    var title: String?
    /// `yyyy-MM-dd` (the file says `2026-03-14T00:00:00`)
    var date: String?
    var documentType: String?
    var correspondent: String?
    /// For whom the document is.
    var recipient: String?
    /// Read by a version of this app that looks for a recipient.
    var knowsRecipient: Bool?
    var project: String?
    var tags: [String] = []
    var reviewed = false
    var originalFileName: String?
    var contentHash: String?
    var archiveSerialNumber: Int64?
    /// The letters of its number range; always there with a number (a file from before says none: ASN), nil = read by an older version of this app.
    var archiveNumberPrefix: String?
    var invoiceNumber: String?
    var isEInvoice = false
    var netAmount: Decimal?
    var taxAmount: Decimal?
    var grossAmount: Decimal?
    var currency: String?
    var dueDate: String?

    /// An older version of this app read the number without the letters of its range.
    fileprivate var hasWholeNumber: Bool { archiveSerialNumber == nil || archiveNumberPrefix != nil }

    /// No program wrote a recipient into a sidecar before that (MatPaper 1.0.228, 23.12.2026).
    fileprivate static let firstRecipient = Date(timeIntervalSince1970: 1_798_012_800)

    /// Nil when the text is no sidecar (no object, broken JSON).
    static func parse(_ data: Data) -> LibraryMeta? {
        guard let object = (try? JSONValue.parse(data))?.object else { return nil }
        func text(_ key: String) -> String? {
            guard let value = object[key]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
            return value
        }
        func day(_ key: String) -> String? {
            guard let value = text(key), value.count >= 10 else { return nil }
            return String(value.prefix(10))
        }
        func amount(_ key: String) -> Decimal? {
            switch object[key] {
            case .int(let value)?: return Decimal(value)
            case .double(let value)?: return Decimal(string: String(value))
            case .string(let value)?: return Decimal(string: value)
            default: return nil
            }
        }

        var meta = LibraryMeta()
        meta.token = text("token")
        meta.title = text("title")
        meta.date = day("documentDate")
        meta.documentType = text("documentType")
        meta.correspondent = text("correspondent")
        meta.recipient = text("recipient")
        meta.knowsRecipient = true
        meta.project = text("project")
        var seen = Set<String>()
        meta.tags = (object["tags"]?.array ?? []).compactMap { $0.string?.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
        meta.reviewed = object["reviewed"]?.bool ?? false
        meta.originalFileName = text("originalFileName")
        meta.contentHash = text("contentHash")?.lowercased()
        meta.archiveSerialNumber = object["archiveSerialNumber"]?.int
        meta.archiveNumberPrefix = meta.archiveSerialNumber == nil ? nil : text("archiveNumberPrefix") ?? NumberRange.defaultPrefix
        meta.invoiceNumber = text("invoiceNumber")
        meta.isEInvoice = object["isEInvoice"]?.bool ?? false
        meta.netAmount = amount("netAmount")
        meta.taxAmount = amount("taxAmount")
        meta.grossAmount = amount("grossAmount")
        meta.currency = text("currency")
        meta.dueDate = day("dueDate")
        return meta
    }

    /// The sidecar of a scan the phone puts into `Eingang/`: version 1, a token of its own, the title and the recipient (when given), not reviewed – no date,
    /// correspondent or type, so MatPaper Desktop still makes its suggestions from the text (it fills only an untouched inbox document, and leaves the recipient).
    static func inboxSidecar(title: String?, recipient: String? = nil, originalFileName: String, contentHash: String, token: String = UUID().uuidString.lowercased(),
                             generator: String, now: Date = Date()) -> Data {
        var object: [String: JSONValue] = [
            "version": .int(1),
            "token": .string(token),
            "tags": .array([]),
            "reviewed": .bool(false),
            "originalFileName": .string(originalFileName),
            "contentHash": .string(contentHash),
            "isEInvoice": .bool(false),
            "writtenUtc": .string(ISO8601DateFormatter.withFraction.string(from: now)),
            "generator": .string(generator),
        ]
        if let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            object["title"] = .string(title)
        }
        if let recipient = recipient?.trimmingCharacters(in: .whitespacesAndNewlines), !recipient.isEmpty {
            object["recipient"] = .string(recipient)
        }
        return JSONValue.object(object).encoded()
    }
}

extension ISO8601DateFormatter {
    static let withFraction: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
}

/// `.thixpaper/library.json`: the library's id, name and format.
struct LibraryManifest: Codable, Sendable {
    var id: String?
    var name: String?
    var formatVersion: Int?
    var createdBy: String?

    /// Made by a later version: such a library is opened read-only (FORMAT.md).
    var isNewerFormat: Bool { (formatVersion ?? 1) > LibraryLayout.formatVersion }
}

/// `.thixpaper/catalog.json`: the names with their colours (a name only a document uses is listed all the same).
struct LibraryCatalog: Codable, Equatable, Sendable {
    struct Entry: Codable, Hashable, Sendable {
        var name: String
        var color: String?
    }

    var correspondents: [Entry]?
    var documentTypes: [Entry]?
    var tags: [Entry]?
    var projects: [Entry]?
}

/// `.thixpaper/recipients.json`: for whom the documents of the library are. Only the names count here; what they are recognised by is the computer's. A file of its
/// own, as the number ranges have: an older program writes `catalog.json` whole and would drop them.
struct LibraryRecipients: Codable, Sendable {
    var recipients: [LibraryCatalog.Entry]
}

/// `.thixpaper/number-ranges.json`: the number ranges of the archive numbers, the default one first (no file: the one range ASN).
struct LibraryNumberRanges: Codable, Sendable {
    var ranges: [NumberRange]
}

/// A saved search of the library (`.thixpaper/searches/<id>.json`): its name, the part of the library it looks at and its filter, as MatPaper Desktop writes them.
struct LibrarySearch: Codable, Hashable, Identifiable, Sendable {
    struct Filter: Codable, Hashable, Sendable {
        var text: String?
        var correspondents: [String]?
        var correspondent: String?
        var recipient: String?
        /// Only what has no recipient (`recipient` is empty then).
        var withoutRecipient: Bool?
        var documentTypes: [String]?
        var documentType: String?
        var tags: [String]?
        var project: String?
        var from: String?
        var to: String?
    }

    var id: String
    var name: String
    /// `all`, or a `DocumentFilter.Part`; nil: one kept by an older version of this app, the next refresh reads it.
    var scope: String?
    var filter: Filter?

    var part: DocumentFilter.Part? { scope.flatMap(DocumentFilter.Part.init) }
    /// Whether this app knows the part it looks at (not `ignored`: only a MatPaper has that). Another one it does not offer: it would show the wrong documents.
    var isKnown: Bool { scope == nil || scope == "all" || part != nil }
}

/// One document of the library: where it lies, how big and how old the file is, and its metadata (nil without a sidecar).
struct LibraryFile: Codable, Hashable, Sendable {
    var path: String
    var size: Int64
    var modified: Date
    var sidecarModified: Date?
    var meta: LibraryMeta?

    var name: String { (path as NSString).lastPathComponent }
    var folder: String { (path as NSString).deletingLastPathComponent }
    /// In the inbox: in `Eingang/`, or nobody took it over yet – its metadata says so, or it has none (a file somebody copied into the library).
    var isPending: Bool { LibraryLayout.isInInbox(path) || meta?.reviewed != true }

    /// Its metadata was read with everything this version of the app looks for, else its sidecar is read once more – unless it is too old to hold more.
    var isComplete: Bool {
        guard let meta, meta.hasWholeNumber else { return false }
        return meta.knowsRecipient == true || (sidecarModified ?? .distantFuture) < LibraryMeta.firstRecipient
    }

    /// Whether a file is still the one that was read: the NAS says a fraction of a second. A state an older version of this app kept has only whole seconds, which
    /// stand for any time around them – or it would read a whole library again.
    static func isSame(_ kept: Date?, _ now: Date) -> Bool {
        guard let kept else { return false }
        let seconds = kept.timeIntervalSinceReferenceDate
        return kept == now || seconds == seconds.rounded() && abs(now.timeIntervalSince(kept)) < 1
    }
}

/// Stable numbers for what a library names by path or name: the views take the documents and names of a library as MatPaper's.
enum LibraryID {
    /// FNV-1a over the UTF-8 bytes, 63 bits (positive): the same path is the same number on every start.
    static func of(_ text: String) -> Int64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return Int64(bitPattern: hash & 0x7fff_ffff_ffff_ffff)
    }

    static func name(_ text: String) -> Int64 { of(text.lowercased()) }
}

extension LibraryFile {
    /// The document as the views know it (MatPaper's shape): the number from the path, names from the metadata with the colours of the catalog.
    func document(colors: [String: String]) -> PaperDocument {
        let title = meta?.title ?? (name as NSString).deletingPathExtension
        let named = { (value: String?) in value.map { Named(id: LibraryID.name($0), name: $0) } }
        let invoice: InvoiceFacts? = meta.flatMap { meta in
            guard meta.grossAmount != nil || meta.invoiceNumber != nil else { return nil }
            return InvoiceFacts(number: meta.invoiceNumber, net: meta.netAmount, tax: meta.taxAmount, gross: meta.grossAmount, currency: meta.currency,
                                dueDate: meta.dueDate, fromEInvoice: meta.isEInvoice, hasXml: nil, sellerVatId: nil, sellerIban: nil)
        }
        let stamp = ISO8601DateFormatter.withFraction.string(from: modified)
        var document = PaperDocument(id: LibraryID.of(path), title: title, date: meta?.date, added: stamp, modified: stamp,
                                     correspondent: named(meta?.correspondent), recipient: named(meta?.recipient), documentType: named(meta?.documentType), project: named(meta?.project),
                                     tags: (meta?.tags ?? []).map { Named(id: LibraryID.name($0), name: $0, color: colors[$0.lowercased()]) },
                                     review: isPending ? "pending" : "reviewed", archiveSerialNumber: meta?.archiveSerialNumber,
                                     archiveNumberPrefix: meta?.archiveNumberPrefix, fileName: name,
                                     contentType: LibraryLayout.contentType(name), fileSize: size, pageCount: nil,
                                     contentHash: meta?.contentHash ?? "\(path)@\(Int(modified.timeIntervalSince1970))", invoice: invoice)
        document.path = path
        document.canEdit = false
        document.isOwner = false
        return document
    }
}

enum ContentHash {
    /// SHA-256 of a file in lowercase hex (MatPaper's duplicate check, MatPaper Desktop's cache key), read in pieces.
    static func of(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// An entry of `.thixpaper/blocklist.json` (MatPaper Desktop's `BlockedEntry`, camelCase): the content an import or the inbox leaves out from now on.
struct LibraryBlock: Sendable {
    var contentHash: String
    var name: String
    var originalFileName: String?
    var blockedDate = Date()
    var blockedBy: String

    var json: JSONValue {
        var object: [String: JSONValue] = [
            "id": .string(contentHash),
            "contentHash": .string(contentHash),
            "name": .string(name),
            "blockedDate": .string(ISO8601DateFormatter.withFraction.string(from: blockedDate)),
            "blockedBy": .string(blockedBy),
        ]
        if let originalFileName { object["originalFileName"] = .string(originalFileName) }
        return .object(object)
    }
}

/// A line of a device's journal (MatPaper Desktop's `JournalEntry`: `t` the time, `c` the change, `p` the path, `f` from, `d` the device's name).
struct LibraryJournalLine: Sendable {
    enum Change: String, Sendable {
        case document = "Document", added = "Added", moved = "Moved", trashed = "Trashed", restored = "Restored"
    }

    var time = Date()
    var change: Change
    var path: String
    var from: String?
    var device: String

    var json: JSONValue {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = .current
        var object: [String: JSONValue] = ["t": .string(formatter.string(from: time)), "c": .string(change.rawValue), "p": .string(path), "d": .string(device)]
        if let from { object["f"] = .string(from) }
        return .object(object)
    }
}

/// This iPhone in the journals of the libraries: a stable id (its own journal file, never another computer's) and a name for people.
enum LibraryDevice {
    static var id: String {
        let key = "library.device"
        if let id = AppGroup.defaults.string(forKey: key) { return id }
        let id = "iphone-" + UUID().uuidString.prefix(8).lowercased()
        AppGroup.defaults.set(id, forKey: key)
        return id
    }

    static let name = "MatPaper iOS"
}
