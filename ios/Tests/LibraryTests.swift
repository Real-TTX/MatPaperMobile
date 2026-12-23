import MatKit
import XCTest
@testable import MatPaper

/// MatPaper Desktop's library format as the phone reads it (MatPaper Desktop docs/FORMAT.md).
final class LibraryFormatTests: XCTestCase {
    /// A sidecar as MatPaper Desktop's SampleDocuments writes it.
    static let sidecar = """
    {
      "version": 1,
      "token": "fe0ba077-9f5b-4ec2-9595-61b903662a4d",
      "title": "Stromabrechnung 2025",
      "documentDate": "2026-03-14T00:00:00",
      "documentType": "Rechnung",
      "correspondent": "Stadtwerke Lindenau",
      "tags": [ "Haushalt", "Steuer", "haushalt", "" ],
      "reviewed": true,
      "originalFileName": "Stromabrechnung 2025.pdf",
      "contentHash": "6D20C6406646A74A62123755BFCA63147F69EC250CBAA4962D27002FF19104CF",
      "archiveSerialNumber": 1,
      "isEInvoice": false,
      "grossAmount": 1424.50,
      "currency": "EUR",
      "sellerIban": "DE02…",
      "writtenUtc": "2026-12-10T13:57:58.279Z",
      "generator": "ThixPaper 0.1.22"
    }
    """

