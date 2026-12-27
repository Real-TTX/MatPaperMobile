import MatKit
import SwiftUI

/// Signing in, as in every app of the family (MatKit README › Connecting): the address, then the code the person confirms in the browser – signed in there as always,
/// also through MatIdentity. MatPaper's `device/start` and `device/poll`; the key of the device goes into the keychain, the app never sees a password.
struct SignInView: View {
    @Environment(AppModel.self) private var model
    let onDone: () -> Void

    /// What the person confirms in the browser, and where.
    private struct Waiting {
        let server: URL
        let code: String
        /// Nil: the server named no address a browser can open.
        let page: URL?
    }

    @State private var address: String
    @State private var waiting: Waiting?
    @State private var showPage = false
    /// The app asks the server right now, and there is no code yet.
    @State private var busy = false
    @State private var problem: String?
    /// The same server without encryption, to be offered after `problem`.
    @State private var plain: URL?
    @State private var work: Task<Void, Never>?

    /// `server`: the one to connect again; nil for a new one.
    init(server: URL?, onDone: @escaping () -> Void) {
        self.onDone = onDone
        _address = State(initialValue: server.map(MatServer.display) ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                if let waiting { code(waiting) } else { field }

                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(MatTheme.errorText)
                            .accessibilityIdentifier("signInError")
                        if let plain {
                            Button("Connect without encryption") { connect(to: plain) }
                                .accessibilityIdentifier("connectPlain")
                        }
                    }
                }
            }
            .matReadableWidth()
            .navigationTitle(Text("Connect server"))
            .navigationBarTitleDisplayMode(.inline)
            .solidBar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        work?.cancel()
                        onDone()
                    }
                }
            }
        }
        // never pulled down by accident while the person is in the browser
        .interactiveDismissDisabled(waiting != nil)
        .matSignInPage(isPresented: $showPage, url: waiting?.page, code: waiting?.code ?? "", title: String(localized: "Your code"), tint: MatTheme.paperGreenText)
        .onDisappear { work?.cancel() }
    }

    private var field: some View {
        Section {
            // another address: what was said about the one before does not count any more
            TextField("paper.example.com", text: Binding(get: { address }, set: { new in
                if new != address { (problem, plain) = (nil, nil) }
                address = new
            }))
            .textContentType(.URL)
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.go)
            .onSubmit(connect)
            .accessibilityIdentifier("server")
            if !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, MatServer.normalize(address) == nil {
                Label("That is not a valid address. Example: paper.example.com", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(MatTheme.errorText)
                    .accessibilityIdentifier("addressProblem")
            }
            Button(action: connect) {
                HStack {
                    Text("Connect")
                    Spacer()
                    if busy { ProgressView() }
                }
            }
            .disabled(busy || MatServer.normalize(address) == nil)
            .accessibilityIdentifier("connect")
        } header: {
            Text("Address of the server")
        } footer: {
            Text("You sign in in the browser and allow this iPhone there. The app never sees your password.")
        }
    }

    private func code(_ waiting: Waiting) -> some View {
        Section {
            MatSignInWaiting(title: String(localized: "Your code"), code: waiting.code,
                             text: String(localized: "Sign in in the browser, check that it shows this code and allow the iPhone. The app goes on by itself."),
                             openTitle: String(localized: "Open the browser"), open: waiting.page == nil ? nil : { showPage = true },
                             changeTitle: String(localized: "Change address")) {
                work?.cancel()
                reset()
            }
        } header: {
            Text(address: MatServer.display(waiting.server))
                .textCase(nil)
        }
    }

    private func connect() {
        if let typed = MatServer.normalize(address) { connect(to: typed) }
    }

    private func connect(to typed: URL) {
        guard !busy else { return }
        reset()
        busy = true
        work?.cancel()
        work = Task {
            do {
                // at the address as typed, else at its root; the name carries the mark of this device, for the server keeps one key per account and name
                let name = MatDevice.label()
                let (server, start) = try await MatServer.reach(typed) {
                    try await DeviceSignIn.start(Self.client(at: $0), app: PaperAccount.client, deviceName: name)
                }
                show(Waiting(server: server, code: start.userCode, page: start.page))
                let answer = try await DeviceSignIn.waitForToken(Self.client(at: server), start: start)
                showPage = false
                model.connected(server: server, token: answer.token, accountName: answer.accountName ?? "")
                onDone()
            } catch {
                // stopped by the person: the page shows the address again already, or is gone
                guard !Task.isCancelled else { return }
                let server = waiting?.server ?? typed
                reset()
                problem = ErrorText.connecting(error, to: server)
                if MatProblem(error) == .noEncryption { plain = MatServer.withoutEncryption(server) }
            }
        }
    }

    private nonisolated static func client(at server: URL) -> MatClient {
        MatClient(baseURL: PaperAccount.apiBase(server), token: nil, session: PaperAPI.session)
    }

    private func show(_ new: Waiting) {
        address = MatServer.display(new.server)
        waiting = new
        busy = false
        if new.page == nil { problem = String(localized: "The server named no valid page for the sign-in. Its public address must start with https://.") }
        #if DEBUG
        // the tours open the page themselves (a fresh simulator shows no browser)
        if ProcessInfo.processInfo.environment["MATPAPER_NO_BROWSER"] == "1" { return }
        #endif
        showPage = new.page != nil
    }

    /// Back to the address, with nothing said.
    private func reset() {
        showPage = false
        waiting = nil
        busy = false
        (problem, plain) = (nil, nil)
    }
}
