import XCTest
@testable import Shiplane

final class PipelineBuilderTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let ref = RepoRef(owner: "owner", name: "repo")
    private let url = URL(string: "https://example.com")!

    private var summary: RepoSummary {
        RepoSummary(ref: ref, accountID: UUID(), isPrivate: true, pushedAt: now, url: url, defaultBranch: "main")
    }

    private func pullRequest(state: String, mergedAt: Date? = nil, mergeable: String = "MERGEABLE") -> PullRequest {
        PullRequest(number: 7, title: "İş", state: state, mergeable: mergeable, createdAt: now.addingTimeInterval(-600),
                    mergedAt: mergedAt, closedAt: mergedAt, headRefName: "feature/A-1", url: url,
                    commitNodes: .init(nodes: []))
    }

    private func worktree(branch: String?, dirtyFiles: Int = 0, session: Date? = nil, fileChange: Date? = nil,
                          lastCommit: Date? = nil, isMain: Bool = false) -> LocalWorktree {
        LocalWorktree(repo: ref, path: URL(fileURLWithPath: "/tmp/\(branch ?? "detached")"), branch: branch, isMainCheckout: isMain,
                      dirtyFiles: dirtyFiles, commitsAheadOfDefault: 0, hasUpstream: false, unpushedCommits: 0,
                      lastSessionActivity: session, lastCommitDate: lastCommit ?? now.addingTimeInterval(-3600),
                      lastFileChange: fileChange)
    }

    private func build(worktrees: [LocalWorktree] = [], pullRequests: [PullRequest] = [], release: ReleaseStatus? = nil) -> [WorkItem] {
        let remote = RemoteRepo(ref: ref, branches: [], pullRequests: pullRequests)
        return PipelineBuilder().build(.init(summary: summary, worktrees: worktrees, allWorktrees: worktrees,
                                             remote: remote, release: release, now: now)).items
    }

    func testOpenPullRequestSitsAtPRStation() {
        let items = build(pullRequests: [pullRequest(state: "OPEN")])
        XCTAssertEqual(items.map(\.stage), [.pullRequest])
        XCTAssertEqual(items.first?.name, "A-1")
    }

    func testMergeBeforeBuildIsDelivered() {
        let release = ReleaseStatus(targetName: "App", builtAt: now.addingTimeInterval(-60))
        let items = build(pullRequests: [pullRequest(state: "MERGED", mergedAt: now.addingTimeInterval(-120))], release: release)
        XCTAssertEqual(items.map(\.stage), [.release])
        XCTAssertNil(items.first?.stalledReason)
    }

    func testOldMergeWithStaleAppStalls() {
        let release = ReleaseStatus(targetName: "App", builtAt: now.addingTimeInterval(-7200))
        let items = build(pullRequests: [pullRequest(state: "MERGED", mergedAt: now.addingTimeInterval(-1800))], release: release)
        XCTAssertEqual(items.first?.stage, .merge)
        XCTAssertEqual(items.first?.stalledReason, "Merge edildi, paket yenilenmedi")
    }

    func testMergeWithoutReleaseTargetLeavesTheLineButStaysInFeed() {
        let remote = RemoteRepo(ref: ref, branches: [],
                                pullRequests: [pullRequest(state: "MERGED", mergedAt: now.addingTimeInterval(-1800))])
        let result = PipelineBuilder().build(.init(summary: summary, worktrees: [], allWorktrees: [],
                                                   remote: remote, release: nil, now: now))
        XCTAssertTrue(result.items.isEmpty)
        XCTAssertTrue(result.feed.contains { $0.text.contains("#7 merge edildi") })
    }

    func testConflictingPullRequestStalls() {
        let items = build(pullRequests: [pullRequest(state: "OPEN", mergeable: "CONFLICTING")])
        XCTAssertEqual(items.first?.stalledReason, "Çakışma var, merge edilemiyor")
    }

    func testDirtyWorktreeWithIdleSessionStalls() {
        let items = build(worktrees: [worktree(branch: "feature/A-2", dirtyFiles: 3, session: now.addingTimeInterval(-900))])
        XCTAssertEqual(items.first?.stage, .commit)
        XCTAssertEqual(items.first?.stalledReason, "Commit edilmeden durdu")
    }

    func testDirtyWorktreeWithLiveSessionKeepsMoving() {
        let items = build(worktrees: [worktree(branch: "feature/A-2", dirtyFiles: 3, session: now.addingTimeInterval(-30))])
        XCTAssertEqual(items.first?.stage, .commit)
        XCTAssertNil(items.first?.stalledReason)
    }

    func testWorkUntouchedForDaysIsParkedNotStalled() {
        let items = build(worktrees: [worktree(branch: "feature/A-2", dirtyFiles: 3, session: now.addingTimeInterval(-3 * 86400))])
        XCTAssertEqual(items.first?.stage, .commit)
        XCTAssertNil(items.first?.stalledReason)
        XCTAssertEqual(items.first?.isParked, true)
    }

    func testEditsMadeWeeksAgoAreParkedAndNotOnTheWay() {
        let weeksAgo = now.addingTimeInterval(-49 * 86400)
        let items = build(worktrees: [worktree(branch: "feature/A-2", dirtyFiles: 8, fileChange: weeksAgo,
                                               lastCommit: now.addingTimeInterval(-200 * 86400))])
        XCTAssertEqual(items.first?.since, weeksAgo)
        XCTAssertEqual(items.first?.isParked, true)
        XCTAssertEqual(RepoState(summary: summary, items: items).activeCount, 0)
    }

    func testRecentEditOnOldBranchStallsInsteadOfParking() {
        let items = build(worktrees: [worktree(branch: "feature/A-2", dirtyFiles: 2, fileChange: now.addingTimeInterval(-900),
                                               lastCommit: now.addingTimeInterval(-200 * 86400))])
        XCTAssertEqual(items.first?.stalledReason, "Commit edilmeden durdu")
        XCTAssertEqual(items.first?.isParked, false)
    }

    func testMergeAwaitingReleaseIsStillOnTheWay() {
        let release = ReleaseStatus(targetName: "App", builtAt: now.addingTimeInterval(-600))
        let items = build(pullRequests: [pullRequest(state: "MERGED", mergedAt: now.addingTimeInterval(-120))], release: release)
        XCTAssertEqual(RepoState(summary: summary, items: items, release: release).activeCount, 1)
    }

    func testDefaultBranchOnlyShowsPendingWork() {
        XCTAssertTrue(build(worktrees: [worktree(branch: "main", isMain: true)]).isEmpty)
        XCTAssertEqual(build(worktrees: [worktree(branch: "main", dirtyFiles: 2, isMain: true)]).first?.stage, .commit)
    }

    func testMainAheadWithoutEditsDoesNotBorrowAnotherReposSession() {
        let main = LocalWorktree(repo: ref, path: url, branch: "main", isMainCheckout: true, dirtyFiles: 0,
                                 commitsAheadOfDefault: 1, hasUpstream: true, unpushedCommits: 1,
                                 lastSessionActivity: nil, lastCommitDate: now.addingTimeInterval(-600), lastFileChange: nil)
        let other = worktree(branch: "main", session: now)
        let result = PipelineBuilder().build(.init(summary: summary, worktrees: [main], allWorktrees: [main, other],
                                                   remote: nil, release: nil, now: now))
        XCTAssertEqual(result.items.first?.stalledReason, "Push edilmeden durdu")
    }

    func testCleanBranchWithoutRemoteDetailsIsSkipped() {
        let items = PipelineBuilder().build(.init(summary: summary, worktrees: [worktree(branch: "feature/A-3")],
                                                  allWorktrees: [], remote: nil, release: nil, now: now)).items
        XCTAssertTrue(items.isEmpty)
    }

    func testMergeCommitsOfBothHostsStayOutOfFeed() {
        let headlines = ["Merge pull request #7 from owner/feature/A-1", "Merged in feature/A-1 (pull request #7)", "ekran eklendi"]
        let commits = headlines.enumerated().map { index, headline in
            RemoteCommit(oid: "\(index)", messageHeadline: headline, committedDate: now.addingTimeInterval(-60), url: url)
        }
        let remote = RemoteRepo(ref: ref, branches: [RemoteBranch(name: "main", target: .init(history: .init(nodes: commits)))], pullRequests: [])
        let feed = PipelineBuilder().build(.init(summary: summary, worktrees: [], allWorktrees: [], remote: remote, release: nil, now: now)).feed
        XCTAssertEqual(feed.map(\.id), ["2"])
    }
}
