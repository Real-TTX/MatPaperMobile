import MatKit
import SwiftUI

/// The tab Aufgaben (administrators of a MatPaper with the feature `tasks`): MatPaper's import rules and groups, its export tasks and the history –
/// as MatPaper Desktop's page Aufgaben › In MatPaper. Run now and stop, on and off, start over, the dry run, the log of a run; the forms of a rule
/// (mailboxes, shares, passwords) stay in MatPaper in the browser ("In MatPaper bearbeiten").
struct TasksView: View {
    let store: PaperStore
    @State private var board: TaskBoard
    @State private var part = Part.imports

    enum Part: Hashable {
        case imports, exports, history
    }

    init(store: PaperStore) {
        self.store = store
        _board = State(initialValue: TaskBoard(store: store))
    }

    var body: some View {
        NavigationStack {
            List {
                Picker("Show", selection: $part) {
                    Text("Import").tag(Part.imports)
                    Text("Export").tag(Part.exports)
                    Text("History").tag(Part.history)
                }
                .pickerStyle(.segmented)
                .listRowSeparator(.hidden)
                .accessibilityIdentifier("tasksPart")

                if store.isSignedOut {
                    if !state.isProblem { StatusBanner(store: store) }
                } else if board.isLoaded, let error = board.error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(MatTheme.errorText)
                }

                switch part {
                case .imports: imports
                case .exports: exports
                case .history: history
                }
            }
            .matGroupedBackground()
            .matReadableWidth()
            .listStyle(.insetGrouped)
            .overlay {
                ListPlaceholder(state: state, failure: Text("The tasks could not be loaded"), retry: { await board.reload() }) {
                    switch part {
                    case .imports:
                        ContentUnavailableView("No import rule yet", systemImage: "tray.and.arrow.down",
                                               description: Text("A rule brings documents from a folder of the server, a mailbox or a network share. Set one up in MatPaper."))
                    case .exports:
                        ContentUnavailableView("No export task yet", systemImage: "square.and.arrow.up.on.square",
                                               description: Text("An export copies chosen documents into a storage location, a backup saves MatPaper. Set one up in MatPaper."))
                    case .history:
                        ContentUnavailableView(TaskTexts.noRuns(board.historyState), systemImage: "clock.arrow.circlepath")
                    }
                }
            }
            .navigationTitle(Text("Tasks"))
            .pageBar()
            .navigationDestination(for: TaskRoute.self) { route in
                Group {
                    switch route {
                    case .rule(let id): ImportRuleView(store: store, board: board, id: id)
                    case .group(let id): ImportGroupView(store: store, board: board, id: id)
                    case .export(let id): ExportTaskView(store: store, board: board, id: id)
                    case .run(let id): TaskRunView(store: store, board: board, id: id)
                    case .preview(let id, let hasSyncState): ImportPreviewView(store: store, id: id, hasSyncState: hasSyncState)
                    }
                }
                .actionError($board.actionError)
                    .matPushedPage()
            }
            // of this page; around the stack nobody would say it on the iPad while one of the pages below is open
            .actionError($board.actionError)
            .navigationDestination(for: DocumentRef.self) { ref in
                DocumentLoader(id: ref.id, store: store)
                    .matPushedPage()
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    ConnectionSwitcher()
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if let url = store.connection.webPage(part == .exports ? "System/ExportTasks" : part == .history ? "System/TaskRuns" : "System/ImportTasks") {
                        Link(destination: url) {
                            Label("Open in MatPaper", systemImage: "safari")
                        }
                    }
                }
            }
            .refreshable { await board.reload() }
            .task { await board.reload() }
            .task(id: board.somethingRuns) {
                // while something waits or runs: ask again every 3 s (as MatPaper Desktop)
                while board.somethingRuns && !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    guard !Task.isCancelled else { return }
                    await board.reload(quiet: true)
                }
            }
        }
    }

    private var state: ListState {
        switch part {
        case .imports: board.importState
        case .exports: board.exportState
        case .history: board.historyListState
        }
    }

    @ViewBuilder
    private var imports: some View {
        ForEach(board.groups) { group in
            Section {
                NavigationLink(value: TaskRoute.group(group.id)) {
                    TaskRow(symbol: "square.stack.3d.up", name: group.name,
                            detail: [CronText.describe(group.cron), String(localized: "\(group.rules?.count ?? 0) rules")].joined(separator: " · "),
                            enabled: group.enabled, busy: group.isBusy, lastRun: group.lastRun, nextRun: group.nextRun)
                }
                .taskActions(board: board, kind: .importGroup, id: group.id, busy: group.isBusy, enabled: group.enabled)
                ForEach(group.rules ?? []) { rule in
                    NavigationLink(value: TaskRoute.rule(rule.id)) {
                        TaskRow(symbol: TaskTexts.symbol(rule.type ?? ""), name: rule.name, detail: TaskTexts.ruleType(rule.type ?? ""),
                                enabled: rule.enabled ?? true, busy: false, lastRun: rule.lastRun, nextRun: nil)
                            .padding(.leading, 18)
                    }
                }
            } header: {
                Text("Group “\(group.name)”")
            }
        }
        let single = board.rules.filter { $0.group == nil }
        if !single.isEmpty {
            Section {
                ForEach(single) { rule in
                    NavigationLink(value: TaskRoute.rule(rule.id)) {
                        TaskRow(symbol: TaskTexts.symbol(rule.type), name: rule.name,
                                detail: [TaskTexts.ruleType(rule.type), CronText.describe(rule.cron)].joined(separator: " · "),
                                enabled: rule.enabled, busy: rule.isBusy, lastRun: rule.lastRun, nextRun: rule.nextRun)
                    }
                    .taskActions(board: board, kind: .import, id: rule.id, busy: rule.isBusy, enabled: rule.enabled)
                    .accessibilityIdentifier("importRule")
                }
            } header: {
                Text("Import rules")
            } footer: {
                if board.canWrite {
                    Text("Swipe right to run a rule now, left to switch it off.")
                }
            }
        }
    }

    @ViewBuilder
    private var exports: some View {
        if !board.exports.isEmpty {
            Section {
                ForEach(board.exports) { task in
                    NavigationLink(value: TaskRoute.export(task.id)) {
                        TaskRow(symbol: task.type == "backup" ? "externaldrive" : "square.and.arrow.up.on.square", name: task.name,
                                detail: [TaskTexts.exportType(task.type), CronText.describe(task.cron)].joined(separator: " · "),
                                enabled: task.enabled, busy: task.isBusy, lastRun: task.lastRun, nextRun: task.nextRun)
                    }
                    .taskActions(board: board, kind: .export, id: task.id, busy: task.isBusy, enabled: task.enabled)
                    .accessibilityIdentifier("exportTask")
                }
            } header: {
                Text("Export tasks")
            }
        }
    }

    @ViewBuilder
    private var history: some View {
        Section {
            Picker("Show", selection: $board.historyState) {
                Text("All runs").tag(String?.none)
                Text("Failed").tag(Optional("failed"))
                Text("Running").tag(Optional("running"))
            }
            .accessibilityIdentifier("historyState")
            ForEach(board.runs) { run in
                NavigationLink(value: TaskRoute.run(run.id)) {
                    RunRow(run: run)
                }
                .accessibilityIdentifier("taskRun")
                .onAppear {
                    if run.id == board.runs.last?.id { Task { await board.loadMoreRuns() } }
                }
            }
            if !board.runs.isEmpty, let error = board.runsError {
                LoadFailure(message: error) { await board.loadMoreRuns() }
            }
        } footer: {
            if board.runsTotal > 0 {
                Text("\(board.runsTotal) runs")
            }
        }
        .onChange(of: board.historyState) {
            Task { await board.reloadRuns() }
        }
    }
}

