import Foundation
import MatKit

/// What an error means for the person, in the words every app of the family uses (MatKit README › What went wrong). Nil: nothing to say, the app or the person stopped it.
enum ErrorText {
    static func of(_ error: Error) -> String? {
        switch MatProblem(error) {
        case .cancelled: return nil
        case .unreachable: return String(localized: "The server cannot be reached.")
        case .noEncryption: return String(localized: "An encrypted connection to this server is not possible at this address. If it is in your own network, enter its IP address.")
        case .plainHTTPRefused: return String(localized: "Without https the app connects only in your own network, and there best by the IP address of the server, for example 192.168.1.20. Otherwise the address must start with https://.")
        case .certificate: return String(localized: "The certificate of this server is not valid. Ask whoever runs the server.")
        case .otherService: return String(localized: "The server did not answer as MatPaper does. Please try again later.")
        case .busy: return String(localized: "The server has a problem right now. Please try again later.")
        case .tooLarge: return String(localized: "This is too large for the server or a proxy in front of it.")
        case .signedOut: return String(localized: "The server no longer accepts this iPhone. Connect it again.")
        case .expired: return String(localized: "The code expired. Please connect again.")
        case .denied: return String(localized: "The sign-in was refused in the browser.")
        case .refused(let message): return message
        }
    }

    /// While connecting to `server`: its address itself may be wrong. `service` is what should answer there (its name, "MatCloud").
    static func connecting(_ error: Error, to server: URL, service: String = "MatPaper") -> String? {
        switch MatProblem(error) {
        case .unreachable where MatServer.isInOwnNetwork(server):
            return String(localized: "The server cannot be reached. Check the address, the network and whether MatPaper may use the local network: Settings › Privacy & Security › Local Network.")
        case .unreachable: return String(localized: "The server cannot be reached. Check the address and the network.")
        case .noEncryption where MatServer.withoutEncryption(server) != nil:
            return String(localized: "An encrypted connection to this server is not possible at this address. In your own network you can connect without encryption. Others in this network could then read along.")
        case .otherService, .signedOut: return String(localized: "There is no \(service) at this address, or the server needs an update.")
        default: return of(error)
        }
    }
}
