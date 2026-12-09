import Foundation

/// Coordinates Finder-linked project directories (`Open Folder…` and home workspace projects):
/// - Resolves security-scoped bookmarks and scans directory trees strictly off-main (`Task.detached`).
/// - Watches each healthy root with an FSEvents `FolderTreeWatcher` (including content modifications)
///   using `ProjectFileSystem.ledger` so self-writes never trigger echo reloads while external writes land live.
/// - Tracks missing/moved/unreadable directories without silently dropping user projects.
@MainActor
final class ProjectRootStore {

    enum RootStatus: Equatable, Sendable {
        case healthy
        case scanning
        case missing(String)
        case unreadable(String)

        var isMissing: Bool {
            if case .missing = self { return true }
            return false
        }

        var isUnreadable: Bool {
            if case .unreadable = self { return true }
            return false
        }
    }

    struct ScannedNoteSnapshot: Equatable, Sendable {
        let url: URL
        let relativePath: String
        let title: String
        let modifiedAt: Date
        let createdAt: Date
        let byteSize: Int
        let contentHash: String
        let snippet: String
        let searchText: String
    }

    struct ScanSnapshot: Equatable, Sendable {
        let folderId: String
        let resolvedRootURL: URL
        let rootDisplayPath: String
        let refreshedBookmarkData: Data?
        let status: RootStatus
        let subDirectories: [String]
        let notes: [ScannedNoteSnapshot]
    }

    private struct CachedMetadata: Sendable {
        let modifiedAt: Date
        let byteSize: Int
        let createdAt: Date
        let title: String
        let contentHash: String
        let snippet: String
        let searchText: String
    }

    private final class RootSession {
        let folderId: String
        var rootPath: String?
        var bookmarkData: Data?
        var resolvedRootURL: URL?
        var scopedAccessURL: URL?
        var watcher: FolderTreeWatcher?
        var dirty: Bool = false
        var scanLoopTask: Task<Void, Never>?
        var isCancelled: Bool = false
        var cachedMetadataByNFCPath: [String: CachedMetadata] = [:]
        var onScan: (@MainActor (ScanSnapshot) -> Void)?

        init(
            folderId: String,
            rootPath: String?,
            bookmarkData: Data?,
            onScan: (@MainActor (ScanSnapshot) -> Void)?
        ) {
            self.folderId = folderId
            self.rootPath = rootPath.map(NoteTextUtilities.normalizeAbsoluteNFCPath)
            self.bookmarkData = bookmarkData
            self.onScan = onScan
        }

        deinit {
            isCancelled = true
            scanLoopTask?.cancel()
            watcher = nil
            scopedAccessURL?.stopAccessingSecurityScopedResource()
        }
    }

    private let fileSystem: ProjectFileSystem
    private let limits: FolderListing.Limits
    private let isSandboxed: Bool
    private var sessions: [String: RootSession] = [:]

    init(
        fileSystem: ProjectFileSystem,
        limits: FolderListing.Limits = FolderListing.Limits(),
        isSandboxed: Bool = ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
    ) {
        self.fileSystem = fileSystem
        self.limits = limits
        self.isSandboxed = isSandboxed
    }

    func resolvedRootURL(for folderId: String) -> URL? {
        sessions[folderId]?.resolvedRootURL
    }

    /// Starts (or updates) watching a Finder-linked project and runs an initial off-main scan.
    func watch(
        folderId: String,
        rootPath: String?,
        bookmarkData: Data?,
        immediateScan: Bool = true,
        onScan: @escaping @MainActor (ScanSnapshot) -> Void
    ) {
        let existing = sessions[folderId]
        let normalizedPath = rootPath.map(NoteTextUtilities.normalizeAbsoluteNFCPath)
        if let existing,
           existing.rootPath == normalizedPath,
           existing.bookmarkData == bookmarkData,
           existing.watcher != nil {
            existing.onScan = onScan
            if immediateScan {
                triggerScan(folderId: folderId)
            }
            return
        }

        unwatch(folderId: folderId)
        let session = RootSession(
            folderId: folderId,
            rootPath: normalizedPath,
            bookmarkData: bookmarkData,
            onScan: onScan
        )
        sessions[folderId] = session
        if immediateScan {
            session.dirty = true
            startScanLoopIfNeeded(for: session)
        }
    }

