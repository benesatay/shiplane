import Foundation

struct GitHubProvider: HostingProvider {
    let account: Account
    let transport: GitHubTransport

    init?(account: Account) {
        guard let transport = GitHubTransport(account: account) else { return nil }
        self.account = account
        self.transport = transport
    }

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    // MARK: - Repository list

    private struct ListResponse: Decodable {
        let data: DataField
        struct DataField: Decodable { let viewer: Viewer }
        struct Viewer: Decodable {
            let login: String
            let repositories: Nodes
        }
        struct Nodes: Decodable { let nodes: [Repository] }
        struct Repository: Decodable {
            let name: String
            let owner: Owner
            let isPrivate: Bool
            let isArchived: Bool
            let pushedAt: Date?
            let url: URL
            let defaultBranchRef: Branch?
        }
        struct Owner: Decodable { let login: String }
        struct Branch: Decodable { let name: String }
    }

    func repositories() -> (login: String, repos: [RepoSummary])? {
        let query = """
        query { viewer { login repositories(first: 100, orderBy: {field: PUSHED_AT, direction: DESC}, \
        ownerAffiliations: [OWNER, COLLABORATOR, ORGANIZATION_MEMBER]) { nodes { name owner { login } \
        isPrivate isArchived pushedAt url defaultBranchRef { name } } } } }
        """
        guard let data = transport.graphQL(query),
              let response = try? Self.decoder.decode(ListResponse.self, from: data) else { return nil }
        let repos = response.data.viewer.repositories.nodes.filter { !$0.isArchived }.map {
            RepoSummary(
                ref: RepoRef(owner: $0.owner.login, name: $0.name), accountID: account.id, isPrivate: $0.isPrivate,
                pushedAt: $0.pushedAt, url: $0.url, defaultBranch: $0.defaultBranchRef?.name ?? "main")
        }
        return (response.data.viewer.login, repos)
    }

    // MARK: - Branches and pull requests

    private struct DetailsResponse: Decodable {
        let data: [String: Repository?]
        struct Repository: Decodable {
            let refs: Nodes<RemoteBranch>
            let pullRequests: Nodes<PullRequest>
        }
        struct Nodes<T: Decodable>: Decodable { let nodes: [T] }
    }

    private static let detailsFragment = """
    fragment R on Repository {
      refs(refPrefix: "refs/heads/", first: 8, orderBy: {field: TAG_COMMIT_DATE, direction: DESC}) {
        nodes { name target { ... on Commit { history(first: 6) { nodes { oid messageHeadline committedDate url } } } } }
      }
      pullRequests(first: 12, orderBy: {field: UPDATED_AT, direction: DESC}) {
        nodes { number title state mergeable createdAt mergedAt closedAt headRefName url commitNodes: commits(last: 6) { nodes { commit { oid messageHeadline committedDate url } } } }
      }
    }
    """

    /// One GraphQL call for all repos keeps a refresh at one rate-limit point.
    func details(_ refs: [RepoRef]) -> [String: RemoteRepo]? {
        guard !refs.isEmpty else { return [:] }
        let aliases = refs.enumerated().map { index, ref in
            "r\(index): repository(owner: \(Self.quoted(ref.owner)), name: \(Self.quoted(ref.name))) { ...R }"
        }
        let query = "query {\n\(aliases.joined(separator: "\n"))\n}\n\(Self.detailsFragment)"
        guard let data = transport.graphQL(query),
              let response = try? Self.decoder.decode(DetailsResponse.self, from: data) else { return nil }
        var result: [String: RemoteRepo] = [:]
        for (index, ref) in refs.enumerated() {
            guard let repository = response.data["r\(index)"] ?? nil else { continue }
            result[ref.key] = RemoteRepo(ref: ref, branches: repository.refs.nodes, pullRequests: repository.pullRequests.nodes)
        }
        return result
    }

    private static func quoted(_ value: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [value])) ?? Data("[\"\"]".utf8)
        return String(String(decoding: data, as: UTF8.self).dropFirst().dropLast())
    }

    // MARK: - Default branch commits for release checks

    private struct CommitFiles: Decodable {
        let files: [File]
        struct File: Decodable { let filename: String }
    }

    func commits(of repo: RepoSummary, since: Date) -> [BranchCommit] {
        let since = ISO8601DateFormatter().string(from: since)
        let path = "repos/\(repo.ref.id)/commits?sha=\(repo.defaultBranch)&since=\(since)&per_page=30"
        guard let data = transport.rest(path) else { return [] }
        return (try? Self.decoder.decode([BranchCommit].self, from: data)) ?? []
    }

    func changedFiles(of repo: RepoRef, sha: String) -> [String]? {
        guard let data = transport.rest("repos/\(repo.id)/commits/\(sha)"),
              let files = try? Self.decoder.decode(CommitFiles.self, from: data) else { return nil }
        return files.files.map(\.filename)
    }
}
