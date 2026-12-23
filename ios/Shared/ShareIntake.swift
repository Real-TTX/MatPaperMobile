import Foundation
import Observation
import UIKit
import UniformTypeIdentifiers

/// Files shared from another app, on their way into an inbox: all of them go into the queue first, then they are sent one after the other. Whatever ends the
/// share sheet meanwhile – the person, iOS, too little memory –, what was not sent waits in the queue, and the app sends it.
@MainActor
@Observable
final class ShareIntake {
    /// The long side of a picture that has to be made a JPEG: iOS ends an extension that takes more than about 120 MB of memory.
    nonisolated static let maxSide = 3000

    private(set) var saved = 0
    private(set) var duplicates = 0
    /// Left to the app, which sends them.
    private(set) var queued = 0
    /// Not taken: they wait in the queue of the app for the person.
    private(set) var kept = 0
    /// A sentence for each file that could not be read or was not taken.
    private(set) var failures: [String] = []
    /// The file it is at.
    private(set) var current: String?
    /// Not all of them are in the queue yet.
    private(set) var isTaking = false

    /// In the queue; their turn has not come.
    private var waiting: [OutboxItem] = []
    private var isClosed = false

    /// How many files something became of.
    var handled: Int { saved + duplicates + queued + failures.count }

    /// Puts the files into the queue, in their order.
    func take(_ providers: [NSItemProvider], for connection: Connection, title: String?) async {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        isTaking = true
        defer {
            isTaking = false
            current = nil
            try? FileManager.default.removeItem(at: folder)
        }
        for provider in providers {
            guard let type = Self.type(of: provider) else { continue }
            let name = provider.suggestedName ?? String(localized: "Document")
            if let refusal = Self.refusal(of: type, by: connection) {
                failures.append("\(name): \(refusal)")
                continue
            }
            current = name
            do {
                let file = try await Self.file(of: provider, type: type, into: folder)
                let item = try Outbox.add(file: file, fileName: file.lastPathComponent, connectionID: connection.id, title: title, move: true, byShare: !isClosed)
                if isClosed {
                    queued += 1
                } else {
                    waiting.append(item)
                }
            } catch let error as OutboxError {
                failures.append("\(name): \(error.localizedDescription)")
            } catch {
                failures.append(UploadFile.problem(with: name, error))
            }
        }
    }

    /// Sends what `take` put into the queue; `send` says what became of an item (`.waiting`: nobody decided, the app tries again).
    func send(through connection: Connection, _ send: (OutboxItem) async -> Outbox.Outcome) async {
        while !waiting.isEmpty {
            let item = waiting.removeFirst()
            guard let begun = Outbox.begin(UploadAttempt(after: item), through: connection.id, byShare: true) else {
                // the app was quicker, or the list cannot be written: it stays in the queue
                queued += 1
                continue
            }
            current = begun.fileName
            let outcome = await send(begun)
            Outbox.finish(UploadAttempt(of: begun)) { outcome.write(into: &$0) }
            count(outcome, of: begun)
        }
        current = nil
    }

    /// The share sheet is gone: what is on its way may still arrive, the rest is the app's.
    func close() {
        isClosed = true
        let left = Set(waiting.map(\.id))
        guard !left.isEmpty else { return }
        queued += left.count
        waiting = []
        _ = try? Outbox.update { list in
            for index in list.indices where left.contains(list[index].id) { list[index].byShare = false }
        }
    }

    private func count(_ outcome: Outbox.Outcome, of item: OutboxItem) {
        switch outcome.state {
        case .done where outcome.result == "duplicate":
            duplicates += 1
        case .done:
            saved += 1
        case .failed,
             .waiting where outcome.needsSignIn:
            // one that waits for a sign-in does not go by itself: the reason is said as well
            kept += 1
            failures.append([item.fileName, outcome.message].compactMap { $0 }.joined(separator: ": "))
        case .waiting, .uploading:
            queued += 1
        }
    }

    // MARK: - the files

    /// A PDF, a picture, an XRechnung (XML) or a ZIP of them – what MatPaper takes.
    nonisolated static func type(of provider: NSItemProvider) -> UTType? {
        provider.registeredTypeIdentifiers.lazy.compactMap { UTType($0) }.first(where: UploadFile.isWanted)
    }

    /// Why a connection cannot take a file of this type (an archive for a library on a NAS): said before the upload, not after it. Of the others that shows only
    /// once the file is there.
    nonisolated static func refusal(of type: UTType, by connection: Connection) -> String? {
        type.conforms(to: .zip) ? UploadFile.refusal(of: "archive.zip", by: connection) : nil
    }

    /// The file of an item in `folder`, in a form MatPaper reads. The one handed over is gone after the callback, so it is moved there – never read into the
    /// memory as a whole.
    nonisolated static func file(of provider: NSItemProvider, type: UTType, into folder: URL) async throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let given = provider.suggestedName
        let taken: URL = try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { file, error in
                continuation.resume(with: Result {
                    guard let file else { throw error ?? CocoaError(.fileReadUnknown) }
                    let target = UploadFile.free(folder.appendingPathComponent(UploadFile.name(given, of: file, type: type)))
                    do {
                        try FileManager.default.moveItem(at: file, to: target)
                    } catch {
                        try FileManager.default.copyItem(at: file, to: target)
                    }
                    return target
                })
            }
        }
        if type.conforms(to: .image), !UploadFile.isPicture(taken), let made = try await drawn(provider, type, beside: taken) { return made }
        return try autoreleasepool { try UploadFile.readable(taken, maxSide: maxSide) }
    }

    /// Some apps hand over a picture and no file of it (the editor of a screenshot does): iOS writes something into the file then that nobody else can read.
    /// Nil: it is no picture either.
    nonisolated private static func drawn(_ provider: NSItemProvider, _ type: UTType, beside taken: URL) async throws -> URL? {
        try await withCheckedThrowingContinuation { continuation in
            provider.loadItem(forTypeIdentifier: type.identifier, options: nil) { item, _ in
                continuation.resume(with: Result {
                    guard let data = (item as? UIImage)?.jpegData(compressionQuality: 0.85) else { return nil }
                    let name = "\(UploadFile.title(of: taken.lastPathComponent)).jpg"
                    let made = UploadFile.free(taken.deletingLastPathComponent().appendingPathComponent(name))
                    try data.write(to: made)
                    return made
                })
            }
        }
    }
}
