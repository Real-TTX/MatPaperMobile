import MatKit
import Observation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// "MatPaper" in the share sheet of every app: PDFs and pictures go into the inbox of a MatPaper. They are put into the app's queue first (the app
/// group) and sent at once with the sheet open; what cannot go now (no network) waits there, and the app sends it on its next start.
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let model = ShareModel(context: extensionContext)
        let host = UIHostingController(rootView: ShareView(model: model).tint(MatTheme.paperGreenText))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }
}

@MainActor
@Observable
final class ShareModel {
    enum Phase: Equatable {
        case ready
        case uploading
        case done
        case failed(String)
    }

    @ObservationIgnored let context: NSExtensionContext?
    @ObservationIgnored let connections = Connections.all()
    @ObservationIgnored let providers: [NSItemProvider]
    var connectionID: String?
    var title = ""
    var phase = Phase.ready
    var saved = 0
    var duplicates = 0
    var queued = 0
    var failures: [String] = []
    var current: String?

    init(context: NSExtensionContext?) {
        self.context = context
        providers = (context?.inputItems as? [NSExtensionItem])?.flatMap { $0.attachments ?? [] }.filter { Self.type(of: $0) != nil } ?? []
        connectionID = Connections.currentID.flatMap { id in connections.contains { $0.id == id } ? id : nil } ?? connections.first?.id
        if providers.count == 1, let name = providers.first?.suggestedName {
            title = (name as NSString).deletingPathExtension
        }
        if connections.isEmpty {
            phase = .failed(String(localized: "Open MatPaper and connect it to your MatPaper first."))
        } else if providers.isEmpty {
            phase = .failed(String(localized: "There is no PDF or picture to upload."))
        }
    }

    var takesTitle: Bool { providers.count == 1 && connectionID.map(ConnectionFeatures.takesTitle) == true }

    func upload() async {
        guard let connectionID, let connection = connections.first(where: { $0.id == connectionID }) else { return }
        phase = .uploading
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        for provider in providers {
            guard let type = Self.type(of: provider) else { continue }
            do {
                let file = try await Self.copy(provider, type: type, into: folder)
                current = file.lastPathComponent
                let item = try Outbox.add(file: file, fileName: file.lastPathComponent, connectionID: connectionID,
                                          title: takesTitle ? title : nil, move: true)
                Outbox.set(item.id) {
                    $0.state = .uploading
                    $0.byShare = true
                    $0.handedAt = Date()
                    $0.attempts += 1
                }
                await send(item, connection: connection)
            } catch {
                failures.append(error.localizedDescription)
            }
        }

        current = nil
        phase = .done
    }

    /// One item now, in the foreground; a lost connection leaves it waiting for the app.
    private func send(_ item: OutboxItem, connection: Connection) async {
        if connection.isNAS {
            await sendToLibrary(item, connection: connection)
            return
        }
        guard let account = Connections.account(connection) else {
            failures.append(String(localized: "Sign in to this MatPaper again in the app."))
            Outbox.set(item.id) { $0.state = .failed; $0.message = String(localized: "Sign in to this MatPaper again.") }
            return
        }

        do {
            let body = try Outbox.writeBody(of: item, sendTitle: ConnectionFeatures.takesTitle(connection.id))
            let (data, response) = try await PaperAPI.session.upload(for: account.api.uploadRequest(contentType: body.contentType), fromFile: body.url)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if let outcome = Outbox.outcome(status: status, data: data) {
                Outbox.set(item.id) {
                    $0.state = outcome.state
                    $0.result = outcome.result
                    $0.documentID = outcome.documentID
                    $0.message = outcome.message
                    $0.byShare = false
                }
                switch outcome.state {
                case .done where outcome.result == "duplicate": duplicates += 1
                case .done: saved += 1
                default: failures.append("\(item.fileName): \(outcome.message ?? "")")
                }
            } else {
                waitForApp(item, message: MatAPIError.from(status: status, data: data).message)
            }
        } catch {
            waitForApp(item, message: error.localizedDescription)
        }
    }

    /// Into `Eingang/` of a library on a NAS (with its sidecar); without the NAS now it waits for the app.
    private func sendToLibrary(_ item: OutboxItem, connection: Connection) async {
        guard let account = Connections.nas(connection) else {
            failures.append(String(localized: "This library is no longer connected."))
            return
        }
        do {
            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
            _ = try await NASShare.with(account) { share in
                try await share.putIntoInbox(Outbox.file(of: item), name: item.fileName, title: item.title, generator: "MatPaper iOS \(version)")
            }
            Outbox.set(item.id) {
                $0.state = .done
                $0.result = "created"
                $0.byShare = false
            }
            Outbox.removeFiles(of: item)
            saved += 1
        } catch {
            let failure = NASError.from(error)
            if failure.isTransient {
                waitForApp(item, message: failure.localizedDescription)
            } else {
                Outbox.set(item.id) {
                    $0.state = .failed
                    $0.message = failure.localizedDescription
                    $0.byShare = false
                }
                failures.append("\(item.fileName): \(failure.localizedDescription)")
            }
        }
    }