enum TaskRoute: Hashable {
    case rule(Int64)
    case group(Int64)
    case export(Int64)
    case run(Int64)
    /// `hasSyncState`: the rule remembers where it stopped.
    case preview(Int64, hasSyncState: Bool)
}

extension Connection {
    /// A page of MatPaper's web (`System/ImportTasks`).
    func webPage(_ relative: String) -> URL? {
        guard let base = serverURL else { return nil }
        return base.appending(path: relative)
    }

    /// The form of a task in MatPaper's web; nil for what has none.
    func editPage(_ kind: TaskKind, _ id: Int64) -> URL? {
        let folder: String
        switch kind {
        case .import: folder = "ImportTasks"
        case .importGroup: folder = "ImportGroups"
        case .export: folder = "ExportTasks"
        case .scan, .align: return nil
        }
        return webPage("System/\(folder)/Edit")?.appending(queryItems: [URLQueryItem(name: "id", value: String(id))])
    }
}

extension View {
    /// Swipe right = run now (or stop), left = on/off – for those who may write.
    func taskActions(board: TaskBoard, kind: TaskKind, id: Int64, busy: Bool, enabled: Bool) -> some View {
        self
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                if board.canWrite {
                    Button {
                        Task { await board.runOrStop(kind, id, busy: busy) }
                    } label: {
                        if busy {
                            Label("Stop", systemImage: "stop.fill")
                        } else {
                            Label("Run now", systemImage: "play.fill")
                        }
                    }
                    .tint(busy ? .orange : MatTheme.paperGreen)
                    .disabled(board.isActing)
                }
            }
            .swipeActions(edge: .trailing) {
                if board.canWrite {
                    Button {
                        Task { await board.setEnabled(kind, id, !enabled) }
                    } label: {
                        if enabled {
                            Label("Switch off", systemImage: "pause.circle")
                        } else {
                            Label("Switch on", systemImage: "power")
                        }
                    }
                    .tint(enabled ? .gray : MatTheme.paperGreen)
                    .disabled(board.isActing)
                }
            }
    }
}

