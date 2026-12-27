import MatKit
import SwiftUI

/// Why a field has its value, in one line below it; a guess says so in words, not only by its colour.
struct ReasonLine: View {
    let reason: FieldReason
    /// What it is about, where one field has several values (the tags).
    var about: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: reason.isUnsure ? "exclamationmark.triangle" : reason.isGiven ? "info.circle" : "sparkles")
                .accessibilityHidden(true)
            Text(verbatim: Self.sentence(reason, about: about))
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.caption)
        .foregroundStyle(reason.isUnsure ? AnyShapeStyle(MatTheme.warningText) : AnyShapeStyle(.secondary))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("reason")
    }

    static func sentence(_ reason: FieldReason, about: String? = nil) -> String {
        let text = about.map { "\($0): \(reason.text)" } ?? reason.text
        return reason.isUnsure ? String(localized: "Please check: \(text)") : text
    }
}

/// What stands below a field: a reason, and what it is about where the field has several values (the tags).
struct SaidReason: Hashable {
    var about: String?
    let reason: FieldReason

    init?(_ reason: FieldReason?) {
        guard let reason else { return nil }
        self.reason = reason
    }

    init(_ reason: FieldReason, about: String) {
        self.reason = reason
        self.about = about
    }
}

/// A fact of a document in a list with what it was recognised by. What matters now stands below it; every other reason waits behind the mark at the label, and a tap on
/// the row opens it.
struct ReasonedFact<Value: View>: View {
    let label: String
    let reasons: [SaidReason]
    let value: Value
    @State private var isOpen = false

    init(_ label: String, reasons: [SaidReason], @ViewBuilder value: () -> Value) {
        self.label = label
        self.reasons = reasons
        self.value = value()
    }

    var body: some View {
        let waiting = reasons.filter { !$0.reason.isSaidAtOnce }
        if waiting.isEmpty {
            rows(reasons, isMarked: false)
        } else {
            Button {
                withAnimation(.snappy) { isOpen.toggle() }
            } label: {
                rows(isOpen ? reasons : reasons.filter(\.reason.isSaidAtOnce), isMarked: true)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint(Text("Tells why"))
            .accessibilityIdentifier("why-\(waiting[0].reason.field)")
        }
    }

    private func rows(_ shown: [SaidReason], isMarked: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent {
                value
            } label: {
                HStack(spacing: 5) {
                    Text(verbatim: label)
                    if isMarked {
                        Image(systemName: "sparkles")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                }
            }
            ForEach(shown, id: \.self) { ReasonLine(reason: $0.reason, about: $0.about) }
        }
    }
}

extension ReasonedFact where Value == Text {
    init(_ label: String, value: String?, reason: FieldReason?) {
        self.init(label, reasons: [SaidReason(reason)].compactMap { $0 }) { Text(verbatim: value ?? "–") }
    }
}

/// A menu of names, the one chosen as its title. iOS's own picker measures a name that wraps wrongly: with large letters the row had no room left above and below
/// the recipient, and the storage location was cut off in the middle.
struct NameMenu<Value: Hashable, Choices: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let label: Text
    let name: String
    @Binding var selection: Value
    @ViewBuilder let choices: Choices

    var body: some View {
        Menu {
            Picker(selection: $selection) { choices } label: { label }
        } label: {
            HStack(spacing: 4) {
                Text(verbatim: name)
                    .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
                Image(systemName: "chevron.up.chevron.down")
                    .imageScale(.small)
            }
        }
        .accessibilityLabel(label)
        .accessibilityValue(Text(verbatim: name))
    }
}

/// For whom a document is: one of the companies or persons of the archive. They are few, so a menu is enough; they are made in the browser.
struct RecipientPicker: View {
    let entries: [Named]
    /// The one the document has: it is offered also when it was deleted meanwhile.
    var current: Named?
    /// What no choice means.
    let none: String
    /// The choice is on its way to MatPaper.
    var isSending = false
    @Binding var selection: Int64?

    var body: some View {
        LabeledContent {
            HStack(spacing: 6) {
                if isSending { ProgressView() }
                NameMenu(label: Text("Recipient"), name: Self.choices(entries, current).first { $0.id == selection }?.name ?? none, selection: $selection) {
                    Text(verbatim: none).tag(Int64?.none)
                    ForEach(Self.choices(entries, current)) { recipient in
                        Text(verbatim: recipient.name).tag(Optional(recipient.id))
                    }
                }
                .disabled(isSending)
                .accessibilityIdentifier("recipient")
            }
        } label: {
            Text("Recipient")
        }
    }

    static func choices(_ entries: [Named], _ current: Named?) -> [Named] {
        var list = entries
        if let current, !list.contains(where: { $0.id == current.id }) { list.append(current) }
        return list.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
