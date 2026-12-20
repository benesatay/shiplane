import Foundation

@MainActor
final class Monitor: ObservableObject {
    @Published private(set) var repos: [RepoState] = []
    @Published private(set) var config: ShiplaneConfig
    @Published private(set) var lastRemoteRefresh: Date?
    @Published private(set) var remoteError: String?
    @Published var expandedID: String? {
        didSet {
            guard let expandedID, expandedID != oldValue, remote[expandedID] == nil else { return }
            refreshRemote()
        }
    }

    /// Repos fetched in detail on each remote refresh; the rest only show their last push.
    nonisolated private static let maxDetailed = 10
    nonisolated private static let hotWithin: TimeInterval = 24 * 3600

    private var summaries: [RepoSummary] = []
    private var clones: [String: URL] = [:]
    private var worktrees: [String: [LocalWorktree]] = [:]
    private var remote: [String: RemoteRepo] = [:]
    private var releases: [UUID: ReleaseStatus] = [:]
    private let builder = PipelineBuilder()
    private let releaseCheck = ReleaseCheck()
    private var timers: [Timer] = []
    private var remoteInFlight = false
    private var remoteQueued = false
    private var localInFlight = false

    init(config: ShiplaneConfig = .load()) {
        self.config = config
    }

    var stalledCount: Int { repos.reduce(0) { $0 + $1.stalledCount } }
    var activeCount: Int { repos.reduce(0) { $0 + $1.activeCount } }
    var staleReleases: [ReleaseStatus] { releases.values.filter { $0.isStale } }

