import Foundation
import MatKit

// MatPaper's own imports and exports (MatPaper docs/API.md "Import, export and connections"): instance-wide, for administrators – `/me` lists
// the feature `tasks`. The phone shows them, runs and stops them, switches them on and off, starts a rule over and shows the history with its log
// (as MatPaper Desktop's page Aufgaben › In MatPaper); the forms of a rule (mailboxes, shares, passwords) stay in MatPaper in the browser.

/// The latest run of a task as the lists give it.
struct TaskRunInfo: Codable, Hashable, Sendable {
    let id: Int64?
    let state: String
    let startedAt: String?
    let finishedAt: String?
    let itemsProcessed: Int?

    var started: Date? { startedAt.flatMap(ISODate.parse) }
}

/// Where a folder rule looks (`filesystem`).
struct FolderSource: Codable, Hashable, Sendable {
    var sourcePath: String?
    var pattern: String?
    var recursive: Bool?
    var postAction: String?
    var moveToPath: String?
}

/// Where a mail rule looks (`mail`, for `imap` and `pop3`).
struct MailSource: Codable, Hashable, Sendable {
    var connection: Named?
    var host: String?
    var port: Int?
    var username: String?
    var folder: String?
    var onlyUnread: Bool?
    var fromFilter: String?
    var toFilter: String?
    var subjectFilter: String?
    /// Regular expressions the sender and the subject have to match besides.
    var senderRegex: String?
    var subjectRegex: String?
    var attachmentExtensions: String?
    var importBodyAsPdf: Bool?
    /// What happens to a mail afterwards; `markSeen`, `flag` and `move` only in an IMAP mailbox.
    var markSeen: Bool?
    var flag: Bool?
    var postAction: String?
    var moveToFolder: String?
}

/// Where a share rule looks (`smb`).
struct ShareSource: Codable, Hashable, Sendable {
    var connection: Named?
    var host: String?
    var share: String?
    var path: String?
    var pattern: String?
    var recursive: Bool?
    var postAction: String?
    var moveToPath: String?
}

/// An import rule; the list has `id` … `nextRun`, a rule asked by its id everything.
struct ImportRule: Codable, Hashable, Identifiable, Sendable {
    let id: Int64
    var name: String
    var type: String
    var enabled: Bool
    var cron: String?
    var group: Named?
    var priority: Int?
    var busy: Bool?
    var lastRun: TaskRunInfo?
    var nextRun: String?
    var hasSyncState: Bool?
    var documentCount: Int?
    var storageLocation: Named?
    var correspondent: Named?
    var documentType: Named?
    var project: Named?
    var tags: [Named]?
    var owner: Named?
    var skipInbox: Bool?
    var isCommon: Bool?
    var lookbackMode: String?
    var lookbackDays: Int?
    var lookbackDate: String?
    var maxPerRun: Int?
    var filesystem: FolderSource?
    var mail: MailSource?
    var smb: ShareSource?

    var isBusy: Bool { busy == true }
}

/// A group of rules: one source and target, run in order.
struct ImportGroup: Codable, Hashable, Identifiable, Sendable {
    struct Source: Codable, Hashable, Sendable {
        var type: String?
        var connection: Named?
        var share: String?
        var path: String?
    }

    struct Rule: Codable, Hashable, Identifiable, Sendable {
        let id: Int64
        var name: String
        var type: String?
        var enabled: Bool?
        var priority: Int?
        var lastRun: TaskRunInfo?
    }

    let id: Int64
    var name: String
    var enabled: Bool
    var cron: String?
    var busy: Bool?
    var lastRun: TaskRunInfo?
    var nextRun: String?
    var source: Source?
    var storageLocation: Named?
    var owner: Named?
    var isCommon: Bool?
    var skipInbox: Bool?
    var project: Named?
    var tags: [Named]?
    var rules: [Rule]?

    var isBusy: Bool { busy == true }
}

/// An export task: a copy of chosen documents into a storage location, or a backup.
struct ExportTask: Codable, Hashable, Identifiable, Sendable {
    struct Backup: Codable, Hashable, Sendable {
        /// It goes to MatCloud: `targetPath` is empty then, or the folder it went into before. An older MatPaper does not say.
        var toMatCloud: Bool?
        var targetPath: String?
        var includeConfig: Bool?
        var includeDocuments: Bool?
        var retention: Int?
    }

