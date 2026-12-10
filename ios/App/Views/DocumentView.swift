import MatKit
import QuickLook
import SwiftUI
import UIKit

/// The page of a document: its first page (a tap opens the file in QuickLook – PDF pages, zoom, search), the inbox with MatPaper's suggestions, the
/// filing, the invoice facts, the recognised text; edit, share, analyse again, delete – each only where `/me` and the document allow it.
struct DocumentView: View {
    @Environment(\.dismiss) private var dismiss
    let store: PaperStore
    @State private var document: PaperDocument
    @State private var suggestions: Suggestions?
    @State private var preview: URL?
    @State private var opening = false
    @State private var editing: FilingEditor.Mode?
    @State private var sharing: [Any]?
    @State private var asking: Question?
    @State private var error: String?
    @State private var busy = false

    enum Question: Identifiable {
        case delete
        case block
        case analyze
        var id: Self { self }
    }

    init(document: PaperDocument, store: PaperStore) {
        self.store = store
        _document = State(initialValue: document)
    }

    private var me: PaperMe? { store.me }
    private var canFile: Bool { (me?.canFile ?? false) && document.editable }
    private var canDelete: Bool { (me?.canDelete ?? false) && document.ownerActions }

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

            if document.isPending || document.isIgnored {
                inboxSection
            }

            Section {
                LabeledContent("Title", value: document.title)
                LabeledContent("Date", value: document.date.flatMap(PaperDate.day).map(Format.day) ?? String(localized: "None"))
                LabeledContent("Correspondent", value: document.correspondent?.name ?? "–")
                LabeledContent("Document type", value: document.documentType?.name ?? "–")
                if let project = document.project {
                    LabeledContent("Project", value: project.name)
                }
                if !document.tagList.isEmpty {
                    LabeledContent("Tags") { TagChips(tags: document.tagList) }
                }
                if let number = document.archiveSerialNumber {
                    LabeledContent("Archive number", value: me?.archiveText(number) ?? "\(number)")
                }
            } header: {
                Text("Filing")
            }

            if let invoice = document.invoice {
                invoiceSection(invoice)
            }