    private func waitForApp(_ item: OutboxItem, message: String) {
        Outbox.set(item.id) {
            $0.state = .waiting
            $0.message = message
            $0.byShare = false
        }
        queued += 1
    }

    func close() {
        context?.completeRequest(returningItems: nil)
    }

    func cancel() {
        context?.cancelRequest(withError: CocoaError(.userCancelled))
    }

    /// A PDF, a picture, an XRechnung (XML) or a ZIP of them – what MatPaper takes.
    nonisolated static func type(of provider: NSItemProvider) -> UTType? {
        for identifier in provider.registeredTypeIdentifiers {
            if let type = UTType(identifier), type.conforms(to: .pdf) || type.conforms(to: .image) || type.conforms(to: .xml) || type.conforms(to: .zip) {
                return type
            }
        }
        return nil
    }

    /// The file of an item copied into `folder` (the one handed over is gone after the callback); a picture that is no JPEG or PNG (HEIC) becomes a JPEG.
    nonisolated static func copy(_ provider: NSItemProvider, type: UTType, into folder: URL) async throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let ext = type.preferredFilenameExtension ?? "pdf"
        let base = provider.suggestedName.map { ($0 as NSString).deletingPathExtension } ?? "Document"
        let data: Data = try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, error in
                if let data {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(throwing: error ?? CocoaError(.fileReadUnknown))
                }
            }
        }

        if type.conforms(to: .image) && !type.conforms(to: .jpeg) && !type.conforms(to: .png), let jpeg = UIImage(data: data)?.jpegData(compressionQuality: 0.85) {
            let target = unique(folder.appendingPathComponent(base).appendingPathExtension("jpg"))
            try jpeg.write(to: target)
            return target
        }
        let target = unique(folder.appendingPathComponent(base).appendingPathExtension(ext))
        try data.write(to: target)
        return target
    }

    nonisolated static func unique(_ url: URL) -> URL {
        guard FileManager.default.fileExists(atPath: url.path) else { return url }
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        var number = 2
        while true {
            let candidate = url.deletingLastPathComponent().appendingPathComponent("\(base)-\(number)").appendingPathExtension(ext)
            if !FileManager.default.fileExists(atPath: candidate.path) { return candidate }
            number += 1
        }
    }
}

struct ShareView: View {
    @State var model: ShareModel

    var body: some View {
        NavigationStack {
            Form {
                switch model.phase {
                case .failed(let message):
                    Label(message, systemImage: "exclamationmark.triangle")
                case .ready:
                    Section {
                        Text("\(model.providers.count) files into the inbox")
                            .font(.headline)
                    }
                    if model.connections.count > 1 {
                        Section {
                            Picker("MatPaper", selection: Binding(get: { model.connectionID ?? "" }, set: { model.connectionID = $0 })) {
                                ForEach(model.connections) { connection in
                                    Text(verbatim: connection.name).tag(connection.id)
                                }
                            }
                        }
                    }
                    if model.takesTitle {
                        Section("Title") {
                            TextField("Title", text: $model.title)
                        }
                    }
                case .uploading:
                    Section {
                        ProgressView(value: Double(model.saved + model.duplicates + model.queued + model.failures.count),
                                     total: Double(max(model.providers.count, 1)))
                        if let current = model.current {
                            Text(verbatim: current)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } footer: {
                        Text("Keep this open until everything is uploaded.")
                    }
                case .done:
                    Section {
                        if model.saved > 0 {
                            Label("\(model.saved) in the inbox", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(MatTheme.paperGreenText)
                        }
                        if model.duplicates > 0 {
                            Label("\(model.duplicates) were in MatPaper already", systemImage: "checkmark.circle")
                        }
                        if model.queued > 0 {
                            Label("\(model.queued) wait in the queue: the app sends them once MatPaper is reachable.", systemImage: "clock")
                        }
                        ForEach(model.failures, id: \.self) { failure in
                            Label(failure, systemImage: "xmark.octagon")
                                .foregroundStyle(.red)
                        }
                    }
                }
            }
            .navigationTitle(Text(verbatim: "MatPaper"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if model.phase != .done && model.phase != .uploading {
                        Button("Cancel") { model.cancel() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    switch model.phase {
                    case .ready:
                        Button("Upload") { Task { await model.upload() } }
                    case .done, .failed:
                        Button("Done") { model.close() }
                    default:
                        EmptyView()
                    }
                }
            }
        }
    }
}
