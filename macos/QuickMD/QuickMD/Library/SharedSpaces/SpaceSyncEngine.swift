import AppKit
import Foundation

// MARK: - Base Content Cache (.quickmd/shared-base/<blobSha>)

/// Stores the last-synced blob text for each note SHA so 3-way merges (`Diff3.merge`)
/// always have the exact common ancestor without extra network calls.
final class SharedBaseCache: @unchecked Sendable {
    let directoryURL: URL
    private let lock = NSLock()

    init(directoryURL: URL) {
        self.directoryURL = directoryURL
    }

    func save(_ content: String, forSha sha: String) {
        guard Self.isSafeSha(sha) else { return }
        lock.lock()
        defer { lock.unlock() }
        let fm = FileManager.default
        try? fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let target = directoryURL.appendingPathComponent(sha, isDirectory: false)
        if let data = content.data(using: .utf8) {
            try? data.write(to: target, options: .atomic)
        }
    }

    func load(forSha sha: String) -> String? {
        guard Self.isSafeSha(sha) else { return nil }
        lock.lock()
        defer { lock.unlock() }
        let target = directoryURL.appendingPathComponent(sha, isDirectory: false)
        guard let data = try? Data(contentsOf: target) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    func prune(keeping referencedShas: Set<String>) {
        lock.lock()
        defer { lock.unlock() }
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: directoryURL, includingPropertiesForKeys: nil) else {
            return
        }
        for item in items {
            let name = item.lastPathComponent
            if !referencedShas.contains(name) {
                try? fm.removeItem(at: item)
            }
        }
    }

    private static func isSafeSha(_ sha: String) -> Bool {
        guard sha.count >= 6, sha.count <= 64 else { return false }
        for scalar in sha.unicodeScalars {
            let ok = (scalar.value >= 48 && scalar.value <= 57)
                || (scalar.value >= 97 && scalar.value <= 102)
                || (scalar.value >= 65 && scalar.value <= 70)
            if !ok { return false }
        }
        return true
    }
}

// MARK: - On-Disk Space Materialization & External Change Watcher (§6.5, D10)

/// Watches a materialized space directory for external edits made by AI coding agents
/// (Claude Code, Codex, Cursor, Antigravity) or other editors outside ClarityPad.
final class SpaceDirectoryWatcher {
    private let rootURL: URL
    private let onChange: @Sendable () -> Void
    private let queue = DispatchQueue(label: "pl.falami.studio.ClarityPad2.space-watcher", qos: .utility)
    private var sources: [DispatchSourceFileSystemObject] = []
    private var debounceWorkItem: DispatchWorkItem?
    private var isStopped = false

    init(rootURL: URL, onChange: @escaping @Sendable () -> Void) {
        self.rootURL = rootURL
        self.onChange = onChange
    }

    deinit {
        stop()
    }

    func start() {
        queue.async { [weak self] in
            self?.installWatchersLocked()
        }
    }

    func stop() {
        queue.sync {
            isStopped = true
            debounceWorkItem?.cancel()
            debounceWorkItem = nil
            for src in sources {
                src.cancel()
            }
            sources.removeAll()
        }
    }

    private func installWatchersLocked() {
        guard !isStopped else { return }
        for src in sources { src.cancel() }
        sources.removeAll()

        var dirsToWatch: [URL] = [rootURL]
        if let enumerator = FileManager.default.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            while let next = enumerator.nextObject() as? URL {
                let isDir = (try? next.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if isDir && dirsToWatch.count < 64 {
                    dirsToWatch.append(next)
                }
            }
        }

        for dir in dirsToWatch {
            let fd = open(dir.path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .delete, .rename, .extend, .attrib],
                queue: queue
            )
            source.setEventHandler { [weak self] in
                self?.scheduleDebouncedNotifyLocked()
            }
            source.setCancelHandler {
                close(fd)
            }
            source.resume()
            sources.append(source)
        }
    }

    private func scheduleDebouncedNotifyLocked() {
        guard !isStopped else { return }
        debounceWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, !self.isStopped else { return }
            self.installWatchersLocked()
            self.onChange()
        }
        debounceWorkItem = item
        queue.asyncAfter(deadline: .now() + 0.45, execute: item)
    }
}

/// Manages sandbox-compliant ClarityPad Home / Shared parent folder bookmark (`~/Documents/ClarityPad/`)
/// while reusing the legacy `ClarityPad2.SharedSpacesParentBookmark` key so existing grants never re-prompt.
final class SpaceDiskManager {

    static let parentBookmarkDefaultsKey = "ClarityPad2.SharedSpacesParentBookmark"
    static let parentPathDefaultsKey = "ClarityPad2.SharedSpacesParentPath"
    static let suggestedFolderName = "ClarityPad"

    let defaults: UserDefaults
    private var activeScopedParentURL: URL?
    private let trashHandler: ProjectFileSystem.TrashHandler

    /// Injectable folder chooser closure for tests (defaults to `NSOpenPanel` in directory mode).
    @MainActor var parentDirectoryPicker: (() -> URL?)?

    init(
        defaults: UserDefaults = .standard,
        trashHandler: ProjectFileSystem.TrashHandler? = nil
    ) {
        self.defaults = defaults
        if let trashHandler {
            self.trashHandler = trashHandler
        } else if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            let tempTrash = FileManager.default.temporaryDirectory
                .appendingPathComponent("claritypad-test-trash-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
            self.trashHandler = ProjectFileSystem.tempTrashHandler(trashDirectory: tempTrash)
        } else {
            self.trashHandler = ProjectFileSystem.coordinatedSystemTrashHandler
        }
    }

    deinit {
        activeScopedParentURL?.stopAccessingSecurityScopedResource()
    }

    private static var isSandboxed: Bool {
        ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
    }

