import MatKit
import SwiftUI

/// The filing of a document as a draft: what the person changed against the document becomes one `PATCH` (only those fields; a new name goes as a
/// name with `createNames`).
struct FilingDraft: Equatable {
    /// The document as it was when the draft began: what MatPaper recognised since then, or somebody entered in the browser, is no change of the person's.
    let base: PaperDocument
    var title: String
    var hasDate: Bool
    /// The day as MatPaper names it (`yyyy-MM-dd`): a journey into another time zone does not move it.
    private var day: String
    /// It for the date picker.
    var date: Date {
        get { PaperDate.day(day) ?? Date() }
        set { day = PaperDate.text(newValue) }
    }
    var correspondent: [NameChoice]
    var type: [NameChoice]
    var project: [NameChoice]
    var tags: [NameChoice]
    /// What stands in the field. A label may be typed or copied whole: the letters of its range (`RE00017`) choose the range, the digits stay.
    var archiveNumber: String {
        didSet {
            guard let letters = label?.prefix, let digits = archiveNumber.firstIndex(where: \.isNumber) else { return }
            if numberRange != nil { numberRange = letters }
            archiveNumber = String(archiveNumber[digits...])
        }
    }
    /// The letters of the number range; nil while this MatPaper takes none (then it decides).
    var numberRange: String?
    /// The ranges whose letters may stand before the number.
    private let ranges: [NumberRange]

    /// `ranges`: the number ranges of this MatPaper; a document without a number starts in the first. An older MatPaper has one, but takes no letters: it puts its
    /// own before every number.
    init(_ document: PaperDocument, ranges: [NumberRange] = [], takesLetters: Bool = true) {
        base = document
        title = document.title
        let day = document.date.flatMap(PaperDate.day)
        hasDate = day != nil
        self.day = PaperDate.text(day ?? Date())
        correspondent = document.correspondent.map { [.existing($0)] } ?? []
        type = document.documentType.map { [.existing($0)] } ?? []
        project = document.project.map { [.existing($0)] } ?? []
        tags = document.tagList.map(NameChoice.existing)
        archiveNumber = document.archiveSerialNumber.map(String.init) ?? ""
        let letters = document.archiveNumberPrefix
        let own = ranges.first { range in letters.map(range.isCalled) == true }
        numberRange = own?.prefix ?? letters ?? (takesLetters ? ranges.first?.prefix : nil)
        var known = ranges
        // a range MatPaper has no longer: the document is still in it
        if own == nil, let letters { known.append(NumberRange(prefix: letters)) }
        self.ranges = known
    }

    private var label: ArchiveNumber? { ArchiveLabel.number(in: archiveNumber.filter { !$0.isWhitespace }, ranges: ranges) }

    /// The archive number typed: nil for none, `.invalid` for something that is no whole number from 1 or has letters no range has – filed in another range the
    /// paper would never be found by its label.
    var parsedNumber: Int64?? {
        if archiveNumber.allSatisfy(\.isWhitespace) { return .some(nil) }
        return label.map { .some($0.number) }
    }

    var isValid: Bool {
        !title.trimmingCharacters(in: .whitespaces).isEmpty && parsedNumber != nil
    }

    /// The fields the person changed.
    var changes: DocumentChange {
        var change = DocumentChange()
        var createNames = false
        let title = title.trimmingCharacters(in: .whitespaces)
        if title != base.title {
            change.set("title", .string(title))
        }

        let day = hasDate ? day : nil
        if day != base.date.map({ String($0.prefix(10)) }) {
            change.set("date", day.map(JSONValue.string) ?? .null)
        }

        func single(_ key: String, _ choice: [NameChoice], _ old: Named?) {
            switch choice.first {
            case .existing(let named)? where named.id != old?.id:
                change.set(key, .int(named.id))
            case .new(let name)?:
                change.set(key, .string(name))
                createNames = true
            case .none where old != nil:
                change.set(key, .null)
            default:
                break
            }
        }
        single("correspondent", correspondent, base.correspondent)
        single("type", type, base.documentType)
        single("project", project, base.project)

        // tags are texts for MatPaper, their ids too: with a number among them it refuses the whole change
        func text(_ tag: Named) -> JSONValue { .string(String(tag.id)) }
        let oldTags = Set(base.tagList.map(\.id))
        var add: [JSONValue] = []
        for tag in tags {
            switch tag {
            case .existing(let named) where !oldTags.contains(named.id):
                add.append(text(named))
            case .new(let name):
                add.append(.string(name))
                createNames = true
            default:
                break
            }
        }
        let kept = Set(tags.compactMap(\.named?.id))
        let remove = base.tagList.filter { !kept.contains($0.id) }.map(text)
        if !add.isEmpty { change.set("addTags", .array(add)) }
        if !remove.isEmpty { change.set("removeTags", .array(remove)) }

        if case .some(let number) = parsedNumber {
            let wanted = number.map { ArchiveNumber(numberRange, $0) }
            if wanted != base.archiveNumber { change.set(wanted) }
        }

        if createNames {
            change.set("createNames", .bool(true))
        }
        return change
    }

