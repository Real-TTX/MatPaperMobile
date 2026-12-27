import MatKit
import SwiftUI

// Searching by tags, correspondents, recipients, types and projects (user 10.12.2026: "Wo kann man nach Tags gut suchen?"): the search suggests the names that
// match what is typed (a tap makes it a filter), a bar above the list browses every name with its number of documents, the most used tags are one
// tap away, and on a document's page its correspondent, recipient, type, project and tags each open the documents that have it.

/// The kinds of names of a document.
enum NameKind: CaseIterable, Hashable {
    case tag, correspondent, recipient, type, project

    var symbol: String {
        switch self {
        case .tag: return "tag"
        case .correspondent: return "person"
        case .recipient: return "building.2"
        case .type: return "doc"
        case .project: return "folder"
        }
    }

    var title: String {
        switch self {
        case .tag: return String(localized: "Tags")
        case .correspondent: return String(localized: "Correspondents")
        case .recipient: return String(localized: "Recipients")
        case .type: return String(localized: "Document types")
        case .project: return String(localized: "Projects")
        }
    }

    func entries(_ names: NameLists) -> [NameEntry] {
        switch self {
        case .tag: return names.tags
        case .correspondent: return names.correspondents
        case .recipient: return names.recipients
        case .type: return names.types
        case .project: return names.projects
        }
    }
}

extension DocumentFilter {
    /// The filter with this name added (a correspondent, recipient or tag beside the others, a type or project instead of the one set).
    mutating func add(_ kind: NameKind, _ named: Named) {
        switch kind {
        case .tag: if !tags.contains(where: { $0.id == named.id }) { tags.append(named) }
        case .correspondent: if !correspondents.contains(where: { $0.id == named.id }) { correspondents.append(named) }
        case .recipient: if !recipients.contains(where: { $0.id == named.id }) { recipients.append(named) }
        case .type: type = named
        case .project: project = named
        }
    }

    /// Only the documents with this name.
    static func only(_ kind: NameKind, _ named: Named) -> DocumentFilter {
        var filter = DocumentFilter()
        filter.add(kind, named)
        return filter
    }
}

/// A name that matches the text of the search.
struct NameMatch: Identifiable {
    let kind: NameKind
    let entry: NameEntry

    /// Each kind counts its names on its own, and in a library a tag and a project of the same name have the same number.
    var id: String { "\(kind)-\(entry.id)" }

    /// The names with the text in them: those that begin with it first, then the ones with the most documents – ten at most.
    static func find(_ text: String, in names: NameLists) -> [NameMatch] {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return [] }
        let matches = NameKind.allCases.flatMap { kind in
            kind.entries(names).filter { $0.name.localizedCaseInsensitiveContains(text) }.map { NameMatch(kind: kind, entry: $0) }
        }
        func rank(_ match: NameMatch) -> (Int, Int) {
            (match.entry.name.lowercased().hasPrefix(text.lowercased()) ? 0 : 1, -(match.entry.documentCount ?? 0))
        }
        return Array(matches.sorted { rank($0) < rank($1) }.prefix(10))
    }
}

/// The names that match the text of the search, as chips above the results: a tap filters by the name and empties the search field (the results of
/// the text stay visible below – the suggestions of iOS's search would hide them).
struct NameSuggestions: View {
    @Binding var filter: DocumentFilter
    let names: NameLists

    var body: some View {
        let matches = NameMatch.find(filter.text, in: names)
        if !matches.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Text("Filter by")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(matches) { match in
                        Button {
                            filter.add(match.kind, match.entry.named)
                            filter.text = ""
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: match.kind.symbol)
                                    .foregroundStyle(match.entry.color == nil ? MatTheme.paperGreenText : Format.color(match.entry.color))
                                Text(verbatim: match.entry.name)
                                if let count = match.entry.documentCount {
                                    Text(verbatim: "\(count)")
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(MatTheme.paperGreen.opacity(0.12), in: Capsule())
                            .chipTarget()
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("\(match.kind.title): \(match.entry.name)"))
                        .accessibilityIdentifier("nameSuggestion")
                    }
                }
            }
            .chipRow()
        }
    }
}

