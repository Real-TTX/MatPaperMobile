import Foundation

/// What `SmallPaper` says for `LayoutTests`: everything a MatPaper can have – archive numbers in two ranges, recipients, storage locations, suggestions with their
/// reasons, a group of rules, exports –, enough of it to scroll, and the long names people give. And the same letters as a library on a NAS nobody has.
enum FullPaper {
    static let answers: [String: String] = {
        var answers: [String: String] = [
            "me": """
            {"id": 1, "username": "admin@example.com", "displayName": "Kim Beispiel", "role": "Admin", "isAdmin": true, "canWrite": true, "keyName": "MatPaper (iOS)",
             "features": ["filing", "delete", "thumbnail", "inbox", "block", "trash", "names", "share", "tasks", "upload-filing", "number-ranges", "recipients", "reasons"],
             "archiveNumbers": {"enabled": true, "prefix": "ASN", "digits": 5, "ranges": [{"prefix": "ASN", "digits": 5}, {"prefix": "RE", "name": "Rechnungen", "digits": 5}]}}
            """,
            "documents?archive": list(filed + waiting.prefix(1)),
            "documents?pending": list(waiting),
            "documents?ignored": list(ignored),
            "documents?any": list(filed.filter { $0.number != nil }),
            "POST documents": #"{"documents": [{"name": "Scan.pdf", "status": "created", "id": 21}]}"#,
            "archive-numbers/next": #"{"number": 118, "text": "ASN 00118"}"#,
            "storage-locations": "[\(archive), {\"id\": 2, \"name\": \"Steuerunterlagen der letzten zehn Jahre\", \"isDefault\": false}]",
            "correspondents": names(["Stadtwerke Musterstadt Energie und Wasser GmbH", "Beispiel Versicherung", "Hausverwaltung Sonnenschein", "Zahnärztin Dr. Beispiel"]),
            "recipients": names(["Muster Handwerk GmbH", "Beispiel Immobilien GmbH", "Familie Beispiel"]),
            "document-types": names(["Rechnung", "Vertrag", "Bescheid"]),
            "projects": names(["Umbau Dachgeschoss", "Steuererklärung 2026"]),
            "tasks/imports": "[\(rule(1)), \(rule(2))]",
            "tasks/import-groups": "[\(group)]",
            "tasks/import-groups/1": group,
            "tasks/import-groups/1/runs": "[\(run(1, "success"))]",
            "tasks/import-groups/1/documents": brought,
            "tasks/exports": "[\(export), \(backup)]",
            "tasks/exports/1": export,
            "tasks/exports/2": backup,
            "tasks/runs": #"{"items": [\#((1...14).map { run($0, $0 == 2 ? "running" : $0 % 4 == 0 ? "failed" : "success") }.joined(separator: ","))], "total": 14}"#,
        ]
        for letter in filed + waiting + ignored {
            answers["documents/\(letter.id)"] = letter.json
            answers["documents/\(letter.id)/suggestions"] = suggestions
            answers["documents/\(letter.id)/text"] = (1...40).map { "Zeile \($0): Sehr geehrte Damen und Herren, anbei die Jahresabrechnung für Strom und Gas." }.joined(separator: "\n")
        }
        for id in 1...3 {
            answers["tasks/imports/\(id)"] = rule(id)
            answers["tasks/imports/\(id)/runs"] = "[\((1...5).map { run($0, "success") }.joined(separator: ","))]"
            answers["tasks/imports/\(id)/documents"] = brought
            answers["POST tasks/imports/\(id)/preview"] = preview
        }
        for id in 1...14 { answers["tasks/runs/\(id)"] = run(id, id == 2 ? "running" : "success") }
        return answers
    }()

    // MARK: - the letters

    private struct Letter {
        let id: Int
        let title: String
        var review = "reviewed"
        var number: Int?
        /// Found by a storage search: it can be ignored, and deleted it goes into the trash.
        var isFound = false

