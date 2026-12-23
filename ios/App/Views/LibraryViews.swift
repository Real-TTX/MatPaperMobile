import MatKit
import QuickLook
import SwiftUI

/// The tabs of a library on a NAS: Dokumente · Eingang · Scannen · Einstellungen – as for a server, read here; MatPaper on the computer files and edits.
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

extension View {
    /// Looks up the documents a list of the library shows (`NASStore.query`): anew when the filter or the library changes. While somebody types it waits for a
    /// pause, and what was found before stays until there is something new.
    func lookingUp(_ documents: Binding<[PaperDocument]?>, in store: NASStore, _ filter: DocumentFilter, pending: Bool? = nil) -> some View {
        modifier(LibraryLookup(store: store, filter: filter, pending: pending, documents: documents))
    }
}

private struct LibraryLookup: ViewModifier {
    private struct Question: Equatable {
        let filter: DocumentFilter
        let changes: Int
    }

    let store: NASStore
    let filter: DocumentFilter
    let pending: Bool?
    @Binding var documents: [PaperDocument]?
    @State private var text: String?

    func body(content: Content) -> some View {
        content.task(id: Question(filter: filter, changes: store.changes)) {
            if let text, text != filter.text { try? await Task.sleep(nanoseconds: 200_000_000) }
            guard !Task.isCancelled else { return }
            text = filter.text
            let found = await store.query(filter, pending: pending)
            if !Task.isCancelled { documents = found }
        }
    }
}

/// The documents of the library: the search (also in the text the computer recognised), the filters, the order and the saved searches of the library.
struct LibraryDocumentsView: View {
    let store: NASStore
    @State private var filter = DocumentFilter()
    @State private var found: [PaperDocument]?
    @State private var showFilter = false