    /// The input of the person on another state of the document: what they changed since the draft was `opened` stays, the rest is as in `fresh`.
    func moved(from opened: FilingDraft, to fresh: FilingDraft) -> FilingDraft {
        var draft = fresh
        if title != opened.title { draft.title = title }
        if hasDate != opened.hasDate || day != opened.day { (draft.hasDate, draft.day) = (hasDate, day) }
        if correspondent != opened.correspondent { draft.correspondent = correspondent }
        if type != opened.type { draft.type = type }
        if project != opened.project { draft.project = project }
        if tags != opened.tags { draft.tags = tags }
        if archiveNumber != opened.archiveNumber || numberRange != opened.numberRange {
            draft.archiveNumber = archiveNumber
            draft.numberRange = numberRange
        }
        return draft
    }
}

/// Editing the filing (title, date, correspondent, type, project, tags, archive number) – and, for a document of the inbox, confirming it into a
/// storage location.
struct FilingEditor: View {
    enum Mode: Identifiable, Equatable {
        case edit
        case confirm
        var id: Self { self }
    }

    let document: PaperDocument
    let store: PaperStore
    let mode: Mode
    let onDone: (PaperDocument) -> Void
    /// MatPaper refused to file it, but not all of the change: the document as it is now.
    let onRefused: (PaperDocument) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var draft: FilingDraft
    @State private var location: Int64?
    /// A file that lies in a storage location already is filed anew, by the template; else it stays.
    @State private var refile = false
    /// As it was opened: a swipe does not throw away what differs from it.
    @State private var opened: FilingDraft
    @State private var openedLocation: Int64?
    @State private var saving = false
    /// MatPaper is asked for the next free number.
    @State private var isAsking = false
    @State private var error: String?
    /// The label of the paper original read with the camera into the number.
    @State private var scanningLabel = false

    init(document: PaperDocument, store: PaperStore, mode: Mode, onDone: @escaping (PaperDocument) -> Void,
         onRefused: @escaping (PaperDocument) -> Void = { _ in }) {
        self.document = document
        self.store = store
        self.mode = mode
        self.onDone = onDone
        self.onRefused = onRefused
        let draft = Self.draft(of: document, in: store)
        let location = document.storageLocation?.id ?? store.storageLocations.first { $0.isDefault == true }?.id
        _draft = State(initialValue: draft)
        _opened = State(initialValue: draft)
        _location = State(initialValue: location)
        _openedLocation = State(initialValue: location)
    }

    private static func draft(of document: PaperDocument, in store: PaperStore) -> FilingDraft {
        FilingDraft(document, ranges: store.me?.numberRanges ?? [], takesLetters: store.me?.has(.numberRanges) == true)
    }

    private var hasChanges: Bool { draft != opened || location != openedLocation || refile }

    private var me: PaperMe? { store.me }

