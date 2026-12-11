import MatKit
import QuickLook
import SwiftUI

/// The tabs of a library on a NAS: Dokumente · Eingang · Scannen · Einstellungen – as for a MatPaper, read here; ThixPaper files and edits.
struct LibraryMainView: View {
    @Environment(AppModel.self) private var model
    @WideLayout private var wide
    let store: NASStore

    var body: some View {
        if wide {
            LibrarySplitView(store: store)
                .task { await store.refresh() }
        } else {
            tabs
        }
    }

    private var tabs: some View {
        @Bindable var model = model
        return TabView(selection: $model.tab) {
            LibraryDocumentsView(store: store)
                .tabItem { Label("Documents", systemImage: "doc.text") }
                .tag(MainTab.documents)
            LibraryInboxView(store: store)
                .tabItem { Label("Inbox", systemImage: "tray") }
                .badge(store.inbox.count)
                .tag(MainTab.inbox)
            ScanView(connectionID: store.connection.id)
                .tabItem { Label("Scan", systemImage: "doc.viewfinder") }
                .tag(MainTab.scan)
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(MainTab.settings)
        }
        .task { await store.refresh() }
    }
}

/// The documents of the library: the search (also in the text ThixPaper recognised), the filters, the order and the saved searches of the library.
struct LibraryDocumentsView: View {
    let store: NASStore
    @State private var filter = DocumentFilter()
    @State private var showFilter = false

    var body: some View {
        let documents = store.query(filter, pending: false)
        NavigationStack {
            List {
                StatusBanner(status: store.status, refreshed: store.refreshed)
                if store.isNewerFormat {
                    Label("This library has a newer format: update ThixPaper and this app.", systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
                if filter.text.isEmpty && filter.isEmpty {
                    BrowseBar(filter: $filter, names: store.names)
                }
                NameSuggestions(filter: $filter, names: store.names)
                if !filter.isEmpty {
                    ActiveFilters(filter: $filter)
                }
                ForEach(documents) { document in
                    NavigationLink(value: document) {
                        DocumentRow(document: document, store: store)
                    }
                    .accessibilityIdentifier("document")
                }
                if !documents.isEmpty {
                    Text("\(documents.count) documents")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .listRowSeparator(.hidden)
                }
            }
            .listStyle(.plain)
            .overlay {
                if documents.isEmpty {
                    if store.status == .loading && store.refreshed == nil {
                        ProgressView()
                    } else if filter.text.isEmpty && filter.isEmpty {
                        ContentUnavailableView("No documents yet", systemImage: "doc.text",
                                               description: Text("Scan a letter: it lands in the folder Eingang, and ThixPaper files it."))
                    } else {
                        ContentUnavailableView.search
                    }
                }
            }
            .navigationTitle(Text(verbatim: store.connection.name))
            .navigationDestination(for: PaperDocument.self) { document in
                LibraryDocumentView(document: document, store: store)
            }
            .searchable(text: $filter.text, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Title, text or archive number"))
            .refreshable { await store.refresh() }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    ConnectionSwitcher()
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if !store.searches.isEmpty {
                        Menu {
                            ForEach(store.searches) { search in
                                Button(search.name) { filter = store.filter(of: search) }
                            }
                        } label: {
                            Label("Saved searches", systemImage: "bookmark")
                        }
                        .accessibilityIdentifier("searches")
                    }
                    Menu {
                        Picker(selection: $filter.sort) {
                            Text("Newest added").tag(DocumentFilter.Sort.added)
                            Text("Date, newest first").tag(DocumentFilter.Sort.newest)
                            Text("Date, oldest first").tag(DocumentFilter.Sort.oldest)
                            Text("Title").tag(DocumentFilter.Sort.title)
                            Text("Amount, highest first").tag(DocumentFilter.Sort.amountDesc)
                            Text("Archive number").tag(DocumentFilter.Sort.asn)
                        } label: {
                            Text("Order")
                        }
                    } label: {
                        Label("Order", systemImage: "arrow.up.arrow.down")
                    }
                    Button {
                        showFilter = true
                    } label: {
                        Label("Filter", systemImage: filter.isEmpty ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    }
                    .accessibilityIdentifier("filter")
                }
            }
            .sheet(isPresented: $showFilter) {
                FilterSheet(filter: $filter, names: store.names)
            }
        }
    }
}

/// What waits in the library: the files of `Eingang/` and those not taken over yet. ThixPaper takes them over (its suggestions, the template).
struct LibraryInboxView: View {
    let store: NASStore
    @State private var deleting: PaperDocument?
    @State private var blocking: PaperDocument?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                StatusBanner(status: store.status, refreshed: store.refreshed)
                Section {
                    ForEach(store.query(DocumentFilter(), pending: true)) { document in
                        NavigationLink(value: document) {
                            DocumentRow(document: document, store: store, marksInbox: false)
                        }
                        .accessibilityIdentifier("inboxDocument")
                        .swipeActions(edge: .trailing) {
                            // ThixPaper's "Löschen und sperren": the trash of the library, the content on its blocklist
                            Button {
                                blocking = document
                            } label: {
                                Label("Delete and block", systemImage: "hand.raised.slash")
                            }
                            .tint(.indigo)
                            .accessibilityIdentifier("swipeBlock")
                            Button {
                                deleting = document
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                            .tint(.red)
                        }
                    }
                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                } footer: {
                    if !store.inbox.isEmpty {
                        Text("ThixPaper takes them over on a computer: it reads the text, suggests the filing and files them by the template of the library.")
                    }
                }
            }
            .listStyle(.plain)
            .overlay {
                if store.inbox.isEmpty {
                    ContentUnavailableView("The inbox is empty", systemImage: "tray",
                                           description: Text("Scans go into the folder Eingang of the library."))
                }
            }
            .navigationTitle(Text("Inbox"))
            .navigationDestination(for: PaperDocument.self) { document in
                LibraryDocumentView(document: document, store: store)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    ConnectionSwitcher()
                }
            }
            .refreshable { await store.refresh() }
            .libraryDeleteQuestion(store: store, deleting: $deleting, blocking: $blocking, error: $error)
        }
    }
}