    /// Stops watching a Finder-linked project and releases any security-scoped resource grant.
    func unwatch(folderId: String) {
        guard let session = sessions.removeValue(forKey: folderId) else { return }
        session.isCancelled = true
        session.scanLoopTask?.cancel()
        session.scanLoopTask = nil
        session.watcher = nil
        session.scopedAccessURL?.stopAccessingSecurityScopedResource()
        session.scopedAccessURL = nil
    }

    /// Stops all active project watchers cleanly.
    func stopAll() {
        for folderId in Array(sessions.keys) {
            unwatch(folderId: folderId)
        }
    }

    /// Queues an off-main rescan for one project (coalesced cleanly with any running scan).
    func triggerScan(folderId: String) {
        guard let session = sessions[folderId], !session.isCancelled else { return }
        session.dirty = true
        startScanLoopIfNeeded(for: session)
    }

    /// Queues off-main rescans for all watched projects (e.g. on `didBecomeActive`).
    func triggerAllScans() {
        for session in sessions.values where !session.isCancelled {
            session.dirty = true
            startScanLoopIfNeeded(for: session)
        }
    }

    /// Awaits an immediate off-main scan for a specific linked project and delivers its snapshot.
    /// Useful for tests, explicit `Locate…` recovery, and foreground activation.
    @discardableResult
    func scanNow(folderId: String) async -> ScanSnapshot? {
        guard let session = sessions[folderId], !session.isCancelled else { return nil }
        let snapshot = await performOffMainScan(for: session)
        guard sessions[folderId] === session, !session.isCancelled else { return nil }
        applyWatcherAndScope(for: session, snapshot: snapshot)
        session.onScan?(snapshot)
        return snapshot
    }

    // MARK: - Serialized Background Loop

    private func startScanLoopIfNeeded(for session: RootSession) {
        guard session.scanLoopTask == nil, !session.isCancelled else { return }
        session.scanLoopTask = Task { [weak self, weak session] in
            guard let self, let session else { return }
            while session.dirty && !session.isCancelled && self.sessions[session.folderId] === session {
                session.dirty = false
                let snapshot = await self.performOffMainScan(for: session)
                guard !session.isCancelled, self.sessions[session.folderId] === session else { break }
                self.applyWatcherAndScope(for: session, snapshot: snapshot)
                session.onScan?(snapshot)
                if session.dirty && !session.isCancelled {
                    try? await Task.sleep(nanoseconds: 120_000_000)
                }
            }
            if self.sessions[session.folderId] === session {
                session.scanLoopTask = nil
            }
        }
    }

    private func applyWatcherAndScope(for session: RootSession, snapshot: ScanSnapshot) {
        let resolvedURL = snapshot.resolvedRootURL
        session.resolvedRootURL = resolvedURL
        if let refreshed = snapshot.refreshedBookmarkData {
            session.bookmarkData = refreshed
        }

        // Update cached note metadata for unchanged large-file skips on future scans.
        var nextCache: [String: CachedMetadata] = [:]
        nextCache.reserveCapacity(snapshot.notes.count)
        for note in snapshot.notes {
            let key = NoteTextUtilities.normalizeAbsoluteNFCPath(note.url.path)
            nextCache[key] = CachedMetadata(
                modifiedAt: note.modifiedAt,
                byteSize: note.byteSize,
                createdAt: note.createdAt,
                title: note.title,
                contentHash: note.contentHash,
                snippet: note.snippet,
                searchText: note.searchText
            )
        }
        session.cachedMetadataByNFCPath = nextCache

        guard snapshot.status == .healthy else {
            session.watcher = nil
            return
        }

        // Start security-scoped access on the resolved URL instance once per session.
        if let currentScoped = session.scopedAccessURL,
           NoteTextUtilities.normalizeAbsoluteNFCPath(currentScoped.path) != NoteTextUtilities.normalizeAbsoluteNFCPath(resolvedURL.path) {
            currentScoped.stopAccessingSecurityScopedResource()
            session.scopedAccessURL = nil
        }
        if session.scopedAccessURL == nil, resolvedURL.startAccessingSecurityScopedResource() {
            session.scopedAccessURL = resolvedURL
        }

        if session.watcher == nil {
            let folderId = session.folderId
            let canonical = FolderAccessBroker.canonicalPath(resolvedURL)
            let real = FolderListing.realPath(canonical)
            let roots = canonical == real ? [canonical] : [canonical, real]
            session.watcher = FolderTreeWatcher(
                root: resolvedURL,
                roots: roots,
                latency: 0.3,
                includeContentModifications: true
            ) { [weak self] in
                Task { @MainActor [weak self] in
                    self?.triggerScan(folderId: folderId)
                }
            }
        }
    }

