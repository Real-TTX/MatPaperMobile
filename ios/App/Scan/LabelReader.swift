import CoreImage
import Foundation
import Observation
import UIKit
import Vision

/// The number of a label of a paper original – MatPaper's `BarcodeOptions.ParseAsnLoosely` (the code scanned to FIND a document): `ASN00017`,
/// `re 17`, `RE-17` with the letters of a number range of this MatPaper, else a bare number (`17`, `00017`), else a label with the default letters
/// `ASN` – the last two are meant in any range.
enum ArchiveLabel {
    static func number(in code: String, ranges: [NumberRange]) -> ArchiveNumber? {
        let text = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let label = ArchiveNumber.label(text), let prefix = label.prefix {
            if let range = ranges.first(where: { $0.isCalled(prefix) }) { return ArchiveNumber(range.prefix, label.number) }
            // the default letters after the letters were changed
            return NumberRange.standard.isCalled(prefix) ? ArchiveNumber(nil, label.number) : nil
        }
        guard text.count <= 12, text.allSatisfy({ $0.isASCII && $0.isNumber }), let number = Int64(text), number > 0 else { return nil }
        return ArchiveNumber(nil, number)
    }
}

/// A code in the picture of the camera: what it says and where it is (normalised, upright, top-left origin – as `Quad`).
struct FoundCode: Equatable, Sendable {
    let payload: String
    let box: CGRect
}

/// The codes of a frame: QR, Code 128 (MatPaper's labels), and the other usual ones, by Vision on the device.
enum LabelDetector {
    static let symbologies: [VNBarcodeSymbology] = [.qr, .code128, .dataMatrix, .code39, .ean13, .aztec, .pdf417]

    static func detect(in buffer: CVPixelBuffer, orientation: CGImagePropertyOrientation) -> [FoundCode] {
        run(VNImageRequestHandler(cvPixelBuffer: buffer, orientation: orientation))
    }

    static func detect(in image: CGImage, orientation: CGImagePropertyOrientation) -> [FoundCode] {
        run(VNImageRequestHandler(cgImage: image, orientation: orientation))
    }

    private static func run(_ handler: VNImageRequestHandler) -> [FoundCode] {
        let request = VNDetectBarcodesRequest()
        #if targetEnvironment(simulator)
        // the simulator cannot run the learned readers of revisions 3 and 4 (they find nothing there): the first one reads QR and Code 128 as well
        request.revision = 1 // `VNDetectBarcodesRequestRevision1`, whose name iOS 17 calls outdated
        request.symbologies = [.qr, .code128, .dataMatrix, .code39, .ean13, .aztec, .pdf417].filter { (try? request.supportedSymbologies())?.contains($0) ?? true }
        #else
        request.symbologies = symbologies
        #endif
        guard (try? handler.perform([request])) != nil else { return [] }
        return (request.results ?? []).compactMap { observation in
            guard let payload = observation.payloadStringValue, !payload.isEmpty else { return nil }
            // Vision: bottom-left origin
            let box = observation.boundingBox
            return FoundCode(payload: payload, box: CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height))
        }
    }
}

/// What the label scanner is for: finding the document of a label, or reading a number into the editor of a document.
enum LabelPurpose {
    case find
    /// The number for the document `documentID` (its editor): one another document has is not offered.
    case pick(documentID: Int64, onPick: (ArchiveNumber) -> Void)
}

/// The label scanner's state, as MatPaper's web scanner: a label read is shown with what it found and WAITS – "Öffnen"/"Übernehmen" goes on,
/// "Nochmal scannen" turns it down (the code turned down is not offered again while it stays in the picture). The lookup is the caller's.
@MainActor
@Observable
final class LabelReader {
    enum Result: Equatable {
        /// A code that is no archive number.
        case other(String)
        case looking(ArchiveNumber)
        case found(ArchiveNumber, PaperDocument)
        case missing(ArchiveNumber)
        case failed(ArchiveNumber, String)

        var isOther: Bool {
            if case .other = self { return true }
            return false
        }

        var number: ArchiveNumber? {
            switch self {
            case .other: return nil
            case .looking(let number), .found(let number, _), .missing(let number), .failed(let number, _): return number
            }
        }
    }