/// A rule, group or export in a list: its symbol, name, what it is and when, and how its last run went.
struct TaskRow: View {
    let symbol: String
    let name: String
    let detail: String
    let enabled: Bool
    let busy: Bool
    let lastRun: TaskRunInfo?
    let nextRun: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // with the largest sizes of the text one below the other: beside the state a name would be broken in the middle of its words
        let isLarge = typeSize.isAccessibilitySize
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(enabled ? MatTheme.paperGreenText : .secondary)
                .frame(minWidth: 28, maxWidth: isLarge ? nil : 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name)
                    .font(.headline)
                    .foregroundStyle(enabled ? .primary : .secondary)
                Text(verbatim: detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(isLarge ? 4 : 2)
                    .fixedSize(horizontal: false, vertical: true)
                if !enabled {
                    Text("Switched off")
                        .font(.caption)
                        .foregroundStyle(MatTheme.warningText)
                } else if let next = nextRun.flatMap(ISODate.parse) {
                    Text("Next run \(next.formatted(.relative(presentation: .named)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if !isLarge { Spacer(minLength: 4) }
            RunStateBadge(state: lastRun?.state, busy: busy, started: lastRun?.started, alignment: isLarge ? .leading : .trailing)
        }
        .padding(.vertical, 2)
    }
}

/// How the last run went: running/waiting, done, failed, stopped, never.
struct RunStateBadge: View {
    let state: String?
    let busy: Bool
    let started: Date?
    var alignment = HorizontalAlignment.trailing

