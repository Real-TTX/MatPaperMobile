import MatKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Scan: the document camera, a file of Files, photos (made one PDF) – into the inbox of a MatPaper, through the queue (it goes on offline and after
/// the app was left). Below the queue and what went up last.
struct ScanView: View {
    @Environment(AppModel.self) private var model
    /// The MatPaper or library the scans go into first (the upload sheet may choose another).
    let connectionID: String
    @State private var camera = false
    @State private var importing = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var upload: UploadSource?
    @State private var error: String?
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
                        Label("From Photos", systemImage: "photo.on.rectangle")
                    }
                    .accessibilityIdentifier("photos")
                    Button {
                        importing = true
                    } label: {
                        Label("From Files", systemImage: "folder")
                    }
                    .accessibilityIdentifier("files")
                } footer: {
                    Text("It lands in the inbox of \(model.currentConnection?.name ?? "MatPaper"); MatPaper reads the text and suggests the filing.")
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
            .navigationTitle(Text("Scan"))
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    ConnectionSwitcher()
                }
            }
            .fullScreenCover(isPresented: $camera) {
                DocumentCamera { pages in
                    camera = false
                    upload = .pages(pages)
                } onCancel: {
                    camera = false
                }
                .ignoresSafeArea()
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
            .onAppear {
                queue.reload()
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

    private func scan() {
        error = nil
        #if DEBUG
        if FakeScan.isOn {
            upload = .pages(FakeScan.pages())
            return
        }
        #endif
        if DocumentCamera.isSupported {
            camera = true
        } else {
            error = String(localized: "This device has no document camera. Take the file from Files or Photos.")
        }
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
            upload = .pages(ScannedPages(images: images))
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

    init(source: UploadSource, connectionID: String) {
        self.source = source
        _connectionID = State(initialValue: connectionID)
    }

    private var takesTitle: Bool { ConnectionFeatures.takesTitle(connectionID) }

    var body: some View {
        NavigationStack {
            Form {
                switch source {
                case .pages(let pages):
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(Array(pages.images.enumerated()), id: \.offset) { _, image in
                                    Image(uiImage: image)
                                        .resizable()
                                        .scaledToFit()
                                        .frame(height: 150)
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                        .shadow(radius: 1)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    } footer: {
                        Text("\(pages.images.count) pages, one PDF")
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
        case .pages(let pages):
            guard let first = pages.images.first else { return }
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
                case .pages(let pages):
                    let name = Outbox.scanName()
                    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
                    let images = pages.images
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