    struct Export: Codable, Hashable, Sendable {
        var tags: [Named]?
        var correspondent: Named?
        var documentType: Named?
        var project: Named?
        var owner: Named?
        var sourceLocation: Named?
        var sourceFolder: String?
        var targetLocation: Named?
        var pathTemplate: String?
    }

    let id: Int64
    var name: String
    var type: String
    var enabled: Bool
    var cron: String?
    var busy: Bool?
    var lastRun: TaskRunInfo?
    var nextRun: String?
    var backup: Backup?
    var export: Export?

    var isBusy: Bool { busy == true }
}

/// A run of the history (System → Task history); `log` only when asked by its id.
struct TaskRun: Codable, Hashable, Identifiable, Sendable {
    let id: Int64
    var kind: String
    var taskId: Int64?
    var taskName: String?
    var state: String
    var startedAt: String?
    var finishedAt: String?
    var durationSeconds: Double?
    var itemsProcessed: Int?
    var log: String?

    var started: Date? { startedAt.flatMap(ISODate.parse) }
    var isRunning: Bool { state == "running" }
}

struct TaskRunPage: Codable, Sendable {
    var items: [TaskRun]
    var total: Int
    var page: Int?
    var pageSize: Int?
}

/// What a rule (or group) brought in.
struct ImportedDocuments: Codable, Sendable {
    struct Item: Codable, Hashable, Identifiable, Sendable {
        let id: Int64
        var title: String
        var added: String?
    }

    var total: Int
    var items: [Item]
}

/// The dry run of a rule: what in its source matches it, also what it has brought in already (MatPaper leaves out where the rule stopped).
struct ImportPreview: Codable, Sendable {
    struct Item: Codable, Hashable, Sendable {
        var title: String?
        var detail: String?
        var date: String?
        var extra: String?
    }

    var ok: Bool
    var error: String?
    /// How many match, of how many it looked at.
    var total: Int?
    var scanned: Int?
    /// There is more in the source than it looked at.
    var truncated: Bool?
    var items: [Item]?
}

/// `{ "ok": true, "message": "Task queued" }`
struct TaskAnswer: Codable, Sendable {
    var ok: Bool?
    var message: String?
}

/// The kinds of the history and of `runs/cancel`.
enum TaskKind: String, Sendable {
    case `import`
    case importGroup = "importgroup"
    case export
    case scan
    case align
}

extension PaperAPI {
    func importRules() async throws -> [ImportRule] { try await client.get("tasks/imports") }
    func importRule(_ id: Int64) async throws -> ImportRule { try await client.get("tasks/imports/\(id)") }
    func importGroups() async throws -> [ImportGroup] { try await client.get("tasks/import-groups") }
    func importGroup(_ id: Int64) async throws -> ImportGroup { try await client.get("tasks/import-groups/\(id)") }
    func exportTasks() async throws -> [ExportTask] { try await client.get("tasks/exports") }
    func exportTask(_ id: Int64) async throws -> ExportTask { try await client.get("tasks/exports/\(id)") }

    /// Run now (`202`; `409` while it waits or runs).
    @discardableResult
    func runTask(_ kind: TaskKind, _ id: Int64) async throws -> TaskAnswer {
        try await answer(client.request("\(Self.path(kind))/\(id)/run", method: "POST"))
    }

    /// Stops what runs or waits for that task (also a run still in the queue).
    @discardableResult
    func cancelTask(_ kind: TaskKind, _ id: Int64) async throws -> TaskAnswer {
        let body = JSONValue.object(["kind": .string(kind.rawValue), "taskId": .int(id)]).encoded()
        return try await answer(client.request("tasks/runs/cancel", method: "POST", json: body))
    }

    @discardableResult
    func cancelRun(_ id: Int64) async throws -> TaskAnswer {
        try await answer(client.request("tasks/runs/\(id)/cancel", method: "POST"))
    }

    /// Switches a rule, a group or an export on or off (`PATCH` of `enabled` only).
    func setEnabled(_ kind: TaskKind, _ id: Int64, _ enabled: Bool) async throws {
        let body = JSONValue.object(["enabled": .bool(enabled)]).encoded()
        try await client.send(client.request("\(Self.path(kind))/\(id)", method: "PATCH", json: body))
    }

