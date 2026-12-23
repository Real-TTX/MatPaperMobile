import XCTest
@testable import MatPaper

/// The files of the documents opened: never more than the limit, whoever they come from.
final class FileCacheTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("files-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    /// A file of 400 bytes, opened `age` seconds ago.
    private func put(_ document: String, age: TimeInterval) throws -> URL {
        let file = root.appendingPathComponent("home/\(document)/Brief.pdf")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: 400).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: file.path)
        return file
    }

    private func left() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("home").path).sorted() }

    func testWhatWasOpenedLongestAgoGoesFirst() throws {
        _ = try put("1-a", age: 300)
        _ = try put("2-a", age: 400)
        _ = try put("3-a", age: 100)
        let kept = try put("4-a", age: 0)
        FileCache.prune(root, to: 1600, keeping: kept)
        XCTAssertEqual(try left(), ["1-a", "2-a", "3-a", "4-a"], "just as much as it may be")
        FileCache.prune(root, to: 1000, keeping: kept)
        XCTAssertEqual(try left(), ["3-a", "4-a"])
    }

    /// Larger than everything there is room for: somebody is about to see it.
    func testTheFileJustOpenedStays() throws {
        let kept = try put("1-a", age: 500)
        _ = try put("2-a", age: 100)
        FileCache.prune(root, to: 100, keeping: kept)
        XCTAssertEqual(try left(), ["1-a"])
    }
}
