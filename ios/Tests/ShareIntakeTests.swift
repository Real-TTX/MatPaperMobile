import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import MatPaper

/// Files of the share sheet on their way into the queue: all of them are in it before the first is sent.
@MainActor
final class ShareIntakeTests: XCTestCase {
    private var folder: URL!
    private let connection = Connection(id: "share-\(UUID().uuidString)", name: "MatPaper", server: "https://paper.test", accountName: nil)

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("shared-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        for item in Outbox.items() where item.connectionID == connection.id { Outbox.remove(item.id) }
        try FileManager.default.removeItem(at: folder)
    }

    /// In the order they came.
    private var queue: [OutboxItem] { Outbox.items().filter { $0.connectionID == connection.id } }

    /// A file as Files hands it over: its name is that of the file.
    private func provider(_ name: String, _ text: String = "%PDF", _ type: UTType = .pdf) throws -> NSItemProvider {
        let file = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: file)
        let provider = NSItemProvider()
        provider.registerFileRepresentation(forTypeIdentifier: type.identifier, fileOptions: [], visibility: .all) { done in
            done(file, false, nil)
            return nil
        }
        return provider
    }

    private let arrived = Outbox.Outcome(state: .done, result: "created", documentID: 7)

    func testEveryFileIsInTheQueueBeforeTheFirstIsSent() async throws {
        let intake = ShareIntake()
        let names = ["a.pdf", "b.pdf", "c.pdf"]
        await intake.take(try names.map { try provider($0) }, for: connection, title: nil)
        XCTAssertEqual(queue.map(\.fileName), names)
        XCTAssertTrue(queue.allSatisfy { $0.byShare && $0.state == .waiting }, "the app leaves them to the share sheet")
        XCTAssertFalse(intake.isTaking)

        var sent: [String] = []
        await intake.send(through: connection) { item in
            sent.append(item.fileName)
            XCTAssertEqual(Set(queue.map(\.fileName)), Set(names))
            XCTAssertEqual(queue.first { $0.id == item.id }?.state, .uploading)
            XCTAssertTrue(FileManager.default.fileExists(atPath: Outbox.file(of: item).path))
            return item.fileName == "b.pdf" ? Outbox.Outcome(state: .done, result: "duplicate", documentID: 3) : arrived
        }
        XCTAssertEqual(sent, names)
        XCTAssertEqual([intake.saved, intake.duplicates, intake.queued, intake.kept, intake.handled], [2, 1, 0, 0, 3])
        XCTAssertTrue(queue.allSatisfy { $0.state == .done })
    }

    /// Swiped away while the first file is on its way: that one may still arrive, the others are the app's at once.
    func testWhatIsLeftWhenTheSheetClosesIsTheApps() async throws {
        let intake = ShareIntake()
        await intake.take(try ["a.pdf", "b.pdf", "c.pdf"].map { try provider($0) }, for: connection, title: nil)
        var sent = 0
        await intake.send(through: connection) { _ in
            sent += 1
            intake.close()
            XCTAssertEqual(queue.map(\.byShare), [true, false, false])
            return arrived
        }
        XCTAssertEqual(sent, 1)
        XCTAssertEqual(queue.map(\.state), [.done, .waiting, .waiting])
        XCTAssertEqual(queue.map(\.attempts), [1, 0, 0])
        XCTAssertEqual([intake.saved, intake.queued], [1, 2])

        // closed even before the last file was in the queue
        await intake.take([try provider("d.pdf")], for: connection, title: nil)
        XCTAssertEqual(queue.last?.fileName, "d.pdf")
        XCTAssertEqual(queue.last?.byShare, false)
        await intake.send(through: connection) { _ in
            XCTFail("the sheet is closed")
            return arrived
        }
    }

    func testWhatDoesNotArriveStaysInTheQueue() async throws {
        let intake = ShareIntake()
        await intake.take(try ["a.pdf", "b.pdf"].map { try provider($0) }, for: connection, title: nil)
        await intake.send(through: connection) { item in
            item.fileName == "a.pdf" ? Outbox.Outcome(state: .waiting, message: "No network.") : Outbox.Outcome(state: .failed, message: "Not a PDF.")
        }
        XCTAssertEqual(queue.map(\.state), [.waiting, .failed])
        XCTAssertEqual(queue.map(\.message), ["No network.", "Not a PDF."])
        XCTAssertEqual(queue.map(\.byShare), [false, false], "the app takes over at once")
        XCTAssertTrue(queue.allSatisfy { FileManager.default.fileExists(atPath: Outbox.file(of: $0).path) })
        XCTAssertEqual([intake.queued, intake.kept], [1, 1])
        XCTAssertEqual(intake.failures, ["b.pdf: Not a PDF."])
    }

    /// A file that waits for a sign-in does not go by itself: the sheet says what to do instead of "as soon as there is a connection".
    func testASignedOutIPhoneIsSaidInTheSheet() async throws {
        let intake = ShareIntake()
        await intake.take([try provider("a.pdf")], for: connection, title: nil)
        await intake.send(through: connection) { _ in Outbox.Outcome(state: .waiting, message: "Connect it again.", needsSignIn: true) }
        XCTAssertEqual(queue.map(\.state), [.waiting])
        XCTAssertEqual(queue.first?.needsSignIn, true)
        XCTAssertEqual([intake.queued, intake.kept], [0, 1])
        XCTAssertEqual(intake.failures, ["a.pdf: Connect it again."])
    }

    /// The app took one over meanwhile (the sheet was open for long): it is not sent twice.
    func testWhatTheAppBeganIsLeftToIt() async throws {
        let intake = ShareIntake()
        await intake.take([try provider("a.pdf")], for: connection, title: nil)
        let item = try XCTUnwrap(queue.first)
        XCTAssertNotNil(Outbox.begin(UploadAttempt(after: item), through: nil))
        await intake.send(through: connection) { _ in
            XCTFail("the app sends it")
            return arrived
        }
        XCTAssertEqual(intake.queued, 1)
    }

    func testAFileThatCannotBeReadIsNamed() async throws {
        let broken = NSItemProvider()
        broken.suggestedName = "Weg.pdf"
        broken.registerFileRepresentation(forTypeIdentifier: UTType.pdf.identifier, fileOptions: [], visibility: .all) { done in
            done(nil, false, CocoaError(.fileNoSuchFile))
            return nil
        }
        let intake = ShareIntake()
        await intake.take([broken, try provider("a.pdf")], for: connection, title: "Ein Brief")
        XCTAssertEqual(queue.map(\.fileName), ["a.pdf"])
        XCTAssertEqual(queue.first?.title, "Ein Brief")
        XCTAssertEqual(intake.failures.count, 1)
        XCTAssertEqual(intake.failures.first?.contains("Weg.pdf"), true)

        let library = Connection(id: connection.id, kind: .nas, name: "Ablage", server: "", accountName: nil, host: "nas.test", share: "Daten", folder: "", user: "")
        let refusing = ShareIntake()
        await refusing.take([try provider("Belege.zip", "PK", .zip)], for: library, title: nil)
        XCTAssertEqual(refusing.failures.count, 1)
        XCTAssertEqual(queue.count, 1, "said before anything is sent")
    }

    /// What the camera of an iPhone makes, as the Photos app hands it over.
    func testAPhotoGoesAsAJPEGOfBearableSize() async throws {
        let photo = try TestPicture.write(to: folder.appendingPathComponent("IMG_0001.HEIC"), TestPicture.foreign, CGSize(width: 4_000, height: 1_000))
        let provider = NSItemProvider()
        provider.suggestedName = "IMG_0001"
        provider.registerFileRepresentation(forTypeIdentifier: TestPicture.foreign.identifier, fileOptions: [], visibility: .all) { done in
            done(photo, false, nil)
            return nil
        }
        let intake = ShareIntake()
        await intake.take([provider], for: connection, title: nil)
        let item = try XCTUnwrap(queue.first)
        XCTAssertEqual(item.fileName, "IMG_0001.jpg")
        XCTAssertEqual(item.contentType, "image/jpeg")
        let made = try TestPicture.read(Outbox.file(of: item))
        XCTAssertEqual(made.type, UTType.jpeg.identifier)
        XCTAssertEqual([made.width, made.height], [3_000, 750])
        XCTAssertTrue(FileManager.default.fileExists(atPath: photo.path), "the other app keeps its own")
    }

    /// The editor of a screenshot hands over the picture itself: its "file" is something only iOS can read.
    func testAPictureWithoutAFileGoesAsAJPEG() async throws {
        let provider = NSItemProvider(item: TestPicture.image(), typeIdentifier: UTType.image.identifier)
        provider.suggestedName = "Kontoauszug 12.2026"
        let intake = ShareIntake()
        await intake.take([provider], for: connection, title: nil)
        let item = try XCTUnwrap(queue.first)
        XCTAssertEqual(item.fileName, "Kontoauszug 12.2026.jpg")
        let made = try TestPicture.read(Outbox.file(of: item))
        XCTAssertEqual(made.type, UTType.jpeg.identifier)
        XCTAssertEqual([made.width, made.height], [60, 40])
    }
}