    /// Start over: the rule forgets where it stopped and may bring documents deleted since again.
    @discardableResult
    func resetTask(_ kind: TaskKind, _ id: Int64) async throws -> TaskAnswer {
        try await answer(client.request("\(Self.path(kind))/\(id)/reset", method: "POST"))
    }

    func taskRuns(of kind: TaskKind, _ id: Int64, limit: Int = 8) async throws -> [TaskRun] {
        try await client.get("\(Self.path(kind))/\(id)/runs", query: [URLQueryItem(name: "limit", value: String(limit))])
    }

    func importedDocuments(of kind: TaskKind, _ id: Int64, limit: Int = 10) async throws -> ImportedDocuments {
        try await client.get("\(Self.path(kind))/\(id)/documents", query: [URLQueryItem(name: "limit", value: String(limit))])
    }

    func previewImport(_ id: Int64, window: Int = 500) async throws -> ImportPreview {
        let body = JSONValue.object(["window": .int(Int64(window))]).encoded()
        return try MatClient.decoder.decode(ImportPreview.self, from: await ask("POST", "tasks/imports/\(id)/preview", json: body))
    }

    /// The history, newest first; `state` `failed`, `running` … or nil for all.
    func history(state: String? = nil, page: Int = 1, pageSize: Int = 50) async throws -> TaskRunPage {
        var query = [URLQueryItem(name: "page", value: String(page)), URLQueryItem(name: "pageSize", value: String(pageSize))]
        if let state { query.append(URLQueryItem(name: "state", value: state)) }
        return try await client.get("tasks/runs", query: query)
    }

    func taskRun(_ id: Int64) async throws -> TaskRun { try await client.get("tasks/runs/\(id)") }

    private static func path(_ kind: TaskKind) -> String {
        switch kind {
        case .import: return "tasks/imports"
        case .importGroup: return "tasks/import-groups"
        case .export: return "tasks/exports"
        case .scan, .align: return "tasks/storage-locations"
        }
    }

    private func answer(_ request: URLRequest) async throws -> TaskAnswer {
        let (data, _) = try await client.send(request)
        return (try? MatClient.decoder.decode(TaskAnswer.self, from: data)) ?? TaskAnswer(ok: true, message: nil)
    }
}

/// A schedule of MatPaper (five cron fields in the time zone of the instance) in words, as MatPaper Desktop says it.
enum CronText {
    static func describe(_ cron: String?) -> String {
        guard let cron = cron?.trimmingCharacters(in: .whitespaces), !cron.isEmpty else {
            return String(localized: "Only by hand")
        }

        let parts = cron.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard parts.count == 5 else { return cron }
        let (minute, hour, day, month, weekday) = (parts[0], parts[1], parts[2], parts[3], parts[4])
        func number(_ text: String) -> Int? { text.allSatisfy(\.isNumber) ? Int(text) : nil }
        func time() -> String {
            var components = DateComponents()
            components.hour = number(hour)
            components.minute = number(minute)
            let date = Calendar.current.date(from: components) ?? Date()
            return date.formatted(date: .omitted, time: .shortened)
        }

        if minute.hasPrefix("*/"), let every = Int(minute.dropFirst(2)), hour == "*", day == "*", month == "*", weekday == "*" {
            return String(localized: "Every \(every) minutes")
        }
        if let at = number(minute), hour == "*", day == "*", month == "*", weekday == "*" {
            return String(localized: "Hourly at minute \(at)")
        }
        if number(minute) != nil, number(hour) != nil, day == "*", month == "*" {
            if weekday == "*" {
                return String(localized: "Daily at \(time())")
            }
            if let value = number(weekday), (0...7).contains(value) {
                let name = Calendar.current.weekdaySymbols[value % 7]
                return String(localized: "Every \(name) at \(time())")
            }
        }
        if number(minute) != nil, number(hour) != nil, let dayOfMonth = number(day), month == "*", weekday == "*" {
            return String(localized: "Monthly on day \(dayOfMonth) at \(time())")
        }
        return cron
    }
}