/// A name with its colour, kind and number of documents.
struct NameEntryRow: View {
    let kind: NameKind
    let entry: NameEntry
    var showKind = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: kind.symbol)
                .foregroundStyle(entry.color == nil ? MatTheme.paperGreenText : Format.color(entry.color))
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: entry.name)
                    .foregroundStyle(.primary)
                if showKind {
                    Text(verbatim: kind.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let count = entry.documentCount {
                Text(verbatim: "\(count)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// Above the list while nothing is searched: browse tags, correspondents, recipients, types, projects – and the most used tags, one tap each.
struct BrowseBar: View {
    @Binding var filter: DocumentFilter
    let names: NameLists

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(NameKind.allCases.filter { !$0.entries(names).isEmpty }, id: \.self) { kind in
                        NavigationLink {
                            NameBrowser(kind: kind, entries: kind.entries(names)) { named in filter.add(kind, named) }
                                .matPushedPage()
                        } label: {
                            // no `Label`: in a list iOS puts its symbol into a column as wide as the ones of the rows
                            HStack(spacing: 5) {
                                Image(systemName: kind.symbol)
                                Text(verbatim: kind.title)
                            }
                                .font(.subheadline.weight(.medium))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(Color(.secondarySystemFill), in: Capsule())
                                .chipTarget()
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("browse-\(kind)")
                    }
                }
            }
            let top = names.tags.filter { ($0.documentCount ?? 1) > 0 }.sorted { ($0.documentCount ?? 0) > ($1.documentCount ?? 0) }.prefix(12)
            if !top.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(top)) { tag in
                            Button {
                                filter.add(.tag, tag.named)
                            } label: {
                                HStack(spacing: 4) {
                                    Circle().fill(Format.color(tag.color)).frame(width: 8, height: 8)
                                    Text(verbatim: tag.name)
                                }
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Format.color(tag.color).opacity(0.16), in: Capsule())
                                .chipTarget()
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("quickTag")
                        }
                    }
                }
            }
        }
        // a horizontal scroll inside a list row: the row itself is no button
        .chipRow()
    }
}

/// Every name of one kind with its number of documents; a tap filters the list by it.
struct NameBrowser: View {
    let kind: NameKind
    let entries: [NameEntry]
    let choose: (Named) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var order = Order.count

    enum Order: Hashable {
        case count, name
    }

    var body: some View {
        List {
            ForEach(shown) { entry in
                Button {
                    choose(entry.named)
                    dismiss()
                } label: {
                    NameEntryRow(kind: kind, entry: entry)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain) // the names are text, not links
                .accessibilityIdentifier("browseName")
            }
        }
        .matGroupedBackground()
        .matReadableWidth()
        .overlay {
            if shown.isEmpty { ContentUnavailableView.search }
        }
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Search"))
        .navigationTitle(Text(verbatim: kind.title))
        .navigationBarTitleDisplayMode(.inline)
        .solidBar()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker(selection: $order) {
                        Text("Most documents first").tag(Order.count)
                        Text("By name").tag(Order.name)
                    } label: {
                        Text("Order")
                    }
                } label: {
                    Label("Order", systemImage: "arrow.up.arrow.down")
                }
            }
        }
    }

    private var shown: [NameEntry] {
        let text = search.trimmingCharacters(in: .whitespaces)
        let list = text.isEmpty ? entries : entries.filter { $0.name.localizedCaseInsensitiveContains(text) }
        switch order {
        case .count:
            return list.sorted { ($0.documentCount ?? 0, $1.name) > ($1.documentCount ?? 0, $0.name) }
        case .name:
            return list.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }
}

/// The documents of a MatPaper with one filter (a tag tapped on a document's page): a list of its own, the filter can be changed there.
struct DocumentResultsView: View {
    let store: PaperStore
    @State private var query: DocumentQuery
    @State private var showFilter = false
    private let title: String

    init(store: PaperStore, filter: DocumentFilter, title: String) {
        self.store = store
        self.title = title
        _query = State(initialValue: DocumentQuery(store: store, filter: filter))
    }

