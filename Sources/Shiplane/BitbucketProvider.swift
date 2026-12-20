import Foundation

struct BitbucketProvider: HostingProvider {
    let account: Account
    let transport: BitbucketTransport

    private static let listingMaxAge: TimeInterval = 120
    private static let detailsMaxAge: TimeInterval = 600
    private static let prCommitsWithin: TimeInterval = 24 * 3600
    private static let maxPRsWithCommits = 4

    init?(account: Account) {
        guard let transport = BitbucketTransport(account: account) else { return nil }
        self.account = account
        self.transport = transport
    }

    private var cache: BitbucketCache { .shared(for: account.id) }

    // MARK: - Repository list

    func repositories() -> (login: String, repos: [RepoSummary])? {
        cache.value("listing", version: "", maxAge: Self.listingMaxAge) { fetchListing() }
    }

    private func fetchListing() -> (login: String, repos: [RepoSummary])? {
        guard let userData = transport.get("user"), let login = Self.login(from: userData),
              let workspaceData = transport.get("user/workspaces?pagelen=100"),
              let workspaces = Self.workspaceSlugs(from: workspaceData) else { return nil }
        var repos: [RepoSummary] = []
        for workspace in workspaces {
            guard let data = transport.get("repositories/\(Self.encoded(workspace))?role=member&sort=-updated_on&pagelen=100"),
                  let page = Self.summaries(from: data, accountID: account.id) else { return nil }
            repos += page.filter { repo in !repos.contains { $0.id == repo.id } }
        }
        let sorted = repos.sorted { ($0.pushedAt ?? .distantPast) > ($1.pushedAt ?? .distantPast) }
        return (login, Array(sorted.prefix(100)))
    }

    // MARK: - Branches and pull requests

    /// Each repo costs three to seven calls, so details are refetched only after `updated_on` moves or they age out.
    func details(_ refs: [RepoRef]) -> [String: RemoteRepo]? {
        guard !refs.isEmpty else { return [:] }
        let known = repositories()?.repos ?? []
        var result: [String: RemoteRepo] = [:]
        for ref in refs {
            let summary = known.first { $0.ref == ref }
            let version = summary?.pushedAt.map { "\($0.timeIntervalSince1970)" } ?? ""
            let remote = cache.value("details:\(ref.key)", version: version, maxAge: Self.detailsMaxAge) {
                fetchDetails(ref, defaultBranch: summary?.defaultBranch ?? "main")
            }
            if let remote { result[ref.key] = remote }
        }
        return result.isEmpty ? nil : result
    }

    private func fetchDetails(_ ref: RepoRef, defaultBranch: String, now: Date = Date()) -> RemoteRepo? {
        let base = Self.repoPath(ref)
        let states = "state=OPEN&state=MERGED&state=DECLINED&state=SUPERSEDED"
        guard let branchData = transport.get("\(base)/refs/branches?sort=-target.date&pagelen=8"),
              let tips = Self.branchTips(from: branchData),
              let prData = transport.get("\(base)/pullrequests?\(states)&sort=-updated_on&pagelen=12"),
              let pulls = try? BitbucketAPI.decoder.decode(BitbucketAPI.Page<BitbucketAPI.PullRequest>.self, from: prData).values
        else { return nil }
        let defaultCommits = transport.get("\(base)/commits/\(Self.encoded(defaultBranch))?pagelen=6").flatMap(Self.commits(from:)) ?? []
        let withCommits = pulls.filter { $0.state == "OPEN" || now.timeIntervalSince($0.updated_on) < Self.prCommitsWithin }
            .prefix(Self.maxPRsWithCommits).map(\.id)
        var prCommits: [Int: [RemoteCommit]] = [:]
        for id in withCommits {
            prCommits[id] = transport.get("\(base)/pullrequests/\(id)/commits?pagelen=6").flatMap(Self.commits(from:)) ?? []
        }
        var branches = tips.map { name, tip in
            Self.branch(name: name, commits: name == defaultBranch && !defaultCommits.isEmpty ? defaultCommits : [tip])
        }
        if !defaultCommits.isEmpty, !tips.contains(where: { $0.name == defaultBranch }) {
            branches.append(Self.branch(name: defaultBranch, commits: defaultCommits))
        }
        let pullRequests = pulls.map { Self.pullRequest(from: $0, commits: prCommits[$0.id] ?? [], defaultCommits: defaultCommits) }
        return RemoteRepo(ref: ref, branches: branches, pullRequests: pullRequests)
    }

    // MARK: - Default branch commits for release checks

    func commits(of repo: RepoSummary, since: Date) -> [BranchCommit] {
        let version = repo.pushedAt.map { "\($0.timeIntervalSince1970)" } ?? ""
        let all = cache.value("commits:\(repo.id)", version: version, maxAge: Self.detailsMaxAge) {
            transport.get("\(Self.repoPath(repo.ref))/commits/\(Self.encoded(repo.defaultBranch))?pagelen=30").flatMap(Self.branchCommits(from:))
        }
        return (all ?? []).filter { $0.commit.committer.date >= since }
    }

