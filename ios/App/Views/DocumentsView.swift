import MatKit
import SwiftUI

/// A document opened by its id (a link of a widget, a finished upload).
struct DocumentRef: Hashable {
    let id: Int64
}

/// The archive: the search over text and title (a number is also an archive number), the filters of MatPaper's document list, the order.
struct DocumentsView: View {
    @Environment(AppModel.self) private var model
    let store: PaperStore
    /// The middle column of the iPad's split view: a tap chooses the document shown beside the list (no stack of its own).
    var selection: Binding<Int64?>?
    @State private var query: DocumentQuery
    @State private var showFilter = false
    /// The label scanner (the barcode of the bar): the label of a paper original opens its document, as the barcode of MatPaper's header.
    @State private var scanningLabel = false
    @State private var opening: Int64?
    @State private var path = NavigationPath()

    init(store: PaperStore, selection: Binding<Int64?>? = nil) {
        self.store = store
        self.selection = selection
        _query = State(initialValue: DocumentQuery(store: store))
    }

    var body: some View {
        if let selection {
            decorated(List(selection: selection) { rows(selectable: true) })
        } else {
            NavigationStack(path: $path) {
                decorated(List { rows(selectable: false) })
            }
        }
    }

    @ViewBuilder
    private func rows(selectable: Bool) -> some View {
                StatusBanner(store: store)
                if query.filter.text.isEmpty && query.filter.isEmpty {
                    BrowseBar(filter: $query.filter, names: store.nameLists)
                }
                NameSuggestions(filter: $query.filter, names: store.nameLists)
                if !query.filter.isEmpty {
                    ActiveFilters(filter: $query.filter)
                }
                ForEach(query.items) { document in
                    Group {
                        if selectable {
                            DocumentRow(document: document, store: store)
                                .tag(document.id)
                        } else {
                            NavigationLink(value: document) {
                                DocumentRow(document: document, store: store)
                            }
                        }
                    }
                    .accessibilityIdentifier("document")
                    .onAppear {
                        if document.id == query.items.last?.id {
                            Task { await query.loadMore() }
                        }
                    }
                }
                if query.loading && !query.items.isEmpty && query.hasMore {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                }
                if let error = query.error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
                if !query.items.isEmpty {
                    Text(countText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .listRowSeparator(.hidden)
                }
    }

    private func decorated<Content: View>(_ content: Content) -> some View {
            content
            .listStyle(.plain)
            .overlay {
                if query.items.isEmpty && !query.loading {
                    if query.filter.text.isEmpty && query.filter.isEmpty {
                        ContentUnavailableView("No documents yet", systemImage: "doc.text",
                                               description: Text("Scan a letter or upload a file: it lands in the inbox first."))
                    } else {
                        ContentUnavailableView.search
                    }
                } else if query.items.isEmpty && query.loading {
                    ProgressView()
                }
            }
            .navigationTitle(Text("Documents"))
            .navigationDestination(for: PaperDocument.self) { document in
                DocumentView(document: document, store: store)
            }
            .navigationDestination(for: DocumentRef.self) { ref in
                DocumentLoader(id: ref.id, store: store)
            }
            .searchable(text: $query.filter.text, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Title, text or archive number"))
            .refreshable {
                await store.refresh()
                await query.reload()
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    ConnectionSwitcher()
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    // the scan symbol: what to scan (user 11.12.2026 "ein Dropdown oben rechts beim Scan Symbol … Document / Barcode")
                    Menu {
                        Button {
                            model.route(.scan)
                        } label: {
                            Label("Document", systemImage: "doc.viewfinder")
                        }
                        .accessibilityIdentifier("scanDocument")
                        if labelSetup != nil {
                            Button {
                                scanningLabel = true
                            } label: {
                                Label("Barcode", systemImage: "qrcode.viewfinder")
                            }
                            .accessibilityIdentifier("scanLabel")
                        }
                    } label: {
                        Label("Scan", systemImage: "viewfinder")
                    }
                    .accessibilityIdentifier("scanMenu")
                    sortMenu
                    Button {
                        showFilter = true
                    } label: {
                        Label("Filter", systemImage: query.filter.isEmpty ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    }
                    .accessibilityIdentifier("filter")
                }
            }
            .sheet(isPresented: $showFilter) {
                FilterSheet(filter: $query.filter, names: store.nameLists)
            }
            .fullScreenCover(isPresented: $scanningLabel, onDismiss: {
                if let opening {
                    self.opening = nil
                    follow(.document(opening))
                }
            }) {
                ScannerView(mode: .label, labels: labelSetup) { _ in
                    scanningLabel = false
                } onCancel: {
                    scanningLabel = false
                }
            }
            .task(id: query.filter) {
                // typing: wait for a pause
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard !Task.isCancelled else { return }
                await query.reload()
            }
            .onChange(of: store.changed) {
                Task { await query.reload() }
            }
            .onChange(of: model.pendingRoute) { _, route in follow(route) }
            .onAppear { follow(model.pendingRoute) }
    }

    private var countText: String {
        query.offline ? String(localized: "\(query.items.count) documents kept on this iPhone") : String(localized: "\(query.total) documents")
    }

    private var sortMenu: some View {
        Menu {
            Picker(selection: $query.filter.sort) {
                Text("Newest added").tag(DocumentFilter.Sort.added)
                Text("Date, newest first").tag(DocumentFilter.Sort.newest)
                Text("Date, oldest first").tag(DocumentFilter.Sort.oldest)
                Text("Title").tag(DocumentFilter.Sort.title)
                Text("Amount, highest first").tag(DocumentFilter.Sort.amountDesc)
                Text("Amount, lowest first").tag(DocumentFilter.Sort.amount)
                Text("Archive number").tag(DocumentFilter.Sort.asn)
            } label: {
                Text("Order")
            }
        } label: {
            Label("Order", systemImage: "arrow.up.arrow.down")
        }
        .accessibilityIdentifier("sort")
    }

    /// While this MatPaper has archive numbers: a label read opens its document here.
    private var labelSetup: LabelSetup? {
        guard let me = store.me, me.archiveNumbers?.enabled == true else { return nil }
        let store = store
        return LabelSetup(purpose: .find, prefix: me.archiveNumbers?.prefix, text: me.archiveText,
                          lookup: { try await store.document(archiveNumber: $0) },
                          open: { id in
                              opening = id
                              scanningLabel = false
                          })
    }

    private func follow(_ route: AppRoute?) {
        guard case .document(let id) = route else { return }
        model.pendingRoute = nil
        if let selection {
            selection.wrappedValue = id
            return
        }
        path = NavigationPath()
        if let document = store.cached(id) {
            path.append(document)
        } else {
            path.append(DocumentRef(id: id))
        }
    }
}

/// A document known only by its id: loaded from MatPaper.
struct DocumentLoader: View {
    let id: Int64
    let store: PaperStore
    @State private var document: PaperDocument?
    @State private var error: String?

    var body: some View {
        Group {
            if let document {
                DocumentView(document: document, store: store)
            } else if let error {
                ContentUnavailableView("Not available", systemImage: "doc.questionmark", description: Text(error))
            } else {
                ProgressView()
            }
        }
        .task {
            if let cached = store.cached(id) {
                document = cached
                return
            }
            do {
                guard let api = store.api else { throw URLError(.userAuthenticationRequired) }
                document = try await api.document(id)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// The filters set, each a chip that removes it.
struct ActiveFilters: View {
    @Binding var filter: DocumentFilter

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(filter.correspondents) { correspondent in
                    chip(correspondent.name, symbol: "person") { filter.correspondents.removeAll { $0.id == correspondent.id } }
                }
                if let type = filter.type {
                    chip(type.name, symbol: "doc") { filter.type = nil }
                }
                ForEach(filter.tags) { tag in
                    chip(tag.name, symbol: "tag") { filter.tags.removeAll { $0.id == tag.id } }
                }
                if let project = filter.project {
                    chip(project.name, symbol: "folder") { filter.project = nil }
                }
                if filter.from != nil || filter.to != nil {
                    chip(dateText, symbol: "calendar") {
                        filter.from = nil
                        filter.to = nil
                    }
                }
            }
        }
        .listRowSeparator(.hidden)
    }

    private var dateText: String {
        switch (filter.from, filter.to) {
        case let (from?, to?): return "\(Format.day(from)) – \(Format.day(to))"
        case let (from?, nil): return String(localized: "from \(Format.day(from))")
        case let (nil, to?): return String(localized: "until \(Format.day(to))")
        default: return ""
        }
    }

    private func chip(_ text: String, symbol: String, remove: @escaping () -> Void) -> some View {
        Button(action: remove) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                Text(text)
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
            }
            .font(.caption)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(MatTheme.paperGreen.opacity(0.14), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Remove filter \(text)"))
    }
}

/// The filters of the list: correspondents, type, tags (any or all), project, a span of days.
struct FilterSheet: View {
    @Binding var filter: DocumentFilter
    let names: NameLists
    @Environment(\.dismiss) private var dismiss
    @State private var draft = DocumentFilter()

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        NamePicker(title: String(localized: "Correspondents"), entries: names.correspondents,
                                   selection: chosen(\.correspondents), multiple: true)
                    } label: {
                        LabeledContent("Correspondents", value: draft.correspondents.map(\.name).joined(separator: ", "))
                    }
                    NavigationLink {
                        NamePicker(title: String(localized: "Document type"), entries: names.types, selection: single(\.type), multiple: false)
                    } label: {
                        LabeledContent("Document type", value: draft.type?.name ?? "")
                    }
                    NavigationLink {
                        NamePicker(title: String(localized: "Tags"), entries: names.tags, selection: chosen(\.tags), multiple: true)
                    } label: {
                        LabeledContent("Tags", value: draft.tags.map(\.name).joined(separator: ", "))
                    }
                    if draft.tags.count > 1 {
                        Toggle("Every tag must be there", isOn: $draft.allTags)
                    }
                    NavigationLink {
                        NamePicker(title: String(localized: "Project"), entries: names.projects, selection: single(\.project), multiple: false)
                    } label: {
                        LabeledContent("Project", value: draft.project?.name ?? "")
                    }
                }

                Section {
                    Toggle("From", isOn: Binding(get: { draft.from != nil }, set: { draft.from = $0 ? (draft.from ?? defaultFrom) : nil }))
                    if let from = draft.from {
                        DatePicker("From", selection: Binding(get: { from }, set: { draft.from = $0 }), displayedComponents: .date)
                            .labelsHidden()
                    }
                    Toggle("Until", isOn: Binding(get: { draft.to != nil }, set: { draft.to = $0 ? (draft.to ?? Date()) : nil }))
                    if let to = draft.to {
                        DatePicker("Until", selection: Binding(get: { to }, set: { draft.to = $0 }), displayedComponents: .date)
                            .labelsHidden()
                    }
                } header: {
                    Text("Date")
                } footer: {
                    Text("The date of the document, else the day it was added.")
                }

                if !draft.isEmpty {
                    Section {
                        Button("Reset filters", role: .destructive) {
                            let text = draft.text
                            let sort = draft.sort
                            draft = DocumentFilter()
                            draft.text = text
                            draft.sort = sort
                        }
                    }
                }
            }
            .matReadableWidth()
            .navigationTitle(Text("Filter"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Show") {
                        filter = draft
                        dismiss()
                    }
                    .accessibilityIdentifier("applyFilter")
                }
            }
        }
        .onAppear { draft = filter }
    }

    private var defaultFrom: Date {
        Calendar.current.date(byAdding: .year, value: -1, to: Date()) ?? Date()
    }

    private func chosen(_ key: WritableKeyPath<DocumentFilter, [Named]>) -> Binding<[NameChoice]> {
        Binding(get: { draft[keyPath: key].map(NameChoice.existing) },
                set: { draft[keyPath: key] = $0.compactMap(\.named) })
    }

    private func single(_ key: WritableKeyPath<DocumentFilter, Named?>) -> Binding<[NameChoice]> {
        Binding(get: { draft[keyPath: key].map { [NameChoice.existing($0)] } ?? [] },
                set: { draft[keyPath: key] = $0.first?.named })
    }
}