    private(set) var result: Result?
    /// The codes in the picture now (outlined).
    private(set) var codes: [FoundCode] = []
    @ObservationIgnored private var refused: Set<String> = []
    @ObservationIgnored private var lookup: (ArchiveNumber) async throws -> PaperDocument?
    @ObservationIgnored private var ranges: [NumberRange]
    @ObservationIgnored private var lastOther = Date.distantPast
    @ObservationIgnored private var payloadShown: String?

    init(ranges: [NumberRange], lookup: @escaping (ArchiveNumber) async throws -> PaperDocument?) {
        self.ranges = ranges
        self.lookup = lookup
    }

    /// The codes of one frame.
    func observe(_ found: [FoundCode]) {
        codes = found
        let payloads = Set(found.map(\.payload))
        // a code turned down may come again once it left the picture
        refused.formIntersection(payloads)
        // a code that is no number is said only while it is there
        if case .other(let payload) = result, !payloads.contains(payload), Date().timeIntervalSince(lastOther) > 1.5 {
            result = nil
        }
        guard result == nil || isOtherOnly else { return }
        let fresh = found.filter { !refused.contains($0.payload) }
        if let label = fresh.first(where: { ArchiveLabel.number(in: $0.payload, ranges: ranges) != nil }),
           let number = ArchiveLabel.number(in: label.payload, ranges: ranges) {
            payloadShown = label.payload
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            result = .looking(number)
            Task { await look(number) }
        } else if let other = fresh.first {
            if result == nil { UISelectionFeedbackGenerator().selectionChanged() }
            result = .other(other.payload)
            lastOther = Date()
        }
    }

    private var isOtherOnly: Bool { result?.isOther ?? false }

    private func look(_ number: ArchiveNumber) async {
        do {
            let document = try await lookup(number)
            guard result == .looking(number) else { return }
            // a bare number: the letters are those of the document found
            result = document.map { .found(number.prefix == nil ? $0.archiveNumber ?? number : number, $0) } ?? .missing(number)
        } catch {
            guard result == .looking(number) else { return }
            // nil: nobody waits for the answer any more
            if let message = ErrorText.of(error) { result = .failed(number, message) } else { again() }
        }
    }

    /// "Nochmal scannen": this label is not offered again while it stays in the picture.
    func again() {
        if let payloadShown { refused.insert(payloadShown) }
        if case .other(let payload) = result { refused.insert(payload) }
        payloadShown = nil
        result = nil
    }

    func reset() {
        codes = []
        result = nil
        payloadShown = nil
    }
}

extension PaperStore {
    /// The document with this archive number – asked of MatPaper, offline among the documents this iPhone keeps. MatPaper looks a number in `q` up as an archive
    /// number, but also finds it in the text of any document: only the one with exactly that number counts (in the inbox too), however many of the others come
    /// before it. A bare number that stands in several number ranges is the one of the first range that has it.
    func document(archiveNumber number: ArchiveNumber) async throws -> PaperDocument? {
        let ranges = me?.numberRanges ?? []
        func pick(_ documents: [PaperDocument]) -> PaperDocument? {
            let found = documents.filter { number.matches($0.archiveNumber) }
            return ranges.lazy.compactMap { range in found.first { $0.archiveNumberPrefix.map(range.isCalled) == true } }.first ?? found.first
        }
        let kept = { pick(self.recent + self.inbox) }
        guard let api else { return kept() }
        do {
            var filter = DocumentFilter()
            // an older MatPaper finds only its own letters; the bare number finds the paper everywhere
            filter.text = me?.has(.numberRanges) == true ? [number.prefix, String(number.number)].compactMap { $0 }.joined(separator: " ") : String(number.number)
            // those without a number come last
            filter.sort = .asn
            // in the first range, or in the one looked for: no other hit can count more
            func isBest(_ document: PaperDocument) -> Bool {
                number.prefix != nil || ranges.count < 2 || document.archiveNumberPrefix.map(ranges[0].isCalled) != false
            }
            var (hits, read, page) = ([PaperDocument](), 0, 0)
            while true {
                page += 1
                let answer = try await api.documents(filter, review: "any", page: page, pageSize: 500)
                hits += answer.items.filter { number.matches($0.archiveNumber) }
                read += answer.items.count
                if hits.contains(where: isBest) || read >= answer.total || answer.items.last?.archiveNumber == nil { return pick(hits) }
            }
        } catch let error as URLError {
            if let document = kept() { return document }
            throw error
        }
    }
}
