import MatKit
import SafariServices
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

/// The settings: the app at the top, the MatPapers (connections) and signing in, what this iPhone keeps, the language, about.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var adding = false
    @State private var cacheSize = FileCache.size()
    @State private var addingLibrary = false
    @AppStorage("scan.openWithTab") private var openWithTab = false
    @AppStorage("scan.automatic") private var automatic = true
    @AppStorage("scan.filter") private var filter = PageFilter.document.rawValue

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    // the app at the top, as the head of the menu of the PWAs: logo, name and version – never a server or its address (private)
                    MatAppHeader(logo: Image("Logo"), name: "MatPaper", lines: [AppInfo.version])
                }

                Section {
                    ForEach(model.connections) { connection in
                        NavigationLink {
                            ConnectionView(connectionID: connection.id)
                        } label: {
                            ConnectionRow(connection: connection, store: model.stores[connection.id], shown: connection.id == model.currentID && model.connections.count > 1)
                        }
                        .accessibilityIdentifier("connection")
                    }
                    Button {
                        adding = true
                    } label: {
                        Label("Connect a MatPaper", systemImage: "plus")
                    }
                    .accessibilityIdentifier("addConnection")
                    Button {
                        addingLibrary = true
                    } label: {
                        Label("Add a library on a NAS", systemImage: "externaldrive.connected.to.line.below")
                    }
                    .accessibilityIdentifier("addLibrary")
                } header: {
                    Text("MatPaper")
                } footer: {
                    Text("Each MatPaper signs this iPhone in through the browser; Account → Connected apps there disconnects it. A library on a NAS is a folder of ThixPaper on a share, no server.")
                }

                Section {
                    Toggle("Open the camera with the tab", isOn: $openWithTab)
                    Toggle("Take pages by themselves", isOn: $automatic)
                    Picker("Look of new pages", selection: $filter) {
                        ForEach(PageFilter.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
                    }
                } header: {
                    Text("Scan")
                } footer: {
                    Text("The camera finds the document, outlines it and takes it once it holds still; every page can be cut, turned and changed before the upload.")
                }

                Section {
                    LabeledContent("Documents opened", value: Format.bytes(cacheSize))
                    Button("Delete the downloaded files", role: .destructive) {
                        FileCache.clear()
                        cacheSize = FileCache.size()
                    }
                    .disabled(cacheSize == 0)
                } header: {
                    Text("On this iPhone")
                } footer: {
                    Text("The lists and the documents opened stay on this iPhone, so they open offline too. Scans wait in the queue until MatPaper is reachable.")
                }

                Section {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    } label: {
                        LabeledContent("Language", value: Locale.current.localizedString(forLanguageCode: Bundle.main.preferredLocalizations.first ?? "en") ?? "")
                    }
                    .foregroundStyle(.primary)
                } footer: {
                    Text("The app speaks the language of iOS; another one is chosen in the settings of iOS.")
                }

                Section {
                    LabeledContent("Version", value: AppInfo.number)
                    LabeledContent("Made by", value: "Matthias Schmoldt")
                }
            }
            .matReadableWidth()
            .navigationTitle(Text("Settings"))
            .sheet(isPresented: $adding) {
                SignInView(server: nil) { adding = false }
            }
            .sheet(isPresented: $addingLibrary) {
                LibrarySetupView { addingLibrary = false }
            }
            .onAppear { cacheSize = FileCache.size() }
        }
    }
}

struct ConnectionRow: View {
    let connection: Connection
    let store: PaperStore?
    let shown: Bool

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: connection.name)
                Text(verbatim: [connection.detail, connection.accountName].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if store?.isSignedOut == true {
                    Text("Signed out")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            Spacer()
            if shown {
                Image(systemName: "checkmark")
                    .foregroundStyle(MatTheme.paperGreenText)
            }
        }
    }
}

