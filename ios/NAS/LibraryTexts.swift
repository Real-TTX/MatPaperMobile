import Foundation
import MatKit

/// The files of a library this iPhone adds something to: the text as it lies there and what comes in addition → the text to write. What the app does not know
/// in it stays.
enum LibraryTexts {
    /// `.thixpaper/cache/<xx>/<hash>.text.json`: the text recognised in a document; nil when it is no whole file of that kind (it is just being written).
    static func recognised(_ data: Data) -> String? {
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return object?.first { $0.key.lowercased() == "text" }?.value as? String
    }

    /// `.thixpaper/blocklist.json` with more contents on it; nil when all of them are on it already. A text that is no blocklist is never written over: it may
    /// hold years of blocked mail.
    static func blocklist(_ text: Data?, adding entries: [LibraryBlock]) throws -> Data? {
        var root: [String: JSONValue] = [:]
        // no file, or an empty one: there is nothing in it to lose
        if let text, !text.allSatisfy({ [0x20, 0x09, 0x0A, 0x0D].contains($0) }) {
            guard let object = (try? JSONValue.parse(text))?.object else { throw unreadableBlocklist }
            root = object
        }
        var list: [JSONValue] = []
        switch root["blocked"] {
        case nil, .null?: break
        case .array(let entries)?: list = entries
        default: throw unreadableBlocklist
        }

        var known = Set(list.compactMap { $0.object?["contentHash"]?.string?.lowercased() })
        let new = entries.filter { known.insert($0.contentHash.lowercased()).inserted }
        guard !new.isEmpty else { return nil }
        root["version"] = root["version"] ?? .int(1)
        root["blocked"] = .array(list + new.map(\.json))
        return JSONValue.object(root).encoded()
    }

    private static var unreadableBlocklist: NASError {
        NASError(kind: .message, detail: String(localized: "The blocklist of the library cannot be read, so nothing was deleted."))
    }

    /// The journal of this iPhone with more lines at its end (a line that was cut off once ends there and spoils no other).
    static func journal(_ text: Data?, adding lines: [LibraryJournalLine]) -> Data {
        var data = text ?? Data()
        if let last = data.last, last != 0x0A { data.append(0x0A) }
        for line in lines {
            data.append(line.json.encoded())
            data.append(0x0A)
        }
        return data
    }
}