    func testASidecarIsReadWithItsNames() throws {
        let meta = try XCTUnwrap(LibraryMeta.parse(Data(Self.sidecar.utf8)))
        XCTAssertEqual(meta.title, "Stromabrechnung 2025")
        XCTAssertEqual(meta.date, "2026-03-14")
        XCTAssertEqual(meta.correspondent, "Stadtwerke Lindenau")
        XCTAssertEqual(meta.documentType, "Rechnung")
        XCTAssertEqual(meta.tags, ["Haushalt", "Steuer"], "one tag once, empty ones left out")
        XCTAssertTrue(meta.reviewed)
        XCTAssertEqual(meta.contentHash, "6d20c6406646a74a62123755bfca63147f69ec250cbaa4962d27002ff19104cf")
        XCTAssertEqual(meta.archiveSerialNumber, 1)
        XCTAssertEqual(meta.archiveNumberPrefix, "ASN", "a file from before there were several number ranges")
        let invoice = try XCTUnwrap(LibraryMeta.parse(Data(#"{ "archiveSerialNumber": 17, "archiveNumberPrefix": "RE" }"#.utf8)))
        XCTAssertEqual(invoice.archiveNumberPrefix, "RE")
        XCTAssertNil(LibraryMeta.parse(Data("{}".utf8))?.archiveNumberPrefix)
        XCTAssertEqual(meta.grossAmount, Decimal(string: "1424.5"))
        XCTAssertNil(LibraryMeta.parse(Data("not json".utf8)))
        XCTAssertNil(LibraryMeta.parse(Data("[1]".utf8)))
    }

    func testTheSidecarOfAScanWaitsAndLeavesTheSuggestionsToThixPaper() throws {
        let data = LibraryMeta.inboxSidecar(title: " Gartenbau Grünfink ", originalFileName: "Scan 2026-12-10 14.32.pdf", contentHash: "abc",
                                            generator: "MatPaper iOS 0.1.0")
        let object = try XCTUnwrap(try JSONValue.parse(data).object)
        XCTAssertEqual(object["version"], .int(1))
        XCTAssertEqual(object["reviewed"], .bool(false))
        XCTAssertEqual(object["title"], .string("Gartenbau Grünfink"))
        XCTAssertNotNil(object["token"]?.string.flatMap(UUID.init(uuidString:)))
        // no date, correspondent or type: MatPaper Desktop fills an untouched inbox document from its text
        XCTAssertNil(object["documentDate"])
        XCTAssertNil(object["correspondent"])
        XCTAssertNil(object["documentType"])
        let meta = try XCTUnwrap(LibraryMeta.parse(data))
        XCTAssertFalse(meta.reviewed)
        XCTAssertNil(LibraryMeta.parse(LibraryMeta.inboxSidecar(title: nil, originalFileName: "a.pdf", contentHash: "abc", generator: "x"))?.title)
    }

    func testAFileBecomesADocumentOfTheViews() throws {
        let meta = try XCTUnwrap(LibraryMeta.parse(Data(Self.sidecar.utf8)))
        let filed = LibraryFile(path: "Stadtwerke Lindenau/2026/Rechnung/2026-03-14 Stromabrechnung 2025.pdf", size: 1200,
                                modified: Date(timeIntervalSince1970: 1_765_000_000), sidecarModified: Date(), meta: meta)
        let document = filed.document(colors: ["steuer": "#c0392b"])
        XCTAssertEqual(document.id, LibraryID.of(filed.path), "the same path is the same number")
        XCTAssertEqual(document.id, filed.document(colors: [:]).id)
        XCTAssertGreaterThan(document.id, 0)
        XCTAssertEqual(document.title, "Stromabrechnung 2025")
        XCTAssertEqual(document.correspondent?.id, LibraryID.name("stadtwerke lindenau"))
        XCTAssertEqual(document.tagList.first { $0.name == "Steuer" }?.color, "#c0392b")
        XCTAssertEqual(document.invoice?.gross, Decimal(string: "1424.5"))
        XCTAssertFalse(document.isPending)
        XCTAssertFalse(document.editable, "the phone reads a library: MatPaper Desktop files")
        XCTAssertTrue(document.isPDF)
        XCTAssertEqual(document.path, filed.path)

        // in Eingang without a sidecar: waiting, its title is the file name
        let scan = LibraryFile(path: "Eingang/Scan_20261205_0001.pdf", size: 900, modified: Date())
        XCTAssertTrue(scan.isPending)
        XCTAssertEqual(scan.document(colors: [:]).title, "Scan_20261205_0001")
        // not reviewed outside of Eingang: waiting too
        var unreviewed = filed
        unreviewed.meta?.reviewed = false
        XCTAssertTrue(unreviewed.isPending)
        // somebody copied it into a folder, and no computer has looked at it yet: a computer shows it in the inbox as well
        XCTAssertTrue(LibraryFile(path: "2026/Brief.pdf", size: 900, modified: Date()).isPending)
    }

    func testWhatCountsAsADocumentAndWhichFoldersAreSkipped() {
        XCTAssertTrue(LibraryLayout.isDocument("Rechnung.PDF"))
        XCTAssertTrue(LibraryLayout.isDocument("Beleg.jpg"))
        XCTAssertFalse(LibraryLayout.isDocument("Rechnung.pdf.matpaper.json"))
        XCTAssertFalse(LibraryLayout.isDocument(".a1b2c3d4.part"))
        XCTAssertFalse(LibraryLayout.isDocument("Thumbs.db"))
        XCTAssertFalse(LibraryLayout.isDocument("~$Brief.docx"))
        XCTAssertFalse(LibraryLayout.isDocument("notes.pages"))
        XCTAssertFalse(LibraryLayout.isDocument("Belege.zip"), "a library unpacks no archives")
        XCTAssertFalse(LibraryLayout.isDocument("IMG_0001.HEIC"), "neither the computer nor MatPaper can read it")
        XCTAssertTrue(LibraryLayout.skipsFolder(".thixpaper"))
        XCTAssertTrue(LibraryLayout.skipsFolder("@eaDir"))
        XCTAssertTrue(LibraryLayout.skipsFolder("#recycle"))
        XCTAssertTrue(LibraryLayout.skipsFolder("System Volume Information"), "a whole disk is shared")
        XCTAssertTrue(LibraryLayout.skipsFolder("lost+found"))
        XCTAssertFalse(LibraryLayout.skipsFolder("Eingang"))
        XCTAssertTrue(LibraryLayout.isInInbox("eingang/x.pdf"))
        XCTAssertFalse(LibraryLayout.isInInbox("Eingangsrechnungen/x.pdf"))
        XCTAssertEqual(LibraryLayout.thumbnail("6d20c6"), ".thixpaper/cache/6d/6d20c6.png")
        XCTAssertEqual(LibraryLayout.text("6d20c6"), ".thixpaper/cache/6d/6d20c6.text.json")
    }

    func testPathsOfTheShareAndFreeNames() {
        let account = NASAccount(connectionID: "x", host: "nas.local:4450", share: "Daten", folder: "/Dokumente/Familienablage/", user: "", password: "")
        XCTAssertEqual(account.sharePath("Eingang/Scan.pdf"), "Dokumente/Familienablage/Eingang/Scan.pdf")
        XCTAssertEqual(account.sharePath(""), "Dokumente/Familienablage")
        XCTAssertEqual(account.address?.host, "nas.local")
        XCTAssertEqual(account.address?.port, 4450)
        XCTAssertEqual(NASShare.numbered("Scan.pdf", 1), "Scan.pdf")
        XCTAssertEqual(NASShare.numbered("Scan.pdf", 2), "Scan (2).pdf")
    }

    /// A digit too many in the port: the SMB library ends the whole app with a number that is none.
    func testOnlyAPortIsTakenAsOne() {
        let addresses: [(text: String, host: String, port: Int)] = [
            ("nas.local", "nas.local", 445), ("smb://nas.local/", "nas.local", 445), ("nas.local:1", "nas.local", 1),
            ("192.168.1.5:65535", "192.168.1.5", 65_535), ("[fe80::1]", "fe80::1", 445), ("[fe80::1]:4450", "fe80::1", 4450), ("fe80::1", "fe80::1", 445),
        ]
        for address in addresses {
            XCTAssertEqual(NASAccount.split(address.text)?.host, address.host, address.text)
            XCTAssertEqual(NASAccount.split(address.text)?.port, address.port, address.text)
        }
        for port in ["0", "-1", "65536", "99999", "99999999999999999999", "smb", ""] {
            for host in ["192.168.1.5", "[::1]"] { XCTAssertNil(NASAccount.split("\(host):\(port)")?.port, "\(host):\(port)") }
        }
    }

    func testTheOrderOfALibrary() {
        let a = PaperDocument(id: 1, title: "B", date: "2026-01-02", added: "2026-12-01T10:00:00.000Z", review: "reviewed", archiveSerialNumber: 2)
        let b = PaperDocument(id: 2, title: "a", date: "2025-05-05", added: "2026-12-02T10:00:00.000Z", review: "reviewed", archiveSerialNumber: 1)
        XCTAssertEqual(NASStore.sorted([a, b], .added).map(\.id), [2, 1])
        XCTAssertEqual(NASStore.sorted([a, b], .newest).map(\.id), [1, 2])
        XCTAssertEqual(NASStore.sorted([a, b], .oldest).map(\.id), [2, 1])
        XCTAssertEqual(NASStore.sorted([a, b], .title).map(\.id), [2, 1])
        XCTAssertEqual(NASStore.sorted([a, b], .asn).map(\.id), [2, 1])
        // range by range, documents without a number at the end
        let c = PaperDocument(id: 3, title: "c", review: "reviewed", archiveSerialNumber: 1, archiveNumberPrefix: "RE")
        let d = PaperDocument(id: 4, title: "d", review: "reviewed", archiveSerialNumber: 9, archiveNumberPrefix: "ASN")
        let none = PaperDocument(id: 5, title: "e", review: "reviewed")
        XCTAssertEqual(NASStore.sorted([none, c, d], .asn).map(\.id), [4, 3, 5])
        XCTAssertEqual(NASStore.sorted([none, c, d], .asnDesc).map(\.id), [4, 3, 5])
        XCTAssertEqual(NASStore.sorted([none, b, a], .newest).map(\.id), [1, 2, 5], "one without a date is the oldest")
        XCTAssertEqual(NASStore.sorted([a, b, none], .oldest).map(\.id), [5, 2, 1])
        // the label finds its paper
        var filter = DocumentFilter()
        filter.text = "re 0001"
        XCTAssertEqual(DocumentQuery.filtered([a, c, d], filter).map(\.id), [3])
    }
}

/// A library on a TEST NAS (`MATPAPER_NAS_HOST` + `_SHARE` + `_FOLDER` + `_USER` + `_PASSWORD`: the Samba share with MatPaper Desktop's sample library on
/// ve-docker-2). Skipped without. It puts a drawn scan into Eingang and deletes it again.
@MainActor
final class LiveLibraryTests: XCTestCase {
    private var store: NASStore!
    private var account: NASAccount!

    override func setUp() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let host = environment["MATPAPER_NAS_HOST"], !host.isEmpty, let share = environment["MATPAPER_NAS_SHARE"] else {
            throw XCTSkip("no test NAS")
        }
        let connection = Connection(id: "live-nas", kind: .nas, name: "Test", server: "", accountName: nil, host: host, share: share,
                                    folder: environment["MATPAPER_NAS_FOLDER"] ?? "", user: environment["MATPAPER_NAS_USER"] ?? "")
        Connections.setPassword(environment["MATPAPER_NAS_PASSWORD"] ?? "", for: connection.id)
        store = NASStore(connection: connection)
        account = try XCTUnwrap(Connections.nas(connection))
    }

    override func tearDown() async throws {
        store?.forget()
        AppGroup.keychain.delete("password.live-nas")
    }

    func testTheLibraryIsReadWithItsNamesSearchesTextsAndPictures() async throws {
        await store.refresh()
        await store.readingTexts?.value
        XCTAssertEqual(store.status, .idle)
        XCTAssertEqual(store.libraryName, "Familienablage")
        XCTAssertGreaterThanOrEqual(store.archive.count, 12, "MatPaper Desktop's sample: twelve filed")
        XCTAssertGreaterThanOrEqual(store.inbox.count, 3, "three in Eingang")
        XCTAssertTrue(store.names.correspondents.contains { $0.name == "Stadtwerke Lindenau" && $0.documentCount == 2 })
        XCTAssertEqual(store.searches.count, 2)

        // the saved search "Steuer 2026": tag Steuer, the year 2026
        let steuer = try XCTUnwrap(store.searches.first { $0.name == "Steuer 2026" })
        let filter = store.filter(of: steuer)
        XCTAssertEqual(filter.tags.map(\.name), ["Steuer"])
        let taxes = await store.query(filter, pending: false)
        XCTAssertFalse(taxes.isEmpty)

        // the text MatPaper Desktop recognised: "Zahnreinigung" is in the title, "GOZ" only in the text
        var text = DocumentFilter()
        text.text = "GOZ"
        let found = await store.query(text, pending: false)
        XCTAssertEqual(found.map(\.title), ["Zahnreinigung"])
        XCTAssertTrue(store.text(of: found[0])?.contains("Privatrechnung") == true)

        // the thumbnail of MatPaper Desktop's cache, one drawn here for a scan in Eingang, the file
        let thumbnail = await store.thumbnail(of: found[0])
        XCTAssertNotNil(thumbnail)
        let waiting = try XCTUnwrap(store.inbox.first)
        let drawn = await store.thumbnail(of: waiting)
        XCTAssertNotNil(drawn)
        let file = try await store.file(of: found[0])
        XCTAssertEqual(String(decoding: try Data(contentsOf: file).prefix(5), as: UTF8.self), "%PDF-")

        // a second refresh reads no sidecar again (the same files)
        let before = store.documents.count
        await store.refresh()
        XCTAssertEqual(store.documents.count, before)
    }

    func testAScanGoesIntoEingangWithItsSidecar() async throws {
        #if DEBUG
        let pdf = FileManager.default.temporaryDirectory.appendingPathComponent("nas-scan.pdf")
        try ScanPDF.make(FakeScan.images, to: pdf)
        let name = "Test-Scan \(Int(Date().timeIntervalSince1970)).pdf"
        let path = try await NASShare.with(account) { share in
            try await share.putIntoInbox(pdf, name: name, title: "Gartenbau Grünfink", generator: "MatPaper iOS Test")
        }
        XCTAssertEqual(path, "Eingang/\(name)")
        await store.refresh()
        let scan = try XCTUnwrap(store.inbox.first { $0.path == path })
        XCTAssertEqual(scan.title, "Gartenbau Grünfink")
        XCTAssertEqual(store.snapshot.files.first { $0.path == path }?.meta?.contentHash, try ContentHash.of(pdf))

        // the same name again: " (2)"
        let second = try await NASShare.with(account) { share in
            try await share.putIntoInbox(pdf, name: name, title: nil, generator: "MatPaper iOS Test")
        }
        XCTAssertEqual(second, "Eingang/\((name as NSString).deletingPathExtension) (2).pdf")

        // delete and block the second one, as MatPaper Desktop: into the trash, its content on the blocklist, a line in this iPhone's journal
        await store.refresh()
        let blocked = try XCTUnwrap(store.inbox.first { $0.path == second })
        try await store.delete(blocked, block: true)
        XCTAssertNil(store.inbox.first { $0.path == second })
        let hash = try ContentHash.of(pdf)
        try await NASShare.with(account) { share in
            let stillThere = try await share.exists(second)
            XCTAssertFalse(stillThere, "out of Eingang")
            let list = try JSONValue.parse(try await share.read(LibraryLayout.blocklist))
            XCTAssertTrue(list.object?["blocked"]?.array?.contains { $0.object?["contentHash"]?.string == hash } == true, "on the blocklist")
            let journal = String(decoding: try await share.read("\(LibraryLayout.journal)/\(LibraryDevice.id).jsonl"), as: UTF8.self)
            XCTAssertTrue(journal.contains("\"Trashed\"") && journal.contains((second as NSString).lastPathComponent), "a line of this iPhone")
            let batches = try await share.list(LibraryLayout.trash).filter(\.isFolder)
            XCTAssertFalse(batches.isEmpty, "in the trash")
        }

        try await NASShare.with(account) { share in
            for file in [path] {
                try await share.delete(file)
                try await share.delete(file + LibraryLayout.sidecarSuffix)
            }
        }
        await store.refresh()
        XCTAssertNil(store.inbox.first { $0.path == path })
        #endif
    }
}

/// What the phone writes into a library is MatPaper Desktop's shape.
final class LibraryWriteTests: XCTestCase {
    func testABlockAndAJournalLineAsThixPaperWritesThem() throws {
        let block = LibraryBlock(contentHash: "abc", name: "Werbung", originalFileName: "Werbung.pdf", blockedDate: Date(timeIntervalSince1970: 0), blockedBy: "MatPaper iOS")
        let object = try XCTUnwrap(block.json.object)
        XCTAssertEqual(object["id"], .string("abc"), "the hash is the id in a folder library")
        XCTAssertEqual(object["contentHash"], .string("abc"))
        XCTAssertEqual(object["name"], .string("Werbung"))
        XCTAssertEqual(object["originalFileName"], .string("Werbung.pdf"))
        XCTAssertEqual(object["blockedBy"], .string("MatPaper iOS"))
        XCTAssertEqual(object["blockedDate"]?.string?.hasPrefix("1970-01-01T00:00:00"), true)

        let line = LibraryJournalLine(time: Date(timeIntervalSince1970: 0), change: .trashed, path: "Eingang/Scan.pdf", device: "MatPaper iOS")
        let json = try XCTUnwrap(line.json.object)
        XCTAssertEqual(json["c"], .string("Trashed"))
        XCTAssertEqual(json["p"], .string("Eingang/Scan.pdf"))
        XCTAssertEqual(json["d"], .string("MatPaper iOS"))
        XCTAssertNil(json["f"])
        XCTAssertNotNil(json["t"]?.string.flatMap(ISO8601DateFormatter().date(from:)))

        XCTAssertEqual(LibraryLayout.trashStamp(Date(timeIntervalSince1970: 0)).count, "yyyy-MM-dd HHmmss".count)
        XCTAssertTrue(LibraryDevice.id.hasPrefix("iphone-"))
        XCTAssertEqual(LibraryDevice.id, LibraryDevice.id, "stable")
    }
}
