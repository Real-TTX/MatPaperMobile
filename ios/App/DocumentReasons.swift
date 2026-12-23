import Foundation

extension FieldReason {
    /// The fields whose reasons this app shows, as MatPaper calls them.
    enum Field: String {
        case recipient, correspondent, type, date, title, amount, number, due, project, location
    }

    var tagID: Int64? { field.hasPrefix("tag:") ? Int64(field.dropFirst(4)) : nil }
    var isUnsure: Bool { unsure == true }
    /// Set by an import, not recognised.
    var isGiven: Bool { source == "import" }
    /// What a person entered or has confirmed needs no reason.
    fileprivate var isShown: Bool { confirmed != true && source != "user" }
    /// It proposes a name for the correspondent, which is still empty.
    fileprivate var isName: Bool { field == Field.correspondent.rawValue && source == "ai" && value?.isEmpty == false }

    /// Said below its field at once; every other reason waits behind a tap.
    var isSaidAtOnce: Bool {
        isUnsure || source == "preset" || field == Field.recipient.rawValue || field == Field.correspondent.rawValue
    }

    /// The reason in one sentence, in the words of the browser (MatPaper's `FieldReasons`). One of a later MatPaper this app does not know is said by its source.
    var text: String {
        func with(_ sentence: (String) -> String, _ short: @autoclosure () -> String) -> String {
            guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return short() }
            return sentence(value)
        }
        switch (source, kind) {
        case ("import", _), (_, "rule"):
            return String(localized: "Set by the import")
        case ("preset", _):
            return recipient.map { String(localized: "Preset of \($0.name)") } ?? String(localized: "Preset of the recipient")
        case ("ai", _), (_, "ai"):
            return with({ String(localized: "Suggested by MatAi: \($0)") }, String(localized: "Suggested by MatAi"))
        case (_, "habit"):
            return String(localized: "As with the other documents of this correspondent")
        case (_, "similar"), ("learned", _):
            return learned
        case (_, "buyer"):
            return with({ String(localized: "Buyer of the e-invoice: \($0)") }, String(localized: "Buyer of the e-invoice"))
        case (_, "seller"):
            return with({ String(localized: "Seller of the e-invoice: \($0)") }, String(localized: "Seller of the e-invoice"))
        case (_, "vat"):
            return with({ String(localized: "VAT ID \($0) found") }, String(localized: "VAT ID found"))
        case (_, "tax"):
            return with({ String(localized: "Tax number \($0) found") }, String(localized: "Tax number found"))
        case (_, "iban"):
            return with({ String(localized: "IBAN \($0) found") }, String(localized: "IBAN found"))
        case (_, "customer"):
            return with({ String(localized: "Customer number \($0) found") }, String(localized: "Customer number found"))
        case (_, "mail"):
            return with({ String(localized: "Mail address \($0) found") }, String(localized: "Mail address found"))
        case (_, "address"):
            return String(localized: "Name and address in the address field")
        case (_, "name"):
            return with({ String(localized: "Name in the text: \($0)") }, String(localized: "Name in the text"))
        case (_, "sender"):
            return field == Field.recipient.rawValue ? String(localized: "Is the sender of this letter") : String(localized: "This letter was written to them")
        case (_, "keyword"):
            return with({ String(localized: "Keyword in the text: \($0)") }, String(localized: "Keyword in the text"))
        case (_, "label"):
            return with({ String(localized: "In the text: \($0)") }, String(localized: "Read from the text"))
        case (_, "position"):
            if field == Field.title.rawValue { return String(localized: "Subject line of the letter") }
            return with({ String(localized: "At the top of the letter: \($0)") }, String(localized: "At the top of the letter"))
        case (_, "file"):
            return String(localized: "From the file name")
        case ("einvoice", _):
            return String(localized: "From the e-invoice")
        case ("marks", _):
            return String(localized: "Known by its details")
        default:
            return String(localized: "Read from the text")
        }
    }

    /// "As with 3 confirmed documents (same IBAN, tax number)".
    private var learned: String {
        let count = count ?? 1
        let text = count > 1 ? String(localized: "As with \(count) confirmed documents") : String(localized: "As with a confirmed document")
        var same: [String] = []
        for name in (identifiers ?? []).compactMap(Self.identifier) where !same.contains(name) { same.append(name) }
        return same.isEmpty ? text : "\(text) (\(String(localized: "same \(same.joined(separator: ", "))")))"
    }

    private static func identifier(_ kind: String) -> String? {
        switch kind {
        case "iban": String(localized: "IBAN")
        case "vat": String(localized: "VAT ID")
        case "tax": String(localized: "tax number")
        case "web": String(localized: "web address")
        case "ref": String(localized: "customer number")
        case "mail": String(localized: "mail address")
        default: nil
        }
    }
}

/// Why the fields of a document have their values. A reason belongs to the value it was read with: another one in the field has none.
struct DocumentReasons: Equatable, Sendable {
    private let list: [FieldReason]
    private let about: PaperDocument

    /// `about`: the document the reasons came with.
    init(_ reasons: [FieldReason]?, about: PaperDocument) {
        list = (reasons ?? []).filter(\.isShown)
        self.about = about
    }

    func of(_ field: FieldReason.Field, in document: PaperDocument) -> FieldReason? {
        guard let reason = list.first(where: { $0.field == field.rawValue }) else { return nil }
        let value = document.value(of: field)
        guard value == about.value(of: field), value != nil || reason.isName else { return nil }
        return reason
    }

    /// The reasons of the tags the document has, each with the names it is about: a recipient brings several at once.
    func ofTags(in document: PaperDocument) -> [SaidReason] {
        var found: [(names: [String], reason: FieldReason)] = []
        for tag in document.tagList {
            guard let reason = list.first(where: { $0.tagID == tag.id }) else { continue }
            if let index = found.firstIndex(where: { $0.reason.text == reason.text && $0.reason.isUnsure == reason.isUnsure }) {
                found[index].names.append(tag.name)
            } else {
                found.append((names: [tag.name], reason: reason))
            }
        }
        return found.map { SaidReason($0.reason, about: $0.names.joined(separator: ", ")) }
    }

    /// The name MatAi read for the correspondent, while it is empty.
    func proposedCorrespondent(in document: PaperDocument) -> String? {
        guard document.correspondent == nil else { return nil }
        return list.first(where: \.isName)?.value
    }
}

private extension PaperDocument {
    /// What a field holds, to compare it.
    func value(of field: FieldReason.Field) -> String? {
        switch field {
        case .recipient: recipient.map { "\($0.id)" }
        case .correspondent: correspondent.map { "\($0.id)" }
        case .type: documentType.map { "\($0.id)" }
        case .date: date.map { String($0.prefix(10)) }
        case .title: title
        case .amount: invoice?.gross.map { "\($0)" }
        case .number: invoice?.number
        case .due: invoice?.dueDate
        case .project: project.map { "\($0.id)" }
        case .location: storageLocation.map { "\($0.id)" }
        }
    }
}
