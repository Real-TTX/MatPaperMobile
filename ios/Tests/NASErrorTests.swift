import Network
import SMBClient
import XCTest
@testable import MatPaper

/// What an error of the SMB library means: above all whether a scan waits for the network, or for a person.
final class NASErrorTests: XCTestCase {
    /// An answer of the NAS with this NT status, as it comes over the wire: the head of an SMB2 message (the status in its bytes 8 to 11) and an empty body.
    private func answer(_ status: UInt32) -> ErrorResponse {
        var data = Data([0xFE]) + Data("SMB".utf8) + Data([64, 0, 0, 0])
        withUnsafeBytes(of: status.littleEndian) { data.append(contentsOf: $0) }
        return ErrorResponse(data: data + Data(count: 64 - data.count) + Data([9, 0, 0, 0, 0, 0, 0, 0, 0]))
    }

    func testEveryErrorHasItsKind() {
        let table: [(Error, NASError.Kind)] = [
            // `nas.local` away from home: "-65554: NoSuchRecord"
            (NWError.dns(-65554), .unreachable),
            (NWError.posix(.ECONNREFUSED), .unreachable), (NWError.posix(.ENETDOWN), .unreachable), (NWError.posix(.ETIMEDOUT), .unreachable),
            (NWError.posix(.ECANCELED), .unreachable), (NWError.tls(-9806), .unreachable),
            (ConnectionError.disconnected, .unreachable), (ConnectionError.cancelled, .unreachable), (ConnectionError.unknown, .unreachable),
            (URLError(.timedOut), .unreachable),
            // the session of a NAS that restarted, one that is too busy
            (answer(0xC000_0203), .unreachable), (answer(0xC000_035C), .unreachable), (answer(0xC000_00C9), .unreachable), (answer(0xC000_00B5), .unreachable),
            (answer(0xC000_006D), .signIn), (answer(0xC000_006A), .signIn), (answer(0xC000_0071), .signIn), (answer(0xC000_0072), .signIn),
            (answer(0xC000_0234), .signIn), (answer(0xC000_0193), .signIn),
            (answer(0xC000_0022), .readOnly), (answer(0xC000_00A2), .readOnly),
            (answer(0xC000_007F), .full), (answer(0xC000_0044), .full),
            (answer(0xC000_0034), .notFound), (answer(0xC000_003A), .notFound), (answer(0xC000_00CC), .notFound), (answer(0xC000_000F), .notFound),
            // the file is open on a computer, a name it does not take
            (answer(0xC000_0043), .other), (answer(0xC000_0033), .other),
            (NASError(kind: .full, detail: ""), .full),
            // the iPhone itself: no space, a file that is gone
            (CocoaError(.fileWriteOutOfSpace), .message), (CocoaError(.fileNoSuchFile), .message), (POSIXError(.ENOSPC), .message),
            (URLError(.cannotWriteToFile), .message), (OutboxError.full, .message),
        ]
        for (error, kind) in table {
            XCTAssertEqual(NASError.from(error).kind, kind, "\(error)")
        }
    }

    func testOnlyTheNetworkIsWorthWaitingFor() {
        for error in [NWError.dns(-65554), ConnectionError.disconnected, answer(0xC000_0203)] as [Error] {
            XCTAssertTrue(NASError.from(error).isTransient, "\(error)")
        }
        for error in [answer(0xC000_006D), answer(0xC000_007F), answer(0xC000_0043), CocoaError(.fileWriteOutOfSpace)] as [Error] {
            XCTAssertFalse(NASError.from(error).isTransient, "\(error)")
        }
    }

    /// iOS asks the person whether the app may use the local network, and refuses it meanwhile: the first contact with a NAS waits for the answer.
    func testTheFirstContactWaitsForThePersonToAllowIt() async throws {
        for refusal in [NWError.posix(.ENETDOWN), .dns(-65570)] {
            var asked = 0
            let shares = try await NASProbe.firstContact(pause: .milliseconds(1)) { () -> [String] in
                asked += 1
                if asked < 4 { throw refusal }
                return ["Daten"]
            }
            XCTAssertEqual(shares, ["Daten"])
            XCTAssertEqual(asked, 4, "\(refusal)")
        }
        // not allowed, or no network at all; for a slip in the name or a wrong password nobody waits
        for (error, times) in [(NWError.posix(.ENETDOWN), 6), (NWError.dns(-65554), 1), (answer(0xC000_006D), 1)] as [(Error, Int)] {
            var asked = 0
            do {
                _ = try await NASProbe.firstContact(pause: .milliseconds(1)) { () -> [String] in
                    asked += 1
                    throw error
                }
                XCTFail("came through: \(error)")
            } catch let last {
                XCTAssertEqual(NASError.from(last).kind, NASError.from(error).kind)
            }
            XCTAssertEqual(asked, times, "\(error)")
        }
    }

