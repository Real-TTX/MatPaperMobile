import Foundation
import Network
import SMBClient

/// Errors of a NAS in words for people (the SMB library answers NT status sentences in English).
struct NASError: LocalizedError, Sendable {
    enum Kind: Sendable {
        case signIn, unreachable, notFound, readOnly, full
        /// Something the app says itself: `detail` is for people.
        case message
        /// Anything else: `detail` is what the library says, for whoever looks into it.
        case other
    }

    let kind: Kind
    let detail: String
    /// The app only wanted to look: an account that is refused then may not even open the folder.
    var onLooking = false

    var errorDescription: String? {
        switch kind {
        case .signIn: String(localized: "The NAS does not accept the name or the password.")
        case .unreachable: String(localized: "The NAS cannot be reached. Is the iPhone in the same network?")
        case .notFound: String(localized: "The share or the folder is not on the NAS.")
        case .readOnly where onLooking: String(localized: "This account may not open the folder on the NAS.")
        case .readOnly: String(localized: "This account may not write into the folder on the NAS.")
        case .full: String(localized: "The NAS is full.")
        case .message: detail
        case .other: String(localized: "The NAS reports an error. Try again.")
        }
    }

    /// `nas.local:99999`
    static var invalidPort: NASError { NASError(kind: .message, detail: String(localized: "The port of the address is not valid.")) }
    /// A document somebody moved or deleted at a computer since the list was read: the share is there, only this file is not.
    static var documentGone: NASError {
        NASError(kind: .message, detail: String(localized: "This document is no longer there. Pull down to refresh the list."))
    }
    /// A later version of MatPaper made the library: this app reads it and writes nothing into it (FORMAT.md).
    static var newerFormat: NASError {
        NASError(kind: .message, detail: String(localized: "This library has a newer format: update MatPaper on your computer and this app."))
    }

    /// Worth trying again later (the network), not a matter of the settings.
    var isTransient: Bool { kind == .unreachable }

    /// What to tell the person about something the app did with a library; nil: it was broken off, nothing to say.
    static func text(_ error: Error, onLooking isLooking: Bool = false) -> String? {
        if error is CancellationError || (error as? URLError)?.code == .cancelled { return nil }
        return (isLooking ? onLooking(error) : from(error)).localizedDescription
    }

    /// What went wrong while the app looked at something, or read it.
    static func onLooking(_ error: Error) -> NASError {
        var error = from(error)
        error.onLooking = true
        return error
    }

    /// By the type of the error: a NAS nobody can reach must never look like one that refuses, or a scan would wait for a person instead of for the network.
    static func from(_ error: Error) -> NASError {
        switch error {
        case let error as NASError:
            return error
        // no network, no such name in it, nobody answers, or the connection broke off
        case is NWError, is ConnectionError:
            return NASError(kind: .unreachable, detail: String(describing: error))
        case let answer as ErrorResponse:
            return NASError(kind: kind(ofStatus: answer.header.status), detail: String(describing: error))
        // the queue of this iPhone, in its own words
        case let error as OutboxError:
            return NASError(kind: .message, detail: error.localizedDescription)
        // a file on this iPhone: the NAS has nothing to do with it
        case is CocoaError, is POSIXError, URLError.cannotWriteToFile:
            let problem = OutboxError.from(error)
            return NASError(kind: .message, detail: problem == .unwritable ? String(localized: "The file could not be saved on this iPhone.") : problem.localizedDescription)
        case is URLError:
            return NASError(kind: .unreachable, detail: String(describing: error))
        default:
            return NASError(kind: .other, detail: String(describing: error))
        }
    }

    /// iOS does not let the app into the local network, or not yet (Apple, TN3179): the network is "down" for it, and it looks up no `nas.local` there
    /// (`kDNSServiceErr_PolicyDenied`).
    static func isKeptOutByiOS(_ error: Error) -> Bool {
        switch error as? NWError {
        case .posix(.ENETDOWN), .dns(-65570): true
        default: false
        }
    }

    /// What an NT status means here (MS-ERREF 2.3.1); the SMB library knows only some of them by name.
    static func kind(ofStatus status: UInt32) -> Kind {
        switch status {
        // no such account, a wrong or an expired password, an account that is locked, disabled or may not sign in (from here, at this hour, over the network)
        case 0xC000_0064, 0xC000_006A, 0xC000_006D ... 0xC000_0072, 0xC000_015B, 0xC000_0193, 0xC000_0224, 0xC000_0234: .signIn
        // access denied, write-protected
        case 0xC000_0022, 0xC000_00A2, 0xC000_00CA: .readOnly
        // the disk, the share of the account in it
        case 0xC000_007F, 0xC000_0044: .full
        // no such file, name, folder or share
        case 0xC000_000F, 0xC000_0034, 0xC000_003A, 0xC000_00CC: .notFound
        // it did not answer in time, the connection or the session is gone, or it takes no more of them right now
        case 0xC000_00B5, 0xC000_00C9, 0xC000_00D0, 0xC000_013B ... 0xC000_013F, 0xC000_0203, 0xC000_020C, 0xC000_020D, 0xC000_0236, 0xC000_0241,
             0xC000_035C, 0xC000_205A: .unreachable
        default: .other
        }
    }
}
