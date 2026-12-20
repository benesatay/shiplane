import Foundation

final class PipelineBuilder {
    struct Input {
        let summary: RepoSummary
        let worktrees: [LocalWorktree]
        /// Every worktree on this Mac: a session may drive one repo's branch from another repo's folder.
        let allWorktrees: [LocalWorktree]
        let remote: RemoteRepo?
        let release: ReleaseStatus?
        let now: Date
    }

    /// A session counts as working while its transcript was written this recently.
    var sessionIdle: TimeInterval = 4 * 60
    var stallAfter: TimeInterval = 5 * 60
    var releaseGrace: TimeInterval = 10 * 60
    var mergedVisibleFor: TimeInterval = 2 * 3600
    var pushedVisibleFor: TimeInterval = 24 * 3600
    /// Work left alone longer than this is parked, not a session that just stopped.
    var parkedAfter: TimeInterval = 24 * 3600

    private var stageSince: [String: (stage: Stage, date: Date)] = [:]
    private var previousItems: [String: WorkItem] = [:]
    private var builtRepos: Set<String> = []
    private var runtimeEvents: [String: [FeedEvent]] = [:]

    func build(_ input: Input) -> (items: [WorkItem], feed: [FeedEvent]) {
        let summary = input.summary
        let worktrees = input.worktrees
        var branches = Set(worktrees.compactMap(\.branch))
        if let remote = input.remote {
            for pr in remote.pullRequests where pr.state == "OPEN" || isRecent(pr.mergedAt, within: mergedVisibleFor, now: input.now) {
                branches.insert(pr.headRefName)
            }
            for branch in remote.branches where isRecent(branch.commits.first?.committedDate, within: pushedVisibleFor, now: input.now) {
                branches.insert(branch.name)
            }
        }
        branches.remove(summary.defaultBranch)

        var built: [String: WorkItem] = [:]
        for branch in branches {
            let worktree = worktrees.first { $0.branch == branch }
            if let item = makeItem(input, branch: branch, worktree: worktree) { built[item.id] = item }
        }
        for worktree in worktrees where worktree.branch == nil && (worktree.dirtyFiles > 0 || worktree.commitsAheadOfDefault > 0) {
            let item = localOnlyItem(input, worktree)
            built[item.id] = item
        }
        if let tree = worktrees.first(where: { $0.branch == summary.defaultBranch }),
           tree.dirtyFiles > 0 || tree.unpushedCommits > 0,
           let item = makeItem(input, branch: summary.defaultBranch, worktree: tree) {
            built[item.id] = item
        }
        recordTransitions(summary.id, built: built, now: input.now)
        let items = built.values.sorted { ($0.stage, $0.name) < ($1.stage, $1.name) }
        let feed = (runtimeEvents[summary.id, default: []] + remoteEvents(input)).sorted { $0.date > $1.date }
        return (items, Array(feed.prefix(8)))
    }

    private func isRecent(_ date: Date?, within interval: TimeInterval, now: Date) -> Bool {
        date.map { now.timeIntervalSince($0) < interval } ?? false
    }

    // MARK: - Items

