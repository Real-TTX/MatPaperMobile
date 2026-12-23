import MatKit
import PDFKit
import QuickLook
import SwiftUI
import UIKit

/// The page of a document: its first page (a tap opens the file in QuickLook – PDF pages, zoom, search), the inbox with MatPaper's suggestions, the
/// filing, the invoice facts, the recognised text; edit, share, analyse again, delete – each only where `/me` and the document allow it.
struct DocumentView: View {
    @Environment(\.dismiss) private var dismiss
    /// In the split view of the iPad the page is no pushed page: closing it (after a delete) clears the choice of the list.
    @Environment(\.closeDocument) private var closeDocument
    @WideLayout private var wide
    /// The width the page has: from 760 points the file itself is shown large beside the facts.
    @State private var width: CGFloat = 0
    let store: PaperStore
    @State private var page: ShownDocument
    /// The suggestion being sent to MatPaper (its row shows a spinner).
    @State private var choosing: String?
    /// The recipient being sent to MatPaper: its row shows it already.
    @State private var sentRecipient: Int64??
    @State private var preview: URL?
    @State private var opening = false
    /// The original or a link is on its way for the share sheet.
    @State private var preparing = false
    @State private var editing: FilingEditor.Mode?
    @State private var sharing: Sharing?
    @State private var asking: Question?
    /// A question of a delete button: shown at that button (user 11.12.2026: the question came at the top of the page).
    @State private var askingHere: Question?
    @State private var error: String?
    @State private var busy = false

    enum Question: Identifiable {
        case delete
        case block
        case analyze
        var id: Self { self }
    }

    /// Inside the review of the inbox: where it is, and every decision goes to the review (the next document comes) instead of closing the page.
    let flow: InboxFlow?

    init(document: PaperDocument, store: PaperStore, flow: InboxFlow? = nil) {
        self.store = store
        self.flow = flow
        _page = State(initialValue: ShownDocument(document, store: store))
    }

    private var document: PaperDocument {
        get { page.document }
        nonmutating set { page.document = newValue }
    }
    private var suggestions: Suggestions? { page.suggestions }
    private var original: PaperDocument { page.original }
    /// What a field was recognised by, while the document waits.
    private func reason(_ field: FieldReason.Field) -> FieldReason? { page.reasons.of(field, in: document) }
    private var me: PaperMe? { store.me }
    private var canFile: Bool { (me?.canFile ?? false) && document.editable }
    private var canDelete: Bool { (me?.canDelete ?? false) && document.ownerActions }
    private var canBlock: Bool { me?.mayBlock(document) ?? false }

    /// A wide page (the iPad, the review with the sidebar and the list put aside): the file on the left, the facts beside it.
    private var sideBySide: Bool {
        wide && width >= 760
    }

    var body: some View {
        ScrollViewReader { reader in
            content
                // whatever did not work, the reason stands below the file: back to it
                .onChange(of: error) { if error != nil { withAnimation { reader.scrollTo(ErrorSection.place, anchor: .center) } } }
        }
    }