    private func performOffMainScan(for session: RootSession) async -> ScanSnapshot {
        let folderId = session.folderId
        let rootPath = session.rootPath
        let bookmarkData = session.bookmarkData
        let existingResolvedURL = session.resolvedRootURL
        let previousCache = session.cachedMetadataByNFCPath
        let fs = self.fileSystem
        let scanLimits = self.limits
        let sandboxed = self.isSandboxed

        return await Task.detached(priority: .userInitiated) { [weak session] in
            let resolution = Self.resolveRootOffMain(
                existingURL: existingResolvedURL,
                bookmarkData: bookmarkData,
                fallbackPath: rootPath,
                isSandboxed: sandboxed
            )
            let rootURL = resolution.url
            let scopedForScan = rootURL.startAccessingSecurityScopedResource()
            defer {
                if scopedForScan {
                    rootURL.stopAccessingSecurityScopedResource()
                }
            }

            let displayPath = NoteTextUtilities.normalizeAbsoluteNFCPath(rootURL.standardizedFileURL.path)
            if displayPath.contains("/.Trash/") || resolution.wasInTrash {
                let missingPath = rootPath ?? displayPath
                return ScanSnapshot(
                    folderId: folderId,
                    resolvedRootURL: URL(fileURLWithPath: missingPath, isDirectory: true),
                    rootDisplayPath: missingPath,
                    refreshedBookmarkData: nil,
                    status: .missing(missingPath),
                    subDirectories: [],
                    notes: []
                )
            }

            var visitedSubDirs: [String] = []
            let outcome = FolderListing.scan(
                rootURL,
                limits: scanLimits,
                isCancelled: { session?.isCancelled ?? true },
                didVisit: { relDir in
                    let normDir = NoteTextUtilities.normalizeNFCPath(relDir)
                    if !normDir.isEmpty {
                        visitedSubDirs.append(normDir)
                    }
                }
            )

            switch outcome {
            case .missing:
                return ScanSnapshot(
                    folderId: folderId,
                    resolvedRootURL: rootURL,
                    rootDisplayPath: displayPath,
                    refreshedBookmarkData: resolution.refreshedBookmark,
                    status: .missing(displayPath),
                    subDirectories: [],
                    notes: []
                )
            case .unreadable:
                return ScanSnapshot(
                    folderId: folderId,
                    resolvedRootURL: rootURL,
                    rootDisplayPath: displayPath,
                    refreshedBookmarkData: resolution.refreshedBookmark,
                    status: .unreadable(displayPath),
                    subDirectories: [],
                    notes: []
                )
            case .cancelled:
                return ScanSnapshot(
                    folderId: folderId,
                    resolvedRootURL: rootURL,
                    rootDisplayPath: displayPath,
                    refreshedBookmarkData: resolution.refreshedBookmark,
                    status: .scanning,
                    subDirectories: [],
                    notes: []
                )
            case .listed(let listing):
                var scannedNotes: [ScannedNoteSnapshot] = []
                scannedNotes.reserveCapacity(listing.files.count)

                let resourceKeys: Set<URLResourceKey> = [
                    .fileSizeKey,
                    .contentModificationDateKey,
                    .creationDateKey,
                ]
                let normalizedRootPrefix = displayPath.hasSuffix("/") ? displayPath : (displayPath + "/")

                for group in listing.groups {
                    let groupPrefix = group.relativePath.isEmpty
                        ? ""
                        : NoteTextUtilities.normalizeNFCPath(group.relativePath) + "/"
                    for fileURL in group.files {
                        if session?.isCancelled == true { break }
                        let stdFileURL = fileURL.standardizedFileURL
                        let fileNameNFC = NoteTextUtilities.normalizeNFCSegment(stdFileURL.lastPathComponent)
                        let filePathNFC = NoteTextUtilities.normalizeAbsoluteNFCPath(stdFileURL.path)

                        let relPath: String
                        if !group.relativePath.isEmpty {
                            relPath = groupPrefix + fileNameNFC
                        } else if filePathNFC.hasPrefix(normalizedRootPrefix) {
                            relPath = String(filePathNFC.dropFirst(normalizedRootPrefix.count))
                        } else {
                            relPath = fileNameNFC
                        }

                        let values = try? stdFileURL.resourceValues(forKeys: resourceKeys)
                        let modDate = values?.contentModificationDate ?? Date()
                        let createDate = values?.creationDate ?? modDate
                        let diskSize = values?.fileSize ?? 0

                        // Reuse cached metadata/hash whenever file size & mtime match outside the 2.5s
                        // timestamp-resolution window so background rescans skip redundant NSFileCoordinator XPC reads.
                        if let cached = previousCache[filePathNFC],
                           cached.byteSize == diskSize,
                           abs(cached.modifiedAt.timeIntervalSince(modDate)) < 0.001,
                           (diskSize > 262_144 || abs(Date().timeIntervalSince(modDate)) >= 2.5) {
                            scannedNotes.append(
                                ScannedNoteSnapshot(
                                    url: stdFileURL,
                                    relativePath: relPath,
                                    title: cached.title,
                                    modifiedAt: modDate,
                                    createdAt: createDate,
                                    byteSize: cached.byteSize,
                                    contentHash: cached.contentHash,
                                    snippet: cached.snippet,
                                    searchText: cached.searchText
                                )
                            )
                            continue
                        }

                        let content = (try? fs.readString(at: stdFileURL)) ?? ""
                        let stem = NoteTextUtilities.normalizeNFCSegment(
                            stdFileURL.deletingPathExtension().lastPathComponent
                        )
                        let derivedHeading = NoteTextUtilities.extractFirstHeadingTitle(content)
                        let title = (derivedHeading?.isEmpty == false ? derivedHeading : nil)
                            ?? (stem.isEmpty ? fileNameNFC : stem)
                        let hash = NoteTextUtilities.contentHash(content)
                        let bytes = content.utf8.count
                        let snippet = NoteTextUtilities.extractSnippetFromContent(content, displayedTitle: title)
                        let searchText = NoteTextUtilities.buildSearchText(title: title, content: content)

                        scannedNotes.append(
                            ScannedNoteSnapshot(
                                url: stdFileURL,
                                relativePath: relPath,
                                title: title,
                                modifiedAt: modDate,
                                createdAt: createDate,
                                byteSize: bytes,
                                contentHash: hash,
                                snippet: snippet,
                                searchText: searchText
                            )
                        )
                    }
                }

                // Deduplicate and keep stable Finder order for discovered subdirectories.
                var seenDirs = Set<String>()
                var uniqueDirs: [String] = []
                uniqueDirs.reserveCapacity(visitedSubDirs.count)
                for dir in visitedSubDirs {
                    if seenDirs.insert(dir.lowercased()).inserted {
                        uniqueDirs.append(dir)
                    }
                }

                return ScanSnapshot(
                    folderId: folderId,
                    resolvedRootURL: rootURL,
                    rootDisplayPath: displayPath,
                    refreshedBookmarkData: resolution.refreshedBookmark,
                    status: .healthy,
                    subDirectories: uniqueDirs,
                    notes: scannedNotes
                )
            }
        }.value
    }