    private static func directoryExists(at url: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    /// True if a storage folder bookmark or path was previously configured on this Mac.
    var hasConfiguredSpacesParentDirectory: Bool {
        if defaults.data(forKey: Self.parentBookmarkDefaultsKey) != nil {
            return true
        }
        if let savedPath = defaults.string(forKey: Self.parentPathDefaultsKey), !savedPath.isEmpty {
            return true
        }
        return false
    }

    /// True when the previously chosen Mac storage folder is missing or its bookmark can no longer resolve (§8).
    var isParentDirectoryBookmarkStaleOrMissing: Bool {
        hasConfiguredSpacesParentDirectory && resolveSpacesParentDirectory() == nil
    }

    /// Resolves the previously chosen spaces parent folder if still valid.
    func resolveSpacesParentDirectory() -> URL? {
        if let activeScopedParentURL {
            if Self.directoryExists(at: activeScopedParentURL) {
                return activeScopedParentURL
            }
            activeScopedParentURL.stopAccessingSecurityScopedResource()
            self.activeScopedParentURL = nil
        }
        if let bookmark = defaults.data(forKey: Self.parentBookmarkDefaultsKey) {
            var stale = false
            if let resolved = try? URL(
                resolvingBookmarkData: bookmark,
                options: Self.isSandboxed ? [.withSecurityScope] : [],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            ) {
                if Self.isSandboxed {
                    guard resolved.startAccessingSecurityScopedResource() else { return nil }
                }
                guard Self.directoryExists(at: resolved) else {
                    if Self.isSandboxed {
                        resolved.stopAccessingSecurityScopedResource()
                    }
                    return nil
                }
                if stale, let refreshed = try? resolved.bookmarkData(options: Self.isSandboxed ? [.withSecurityScope] : []) {
                    defaults.set(refreshed, forKey: Self.parentBookmarkDefaultsKey)
                }
                if Self.isSandboxed {
                    activeScopedParentURL = resolved
                }
                return resolved
            }
        }
        if !Self.isSandboxed,
           let savedPath = defaults.string(forKey: Self.parentPathDefaultsKey),
           !savedPath.isEmpty {
            let url = URL(fileURLWithPath: savedPath, isDirectory: true)
            if Self.directoryExists(at: url) {
                return url
            }
        }
        return nil
    }

    /// Prompts the user (via sandbox `NSOpenPanel`) pre-pointed at `~/Documents` to choose
    /// where ClarityPad keeps projects (suggesting `ClarityPad`), then persists
    /// an app-scope security-scoped bookmark.
    @MainActor
    @discardableResult
    func chooseSpacesParentDirectory() -> URL? {
        let picked: URL?
        if let picker = parentDirectoryPicker {
            picked = picker()
        } else {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.allowsMultipleSelection = false
            panel.canCreateDirectories = true
            panel.prompt = "Choose Folder"
            panel.message = "Choose where ClarityPad keeps your projects (recommended: Documents/\(Self.suggestedFolderName))."
            let docsURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents", isDirectory: true)
            let suggested = docsURL.appendingPathComponent(Self.suggestedFolderName, isDirectory: true)
            panel.directoryURL = FileManager.default.fileExists(atPath: suggested.path) ? suggested : docsURL
            picked = (panel.runModal() == .OK) ? panel.url : nil
        }

        guard let chosen = picked else { return nil }
        let docsURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents", isDirectory: true)
        var target = chosen
        if parentDirectoryPicker == nil,
           chosen.standardizedFileURL.path.precomposedStringWithCanonicalMapping
            == docsURL.standardizedFileURL.path.precomposedStringWithCanonicalMapping {
            let child = chosen.appendingPathComponent(Self.suggestedFolderName, isDirectory: true)
            if (try? FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)) != nil {
                target = child
            }
        }
        registerSpacesParentDirectory(target)
        return target
    }

    func registerSpacesParentDirectory(_ directoryURL: URL) {
        activeScopedParentURL?.stopAccessingSecurityScopedResource()
        activeScopedParentURL = nil

        if Self.isSandboxed {
            if directoryURL.startAccessingSecurityScopedResource() {
                activeScopedParentURL = directoryURL
            }
            if let data = try? directoryURL.bookmarkData(options: [.withSecurityScope]) {
                defaults.set(data, forKey: Self.parentBookmarkDefaultsKey)
            }
        } else if let data = try? directoryURL.bookmarkData(options: []) {
            defaults.set(data, forKey: Self.parentBookmarkDefaultsKey)
        }
        defaults.set(directoryURL.standardizedFileURL.path, forKey: Self.parentPathDefaultsKey)
    }

    func spaceDirectoryURL(forSpaceName spaceName: String, under parentURL: URL) -> URL {
        let safeDirName = NoteTextUtilities.sanitizeFileNameComponent(spaceName, fallback: "Shared Folder")
        return parentURL.appendingPathComponent(safeDirName, isDirectory: true)
    }

    /// Materializes allowed files (`*.md`, `.claritypad/**`) into `<parent>/<Space Name>/`.
    @discardableResult
    func materializeFiles(
        _ files: [String: String],
        spaceName: String,
        parentURL: URL
    ) throws -> URL {
        let spaceDir = spaceDirectoryURL(forSpaceName: spaceName, under: parentURL)
        try FileManager.default.createDirectory(at: spaceDir, withIntermediateDirectories: true)
        let stdRoot = spaceDir.standardizedFileURL.path

        for (relPath, content) in files {
            guard SpacePathValidator.isAllowedSyncPath(relPath),
                  SpacePathValidator.isWithinSizeLimit(content.utf8.count) else {
                continue
            }
            let targetURL = spaceDir.appendingPathComponent(relPath, isDirectory: false).standardizedFileURL
            guard targetURL.path.hasPrefix(stdRoot + "/") else { continue }
            try FileManager.default.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = content.data(using: .utf8) {
                try data.write(to: targetURL, options: .atomic)
            }
        }
        return spaceDir
    }

    func writeSingleMaterializedFile(
        relativePath: String,
        content: String,
        in spaceDir: URL
    ) {
        guard SpacePathValidator.isAllowedSyncPath(relativePath),
              SpacePathValidator.isWithinSizeLimit(content.utf8.count) else {
            return
        }
        let stdRoot = spaceDir.standardizedFileURL.path
        let targetURL = spaceDir.appendingPathComponent(relativePath, isDirectory: false).standardizedFileURL
        guard targetURL.path.hasPrefix(stdRoot + "/") else { return }
        try? FileManager.default.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = content.data(using: .utf8) {
            try? data.write(to: targetURL, options: .atomic)
        }
    }

    func removeSingleMaterializedFile(relativePath: String, in spaceDir: URL) {
        guard SpacePathValidator.isAllowedSyncPath(relativePath) else { return }
        let stdRoot = spaceDir.standardizedFileURL.path
        let targetURL = spaceDir.appendingPathComponent(relativePath, isDirectory: false).standardizedFileURL
        guard targetURL.path.hasPrefix(stdRoot + "/") else { return }
        _ = try? trashHandler(targetURL)
    }

    /// Scans a materialized space directory on disk and detects any files added, edited,
    /// or deleted *outside* ClarityPad compared to ClarityPad's last-known note contents.
    func scanExternalChanges(
        in spaceDir: URL,
        folderId: String,
        knownNotesByPath: [String: String]
    ) -> [SpaceExternalChange] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: spaceDir.path) else { return [] }

        let stdRoot = spaceDir.resolvingSymlinksInPath().standardizedFileURL.path
        let prefix = stdRoot.hasSuffix("/") ? stdRoot : stdRoot + "/"
        var diskFiles: [String: String] = [:]

        if let enumerator = fm.enumerator(
            at: spaceDir,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
            options: [.skipsPackageDescendants]
        ) {
            while let item = enumerator.nextObject() as? URL {
                let name = item.lastPathComponent
                let vals = try? item.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
                if vals?.isDirectory == true {
                    if name.hasPrefix(".") || NoteTextUtilities.shouldSkipDirectory(item) {
                        enumerator.skipDescendants()
                    }
                    continue
                }
                let resolvedPath = item.resolvingSymlinksInPath().standardizedFileURL.path
                guard resolvedPath.hasPrefix(prefix) else { continue }
                let relPath = String(resolvedPath.dropFirst(prefix.count))
                guard !SharedSpacesConstants.systemPaths.contains(relPath),
                      !relPath.hasPrefix(SharedSpacesConstants.metadataPrefix),
                      SpacePathValidator.validateNotePath(relPath).isValid else {
                    continue
                }
                let size = vals?.fileSize ?? 0
                guard SpacePathValidator.isWithinSizeLimit(size) else { continue }
                guard let data = try? Data(contentsOf: item),
                      SpacePathValidator.isWithinSizeLimit(data.count),
                      let decoded = MarkdownDocument.decode(data) else {
                    continue
                }
                diskFiles[relPath] = MarkdownDocument.normalizeLineEndings(decoded)
            }
        }

        let now = Date()
        var changes: [SpaceExternalChange] = []

        for path in diskFiles.keys.sorted() {
            let diskText = diskFiles[path] ?? ""
            if let knownText = knownNotesByPath[path] {
                if GitBlobHash.sha1Hex(of: diskText) != GitBlobHash.sha1Hex(of: knownText) {
                    changes.append(SpaceExternalChange(
                        folderId: folderId,
                        relativePath: path,
                        kind: .modified,
                        oldContent: knownText,
                        newContent: diskText,
                        detectedAt: now
                    ))
                }
            } else {
                changes.append(SpaceExternalChange(
                    folderId: folderId,
                    relativePath: path,
                    kind: .added,
                    oldContent: "",
                    newContent: diskText,
                    detectedAt: now
                ))
            }
        }

        for path in knownNotesByPath.keys.sorted() where diskFiles[path] == nil {
            changes.append(SpaceExternalChange(
                folderId: folderId,
                relativePath: path,
                kind: .deleted,
                oldContent: knownNotesByPath[path] ?? "",
                newContent: "",
                detectedAt: now
            ))
        }

        return changes
    }
}

