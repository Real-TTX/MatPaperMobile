import Foundation

/// How long a NAS may take, in seconds. The SMB library waits for ever: for one that is switched off, for one that was left behind with its Wi-Fi.
struct Patience: Sendable {
    /// Until it let this iPhone in.
    var opening: TimeInterval = 10
    /// Until it answered, or a file went on (disks that sleep take a while to wake up).
    var answer: TimeInterval = 40
    /// Until it said goodbye.
    var closing: TimeInterval = 3
    /// The slowest line that still counts as one, in bytes a second.
    var slowest: Double = 50_000

    /// Until it answered to a file: that goes out in pieces as large as the NAS takes them, up to 8 MB, and nothing comes back before the whole piece is there.
    func answer(to bytes: Int) -> TimeInterval { answer + Double(min(bytes, 8 << 20)) / slowest }

    /// Does `work` and gives up when nothing came back for `seconds`; `work` calls what it is handed each time something did. A question to a NAS cannot be taken
    /// back, so giving up breaks the whole connection off: the call that waits ends with that.
    static func wait<T>(_ seconds: TimeInterval, giveUp: @escaping @Sendable () -> Void, _ work: (_ goesOn: @escaping () -> Void) async throws -> T) async throws -> T {
        let life = Life()
        let clock = Task.detached {
            while case let rest = seconds - life.quiet, rest > 0 { try await Task.sleep(for: .seconds(rest)) }
            giveUp()
        }
        defer { clock.cancel() }
        return try await work { life.sign() }
    }

    /// The last sign of life, noted on any thread.
    private final class Life: @unchecked Sendable {
        private let lock = NSLock()
        private var last = ContinuousClock.now

        func sign() { lock.withLock { last = .now } }

        /// For how long nothing came back.
        var quiet: TimeInterval {
            let passed = lock.withLock { last.duration(to: .now) }
            return TimeInterval(passed.components.seconds) + TimeInterval(passed.components.attoseconds) / 1e18
        }
    }
}

/// A share that does not wait for ever for its NAS.
final class PatientFiles: NASFiles, @unchecked Sendable {
    private let files: NASFiles
    private let patience: Patience

    init(_ files: NASFiles, _ patience: Patience) {
        self.files = files
        self.patience = patience
    }

    private func wait<T>(_ seconds: TimeInterval, _ work: (_ goesOn: @escaping () -> Void) async throws -> T) async throws -> T {
        try await Patience.wait(seconds, giveUp: { self.files.abort() }, work)
    }

    func connect(user: String, password: String, share: String) async throws {
        try await wait(patience.opening) { _ in try await files.connect(user: user, password: password, share: share) }
    }

    func disconnect() async { try? await wait(patience.closing) { _ in await files.disconnect() } }
    func abort() { files.abort() }
    func list(_ folder: String) async throws -> [NASShare.Entry] { try await wait(patience.answer) { _ in try await files.list(folder) } }
    func isFile(_ path: String) async throws -> Bool { try await wait(patience.answer) { _ in try await files.isFile(path) } }
    func isFolder(_ path: String) async throws -> Bool { try await wait(patience.answer) { _ in try await files.isFolder(path) } }
    func makeFolder(_ path: String) async throws { try await wait(patience.answer) { _ in try await files.makeFolder(path) } }
    func read(_ path: String) async throws -> Data { try await wait(patience.answer) { _ in try await files.read(path) } }

    func read(_ path: String, to file: URL, progress: (Double) -> Void) async throws {
        try await wait(patience.answer) { goesOn in
            try await files.read(path, to: file) { fraction in
                goesOn()
                progress(fraction)
            }
        }
    }

    func write(_ data: Data, to path: String) async throws {
        try await wait(patience.answer(to: data.count)) { _ in try await files.write(data, to: path) }
    }

    func write(_ file: FileHandle, to path: String, progress: (Double) -> Void) async throws {
        let start = try file.offset()
        let size = try file.seekToEnd() - start
        try file.seek(toOffset: start)
        try await wait(patience.answer(to: Int(size))) { goesOn in
            try await files.write(file, to: path) { fraction in
                goesOn()
                progress(fraction)
            }
        }
    }

    func rename(_ path: String, to target: String) async throws { try await wait(patience.answer) { _ in try await files.rename(path, to: target) } }
    func delete(_ path: String) async throws { try await wait(patience.answer) { _ in try await files.delete(path) } }
    func removeFolder(_ path: String) async throws { try await wait(patience.answer) { _ in try await files.removeFolder(path) } }
}
