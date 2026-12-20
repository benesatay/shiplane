import Foundation

/// Bitbucket allows about 1000 calls an hour, so responses are reused until the repo changes or they age out.
final class BitbucketCache: @unchecked Sendable {
    private struct Entry {
        let version: String
        let storedAt: Date
        let value: Any
    }

    private static let lock = NSLock()
    private static var caches: [UUID: BitbucketCache] = [:]

    static func shared(for accountID: UUID) -> BitbucketCache {
        lock.lock()
        defer { lock.unlock() }
        if let cache = caches[accountID] { return cache }
        let cache = BitbucketCache()
        caches[accountID] = cache
        return cache
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]

    /// Failed fetches aren't stored, so the next refresh retries them.
    func value<T>(_ name: String, version: String, maxAge: TimeInterval, now: Date = Date(), fetch: () -> T?) -> T? {
        lock.lock()
        let entry = entries[name]
        lock.unlock()
        if let entry, entry.version == version, now.timeIntervalSince(entry.storedAt) < maxAge, let value = entry.value as? T {
            return value
        }
        guard let value = fetch() else { return nil }
        lock.lock()
        entries[name] = Entry(version: version, storedAt: now, value: value)
        lock.unlock()
        return value
    }
}
