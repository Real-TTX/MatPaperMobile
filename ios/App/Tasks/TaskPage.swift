import Foundation
import MatKit

/// What MatPaper runs by itself: a rule, a group of them, an export.
protocol PaperTask: Sendable {
    static var kind: TaskKind { get }
    /// It waits for its turn, or runs.
    var isBusy: Bool { get }
    static func ask(_ api: PaperAPI, _ id: Int64) async throws -> Self
}

extension ImportRule: PaperTask {
    static let kind = TaskKind.import
    static func ask(_ api: PaperAPI, _ id: Int64) async throws -> ImportRule { try await api.importRule(id) }
}

extension ImportGroup: PaperTask {
    static let kind = TaskKind.importGroup
    static func ask(_ api: PaperAPI, _ id: Int64) async throws -> ImportGroup { try await api.importGroup(id) }
}

extension ExportTask: PaperTask {
    static let kind = TaskKind.export
    static func ask(_ api: PaperAPI, _ id: Int64) async throws -> ExportTask { try await api.exportTask(id) }
}

/// The page of a task: the task, its latest runs, what an import brought in.
@MainActor
@Observable
final class TaskPage<Item: PaperTask> {
    private let store: PaperStore
    private let pause: Duration
    let id: Int64
    private(set) var item: Item?
    private(set) var runs: [TaskRun] = []
    private(set) var documents: ImportedDocuments?
    private(set) var error: String?

    init(store: PaperStore, id: Int64, pause: Duration = .seconds(3)) {
        self.store = store
        self.id = id
        self.pause = pause
    }

    /// Everything of the page, taken over together: the end of a run ends the task that asks for it (`follow`) – runs and documents asked for only then would
    /// never come. What cannot be had now stays as it was.
    func load() async {
        do {
            guard let api = store.api else { throw MatProblem.signedOut }
            let item = try await Item.ask(api, id)
            // after the task: a run that is over is in them
            async let runs = api.taskRuns(of: Item.kind, id)
            async let documents = Item.kind == .export ? nil : api.importedDocuments(of: Item.kind, id)
            let (newRuns, newDocuments) = (try? await runs, try? await documents)
            guard !Task.isCancelled else { return }
            self.item = item
            self.runs = newRuns ?? self.runs
            self.documents = newDocuments ?? self.documents
            error = nil
        } catch {
            store.noticeSignOut(error)
            // nil: the page was left
            if let text = ErrorText.of(error) { self.error = text }
        }
    }

    /// While the task waits or runs: asks for the end of it.
    func follow() async {
        while item?.isBusy == true {
            guard (try? await Task.sleep(for: pause)) != nil else { return }
            await load()
        }
    }
}