/// A MatPaper: its name, address, account, what the key may; show it, sign in again, remove it.
struct ConnectionView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let connectionID: String
    @State private var name = ""
    @State private var signingIn = false
    @State private var removing = false
    @State private var newPassword = ""

    private var connection: Connection? { model.connections.first { $0.id == connectionID } }
    private var store: PaperStore? { model.stores[connectionID] }

    var body: some View {
        Form {
            if let connection {
                Section {
                    TextField("Name", text: $name)
                        .onSubmit { model.rename(connectionID, to: name) }
                    LabeledContent("Address", value: connection.detail)
                    if connection.isNAS, let library = model.libraries[connectionID] {
                        LabeledContent("Library", value: library.libraryName ?? "–")
                        LabeledContent("Documents", value: "\(library.documents.count)")
                    }
                    if let account = connection.accountName, !account.isEmpty {
                        LabeledContent("Account", value: account)
                    }
                }

                if let me = store?.me {
                    Section {
                        LabeledContent("Signed in as", value: me.name)
                        LabeledContent("Rights", value: me.canFile ? String(localized: "Read and file") : String(localized: "Read only"))
                        if !me.canFile {
                            Text("This MatPaper is older or the key may only read: documents are shown, not changed.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        if let key = me.keyName {
                            LabeledContent("Device", value: key)
                        }
                    } header: {
                        Text("Account")
                    }
                }

                Section {
                    if connection.id != model.currentID {
                        Button("Show this MatPaper") {
                            model.select(connection.id)
                            dismiss()
                        }
                    }
                    if connection.isNAS {
                        SecureField("New password", text: $newPassword)
                            .textContentType(.password)
                        Button("Save the password") {
                            Connections.setPassword(newPassword, for: connectionID)
                            newPassword = ""
                            Task { await model.libraries[connectionID]?.refresh() }
                        }
                        .disabled(newPassword.isEmpty)
                    } else {
                        Button("Sign in again") { signingIn = true }
                    }
                    Button("Remove from this iPhone", role: .destructive) { removing = true }
                        .accessibilityIdentifier("removeConnection")
                } footer: {
                    Text("Removing forgets the key and the documents kept here; MatPaper keeps everything. Disconnect the device in MatPaper under Account → Connected apps.")
                }
            }
        }
        .matReadableWidth()
        .navigationTitle(Text(verbatim: connection?.name ?? "MatPaper"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { name = connection?.name ?? "" }
        .onDisappear { if name != connection?.name { model.rename(connectionID, to: name) } }
        .sheet(isPresented: $signingIn) {
            SignInView(server: connection?.serverURL) { signingIn = false }
        }
        .confirmationDialog(Text("Remove “\(connection?.name ?? "")”?"), isPresented: $removing, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                model.remove(connectionID)
                dismiss()
            }
        }
    }
}

/// The first start: connect a MatPaper.
struct WelcomeView: View {
    @State private var signingIn = false
    @State private var openingLibrary = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 14) {
                        Image("Logo")
                            .resizable()
                            .frame(width: 96, height: 96)
                            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        Text(verbatim: "MatPaper")
                            .font(.largeTitle.bold())
                        Text("Your documents in your pocket: search, read and file them, and scan letters straight into the inbox.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
                .listRowBackground(Color.clear)

                Section {
                    Button {
                        signingIn = true
                    } label: {
                        Label("Connect your MatPaper", systemImage: "link")
                            .font(.headline)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .listRowBackground(MatTheme.paperGreen)
                    .accessibilityIdentifier("connectMatPaper")
                } footer: {
                    Text("You allow this iPhone in MatPaper in the browser. The app never sees your password.")
                }

                Section {
                    Button {
                        openingLibrary = true
                    } label: {
                        Label("Open a library on a NAS", systemImage: "externaldrive.connected.to.line.below")
                    }
                    .accessibilityIdentifier("openLibrary")
                } footer: {
                    Text("A library of ThixPaper in a folder of your NAS – no server: read it and scan into its inbox.")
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

/// Signing in: the address, then the code the person confirms in the browser (signed in there as always, also through MatIdentity) – MatPaper's
/// `device/start` + `device/poll`; the key of the device goes into the keychain.
struct SignInView: View {
    @Environment(AppModel.self) private var model
    let server: URL?
    let onDone: () -> Void

    @State private var address = ""
    @State private var code: String?
    @State private var page: URL?
    @State private var connecting: URL?
    @State private var busy = false
    @State private var error: String?
    @State private var showPage = false
    @State private var waiting: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            Form {
                if let code {
                    codeSection(code)
                } else {
                    Section {
                        TextField("paper.example.com", text: $address)
                            .textContentType(.URL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.go)
                            .onSubmit(connect)
                            .accessibilityIdentifier("server")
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
                        Text("Address of your MatPaper")
                    } footer: {
                        Text("You allow this iPhone in MatPaper in the browser. The app never sees your password.")
                    }
                }

                if let error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
            }
            .matReadableWidth()
            .navigationTitle(Text(verbatim: "MatPaper"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        waiting?.cancel()
                        onDone()
                    }
                }
            }
            .onAppear {
                if let server, address.isEmpty {
                    address = MatServer.display(server)
                }
            }
            .sheet(isPresented: $showPage) {
                if let page {
                    SafariView(url: page).ignoresSafeArea()
                }
            }
        }
    }

    private func codeSection(_ code: String) -> some View {
        Section {
            VStack(spacing: 10) {
                Text("Your code")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(verbatim: code)
                    .font(.system(size: 36, weight: .semibold, design: .monospaced))
                    .textSelection(.enabled)
                    .accessibilityIdentifier("userCode")
                Text("Open MatPaper, check that it shows this code and allow the iPhone. The app goes on by itself.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                ProgressView()
                    .padding(.top, 4)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)

            Button {
                showPage = true
            } label: {
                Label("Open MatPaper", systemImage: "safari")
            }
            .accessibilityIdentifier("openPage")

            Button("Cancel", role: .cancel) {
                waiting?.cancel()
                self.code = nil
            }
        } header: {
            Text(verbatim: connecting.map(MatServer.display) ?? "")
        }
    }

    private func connect() {
        guard let server = MatServer.normalize(address), !busy else { return }
        busy = true
        error = nil
        waiting?.cancel()
        let deviceName = UIDevice.current.name
        waiting = Task {
            defer { busy = false }
            do {
                let client = MatClient(baseURL: PaperAccount.apiBase(server), token: nil, session: PaperAPI.session)
                let start = try await DeviceSignIn.start(client, app: PaperAccount.client, deviceName: deviceName)
                address = MatServer.display(server)
                connecting = server
                code = start.userCode
                page = URL(string: start.verificationUrl)
                busy = false
                #if DEBUG
                // the tests open the page themselves (a fresh simulator shows no browser)
                if ProcessInfo.processInfo.environment["MATPAPER_NO_BROWSER"] != "1" { showPage = page != nil }
                #else
                showPage = page != nil
                #endif
                let token = try await DeviceSignIn.waitForToken(client, start: start)
                showPage = false
                model.connected(server: server, token: token.token, accountName: token.accountName ?? "")
                onDone()
            } catch is CancellationError {
                return
            } catch DeviceSignInError.expired {
                reset(String(localized: "The code expired. Please connect again."))
            } catch let failure as MatAPIError where failure.status == 404 {
                reset(String(localized: "There is no MatPaper at this address (or it is too old for the app)."))
            } catch let failure as MatAPIError where failure.status == 400 {
                reset(String(localized: "The sign-in was refused or has expired. Please connect again."))
            } catch {
                reset(error.localizedDescription)
            }
        }
    }

    private func reset(_ message: String) {
        showPage = false
        code = nil
        error = message
    }
}

/// MatPaper's page inside the app: the app stays in front and goes on by itself once the device is allowed.
struct SafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.preferredControlTintColor = UIColor(MatTheme.paperGreenText)
        return controller
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
