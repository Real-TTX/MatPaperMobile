import Foundation

/// What this run of the app knows about a connection: the settings say it, for a server as for a NAS.
enum ConnectionState: Equatable {
    /// Nobody has asked it yet: what the app shows of it was kept from an earlier start.
    case unknown
    case checking
    case connected
    case offline
    case signedOut
    case failed(String)

    init(_ status: PaperStore.Status, isSignedOut: Bool, isReached: Bool) {
        guard !isSignedOut else {
            self = .signedOut
            return
        }
        switch status {
        case .loading: self = .checking
        case .idle: self = isReached ? .connected : .unknown
        case .offline: self = .offline
        case .signedOut: self = .signedOut
        case .failed(let message): self = .failed(message)
        }
    }

    /// Nil: nothing is known.
    var text: String? {
        switch self {
        case .unknown: nil
        case .checking: String(localized: "Connecting …")
        case .connected: String(localized: "Connected")
        case .offline: String(localized: "Not reachable")
        case .signedOut: String(localized: "Signed out")
        case .failed(let message): message
        }
    }

    var isProblem: Bool {
        switch self {
        case .offline, .signedOut, .failed: true
        case .unknown, .checking, .connected: false
        }
    }

    /// Opening its page asks again: nothing is known, or it did not work a while ago.
    var isWorthAsking: Bool { self == .unknown || isProblem && self != .signedOut }
}

/// What a list shows in place of its rows. "Nothing there" is said only once somebody has looked: before that it loads, or it could not be loaded.
enum ListState: Equatable {
    case loading
    case failed(String)
    case signedOut
    case empty
    case filled

    /// `isKnown`: the list was read at least once, now or at an earlier start.
    init(count: Int, isKnown: Bool, status: PaperStore.Status) {
        guard count == 0 else {
            self = .filled
            return
        }
        guard !isKnown else {
            self = .empty
            return
        }
        switch status {
        case .idle, .loading: self = .loading
        case .offline(let message), .failed(let message): self = .failed(message)
        case .signedOut: self = .signedOut
        }
    }

    /// The middle of the page says what is wrong: no line above the list that says it again.
    var isProblem: Bool {
        switch self {
        case .failed, .signedOut: true
        case .loading, .empty, .filled: false
        }
    }
}

enum StatusText {
    /// A document that was never opened here, and nobody to bring it.
    static var notOpenedBefore: String { String(localized: "Offline you can only open documents you have opened on this iPhone before.") }
}
