import Foundation

/// Records ClarityPad's own disk writes and deletes by normalized NFC path and
/// SHA-256 content hash so file-system watchers can ignore our own echo events
/// without blindly muting an entire folder during external edits.
final class SelfWriteLedger: @unchecked Sendable {

    private struct Entry {
        let contentHash: String?
        let isDelete: Bool
        let expiresAt: Date
    }

    private let lock = NSLock()
    private var entriesByPath: [String: Entry] = [:]
    private let defaultTTL: TimeInterval
    private let nowProvider: @Sendable () -> Date

    init(
        defaultTTL: TimeInterval = 3.0,
        nowProvider: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.defaultTTL = defaultTTL
        self.nowProvider = nowProvider
    }

    func recordWrite(url: URL, content: String, ttl: TimeInterval? = nil) {
        recordWrite(path: url.path, contentHash: NoteTextUtilities.contentHash(content), ttl: ttl)
    }

    func recordWrite(url: URL, data: Data, ttl: TimeInterval? = nil) {
        let decoded = String(decoding: data, as: UTF8.self)
        let hash = NoteTextUtilities.contentHash(decoded)
        recordWrite(path: url.path, contentHash: hash, ttl: ttl)
    }

    func recordWrite(path: String, contentHash: String, ttl: TimeInterval? = nil) {
        let key = canonicalLedgerKey(for: path)
        let expiry = nowProvider().addingTimeInterval(ttl ?? defaultTTL)
        lock.lock()
        pruneExpiredLocked(at: nowProvider())
        entriesByPath[key] = Entry(contentHash: contentHash, isDelete: false, expiresAt: expiry)
        lock.unlock()
    }

    func recordDelete(url: URL, ttl: TimeInterval? = nil) {
        recordDelete(path: url.path, ttl: ttl)
    }

    func recordDelete(path: String, ttl: TimeInterval? = nil) {
        let key = canonicalLedgerKey(for: path)
        let expiry = nowProvider().addingTimeInterval(ttl ?? defaultTTL)
        lock.lock()
        pruneExpiredLocked(at: nowProvider())
        entriesByPath[key] = Entry(contentHash: nil, isDelete: true, expiresAt: expiry)
        lock.unlock()
    }

    /// Returns true ONLY when an active self-write entry matches this path's
    /// NFC key and the current file hash on disk (or delete when missing).
    /// External edits with a different hash immediately return `false`.
    func shouldIgnoreWatcherEvent(path: String, currentContentHash: String?) -> Bool {
        let key = canonicalLedgerKey(for: path)
        let now = nowProvider()
        lock.lock()
        defer { lock.unlock() }
        pruneExpiredLocked(at: now)
        guard let entry = entriesByPath[key], entry.expiresAt > now else {
            return false
        }
        if entry.isDelete {
            return currentContentHash == nil
        }
        guard let expectedHash = entry.contentHash, let currentHash = currentContentHash else {
            return false
        }
        return expectedHash == currentHash
    }

    func clear() {
        lock.lock()
        entriesByPath.removeAll()
        lock.unlock()
    }

    var activeCount: Int {
        let now = nowProvider()
        lock.lock()
        defer { lock.unlock() }
        pruneExpiredLocked(at: now)
        return entriesByPath.count
    }

    private func pruneExpiredLocked(at now: Date) {
        entriesByPath = entriesByPath.filter { $0.value.expiresAt > now }
    }

    private func canonicalLedgerKey(for path: String) -> String {
        URL(fileURLWithPath: path)
            .standardizedFileURL
            .path
            .precomposedStringWithCanonicalMapping
    }
}