    var body: some View {
        VStack(alignment: alignment, spacing: 2) {
            if busy || state == "running" {
                HStack(spacing: 4) {
                    ProgressView().controlSize(.mini)
                    Text(state == "running" ? String(localized: "Running") : String(localized: "Waiting"))
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(MatTheme.paperGreenText)
            } else if let state {
                RunStateLabel(state: state)
                    .font(.caption.weight(.medium))
                if let started {
                    Text(started.formatted(.relative(presentation: .named)))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("Never run")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// The symbol and the word of a state. No `Label`: in the value of a row of a list iOS gives its symbol the place of a whole column.
struct RunStateLabel: View {
    let state: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: TaskTexts.stateSymbol(state))
            Text(verbatim: TaskTexts.stateName(state))
        }
        .foregroundStyle(TaskTexts.stateColor(state))
        .accessibilityElement(children: .combine)
    }
}

/// A run of the history.
struct RunRow: View {
    let run: TaskRun
    var exportType: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let isLarge = typeSize.isAccessibilitySize
        let row = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        let line = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        row {
            Image(systemName: TaskTexts.stateSymbol(run.state))
                .foregroundStyle(TaskTexts.stateColor(run.state))
                .frame(minWidth: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: run.taskName ?? TaskTexts.runKind(run.kind))
                    .font(.headline)
                    .lineLimit(isLarge ? 4 : 1)
                // a long kind is cut, the time never
                line {
                    Text(verbatim: TaskTexts.runKind(run.kind))
                        .lineLimit(1)
                    if let started = run.started {
                        Text(verbatim: (isLarge ? "" : " · ") + Format.moment(started))
                            .lineLimit(1)
                            .layoutPriority(1)
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: isLarge ? .leading : .trailing, spacing: 2) {
                if run.isRunning {
                    ProgressView().controlSize(.mini)
                } else if let amount = TaskTexts.amount(run.itemsProcessed, kind: run.kind, exportType: exportType) {
                    Text(verbatim: amount)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let seconds = run.durationSeconds {
                    Text(TaskTexts.duration(seconds))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .fixedSize()
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - details

/// The part every task shows at the top: on/off, run now or stop, the last and next run.
private struct TaskStatusSection: View {
    let board: TaskBoard
    let kind: TaskKind
    let id: Int64
    let enabled: Bool
    let busy: Bool
    let cron: String?
    let lastRun: TaskRunInfo?
    let nextRun: String?
    var inGroup: Named?
    var exportType: String?
    let changed: () async -> Void

    var body: some View {
        Section {
            if board.canWrite {
                Toggle("Switched on", isOn: Binding(get: { enabled }, set: { value in
                    Task {
                        await board.setEnabled(kind, id, value)
                        await changed()
                    }
                }))
                .disabled(board.isActing)
                .accessibilityIdentifier("taskEnabled")
            }
            if let inGroup {
                LabeledContent("Schedule", value: String(localized: "With the group “\(inGroup.name)”"))
            } else {
                LabeledContent("Schedule", value: CronText.describe(cron))
                if enabled, let next = nextRun.flatMap(ISODate.parse) {
                    LabeledContent("Next run", value: next.formatted(date: .abbreviated, time: .shortened))
                }
            }
            LabeledContent("Last run") {
                RunStateBadge(state: lastRun?.state, busy: busy, started: lastRun?.started)
            }
            if !busy, let amount = TaskTexts.amount(lastRun?.itemsProcessed, kind: kind.rawValue, exportType: exportType) {
                LabeledContent("In the last run", value: amount)
            }
            if board.canWrite {
                Button {
                    Task {
                        await board.runOrStop(kind, id, busy: busy)
                        await changed()
                    }
                } label: {
                    if busy {
                        Label("Stop", systemImage: "stop.fill")
                    } else {
                        Label("Run now", systemImage: "play.fill")
                            .font(.headline)
                    }
                }
                .tint(busy ? MatTheme.warningText : MatTheme.paperGreenText)
                .disabled(board.isActing)
                .accessibilityIdentifier("runTask")
            }
        }
    }
}

/// The latest runs of a task, each with its log.
private struct RunsSection: View {
    let runs: [TaskRun]
    var exportType: String?

    var body: some View {
        if !runs.isEmpty {
            Section {
                ForEach(runs) { run in
                    NavigationLink(value: TaskRoute.run(run.id)) {
                        RunRow(run: run, exportType: exportType)
                    }
                }
            } header: {
                Text("Latest runs")
            }
        }
    }
}

/// What a rule or group brought in, each opened as a document.
private struct BroughtInSection: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let documents: ImportedDocuments?

    var body: some View {
        if let documents, !documents.items.isEmpty {
            Section {
                ForEach(documents.items) { item in
                    NavigationLink(value: DocumentRef(id: item.id)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: item.title)
                                .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                            if let added = item.added.flatMap(ISODate.parse) {
                                Text(added.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } header: {
                Text("Brought in lately")
            } footer: {
                Text("\(documents.total) documents in all")
            }
        }
    }
}

/// Where the documents of a rule or group land and what they get.
private struct TargetSection: View {
    let location: Named?
    let owner: Named?
    var correspondent: Named?
    var type: Named?
    let project: Named?
    let tags: [Named]
    let skipInbox: Bool
    let isCommon: Bool

    var body: some View {
        Section {
            LabeledContent("Storage location", value: location?.name ?? String(localized: "The default location"))
            if let owner { LabeledContent("Into the inbox of", value: owner.name) }
            if let correspondent { LabeledContent("Correspondent", value: correspondent.name) }
            if let type { LabeledContent("Document type", value: type.name) }
            if let project { LabeledContent("Project", value: project.name) }
            if !tags.isEmpty { LabeledContent("Tags") { TagChips(tags: tags, wraps: true) } }
            if skipInbox { Label("Straight into the archive, past the inbox", systemImage: "archivebox") }
            if isCommon { Label("Into the common area", systemImage: "person.2") }
        } header: {
            Text("Target")
        }
    }
}

struct ImportRuleView: View {
    let store: PaperStore
    let board: TaskBoard
    let id: Int64
    @State private var page: TaskPage<ImportRule>
    @State private var askReset = false

    init(store: PaperStore, board: TaskBoard, id: Int64) {
        self.store = store
        self.board = board
        self.id = id
        _page = State(initialValue: TaskPage(store: store, id: id))
    }

    var body: some View {
        List {
            if let error = page.error {
                LoadFailure(message: error) { await page.load() }
            }
            if let rule = page.item {
                TaskStatusSection(board: board, kind: .import, id: id, enabled: rule.enabled, busy: rule.isBusy, cron: rule.cron, lastRun: rule.lastRun,
                                  nextRun: rule.nextRun, inGroup: rule.group, changed: page.load)
                sourceSection(rule)
                if rule.group == nil {
                    TargetSection(location: rule.storageLocation, owner: rule.owner, correspondent: rule.correspondent, type: rule.documentType,
                                  project: rule.project, tags: rule.tags ?? [], skipInbox: rule.skipInbox ?? false, isCommon: rule.isCommon ?? false)
                }
                Section {
                    NavigationLink(value: TaskRoute.preview(id, hasSyncState: rule.hasSyncState == true)) {
                        Label("What matches the rule?", systemImage: "eye")
                    }
                    .accessibilityIdentifier("previewRule")
                    if board.canWrite && rule.hasSyncState == true {
                        Button {
                            askReset = true
                        } label: {
                            Label("Start over", systemImage: "arrow.counterclockwise")
                        }
                        .disabled(rule.isBusy || board.isActing)
                    }
                    if let url = store.connection.editPage(.import, id) {
                        Link(destination: url) {
                            Label("Edit in MatPaper", systemImage: "safari")
                        }
                    }
                } footer: {
                    Text("The dry run changes nothing. Mailboxes, shares and passwords are set up in MatPaper in the browser.")
                }
                RunsSection(runs: page.runs)
                BroughtInSection(documents: page.documents)
            } else if page.error == nil {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .matGroupedBackground()
        .matReadableWidth()
        .navigationTitle(Text(verbatim: page.item?.name ?? ""))
        .navigationBarTitleDisplayMode(.inline)
        .solidBar()
        .following(page)
        .alert(String(localized: "Start “\(page.item?.name ?? "")” over?"), isPresented: $askReset) {
            Button("Start over", role: .destructive) {
                Task {
                    await board.act { try await $0.resetTask(.import, id) }
                    await page.load()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The rule forgets where it stopped and may bring documents deleted since once more.")
        }
    }

    @ViewBuilder
    private func sourceSection(_ rule: ImportRule) -> some View {
        Section {
            LabeledContent("Kind", value: TaskTexts.ruleType(rule.type))
            if let folder = rule.filesystem {
                if let path = folder.sourcePath { LabeledContent("Folder", value: path) }
                if let pattern = folder.pattern { LabeledContent("Files", value: pattern) }
                if folder.recursive == true { Label("With the folders below", systemImage: "folder.badge.plus") }
                LabeledContent("Afterwards", value: TaskTexts.afterwards(folder.postAction, target: folder.moveToPath))
            }
            if let mail = rule.mail {
                if let connection = mail.connection {
                    LabeledContent("Connection", value: connection.name)
                } else if let host = mail.host, !host.isEmpty {
                    LabeledContent("Server", value: host)
                }
                if let folder = mail.folder, rule.type == "imap" { LabeledContent("Mailbox folder", value: folder) }
                if let from = mail.fromFilter, !from.isEmpty { LabeledContent("From contains", value: from) }
                if let to = mail.toFilter, !to.isEmpty { LabeledContent("To contains", value: to) }
                if let subject = mail.subjectFilter, !subject.isEmpty { LabeledContent("Subject contains", value: subject) }
                if let pattern = mail.senderRegex, !pattern.isEmpty { LabeledContent("Pattern for the sender", value: pattern) }
                if let pattern = mail.subjectRegex, !pattern.isEmpty { LabeledContent("Pattern for the subject", value: pattern) }
                if let extensions = mail.attachmentExtensions, !extensions.isEmpty { LabeledContent("Attachments", value: extensions) }
                if mail.onlyUnread == true {
                    Label("Only unread mails", systemImage: "envelope.circle")
                }
                if mail.importBodyAsPdf == true {
                    Label("The mail itself as a PDF", systemImage: "doc.richtext")
                }
                LabeledContent("Afterwards", value: TaskTexts.afterwards(mail, type: rule.type))
            }
            if let share = rule.smb {
                if let connection = share.connection {
                    LabeledContent("Connection", value: connection.name)
                } else if let host = share.host, !host.isEmpty {
                    LabeledContent("Server", value: host)
                }
                LabeledContent("Folder", value: [share.share, share.path].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "/"))
                if let pattern = share.pattern { LabeledContent("Files", value: pattern) }
                if share.recursive == true { Label("With the folders below", systemImage: "folder.badge.plus") }
                LabeledContent("Afterwards", value: TaskTexts.afterwards(share.postAction, target: share.moveToPath))
            }
            if let period = TaskTexts.period(rule) { LabeledContent("Period", value: period) }
            if let most = rule.maxPerRun, most > 0 { LabeledContent("At most per run", value: "\(most)") }
            if let count = rule.documentCount {
                LabeledContent("Brought in", value: String(localized: "\(count) documents"))
            }
        } header: {
            Text("Source")
        }
    }
}

struct ImportGroupView: View {
    let store: PaperStore
    let board: TaskBoard
    let id: Int64
    @State private var page: TaskPage<ImportGroup>

    init(store: PaperStore, board: TaskBoard, id: Int64) {
        self.store = store
        self.board = board
        self.id = id
        _page = State(initialValue: TaskPage(store: store, id: id))
    }

    var body: some View {
        List {
            if let error = page.error {
                LoadFailure(message: error) { await page.load() }
            }
            if let group = page.item {
                TaskStatusSection(board: board, kind: .importGroup, id: id, enabled: group.enabled, busy: group.isBusy, cron: group.cron,
                                  lastRun: group.lastRun, nextRun: group.nextRun, changed: page.load)
                Section {
                    ForEach(group.rules ?? []) { rule in
                        NavigationLink(value: TaskRoute.rule(rule.id)) {
                            TaskRow(symbol: TaskTexts.symbol(rule.type ?? ""), name: rule.name, detail: TaskTexts.ruleType(rule.type ?? ""),
                                    enabled: rule.enabled ?? true, busy: false, lastRun: rule.lastRun, nextRun: nil)
                        }
                    }
                } header: {
                    Text("Rules, in their order")
                } footer: {
                    Text("The rule at the top runs first: it gets its mail before a rule below sees it.")
                }
                if let source = group.source {
                    Section {
                        LabeledContent("Kind", value: TaskTexts.ruleType(source.type ?? ""))
                        if let connection = source.connection { LabeledContent("Connection", value: connection.name) }
                        let path = [source.share, source.path].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "/")
                        if !path.isEmpty { LabeledContent("Folder", value: path) }
                    } header: {
                        Text("Source of every rule")
                    }
                }
                TargetSection(location: group.storageLocation, owner: group.owner, project: group.project, tags: group.tags ?? [],
                              skipInbox: group.skipInbox ?? false, isCommon: group.isCommon ?? false)
                if let url = store.connection.editPage(.importGroup, id) {
                    Section {
                        Link(destination: url) {
                            Label("Edit in MatPaper", systemImage: "safari")
                        }
                    }
                }
                RunsSection(runs: page.runs)
                BroughtInSection(documents: page.documents)
            } else if page.error == nil {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .matGroupedBackground()
        .matReadableWidth()
        .navigationTitle(Text(verbatim: page.item?.name ?? ""))
        .navigationBarTitleDisplayMode(.inline)
        .solidBar()
        .following(page)
    }
}

struct ExportTaskView: View {
    let store: PaperStore
    let board: TaskBoard
    let id: Int64
    @State private var page: TaskPage<ExportTask>

    init(store: PaperStore, board: TaskBoard, id: Int64) {
        self.store = store
        self.board = board
        self.id = id
        _page = State(initialValue: TaskPage(store: store, id: id))
    }

    var body: some View {
        List {
            if let error = page.error {
                LoadFailure(message: error) { await page.load() }
            }
            if let task = page.item {
                TaskStatusSection(board: board, kind: .export, id: id, enabled: task.enabled, busy: task.isBusy, cron: task.cron,
                                  lastRun: task.lastRun, nextRun: task.nextRun, exportType: task.type, changed: page.load)
                if let backup = task.backup {
                    Section {
                        if let (label, target) = TaskTexts.target(of: backup) { LabeledContent(label, value: target) }
                        LabeledContent("Settings", value: backup.includeConfig == true ? String(localized: "Yes") : String(localized: "No"))
                        LabeledContent("Documents", value: backup.includeDocuments == true ? String(localized: "Yes") : String(localized: "No"))
                        if let kept = TaskTexts.kept(of: backup) { LabeledContent("Backups kept", value: "\(kept)") }
                    } header: {
                        Text("Backup")
                    }
                }
                if let export = task.export {
                    Section {
                        if let location = export.sourceLocation { LabeledContent("From", value: location.name) }
                        if let folder = export.sourceFolder, !folder.isEmpty { LabeledContent("Folder", value: folder) }
                        if let correspondent = export.correspondent { LabeledContent("Correspondent", value: correspondent.name) }
                        if let type = export.documentType { LabeledContent("Document type", value: type.name) }
                        if let project = export.project { LabeledContent("Project", value: project.name) }
                        if let owner = export.owner { LabeledContent("Owner", value: owner.name) }
                        if let tags = export.tags, !tags.isEmpty { LabeledContent("Tags") { TagChips(tags: tags, wraps: true) } }
                    } header: {
                        Text("Which documents")
                    }
                    Section {
                        LabeledContent("Storage location", value: export.targetLocation?.name ?? "–")
                        LabeledContent("Names", value: export.pathTemplate?.isEmpty == false ? export.pathTemplate! : "{Year}/{Title}{Ext}")
                    } header: {
                        Text("Copied into")
                    }
                }
                if let url = store.connection.editPage(.export, id) {
                    Section {
                        Link(destination: url) {
                            Label("Edit in MatPaper", systemImage: "safari")
                        }
                    }
                }
                RunsSection(runs: page.runs, exportType: task.type)
            } else if page.error == nil {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .matGroupedBackground()
        .matReadableWidth()
        .navigationTitle(Text(verbatim: page.item?.name ?? ""))
        .navigationBarTitleDisplayMode(.inline)
        .solidBar()
        .following(page)
    }
}

private extension View {
    /// Loads the page of a task, and again while the task waits or runs.
    func following<Item: PaperTask>(_ page: TaskPage<Item>) -> some View {
        refreshable { await page.load() }
            .task { await page.load() }
            .task(id: page.item?.isBusy) { await page.follow() }
    }
}

/// A run with its log; a running one can be stopped.
struct TaskRunView: View {
    let store: PaperStore
    let board: TaskBoard
    let id: Int64
    @State private var run: TaskRun?
    @State private var error: String?

    var body: some View {
        List {
            if let error {
                LoadFailure(message: error) { await load() }
            }
            if let run {
                Section {
                    LabeledContent("Task", value: run.taskName ?? "–")
                    LabeledContent("Kind", value: TaskTexts.runKind(run.kind))
                    LabeledContent("Status") {
                        RunStateLabel(state: run.state)
                    }
                    if let started = run.started {
                        LabeledContent("Started", value: started.formatted(date: .abbreviated, time: .standard))
                    }
                    if let seconds = run.durationSeconds {
                        LabeledContent("Duration", value: TaskTexts.duration(seconds))
                    }
                    if let amount = TaskTexts.amount(run.itemsProcessed, kind: run.kind) {
                        LabeledContent("Processed", value: amount)
                    }
                    if run.isRunning && store.me?.canWrite == true {
                        Button(role: .destructive) {
                            Task {
                                await board.act { try await $0.cancelRun(id) }
                                await load()
                            }
                        } label: {
                            Label("Stop", systemImage: "stop.fill")
                                .foregroundStyle(MatTheme.errorText)
                        }
                        .disabled(board.isActing)
                        .accessibilityIdentifier("stopRun")
                    }
                }
                Section {
                    if let log = run.log, !log.isEmpty {
                        Text(verbatim: log)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                    } else {
                        Text("The run wrote nothing.")
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Log")
                }
            } else if error == nil {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .matGroupedBackground()
        .matReadableWidth()
        .navigationTitle(Text(verbatim: run?.taskName ?? String(localized: "Run")))
        .navigationBarTitleDisplayMode(.inline)
        .solidBar()
        .refreshable { await load() }
        .task { await load() }
        .task(id: run?.isRunning) {
            while run?.isRunning == true && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard !Task.isCancelled else { return }
                await load()
            }
        }
    }

    private func load() async {
        do {
            guard let api = store.api else { throw MatProblem.signedOut }
            run = try await api.taskRun(id)
            error = nil
        } catch {
            store.noticeSignOut(error)
            // nil: the page was left
            if let text = ErrorText.of(error) { self.error = text }
        }
    }
}

/// The dry run of a rule: what matches it in its source, nothing changed.
struct ImportPreviewView: View {
    let store: PaperStore
    let id: Int64
    let hasSyncState: Bool
    @State private var preview: ImportPreview?
    @State private var error: String?

    var body: some View {
        List {
            if let error {
                LoadFailure(message: error) { await load() }
            }
            if let preview {
                if !preview.ok {
                    Label(preview.error ?? String(localized: "The source cannot be read."), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(MatTheme.warningText)
                } else {
                    Section {
                        ForEach(Array((preview.items ?? []).enumerated()), id: \.offset) { _, item in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: item.title ?? "–")
                                    .lineLimit(2)
                                let line = [item.detail, item.extra, item.date.flatMap(ISODate.parse)?.formatted(date: .abbreviated, time: .shortened)]
                                    .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                                if !line.isEmpty {
                                    Text(verbatim: line)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    } footer: {
                        if preview.items?.isEmpty == false { Text(verbatim: TaskTexts.previewNote(preview, hasSyncState: hasSyncState)) }
                    }
                }
            } else if error == nil {
                HStack {
                    ProgressView()
                    Text("MatPaper looks into the source …")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .matGroupedBackground()
        .matReadableWidth()
        .overlay {
            if let preview, preview.ok, (preview.items ?? []).isEmpty {
                ContentUnavailableView("Nothing found", systemImage: "magnifyingglass",
                                       description: Text(verbatim: TaskTexts.previewNote(preview, hasSyncState: hasSyncState)))
            }
        }
        .navigationTitle(Text("Dry run"))
        .navigationBarTitleDisplayMode(.inline)
        .solidBar()
        .task { await load() }
    }

    private func load() async {
        error = nil
        do {
            guard let api = store.api else { throw MatProblem.signedOut }
            preview = try await api.previewImport(id)
        } catch {
            store.noticeSignOut(error)
            // nil: the page was left, the next visit asks again
            self.error = ErrorText.of(error)
        }
    }
}

/// The words of MatPaper's tasks (MatPaper Desktop's `MatPaperTexts`).
enum TaskTexts {
    static func ruleType(_ type: String) -> String {
        switch type {
        case "imap": return String(localized: "IMAP mailbox")
        case "pop3": return String(localized: "POP3 mailbox")
        case "smb": return String(localized: "Network share")
        default: return String(localized: "Folder of the server")
        }
    }

    static func exportType(_ type: String) -> String {
        type == "backup" ? String(localized: "Backup") : String(localized: "Export")
    }

    static func symbol(_ type: String) -> String {
        switch type {
        case "imap", "pop3": return "envelope"
        case "smb": return "network"
        default: return "folder"
        }
    }

    static func runKind(_ kind: String) -> String {
        switch kind {
        case "import": return String(localized: "Import rule")
        case "importgroup": return String(localized: "Import group")
        case "export": return String(localized: "Export task")
        case "scan": return String(localized: "Search of a storage location")
        case "align": return String(localized: "Aligning a storage location")
        default: return kind
        }
    }

    static func stateName(_ state: String) -> String {
        switch state {
        case "success": return String(localized: "Succeeded")
        case "failed": return String(localized: "Failed")
        case "cancelled": return String(localized: "Stopped")
        case "running": return String(localized: "Running")
        default: return state
        }
    }

    /// The history is empty for the filter chosen.
    static func noRuns(_ state: String?) -> String {
        switch state {
        case "failed": return String(localized: "No failed runs")
        case "running": return String(localized: "Nothing is running")
        default: return String(localized: "Nothing has run yet")
        }
    }

    static func stateSymbol(_ state: String) -> String {
        switch state {
        case "success": return "checkmark.circle.fill"
        case "failed": return "exclamationmark.triangle.fill"
        case "cancelled": return "xmark.circle"
        default: return "arrow.triangle.2.circlepath"
        }
    }

    static func stateColor(_ state: String) -> Color {
        switch state {
        case "success": return MatTheme.paperGreenText
        case "failed": return MatTheme.errorText
        case "cancelled": return .secondary
        default: return MatTheme.paperGreenText
        }
    }

    static func afterwards(_ action: String?, target: String?) -> String {
        switch action {
        case "delete": return String(localized: "Deleted at the source")
        case "move":
            if let target, !target.isEmpty { return String(localized: "Moved to \(target)") }
            return String(localized: "Moved")
        default: return String(localized: "Left as it is")
        }
    }

    /// What happens to a mail after its attachments were taken. A POP3 mailbox can only delete it; and of one that is deleted nothing else matters.
    static func afterwards(_ mail: MailSource, type: String) -> String {
        guard type == "imap", mail.postAction != "delete" else { return afterwards(mail.postAction == "delete" ? "delete" : nil, target: nil) }
        var parts: [String] = []
        if mail.markSeen == true { parts.append(String(localized: "Marked as read")) }
        if mail.flag == true { parts.append(String(localized: "Marked as important")) }
        if parts.isEmpty || mail.postAction == "move" { parts.append(afterwards(mail.postAction, target: mail.moveToFolder)) }
        return parts.joined(separator: ", ")
    }

    /// How far back a rule looks; nil: at everything there is.
    static func period(_ rule: ImportRule) -> String? {
        switch rule.lookbackMode {
        case "days": return rule.lookbackDays.map { String(localized: "The last \($0) days") }
        case "date": return rule.lookbackDate.flatMap(PaperDate.day).map { String(localized: "From \(Format.day($0))") }
        default: return nil
        }
    }

    /// What a run has worked on (`itemsProcessed`). A backup counts its one archive: that says nothing about the documents in it. The history calls everything
    /// an export that goes out of MatPaper, so there it is only entries.
    static func amount(_ items: Int?, kind: String, exportType: String? = nil) -> String? {
        guard let items, exportType != "backup" else { return nil }
        let isDocuments = kind == TaskKind.import.rawValue || kind == TaskKind.importGroup.rawValue || exportType != nil
        return isDocuments ? String(localized: "\(items) documents") : String(localized: "\(items) entries")
    }

    /// Where a backup goes; nil when MatPaper does not say it.
    static func target(of backup: ExportTask.Backup) -> (label: String, target: String)? {
        if backup.toMatCloud == true { return (String(localized: "Target"), "MatCloud") }
        guard let path = backup.targetPath, !path.isEmpty else { return nil }
        return (String(localized: "Target folder"), path)
    }

    /// How many backups stay; MatCloud keeps ten at most.
    static func kept(of backup: ExportTask.Backup) -> Int? {
        backup.toMatCloud == true ? backup.retention.map { min(max($0, 1), 10) } : backup.retention
    }

    /// What a dry run says. It shows everything that matches, also what the rule has brought in long ago, and looks only at a part of a large source: it must
    /// not promise what the next run brings, nor that there is nothing.
    static func previewNote(_ preview: ImportPreview, hasSyncState: Bool) -> String {
        let (total, scanned, isPart) = (preview.total ?? 0, preview.scanned ?? 0, preview.truncated == true)
        guard total > 0 else {
            return isPart ? String(localized: "Nothing matches among the \(scanned) checked; there are more that were not checked.")
                : String(localized: "Nothing matches the rule.")
        }
        var note = [String(localized: "\(total) of \(scanned) checked match the rule.")]
        if isPart { note.append(String(localized: "There are more that were not checked.")) }
        if hasSyncState { note.append(String(localized: "What it has brought in already, it does not bring in again.")) }
        return note.joined(separator: " ")
    }

    static func duration(_ seconds: Double) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))
    }
}
