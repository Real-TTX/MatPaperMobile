import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit
import Vision

/// The four corners of a document in a picture, normalised (0…1) with the origin at the top left of the UPRIGHT picture.
struct Quad: Codable, Hashable, Sendable {
    var topLeft: CGPoint
    var topRight: CGPoint
    var bottomRight: CGPoint
    var bottomLeft: CGPoint

    /// The whole picture (nothing found, or "Ganze Seite").
    static let full = Quad(topLeft: CGPoint(x: 0, y: 0), topRight: CGPoint(x: 1, y: 0), bottomRight: CGPoint(x: 1, y: 1), bottomLeft: CGPoint(x: 0, y: 1))

    var corners: [CGPoint] { [topLeft, topRight, bottomRight, bottomLeft] }

    init(topLeft: CGPoint, topRight: CGPoint, bottomRight: CGPoint, bottomLeft: CGPoint) {
        self.topLeft = topLeft
        self.topRight = topRight
        self.bottomRight = bottomRight
        self.bottomLeft = bottomLeft
    }

    /// Four points in any order, sorted into their corners (by the sums and differences of x and y).
    init(points: [CGPoint]) {
        let sums = points.sorted { $0.x + $0.y < $1.x + $1.y }
        let differences = points.sorted { $0.x - $0.y < $1.x - $1.y }
        self.init(topLeft: sums.first ?? .zero, topRight: differences.last ?? .zero, bottomRight: sums.last ?? .zero, bottomLeft: differences.first ?? .zero)
    }

    /// From Vision's normalised points (origin bottom left).
    init(vision observation: VNRectangleObservation) {
        func flip(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x, y: 1 - point.y) }
        self.init(topLeft: flip(observation.topLeft), topRight: flip(observation.topRight),
                  bottomRight: flip(observation.bottomRight), bottomLeft: flip(observation.bottomLeft))
    }

    /// The largest distance a corner moved (normalised).
    func distance(to other: Quad) -> CGFloat {
        zip(corners, other.corners).map { hypot($0.x - $1.x, $0.y - $1.y) }.max() ?? 0
    }

    /// The share of the picture it covers (shoelace).
    var area: CGFloat {
        let points = corners
        var sum: CGFloat = 0
        for index in points.indices {
            let a = points[index]
            let b = points[(index + 1) % points.count]
            sum += a.x * b.y - b.x * a.y
        }
        return abs(sum) / 2
    }

    /// Convex, every corner where it belongs: the editor never makes a page inside out.
    var isConvex: Bool {
        let points = corners
        var sign: CGFloat = 0
        for index in points.indices {
            let a = points[index], b = points[(index + 1) % 4], c = points[(index + 2) % 4]
            let cross = (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x)
            if cross == 0 { continue }
            if sign == 0 { sign = cross } else if (sign > 0) != (cross > 0) { return false }
        }
        return true
    }

    /// The mean of two quads (the live outline moves smoothly).
    func blended(with other: Quad, weight: CGFloat) -> Quad {
        func mix(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: a.x + (b.x - a.x) * weight, y: a.y + (b.y - a.y) * weight) }
        return Quad(topLeft: mix(topLeft, other.topLeft), topRight: mix(topRight, other.topRight),
                    bottomRight: mix(bottomRight, other.bottomRight), bottomLeft: mix(bottomLeft, other.bottomLeft))
    }

    func clamped() -> Quad {
        func clamp(_ point: CGPoint) -> CGPoint { CGPoint(x: min(max(point.x, 0), 1), y: min(max(point.y, 0), 1)) }
        return Quad(topLeft: clamp(topLeft), topRight: clamp(topRight), bottomRight: clamp(bottomRight), bottomLeft: clamp(bottomLeft))
    }
}

/// How a page looks after it was straightened.
enum PageFilter: String, Codable, CaseIterable, Sendable {
    /// colours kept, the paper made white and the text sharp (Core Image's document enhancer)
    case document
    /// the photo as it was
    case color
    case gray
    /// black and white: the smallest file, for letters
    case blackWhite

    var title: String {
        switch self {
        case .document: String(localized: "Document")
        case .color: String(localized: "Photo")
        case .gray: String(localized: "Gray")
        case .blackWhite: String(localized: "Black and white")
        }
    }
}

/// A scanned page: the upright picture as the camera took it (≤ 3000 px), where the document lies in it, how it is turned and looked at – and what
/// that gives. Everything stays changeable until the upload: the original is kept.
struct ScanPage: Identifiable {
    let id = UUID()
    var original: UIImage
    var quad: Quad
    /// quarter turns clockwise
    var rotation = 0
    var filter = PageFilter.document
    var rendered: UIImage