    private var content: some View {
        arranged(List {
            if !sideBySide {
            Section {
                Button(action: open) {
                    ThumbnailView(document: document, store: store, corner: 10)
                        .aspectRatio(0.707, contentMode: .fit)
                        .frame(maxHeight: wide ? 640 : flow == nil ? 420 : 470)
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
            }

            ErrorSection(message: error)

            if flow != nil {
                // the review: the decisions are in the bar at the bottom; here what helps deciding
                reviewHints
            } else if document.isPending || document.isIgnored {
                if document.isPending, canFile, let suggestions, !choices(suggestions).isEmpty {
                    suggestionSection(suggestions)
                }
                inboxSection
            }

            Section {
                ReasonedFact(String(localized: "Title"), value: document.title, reason: reason(.title))
                ReasonedFact(String(localized: "Date"), value: document.date.flatMap(PaperDate.day).map(Format.day), reason: reason(.date))
                // in the review the names and the archive number are in "Confirming files it as" above
                if flow == nil {
                    // each name opens the documents that have it
                    FilingLinks(document: document, showsRecipient: store.showsRecipient(of: document), reasons: page.reasons) { filter, title in
                        DocumentResultsView(store: store, filter: filter, title: title)
                    }
                }
                if flow == nil, let number = document.archiveNumber {
                    LabeledContent("Archive number", value: me?.archiveText(number) ?? "\(number.number)")
                }
            } header: {
                Text("Filing")
            }

            if let invoice = document.invoice {
                invoiceSection(invoice)
            }

            Section {
                if let location = document.storageLocation {
                    LabeledContent(DocumentText.location(document), value: location.name)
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
                    RecognizedTextView(page: page, store: store)
                        .matPushedPage(ground: nil)
                } label: {
                    Label("Recognised text", systemImage: "text.alignleft")
                }
                .accessibilityIdentifier("text")
            } header: {
                Text("Details")
            }
        })
        .navigationTitle(Text(verbatim: document.title))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let flow {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text(verbatim: document.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text("\(flow.position) of \(flow.count)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("reviewPosition")
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        flow.step(-1)
                    } label: {
                        Label("Previous", systemImage: "chevron.up")
                    }
                    .disabled(flow.position <= 1)
                    .accessibilityIdentifier("reviewPrevious")
                    Button {
                        flow.step(1)
                    } label: {
                        Label("Next", systemImage: "chevron.down")
                    }
                    .disabled(flow.position >= flow.count || flow.isFetching)
                    .accessibilityIdentifier("reviewNext")
                    menu
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    reviewBar(flow)
                }
            } else {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if canFile && document.deleted != true {
                        Button("Edit") { editing = .edit }
                            .accessibilityIdentifier("edit")
                    }
                    menu
                }
            }
        }
        .toolbar(flow == nil ? .automatic : .hidden, for: .tabBar)
        .onAppear { page.isOpen = true }
        .onDisappear { page.isOpen = false }
        .refreshable { await page.reload() }
        .task { await page.reload() }
        .task(id: document.isReading) { await page.follow() }
        .quickLookPreview($preview)
        .sheet(item: $editing) { mode in
            FilingEditor(document: document, reasons: page.reasons, store: store, mode: mode) { changed in
                document = changed
                if mode == .confirm { finish(.confirmed(changed)) } else { Task { await page.reload() } }
            } onChanged: { fresh in
                document = fresh
                Task { await page.reload() }
            }
        }
        .background {
            ShareSheet(sharing: sharing) { ended, isChosen in
                if let link = ended.link { store.sheetEnded(of: link, isChosen: isChosen) }
                if sharing?.id == ended.id { sharing = nil }
            }
            .accessibilityHidden(true)
        }
        .confirmationDialog(questionTitle(asking), isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
                            titleVisibility: .visible) {
            questionActions(asking)
        } message: {
            questionMessage(asking)
        }
    }

    /// The buttons of a question (the page's, or the one at the button that asked it – iOS 26 shows it beside its source).
    @ViewBuilder
    private func questionActions(_ question: Question?) -> some View {
        switch question {
        case .delete:
            Button(DeleteText.button(document), role: .destructive) { deleteNow() }
            if canBlock {
                Button("Delete and block", role: .destructive) { deleteAndBlockNow() }
            }
        case .block:
            Button("Delete and block", role: .destructive) { deleteAndBlockNow() }
                .accessibilityIdentifier("confirmBlock")
        case .analyze:
            Button("Fill the empty fields") { run { document = try await store.analyze(document, overwrite: false) } }
            Button("Read everything anew") { run { document = try await store.analyze(document, overwrite: true) } }
        case nil:
            EmptyView()
        }
    }