extension View {
    /// The question before a delete of a library's document: into its trash, or into the trash with its content on the blocklist.
    func libraryDeleteQuestion(store: NASStore, deleting: Binding<PaperDocument?>, blocking: Binding<PaperDocument?>, error: Binding<String?>,
                               then: @escaping () -> Void = {}) -> some View {
        let title = blocking.wrappedValue.map { String(localized: "Delete and block “\($0.title)”?") }
            ?? String(localized: "Delete “\(deleting.wrappedValue?.title ?? "")”?")
        return confirmationDialog(title, isPresented: Binding(get: { deleting.wrappedValue != nil || blocking.wrappedValue != nil },
                                                              set: { if !$0 { deleting.wrappedValue = nil; blocking.wrappedValue = nil } }),
                                  titleVisibility: .visible) {
            let document = blocking.wrappedValue ?? deleting.wrappedValue
            let blocks = blocking.wrappedValue != nil
            if let document {
                if !blocks {
                    Button("Move to the trash", role: .destructive) { LibraryDelete.run(store, document, block: false, error: error, then: then) }
                }
                Button("Delete and block", role: .destructive) { LibraryDelete.run(store, document, block: true, error: error, then: then) }
                    .accessibilityIdentifier("confirmBlock")
            }
        } message: {
            Text("It goes into the trash of the library. “Delete and block” also keeps a scan or an import of ThixPaper from bringing the same file in again.")
        }
    }
}

enum LibraryDelete {
    @MainActor
    static func run(_ store: NASStore, _ document: PaperDocument, block: Bool, error message: Binding<String?>, then: @escaping () -> Void) {
        message.wrappedValue = nil
        Task {
            do {
                try await store.delete(document, block: block)
                then()
            } catch {
                message.wrappedValue = error.localizedDescription
            }
        }
    }
}

/// A document of the library: its first page (a tap opens the file in QuickLook), what its `.matpaper.json` says, where it lies, the text.
struct LibraryDocumentView: View {
    let document: PaperDocument
    let store: NASStore
    @Environment(\.dismiss) private var dismiss
    @State private var deleting: PaperDocument?
    @State private var blocking: PaperDocument?
    @State private var preview: URL?
    @State private var opening = false
    @State private var sharing: [Any]?
    @State private var error: String?

