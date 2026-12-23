import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import MatPaper

/// Files chosen or shared, on their way into the queue: nothing goes where nobody can read it, and nothing is left out in silence.
final class UploadFileTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("files-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    private func picture(_ name: String, _ type: UTType, orientation: Int = 1) throws -> URL {
        try TestPicture.write(to: folder.appendingPathComponent(name), type, orientation: orientation)
    }

    func testAPictureNobodyElseReadsBecomesAnUprightJPEG() throws {
        let photo = try picture("IMG_0001.HEIC", TestPicture.foreign, orientation: 6)
        let made = try UploadFile.readable(photo)
        XCTAssertEqual(made.lastPathComponent, "IMG_0001.jpg")
        XCTAssertFalse(FileManager.default.fileExists(atPath: photo.path))
        let read = try TestPicture.read(made)
        XCTAssertEqual(read.type, UTType.jpeg.identifier)
        XCTAssertEqual(read.width, 40, "upright")
        XCTAssertEqual(read.height, 60)

        // called .jpg, and none
        let misnamed = try UploadFile.readable(try picture("Beleg.jpg", TestPicture.foreign))
        XCTAssertEqual(misnamed.lastPathComponent, "Beleg.jpg")
        XCTAssertEqual(try TestPicture.read(misnamed).type, UTType.jpeg.identifier)

        let large = try TestPicture.write(to: folder.appendingPathComponent("Pano.heic"), TestPicture.foreign, CGSize(width: 2_000, height: 500))
        let smaller = try TestPicture.read(UploadFile.readable(large, maxSide: 800))
        XCTAssertEqual([smaller.width, smaller.height], [800, 200])
    }

    /// A photo of a letter as a JPEG, the iPhone held upright: its pixels lie on their side, with a note how to turn them that MatPaper passes over.
    func testAPhotoLyingOnItsSideIsTurned() throws {
        let photo = try picture("Foto.jpg", .jpeg, orientation: 6)
        XCTAssertEqual(try TestPicture.read(photo).orientation, 6)
        let made = try UploadFile.readable(photo)
        XCTAssertEqual(made.lastPathComponent, "Foto.jpg")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["Foto.jpg"])
        let read = try TestPicture.read(made)
        XCTAssertEqual([read.width, read.height], [40, 60])
        XCTAssertEqual(read.orientation ?? 1, 1)

        // a TIFF may have more pages, and MatPaper reads all of them
        let fax = try picture("Fax.tiff", .tiff, orientation: 6)
        XCTAssertEqual(try UploadFile.readable(fax), fax)
        XCTAssertEqual(try TestPicture.read(fax).type, UTType.tiff.identifier)
    }

    /// MatPaper takes a GIF and shows nothing of it.
    func testAGIFBecomesAJPEGOnWhitePaper() throws {
        let clear = UIGraphicsImageRenderer(size: CGSize(width: 60, height: 40)).image { _ in }
        let file = folder.appendingPathComponent("Logo.gif")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(file as CFURL, UTType.gif.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(clear.cgImage), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))

        let made = try UploadFile.readable(file)
        XCTAssertEqual(made.lastPathComponent, "Logo.jpg")
        XCTAssertEqual(try TestPicture.read(made).type, UTType.jpeg.identifier)
        let picture = try XCTUnwrap(UIImage(contentsOfFile: made.path)?.cgImage)
        let context = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.draw(picture, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertGreaterThan(try XCTUnwrap(context.data).load(as: UInt8.self), 250, "what is transparent in it is no black page")
    }

    /// What other apps call a file: the title of a page, a subject – with whatever stands in it.
    func testASharedFileGetsANameAFileCanHave() throws {
        let file = folder.appendingPathComponent("delivered")
        try Data("%PDF".utf8).write(to: file)
        let names: [(given: String?, type: UTType, name: String)] = [
            ("Rechnung.pdf", .pdf, "Rechnung.pdf"),
            ("Beleg.JPG", .jpeg, "Beleg.JPG"),
            ("Rechnung 12.2026", .pdf, "Rechnung 12.2026.pdf"),
            ("Angebot 24/118: Küche", .pdf, "Angebot 24-118- Küche.pdf"),
            ("..\\..\\Ablage\n\tJanuar?", .pdf, "Ablage Januar.pdf"),
            (".versteckt", .pdf, "versteckt.pdf"),
            ("IMG_0001.HEIC", .png, "IMG_0001.png"),
            ("shop.example.com", .pdf, "shop.example.com.pdf"),
            ("///", .pdf, "\(String(localized: "Document")).pdf"),
            (nil, .pdf, "delivered.pdf"),
        ]
        for (given, type, name) in names { XCTAssertEqual(UploadFile.name(given, of: file, type: type), name, given ?? "none") }

        let long = UploadFile.name(String(repeating: "Ü", count: 400) + ".pdf", of: file, type: .pdf)
        XCTAssertLessThan(long.utf8.count, 200, "a file system takes 255, and a library adds something to it")
        XCTAssertTrue(long.hasSuffix("Ü.pdf"))

        // an app that only says "a picture": what is in it counts
        let picture = try TestPicture.write(to: folder.appendingPathComponent("picture"), .png)
        XCTAssertEqual(UploadFile.name("Bildschirmfoto", of: picture, type: .image), "Bildschirmfoto.png")
        XCTAssertEqual(UploadFile.title(of: "Rechnung 12.2026"), "Rechnung 12.2026")
        XCTAssertEqual(UploadFile.title(of: "Rechnung.pdf"), "Rechnung")
    }

    func testEveryOtherFileStaysAsItIs() throws {
        for (name, type) in [("a.jpg", UTType.jpeg), ("b.png", .png), ("c.tiff", .tiff)] {
            let file = try picture(name, type)
            let before = try Data(contentsOf: file)
            XCTAssertEqual(try UploadFile.readable(file), file)
            XCTAssertEqual(try Data(contentsOf: file), before, name)
        }
        let invoice = folder.appendingPathComponent("rechnung.xml")
        try Data("<Invoice/>".utf8).write(to: invoice)
        XCTAssertEqual(try UploadFile.readable(invoice), invoice)
    }

    /// Two files of the same name (from two folders), and one that is gone: both are taken, the third is named.
    func testEveryFileIsTakenOrNamed() throws {
        var chosen: [URL] = []
        for month in ["Januar", "Februar"] {
            let place = folder.appendingPathComponent(month, isDirectory: true)
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            let file = place.appendingPathComponent("Abrechnung.pdf")
            try Data("%PDF \(month)".utf8).write(to: file)
            chosen.append(file)
        }
        chosen.append(folder.appendingPathComponent("weg.pdf"))

        let taken = UploadFile.take(chosen, into: folder.appendingPathComponent("taken", isDirectory: true))
        XCTAssertEqual(taken.files.map(\.lastPathComponent), ["Abrechnung.pdf", "Abrechnung-2.pdf"])
        XCTAssertEqual(try taken.files.map { try String(contentsOf: $0, encoding: .utf8) }, ["%PDF Januar", "%PDF Februar"])
        XCTAssertEqual(taken.problems.count, 1)
        XCTAssertEqual(taken.problems.first?.contains("weg.pdf"), true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: chosen[0].path), "copies: the originals are the person's")
    }

    func testALibraryOnANASIsNotOfferedWhatItCannotShow() {
        let paper = Connection(id: "a", name: "MatPaper", server: "https://paper.example.com", accountName: nil)
        let library = Connection(id: "b", kind: .nas, name: "Ablage", server: "", accountName: nil, host: "nas.local", share: "Daten", folder: "", user: "")
        XCTAssertTrue(UploadFile.types(for: paper).contains(.zip))
        XCTAssertFalse(UploadFile.types(for: library).contains(.zip))
        XCTAssertNil(UploadFile.refusal(of: "Belege.zip", by: paper), "MatPaper unpacks it")
        XCTAssertNotNil(UploadFile.refusal(of: "Belege.ZIP", by: library))
        XCTAssertNotNil(UploadFile.refusal(of: "IMG_0001.heic", by: library))
        XCTAssertNotEqual(UploadFile.refusal(of: "Belege.zip", by: library), UploadFile.refusal(of: "IMG_0001.heic", by: library), "an archive can be unpacked")
        for name in ["Scan.pdf", "Beleg.JPG", "rechnung.xml"] { XCTAssertNil(UploadFile.refusal(of: name, by: library), name) }
    }
}