// MARK: - Sync Engine Action Types

enum SpaceCommitAction: Equatable, Sendable {
    case createSpace(name: String)
    case update(titles: [String])
    case restore(title: String)
}

struct SpacePulledCreate: Equatable, Sendable {
    let path: String
    let title: String
    let content: String
    let remoteSha: String
    let authorName: String?
    let authorLogin: String?
    let authorAvatarURL: String?
    let editedAt: Date?

    init(
        path: String,
        title: String,
        content: String,
        remoteSha: String,
        authorName: String? = nil,
        authorLogin: String? = nil,
        authorAvatarURL: String? = nil,
        editedAt: Date? = nil
    ) {
        self.path = path
        self.title = title
        self.content = content
        self.remoteSha = remoteSha
        self.authorName = authorName
        self.authorLogin = authorLogin
        self.authorAvatarURL = authorAvatarURL
        self.editedAt = editedAt
    }
}

struct SpacePulledUpdate: Equatable, Sendable {
    let noteId: String
    let path: String
    let content: String
    let baseBlobSha: String
    let markDirtyForNextPush: Bool
    let authorName: String?
    let authorLogin: String?
    let authorAvatarURL: String?
    let editedAt: Date?

    init(
        noteId: String,
        path: String,
        content: String,
        baseBlobSha: String,
        markDirtyForNextPush: Bool,
        authorName: String? = nil,
        authorLogin: String? = nil,
        authorAvatarURL: String? = nil,
        editedAt: Date? = nil
    ) {
        self.noteId = noteId
        self.path = path
        self.content = content
        self.baseBlobSha = baseBlobSha
        self.markDirtyForNextPush = markDirtyForNextPush
        self.authorName = authorName
        self.authorLogin = authorLogin
        self.authorAvatarURL = authorAvatarURL
        self.editedAt = editedAt
    }
}

struct SpacePulledConflict: Equatable, Sendable {
    let existingNoteId: String
    let remotePath: String
    let remoteContent: String
    let remoteSha: String
    let localCopyTitle: String
    let localCopyPath: String
    let localCopyContent: String
    let remoteAuthorName: String?

    init(
        existingNoteId: String,
        remotePath: String,
        remoteContent: String,
        remoteSha: String,
        localCopyTitle: String,
        localCopyPath: String,
        localCopyContent: String,
        remoteAuthorName: String? = nil
    ) {
        self.existingNoteId = existingNoteId
        self.remotePath = remotePath
        self.remoteContent = remoteContent
        self.remoteSha = remoteSha
        self.localCopyTitle = localCopyTitle
        self.localCopyPath = localCopyPath
        self.localCopyContent = localCopyContent
        self.remoteAuthorName = remoteAuthorName
    }
}

struct SpacePullApplyPlan: Equatable, Sendable {
    let newCommitSha: String
    let newETag: String?
    let creates: [SpacePulledCreate]
    let updates: [SpacePulledUpdate]
    let baseOnlyUpdates: [(noteId: String, remoteSha: String)]
    let deletes: [String] // noteIds
    let conflicts: [SpacePulledConflict]
    let systemFiles: [String: String]
    let metadataFiles: [String: String]
    let skippedOversizePaths: [String]
    let recentEditors: [SpaceEditorAvatar]

    init(
        newCommitSha: String,
        newETag: String?,
        creates: [SpacePulledCreate],
        updates: [SpacePulledUpdate],
        baseOnlyUpdates: [(noteId: String, remoteSha: String)],
        deletes: [String],
        conflicts: [SpacePulledConflict],
        systemFiles: [String: String],
        metadataFiles: [String: String],
        skippedOversizePaths: [String],
        recentEditors: [SpaceEditorAvatar] = []
    ) {
        self.newCommitSha = newCommitSha
        self.newETag = newETag
        self.creates = creates
        self.updates = updates
        self.baseOnlyUpdates = baseOnlyUpdates
        self.deletes = deletes
        self.conflicts = conflicts
        self.systemFiles = systemFiles
        self.metadataFiles = metadataFiles
        self.skippedOversizePaths = skippedOversizePaths
        self.recentEditors = recentEditors
    }

    static func == (lhs: SpacePullApplyPlan, rhs: SpacePullApplyPlan) -> Bool {
        lhs.newCommitSha == rhs.newCommitSha
            && lhs.newETag == rhs.newETag
            && lhs.creates == rhs.creates
            && lhs.updates == rhs.updates
            && lhs.baseOnlyUpdates.map(\.noteId) == rhs.baseOnlyUpdates.map(\.noteId)
            && lhs.baseOnlyUpdates.map(\.remoteSha) == rhs.baseOnlyUpdates.map(\.remoteSha)
            && lhs.deletes == rhs.deletes
            && lhs.conflicts == rhs.conflicts
            && lhs.systemFiles == rhs.systemFiles
            && lhs.metadataFiles == rhs.metadataFiles
            && lhs.skippedOversizePaths == rhs.skippedOversizePaths
            && lhs.recentEditors == rhs.recentEditors
    }
}

enum SpacePullOutcome: Equatable, Sendable {
    case upToDate(etag: String?)
    case apply(SpacePullApplyPlan)
}

enum SpacePushOutcome: Equatable, Sendable {
    case nothingToPush
    case pushed(commitSha: String, updatedBlobShasByPath: [String: String], pushedAt: Date)
    case needsPullAndRetry
}

struct SpaceCreationResult: Equatable, Sendable {
    let config: SharedSpaceConfig
    let noteRemotesByNoteId: [String: SharedNoteRemote]
    let scaffoldFiles: [String: String]
}

// MARK: - Space Sync Engine (Pull / Push / Merge / History / Suggestions / AI Pack)

final class SpaceSyncEngine: @unchecked Sendable {

    let auth: DeviceFlowAuth
    let client: GitHubClient
    let baseCache: SharedBaseCache
    let diskManager: SpaceDiskManager
    private let forkRetrySleep: @Sendable (UInt64) async throws -> Void

    init(
        auth: DeviceFlowAuth,
        client: GitHubClient,
        baseCache: SharedBaseCache,
        diskManager: SpaceDiskManager = SpaceDiskManager(),
        forkRetrySleep: @escaping @Sendable (UInt64) async throws -> Void = { try await Task.sleep(nanoseconds: $0) }
    ) {
        self.auth = auth
        self.client = client
        self.baseCache = baseCache
        self.diskManager = diskManager
        self.forkRetrySleep = forkRetrySleep
    }

