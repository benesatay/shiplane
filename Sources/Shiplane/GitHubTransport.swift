import Foundation

enum GitHubTransport {
    case cli
    case token(String)

    init?(account: Account) {
        switch account.kind {
        case .githubCLI:
            guard Shell.hasGitHubCLI else { return nil }
            self = .cli
        case .githubToken:
            guard let token = Keychain.token(for: account.id) else { return nil }
            self = .token(token)
        case .bitbucket:
            return nil
        }
    }

    /// Returns the response body, or nil on any failure (network, HTTP status, CLI exit code).
    func graphQL(_ query: String) -> Data? {
        switch self {
        case .cli:
            return Shell.run(Shell.gh, ["api", "graphql", "-f", "query=\(query)"]).map { Data($0.utf8) }
        case .token(let token):
            var request = URLRequest(url: URL(string: "https://api.github.com/graphql")!)
            request.httpMethod = "POST"
            request.httpBody = try? JSONSerialization.data(withJSONObject: ["query": query])
            return Self.send(request, token: token)
        }
    }

    func rest(_ path: String) -> Data? {
        switch self {
        case .cli:
            return Shell.run(Shell.gh, ["api", path]).map { Data($0.utf8) }
        case .token(let token):
            guard let url = URL(string: "https://api.github.com/\(path)") else { return nil }
            return Self.send(URLRequest(url: url), token: token)
        }
    }

    private static func send(_ request: URLRequest, token: String) -> Data? {
        var request = request
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        return HTTP.send(request)
    }
}