    // MARK: - Off-Main Bookmark Resolution

    nonisolated static func createSecurityScopedBookmark(for url: URL) -> Data? {
        if let scoped = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) {
            return scoped
        }
        return try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    private nonisolated static func resolveRootOffMain(
        existingURL: URL?,
        bookmarkData: Data?,
        fallbackPath: String?,
        isSandboxed: Bool
    ) -> (url: URL, refreshedBookmark: Data?, wasInTrash: Bool) {
        if let bookmarkData {
            var stale = false
            let options: URL.BookmarkResolutionOptions = isSandboxed ? [.withSecurityScope] : []
            if let resolved = (try? URL(resolvingBookmarkData: bookmarkData, options: options, relativeTo: nil, bookmarkDataIsStale: &stale))
                ?? (try? URL(resolvingBookmarkData: bookmarkData, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)) {
                let normResolved = NoteTextUtilities.normalizeAbsoluteNFCPath(resolved.path)
                if normResolved.contains("/.Trash/") {
                    let cleanFallback = NoteTextUtilities.normalizeAbsoluteNFCPath(fallbackPath ?? normResolved)
                    return (URL(fileURLWithPath: cleanFallback, isDirectory: true), nil, true)
                }
                var refreshed: Data?
                if stale {
                    let didStart = resolved.startAccessingSecurityScopedResource()
                    defer { if didStart { resolved.stopAccessingSecurityScopedResource() } }
                    refreshed = createSecurityScopedBookmark(for: resolved)
                }
                return (resolved, refreshed, false)
            }
        }
        if let existingURL {
            return (existingURL, nil, false)
        }
        let cleanPath = NoteTextUtilities.normalizeAbsoluteNFCPath(fallbackPath ?? "")
        return (URL(fileURLWithPath: cleanPath, isDirectory: true), nil, false)
    }
}