    /// The number ranges a number can be given in; an older MatPaper has none to choose from.
    private static func ranges(of store: PaperStore) -> [NumberRange] {
        guard let me = store.me, me.has(.numberRanges) else { return [] }
        return me.numberRanges
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $draft.title, axis: .vertical)
                        .accessibilityIdentifier("title")
                    Toggle("With a date", isOn: $draft.hasDate)
                    if draft.hasDate {
                        DatePicker("Date", selection: $draft.date, displayedComponents: .date)
                    }
                } header: {
                    Text("Title")
                }

                Section {
                    nameLink(String(localized: "Correspondent"), entries: store.correspondents, selection: $draft.correspondent, multiple: false, allowNew: true)
                    // document types are the administrators' (System → Document types)
                    nameLink(String(localized: "Document type"), entries: store.types, selection: $draft.type, multiple: false, allowNew: me?.isAdmin == true)
                    nameLink(String(localized: "Project"), entries: store.projects, selection: $draft.project, multiple: false, allowNew: false)
                    nameLink(String(localized: "Tags"), entries: store.tags, selection: $draft.tags, multiple: true, allowNew: true)
                }

                if me?.archiveNumbers?.enabled == true || document.archiveSerialNumber != nil {
                    Section {
                        let ranges = Self.ranges(of: store)
                        if ranges.count > 1 {
                            Picker("Number range", selection: $draft.numberRange) {
                                ForEach(ranges) { range in
                                    Text(verbatim: range.title).tag(Optional(range.prefix))
                                }
                            }
                            .accessibilityIdentifier("numberRange")
                        }
                        HStack {
                            TextField(numberFormat, text: $draft.archiveNumber)
                                .keyboardType(.numberPad)
                                .accessibilityIdentifier("archiveNumber")
                            if me?.archiveNumbers?.enabled == true {
                                Button {
                                    scanningLabel = true
                                } label: {
                                    Image(systemName: "qrcode.viewfinder")
                                }
                                .buttonStyle(.bordered)
                                .accessibilityLabel(Text("Scan the label"))
                                .accessibilityIdentifier("scanArchiveLabel")
                                Button(action: takeNextNumber) {
                                    Text("Next free")
                                        .opacity(isAsking ? 0 : 1)
                                        .overlay { if isAsking { ProgressView() } }
                                }
                                .buttonStyle(.bordered)
                                .disabled(isAsking)
                                .accessibilityIdentifier("nextArchiveNumber")
                            }
                        }
                    } header: {
                        Text("Archive number")
                    } footer: {
                        Text("The number on the label of the paper original.")
                    }
                }

                if mode == .confirm && document.isInPlace {
                    Section {
                        Picker("File", selection: $refile) {
                            Text("Keep in place").tag(false)
                            Text("File anew by the template").tag(true)
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                        .accessibilityIdentifier("refile")
                        if refile { locationPicker }
                    } header: {
                        Text("File")
                    } footer: {
                        if refile { locationNote } else { Text(verbatim: DocumentText.confirming(document)) }
                    }
                } else if mode == .confirm && !store.storageLocations.isEmpty {
                    Section {
                        locationPicker
                    } footer: {
                        locationNote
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
            .navigationTitle(mode == .confirm ? Text("Check") : Text("Edit"))
            .fullScreenCover(isPresented: $scanningLabel) {
                if let me {
                    let store = store
                    let chosen = draft.numberRange
                    // a label without letters is meant in the range chosen
                    let inRange = { (number: ArchiveNumber) in ArchiveNumber(number.prefix ?? chosen, number.number) }
                    ScannerView(labels: LabelSetup(purpose: .pick(documentID: document.id) { number in
                        draft.archiveNumber = String(number.number)
                        if let prefix = inRange(number).prefix, me.has(.numberRanges) { draft.numberRange = prefix }
                        scanningLabel = false
                    }, ranges: me.numberRanges, text: { me.archiveText(inRange($0)) },
                    lookup: { try await store.document(archiveNumber: inRange($0)) })) { _ in
                        scanningLabel = false
                    } onCancel: {
                        scanningLabel = false
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView()
                    } else {
                        Button(mode == .confirm ? String(localized: "Confirm") : String(localized: "Save"), action: save)
                            .disabled(!draft.isValid)
                            .accessibilityIdentifier("save")
                    }
                }
            }
            // what was typed goes only with a button
            .interactiveDismissDisabled(saving || hasChanges)
        }
    }

    @ViewBuilder
    private var locationPicker: some View {
        if !store.storageLocations.isEmpty {
            Picker("Storage location", selection: $location) {
                ForEach(store.storageLocations) { location in
                    Text(verbatim: location.name).tag(Optional(location.id))
                }
            }
        }
    }

    private var locationNote: Text { Text("Where MatPaper files it, named by the template of the location.") }

    /// How a number of the range chosen looks on its label: `RE 00000`.
    private var numberFormat: String {
        guard let letters = draft.numberRange, let range = me?.numberRanges.first(where: { $0.isCalled(letters) }) else {
            return me?.archiveNumbers?.format ?? NumberRange.defaultPrefix
        }
        return range.text(0)
    }

    private func nameLink(_ title: String, entries: [NameEntry], selection: Binding<[NameChoice]>, multiple: Bool, allowNew: Bool) -> some View {
        NavigationLink {
            NamePicker(title: title, entries: entries, selection: selection, multiple: multiple, allowNew: allowNew, isKnown: store.nameLists.isKnown)
        } label: {
            LabeledContent(title, value: selection.wrappedValue.map(\.name).joined(separator: ", "))
        }
    }

    /// The next number nobody has in the range chosen.
    private func takeNextNumber() {
        let range = draft.numberRange
        isAsking = true
        error = nil
        Task {
            defer { isAsking = false }
            do {
                guard let api = store.api else { throw MatProblem.signedOut }
                let next = try await api.nextArchiveNumber(prefix: range)
                // another range was chosen meanwhile: the number is none of it
                if draft.numberRange == range { draft.archiveNumber = String(next.number) }
            } catch {
                self.error = ErrorText.of(error)
            }
        }
    }

    private func save() {
        let change = draft.changes
        if mode == .edit && change.isEmpty {
            dismiss()
            return
        }

        saving = true
        error = nil
        Task {
            defer { saving = false }
            do {
                let answer = mode == .confirm
                    ? try await store.confirm(document, change, location: location, refile: refile)
                    : try await store.change(document, change)
                onDone(answer)
                dismiss()
            } catch {
                self.error = ErrorText.of(error)
                if mode == .confirm { await reread(after: change) }
            }
        }
    }

    /// The fields may be saved although MatPaper could not file the document: the next attempt is compared with that, not with what the page began with.
    private func reread(after change: DocumentChange) async {
        guard let fresh = await store.reread(document, after: change) else { return }
        guard fresh.isPending || fresh.isIgnored else {
            // it is filed: only the answer did not arrive
            onDone(fresh)
            dismiss()
            return
        }
        let now = Self.draft(of: fresh, in: store)
        draft = draft.moved(from: opened, to: now)
        opened = now
        onRefused(fresh)
    }
}