    convenience init(baseCacheDirectory: URL, diskManager: SpaceDiskManager = SpaceDiskManager()) {
        let auth = DeviceFlowAuth()
        let client = GitHubClient(tokenProvider: { auth.currentToken() })
        let cache = SharedBaseCache(directoryURL: baseCacheDirectory)
        self.init(auth: auth, client: client, baseCache: cache, diskManager: diskManager)
    }

    // MARK: - Pure Naming & Formatting Helpers (Cross-Platform Parity)

    static func autoCommitMessage(for action: SpaceCommitAction) -> String {
        switch action {
        case .createSpace(let name):
            return "Create space \(name)"
        case .restore(let title):
            return "Restore \(title)"
        case .update(let titles):
            let cleaned = titles.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            if cleaned.count == 1, let only = cleaned.first {
                return "Update \(only)"
            }
            return "Update \(max(1, cleaned.count)) notes"
        }
    }

    static func isoDateString(_ date: Date = Date()) -> String {
        let fmt = DateFormatter()
        fmt.calendar = Calendar(identifier: .gregorian)
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone(secondsFromGMT: 0)
        fmt.dateFormat = "yyyy-MM-dd"
        return fmt.string(from: date)
    }

    static func compactDateString(_ date: Date = Date()) -> String {
        let fmt = DateFormatter()
        fmt.calendar = Calendar(identifier: .gregorian)
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone(secondsFromGMT: 0)
        fmt.dateFormat = "yyyyMMdd"
        return fmt.string(from: date)
    }

    /// Conflict sibling note title (§5.7 named copy when remote author is known, else fallback `(my version, YYYY-MM-DD)`).
    static func conflictSiblingTitle(
        for originalTitle: String,
        authorName: String? = nil,
        date: Date = Date(),
        language: AppLanguage = .english
    ) -> String {
        let day = isoDateString(date)
        let trimmedAuthor = authorName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmedAuthor.isEmpty {
            return "\(originalTitle) (my version, \(day))"
        }
        switch language {
        case .english:
            return "\(originalTitle) (\(trimmedAuthor)'s copy, \(day))"
        case .turkish:
            return "\(originalTitle) (\(trimmedAuthor) kopyası, \(day))"
        case .german:
            return "\(originalTitle) (Kopie von \(trimmedAuthor), \(day))"
        }
    }

    /// Conflict sibling path: `<dir>/<slug>-my-version-YYYY-MM-DD.md`
    static func conflictSiblingPath(for originalPath: String, date: Date = Date()) -> String {
        let validation = SpacePathValidator.validateNotePath(originalPath)
        let basename = validation.basename ?? URL(fileURLWithPath: originalPath).lastPathComponent
        let stem = basename.lowercased().hasSuffix(".md")
            ? String(basename.dropLast(3))
            : basename
        let slug = SpacePathValidator.slugify(stem, fallback: "note")
        let fileName = "\(slug)-my-version-\(isoDateString(date)).md"
        if let dir = validation.directory, !dir.isEmpty {
            return "\(dir)/\(fileName)"
        }
        return fileName
    }

    /// Suggestion branch name in contributor fork: `claritypad/<user>/<slug>-<YYYYMMDD>`
    static func suggestionBranchName(username: String, notePathOrTitle: String, date: Date = Date()) -> String {
        let userSlug = SpacePathValidator.slugify(username, fallback: "contributor")
        let rawStem = URL(fileURLWithPath: notePathOrTitle).deletingPathExtension().lastPathComponent
        let noteSlug = SpacePathValidator.slugify(rawStem, fallback: "note")
        return "claritypad/\(userSlug)/\(noteSlug)-\(compactDateString(date))"
    }

    // MARK: - Create Space (Owner)

    func createSpace(
        name: String,
        visibility: SharedSpaceVisibility,
        language: AppLanguage,
        initialNotes: [(id: String, title: String, content: String)]
    ) async throws -> SpaceCreationResult {
        let isPrivate = (visibility == .private)
        let repo = try await client.createRepository(
            name: name,
            description: "ClarityPad Shared Folder: \(name)",
            isPrivate: isPrivate
        )

        try? await client.setRepositoryTopics(
            owner: repo.ownerLogin,
            repo: repo.name,
            topics: [SharedSpacesConstants.repoTopic]
        )

        let branch = repo.defaultBranch
        let head = try await client.fetchBranchHeadSha(owner: repo.ownerLogin, repo: repo.name, branch: branch)
        let headCommit = try await client.fetchCommit(owner: repo.ownerLogin, repo: repo.name, sha: head.sha)

        var usedPaths = Set<String>(SharedSpacesConstants.systemPaths.map { $0.lowercased() })
        var filesToCommit: [String: String] = [:]
        var indexEntries: [SpaceIndexNoteEntry] = []
        var notePathById: [String: (path: String, content: String)] = [:]

        for item in initialNotes {
            let baseFile = SpacePathValidator.slugifyNoteFilename(item.title)
            let stem = String(baseFile.dropLast(3))
            var candidate = baseFile
            var idx = 2
            while usedPaths.contains(candidate.lowercased()) {
                candidate = "\(stem)-\(idx).md"
                idx += 1
            }
            usedPaths.insert(candidate.lowercased())

            let byteCount = item.content.utf8.count
            guard SpacePathValidator.isWithinSizeLimit(byteCount) else {
                throw SharedSpaceError.fileTooLarge(path: candidate, bytes: byteCount)
            }
            filesToCommit[candidate] = item.content
            indexEntries.append(SpaceIndexNoteEntry(path: candidate, title: item.title, content: item.content))
            notePathById[item.id] = (candidate, item.content)
        }

        let scaffold = SpaceTemplates.initialSpaceFiles(
            name: name,
            owner: repo.ownerLogin,
            repo: repo.name,
            language: language,
            notes: indexEntries
        )
        for (path, content) in scaffold {
            filesToCommit[path] = content
        }

        let newCommitSha = try await client.commitFiles(
            owner: repo.ownerLogin,
            repo: repo.name,
            branch: branch,
            parentCommitSha: headCommit.sha,
            baseTreeSha: headCommit.treeSha,
            changes: filesToCommit,
            deletions: [],
            message: Self.autoCommitMessage(for: .createSpace(name: name))
        )

        let now = Date()
        var remotesByNoteId: [String: SharedNoteRemote] = [:]
        for (noteId, pair) in notePathById {
            let blobSha = GitBlobHash.sha1Hex(of: pair.content)
            baseCache.save(pair.content, forSha: blobSha)
            remotesByNoteId[noteId] = SharedNoteRemote(
                path: pair.path,
                baseBlobSha: blobSha,
                lastSyncedAt: now
            )
        }

        let config = SharedSpaceConfig(
            provider: SharedSpacesConstants.defaultProvider,
            owner: repo.ownerLogin,
            repo: repo.name,
            branch: branch,
            role: .owner,
            visibility: visibility,
            lastSyncedCommitSha: newCommitSha,
            lastSyncedAt: now,
            etag: nil,
            status: .synced,
            language: language.rawValue
        )

        return SpaceCreationResult(
            config: config,
            noteRemotesByNoteId: remotesByNoteId,
            scaffoldFiles: filesToCommit
        )
    }

    // MARK: - Join Preview & Inspection

