import Foundation
import MatKit

// MatPaper's `/api/v1` (MatPaper docs/API.md; ThixPaper's MatPaperClient is the desktop client of the same contract). Every call acts as the person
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
    }

    /// An administrator whose MatPaper has the imports, exports and their history in the API (`/api/v1/tasks`).
    var managesTasks: Bool { has(.tasks) }

    var canFile: Bool { canWrite && has(.filing) }
    var canDelete: Bool { canWrite && has(.delete) }
    var canBlock: Bool { canWrite && has(.block) }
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
    var isReading: Bool { processing == "queued" || processing == "running" }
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

    var archiveNumber: ArchiveNumber? { archiveSerialNumber.map { ArchiveNumber(archiveNumberPrefix, $0) } }
}

/// An entry of the names (correspondents, tags, document types, projects) with the number of documents.
struct NameEntry: Codable, Hashable, Identifiable, Sendable {
    let id: Int64
    let name: String
    var color: String?
    var documentCount: Int?

    var named: Named { Named(id: id, name: name, color: color) }
}

enum NameList: String, CaseIterable, Sendable {
    case correspondents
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
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }()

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

    var text = ""
    var correspondents: [Named] = []
    var type: Named?
    var tags: [Named] = []
    var allTags = false
    var project: Named?
    var from: Date?
    var to: Date?
    var sort = Sort.added

    var isEmpty: Bool { correspondents.isEmpty && type == nil && tags.isEmpty && project == nil && from == nil && to == nil }
    var activeCount: Int {
        (correspondents.isEmpty ? 0 : 1) + (type == nil ? 0 : 1) + (tags.isEmpty ? 0 : 1) + (project == nil ? 0 : 1) + (from == nil && to == nil ? 0 : 1)
    }

    /// The parameters of the list (`view=web`: what the browser shows) – `review` is the list: the archive, the inbox, the ignored, the bin.
    func query(review: String, web: Bool) -> [URLQueryItem] {
        var items: [URLQueryItem] = []
        if web { items.append(URLQueryItem(name: "view", value: "web")) }
        items.append(URLQueryItem(name: "review", value: review))
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty { items.append(URLQueryItem(name: "q", value: trimmed)) }
        for correspondent in correspondents { items.append(URLQueryItem(name: "correspondent", value: String(correspondent.id))) }
        if let type { items.append(URLQueryItem(name: "type", value: String(type.id))) }
        for tag in tags { items.append(URLQueryItem(name: "tag", value: String(tag.id))) }
        if allTags && tags.count > 1 { items.append(URLQueryItem(name: "tagMatch", value: "all")) }
        if let project { items.append(URLQueryItem(name: "project", value: String(project.id))) }
        if let from { items.append(URLQueryItem(name: "from", value: PaperDate.text(from))) }
        if let to { items.append(URLQueryItem(name: "to", value: PaperDate.text(to))) }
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

    /// `MatPaper/<version> (ios)` – MatPaper's log names the app.
    static let userAgent = "MatPaper/\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0") (ios)"

    static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.httpAdditionalHeaders = ["User-Agent": userAgent]
        configuration.timeoutIntervalForRequest = 30
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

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
        let (data, _) = try await client.send(client.request("documents/\(id)", method: "PATCH", json: change.body))
        return try MatClient.decoder.decode(PaperDocument.self, from: data)
    }

    func delete(_ id: Int64, block: Bool = false) async throws {
        try await client.send(client.request("documents/\(id)", method: "DELETE", query: block ? [URLQueryItem(name: "block", value: "true")] : []))
    }

    func restore(_ id: Int64) async throws -> PaperDocument {
        let (data, _) = try await client.send(client.request("documents/\(id)/restore", method: "POST"))
        return try MatClient.decoder.decode(PaperDocument.self, from: data)
    }

    func analyze(_ id: Int64, overwrite: Bool) async throws -> PaperDocument {
        let body = JSONValue.object(["overwrite": .bool(overwrite)]).encoded()
        let (data, _) = try await client.send(client.request("documents/\(id)/analyze", method: "POST", json: body))
        return try MatClient.decoder.decode(PaperDocument.self, from: data)
    }

    func process(_ id: Int64) async throws -> PaperDocument {
        let (data, _) = try await client.send(client.request("documents/\(id)/process", method: "POST"))
        return try MatClient.decoder.decode(PaperDocument.self, from: data)
    }

    func suggestions(_ id: Int64) async throws -> Suggestions { try await client.get("documents/\(id)/suggestions") }

    func storageLocations() async throws -> [StorageLocation] { try await client.get("storage-locations") }

    func names(_ list: NameList) async throws -> [NameEntry] { try await client.get(list.rawValue) }

    /// The next free number of a number range (nil: the default one, all an older MatPaper knows).
    func nextArchiveNumber(prefix: String?) async throws -> NextArchiveNumber {
        let query = prefix.flatMap { $0.addingPercentEncoding(withAllowedCharacters: .alphanumerics) }.map { "?prefix=\($0)" } ?? ""
        return try await client.get("archive-numbers/next\(query)")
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