    var body: some View {
        // the page opens with the archive as it is; nil: the first search still runs
        let known = found ?? (filter == DocumentFilter() ? store.archive : nil)
        let documents = known ?? []
        let state = known == nil ? ListState.loading : ListState(count: documents.count, isKnown: store.refreshed != nil, status: store.status)
        NavigationStack {
            List {
                if !state.isProblem { StatusBanner(store: store) }
                if store.isNewerFormat {
                    Label("This library has a newer format: update MatPaper on your computer and this app.", systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(MatTheme.warningText)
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
            .lookingUp($found, in: store, filter, pending: false)
            .overlay {
                ListPlaceholder(state: state, retry: { await store.refresh() }) {
                    if filter.text.isEmpty && filter.isEmpty {
                        ContentUnavailableView("No documents yet", systemImage: "doc.text",
                                               description: Text("Scan a letter: it lands in the folder Eingang, and MatPaper on your computer files it."))
                    } else {
                        ContentUnavailableView.search
                    }
                }
            }
            .navigationTitle(Text(verbatim: store.connection.name))
            .navigationDestination(for: PaperDocument.self) { document in
                LibraryDocumentView(document: document, store: store)
                    .matPushedPage()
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

/// What waits in the library: the files of `Eingang/` and those not taken over yet. MatPaper on the computer takes them over (its suggestions, the template).
struct LibraryInboxView: View {
    let store: NASStore
    @State private var deleting: PaperDocument?
    @State private var blocking: PaperDocument?
    @State private var error: String?
    private var state: ListState { ListState(count: store.inbox.count, isKnown: store.refreshed != nil, status: store.status) }

    var body: some View {
        NavigationStack {
            List {
                if !state.isProblem { StatusBanner(store: store) }
                Section {
                    ForEach(store.inbox) { document in
                        NavigationLink(value: document) {
                            DocumentRow(document: document, store: store, marksInbox: false)
                        }
                        .accessibilityIdentifier("inboxDocument")
                        .swipeActions(edge: .trailing) {
                            // the trash of the library, the content on its blocklist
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
                } footer: {
                    if !store.inbox.isEmpty {
                        Text("MatPaper on your computer reads and files them.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .listRowSeparator(.hidden)
                    }
                }
            }
            .listStyle(.plain)
            .overlay {
                ListPlaceholder(state: state, retry: { await store.refresh() }) {
                    ContentUnavailableView("The inbox is empty", systemImage: "tray",
                                           description: Text("Scans go into the folder Eingang of the library."))
                }
            }
            .navigationTitle(Text("Inbox"))
            .navigationDestination(for: PaperDocument.self) { document in
                LibraryDocumentView(document: document, store: store)
                    .matPushedPage()
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    ConnectionSwitcher()
                }
            }
            .refreshable { await store.refresh() }
            .libraryDeleteQuestion(store: store, deleting: $deleting, blocking: $blocking, error: $error)
            .actionError($error)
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
            Text("It goes into the trash of the library. “Delete and block” also keeps a scan or an import from bringing the same file in again.")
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
                message.wrappedValue = NASError.text(error)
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
    /// The original is on its way for the share sheet.
    @State private var preparing = false
    @State private var error: String?

    var body: some View {
        ScrollViewReader { reader in
            page
                // whatever did not work, the reason stands below the picture: back to it
                .onChange(of: error) { if error != nil { withAnimation { reader.scrollTo(ErrorSection.place, anchor: .center) } } }
        }
    }

    private var page: some View {
        List {
            Section {
                Button(action: open) {
                    ThumbnailView(document: document, store: store, corner: 10)
                        .aspectRatio(0.707, contentMode: .fit)
                        .frame(maxHeight: 360)
                        .frame(maxWidth: .infinity)
                        .overlay {
                            if opening || preparing { ProgressView().controlSize(.large) }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Open the document"))
                .accessibilityIdentifier("openFile")
                .listRowBackground(Color.clear)
            }

            ErrorSection(message: error)

            if document.isPending {
                Section {
                    Label("Waits in the inbox of the library – MatPaper on your computer takes it over.", systemImage: "tray")
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                LabeledContent("Title", value: document.title)
                LabeledContent("Date", value: document.date.flatMap(PaperDate.day).map(Format.day) ?? "–")
                // each name opens the documents of the library that have it
                FilingLinks(document: document, showsRecipient: !store.names.recipients.isEmpty) { filter, title in
                    LibraryResultsView(store: store, filter: filter, title: title)
                }
                if let number = document.archiveNumber {
                    LabeledContent("Archive number", value: number.text(in: store.numberRanges))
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
                        Text(verbatim: recognised)
                            .font(.callout.monospaced())
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                    }
                    .navigationTitle(Text("Recognised text"))
                    .navigationBarTitleDisplayMode(.inline)
                        .matPushedPage(ground: nil)
                } label: {
                    Label("Recognised text", systemImage: "text.alignleft")
                }
            } header: {
                Text("Details")
            } footer: {
                Text("You file and edit in MatPaper on your computer.")
            }

            if !store.isNewerFormat {
                Section {
                    Button(role: .destructive) {
                        blocking = document
                    } label: {
                        Label("Delete and block", systemImage: "hand.raised.slash")
                            .foregroundStyle(MatTheme.errorText)
                    }
                    .accessibilityIdentifier("block")
                    Button(role: .destructive) {
                        deleting = document
                    } label: {
                        Label("Delete", systemImage: "trash")
                            .foregroundStyle(MatTheme.errorText)
                    }
                    .accessibilityIdentifier("delete")
                } footer: {
                    Text("Into the trash of the library. MatPaper on your computer brings it back or empties the trash.")
                }
            }
        }
        .navigationTitle(Text(verbatim: document.title))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: share) {
                    Label("Share the original", systemImage: "square.and.arrow.up")
                }
                .disabled(preparing || opening)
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

    /// The text of the document, or why there is none.
    private var recognised: String {
        guard let text = store.text(of: document) else { return String(localized: "MatPaper on your computer has not read its text yet.") }
        return text.isEmpty ? String(localized: "No text was recognised.") : text
    }

    private func open() {
        guard !opening, !preparing else { return }
        opening = true
        error = nil
        Task {
            defer { opening = false }
            if let url = await file() { preview = url }
        }
    }

    private func share() {
        guard !opening, !preparing else { return }
        preparing = true
        error = nil
        Task {
            defer { preparing = false }
            if let url = await file() { sharing = [url] }
        }
    }

    /// The file of the document, from the iPhone or the NAS; nil: `error` says why not.
    private func file() async -> URL? {
        do {
            return try await store.file(of: document)
        } catch {
            self.error = NASError.from(error).isTransient ? StatusText.notOpenedBefore : NASError.text(error, onLooking: true)
            return nil
        }
    }
}

/// What did not work on the page of a document: below its picture, where every action can be seen.
struct ErrorSection: View {
    static let place = "error"
    let message: String?

    var body: some View {
        if let message {
            Section {
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(MatTheme.errorText)
                    .accessibilityIdentifier("pageError")
            }
            .id(Self.place)
        }
    }
}

/// Adding a library on a NAS: the NAS, the account, the share (typed where the NAS shows none: it hides some), the folder of the library (browsed; a folder with
/// `.thixpaper/library.json` says so).
struct LibrarySetupView: View {
    @Environment(AppModel.self) private var model
    let onDone: () -> Void

    @State private var host = ""
    @State private var user = ""
    @State private var password = ""
    /// nil: nobody asked yet
    @State private var shares: [String]?
    @State private var typedShare = ""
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
                        startOver()
                        run { shares = try await NASProbe.shares(host: host, user: user, password: password) }
                    } label: {
                        HStack {
                            Text("Show the shares")
                            Spacer()
                            if busy { ProgressView() }
                        }
                    }
                    .disabled(host.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("nasShares")
                } header: {
                    Text("NAS")
                } footer: {
                    Text("A MatPaper library on a share of your NAS (SMB), without a server. The password stays in the keychain of this iPhone.")
                }
                .disabled(busy)

                if let shares {
                    Section {
                        if shares.isEmpty {
                            Text("No shares found for this account.")
                                .foregroundStyle(.secondary)
                            TextField("Shared folder", text: $typedShare)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .onSubmit { choose(typedShare) }
                                .accessibilityIdentifier("nasShareName")
                            Button("Check") { choose(typedShare) }
                                .disabled(typedShare.trimmingCharacters(in: Self.aroundShares).isEmpty)
                                .accessibilityIdentifier("nasCheck")
                        } else {
                            Picker("Share", selection: Binding(get: { share }, set: { choose($0) })) {
                                Text("Choose").tag("")
                                ForEach(shares, id: \.self) { Text(verbatim: $0).tag($0) }
                            }
                            .accessibilityIdentifier("nasShare")
                        }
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
                                Label("The MatPaper library “\(library.name ?? folder)”.", systemImage: "checkmark.seal")
                                    .foregroundStyle(MatTheme.paperGreenText)
                            } else {
                                Text("This folder is not a MatPaper library yet. The app shows its documents all the same; MatPaper on your computer makes it a library when it opens it.")
                            }
                        }
                    }
                    .disabled(busy)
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
                            .foregroundStyle(MatTheme.errorText)
                    }
                }
            }
            .matReadableWidth()
            // another NAS or another account: what was found belongs to the one before
            .onChange(of: [host, user, password]) { startOver() }
            .navigationTitle(Text("Connect NAS"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { onDone() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    // only what the app has looked into: a name with a slip in it would be a library that never opens
                    Button("Connect", action: add)
                        .disabled(!checked || busy)
                        .accessibilityIdentifier("nasAdd")
                }
            }
        }
    }

    private var account: NASAccount {
        NASAccount(connectionID: "setup", host: host.trimmingCharacters(in: .whitespaces), share: share, folder: folder, user: user, password: password)
    }

    private static let aroundShares = CharacterSet(charactersIn: " /\\")

    private func startOver() {
        shares = nil
        choose("")
    }

    private func choose(_ name: String) {
        share = name.trimmingCharacters(in: Self.aroundShares)
        folder = ""
        folders = []
        library = nil
        browse()
    }

    private func browse() {
        checked = false
        guard !share.isEmpty else { return }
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
                self.error = NASError.text(error, onLooking: true)
            }
        }
    }
}
