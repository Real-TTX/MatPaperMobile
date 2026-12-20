import MatKit
import SwiftUI

/// The filing of a document as a draft: what the person changed against the document becomes one `PATCH` (only those fields; a new name goes as a
/// name with `createNames`).
struct FilingDraft: Equatable {
    var title: String
    var hasDate: Bool
    var date: Date
    var correspondent: [NameChoice]
    var type: [NameChoice]
    var project: [NameChoice]
    var tags: [NameChoice]
    var archiveNumber: String
    /// The letters of the number range; nil while this MatPaper knows no ranges (then it decides).
    var numberRange: String?

    /// `ranges`: the number ranges of this MatPaper (empty for an older one); a document without a number starts in the first.
    init(_ document: PaperDocument, ranges: [NumberRange] = []) {
        title = document.title
        let day = document.date.flatMap(PaperDate.day)
        hasDate = day != nil
        date = day ?? Date()
        correspondent = document.correspondent.map { [.existing($0)] } ?? []
        type = document.documentType.map { [.existing($0)] } ?? []
        project = document.project.map { [.existing($0)] } ?? []
        tags = document.tagList.map(NameChoice.existing)
        archiveNumber = document.archiveSerialNumber.map(String.init) ?? ""
        let letters = document.archiveNumberPrefix
        numberRange = ranges.first { range in letters.map(range.isCalled) == true }?.prefix ?? letters ?? ranges.first?.prefix
    }

    /// The archive number typed: nil for none, `.invalid` for something that is no whole number from 1.
    var parsedNumber: Int64?? {
        let text = archiveNumber.filter { !$0.isWhitespace }
        if text.isEmpty { return .some(nil) }
        guard let number = Int64(text.drop { !$0.isNumber }), number >= 1 else { return nil }
        return .some(number)
    }

    var isValid: Bool {
        !title.trimmingCharacters(in: .whitespaces).isEmpty && parsedNumber != nil
    }

    /// The fields that differ from the document.
    func change(against document: PaperDocument) -> DocumentChange {
        var change = DocumentChange()
        var createNames = false
        let title = title.trimmingCharacters(in: .whitespaces)
        if title != document.title {
            change.set("title", .string(title))
        }

        let day = hasDate ? PaperDate.text(date) : nil
        if day != document.date.map({ String($0.prefix(10)) }) {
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
        single("correspondent", correspondent, document.correspondent)
        single("type", type, document.documentType)
        single("project", project, document.project)

        let oldTags = Set(document.tagList.map(\.id))
        var add: [JSONValue] = []
        for tag in tags {
            switch tag {
            case .existing(let named) where !oldTags.contains(named.id):
                add.append(.int(named.id))
            case .new(let name):
                add.append(.string(name))
                createNames = true
            default:
                break
            }
        }
        let kept = Set(tags.compactMap(\.named?.id))
        let remove = document.tagList.filter { !kept.contains($0.id) }.map { JSONValue.int($0.id) }
        if !add.isEmpty { change.set("addTags", .array(add)) }
        if !remove.isEmpty { change.set("removeTags", .array(remove)) }

        if case .some(let number) = parsedNumber {
            let wanted = number.map { ArchiveNumber(numberRange, $0) }
            if wanted != document.archiveNumber { change.set(wanted) }
        }

        if createNames {
            change.set("createNames", .bool(true))
        }
        return change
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
    @Environment(\.dismiss) private var dismiss
    @State private var draft: FilingDraft
    @State private var location: Int64?
    @State private var saving = false
    @State private var error: String?
    /// The label of the paper original read with the camera into the number.
    @State private var scanningLabel = false

    init(document: PaperDocument, store: PaperStore, mode: Mode, onDone: @escaping (PaperDocument) -> Void) {
        self.document = document
        self.store = store
        self.mode = mode
        self.onDone = onDone
        _draft = State(initialValue: FilingDraft(document, ranges: Self.ranges(of: store)))
        _location = State(initialValue: document.storageLocation?.id ?? store.storageLocations.first { $0.isDefault == true }?.id)
    }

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
                                Button("Next free") {
                                    Task {
                                        if let next = try? await store.api?.nextArchiveNumber(prefix: draft.numberRange) {
                                            draft.archiveNumber = String(next.number)
                                        }
                                    }
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                    } header: {
                        Text("Archive number")
                    } footer: {
                        Text("The number on the label of the paper original.")
                    }
                }

                if mode == .confirm && !store.storageLocations.isEmpty {
                    Section {
                        Picker("Storage location", selection: $location) {
                            ForEach(store.storageLocations) { location in
                                Text(verbatim: location.name).tag(Optional(location.id))
                            }
                        }
                    } footer: {
                        Text("Where MatPaper files it, named by the template of the location.")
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
            .interactiveDismissDisabled(saving)
        }
    }

    /// How a number of the range chosen looks on its label: `RE 00000`.
    private var numberFormat: String {
        guard let letters = draft.numberRange, let range = me?.numberRanges.first(where: { $0.isCalled(letters) }) else {
            return me?.archiveNumbers?.format ?? NumberRange.defaultPrefix
        }
        return range.text(0)
    }

    private func nameLink(_ title: String, entries: [NameEntry], selection: Binding<[NameChoice]>, multiple: Bool, allowNew: Bool) -> some View {
        NavigationLink {
            NamePicker(title: title, entries: entries, selection: selection, multiple: multiple, allowNew: allowNew)
        } label: {
            LabeledContent(title, value: selection.wrappedValue.map(\.name).joined(separator: ", "))
        }
    }

    private func save() {
        let change = draft.change(against: document)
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
                    ? try await store.confirm(document, change, location: location)
                    : try await store.change(document, change)
                onDone(answer)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