    private func makeItem(_ input: Input, branch: String, worktree: LocalWorktree?) -> WorkItem? {
        let now = input.now
        let pr = input.remote?.pullRequests.filter { $0.headRefName == branch }.max { $0.createdAt < $1.createdAt }
        let remoteBranch = input.remote?.branches.first { $0.name == branch }
        let hasLocalWork = (worktree?.dirtyFiles ?? 0) > 0 || (worktree?.unpushedCommits ?? 0) > 0
        let name = branch.replacingOccurrences(of: "feature/", with: "")
        var item = WorkItem(id: "\(input.summary.id):\(branch)", repo: input.summary.ref, name: name, branch: branch,
                            stage: .commit, detail: "", url: pr?.url)
        var entered = now

        if let worktree, hasLocalWork {
            entered = worktree.lastTouched ?? now
            item.detail = [
                worktree.dirtyFiles > 0 ? "\(worktree.dirtyFiles) dosya değişti, commit yok" : nil,
                worktree.unpushedCommits > 0 ? "\(worktree.unpushedCommits) commit push edilmedi" : nil
            ].compactMap { $0 }.joined(separator: " · ")
        } else if let pr, let mergedAt = pr.mergedAt {
            // Without a package to wait for, a merge is the end of the line; the feed keeps the record.
            guard let release = input.release else { return nil }
            entered = mergedAt
            item.stage = .merge
            if let builtAt = release.builtAt, builtAt > mergedAt, release.delivery != .different, release.delivery != .pending {
                item.stage = .release
                item.detail = release.delivery == .matches ? "#\(pr.number) teslim edildi" : "#\(pr.number) sonrası paket · tarihe göre"
                entered = builtAt
            } else {
                item.detail = "#\(pr.number) merge edildi, paket bekliyor"
            }
        } else if let pr, pr.state == "OPEN" {
            item.stage = .pullRequest
            item.detail = "#\(pr.number) \(pr.title)"
            entered = pr.createdAt
        } else if let remoteBranch, pr == nil || pr?.state == "CLOSED" {
            if pr?.state == "CLOSED", worktree == nil { return nil }
            item.stage = .push
            item.detail = "push edildi, PR yok"
            item.url = remoteBranch.commits.first?.url
            entered = remoteBranch.commits.first?.committedDate ?? now
        } else if let worktree, input.remote != nil {
            item.detail = "yeni branch, değişiklik yok"
            entered = worktree.lastTouched ?? now
        } else {
            // Without remote details a clean branch can't be placed; it shows up once the details arrive.
            return nil
        }

        if stageSince[item.id]?.stage != item.stage {
            stageSince[item.id] = (item.stage, entered)
        }
        settle(&item, pr: pr, input: input)
        return item
    }

    private func localOnlyItem(_ input: Input, _ worktree: LocalWorktree) -> WorkItem {
        let folder = worktree.path.lastPathComponent
        var item = WorkItem(
            id: "\(input.summary.id):\(folder)", repo: input.summary.ref, name: worktree.name, branch: folder, stage: .commit,
            detail: worktree.dirtyFiles > 0 ? "\(worktree.dirtyFiles) dosya değişti, branch yok" : "\(worktree.commitsAheadOfDefault) commit, branch yok")
        if stageSince[item.id] == nil {
            stageSince[item.id] = (.commit, worktree.lastTouched ?? input.now)
        }
        settle(&item, pr: nil, input: input)
        return item
    }

    private func sessionActivity(for item: WorkItem, in worktrees: [LocalWorktree]) -> Date? {
        worktrees
            .filter { $0.branch == item.branch || ($0.branch == nil && $0.path.lastPathComponent == item.branch) }
            .compactMap(\.lastSessionActivity)
            .max()
    }

    private func settle(_ item: inout WorkItem, pr: PullRequest?, input: Input) {
        let since = stageSince[item.id]?.date ?? input.now
        item.since = since
        item.stalledReason = stallReason(item, since: since, pr: pr, input: input)
        let waitsOnPerson = item.stage != .release && item.stage != .merge
        item.isParked = waitsOnPerson && input.now.timeIntervalSince(since) >= parkedAfter && !isWorking(item, input: input)
    }

    private func isWorking(_ item: WorkItem, input: Input) -> Bool {
        sessionActivity(for: item, in: item.branch == input.summary.defaultBranch ? input.worktrees : input.allWorktrees).map { input.now.timeIntervalSince($0) < sessionIdle } ?? false
    }

    private func stallReason(_ item: WorkItem, since: Date, pr: PullRequest?, input: Input) -> String? {
        let now = input.now
        switch item.stage {
        case .release:
            return nil
        case .merge:
            guard input.release != nil else { return nil }
            return now.timeIntervalSince(since) > releaseGrace ? "Merge edildi, paket yenilenmedi" : nil
        default:
            break
        }
        if pr?.mergeable == "CONFLICTING" { return "Çakışma var, merge edilemiyor" }
        let working = isWorking(item, input: input)
        let waited = now.timeIntervalSince(since)
        guard !working, waited > stallAfter, waited < parkedAfter else { return nil }
        switch item.stage {
        case .commit:
            return item.detail.contains("commit yok") || item.detail.contains("branch yok") ? "Commit edilmeden durdu" : "Push edilmeden durdu"
        case .push:
            return "PR açılmadan durdu"
        default:
            return "Merge edilmeden durdu"
        }
    }

