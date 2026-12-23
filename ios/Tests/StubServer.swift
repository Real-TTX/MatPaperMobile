import Foundation
import MatKit
import XCTest
@testable import MatPaper

/// A MatPaper in the test: answers what is asked at its address as the test says – at once, or when the test lets it.
final class StubServer: @unchecked Sendable {
    struct Request: Sendable {
        let method: String
        /// Below `/api/v1/`.
        let path: String
        let query: [String: String]
        let body: Data

        /// The fields of its body.
        var fields: [String: JSONValue] { (try? JSONValue.parse(body))?.object ?? [:] }

        /// What MatPaper refuses before it looks at the document: in `addTags` and `removeTags` it reads only texts.
        fileprivate var isUnreadable: Bool {
            method == "PATCH" && ["addTags", "removeTags"].contains { fields[$0]?.array?.contains { $0.string == nil } == true }
        }
    }

    struct Answer: Sendable {
        var status = 200
        var body = Data()
        var headers: [String: String] = [:]

        static func json(_ text: String, status: Int = 200) -> Answer { Answer(status: status, body: Data(text.utf8)) }
        static func json(_ value: some Encodable) throws -> Answer { Answer(body: try MatClient.encoder.encode(value)) }
        static let missing = Answer.json(#"{"message": "Not Found"}"#, status: 404)
    }

    let address = URL(string: "https://\(UUID().uuidString.lowercased()).test")!
    /// What it answers; may wait for something first.
    var answer: @Sendable (Request) async throws -> Answer = { _ in .missing }

    private let lock = NSLock()
    private var seen: [Request] = []

    init() { StubProtocol.servers.withLock { $0[address.host()!] = self } }

    /// Everything that was asked so far, in order.
    var requests: [Request] { lock.withLock { seen } }

    /// The parameters of the questions to a path.
    func asked(_ path: String) -> [[String: String]] { requests.filter { $0.path == path }.map(\.query) }

    fileprivate func note(_ request: Request) { lock.withLock { seen.append(request) } }

    static var configuration: URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return configuration
    }

    private static let session = URLSession(configuration: configuration)

    var api: PaperAPI { api(session: Self.session, patientSession: Self.session) }

    func api(session: URLSession, patientSession: URLSession) -> PaperAPI {
        PaperAPI(client: MatClient(baseURL: PaperAccount.apiBase(address), token: "mp_test", session: session), patientSession: patientSession)
    }

    /// A connection to it, known to nobody.
    func connection(_ id: String = "stub-\(UUID().uuidString)") -> Connection {
        Connection(id: id, name: "MatPaper", server: address.absoluteString, accountName: "admin@example.com")
    }
}

