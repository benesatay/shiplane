import XCTest
@testable import Shiplane

final class LocalGitTests: XCTestCase {
    func testParsesScpStyleRemote() {
        XCTAssertEqual(LocalGit.parseRemote("git@github.com:owner/repo.git"), RepoRef(owner: "owner", name: "repo")) // pii-ok
    }

    func testParsesHTTPSRemoteWithoutSuffix() {
        XCTAssertEqual(LocalGit.parseRemote("https://github.com/owner/repo\n"), RepoRef(owner: "owner", name: "repo"))
    }

    func testParsesSSHURLRemote() {
        XCTAssertEqual(LocalGit.parseRemote("ssh://git@bitbucket.org/team/repo.git"), RepoRef(owner: "team", name: "repo")) // pii-ok
    }

    func testRejectsLocalPath() {
        XCTAssertNil(LocalGit.parseRemote("/srv/git/repo.git"))
    }

    func testKeyIgnoresCase() {
        XCTAssertEqual(RepoRef(owner: "Owner", name: "Repo").key, RepoRef(owner: "owner", name: "repo").key)
    }
}