            Section {
                if let location = document.storageLocation {
                    LabeledContent(document.isPending ? String(localized: "Will be filed in") : String(localized: "Storage location"), value: location.name)
                }
                if let owner = document.owner {
                    LabeledContent("Owner", value: owner.name)
                }
                if document.isCommon == true {
                    LabeledContent("Common area", value: String(localized: "Everybody sees it"))
                }
                if let added = document.added.flatMap(ISODate.parse) {
                    LabeledContent("Added", value: added.formatted(date: .abbreviated, time: .shortened))
                }
                if let name = document.fileName {
                    LabeledContent("File", value: name)
                }
                if let size = document.fileSize {
                    LabeledContent("Size", value: fileDetails(size))
                }
                NavigationLink {
                    RecognizedTextView(document: document, store: store)
                } label: {
                    Label("Recognised text", systemImage: "text.alignleft")
                }
                .accessibilityIdentifier("text")
            } header: {
                Text("Details")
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
            ToolbarItemGroup(placement: .topBarTrailing) {
                if canFile && document.deleted != true {
                    Button("Edit") { editing = .edit }
                        .accessibilityIdentifier("edit")
                }
                menu
            }
        }
        .refreshable { await reload() }
        .task { await reload() }
        .quickLookPreview($preview)
        .sheet(item: $editing) { mode in
            FilingEditor(document: document, store: store, mode: mode) { changed in
                document = changed
                if mode == .confirm { dismiss() }
            }
        }
        .sheet(isPresented: Binding(get: { sharing != nil }, set: { if !$0 { sharing = nil } })) {
            if let sharing {
                ActivityView(items: sharing)
                    .presentationDetents([.medium, .large])
            }
        }
        .confirmationDialog(questionTitle, isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), titleVisibility: .visible) {
            switch asking {
            case .delete:
                Button("Move to the bin", role: .destructive) { run { try await store.delete(document, block: false); dismiss() } }
                if me?.canBlock == true {
                    Button("Delete and block", role: .destructive) { run { try await store.delete(document, block: true); dismiss() } }
                }
            case .block:
                Button("Delete and block", role: .destructive) { run { try await store.delete(document, block: true); dismiss() } }
                    .accessibilityIdentifier("confirmBlock")
            case .analyze:
                Button("Fill the empty fields") { run { document = try await store.analyze(document, overwrite: false) } }
                Button("Read everything anew") { run { document = try await store.analyze(document, overwrite: true) } }
            case nil:
                EmptyView()
            }
        } message: {
            switch asking {
            case .delete:
                Text(me?.canBlock == true
                     ? String(localized: "It goes into MatPaper's bin. “Delete and block” also keeps an import from bringing the same file in again.")
                     : String(localized: "It goes into MatPaper's bin."))
            case .block:
                Text("It goes into MatPaper's bin, and an import or upload of the same file is left out from now on.")
            case .analyze:
                Text("MatPaper reads the type, correspondent, date and invoice number again from the text or the e-invoice data.")
            case nil:
                EmptyView()
            }
        }
    }

    // MARK: - parts

    private var inboxSection: some View {
        Section {
            if document.isIgnored {
                Label("Ignored – the next search of a storage location does not offer it again.", systemImage: "eye.slash")
                    .foregroundStyle(.secondary)
                if canFile {
                    Button {
                        run { try await store.backToInbox(document); document.review = "pending" }
                    } label: {
                        Label("Back to the inbox", systemImage: "tray.and.arrow.down")
                    }
                }
            } else {
                if document.isReading {
                    Label("MatPaper is still reading the text …", systemImage: "text.viewfinder")
                        .foregroundStyle(.secondary)
                }
                if let suggestions, canFile {
                    suggestionRows(suggestions)
                }
                if canFile {
                    Button {
                        editing = .confirm
                    } label: {
                        Label("Check and confirm", systemImage: "checkmark.circle.fill")
                            .font(.headline)
                    }
                    .disabled(document.isReading)
                    .accessibilityIdentifier("confirm")
                    if me?.hasInbox == true {
                        Button {
                            run { try await store.ignore(document); dismiss() }
                        } label: {
                            Label("Ignore", systemImage: "eye.slash")
                        }
                        .accessibilityIdentifier("ignore")
                    }
                }
                if canDelete && me?.canBlock == true {
                    Button(role: .destructive) {
                        asking = .block
                    } label: {
                        Label("Delete and block", systemImage: "hand.raised.slash")
                    }
                    .accessibilityIdentifier("block")
                }
            }
        } header: {
            Text("Inbox")
        } footer: {
            if !document.isIgnored && canFile {
                Text("Confirming files it into its storage location; MatPaper names and sorts the file by the fields.")
            }
        }
    }

    @ViewBuilder
    private func suggestionRows(_ suggestions: Suggestions) -> some View {
        if let existing = suggestions.existingCorrespondent, existing.id != document.correspondent?.id {
            Button {
                var change = DocumentChange()
                change.set("correspondent", .int(existing.id))
                run { document = try await store.change(document, change) }
            } label: {
                Label("Correspondent: \(existing.name)", systemImage: "sparkles")
            }
        }
        ForEach(suggestions.correspondents.prefix(3), id: \.self) { name in
            Button {
                var change = DocumentChange()
                change.set("correspondent", .string(name))
                change.set("createNames", .bool(true))
                run { document = try await store.change(document, change) }
            } label: {
                Label("New correspondent: \(name)", systemImage: "sparkles")
            }
        }
        if let number = suggestions.archiveSerialNumber, number != document.archiveSerialNumber {
            Button {
                var change = DocumentChange()
                change.set("archiveSerialNumber", .int(number))
                run { document = try await store.change(document, change) }
            } label: {
                Label("Archive number from the label: \(me?.archiveText(number) ?? "\(number)")", systemImage: "number")
            }
        }
    }

    private func invoiceSection(_ invoice: InvoiceFacts) -> some View {
        Section {
            if let gross = invoice.gross {
                LabeledContent("Amount", value: Format.money(gross, currency: invoice.currency))
            }
            if let net = invoice.net {
                LabeledContent("Net", value: Format.money(net, currency: invoice.currency))
            }
            if let tax = invoice.tax {
                LabeledContent("Tax", value: Format.money(tax, currency: invoice.currency))
            }
            if let number = invoice.number {
                LabeledContent("Invoice number", value: number)
            }
            if let due = invoice.dueDate.flatMap(PaperDate.day) {
                LabeledContent("Due", value: Format.day(due))
            }
            if invoice.fromEInvoice == true {
                Label("From the e-invoice data", systemImage: "checkmark.seal")
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Invoice")
        }
    }

    private var menu: some View {
        Menu {
            Button {
                share()
            } label: {
                Label("Share the original", systemImage: "square.and.arrow.up")
            }
            .accessibilityIdentifier("shareOriginal")
            if me?.canShare == true && document.ownerActions && document.deleted != true {
                Button {
                    run {
                        guard let api = store.api else { return }
                        let link = try await api.createShareLink(document.id, expires: Calendar.current.date(byAdding: .day, value: 30, to: Date()))
                        if let url = URL(string: link.url) { sharing = [url] }
                    }
                } label: {
                    Label("Share a link (30 days)", systemImage: "link")
                }
            }
            if canFile && me?.hasInbox == true && document.deleted != true {
                Button {
                    asking = .analyze
                } label: {
                    Label("Analyse again", systemImage: "wand.and.stars")
                }
            }
            if canDelete && document.deleted != true {
                Button(role: .destructive) {
                    asking = .delete
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .accessibilityIdentifier("delete")
            }
        } label: {
            Label("More", systemImage: "ellipsis.circle")
        }
        .accessibilityIdentifier("more")
    }

    private var questionTitle: String {
        switch asking {
        case .delete: return String(localized: "Delete “\(document.title)”?")
        case .block: return String(localized: "Delete and block “\(document.title)”?")
        case .analyze: return String(localized: "Analyse again?")
        case nil: return ""
        }
    }

    private func fileDetails(_ size: Int64) -> String {
        if let pages = document.pageCount, pages > 0 {
            return String(localized: "\(Format.bytes(size)) · \(pages) pages")
        }
        return Format.bytes(size)
    }

    // MARK: - actions

    private func reload() async {
        guard let api = store.api else { return }
        if let fresh = try? await api.document(document.id) {
            document = fresh
        }
        if document.isPending, store.me?.hasInbox == true {
            suggestions = try? await api.suggestions(document.id)
        }
    }

    private func open() {
        guard !opening else { return }
        opening = true
        Task {
            defer { opening = false }
            do {
                preview = try await FileCache.file(of: document, store: store)
            } catch {
                self.error = PaperStore.isOffline(error)
                    ? String(localized: "This document was not opened on this iPhone before: it needs MatPaper.")
                    : error.localizedDescription
            }
        }
    }

    private func share() {
        Task {
            do {
                sharing = [try await FileCache.file(of: document, store: store)]
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func run(_ action: @escaping () async throws -> Void) {
        guard !busy else { return }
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

/// The text MatPaper recognised, to read and copy.
struct RecognizedTextView: View {
    let document: PaperDocument
    let store: PaperStore
    @State private var text: String?
    @State private var error: String?

    var body: some View {
        ScrollView {
            if let text {
                Text(verbatim: text.isEmpty ? String(localized: "No text was recognised.") : text)
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            } else if let error {
                ContentUnavailableView("Not available", systemImage: "text.badge.xmark", description: Text(error))
            } else {
                ProgressView().padding()
            }
        }
        .navigationTitle(Text("Recognised text"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do {
                guard let api = store.api else { throw URLError(.userAuthenticationRequired) }
                text = try await api.text(document.id)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// The share sheet of iOS for a file or a link.
struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