    func inspectJoinTarget(
        _ target: SpaceJoinTarget,
        existingFolderId: String? = nil
    ) async throws -> SpaceJoinPreview {
        let signedIn = auth.isSignedIn
        let repo = try await client.fetchRepository(owner: target.owner, repo: target.repo)
        let pendingInvitations = signedIn ? (try? await client.fetchMyPendingInvitations()) ?? [] : []
        let matchingInvitation = pendingInvitations.first {
            $0.owner.caseInsensitiveCompare(target.owner) == .orderedSame
                && $0.repo.caseInsensitiveCompare(target.repo) == .orderedSame
        }

        let derivation = SharedSpaceRole.deriveRoleAndCapabilities(
            signedIn: signedIn,
            repo: repo?.repoInfo,
            hasPendingInvitation: matchingInvitation != nil
        )

        let visibility: SharedSpaceVisibility = (repo?.isPrivate == false) ? .public : .private
        let branch = repo?.defaultBranch ?? SharedSpacesConstants.defaultBranch
        var displayName = repo?.name ?? target.repo
        var language = AppLanguage.english.rawValue
        var headCommitSha: String? = nil
        var previewNotes: [SpaceJoinPreviewNote] = []
        var noteCount = 0
        var hasClarityPadConfig = false
        var updatedAt: Date? = repo?.updatedAt

        if derivation.capabilities.canRead, let repo {
            if let head = try? await client.fetchBranchHeadSha(owner: target.owner, repo: target.repo, branch: branch),
               let commit = try? await client.fetchCommit(owner: target.owner, repo: target.repo, sha: head.sha),
               let tree = try? await client.fetchRecursiveTree(owner: target.owner, repo: target.repo, treeSha: commit.treeSha) {
                headCommitSha = head.sha
                if let commitDate = commit.authoredAt {
                    updatedAt = commitDate
                }

                // Load space.json if present for displayName + language + non-ClarityPad folder notice (§5.4.1)
                if let manifestEntry = tree.first(where: { $0.path == ".claritypad/space.json" && $0.type == "blob" }) {
                    hasClarityPadConfig = true
                    if let manifestRaw = try? await client.fetchBlobText(
                        owner: target.owner,
                        repo: target.repo,
                        sha: manifestEntry.sha,
                        commitSha: head.sha,
                        path: manifestEntry.path,
                        isPublic: !repo.isPrivate
                       ),
                       let manifestData = manifestRaw.data(using: .utf8),
                       let manifest = try? JSONDecoder().decode(SpaceManifest.self, from: manifestData) {
                        if !manifest.name.isEmpty { displayName = manifest.name }
                        language = manifest.language
                    }
                }

                let noteEntries = tree.filter {
                    $0.type == "blob"
                        && !SharedSpacesConstants.systemPaths.contains($0.path)
                        && !$0.path.hasPrefix(SharedSpacesConstants.metadataPrefix)
                        && SpacePathValidator.validateNotePath($0.path).isValid
                        && SpacePathValidator.isWithinSizeLimit($0.size ?? 0)
                }
                noteCount = noteEntries.count

                // Prioritize requested notePath if present, then up to 5 notes for Stage read-only preview
                var ordered = noteEntries
                if let targetPath = target.notePath,
                   let matchIdx = ordered.firstIndex(where: { $0.path == targetPath }) {
                    let item = ordered.remove(at: matchIdx)
                    ordered.insert(item, at: 0)
                }

                for entry in ordered.prefix(5) {
                    if let content = try? await client.fetchBlobText(
                        owner: target.owner,
                        repo: target.repo,
                        sha: entry.sha,
                        commitSha: head.sha,
                        path: entry.path,
                        isPublic: !repo.isPrivate
                    ) {
                        let parsed = SpaceFrontmatterDocument.parse(content)
                        let fallbackTitle = URL(fileURLWithPath: entry.path).deletingPathExtension().lastPathComponent
                        previewNotes.append(SpaceJoinPreviewNote(
                            path: entry.path,
                            title: parsed.title ?? fallbackTitle,
                            summary: parsed.summary,
                            content: content
                        ))
                    }
                }
            }
        }

        return SpaceJoinPreview(
            target: target,
            displayName: displayName,
            description: repo?.description ?? "",
            visibility: visibility,
            branch: branch,
            language: language,
            role: derivation.role,
            capabilities: derivation.capabilities,
            pendingInvitation: matchingInvitation,
            headCommitSha: headCommitSha,
            previewNotes: previewNotes,
            noteCount: noteCount,
            isAlreadyInLibrary: existingFolderId != nil,
            existingFolderId: existingFolderId,
            ownerAvatarURL: repo?.ownerAvatarURL,
            updatedAt: updatedAt,
            hasClarityPadConfig: repo == nil ? true : (!derivation.capabilities.canRead ? true : hasClarityPadConfig)
        )
    }

    // MARK: - Pull & 3-Way Merge (§6.2, §6.4)