    func changedFiles(of repo: RepoRef, sha: String) -> [String]? {
        transport.get("\(Self.repoPath(repo))/diffstat/\(Self.encoded(sha))?pagelen=100").flatMap(Self.changedPaths(from:))
    }

    // MARK: - Parsing

    static func login(from data: Data) -> String? {
        try? BitbucketAPI.decoder.decode(BitbucketAPI.User.self, from: data).username
    }

    static func workspaceSlugs(from data: Data) -> [String]? {
        try? BitbucketAPI.decoder.decode(BitbucketAPI.Page<BitbucketAPI.WorkspaceAccess>.self, from: data).values.map(\.workspace.slug)
    }

    static func summaries(from data: Data, accountID: UUID) -> [RepoSummary]? {
        guard let page = try? BitbucketAPI.decoder.decode(BitbucketAPI.Page<BitbucketAPI.Repository>.self, from: data) else { return nil }
        return page.values.compactMap { repo in
            let parts = repo.full_name.split(separator: "/", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return nil }
            return RepoSummary(
                ref: RepoRef(owner: parts[0], name: parts[1]), accountID: accountID, isPrivate: repo.is_private,
                pushedAt: repo.updated_on, url: repo.links.html.href, defaultBranch: repo.mainbranch?.name ?? "main")
        }
    }

    static func commits(from data: Data) -> [RemoteCommit]? {
        try? BitbucketAPI.decoder.decode(BitbucketAPI.Page<BitbucketAPI.Commit>.self, from: data).values.map(remoteCommit)
    }

    static func branchTips(from data: Data) -> [(name: String, tip: RemoteCommit)]? {
        try? BitbucketAPI.decoder.decode(BitbucketAPI.Page<BitbucketAPI.Ref>.self, from: data).values.map { ($0.name, remoteCommit($0.target)) }
    }

    static func branchCommits(from data: Data) -> [BranchCommit]? {
        try? BitbucketAPI.decoder.decode(BitbucketAPI.Page<BitbucketAPI.Commit>.self, from: data).values.map {
            BranchCommit(sha: $0.hash, commit: .init(message: $0.message, committer: .init(date: $0.date)))
        }
    }

    static func changedPaths(from data: Data) -> [String]? {
        try? BitbucketAPI.decoder.decode(BitbucketAPI.Page<BitbucketAPI.DiffStat>.self, from: data).values.compactMap { $0.new?.path ?? $0.old?.path }
    }

    static func pullRequests(from data: Data, commits: [Int: [RemoteCommit]] = [:], defaultCommits: [RemoteCommit] = []) -> [PullRequest]? {
        try? BitbucketAPI.decoder.decode(BitbucketAPI.Page<BitbucketAPI.PullRequest>.self, from: data).values.map {
            pullRequest(from: $0, commits: commits[$0.id] ?? [], defaultCommits: defaultCommits)
        }
    }

    /// Bitbucket has no merge date, so the merge commit's date is used when it is among the recent default-branch commits.
    static func pullRequest(from pull: BitbucketAPI.PullRequest, commits: [RemoteCommit], defaultCommits: [RemoteCommit]) -> PullRequest {
        let state = switch pull.state {
        case "OPEN": "OPEN"
        case "MERGED": "MERGED"
        default: "CLOSED"
        }
        let mergeDate = pull.merge_commit.flatMap { merge in defaultCommits.first { $0.oid.hasPrefix(merge.hash) }?.committedDate }
        let mergedAt = state == "MERGED" ? (mergeDate ?? pull.updated_on) : nil
        return PullRequest(
            number: pull.id, title: pull.title, state: state, mergeable: "UNKNOWN", createdAt: pull.created_on,
            mergedAt: mergedAt, closedAt: state == "OPEN" ? nil : (mergedAt ?? pull.updated_on), headRefName: pull.source.branch.name,
            url: pull.links.html.href, commitNodes: .init(nodes: commits.map { .init(commit: $0) }))
    }

    private static func remoteCommit(_ commit: BitbucketAPI.Commit) -> RemoteCommit {
        let headline = commit.message.components(separatedBy: "\n").first ?? commit.message
        return RemoteCommit(oid: commit.hash, messageHeadline: headline, committedDate: commit.date, url: commit.links.html.href)
    }

    private static func branch(name: String, commits: [RemoteCommit]) -> RemoteBranch {
        RemoteBranch(name: name, target: .init(history: .init(nodes: commits)))
    }

    private static func repoPath(_ ref: RepoRef) -> String { "repositories/\(encoded(ref.owner))/\(encoded(ref.name))" }

    private static func encoded(_ segment: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove("/")
        return segment.addingPercentEncoding(withAllowedCharacters: allowed) ?? segment
    }
}