    @ViewBuilder
    private func questionMessage(_ question: Question?) -> some View {
        switch question {
        case .delete:
            Text(verbatim: DeleteText.question(document, canBlock: canBlock))
        case .block:
            Text(verbatim: DeleteText.blockQuestion(document) + "\n\n")
                + Text("Hold the button to do it without this question.")
        case .analyze:
            Text(verbatim: DocumentText.analyzing)
        case nil:
            EmptyView()
        }
    }

    // MARK: - parts

    /// The page as it is laid out: the list of facts alone, or on a wide page the file large on the left and the facts in a column beside it.
    @ViewBuilder
    private func arranged<Content: View>(_ list: Content) -> some View {
        Group {
            if sideBySide {
                HStack(spacing: 0) {
                    LargeDocumentPreview(document: document, store: store, open: open, opening: opening || preparing)
                    Divider()
                    list
                        .frame(width: min(440, width * 0.42))
                }
            } else {
                list
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    /// The page closes: pushed it goes back, in the split view of the iPad the list's choice is cleared.
    private func close() {
        if let closeDocument { closeDocument() } else { dismiss() }
    }

    private var askedHere: AskedHere {
        AskedHere(question: $askingHere, title: questionTitle(askingHere), actions: AnyView(questionActions(askingHere)),
                  message: AnyView(questionMessage(askingHere)))
    }

    /// "Delete and block" without the question (the long press of its button, or its question answered).
    private func deleteAndBlockNow() {
        run { try await store.delete(document, block: true); finish(.deleted(document, blocked: true)) }
    }

    /// "Delete" without the question: into MatPaper's trash (the review offers to undo it) – or for good, when it was never filed.
    private func deleteNow() {
        run { try await store.delete(document, block: false); finish(.deleted(document, blocked: false)) }
    }

    /// A decision is made: in the review the next document comes, else the page closes.
    private func finish(_ outcome: InboxFlow.Outcome) {
        if let flow {
            flow.done(outcome)
        } else {
            close()
        }
    }

    /// The review: MatPaper still reading, its suggestions (a tap takes one, a second tap puts it back), and what confirming files.
    @ViewBuilder
    private var reviewHints: some View {
        if document.isReading || document.isUnread {
            Section { readingRows }
        }
        if canFile, let suggestions, !choices(suggestions).isEmpty {
            suggestionSection(suggestions)
        }
        Section {
            outcomeRows
        } header: {
            canFile ? Text("Confirming files it as") : Text("Filing")
        } footer: {
            if canFile && document.isInPlace { Text(verbatim: DocumentText.confirming(document)) }
        }
    }

    /// How far MatPaper is with the text of a document that waits: without it there are no suggestions, and a found file it leaves alone until somebody asks.
    @ViewBuilder
    private var readingRows: some View {
        if document.isReading {
            Label(DocumentText.reading, systemImage: "text.viewfinder")
                .foregroundStyle(.secondary)
        } else if document.isUnread {
            Label(DocumentText.unread, systemImage: "text.viewfinder")
                .foregroundStyle(.secondary)
            if canFile && me?.hasInbox == true {
                Button {
                    run { document = try await store.process(document) }
                } label: {
                    Label("Analyse now", systemImage: "wand.and.stars")
                }
                .disabled(busy)
                .accessibilityIdentifier("process")
            }
        }
    }

    /// What "Confirm" files: for whom it is, the names, the archive number, the storage location – a taken suggestion shows here at once, and so does what another
    /// recipient brings.
    @ViewBuilder
    private var outcomeRows: some View {
        if store.showsRecipient(of: document) {
            if canFile && document.isPending {
                VStack(alignment: .leading, spacing: 4) {
                    RecipientPicker(entries: store.recipients.map(\.named), current: document.recipient, none: String(localized: "No recipient"), isSending: sentRecipient != nil,
                                    selection: Binding(get: { sentRecipient ?? document.recipient?.id }, set: choose))
                        .disabled(document.isReading)
                    if sentRecipient == nil, let reason = reason(.recipient) { ReasonLine(reason: reason) }
                }
            } else {
                outcome(String(localized: "Recipient"), document.recipient, .recipient)
            }
        }
        outcome(String(localized: "Correspondent"), document.correspondent, .correspondent)
            .accessibilityIdentifier("outcomeCorrespondent")
        outcome(String(localized: "Document type"), document.documentType, .type)
        if let project = document.project {
            outcome(String(localized: "Project"), project, .project)
        }
        if !document.tagList.isEmpty {
            ReasonedFact(String(localized: "Tags"), reasons: page.reasons.ofTags(in: document)) { TagChips(tags: document.tagList, wraps: true) }
        }
        if let number = document.archiveNumber {
            LabeledContent("Archive number", value: me?.archiveText(number) ?? "\(number.number)")
        }
        if let location = document.storageLocation {
            ReasonedFact(DocumentText.location(document), value: location.name, reason: reason(.location))
        }
    }

    private func outcome(_ label: String, _ name: Named?, _ field: FieldReason.Field) -> some View {
        ReasonedFact(label, reasons: [SaidReason(reason(field))].compactMap { $0 }) {
            Text(verbatim: name?.name ?? "–")
                .foregroundStyle(name == nil ? .secondary : .primary)
        }
    }

    /// Another recipient, sent at once: MatPaper answers with the tags, the project and the storage location set up for this one.
    private func choose(_ recipient: Int64?) {
        guard !busy, recipient != document.recipient?.id else { return }
        sentRecipient = .some(recipient)
        run {
            defer { sentRecipient = nil }
            let changed = try await store.setRecipient(recipient, of: document)
            withAnimation(.snappy) { document = changed }
            // what the fields come from now
            Task { await page.reload() }
        }
    }

    /// The decisions of the review, in reach of the thumb: delete and block · ignore · edit · confirm.
    @ViewBuilder
    private func reviewBar(_ flow: InboxFlow) -> some View {
        // a tap asks, a long press does it at once
        if canDelete && canBlock {
            HoldButton(role: .destructive, holdName: String(localized: "Delete and block now"), tap: { askingHere = .block }, hold: deleteAndBlockNow) {
                Label("Delete and block", systemImage: "hand.raised.slash")
            }
            .labelStyle(.iconOnly)
            .accessibilityIdentifier("block")
            .modifier(askedHere)
        } else if canDelete {
            HoldButton(role: .destructive, holdName: DeleteText.now(document), tap: { askingHere = .delete }, hold: deleteNow) {
                Label("Delete", systemImage: "trash")
            }
            .labelStyle(.iconOnly)
            .accessibilityIdentifier("delete")
            .modifier(askedHere)
        }
        if canFile && me?.hasInbox == true && document.mayBeIgnored {
            Button {
                run {
                    try await store.ignore(document)
                    flow.done(.ignored(document))
                }
            } label: {
                Label("Ignore", systemImage: "eye.slash")
            }
            .accessibilityIdentifier("ignore")
        }
        Spacer()
        if canFile {
            Button {
                editing = .confirm
            } label: {
                Label("Edit", systemImage: "pencil")
            }
            .disabled(document.isReading)
            .accessibilityIdentifier("confirm")
            Button {
                run {
                    let filed = try await store.confirm(document, location: nil)
                    flow.done(.confirmed(filed))
                }
            } label: {
                // the text too: the bar of iOS 26 shows only the symbol of a Label
                HStack(spacing: 6) {
                    Image(systemName: "checkmark")
                    Text("Confirm")
                }
                .font(.headline)
                .padding(.horizontal, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(MatTheme.paperGreen)
            .disabled(document.isReading || busy)
            .accessibilityIdentifier("confirmNow")
        }
    }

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
                readingRows
                if canFile {
                    Button {
                        editing = .confirm
                    } label: {
                        Label("Check and confirm", systemImage: "checkmark.circle.fill")
                            .font(.headline)
                    }
                    .disabled(document.isReading)
                    .accessibilityIdentifier("confirm")
                    if me?.hasInbox == true && document.mayBeIgnored {
                        Button {
                            run { try await store.ignore(document); close() }
                        } label: {
                            Label("Ignore", systemImage: "eye.slash")
                        }
                        .accessibilityIdentifier("ignore")
                    }
                }
                if canDelete && canBlock {
                    HoldButton(role: .destructive, holdName: String(localized: "Delete and block now"), tap: { askingHere = .block },
                               hold: deleteAndBlockNow) {
                        Label("Delete and block", systemImage: "hand.raised.slash")
                            .foregroundStyle(MatTheme.errorText)
                    }
                    .accessibilityIdentifier("block")
                    .modifier(askedHere)
                }
            }
        } header: {
            Text("Inbox")
        } footer: {
            if !document.isIgnored && canFile {
                Text(verbatim: DocumentText.confirming(document))
            }
        }
    }

    /// One of MatPaper's suggestions: taken when the document has its value now.
    private struct Choice: Identifiable {
        enum Kind { case correspondent(Named), newCorrespondent(String), archiveNumber(ArchiveNumber) }
        let id: String
        let kind: Kind
    }

    /// MatPaper's suggestions for this document – those that differ from what it had when it was opened (a taken one stays, with its check).
    private func choices(_ suggestions: Suggestions) -> [Choice] {
        var list: [Choice] = []
        if let existing = suggestions.existingCorrespondent, existing.id != original.correspondent?.id {
            list.append(Choice(id: "c\(existing.id)", kind: .correspondent(existing)))
        }
        var names = Array(suggestions.correspondents.prefix(3))
        // one MatAi read stands only in the reason of the empty field
        if let read = page.reasons.proposedCorrespondent(in: original), !names.contains(where: { Self.sameName($0, read) }),
           !Self.sameName(read, suggestions.existingCorrespondent?.name) { names.append(read) }
        for name in names where !Self.sameName(name, original.correspondent?.name) {
            list.append(Choice(id: "n" + name, kind: .newCorrespondent(name)))
        }
        if let number = suggestions.archiveNumber, number != original.archiveNumber {
            list.append(Choice(id: "a\(number.prefix ?? "")\(number.number)", kind: .archiveNumber(number)))
        }
        return list
    }

    private static func sameName(_ a: String, _ b: String?) -> Bool {
        guard let b else { return false }
        return a.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(b.trimmingCharacters(in: .whitespaces)) == .orderedSame
    }

    private func isTaken(_ choice: Choice) -> Bool {
        switch choice.kind {
        case .correspondent(let named): return document.correspondent?.id == named.id
        case .newCorrespondent(let name): return Self.sameName(name, document.correspondent?.name)
        case .archiveNumber(let number): return document.archiveNumber == number
        }
    }

    private func suggestionSection(_ suggestions: Suggestions) -> some View {
        Section {
            ForEach(choices(suggestions)) { choice in
                suggestionRow(choice)
            }
        } header: {
            Text("Suggested by MatPaper")
        } footer: {
            Text("A tap takes a suggestion, a second tap puts it back.")
        }
    }

    private func suggestionRow(_ choice: Choice) -> some View {
        let taken = isTaken(choice)
        let (title, detail): (String, String) = {
            switch choice.kind {
            case .correspondent(let named):
                return (named.name, String(localized: "Correspondent"))
            case .newCorrespondent(let name):
                return (name, taken ? String(localized: "New correspondent – made in MatPaper") : String(localized: "New correspondent"))
            case .archiveNumber(let number):
                return (me?.archiveText(number) ?? "\(number.number)", String(localized: "Archive number from the label"))
            }
        }()
        return Button {
            toggle(choice, taken: taken)
        } label: {
            HStack(spacing: 12) {
                Group {
                    if choosing == choice.id {
                        ProgressView()
                    } else {
                        Image(systemName: taken ? "checkmark.circle.fill" : "circle")
                            .font(.title2)
                            .foregroundStyle(taken ? MatTheme.paperGreenText : Color.secondary)
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
                .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title)
                        .font(taken ? .body.weight(.semibold) : .body)
                        .foregroundStyle(.primary)
                    Text(verbatim: detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if taken {
                    Text("Taken")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(MatTheme.paperGreenText)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .listRowBackground(taken ? MatTheme.paperGreen.opacity(0.14) : nil)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(taken ? .isSelected : [])
        .accessibilityHint(taken ? Text("Tap to put it back") : Text("Tap to take it"))
        .accessibilityIdentifier("suggestion")
        .sensoryFeedback(.selection, trigger: taken)
    }

    /// Takes a suggestion, or – taken already – puts the field back to what the document had when it was opened.
    private func toggle(_ choice: Choice, taken: Bool) {
        var change = DocumentChange()
        switch choice.kind {
        case .correspondent(let named):
            change.set("correspondent", taken ? original.correspondent.map { .int($0.id) } ?? .null : .int(named.id))
        case .newCorrespondent(let name):
            if taken {
                change.set("correspondent", original.correspondent.map { .int($0.id) } ?? .null)
            } else {
                change.set("correspondent", .string(name))
                change.set("createNames", .bool(true))
            }
        case .archiveNumber(let number):
            change.set(taken ? original.archiveNumber : number)
        }
        guard !busy else { return }
        choosing = choice.id
        run {
            defer { choosing = nil }
            let changed = try await store.change(document, change)
            withAnimation(.snappy) { document = changed }
        }
    }

    private func invoiceSection(_ invoice: InvoiceFacts) -> some View {
        Section {
            if let gross = invoice.gross {
                ReasonedFact(String(localized: "Amount"), value: Format.money(gross, currency: invoice.currency), reason: reason(.amount))
            }
            if let net = invoice.net {
                LabeledContent("Net", value: Format.money(net, currency: invoice.currency))
            }
            if let tax = invoice.tax {
                LabeledContent("Tax", value: Format.money(tax, currency: invoice.currency))
            }
            if let number = invoice.number {
                ReasonedFact(String(localized: "Invoice number"), value: number, reason: reason(.number))
            }
            if let due = invoice.dueDate.flatMap(PaperDate.day) {
                ReasonedFact(String(localized: "Due"), value: Format.day(due), reason: reason(.due))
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
            .disabled(preparing || opening)
            .accessibilityIdentifier("shareOriginal")
            if me?.canShare == true && document.ownerActions && document.deleted != true {
                Button {
                    run {
                        preparing = true
                        defer { preparing = false }
                        if let link = try await page.publicLink(until: Calendar.current.date(byAdding: .day, value: 30, to: Date())) { sharing = link }
                    }
                } label: {
                    Label("Share a link (30 days)", systemImage: "link")
                }
                .disabled(preparing || busy)
            }
            // from a text MatPaper has not read nothing could be analysed
            if canFile && me?.hasInbox == true && document.deleted != true && !document.isUnread {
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
                .tint(.red)
                .accessibilityIdentifier("delete")
            }
        } label: {
            Label("More", systemImage: "ellipsis.circle")
        }
        .accessibilityIdentifier("more")
    }

    private func questionTitle(_ question: Question?) -> String {
        switch question {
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
            if let url = await file() { sharing = Sharing(items: [url]) }
        }
    }

    /// The file of the document, from the iPhone or the server; nil: `error` says why not.
    private func file() async -> URL? {
        do {
            return try await FileCache.file(of: document, store: store)
        } catch {
            self.error = PaperStore.isOffline(error) ? StatusText.notOpenedBefore : ErrorText.of(error)
            return nil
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
                store.noticeSignOut(error)
                self.error = ErrorText.of(error)
            }
        }
    }
}

/// The text MatPaper recognised, to read and copy; while it still reads, it comes here by itself.
struct RecognizedTextView: View {
    let page: ShownDocument
    let store: PaperStore
    @State private var text: String?
    @State private var error: String?

    var body: some View {
        ScrollView {
            if text == nil, error != nil {
                Color.clear // the reason stands in the middle of the page
            } else if let text {
                Text(verbatim: text)
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            } else {
                ProgressView().padding()
            }
        }
        .overlay {
            if text == nil, let error {
                FailedPage(symbol: "text.badge.xmark", message: error) {
                    self.error = nil
                    await load()
                }
            }
        }
        .navigationTitle(Text("Recognised text"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: page.document.processing) {
            await load()
            // the page of the document lies below this one and asks no more
            await page.follow()
        }
    }

    private func load() async {
        do {
            guard let api = store.api else { throw MatProblem.signedOut }
            let answer = try await api.text(page.document.id)
            text = DocumentText.recognised(answer, processing: page.document.processing)
            error = nil
        } catch {
            store.noticeSignOut(error)
            // nil: the page was left, the next visit asks again
            self.error = ErrorText.of(error)
        }
    }
}

/// The share sheet of iOS for a file, in a `.sheet`. It does not say how it ends (`ShareSheet`).
struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// The file of a document large (the iPad): a PDF with its pages to scroll and zoom (PDFKit), a picture as it is, else the first page MatPaper drew;
/// the button at the top right opens it in QuickLook (search, markup, share).
struct LargeDocumentPreview: View {
    let document: PaperDocument
    let store: PaperStore
    let open: () -> Void
    let opening: Bool
    @State private var file: URL?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if let file, file.pathExtension.lowercased() == "pdf" {
                    PDFFileView(url: file)
                } else if let file, let image = UIImage(contentsOfFile: file.path) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .padding(24)
                } else {
                    ThumbnailView(document: document, store: store, corner: 10)
                        .aspectRatio(0.707, contentMode: .fit)
                        .padding(24)
                        .onTapGesture(perform: open)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Button(action: open) {
                if opening {
                    ProgressView()
                } else {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                }
            }
            .buttonStyle(.bordered)
            .padding(16)
            .accessibilityLabel(Text("Open the document"))
            .accessibilityIdentifier("openFile")
        }
        .background(Color(.secondarySystemBackground))
        .task(id: document.id) {
            // a file opened before opens offline too; without one the first page stays
            file = try? await FileCache.file(of: document, store: store)
        }
    }
}

/// A PDF to scroll through and zoom.
struct PDFFileView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.backgroundColor = .secondarySystemBackground
        view.document = PDFDocument(url: url)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        if view.document?.documentURL != url {
            view.document = PDFDocument(url: url)
        }
    }
}

/// What closes the page of a document that is not pushed (the detail of the split view of the iPad).
struct CloseDocumentKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

/// The page lies beside the sidebar of the iPad, which has the switch between the connections.
struct BesideSidebarKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var isBesideSidebar: Bool {
        get { self[BesideSidebarKey.self] }
        set { self[BesideSidebarKey.self] = newValue }
    }

    var closeDocument: (() -> Void)? {
        get { self[CloseDocumentKey.self] }
        set { self[CloseDocumentKey.self] = newValue }
    }
}

/// The question of a delete button at that button.
private struct AskedHere: ViewModifier {
    @Binding var question: DocumentView.Question?
    let title: String
    let actions: AnyView
    let message: AnyView

    func body(content: Content) -> some View {
        content.confirmationDialog(title, isPresented: Binding(get: { question != nil }, set: { if !$0 { question = nil } }),
                                   titleVisibility: .visible) {
            actions
        } message: {
            message
        }
    }
}