    var body: some View {
        List {
            Section {
                Button(action: open) {
                    ThumbnailView(document: document, store: store, corner: 10)
                        .aspectRatio(0.707, contentMode: .fit)
                        .frame(maxHeight: 360)
                        .frame(maxWidth: .infinity)
                        .overlay {
                            if opening { ProgressView().controlSize(.large) }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Open the document"))
                .accessibilityIdentifier("openFile")
                .listRowBackground(Color.clear)
            }

            if document.isPending {
                Section {
                    Label("Waits in the inbox of the library – ThixPaper takes it over.", systemImage: "tray")
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                LabeledContent("Title", value: document.title)
                LabeledContent("Date", value: document.date.flatMap(PaperDate.day).map(Format.day) ?? String(localized: "None"))
                // each name opens the documents of the library that have it
                FilingLinks(document: document) { filter, title in
                    LibraryResultsView(store: store, filter: filter, title: title)
                }
                if let number = document.archiveSerialNumber {
                    LabeledContent("Archive number", value: "ASN \(String(format: "%05lld", number))")
                }
            } header: {
                Text("Filing")
            }

            if let invoice = document.invoice {
                Section {
                    if let gross = invoice.gross {
                        LabeledContent("Amount", value: Format.money(gross, currency: invoice.currency))
                    }
                    if let number = invoice.number {
                        LabeledContent("Invoice number", value: number)
                    }
                    if let due = invoice.dueDate.flatMap(PaperDate.day) {
                        LabeledContent("Due", value: Format.day(due))
                    }
                } header: {
                    Text("Invoice")
                }
            }

            Section {
                if let path = document.path {
                    LabeledContent("Folder", value: (path as NSString).deletingLastPathComponent)
                    LabeledContent("File", value: (path as NSString).lastPathComponent)
                }
                if let size = document.fileSize {
                    LabeledContent("Size", value: Format.bytes(size))
                }
                if let modified = document.modified.flatMap(ISODate.parse) {
                    LabeledContent("Changed", value: modified.formatted(date: .abbreviated, time: .shortened))
                }
                NavigationLink {
                    ScrollView {
                        Text(verbatim: store.text(of: document).flatMap { $0.isEmpty ? nil : $0 } ?? String(localized: "ThixPaper has not read its text yet."))
                            .font(.callout.monospaced())
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                    }
                    .navigationTitle(Text("Recognised text"))
                    .navigationBarTitleDisplayMode(.inline)
                } label: {
                    Label("Recognised text", systemImage: "text.alignleft")
                }
            } header: {
                Text("Details")
            } footer: {
                Text("Filing and editing happen in ThixPaper.")
            }

            if !store.isNewerFormat {
                Section {
                    Button(role: .destructive) {
                        blocking = document
                    } label: {
                        Label("Delete and block", systemImage: "hand.raised.slash")
                    }
                    .accessibilityIdentifier("block")
                    Button(role: .destructive) {
                        deleting = document
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    .accessibilityIdentifier("delete")
                } footer: {
                    Text("Into the trash of the library, as ThixPaper does; ThixPaper brings it back or empties the trash.")
                }
            }

            if let error {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
            }
        }
        .navigationTitle(Text(verbatim: document.title))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task {
                        do {
                            sharing = [try await store.file(of: document)]
                        } catch {
                            self.error = error.localizedDescription
                        }
                    }
                } label: {
                    Label("Share the original", systemImage: "square.and.arrow.up")
                }
                .accessibilityIdentifier("shareOriginal")
            }
        }
        .quickLookPreview($preview)
        .sheet(isPresented: Binding(get: { sharing != nil }, set: { if !$0 { sharing = nil } })) {
            if let sharing {
                ActivityView(items: sharing)
                    .presentationDetents([.medium, .large])
            }
        }
        .libraryDeleteQuestion(store: store, deleting: $deleting, blocking: $blocking, error: $error) { dismiss() }
    }

    private func open() {
        guard !opening else { return }
        opening = true
        error = nil
        Task {
            defer { opening = false }
            do {
                preview = try await store.file(of: document)
            } catch {
                self.error = (error as? NASError)?.isTransient == true
                    ? String(localized: "This document was not opened on this iPhone before: it needs the NAS.")
                    : error.localizedDescription
            }
        }
    }
}

/// Adding a library on a NAS: the NAS, the account, the share, the folder of the library (browsed; a folder with `.thixpaper/library.json` says so).
struct LibrarySetupView: View {
    @Environment(AppModel.self) private var model
    let onDone: () -> Void

