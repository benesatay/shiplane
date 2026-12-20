import Foundation

enum Stage: Int, CaseIterable, Identifiable, Comparable {
    case commit, push, pullRequest, merge, release

    var id: Int { rawValue }
    var title: String { ["Commit", "Push", "PR", "Merge", "Paket"][rawValue] }
    var symbol: String {
        ["smallcircle.filled.circle", "icloud.and.arrow.up", "arrow.triangle.pull", "arrow.triangle.merge", "shippingbox"][rawValue]
    }

    static func < (lhs: Stage, rhs: Stage) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// A repository on a hosting service. Hosts treat owner and name case-insensitively, so `key` is the lookup form.
struct RepoRef: Hashable, Codable {
    let owner: String
    let name: String

    var id: String { "\(owner)/\(name)" }
    var key: String { id.lowercased() }
}

struct RepoSummary: Identifiable, Equatable {
    let ref: RepoRef
    let accountID: UUID
    let isPrivate: Bool
    let pushedAt: Date?
    let url: URL
    let defaultBranch: String

    var id: String { ref.key }
}

struct WorkItem: Identifiable, Equatable {
    let id: String
    let repo: RepoRef
    let name: String
    let branch: String
    var stage: Stage
    var detail: String
    var stalledReason: String?
    var url: URL?
    var since: Date?
    /// Left alone long enough that it is not a session in progress; it is neither stalled nor counted as on the way.
    var isParked = false
}

struct FeedEvent: Identifiable, Equatable {
    let id: String
    let date: Date
    let symbol: String
    let text: String
    var url: URL?
}

/// Whether an installed app was built after the newest code that reached the default branch of its repos.
struct ReleaseStatus: Equatable {
    var targetName = ""
    var version = "?"
    var builtAt: Date?
    var pendingHeadline: String?
    var pendingRepo: RepoRef?
    var pendingDate: Date?

    var delivery: DeliveryReceipt = .unknown
    var isStale: Bool { pendingDate != nil || delivery == .different || delivery == .pending }
    var isCurrent: Bool { !isStale && delivery == .matches }

    var title: String {
        if builtAt == nil { return "Paket bulunamadı" }
        if delivery == .pending { return "Kurulum bekliyor" }
        if delivery == .different { return "Teslimden farklı" }
        if pendingDate != nil { return "Yeni kod var" }
        return isCurrent ? "Teslimle aynı" : "Teslim doğrulanamadı"
    }
}

struct RepoState: Identifiable, Equatable {
    let summary: RepoSummary
    var localPath: URL?
    var items: [WorkItem] = []
    var feed: [FeedEvent] = []
    var release: ReleaseStatus?
    var lastActivity: Date?
    var hasDetails = false
    var localWork: [LocalWorktree] = []

    var id: String { summary.id }
    var stalledCount: Int { items.filter { $0.stalledReason != nil }.count }
    var activeCount: Int { items.filter { $0.stage != .release && !$0.isParked }.count }
    var stages: [Stage] { release == nil ? Stage.allCases.filter { $0 != .release } : Stage.allCases }
}
