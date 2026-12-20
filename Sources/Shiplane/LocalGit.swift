import Foundation

struct LocalWorktree: Equatable {
    let repo: RepoRef
    let path: URL
    let branch: String?
    let isMainCheckout: Bool
    let dirtyFiles: Int
    let commitsAheadOfDefault: Int
    let hasUpstream: Bool
    let unpushedCommits: Int
    let lastSessionActivity: Date?
    let lastCommitDate: Date?
    /// Newest modification time among the uncommitted files; deleted files have none.
    let lastFileChange: Date?
    var sessions: [EditorSession] = []
    var changes: [LocalChange] = []

    /// The last time anyone worked here: a session or an edit, falling back to the last commit.
    var lastTouched: Date? { [lastSessionActivity, lastFileChange].compactMap { $0 }.max() ?? lastCommitDate }

    /// Label shown on the packet: the branch without its `feature/` prefix, or the folder of a detached checkout.
    var name: String {
        if let branch { return branch.replacingOccurrences(of: "feature/", with: "") }
        return path.lastPathComponent
    }
}

enum LocalGit {
    private static let skippedFolders: Set<String> = ["node_modules", "DerivedData", "build", "Pods", "Carthage", "Library"]

    /// Finds clones under the given folders, keyed by `RepoRef.key`; the shallowest clone of a repo wins.
    static func discoverClones(in folders: [URL], maxDepth: Int = 3) -> [String: URL] {
        var result: [String: URL] = [:]
        for folder in folders {
            guard let enumerator = FileManager.default.enumerator(
                at: folder, includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in enumerator {
                guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
                if skippedFolders.contains(url.lastPathComponent) || enumerator.level > maxDepth {
                    enumerator.skipDescendants()
                    continue
                }
                var isDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: url.appendingPathComponent(".git").path, isDirectory: &isDirectory),
                      isDirectory.boolValue else { continue }
                enumerator.skipDescendants()
                if let remote = Shell.git(["config", "--get", "remote.origin.url"], in: url), let ref = parseRemote(remote),
                   result[ref.key] == nil {
                    result[ref.key] = url
                }
            }
        }
        return result
    }

    /// Accepts `git@host:owner/name.git`, `ssh://git@host/owner/name` and `https://host/owner/name(.git)`.
    static func parseRemote(_ remote: String) -> RepoRef? {
        var path = remote.trimmingCharacters(in: .whitespacesAndNewlines)
        if let scheme = path.range(of: "://") {
            path = String(path[scheme.upperBound...])
            guard let slash = path.firstIndex(of: "/") else { return nil }
            path = String(path[path.index(after: slash)...])
        } else if let colon = path.firstIndex(of: ":") {
            path = String(path[path.index(after: colon)...])
        } else {
            return nil
        }
        if path.hasSuffix(".git") { path.removeLast(4) }
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count >= 2 else { return nil }
        return RepoRef(owner: parts[parts.count - 2], name: parts[parts.count - 1])
    }

    static func worktrees(of repo: RepoRef, checkout: URL, defaultBranch: String,
                          indexSource: SessionIndex = SessionIndex(home: FileManager.default.homeDirectoryForCurrentUser)) -> [LocalWorktree] {
        guard let list = Shell.git(["worktree", "list", "--porcelain"], in: checkout) else { return [] }
        var result: [LocalWorktree] = []
        for (index, block) in list.components(separatedBy: "\n\n").enumerated() {
            var path: URL?
            var branch: String?
            for line in block.split(separator: "\n") {
                if line.hasPrefix("worktree ") { path = URL(fileURLWithPath: String(line.dropFirst(9))) }
                if line.hasPrefix("branch refs/heads/") { branch = String(line.dropFirst(18)) }
            }
            guard let path, FileManager.default.fileExists(atPath: path.path) else { continue }
            result.append(inspect(repo: repo, path: path, branch: branch, isMainCheckout: index == 0, defaultBranch: defaultBranch, indexSource: indexSource))
        }
        return result
    }

    private static func inspect(repo: RepoRef, path: URL, branch: String?, isMainCheckout: Bool, defaultBranch: String,
                                indexSource: SessionIndex) -> LocalWorktree {
        let status = Shell.run("/usr/bin/git", ["status", "--porcelain", "-z", "-uall"], in: path) ?? ""
        let sessions = indexSource.sessions(at: path)
        let commit = Shell.git(["log", "-1", "--format=%ct"], in: path)
            .flatMap(TimeInterval.init).map(Date.init(timeIntervalSince1970:))
        let since = max(commit ?? .distantPast, Date().addingTimeInterval(-86400))
        let changes = indexSource.changes(status: status, root: path, sessions: sessions, since: since)
        let ahead = Int(Shell.git(["rev-list", "--count", "origin/\(defaultBranch)..HEAD"], in: path) ?? "") ?? 0
        let upstreamAhead = Shell.git(["rev-list", "--count", "@{u}..HEAD"], in: path).flatMap(Int.init)
        return LocalWorktree(
            repo: repo,
            path: path,
            branch: branch,
            isMainCheckout: isMainCheckout,
            dirtyFiles: changes.count,
            commitsAheadOfDefault: ahead,
            hasUpstream: upstreamAhead != nil,
            unpushedCommits: upstreamAhead ?? ahead,
            lastSessionActivity: sessions.first?.date,
            lastCommitDate: commit,
            lastFileChange: changes.compactMap {
                try? path.appendingPathComponent($0.file).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            }.max(),
            sessions: sessions,
            changes: changes
        )
    }
}
