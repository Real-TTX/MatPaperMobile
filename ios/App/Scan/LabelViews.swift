import MatKit
import SwiftUI

/// The frame of a code in the picture: green for an archive number label, white for any other code.
struct CodeBox: View {
    let box: CGRect
    let frame: CGSize
    let isLabel: Bool

    var body: some View {
        GeometryReader { geometry in
            let map = PictureMapping(frame: frame, view: geometry.size)
            let origin = map.point(CGPoint(x: box.minX, y: box.minY))
            let end = map.point(CGPoint(x: box.maxX, y: box.maxY))
            let rect = CGRect(x: origin.x, y: origin.y, width: end.x - origin.x, height: end.y - origin.y).insetBy(dx: -10, dy: -10)
            RoundedRectangle(cornerRadius: 10)
                .stroke(isLabel ? MatTheme.paperGreen : .white.opacity(0.8), lineWidth: 4)
                .background(RoundedRectangle(cornerRadius: 10).fill((isLabel ? MatTheme.paperGreen : .white).opacity(0.15)))
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
        }
        .allowsHitTesting(false)
    }
}

/// What a label read says – the number, the document that has it (or none) – and what comes next. It waits for a tap, as MatPaper's web scanner.
struct LabelResultCard: View {
    let result: LabelReader.Result
    let labels: LabelSetup
    let again: () -> Void
    let open: (Int64) -> Void
    let pick: (ArchiveNumber) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let number = result.number {
                HStack(spacing: 8) {
                    Image(systemName: "qrcode")
                        .foregroundStyle(MatTheme.paperGreenText)
                    Text(verbatim: labels.text(number))
                        .font(.headline.monospacedDigit())
                        .accessibilityIdentifier("labelNumber")
                    Spacer()
                    if case .looking = result { ProgressView() }
                }
            }

            content

            // with large letters one below the other: beside one another their words were cut off
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { choices(beside: primary != nil) }
                VStack(spacing: 10) { choices(beside: false) }
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .frame(maxWidth: 520)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("labelResult")
    }

    /// Beside one another the first has the width of its words and the other one the rest: halves cut the longer words off.
    @ViewBuilder
    private func choices(beside: Bool) -> some View {
        Button(action: again) {
            Label("Scan again", systemImage: "arrow.counterclockwise")
                .font(.body.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: beside ? nil : .infinity, minHeight: 34)
        }
        .buttonStyle(.bordered)
        .fixedSize(horizontal: beside, vertical: false)
        .accessibilityIdentifier("labelAgain")
        if let action = primary {
            Button(action: action.run) {
                Text(action.title)
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.borderedProminent)
            .tint(MatTheme.paperGreen)
            .accessibilityIdentifier("labelPrimary")
        }
    }

    @ViewBuilder
    private var content: some View {
        switch result {
        case .other, .looking:
            EmptyView()
        case .found(_, let document):
            if case .pick(let documentID, _) = labels.purpose, document.id != documentID {
                Label {
                    Text("This number belongs to “\(document.title)” already.")
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                .font(.subheadline)
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "doc.text")
                        .font(.title2)
                        .foregroundStyle(MatTheme.paperGreenText)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: document.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(2)
                        if let line = detail(document) {
                            Text(verbatim: line)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                }
                .accessibilityIdentifier("labelDocument")
            }
        case .missing:
            Text(labels.isPick ? "No document has this number yet – it is free." : "No document has this number.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        case .failed(_, let message):
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.subheadline)
                .foregroundStyle(MatTheme.errorText)
        }
    }

    private struct Action {
        let title: String
        let run: () -> Void
    }

    private var primary: Action? {
        switch (labels.purpose, result) {
        case (.find, .found(_, let document)):
            return Action(title: String(localized: "Open")) { open(document.id) }
        case (.pick(let documentID, _), .found(let number, let document)) where document.id == documentID:
            return Action(title: String(localized: "Use")) { pick(number) }
        case (.pick, .missing(let number)), (.pick, .failed(let number, _)):
            return Action(title: String(localized: "Use")) { pick(number) }
        default:
            return nil
        }
    }

    private func detail(_ document: PaperDocument) -> String? {
        let parts = [document.correspondent?.name, document.day.map(Format.day)].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
