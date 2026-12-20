import Foundation

protocol HostingProvider {
    func repositories() -> (login: String, repos: [RepoSummary])?
    func details(_ refs: [RepoRef]) -> [String: RemoteRepo]?
    func commits(of repo: RepoSummary, since: Date) -> [BranchCommit]
    func changedFiles(of repo: RepoRef, sha: String) -> [String]?
}

enum HostingProviders {
    static func make(for account: Account) -> (any HostingProvider)? {
        switch account.kind {
        case .githubCLI, .githubToken: GitHubProvider(account: account)
        case .bitbucket: BitbucketProvider(account: account)
        }
    }
}
