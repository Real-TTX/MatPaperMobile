import MatKit
import SwiftUI

/// The first start: connect a server or a NAS.
struct WelcomeView: View {
    @State private var signingIn = false
    @State private var openingLibrary = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    MatWelcomeHeader(logo: Image("Logo"), name: "MatPaper",
                                     text: String(localized: "Your documents in your pocket: search, read and file them, and scan letters straight into the inbox."))
                }
                .listRowBackground(Color.clear)

                Section {
                    Button {
                        signingIn = true
                    } label: {
                        Label("Connect server", systemImage: "link")
                            .font(.headline)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .listRowBackground(MatTheme.paperGreen)
                    .accessibilityIdentifier("connectMatPaper")
                } footer: {
                    Text("You sign in in the browser and allow this iPhone there. The app never sees your password.")
                }

                Section {
                    Button {
                        openingLibrary = true
                    } label: {
                        Label("Connect NAS", systemImage: "externaldrive.connected.to.line.below")
                    }
                    .accessibilityIdentifier("openLibrary")
                } footer: {
                    Text("A MatPaper library in a folder of your NAS, without a server: read it and scan into its inbox.")
                }
            }
            .matReadableWidth()
            .sheet(isPresented: $signingIn) {
                SignInView(server: nil) { signingIn = false }
            }
            .sheet(isPresented: $openingLibrary) {
                LibrarySetupView { openingLibrary = false }
            }
        }
    }
}