/// What stands behind a stub: a person's MatPaper, in which everything but the documents is empty. It hands its lists out in pages, in the order the documents
/// have here, and decides about one as it is told.
actor StubPaper {
    private var documents: [PaperDocument]
    private var suggestions = Suggestions(correspondents: [], existingCorrespondent: nil, archiveSerialNumber: nil)
    /// Nil: an older MatPaper, that knows none.
    private let recipients: [NameEntry]?
    /// The tags a recipient brings to a document that waits.
    private let presets: [Int64: [Named]]

    init(_ documents: [PaperDocument], recipients: [NameEntry]? = nil, presets: [Int64: [Named]] = [:]) {
        self.documents = documents
        self.recipients = recipients
        self.presets = presets
    }

    func document(_ id: Int64) -> PaperDocument? { documents.first { $0.id == id } }

    /// As MatPaper: another recipient takes along what the one before had brought and brings its own, while the document waits.
    private func set(recipient id: Int64?, at index: Int) {
        let old = documents[index].recipient?.id
        documents[index].recipient = recipients?.first { $0.id == id }?.named
        guard documents[index].isPending, old != id else { return }
        let gone = Set(presets[old ?? 0, default: []].map(\.id))
        documents[index].tags = documents[index].tagList.filter { !gone.contains($0.id) } + presets[id ?? 0, default: []]
    }

    func set(_ documents: [PaperDocument], suggestions: Suggestions? = nil) {
        self.documents = documents
        self.suggestions = suggestions ?? self.suggestions
    }

    func answer(_ request: StubServer.Request) throws -> StubServer.Answer {
        let parts = request.path.split(separator: "/").map(String.init)
        switch parts.first {
        case "me":
            return .json(#"{"id": 1, "username": "a", "canWrite": true, "features": ["filing", "inbox"\#(recipients == nil ? "" : #", "recipients", "reasons""#)]}"#)
        case "documents" where parts.count == 1:
            let review = request.query["review"] == "archive" ? "reviewed" : request.query["review"]
            let list = documents.filter { $0.review == review }
            let page = Int(request.query["page"] ?? "") ?? 1, size = Int(request.query["pageSize"] ?? "") ?? 50
            return try .json(DocumentPage(items: Array(list.dropFirst((page - 1) * size).prefix(size)), total: list.count, page: page, pageSize: size))
        case "documents" where parts.last == "suggestions":
            return try .json(suggestions)
        case "documents":
            guard let index = documents.firstIndex(where: { String($0.id) == parts[1] }) else { return .missing }
            if request.method == "DELETE" {
                documents.remove(at: index)
                return StubServer.Answer(status: 204)
            }
            if request.method == "PATCH" {
                if let recipient = request.fields["recipient"] {
                    guard recipient == .null || recipients?.contains(where: { .int($0.id) == recipient }) == true else {
                        return .json(#"{"errors": {"recipient": "There is no recipient of that name."}}"#, status: 400)
                    }
                    set(recipient: recipients?.first { .int($0.id) == recipient }?.id, at: index)
                }
                if let review = request.fields["review"]?.string { documents[index].review = review }
            }
            return try .json(documents[index])
        case "recipients" where recipients != nil:
            return try .json(recipients)
        case "correspondents", "tags", "document-types", "projects", "storage-locations":
            return .json("[]")
        default:
            return .missing
        }
    }
}

extension XCTestCase {
    /// Waits for something other tasks bring about.
    @nonobjc @MainActor
    func until(_ what: String, _ isThere: () -> Bool) async throws {
        var isReached = isThere()
        for _ in 0..<200 where !isReached {
            try await Task.sleep(for: .milliseconds(25))
            isReached = isThere()
        }
        XCTAssertTrue(isReached, what)
    }
}

/// Holds something back until the test opens it.
actor Gate {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func pass() async {
        if isOpen { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func open() {
        isOpen = true
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

private final class StubProtocol: URLProtocol, @unchecked Sendable {
    final class Servers: @unchecked Sendable {
        private let lock = NSLock()
        private var known: [String: StubServer] = [:]
        func withLock<T>(_ work: (inout [String: StubServer]) -> T) -> T { lock.withLock { work(&known) } }
    }

    static let servers = Servers()
    private var work: Task<Void, Never>?

    private static func server(of request: URLRequest) -> StubServer? { servers.withLock { $0[request.url?.host() ?? ""] } }

    override class func canInit(with request: URLRequest) -> Bool { server(of: request) != nil }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let server = Self.server(of: request) else { return }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        // encoded, as it goes over the wire: a "?" in a path is none of the query
        let path = url.path(percentEncoded: true).replacingOccurrences(of: "/api/v1/", with: "")
        let question = StubServer.Request(method: request.httpMethod ?? "GET", path: path,
                                          query: Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first }),
                                          body: request.httpBody ?? request.httpBodyStream.map(Self.read) ?? Data())
        server.note(question)
        work = Task {
            do {
                let answer = question.isUnreadable ? StubServer.Answer(status: 400) : try await server.answer(question)
                guard !Task.isCancelled else { return }
                let headers = ["Content-Type": "application/json"].merging(answer.headers) { $1 }
                let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: headers)!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: answer.body)
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                client?.urlProtocol(self, didFailWithError: error)
            }
        }
    }

    override func stopLoading() { work?.cancel() }

    private static func read(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { data.append(buffer, count: count) }
        return data
    }
}
