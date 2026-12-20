import Foundation

/// A number range of the archive numbers (MatPaper's "Nummernkreis"): the letters on the label tell the ranges apart, what it is for, the digits.
struct NumberRange: Codable, Hashable, Identifiable, Sendable {
    let prefix: String
    var name: String?
    var digits: Int?

    var id: String { prefix }

    /// The letters of a number that names none: a metadata file or a MatPaper from before there were several ranges.
    static let defaultPrefix = "ASN"
    static let standard = NumberRange(prefix: defaultPrefix, name: nil, digits: 5)

    /// In a list: `RE – Rechnungen`, just the letters without a name.
    var title: String {
        guard let name, !name.isEmpty else { return prefix }
        return "\(prefix) – \(name)"
    }

    func isCalled(_ letters: String) -> Bool { prefix.caseInsensitiveCompare(letters) == .orderedSame }

    /// A number as it is written on a label: `RE 00017`.
    func text(_ number: Int64) -> String {
        let digits = String(number)
        let padded = String(repeating: "0", count: max((self.digits ?? 5) - digits.count, 0)) + digits
        return prefix.isEmpty ? padded : "\(prefix) \(padded)"
    }
}

/// The number of a paper original with the letters of its range. Without letters (a bare 17 was scanned or typed) it is meant in any range.
struct ArchiveNumber: Hashable, Sendable {
    let prefix: String?
    let number: Int64

    init(_ prefix: String?, _ number: Int64) {
        self.prefix = prefix
        self.number = number
    }

    /// Whether a document with the number `other` is the one looked for (an older MatPaper says no letters: the number decides).
    func matches(_ other: ArchiveNumber?) -> Bool {
        guard let other, other.number == number else { return false }
        guard let prefix, let letters = other.prefix else { return true }
        return prefix.caseInsensitiveCompare(letters) == .orderedSame
    }

    /// As its label says it.
    func text(in ranges: [NumberRange]) -> String {
        guard let prefix else { return (ranges.first ?? .standard).text(number) }
        return (ranges.first { $0.isCalled(prefix) } ?? NumberRange(prefix: prefix, name: nil, digits: 5)).text(number)
    }

    /// The letters and the number of a label (`RE00017`, `re 17`, `RE-17`), whatever the letters are; nil for anything else.
    static func label(_ text: String) -> ArchiveNumber? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let regex = try? NSRegularExpression(pattern: "^([A-Za-z]{1,8})[\\s\\-_:]*(\\d{1,12})$"),
              let found = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
              let letters = Range(found.range(at: 1), in: trimmed), let digits = Range(found.range(at: 2), in: trimmed),
              let number = Int64(trimmed[digits]), number > 0 else {
            return nil
        }
        return ArchiveNumber(String(trimmed[letters]), number)
    }
}