    // MARK: - Feed

    private func recordTransitions(_ repoID: String, built: [String: WorkItem], now: Date) {
        defer {
            previousItems = previousItems.filter { !$0.key.hasPrefix("\(repoID):") }.merging(built) { $1 }
            builtRepos.insert(repoID)
        }
        // The first build only learns the current state; there is no transition to report yet.
        guard builtRepos.contains(repoID) else { return }
        var events = runtimeEvents[repoID, default: []]
        for item in built.values {
            let old = previousItems[item.id]
            let enteredCommit = old?.stage != item.stage && item.stage == .commit
            let newUnpushed = old?.detail != item.detail && item.stage == .commit && item.detail.contains("push edilmedi")
            if enteredCommit || newUnpushed {
                events.append(event(item, symbol: Stage.commit.symbol, text: "\(item.name) · \(item.detail)", now: now))
            }
            if let reason = item.stalledReason, old?.stalledReason != reason {
                events.append(event(item, symbol: "pause.circle", text: "\(item.name) · \(reason)", now: now))
            }
        }
        runtimeEvents[repoID] = Array(events.suffix(20))
    }

    private func event(_ item: WorkItem, symbol: String, text: String, now: Date) -> FeedEvent {
        FeedEvent(id: "rt-\(item.id)-\(now.timeIntervalSince1970)-\(symbol)", date: now, symbol: symbol, text: text, url: item.url)
    }

    private func remoteEvents(_ input: Input) -> [FeedEvent] {
        var events: [FeedEvent] = []
        let repoID = input.summary.id
        if let remote = input.remote {
            for pr in remote.pullRequests {
                events.append(FeedEvent(id: "\(repoID)-pr\(pr.number)-o", date: pr.createdAt, symbol: Stage.pullRequest.symbol,
                                        text: "#\(pr.number) açıldı · \(pr.title)", url: pr.url))
                if let merged = pr.mergedAt {
                    events.append(FeedEvent(id: "\(repoID)-pr\(pr.number)-m", date: merged, symbol: Stage.merge.symbol,
                                            text: "#\(pr.number) merge edildi", url: pr.url))
                } else if let closed = pr.closedAt {
                    events.append(FeedEvent(id: "\(repoID)-pr\(pr.number)-c", date: closed, symbol: "xmark.circle",
                                            text: "#\(pr.number) kapatıldı", url: pr.url))
                }
            }
            events += commitEvents(remote, defaultBranch: input.summary.defaultBranch)
        }
        if let builtAt = input.release?.builtAt, let release = input.release {
            events.append(FeedEvent(id: "\(repoID)-release-\(builtAt.timeIntervalSince1970)", date: builtAt, symbol: Stage.release.symbol,
                                    text: "\(release.targetName) paketi yenilendi · \(release.version)"))
        }
        return events
    }

    /// A branch's history also holds the default-branch commits it started from, so a commit is credited to its PR first.
    private func commitEvents(_ remote: RemoteRepo, defaultBranch: String) -> [FeedEvent] {
        let defaultCommits = remote.branches.first { $0.name == defaultBranch }?.commits ?? []
        let defaultOIDs = Set(defaultCommits.map(\.oid))
        var sources = remote.pullRequests.map { ($0.headRefName, $0.commits) }
        sources += remote.branches.filter { $0.name != defaultBranch }.map { ($0.name, $0.commits.filter { !defaultOIDs.contains($0.oid) }) }
        sources.append((defaultBranch, defaultCommits))
        var seen = Set<String>()
        var events: [FeedEvent] = []
        for (branch, commits) in sources {
            for commit in commits where !isMergeCommit(commit.messageHeadline) && seen.insert(commit.oid).inserted {
                let label = branch.replacingOccurrences(of: "feature/", with: "")
                events.append(FeedEvent(id: commit.oid, date: commit.committedDate, symbol: Stage.push.symbol,
                                        text: "\(label) · \(commit.messageHeadline)", url: commit.url))
            }
        }
        return events
    }

    /// GitHub and Bitbucket word their merge commits differently; the PR's own event already covers them.
    private func isMergeCommit(_ headline: String) -> Bool {
        headline.hasPrefix("Merge pull request") || headline.hasPrefix("Merged in ")
    }
}
