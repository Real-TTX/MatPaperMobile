import SwiftUI
import UIKit

/// A button whose tap asks first and whose long press does it at once (user 11.12.2026: "kann man nicht auch mit einem Longpress arbeiten auf den
/// Button … dass beides geht?") – "Löschen und sperren" and "Löschen" of the inbox. Made of gestures, not a `Button`: in a toolbar iOS turns a
/// `Button` into a bar button item and a gesture added to it never comes. The hold is felt (a warning haptic), the press shows; for VoiceOver it
/// is a button whose action asks and which has the hold as an action of its own.
struct HoldButton<Content: View>: View {
    var role: ButtonRole?
    /// VoiceOver's name of the hold ("Delete and block now").
    let holdName: LocalizedStringKey
    let tap: () -> Void
    let hold: () -> Void
    @ViewBuilder let label: () -> Content
    @State private var pressing = false

    static var holdDuration: Double { 0.6 }

    var body: some View {
        label()
            .foregroundStyle(role == .destructive ? AnyShapeStyle(.red) : AnyShapeStyle(.tint))
            .padding(.horizontal, 4)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .opacity(pressing ? 0.45 : 1)
            .animation(.easeOut(duration: 0.15), value: pressing)
            .onTapGesture { tap() }
            .onLongPressGesture(minimumDuration: Self.holdDuration) {
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                hold()
            } onPressingChanged: { pressing = $0 }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { tap() }
            .accessibilityAction(named: Text(holdName)) { hold() }
    }
}