    func pullSpace(
        config: SharedSpaceConfig,
        localNotes: [(id: String, title: String, path: String, baseBlobSha: String?, isConflictLocalCopy: Bool)],
        readLocalContent: (String) -> String,
        dateProvider: () -> Date = { Date() }
    ) async throws -> SpacePullOutcome {
        let head = try await client.fetchBranchHeadSha(
            owner: config.owner,
            repo: config.repo,
            branch: config.branch,
            knownETag: config.etag
        )

        if head.notModified || head.sha == config.lastSyncedCommitSha {
            return .upToDate(etag: head.etag)
        }

        let commit = try await client.fetchCommit(owner: config.owner, repo: config.repo, sha: head.sha)
        let remoteTree = try await client.fetchRecursiveTree(owner: config.owner, repo: config.repo, treeSha: commit.treeSha)

        // Exclude local conflict copies from remote matching so they aren't overwritten or treated as remote paths
        let syncableLocalNotes = localNotes.filter { !$0.isConflictLocalCopy }
        let localEntries: [LocalNoteSyncEntry] = syncableLocalNotes.map { note in
            let text = readLocalContent(note.id)
            return LocalNoteSyncEntry(
                id: note.id,
                path: note.path,
                localSha: GitBlobHash.sha1Hex(of: text),
                baseBlobSha: note.baseBlobSha
            )
        }
        let localMetaById = Dictionary(uniqueKeysWithValues: syncableLocalNotes.map { ($0.id, $0) })

        let planned = TreeDiffPlanner.plan(localNotes: localEntries, remoteTree: remoteTree)
        let isPublic = (config.visibility == .public)

        var creates: [SpacePulledCreate] = []
        var updates: [SpacePulledUpdate] = []
        var baseOnlyUpdates: [(noteId: String, remoteSha: String)] = []
        var deletes: [String] = []
        var conflicts: [SpacePulledConflict] = []
        var systemFiles: [String: String] = [:]
        var metadataFiles: [String: String] = [:]
        var skippedOversizePaths: [String] = []

        for item in planned {
            switch item.action {
            case .noop, .keepLocalDirty, .keepLocalReadd, .skipDisallowed:
                continue

            case .skipOversize:
                skippedOversizePaths.append(item.path)

            case .updateBaseOnly:
                if let noteId = item.noteId, let sha = item.remoteSha {
                    let localText = readLocalContent(noteId)
                    baseCache.save(localText, forSha: sha)
                    baseOnlyUpdates.append((noteId: noteId, remoteSha: sha))
                }

            case .deleteLocal:
                if let noteId = item.noteId {
                    deletes.append(noteId)
                }

            case .createLocal:
                guard let sha = item.remoteSha else { continue }
                let text = try await client.fetchBlobText(
                    owner: config.owner,
                    repo: config.repo,
                    sha: sha,
                    commitSha: head.sha,
                    path: item.path,
                    isPublic: isPublic
                )
                baseCache.save(text, forSha: sha)
                let parsed = SpaceFrontmatterDocument.parse(text)
                let fallbackTitle = URL(fileURLWithPath: item.path).deletingPathExtension().lastPathComponent
                let derivedTitle = parsed.title ?? NoteTextUtilities.extractTitleFromFirstLine(text).nilIfEmpty ?? fallbackTitle
                creates.append(SpacePulledCreate(
                    path: item.path,
                    title: derivedTitle,
                    content: text,
                    remoteSha: sha,
                    authorName: commit.authorName,
                    editedAt: commit.authoredAt
                ))

            case .fastForwardLocal:
                guard let noteId = item.noteId, let sha = item.remoteSha else { continue }
                let text = try await client.fetchBlobText(
                    owner: config.owner,
                    repo: config.repo,
                    sha: sha,
                    commitSha: head.sha,
                    path: item.path,
                    isPublic: isPublic
                )
                baseCache.save(text, forSha: sha)
                updates.append(SpacePulledUpdate(
                    noteId: noteId,
                    path: item.path,
                    content: text,
                    baseBlobSha: sha,
                    markDirtyForNextPush: false,
                    authorName: commit.authorName,
                    editedAt: commit.authoredAt
                ))

            case .merge3Way:
                guard let noteId = item.noteId,
                      let remoteSha = item.remoteSha,
                      let localMeta = localMetaById[noteId] else {
                    continue
                }
                let theirs = try await client.fetchBlobText(
                    owner: config.owner,
                    repo: config.repo,
                    sha: remoteSha,
                    commitSha: head.sha,
                    path: item.path,
                    isPublic: isPublic
                )
                baseCache.save(theirs, forSha: remoteSha)
                let ours = readLocalContent(noteId)
                let baseText = localMeta.baseBlobSha.flatMap { baseCache.load(forSha: $0) } ?? ""
                let mergeResult = Diff3.merge(base: baseText, ours: ours, theirs: theirs)

                if mergeResult.clean, let merged = mergeResult.merged {
                    updates.append(SpacePulledUpdate(
                        noteId: noteId,
                        path: item.path,
                        content: merged,
                        baseBlobSha: remoteSha,
                        markDirtyForNextPush: (GitBlobHash.sha1Hex(of: merged) != remoteSha),
                        authorName: commit.authorName,
                        editedAt: commit.authoredAt
                    ))
                } else {
                    // Conflict policy (§6.4, §5.7): NEVER lose text, NEVER emit `<<<<<<<` markers!
                    // Keep remote as canonical note; save local version as named sibling note.
                    let now = dateProvider()
                    let remoteAuthor = commit.authorName
                    let folderLang = SpaceTemplates.resolveLanguage(config.language)
                    conflicts.append(SpacePulledConflict(
                        existingNoteId: noteId,
                        remotePath: item.path,
                        remoteContent: theirs,
                        remoteSha: remoteSha,
                        localCopyTitle: Self.conflictSiblingTitle(
                            for: localMeta.title,
                            authorName: remoteAuthor,
                            date: now,
                            language: folderLang
                        ),
                        localCopyPath: Self.conflictSiblingPath(for: item.path, date: now),
                        localCopyContent: ours,
                        remoteAuthorName: remoteAuthor
                    ))
                }

            case .syncSystemFile:
                guard let sha = item.remoteSha else { continue }
                if let text = try? await client.fetchBlobText(
                    owner: config.owner,
                    repo: config.repo,
                    sha: sha,
                    commitSha: head.sha,
                    path: item.path,
                    isPublic: isPublic
                ) {
                    systemFiles[item.path] = text
                }

            case .syncMetadata:
                guard let sha = item.remoteSha else { continue }
                if let text = try? await client.fetchBlobText(
                    owner: config.owner,
                    repo: config.repo,
                    sha: sha,
                    commitSha: head.sha,
                    path: item.path,
                    isPublic: isPublic
                ) {
                    metadataFiles[item.path] = text
                }
            }
        }

        return .apply(SpacePullApplyPlan(
            newCommitSha: head.sha,
            newETag: head.etag,
            creates: creates,
            updates: updates,
            baseOnlyUpdates: baseOnlyUpdates,
            deletes: deletes,
            conflicts: conflicts,
            systemFiles: systemFiles,
            metadataFiles: metadataFiles,
            skippedOversizePaths: skippedOversizePaths
        ))
    }

    static func dedupeEditorAvatars(from commits: [SpaceCommit]) -> [SpaceEditorAvatar] {
        var seen = Set<String>()
        var avatars: [SpaceEditorAvatar] = []
        for commit in commits.sorted(by: { $0.date > $1.date }) {
            let key = (commit.authorLogin ?? commit.authorName).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            avatars.append(SpaceEditorAvatar(
                login: commit.authorLogin,
                name: commit.authorName,
                avatarURL: commit.authorAvatarURL,
                lastEditedAt: commit.date
            ))
        }
        return avatars
    }

    // MARK: - Push (Editors / Owners — §6.3)

    func pushSpace(
        config: SharedSpaceConfig,
        spaceName: String,
        localNotes: [(id: String, title: String, path: String, baseBlobSha: String?, isConflictLocalCopy: Bool)],
        deletedPaths: [String],
        readLocalContent: (String) -> String,
        commitMessageOverride: String? = nil
    ) async throws -> SpacePushOutcome {
        guard config.role.canEditDirectly else {
            throw SharedSpaceError.forbidden("Only editors can sync changes directly to this folder.")
        }

        var changedFiles: [String: String] = [:]
        var changedTitles: [String] = []
        var updatedShas: [String: String] = [:]
        var indexNotes: [SpaceIndexNoteEntry] = []

        for note in localNotes where !note.isConflictLocalCopy {
            guard SpacePathValidator.validateNotePath(note.path).isValid else { continue }
            let content = readLocalContent(note.id)
            let byteCount = content.utf8.count
            guard SpacePathValidator.isWithinSizeLimit(byteCount) else {
                throw SharedSpaceError.fileTooLarge(path: note.path, bytes: byteCount)
            }
            indexNotes.append(SpaceIndexNoteEntry(path: note.path, title: note.title, content: content))

            let localSha = GitBlobHash.sha1Hex(of: content)
            if note.baseBlobSha != localSha {
                changedFiles[note.path] = content
                changedTitles.append(note.title)
                updatedShas[note.path] = localSha
            }
        }

        let validDeletes = deletedPaths.filter {
            SpacePathValidator.validateNotePath($0).isValid && changedFiles[$0] == nil
        }

        guard !changedFiles.isEmpty || !validDeletes.isEmpty else {
            return .nothingToPush
        }

        // Auto-regenerate INDEX.md with one-line summaries (zero AI calls)
        let lang = SpaceTemplates.resolveLanguage(config.language)
        changedFiles["INDEX.md"] = SpaceTemplates.indexMarkdown(
            spaceName: spaceName,
            language: lang,
            notes: indexNotes
        )

        let parentSha: String
        if let knownHead = config.lastSyncedCommitSha, !knownHead.isEmpty {
            parentSha = knownHead
        } else {
            parentSha = try await client.fetchBranchHeadSha(owner: config.owner, repo: config.repo, branch: config.branch).sha
        }
        let parentCommit = try await client.fetchCommit(owner: config.owner, repo: config.repo, sha: parentSha)

        let message = commitMessageOverride ?? Self.autoCommitMessage(
            for: .update(titles: changedTitles.isEmpty ? validDeletes : changedTitles)
        )

        do {
            let newCommitSha = try await client.commitFiles(
                owner: config.owner,
                repo: config.repo,
                branch: config.branch,
                parentCommitSha: parentCommit.sha,
                baseTreeSha: parentCommit.treeSha,
                changes: changedFiles,
                deletions: validDeletes,
                message: message
            )

            for (path, sha) in updatedShas {
                if let text = changedFiles[path] {
                    baseCache.save(text, forSha: sha)
                }
            }

            return .pushed(commitSha: newCommitSha, updatedBlobShasByPath: updatedShas, pushedAt: Date())
        } catch SharedSpaceError.nonFastForward {
            return .needsPullAndRetry
        }
    }

