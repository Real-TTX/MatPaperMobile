import Foundation
import MatKit

/// The lists of the tab Tasks, asked again while something runs.
@MainActor
@Observable
final class TaskBoard {
    let store: PaperStore
    private(set) var rules: [ImportRule] = []
    private(set) var groups: [ImportGroup] = []
    private(set) var exports: [ExportTask] = []
    /// The history with the filter chosen (`historyState`), page by page.
    private(set) var runs: [TaskRun] = []
    private(set) var runsTotal = 0
    /// The tasks were read, and the runs of the filter chosen: only then "nothing there" is true.
    private(set) var isLoaded = false
    private(set) var areRunsLoaded = false
    /// Why the lists could not be read.
    private(set) var error: String?
    /// The same of the history: of its first page, and once that is here of the next one.
    private(set) var runsError: String?
    /// What a button could not do. A refresh, which follows every one of them, leaves it: the person has to read it.
    var actionError: String?
    /// A button is at work: no second one meanwhile.
    private(set) var isActing = false
    /// Which runs the history shows; nil: all of them.
    var historyState: String? {
        didSet {
            guard historyState != oldValue else { return }
            // the ones of the last choice are no answer to this one
            runs = []
            runsTotal = 0
            areRunsLoaded = false
            runsError = nil
            round += 1
        }
    }
    private var runsPage = 1
    /// Counts the questions for the history: the answer to an earlier one comes too late.
    @ObservationIgnored private var round = 0
    @ObservationIgnored private var isLoadingMore = false

    init(store: PaperStore) {
        self.store = store
    }

    var canWrite: Bool { store.me?.canWrite ?? false }

    var somethingRuns: Bool {
        rules.contains(where: \.isBusy) || groups.contains(where: \.isBusy) || exports.contains(where: \.isBusy) || runs.contains(where: \.isRunning)
    }

    var importState: ListState { state(rules.count + groups.count, isLoaded, error) }
    var exportState: ListState { state(exports.count, isLoaded, error) }
    var historyListState: ListState { state(runs.count, areRunsLoaded, runsError) }

    private func state(_ count: Int, _ isKnown: Bool, _ failure: String?) -> ListState {
        if count > 0 { return .filled }
        if isKnown { return .empty }
        if store.isSignedOut { return .signedOut }
        return failure.map(ListState.failed) ?? .loading
    }

    /// `quiet`: nobody asked for it, so a failure is only said while there is nothing to see yet, and the history stays as far as somebody has scrolled. While its
    /// next page is on the way the history waits for the next refresh: anew, it would make that page one that nobody asks for again.
    func reload(quiet: Bool = false) async {
        let leavesRuns = quiet && isLoadingMore
        // somebody tries again: the reason goes, it loads
        if !isLoaded { error = nil }
        if !areRunsLoaded { runsError = nil }
        if !leavesRuns { round += 1 }
        let mine = round
        do {
            guard let api = store.api else { throw MatProblem.signedOut }
            async let rules = api.importRules()
            async let groups = api.importGroups()
            async let exports = api.exportTasks()
            async let runs = leavesRuns ? nil : api.history(state: historyState, page: 1)
            let (r, g, e, h) = try await (rules, groups, exports, runs)
            self.rules = r
            self.groups = g.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            self.exports = e
            isLoaded = true
            error = nil
            if mine == round, let h {
                // the next page did not come: that stays true, and with it the button that asks for it once more
                let failure = quiet && areRunsLoaded ? runsError : nil
                if !(quiet && renew(with: h)) { take(h) }
                if self.runs.count < runsTotal { runsError = failure }
            }
        } catch {
            store.noticeSignOut(error)
            // nil: the tab was left before MatPaper answered, the next visit asks again
            guard let text = ErrorText.of(error) else { return }
            if !quiet || !isLoaded { self.error = text }
            if mine == round, !areRunsLoaded { runsError = text }
        }
    }

    /// The history alone: another filter was chosen.
    func reloadRuns() async {
        runsError = nil
        round += 1
        let mine = round
        do {
            guard let api = store.api else { throw MatProblem.signedOut }
            let page = try await api.history(state: historyState, page: 1)
            if mine == round { take(page) }
        } catch {
            store.noticeSignOut(error)
            if mine == round, let text = ErrorText.of(error) { runsError = text }
        }
    }

    /// The first page anew in front of the further ones that are here. False: they do not fit behind it any more (runs were deleted, one has left the filter chosen),
    /// or one of them still ran and would stay as it was.
    private func renew(with page: TaskRunPage) -> Bool {
        guard runsPage > 1 else { return false }
        let before = Set(runs.map(\.id)), first = Set(page.items.map(\.id))
        let rest = runs.filter { !first.contains($0.id) }
        guard first.subtracting(before).count == page.total - runsTotal, !rest.contains(where: \.isRunning) else { return false }
        runs = page.items + rest
        runsTotal = page.total
        runsError = nil
        return true
    }

    private func take(_ page: TaskRunPage) {
        runs = page.items
        runsTotal = page.total
        runsPage = 1
        areRunsLoaded = true
        runsError = nil
    }

    /// The page behind the ones that are here. The end of the list asks for it once, when it comes in sight: a page that no longer fits when it arrives – the
    /// history was read anew meanwhile – is asked for again here, for the end of the list stays where it is.
    func loadMoreRuns() async {
        guard !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        for _ in 1...3 {
            guard areRunsLoaded, runs.count < runsTotal else { return }
            runsError = nil
            let (mine, next) = (round, runsPage + 1)
            var isInTime: Bool { mine == round && next == runsPage + 1 }
            do {
                guard let api = store.api else { throw MatProblem.signedOut }
                let page = try await api.history(state: historyState, page: next)
                guard isInTime else { continue }
                runsPage = next
                let known = Set(runs.map(\.id))
                runs += page.items.filter { !known.contains($0.id) }
                return
            } catch {
                store.noticeSignOut(error)
                guard isInTime else { continue }
                runsError = ErrorText.of(error)
                return
            }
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
        guard !isActing else { return }
        isActing = true
        defer { isActing = false }
        actionError = nil
        do {
            guard let api = store.api else { throw MatProblem.signedOut }
            try await action(api)
        } catch {
            store.noticeSignOut(error)
            actionError = ErrorText.of(error)
        }
        await reload(quiet: true)
    }
}
