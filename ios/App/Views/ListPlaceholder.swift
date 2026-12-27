import MatKit
import SwiftUI

/// What stands in the middle of a list without rows: it loads, it could not be loaded (and can be tried again), or there is nothing (`empty`).
struct ListPlaceholder<Empty: View>: View {
    let state: ListState
    var failure = Text("The documents could not be loaded")
    let retry: () async -> Void
    @ViewBuilder let empty: Empty

    var body: some View {
        switch state {
        case .filled:
            EmptyView()
        case .loading:
            ProgressView()
        case .empty:
            empty
        case .signedOut:
            ContentUnavailableView {
                Label("Signed out", systemImage: "person.crop.circle.badge.exclamationmark")
            } actions: {
                NextStep(isSignedOut: true, retry: retry)
                    .buttonStyle(.borderedProminent)
                    .tint(MatTheme.paperGreen)
                    .controlSize(.large)
                    .padding(.top, 12) // without a description iOS sets it right against the title
            }
        case .failed(let message):
            FailedPage(title: failure, message: message, retry: retry)
        }
    }
}

/// The button beside a reason: one more try – or, once MatPaper no longer takes the key of this iPhone, the sign-in, for every try would end the same way.
private struct NextStep: View {
    @Environment(AppModel.self) private var model
    var isSignedOut = false
    let retry: () async -> Void

    var body: some View {
        if isSignedOut || model.isSignedOut {
            Button("Connect again") { model.reconnecting = model.currentConnection }
                .accessibilityIdentifier("connectAgain")
        } else {
            Button("Try again") { Task { await retry() } }
                .accessibilityIdentifier("tryAgain")
        }
    }
}

/// A page that could not be loaded: the reason, and one more try.
struct FailedPage: View {
    var title = Text("Not available")
    var symbol = "wifi.exclamationmark"
    let message: String
    let retry: () async -> Void

    var body: some View {
        ContentUnavailableView {
            Label { title } icon: { Image(systemName: symbol) }
        } description: {
            Text(verbatim: message)
        } actions: {
            NextStep(retry: retry)
                .buttonStyle(.borderedProminent)
                .tint(MatTheme.paperGreen)
                .controlSize(.large) // iOS makes the ones here too small for a finger
        }
    }
}

/// The end of a list whose next documents did not come.
struct LoadFailure: View {
    let message: String
    let retry: () async -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // beside the button the largest sizes of the text would be a column of single words
        let isLarge = typeSize.isAccessibilitySize
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout())
        layout {
            Label(message, systemImage: "exclamationmark.triangle")
                .foregroundStyle(MatTheme.errorText)
            if !isLarge { Spacer() }
            NextStep(retry: retry)
                .buttonStyle(.bordered)
                .controlSize(.large)
        }
        .listRowSeparator(.hidden)
    }
}

private struct ChipRow: ViewModifier {
    @State private var width: CGFloat = 0

    func body(content: Content) -> some View {
        content
            // the first chip stands where the text of the rows begins: iOS gives a list on a large iPhone 20 points, else 16
            .contentMargins(.horizontal, width >= 414 ? 20 : 16, for: .scrollContent)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets())
    }
}

extension View {
    /// Fingers need 44 points: the row of a chip is that high, the chip in it keeps its size.
    func chipTarget() -> some View {
        frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
    }

    /// The row of a list that holds chips: it is as high as they can be touched, no higher, and they scroll to the edges of the list – cut off where the text of the
    /// other rows begins they would look as if that were all.
    func chipRow() -> some View { modifier(ChipRow()) }

    /// What did not work, said where nobody can miss it – never at the end of a list.
    func actionError(_ error: Binding<String?>) -> some View {
        alert(Text("That did not work"), isPresented: Binding(get: { error.wrappedValue != nil }, set: { if !$0 { error.wrappedValue = nil } })) {
            Button("OK") { error.wrappedValue = nil }
        } message: {
            Text(verbatim: error.wrappedValue ?? "")
        }
    }
}
