import MatKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Scan: the ways in, each said once – the document camera, the label of a paper original (only where this MatPaper has archive numbers: it finds
/// the document), photos (made one PDF), a file of Files – into the inbox of a MatPaper, through the queue (it goes on offline and after the app was
/// left). Below the queue and what went up last. The camera opens on a tap (or with the tab: Settings › Scan, off by default – user 11.12.2026
/// "Es öffnet direkt Dokument Scannen … fühlt sich komisch an").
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
    @State private var error: String?
    @AppStorage("scan.openWithTab") private var openWithTab = false
    /// The first visit of the tab opens the camera too (the tab is made when it is first chosen: no change of the tab is seen then).
    @State private var visited = false
    private var queue: UploadQueue { UploadQueue.shared }

    var body: some View {
        NavigationStack {
            List {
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
                    .accessibilityIdentifier("scan")

                    PhotosPicker(selection: $photos, maxSelectionCount: 30, matching: .images) {
                        ScanWayRow(title: String(localized: "From Photos"), detail: String(localized: "Photos of letters are straightened like a scan"),
                                   symbol: "photo.on.rectangle")
                    }
                    .accessibilityIdentifier("photos")
                    Button {
                        importing = true
                    } label: {
                        ScanWayRow(title: String(localized: "From Files"), detail: String(localized: "PDFs, pictures, e-invoices and ZIP archives as they are"),
                                   symbol: "folder")
                    }
                    .accessibilityIdentifier("files")
                } header: {
                    Text("Into the inbox")
                } footer: {
                    Text("It lands in the inbox of \(model.currentConnection?.name ?? "MatPaper"); MatPaper reads the text and suggests the filing.")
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

                if let error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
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
                            Button("Clear") { queue.clearDone() }
                                .font(.caption)
                        }
                    }
                }
            }
            .matReadableWidth()
            .navigationTitle(Text("Scan"))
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
            }) { mode in
                ScannerView(mode: mode, labels: labelSetup) { pages in
                    camera = nil
                    upload = .pages(ScannedPages(pages: pages))
                } onCancel: {
                    camera = nil
                }
            }
            .sheet(item: $upload) { source in
                UploadSheet(source: source, connectionID: connectionID)
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf, .image, .xml, .zip], allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls):
                    importFiles(urls)
                case .failure(let failure):
                    error = failure.localizedDescription
                }
            }
            .onChange(of: photos) { _, items in
                guard !items.isEmpty else { return }
                Task { await loadPhotos(items) }
            }
            .onChange(of: model.pendingRoute) { _, route in follow(route) }
            // faster: choosing the tab opens the camera at once (Settings › Scan)
            .onChange(of: model.tab) { _, tab in
                if tab == .scan && openWithTab && model.pendingRoute == nil && upload == nil { scan() }
            }
            .onAppear {
                queue.reload()
                if !visited {
                    visited = true
                    if model.tab == .scan && openWithTab && model.pendingRoute == nil && upload == nil { scan() }
                }
                follow(model.pendingRoute)
            }
            .refreshable {
                UploadService.shared.resume()
                queue.reload()
            }
        }
    }

    private func follow(_ route: AppRoute?) {
        guard route == .scan else { return }
        model.pendingRoute = nil
        scan()
    }

    private func scan(_ mode: ScanCamera.Mode = .document) {
        error = nil
        #if DEBUG
        if FakeScan.isOn && mode == .document {
            upload = .pages(FakeScan.pages())
            return
        }
        #endif
        camera = mode
    }

    /// The label scanner of the MatPaper shown, while it has archive numbers (a library on a NAS has none).
    private var labelSetup: LabelSetup? {
        guard let store = model.current, let me = store.me, me.archiveNumbers?.enabled == true else { return nil }
        return LabelSetup(purpose: .find, prefix: me.archiveNumbers?.prefix, text: me.archiveText,
                          lookup: { try await store.document(archiveNumber: $0) },
                          open: { id in
                              opening = id
                              camera = nil
                          })
    }

    /// The files chosen, copied out of their place (Files gives access only for a moment).
    private func importFiles(_ urls: [URL]) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var copies: [URL] = []
        for url in urls {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let target = folder.appendingPathComponent(url.lastPathComponent)
            do {
                try FileManager.default.copyItem(at: url, to: target)
                copies.append(target)
            } catch {
                self.error = error.localizedDescription
            }
        }
        if !copies.isEmpty {
            upload = .files(copies)
        }
    }

    private func loadPhotos(_ items: [PhotosPickerItem]) async {
        var images: [UIImage] = []
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                images.append(image)
            }
        }
        photos = []
        if images.isEmpty {
            error = String(localized: "The photos could not be read.")
        } else {
            // a photo of a letter is cut out and straightened as a scan (the editor changes it)
            let pages = await Task.detached(priority: .userInitiated) { images.map { ScanPage.from($0) } }.value
            upload = .pages(ScannedPages(pages: pages))
        }
    }
}

