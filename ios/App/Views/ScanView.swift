import MatKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Scan: the ways in, each said once – the document camera, the label of a paper original (only where this MatPaper has archive numbers: it finds
/// the document), photos (made one PDF), a file of Files – into the inbox of a MatPaper, through the queue (it goes on offline and after the app was
/// left). Above them a scan that was begun and not uploaded, below the queue and what went up last. The camera opens on a tap (or with the tab:
/// Settings › Scan, off by default – user 11.12.2026 "Es öffnet direkt Dokument Scannen … fühlt sich komisch an").
struct ScanView: View {
    @Environment(AppModel.self) private var model
    /// The MatPaper or library the scans go into first (the upload sheet may choose another).
    let connectionID: String
    @State private var camera: ScanCamera.Mode?
    /// The document of a label, opened once the camera is closed (a route while the cover goes away was lost).
    @State private var opening: Int64?
    @State private var importing = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var upload: UploadSource?
    /// Files that were ready only when a scan was open already: their sheet comes after it.
    @State private var next: UploadSource?
    @State private var preparing: Preparing?
    @State private var error: String?
    @AppStorage("scan.openWithTab") private var openWithTab = false
    /// The first visit of the tab opens the camera too (the tab is made when it is first chosen: no change of the tab is seen then).
    @State private var visited = false
    private var queue: UploadQueue { UploadQueue.shared }
    private var drafts: ScanDrafts { ScanDrafts.shared }
    private var connection: Connection? { model.connections.first { $0.id == connectionID } }

    var body: some View {
        NavigationStack {
            List {
                if !drafts.left.isEmpty {
                    Section {
                        ForEach(drafts.left) { draft in
                            DraftRow(draft: draft) { open(draft) }
                        }
                    } header: {
                        Text("Not uploaded yet")
                    }
                }

                Section {
                    Button {
                        scan()
                    } label: {
                        Label("Scan a document", systemImage: "doc.viewfinder")
                            .font(.headline)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .listRowBackground(MatTheme.paperGreen)
                    .disabled(preparing != nil)
                    .accessibilityIdentifier("scan")

                    PhotosPicker(selection: $photos, maxSelectionCount: 30, matching: .images) {
                        ScanWayRow(title: String(localized: "From Photos"), detail: String(localized: "Photos of letters are straightened like a scan"),
                                   symbol: "photo.on.rectangle")
                    }
                    .disabled(preparing != nil)
                    .accessibilityIdentifier("photos")
                    Button {
                        importing = true
                    } label: {
                        ScanWayRow(title: String(localized: "From Files"), detail: filesText, symbol: "folder")
                    }
                    .disabled(preparing != nil)
                    .accessibilityIdentifier("files")
                    if let preparing {
                        HStack(spacing: 14) {
                            ProgressView()
                                .frame(width: 30)
                            Text(verbatim: preparing.text)
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("preparing")
                    }
                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(MatTheme.errorText)
                            .accessibilityIdentifier("scanError")
                    }
                } header: {
                    Text("Into the inbox")
                } footer: {
                    if let connection { Text(verbatim: ScanText.destination(connection)) }
                }

                if labelSetup != nil {
                    Section {
                        Button {
                            scan(.label)
                        } label: {
                            ScanWayRow(title: String(localized: "Scan a label"),
                                       detail: String(localized: "The archive number on a paper original – opens its document"),
                                       symbol: "qrcode.viewfinder")
                        }
                        .accessibilityIdentifier("scanLabel")
                    } header: {
                        Text("Find a paper original")
                    }
                }

                if !queue.open.isEmpty {
                    Section("Queue") {
                        ForEach(queue.open) { item in
                            OutboxRow(item: item, progress: queue.progress[item.id])
                        }
                    }
                }

                if !queue.done.isEmpty {
                    Section {
                        ForEach(queue.done.prefix(10)) { item in
                            if item.connectionID == connectionID, let id = item.documentID {
                                Button {
                                    model.route(.document(id))
                                } label: {
                                    OutboxRow(item: item, progress: nil)
                                }
                                .buttonStyle(.plain)
                            } else {
                                OutboxRow(item: item, progress: nil)
                            }
                        }
                    } header: {
                        HStack {
                            Text("Uploaded")
                            Spacer()
                            Button {
                                queue.clearDone()
                            } label: {
                                Text("Clear")
                                    .font(.caption)
                                    .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                                    .contentShape(Rectangle())
                            }
                            // the header stays as low as the others
                            .padding(.vertical, -14)
                            .accessibilityIdentifier("clearUploaded")
                        }
                    }
                }
            }
            .matReadableWidth()
            .navigationTitle(Text("Scan"))
            .pageBar()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    ConnectionSwitcher()
                }
            }
            .fullScreenCover(item: $camera, onDismiss: {
                if let opening {
                    self.opening = nil
                    model.route(.document(opening))
                }
                goOn()
            }) { mode in
                ScannerView(mode: mode, labels: labelSetup) { draft in
                    camera = nil
                    upload = UploadSource(content: .pages(draft))
                } onCancel: {
                    camera = nil
                }
            }
            .sheet(item: $upload, onDismiss: goOn) { source in
                UploadSheet(source: source, connectionID: connectionID)
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: UploadFile.types(for: connection), allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls):
                    Task { await importFiles(urls) }
                case .failure:
                    error = String(localized: "The files could not be read.")
                }
            }
            .onChange(of: photos) { _, items in
                guard !items.isEmpty else { return }
                Task { await loadPhotos(items) }
            }
            .onChange(of: model.pendingRoute) { _, route in follow(route) }
            // faster: choosing the tab opens the camera at once (Settings › Scan)
            .onChange(of: model.tab) { _, tab in
                if tab == .scan && openWithTab && model.pendingRoute == nil { scan() }
            }
            .onAppear {
                queue.reload()
                goOn()
                if !visited {
                    visited = true
                    if model.tab == .scan && openWithTab && model.pendingRoute == nil { scan() }
                }
                follow(model.pendingRoute)
            }
            .refreshable {
                UploadService.shared.resume(asked: true)
                queue.reload()
            }
        }
    }

    /// PDFs, pictures and e-invoices; an archive only for a MatPaper, which unpacks it.
    private var filesText: String {
        connection?.isNAS == true
            ? String(localized: "PDFs, pictures and e-invoices as they are")
            : String(localized: "PDFs, pictures, e-invoices and ZIP archives as they are")
    }

    private func follow(_ route: AppRoute?) {
        switch route {
        case .scan:
            model.pendingRoute = nil
            scan()
        case .scanned(let id):
            model.pendingRoute = nil
            Task {
                await drafts.refresh()
                if let draft = drafts.left.first(where: { $0.id == id }) { open(draft) }
            }
        default:
            break
        }
    }

    /// The scan open now goes first: its sheet or the camera is never taken away by another one (a widget, a link).
    private var isFree: Bool { camera == nil && upload == nil }

    private func scan(_ mode: ScanCamera.Mode = .document) {
        guard isFree else { return }
        error = nil
        #if DEBUG
        if FakeScan.isOn && mode == .document {
            Task { if let draft = try? await FakeScan.draft() { open(draft) } }
            return
        }
        #endif
        camera = mode
    }

    private func open(_ draft: ScanDraft) {
        guard isFree else { return }
        upload = UploadSource(content: .pages(draft))
    }

    /// Nothing is open (any more): the files that came meanwhile, else the scans left behind – only now, an open one is on the disk as well.
    private func goOn() {
        guard isFree else { return }
        if let next {
            self.next = nil
            upload = next
        } else {
            Task { await drafts.refresh() }
        }
    }

    /// The label scanner of the MatPaper shown, while it has archive numbers (a library on a NAS has none).
    private var labelSetup: LabelSetup? {
        guard let store = model.current, let me = store.me, me.archiveNumbers?.enabled == true else { return nil }
        return LabelSetup(purpose: .find, ranges: me.numberRanges, text: me.archiveText,
                          lookup: { try await store.document(archiveNumber: $0) },
                          open: { id in
                              opening = id
                              camera = nil
                          })
    }

    /// The files chosen, copied out of their place (Files gives access only for a moment) and made readable; one that could not be taken is named.
    private func importFiles(_ urls: [URL]) async {
        error = nil
        preparing = .files
        defer { preparing = nil }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let taken = await Task.detached(priority: .userInitiated) { UploadFile.take(urls, into: folder) }.value
        guard !taken.files.isEmpty else {
            error = taken.problems.joined(separator: "\n")
            return
        }
        next = UploadSource(content: .files(taken.files), problems: taken.problems)
        goOn()
    }

    private func loadPhotos(_ items: [PhotosPickerItem]) async {
        error = nil
        // photos that lie only in iCloud take their time
        preparing = .photos
        defer { preparing = nil }
        let draft = ScanDraft()
        drafts.inTheMaking.insert(draft.id)
        let result = await PhotoPages.add(items) { item in
            guard let data = try await item.loadTransferable(type: Data.self) else { throw CocoaError(.fileReadUnknown) }
            return try await Task.detached(priority: .userInitiated) { try PhotoPages.picture(of: data) }.value
        } add: { picture in
            // a photo of a letter is cut out and straightened as a scan (the editor changes it)
            try await draft.add(picture)
        }
        drafts.inTheMaking.remove(draft.id)
        photos = []
        guard result.missing > 0 else {
            open(draft)
            return
        }
        let reason = result.isFull ? OutboxError.full.localizedDescription : nil
        if draft.pages.isEmpty {
            error = reason ?? String(localized: "The photos could not be read.")
        } else {
            draft.note([ScanText.missing(result.missing, of: items.count), reason].compactMap { $0 }.joined(separator: "\n"))
            open(draft)
        }
    }
}

