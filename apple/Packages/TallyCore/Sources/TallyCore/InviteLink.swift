import Foundation

/// What someone needs to join a workspace: where it lives, and a code that works once.
public struct InviteLink: Sendable, Equatable {
    public var server: URL
    public var code: String

    public init(server: URL, code: String) {
        self.server = server
        self.code = code
    }

    /// Reads a pasted link, a scanned code, or a `tally://` URL the system opened.
    public init?(_ text: String) {
        guard let parts = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme == "tally", parts.host == "join",
              let code = parts.queryItems?.first(where: { $0.name == "code" })?.value, !code.isEmpty,
              let address = parts.queryItems?.first(where: { $0.name == "server" })?.value,
              let server = URL(string: address), server.scheme == "http" || server.scheme == "https", server.host() != nil
        else {
            return nil
        }
        self.init(server: server, code: code)
    }

    public var url: URL {
        var parts = URLComponents()
        parts.scheme = "tally"
        parts.host = "join"
        parts.queryItems = [URLQueryItem(name: "server", value: server.absoluteString), URLQueryItem(name: "code", value: code)]
        return parts.url!
    }
}

public enum TallyCloud {
    public static let url = URL(string: "https://tally.weisssolutions.org")!
    public static let privacy = url.appending(path: "privacy/")
    public static let terms = url.appending(path: "terms/")

    public static func mode(for server: URL) -> WorkspaceConnectionMode {
        server.host() == url.host() ? .cloud : .selfHosted
    }
}
