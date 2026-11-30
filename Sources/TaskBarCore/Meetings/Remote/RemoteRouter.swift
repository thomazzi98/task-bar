import Foundation

/// Where a request goes.
public enum RemoteRoute: Equatable, Sendable {
    /// The page itself.
    case page
    /// The Server-Sent Events stream of answers.
    case events
    /// An empty reply, for the page to ask whether its link still works.
    case ping
    /// Any path that is not this meeting's, whether the token is wrong or missing or the path is
    /// something else entirely. All of them get the same reply.
    case notFound
    case methodNotAllowed
}

/// Decides what a request is asking for. The only thing it serves is under `/k/<token>`.
public struct RemoteRouter: Sendable {
    public let token: String

    public init(token: String) {
        self.token = token
    }

    public func route(_ request: RemoteRequest) -> RemoteRoute {
        // Before the path, so the status never depends on whether the path was right.
        guard request.method == "GET" else { return .methodNotAllowed }
        // A router that was never given a token serves nothing: an empty one would match `/k//`.
        guard !token.isEmpty else { return .notFound }

        // Matched exactly, as sent: no decoding, no `..`, no normalising. Anything that is not
        // exactly one of these paths is not found.
        let parts = request.path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        let candidate = parts.count > 2 ? parts[2] : ""
        // Always compared, so a path that is wrong in another way takes as long as one that is not.
        let tokenMatches = RemoteToken.constantTimeEquals(candidate, token)
        guard tokenMatches, parts.count >= 3, parts.count <= 4, parts[0].isEmpty, parts[1] == "k" else { return .notFound }
        if parts.count == 3 { return .page }
        switch parts[3] {
        case "": return .page
        case "events": return .events
        case "ping": return .ping
        default: return .notFound
        }
    }
}
