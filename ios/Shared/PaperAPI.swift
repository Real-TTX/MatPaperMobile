import Foundation
import MatKit

// MatPaper's `/api/v1` (MatPaper docs/API.md; MatPaper Desktop's MatPaperClient is the desktop client of the same contract). Every call acts as the person
// who allowed this iPhone: the key sees and changes exactly what they may in the browser. Refusals are `{"errors": {"<field>": "<message>"}}`
// (MatKit's `MatAPIError` reads them), in the language of the request.

/// An entry another one points at: a correspondent, a type, a project, a tag (with its colour), a storage location, an owner.
struct Named: Codable, Hashable, Identifiable, Sendable {
    let id: Int64
    let name: String
    var color: String?
}

/// Who the key belongs to and what this MatPaper can do through the API (`features`): a function shows only when its flag is there – an older
/// MatPaper without `filing` is read-only here.
struct PaperMe: Codable, Equatable, Sendable {
    let id: Int64
    let username: String
    let displayName: String?
    let role: String?
    let isAdmin: Bool?
    let canWrite: Bool
    let keyName: String?
    let features: [String]?
    let archiveNumbers: ArchiveNumbers?

    struct ArchiveNumbers: Codable, Equatable, Sendable {
        let enabled: Bool
        let format: String?
        let prefix: String?
        let digits: Int?
        /// Every number range, the default one first (feature `number-ranges`; nil from an older MatPaper: the one of `prefix`).
        var ranges: [NumberRange]?
    }

    func has(_ feature: Feature) -> Bool { features?.contains(feature.rawValue) ?? false }

    enum Feature: String {
        case filing, delete, thumbnail, inbox, block, trash, names, share
        case uploadFiling = "upload-filing"
        case webView = "web-view"
        case tasks
        case numberRanges = "number-ranges"
        case recipients, reasons
    }

    /// An administrator whose MatPaper has the imports, exports and their history in the API (`/api/v1/tasks`).
    var managesTasks: Bool { has(.tasks) }

    var canFile: Bool { canWrite && has(.filing) }
    var canDelete: Bool { canWrite && has(.delete) }
    var canBlock: Bool { canWrite && has(.block) }
    func mayBlock(_ document: PaperDocument) -> Bool { canBlock && document.canBeBlocked }
    var hasInbox: Bool { has(.inbox) }
    var hasTrash: Bool { has(.trash) }
    var canShare: Bool { canWrite && has(.share) }
    var hasThumbnails: Bool { has(.thumbnail) }
    var name: String { (displayName?.isEmpty == false ? displayName : nil) ?? username }

    /// The number ranges of the archive numbers, the default one first; empty when this MatPaper says nothing about them.
    var numberRanges: [NumberRange] {
        if let ranges = archiveNumbers?.ranges, !ranges.isEmpty { return ranges }
        return archiveNumbers?.prefix.map { [NumberRange(prefix: $0, name: nil, digits: archiveNumbers?.digits)] } ?? []
    }

    /// An archive number as it is written on a label: `ASN 00117`.
    func archiveText(_ number: ArchiveNumber) -> String {
        numberRanges.isEmpty && number.prefix == nil ? "\(number.number)" : number.text(in: numberRanges)
    }
}

/// The invoice facts of a document (an e-invoice's own, read from its text, or set by a person). Credit notes are negative.
struct InvoiceFacts: Codable, Hashable, Sendable {
    let number: String?
    let net: Decimal?
    let tax: Decimal?
    let gross: Decimal?
    let currency: String?
    let dueDate: String?
    let fromEInvoice: Bool?
    let hasXml: Bool?
    let sellerVatId: String?
    let sellerIban: String?
}