/// What was chosen is on its way into the app.
private enum Preparing {
    case photos, files

    var text: String {
        switch self {
        case .photos: String(localized: "Getting the photos ready …")
        case .files: String(localized: "Getting the files ready …")
        }
    }
}

enum ScanText {
    static func missing(_ count: Int, of all: Int) -> String {
        count == 1 ? String(localized: "One of \(all) photos could not be loaded.") : String(localized: "\(count) of \(all) photos could not be loaded.")
    }

    /// Where a scan goes and who takes it from there: a server reads it by itself, in a library on a NAS the computer does.
    static func destination(_ connection: Connection) -> String {
        connection.isNAS
            ? String(localized: "It goes into the folder Eingang of \(connection.name). MatPaper on your computer takes it over.")
            : String(localized: "It goes into the inbox of \(connection.name). MatPaper reads the text and suggests the filing.")
    }
}

/// What goes up: pages (a scan, photos) that become one PDF, or files as they are.
struct UploadSource: Identifiable {
    enum Content {
        case pages(ScanDraft)
        /// copies of the app's own
        case files([URL])
    }

    let content: Content
    /// The files chosen that could not be taken (what is missing in a scan stands in its draft).
    var problems: [String] = []

    var id: String {
        switch content {
        case .pages(let draft): return draft.id
        case .files(let urls): return urls.map(\.path).joined()
        }
    }
}