/// What a name field holds: one of MatPaper's names, or a new one MatPaper makes (`createNames`).
enum NameChoice: Hashable, Identifiable {
    case existing(Named)
    case new(String)

    var id: String {
        switch self {
        case .existing(let named): return "id:\(named.id)"
        case .new(let name): return "new:\(name.lowercased())"
        }
    }

    var name: String {
        switch self {
        case .existing(let named): return named.name
        case .new(let name): return name
        }
    }

    var named: Named? {
        if case .existing(let named) = self { return named }
        return nil
    }
}

/// Choosing names (one or several) with a search; with `allowNew` a name typed that does not exist yet can be chosen as a new one.
struct NamePicker: View {
    let title: String
    let entries: [NameEntry]
    @Binding var selection: [NameChoice]
    let multiple: Bool
    var allowNew = false
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        List {
            if !multiple && !selection.isEmpty {
                Button {
                    selection = []
                    dismiss()
                } label: {
                    Label("None", systemImage: "xmark.circle")
                }
            }
            if allowNew, let typed = newName {
                Button {
                    choose(.new(typed))
                } label: {
                    Label("Create “\(typed)”", systemImage: "plus.circle")
                }
                .accessibilityIdentifier("createName")
            }
            ForEach(selection.filter { if case .new = $0 { return true } else { return false } }) { choice in
                row(choice, count: nil, color: nil)
            }
            ForEach(filtered) { entry in
                row(.existing(entry.named), count: entry.documentCount, color: entry.color)
            }
        }
        .matReadableWidth()
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Search"))
        .navigationTitle(Text(verbatim: title))
        .navigationBarTitleDisplayMode(.inline)
    }

    private var filtered: [NameEntry] {
        let text = search.trimmingCharacters(in: .whitespaces)
        let list = entries.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return text.isEmpty ? list : list.filter { $0.name.localizedCaseInsensitiveContains(text) }
    }

    /// The text typed, when no name has it.
    private var newName: String? {
        let text = search.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, !entries.contains(where: { $0.name.caseInsensitiveCompare(text) == .orderedSame }) else { return nil }
        return text
    }

    private func row(_ choice: NameChoice, count: Int?, color: String?) -> some View {
        Button {
            choose(choice)
        } label: {
            HStack {
                if let color {
                    Circle().fill(Format.color(color)).frame(width: 10, height: 10)
                }
                Text(verbatim: choice.name)
                    .foregroundStyle(.primary)
                if case .new = choice {
                    Text("new")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let count {
                    Text(verbatim: "\(count)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if selection.contains(where: { $0.id == choice.id }) {
                    Image(systemName: "checkmark")
                        .foregroundStyle(MatTheme.paperGreenText)
                }
            }
        }
        .accessibilityIdentifier("name")
    }

    private func choose(_ choice: NameChoice) {
        if multiple {
            if let index = selection.firstIndex(where: { $0.id == choice.id }) {
                selection.remove(at: index)
            } else {
                selection.append(choice)
            }
            search = ""
        } else {
            selection = [choice]
            dismiss()
        }
    }
}

/// The MatPaper shown, switched at the top left (only with two or more).
struct ConnectionSwitcher: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.connections.count > 1 {
            Menu {
                ForEach(model.connections) { connection in
                    Button {
                        model.select(connection.id)
                    } label: {
                        if connection.id == model.currentID {
                            Label(connection.name, systemImage: "checkmark")
                        } else {
                            Text(verbatim: connection.name)
                        }
                    }
                }
            } label: {
                Label(model.currentConnection?.name ?? "MatPaper", systemImage: "server.rack")
            }
            .accessibilityIdentifier("switcher")
        }
    }
}