/// A document as the lists and `GET /documents/{id}` give it. Fields of a newer MatPaper are optional: an older one leaves them out.
struct PaperDocument: Codable, Hashable, Identifiable, Sendable {
    let id: Int64
    var title: String
    /// `yyyy-MM-dd`, nil without a date (the day it was added counts then).
    var date: String?
    var added: String?
    var modified: String?
    var correspondent: Named?
    /// For whom it is: one of the companies or persons of the archive (feature `recipients`).
    var recipient: Named?
    var documentType: Named?
    var project: Named?
    var tags: [Named]?
    /// `pending` (in the inbox), `reviewed`, `ignored`.
    var review: String
    var archiveSerialNumber: Int64?
    /// The letters of its number range (`RE`); nil without a number, or from an older MatPaper.
    var archiveNumberPrefix: String?
    var fileName: String?
    var contentType: String?
    var fileSize: Int64?
    var pageCount: Int?
    var contentHash: String?
    var invoice: InvoiceFacts?
    /// The text recognition: `done`, `queued`, `running`, `deferred`, `failed`.
    var processing: String?
    var storageLocation: Named?
    var owner: Named?
    var isCommon: Bool?
    /// Its file still waits in MatPaper's staging area (an upload, a scan, an import): confirmed or deleted, never ignored (MatPaper answers 409).
    /// nil = an older MatPaper that does not say.
    var isStaged: Bool?
    var canEdit: Bool?
    var isOwner: Bool?
    var deleted: Bool?
    /// A library on a NAS: where the file lies in it (never from MatPaper).
    var path: String?

    var archiveNumber: ArchiveNumber? { archiveSerialNumber.map { ArchiveNumber(archiveNumberPrefix, $0) } }
    var tagList: [Named] { tags ?? [] }
    var isPending: Bool { review == "pending" }
    var isIgnored: Bool { review == "ignored" }
    /// Only a document of the inbox a storage search found can be ignored, not one whose file waits in the staging area.
    var mayBeIgnored: Bool { isPending && isStaged != true }
    /// Deleting takes its file for good: MatPaper's trash keeps only the file of a document that was filed, one of the staging area is deleted with it (and never
    /// comes back: 409). An older MatPaper does not say which it is – what waits in the inbox lies there nearly always.
    var losesFile: Bool { isStaged ?? isPending }
    /// Its file lies in a storage location already: it was filed – or, in the inbox, a storage search found it there. An older MatPaper does not say.
    var isInPlace: Bool { isStaged == false }
    /// "Delete and block" can block it. MatPaper blocks by the checksum of the content, and a found file it has not read yet has none: that one would only be
    /// deleted.
    var canBeBlocked: Bool { !isInPlace || contentHash?.isEmpty == false }
    var isReading: Bool { processing == "queued" || processing == "running" }
    /// A found file MatPaper has not read: it leaves that until somebody asks for it, or confirms the document.
    var isUnread: Bool { processing == "deferred" }
    var isPDF: Bool { contentType == "application/pdf" || fileName?.lowercased().hasSuffix(".pdf") == true }
    /// What may be changed: `canEdit` of a newer MatPaper; an older one says nothing (the server decides).
    var editable: Bool { canEdit ?? true }
    var ownerActions: Bool { isOwner ?? true }

    /// The day of the document, else the day it was added.
    var day: Date? {
        if let date, let day = PaperDate.day(date) { return day }
        return added.flatMap(ISODate.parse)
    }

    /// Versions of the pictures and the file: a change makes them new.
    var version: String { contentHash ?? modified ?? "" }
}

struct DocumentPage: Codable, Sendable {
    let items: [PaperDocument]
    let total: Int
    let page: Int
    let pageSize: Int
}

struct RemovedAnswer: Codable, Sendable {
    let ids: [Int64]
    let until: String
}

struct StorageLocation: Codable, Hashable, Identifiable, Sendable {
    let id: Int64
    let name: String
    let isDefault: Bool?
    let kind: String?
}

struct Suggestions: Codable, Sendable {
    let correspondents: [String]
    let existingCorrespondent: Named?
    let archiveSerialNumber: Int64?
    var archiveNumberPrefix: String?
    /// What the fields of the document were recognised by (feature `reasons`).
    var reasons: [FieldReason]?

    var archiveNumber: ArchiveNumber? { archiveSerialNumber.map { ArchiveNumber(archiveNumberPrefix, $0) } }
}

/// What a field of a document was recognised by. The words are MatPaper's; a later one may know more of them.
struct FieldReason: Codable, Hashable, Sendable {
    /// `recipient`, `correspondent`, `type`, `date`, `title`, `amount`, `number`, `due`, `project`, `location` or `tag:3` (the tag with that id).
    let field: String
    /// `user`, `import`, `einvoice`, `marks`, `text`, `learned`, `ai`, `preset`.
    let source: String
    /// `vat`, `iban`, `name`, `similar` …
    var kind: String?
    /// The piece of the document it was recognised by.
    var value: String?
    /// A guess worth a second look.
    var unsure: Bool?
    /// A person saw it and left it as it is.
    var confirmed: Bool?
    /// `learned`: how many documents speak for it, and which identifiers they share (`iban`, `vat` …).
    var count: Int?
    var identifiers: [String]?
    /// `preset`: whose preset it is.
    var recipient: Named?
}

