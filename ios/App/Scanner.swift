import PDFKit
import SwiftUI
import UIKit
import Vision

enum ScanPDF {
    /// A page that did not get into the PDF: there is none then – a contract without its third page would only be missed once the paper is gone.
    struct MissingPage: LocalizedError, Equatable {
        /// counted from 1
        let number: Int
        var errorDescription: String? { String(localized: "Page \(number) could not be read.") }
    }

    /// The pages of a scan as one PDF, one after the other: the picture of a page is in the memory only while it is drawn.
    static func make(_ pages: [ScanPage], to url: URL) throws {
        try make(count: pages.count, to: url) { try pages[$0].rendered() }
    }

    static func make(_ images: [UIImage], to url: URL) throws {
        try make(count: images.count, to: url) { images[$0] }
    }

    /// The pixels of an inch of paper: the width of A4 has 1240 of them.
    private static let resolution: CGFloat = 150

    /// One PDF (A4 width at 150 dpi at most, JPEG inside: a page of a letter is some 300 KB, not the 5 MB of the camera's picture).
    private static func make(count: Int, to url: URL, page: (Int) throws -> UIImage) throws {
        let document = PDFDocument()
        for index in 0..<count {
            try autoreleasepool {
                guard let image = try? page(index), image.size.width >= 1, image.size.height >= 1,
                      let page = sheet(of: downscaled(image, maxWidth: 1240)) else { throw MissingPage(number: index + 1) }
                document.insert(page, at: document.pageCount)
            }
        }
        guard document.pageCount == count, count > 0, document.write(to: url) else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    /// A picture as a page of the size the paper has. Left alone PDFKit makes every pixel a point (1/72 inch): a letter 62 cm tall, which MatPaper takes twice
    /// as long to read and a printer cuts off.
    private static func sheet(of image: UIImage) -> PDFPage? {
        let points = image.scale * 72 / resolution
        return PDFPage(image: image, options: [.mediaBox: CGRect(x: 0, y: 0, width: image.size.width * points, height: image.size.height * points)])
    }

    static func downscaled(_ image: UIImage, maxWidth: CGFloat) -> UIImage {
        let width = image.size.width * image.scale
        guard width > maxWidth else { return jpeg(image) }
        let factor = maxWidth / width
        let size = CGSize(width: (image.size.width * image.scale * factor).rounded(), height: (image.size.height * image.scale * factor).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let scaled = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return jpeg(scaled)
    }

    /// Through JPEG: PDFKit then keeps the page as a JPEG, not as raw pixels.
    private static func jpeg(_ image: UIImage) -> UIImage {
        guard let data = image.jpegData(compressionQuality: 0.72), let again = UIImage(data: data) else { return image }
        return again
    }
}

/// A title from the text of the first page, read on the device (Vision): the largest line near the top that is no date, number or address –
/// a suggestion the person can change; MatPaper reads the whole text again on the server.
enum TitleSuggestion {
    static func suggest(from image: UIImage) async -> String? {
        guard let cgImage = image.cgImage else { return nil }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        return await Task.detached(priority: .userInitiated) { () -> String? in
            // no handler: Vision tells it about an error, and `perform` throws the same one
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["de-DE", "en-US"]
            request.usesLanguageCorrection = true
            guard (try? VNImageRequestHandler(cgImage: cgImage, orientation: orientation).perform([request])) != nil else { return nil }
            return pick((request.results ?? []).compactMap { observation -> (text: String, height: CGFloat, top: CGFloat)? in
                guard let text = observation.topCandidates(1).first?.string else { return nil }
                return (text: text, height: observation.boundingBox.height, top: 1 - observation.boundingBox.maxY)
            })
        }.value
    }

    /// The pick itself (tested on its own): lines of the upper half with 4 to 80 characters and letters, the tallest first, the higher on a tie.
    static func pick(_ lines: [(text: String, height: CGFloat, top: CGFloat)]) -> String? {
        let candidates = lines
            .map { (text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines), height: $0.height, top: $0.top) }
            .filter { line in
                let letters = line.text.filter(\.isLetter).count
                return line.top < 0.6 && line.text.count >= 4 && line.text.count <= 80 && letters >= 3 && letters * 2 >= line.text.count
                    && !line.text.contains("@") && !line.text.lowercased().hasPrefix("www.")
            }
        guard let best = candidates.max(by: { $0.height < $1.height || ($0.height == $1.height && $0.top > $1.top) }) else { return nil }
        return best.text
    }
}

extension CGImagePropertyOrientation {
    init(_ orientation: UIImage.Orientation) {
        switch orientation {
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .upMirrored: self = .upMirrored
        case .downMirrored: self = .downMirrored
        case .leftMirrored: self = .leftMirrored
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}

#if DEBUG
/// `MATPAPER_FAKE_SCAN=1` (DEBUG; the simulator has no document camera): "Scan" gives two drawn pages of an invented letter, so the tests walk the
/// whole way – the draft on the disk, the title read by Vision, the PDF, the upload into the inbox.
enum FakeScan {
    static var isOn: Bool { ProcessInfo.processInfo.environment["MATPAPER_FAKE_SCAN"] == "1" }

    /// `MATPAPER_DRAFTS=clear`: a tour begins without the scans an earlier run left behind, neither those begun nor those in the queue.
    static func startOver() {
        guard ProcessInfo.processInfo.environment["MATPAPER_DRAFTS"] == "clear" else { return }
        try? FileManager.default.removeItem(at: DraftFolder.root)
        _ = try? Outbox.update { $0.removeAll() }
    }

    /// `MATPAPER_SHELF=clear`: a tour begins without the lists and pictures an earlier run kept, as a connection made just now.
    static func forgetLists() {
        guard ProcessInfo.processInfo.environment["MATPAPER_SHELF"] == "clear" else { return }
        for root in [PaperShelf.root, LibraryShelf.root] { try? FileManager.default.removeItem(at: root) }
    }

    /// `MATPAPER_FAKE_PAGE=<file>`: the simulated camera sees this page instead of the drawn ones (the pictures of the App Store).
    static let images: [UIImage] = ProcessInfo.processInfo.environment["MATPAPER_FAKE_PAGE"].flatMap { UIImage(contentsOfFile: $0) }.map { [$0] } ?? [
        ["Gartenbau Grünfink", "Rechnung 2026-311", "Heckenschnitt und Grünabfuhr", "Rechnungsbetrag 245,00 €"],
        ["Seite 2", "Zahlbar innerhalb von 14 Tagen", "Vielen Dank für Ihren Auftrag"],
    ].map(page)

    @MainActor
    static func draft() async throws -> ScanDraft {
        let draft = ScanDraft()
        for image in images { try await draft.add(image, quad: .full, filter: .color) }
        return draft
    }

    private static func page(_ lines: [String]) -> UIImage {
        let size = CGSize(width: 1240, height: 1754)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            var y: CGFloat = 140
            for (index, line) in lines.enumerated() {
                let font = UIFont.systemFont(ofSize: index == 0 ? 64 : 34, weight: index == 0 ? .bold : .regular)
                (line as NSString).draw(at: CGPoint(x: 120, y: y), withAttributes: [.font: font, .foregroundColor: UIColor.black])
                y += index == 0 ? 120 : 60
            }
        }
    }
}
#endif
