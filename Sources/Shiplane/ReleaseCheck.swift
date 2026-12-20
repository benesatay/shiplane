import Foundation

/// Compares an installed app with code that reached its repos' default branch after it was built; Markdown-only commits don't count.
final class ReleaseCheck {
    private var changesCodeBySHA: [String: Bool] = [:]

    func status(of target: ReleaseTarget, repos: [RepoSummary], providers: [UUID: any HostingProvider],
                clones: [String: URL]) -> ReleaseStatus {
        var status = ReleaseStatus(targetName: target.name)
        let info = NSDictionary(contentsOf: target.appURL.appendingPathComponent("Contents/Info.plist"))
        if let short = info?["CFBundleShortVersionString"] as? String {
            status.version = (info?["CFBundleVersion"] as? String).map { "\(short) (\($0))" } ?? short
        }
        let executableName = info?["CFBundleExecutable"] as? String ?? target.appURL.deletingPathExtension().lastPathComponent
        let executable = target.appURL.appendingPathComponent("Contents/MacOS/\(executableName)")
        guard let builtAt = try? executable.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else {
            return status
        }
        status.builtAt = builtAt
        status.delivery = DeliveryReceipt.check(executable: executable, roots: target.repos.compactMap { clones[$0.lowercased()] })
        for repo in repos where target.includes(repo.ref) {
            guard let provider = providers[repo.accountID] else { continue }
            let commits = provider.commits(of: repo, since: builtAt)
            guard let newest = commits.first(where: { changesCode(repo.ref, sha: $0.sha, provider: provider) }) else { continue }
            if status.pendingDate.map({ newest.commit.committer.date > $0 }) ?? true {
                status.pendingDate = newest.commit.committer.date
                status.pendingRepo = repo.ref
                status.pendingHeadline = newest.commit.message.components(separatedBy: "\n").first
            }
        }
        return status
    }

    private func changesCode(_ repo: RepoRef, sha: String, provider: any HostingProvider) -> Bool {
        if let cached = changesCodeBySHA[sha] { return cached }
        // An unreadable file list counts as code so a failed call can't hide a stale app; it isn't cached.
        guard let files = provider.changedFiles(of: repo, sha: sha) else { return true }
        let result = files.contains { !$0.hasSuffix(".md") }
        changesCodeBySHA[sha] = result
        return result
    }
}
