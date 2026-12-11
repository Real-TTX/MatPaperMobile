import MatKit
import SwiftUI

/// The tab Aufgaben (administrators of a MatPaper with the feature `tasks`): MatPaper's import rules and groups, its export tasks and the history –
/// as ThixPaper's page Aufgaben › In MatPaper. Run now and stop, on and off, start over, the dry run, the log of a run; the forms of a rule
/// (mailboxes, shares, passwords) stay in MatPaper's browser ("In MatPaper bearbeiten").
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

                if let error = board.error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }

                switch part {
                case .imports: imports
                case .exports: exports
                case .history: history
                }
            }
            .matReadableWidth()
            .listStyle(.insetGrouped)
            .overlay {
                if board.loaded == false && board.error == nil {
                    ProgressView()
                } else if part == .imports && board.loaded && board.rules.isEmpty && board.groups.isEmpty {
                    ContentUnavailableView("No import rule yet", systemImage: "tray.and.arrow.down",
                                           description: Text("A rule brings documents from a folder of the server, a mailbox or a network share. Set one up in MatPaper."))
                } else if part == .exports && board.loaded && board.exports.isEmpty {
                    ContentUnavailableView("No export task yet", systemImage: "square.and.arrow.up.on.square",
                                           description: Text("An export copies chosen documents into a storage location, a backup saves MatPaper. Set one up in MatPaper."))
                } else if part == .history && board.loaded && board.runs.isEmpty {
                    ContentUnavailableView("Nothing has run yet", systemImage: "clock.arrow.circlepath")
                }
            }
            .navigationTitle(Text("Tasks"))
            .navigationDestination(for: TaskRoute.self) { route in
                switch route {
                case .rule(let id): ImportRuleView(store: store, board: board, id: id)
                case .group(let id): ImportGroupView(store: store, board: board, id: id)
                case .export(let id): ExportTaskView(store: store, board: board, id: id)
                case .run(let id): TaskRunView(store: store, id: id)
                case .preview(let id): ImportPreviewView(store: store, id: id)
                }
            }
            .navigationDestination(for: DocumentRef.self) { ref in
                DocumentLoader(id: ref.id, store: store)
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
                // while something waits or runs: ask again every 3 s (as ThixPaper)
                while board.somethingRuns && !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    guard !Task.isCancelled else { return }
                    await board.reload(quiet: true)
                }
            }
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
    case preview(Int64)
}

/// The lists of the tab, asked again while something runs.
@MainActor
@Observable
final class TaskBoard {
    let store: PaperStore
    private(set) var rules: [ImportRule] = []
    private(set) var groups: [ImportGroup] = []
    private(set) var exports: [ExportTask] = []
    private(set) var runs: [TaskRun] = []
    private(set) var runsTotal = 0
    private(set) var loaded = false
    var error: String?
    var historyState: String?
    private var runsPage = 1

    init(store: PaperStore) {
        self.store = store
    }

    var canWrite: Bool { store.me?.canWrite ?? false }

    var somethingRuns: Bool {
        rules.contains(where: \.isBusy) || groups.contains(where: \.isBusy) || exports.contains(where: \.isBusy) || runs.contains(where: \.isRunning)
    }

    func reload(quiet: Bool = false) async {
        guard let api = store.api else { return }
        do {
            async let rules = api.importRules()
            async let groups = api.importGroups()
            async let exports = api.exportTasks()
            async let runs = api.history(state: historyState, page: 1)
            let (r, g, e, h) = try await (rules, groups, exports, runs)
            self.rules = r
            self.groups = g.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            self.exports = e
            self.runs = h.items
            runsTotal = h.total
            runsPage = 1
            error = nil
        } catch {
            if !quiet || !loaded { self.error = PaperStore.isOffline(error) ? String(localized: "The tasks need MatPaper: it cannot be reached.") : error.localizedDescription }
        }
        loaded = true
    }

    func reloadRuns() async {
        guard let api = store.api else { return }
        if let page = try? await api.history(state: historyState, page: 1) {
            runs = page.items
            runsTotal = page.total
            runsPage = 1
        }
    }

