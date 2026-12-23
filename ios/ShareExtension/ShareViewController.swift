import MatKit
import Observation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// "MatPaper" in the share sheet of every app: PDFs and pictures go into the inbox of a MatPaper. All of them are put into the app's queue first (the app
/// group, `ShareIntake`), then sent one after the other with the sheet open; what cannot go now (no network) and what is left when the sheet is closed waits
/// there, and the app sends it. What did not arrive is said here, and stays in the queue of the app.
final class ShareViewController: UIViewController {
    private var model: ShareModel?

    override func viewDidLoad() {
        super.viewDidLoad()
        PaperAPI.forgetKeptAnswers()
        let model = ShareModel(context: extensionContext)
        self.model = model
        let host = UIHostingController(rootView: ShareView(model: model).tint(MatTheme.paperGreenText))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }

    /// Closed, or swiped away while files are on their way.
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        model?.intake.close()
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
    let intake = ShareIntake()
    var connectionID: String?
    var title = ""
    var phase = Phase.ready

    init(context: NSExtensionContext?) {
        self.context = context
        providers = (context?.inputItems as? [NSExtensionItem])?.flatMap { $0.attachments ?? [] }.filter { ShareIntake.type(of: $0) != nil } ?? []
        connectionID = Connections.currentID.flatMap { id in connections.contains { $0.id == id } ? id : nil } ?? connections.first?.id
        if providers.count == 1, let name = providers.first?.suggestedName {
            title = UploadFile.title(of: name)
        }
        if connections.isEmpty {
            phase = .failed(String(localized: "Open MatPaper and set up a connection first."))
        } else if providers.isEmpty {
            phase = .failed(String(localized: "There is no PDF or picture to upload."))
        }
    }

    var takesTitle: Bool { providers.count == 1 && connectionID.map(ConnectionFeatures.takesTitle) == true }
    private var connection: Connection? { connections.first { $0.id == connectionID } }

    /// Why the chosen connection cannot take it.
    private func refusal(of provider: NSItemProvider) -> String? {
        guard let connection, let type = ShareIntake.type(of: provider) else { return nil }
        return ShareIntake.refusal(of: type, by: connection)
    }

    var refusal: String? { providers.lazy.compactMap { self.refusal(of: $0) }.first }
    var canUpload: Bool { connection != nil && providers.contains { refusal(of: $0) == nil } }

    func upload() async {
        guard let connection, phase == .ready else { return }
        phase = .uploading
        let title = takesTitle ? title : nil
        await Self.finishing("Files for the queue") { await self.intake.take(self.providers, for: connection, title: title) }
        await intake.send(through: connection) { item in
            await Self.finishing("A document for the inbox") { await self.send(item, through: connection) }
        }
        phase = .done
    }

    /// The system lets `work` come to its end when the sheet or the iPhone is closed meanwhile (an extension has no background tasks): nothing is cut in half on
    /// its way to a NAS.
    private static func finishing<T>(_ reason: String, _ work: () async -> T) async -> T {
        let done = DispatchSemaphore(value: 0)
        ProcessInfo.processInfo.performExpiringActivity(withReason: reason) { expired in
            // the time is over: called a second time, and the first call has to end too
            if expired { done.signal() } else { done.wait() }
        }
        defer { done.signal() }
        return await work()
    }

    /// One item now, in the foreground. What becomes of it: a lost connection leaves it waiting for the app.
    private func send(_ item: OutboxItem, through connection: Connection) async -> Outbox.Outcome {
        // its key cannot be read yet
        if Connections.isLocked(connection) { return Outbox.Outcome(state: .waiting) }
        if connection.isNAS { return await sendToLibrary(item, through: connection) }
        guard let account = Connections.account(connection) else {
            return Outbox.Outcome(state: .waiting, message: ErrorText.of(MatProblem.signedOut), needsSignIn: true)
        }
        let body: (url: URL, contentType: String)
        do {
            body = try Outbox.writeBody(of: item, sendTitle: ConnectionFeatures.takesTitle(connection.id))
        } catch {
            return Outbox.Outcome(state: .failed, message: OutboxError.from(error).localizedDescription)
        }

        do {
            let (data, response) = try await PaperAPI.session.upload(for: account.api.uploadRequest(contentType: body.contentType), fromFile: body.url)
            return Outbox.answer(response, data: data)
        } catch {
            return Outbox.Outcome(state: .waiting, message: ErrorText.of(error))
        }
    }

