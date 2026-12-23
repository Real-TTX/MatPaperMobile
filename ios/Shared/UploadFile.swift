import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A file on its way into the queue – chosen in Files or shared from another app –, made into something the other side can read.
enum UploadFile {
    /// The pictures MatPaper and MatPaper on the computer read; every other one (HEIC, what the camera of an iPhone makes, a GIF) goes as a JPEG.
    private static let pictures: Set<UTType> = [.jpeg, .png, .tiff, .bmp, .webP]
    /// The long side of a picture made a JPEG: a photo of 12 megapixels keeps every pixel, of a larger one still the smallest print can be read.
    static let maxSide = 4096

    /// What may be chosen for a connection: PDFs, pictures, e-invoices – and archives of them, which only a MatPaper unpacks.
    static func types(for connection: Connection?) -> [UTType] {
        connection?.isNAS == true ? [.pdf, .image, .xml] : [.pdf, .image, .xml, .zip]
    }

    /// Whether a file of this type may be one of them.
    static func isWanted(_ type: UTType) -> Bool { types(for: nil).contains { type.conforms(to: $0) } }

    /// Why a connection cannot take a file of this name; nil: it can. A library on a NAS shows only the documents it knows, anything else would lie there
    /// unseen; a MatPaper looks into the file and says itself what is wrong with it.
    static func refusal(of fileName: String, by connection: Connection) -> String? {
        guard connection.isNAS else { return nil }
        return libraryRefusal(of: fileName)
    }

    static func libraryRefusal(of fileName: String) -> String? {
        guard !LibraryLayout.isDocument(fileName) else { return nil }
        return (fileName as NSString).pathExtension.lowercased() == "zip"
            ? String(localized: "ZIP files cannot go into a library on a NAS. Unpack them first.")
            : String(localized: "A library on a NAS cannot take this kind of file.")
    }

    /// Copies chosen files into `folder` (Files gives access only for a moment), each under a name of its own; answers the copies and, for each file that
    /// could not be taken, a sentence – a missing file never goes unnoticed.
    static func take(_ files: [URL], into folder: URL) -> (files: [URL], problems: [String]) {
        var copies: [URL] = []
        var problems: [String] = []
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for file in files {
            let access = file.startAccessingSecurityScopedResource()
            defer { if access { file.stopAccessingSecurityScopedResource() } }
            do {
                let copy = free(folder.appendingPathComponent(file.lastPathComponent))
                try FileManager.default.copyItem(at: file, to: copy)
                copies.append(try readable(copy))
            } catch {
                problems.append(problem(with: file.lastPathComponent, error))
            }
        }
        return (copies, problems)
    }

    /// A sentence for a file that could not be taken: the reason where it is one of the iPhone's own (no space), else that it could not be read.
    static func problem(with fileName: String, _ error: Error) -> String {
        guard OutboxError.from(error) == .full else { return String(localized: "“\(fileName)” could not be read.") }
        return OutboxError.full.localizedDescription
    }

    /// The name a file from another app gets: what that app calls it – the title of a page, a subject, whatever stands in it –, else the name it was handed over
    /// with, as a file can be called here and on a NAS, with the extension of what it is.
    static func name(_ given: String?, of file: URL, type: UTType) -> String {
        let given = given ?? file.lastPathComponent
        let own = (given as NSString).pathExtension
        let isRight = UTType(filenameExtension: own)?.conforms(to: type) == true
        let ext = isRight ? own : (type.preferredFilenameExtension ?? pictureType(of: file)?.preferredFilenameExtension)
        var base = title(of: given).components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
            .components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)).joined(separator: "-")
            // a point in front would hide it
            .trimmingCharacters(in: CharacterSet(charactersIn: " .-"))
        while base.utf8.count > 180 { base.removeLast() }
        if base.isEmpty { base = String(localized: "Document") }
        return ext.map { "\(base).\($0)" } ?? base
    }

    /// The name of a file without its extension – "Rechnung 12.2026" has none.
    static func title(of name: String) -> String {
        guard let type = UTType(filenameExtension: (name as NSString).pathExtension), isWanted(type) else { return name }
        return (name as NSString).deletingPathExtension
    }

    /// To look into a picture; its pixels do not stay in the memory (the share extension has little of it).
    private static func source(_ file: URL) -> CGImageSource? {
        CGImageSourceCreateWithURL(file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
    }

    private static func pictureType(of file: URL) -> UTType? { source(file).flatMap(CGImageSourceGetType).flatMap { UTType($0 as String) } }

    /// Whether there is a picture in a file, whatever it is called.
    static func isPicture(_ file: URL) -> Bool { pictureType(of: file) != nil }

    /// Whether the pixels lie on their side or upside down, with a note how to turn them: a photo taken upright. MatPaper passes over that note and would find
    /// no text in it. A TIFF is left alone, for its other pages.
    private static func isTurned(_ source: CGImageSource, _ type: UTType) -> Bool {
        guard type != .tiff else { return false }
        let facts = CGImageSourceCopyPropertiesAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), nil) as? [CFString: Any]
        return (facts?[kCGImagePropertyOrientation] as? Int ?? 1) != 1
    }

    /// A picture nobody else can read (HEIC …), or not as it is meant (`isTurned`), becomes a JPEG beside it, upright and without the place it was taken at;
    /// every other file stays as it is. It looks into the file: a HEIC is often called `.jpg`.
    static func readable(_ file: URL, maxSide: Int = UploadFile.maxSide) throws -> URL {
        guard let source = source(file), let name = CGImageSourceGetType(source), let type = UTType(name as String),
              type.conforms(to: .image), !pictures.contains(type) || isTurned(source, type) else { return file }
        guard let picture = upright(source, maxSide: maxSide) else { throw CocoaError(.fileReadCorruptFile) }
        let wanted = file.deletingPathExtension().appendingPathExtension("jpg")
        let made = free(wanted)
        guard let destination = CGImageDestinationCreateWithURL(made as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, picture, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: made)
            throw CocoaError(.fileWriteUnknown)
        }
        try? FileManager.default.removeItem(at: file)
        // a HEIC that was called `.jpg` keeps its name: it is free only now
        return made != wanted && (try? FileManager.default.moveItem(at: made, to: wanted)) != nil ? wanted : made
    }

    /// The picture of a file or of data, upright (its orientation taken into the pixels) and not larger than `maxSide` – read at that size, a large photo
    /// never lies in the memory as a whole.
    static func upright(_ source: CGImageSource, maxSide: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
        ] as CFDictionary)
    }

    /// A free name beside what lies there already: `Brief.pdf`, `Brief-2.pdf` …
    static func free(_ url: URL) -> URL {
        guard FileManager.default.fileExists(atPath: url.path) else { return url }
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        var number = 2
        while true {
            let name = ext.isEmpty ? "\(base)-\(number)" : "\(base)-\(number).\(ext)"
            let candidate = url.deletingLastPathComponent().appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: candidate.path) { return candidate }
            number += 1
        }
    }
}
