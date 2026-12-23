import SMBClient
import XCTest
@testable import MatPaper

/// A share in the memory, as strict as SMB: nothing takes the place of another file, nothing lies in a folder that is not there. Single steps of it fail where
/// a test says so – a connection may break off after every one of them –, or get no answer until the test goes on or somebody breaks the connection off.
final class FakeShare: NASFiles, @unchecked Sendable {
    enum Step { case connect, list, look, read, write, rename, delete }

    private(set) var files: [String: Data] = [:]
    private(set) var folders: Set<String> = []
    /// When a file was changed: a computer says so to the fraction of a second.
    private(set) var dates: [String: Date] = [:]
    private(set) var isConnected = false
    /// How often somebody signed in, and what was read, in order.
    private(set) var connects = 0
    private(set) var reads: [String] = []
    private var refusals: [(step: Step, isMeant: (String) -> Bool, times: Int, kind: NASError.Kind)] = []
    private var halt: (step: Step, isMeant: (String) -> Bool, reached: XCTestExpectation)?
    /// A file comes in this many pieces, each after `pause` seconds.
    var pieces: (count: Int, pause: TimeInterval)?
    /// How long a file takes on its way here, in seconds.
    var writing: TimeInterval = 0

    private let lock = NSLock()
    private var halted: CheckedContinuation<Void, Never>?

    /// The next `times` steps of this kind whose path is meant fail.
    func refuse(_ step: Step, times: Int = .max, _ kind: NASError.Kind = .unreachable, _ isMeant: @escaping (String) -> Bool = { _ in true }) {
        refusals.append((step, isMeant, times, kind))
    }

    func work() { refusals = [] }

    /// The next step of this kind whose path is meant waits for `goOn` before it does anything: time for something else to happen.
    func stop(_ step: Step, reached: XCTestExpectation, _ isMeant: @escaping (String) -> Bool = { _ in true }) {
        halt = (step, isMeant, reached)
    }

    func goOn() {
        let halted = lock.withLock { () -> CheckedContinuation<Void, Never>? in
            defer { self.halted = nil }
            return self.halted
        }
        halted?.resume()
    }

    func abort() {
        isConnected = false
        goOn()
    }

    private func check(_ step: Step, _ path: String) async throws {
        if let halt, halt.step == step, halt.isMeant(path) {
            self.halt = nil
            // a NAS answers in its own time, also when nobody waits for the answer any more
            await withCheckedContinuation { waiting in
                lock.withLock { halted = waiting }
                halt.reached.fulfill()
            }
        }
        // what the SMB library says about a connection that is gone
        guard isConnected else { throw ConnectionError.disconnected }
        guard let index = refusals.firstIndex(where: { $0.step == step && $0.times > 0 && $0.isMeant(path) }) else { return }
        refusals[index].times -= 1
        throw NASError(kind: refusals[index].kind, detail: "\(step) \(path)")
    }

    private var missing: NASError { NASError(kind: .notFound, detail: "") }

    private func place(_ data: Data, _ path: String, _ date: Date = Date()) throws {
        guard folders.contains((path as NSString).deletingLastPathComponent) else { throw missing }
        guard files[path] == nil else { throw NASError(kind: .other, detail: "there already: \(path)") }
        files[path] = data
        dates[path] = date
    }

    /// Puts a file there as a computer would, its folders with it.
    func put(_ text: String, _ path: String, at date: Date = Date()) {
        var folder = (path as NSString).deletingLastPathComponent
        while !folder.isEmpty {
            folders.insert(folder)
            folder = (folder as NSString).deletingLastPathComponent
        }
        files[path] = Data(text.utf8)
        dates[path] = date
    }

    func text(_ path: String) -> String? { files[path].map { String(decoding: $0, as: UTF8.self) } }

    func forgetReads() { reads = [] }

    func connect(user: String, password: String, share: String) async throws {
        connects += 1
        isConnected = true
        do {
            try await check(.connect, share)
        } catch {
            isConnected = false
            throw error
        }
    }

    func disconnect() async { isConnected = false }

    func list(_ folder: String) async throws -> [NASShare.Entry] {
        try await check(.list, folder)
        guard folders.contains(folder) else { throw missing }
        func isInside(_ path: String) -> Bool { (path as NSString).deletingLastPathComponent == folder }
        return folders.filter(isInside).map { NASShare.Entry(name: ($0 as NSString).lastPathComponent, isFolder: true, size: 0, modified: Date()) }
            + files.filter { isInside($0.key) }
                .map { NASShare.Entry(name: ($0.key as NSString).lastPathComponent, isFolder: false, size: Int64($0.value.count), modified: dates[$0.key] ?? Date()) }
    }

    func isFile(_ path: String) async throws -> Bool {
        try await check(.look, path)
        return files[path] != nil
    }

    func isFolder(_ path: String) async throws -> Bool { folders.contains(path) }
    func makeFolder(_ path: String) async throws { folders.insert(path) }

    /// As a NAS does it: only an empty one goes.
    func removeFolder(_ path: String) async throws {
        try await check(.delete, path)
        guard folders.contains(path) else { throw missing }
        guard !folders.contains(where: { $0.hasPrefix(path + "/") }), !files.keys.contains(where: { $0.hasPrefix(path + "/") }) else {
            throw NASError(kind: .other, detail: "not empty: \(path)")
        }
        folders.remove(path)
    }

    func read(_ path: String) async throws -> Data {
        reads.append(path)
        try await check(.read, path)
        guard let data = files[path] else { throw missing }
        return data
    }

    func read(_ path: String, to file: URL, progress: (Double) -> Void) async throws {
        let data = try await read(path)
        for piece in 0..<(pieces?.count ?? 0) {
            try await Task.sleep(for: .seconds(pieces!.pause))
            guard isConnected else { throw ConnectionError.disconnected }
            progress(Double(piece + 1) / Double(pieces!.count))
        }
        try data.write(to: file)
    }

    func write(_ data: Data, to path: String) async throws {
        try await arrive(path)
        try place(data, path)
    }

    func write(_ file: FileHandle, to path: String, progress: (Double) -> Void) async throws {
        try await arrive(path)
        try place(try file.readToEnd() ?? Data(), path)
        progress(1)
    }

    private func arrive(_ path: String) async throws {
        try await check(.write, path)
        guard writing > 0 else { return }
        try await Task.sleep(for: .seconds(writing))
        guard isConnected else { throw ConnectionError.disconnected }
    }

    func rename(_ path: String, to target: String) async throws {
        try await check(.rename, target)
        guard let data = files[path] else { throw missing }
        try place(data, target, dates[path] ?? Date())
        files[path] = nil
        dates[path] = nil
    }

    func delete(_ path: String) async throws {
        try await check(.delete, path)
        guard files.removeValue(forKey: path) != nil else { throw missing }
        dates[path] = nil
    }
}
