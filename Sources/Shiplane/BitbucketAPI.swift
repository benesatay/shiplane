import Foundation

/// Bitbucket Cloud 2.0 response shapes; field names match the wire.
enum BitbucketAPI {
    struct Page<T: Decodable>: Decodable { let values: [T] }

    struct User: Decodable { let username: String }

    struct WorkspaceAccess: Decodable {
        let workspace: Workspace
        struct Workspace: Decodable { let slug: String }
    }

    struct Repository: Decodable {
        let full_name: String
        let is_private: Bool
        let updated_on: Date?
        let mainbranch: Branch?
        let links: Links
        struct Branch: Decodable { let name: String }
    }

    struct Links: Decodable {
        let html: Link
        struct Link: Decodable { let href: URL }
    }

    struct Commit: Decodable {
        let hash: String
        let date: Date
        let message: String
        let links: Links
    }

    struct Ref: Decodable {
        let name: String
        let target: Commit
    }

    struct PullRequest: Decodable {
        let id: Int
        let title: String
        let state: String
        let created_on: Date
        let updated_on: Date
        let source: Endpoint
        let merge_commit: CommitRef?
        let links: Links
        struct Endpoint: Decodable {
            let branch: Branch
            struct Branch: Decodable { let name: String }
        }
        struct CommitRef: Decodable { let hash: String }
    }

    struct DiffStat: Decodable {
        let old: File?
        let new: File?
        struct File: Decodable { let path: String }
    }

    /// Bitbucket writes microseconds and an offset (`2026-11-30T09:15:42.123456+00:00`), which `.iso8601` rejects.
    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            guard let date = parseDate(text) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unreadable date"))
            }
            return date
        }
        return decoder
    }()

    static func parseDate(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }
}