    /// Into `Eingang/` of a library on a NAS (with its sidecar); without the NAS now it waits for the app.
    private func sendToLibrary(_ item: OutboxItem, through connection: Connection) async -> Outbox.Outcome {
        guard let account = Connections.nas(connection) else {
            return Outbox.Outcome(state: .failed, message: String(localized: "This library is no longer connected."))
        }
        do {
            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
            _ = try await NASShare.with(account) { share in
                try await share.putIntoInbox(Outbox.file(of: item), name: item.fileName, title: item.title, recipient: item.recipient?.name, token: item.id, again: item.attempts > 1,
                                             generator: "MatPaper iOS \(version)")
            }
            return Outbox.Outcome(state: .done, result: "created")
        } catch {
            let failure = NASError.from(error), needsSignIn = failure.kind == .signIn
            return Outbox.Outcome(state: failure.isTransient || needsSignIn ? .waiting : .failed, message: failure.localizedDescription, needsSignIn: needsSignIn)
        }
    }

    func close() {
        context?.completeRequest(returningItems: nil)
    }

    func cancel() {
        context?.cancelRequest(withError: CocoaError(.userCancelled))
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
                        .foregroundStyle(MatTheme.errorText)
                case .ready:
                    Section {
                        Text("\(model.providers.count) files into the inbox")
                            .font(.headline)
                    }
                    if model.connections.count > 1 {
                        Section {
                            Picker("Library", selection: Binding(get: { model.connectionID ?? "" }, set: { model.connectionID = $0 })) {
                                ForEach(model.connections) { connection in
                                    Text(verbatim: connection.name).tag(connection.id)
                                }
                            }
                        }
                    }
                    if let refusal = model.refusal {
                        Section {
                            Label(refusal, systemImage: "exclamationmark.triangle")
                                .foregroundStyle(MatTheme.errorText)
                        }
                    }
                    if model.takesTitle && model.canUpload {
                        Section("Title") {
                            TextField("Title", text: $model.title)
                        }
                    }
                case .uploading:
                    Section {
                        ProgressView(value: Double(model.intake.handled), total: Double(max(model.providers.count, 1)))
                        if let current = model.intake.current {
                            Text(verbatim: current)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } footer: {
                        if model.intake.isTaking {
                            Text("Keep this open for a moment.")
                        } else {
                            Text("If you close this, the app sends the rest when you open it.")
                        }
                    }
                case .done:
                    Section {
                        if model.intake.saved > 0 {
                            Label("\(model.intake.saved) in the inbox", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(MatTheme.paperGreenText)
                        }
                        if model.intake.duplicates > 0 {
                            Label("\(model.intake.duplicates) were in MatPaper already", systemImage: "checkmark.circle")
                        }
                        if model.intake.queued > 0 {
                            Label("\(model.intake.queued) waiting – the app uploads them as soon as there is a connection.", systemImage: "clock")
                        }
                        // two files may have the same name
                        ForEach(Array(model.intake.failures.enumerated()), id: \.offset) { _, failure in
                            Label(failure, systemImage: "xmark.octagon")
                                .foregroundStyle(MatTheme.errorText)
                        }
                    } footer: {
                        if model.intake.kept > 0 {
                            Text("What was not taken stays in the app under “Scan”. Send it again there, or delete it.")
                        }
                    }
                }
            }
            .navigationTitle(Text(verbatim: "MatPaper"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if model.phase == .ready {
                        Button("Cancel") { model.cancel() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    switch model.phase {
                    case .ready:
                        Button("Upload") { Task { await model.upload() } }
                            .disabled(!model.canUpload)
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