    /// Nobody reads what the SMB library says, only what the app makes of it.
    func testNoRawTextIsShown() throws {
        for error in [NWError.dns(-65554), ConnectionError.unknown, answer(0xC000_0043), answer(0xC000_0427), POSIXError(.EIO)] as [Error] {
            let failure = NASError.from(error)
            let text = try XCTUnwrap(failure.errorDescription)
            XCTAssertFalse(text.contains(String(describing: error)), text)
            XCTAssertFalse(text.contains("0x") || text.contains("disk I/O"), text)
        }
        XCTAssertEqual(NASError.from(CocoaError(.fileWriteOutOfSpace)).errorDescription, OutboxError.full.errorDescription)
    }
}

/// A NAS that does not answer: the app gives up on it, whatever it waits for.
final class PatienceTests: XCTestCase {
    private let account = NASAccount(connectionID: "x", host: "nas.local", share: "Daten", folder: "Ablage", user: "", password: "")
    private let disk = FakeShare()

    private func share(_ patience: Patience) -> NASShare { NASShare(account: account, files: disk, patience: patience) }

    private func isGivenUp(_ work: () async throws -> Void, file: StaticString = #filePath, line: UInt = #line) async {
        let start = ContinuousClock.now
        do {
            try await work()
            XCTFail("came through", file: file, line: line)
        } catch {
            XCTAssertEqual((error as? NASError)?.kind, .unreachable, "\(error)", file: file, line: line)
        }
        XCTAssertLessThan(start.duration(to: .now), .seconds(5), file: file, line: line)
    }

    func testANASThatIsSwitchedOffIsGivenUpOn() async throws {
        disk.stop(.connect, reached: XCTestExpectation(description: "asked"))
        await isGivenUp { try await share(Patience(opening: 0.2)).open() }
        XCTAssertFalse(disk.isConnected)

        // it is back
        try await share(Patience(opening: 0.2)).open()
        XCTAssertTrue(disk.isConnected)
    }

    func testAnAnswerThatNeverComesIsGivenUpOn() async throws {
        disk.put("%PDF", "Ablage/Brief.pdf")
        let share = share(Patience(answer: 0.2))
        try await share.open()
        disk.stop(.read, reached: XCTestExpectation(description: "asked"))
        await isGivenUp { _ = try await share.read("Brief.pdf") }
        // the connection is gone: nothing waits on it any more
        await isGivenUp { _ = try await share.read("Brief.pdf") }
    }

    /// A large file may take as long as it needs, as long as it goes on.
    func testAFileThatGoesOnIsWaitedFor() async throws {
        disk.put("%PDF", "Ablage/Brief.pdf")
        disk.pieces = (6, 0.15)
        let share = share(Patience(answer: 0.5))
        try await share.open()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).pdf")
        try await share.download("Brief.pdf", to: file)
        XCTAssertEqual(try Data(contentsOf: file), Data("%PDF".utf8))
        try FileManager.default.removeItem(at: file)
    }

    /// A scan goes out in one large piece: over a slow line its answer takes longer than that to a question.
    func testAFileOverASlowLineIsWaitedFor() async throws {
        disk.put("%PDF", "Ablage/Brief.pdf")
        disk.writing = 0.4
        let share = share(Patience(answer: 0.1, slowest: 200))
        try await share.open()
        try await share.write(Data(count: 900), to: "Scan.pdf")
        XCTAssertEqual(disk.files["Ablage/Scan.pdf"]?.count, 900)

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).pdf")
        try Data(count: 800).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let path = try await share.putIntoInbox(file, name: "Brief.pdf", title: nil, generator: "Test")
        XCTAssertEqual(disk.files["Ablage/" + path]?.count, 800, "all of it")

        await isGivenUp { try await share.write(Data(count: 10), to: "Notiz.txt") }
        XCTAssertEqual(Patience().answer(to: 0), Patience().answer)
        XCTAssertEqual(Patience().answer(to: 100_000_000), Patience().answer(to: 8 << 20), "a NAS takes no more at once")
    }
}