    // MARK: - Version History & Non-Destructive Restore

    func fetchHistory(config: SharedSpaceConfig, path: String, limit: Int = 30) async throws -> [SpaceCommit] {
        try await client.fetchCommits(owner: config.owner, repo: config.repo, branch: config.branch, path: path, perPage: limit)
    }

    func fetchVersionContent(config: SharedSpaceConfig, path: String, commitSha: String) async throws -> String {
        try await client.fetchFileContentAtRef(
            owner: config.owner,
            repo: config.repo,
            path: path,
            ref: commitSha,
            isPublic: config.visibility == .public
        )
    }

    // MARK: - Phase 3 & UX-4: Suggestions (Fork PR for Contributors, Same-Repo Branch PR for Editors)

    func submitSuggestion(
        config: SharedSpaceConfig,
        noteTitle: String,
        notePath: String,
        newContent: String,
        message: String,
        currentUserLogin: String,
        useSameRepositoryBranch: Bool = false,
        date: Date = Date()
    ) async throws -> SpaceSuggestion {
        guard SpacePathValidator.validateNotePath(notePath).isValid else {
            throw SharedSpaceError.invalidPath(notePath)
        }
        guard SpacePathValidator.isWithinSizeLimit(newContent.utf8.count) else {
            throw SharedSpaceError.fileTooLarge(path: notePath, bytes: newContent.utf8.count)
        }

        let branchName = Self.suggestionBranchName(username: currentUserLogin, notePathOrTitle: notePath, date: date)
        let upstreamHead = try await client.fetchBranchHeadSha(owner: config.owner, repo: config.repo, branch: config.branch)
        let upstreamCommit = try await client.fetchCommit(owner: config.owner, repo: config.repo, sha: upstreamHead.sha)

        let targetOwner: String
        let targetRepo: String
        let pullHead: String

        if useSameRepositoryBranch {
            // Editors/owners in Suggesting mode create a branch in the shared folder repo directly (§5.6).
            targetOwner = config.owner
            targetRepo = config.repo
            pullHead = branchName
            try await client.createBranch(
                owner: targetOwner,
                repo: targetRepo,
                branchName: branchName,
                fromSha: upstreamHead.sha
            )
        } else {
            let fork = try await client.createOrGetFork(owner: config.owner, repo: config.repo)
            targetOwner = fork.ownerLogin
            targetRepo = fork.name
            pullHead = "\(fork.ownerLogin):\(branchName)"

            // GitHub POST /forks returns HTTP 202 asynchronously while cloning; poll with bounded
            // progressive backoff on transient 404/409 until the fork is ready for branch creation.
            let maxForkReadyAttempts = 5
            var lastForkError: Error?
            var createdSuggestionBranch = false
            for attempt in 1...maxForkReadyAttempts {
                do {
                    try await client.createBranch(
                        owner: targetOwner,
                        repo: targetRepo,
                        branchName: branchName,
                        fromSha: upstreamHead.sha
                    )
                    createdSuggestionBranch = true
                    break
                } catch let err as SharedSpaceError {
                    let isTransientForkInit: Bool
                    switch err {
                    case .notFound, .nonFastForward:
                        isTransientForkInit = true
                    case .unexpectedResponse(let status, _) where status == 404 || status == 409:
                        isTransientForkInit = true
                    default:
                        isTransientForkInit = false
                    }
                    if isTransientForkInit && attempt < maxForkReadyAttempts {
                        lastForkError = err
                        let delayNanos = UInt64(attempt) * 500_000_000
                        try await forkRetrySleep(delayNanos)
                        continue
                    }
                    throw err
                }
            }
            if !createdSuggestionBranch, let lastForkError {
                throw lastForkError
            }
        }

        let trimmedMsg = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let prTitle = trimmedMsg.isEmpty ? "Suggest update to \(noteTitle)" : trimmedMsg

        _ = try await client.commitFiles(
            owner: targetOwner,
            repo: targetRepo,
            branch: branchName,
            parentCommitSha: upstreamCommit.sha,
            baseTreeSha: upstreamCommit.treeSha,
            changes: [notePath: newContent],
            deletions: [],
            message: prTitle
        )

        return try await client.createPullRequest(
            owner: config.owner,
            repo: config.repo,
            title: prTitle,
            body: trimmedMsg.isEmpty ? "Suggested edit for `\(notePath)` from ClarityPad." : trimmedMsg,
            head: pullHead,
            base: config.branch
        )
    }

    func listSuggestions(config: SharedSpaceConfig) async throws -> [SpaceSuggestion] {
        try await client.listPullRequests(owner: config.owner, repo: config.repo, state: "open")
    }

    func loadSuggestionFiles(
        config: SharedSpaceConfig,
        suggestion: SpaceSuggestion
    ) async throws -> [SpaceSuggestionFile] {
        if suggestion.isOfflineFile {
            return suggestion.files
        }
        guard let prNumber = suggestion.number else { return suggestion.files }
        let prFiles = try await client.fetchPullRequestFiles(owner: config.owner, repo: config.repo, number: prNumber)
        let isPublic = (config.visibility == .public)
        let headParts = suggestion.headRepoFullName?.split(separator: "/").map(String.init)
        let headOwner = (headParts?.count == 2) ? headParts![0] : config.owner
        let headRepo = (headParts?.count == 2) ? headParts![1] : config.repo
        let headRef = suggestion.headRef ?? config.branch

        var loaded: [SpaceSuggestionFile] = []
        for file in prFiles where SpacePathValidator.validateNotePath(file.filename).isValid {
            let baseText = (file.status == "added")
                ? ""
                : ((try? await client.fetchFileContentAtRef(owner: config.owner, repo: config.repo, path: file.filename, ref: config.branch, isPublic: isPublic)) ?? "")
            let proposedText = (file.status == "removed")
                ? ""
                : ((try? await client.fetchFileContentAtRef(owner: headOwner, repo: headRepo, path: file.filename, ref: headRef, isPublic: isPublic)) ?? "")
            loaded.append(SpaceSuggestionFile(
                path: file.filename,
                status: file.status,
                baseContent: baseText,
                proposedContent: proposedText,
                patch: file.patch
            ))
        }
        return loaded
    }

    func acceptSuggestion(config: SharedSpaceConfig, suggestion: SpaceSuggestion) async throws {
        guard let number = suggestion.number else { return }
        try await client.mergePullRequest(owner: config.owner, repo: config.repo, number: number, commitTitle: suggestion.title)
    }

    func declineSuggestion(config: SharedSpaceConfig, suggestion: SpaceSuggestion) async throws {
        guard let number = suggestion.number else { return }
        try await client.closePullRequest(owner: config.owner, repo: config.repo, number: number)
    }

