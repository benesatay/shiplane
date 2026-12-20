import Foundation

struct RemoteRepo {
    let ref: RepoRef
    let branches: [RemoteBranch]
    let pullRequests: [PullRequest]
}

struct RemoteCommit: Decodable, Equatable {
    let oid: String
    let messageHeadline: String
    let committedDate: Date
    let url: URL
}

struct RemoteBranch: Decodable {
    let name: String
    let target: Target

    struct Target: Decodable { let history: History? }
    struct History: Decodable { let nodes: [RemoteCommit] }

    var commits: [RemoteCommit] { target.history?.nodes ?? [] }
}

struct PullRequest: Decodable {
    let number: Int
    let title: String
    let state: String
    let mergeable: String
    let createdAt: Date
    let mergedAt: Date?
    let closedAt: Date?
    let headRefName: String
    let url: URL
    let commitNodes: CommitNodes

    struct CommitNodes: Decodable { let nodes: [Node] }
    struct Node: Decodable { let commit: RemoteCommit }

    var commits: [RemoteCommit] { commitNodes.nodes.map(\.commit) }
}

/// A default-branch commit, read by the release check.
struct BranchCommit: Decodable {
    let sha: String
    let commit: Details

    struct Details: Decodable {
        let message: String
        let committer: Person
    }
    struct Person: Decodable { let date: Date }
}
