import MatKit
import SwiftUI

/// The version of the app as the settings show it.
enum AppInfo {
    /// `0.1.0 (20261210.1334)`
    static var number: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "0"
        let build = info?["CFBundleVersion"] as? String ?? "0"
        return "\(version) (\(build))"
    }

    static var version: String { String(localized: "Version \(number)") }
}

/// "Über": the one place that says "MatPaper iOS", who makes it, what becomes of the documents, and the pages of the maker (App Store Connect has the same addresses).
struct AboutView: View {
    static let privacyPolicy = URL(string: "https://matthix.de/datenschutz")!
    static let help = URL(string: "https://matthix.de/app-support")!
    static let imprint = URL(string: "https://matthix.de/impressum")!

    var body: some View {
        Form {
            Section {
                LabeledContent("App", value: "MatPaper iOS")
                LabeledContent("Version", value: AppInfo.number)
            } footer: {
                Text(verbatim: "© 2026 Matthias Schmoldt")
            }

            Section {
                Text("No advertising, no tracking, no analytics. Your documents are on this iPhone and on the server or NAS you connect.")
                Link("Privacy policy", destination: Self.privacyPolicy)
                    .accessibilityIdentifier("privacyPolicy")
            } header: {
                Text("Privacy")
            }

            Section {
                Link(destination: Self.help) {
                    Label("Help and support", systemImage: "questionmark.circle")
                }
                Link(destination: Self.imprint) {
                    Label("Imprint", systemImage: "info.circle")
                }
            }
        }
        .matReadableWidth()
        .navigationTitle(Text("About"))
        .navigationBarTitleDisplayMode(.inline)
        .solidBar()
    }
}
