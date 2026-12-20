import Foundation

struct Account: Codable, Identifiable, Equatable {
    enum Kind: String, Codable {
        /// The GitHub CLI already signed in on this Mac.
        case githubCLI
        /// A GitHub personal access token kept in the Keychain, for Macs without the CLI.
        case githubToken
        /// A Bitbucket Cloud username with an API token or app password kept in the Keychain.
        case bitbucket

        var hostName: String { self == .bitbucket ? "Bitbucket" : "GitHub" }
    }

    var id = UUID()
    var kind: Kind
    var login: String?
    /// The Basic auth user name; kept apart from `login` because the API reports a different name than the one used to sign in.
    var username: String?
}

/// An installed app built from one or more repos; their pipelines get a fifth "Paket" station.
struct ReleaseTarget: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var appPath: String
    var repos: [String]

    var appURL: URL { URL(fileURLWithPath: (appPath as NSString).expandingTildeInPath) }
    func includes(_ ref: RepoRef) -> Bool { repos.contains { $0.lowercased() == ref.key } }
}

struct ShiplaneConfig: Codable, Equatable {
    var accounts: [Account]
    var scanFolders: [String]
    var releaseTargets: [ReleaseTarget]

    var scanURLs: [URL] { scanFolders.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) } }

    static let fileURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Shiplane/config.json")

    /// Documents is left out on purpose: scanning it makes macOS ask for folder access on first launch.
    static var initial: ShiplaneConfig {
        ShiplaneConfig(
            accounts: Shell.hasGitHubCLI ? [Account(kind: .githubCLI)] : [],
            scanFolders: ["~/Desktop", "~/Developer", "~/Projects"],
            releaseTargets: [])
    }

    static func load() -> ShiplaneConfig {
        guard let data = try? Data(contentsOf: fileURL),
              let config = try? JSONDecoder().decode(ShiplaneConfig.self, from: data) else { return initial }
        return config
    }

    func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(self) else { return }
        try? FileManager.default.createDirectory(at: Self.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: Self.fileURL, options: .atomic)
    }
}
