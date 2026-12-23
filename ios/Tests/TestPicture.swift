import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest

/// Pictures for the tests, in the formats people share.
enum TestPicture {
    /// The camera's format; JPEG 2000 where the simulator cannot write it – neither MatPaper nor a computer reads either of them.
    static var foreign: UTType {
        let written = (CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? []
        return written.contains(UTType.heic.identifier) ? .heic : UTType("public.jpeg-2000")!
    }

    /// A white picture.
    static func image(_ size: CGSize = CGSize(width: 60, height: 40)) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    /// It written in a format, turned by its orientation (6: the camera held upright).
    @discardableResult
    static func write(to url: URL, _ type: UTType, _ size: CGSize = CGSize(width: 60, height: 40), orientation: Int = 1) throws -> URL {
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil), type.identifier)
        CGImageDestinationAddImage(destination, try XCTUnwrap(image(size).cgImage), [kCGImagePropertyOrientation: orientation] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    /// What a file has in it; `orientation` is nil or 1 for a picture that is upright as it is.
    static func read(_ url: URL) throws -> (type: String?, width: Int?, height: Int?, orientation: Int?) {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let values = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        return (CGImageSourceGetType(source) as String?, values?[kCGImagePropertyPixelWidth] as? Int, values?[kCGImagePropertyPixelHeight] as? Int,
                values?[kCGImagePropertyOrientation] as? Int)
    }
}
