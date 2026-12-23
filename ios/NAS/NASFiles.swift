import Foundation
import SMBClient

/// What a library needs of a share, in paths of the share: SMB (`SMBConnection`), in the tests a share in the memory that fails where it is told to.
protocol NASFiles: AnyObject {
    func connect(user: String, password: String, share: String) async throws
    func disconnect() async
    /// Breaks the connection off at once, from any thread: whatever still waits for an answer ends with an error.
    func abort()
    func list(_ folder: String) async throws -> [NASShare.Entry]
    func isFile(_ path: String) async throws -> Bool
    func isFolder(_ path: String) async throws -> Bool
    func makeFolder(_ path: String) async throws
    func read(_ path: String) async throws -> Data
    func read(_ path: String, to file: URL, progress: (Double) -> Void) async throws
    /// Fails when there is a file of this name.
    func write(_ data: Data, to path: String) async throws
    func write(_ file: FileHandle, to path: String, progress: (Double) -> Void) async throws
    /// Fails when there is a file at `target`: SMB puts nothing in the place of another file.
    func rename(_ path: String, to target: String) async throws
    func delete(_ path: String) async throws
    /// Fails when something lies in it.
    func removeFolder(_ path: String) async throws
}

/// A share over SMB 2 (SMBClient). What it makes new has its umlauts in one piece (NFC); `NASShare` names it that way, so it finds it again.
final class SMBConnection: NASFiles {
    /// How much of a file is asked for at once, 1 MB: a NAS would send up to 8, and over a slow line nobody knew for a minute whether it still does.
    private static let piece: UInt32 = 1 << 20

    private let client: SMBClient

    init(host: String, port: Int) {
        client = SMBClient(host: host, port: port)
    }

    func connect(user: String, password: String, share: String) async throws {
        try await client.login(username: user, password: password)
        try await client.connectShare(share)
    }

    func disconnect() async {
        _ = try? await client.disconnectShare()
        _ = try? await client.logoff()
    }

    func abort() { client.session.disconnect() }

    func list(_ folder: String) async throws -> [NASShare.Entry] {
        try await client.listDirectory(path: folder)
            .map { NASShare.Entry(name: $0.name, isFolder: $0.isDirectory, size: Int64($0.size), modified: $0.lastWriteTime) }
    }

    func isFile(_ path: String) async throws -> Bool { try await client.existFile(path: path) }
    func isFolder(_ path: String) async throws -> Bool { try await client.existDirectory(path: path) }
    func makeFolder(_ path: String) async throws { try await client.createDirectory(path: path) }
    func read(_ path: String) async throws -> Data { try await client.download(path: path) }

    /// Not with the library's own download: that one ends the whole app when this iPhone has no space left.
    func read(_ path: String, to file: URL, progress: (Double) -> Void) async throws {
        let reader = client.fileReader(path: path)
        let size = try await reader.fileSize
        do {
            try Data().write(to: file)
            let copy = try FileHandle(forWritingTo: file)
            defer { try? copy.close() }
            var offset: UInt64 = 0
            while offset < size {
                let piece = try await reader.read(offset: offset, length: Self.piece)
                // somebody made it shorter meanwhile
                guard !piece.isEmpty else { break }
                try copy.write(contentsOf: piece)
                offset += UInt64(piece.count)
                progress(Double(offset) / Double(size))
            }
        } catch {
            // the NAS would keep it open
            try? await reader.close()
            throw error
        }
        try await reader.close()
    }

    func write(_ data: Data, to path: String) async throws { try await client.upload(content: data, path: path) }

    func write(_ file: FileHandle, to path: String, progress: (Double) -> Void) async throws {
        try await client.upload(fileHandle: file, path: path, progressHandler: progress)
    }

    func rename(_ path: String, to target: String) async throws { try await client.rename(from: path, to: target) }
    func delete(_ path: String) async throws { try await client.deleteFile(path: path) }

    /// As a file: a NAS refuses that for a folder that is not empty, at the very moment it should go. The library's own way for folders empties them first, with
    /// everything somebody else put there meanwhile.
    func removeFolder(_ path: String) async throws { try await client.deleteFile(path: path) }

    /// The names of the shares this account sees, without printers and what the NAS keeps for itself: asked before there is one to connect to.
    static func shares(host: String, port: Int, user: String, password: String) async throws -> [String] {
        let client = SMBClient(host: host, port: port)
        // refused, or kept out by iOS: it would go on waiting for the network
        defer { client.session.disconnect() }
        return try await Patience.wait(Patience().opening, giveUp: { client.session.disconnect() }) { _ in
            try await client.login(username: user, password: password)
            let shares = try await client.listShares()
            _ = try? await client.logoff()
            return shares.filter { $0.type.isDisjoint(with: [.printQueue, .device, .ipc, .special]) && !$0.name.hasSuffix("$") }.map(\.name)
        }
    }
}
