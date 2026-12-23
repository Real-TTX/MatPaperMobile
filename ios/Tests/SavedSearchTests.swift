import XCTest
@testable import MatPaper

/// The saved searches of a library: they find on the iPhone what they find on the computer that wrote them.
@MainActor
final class SavedSearchTests: XCTestCase {
    private var disk: FakeShare!
    private var store: NASStore!

    override func setUp() async throws {
        disk = FakeShare()
        let disk = disk!
        let connection = Connection(id: "test-\(UUID().uuidString)", kind: .nas, name: "Ablage", server: "", accountName: nil, host: "nas.local", share: "Daten",
                                    folder: "Ablage", user: "")
        store = NASStore(connection: connection) { NASShare(account: $0, files: disk) }
        put("Strom", #""documentType": "Rechnung", "correspondent": "Stadtwerke", "tags": ["Haus", "Steuer"], "grossAmount": 119.5"#)
        put("Wasser", #""documentType": "Rechnung", "correspondent": "Stadtwerke", "tags": ["Haus"]"#)
        put("Mietvertrag", #""documentType": "Vertrag", "tags": ["Steuer"]"#, at: Date(timeIntervalSinceNow: -40 * 24 * 60 * 60))
        disk.put("%PDF Scan", "Ablage/Eingang/Scan.pdf")
    }

    override func tearDown() async throws { store.forget() }

    /// A filed document with what the computer wrote about it.
    private func put(_ name: String, _ fields: String, at date: Date = Date()) {
        disk.put("%PDF \(name)", "Ablage/2026/\(name).pdf", at: date)
        disk.put(#"{"version": 1, "title": "\#(name)", "reviewed": true, "contentHash": "\#(name)", \#(fields)}"#, "Ablage/2026/\(name).pdf.matpaper.json", at: date)
    }

    private func save(_ name: String, _ search: String) {
        disk.put(#"{"id": "\#(name)", "name": "\#(name)", \#(search)}"#, "Ablage/\(LibraryLayout.searches)/\(name).json")
    }

    /// What the list of the documents shows for a search of this name.
    private func found(_ name: String) async throws -> [String] {
        let search = try XCTUnwrap(store.searches.first { $0.name == name }, name)
        return await store.query(store.filter(of: search), pending: false).map(\.title).sorted()
    }

    func testASearchLooksAtItsPartOfTheLibrary() async throws {
        save("Alles", #""scope": "all", "filter": {"text": "", "tags": []}"#)
        save("Offene Rechnungen", #""scope": "withAmount", "filter": {"text": "", "documentType": "Rechnung", "tags": []}"#)
        save("Neu", #""scope": "recent", "filter": {"text": "", "tags": []}"#)
        save("Wartet", #""scope": "inbox", "filter": {"text": "", "tags": []}"#)
        // a MatPaper only, and a part a later version makes up
        save("Ignoriert", #""scope": "ignored", "filter": {"text": "", "tags": []}"#)
        save("Vorgemerkt", #""scope": "starred", "filter": {"text": "", "tags": []}"#)
        await store.refresh()
        XCTAssertEqual(store.searches.map(\.name), ["Alles", "Neu", "Offene Rechnungen", "Wartet"], "one the app does not know would show the wrong documents")

        let table: [(name: String, titles: [String])] = [
            ("Alles", ["Mietvertrag", "Strom", "Wasser"]), ("Offene Rechnungen", ["Strom"]), ("Neu", ["Strom", "Wasser"]), ("Wartet", ["Scan"]),
        ]
        for (name, titles) in table {
            let found = try await found(name)
            XCTAssertEqual(found, titles, name)
        }
    }

    func testEveryTagOfASearchCounts() async throws {
        save("Haus", #""filter": {"tags": ["haus"]}"#)
        save("Steuer fürs Haus", #""filter": {"tags": ["Haus", "Steuer"]}"#)
        await store.refresh()
        let house = try await found("Haus")
        XCTAssertEqual(house, ["Strom", "Wasser"])
        let taxes = try await found("Steuer fürs Haus")
        XCTAssertEqual(taxes, ["Strom"])
    }

    /// Renamed or gone since the search was saved: it finds nothing then, not everything.
    func testANameThatIsGoneFindsNothing() async throws {
        let fields = ["correspondent": #""Gaswerk""#, "documentType": #""Quittung""#, "project": #""Umbau""#, "tags": #"["Garten"]"#]
        for (key, name) in fields { save(key, #""filter": {"text": "", "\#(key)": \#(name)}"#) }
        await store.refresh()
        for key in fields.keys {
            let found = try await found(key)
            XCTAssertEqual(found, [], key)
        }
        let search = try XCTUnwrap(store.searches.first { $0.name == "correspondent" })
        XCTAssertEqual(store.filter(of: search).correspondents.map(\.name), ["Gaswerk"], "the list says what it looks for")
    }

    /// The part is a filter like the others: the list shows it, and it can be taken away.
    func testThePartIsAFilter() {
        var filter = DocumentFilter()
        XCTAssertTrue(filter.isEmpty)
        filter.part = .withAmount
        XCTAssertFalse(filter.isEmpty)
        XCTAssertEqual(filter.activeCount, 1)
    }
}