    /// Account-less suggestion file export (§8 Phase 3): embeds `suggestion_for` & `suggestion_message`
    /// in lossless YAML frontmatter so anyone without a GitHub account can send a `.md` file to an Editor.
    static func exportSuggestionFile(
        config: SharedSpaceConfig,
        noteTitle: String,
        notePath: String,
        content: String,
        message: String
    ) -> (filename: String, content: String) {
        var fields: [(key: String, value: String)] = [
            ("suggestion_for", "\(config.owner)/\(config.repo)/\(notePath)"),
        ]
        let trimmedMsg = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedMsg.isEmpty {
            fields.append(("suggestion_message", trimmedMsg))
        }
        let parsed = SpaceFrontmatterDocument.parse(content)
        if parsed.title == nil {
            fields.insert(("title", noteTitle), at: 0)
        }
        let exportedContent = SpaceFrontmatterDocument.updating(content, fields: fields)
        let stem = SpacePathValidator.slugify(noteTitle, fallback: "note")
        return ("\(stem)-suggestion.md", exportedContent)
    }

    /// Parses an imported suggestion `.md` file containing `suggestion_for: <owner>/<repo>/<path>`.
    static func parseSuggestionFile(
        rawMarkdown: String,
        existingBaseContent: String = ""
    ) -> SpaceSuggestion? {
        let parsed = SpaceFrontmatterDocument.parse(rawMarkdown)
        guard parsed.hasFrontmatter,
              let target = parsed.suggestionFor,
              !target.isEmpty else {
            return nil
        }

        let parts = target.split(separator: "/", maxSplits: 2).map(String.init)
        guard parts.count == 3 else { return nil }
        let notePath = parts[2]
        guard SpacePathValidator.validateNotePath(notePath).isValid else { return nil }

        let title = parsed.title ?? URL(fileURLWithPath: notePath).deletingPathExtension().lastPathComponent
        let msg = parsed.suggestionMessage ?? "Imported suggestion for \(title)"
        let file = SpaceSuggestionFile(
            path: notePath,
            status: existingBaseContent.isEmpty ? "added" : "modified",
            baseContent: existingBaseContent,
            proposedContent: rawMarkdown,
            patch: nil
        )
        return SpaceSuggestion(
            id: "offline-\(UUID().uuidString.prefix(8))",
            number: nil,
            title: title,
            message: msg,
            authorLogin: "Suggestion file",
            authorAvatarURL: nil,
            createdAt: Date(),
            state: "open",
            headRef: nil,
            headRepoFullName: nil,
            mergeable: true,
            mergeableState: "clean",
            files: [file],
            isOfflineFile: true,
            targetPath: notePath
        )
    }

    // MARK: - People Management (Phase 3)

    func listPeople(config: SharedSpaceConfig) async throws -> [SpaceCollaborator] {
        async let active = client.listCollaborators(owner: config.owner, repo: config.repo)
        async let pending = client.listRepoInvitations(owner: config.owner, repo: config.repo)
        let activeList = try await active
        let pendingList = (try? await pending) ?? []
        return activeList + pendingList
    }

    func invitePerson(config: SharedSpaceConfig, username: String) async throws {
        try await client.inviteCollaborator(owner: config.owner, repo: config.repo, username: username)
    }

    func removePerson(config: SharedSpaceConfig, collaborator: SpaceCollaborator) async throws {
        if collaborator.isPendingInvitation, let invId = collaborator.invitationId {
            try await client.cancelRepoInvitation(owner: config.owner, repo: config.repo, invitationId: invId)
        } else {
            try await client.removeCollaborator(owner: config.owner, repo: config.repo, username: collaborator.login)
        }
    }

    // MARK: - Phase 4: AI Hand-Off Helpers

    /// Builds an `llms-full` style context pack concatenating `AGENTS.md`, `INDEX.md`, and selected notes
    /// with path headers and an approximate token count (`chars / 4`, warning above 150k).
    static func buildCopyForAIPack(
        spaceName: String,
        agentsMd: String,
        indexMd: String,
        notes: [(path: String, content: String)]
    ) -> SpaceAIPack {
        var sections: [String] = [
            "# ClarityPad Shared Folder Context Pack — \(spaceName)",
            "",
            "---",
            "## FILE: AGENTS.md",
            "---",
            agentsMd.trimmingCharacters(in: .whitespacesAndNewlines),
            "",
            "---",
            "## FILE: INDEX.md",
            "---",
            indexMd.trimmingCharacters(in: .whitespacesAndNewlines),
        ]

        let sortedNotes = notes.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        for note in sortedNotes {
            sections.append("")
            sections.append("---")
            sections.append("## FILE: \(note.path)")
            sections.append("---")
            sections.append(note.content.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        let markdown = sections.joined(separator: "\n") + "\n"
        let estimatedTokens = max(1, Int(ceil(Double(markdown.count) / 4.0)))
        return SpaceAIPack(
            markdown: markdown,
            estimatedTokens: estimatedTokens,
            exceedsRecommendedLimit: estimatedTokens > SharedSpacesConstants.aiTokenWarningThreshold,
            includedNoteCount: sortedNotes.count
        )
    }

    /// Parses clipboard/pasted AI Markdown output, detecting YAML frontmatter (`title`, `type`, `status`)
    /// and producing a ready-to-create note draft.
    static func parsePastedAIOutput(_ rawText: String) -> ParsedAINoteDraft {
        let normalized = MarkdownDocument.normalizeLineEndings(rawText)
        let parsed = SpaceFrontmatterDocument.parse(normalized)
        let fallbackHeading = NoteTextUtilities.extractTitleFromFirstLine(normalized)
        let title = parsed.title?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            ?? fallbackHeading.nilIfEmpty
            ?? NoteTextUtilities.defaultNoteTitle
        return ParsedAINoteDraft(
            title: title,
            noteType: parsed.type,
            status: parsed.status,
            suggestedFilename: SpacePathValidator.slugifyNoteFilename(title),
            content: normalized,
            hasFrontmatter: parsed.hasFrontmatter
        )
    }

    /// Loads customized prompts from a materialized space's `.claritypad/prompts/` directory,
    /// falling back to localized built-in prompts when absent.
    static func loadPrompts(
        spaceName: String,
        language: AppLanguage,
        materializedSpaceDir: URL?
    ) -> [SpacePromptTemplate] {
        var templates: [SpacePromptTemplate] = []
        var seenPaths = Set<String>()

        if let dir = materializedSpaceDir {
            let promptsDir = dir.appendingPathComponent(".claritypad/prompts", isDirectory: true)
            if let files = try? FileManager.default.contentsOfDirectory(at: promptsDir, includingPropertiesForKeys: nil) {
                for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where file.pathExtension.lowercased() == "md" {
                    let relPath = ".claritypad/prompts/\(file.lastPathComponent)"
                    if let content = try? String(contentsOf: file, encoding: .utf8), !content.isEmpty {
                        let stem = file.deletingPathExtension().lastPathComponent
                        let displayName = SpacePromptKind(rawValue: stem)?.displayName(language: language) ?? stem
                        templates.append(SpacePromptTemplate(id: stem, name: displayName, path: relPath, content: content))
                        seenPaths.insert(relPath)
                    }
                }
            }
        }

        for kind in SpacePromptKind.allCases where !seenPaths.contains(kind.filePath) {
            templates.append(SpacePromptTemplate(
                id: kind.rawValue,
                name: kind.displayName(language: language),
                path: kind.filePath,
                content: SpaceTemplates.promptMarkdown(kind: kind, spaceName: spaceName, language: language)
            ))
        }

        return templates
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