    var body: some View {
        List {
            if !query.filter.isEmpty {
                ActiveFilters(filter: $query.filter)
            }
            ForEach(query.items) { document in
                NavigationLink {
                    DocumentView(document: document, store: store)
                        .matPushedPage()
                } label: {
                    DocumentRow(document: document, store: store)
                }
                .onAppear {
                    if document.id == query.items.last?.id {
                        Task { await query.loadMore() }
                    }
                }
            }
            if !query.items.isEmpty, let error = query.error {
                LoadFailure(message: error) { await query.retry() }
            }
            if !query.items.isEmpty {
                Text(query.offline ? String(localized: "\(query.items.count) documents available offline") : String(localized: "\(query.total) documents"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .listRowSeparator(.hidden)
            }
        }
        .matReadableWidth()
        .listStyle(.plain)
        .overlay {
            ListPlaceholder(state: query.state, retry: { await query.retry() }) { ContentUnavailableView.search }
        }
        .navigationTitle(Text(verbatim: title))
        .navigationBarTitleDisplayMode(.inline)
        .solidBar(Color(.systemBackground))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showFilter = true
                } label: {
                    Label("Filter", systemImage: "line.3.horizontal.decrease.circle.fill")
                }
            }
        }
        .sheet(isPresented: $showFilter) {
            FilterSheet(filter: $query.filter, names: store.nameLists)
        }
        .task(id: query.filter) { await query.reload() }
    }
}

/// The same for a library on a NAS (filtered on the iPhone).
struct LibraryResultsView: View {
    let store: NASStore
    @State var filter: DocumentFilter
    let title: String
    @State private var found: [PaperDocument]?

    var body: some View {
        let documents = found ?? []
        List {
            if !filter.isEmpty {
                ActiveFilters(filter: $filter)
            }
            ForEach(documents) { document in
                NavigationLink {
                    LibraryDocumentView(document: document, store: store)
                        .matPushedPage()
                } label: {
                    DocumentRow(document: document, store: store)
                }
            }
            if !documents.isEmpty {
                Text("\(documents.count) documents")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .listRowSeparator(.hidden)
            }
        }
        .matReadableWidth()
        .listStyle(.plain)
        .lookingUp($found, in: store, filter)
        .overlay {
            ListPlaceholder(state: found == nil ? .loading : ListState(count: documents.count, isKnown: store.refreshed != nil, status: store.status),
                            retry: { await store.refresh() }) { ContentUnavailableView.search }
        }
        .navigationTitle(Text(verbatim: title))
        .navigationBarTitleDisplayMode(.inline)
        .solidBar(Color(.systemBackground))
    }
}

/// The filing of a document, each name a link to the documents that have it (`results` makes the list of the store shown).
struct FilingLinks<Results: View>: View {
    let document: PaperDocument
    /// The archive has recipients: then a document without one says so.
    let showsRecipient: Bool
    /// What the names of a document that waits were recognised by.
    var reasons: DocumentReasons?
    let results: (DocumentFilter, String) -> Results

    var body: some View {
        if let recipient = document.recipient {
            link(.recipient, recipient, label: String(localized: "Recipient"), reason(.recipient))
        } else if showsRecipient {
            LabeledContent("Recipient", value: "–")
        }
        if let correspondent = document.correspondent {
            link(.correspondent, correspondent, label: String(localized: "Correspondent"), reason(.correspondent))
        } else {
            LabeledContent("Correspondent", value: "–")
        }
        if let type = document.documentType {
            link(.type, type, label: String(localized: "Document type"), reason(.type))
        } else {
            LabeledContent("Document type", value: "–")
        }
        if let project = document.project {
            link(.project, project, label: String(localized: "Project"), reason(.project))
        }
        ForEach(document.tagList) { tag in
            NavigationLink {
                results(.only(.tag, tag), tag.name)
                    .matPushedPage()
            } label: {
                HStack {
                    Text("Tag")
                    Spacer()
                    HStack(spacing: 5) {
                        Circle().fill(Format.color(tag.color)).frame(width: 8, height: 8)
                        Text(verbatim: tag.name)
                    }
                    .foregroundStyle(.secondary)
                }
            }
            .accessibilityIdentifier("tagLink")
        }
    }

    /// A tap opens the documents here, so only what is said without one is shown.
    private func reason(_ field: FieldReason.Field) -> FieldReason? {
        reasons?.of(field, in: document).flatMap { $0.isSaidAtOnce ? $0 : nil }
    }

    private func link(_ kind: NameKind, _ named: Named, label: String, _ reason: FieldReason?) -> some View {
        NavigationLink {
            results(.only(kind, named), named.name)
                .matPushedPage()
        } label: {
            ReasonedFact(label, value: named.name, reason: reason)
        }
        .accessibilityIdentifier("link-\(kind)")
    }
}
