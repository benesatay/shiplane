import Foundation

struct BitbucketTransport {
    let username: String
    let secret: String

    init?(account: Account) {
        guard account.kind == .bitbucket, let username = account.username, !username.isEmpty,
              let secret = Keychain.token(for: account.id) else { return nil }
        self.username = username
        self.secret = secret
    }

    /// `path` is relative to the 2.0 API root and may carry a query.
    func get(_ path: String) -> Data? {
        guard let url = URL(string: "https://api.bitbucket.org/2.0/\(path)") else { return nil }
        var request = URLRequest(url: url)
        let credentials = Data("\(username):\(secret)".utf8).base64EncodedString()
        request.setValue("Basic \(credentials)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return HTTP.send(request)
    }
}
