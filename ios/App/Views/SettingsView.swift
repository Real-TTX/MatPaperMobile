import MatKit
import SwiftUI

/// The settings: the app at the top, the connections and new ones, the camera, what this iPhone keeps, the language, the page "Über".
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var adding = false
    /// What the opened documents take; nil until it is counted.
    @State private var cacheSize: Int64?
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
                                .matPushedPage()
                        } label: {
                            ConnectionRow(connection: connection, state: model.state(of: connection.id),
                                          shown: connection.id == model.currentID && model.connections.count > 1)
                        }
                        .accessibilityIdentifier("connection")
                    }
                    Button {
                        adding = true
                    } label: {
                        Label("Connect server", systemImage: "plus")
                    }
                    .accessibilityIdentifier("addConnection")
                    Button {
                        addingLibrary = true
                    } label: {
                        Label("Connect NAS", systemImage: "externaldrive.connected.to.line.below")
                    }
                    .accessibilityIdentifier("addLibrary")
                } header: {
                    Text("Connections")
                } footer: {
                    Text("A server signs this iPhone in through the browser. A library on a NAS is a folder on a share, without a server.")
                }

                Section {
                    Toggle("Open the camera right away", isOn: $openWithTab)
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
                    LabeledContent("Documents opened", value: cacheSize.map(Format.bytes) ?? "")
                    // nothing is lost by it, so it is neither red nor asked about: the line below says what it means
                    Button("Clear cache") {
                        Task { await countCache { FileCache.clear() } }
                    }
                    .disabled((cacheSize ?? 0) == 0)
                    .accessibilityIdentifier("clearCache")
                } header: {
                    Text("On this iPhone")
                } footer: {
                    Text("The documents stay on the server or NAS. Without a connection they open only after you have opened them again.")
                }

                Section {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    } label: {
                        LabeledContent("Language", value: Locale.current.localizedString(forLanguageCode: Bundle.main.preferredLocalizations.first ?? "en") ?? "")
                    }
                    .foregroundStyle(.primary)
                } footer: {
                    Text("MatPaper speaks German and English. The language is changed in the settings of iOS.")
                }

                Section {
                    NavigationLink("About") { AboutView().matPushedPage() }
                        .accessibilityIdentifier("about")
                }
            }
            .matReadableWidth()
            .navigationTitle(Text("Settings"))
            .pageBar()
            .sheet(isPresented: $adding) {
                SignInView(server: nil) { adding = false }
            }
            .sheet(isPresented: $addingLibrary) {
                LibrarySetupView { addingLibrary = false }
            }
            .task { await countCache() }
        }
    }

    /// Off the main thread: there may be thousands of files.
    private func countCache(after change: @escaping @Sendable () -> Void = {}) async {
        cacheSize = await Task.detached(priority: .userInitiated) {
            change()
            return FileCache.size()
        }.value
    }
}