        var json: String {
            let isLong = id % 3 == 1
            let review = review
            return #"""
            {"id": \#(id), "title": "\#(title)", "review": "\#(review)", "date": "2026-12-\#(10 + id % 18)", "added": "2026-12-21T09:12:00Z",
             "correspondent": {"id": \#(isLong ? 1 : 2), "name": "\#(isLong ? "Stadtwerke Musterstadt Energie und Wasser GmbH" : "Beispiel Versicherung")"},
             "recipient": {"id": 1, "name": "Muster Handwerk GmbH"}, "documentType": {"id": 1, "name": "Rechnung"}, "project": {"id": 1, "name": "Umbau Dachgeschoss"},
             "tags": \#(tags(isLong ? 6 : id % 3)), "storageLocation": \#(archive), "owner": {"id": 1, "name": "Kim Beispiel"}, "isCommon": true,
             \#(number.map { #""archiveSerialNumber": \#($0), "archiveNumberPrefix": "ASN","# } ?? "")
             \#(isLong ? #""invoice": {"number": "RE-2026-004711-B", "net": 1049.16, "tax": 199.34, "gross": 1248.5, "currency": "EUR", "dueDate": "2027-01-10", "fromEInvoice": true},"# : "")
             "fileName": "2026-12-21 Jahresabrechnung Strom und Gas \#(id).pdf", "contentType": "application/pdf", "fileSize": 184320, "pageCount": 2,
             "contentHash": "h\#(id)", "isStaged": \#(review == "pending" && !isFound), "canEdit": true, "isOwner": true, "processing": "done"}
            """#
        }

        /// As a file of a library with its `.matpaper.json`.
        var file: String {
            let isLong = id % 3 == 1, folder = review == "pending" ? "Eingang" : "2026/Stadtwerke Musterstadt Energie und Wasser GmbH"
            return #"""
            {"path": "\#(folder)/2026-12-21 \#(title).pdf", "size": 184320, "modified": "2026-12-21T09:12:00Z", "sidecarModified": "2026-12-21T09:12:00Z",
             "meta": {"title": "\#(title)", "date": "2026-12-\#(10 + id % 18)", "documentType": "Rechnung", "recipient": "Muster Handwerk GmbH", "knowsRecipient": true,
             "correspondent": "\#(isLong ? "Stadtwerke Musterstadt Energie und Wasser GmbH" : "Beispiel Versicherung")", "project": "Umbau Dachgeschoss",
             "tags": [\#(tagNames.prefix(isLong ? 6 : id % 3).map { "\"\($0.0)\"" }.joined(separator: ","))], "reviewed": \#(review != "pending"), "contentHash": "h\#(id)",
             "isEInvoice": \#(isLong)\#(isLong ? #", "invoiceNumber": "RE-2026-004711-B", "grossAmount": 1248.5, "currency": "EUR""# : "")}}
            """#
        }
    }

    private static let filed = ["Jahresabrechnung Strom und Gas 2026 für die Wohnung im Dachgeschoss", "Police Hausrat", "Garantieschein Waschmaschine", "Mietvertrag Stellplatz",
                                "Einkommensteuerbescheid 2025", "Beitragsrechnung Haftpflicht", "Protokoll der Eigentümerversammlung", "Kostenvoranschlag Zahnersatz",
                                "Abschlagsplan Wasser", "Kaufvertrag Lastenrad", "Wartung der Gastherme", "Kündigung Mobilfunk", "Rechnung Dachdecker", "Impfausweis"]
        .enumerated().map { Letter(id: $0.offset + 1, title: $0.element, number: $0.offset < 6 ? $0.offset + 1 : nil) }
    private static let waiting = ["Scan vom Küchentisch mit einem ziemlich langen Titel aus der ersten Zeile", "Einladung zur Versammlung", "Rechnung Gartenbau", "Quittung Bäckerei",
                                  "Schreiben der Krankenkasse", "Lieferschein", "Mahnung"]
        .enumerated().map { Letter(id: $0.offset + 21, title: $0.element, review: "pending", isFound: $0.offset % 2 == 1) }
    private static let ignored = [Letter(id: 31, title: "Werbung vom Baumarkt", review: "ignored", isFound: true)]

    private static func list(_ letters: some Collection<Letter>) -> String {
        #"{"items": [\#(letters.map(\.json).joined(separator: ","))], "total": \#(letters.count), "page": 1, "pageSize": 50}"#
    }

    private static let archive = #"{"id": 1, "name": "Archiv auf dem Server im Keller", "isDefault": true}"#
    private static let tagNames = [("Steuer", "#c0392b"), ("Haus und Garten", "#27ae60"), ("Versicherung", "#2980b9"), ("Gewährleistung", "#8e44ad"), ("Nebenkosten 2026", "#d35400"),
                                   ("Zur Wiedervorlage", "#16a085")]

    private static func tags(_ count: Int) -> String {
        "[" + tagNames.prefix(count).enumerated().map { #"{"id": \#($0.offset + 1), "name": "\#($0.element.0)", "color": "\#($0.element.1)"}"# }.joined(separator: ",") + "]"
    }

    private static func names(_ names: [String]) -> String {
        "[" + names.enumerated().map { #"{"id": \#($0.offset + 1), "name": "\#($0.element)", "documentCount": \#(12 - $0.offset)}"# }.joined(separator: ",") + "]"
    }

    /// A guess, a name to choose, a number read from the label.
    private static let suggestions = """
    {"correspondents": ["Stadtwerke Musterstadt Kundenservice Abrechnung", "Energie und Wasser"], "existingCorrespondent": {"id": 3, "name": "Hausverwaltung Sonnenschein"},
     "archiveSerialNumber": 117, "archiveNumberPrefix": "RE",
     "reasons": [{"field": "recipient", "source": "text", "kind": "name", "value": "Muster Handwerk", "unsure": true},
                 {"field": "correspondent", "source": "marks", "kind": "iban", "value": "DE02 1203 0000 0000 2020 51"},
                 {"field": "type", "source": "learned", "kind": "similar", "count": 4}, {"field": "date", "source": "text", "value": "21.12.2026"},
                 {"field": "tag:1", "source": "preset", "recipient": {"id": 1, "name": "Muster Handwerk GmbH"}}]}
    """

    // MARK: - the tasks

    private static let lastRun = #""lastRun": {"id": 1, "state": "success", "startedAt": "2026-12-21T07:00:00Z", "itemsProcessed": 3}, "nextRun": "2026-12-27T07:00:00Z", "busy": false"#
    private static let target = #""storageLocation": \#(archive), "owner": {"id": 1, "name": "Kim Beispiel"}, "tags": \#(tags(6)), "isCommon": true, "skipInbox": false"#

    private static func rule(_ id: Int) -> String {
        id == 1
            ? #"""
            {"id": 1, "name": "Rechnungen aus dem Postfach der Buchhaltung", "type": "imap", "enabled": true, "cron": "0 8 * * *", "hasSyncState": true, "documentCount": 128, \#(lastRun), \#(target),
             "correspondent": {"id": 1, "name": "Stadtwerke Musterstadt Energie und Wasser GmbH"}, "documentType": {"id": 1, "name": "Rechnung"},
             "mail": {"host": "imap.buero-mustermann.example.com", "folder": "INBOX/Rechnungen", "fromFilter": "rechnung@stadtwerke-musterstadt.example.com", "subjectFilter": "Rechnung",
                      "attachmentExtensions": "pdf, xml", "onlyUnread": true, "importBodyAsPdf": true, "markSeen": true, "postAction": "move", "moveToFolder": "INBOX/Rechnungen/Archiv"}}
            """#
            : #"""
            {"id": \#(id), "name": "\#(id == 2 ? "Scanner im Flur" : "Lieferscheine")", "type": "filesystem", "enabled": \#(id == 3), "cron": "*/15 * * * *", "documentCount": 12, \#(lastRun), \#(target),
             \#(id == 3 ? #""group": {"id": 1, "name": "Büro"},"# : "")
             "filesystem": {"sourcePath": "/data/scanner/eingang/flur", "pattern": "*.pdf", "recursive": true, "postAction": "delete"}}
            """#
    }

    private static let group = """
    {"id": 1, "name": "Büro", "enabled": true, "cron": "0 7 * * *", \(lastRun), \(target), "source": {"type": "smb", "share": "Scans", "path": "Eingang/Büro"},
     "rules": [{"id": 3, "name": "Lieferscheine", "type": "smb", "enabled": true, "priority": 1}, {"id": 2, "name": "Rechnungen vom Netzlaufwerk der Werkstatt", "type": "smb", "enabled": false, "priority": 2}]}
    """
    private static let export = """
    {"id": 1, "name": "Steuerunterlagen für die Kanzlei", "type": "export", "enabled": true, "cron": "0 6 1 * *", \(lastRun),
     "export": {"tags": \(tags(2)), "documentType": {"id": 1, "name": "Rechnung"}, "targetLocation": \(archive), "pathTemplate": "{year}/{correspondent}/{date} {title}"}}
    """
    private static let backup = """
    {"id": 2, "name": "Nachts sichern", "type": "backup", "enabled": true, "cron": "0 2 * * *", \(lastRun),
     "backup": {"toMatCloud": false, "targetPath": "/backup/matpaper", "includeConfig": true, "includeDocuments": true, "retention": 14}}
    """
    private static let brought = #"{"total": 14, "items": [{"id": 1, "title": "Jahresabrechnung Strom und Gas 2026", "added": "2026-12-21T09:12:00Z"}, {"id": 2, "title": "Police Hausrat", "added": "2026-12-20T09:12:00Z"}]}"#
    private static let preview = """
    {"ok": true, "total": 24, "scanned": 500, "truncated": true, "items": [\((1...12).map {
        #"{"title": "Ihre Rechnung Nr. 2026-\#($0) der Stadtwerke Musterstadt Energie und Wasser GmbH", "detail": "rechnung@stadtwerke-musterstadt.example.com", "date": "2026-12-20T09:12:00Z", "extra": "2 Anhänge"}"#
    }.joined(separator: ","))]}
    """

    private static func run(_ id: Int, _ state: String) -> String {
        #"""
        {"id": \#(id), "kind": "\#(id % 5 == 0 ? "export" : "import")", "taskId": 1, "taskName": "\#(id % 5 == 0 ? "Nachts sichern" : "Rechnungen aus dem Postfach der Buchhaltung")", "state": "\#(state)",
         "startedAt": "2026-12-21T07:00:00Z", "durationSeconds": 72, "itemsProcessed": 128,
         "log": "\#((1...20).map { "08:00:\(10 + $0) Nachricht \($0) von rechnung@stadtwerke-musterstadt.example.com, 2 Anhänge" }.joined(separator: "\\n"))"}
        """#
    }

    // MARK: - the library on a NAS

    /// What the app would have kept of it (`MATPAPER_NAS_SNAPSHOT`).
    static let library = """
    {"manifest": {"id": "l1", "name": "Familienablage", "formatVersion": 1}, "recipients": [{"name": "Muster Handwerk GmbH"}, {"name": "Familie Beispiel"}],
     "catalog": {"correspondents": [], "documentTypes": [], "projects": [], "tags": [\(tagNames.map { #"{"name": "\#($0.0)", "color": "\#($0.1)"}"# }.joined(separator: ","))]},
     "searches": [{"id": "s1", "name": "Steuer 2026", "scope": "all", "filter": {"tags": ["Steuer"]}}, {"id": "s2", "name": "Offene Rechnungen", "scope": "all"}],
     "files": [\((filed + waiting).map(\.file).joined(separator: ","))], "refreshed": "2026-12-26T09:00:00Z"}
    """
}