    func start() {
        guard timers.isEmpty else { return }
        refreshLocal(full: true)
        refreshRemote()
        timers = [
            Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in Task { @MainActor in self?.refreshLocal(full: false) } },
            Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in Task { @MainActor in self?.refreshLocal(full: true) } },
            Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in Task { @MainActor in self?.refreshRemote() } },
        ]
    }

    func refreshNow() {
        refreshLocal(full: true)
        refreshRemote()
    }

    func updateConfig(_ change: (inout ShiplaneConfig) -> Void) {
        var updated = config
        change(&updated)
        guard updated != config else { return }
        config = updated
        updated.save()
        refreshNow()
    }

    func loadOnce() {
        clones = LocalGit.discoverClones(in: config.scanURLs)
        let fetched = Self.fetchRemote(config: config, hot: { _ in [] }, check: releaseCheck, clones: clones)
        summaries = fetched.summaries
        worktrees = Self.inspect(clones: clones, summaries: summaries, only: nil)
        let refs = hotRefs(now: Date())
        let detailed = Self.fetchRemote(config: config, hot: { _ in refs }, check: releaseCheck, clones: clones)
        apply(detailed)
    }

    /// Writes one refresh to standard output; this is the `--dump` command's output, not a debug log.
    func dump() {
        loadOnce()
        var lines: [String] = []
        lines.append("hesaplar: \(config.accounts.map { "\($0.kind.rawValue)=\($0.login ?? "?")" }) klon: \(clones.count) hata: \(remoteError ?? "-")")
        for release in releases.values {
            lines.append("paket: \(release.targetName) \(release.version) durum=\(release.title) bekleyen=\(release.pendingHeadline ?? "-")")
        }
        for repo in repos {
            let activity = repo.lastActivity.map { ISO8601DateFormatter().string(from: $0) } ?? "-"
            lines.append("repo: \(repo.summary.ref.id) son=\(activity) yerel=\(repo.localPath?.path ?? "-") ayrıntı=\(repo.hasDetails)")
            for item in repo.items { lines.append("  iş: \(item.name) [\(item.stage.title)] \(item.detail) durdu=\(item.stalledReason ?? "-")") }
            for event in repo.feed.prefix(3) { lines.append("  akış: \(event.date) \(event.text)") }
        }
        FileHandle.standardOutput.write(Data((lines.joined(separator: "\n") + "\n").utf8))
    }

    // MARK: - Local

    private func refreshLocal(full: Bool) {
        guard !localInFlight else { return }
        localInFlight = true
        let folders = config.scanURLs
        let knownClones = clones
        let summaries = summaries
        let only = full ? nil : Set(hotRefs(now: Date()).map(\.key))
        Task {
            let (newClones, inspected) = await Task.detached {
                let clones = full ? LocalGit.discoverClones(in: folders) : knownClones
                return (clones, Self.inspect(clones: clones, summaries: summaries, only: only))
            }.value
            localInFlight = false
            clones = newClones
            worktrees = full ? inspected : worktrees.merging(inspected) { $1 }
            rebuild()
        }
    }

    nonisolated private static func inspect(clones: [String: URL], summaries: [RepoSummary], only: Set<String>?) -> [String: [LocalWorktree]] {
        var result: [String: [LocalWorktree]] = [:]
        for summary in summaries {
            guard let checkout = clones[summary.id], only?.contains(summary.id) ?? true else { continue }
            result[summary.id] = LocalGit.worktrees(of: summary.ref, checkout: checkout, defaultBranch: summary.defaultBranch)
        }
        return result
    }

    // MARK: - Remote

    private struct RemoteResult {
        var summaries: [RepoSummary] = []
        var logins: [UUID: String] = [:]
        var details: [String: RemoteRepo] = [:]
        var releases: [UUID: ReleaseStatus] = [:]
        var error: String?
    }

    private func refreshRemote() {
        guard !remoteInFlight else {
            remoteQueued = true
            return
        }
        remoteInFlight = true
        let config = config
        let check = releaseCheck
        let clones = clones
        let expanded = expandedID
        let worktrees = worktrees
        Task {
            let result = await Task.detached {
                Self.fetchRemote(config: config, hot: { summaries in
                    Self.hotRefs(summaries: summaries, worktrees: worktrees, config: config, expanded: expanded, now: Date())
                }, check: check, clones: clones)
            }.value
            remoteInFlight = false
            apply(result)
            if remoteQueued {
                remoteQueued = false
                refreshRemote()
            }
        }
    }

    nonisolated private static func fetchRemote(
        config: ShiplaneConfig, hot: ([RepoSummary]) -> [RepoRef], check: ReleaseCheck, clones: [String: URL]
    ) -> RemoteResult {
        var result = RemoteResult()
        guard !config.accounts.isEmpty else {
            result.error = "Hesap ekli değil"
            return result
        }
        var providers: [UUID: any HostingProvider] = [:]
        for account in config.accounts {
            guard let provider = HostingProviders.make(for: account), let listing = provider.repositories() else {
                result.error = "\(account.kind.hostName)'a ulaşılamadı"
                continue
            }
            providers[account.id] = provider
            result.logins[account.id] = listing.login
            for repo in listing.repos where !result.summaries.contains(where: { $0.id == repo.id }) {
                result.summaries.append(repo)
            }
        }
        let wanted = Set(hot(result.summaries).map(\.key))
        for (accountID, provider) in providers {
            let refs = result.summaries.filter { $0.accountID == accountID && wanted.contains($0.id) }.map(\.ref)
            guard let details = provider.details(refs) else {
                let host = config.accounts.first { $0.id == accountID }?.kind.hostName ?? "GitHub"
                result.error = "\(host) ayrıntıları alınamadı"
                continue
            }
            result.details.merge(details) { $1 }
        }
        for target in config.releaseTargets {
            result.releases[target.id] = check.status(of: target, repos: result.summaries, providers: providers, clones: clones)
        }
        return result
    }

    private func apply(_ result: RemoteResult) {
        remoteError = result.error
        lastRemoteRefresh = Date()
        let firstListing = summaries.isEmpty && !result.summaries.isEmpty
        if !result.summaries.isEmpty { summaries = result.summaries }
        if firstListing && !clones.isEmpty && worktrees.isEmpty { refreshLocal(full: true) }
        remote.merge(result.details) { $1 }
        releases = result.releases
        let logins = result.logins
        let renamed = config.accounts.contains { logins[$0.id] != nil && logins[$0.id] != $0.login }
        if renamed {
            updateConfigSilently { config in
                for index in config.accounts.indices where logins[config.accounts[index].id] != nil {
                    config.accounts[index].login = logins[config.accounts[index].id]
                }
            }
        }
        rebuild()
    }

    private func updateConfigSilently(_ change: (inout ShiplaneConfig) -> Void) {
        change(&config)
        config.save()
    }

    // MARK: - Hot repos

    private func hotRefs(now: Date) -> [RepoRef] {
        Self.hotRefs(summaries: summaries, worktrees: worktrees, config: config, expanded: expandedID, now: now)
    }

    /// The expanded repo, release-tracked repos and recently active ones, newest first.
    nonisolated private static func hotRefs(
        summaries: [RepoSummary], worktrees: [String: [LocalWorktree]], config: ShiplaneConfig, expanded: String?, now: Date
    ) -> [RepoRef] {
        let ranked = summaries
            .map { ($0, lastActivity($0, worktrees: worktrees[$0.id] ?? [])) }
            .sorted { ($0.1 ?? .distantPast) > ($1.1 ?? .distantPast) }
        var result: [RepoRef] = []
        func add(_ summary: RepoSummary) { if !result.contains(summary.ref) { result.append(summary.ref) } }
        if let expanded = summaries.first(where: { $0.id == expanded }) { add(expanded) }
        for (summary, _) in ranked where config.releaseTargets.contains(where: { $0.includes(summary.ref) }) {
            add(summary)
        }
        for (summary, activity) in ranked where activity.map({ now.timeIntervalSince($0) < hotWithin }) ?? false {
            add(summary)
        }
        return Array(result.prefix(maxDetailed))
    }

    nonisolated private static func lastActivity(_ summary: RepoSummary, worktrees: [LocalWorktree]) -> Date? {
        ([summary.pushedAt] + worktrees.map(\.lastSessionActivity) + worktrees.map(\.lastFileChange) + worktrees.map(\.lastCommitDate)).compactMap { $0 }.max()
    }

    // MARK: - State

    private func rebuild() {
        let now = Date()
        let allWorktrees = worktrees.values.flatMap { $0 }
        var states: [RepoState] = []
        for summary in summaries {
            let target = config.releaseTargets.first { $0.includes(summary.ref) }
            let release = target.map { releases[$0.id] ?? ReleaseStatus(targetName: $0.name) }
            let local = worktrees[summary.id] ?? []
            let built = builder.build(.init(summary: summary, worktrees: local, allWorktrees: allWorktrees,
                                            remote: remote[summary.id], release: release, now: now))
            states.append(RepoState(
                summary: summary, localPath: clones[summary.id], items: built.items, feed: built.feed, release: release,
                lastActivity: Self.lastActivity(summary, worktrees: local), hasDetails: remote[summary.id] != nil,
                localWork: local.filter { !$0.changes.isEmpty || !$0.sessions.isEmpty }))
        }
        repos = states.sorted { ($0.lastActivity ?? .distantPast) > ($1.lastActivity ?? .distantPast) }
    }
}