/// What goes up: pages (a scan, photos) that become one PDF, or files as they are.
enum UploadSource: Identifiable {
    case pages(ScannedPages)
    case files([URL])

    var id: String {
        switch self {
        case .pages(let pages): return pages.id.uuidString
        case .files(let urls): return urls.map(\.path).joined()
        }
    }
}

/// Before the upload: the pages, the title (read from the first page on the device), which MatPaper.
struct UploadSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let source: UploadSource
    @State var connectionID: String
    @State private var title = ""
    @State private var reading = false
    @State private var saving = false
    @State private var error: String?
    /// The pages of a scan, changed here (the editor, turned, deleted, in another order, more scanned).
    @State private var pages: [ScanPage]
    @State private var editing: Int?
    @State private var scanningMore = false

    init(source: UploadSource, connectionID: String) {
        self.source = source
        _connectionID = State(initialValue: connectionID)
        if case .pages(let scanned) = source {
            _pages = State(initialValue: scanned.pages)
        } else {
            _pages = State(initialValue: [])
        }
    }

    private var takesTitle: Bool { ConnectionFeatures.takesTitle(connectionID) }

    var body: some View {
        NavigationStack {
            Form {
                switch source {
                case .pages:
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                ForEach(Array(pages.enumerated()), id: \.element.id) { index, page in
                                    pageTile(page, index: index)
                                }
                                Button {
                                    scanningMore = true
                                } label: {
                                    VStack(spacing: 6) {
                                        Image(systemName: "plus.viewfinder").font(.title2)
                                        Text("More pages").font(.caption)
                                    }
                                    .frame(width: 96, height: 150)
                                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(MatTheme.paperGreenText)
                                .accessibilityIdentifier("morePages")
                            }
                            .padding(.vertical, 4)
                        }
                    } footer: {
                        Text("\(pages.count) pages, one PDF – tap a page to change its edges, turn it or its look.")
                    }
                case .files(let urls):
                    Section {
                        ForEach(urls, id: \.self) { url in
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
                        Text("Read from the first page on this iPhone – MatPaper suggests the rest in the inbox.")
                    }
                }

                if model.connections.count > 1 {
                    Section {
                        Picker("MatPaper", selection: $connectionID) {
                            ForEach(model.connections) { connection in
                                Text(verbatim: connection.name).tag(connection.id)
                            }
                        }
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
            .navigationTitle(Text("Into the inbox"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView()
                    } else {
                        Button("Upload", action: save)
                            .accessibilityIdentifier("upload")
                    }
                }
            }
            .task { await suggest() }
            .sheet(item: Binding(get: { editing.map(EditedPage.init) }, set: { editing = $0?.index })) { edited in
                if pages.indices.contains(edited.index) {
                    PageEditorView(page: $pages[edited.index])
                }
            }
            .fullScreenCover(isPresented: $scanningMore) {
                ScannerView(pages: pages) { scanned in
                    pages = scanned
                    scanningMore = false
                } onCancel: {
                    scanningMore = false
                }
            }
        }
    }

    private struct EditedPage: Identifiable {
        let index: Int
        var id: Int { index }
    }

    /// A page: a tap opens the editor; its menu turns, moves or deletes it.
    private func pageTile(_ page: ScanPage, index: Int) -> some View {
        Button {
            editing = index
        } label: {
            VStack(spacing: 4) {
                Image(uiImage: page.rendered)
                    .resizable()
                    .scaledToFit()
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
            Button { pages[index] = page.with(rotation: page.rotation + 1) } label: { Label("Turn right", systemImage: "rotate.right") }
            if index > 0 {
                Button { pages.swapAt(index, index - 1) } label: { Label("Move left", systemImage: "arrow.left") }
            }
            if index < pages.count - 1 {
                Button { pages.swapAt(index, index + 1) } label: { Label("Move right", systemImage: "arrow.right") }
            }
            if pages.count > 1 {
                Button(role: .destructive) { pages.remove(at: index) } label: { Label("Delete the page", systemImage: "trash") }
            }
        }
    }

    private var isSingle: Bool {
        switch source {
        case .pages: return true
        case .files(let urls): return urls.count == 1
        }
    }

    private func suggest() async {
        switch source {
        case .pages:
            guard let first = pages.first?.rendered else { return }
            reading = true
            if let suggestion = await TitleSuggestion.suggest(from: first), title.isEmpty {
                title = suggestion
            }
            reading = false
        case .files(let urls):
            if urls.count == 1, title.isEmpty {
                title = urls[0].deletingPathExtension().lastPathComponent
            }
        }
    }

    private func save() {
        saving = true
        error = nil
        let source = source
        let connectionID = connectionID
        let title = takesTitle && isSingle ? title : nil
        Task {
            defer { saving = false }
            do {
                switch source {
                case .pages:
                    let name = Outbox.scanName()
                    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
                    let images = pages.map(\.rendered)
                    try await Task.detached(priority: .userInitiated) { try ScanPDF.make(images, to: url) }.value
                    try UploadService.shared.enqueue(file: url, fileName: name, connectionID: connectionID, title: title, move: true)
                case .files(let urls):
                    for url in urls {
                        try UploadService.shared.enqueue(file: url, fileName: url.lastPathComponent, connectionID: connectionID, title: title, move: true)
                    }
                }
                WidgetSummary.publish()
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// An item of the queue: its name, how far it is, MatPaper's answer.
struct OutboxRow: View {
    let item: OutboxItem
    let progress: Double?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(color)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: item.title?.isEmpty == false ? item.title! : item.fileName)
                    .lineLimit(1)
                Text(verbatim: detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                if item.state == .uploading, let progress {
                    ProgressView(value: progress)
                }
            }
            Spacer(minLength: 0)
            if item.state == .failed {
                Button {
                    UploadService.shared.retryItem(item.id)
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text("Try again"))
            }
        }
        .swipeActions {
            if item.state != .uploading {
                Button(role: .destructive) {
                    UploadService.shared.cancel(item.id)
                } label: {
                    Label("Remove", systemImage: "trash")
                }
            }
        }
        .accessibilityIdentifier("outboxItem")
    }

    private var symbol: String {
        switch item.state {
        case .waiting: return "clock"
        case .uploading: return "arrow.up.circle"
        case .done: return item.result == "created" ? "checkmark.circle.fill" : "checkmark.circle"
        case .failed: return "exclamationmark.triangle.fill"
        }
    }

    private var color: Color {
        switch item.state {
        case .done: return MatTheme.paperGreenText
        case .failed: return .red
        default: return .secondary
        }
    }

    private var detail: String {
        switch item.state {
        case .waiting:
            return item.message.map { String(localized: "Waiting – \($0)") } ?? String(localized: "Waiting for MatPaper")
        case .uploading:
            return String(localized: "Uploading \(Format.bytes(item.bytes))")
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