    @State private var host = ""
    @State private var user = ""
    @State private var password = ""
    @State private var shares: [String] = []
    @State private var share = ""
    @State private var folder = ""
    @State private var folders: [String] = []
    @State private var library: LibraryManifest?
    @State private var checked = false
    @State private var name = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("nas.local", text: $host)
                        .textContentType(.URL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("nasHost")
                    TextField("User", text: $user)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("nasUser")
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                        .accessibilityIdentifier("nasPassword")
                    Button {
                        run { shares = try await NASProbe.shares(host: host, user: user, password: password) }
                    } label: {
                        HStack {
                            Text("Show the shares")
                            Spacer()
                            if busy { ProgressView() }
                        }
                    }
                    .disabled(host.trimmingCharacters(in: .whitespaces).isEmpty || busy)
                    .accessibilityIdentifier("nasShares")
                } header: {
                    Text("NAS")
                } footer: {
                    Text("A library of ThixPaper on a share of your NAS (SMB) – no server. The password stays in the keychain of this iPhone.")
                }

                if !shares.isEmpty {
                    Section {
                        Picker("Share", selection: $share) {
                            Text("Choose").tag("")
                            ForEach(shares, id: \.self) { Text(verbatim: $0).tag($0) }
                        }
                        .accessibilityIdentifier("nasShare")
                        if !share.isEmpty {
                            HStack {
                                Text(verbatim: "/" + folder)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                if !folder.isEmpty {
                                    Button("Up") {
                                        folder = (folder as NSString).deletingLastPathComponent
                                        browse()
                                    }
                                }
                            }
                            ForEach(folders, id: \.self) { child in
                                Button {
                                    folder = folder.isEmpty ? child : "\(folder)/\(child)"
                                    browse()
                                } label: {
                                    Label(child, systemImage: "folder")
                                }
                                .accessibilityIdentifier("nasFolder")
                            }
                        }
                    } header: {
                        Text("Folder of the library")
                    } footer: {
                        if checked {
                            if let library {
                                Label("The library “\(library.name ?? folder)” of ThixPaper.", systemImage: "checkmark.seal")
                                    .foregroundStyle(MatTheme.paperGreenText)
                            } else {
                                Text("This folder is no ThixPaper library yet: the app shows its documents all the same; ThixPaper makes it a library when it opens it.")
                            }
                        }
                    }
                    .onChange(of: share) {
                        folder = ""
                        browse()
                    }
                }

                if !share.isEmpty {
                    Section {
                        TextField("Name", text: $name)
                            .accessibilityIdentifier("nasName")
                    } header: {
                        Text("Name in the app")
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
            .navigationTitle(Text("Library on a NAS"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { onDone() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", action: add)
                        .disabled(share.isEmpty || busy)
                        .accessibilityIdentifier("nasAdd")
                }
            }
        }
    }

    private var account: NASAccount {
        NASAccount(connectionID: "setup", host: host.trimmingCharacters(in: .whitespaces), share: share, folder: folder, user: user, password: password)
    }

    private func browse() {
        guard !share.isEmpty else { return }
        checked = false
        run {
            folders = try await NASProbe.folders(account)
            library = try await NASProbe.library(account)
            checked = true
            name = library?.name ?? (folder.isEmpty ? share : (folder as NSString).lastPathComponent)
        }
    }

    private func add() {
        let connection = Connection(id: UUID().uuidString.lowercased(), kind: .nas,
                                    name: name.trimmingCharacters(in: .whitespaces).isEmpty ? (library?.name ?? share) : name.trimmingCharacters(in: .whitespaces),
                                    server: "", accountName: nil, host: host.trimmingCharacters(in: .whitespaces), share: share, folder: folder, user: user)
        model.connectedLibrary(connection, password: password)
        onDone()
    }

    private func run(_ action: @escaping () async throws -> Void) {
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                try await action()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