    init(original: UIImage, quad: Quad, rotation: Int = 0, filter: PageFilter = .document) {
        self.original = original
        self.quad = quad
        self.rotation = rotation
        self.filter = filter
        rendered = PageRenderer.render(original, quad: quad, rotation: rotation, filter: filter) ?? original
    }

    /// The same page with other settings, drawn again.
    func with(quad: Quad? = nil, rotation: Int? = nil, filter: PageFilter? = nil) -> ScanPage {
        var page = self
        page.quad = quad ?? self.quad
        page.rotation = ((rotation ?? self.rotation) % 4 + 4) % 4
        page.filter = filter ?? self.filter
        page.rendered = PageRenderer.render(page.original, quad: page.quad, rotation: page.rotation, filter: page.filter) ?? page.original
        return page
    }

    /// A picture taken (a photo, a frame of the camera): made upright and not larger than 3000 px, the document found in it.
    static func from(_ image: UIImage, quad: Quad? = nil) -> ScanPage {
        let upright = PageRenderer.upright(image, maxSide: 3000)
        let found = quad ?? upright.cgImage.flatMap { DocumentDetector.detect(in: $0, orientation: .up) } ?? .full
        return ScanPage(original: upright, quad: found)
    }
}

/// Finds a document in a picture: Vision's document segmentation (iOS 15, the neural network of the document camera), else its rectangle detection.
enum DocumentDetector {
    /// A document smaller than this share of the picture is no document (a business card at arm's length: still fine).
    static let minimumArea: CGFloat = 0.08

    static func detect(in image: CGImage, orientation: CGImagePropertyOrientation) -> Quad? {
        detect(handler: VNImageRequestHandler(cgImage: image, orientation: orientation))
    }

    static func detect(in buffer: CVPixelBuffer, orientation: CGImagePropertyOrientation) -> Quad? {
        detect(handler: VNImageRequestHandler(cvPixelBuffer: buffer, orientation: orientation))
    }

    private static func detect(handler: VNImageRequestHandler) -> Quad? {
        // the simulator has no neural engine: its segmentation answers a confident band at the bottom of any picture
        #if !targetEnvironment(simulator)
        let segmentation = VNDetectDocumentSegmentationRequest()
        if (try? handler.perform([segmentation])) != nil, let result = segmentation.results?.first, result.confidence > 0.5 {
            let quad = Quad(vision: result)
            if quad.area >= minimumArea && quad.isConvex { return quad }
        }
        #endif

        // the fallback (also where the neural network is missing, as on the simulator)
        let rectangles = VNDetectRectanglesRequest()
        rectangles.maximumObservations = 4
        rectangles.minimumConfidence = 0.8
        rectangles.minimumAspectRatio = 0.3
        rectangles.quadratureTolerance = 30
        rectangles.minimumSize = 0.25
        guard (try? handler.perform([rectangles])) != nil else { return nil }
        let quads = (rectangles.results ?? []).map(Quad.init(vision:)).filter { $0.area >= minimumArea && $0.isConvex }
        return quads.max { $0.area < $1.area }
    }
}

/// Straightens and looks: the document cut out of the picture by its corners (Core Image's perspective correction), turned, filtered.
enum PageRenderer {
    static let context = CIContext(options: [.useSoftwareRenderer: false])
    /// The width of a page drawn (enough for any letter; the PDF takes 1240 px of it).
    static let maxWidth: CGFloat = 1800

    static func render(_ image: UIImage, quad: Quad, rotation: Int, filter: PageFilter) -> UIImage? {
        guard let cgImage = image.cgImage else { return nil }
        let width = CGFloat(cgImage.width), height = CGFloat(cgImage.height)
        var output = CIImage(cgImage: cgImage)
        if quad != .full {
            // Core Image counts from the bottom left in pixels
            func point(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * width, y: (1 - p.y) * height) }
            let correction = CIFilter.perspectiveCorrection()
            correction.inputImage = output
            correction.topLeft = point(quad.topLeft)
            correction.topRight = point(quad.topRight)
            correction.bottomRight = point(quad.bottomRight)
            correction.bottomLeft = point(quad.bottomLeft)
            if let corrected = correction.outputImage { output = corrected }
        }