/// Before the upload: the pages, the title (read from the first page on the device), for whom it is, which MatPaper. The pages of a scan are nowhere else: the sheet goes only
/// with its buttons then, and "Abbrechen" asks before it throws them away.
struct UploadSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// The pages, changed here (the editor, turned, deleted, in another order, more scanned); nil: files.
    let draft: ScanDraft?
    /// The files not in the queue yet.
    @State private var files: [URL]
    /// What is missing in the selection.
    let problems: [String]
    private let isSingle: Bool
    @State var connectionID: String
    @State private var title = ""
    /// Nil: MatPaper finds out for whom it is.
    @State private var recipient: Int64?
    @State private var reading = false
    @State private var saving = false
    @State private var error: String?
    @State private var editing: ScanPage?
    @State private var scanningMore = false
    @State private var asking = false

    init(source: UploadSource, connectionID: String) {
        problems = source.problems
        _connectionID = State(initialValue: connectionID)
        switch source.content {
        case .pages(let draft):
            self.draft = draft
            _files = State(initialValue: [])
            isSingle = true
        case .files(let urls):
            draft = nil
            _files = State(initialValue: urls)
            isSingle = urls.count == 1
        }
    }

    private var takesTitle: Bool { ConnectionFeatures.takesTitle(connectionID) }

    /// Said at the top: what is missing, what went wrong, what the connection chosen cannot take.
    private var warnings: [String] {
        problems + [draft?.problem, refusal, error].compactMap { $0 }
    }

    /// Why the connection chosen cannot take what was picked (an archive for a library on a NAS); nil: it can.
    private var refusal: String? {
        guard let connection = model.connections.first(where: { $0.id == connectionID }) else { return nil }
        return files.lazy.compactMap { UploadFile.refusal(of: $0.lastPathComponent, by: connection) }.first
    }

    var body: some View {
        NavigationStack {
            Form {
                if !warnings.isEmpty {
                    Section {
                        ForEach(warnings, id: \.self) { warning in
                            Label(warning, systemImage: "exclamationmark.triangle")
                                .foregroundStyle(MatTheme.errorText)
                        }
                    }
                    .accessibilityIdentifier("uploadWarning")
                }

                if let draft {
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(Array(draft.pages.enumerated()), id: \.element.id) { index, page in
                                    pageTile(page, index: index, of: draft)
                                }
                                Button {
                                    scanningMore = true
                                } label: {
                                    VStack(spacing: 6) {
                                        Image(systemName: "plus.viewfinder").font(.title2)
                                        Text("More pages").font(.caption)
                                    }
                                    .frame(width: 90, height: 150)
                                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(MatTheme.paperGreenText)
                                .accessibilityIdentifier("morePages")
                            }
                            .padding(.vertical, 4)
                        }
                    } footer: {
                        Text("\(draft.pages.count) pages, one PDF – tap a page to change its edges, turn it or its look.")
                    }
                    .disabled(saving)
                } else {
                    Section {
                        ForEach(files, id: \.self) { url in
                            Label(url.lastPathComponent, systemImage: "doc")
                        }
                    }
                }

                if takesTitle && isSingle {
                    Section {
                        HStack {
                            TextField("Title", text: $title, axis: .vertical)
                                .accessibilityIdentifier("uploadTitle")
                            if reading { ProgressView() }
                        }
                    } header: {
                        Text("Title")
                    } footer: {
                        // nobody reads a file that was picked: its title is its name
                        if draft != nil { Text("Read from the first page. You can change it.") }
                    }
                }

                let recipients = ConnectionFeatures.recipients(connectionID)
                if !recipients.isEmpty {
                    Section {
                        RecipientPicker(entries: recipients, none: String(localized: "Automatic"), selection: $recipient)
                    }
                }

                if model.connections.count > 1 {
                    Section {
                        LabeledContent {
                            NameMenu(label: Text("Library"), name: model.connections.first { $0.id == connectionID }?.name ?? "–", selection: $connectionID) {
                                ForEach(model.connections) { connection in
                                    Text(verbatim: connection.name).tag(connection.id)
                                }
                            }
                        } label: {
                            Text("Library")
                        }
                    }
                }
            }
            .matReadableWidth()
            .sheetTitle(Text("Into the inbox"))
            .solidBar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if draft == nil { dismiss() } else { asking = true }
                    }
                    .disabled(saving)
                    // no popover at the button: with large letters it cut off its own answer on the iPad
                    .alert(Text("Discard the scan?"), isPresented: $asking) {
                        Button("Discard \(draft?.pages.count ?? 0) pages", role: .destructive) {
                            draft?.discard()
                            dismiss()
                        }
                        Button("Cancel", role: .cancel) {}
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView()
                    } else {
                        Button("Upload", action: save)
                            .disabled(refusal != nil || (draft?.working ?? 0) > 0)
                            .accessibilityIdentifier("upload")
                    }
                }
            }
            .interactiveDismissDisabled(draft != nil || saving)
            // each connection has recipients of its own
            .onChange(of: connectionID) { recipient = nil }
            .task { await draft?.drawPreviews() }
            .task { await suggest() }
            .sheet(item: $editing) { page in
                PageEditorView(page: page) { settings in
                    await draft?.change(page.id) { $0 = settings }
                }
            }
            .fullScreenCover(isPresented: $scanningMore) {
                ScannerView(draft: draft) { _ in
                    scanningMore = false
                } onCancel: {
                    scanningMore = false
                }
            }
        }
    }

    /// A page: a tap opens the editor; its menu turns, moves or deletes it.
    private func pageTile(_ page: ScanPage, index: Int, of draft: ScanDraft) -> some View {
        Button {
            editing = page
        } label: {
            VStack(spacing: 4) {
                PagePicture(page: page)
                    .frame(height: 150)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .shadow(radius: 1)
                Text(verbatim: "\(index + 1)").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Page \(index + 1)"))
        .accessibilityIdentifier("scanPage")
        .contextMenu {
            Button { Task { await draft.change(page.id) { $0.rotation = ($0.rotation + 1) % 4 } } } label: { Label("Turn the page", systemImage: "rotate.right") }
            if index > 0 {
                Button { draft.swapPages(index, index - 1) } label: { Label("Move left", systemImage: "arrow.left") }
            }
            if index < draft.pages.count - 1 {
                Button { draft.swapPages(index, index + 1) } label: { Label("Move right", systemImage: "arrow.right") }
            }
            if draft.pages.count > 1 {
                Button(role: .destructive) { draft.remove([page.id]) } label: { Label("Delete the page", systemImage: "trash") }.tint(.red)
            }
        }
    }

    private func suggest() async {
        guard title.isEmpty else { return }
        if let draft {
            guard let first = draft.pages.first else { return }
            reading = true
            defer { reading = false }
            guard let image = await Task.detached(priority: .userInitiated, operation: { try? first.rendered() }).value else { return }
            if let suggestion = await TitleSuggestion.suggest(from: image), title.isEmpty {
                title = suggestion
            }
        } else if isSingle, let file = files.first {
            title = file.deletingPathExtension().lastPathComponent
        }
    }

    private func save() {
        saving = true
        error = nil
        let connectionID = connectionID
        let title = takesTitle && isSingle ? title : nil
        let recipient = ConnectionFeatures.recipients(connectionID).first { $0.id == self.recipient }
        Task {
            defer {
                saving = false
                // also when one of them stayed behind: the others are in the queue
                UploadService.shared.resume()
            }
            do {
                if let draft {
                    let pages = draft.pages
                    let pdf = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
                    // the queue moved it away, unless something went wrong
                    defer { try? FileManager.default.removeItem(at: pdf) }
                    try await Task.detached(priority: .userInitiated) { try ScanPDF.make(pages, to: pdf) }.value
                    try UploadService.shared.add(file: pdf, fileName: Outbox.scanName(draft.created), connectionID: connectionID, title: title, recipient: recipient,
                                                 move: true)
                    // it is in the queue now: its pages are not needed any more
                    draft.discard()
                } else {
                    for file in files {
                        try UploadService.shared.add(file: file, fileName: file.lastPathComponent, connectionID: connectionID, title: title, recipient: recipient,
                                                     move: true)
                        // one that is in the queue does not go into it a second time when another one fails
                        files.removeAll { $0 == file }
                    }
                }
                WidgetSummary.publish()
                dismiss()
            } catch {
                self.error = error is ScanPDF.MissingPage ? error.localizedDescription : OutboxError.from(error).localizedDescription
            }
        }
    }
}

/// A page as it will look, small.
struct PagePicture: View {
    let page: ScanPage

    var body: some View {
        if let preview = page.preview {
            Image(uiImage: preview)
                .resizable()
                .scaledToFit()
        } else {
            Rectangle()
                .fill(Color(.tertiarySystemFill))
                .aspectRatio(0.707, contentMode: .fit)
                .overlay {
                    if page.isUnreadable {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(.secondary)
                    } else {
                        ProgressView()
                    }
                }
        }
    }
}

/// A scan that was begun and not uploaded: a tap goes on with it, the trash gives it up – after a question.
struct DraftRow: View {
    let draft: ScanDraft
    let onContinue: () -> Void
    @State private var asking = false

    var body: some View {
        HStack(spacing: 14) {
            Button(action: onContinue) {
                HStack(spacing: 14) {
                    if let first = draft.pages.first {
                        PagePicture(page: first)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.primary.opacity(0.08))) // paper on a white row
                            .frame(width: 42, height: 60)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Continue the scan")
                            .foregroundStyle(Color(uiColor: .label))
                        Text(verbatim: draft.facts)
                            .font(.caption)
                            .foregroundStyle(Color(uiColor: .secondaryLabel))
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("continueScan")
            Button {
                asking = true
            } label: {
                Image(systemName: "trash")
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .tint(.red)
            .accessibilityLabel(Text("Discard"))
            .accessibilityIdentifier("discardScan")
            .alert(Text("Discard the scan?"), isPresented: $asking) {
                Button("Discard \(draft.pages.count) pages", role: .destructive) { ScanDrafts.shared.discard(draft) }
                Button("Cancel", role: .cancel) {}
            }
        }
        .task { await draft.drawPreviews(first: true) }
    }
}

extension ScanDraft {
    /// When it was begun and how much of it is there: `22. Dez. 2026, 14:32 · 8 Seiten`.
    var facts: String {
        let begun = created.formatted(date: .abbreviated, time: .shortened)
        return String(localized: "\(begun) · \(pages.count) pages")
    }
}

/// An item of the queue: its name, how far it is, MatPaper's answer. One that has not arrived is the only copy of a document: it goes only after a question,
/// and with its connection gone it can go through another one or leave the app as a file.
struct OutboxRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    let item: OutboxItem
    let progress: Double?
    @State private var asking = false
    @State private var shared: SharedFile?
    @State private var problem: String?

    /// With the background session: it sends as soon as there is a network, for days if it has to.
    private var isWithSession: Bool {
        item.state == .uploading && !item.byShare && Outbox.connection(of: item, in: model.connections)?.isNAS != true
    }

    /// Not in MatPaper yet and in the hands of the person. Only what is just being written into a library, or sent by the share sheet, gets there first.
    private var isOpen: Bool { item.state == .waiting || item.state == .failed || isWithSession }

    /// On its way: what the session has only waits until something of it went.
    private var isMoving: Bool { item.state == .uploading && (progress != nil || !isWithSession) }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(color)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name)
                    .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                Text(verbatim: detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    // the reason of a refusal as a whole: it says what to do
                    .lineLimit(item.state == .failed || item.needsSignIn || typeSize.isAccessibilitySize ? nil : 2)
                if item.state == .uploading, let progress {
                    ProgressView(value: progress)
                }
            }
            Spacer(minLength: 0)
            if item.state == .failed {
                if Outbox.connection(of: item, in: model.connections) != nil {
                    Button {
                        UploadService.shared.retryItem(item.id)
                    } label: {
                        icon("arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(Text("Try again"))
                } else {
                    // trying again would only fail again: the ways that are left
                    Menu {
                        if !others.isEmpty { Section("Send to") { sendTo } }
                        shareButton
                    } label: {
                        icon("paperplane")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(Text("Send to"))
                    .accessibilityIdentifier("sendTo")
                }
            } else if item.state == .waiting, item.needsSignIn, let connection = Outbox.connection(of: item, in: model.connections) {
                Button { model.reconnecting = connection } label: { icon("person.crop.circle.badge.exclamationmark") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(Text("Connect again"))
                    .accessibilityIdentifier("connectAgain")
            }
        }
        .swipeActions(allowsFullSwipe: false) {
            if isOpen {
                // no destructive role: the list would take the row away before the answer
                Button {
                    asking = true
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .tint(.red)
            } else if item.state == .done {
                Button(role: .destructive) {
                    UploadService.shared.cancel(item.id)
                } label: {
                    Label("Remove", systemImage: "trash")
                }
            }
        }
        .contextMenu {
            if isOpen {
                if !others.isEmpty {
                    Menu {
                        sendTo
                    } label: {
                        Label("Send to", systemImage: "paperplane")
                    }
                }
                shareButton
                Button(role: .destructive) { asking = true } label: { Label("Delete", systemImage: "trash") }.tint(.red)
            }
        }
        .alert(question, isPresented: $asking) {
            Button("Delete", role: .destructive) { UploadService.shared.cancel(item.id) }
            Button("Cancel", role: .cancel) {}
        }
        .alert(Text(verbatim: problem ?? ""), isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {}
        .sheet(item: $shared) { file in
            ActivityView(items: [file.url])
        }
        // without it the name of the row would take the place of those in it
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("outboxItem")
    }

    private var name: String { item.title?.isEmpty == false ? item.title! : item.fileName }

    private var question: Text {
        // of an archive a part arrived: only that part is safe
        item.documentID == nil ? Text("Delete “\(name)”? It has not been uploaded yet.") : Text("Delete “\(name)”? Not everything in it arrived.")
    }

    /// The other connections that can take the file.
    private var others: [Connection] {
        model.connections.filter { $0.id != item.connectionID && UploadFile.refusal(of: item.fileName, by: $0) == nil }
    }

    private var sendTo: some View {
        ForEach(others) { connection in
            Button {
                UploadService.shared.send(item.id, to: connection)
            } label: {
                Text(verbatim: connection.name)
            }
        }
    }

    private var shareButton: some View {
        Button(action: share) { Label("Share the file", systemImage: "square.and.arrow.up") }
    }

    private func share() {
        do {
            shared = SharedFile(url: try UploadService.shared.copy(of: item))
        } catch {
            problem = OutboxError.from(error).localizedDescription
        }
    }

    private struct SharedFile: Identifiable {
        let url: URL
        var id: URL { url }
    }

    private func icon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
    }

    private var symbol: String {
        switch item.state {
        case .waiting: return "clock"
        case .uploading: return isMoving ? "arrow.up.circle" : "clock"
        case .done: return item.result == "created" ? "checkmark.circle.fill" : "checkmark.circle"
        case .failed: return "exclamationmark.triangle.fill"
        }
    }

    private var color: Color {
        switch item.state {
        case .done: return MatTheme.paperGreenText
        case .failed: return MatTheme.errorText
        case .waiting where item.needsSignIn: return MatTheme.warningText
        default: return .secondary
        }
    }

    private var detail: String {
        switch item.state {
        case .waiting:
            return item.message.map { String(localized: "Waiting – \($0)") } ?? String(localized: "Waiting for the connection")
        case .uploading:
            return isMoving ? String(localized: "Uploading \(Format.bytes(item.bytes))") : String(localized: "Waiting for the connection")
        case .failed:
            return item.message ?? String(localized: "Refused")
        case .done:
            switch item.result {
            case "duplicate": return String(localized: "Was in MatPaper already")
            case "blocked": return String(localized: "Blocked in MatPaper (Delete and block)")
            case "nostorage": return String(localized: "MatPaper has no storage location")
            default: return String(localized: "In the inbox – \(item.created.formatted(date: .omitted, time: .shortened))")
            }
        }
    }
}

extension ScanCamera.Mode: Identifiable {
    var id: String { rawValue }
}

/// A way into MatPaper on the page Scannen: what it is and, below, what it does.
struct ScanWayRow: View {
    let title: String
    let detail: String
    let symbol: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(MatTheme.paperGreenText)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                // a button's label takes the tint: only the symbol is green
                Text(verbatim: title)
                    .foregroundStyle(Color(uiColor: .label))
                Text(verbatim: detail)
                    .font(.caption)
                    .foregroundStyle(Color(uiColor: .secondaryLabel))
            }
        }
        .padding(.vertical, 2)
    }
}
