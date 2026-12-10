import PDFKit
import SwiftUI
import UIKit
import Vision
import VisionKit

/// The pages of a scan or of photos, before they become one PDF.
struct ScannedPages: Identifiable {
    let id = UUID()
    var images: [UIImage]
}

/// The document camera of iOS (edges found, straightened, several pages); not on the simulator (`isSupported` false).
struct DocumentCamera: UIViewControllerRepresentable {
    let onScan: (ScannedPages) -> Void
    let onCancel: () -> Void

    static var isSupported: Bool { VNDocumentCameraViewController.isSupported }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let parent: DocumentCamera

        init(_ parent: DocumentCamera) {
            self.parent = parent
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            let images = (0..<scan.pageCount).map { scan.imageOfPage(at: $0) }
            parent.onScan(ScannedPages(images: images))
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            parent.onCancel()
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            parent.onCancel()
        }
    }
}

enum ScanPDF {
    /// The pages as one PDF (A4 width at 150 dpi at most, JPEG inside: a page of a letter is some 300 KB, not the 5 MB of the camera's picture).
    static func make(_ images: [UIImage], to url: URL) throws {
        let document = PDFDocument()
        for (index, image) in images.enumerated() {
            let page = PDFPage(image: downscaled(image, maxWidth: 1240))
            if let page {
                document.insert(page, at: index)
            }
        }
        guard document.pageCount > 0, document.write(to: url) else {
            throw CocoaError(.fileWriteUnknown)
        }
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
        let lines: [(text: String, height: CGFloat, top: CGFloat)] = await withCheckedContinuation { continuation in
            let request = VNRecognizeTextRequest { request, _ in
                let observations = (request.results as? [VNRecognizedTextObservation]) ?? []
                let lines = observations.compactMap { observation -> (String, CGFloat, CGFloat)? in
                    guard let text = observation.topCandidates(1).first?.string else { return nil }
                    return (text, observation.boundingBox.height, 1 - observation.boundingBox.maxY)
                }
                continuation.resume(returning: lines)
            }
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["de-DE", "en-US"]
            request.usesLanguageCorrection = true
            do {
                try VNImageRequestHandler(cgImage: cgImage, orientation: CGImagePropertyOrientation(image.imageOrientation)).perform([request])
            } catch {
                continuation.resume(returning: [])
            }
        }
        return pick(lines)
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
/// whole way – the title read by Vision, the PDF, the upload into the inbox.
enum FakeScan {
    static var isOn: Bool { ProcessInfo.processInfo.environment["MATPAPER_FAKE_SCAN"] == "1" }

    static func pages() -> ScannedPages {
        let lines = [
            ["Gartenbau Grünfink", "Rechnung 2026-311", "Heckenschnitt und Grünabfuhr", "Rechnungsbetrag 245,00 €"],
            ["Seite 2", "Zahlbar innerhalb von 14 Tagen", "Vielen Dank für Ihren Auftrag"],
        ]
        return ScannedPages(images: lines.map(page))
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