    func loadMoreRuns() async {
        guard let api = store.api, runs.count < runsTotal else { return }
        if let page = try? await api.history(state: historyState, page: runsPage + 1) {
            runsPage += 1
            let known = Set(runs.map(\.id))
            runs += page.items.filter { !known.contains($0.id) }
        }
    }

    /// Run now, or stop what runs.
    func runOrStop(_ kind: TaskKind, _ id: Int64, busy: Bool) async {
        await act {
            if busy {
                try await $0.cancelTask(kind, id)
            } else {
                try await $0.runTask(kind, id)
            }
        }
    }

    func setEnabled(_ kind: TaskKind, _ id: Int64, _ enabled: Bool) async {
        await act { try await $0.setEnabled(kind, id, enabled) }
    }

    func act(_ action: (PaperAPI) async throws -> Void) async {
        guard let api = store.api else { return }
        do {
            try await action(api)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        await reload(quiet: true)
    }
}

extension Connection {
    /// A page of MatPaper's web (`System/ImportTasks`).
    func webPage(_ relative: String) -> URL? {
        guard let base = serverURL else { return nil }
        return base.appending(path: relative)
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

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(enabled ? MatTheme.paperGreenText : .secondary)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name)
                    .font(.headline)
                    .foregroundStyle(enabled ? .primary : .secondary)
                Text(verbatim: detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if !enabled {
                    Text("Switched off")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else if let next = nextRun.flatMap(ISODate.parse) {
                    Text("Next run \(next.formatted(.relative(presentation: .named)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 4)
            RunStateBadge(state: lastRun?.state, busy: busy, started: lastRun?.started)
        }
        .padding(.vertical, 2)
    }
}

/// How the last run went: running/waiting, done, failed, stopped, never.
struct RunStateBadge: View {
    let state: String?
    let busy: Bool
    let started: Date?

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            if busy || state == "running" {
                HStack(spacing: 4) {
                    ProgressView().controlSize(.mini)
                    Text(state == "running" ? String(localized: "Running") : String(localized: "Waiting"))
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(MatTheme.paperGreenText)
            } else if let state {
                Label(TaskTexts.stateName(state), systemImage: TaskTexts.stateSymbol(state))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(TaskTexts.stateColor(state))
                    .labelStyle(.titleAndIcon)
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

/// A run of the history.
struct RunRow: View {
    let run: TaskRun

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: TaskTexts.stateSymbol(run.state))
                .foregroundStyle(TaskTexts.stateColor(run.state))
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: run.taskName ?? TaskTexts.runKind(run.kind))
                    .font(.headline)
                    .lineLimit(1)
                Text(verbatim: [TaskTexts.runKind(run.kind), run.started?.formatted(date: .abbreviated, time: .shortened)].compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 2) {
                if run.isRunning {
                    ProgressView().controlSize(.mini)
                } else if let items = run.itemsProcessed {
                    Text("\(items) documents")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let seconds = run.durationSeconds {
                    Text(TaskTexts.duration(seconds))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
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
            if let items = lastRun?.itemsProcessed, !busy {
                LabeledContent("Documents of the last run", value: "\(items)")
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
                .tint(busy ? .orange : MatTheme.paperGreenText)
                .accessibilityIdentifier("runTask")
            }
        }
    }
}

/// The latest runs of a task, each with its log.
private struct RunsSection: View {
    let runs: [TaskRun]

    var body: some View {
        if !runs.isEmpty {
            Section {
                ForEach(runs) { run in
                    NavigationLink(value: TaskRoute.run(run.id)) {
                        RunRow(run: run)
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
    let documents: ImportedDocuments?

    var body: some View {
        if let documents, !documents.items.isEmpty {
            Section {
                ForEach(documents.items) { item in
                    NavigationLink(value: DocumentRef(id: item.id)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: item.title)
                                .lineLimit(1)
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
            if !tags.isEmpty { LabeledContent("Tags") { TagChips(tags: tags) } }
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
    @State private var rule: ImportRule?
    @State private var runs: [TaskRun] = []
    @State private var documents: ImportedDocuments?
    @State private var error: String?
    @State private var askReset = false

    var body: some View {
        List {
            if let error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
            if let rule {
                TaskStatusSection(board: board, kind: .import, id: id, enabled: rule.enabled, busy: rule.isBusy, cron: rule.cron, lastRun: rule.lastRun,
                                  nextRun: rule.nextRun, inGroup: rule.group, changed: load)
                sourceSection(rule)
                if rule.group == nil {
                    TargetSection(location: rule.storageLocation, owner: rule.owner, correspondent: rule.correspondent, type: rule.documentType,
                                  project: rule.project, tags: rule.tags ?? [], skipInbox: rule.skipInbox ?? false, isCommon: rule.isCommon ?? false)
                }
                Section {
                    NavigationLink(value: TaskRoute.preview(id)) {
                        Label("What would it pick up now?", systemImage: "eye")
                    }
                    .accessibilityIdentifier("previewRule")
                    if board.canWrite && rule.hasSyncState == true {
                        Button {
                            askReset = true
                        } label: {
                            Label("Start over", systemImage: "arrow.counterclockwise")
                        }
                        .disabled(rule.isBusy)
                    }
                    if let url = store.connection.webPage("System/ImportTasks") {
                        Link(destination: url) {
                            Label("Edit in MatPaper", systemImage: "safari")
                        }
                    }
                } footer: {
                    Text("The dry run changes nothing. Mailboxes, shares and passwords are set up in MatPaper's browser.")
                }
                RunsSection(runs: runs)
                BroughtInSection(documents: documents)
            } else if error == nil {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .matReadableWidth()
        .navigationTitle(Text(verbatim: rule?.name ?? ""))
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
        .task(id: rule?.isBusy) {
            while rule?.isBusy == true && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard !Task.isCancelled else { return }
                await load()
            }
        }
        .confirmationDialog(String(localized: "Start “\(rule?.name ?? "")” over?"), isPresented: $askReset, titleVisibility: .visible) {
            Button("Start over", role: .destructive) {
                Task {
                    await board.act { try await $0.resetTask(.import, id) }
                    await load()
                }
            }
        } message: {
            Text("The rule forgets where it stopped and may bring documents deleted since once more.")
        }
    }

    private func load() async {
        guard let api = store.api else { return }
        do {
            rule = try await api.importRule(id)
            runs = (try? await api.taskRuns(of: .import, id)) ?? []
            documents = try? await api.importedDocuments(of: .import, id)
            error = nil
        } catch {
            self.error = error.localizedDescription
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
                if let subject = mail.subjectFilter, !subject.isEmpty { LabeledContent("Subject contains", value: subject) }
                if let extensions = mail.attachmentExtensions, !extensions.isEmpty { LabeledContent("Attachments", value: extensions) }
                if mail.onlyUnread == true {
                    Label("Only unread mails", systemImage: "envelope.circle")
                }
                if mail.importBodyAsPdf == true {
                    Label("The mail itself as a PDF", systemImage: "doc.richtext")
                }
                LabeledContent("Afterwards", value: TaskTexts.afterwards(mail.postAction, target: mail.moveToFolder))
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
    @State private var group: ImportGroup?
    @State private var runs: [TaskRun] = []
    @State private var documents: ImportedDocuments?
    @State private var error: String?

    var body: some View {
        List {
            if let error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
            if let group {
                TaskStatusSection(board: board, kind: .importGroup, id: id, enabled: group.enabled, busy: group.isBusy, cron: group.cron,
                                  lastRun: group.lastRun, nextRun: group.nextRun, changed: load)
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
                if let url = store.connection.webPage("System/ImportGroups") {
                    Section {
                        Link(destination: url) {
                            Label("Edit in MatPaper", systemImage: "safari")
                        }
                    }
                }
                RunsSection(runs: runs)
                BroughtInSection(documents: documents)
            } else if error == nil {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .matReadableWidth()
        .navigationTitle(Text(verbatim: group?.name ?? ""))
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
        .task(id: group?.isBusy) {
            while group?.isBusy == true && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard !Task.isCancelled else { return }
                await load()
            }
        }
    }

    private func load() async {
        guard let api = store.api else { return }
        do {
            group = try await api.importGroup(id)
            runs = (try? await api.taskRuns(of: .importGroup, id)) ?? []
            documents = try? await api.importedDocuments(of: .importGroup, id)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct ExportTaskView: View {
    let store: PaperStore
    let board: TaskBoard
    let id: Int64
    @State private var task: ExportTask?
    @State private var runs: [TaskRun] = []
    @State private var error: String?

    var body: some View {
        List {
            if let error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
            if let task {
                TaskStatusSection(board: board, kind: .export, id: id, enabled: task.enabled, busy: task.isBusy, cron: task.cron,
                                  lastRun: task.lastRun, nextRun: task.nextRun, changed: load)
                if let backup = task.backup {
                    Section {
                        if let path = backup.targetPath { LabeledContent("Target folder", value: path) }
                        LabeledContent("Settings", value: backup.includeConfig == true ? String(localized: "Yes") : String(localized: "No"))
                        LabeledContent("Documents", value: backup.includeDocuments == true ? String(localized: "Yes") : String(localized: "No"))
                        if let retention = backup.retention { LabeledContent("Backups kept", value: "\(retention)") }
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
                        if let tags = export.tags, !tags.isEmpty { LabeledContent("Tags") { TagChips(tags: tags) } }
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
                if let url = store.connection.webPage("System/ExportTasks") {
                    Section {
                        Link(destination: url) {
                            Label("Edit in MatPaper", systemImage: "safari")
                        }
                    }
                }
                RunsSection(runs: runs)
            } else if error == nil {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .matReadableWidth()
        .navigationTitle(Text(verbatim: task?.name ?? ""))
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
        .task(id: task?.isBusy) {
            while task?.isBusy == true && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard !Task.isCancelled else { return }
                await load()
            }
        }
    }

    private func load() async {
        guard let api = store.api else { return }
        do {
            task = try await api.exportTask(id)
            runs = (try? await api.taskRuns(of: .export, id)) ?? []
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// A run with its log; a running one can be stopped.
struct TaskRunView: View {
    let store: PaperStore
    let id: Int64
    @State private var run: TaskRun?
    @State private var error: String?

    var body: some View {
        List {
            if let error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
            if let run {
                Section {
                    LabeledContent("Task", value: run.taskName ?? "–")
                    LabeledContent("Kind", value: TaskTexts.runKind(run.kind))
                    LabeledContent("State") {
                        Label(TaskTexts.stateName(run.state), systemImage: TaskTexts.stateSymbol(run.state))
                            .foregroundStyle(TaskTexts.stateColor(run.state))
                    }
                    if let started = run.started {
                        LabeledContent("Started", value: started.formatted(date: .abbreviated, time: .standard))
                    }
                    if let seconds = run.durationSeconds {
                        LabeledContent("Duration", value: TaskTexts.duration(seconds))
                    }
                    if let items = run.itemsProcessed {
                        LabeledContent("Documents", value: "\(items)")
                    }
                    if run.isRunning && store.me?.canWrite == true {
                        Button(role: .destructive) {
                            Task {
                                _ = try? await store.api?.cancelRun(id)
                                await load()
                            }
                        } label: {
                            Label("Stop", systemImage: "stop.fill")
                        }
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
        .matReadableWidth()
        .navigationTitle(Text(verbatim: run?.taskName ?? String(localized: "Run")))
        .navigationBarTitleDisplayMode(.inline)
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
        guard let api = store.api else { return }
        do {
            run = try await api.taskRun(id)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// The dry run of a rule: what it would pick up now, nothing changed.
struct ImportPreviewView: View {
    let store: PaperStore
    let id: Int64
    @State private var preview: ImportPreview?
    @State private var error: String?

    var body: some View {
        List {
            if let error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
            if let preview {
                if !preview.ok {
                    Label(preview.error ?? String(localized: "The source cannot be read."), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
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
                        Text("\(preview.total ?? 0) of the newest \(preview.scanned ?? 0) would come in now.")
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
        .matReadableWidth()
        .overlay {
            if preview?.ok == true && (preview?.items ?? []).isEmpty {
                ContentUnavailableView("Nothing new", systemImage: "checkmark.circle", description: Text("The rule would bring nothing in right now."))
            }
        }
        .navigationTitle(Text("Dry run"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do {
                guard let api = store.api else { return }
                preview = try await api.previewImport(id)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// The words of MatPaper's tasks (ThixPaper's `MatPaperTexts`).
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
        case "failed": return .red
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

    static func duration(_ seconds: Double) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))
    }
}