/// An entry of the names (correspondents, recipients, tags, document types, projects) with the number of documents.
struct NameEntry: Codable, Hashable, Identifiable, Sendable {
    let id: Int64
    let name: String
    var color: String?
    var documentCount: Int?

    var named: Named { Named(id: id, name: name, color: color) }
}

enum NameList: String, CaseIterable, Sendable {
    case correspondents
    /// feature `recipients`
    case recipients
    case tags
    case documentTypes = "document-types"
    case projects
}

struct BlockedContent: Codable, Hashable, Identifiable, Sendable {
    let id: Int64
    let name: String?
    let contentHash: String
}

struct NextArchiveNumber: Codable, Sendable {
    let number: Int64
    let text: String
}

struct ShareLink: Codable, Hashable, Identifiable, Sendable {
    let id: Int64
    let url: String
    let expires: String?
    let created: String?
}

struct UploadAnswer: Codable, Sendable {
    struct Entry: Codable, Sendable {
        let name: String
        /// `created`, `duplicate` (`id` names the one that was there), `blocked`, `nostorage`.
        let status: String
        let id: Int64?
    }

    let documents: [Entry]
    let failed: [String]?
}

/// The days of MatPaper (`yyyy-MM-dd`, no time zone): read and written as the day they name in the calendar of the device.
enum PaperDate {
    /// Asked for anew each time: the app may outlive a journey into another time zone.
    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    static func day(_ text: String) -> Date? {
        let parts = text.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    static func text(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

/// What the document list asks for (the filter of `GET /documents`): ids, never names, so a rename changes nothing.
struct DocumentFilter: Codable, Hashable, Sendable {
    enum Sort: String, Codable, CaseIterable, Sendable {
        case added, newest, oldest, title, amount
        case amountDesc = "amount_desc"
        case asn
        case asnDesc = "asn_desc"
    }

    /// The part of a library a saved search of MatPaper on the computer looks at (its `scope`); a MatPaper has none.
    enum Part: String, Codable, Sendable {
        case inbox
        /// added in the last 30 days
        case recent
        /// with the amount of an invoice
        case withAmount
    }

    var text = ""
    /// Nil: everything that is filed.
    var part: Part?
    var correspondents: [Named] = []
    var recipients: [Named] = []
    /// Those without a recipient – beside the ones of the `recipients` chosen.
    var withoutRecipient = false
    var type: Named?
    var tags: [Named] = []
    var allTags = false
    var project: Named?
    /// The first and the last day as MatPaper names them (`yyyy-MM-dd`), so a journey into another time zone does not move them.
    private var firstDay: String?
    private var lastDay: String?
    var sort = Sort.added

    var from: Date? {
        get { firstDay.flatMap(PaperDate.day) }
        set { firstDay = newValue.map(PaperDate.text) }
    }

    var to: Date? {
        get { lastDay.flatMap(PaperDate.day) }
        set { lastDay = newValue.map(PaperDate.text) }
    }

    var isEmpty: Bool { activeCount == 0 }
    var activeCount: Int {
        [part != nil, !correspondents.isEmpty, !recipients.isEmpty || withoutRecipient, type != nil, !tags.isEmpty, project != nil, firstDay != nil || lastDay != nil].filter { $0 }.count
    }

    /// The parameters of the list (`view=web`: what the browser shows) – `review` is the list: the archive, the inbox, the ignored, the trash.
    func query(review: String, web: Bool) -> [URLQueryItem] {
        var items: [URLQueryItem] = []
        if web { items.append(URLQueryItem(name: "view", value: "web")) }
        items.append(URLQueryItem(name: "review", value: review))
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty { items.append(URLQueryItem(name: "q", value: trimmed)) }
        for correspondent in correspondents { items.append(URLQueryItem(name: "correspondent", value: String(correspondent.id))) }
        for recipient in recipients { items.append(URLQueryItem(name: "recipient", value: String(recipient.id))) }
        if withoutRecipient { items.append(URLQueryItem(name: "recipient", value: "none")) }
        if let type { items.append(URLQueryItem(name: "type", value: String(type.id))) }
        for tag in tags { items.append(URLQueryItem(name: "tag", value: String(tag.id))) }
        if allTags && tags.count > 1 { items.append(URLQueryItem(name: "tagMatch", value: "all")) }
        if let project { items.append(URLQueryItem(name: "project", value: String(project.id))) }
        if let firstDay { items.append(URLQueryItem(name: "from", value: firstDay)) }
        if let lastDay { items.append(URLQueryItem(name: "to", value: lastDay)) }
        if sort != .added { items.append(URLQueryItem(name: "sort", value: sort.rawValue)) }
        return items
    }
}

/// A change of a document (`PATCH /documents/{id}`): only what is set is sent; `.null` removes a value.
struct DocumentChange: Sendable {
    var fields: [String: JSONValue] = [:]

    var isEmpty: Bool { fields.isEmpty }

    mutating func set(_ key: String, _ value: JSONValue) { fields[key] = value }

    /// The archive number with its range; without letters MatPaper keeps the range of the document (else the default one).
    mutating func set(_ number: ArchiveNumber?) {
        set("archiveSerialNumber", number.map { .int($0.number) } ?? .null)
        if let prefix = number?.prefix { set("archiveNumberPrefix", .string(prefix)) }
    }

    static func text(_ value: String?) -> JSONValue {
        guard let value, !value.trimmingCharacters(in: .whitespaces).isEmpty else { return .null }
        return .string(value.trimmingCharacters(in: .whitespaces))
    }

    var body: Data { JSONValue.object(fields).encoded() }
}

struct PaperAPI: Sendable {
    let client: MatClient
    /// The same MatPaper for what it works on while the app waits (`limit`). A session has one limit for all its requests, so this is one of its own.
    private let patientClient: MatClient

    init(client: MatClient, patientSession: URLSession = PaperAPI.patientSession) {
        self.client = client
        patientClient = MatClient(baseURL: client.baseURL, token: client.token, session: patientSession)
    }

    /// `MatPaper/<version> (ios)` – MatPaper's log names the app.
    static let userAgent = "MatPaper/\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0") (ios)"

    static let session = URLSession(configuration: configuration(usualLimit))
    static let patientSession = URLSession(configuration: configuration(longLimit))

    private static func configuration(_ limit: TimeInterval) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.default
        configuration.httpAdditionalHeaders = ["User-Agent": userAgent]
        configuration.timeoutIntervalForRequest = limit
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        // iOS would keep lists and texts on its own, also of a MatPaper that was disconnected
        configuration.urlCache = nil
        return configuration
    }

    static let usualLimit: TimeInterval = 30
    static let longLimit: TimeInterval = 300

    /// How long MatPaper may take for its answer, in seconds. It answers at once, but for what it does before that: it moves the file of a changed document,
    /// perhaps into a cloud, reads one anew, looks into a mailbox or a share – and says after half a minute itself which of them does not answer. An app that
    /// hangs up before that blames MatPaper, and ends the upload into the cloud each time.
    static func limit(_ method: String, _ path: String) -> TimeInterval {
        let parts = path.split(separator: "/")
        switch (method, parts.first, parts.last, parts.count) {
        case ("PATCH", "documents", _, 2), ("POST", "documents", "analyze", 3), ("POST", "tasks", "preview", 4): return longLimit
        default: return usualLimit
        }
    }

    /// Asks MatPaper to do something, and waits as long as that may take.
    func ask(_ method: String, _ path: String, json: Data? = nil) async throws -> Data {
        let client = Self.limit(method, path) > Self.usualLimit ? patientClient : client
        return try await client.send(client.request(path, method: method, json: json)).0
    }

    /// Throws away, once, what iOS kept of the answers for earlier versions of this app (each process has a cache of its own: the app, its share extension).
    static func forgetKeptAnswers(in cache: URLCache = .shared, defaults: UserDefaults = .standard) {
        let key = "answers.forgotten"
        guard !defaults.bool(forKey: key) else { return }
        cache.removeAllCachedResponses()
        defaults.set(true, forKey: key)
    }

    func me() async throws -> PaperMe { try await client.get("me") }

    func documents(_ filter: DocumentFilter, review: String = "archive", web: Bool = true, page: Int = 1, pageSize: Int = 50) async throws -> DocumentPage {
        var query = filter.query(review: review, web: web)
        query.append(URLQueryItem(name: "page", value: String(page)))
        query.append(URLQueryItem(name: "pageSize", value: String(pageSize)))
        return try await client.get("documents", query: query)
    }

    /// The number of documents of a list (a page of one): the inbox of the widget.
    func count(review: String, web: Bool = true) async throws -> Int {
        try await documents(DocumentFilter(), review: review, web: web, page: 1, pageSize: 1).total
    }

    func document(_ id: Int64) async throws -> PaperDocument { try await client.get("documents/\(id)") }

    func text(_ id: Int64) async throws -> String {
        var request = client.request("documents/\(id)/text")
        request.setValue("text/plain", forHTTPHeaderField: "Accept")
        let (data, _) = try await client.send(request)
        return String(decoding: data, as: UTF8.self)
    }

    func fileRequest(_ id: Int64) -> URLRequest {
        var request = client.request("documents/\(id)/file")
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        return request
    }

    func thumbnailRequest(_ id: Int64) -> URLRequest {
        var request = client.request("documents/\(id)/thumbnail")
        request.setValue("image/*", forHTTPHeaderField: "Accept")
        return request
    }

    @discardableResult
    func change(_ id: Int64, _ change: DocumentChange) async throws -> PaperDocument {
        try MatClient.decoder.decode(PaperDocument.self, from: await ask("PATCH", "documents/\(id)", json: change.body))
    }

    func delete(_ id: Int64, block: Bool = false) async throws {
        try await client.send(client.request("documents/\(id)", method: "DELETE", query: block ? [URLQueryItem(name: "block", value: "true")] : []))
    }

    func restore(_ id: Int64) async throws -> PaperDocument {
        try MatClient.decoder.decode(PaperDocument.self, from: await ask("POST", "documents/\(id)/restore"))
    }

    func analyze(_ id: Int64, overwrite: Bool) async throws -> PaperDocument {
        let body = JSONValue.object(["overwrite": .bool(overwrite)]).encoded()
        return try MatClient.decoder.decode(PaperDocument.self, from: await ask("POST", "documents/\(id)/analyze", json: body))
    }

    /// Has a found file read (`isUnread`; 409 for every other one): MatPaper answers at once that it is in the queue.
    func process(_ id: Int64) async throws -> PaperDocument {
        try MatClient.decoder.decode(PaperDocument.self, from: await ask("POST", "documents/\(id)/process"))
    }

    func suggestions(_ id: Int64) async throws -> Suggestions { try await client.get("documents/\(id)/suggestions") }

    func storageLocations() async throws -> [StorageLocation] { try await client.get("storage-locations") }

    func names(_ list: NameList) async throws -> [NameEntry] { try await client.get(list.rawValue) }

    /// The next free number of a number range (nil: the default one, all an older MatPaper knows).
    func nextArchiveNumber(prefix: String?) async throws -> NextArchiveNumber {
        try await client.get("archive-numbers/next", query: prefix.map { [URLQueryItem(name: "prefix", value: $0)] } ?? [])
    }

    func shareLinks(_ id: Int64) async throws -> [ShareLink] { try await client.get("documents/\(id)/share-links") }

    func createShareLink(_ id: Int64, expires: Date?) async throws -> ShareLink {
        let body: JSONValue = .object(["expires": expires.map { .string(ISO8601DateFormatter().string(from: $0)) } ?? .null])
        let (data, _) = try await client.send(client.request("documents/\(id)/share-links", method: "POST", json: body.encoded()))
        return try MatClient.decoder.decode(ShareLink.self, from: data)
    }

    /// The blocklist (administrators): the contents an import leaves out.
    func blocklist() async throws -> [BlockedContent] { try await client.get("blocklist") }

    func unblock(_ id: Int64) async throws {
        try await client.send(client.request("blocklist/\(id)", method: "DELETE"))
    }

    func deleteShareLink(_ id: Int64) async throws {
        try await client.send(client.request("share-links/\(id)", method: "DELETE"))
    }

    /// The request of an upload (`POST /documents`, multipart); the body is a file of `UploadBody`.
    func uploadRequest(contentType: String) -> URLRequest {
        var request = client.request("documents", method: "POST")
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }
}