        switch filter {
        case .color:
            break
        case .document:
            let enhancer = CIFilter.documentEnhancer()
            enhancer.inputImage = output
            enhancer.amount = 1
            output = enhancer.outputImage ?? output
        case .gray:
            let controls = CIFilter.colorControls()
            controls.inputImage = output
            controls.saturation = 0
            controls.contrast = 1.15
            output = controls.outputImage ?? output
        case .blackWhite:
            let enhancer = CIFilter.documentEnhancer()
            enhancer.inputImage = output
            enhancer.amount = 1.5
            let controls = CIFilter.colorControls()
            controls.inputImage = enhancer.outputImage ?? output
            controls.saturation = 0
            controls.contrast = 1.6
            let threshold = CIFilter.colorThreshold()
            threshold.inputImage = controls.outputImage
            threshold.threshold = 0.55
            output = threshold.outputImage ?? controls.outputImage ?? output
        }

        let turns = ((rotation % 4) + 4) % 4
        if turns != 0 {
            output = output.transformed(by: CGAffineTransform(rotationAngle: -CGFloat(turns) * .pi / 2))
        }
        output = output.transformed(by: CGAffineTransform(translationX: -output.extent.minX, y: -output.extent.minY))
        if output.extent.width > maxWidth {
            let factor = maxWidth / output.extent.width
            output = output.transformed(by: CGAffineTransform(scaleX: factor, y: factor))
        }
        guard let rendered = context.createCGImage(output, from: output.extent.integral) else { return nil }
        return UIImage(cgImage: rendered)
    }

    /// A picture drawn upright (its orientation taken into the pixels) and not larger than `maxSide`.
    static func upright(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let size = image.size
        let factor = min(1, maxSide / max(size.width, size.height))
        guard image.imageOrientation != .up || factor < 1 || image.scale != 1 else { return image }
        let target = CGSize(width: (size.width * factor).rounded(), height: (size.height * factor).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: target)) }
    }
}

/// When the camera takes a page by itself: the outline held still for a moment – and after a page was taken, only once it is another page (the outline
/// lost or moved far, or the picture inside changed: the next sheet of a stack lies where the last one lay).
struct AutoCapture {
    /// how long the outline must stand still
    var holdTime: TimeInterval = 0.8
    /// how far a corner may wander meanwhile
    var stillness: CGFloat = 0.02
    /// how far it must move, or how much the picture must change, before the next page
    var rearmDistance: CGFloat = 0.08
    var rearmChange: Double = 0.10

    private(set) var stableSince: Date?
    private var lastQuad: Quad?
    private var captured: (quad: Quad, print: [UInt8])?

    /// One frame: true when the page should be taken now.
    mutating func observe(_ quad: Quad?, print: [UInt8], at time: Date) -> Bool {
        guard let quad else {
            stableSince = nil
            lastQuad = nil
            captured = nil
            return false
        }

        if let captured {
            let moved = quad.distance(to: captured.quad) > rearmDistance
            let changed = Fingerprint.difference(print, captured.print) > rearmChange
            if moved || changed {
                self.captured = nil
            } else {
                lastQuad = quad
                return false
            }
        }

        if let lastQuad, quad.distance(to: lastQuad) <= stillness {
            if stableSince == nil { stableSince = time }
        } else {
            stableSince = time
        }
        lastQuad = quad
        if let stableSince, time.timeIntervalSince(stableSince) >= holdTime {
            return true
        }
        return false
    }

    /// The page was taken (by itself or by the button): wait for another one.
    mutating func took(_ quad: Quad?, print: [UInt8]) {
        captured = (quad ?? .full, print)
        stableSince = nil
    }

    /// How far the hold is (0…1), for the ring around the button.
    func progress(at time: Date) -> Double {
        guard captured == nil, let stableSince else { return 0 }
        return min(1, time.timeIntervalSince(stableSince) / holdTime)
    }
}

/// A coarse picture of a frame (16 × 16 grey values): whether another sheet lies under the camera.
enum Fingerprint {
    static let side = 16

    static func of(_ image: CIImage) -> [UInt8] {
        let extent = image.extent
        guard extent.width > 0, extent.height > 0 else { return [] }
        let scaled = image.transformed(by: CGAffineTransform(scaleX: CGFloat(side) / extent.width, y: CGFloat(side) / extent.height))
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        PageRenderer.context.render(scaled, toBitmap: &bytes, rowBytes: side * 4, bounds: CGRect(x: 0, y: 0, width: side, height: side),
                                    format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        // spelled out: Xcode 26's type checker gives up on the one-line sum (the CI runner)
        return stride(from: 0, to: bytes.count, by: 4).map { (i: Int) -> UInt8 in
            let sum: Int = Int(bytes[i]) + Int(bytes[i + 1]) + Int(bytes[i + 2])
            return UInt8(sum / 3)
        }
    }

    /// The mean difference of two prints (0…1); 1 when one is missing.
    static func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 1 }
        return Double(zip(a, b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }) / Double(a.count * 255)
    }
}
