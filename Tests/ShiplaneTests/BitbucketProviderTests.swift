import XCTest
@testable import Shiplane

final class BitbucketProviderTests: XCTestCase {
    private func fixture(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    private func date(_ text: String) -> Date { BitbucketAPI.parseDate(text)! }

    func testReadsLoginAndWorkspaces() throws {
        XCTAssertEqual(BitbucketProvider.login(from: try fixture("bitbucket-user")), "dev-user")
        XCTAssertEqual(BitbucketProvider.workspaceSlugs(from: try fixture("bitbucket-workspaces")), ["team", "other"])
    }

    func testRepositoriesMapToSummaries() throws {
        let accountID = UUID()
        let repos = try XCTUnwrap(BitbucketProvider.summaries(from: try fixture("bitbucket-repositories"), accountID: accountID))
        XCTAssertEqual(repos.map(\.ref), [RepoRef(owner: "team", name: "app"), RepoRef(owner: "team", name: "docs")])
        XCTAssertEqual(repos.map(\.defaultBranch), ["develop", "main"])
        XCTAssertEqual(repos.map(\.isPrivate), [true, false])
        XCTAssertEqual(repos.first?.accountID, accountID)
        XCTAssertEqual(repos.first?.url, URL(string: "https://bitbucket.org/team/app"))
        XCTAssertEqual(repos.first?.pushedAt?.timeIntervalSince1970 ?? 0, date("2026-11-30T09:15:42Z").timeIntervalSince1970 + 0.123, accuracy: 0.001)
    }

    func testBranchTipsKeepHeadlineOnly() throws {
        let tips = try XCTUnwrap(BitbucketProvider.branchTips(from: try fixture("bitbucket-branches")))
        XCTAssertEqual(tips.map(\.name), ["feature/A-1", "develop"])
        XCTAssertEqual(tips.first?.tip.messageHeadline, "ekran eklendi")
        XCTAssertEqual(tips.first?.tip.committedDate, date("2026-11-30T09:10:00Z"))
    }

    func testCommitsMapToRemoteAndReleaseShapes() throws {
        let data = try fixture("bitbucket-commits")
        let remote = try XCTUnwrap(BitbucketProvider.commits(from: data))
        XCTAssertEqual(remote.map(\.oid).first, "2222222222222222222222222222222222222222")
        let release = try XCTUnwrap(BitbucketProvider.branchCommits(from: data))
        XCTAssertEqual(release.last?.commit.message, "README güncellendi")
        XCTAssertEqual(release.last?.commit.committer.date, date("2026-11-28T10:00:00Z"))
    }

    func testPullRequestStatesAndMergeDate() throws {
        let defaultCommits = try XCTUnwrap(BitbucketProvider.commits(from: try fixture("bitbucket-commits")))
        let prCommits = defaultCommits
        let pulls = try XCTUnwrap(BitbucketProvider.pullRequests(
            from: try fixture("bitbucket-pullrequests"), commits: [4: prCommits], defaultCommits: defaultCommits))
        XCTAssertEqual(pulls.map(\.state), ["OPEN", "MERGED", "CLOSED"])
        XCTAssertEqual(pulls.map(\.headRefName), ["feature/A-1", "feature/A-0", "feature/B-2"])
        XCTAssertNil(pulls[0].mergedAt)
        XCTAssertNil(pulls[0].closedAt)
        XCTAssertEqual(pulls[0].commits.count, 2)
        XCTAssertEqual(pulls[1].mergedAt, date("2026-11-29T12:00:00Z"), "merge commit date, not the later updated_on")
        XCTAssertNil(pulls[2].mergedAt)
        XCTAssertEqual(pulls[2].closedAt, date("2026-11-21T08:00:00Z"))
        XCTAssertEqual(pulls[1].url, URL(string: "https://bitbucket.org/team/app/pull-requests/3"))
    }

    func testMergedPullRequestWithoutKnownMergeCommitFallsBackToUpdatedOn() throws {
        let pulls = try XCTUnwrap(BitbucketProvider.pullRequests(from: try fixture("bitbucket-pullrequests")))
        XCTAssertEqual(pulls[1].mergedAt, date("2026-11-30T08:00:00Z"))
    }

    func testDiffstatUsesOldPathForRemovedFiles() throws {
        XCTAssertEqual(BitbucketProvider.changedPaths(from: try fixture("bitbucket-diffstat")), ["README.md", "Sources/Old.swift"])
    }

    func testCacheReusesValueUntilVersionChangesOrAges() {
        let cache = BitbucketCache.shared(for: UUID())
        let start = Date(timeIntervalSince1970: 0)
        var calls = 0
        func read(_ version: String, at offset: TimeInterval) -> Int? {
            cache.value("k", version: version, maxAge: 60, now: start.addingTimeInterval(offset)) { calls += 1; return calls }
        }
        XCTAssertEqual(read("a", at: 0), 1)
        XCTAssertEqual(read("a", at: 30), 1)
        XCTAssertEqual(read("b", at: 31), 2)
        XCTAssertEqual(read("b", at: 100), 3)
    }
}