struct ConnectionRow: View {
    let connection: Connection
    let state: ConnectionState
    let shown: Bool

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: connection.name)
                Text(verbatim: [connection.detail, connection.accountName].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let text = state.text {
                    Text(verbatim: text)
                        .font(.caption)
                        .foregroundStyle(state.color)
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

extension ConnectionState {
    var color: Color {
        switch self {
        case .connected: MatTheme.paperGreenText
        case .unknown, .checking: .secondary
        case .offline, .signedOut: MatTheme.warningText
        case .failed: MatTheme.errorText
        }
    }
}

/// A connection: its name, address and account, whether it works, what the key may; show it, connect it again, disconnect it.
struct ConnectionView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let connectionID: String
    @State private var name = ""
    @State private var removing = false
    /// The files that still wait, for another app before the connection goes.
    @State private var sharing: SharedFiles?
    @State private var error: String?
    @State private var newPassword = ""
    @State private var checking = false
    @State private var passwordError: String?
    @State private var passwordSaved = false

    private var connection: Connection? { model.connections.first { $0.id == connectionID } }
    private var store: PaperStore? { model.stores[connectionID] }

    var body: some View {
        Form {
            if let connection {
                Section {
                    TextField("Name", text: $name)
                        .onSubmit { model.rename(connectionID, to: name) }
                    LabeledContent("Address") { Text(address: connection.detail) }
                    if let text = state.text {
                        LabeledContent("Status") {
                            Text(verbatim: text)
                                .foregroundStyle(state.color)
                                .accessibilityIdentifier("connectionState")
                        }
                    }
                    if connection.isNAS, let library = model.libraries[connectionID] {
                        LabeledContent("Library", value: library.libraryName ?? "–")
                        LabeledContent("Documents", value: library.refreshed == nil ? "–" : "\(library.documents.count)")
                        if let user = connection.user, !user.isEmpty {
                            LabeledContent("User", value: user)
                        }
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
                            Text("Documents on this server can be read here, not changed. Its version is older, or this device may only read.")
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
                        Button("Show this connection") {
                            model.select(connection.id)
                            dismiss()
                        }
                    }
                    if !connection.isNAS {
                        Button("Connect again") { model.reconnecting = connection }
                            .accessibilityIdentifier("connectAgain")
                    }
                }

                if connection.isNAS {
                    Section {
                        SecureField("New password", text: $newPassword)
                            .textContentType(.password)
                            .submitLabel(.go)
                            .onSubmit(savePassword)
                            .disabled(checking)
                            .accessibilityIdentifier("newPassword")
                        Button(action: savePassword) {
                            HStack {
                                Text("Check and save")
                                Spacer()
                                if checking { ProgressView() }
                            }
                        }
                        .disabled(newPassword.isEmpty || checking)
                        .accessibilityIdentifier("savePassword")
                        if let passwordError {
                            Label(passwordError, systemImage: "exclamationmark.triangle")
                                .foregroundStyle(MatTheme.errorText)
                                .accessibilityIdentifier("passwordError")
                        } else if passwordSaved {
                            Label("Connected", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(MatTheme.paperGreenText)
                        }
                    }
                }

                Section {
                    Button(role: .destructive) {
                        removing = true
                    } label: {
                        Text("Disconnect …")
                            .foregroundStyle(MatTheme.errorText)
                    }
                    .accessibilityIdentifier("removeConnection")
                } footer: {
                    if !connection.isNAS {
                        Text("To sign this iPhone out on the server too, open Account › Connected apps in the browser.")
                    }
                }
            }
        }
        .matReadableWidth()
        .navigationTitle(Text(verbatim: connection?.name ?? "MatPaper"))
        .navigationBarTitleDisplayMode(.inline)
        .solidBar()
        .task { if state.isWorthAsking { await model.refresh(connectionID) } }
        .onChange(of: newPassword) { _, text in
            // the message is about the one before
            guard !text.isEmpty else { return }
            passwordError = nil
            passwordSaved = false
        }
        .onAppear { name = connection?.name ?? "" }
        .onDisappear { if name != connection?.name { model.rename(connectionID, to: name) } }
        .sheet(item: $sharing) { ActivityView(items: $0.urls) }
        .actionError($error)
        .alert(Text("Disconnect “\(connection?.name ?? "")”?"), isPresented: $removing) {
            if UploadQueue.shared.openCount(for: connectionID) > 0 {
                Button("Share the scans first", action: shareWaiting)
            }
            Button("Disconnect", role: .destructive) {
                model.remove(connectionID)
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(verbatim: DisconnectText.question(isNAS: connection?.isNAS == true, waiting: UploadQueue.shared.openCount(for: connectionID)))
        }
    }

    private var state: ConnectionState { model.state(of: connectionID) }

    /// What waits for this connection, handed to another app: into Files, into a mail. It stays in the queue all the same.
    private func shareWaiting() {
        do {
            sharing = SharedFiles(urls: try UploadQueue.shared.open(for: connectionID).map(UploadService.shared.copy))
        } catch {
            self.error = OutboxError.from(error).localizedDescription
        }
    }

    private struct SharedFiles: Identifiable {
        let id = UUID()
        let urls: [URL]
    }

    /// The NAS has to take the new password before it replaces the old one.
    private func savePassword() {
        guard !newPassword.isEmpty, !checking else { return }
        checking = true
        passwordError = nil
        passwordSaved = false
        Task {
            defer { checking = false }
            do {
                try await model.changePassword(newPassword, for: connectionID)
                newPassword = ""
                passwordSaved = true
            } catch {
                passwordError = NASError.text(error)
            }
        }
    }
}

/// What the question before a disconnect says: what goes, what stays, and what still waits for this connection.
enum DisconnectText {
    static func question(isNAS: Bool, waiting: Int) -> String {
        var parts = [isNAS
            ? String(localized: "The lists and documents kept on this iPhone are removed. Everything stays on the NAS.")
            : String(localized: "The lists and documents kept on this iPhone are removed. Everything stays on the server.")]
        if waiting > 0 {
            parts.append(String(localized: "\(waiting) files have not been uploaded yet. They stay in the queue, and you can send them to another connection."))
        }
        return parts.joined(separator: "\n\n")
    }
}
