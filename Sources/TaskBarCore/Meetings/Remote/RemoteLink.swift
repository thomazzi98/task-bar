import Foundation

/// The address a phone opens, which is also what the QR code holds.
public enum RemoteLink {
    public static func url(address: String, port: UInt16, token: String) -> String {
        "http://\(address):\(port)/k/\(token)"
    }

    /// How many devices are reading, in words for the card.
    public static func readers(_ count: Int) -> String {
        switch count {
        case 0: "No device connected yet"
        case 1: "1 device connected"
        default: "\(count) devices connected"
        }
    }
}

/// Why the remote view is not running when the person expected it to be, in words for the card.
public enum RemoteProblem: Equatable, Sendable {
    /// No Wi-Fi or Ethernet address worth giving out.
    case noAddress
    /// The Mac is on a network, but its address is a public or shared one, not a private one a phone
    /// on the same Wi-Fi would also have. The link is not offered.
    case addressNotPrivate
    /// The listener could not start, or stopped. `detail` is the system's own words, if it gave any.
    case couldNotListen(detail: String?)
    case networkChanged
    case sleep

    public var message: String {
        switch self {
        case .noAddress:
            "This Mac has no local network address to share. Connect to Wi-Fi or Ethernet and turn this on again."
        case .addressNotPrivate:
            "This Mac's network address is not a private one, so the answers are not offered here."
        case .couldNotListen(let detail):
            "TaskBar could not start sharing" + (detail.map { " (\($0))" } ?? "")
                + ". If macOS asked whether TaskBar may accept incoming connections, allow it and turn this on again."
        case .networkChanged:
            "The Mac's network changed, so the link stopped working. Turn this on again for a new link."
        case .sleep:
            "Turned off because the Mac went to sleep. Turn it on again for a new link."
        }
    }
}
