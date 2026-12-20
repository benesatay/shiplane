import SwiftUI
import XCTest
@testable import Shiplane

final class LocalStatusTests: XCTestCase {
    private func temporaryRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return root
    }

    func testMenuInputUsesOnlySuccessfulEditsInThisCheckout() throws {
        let home = try temporaryRoot()
        let checkout = home.appendingPathComponent("repo")
        try FileManager.default.createDirectory(at: checkout, withIntermediateDirectories: true)
        XCTAssertNotNil(Shell.git(["init", "-b", "main"], in: checkout))
        let repo = URL(fileURLWithPath: try XCTUnwrap(Shell.git(["rev-parse", "--show-toplevel"], in: checkout)))
        let claude = home.appendingPathComponent(".claude/projects/" + repo.path.replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ".", with: "-"))
        let codex = home.appendingPathComponent(".codex/sessions")
        for directory in [claude, codex] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        for name in ["shared", "single", "other file", "sub\nline"] {
            try Data("edit".utf8).write(to: repo.appendingPathComponent(name))
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let now = Date()
        let timestamp = formatter.string(from: now)
        let log = codex.appendingPathComponent("thread.jsonl")
        let database = home.appendingPathComponent(".codex/state_5.sqlite")
        let sql = """
        CREATE TABLE threads(id TEXT, updated_at INTEGER, rollout_path TEXT, cwd TEXT, archived INTEGER);
        INSERT INTO threads VALUES ('thread',\(Int(now.timeIntervalSince1970)),'\(log.path)','\(repo.path)',0),
        ('elsewhere',1,'\(log.path)','\(repo.path)-other',0);
        """
        XCTAssertNotNil(Shell.run("/usr/bin/sqlite3", [database.path, sql]))
        let patch = """
        {"timestamp":"\(timestamp)","type":"event_msg","payload":{"type":"patch_apply_end","success":true,"changes":{"\(repo.path)/shared":{},"\(repo.path)/single":{}}}}
        {"timestamp":"\(timestamp)","type":"event_msg","payload":{"type":"patch_apply_end","success":false,"changes":{"\(repo.path)/other file":{}}}}
        """
        try Data(patch.utf8).write(to: log)
        let edit = """
        {"timestamp":"\(timestamp)","cwd":"\(repo.path)","toolUseResult":{"type":"create","filePath":"\(repo.path)/shared"}}
        """
        try Data(edit.utf8).write(to: claude.appendingPathComponent("session.jsonl"))
        let ref = RepoRef(owner: "team", name: "repo")
        let index = SessionIndex(home: home)
        let trees = LocalGit.worktrees(of: ref, checkout: repo, defaultBranch: "main", indexSource: index)
        let tree = try XCTUnwrap(trees.first)
        XCTAssertEqual(tree.path.path, repo.path)
        XCTAssertEqual(index.sessions(at: repo).count, 2)
        XCTAssertEqual(tree.dirtyFiles, 4)
        XCTAssertEqual(Set(tree.sessions.map(\.tool)), ["Claude", "Codex"])
        let changes = Dictionary(uniqueKeysWithValues: tree.changes.map { ($0.file, $0.attribution) })
        XCTAssertEqual(changes["other file"], "Oturum bilinmiyor")
        XCTAssertEqual(changes["sub\nline"], "Oturum bilinmiyor")
        XCTAssertEqual(changes["single"], "Codex · thread")
        XCTAssertTrue(changes["shared"]?.hasPrefix("Birden çok oturum") == true)
        let summary = RepoSummary(ref: ref, accountID: UUID(), isPrivate: true, pushedAt: nil, url: repo, defaultBranch: "main")
        let input = PipelineBuilder.Input(summary: summary, worktrees: trees, allWorktrees: trees, remote: nil, release: nil, now: now)
        let items = PipelineBuilder().build(input).items
        XCTAssertEqual(items.map(\.branch), ["main"])
        XCTAssertNil(items.first?.stalledReason)
        let renamed = index.changes(status: "R  new\0old\0 M next\0", root: repo, sessions: [], since: now)
        XCTAssertEqual(renamed.map(\.file), ["new", "next"])
    }

    @MainActor
    func testExpandedMenuLaysOutLocalChanges() throws {
        let root = try temporaryRoot()
        let ref = RepoRef(owner: "team", name: "repo")
        let summary = RepoSummary(ref: ref, accountID: UUID(), isPrivate: true, pushedAt: nil, url: root, defaultBranch: "main")
        let tree = LocalWorktree(repo: ref, path: root, branch: "main", isMainCheckout: true, dirtyFiles: 1,
                                 commitsAheadOfDefault: 0, hasUpstream: false, unpushedCommits: 0,
                                 lastSessionActivity: nil, lastCommitDate: nil, lastFileChange: Date(),
                                 changes: [LocalChange(file: "example.swift")])
        func height(_ trees: [LocalWorktree]) -> CGFloat {
            let state = RepoState(summary: summary, hasDetails: true, localWork: trees)
            let row = RepoRowView(state: state, isExpanded: true, onToggle: {}).frame(width: 396)
            return NSHostingView(rootView: row).fittingSize.height
        }
        XCTAssertGreaterThan(height([tree]), height([]))
    }

    func testReleaseUsesInstalledBytesAndPendingMarker() throws {
        let root = try temporaryRoot()
        let git = root.appendingPathComponent(".git")
        let mac = root.appendingPathComponent("Example.app/Contents/MacOS")
        for directory in [git, mac] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let exe = mac.appendingPathComponent("Example")
        let target = ReleaseTarget(name: "Example", appPath: root.appendingPathComponent("Example.app").path, repos: ["Team/Repo"])
        func status() -> ReleaseStatus {
            ReleaseCheck().status(of: target, repos: [], providers: [:], clones: ["team/repo": root])
        }
        XCTAssertEqual(status().title, "Paket bulunamadı")
        try Data("abc".utf8).write(to: exe)
        XCTAssertFalse(status().isCurrent)
        let receipt = git.appendingPathComponent("delivery-installed.json")
        try Data("{}".utf8).write(to: receipt)
        XCTAssertEqual(status().delivery, .unknown)
        let json = #"{"sha256":"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"}"#
        try Data(json.utf8).write(to: receipt)
        XCTAssertTrue(status().isCurrent)
        try Data("abd".utf8).write(to: exe)
        XCTAssertEqual(status().delivery, .different)
        XCTAssertTrue(status().isStale)
        try Data().write(to: git.appendingPathComponent("delivery-pending"))
        XCTAssertEqual(status().delivery, .pending)
    }
}
