import AppKit
import Combine
import Foundation

// MARK: - Library Store (100% Local Apple Notes Folder Engine + Real .md Files)

/// Scalable 100% local Workspace & Library engine modeled on ClarityPad's Apple Notes
/// folder architecture.
///
/// Storage layout under the chosen local root directory (default `~/Documents/QuickMD`
/// or sandbox container Documents/QuickMD):
/// - `<Root>/<FolderName>/<NoteTitle>.md`: real single-level folders & real UTF-8 `.md` files
/// - `<Root>/.quickmd/workspace.json`: compact metadata index (order, timestamps, manual titles, UI prefs)
///
/// Startup parses `.quickmd/workspace.json` and reconciles the single-level folder tree
/// in O(stat) without reading megabyte note bodies into memory, backed by a bounded LRU cache
/// (24 entries / 32 MB), 300ms debounced async atomic auto-saves, concurrent bulk import,
/// and 5-second undo snapshots for destructive actions.
@MainActor
final class LibraryStore: ObservableObject {

    static let shared = LibraryStore()

    static let defaultProtectedFolderName = "Notes"
    static let maxCachedNoteCount = 24
    static let maxCachedByteBudget = 32 * 1024 * 1024
    static let autosaveDebounceNanoseconds: UInt64 = 300_000_000
    static let undoWindowSeconds: TimeInterval = 5.0
    static var spacePushDebounceNanoseconds: UInt64 = 25_000_000_000
    static let spacePollIntervalNanoseconds: UInt64 = 60_000_000_000
    static var invitationPollIntervalNanoseconds: UInt64 = 20_000_000_000

    private static let rootBookmarkDefaultsKey = "QuickMD.LibraryRootBookmark"
    private static let rootPathDefaultsKey = "QuickMD.LibraryRootPath"
    private static let hasShownFirstShareNoticeDefaultsKey = "ClarityPad2.HasShownFirstShareNotice"
    private static let hasSeenShareCoachMarkDefaultsKey = "ClarityPad2.HasSeenShareCoachMark"
    private static let hasSeenSharedFolderCoachMarkDefaultsKey = "ClarityPad2.HasSeenSharedFolderCoachMark"
    private static let requestedAccessKeysDefaultsKey = "ClarityPad2.RequestedAccessSpaceKeys"

    // MARK: Published State

    @Published private(set) var index: LibraryWorkspaceIndex
    @Published private(set) var activeContent: String = ""
    @Published private(set) var saveState: LibrarySaveState = .idle
    @Published var searchQuery: String = ""
    @Published private(set) var importProgress: LibraryImportProgress?
    @Published private(set) var activeUndo: LibraryUndoAction?
    @Published private(set) var rootURL: URL

    // MARK: Shared Spaces Published State

    @Published private(set) var githubAccount: GitHubAccountSession?
    @Published private(set) var activeDeviceChallenge: DeviceCodeChallenge?
    @Published private(set) var isSigningInToGitHub: Bool = false
    @Published private(set) var authError: SharedSpaceError?
    @Published private(set) var authErrorMessage: String?
    @Published var pendingAuthAction: PendingAuthAction?
    @Published var isSignInSheetPresented: Bool = false
    @Published private(set) var lastResumedAuthAction: PendingAuthAction?
    @Published var pendingSpaceJoinTarget: SpaceJoinTarget?
    @Published private(set) var pendingSpaceJoinPreview: SpaceJoinPreview?
    @Published private(set) var isLoadingJoinPreview: Bool = false
    @Published private(set) var spaceJoinErrorMessage: String?
    @Published private(set) var spaceExternalChanges: [String: [SpaceExternalChange]] = [:]
    @Published private(set) var spaceSuggestions: [String: [SpaceSuggestion]] = [:]
    @Published private(set) var spaceCollaborators: [String: [SpaceCollaborator]] = [:]
    @Published private(set) var folderEditorAvatars: [String: [SpaceEditorAvatar]] = [:]
    @Published private(set) var myPendingInvitations: [SpaceInvitation] = []
    @Published private(set) var pendingAccessRequests: [String: [SpaceAccessRequest]] = [:]
    @Published var pendingShareRequestFolderId: String?
    @Published private(set) var requestedSpaceKeys: Set<String> = []
    @Published private(set) var lastAutoJoinedFolderId: String?
    @Published private(set) var detectedClipboardInviteTarget: SpaceJoinTarget?
    @Published var isShowingChangeHighlights: Bool = false
    @Published var dismissedChangedBannerFolderIds: Set<String> = []
    @Published private(set) var previousSeenBlobShaByNoteId: [String: String] = [:]
    @Published var hasShownFirstShareNotice: Bool = false {
        didSet {
            spaceSyncEngine.diskManager.defaults.set(hasShownFirstShareNotice, forKey: Self.hasShownFirstShareNoticeDefaultsKey)
        }
    }
    @Published var hasSeenShareCoachMark: Bool = false {
        didSet {
            spaceSyncEngine.diskManager.defaults.set(hasSeenShareCoachMark, forKey: Self.hasSeenShareCoachMarkDefaultsKey)
        }
    }
    @Published var hasSeenSharedFolderCoachMark: Bool = false {
        didSet {
            spaceSyncEngine.diskManager.defaults.set(hasSeenSharedFolderCoachMark, forKey: Self.hasSeenSharedFolderCoachMarkDefaultsKey)
        }
    }
    @Published var coachMarkShownThisSession: Bool = false
    @Published var activeCoachMark: SpaceCoachMarkKind? = nil
    @Published private(set) var activeSyncingFolderIds: Set<String> = []
    @Published private(set) var pendingContributorNoteIds: Set<String> = []
    @Published private(set) var lastSpaceErrorMessage: String?
    @Published private(set) var folderErrorPresentations: [String: SpaceErrorPresentation] = [:]
    @Published var activeSpaceErrorPresentation: SpaceErrorPresentation?

    // MARK: Paths & Caches

    var metadataDirectoryURL: URL { rootURL.appendingPathComponent(".quickmd", isDirectory: true) }
    var indexURL: URL { metadataDirectoryURL.appendingPathComponent("workspace.json", isDirectory: false) }
    var sharedBaseCacheDirectoryURL: URL { metadataDirectoryURL.appendingPathComponent("shared-base", isDirectory: true) }

    var rootDisplayPath: String {
        (rootURL.path as NSString).abbreviatingWithTildeInPath
    }

    private var activeSecurityScopedRoot: URL?

    /// Lightweight per-note content LRU cache. Dirty/pending entries are retained separately
    /// until their atomic disk write finishes so active edits are never evicted mid-flight.
    private var contentCache: [String: String] = [:]
    private var cacheOrder: [String] = []
    private var cacheBytes: Int = 0
    private var dirtyContents: [String: String] = [:]

    private var saveTask: Task<Void, Never>?
    private var undoDismissTask: Task<Void, Never>?
    private var importCancelled = false
    private var selectionSequence: Int = 0
    private var resolvingDraftNoteIds = Set<String>()

    let spaceSyncEngine: SpaceSyncEngine
    private var spacePushTasks: [String: Task<Void, Never>] = [:]
    private var spacePollTask: Task<Void, Never>?
    private var invitationPollTask: Task<Void, Never>?
    private var spaceWatchers: [String: SpaceDirectoryWatcher] = [:]
    private var pendingDeletedRemotePaths: [String: Set<String>] = [:]
    private var suppressSpacePushScheduling = false
    private var selfWritingMaterializedFolderIds = Set<String>()
    private var authPollTask: Task<Void, Never>?
    private var cachedSpaceSystemFiles: [String: [String: String]] = [:]
    private var handledClipboardInviteKeys = Set<String>()
    private var cachedNoteAttributionByBlobKey: [String: SpaceEditorAvatar] = [:]

    /// Optional UI save-location prompt invoked when leaving an unsaved `needsSaveLocation` draft.
    @MainActor var saveDestinationHandler: ((LibraryNote, String) -> URL?)?

    /// Optional UI callback invoked whenever a `PendingAuthAction` resumes after sign-in (§5.1-A).
    @MainActor var pendingAuthActionHandler: ((PendingAuthAction) -> Void)?

    /// Optional UI callback when opening a `?request=@user` link should focus/open a folder's Share dialog (§5.3-C).
    @MainActor var openShareDialogHandler: ((String) -> Void)?

    // MARK: Computed Views

    var isEmptyWorkspace: Bool {
        index.folders.isEmpty && index.notes.isEmpty
    }

    var showsFoldersColumn: Bool {
        index.ui.sidebarMode == .allOpen
    }

    var showsNotesColumn: Bool {
        index.ui.sidebarMode != .collapsed
    }

    var sortedFolders: [LibraryFolder] {
        index.folders.sorted {
            if $0.order != $1.order { return $0.order < $1.order }
            return $0.createdAt < $1.createdAt
        }
    }

    var localFolders: [LibraryFolder] {
        sortedFolders.filter { !$0.isSharedSpace }
    }

    var sharedFolders: [LibraryFolder] {
        sortedFolders.filter { $0.isSharedSpace }
    }

    var hasSharedSpaces: Bool {
        index.folders.contains(where: \.isSharedSpace)
    }

    var activeSharedSpace: SharedSpaceConfig? {
        activeFolder?.sharedSpace
    }

    var isSignedInToGitHub: Bool {
        spaceSyncEngine.auth.isSignedIn
    }

    /// Account chip session state (`login`, `handle`, `avatarNSURL`, `initials`, `manageAccessURL`) for Column 1 (§4.2).
    var githubAccountSession: GitHubAccountSession? {
        githubAccount
    }

    var activeFolder: LibraryFolder? {
        guard let fid = index.activeFolderId else { return nil }
        return index.folders.first(where: { $0.id == fid })
    }

    var activeNote: LibraryNote? {
        guard let nid = index.activeNoteId else { return nil }
        return index.notes.first(where: { $0.id == nid })
    }

    /// Single-pass O(N) folder note counts for rendering 1,000+ notes smoothly.
    var folderNoteCounts: [String: Int] {
        var counts: [String: Int] = [:]
        counts.reserveCapacity(index.folders.count)
        let sharedFolderIds = Set(sharedFolders.map(\.id))
        for note in index.notes {
            if sharedFolderIds.contains(note.folderId),
               let remotePath = note.remote?.path,
               LibraryNote.isHiddenSystemNotePath(remotePath) {
                continue
            }
            counts[note.folderId, default: 0] += 1
        }
        return counts
    }

    var totalNoteCount: Int {
        let sharedFolderIds = Set(sharedFolders.map(\.id))
        return index.notes.reduce(0) { count, note in
            if sharedFolderIds.contains(note.folderId),
               let remotePath = note.remote?.path,
               LibraryNote.isHiddenSystemNotePath(remotePath) {
                return count
            }
            return count + 1
        }
    }

    /// Filtered & sectioned note rows ready for the Notes rail (`All Notes` grouped by date
    /// or folder notes sorted by user drag order).
    var displayedSections: [LibraryNotesSection] {
        let isAllView = index.ui.sidebarView == .all
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let sharedFolderIds = Set(sharedFolders.map(\.id))

        let visibleNotes: [LibraryNote] = index.notes.filter { note in
            if sharedFolderIds.contains(note.folderId),
               let remotePath = note.remote?.path,
               LibraryNote.isHiddenSystemNotePath(remotePath) {
                return false
            }
            return true
        }

        let baseNotes: [LibraryNote]
        if isAllView {
            baseNotes = visibleNotes.sorted {
                if $0.updatedAt != $1.updatedAt { return $0.updatedAt > $1.updatedAt }
                return $0.order < $1.order
            }
        } else if let fid = index.activeFolderId {
            baseNotes = visibleNotes
                .filter { $0.folderId == fid }
                .sorted { $0.order < $1.order }
        } else {
            baseNotes = []
        }

        let filtered: [LibraryNote]
        if query.isEmpty {
            filtered = baseNotes
        } else {
            let folderNames = Dictionary(uniqueKeysWithValues: index.folders.map { ($0.id, $0.name.lowercased()) })
            filtered = baseNotes.filter { note in
                note.searchText.contains(query) || (folderNames[note.folderId]?.contains(query) ?? false)
            }
        }

        guard !filtered.isEmpty else { return [] }

        if isAllView {
            var buckets: [LibraryDateGroup: [LibraryNote]] = [:]
            for note in filtered {
                let grp = NoteTextUtilities.dateGroup(for: note.updatedAt)
                buckets[grp, default: []].append(note)
            }
            return LibraryDateGroup.allCases.compactMap { group in
                guard let items = buckets[group], !items.isEmpty else { return nil }
                return LibraryNotesSection(id: "grp_\(group.rawValue)", title: group.rawValue, notes: items)
            }
        }

        return [LibraryNotesSection(id: "folder_\(index.activeFolderId ?? "none")", title: nil, notes: filtered)]
    }

    var notesHeadingTitle: String {
        if index.ui.sidebarView == .all { return "All Notes" }
        return activeFolder?.name ?? Self.defaultProtectedFolderName
    }

    // MARK: Initialization

    init(
        rootURL: URL? = nil,
        preloadActiveNote: Bool = true,
        spaceSyncEngine: SpaceSyncEngine? = nil
    ) {
        let resolvedRoot: URL
        if let rootURL {
            resolvedRoot = rootURL
        } else {
            let (resolved, scoped) = Self.resolveDefaultRootURL()
            resolvedRoot = resolved
            self.activeSecurityScopedRoot = scoped
        }
        self.rootURL = resolvedRoot
        let defaultBaseCacheDir = resolvedRoot
            .appendingPathComponent(".quickmd", isDirectory: true)
            .appendingPathComponent("shared-base", isDirectory: true)
        let hasInjectedEngine = (spaceSyncEngine != nil)
        self.spaceSyncEngine = spaceSyncEngine ?? SpaceSyncEngine(baseCacheDirectory: defaultBaseCacheDir)
        self.index = LibraryWorkspaceIndex()
        ensureRootDirectories()
        loadAndSyncWorkspace()
        self.index.ui.editorLayout = .readerOnly
        if preloadActiveNote, let activeId = index.activeNoteId {
            activeContent = readNoteContentSynchronously(id: activeId)
            cacheContent(activeContent, for: activeId)
        }
        if SharedSpacesFeatureGate.isActive {
            let defaults = self.spaceSyncEngine.diskManager.defaults
            self.hasShownFirstShareNotice = defaults.bool(forKey: Self.hasShownFirstShareNoticeDefaultsKey)
            self.hasSeenShareCoachMark = defaults.bool(forKey: Self.hasSeenShareCoachMarkDefaultsKey)
            self.hasSeenSharedFolderCoachMark = defaults.bool(forKey: Self.hasSeenSharedFolderCoachMarkDefaultsKey)
            if let savedKeys = defaults.array(forKey: Self.requestedAccessKeysDefaultsKey) as? [String] {
                self.requestedSpaceKeys = Set(savedKeys.map { $0.lowercased() })
            }
            for folder in self.index.folders {
                if let cached = folder.sharedSpace?.cachedRecentEditors, !cached.isEmpty {
                    self.folderEditorAvatars[folder.id] = cached
                }
            }
            let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            if hasInjectedEngine || !isRunningTests {
                self.githubAccount = self.spaceSyncEngine.auth.currentSession()
            }
            startWatchersForMaterializedSpaces()
        }
    }

    deinit {
        activeSecurityScopedRoot?.stopAccessingSecurityScopedResource()
        invitationPollTask?.cancel()
        spacePollTask?.cancel()
        for watcher in spaceWatchers.values {
            watcher.stop()
        }
    }

    private static var isSandboxed: Bool {
        ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
    }

    private static func resolveDefaultRootURL() -> (url: URL, scoped: URL?) {
        let defaults = UserDefaults.standard
        if isSandboxed,
           let bookmark = defaults.data(forKey: rootBookmarkDefaultsKey) {
            var stale = false
            if let resolved = try? URL(
                resolvingBookmarkData: bookmark,
                options: .withSecurityScope,
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            ) {
                if stale, let refreshed = try? resolved.bookmarkData(options: .withSecurityScope) {
                    defaults.set(refreshed, forKey: rootBookmarkDefaultsKey)
                }
                if resolved.startAccessingSecurityScopedResource() {
                    return (resolved, resolved)
                }
            }
        }
        if !isSandboxed,
           let savedPath = defaults.string(forKey: rootPathDefaultsKey),
           !savedPath.isEmpty {
            return (URL(fileURLWithPath: savedPath, isDirectory: true), nil)
        }
        let docsBase: URL
        if isSandboxed {
            docsBase = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        } else {
            docsBase = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents", isDirectory: true)
        }
        return (docsBase.appendingPathComponent("ClarityPad", isDirectory: true), nil)
    }

    /// Presents a standard macOS folder chooser so the user can point QuickMD's local
    /// library at any local folder (e.g. `~/Documents/Notes`).
    @discardableResult
    func chooseLocalRootFolder() -> Bool {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.directoryURL = rootURL
        panel.prompt = "Use Folder"
        panel.message = "Choose a local folder for ClarityPad notebooks and Markdown files."
        guard panel.runModal() == .OK, let picked = panel.url else { return false }
        switchRootFolder(to: picked)
        return true
    }

    func switchRootFolder(to newURL: URL) {
        flushPendingSaves()
        dismissUndo()
        activeSecurityScopedRoot?.stopAccessingSecurityScopedResource()
        activeSecurityScopedRoot = nil

        let defaults = UserDefaults.standard
        if Self.isSandboxed {
            if newURL.startAccessingSecurityScopedResource() {
                activeSecurityScopedRoot = newURL
            }
            if let data = try? newURL.bookmarkData(options: .withSecurityScope) {
                defaults.set(data, forKey: Self.rootBookmarkDefaultsKey)
            }
        }
        defaults.set(newURL.path, forKey: Self.rootPathDefaultsKey)

        contentCache.removeAll()
        cacheOrder.removeAll()
        cacheBytes = 0
        dirtyContents.removeAll()

        rootURL = newURL
        index = LibraryWorkspaceIndex()
        ensureRootDirectories()
        loadAndSyncWorkspace()
        index.ui.editorLayout = .readerOnly
        selectionSequence += 1
        if let activeId = index.activeNoteId {
            activeContent = readNoteContentSynchronously(id: activeId)
            cacheContent(activeContent, for: activeId)
        } else {
            activeContent = ""
        }
        saveState = .idle
    }

    func revealRootFolderInFinder() {
        ensureRootDirectories()
        NSWorkspace.shared.activateFileViewerSelecting([rootURL])
    }

    private func ensureRootDirectories() {
        try? FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: metadataDirectoryURL, withIntermediateDirectories: true)
    }

    private func folderDirectoryURL(for folder: LibraryFolder) -> URL {
        rootURL.appendingPathComponent(folder.directoryName, isDirectory: true)
    }

    private func ensureDirectory(for folder: LibraryFolder) {
        ensureRootDirectories()
        try? FileManager.default.createDirectory(at: folderDirectoryURL(for: folder), withIntermediateDirectories: true)
    }

    // MARK: - Persistence, Normalization & Disk Sync

    private static func normalizedRelativePathKey(_ relativePath: String) -> String {
        var trimmed = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        while trimmed.hasPrefix("./") {
            trimmed.removeFirst(2)
        }
        return trimmed.precomposedStringWithCanonicalMapping.lowercased()
    }

    private nonisolated static func canonicalPathKey(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path.precomposedStringWithCanonicalMapping.lowercased()
    }

    private nonisolated static func createExternalBookmark(for url: URL) -> Data? {
        if let scopedData = try? url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) {
            return scopedData
        }
        return try? url.bookmarkData(
            options: [],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
    }

    private static func mostRecentlyUpdatedNote(in notes: [LibraryNote]) -> LibraryNote? {
        notes.max { lhs, rhs in
            if lhs.updatedAt != rhs.updatedAt {
                return lhs.updatedAt < rhs.updatedAt
            }
            if lhs.order != rhs.order {
                return lhs.order > rhs.order
            }
            if lhs.createdAt != rhs.createdAt {
                return lhs.createdAt < rhs.createdAt
            }
            return lhs.id > rhs.id
        }
    }

    private func loadAndSyncWorkspace() {
        let legacyIndex = rootURL.appendingPathComponent("workspace.json", isDirectory: false)
        if !FileManager.default.fileExists(atPath: indexURL.path),
           FileManager.default.fileExists(atPath: legacyIndex.path) {
            try? FileManager.default.moveItem(at: legacyIndex, to: indexURL)
        }

        var needsPersistenceAfterDecode = false
        if FileManager.default.fileExists(atPath: indexURL.path) {
            do {
                let data = try Data(contentsOf: indexURL)
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .millisecondsSince1970
                let decoded = try decoder.decode(LibraryWorkspaceIndex.self, from: data)
                let normalized = Self.normalizeWorkspace(decoded)
                index = normalized
                needsPersistenceAfterDecode = (normalized != decoded)
            } catch {
                let corruptCopy = metadataDirectoryURL.appendingPathComponent("workspace.corrupt-\(Int(Date().timeIntervalSince1970)).json")
                try? FileManager.default.copyItem(at: indexURL, to: corruptCopy)
                index = LibraryWorkspaceIndex()
            }
        } else {
            index = LibraryWorkspaceIndex()
        }

        syncWithDisk(forceSaveIfNeeded: needsPersistenceAfterDecode)
    }

    /// Reconciles `.quickmd/workspace.json` with the actual single-level subfolders and `.md`
    /// files on disk inside `rootURL`. Unchanged files use metadata without reading bodies.
    func reloadFromDisk() {
        flushPendingSaves()
        syncWithDisk()
        selectionSequence += 1
        if let activeId = index.activeNoteId {
            evictCache(for: activeId)
            activeContent = readNoteContentSynchronously(id: activeId)
            cacheContent(activeContent, for: activeId)
        } else {
            activeContent = ""
        }
    }

    private func syncWithDisk(forceSaveIfNeeded: Bool = false) {
        let fm = FileManager.default
        guard let rootEntries = try? fm.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        var diskDirByLowerName: [String: URL] = [:]
        var looseRootFiles: [URL] = []

        for entry in rootEntries {
            let name = entry.lastPathComponent
            if NoteTextUtilities.shouldSkipDirectory(entry) { continue }
            let values = try? entry.resourceValues(forKeys: [.isDirectoryKey])
            if values?.isDirectory == true {
                diskDirByLowerName[name.precomposedStringWithCanonicalMapping.lowercased()] = entry
            } else if NoteTextUtilities.isSupportedImportFile(entry) {
                looseRootFiles.append(entry)
            }
        }

        var folders = index.folders
        let notes = index.notes

        // If index had folders whose real directories don't exist yet on disk ONLY when empty/brand-new
        // mismatch, ensure newly created index folders exist or prune externally deleted dirs when index had files.
        var folderByLowerDir: [String: Int] = [:]
        for (i, f) in folders.enumerated() {
            folderByLowerDir[f.directoryName.precomposedStringWithCanonicalMapping.lowercased()] = i
        }

        // Discover any new single-level subfolders added externally in Finder.
        for (lowerDir, dirURL) in diskDirByLowerName.sorted(by: { $0.key < $1.key }) {
            if folderByLowerDir[lowerDir] == nil {
                let now = (try? dirURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
                let newFolder = LibraryFolder(
                    id: NoteTextUtilities.generateID(prefix: "fld"),
                    name: dirURL.lastPathComponent,
                    directoryName: dirURL.lastPathComponent,
                    order: folders.count,
                    createdAt: now,
                    updatedAt: now
                )
                folderByLowerDir[lowerDir] = folders.count
                folders.append(newFolder)
            }
        }

        // Handle any loose `.md` files sitting directly at `rootURL` under protected `Notes`.
        if !looseRootFiles.isEmpty && !folders.contains(where: {
            $0.name.lowercased() == Self.defaultProtectedFolderName.lowercased()
                || $0.directoryName.lowercased() == Self.defaultProtectedFolderName.lowercased()
        }) {
            let now = Date()
            let notesFolder = LibraryFolder(
                id: NoteTextUtilities.generateID(prefix: "fld"),
                name: Self.defaultProtectedFolderName,
                directoryName: Self.defaultProtectedFolderName,
                order: 0,
                createdAt: now,
                updatedAt: now
            )
            ensureDirectory(for: notesFolder)
            folders.insert(notesFolder, at: 0)
        }

        var existingNoteByLowerPath: [String: LibraryNote] = [:]
        for note in notes where !note.isExternalFile {
            existingNoteByLowerPath[Self.normalizedRelativePathKey(note.relativePath)] = note
        }

        var reconciledNotes: [LibraryNote] = []
        var seenNotePaths = Set<String>()
        var seenCanonicalPaths = Set<String>()

        // Preserve externally-linked notes and active unsaved drafts across in-session reloads.
        for var extNote in notes where extNote.isExternalFile || (extNote.needsSaveLocation && (dirtyContents[extNote.id] != nil || contentCache[extNote.id] != nil)) {
            if extNote.needsSaveLocation {
                seenNotePaths.insert(Self.normalizedRelativePathKey(extNote.relativePath))
                reconciledNotes.append(extNote)
                continue
            }
            let extURL = noteFileURL(for: extNote)
            let canonical = Self.canonicalPathKey(extURL)
            guard seenCanonicalPaths.insert(canonical).inserted else { continue }

            let didStart = extURL.startAccessingSecurityScopedResource()
            defer { if didStart { extURL.stopAccessingSecurityScopedResource() } }

            if let attrs = try? extURL.resourceValues(forKeys: [.contentModificationDateKey]),
               let modDate = attrs.contentModificationDate,
               abs(extNote.updatedAt.timeIntervalSince(modDate)) > 2.0,
               let data = try? Data(contentsOf: extURL),
               let decoded = MarkdownDocument.decode(data) {
                let clean = MarkdownDocument.normalizeLineEndings(decoded)
                let cleanHash = NoteTextUtilities.contentHash(clean)
                if cleanHash != extNote.contentHash {
                    extNote.byteSize = clean.utf8.count
                    extNote.contentHash = cleanHash
                    extNote.updatedAt = modDate
                    extNote.snippet = NoteTextUtilities.extractSnippetFromContent(clean, displayedTitle: extNote.title)
                    extNote.searchText = NoteTextUtilities.buildSearchText(title: extNote.title, content: clean)
                    cacheContent(clean, for: extNote.id)
                }
            }
            reconciledNotes.append(extNote)
        }

        func ingestFile(_ fileURL: URL, relPath: String, folderId: String) {
            let lowerRel = Self.normalizedRelativePathKey(relPath)
            let canonical = Self.canonicalPathKey(fileURL)
            guard !seenCanonicalPaths.contains(canonical) else { return }
            guard seenNotePaths.insert(lowerRel).inserted else { return }
            seenCanonicalPaths.insert(canonical)

            let attrs = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .creationDateKey])
            let diskSize = attrs?.fileSize ?? 0
            let modDate = attrs?.contentModificationDate ?? Date()

            if var existing = existingNoteByLowerPath[lowerRel] {
                if abs(existing.updatedAt.timeIntervalSince(modDate)) > 2.0,
                   let data = try? Data(contentsOf: fileURL),
                   let decoded = MarkdownDocument.decode(data) {
                    let clean = MarkdownDocument.normalizeLineEndings(decoded)
                    let cleanHash = NoteTextUtilities.contentHash(clean)
                    if cleanHash != existing.contentHash {
                        existing.byteSize = clean.utf8.count
                        existing.contentHash = cleanHash
                        existing.updatedAt = modDate
                        if existing.kind != .markdownFile && !existing.titleManual {
                            let t = NoteTextUtilities.extractTitleFromFirstLine(clean)
                            existing.title = t.isEmpty ? fileURL.deletingPathExtension().lastPathComponent : t
                        }
                        existing.snippet = NoteTextUtilities.extractSnippetFromContent(clean, displayedTitle: existing.title)
                        existing.searchText = NoteTextUtilities.buildSearchText(title: existing.title, content: clean)
                        cacheContent(clean, for: existing.id)
                    }
                }
                existing.folderId = folderId
                existing.relativePath = relPath
                reconciledNotes.append(existing)
                return
            }

            let text: String
            if let data = try? Data(contentsOf: fileURL),
               let decoded = MarkdownDocument.decode(data) {
                text = MarkdownDocument.normalizeLineEndings(decoded)
            } else {
                text = ""
            }
            let baseName = fileURL.deletingPathExtension().lastPathComponent
            let title = baseName.isEmpty ? fileURL.lastPathComponent : baseName
            let now = attrs?.creationDate ?? modDate
            let note = LibraryNote(
                id: NoteTextUtilities.generateID(prefix: "nte"),
                folderId: folderId,
                relativePath: relPath,
                title: title,
                titleManual: true,
                kind: .markdownFile,
                sourceFileName: fileURL.lastPathComponent,
                order: reconciledNotes.count,
                createdAt: now,
                updatedAt: modDate,
                byteSize: diskSize > 0 ? text.utf8.count : 0,
                contentHash: NoteTextUtilities.contentHash(text),
                snippet: NoteTextUtilities.extractSnippetFromContent(text, displayedTitle: title),
                searchText: NoteTextUtilities.buildSearchText(title: title, content: text)
            )
            reconciledNotes.append(note)
        }

        // Scan immediate files inside every known single-level folder.
        for folder in folders {
            let dirURL = folderDirectoryURL(for: folder)
            guard let children = try? fm.contentsOfDirectory(
                at: dirURL,
                includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey, .creationDateKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }
            for child in children.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
                let isDir = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                guard !isDir, NoteTextUtilities.isSupportedImportFile(child) else { continue }
                let relPath = "\(folder.directoryName)/\(child.lastPathComponent)"
                ingestFile(child, relPath: relPath, folderId: folder.id)
            }
        }

        // Include loose root `.md` files under the protected `"Notes"` folder without moving user files.
        if let notesFolder = folders.first(where: { $0.name.lowercased() == Self.defaultProtectedFolderName.lowercased() }) ?? folders.first {
            for loose in looseRootFiles.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
                ingestFile(loose, relPath: loose.lastPathComponent, folderId: notesFolder.id)
            }
        }

        // Also support backward compatibility if notes were stored directly in legacy `notes/<id>.md`.
        for legacy in notes where !legacy.isExternalFile {
            let lowerRel = Self.normalizedRelativePathKey(legacy.relativePath)
            if !seenNotePaths.contains(lowerRel),
               fm.fileExists(atPath: noteFileURL(for: legacy).path) {
                reconciledNotes.append(legacy)
                seenNotePaths.insert(lowerRel)
            }
        }

        var next = index
        next.folders = folders
        next.notes = reconciledNotes
        let normalized = Self.normalizeWorkspace(next)
        if normalized != index || forceSaveIfNeeded {
            index = normalized
            if !normalized.folders.isEmpty || !normalized.notes.isEmpty || FileManager.default.fileExists(atPath: indexURL.path) {
                saveIndexAtomically()
            }
        }
    }

    /// Deduplicates folder/note IDs, repairs orphaned notes into a fallback folder if needed,
    /// enforces contiguous `0..N-1` ordering, and preserves the stored active note (or falls back
    /// to the most recently updated note when missing).
    static func normalizeWorkspace(_ raw: LibraryWorkspaceIndex) -> LibraryWorkspaceIndex {
        var next = raw
        next.version = LibraryWorkspaceIndex.currentVersion
        next.ui.sidebarOpen = (next.ui.sidebarMode != .collapsed)

        var seenFolders = Set<String>()
        var validFolders: [LibraryFolder] = []
        for folder in raw.folders where !folder.id.isEmpty && seenFolders.insert(folder.id).inserted {
            validFolders.append(folder)
        }
        validFolders.sort {
            if $0.order != $1.order { return $0.order < $1.order }
            return $0.createdAt < $1.createdAt
        }

        var folderIDSet = Set(validFolders.map(\.id))
        var seenNotes = Set<String>()
        var validNotes: [LibraryNote] = []

        for var note in raw.notes where !note.id.isEmpty && seenNotes.insert(note.id).inserted {
            if !folderIDSet.contains(note.folderId) {
                if let first = validFolders.first {
                    note.folderId = first.id
                } else {
                    let now = Date()
                    let fallback = LibraryFolder(
                        id: NoteTextUtilities.generateID(prefix: "fld"),
                        name: defaultProtectedFolderName,
                        directoryName: defaultProtectedFolderName,
                        order: 0,
                        createdAt: now,
                        updatedAt: now
                    )
                    validFolders.append(fallback)
                    folderIDSet.insert(fallback.id)
                    note.folderId = fallback.id
                }
            }
            validNotes.append(note)
        }

        for i in validFolders.indices {
            validFolders[i].order = i
        }
        next.folders = validFolders

        // Reindex contiguous per-folder order.
        var byFolder: [String: [LibraryNote]] = [:]
        for note in validNotes {
            byFolder[note.folderId, default: []].append(note)
        }
        var reindexedNotes: [LibraryNote] = []
        reindexedNotes.reserveCapacity(validNotes.count)
        for folder in validFolders {
            var group = byFolder[folder.id] ?? []
            group.sort {
                if $0.order != $1.order { return $0.order < $1.order }
                return $0.createdAt < $1.createdAt
            }
            for idx in group.indices {
                group[idx].order = idx
            }
            reindexedNotes.append(contentsOf: group)
        }
        next.notes = reindexedNotes

        // Validate active selection invariants: never leave activeNoteId nil when notes exist.
        if let activeId = next.activeNoteId,
           let matchedNote = next.notes.first(where: { $0.id == activeId }) {
            if let fid = next.activeFolderId,
               folderIDSet.contains(fid),
               fid == matchedNote.folderId || !next.notes.contains(where: { $0.folderId == fid }) {
                // Keep matching folder or intentionally selected empty folder.
            } else {
                next.activeFolderId = matchedNote.folderId
            }
        } else if let chosen = mostRecentlyUpdatedNote(in: next.notes) {
            next.activeNoteId = chosen.id
            if let fid = next.activeFolderId,
               folderIDSet.contains(fid),
               !next.notes.contains(where: { $0.folderId == fid }) {
                // Keep intentionally selected empty folder.
            } else {
                next.activeFolderId = chosen.folderId
            }
        } else {
            next.activeNoteId = nil
            if let fid = next.activeFolderId, !folderIDSet.contains(fid) {
                next.activeFolderId = next.folders.first?.id
            }
        }

        return next
    }

    private func saveIndexAtomically() {
        ensureRootDirectories()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        do {
            let data = try encoder.encode(index)
            try data.write(to: indexURL, options: .atomic)
        } catch {
            saveState = .error("Could not save workspace index: \(error.localizedDescription)")
        }
    }

    private func resolveExternalURL(for note: LibraryNote) -> (url: URL, refreshedBookmark: Data?)? {
        if let bookmark = note.externalBookmarkData {
            var stale = false
            let resolved: URL?
            if let scopedURL = try? URL(
                resolvingBookmarkData: bookmark,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            ) {
                resolved = scopedURL
            } else if let plainURL = try? URL(
                resolvingBookmarkData: bookmark,
                options: [],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            ) {
                resolved = plainURL
            } else {
                resolved = nil
            }
            if let resolved {
                let refreshed: Data?
                if stale {
                    let didStart = resolved.startAccessingSecurityScopedResource()
                    defer { if didStart { resolved.stopAccessingSecurityScopedResource() } }
                    refreshed = Self.createExternalBookmark(for: resolved)
                } else {
                    refreshed = nil
                }
                return (resolved, refreshed)
            }
        }
        if let extPath = note.externalFilePath, !extPath.isEmpty {
            return (URL(fileURLWithPath: extPath, isDirectory: false).standardizedFileURL, nil)
        }
        return nil
    }

    func withSecurityScopedAccess<T>(
        to note: LibraryNote,
        urlOverride: URL? = nil,
        _ body: (URL) throws -> T
    ) rethrows -> T {
        let targetURL = urlOverride ?? noteFileURL(for: note)
        let didStart = note.isExternalFile ? targetURL.startAccessingSecurityScopedResource() : false
        defer {
            if didStart {
                targetURL.stopAccessingSecurityScopedResource()
            }
        }
        return try body(targetURL)
    }

    private func refreshExternalBookmarkIfNeeded(for noteId: String) {
        guard let idx = index.notes.firstIndex(where: { $0.id == noteId }),
              let resolved = resolveExternalURL(for: index.notes[idx]),
              let refreshed = resolved.refreshedBookmark else {
            return
        }
        index.notes[idx].externalBookmarkData = refreshed
        index.notes[idx].externalFilePath = resolved.url.standardizedFileURL.path
        saveIndexAtomically()
    }

    func noteFileURL(for note: LibraryNote) -> URL {
        if let resolved = resolveExternalURL(for: note) {
            return resolved.url
        }
        let rel = note.relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let candidate = rootURL.appendingPathComponent(rel, isDirectory: false).standardizedFileURL
        let rootStd = rootURL.standardizedFileURL.path
        if candidate.path.hasPrefix(rootStd + "/") {
            return candidate
        }
        let fallbackName = NoteTextUtilities.sanitizeFileNameComponent(note.title, fallback: note.id) + ".md"
        return rootURL.appendingPathComponent(fallbackName, isDirectory: false)
    }

    private func uniqueDirectoryName(for displayName: String, excludingFolderId: String? = nil) -> String {
        let base = NoteTextUtilities.sanitizeFileNameComponent(displayName, fallback: "Folder")
        let usedLower = Set(
            index.folders
                .filter { $0.id != excludingFolderId }
                .map { $0.directoryName.lowercased() }
        )
        let fm = FileManager.default
        var candidate = base
        var suffix = 2
        while usedLower.contains(candidate.lowercased())
            || fm.fileExists(atPath: rootURL.appendingPathComponent(candidate, isDirectory: true).path) {
            candidate = "\(base)-\(suffix)"
            suffix += 1
        }
        return candidate
    }

    private func uniqueRelativePath(
        in folder: LibraryFolder,
        title: String,
        preferredExtension ext: String = "md",
        excludingNoteId: String? = nil
    ) -> String {
        let stem = NoteTextUtilities.sanitizeFileNameComponent(title, fallback: NoteTextUtilities.defaultNoteTitle)
        let safeExt = ext.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "md" : ext
        let usedLower = Set(
            index.notes
                .filter { $0.id != excludingNoteId }
                .map { $0.relativePath.lowercased() }
        )
        let dirURL = folderDirectoryURL(for: folder)
        let fm = FileManager.default
        var idx = 1
        while true {
            let suffix = idx == 1 ? "" : "-\(idx)"
            let fileName = "\(stem)\(suffix).\(safeExt)"
            let rel = "\(folder.directoryName)/\(fileName)"
            let diskExists = fm.fileExists(atPath: dirURL.appendingPathComponent(fileName, isDirectory: false).path)
            if !usedLower.contains(rel.lowercased()) && !diskExists {
                return rel
            }
            idx += 1
        }
    }

    private func writeNoteContentAtomically(_ content: String, to fileURL: URL) throws {
        let parent = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        guard let data = content.data(using: .utf8) else { return }
        try data.write(to: fileURL, options: .atomic)
    }

    private func writeExternalNoteContent(_ content: String, for note: LibraryNote, to targetURL: URL) throws {
        guard let data = content.data(using: .utf8) else { return }
        try withSecurityScopedAccess(to: note, urlOverride: targetURL) { scopedURL in
            try data.write(to: scopedURL, options: [])
        }
    }

    private func readNoteContentSynchronously(id: String) -> String {
        if let dirty = dirtyContents[id] { return dirty }
        if let cached = cachedContent(for: id) { return cached }
        guard let note = index.notes.first(where: { $0.id == id }) else {
            return ""
        }
        let normalized: String? = withSecurityScopedAccess(to: note) { url in
            guard let data = try? Data(contentsOf: url),
                  let decoded = MarkdownDocument.decode(data) else {
                return nil
            }
            return MarkdownDocument.normalizeLineEndings(decoded)
        }
        guard let normalized else { return "" }
        cacheContent(normalized, for: id)
        return normalized
    }

    /// Reads any note's raw content safely (used by exports).
    func contentForNote(id: String) -> String {
        if id == index.activeNoteId, dirtyContents[id] != nil {
            return activeContent
        }
        return readNoteContentSynchronously(id: id)
    }

    // MARK: - Bounded LRU Content Cache

    private func cachedContent(for id: String) -> String? {
        guard let text = contentCache[id] else { return nil }
        touchCacheKey(id)
        return text
    }

    private func touchCacheKey(_ id: String) {
        if let existingIdx = cacheOrder.firstIndex(of: id) {
            cacheOrder.remove(at: existingIdx)
        }
        cacheOrder.append(id)
    }

    private func cacheContent(_ text: String, for id: String) {
        let newBytes = text.utf8.count
        if let old = contentCache[id] {
            cacheBytes -= old.utf8.count
        }
        guard newBytes <= Self.maxCachedByteBudget / 2 else {
            contentCache.removeValue(forKey: id)
            cacheOrder.removeAll { $0 == id }
            return
        }
        contentCache[id] = text
        cacheBytes += newBytes
        touchCacheKey(id)
        trimCacheIfNeeded(protecting: id)
    }

    private func evictCache(for id: String) {
        if let removed = contentCache.removeValue(forKey: id) {
            cacheBytes -= removed.utf8.count
        }
        cacheOrder.removeAll { $0 == id }
    }

    private func trimCacheIfNeeded(protecting protectedId: String) {
        while (cacheOrder.count > Self.maxCachedNoteCount || cacheBytes > Self.maxCachedByteBudget),
              let oldest = cacheOrder.first(where: { $0 != protectedId && $0 != index.activeNoteId && dirtyContents[$0] == nil }) {
            evictCache(for: oldest)
        }
    }

    // MARK: - Folder Operations

    @discardableResult
    func createFolder(name: String, select: Bool = true) -> LibraryFolder {
        if select {
            flushPendingSaves()
        }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseName = trimmed.isEmpty ? "New Folder" : trimmed
        let existingNames = Set(index.folders.map { $0.name.lowercased() })
        var uniqueName = baseName
        var suffix = 2
        while existingNames.contains(uniqueName.lowercased()) {
            uniqueName = "\(baseName) \(suffix)"
            suffix += 1
        }

        let dirName = uniqueDirectoryName(for: uniqueName)
        let now = Date()
        let folder = LibraryFolder(
            id: NoteTextUtilities.generateID(prefix: "fld"),
            name: uniqueName,
            directoryName: dirName,
            order: index.folders.count,
            createdAt: now,
            updatedAt: now
        )
        ensureDirectory(for: folder)
        index.folders.append(folder)
        reindexFolders()

        if select {
            index.ui.sidebarView = .folder
            index.activeFolderId = folder.id
            ensureActiveNoteIfNotesExist(preservingSelectedFolder: true)
        } else if index.activeFolderId == nil {
            index.activeFolderId = folder.id
        }

        saveIndexAtomically()
        return folder
    }

    /// Protected default `"Notes"` folder, shared folders (§4.5 / §5.9), and the sole remaining folder can never be deleted.
    func canDeleteFolder(_ folderId: String) -> Bool {
        guard index.folders.count > 1,
              let folder = index.folders.first(where: { $0.id == folderId }) else {
            return false
        }
        guard !folder.isSharedSpace else { return false }
        return folder.name != Self.defaultProtectedFolderName
    }

    @discardableResult
    func renameFolder(_ folderId: String, to newName: String) -> Bool {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let idx = index.folders.firstIndex(where: { $0.id == folderId }) else {
            return false
        }
        flushPendingSaves()

        let oldFolder = index.folders[idx]
        var nextDirName = oldFolder.directoryName
        let desiredDir = NoteTextUtilities.sanitizeFileNameComponent(trimmed, fallback: "Folder")

        if desiredDir.lowercased() != oldFolder.directoryName.lowercased() {
            let uniqueDir = uniqueDirectoryName(for: desiredDir, excludingFolderId: folderId)
            let oldURL = folderDirectoryURL(for: oldFolder)
            let newURL = rootURL.appendingPathComponent(uniqueDir, isDirectory: true)
            if FileManager.default.fileExists(atPath: oldURL.path) {
                if (try? FileManager.default.moveItem(at: oldURL, to: newURL)) != nil {
                    nextDirName = uniqueDir
                }
            } else {
                nextDirName = uniqueDir
                try? FileManager.default.createDirectory(at: newURL, withIntermediateDirectories: true)
            }
        }

        if nextDirName != oldFolder.directoryName {
            let oldPrefix = oldFolder.directoryName + "/"
            for noteIdx in index.notes.indices where index.notes[noteIdx].folderId == folderId {
                if index.notes[noteIdx].relativePath.hasPrefix(oldPrefix) {
                    let suffix = index.notes[noteIdx].relativePath.dropFirst(oldPrefix.count)
                    index.notes[noteIdx].relativePath = "\(nextDirName)/\(suffix)"
                }
            }
        }

        index.folders[idx].name = trimmed
        index.folders[idx].directoryName = nextDirName
        index.folders[idx].updatedAt = Date()
        saveIndexAtomically()
        return true
    }

    func selectFolder(_ folderId: String) {
        guard index.folders.contains(where: { $0.id == folderId }) else { return }
        let previousFolderId = index.activeFolderId
        if previousFolderId != folderId {
            isShowingChangeHighlights = false
            if let previousFolderId {
                clearPreviousSeenBaseline(inFolderId: previousFolderId)
            }
        }
        index.ui.sidebarView = .folder
        index.activeFolderId = folderId

        if let current = activeNote, current.folderId == folderId {
            markNoteAsSeen(current.id)
            flushPendingSaves()
            saveIndexAtomically()
            if sharedSpace(forFolderId: folderId) != nil {
                _ = checkStorageBookmarkStatusAndPromptIfNeeded(forFolderId: folderId)
            }
            _ = evaluateCoachMarkIfNeeded()
            return
        }

        if let first = index.notes
            .filter({ note in
                guard note.folderId == folderId else { return false }
                if let path = note.remote?.path, LibraryNote.isHiddenSystemNotePath(path) {
                    return false
                }
                return true
            })
            .sorted(by: { $0.order < $1.order })
            .first {
            index.ui.editorLayout = .readerOnly
            selectNote(first.id)
        } else {
            if let currentId = index.activeNoteId {
                resolveDraftSaveLocationIfNeeded(for: currentId, removeIfEmpty: false)
            }
            flushPendingSaves()
            index.ui.editorLayout = .readerOnly
            ensureActiveNoteIfNotesExist(preservingSelectedFolder: true)
            saveIndexAtomically()
        }
        if sharedSpace(forFolderId: folderId) != nil {
            _ = checkStorageBookmarkStatusAndPromptIfNeeded(forFolderId: folderId)
        }
        _ = evaluateCoachMarkIfNeeded()
    }

    func selectAllNotes() {
        if let currentId = index.activeNoteId {
            resolveDraftSaveLocationIfNeeded(for: currentId, removeIfEmpty: false)
        }
        flushPendingSaves()
        index.ui.sidebarView = .all
        index.ui.editorLayout = .readerOnly
        if activeNote == nil,
           let newest = Self.mostRecentlyUpdatedNote(in: index.notes) {
            selectNote(newest.id, preserveAllView: true)
            return
        }
        saveIndexAtomically()
    }

    @discardableResult
    func deleteFolder(_ folderId: String) -> Bool {
        guard canDeleteFolder(folderId),
              let folderIdx = index.folders.firstIndex(where: { $0.id == folderId }) else {
            return false
        }
        flushPendingSaves()

        let folder = index.folders[folderIdx]
        let removedNotes = index.notes.filter { $0.folderId == folderId }
        var snapshotContents: [String: String] = [:]
        snapshotContents.reserveCapacity(removedNotes.count)
        for note in removedNotes {
            snapshotContents[note.id] = contentForNote(id: note.id)
        }

        registerUndoAction(
            kind: .deleteFolder,
            message: "Folder \u{201C}\(folder.name)\u{201D} deleted.",
            indexSnapshot: index,
            savedContents: snapshotContents
        )

        for note in removedNotes {
            evictCache(for: note.id)
            dirtyContents.removeValue(forKey: note.id)
            if !note.isExternalFile && !note.needsSaveLocation {
                try? FileManager.default.removeItem(at: noteFileURL(for: note))
            }
        }
        let dirURL = folderDirectoryURL(for: folder)
        if let leftovers = try? FileManager.default.contentsOfDirectory(atPath: dirURL.path), leftovers.isEmpty {
            try? FileManager.default.removeItem(at: dirURL)
        }

        let wasActiveFolder = (index.activeFolderId == folderId)
        let wasActiveNoteDeleted = index.activeNoteId.map { activeId in
            removedNotes.contains(where: { $0.id == activeId })
        } ?? false

        index.notes.removeAll { $0.folderId == folderId }
        index.folders.remove(at: folderIdx)
        reindexFolders()

        if wasActiveFolder {
            let nextFolder = index.folders[min(folderIdx, max(0, index.folders.count - 1))]
            index.activeFolderId = nextFolder.id
            if let nextNote = index.notes
                .filter({ $0.folderId == nextFolder.id })
                .sorted(by: { $0.order < $1.order })
                .first {
                selectionSequence += 1
                index.activeNoteId = nextNote.id
                let loaded = readNoteContentSynchronously(id: nextNote.id)
                activeContent = loaded
                cacheContent(loaded, for: nextNote.id)
            } else if wasActiveNoteDeleted || activeNote == nil {
                selectMostRecentlyUpdatedNote(preservingSelectedFolder: true)
            }
        } else if wasActiveNoteDeleted || activeNote == nil {
            selectMostRecentlyUpdatedNote(preservingSelectedFolder: index.ui.sidebarView == .folder)
        }

        stopWatcher(forFolderId: folderId)
        spacePushTasks.removeValue(forKey: folderId)?.cancel()
        pendingDeletedRemotePaths.removeValue(forKey: folderId)
        spaceExternalChanges.removeValue(forKey: folderId)
        spaceSuggestions.removeValue(forKey: folderId)
        spaceCollaborators.removeValue(forKey: folderId)
        saveState = .idle
        saveIndexAtomically()
        return true
    }

    // MARK: - Note Operations

    /// Target folder ID when creating or importing directly from the toolbar or keyboard.
    func activeTargetFolderId() -> String? {
        if index.ui.sidebarView != .all,
           let fid = index.activeFolderId,
           index.folders.contains(where: { $0.id == fid }) {
            return fid
        }
        if let notesFolder = index.folders.first(where: { $0.name == Self.defaultProtectedFolderName }) {
            return notesFolder.id
        }
        if let fid = index.activeFolderId,
           index.folders.contains(where: { $0.id == fid }) {
            return fid
        }
        return sortedFolders.first?.id
    }

    @discardableResult
    func createNote(
        in folderId: String? = nil,
        title: String? = nil,
        content: String = "",
        kind: LibraryNoteKind = .textNote,
        sourceFileName: String? = nil,
        titleManual: Bool? = nil,
        select: Bool = true,
        promptForSaveOnLeave: Bool = false
    ) -> LibraryNote {
        if select {
            if let previousId = index.activeNoteId {
                resolveDraftSaveLocationIfNeeded(for: previousId, removeIfEmpty: true)
            }
            flushPendingSaves()
        }

        let targetFolder: LibraryFolder
        if let folderId, let match = index.folders.first(where: { $0.id == folderId }) {
            targetFolder = match
        } else if let existingId = activeTargetFolderId(),
                  let match = index.folders.first(where: { $0.id == existingId }) {
            targetFolder = match
        } else {
            targetFolder = createFolder(name: Self.defaultProtectedFolderName, select: false)
        }

        let now = Date()
        let normalizedContent = MarkdownDocument.normalizeLineEndings(content)
        let explicitTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let autoTitle = kind != .markdownFile ? NoteTextUtilities.extractTitleFromFirstLine(normalizedContent) : ""
        let isManual = titleManual ?? (kind == .markdownFile || !explicitTitle.isEmpty)
        let resolvedTitle = !explicitTitle.isEmpty
            ? explicitTitle
            : (!autoTitle.isEmpty ? autoTitle : (sourceFileName?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? NoteTextUtilities.defaultNoteTitle))

        let ext = sourceFileName.flatMap { URL(fileURLWithPath: $0).pathExtension.lowercased().nilIfEmpty } ?? "md"
        let relPath = uniqueRelativePath(in: targetFolder, title: resolvedTitle, preferredExtension: ext)
        let order = index.notes.filter { $0.folderId == targetFolder.id }.count
        let initialRemote: SharedNoteRemote?
        if targetFolder.sharedSpace != nil && !suppressSpacePushScheduling {
            initialRemote = SharedNoteRemote(
                path: uniqueRemotePath(inFolderId: targetFolder.id, title: resolvedTitle),
                baseBlobSha: nil,
                lastSyncedAt: nil
            )
        } else {
            initialRemote = nil
        }
        let note = LibraryNote(
            id: NoteTextUtilities.generateID(prefix: "nte"),
            folderId: targetFolder.id,
            relativePath: relPath,
            title: resolvedTitle,
            titleManual: isManual,
            kind: kind,
            sourceFileName: sourceFileName,
            order: order,
            createdAt: now,
            updatedAt: now,
            byteSize: normalizedContent.utf8.count,
            contentHash: NoteTextUtilities.contentHash(normalizedContent),
            snippet: NoteTextUtilities.extractSnippetFromContent(normalizedContent, displayedTitle: resolvedTitle),
            searchText: NoteTextUtilities.buildSearchText(title: resolvedTitle, content: normalizedContent),
            needsSaveLocation: promptForSaveOnLeave,
            remote: initialRemote
        )

        if promptForSaveOnLeave {
            cacheContent(normalizedContent, for: note.id)
            if !normalizedContent.isEmpty {
                dirtyContents[note.id] = normalizedContent
            }
        } else {
            do {
                try writeNoteContentAtomically(normalizedContent, to: noteFileURL(for: note))
                cacheContent(normalizedContent, for: note.id)
            } catch {
                dirtyContents[note.id] = normalizedContent
                saveState = .error("Could not write note: \(error.localizedDescription)")
            }
        }

        index.notes.append(note)
        reindexNotes(inFolder: targetFolder.id)

        if select || activeNote == nil {
            selectionSequence += 1
            if select {
                index.ui.editorLayout = .readerOnly
                index.activeFolderId = targetFolder.id
            } else if index.activeFolderId == nil {
                index.activeFolderId = targetFolder.id
            }
            index.activeNoteId = note.id
            activeContent = normalizedContent
            saveState = promptForSaveOnLeave ? .idle : .saved
        } else if index.activeFolderId == nil {
            index.activeFolderId = targetFolder.id
        }

        saveIndexAtomically()
        if !promptForSaveOnLeave, !suppressSpacePushScheduling, targetFolder.sharedSpace != nil {
            handleSavedSharedNote(noteId: note.id, content: normalizedContent)
        }
        _ = evaluateCoachMarkIfNeeded()
        return note
    }

    func selectNote(_ noteId: String, preserveAllView: Bool = false) {
        let previousNoteFolderId = index.activeNoteId.flatMap { prevId in
            index.notes.first(where: { $0.id == prevId })?.folderId
        }
        if let previousId = index.activeNoteId, previousId != noteId {
            resolveDraftSaveLocationIfNeeded(for: previousId, removeIfEmpty: true)
        }
        guard let note = index.notes.first(where: { $0.id == noteId }) else { return }
        if index.activeNoteId == noteId && (!dirtyContents.keys.contains(noteId) || activeContent == dirtyContents[noteId]) {
            var didMutate = false
            if !preserveAllView && index.ui.sidebarView != .folder {
                index.ui.sidebarView = .folder
                didMutate = true
            }
            if index.activeFolderId != note.folderId {
                index.activeFolderId = note.folderId
                didMutate = true
            }
            if markNoteAsSeen(noteId) {
                didMutate = true
            }
            if didMutate {
                index.ui.editorLayout = .readerOnly
                saveIndexAtomically()
            }
            if activeContent.isEmpty && note.byteSize > 0 {
                let loaded = readNoteContentSynchronously(id: noteId)
                activeContent = loaded
                cacheContent(loaded, for: noteId)
            }
            return
        }

        flushPendingSaves()
        if let prevFolderId = previousNoteFolderId {
            triggerScheduledPushImmediatelyIfNeeded(forFolderId: prevFolderId)
            if prevFolderId != note.folderId {
                isShowingChangeHighlights = false
                clearPreviousSeenBaseline(inFolderId: prevFolderId)
            }
        }
        selectionSequence += 1
        let expectedSeq = selectionSequence

        if !preserveAllView {
            index.ui.sidebarView = .folder
        }
        index.ui.editorLayout = .readerOnly
        index.activeFolderId = note.folderId
        index.activeNoteId = note.id
        _ = markNoteAsSeen(noteId)
        saveIndexAtomically()

        if note.isExternalFile {
            refreshExternalBookmarkIfNeeded(for: noteId)
        }

        if let dirty = dirtyContents[noteId] {
            activeContent = dirty
            saveState = .saving
            return
        }
        if let cached = cachedContent(for: noteId) {
            activeContent = cached
            saveState = .saved
            return
        }
        if note.byteSize <= 262_144 {
            activeContent = readNoteContentSynchronously(id: noteId)
            saveState = .saved
            return
        }

        let fileURL = noteFileURL(for: note)
        let isExternal = note.isExternalFile
        activeContent = ""
        saveState = .idle
        Task { [weak self] in
            let text = await Task.detached(priority: .userInitiated) {
                let scoped = isExternal ? fileURL.startAccessingSecurityScopedResource() : false
                defer { if scoped { fileURL.stopAccessingSecurityScopedResource() } }
                guard let data = try? Data(contentsOf: fileURL),
                      let decoded = MarkdownDocument.decode(data) else {
                    return ""
                }
                return MarkdownDocument.normalizeLineEndings(decoded)
            }.value
            guard let self, self.selectionSequence == expectedSeq, self.index.activeNoteId == noteId else { return }
            self.cacheContent(text, for: noteId)
            self.activeContent = text
            self.saveState = .saved
        }
    }

    @discardableResult
    func renameNote(_ noteId: String, to newTitle: String) -> Bool {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let idx = index.notes.firstIndex(where: { $0.id == noteId }),
              let folder = index.folders.first(where: { $0.id == index.notes[idx].folderId }) else {
            return false
        }
        flushPendingSaves()

        let bodyPart: String
        if let newlineIdx = index.notes[idx].searchText.firstIndex(of: "\n") {
            bodyPart = String(index.notes[idx].searchText[index.notes[idx].searchText.index(after: newlineIdx)...])
        } else {
            bodyPart = ""
        }

        if !index.notes[idx].isExternalFile && !index.notes[idx].needsSaveLocation {
            let oldURL = noteFileURL(for: index.notes[idx])
            let ext = oldURL.pathExtension.isEmpty ? "md" : oldURL.pathExtension
            let newRelPath = uniqueRelativePath(in: folder, title: trimmed, preferredExtension: ext, excludingNoteId: noteId)
            let newURL = rootURL.appendingPathComponent(newRelPath, isDirectory: false)
            if oldURL != newURL, FileManager.default.fileExists(atPath: oldURL.path) {
                if (try? FileManager.default.moveItem(at: oldURL, to: newURL)) != nil {
                    index.notes[idx].relativePath = newRelPath
                }
            }
        }

        index.notes[idx].title = trimmed
        index.notes[idx].titleManual = true
        index.notes[idx].updatedAt = Date()
        index.notes[idx].searchText = (trimmed + "\n" + bodyPart).lowercased()

        // Rename in Shared Space commits old path delete + new path add in one atomic commit (§6.4).
        if !suppressSpacePushScheduling,
           let space = folder.sharedSpace,
           var remote = index.notes[idx].remote,
           remote.isConflictLocalCopy != true {
            let oldRemotePath = remote.path
            let newFileName = SpacePathValidator.slugifyNoteFilename(trimmed)
            let candidatePath = remote.subdirectory.map { "\($0)/\(newFileName)" } ?? newFileName
            let resolvedPath = uniqueRemotePath(
                inFolderId: folder.id,
                preferredPath: candidatePath,
                excludingNoteId: noteId
            )
            if resolvedPath != oldRemotePath {
                if remote.baseBlobSha != nil {
                    pendingDeletedRemotePaths[folder.id, default: []].insert(oldRemotePath)
                }
                remote.path = resolvedPath
                remote.baseBlobSha = nil
                index.notes[idx].remote = remote
                if let dir = materializedDirectoryURL(forFolderId: folder.id) {
                    let bodyText = contentForNote(id: noteId)
                    writeMaterializedMutation(folderId: folder.id) {
                        spaceSyncEngine.diskManager.removeSingleMaterializedFile(relativePath: oldRemotePath, in: dir)
                        spaceSyncEngine.diskManager.writeSingleMaterializedFile(relativePath: resolvedPath, content: bodyText, in: dir)
                    }
                }
                if SharedSpacesFeatureGate.isActive && space.role.canEditDirectly && space.effectiveMode == .editing {
                    scheduleDebouncedSpacePush(forFolderId: folder.id)
                }
            }
        }

        saveIndexAtomically()
        return true
    }

    /// Handles live keystroke edits on the active note: keeps `activeContent` current,
    /// updates live first-line title & snippet in O(prefix), and schedules debounced
    /// atomic disk write cleanly off the preview path.
    func updateActiveNoteContent(_ rawText: String) {
        guard let noteId = index.activeNoteId,
              let noteIdx = index.notes.firstIndex(where: { $0.id == noteId }) else {
            return
        }
        let normalized = MarkdownDocument.normalizeLineEndings(rawText)
        guard normalized != activeContent || dirtyContents[noteId] != nil else { return }

        activeContent = normalized
        dirtyContents[noteId] = normalized
        cacheContent(normalized, for: noteId)
        saveState = .saving

        var note = index.notes[noteIdx]
        if note.kind != .markdownFile && !note.titleManual {
            let derived = NoteTextUtilities.extractTitleFromFirstLine(normalized)
            let nextTitle = derived.isEmpty ? NoteTextUtilities.defaultNoteTitle : derived
            if note.title != nextTitle {
                note.title = nextTitle
            }
        }
        note.updatedAt = Date()
        note.snippet = NoteTextUtilities.extractSnippetFromContent(normalized, displayedTitle: note.title)
        index.notes[noteIdx] = note

        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.autosaveDebounceNanoseconds)
            guard !Task.isCancelled else { return }
            self?.commitPendingSave(for: noteId)
        }
    }

    /// Synchronously flushes any debounced edits before switching notes, exporting,
    /// closing the window, or quitting the app.
    func flushPendingSaves(resolvingDrafts: Bool = false) {
        saveTask?.cancel()
        saveTask = nil
        if resolvingDrafts {
            let draftIds = index.notes.filter(\.needsSaveLocation).map(\.id)
            for draftId in draftIds {
                resolveDraftSaveLocationIfNeeded(for: draftId, removeIfEmpty: false)
            }
        }
        let pendingIds = Array(dirtyContents.keys)
        for noteId in pendingIds {
            commitPendingSave(for: noteId)
        }
    }

    /// Prompts for a save destination (via `saveDestinationHandler`) when leaving an unsaved
    /// draft (`needsSaveLocation == true`). Empty drafts are discarded cleanly when switching away.
    func resolveDraftSaveLocationIfNeeded(for noteId: String, removeIfEmpty: Bool = true) {
        guard !resolvingDraftNoteIds.contains(noteId),
              let idx = index.notes.firstIndex(where: { $0.id == noteId }),
              index.notes[idx].needsSaveLocation else {
            return
        }
        resolvingDraftNoteIds.insert(noteId)
        defer { resolvingDraftNoteIds.remove(noteId) }

        let latestText: String
        if let dirty = dirtyContents[noteId] {
            latestText = dirty
        } else if index.activeNoteId == noteId {
            latestText = activeContent
        } else if let cached = cachedContent(for: noteId) {
            latestText = cached
        } else {
            latestText = ""
        }
        let normalized = MarkdownDocument.normalizeLineEndings(latestText)
        let trimmed = normalized.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmed.isEmpty {
            guard removeIfEmpty else { return }
            let sourceFolderId = index.notes[idx].folderId
            let wasActive = (index.activeNoteId == noteId)
            dirtyContents.removeValue(forKey: noteId)
            evictCache(for: noteId)
            index.notes.remove(at: idx)
            reindexNotes(inFolder: sourceFolderId)
            if wasActive {
                ensureActiveNoteIfNotesExist(preservingSelectedFolder: index.ui.sidebarView == .folder)
            }
            saveIndexAtomically()
            return
        }

        if let handler = saveDestinationHandler,
           let chosenURL = handler(index.notes[idx], normalized) {
            let stdChosen = chosenURL.standardizedFileURL
            let scoped = chosenURL.startAccessingSecurityScopedResource()
            defer { if scoped { chosenURL.stopAccessingSecurityScopedResource() } }

            do {
                if let outData = normalized.data(using: .utf8) {
                    try FileManager.default.createDirectory(
                        at: stdChosen.deletingLastPathComponent(),
                        withIntermediateDirectories: true
                    )
                    try outData.write(to: stdChosen, options: [])
                }
            } catch {
                dirtyContents[noteId] = normalized
                saveState = .error("Save failed: \(error.localizedDescription)")
                return
            }

            let rootKey = Self.canonicalPathKey(rootURL)
            let chosenKey = Self.canonicalPathKey(stdChosen)
            let isInsideRoot = chosenKey.hasPrefix(rootKey + "/")

            let stem = stdChosen.deletingPathExtension().lastPathComponent
            let resolvedTitle = stem.isEmpty ? index.notes[idx].title : stem

            index.notes[idx].needsSaveLocation = false
            index.notes[idx].title = resolvedTitle
            index.notes[idx].titleManual = true
            index.notes[idx].kind = .markdownFile
            index.notes[idx].sourceFileName = stdChosen.lastPathComponent
            index.notes[idx].updatedAt = Date()
            index.notes[idx].byteSize = normalized.utf8.count
            index.notes[idx].contentHash = NoteTextUtilities.contentHash(normalized)
            index.notes[idx].snippet = NoteTextUtilities.extractSnippetFromContent(normalized, displayedTitle: resolvedTitle)
            index.notes[idx].searchText = NoteTextUtilities.buildSearchText(title: resolvedTitle, content: normalized)

            if isInsideRoot {
                let parentDirKey = Self.canonicalPathKey(stdChosen.deletingLastPathComponent())
                if let matchedFolder = index.folders.first(where: { Self.canonicalPathKey(folderDirectoryURL(for: $0)) == parentDirKey }) {
                    index.notes[idx].folderId = matchedFolder.id
                    index.notes[idx].relativePath = "\(matchedFolder.directoryName)/\(stdChosen.lastPathComponent)"
                    if index.activeNoteId == noteId {
                        index.activeFolderId = matchedFolder.id
                    }
                    index.notes[idx].externalFilePath = nil
                    index.notes[idx].externalBookmarkData = nil
                } else {
                    index.notes[idx].externalFilePath = stdChosen.path
                    index.notes[idx].externalBookmarkData = Self.createExternalBookmark(for: chosenURL)
                }
            } else {
                index.notes[idx].externalFilePath = stdChosen.path
                index.notes[idx].externalBookmarkData = Self.createExternalBookmark(for: chosenURL)
            }

            dirtyContents.removeValue(forKey: noteId)
            cacheContent(normalized, for: noteId)
            if index.activeNoteId == noteId {
                activeContent = normalized
            }
            saveState = .saved
            saveIndexAtomically()
            return
        }

        // User cancelled save dialog or no handler is registered: persist to local library path.
        index.notes[idx].needsSaveLocation = false
        dirtyContents[noteId] = normalized
        commitPendingSave(for: noteId)
    }

    @discardableResult
    func promptSaveForActiveDraftIfNeeded() -> Bool {
        guard let note = activeNote else { return false }
        if note.needsSaveLocation {
            let wasPending = note.needsSaveLocation
            resolveDraftSaveLocationIfNeeded(for: note.id, removeIfEmpty: false)
            let stillPending = index.notes.first(where: { $0.id == note.id })?.needsSaveLocation ?? false
            return wasPending && !stillPending
        }
        flushPendingSaves()
        return true
    }

    private func commitPendingSave(for noteId: String) {
        guard let idx = index.notes.firstIndex(where: { $0.id == noteId }) else {
            dirtyContents.removeValue(forKey: noteId)
            return
        }
        if index.notes[idx].needsSaveLocation {
            return
        }
        guard let text = dirtyContents.removeValue(forKey: noteId) else { return }
        let hash = NoteTextUtilities.contentHash(text)
        let bytes = text.utf8.count

        // Rename backing `.md` file smoothly once auto-derived title settles after debounce.
        if !index.notes[idx].isExternalFile,
           index.notes[idx].kind != .markdownFile && !index.notes[idx].titleManual,
           let folder = index.folders.first(where: { $0.id == index.notes[idx].folderId }) {
            let currentURL = noteFileURL(for: index.notes[idx])
            let currentStem = currentURL.deletingPathExtension().lastPathComponent
            let desiredStem = NoteTextUtilities.sanitizeFileNameComponent(index.notes[idx].title, fallback: NoteTextUtilities.defaultNoteTitle)
            if currentStem != desiredStem && FileManager.default.fileExists(atPath: currentURL.path) {
                let newRel = uniqueRelativePath(in: folder, title: desiredStem, excludingNoteId: noteId)
                let newURL = rootURL.appendingPathComponent(newRel, isDirectory: false)
                if (try? FileManager.default.moveItem(at: currentURL, to: newURL)) != nil {
                    index.notes[idx].relativePath = newRel
                }
            }
        }

        let currentNote = index.notes[idx]
        let targetURL = noteFileURL(for: currentNote)
        let needsDiskWrite: Bool
        if currentNote.isExternalFile {
            needsDiskWrite = currentNote.contentHash != hash || currentNote.byteSize != bytes
        } else {
            needsDiskWrite = currentNote.contentHash != hash
                || currentNote.byteSize != bytes
                || !FileManager.default.fileExists(atPath: targetURL.path)
        }
        if needsDiskWrite {
            do {
                if currentNote.isExternalFile {
                    try writeExternalNoteContent(text, for: currentNote, to: targetURL)
                } else {
                    try writeNoteContentAtomically(text, to: targetURL)
                }
            } catch {
                dirtyContents[noteId] = text
                saveState = .error("Save failed: \(error.localizedDescription)")
                return
            }
        }
        index.notes[idx].contentHash = hash
        index.notes[idx].byteSize = bytes
        index.notes[idx].searchText = NoteTextUtilities.buildSearchText(title: index.notes[idx].title, content: text)
        index.notes[idx].snippet = NoteTextUtilities.extractSnippetFromContent(text, displayedTitle: index.notes[idx].title)

        saveIndexAtomically()
        if !suppressSpacePushScheduling {
            handleSavedSharedNote(noteId: noteId, content: text)
        }
        if dirtyContents.isEmpty {
            saveState = .saved
        }
    }

    @discardableResult
    func reorderNoteInFolder(_ noteId: String, toIndex rawTarget: Int) -> Bool {
        guard let note = index.notes.first(where: { $0.id == noteId }) else { return false }
        var group = index.notes
            .filter { $0.folderId == note.folderId }
            .sorted { $0.order < $1.order }
        guard let currentIdx = group.firstIndex(where: { $0.id == noteId }) else { return false }

        let targetIdx = max(0, min(group.count - 1, rawTarget))
        guard targetIdx != currentIdx else { return false }

        let moved = group.remove(at: currentIdx)
        group.insert(moved, at: targetIdx)
        let now = Date()
        for (idx, item) in group.enumerated() {
            if let masterIdx = index.notes.firstIndex(where: { $0.id == item.id }) {
                index.notes[masterIdx].order = idx
                if item.id == noteId {
                    index.notes[masterIdx].updatedAt = now
                }
            }
        }
        saveIndexAtomically()
        return true
    }

    @discardableResult
    func reorderNote(_ draggedId: String, relativeTo targetId: String, inAllNotes: Bool) -> Bool {
        guard draggedId != targetId,
              let draggedIdx = index.notes.firstIndex(where: { $0.id == draggedId }),
              let targetIdx = index.notes.firstIndex(where: { $0.id == targetId }) else {
            return false
        }

        let draggedNote = index.notes[draggedIdx]
        let targetNote = index.notes[targetIdx]

        if !inAllNotes {
            guard draggedNote.folderId == targetNote.folderId else { return false }
            let group = index.notes
                .filter { $0.folderId == draggedNote.folderId }
                .sorted { $0.order < $1.order }
            guard let targetOrderIdx = group.firstIndex(where: { $0.id == targetId }) else {
                return false
            }
            return reorderNoteInFolder(draggedId, toIndex: targetOrderIdx)
        }

        let allSorted = index.notes.sorted {
            if $0.updatedAt != $1.updatedAt { return $0.updatedAt > $1.updatedAt }
            return $0.order < $1.order
        }
        guard let draggedPos = allSorted.firstIndex(where: { $0.id == draggedId }),
              let targetPos = allSorted.firstIndex(where: { $0.id == targetId }),
              draggedPos != targetPos else {
            return false
        }

        let newUpdatedAt: Date
        if targetPos < draggedPos {
            let candidate = targetNote.updatedAt.addingTimeInterval(0.001)
            if targetPos > 0 {
                let upper = allSorted[targetPos - 1]
                if upper.updatedAt <= candidate && upper.updatedAt > targetNote.updatedAt {
                    newUpdatedAt = Date(timeIntervalSince1970: (targetNote.updatedAt.timeIntervalSince1970 + upper.updatedAt.timeIntervalSince1970) / 2.0)
                } else {
                    newUpdatedAt = candidate
                }
            } else {
                newUpdatedAt = candidate
            }
        } else {
            let candidate = targetNote.updatedAt.addingTimeInterval(-0.001)
            if targetPos + 1 < allSorted.count {
                let lower = allSorted[targetPos + 1]
                if lower.updatedAt >= candidate && lower.updatedAt < targetNote.updatedAt {
                    newUpdatedAt = Date(timeIntervalSince1970: (targetNote.updatedAt.timeIntervalSince1970 + lower.updatedAt.timeIntervalSince1970) / 2.0)
                } else {
                    newUpdatedAt = candidate
                }
            } else {
                newUpdatedAt = candidate
            }
        }

        index.notes[draggedIdx].updatedAt = newUpdatedAt

        if draggedNote.folderId == targetNote.folderId {
            var group = index.notes
                .filter { $0.folderId == targetNote.folderId }
                .sorted { $0.order < $1.order }
            if let currentGroupIdx = group.firstIndex(where: { $0.id == draggedId }),
               let targetGroupIdx = group.firstIndex(where: { $0.id == targetId }),
               currentGroupIdx != targetGroupIdx {
                let moved = group.remove(at: currentGroupIdx)
                group.insert(moved, at: targetGroupIdx)
                for (order, item) in group.enumerated() {
                    if let masterIdx = index.notes.firstIndex(where: { $0.id == item.id }) {
                        index.notes[masterIdx].order = order
                    }
                }
            }
        }

        saveIndexAtomically()
        return true
    }

    @discardableResult
    func moveNoteStep(_ noteId: String, delta: Int) -> Bool {
        guard let note = index.notes.first(where: { $0.id == noteId }) else { return false }
        let group = index.notes
            .filter { $0.folderId == note.folderId }
            .sorted { $0.order < $1.order }
        guard let currentIdx = group.firstIndex(where: { $0.id == noteId }) else { return false }
        return reorderNoteInFolder(noteId, toIndex: currentIdx + delta)
    }

    @discardableResult
    func moveNote(_ noteId: String, toFolder targetFolderId: String, atIndex targetIndex: Int? = nil) -> Bool {
        flushPendingSaves()
        guard let noteIdx = index.notes.firstIndex(where: { $0.id == noteId }),
              let targetFolder = index.folders.first(where: { $0.id == targetFolderId }) else {
            return false
        }
        let sourceFolderId = index.notes[noteIdx].folderId
        if sourceFolderId == targetFolderId {
            if let targetIndex {
                return reorderNoteInFolder(noteId, toIndex: targetIndex)
            }
            return false
        }

        // Move real `.md` file into target folder's directory on disk unless externally linked in-place or unsaved draft.
        if !index.notes[noteIdx].isExternalFile && !index.notes[noteIdx].needsSaveLocation {
            let oldURL = noteFileURL(for: index.notes[noteIdx])
            let ext = oldURL.pathExtension.isEmpty ? "md" : oldURL.pathExtension
            let newRel = uniqueRelativePath(
                in: targetFolder,
                title: index.notes[noteIdx].title,
                preferredExtension: ext,
                excludingNoteId: noteId
            )
            let newURL = rootURL.appendingPathComponent(newRel, isDirectory: false)
            ensureDirectory(for: targetFolder)
            if FileManager.default.fileExists(atPath: oldURL.path) {
                if (try? FileManager.default.moveItem(at: oldURL, to: newURL)) != nil {
                    index.notes[noteIdx].relativePath = newRel
                }
            } else {
                let text = contentForNote(id: noteId)
                try? writeNoteContentAtomically(text, to: newURL)
                index.notes[noteIdx].relativePath = newRel
            }
        }

        var targetGroup = index.notes
            .filter { $0.folderId == targetFolderId }
            .sorted { $0.order < $1.order }
        index.notes[noteIdx].folderId = targetFolderId
        index.notes[noteIdx].updatedAt = Date()
        let movedNote = index.notes[noteIdx]

        let insertIdx = max(0, min(targetGroup.count, targetIndex ?? targetGroup.count))
        targetGroup.insert(movedNote, at: insertIdx)

        for (order, item) in targetGroup.enumerated() {
            if let masterIdx = index.notes.firstIndex(where: { $0.id == item.id }) {
                index.notes[masterIdx].order = order
            }
        }
        reindexNotes(inFolder: sourceFolderId)

        if index.activeNoteId == noteId {
            index.activeFolderId = targetFolderId
        }
        ensureActiveNoteIfNotesExist(preservingSelectedFolder: index.ui.sidebarView == .folder)
        saveIndexAtomically()
        return true
    }

    @discardableResult
    func deleteNote(_ noteId: String) -> Bool {
        guard let note = index.notes.first(where: { $0.id == noteId }) else { return false }
        flushPendingSaves()

        let savedText = contentForNote(id: noteId)
        let undoMessage = note.isExternalFile
            ? "Removed \u{201C}\(note.title)\u{201D} from library."
            : "Note \u{201C}\(note.title)\u{201D} deleted."
        registerUndoAction(
            kind: .deleteNote,
            message: undoMessage,
            indexSnapshot: index,
            savedContents: [noteId: savedText]
        )

        let sourceFolderId = note.folderId
        let deletedOrder = note.order
        let wasActive = index.activeNoteId == noteId

        evictCache(for: noteId)
        dirtyContents.removeValue(forKey: noteId)
        if !note.isExternalFile && !note.needsSaveLocation {
            try? FileManager.default.removeItem(at: noteFileURL(for: note))
        }
        index.notes.removeAll { $0.id == noteId }
        reindexNotes(inFolder: sourceFolderId)

        if wasActive {
            selectionSequence += 1
            let remaining = index.notes
                .filter { $0.folderId == sourceFolderId }
                .sorted { $0.order < $1.order }
            if !remaining.isEmpty {
                let nextNote = remaining[min(deletedOrder, remaining.count - 1)]
                index.activeNoteId = nextNote.id
                let loaded = readNoteContentSynchronously(id: nextNote.id)
                activeContent = loaded
                cacheContent(loaded, for: nextNote.id)
            } else {
                selectMostRecentlyUpdatedNote(preservingSelectedFolder: index.ui.sidebarView == .folder)
            }
        } else {
            ensureActiveNoteIfNotesExist(preservingSelectedFolder: index.ui.sidebarView == .folder)
        }

        saveState = .idle
        saveIndexAtomically()
        if !suppressSpacePushScheduling,
           let remote = note.remote,
           remote.isConflictLocalCopy != true,
           let folder = index.folders.first(where: { $0.id == sourceFolderId }),
           let space = folder.sharedSpace {
            if remote.baseBlobSha != nil {
                pendingDeletedRemotePaths[sourceFolderId, default: []].insert(remote.path)
            }
            if let dir = materializedDirectoryURL(forFolderId: sourceFolderId) {
                writeMaterializedMutation(folderId: sourceFolderId) {
                    spaceSyncEngine.diskManager.removeSingleMaterializedFile(relativePath: remote.path, in: dir)
                }
            }
            if SharedSpacesFeatureGate.isActive && space.role.canEditDirectly {
                scheduleDebouncedSpacePush(forFolderId: sourceFolderId)
            }
        }
        return true
    }

    @discardableResult
    func clearActiveNote() -> Bool {
        guard let note = activeNote else { return false }
        flushPendingSaves()

        let previousText = activeContent
        guard !previousText.isEmpty else { return false }

        registerUndoAction(
            kind: .clearNote,
            message: "Note \u{201C}\(note.title)\u{201D} cleared.",
            indexSnapshot: index,
            savedContents: [note.id: previousText]
        )

        updateActiveNoteContent("")
        flushPendingSaves()
        return true
    }

    // MARK: - 5-Second Undo

    private func registerUndoAction(
        kind: LibraryUndoAction.Kind,
        message: String,
        indexSnapshot: LibraryWorkspaceIndex,
        savedContents: [String: String]
    ) {
        undoDismissTask?.cancel()
        let action = LibraryUndoAction(
            id: UUID(),
            kind: kind,
            message: message,
            indexSnapshot: indexSnapshot,
            savedContents: savedContents,
            expiresAt: Date().addingTimeInterval(Self.undoWindowSeconds)
        )
        activeUndo = action
        undoDismissTask = Task { [weak self] in
            let nanos = UInt64(Self.undoWindowSeconds * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanos)
            guard !Task.isCancelled else { return }
            if self?.activeUndo?.id == action.id {
                self?.activeUndo = nil
            }
        }
    }

    func dismissUndo() {
        undoDismissTask?.cancel()
        undoDismissTask = nil
        activeUndo = nil
    }

    @discardableResult
    func undoLastDestructiveAction() -> Bool {
        guard let undo = activeUndo else { return false }
        dismissUndo()
        flushPendingSaves()

        let restored = Self.normalizeWorkspace(undo.indexSnapshot)
        for folder in restored.folders {
            ensureDirectory(for: folder)
        }
        let notesById = Dictionary(uniqueKeysWithValues: restored.notes.map { ($0.id, $0) })
        for (noteId, text) in undo.savedContents {
            if let note = notesById[noteId] {
                if let remote = note.remote {
                    pendingDeletedRemotePaths[note.folderId]?.remove(remote.path)
                }
                if note.needsSaveLocation {
                    dirtyContents[noteId] = text
                } else if note.isExternalFile {
                    if undo.kind == .clearNote {
                        try? writeExternalNoteContent(text, for: note, to: noteFileURL(for: note))
                    }
                } else {
                    try? writeNoteContentAtomically(text, to: noteFileURL(for: note))
                }
                cacheContent(text, for: noteId)
            }
        }

        selectionSequence += 1
        index = restored
        for note in restored.notes {
            if let remotePath = note.remote?.path {
                pendingDeletedRemotePaths[note.folderId]?.remove(remotePath)
            }
        }
        if let activeId = index.activeNoteId {
            let loaded = undo.savedContents[activeId] ?? readNoteContentSynchronously(id: activeId)
            activeContent = loaded
            cacheContent(loaded, for: activeId)
        } else {
            activeContent = ""
        }
        saveState = .saved
        saveIndexAtomically()
        return true
    }

    // MARK: - UI Preference Mutators

    func toggleSidebar() {
        switch index.ui.sidebarMode {
        case .allOpen:
            index.ui.sidebarMode = .notesOnly
        case .notesOnly:
            index.ui.sidebarMode = .collapsed
        case .collapsed:
            index.ui.sidebarMode = .allOpen
        }
        index.ui.sidebarOpen = (index.ui.sidebarMode != .collapsed)
        saveIndexAtomically()
    }

    func setSidebarOpen(_ open: Bool) {
        let targetMode: LibrarySidebarMode = open ? .allOpen : .collapsed
        guard index.ui.sidebarMode != targetMode || index.ui.sidebarOpen != open else { return }
        index.ui.sidebarMode = targetMode
        index.ui.sidebarOpen = (targetMode != .collapsed)
        saveIndexAtomically()
    }

    func setEditorLayout(_ layout: LibraryEditorLayout) {
        guard index.ui.editorLayout != layout else { return }
        index.ui.editorLayout = layout
        saveIndexAtomically()
    }

    func toggleStrictMarkdownMode() {
        index.ui.strictMarkdownMode.toggle()
        saveIndexAtomically()
    }

    func toggleSyncScroll() {
        index.ui.syncScrollEnabled.toggle()
        saveIndexAtomically()
    }

    func cycleMathAlignment() {
        index.ui.mathAlignMode = (index.ui.mathAlignMode == .center) ? .left : .center
        saveIndexAtomically()
    }

    // MARK: - Concurrent Bulk Import

    func cancelImport() {
        importCancelled = true
    }

    private nonisolated static func collectImportCandidates(
        from urls: [URL],
        intoFolderId: String?
    ) -> [(fileURL: URL, folderName: String?, explicitTargetId: String?)] {
        var items: [(URL, String?, String?)] = []
        for url in urls {
            var isDir: ObjCBool = false
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }

            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                let resolvedBase = url.resolvingSymlinksInPath()
                let rootFolderName = resolvedBase.lastPathComponent
                let fallbackName = rootFolderName.isEmpty ? "Imported" : rootFolderName
                let baseComponents = resolvedBase.pathComponents
                if let enumerator = FileManager.default.enumerator(
                    at: resolvedBase,
                    includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
                    options: [.skipsHiddenFiles]
                ) {
                    while let nextObject = enumerator.nextObject() {
                        guard let child = nextObject as? URL else { continue }
                        let isChildDir = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                        if isChildDir {
                            if NoteTextUtilities.shouldSkipDirectory(child) {
                                enumerator.skipDescendants()
                            }
                            continue
                        }
                        guard NoteTextUtilities.isSupportedImportFile(child) else { continue }
                        let relComponents = child.deletingLastPathComponent().resolvingSymlinksInPath().pathComponents
                        let subFolderName: String
                        if relComponents.count > baseComponents.count {
                            let rel = relComponents.dropFirst(baseComponents.count).joined(separator: " / ")
                            subFolderName = "\(rootFolderName) / \(rel)"
                        } else {
                            subFolderName = fallbackName
                        }
                        items.append((child, subFolderName, nil))
                    }
                }
            } else {
                items.append((url, nil, intoFolderId))
            }
        }
        return items
    }

    /// Streams `.md`/`.markdown`/`.mkd`/`.txt` files or directories concurrently (max 4 workers)
    /// into real single-level local subfolders and `.md` files while reporting progress.
    func importURLs(
        _ urls: [URL],
        intoFolderId: String? = nil,
        selectLastImported: Bool = true
    ) async -> LibraryImportSummary {
        guard !urls.isEmpty else {
            return LibraryImportSummary(importedCount: 0, skippedCount: 0, failedCount: 0, createdFolders: 0, wasCancelled: false)
        }
        flushPendingSaves()
        importCancelled = false

        let scopedInputs = urls.filter { $0.startAccessingSecurityScopedResource() }
        defer {
            for scopedURL in scopedInputs {
                scopedURL.stopAccessingSecurityScopedResource()
            }
        }

        let discovered = await Task.detached(priority: .userInitiated) {
            Self.collectImportCandidates(from: urls, intoFolderId: intoFolderId)
        }.value

        let supported = discovered.filter { NoteTextUtilities.isSupportedImportFile($0.fileURL) }
        let skipped = discovered.count - supported.count

        guard !supported.isEmpty else {
            return LibraryImportSummary(importedCount: 0, skippedCount: skipped, failedCount: 0, createdFolders: 0, wasCancelled: false)
        }

        let totalBytes: Int64 = supported.reduce(0) { sum, item in
            let size = (try? FileManager.default.attributesOfItem(atPath: item.fileURL.path)[.size] as? NSNumber)?.int64Value ?? 0
            return sum + size
        }

        importProgress = LibraryImportProgress(completed: 0, total: supported.count, processedBytes: 0, totalBytes: totalBytes)

        var importedCount = 0
        var failedCount = 0
        var createdFolders = 0
        var processedBytes: Int64 = 0
        var lastMatchedOrImportedNoteId: String?

        var folderCache = Dictionary(index.folders.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        var folderById = Dictionary(index.folders.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var folderCountsSnapshot = folderNoteCounts

        func resolveFolder(named name: String?, explicitId: String?) -> LibraryFolder {
            if let explicitId, let match = folderById[explicitId] {
                return match
            }
            if let name {
                if let existing = folderCache[name] { return existing }
                let created = createFolder(name: name, select: false)
                folderCache[name] = created
                folderById[created.id] = created
                createdFolders += 1
                return created
            }
            if let activeTarget = activeTargetFolderId(), let match = folderById[activeTarget] {
                return match
            }
            if let notesFolder = folderCache[Self.defaultProtectedFolderName] {
                return notesFolder
            }
            let defaultFolder = createFolder(name: Self.defaultProtectedFolderName, select: false)
            folderCache[Self.defaultProtectedFolderName] = defaultFolder
            folderById[defaultFolder.id] = defaultFolder
            createdFolders += 1
            return defaultFolder
        }

        ensureRootDirectories()

        let concurrencyLimit = 4
        var cursor = 0
        struct PlannedImport {
            let folder: LibraryFolder
            let relativePath: String
            let fileName: String
            let sourceURL: URL
            let noteID: String
        }
        struct ProcessedImportItem: Sendable {
            let folderId: String
            let relativePath: String
            let fileName: String
            let normalizedText: String
            let hash: String
            let byteSize: Int
            let snippet: String
            let searchText: String
            let noteID: String
            let externalFilePath: String
            let externalBookmarkData: Data?
        }

        var existingNoteIndexByCanonicalPath: [String: Int] = [:]
        for (idx, existing) in index.notes.enumerated() where !existing.needsSaveLocation {
            existingNoteIndexByCanonicalPath[Self.canonicalPathKey(noteFileURL(for: existing))] = idx
            if let extPath = existing.externalFilePath, !extPath.isEmpty {
                existingNoteIndexByCanonicalPath[Self.canonicalPathKey(URL(fileURLWithPath: extPath))] = idx
            }
        }
        var seenBatchCanonicalPaths = Set<String>()

        while cursor < supported.count {
            if importCancelled { break }
            let end = min(supported.count, cursor + concurrencyLimit)
            let rawBatch = Array(supported[cursor..<end])
            cursor = end

            // Deduplicate already-linked files and reserve unique metadata paths without copying files on disk.
            var plannedBatch: [PlannedImport] = []
            plannedBatch.reserveCapacity(rawBatch.count)
            var reservedLowerPaths = Set(index.notes.map { Self.normalizedRelativePathKey($0.relativePath) })

            for item in rawBatch {
                let canonicalKey = Self.canonicalPathKey(item.fileURL)
                if let existingIdx = existingNoteIndexByCanonicalPath[canonicalKey] {
                    var existing = index.notes[existingIdx]
                    let scoped = item.fileURL.startAccessingSecurityScopedResource()
                    defer { if scoped { item.fileURL.stopAccessingSecurityScopedResource() } }

                    if let data = try? Data(contentsOf: item.fileURL),
                       let decoded = MarkdownDocument.decode(data) {
                        let normalized = MarkdownDocument.normalizeLineEndings(decoded)
                        let hash = NoteTextUtilities.contentHash(normalized)
                        existing.byteSize = normalized.utf8.count
                        existing.contentHash = hash
                        existing.snippet = NoteTextUtilities.extractSnippetFromContent(normalized, displayedTitle: existing.title)
                        existing.searchText = NoteTextUtilities.buildSearchText(title: existing.title, content: normalized)
                        existing.updatedAt = Date()
                        cacheContent(normalized, for: existing.id)
                        if index.activeNoteId == existing.id {
                            activeContent = normalized
                            saveState = .saved
                        }
                    }
                    if existing.isExternalFile || !canonicalKey.hasPrefix(Self.canonicalPathKey(rootURL) + "/") {
                        existing.externalFilePath = item.fileURL.standardizedFileURL.path
                        if let bookmark = Self.createExternalBookmark(for: item.fileURL) {
                            existing.externalBookmarkData = bookmark
                        }
                    }
                    index.notes[existingIdx] = existing
                    lastMatchedOrImportedNoteId = existing.id
                    continue
                }
                guard seenBatchCanonicalPaths.insert(canonicalKey).inserted else { continue }

                let targetFolder = resolveFolder(named: item.folderName, explicitId: item.explicitTargetId)
                let fileName = item.fileURL.lastPathComponent
                let stem = item.fileURL.deletingPathExtension().lastPathComponent
                let ext = item.fileURL.pathExtension.isEmpty ? "md" : item.fileURL.pathExtension
                let cleanStem = NoteTextUtilities.sanitizeFileNameComponent(stem, fallback: NoteTextUtilities.defaultNoteTitle)
                var suffixIdx = 1
                var candidateRel = ""
                while true {
                    let sfx = suffixIdx == 1 ? "" : "-\(suffixIdx)"
                    let fname = "\(cleanStem)\(sfx).\(ext)"
                    candidateRel = "\(targetFolder.directoryName)/\(fname)"
                    let normalizedCandidate = Self.normalizedRelativePathKey(candidateRel)
                    if !reservedLowerPaths.contains(normalizedCandidate) {
                        reservedLowerPaths.insert(normalizedCandidate)
                        break
                    }
                    suffixIdx += 1
                }
                let noteID = NoteTextUtilities.generateID(prefix: "nte")
                plannedBatch.append(PlannedImport(
                    folder: targetFolder,
                    relativePath: candidateRel,
                    fileName: fileName,
                    sourceURL: item.fileURL,
                    noteID: noteID
                ))
            }

            let batchResults: [Result<ProcessedImportItem, Error>] = await withTaskGroup(of: Result<ProcessedImportItem, Error>.self) { group in
                for plan in plannedBatch {
                    group.addTask(priority: .userInitiated) {
                        let scoped = plan.sourceURL.startAccessingSecurityScopedResource()
                        defer { if scoped { plan.sourceURL.stopAccessingSecurityScopedResource() } }

                        do {
                            let data = try Data(contentsOf: plan.sourceURL)
                            guard let decoded = MarkdownDocument.decode(data) else {
                                throw CocoaError(.fileReadCorruptFile)
                            }
                            let normalized = MarkdownDocument.normalizeLineEndings(decoded)
                            let hash = NoteTextUtilities.contentHash(normalized)
                            let stdPath = plan.sourceURL.standardizedFileURL.path
                            let bookmark = Self.createExternalBookmark(for: plan.sourceURL)
                            let snippet = NoteTextUtilities.extractSnippetFromContent(normalized, displayedTitle: plan.fileName)
                            let searchText = NoteTextUtilities.buildSearchText(title: plan.fileName, content: normalized)
                            return .success(ProcessedImportItem(
                                folderId: plan.folder.id,
                                relativePath: plan.relativePath,
                                fileName: plan.fileName,
                                normalizedText: normalized,
                                hash: hash,
                                byteSize: normalized.utf8.count,
                                snippet: snippet,
                                searchText: searchText,
                                noteID: plan.noteID,
                                externalFilePath: stdPath,
                                externalBookmarkData: bookmark
                            ))
                        } catch {
                            return .failure(error)
                        }
                    }
                }
                var collected: [Result<ProcessedImportItem, Error>] = []
                for await res in group {
                    collected.append(res)
                }
                return collected
            }

            let now = Date()
            var touchedFolders = Set<String>()
            for res in batchResults {
                switch res {
                case .success(let processed):
                    let order = folderCountsSnapshot[processed.folderId, default: 0]
                    folderCountsSnapshot[processed.folderId] = order + 1
                    let note = LibraryNote(
                        id: processed.noteID,
                        folderId: processed.folderId,
                        relativePath: processed.relativePath,
                        title: processed.fileName,
                        titleManual: true,
                        kind: .markdownFile,
                        sourceFileName: processed.fileName,
                        order: order,
                        createdAt: now,
                        updatedAt: now,
                        byteSize: processed.byteSize,
                        contentHash: processed.hash,
                        snippet: processed.snippet,
                        searchText: processed.searchText,
                        externalFilePath: processed.externalFilePath,
                        externalBookmarkData: processed.externalBookmarkData
                    )
                    let insertedIdx = index.notes.count
                    index.notes.append(note)
                    existingNoteIndexByCanonicalPath[Self.canonicalPathKey(URL(fileURLWithPath: processed.externalFilePath))] = insertedIdx
                    cacheContent(processed.normalizedText, for: note.id)
                    touchedFolders.insert(processed.folderId)
                    lastMatchedOrImportedNoteId = note.id
                    importedCount += 1
                    processedBytes += Int64(processed.byteSize)
                case .failure:
                    failedCount += 1
                }
            }
            for fid in touchedFolders {
                reindexNotes(inFolder: fid)
            }
            saveIndexAtomically()
            importProgress = LibraryImportProgress(
                completed: min(supported.count, importedCount + failedCount),
                total: supported.count,
                processedBytes: processedBytes,
                totalBytes: totalBytes
            )
            await Task.yield()
        }

        let cancelled = importCancelled
        importProgress = nil

        if selectLastImported, let lastMatchedOrImportedNoteId {
            selectNote(lastMatchedOrImportedNoteId)
        } else if activeNote == nil,
                  let fallbackId = lastMatchedOrImportedNoteId ?? Self.mostRecentlyUpdatedNote(in: index.notes)?.id {
            selectNote(fallbackId, preserveAllView: index.ui.sidebarView == .all)
        } else {
            saveIndexAtomically()
        }

        return LibraryImportSummary(
            importedCount: importedCount,
            skippedCount: skipped,
            failedCount: failedCount,
            createdFolders: createdFolders,
            wasCancelled: cancelled
        )
    }

    // MARK: - Internal Order Normalization

    private func selectMostRecentlyUpdatedNote(preservingSelectedFolder: Bool) {
        guard let fallback = Self.mostRecentlyUpdatedNote(in: index.notes) else {
            index.activeNoteId = nil
            activeContent = ""
            saveState = .idle
            return
        }
        selectionSequence += 1
        index.activeNoteId = fallback.id
        if !preservingSelectedFolder || index.activeFolderId == nil || !index.folders.contains(where: { $0.id == index.activeFolderId }) {
            index.activeFolderId = fallback.folderId
        }
        let loaded = readNoteContentSynchronously(id: fallback.id)
        activeContent = loaded
        cacheContent(loaded, for: fallback.id)
    }

    private func ensureActiveNoteIfNotesExist(preservingSelectedFolder: Bool) {
        guard activeNote == nil else { return }
        selectMostRecentlyUpdatedNote(preservingSelectedFolder: preservingSelectedFolder)
    }

    private func reindexFolders() {
        let sorted = index.folders.enumerated()
            .sorted {
                if $0.element.order != $1.element.order { return $0.element.order < $1.element.order }
                return $0.offset < $1.offset
            }
            .map(\.element)
        index.folders = sorted.enumerated().map { idx, folder in
            var copy = folder
            copy.order = idx
            return copy
        }
    }

    private func reindexNotes(inFolder folderId: String) {
        let inFolderIDs = index.notes.enumerated()
            .filter { $0.element.folderId == folderId }
            .sorted {
                if $0.element.order != $1.element.order { return $0.element.order < $1.element.order }
                return $0.offset < $1.offset
            }
            .map(\.element.id)
        let orderById = Dictionary(uniqueKeysWithValues: inFolderIDs.enumerated().map { ($0.element, $0.offset) })
        for idx in index.notes.indices {
            if let newOrder = orderById[index.notes[idx].id] {
                index.notes[idx].order = newOrder
            }
        }
    }

    // MARK: - Shared Spaces Integration

    func sharedSpace(forFolderId folderId: String) -> SharedSpaceConfig? {
        index.folders.first(where: { $0.id == folderId })?.sharedSpace
    }

    func sharedSpace(forNoteId noteId: String) -> SharedSpaceConfig? {
        guard let note = index.notes.first(where: { $0.id == noteId }) else { return nil }
        return sharedSpace(forFolderId: note.folderId)
    }

    func externalChanges(forFolderId folderId: String) -> [SpaceExternalChange] {
        spaceExternalChanges[folderId] ?? []
    }

    func parsedFrontmatter(forNoteId noteId: String) -> SpaceFrontmatterDocument {
        SpaceFrontmatterDocument.parse(contentForNote(id: noteId))
    }

    func hasPendingSuggestionEdits(forNoteId noteId: String) -> Bool {
        if pendingContributorNoteIds.contains(noteId) { return true }
        guard let note = index.notes.first(where: { $0.id == noteId }),
              let space = sharedSpace(forFolderId: note.folderId),
              space.effectiveMode == .suggesting,
              let remote = note.remote else {
            return false
        }
        let localSha = GitBlobHash.sha1Hex(of: contentForNote(id: noteId))
        return remote.baseBlobSha != localSha
    }

    // MARK: Shared Spaces — Mode Pill, Awareness & Unread (§4.1#2-3, §4.2, §4.3, §5.5, §5.6)

    func interactionMode(forFolderId folderId: String) -> SpaceInteractionMode {
        sharedSpace(forFolderId: folderId)?.effectiveMode ?? .editing
    }

    func availableInteractionModes(forFolderId folderId: String) -> [SpaceInteractionMode] {
        guard let space = sharedSpace(forFolderId: folderId) else { return [.editing] }
        if space.role.canEditDirectly {
            return [.editing, .suggesting]
        }
        if space.role.canSuggestChanges {
            return [.suggesting]
        }
        return [.viewing]
    }

    func canSwitchInteractionMode(forFolderId folderId: String) -> Bool {
        sharedSpace(forFolderId: folderId)?.role.canEditDirectly == true
    }

    func setInteractionMode(_ mode: SpaceInteractionMode, forFolderId folderId: String) {
        guard let idx = index.folders.firstIndex(where: { $0.id == folderId }),
              let space = index.folders[idx].sharedSpace,
              space.role.canEditDirectly,
              (mode == .editing || mode == .suggesting) else {
            return
        }
        guard index.folders[idx].sharedSpace?.preferredMode != mode else { return }
        index.folders[idx].sharedSpace?.preferredMode = mode

        if mode == .suggesting {
            spacePushTasks.removeValue(forKey: folderId)?.cancel()
            for note in index.notes where note.folderId == folderId && !note.isConflictLocalCopy {
                let localSha = GitBlobHash.sha1Hex(of: contentForNote(id: note.id))
                if note.remote?.baseBlobSha != localSha {
                    pendingContributorNoteIds.insert(note.id)
                }
            }
        }
        saveIndexAtomically()
    }

    func isNoteUnread(_ noteId: String) -> Bool {
        guard let note = index.notes.first(where: { $0.id == noteId }) else { return false }
        return isNoteUnread(note)
    }

    func isNoteUnread(_ note: LibraryNote) -> Bool {
        guard let remote = note.remote,
              !note.isConflictLocalCopy,
              !LibraryNote.isHiddenSystemNotePath(remote.path),
              let base = remote.baseBlobSha,
              remote.lastEditedBySelf != true else {
            return false
        }
        return remote.lastSeenBlobSha != base
    }

    func unreadNotes(inFolderId folderId: String) -> [LibraryNote] {
        index.notes.filter { $0.folderId == folderId && isNoteUnread($0) }
    }

    func unreadCount(inFolderId folderId: String) -> Int {
        unreadNotes(inFolderId: folderId).count
    }

    /// Returns note IDs changed remotely during this visit (either currently unread or opened
    /// while unread during this folder session) so the `"N notes changed since your last visit"`
    /// banner and `Show changes` highlights work even after opening the first note (§5.5).
    func changedSinceLastVisitNoteIds(inFolderId folderId: String) -> [String] {
        guard !dismissedChangedBannerFolderIds.contains(folderId) else { return [] }
        return index.notes.compactMap { note in
            guard note.folderId == folderId, !note.isConflictLocalCopy else { return nil }
            if isNoteUnread(note) || previousSeenBlobShaByNoteId[note.id] != nil {
                return note.id
            }
            return nil
        }
    }

    @discardableResult
    func markNoteAsSeen(_ noteId: String) -> Bool {
        guard let idx = index.notes.firstIndex(where: { $0.id == noteId }),
              !index.notes[idx].isConflictLocalCopy,
              let base = index.notes[idx].remote?.baseBlobSha else {
            return false
        }
        guard index.notes[idx].remote?.lastSeenBlobSha != base else {
            return false
        }
        let prevSeen = index.notes[idx].remote?.lastSeenBlobSha ?? ""
        if previousSeenBlobShaByNoteId[noteId] == nil {
            previousSeenBlobShaByNoteId[noteId] = prevSeen
        }
        index.notes[idx].remote?.lastSeenBlobSha = base
        return true
    }

    func dismissChangedSinceLastVisitBanner(forFolderId folderId: String) {
        dismissedChangedBannerFolderIds.insert(folderId)
        isShowingChangeHighlights = false
        clearPreviousSeenBaseline(inFolderId: folderId)
    }

    func toggleShowChanges() {
        isShowingChangeHighlights.toggle()
    }

    func previousSeenContent(forNoteId noteId: String) -> String? {
        guard let note = index.notes.first(where: { $0.id == noteId }),
              let remote = note.remote else {
            return nil
        }
        if let stashed = previousSeenBlobShaByNoteId[noteId] {
            if stashed.isEmpty { return "" }
            return spaceSyncEngine.baseCache.load(forSha: stashed)
        }
        if let lastSeen = remote.lastSeenBlobSha, lastSeen != remote.baseBlobSha {
            return spaceSyncEngine.baseCache.load(forSha: lastSeen)
        }
        return nil
    }

    func changedLinesSinceLastVisit(forNoteId noteId: String) -> [DiffLine] {
        guard let baseText = previousSeenContent(forNoteId: noteId) else {
            return []
        }
        let current = contentForNote(id: noteId)
        return MyersDiff.lineDiff(old: baseText, new: current)
    }

    private func clearPreviousSeenBaseline(inFolderId folderId: String) {
        let noteIds = Set(index.notes.filter { $0.folderId == folderId }.map(\.id))
        var removedAny = false
        for nid in noteIds {
            if previousSeenBlobShaByNoteId.removeValue(forKey: nid) != nil {
                removedAny = true
            }
        }
        if removedAny {
            pruneUnusedBaseCacheEntries()
        }
    }

    func recentEditorAvatars(forFolderId folderId: String) -> [SpaceEditorAvatar] {
        folderEditorAvatars[folderId]
            ?? sharedSpace(forFolderId: folderId)?.cachedRecentEditors
            ?? []
    }

    func collaboratorsCount(forFolderId folderId: String) -> Int {
        if let loaded = spaceCollaborators[folderId], !loaded.isEmpty {
            return loaded.count
        }
        if let cached = sharedSpace(forFolderId: folderId)?.cachedCollaboratorCount, cached > 0 {
            return cached
        }
        let editors = recentEditorAvatars(forFolderId: folderId).count
        return max(1, editors)
    }

    @discardableResult
    func refreshFolderEditorAvatars(folderId: String) async -> [SpaceEditorAvatar] {
        guard SharedSpacesFeatureGate.isActive,
              let idx = index.folders.firstIndex(where: { $0.id == folderId }),
              let space = index.folders[idx].sharedSpace else {
            return []
        }
        if let headSha = space.lastSyncedCommitSha,
           space.recentEditorsCommitSha == headSha,
           let cached = space.cachedRecentEditors, !cached.isEmpty {
            folderEditorAvatars[folderId] = cached
            return cached
        }
        guard let commits = try? await spaceSyncEngine.client.fetchCommits(
            owner: space.owner,
            repo: space.repo,
            branch: space.branch,
            path: nil,
            perPage: 20
        ) else {
            return recentEditorAvatars(forFolderId: folderId)
        }
        let avatars = SpaceSyncEngine.dedupeEditorAvatars(from: commits)
        folderEditorAvatars[folderId] = avatars
        if let curIdx = index.folders.firstIndex(where: { $0.id == folderId }) {
            index.folders[curIdx].sharedSpace?.cachedRecentEditors = avatars
            index.folders[curIdx].sharedSpace?.recentEditorsCommitSha = space.lastSyncedCommitSha
            saveIndexAtomically()
        }
        return avatars
    }

    func refreshNoteLastEditedAttribution(noteId: String) async {
        guard SharedSpacesFeatureGate.isActive,
              let idx = index.notes.firstIndex(where: { $0.id == noteId }),
              let remote = index.notes[idx].remote,
              !index.notes[idx].isConflictLocalCopy,
              let space = sharedSpace(forFolderId: index.notes[idx].folderId) else {
            return
        }
        let cacheKey = "\(space.fullName)::\(remote.path)::\(remote.baseBlobSha ?? "none")"
        if let cached = cachedNoteAttributionByBlobKey[cacheKey] {
            applyAttribution(cached, toNoteId: noteId, space: space)
            return
        }
        if remote.lastEditedByName != nil, remote.lastEditedAt != nil {
            return
        }
        guard let latest = (try? await spaceSyncEngine.client.fetchCommits(
            owner: space.owner,
            repo: space.repo,
            branch: space.branch,
            path: remote.path,
            perPage: 1
        ))?.first else {
            return
        }
        let avatar = SpaceEditorAvatar(
            login: latest.authorLogin,
            name: latest.displayAuthor,
            avatarURL: latest.authorAvatarURL,
            lastEditedAt: latest.date
        )
        cachedNoteAttributionByBlobKey[cacheKey] = avatar
        applyAttribution(avatar, toNoteId: noteId, space: space)
    }

    private func applyAttribution(_ avatar: SpaceEditorAvatar, toNoteId noteId: String, space: SharedSpaceConfig) {
        guard let idx = index.notes.firstIndex(where: { $0.id == noteId }) else { return }
        let isSelf = avatar.login.map {
            $0.caseInsensitiveCompare(githubAccount?.login ?? "") == .orderedSame
        } ?? false
        index.notes[idx].remote?.lastEditedByName = avatar.displayName
        index.notes[idx].remote?.lastEditedByLogin = avatar.login
        index.notes[idx].remote?.lastEditedByAvatarURL = avatar.avatarURL
        index.notes[idx].remote?.lastEditedAt = avatar.lastEditedAt
        index.notes[idx].remote?.lastEditedBySelf = isSelf
        saveIndexAtomically()
    }

    func lastEditedDisplayInfo(
        forNoteId noteId: String,
        referenceDate: Date = Date(),
        language: AppLanguage? = nil
    ) -> (authorName: String, relativeTime: String, isSelf: Bool)? {
        guard let note = index.notes.first(where: { $0.id == noteId }),
              let remote = note.remote,
              let editedAt = remote.lastEditedAt ?? remote.lastSyncedAt else {
            return nil
        }
        let lang = language ?? ClarityL10n.shared.language
        let isSelf: Bool = {
            if remote.lastEditedBySelf == true { return true }
            if let login = remote.lastEditedByLogin,
               let myLogin = githubAccount?.login,
               !login.isEmpty && !myLogin.isEmpty {
                return login.caseInsensitiveCompare(myLogin) == .orderedSame
            }
            return false
        }()
        let authorName: String
        if isSelf {
            switch lang {
            case .english: authorName = "you"
            case .turkish: authorName = "sen"
            case .german: authorName = "dir"
            }
        } else if let name = remote.lastEditedByName, !name.isEmpty {
            authorName = name
        } else if let login = remote.lastEditedByLogin, !login.isEmpty {
            authorName = "@\(login)"
        } else {
            return nil
        }
        let rel = SpaceRelativeTimeFormatter.format(editedAt, relativeTo: referenceDate, language: lang)
        return (authorName: authorName, relativeTime: rel, isSelf: isSelf)
    }

    func materializedDirectoryURL(forFolderId folderId: String) -> URL? {
        guard let folder = index.folders.first(where: { $0.id == folderId }),
              let space = folder.sharedSpace else {
            return nil
        }
        if let savedPath = space.localMaterializedPath, !savedPath.isEmpty {
            return URL(fileURLWithPath: savedPath, isDirectory: true)
        }
        if let parent = spaceSyncEngine.diskManager.resolveSpacesParentDirectory() {
            return spaceSyncEngine.diskManager.spaceDirectoryURL(forSpaceName: folder.name, under: parent)
        }
        return nil
    }

    func conflictPair(forNoteId noteId: String) -> SpaceConflictPair? {
        guard let note = index.notes.first(where: { $0.id == noteId }),
              let partnerId = note.remote?.conflictPartnerNoteId,
              let partner = index.notes.first(where: { $0.id == partnerId }) else {
            return nil
        }
        let remoteNote = note.isConflictLocalCopy ? partner : note
        let localCopyNote = note.isConflictLocalCopy ? note : partner
        let baseText = remoteNote.remote?.baseBlobSha.flatMap { spaceSyncEngine.baseCache.load(forSha: $0) }
        return SpaceConflictPair(
            folderId: remoteNote.folderId,
            remoteNoteId: remoteNote.id,
            localCopyNoteId: localCopyNote.id,
            remotePath: remoteNote.remote?.path ?? localCopyNote.remote?.path ?? "",
            title: remoteNote.title,
            remoteContent: contentForNote(id: remoteNote.id),
            localContent: contentForNote(id: localCopyNote.id),
            baseContent: baseText,
            remoteAuthorName: remoteNote.remote?.conflictRemoteAuthorName ?? remoteNote.remote?.lastEditedByName
        )
    }

    // MARK: Shared Spaces — Auth & Pending Action Resumption (§4.2, §5.1-A)

    /// Initiates sign-in for a gated action so completing sign-in automatically continues the flow
    /// instead of leaving the user at a dead end (§5.1-A). If already signed in and an action is provided,
    /// resumes the action immediately without showing the sign-in sheet.
    func requestSignIn(for action: PendingAuthAction? = nil) {
        authError = nil
        authErrorMessage = nil
        lastResumedAuthAction = nil
        if isSignedInToGitHub, let action {
            pendingAuthAction = action
            Task { @MainActor [weak self] in
                _ = await self?.resumePendingAuthAction()
            }
            return
        }
        pendingAuthAction = action
        isSignInSheetPresented = true
    }

    func dismissSignInPrompt() {
        cancelGitHubDeviceSignIn()
        isSignInSheetPresented = false
        pendingAuthAction = nil
        authError = nil
        authErrorMessage = nil
    }

    func clearPendingAuthAction() {
        pendingAuthAction = nil
    }

    func clearLastResumedAuthAction() {
        lastResumedAuthAction = nil
    }

    func refreshGitHubAccountIfSignedIn() async {
        guard SharedSpacesFeatureGate.isActive, spaceSyncEngine.auth.isSignedIn else {
            if !spaceSyncEngine.auth.isSignedIn { githubAccount = nil }
            return
        }
        if githubAccount == nil, let cached = spaceSyncEngine.auth.currentSession() {
            githubAccount = cached
        }
        do {
            let session = try await spaceSyncEngine.client.fetchAuthenticatedUser()
            githubAccount = session
            if let token = spaceSyncEngine.auth.currentToken() {
                try? spaceSyncEngine.auth.storeCredentials(token: token, session: session)
            }
            authError = nil
            authErrorMessage = nil
        } catch SharedSpaceError.unauthorized {
            signOutGitHub()
            authError = .unauthorized
            authErrorMessage = SharedSpaceError.unauthorized.localizedDescription
        } catch {
            // Preserve cached offline session for Column 1 account chip on transient network failure.
        }
    }

    func startGitHubDeviceSignIn(publicOnly: Bool = false) async throws -> DeviceCodeChallenge {
        authError = nil
        authErrorMessage = nil
        isSigningInToGitHub = true
        do {
            let challenge = try await spaceSyncEngine.auth.requestDeviceCode(publicOnly: publicOnly)
            activeDeviceChallenge = challenge
            return challenge
        } catch {
            isSigningInToGitHub = false
            if !Self.isCancellationError(error) {
                let mapped = Self.mapAuthError(error)
                authError = mapped
                authErrorMessage = mapped.localizedDescription
            }
            throw error
        }
    }

    func retryGitHubDeviceSignIn(publicOnly: Bool = false) async throws -> DeviceCodeChallenge {
        cancelGitHubDeviceSignIn()
        return try await startGitHubDeviceSignIn(publicOnly: publicOnly)
    }

    @discardableResult
    func pollGitHubDeviceSignIn(
        challenge: DeviceCodeChallenge,
        publicOnly: Bool = false,
        autoResumePendingAction: Bool = true
    ) async throws -> GitHubAccountSession {
        isSigningInToGitHub = true
        authError = nil
        authErrorMessage = nil
        defer {
            isSigningInToGitHub = false
            activeDeviceChallenge = nil
        }
        do {
            let (token, scopes) = try await spaceSyncEngine.auth.pollForAccessToken(challenge: challenge, publicOnly: publicOnly)
            let fetched = try await spaceSyncEngine.client.fetchAuthenticatedUser()
            let account = Self.mergeAccountSession(fetched, grantedScopes: scopes, publicOnly: publicOnly)
            try? spaceSyncEngine.auth.storeCredentials(token: token, session: account)
            finalizeSignedInSession(account)
            if autoResumePendingAction {
                isSignInSheetPresented = false
                _ = await resumePendingAuthAction()
            }
            return account
        } catch {
            if !Self.isCancellationError(error) {
                let mapped = Self.mapAuthError(error)
                authError = mapped
                authErrorMessage = mapped.localizedDescription
            }
            throw error
        }
    }

    func cancelGitHubDeviceSignIn() {
        authPollTask?.cancel()
        authPollTask = nil
        isSigningInToGitHub = false
        activeDeviceChallenge = nil
    }

    @discardableResult
    func signInWithPersonalAccessToken(
        _ token: String,
        publicOnly: Bool = false,
        autoResumePendingAction: Bool = true
    ) async throws -> GitHubAccountSession {
        authError = nil
        authErrorMessage = nil
        isSigningInToGitHub = true
        defer { isSigningInToGitHub = false }
        do {
            let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
            try spaceSyncEngine.auth.signInWithPersonalAccessToken(trimmedToken, publicOnly: publicOnly)
            let fetched = try await spaceSyncEngine.client.fetchAuthenticatedUser()
            let fallbackScopes = publicOnly ? ["public_repo"] : []
            let account = Self.mergeAccountSession(fetched, grantedScopes: fallbackScopes, publicOnly: publicOnly)
            try? spaceSyncEngine.auth.storeCredentials(token: trimmedToken, session: account)
            finalizeSignedInSession(account)
            if autoResumePendingAction {
                isSignInSheetPresented = false
                _ = await resumePendingAuthAction()
            }
            return account
        } catch {
            spaceSyncEngine.auth.signOut()
            githubAccount = nil
            if !Self.isCancellationError(error) {
                let mapped = Self.mapAuthError(error)
                authError = mapped
                authErrorMessage = mapped.localizedDescription
            }
            throw error
        }
    }

    /// Consumes and resumes the stored `pendingAuthAction` after sign-in succeeds (§5.1-A).
    @discardableResult
    func resumePendingAuthAction() async -> PendingAuthAction? {
        guard isSignedInToGitHub, let action = pendingAuthAction else { return nil }
        pendingAuthAction = nil

        switch action {
        case .share(let folderId), .invite(let folderId):
            guard index.folders.contains(where: { $0.id == folderId }) else { return nil }
            lastResumedAuthAction = action
            pendingAuthActionHandler?(action)
            return action

        case .suggest(let noteId):
            guard let note = index.notes.first(where: { $0.id == noteId }) else { return nil }
            if let folderIdx = index.folders.firstIndex(where: { $0.id == note.folderId }),
               let space = index.folders[folderIdx].sharedSpace,
               space.visibility == .public && space.role == .reader {
                index.folders[folderIdx].sharedSpace?.role = .contributor
                saveIndexAtomically()
            }
            if let remote = note.remote {
                let localSha = GitBlobHash.sha1Hex(of: contentForNote(id: note.id))
                if remote.baseBlobSha != localSha {
                    pendingContributorNoteIds.insert(note.id)
                }
            }
            lastResumedAuthAction = action
            pendingAuthActionHandler?(action)
            return action

        case .join(let target):
            pendingSpaceJoinTarget = target
            spaceJoinErrorMessage = nil
            lastResumedAuthAction = action
            pendingAuthActionHandler?(action)
            _ = try? await inspectJoinTarget(target)
            return action

        case .newSharedFolder:
            lastResumedAuthAction = action
            pendingAuthActionHandler?(action)
            return action
        }
    }

    func signOutGitHub() {
        cancelGitHubDeviceSignIn()
        spaceSyncEngine.auth.signOut()
        githubAccount = nil
        authError = nil
        authErrorMessage = nil
        pendingAuthAction = nil
        lastResumedAuthAction = nil
        isSignInSheetPresented = false

        stopPendingInvitationPolling()
        myPendingInvitations = []
        pendingAccessRequests = [:]
        pendingShareRequestFolderId = nil
        lastAutoJoinedFolderId = nil
        var changedRoles = false
        for idx in index.folders.indices {
            if let space = index.folders[idx].sharedSpace,
               space.visibility == .public && space.role == .contributor {
                index.folders[idx].sharedSpace?.role = .reader
                changedRoles = true
            }
        }
        pendingContributorNoteIds.removeAll()
        if changedRoles {
            saveIndexAtomically()
        }
        Task { await spaceSyncEngine.client.clearETagCache() }
    }

    private func finalizeSignedInSession(_ account: GitHubAccountSession) {
        githubAccount = account
        authError = nil
        authErrorMessage = nil
        var changed = false
        for idx in index.folders.indices {
            if let space = index.folders[idx].sharedSpace,
               space.visibility == .public && space.role == .reader {
                index.folders[idx].sharedSpace?.role = .contributor
                changed = true
            }
        }
        if changed {
            saveIndexAtomically()
        }
    }

    private static func mergeAccountSession(
        _ fetched: GitHubAccountSession,
        grantedScopes: [String],
        publicOnly: Bool
    ) -> GitHubAccountSession {
        let scopes = fetched.scopes.isEmpty ? grantedScopes : fetched.scopes
        let isPublic = fetched.isPublicOnly || (publicOnly && !scopes.contains("repo"))
        return GitHubAccountSession(
            login: fetched.login,
            name: fetched.name,
            avatarURL: fetched.avatarURL,
            scopes: scopes,
            isPublicOnly: isPublic
        )
    }

    private static func isCancellationError(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let shared = error as? SharedSpaceError, shared == .cancelled { return true }
        return false
    }

    private static func mapAuthError(_ error: Error) -> SharedSpaceError {
        if let shared = error as? SharedSpaceError {
            return shared
        }
        return .networkError(error.localizedDescription)
    }

    // MARK: Shared Spaces — URL Scheme, Invitations, Clipboard Detector & Request-Access (§4.2, §4.4, §5.3)

    /// Pure invite-link detector for clipboard text and chat snippets (§4.2).
    nonisolated static func detectClipboardInviteTarget(_ rawText: String?) -> SpaceJoinTarget? {
        SpaceJoinTarget.detectClipboardInviteTarget(rawText)
    }

    func noteSelfCopiedInviteText(_ text: String) {
        if let target = SpaceJoinTarget.detectClipboardInviteTarget(text) {
            handledClipboardInviteKeys.insert(Self.clipboardInviteKey(for: target))
        }
    }

    @discardableResult
    func checkClipboardForInviteLink(_ overrideText: String? = nil) -> SpaceJoinTarget? {
        guard SharedSpacesFeatureGate.isActive else { return nil }
        let raw = overrideText ?? NSPasteboard.general.string(forType: .string)
        guard let target = SpaceJoinTarget.detectClipboardInviteTarget(raw) else {
            return nil
        }
        let key = Self.clipboardInviteKey(for: target)
        guard !handledClipboardInviteKeys.contains(key) else {
            return nil
        }

        if let existing = index.folders.first(where: {
            $0.sharedSpace?.owner.caseInsensitiveCompare(target.owner) == .orderedSame
                && $0.sharedSpace?.repo.caseInsensitiveCompare(target.repo) == .orderedSame
        }) {
            if let requester = target.requesterLogin,
               existing.sharedSpace?.role.canManagePeople == true,
               requester.caseInsensitiveCompare(githubAccount?.login ?? "") != .orderedSame {
                handledClipboardInviteKeys.insert(key)
                detectedClipboardInviteTarget = target
                return target
            }
            return nil
        }

        handledClipboardInviteKeys.insert(key)
        detectedClipboardInviteTarget = target
        return target
    }

    func acceptClipboardInviteBanner() {
        guard let target = detectedClipboardInviteTarget else { return }
        detectedClipboardInviteTarget = nil
        if let existingFolder = index.folders.first(where: {
            $0.sharedSpace?.owner.caseInsensitiveCompare(target.owner) == .orderedSame
                && $0.sharedSpace?.repo.caseInsensitiveCompare(target.repo) == .orderedSame
        }) {
            selectFolder(existingFolder.id)
            if let requester = target.requesterLogin,
               existingFolder.sharedSpace?.role.canManagePeople == true {
                pendingShareRequestFolderId = existingFolder.id
                openShareDialogHandler?(existingFolder.id)
                Task { _ = await self.recordIncomingAccessRequest(folderId: existingFolder.id, requesterLogin: requester) }
            }
            return
        }
        pendingSpaceJoinTarget = target
        spaceJoinErrorMessage = nil
        Task { _ = try? await inspectJoinTarget(target) }
    }

    func dismissClipboardInviteBanner() {
        detectedClipboardInviteTarget = nil
    }

    @discardableResult
    func handleIncomingURL(_ url: URL) -> Bool {
        guard let target = SpaceJoinTarget.parse(url.absoluteString) else {
            return false
        }
        guard SharedSpacesFeatureGate.isActive else {
            return false
        }

        if let existingFolder = index.folders.first(where: {
            $0.sharedSpace?.owner.caseInsensitiveCompare(target.owner) == .orderedSame
                && $0.sharedSpace?.repo.caseInsensitiveCompare(target.repo) == .orderedSame
        }) {
            selectFolder(existingFolder.id)
            if let notePath = target.notePath,
               let matchingNote = index.notes.first(where: { $0.folderId == existingFolder.id && $0.remote?.path == notePath }) {
                selectNote(matchingNote.id)
            }
            if let requester = target.requesterLogin,
               existingFolder.sharedSpace?.role.canManagePeople == true {
                pendingShareRequestFolderId = existingFolder.id
                openShareDialogHandler?(existingFolder.id)
                Task { _ = await self.recordIncomingAccessRequest(folderId: existingFolder.id, requesterLogin: requester) }
            }
            Task { try? await pullSpace(folderId: existingFolder.id) }
            return true
        }

        pendingSpaceJoinTarget = target
        spaceJoinErrorMessage = nil
        Task {
            _ = try? await inspectJoinTarget(target)
        }
        return true
    }

    @discardableResult
    func inspectSpaceLink(_ rawInput: String) async throws -> SpaceJoinPreview {
        guard let target = SpaceJoinTarget.parse(rawInput) else {
            spaceJoinErrorMessage = SharedSpaceError.invalidJoinLink.localizedDescription
            throw SharedSpaceError.invalidJoinLink
        }
        return try await inspectJoinTarget(target)
    }

    @discardableResult
    func inspectJoinTarget(_ target: SpaceJoinTarget) async throws -> SpaceJoinPreview {
        pendingSpaceJoinTarget = target
        isLoadingJoinPreview = true
        spaceJoinErrorMessage = nil
        defer { isLoadingJoinPreview = false }

        let existingId = index.folders.first(where: {
            $0.sharedSpace?.owner.caseInsensitiveCompare(target.owner) == .orderedSame
                && $0.sharedSpace?.repo.caseInsensitiveCompare(target.repo) == .orderedSame
        })?.id

        if let existingId,
           let requester = target.requesterLogin,
           sharedSpace(forFolderId: existingId)?.role.canManagePeople == true {
            _ = await recordIncomingAccessRequest(folderId: existingId, requesterLogin: requester)
            pendingShareRequestFolderId = existingId
            openShareDialogHandler?(existingId)
        }

        do {
            let preview = try await spaceSyncEngine.inspectJoinTarget(target, existingFolderId: existingId)
            pendingSpaceJoinPreview = preview
            return preview
        } catch {
            spaceJoinErrorMessage = error.localizedDescription
            throw error
        }
    }

    func dismissPendingSpaceJoin() {
        stopPendingInvitationPolling()
        pendingSpaceJoinTarget = nil
        pendingSpaceJoinPreview = nil
        spaceJoinErrorMessage = nil
        isLoadingJoinPreview = false
    }

    func markAccessRequested(owner: String, repo: String) {
        let key = Self.normalizedRepoKey(owner: owner, repo: repo)
        requestedSpaceKeys.insert(key)
        persistRequestedSpaceKeys()
    }

    func hasRequestedAccess(owner: String, repo: String) -> Bool {
        requestedSpaceKeys.contains(Self.normalizedRepoKey(owner: owner, repo: repo))
    }

    func clearAccessRequested(owner: String, repo: String) {
        let key = Self.normalizedRepoKey(owner: owner, repo: repo)
        if requestedSpaceKeys.remove(key) != nil {
            persistRequestedSpaceKeys()
        }
    }

    /// Refreshes pending invitations from GitHub (`GET /user/repository_invitations`).
    /// If `autoAcceptRequested` is true and the user previously requested access to a matching folder,
    /// automatically accepts the invitation and opens the folder (§5.3-C #4).
    @discardableResult
    func refreshMyPendingInvitations(autoAcceptRequested: Bool = true) async -> [SpaceInvitation] {
        guard SharedSpacesFeatureGate.isActive, spaceSyncEngine.auth.isSignedIn else {
            myPendingInvitations = []
            return []
        }
        guard let fetched = try? await spaceSyncEngine.client.fetchMyPendingInvitations() else {
            return myPendingInvitations
        }

        var remaining: [SpaceInvitation] = []
        for inv in fetched {
            let alreadyJoined = index.folders.contains {
                $0.sharedSpace?.owner.caseInsensitiveCompare(inv.owner) == .orderedSame
                    && $0.sharedSpace?.repo.caseInsensitiveCompare(inv.repo) == .orderedSame
            }
            if alreadyJoined { continue }

            if autoAcceptRequested && hasRequestedAccess(owner: inv.owner, repo: inv.repo) {
                if let joinedFolder = try? await acceptPendingInvitation(inv) {
                    lastAutoJoinedFolderId = joinedFolder.id
                    continue
                }
            }
            remaining.append(inv)
        }

        myPendingInvitations = remaining
        return remaining
    }

    func startPendingInvitationPolling() {
        guard SharedSpacesFeatureGate.isActive, spaceSyncEngine.auth.isSignedIn else { return }
        invitationPollTask?.cancel()
        invitationPollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: Self.invitationPollIntervalNanoseconds)
                guard !Task.isCancelled, let self else { break }
                guard SharedSpacesFeatureGate.isActive, self.spaceSyncEngine.auth.isSignedIn else { break }
                _ = await self.refreshMyPendingInvitations(autoAcceptRequested: true)
                if self.requestedSpaceKeys.isEmpty { break }
            }
        }
    }

    func stopPendingInvitationPolling() {
        invitationPollTask?.cancel()
        invitationPollTask = nil
    }

    @discardableResult
    func acceptPendingInvitation(_ invitation: SpaceInvitation) async throws -> LibraryFolder {
        if let existing = index.folders.first(where: {
            $0.sharedSpace?.owner.caseInsensitiveCompare(invitation.owner) == .orderedSame
                && $0.sharedSpace?.repo.caseInsensitiveCompare(invitation.repo) == .orderedSame
        }) {
            clearAccessRequested(owner: invitation.owner, repo: invitation.repo)
            myPendingInvitations.removeAll { $0.id == invitation.id }
            selectFolder(existing.id)
            return existing
        }

        try await spaceSyncEngine.client.acceptInvitation(id: invitation.id)
        myPendingInvitations.removeAll { $0.id == invitation.id }
        clearAccessRequested(owner: invitation.owner, repo: invitation.repo)

        let target = SpaceJoinTarget(owner: invitation.owner, repo: invitation.repo)
        let preview: SpaceJoinPreview
        if let inspected = try? await spaceSyncEngine.inspectJoinTarget(target, existingFolderId: nil) {
            preview = SpaceJoinPreview(
                target: inspected.target,
                displayName: inspected.displayName,
                description: inspected.description,
                visibility: inspected.visibility,
                branch: inspected.branch,
                language: inspected.language,
                role: inspected.role == .noAccess || inspected.role == .invited ? .editor : inspected.role,
                capabilities: inspected.capabilities,
                pendingInvitation: nil,
                headCommitSha: inspected.headCommitSha,
                previewNotes: inspected.previewNotes,
                noteCount: inspected.noteCount,
                isAlreadyInLibrary: false,
                existingFolderId: nil
            )
        } else {
            preview = SpaceJoinPreview(
                target: target,
                displayName: invitation.repo,
                description: "",
                visibility: .private,
                branch: SharedSpacesConstants.defaultBranch,
                language: ClarityL10n.shared.language.rawValue,
                role: .editor,
                capabilities: SharedSpaceCapabilities(
                    canRead: true,
                    canEditDirect: true,
                    canSuggest: false,
                    canAcceptSuggestions: true,
                    canManagePeople: false
                ),
                pendingInvitation: nil,
                headCommitSha: nil,
                previewNotes: [],
                noteCount: 0,
                isAlreadyInLibrary: false,
                existingFolderId: nil
            )
        }
        return try await joinSpace(preview: preview, acceptInvitation: false)
    }

    func declinePendingInvitation(_ invitation: SpaceInvitation) async throws {
        try await spaceSyncEngine.client.declineInvitation(id: invitation.id)
        myPendingInvitations.removeAll { $0.id == invitation.id }
        clearAccessRequested(owner: invitation.owner, repo: invitation.repo)
    }

    /// Validates an incoming `?request=@username` link against `GET /users/{u}` and queues
    /// it for the owner's explicit `[Add]` / `[Ignore]` confirmation (§5.3-C Security rule).
    @discardableResult
    func recordIncomingAccessRequest(folderId: String, requesterLogin: String) async -> SpaceAccessRequest? {
        guard SharedSpacesFeatureGate.isActive else { return nil }
        guard let folder = index.folders.first(where: { $0.id == folderId }),
              let space = folder.sharedSpace,
              space.role.canManagePeople else {
            return nil
        }
        guard let cleanLogin = SpaceInviteClassifier.sanitizeAccessRequester(requesterLogin),
              cleanLogin.caseInsensitiveCompare(space.owner) != .orderedSame else {
            return nil
        }
        guard let profile = try? await spaceSyncEngine.client.fetchUserProfile(username: cleanLogin) else {
            return nil
        }

        let request = SpaceAccessRequest(
            folderId: folderId,
            login: profile.login,
            name: profile.name,
            avatarURL: profile.avatarURL,
            requestedAt: Date()
        )
        var list = pendingAccessRequests[folderId] ?? []
        if let idx = list.firstIndex(where: { $0.login.caseInsensitiveCompare(profile.login) == .orderedSame }) {
            list[idx] = request
        } else {
            list.insert(request, at: 0)
        }
        pendingAccessRequests[folderId] = list
        return request
    }

    func acceptAccessRequest(folderId: String, requesterLogin: String) async throws {
        guard let space = sharedSpace(forFolderId: folderId), space.role.canManagePeople else {
            throw SharedSpaceError.forbidden("Only the owner can add people to this folder.")
        }
        guard let cleanLogin = SpaceInviteClassifier.sanitizeAccessRequester(requesterLogin) else {
            return
        }
        try await inviteCollaborator(folderId: folderId, username: cleanLogin)
        ignoreAccessRequest(folderId: folderId, requesterLogin: cleanLogin)
    }

    func ignoreAccessRequest(folderId: String, requesterLogin: String) {
        guard var list = pendingAccessRequests[folderId] else { return }
        list.removeAll { $0.login.caseInsensitiveCompare(requesterLogin) == .orderedSame }
        if list.isEmpty {
            pendingAccessRequests.removeValue(forKey: folderId)
        } else {
            pendingAccessRequests[folderId] = list
        }
    }

    private func persistRequestedSpaceKeys() {
        spaceSyncEngine.diskManager.defaults.set(
            Array(requestedSpaceKeys).sorted(),
            forKey: Self.requestedAccessKeysDefaultsKey
        )
    }

    private static func normalizedRepoKey(owner: String, repo: String) -> String {
        "\(owner.lowercased())/\(repo.lowercased())"
    }

    private static func clipboardInviteKey(for target: SpaceJoinTarget) -> String {
        "\(normalizedRepoKey(owner: target.owner, repo: target.repo))|\(target.notePath ?? "")|\(target.requesterLogin?.lowercased() ?? "")"
    }

    @discardableResult
    func joinSpace(
        preview: SpaceJoinPreview,
        acceptInvitation: Bool = false
    ) async throws -> LibraryFolder {
        if let existingId = preview.existingFolderId,
           let existing = index.folders.first(where: { $0.id == existingId }) {
            dismissPendingSpaceJoin()
            selectFolder(existing.id)
            try? await pullSpace(folderId: existing.id)
            return existing
        }

        var resolvedRole = preview.role
        if acceptInvitation, let invitation = preview.pendingInvitation {
            try await spaceSyncEngine.client.acceptInvitation(id: invitation.id)
            if let refreshedRepo = try await spaceSyncEngine.client.fetchRepository(
                owner: preview.target.owner,
                repo: preview.target.repo
            ) {
                resolvedRole = SharedSpaceRole.deriveRoleAndCapabilities(
                    signedIn: spaceSyncEngine.auth.isSignedIn,
                    repo: refreshedRepo.repoInfo,
                    hasPendingInvitation: false
                ).role
            } else {
                resolvedRole = .editor
            }
        }

        guard resolvedRole != .noAccess && resolvedRole != .invited else {
            throw SharedSpaceError.forbidden("Accept your invitation or ask the owner to invite you first.")
        }

        let folder = createFolder(name: preview.displayName, select: true)
        guard let folderIdx = index.folders.firstIndex(where: { $0.id == folder.id }) else {
            return folder
        }

        let config = SharedSpaceConfig(
            provider: preview.target.provider,
            owner: preview.target.owner,
            repo: preview.target.repo,
            branch: preview.branch,
            role: resolvedRole,
            visibility: preview.visibility,
            lastSyncedCommitSha: nil,
            lastSyncedAt: nil,
            etag: nil,
            status: .syncing,
            language: preview.language
        )
        index.folders[folderIdx].sharedSpace = config
        saveIndexAtomically()
        dismissPendingSpaceJoin()

        try await pullSpace(folderId: folder.id)

        // Mark initial notes present at join time as seen so a newly joined folder begins with 0 unread badges (§5.5).
        var markedInitialSeen = false
        for noteIdx in index.notes.indices where index.notes[noteIdx].folderId == folder.id {
            if let sha = index.notes[noteIdx].remote?.baseBlobSha,
               index.notes[noteIdx].remote?.lastSeenBlobSha == nil {
                index.notes[noteIdx].remote?.lastSeenBlobSha = sha
                markedInitialSeen = true
            }
            previousSeenBlobShaByNoteId.removeValue(forKey: index.notes[noteIdx].id)
        }
        if markedInitialSeen {
            saveIndexAtomically()
        }

        if let targetNotePath = preview.target.notePath,
           let matched = index.notes.first(where: { $0.folderId == folder.id && $0.remote?.path == targetNotePath }) {
            selectNote(matched.id)
        }

        _ = materializeSpaceToDisk(folderId: folder.id, promptIfNeeded: false)
        return index.folders.first(where: { $0.id == folder.id }) ?? folder
    }

    // MARK: Shared Spaces — Create, Pull & Push

    @discardableResult
    func shareFolderAsSpace(
        folderId: String,
        spaceName: String? = nil,
        visibility: SharedSpaceVisibility = .private,
        language: AppLanguage? = nil
    ) async throws -> LibraryFolder {
        flushPendingSaves()
        guard let folderIdx = index.folders.firstIndex(where: { $0.id == folderId }) else {
            throw SharedSpaceError.notFound("Folder not found.")
        }
        let trimmedName = spaceName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedName = trimmedName.isEmpty ? index.folders[folderIdx].name : trimmedName
        let resolvedLanguage = language ?? ClarityL10n.shared.language

        activeSyncingFolderIds.insert(folderId)
        defer { activeSyncingFolderIds.remove(folderId) }

        let folderNotes = index.notes
            .filter { $0.folderId == folderId }
            .sorted { $0.order < $1.order }
        let payloadNotes: [(id: String, title: String, content: String)] = folderNotes.map {
            ($0.id, $0.title, contentForNote(id: $0.id))
        }

        let result = try await spaceSyncEngine.createSpace(
            name: resolvedName,
            visibility: visibility,
            language: resolvedLanguage,
            initialNotes: payloadNotes
        )

        if index.folders[folderIdx].name != resolvedName {
            _ = renameFolder(folderId, to: resolvedName)
        }
        guard let updatedFolderIdx = index.folders.firstIndex(where: { $0.id == folderId }) else {
            throw SharedSpaceError.notFound("Folder not found.")
        }

        index.folders[updatedFolderIdx].sharedSpace = result.config
        index.folders[updatedFolderIdx].sharedSpace?.cachedCollaboratorCount = 1
        if let account = githubAccount {
            let selfAvatar = SpaceEditorAvatar(
                login: account.login,
                name: account.displayLabel,
                avatarURL: account.avatarURL,
                lastEditedAt: Date()
            )
            index.folders[updatedFolderIdx].sharedSpace?.cachedRecentEditors = [selfAvatar]
            index.folders[updatedFolderIdx].sharedSpace?.recentEditorsCommitSha = result.config.lastSyncedCommitSha
            folderEditorAvatars[folderId] = [selfAvatar]
        }
        for (noteId, remote) in result.noteRemotesByNoteId {
            if let noteIdx = index.notes.firstIndex(where: { $0.id == noteId }) {
                var enriched = remote
                enriched.lastSeenBlobSha = remote.baseBlobSha
                enriched.lastEditedBySelf = true
                enriched.lastEditedByLogin = githubAccount?.login
                enriched.lastEditedByName = githubAccount?.displayLabel
                enriched.lastEditedByAvatarURL = githubAccount?.avatarURL
                enriched.lastEditedAt = remote.lastSyncedAt ?? Date()
                index.notes[noteIdx].remote = enriched
            }
        }
        cachedSpaceSystemFiles[folderId] = result.scaffoldFiles.filter {
            SharedSpacesConstants.systemPaths.contains($0.key) || $0.key.hasPrefix(SharedSpacesConstants.metadataPrefix)
        }
        hasShownFirstShareNotice = true
        hasSeenShareCoachMark = true
        if activeCoachMark == .shareButton {
            activeCoachMark = nil
        }
        clearSpaceErrorPresentation(forFolderId: folderId)
        saveIndexAtomically()

        // Materialize on disk if a parent directory bookmark already exists (or UI triggers chooser)
        _ = materializeSpaceToDisk(folderId: folderId, promptIfNeeded: false)
        return index.folders[updatedFolderIdx]
    }

    func pullSpace(folderId: String) async throws {
        guard let folderIdx = index.folders.firstIndex(where: { $0.id == folderId }),
              var config = index.folders[folderIdx].sharedSpace else {
            return
        }

        activeSyncingFolderIds.insert(folderId)
        config.status = .syncing
        index.folders[folderIdx].sharedSpace = config
        defer { activeSyncingFolderIds.remove(folderId) }

        let localNoteInputs = buildSyncNoteInputs(forFolderId: folderId)

        do {
            let outcome = try await spaceSyncEngine.pullSpace(
                config: config,
                localNotes: localNoteInputs,
                readLocalContent: { [weak self] id in self?.contentForNote(id: id) ?? "" }
            )

            switch outcome {
            case .upToDate(let etag):
                if let idx = index.folders.firstIndex(where: { $0.id == folderId }),
                   var current = index.folders[idx].sharedSpace {
                    current.etag = etag ?? current.etag
                    current.lastSyncedAt = Date()
                    current.status = hasUnresolvedConflicts(inFolderId: folderId) ? .attention : .synced
                    current.lastErrorMessage = nil
                    index.folders[idx].sharedSpace = current
                    clearSpaceErrorPresentation(forFolderId: folderId)
                    saveIndexAtomically()
                }

            case .apply(let plan):
                applyPullPlan(plan, toFolderId: folderId)
            }
            lastSpaceErrorMessage = nil
            clearSpaceErrorPresentation(forFolderId: folderId)
        } catch {
            updateSpaceStatusAfterError(error, forFolderId: folderId)
            throw error
        }
    }

    func pushSpace(folderId: String, commitMessageOverride: String? = nil) async throws {
        flushPendingSaves()
        spacePushTasks.removeValue(forKey: folderId)?.cancel()

        guard let folderIdx = index.folders.firstIndex(where: { $0.id == folderId }),
              let initialSpace = index.folders[folderIdx].sharedSpace else {
            return
        }
        guard initialSpace.role.canEditDirectly else { return }

        activeSyncingFolderIds.insert(folderId)
        index.folders[folderIdx].sharedSpace?.status = .syncing
        defer { activeSyncingFolderIds.remove(folderId) }

        for attempt in 1...SharedSpacesConstants.maxPushRetryAttempts {
            guard let curIdx = index.folders.firstIndex(where: { $0.id == folderId }),
                  let curConfig = index.folders[curIdx].sharedSpace else {
                return
            }
            let spaceName = index.folders[curIdx].name
            let noteInputs = buildSyncNoteInputs(forFolderId: folderId)
            let deletedPaths = Array(pendingDeletedRemotePaths[folderId] ?? [])

            do {
                let outcome = try await spaceSyncEngine.pushSpace(
                    config: curConfig,
                    spaceName: spaceName,
                    localNotes: noteInputs,
                    deletedPaths: deletedPaths,
                    readLocalContent: { [weak self] id in self?.contentForNote(id: id) ?? "" },
                    commitMessageOverride: commitMessageOverride
                )

                switch outcome {
                case .nothingToPush:
                    index.folders[curIdx].sharedSpace?.status = hasUnresolvedConflicts(inFolderId: folderId) ? .attention : .synced
                    index.folders[curIdx].sharedSpace?.lastErrorMessage = nil
                    saveIndexAtomically()
                    return

                case .pushed(let commitSha, let updatedShas, let pushedAt):
                    index.folders[curIdx].sharedSpace?.lastSyncedCommitSha = commitSha
                    index.folders[curIdx].sharedSpace?.lastSyncedAt = pushedAt
                    index.folders[curIdx].sharedSpace?.etag = nil
                    index.folders[curIdx].sharedSpace?.status = hasUnresolvedConflicts(inFolderId: folderId) ? .attention : .synced
                    index.folders[curIdx].sharedSpace?.lastErrorMessage = nil
                    pendingDeletedRemotePaths[folderId] = []

                    for noteIdx in index.notes.indices where index.notes[noteIdx].folderId == folderId {
                        if let remotePath = index.notes[noteIdx].remote?.path,
                           let newBlobSha = updatedShas[remotePath] {
                            index.notes[noteIdx].remote?.baseBlobSha = newBlobSha
                            index.notes[noteIdx].remote?.lastSeenBlobSha = newBlobSha
                            index.notes[noteIdx].remote?.lastSyncedAt = pushedAt
                            index.notes[noteIdx].remote?.localOnlyEdit = false
                            index.notes[noteIdx].remote?.lastEditedBySelf = true
                            index.notes[noteIdx].remote?.lastEditedByLogin = githubAccount?.login
                            index.notes[noteIdx].remote?.lastEditedByName = githubAccount?.displayLabel ?? githubAccount?.login
                            index.notes[noteIdx].remote?.lastEditedByAvatarURL = githubAccount?.avatarURL
                            index.notes[noteIdx].remote?.lastEditedAt = pushedAt
                            index.notes[noteIdx].remote?.pendingSuggestionSentAt = nil
                        }
                    }
                    if let account = githubAccount {
                        var editors = folderEditorAvatars[folderId] ?? index.folders[curIdx].sharedSpace?.cachedRecentEditors ?? []
                        editors.removeAll { ($0.login ?? $0.name).caseInsensitiveCompare(account.login) == .orderedSame }
                        editors.insert(
                            SpaceEditorAvatar(
                                login: account.login,
                                name: account.displayLabel,
                                avatarURL: account.avatarURL,
                                lastEditedAt: pushedAt
                            ),
                            at: 0
                        )
                        folderEditorAvatars[folderId] = editors
                        index.folders[curIdx].sharedSpace?.cachedRecentEditors = editors
                        index.folders[curIdx].sharedSpace?.recentEditorsCommitSha = commitSha
                    }
                    pruneUnusedBaseCacheEntries()
                    clearSpaceErrorPresentation(forFolderId: folderId)
                    saveIndexAtomically()
                    lastSpaceErrorMessage = nil
                    return

                case .needsPullAndRetry:
                    if attempt < SharedSpacesConstants.maxPushRetryAttempts {
                        try await pullSpace(folderId: folderId)
                        continue
                    } else {
                        let noteTitle = pushFailureNoteTitle(forFolderId: folderId)
                        let pushFailureErr = SharedSpaceError.pushFailedAfterRetries(
                            noteTitle: noteTitle,
                            technicalDetails: SharedSpaceError.nonFastForward.localizedDescription(for: ClarityL10n.shared.language)
                        )
                        updateSpaceStatusAfterError(pushFailureErr, forFolderId: folderId, activeNoteTitleOverride: noteTitle)
                        throw SharedSpaceError.nonFastForward
                    }
                }
            } catch {
                updateSpaceStatusAfterError(error, forFolderId: folderId)
                throw error
            }
        }
    }

    func syncSpace(folderId: String) async throws {
        try await pullSpace(folderId: folderId)
        if let space = sharedSpace(forFolderId: folderId), space.role.canEditDirectly {
            try await pushSpace(folderId: folderId)
        }
    }

    func syncAllSharedSpaces() async {
        guard SharedSpacesFeatureGate.isActive else { return }
        let ids = sharedFolders.map(\.id)
        for fid in ids {
            try? await syncSpace(folderId: fid)
        }
    }

    func flushSharedSpacesOnBackground() {
        guard SharedSpacesFeatureGate.isActive else { return }
        let pendingFolderIds = Array(spacePushTasks.keys)
        for fid in pendingFolderIds {
            triggerScheduledPushImmediatelyIfNeeded(forFolderId: fid)
        }
    }

    func handleAppBecameActive() {
        guard SharedSpacesFeatureGate.isActive else { return }
        Task {
            await refreshGitHubAccountIfSignedIn()
            if isSignedInToGitHub {
                _ = await refreshMyPendingInvitations(autoAcceptRequested: true)
            }
            if let fid = activeFolder?.id, sharedSpace(forFolderId: fid) != nil {
                rescanExternalChanges(forFolderId: fid)
                try? await pullSpace(folderId: fid)
            }
        }
    }

    func startSharedSpacePollingIfNeeded() {
        guard SharedSpacesFeatureGate.isActive, spacePollTask == nil else { return }
        spacePollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: Self.spacePollIntervalNanoseconds)
                guard !Task.isCancelled, let self else { break }
                if SharedSpacesFeatureGate.isActive,
                   let fid = self.activeFolder?.id,
                   self.sharedSpace(forFolderId: fid) != nil {
                    try? await self.pullSpace(folderId: fid)
                }
            }
        }
    }

    func stopSharedSpacePolling() {
        spacePollTask?.cancel()
        spacePollTask = nil
    }

    func updateSpaceVisibility(folderId: String, visibility: SharedSpaceVisibility) async throws {
        guard let idx = index.folders.firstIndex(where: { $0.id == folderId }),
              let space = index.folders[idx].sharedSpace else {
            return
        }
        guard space.role == .owner else {
            throw SharedSpaceError.forbidden("Only the owner can change folder access.")
        }
        let updated = try await spaceSyncEngine.client.updateRepositoryVisibility(
            owner: space.owner,
            repo: space.repo,
            isPrivate: visibility == .private
        )
        index.folders[idx].sharedSpace?.visibility = updated.isPrivate ? .private : .public
        saveIndexAtomically()
    }

    // MARK: Shared Spaces — Leave, Stop Sharing & Local Copy (§4.5, §5.9, §8)

    /// Removes a shared folder from this device without deleting anything remotely on GitHub (§5.9).
    /// For non-owner members, optionally attempts best-effort self-removal from collaborators when signed in.
    /// Never calls a repository delete endpoint.
    @discardableResult
    func leaveSharedFolder(folderId: String, removeSelfFromCollaborators: Bool = true) async throws -> Bool {
        guard let initialIdx = index.folders.firstIndex(where: { $0.id == folderId }),
              let space = index.folders[initialIdx].sharedSpace else {
            return false
        }

        // Best-effort self-removal from collaborators (never for the owner, never deletes the repo).
        if removeSelfFromCollaborators,
           SharedSpacesFeatureGate.isActive,
           spaceSyncEngine.auth.isSignedIn,
           space.role != .owner {
            var login = githubAccount?.login
            if login == nil {
                login = try? await spaceSyncEngine.client.fetchAuthenticatedUser().login
            }
            if let login,
               !login.isEmpty,
               login.caseInsensitiveCompare(space.owner) != .orderedSame,
               (space.role == .editor || space.role == .reader) {
                try? await spaceSyncEngine.client.removeCollaborator(
                    owner: space.owner,
                    repo: space.repo,
                    username: login
                )
            }
        }

        // Re-lookup folder index after the await in case workspace mutated concurrently.
        guard let folderIdx = index.folders.firstIndex(where: { $0.id == folderId }),
              index.folders[folderIdx].isSharedSpace else {
            return false
        }

        flushPendingSaves()

        // Ensure at least one local folder remains even in a synthetic workspace.
        if index.folders.count <= 1 {
            _ = createFolder(name: Self.defaultProtectedFolderName)
        }
        guard let resolvedIdx = index.folders.firstIndex(where: { $0.id == folderId }) else {
            return false
        }

        let folder = index.folders[resolvedIdx]
        let removedNotes = index.notes.filter { $0.folderId == folderId }
        for note in removedNotes {
            evictCache(for: note.id)
            dirtyContents.removeValue(forKey: note.id)
            pendingContributorNoteIds.remove(note.id)
            if !note.isExternalFile && !note.needsSaveLocation {
                try? FileManager.default.removeItem(at: noteFileURL(for: note))
            }
        }
        let dirURL = folderDirectoryURL(for: folder)
        if let leftovers = try? FileManager.default.contentsOfDirectory(atPath: dirURL.path), leftovers.isEmpty {
            try? FileManager.default.removeItem(at: dirURL)
        }

        let wasActiveFolder = (index.activeFolderId == folderId)
        let wasActiveNoteRemoved = index.activeNoteId.map { activeId in
            removedNotes.contains(where: { $0.id == activeId })
        } ?? false

        index.notes.removeAll { $0.folderId == folderId }
        index.folders.remove(at: resolvedIdx)
        reindexFolders()

        if wasActiveFolder {
            let nextFolder = index.folders[min(resolvedIdx, max(0, index.folders.count - 1))]
            index.activeFolderId = nextFolder.id
            if let nextNote = index.notes
                .filter({ $0.folderId == nextFolder.id })
                .sorted(by: { $0.order < $1.order })
                .first {
                selectionSequence += 1
                index.activeNoteId = nextNote.id
                let loaded = readNoteContentSynchronously(id: nextNote.id)
                activeContent = loaded
                cacheContent(loaded, for: nextNote.id)
            } else if wasActiveNoteRemoved || activeNote == nil {
                selectMostRecentlyUpdatedNote(preservingSelectedFolder: true)
            }
        } else if wasActiveNoteRemoved || activeNote == nil {
            selectMostRecentlyUpdatedNote(preservingSelectedFolder: index.ui.sidebarView == .folder)
        }

        stopWatcher(forFolderId: folderId)
        spacePushTasks.removeValue(forKey: folderId)?.cancel()
        pendingDeletedRemotePaths.removeValue(forKey: folderId)
        spaceExternalChanges.removeValue(forKey: folderId)
        spaceSuggestions.removeValue(forKey: folderId)
        spaceCollaborators.removeValue(forKey: folderId)
        cachedSpaceSystemFiles.removeValue(forKey: folderId)
        clearSpaceErrorPresentation(forFolderId: folderId)
        pruneUnusedBaseCacheEntries()
        saveState = .idle
        saveIndexAtomically()
        return true
    }

    /// Owner action (§5.9): sets the folder private, removes all collaborators, and cancels all
    /// pending invitations. Notes stay in the owner's GitHub account and on this device.
    /// Never calls a repository delete endpoint.
    @discardableResult
    func stopSharingFolder(folderId: String, detachLocalCopy: Bool = false) async throws -> Bool {
        guard let idx = index.folders.firstIndex(where: { $0.id == folderId }),
              let space = index.folders[idx].sharedSpace else {
            return false
        }
        guard space.role == .owner else {
            throw SharedSpaceError.forbidden("Only the owner can stop sharing this folder.")
        }

        if space.visibility != .private {
            let updated = try await spaceSyncEngine.client.updateRepositoryVisibility(
                owner: space.owner,
                repo: space.repo,
                isPrivate: true
            )
            if let curIdx = index.folders.firstIndex(where: { $0.id == folderId }) {
                index.folders[curIdx].sharedSpace?.visibility = updated.isPrivate ? .private : .public
            }
        }

        let people = try await spaceSyncEngine.listPeople(config: space)
        for person in people {
            let isOwner = person.role == .owner
                || (!person.isPendingInvitation && person.login.caseInsensitiveCompare(space.owner) == .orderedSame)
            guard !isOwner else { continue }
            try await spaceSyncEngine.removePerson(config: space, collaborator: person)
        }

        let remainingOwners = people.filter {
            !$0.isPendingInvitation && ($0.role == .owner || $0.login.caseInsensitiveCompare(space.owner) == .orderedSame)
        }
        spaceCollaborators[folderId] = remainingOwners

        if detachLocalCopy {
            _ = keepSharedFolderAsLocalCopy(folderId: folderId)
        } else {
            if let curIdx = index.folders.firstIndex(where: { $0.id == folderId }) {
                index.folders[curIdx].sharedSpace?.visibility = .private
                index.folders[curIdx].sharedSpace?.lastErrorMessage = nil
            }
            saveIndexAtomically()
        }
        return true
    }

    /// Converts a shared folder into a normal local folder on this device (§8 "Keep as my folder").
    /// Keeps all notes intact locally and performs zero network calls.
    @discardableResult
    func keepSharedFolderAsLocalCopy(folderId: String) -> Bool {
        guard let folderIdx = index.folders.firstIndex(where: { $0.id == folderId }),
              index.folders[folderIdx].sharedSpace != nil else {
            return false
        }

        flushPendingSaves()
        stopWatcher(forFolderId: folderId)
        spacePushTasks.removeValue(forKey: folderId)?.cancel()
        pendingDeletedRemotePaths.removeValue(forKey: folderId)
        spaceExternalChanges.removeValue(forKey: folderId)
        spaceSuggestions.removeValue(forKey: folderId)
        spaceCollaborators.removeValue(forKey: folderId)
        cachedSpaceSystemFiles.removeValue(forKey: folderId)
        clearSpaceErrorPresentation(forFolderId: folderId)

        index.folders[folderIdx].sharedSpace = nil
        index.folders[folderIdx].updatedAt = Date()

        for noteIdx in index.notes.indices where index.notes[noteIdx].folderId == folderId {
            index.notes[noteIdx].remote = nil
            pendingContributorNoteIds.remove(index.notes[noteIdx].id)
        }

        pruneUnusedBaseCacheEntries()
        saveIndexAtomically()
        return true
    }

    /// Creates (or re-opens) the built-in Getting Started guide note (§4.6, §7.4) in a local folder
    /// and opens it in Reader mode. Never auto-inserted on boot; created strictly on demand.
    @discardableResult
    func openGettingStartedGuide(language: AppLanguage? = nil) -> LibraryNote {
        let lang = language ?? ClarityL10n.shared.language
        let guide = SpaceTemplates.gettingStartedGuideMarkdown(language: lang)
        let allGuideTitles = Set(AppLanguage.allCases.map {
            SpaceTemplates.gettingStartedGuideMarkdown(language: $0).title.lowercased()
        })
        let localFolderIds = Set(localFolders.map(\.id))

        if let existing = index.notes.first(where: {
            localFolderIds.contains($0.folderId) && allGuideTitles.contains($0.title.lowercased())
        }) {
            if existing.title != guide.title {
                _ = renameNote(existing.id, to: guide.title)
            }
            if contentForNote(id: existing.id) != guide.content {
                replaceNoteContentThroughStore(noteId: existing.id, newContent: guide.content)
            }
            index.ui.sidebarView = .folder
            index.activeFolderId = existing.folderId
            selectNote(existing.id)
            setEditorLayout(.readerOnly)
            saveIndexAtomically()
            return index.notes.first(where: { $0.id == existing.id }) ?? existing
        }

        let targetFolderId = index.folders.first(where: { $0.name == Self.defaultProtectedFolderName && !$0.isSharedSpace })?.id
            ?? localFolders.first?.id
            ?? createFolder(name: Self.defaultProtectedFolderName).id

        let created = createNote(
            in: targetFolderId,
            title: guide.title,
            content: guide.content,
            kind: .markdownFile,
            titleManual: true,
            select: true,
            promptForSaveOnLeave: false
        )
        index.ui.sidebarView = .folder
        index.activeFolderId = targetFolderId
        setEditorLayout(.readerOnly)
        saveIndexAtomically()
        return created
    }

    // MARK: Shared Spaces — Conflict Resolution (§6.4)

    func resolveConflict(noteId: String, resolution: SpaceConflictResolution) async throws {
        guard let pair = conflictPair(forNoteId: noteId) else { return }
        suppressSpacePushScheduling = true
        defer { suppressSpacePushScheduling = false }

        switch resolution {
        case .keepTheirs:
            if let remoteIdx = index.notes.firstIndex(where: { $0.id == pair.remoteNoteId }) {
                index.notes[remoteIdx].remote?.conflictPartnerNoteId = nil
            }
            removeNoteSilently(id: pair.localCopyNoteId)
            selectNote(pair.remoteNoteId)
            if let folderIdx = index.folders.firstIndex(where: { $0.id == pair.folderId }),
               !hasUnresolvedConflicts(inFolderId: pair.folderId) {
                index.folders[folderIdx].sharedSpace?.status = .synced
            }
            saveIndexAtomically()

        case .keepMine:
            replaceNoteContentThroughStore(noteId: pair.remoteNoteId, newContent: pair.localContent)
            if let remoteIdx = index.notes.firstIndex(where: { $0.id == pair.remoteNoteId }) {
                index.notes[remoteIdx].remote?.conflictPartnerNoteId = nil
            }
            removeNoteSilently(id: pair.localCopyNoteId)
            selectNote(pair.remoteNoteId)
            saveIndexAtomically()
            if sharedSpace(forFolderId: pair.folderId)?.role.canEditDirectly == true {
                try await pushSpace(folderId: pair.folderId)
            }

        case .keepBoth:
            if let remoteIdx = index.notes.firstIndex(where: { $0.id == pair.remoteNoteId }) {
                index.notes[remoteIdx].remote?.conflictPartnerNoteId = nil
            }
            if let localIdx = index.notes.firstIndex(where: { $0.id == pair.localCopyNoteId }) {
                index.notes[localIdx].remote?.conflictPartnerNoteId = nil
                index.notes[localIdx].remote?.isConflictLocalCopy = false
                index.notes[localIdx].remote?.baseBlobSha = nil
            }
            saveIndexAtomically()
            if sharedSpace(forFolderId: pair.folderId)?.role.canEditDirectly == true {
                try await pushSpace(folderId: pair.folderId)
            }
        }
    }

    // MARK: Shared Spaces — §6.5 On-Disk Materialization & External Changes

    @discardableResult
    func chooseSpacesParentFolder() -> URL? {
        guard let parent = spaceSyncEngine.diskManager.chooseSpacesParentDirectory() else { return nil }
        for folder in sharedFolders {
            if folderErrorPresentations[folder.id]?.primaryAction == .chooseStorageFolder {
                clearSpaceErrorPresentation(forFolderId: folder.id)
            }
            _ = materializeSpaceToDisk(folderId: folder.id, promptIfNeeded: false)
        }
        if activeSpaceErrorPresentation?.primaryAction == .chooseStorageFolder {
            activeSpaceErrorPresentation = nil
        }
        return parent
    }

    @discardableResult
    func materializeSpaceToDisk(folderId: String, promptIfNeeded: Bool = false) -> URL? {
        guard let folderIdx = index.folders.firstIndex(where: { $0.id == folderId }),
              let space = index.folders[folderIdx].sharedSpace else {
            return nil
        }

        let parentURL: URL?
        if let existing = spaceSyncEngine.diskManager.resolveSpacesParentDirectory() {
            parentURL = existing
        } else if promptIfNeeded {
            parentURL = spaceSyncEngine.diskManager.chooseSpacesParentDirectory()
        } else {
            parentURL = nil
        }
        guard let parentURL else { return nil }

        let folderName = index.folders[folderIdx].name
        var files = cachedSpaceSystemFiles[folderId] ?? [:]
        let lang = SpaceTemplates.resolveLanguage(space.language)
        var indexNotes: [SpaceIndexNoteEntry] = []

        for note in index.notes where note.folderId == folderId && !note.isConflictLocalCopy {
            let remotePath = note.remote?.path ?? SpacePathValidator.slugifyNoteFilename(note.title)
            let content = contentForNote(id: note.id)
            files[remotePath] = content
            indexNotes.append(SpaceIndexNoteEntry(path: remotePath, title: note.title, content: content))
        }

        if files["README.md"] == nil || files["AGENTS.md"] == nil || files[".claritypad/space.json"] == nil {
            let defaults = SpaceTemplates.initialSpaceFiles(
                name: folderName,
                owner: space.owner,
                repo: space.repo,
                language: lang,
                notes: indexNotes
            )
            for (k, v) in defaults where files[k] == nil {
                files[k] = v
            }
        }
        files["INDEX.md"] = SpaceTemplates.indexMarkdown(spaceName: folderName, language: lang, notes: indexNotes)

        var materializedDir: URL?
        writeMaterializedMutation(folderId: folderId) {
            materializedDir = try? spaceSyncEngine.diskManager.materializeFiles(files, spaceName: folderName, parentURL: parentURL)
        }
        guard let dir = materializedDir else { return nil }

        index.folders[folderIdx].sharedSpace?.localMaterializedPath = dir.path
        saveIndexAtomically()
        startWatcher(forFolderId: folderId, directoryURL: dir)
        return dir
    }

    func rescanExternalChanges(forFolderId folderId: String) {
        guard !selfWritingMaterializedFolderIds.contains(folderId),
              let dir = materializedDirectoryURL(forFolderId: folderId),
              FileManager.default.fileExists(atPath: dir.path) else {
            return
        }
        var knownByPath: [String: String] = [:]
        for note in index.notes where note.folderId == folderId && !note.isConflictLocalCopy {
            if let path = note.remote?.path {
                knownByPath[path] = contentForNote(id: note.id)
            }
        }
        let detected = spaceSyncEngine.diskManager.scanExternalChanges(
            in: dir,
            folderId: folderId,
            knownNotesByPath: knownByPath
        )
        if detected.isEmpty {
            spaceExternalChanges.removeValue(forKey: folderId)
        } else {
            spaceExternalChanges[folderId] = detected
        }
    }

    func applyAndSyncExternalChanges(
        folderId: String,
        selectedPaths: Set<String>? = nil
    ) async throws {
        let pending = spaceExternalChanges[folderId] ?? []
        let chosen = selectedPaths.map { set in pending.filter { set.contains($0.relativePath) } } ?? pending
        guard !chosen.isEmpty else { return }

        suppressSpacePushScheduling = true
        for change in chosen {
            switch change.kind {
            case .added:
                let parsed = SpaceFrontmatterDocument.parse(change.newContent)
                let fallbackTitle = URL(fileURLWithPath: change.relativePath).deletingPathExtension().lastPathComponent
                let title = parsed.title ?? NoteTextUtilities.extractTitleFromFirstLine(change.newContent).nilIfEmpty ?? fallbackTitle
                let created = createNote(
                    in: folderId,
                    title: title,
                    content: change.newContent,
                    kind: .markdownFile,
                    sourceFileName: URL(fileURLWithPath: change.relativePath).lastPathComponent,
                    titleManual: true,
                    select: false,
                    promptForSaveOnLeave: false
                )
                if let idx = index.notes.firstIndex(where: { $0.id == created.id }) {
                    index.notes[idx].remote = SharedNoteRemote(path: change.relativePath, baseBlobSha: nil, lastSyncedAt: nil)
                }

            case .modified:
                if let existing = index.notes.first(where: { $0.folderId == folderId && $0.remote?.path == change.relativePath }) {
                    replaceNoteContentThroughStore(noteId: existing.id, newContent: change.newContent)
                }

            case .deleted:
                if let existing = index.notes.first(where: { $0.folderId == folderId && $0.remote?.path == change.relativePath }) {
                    if existing.remote?.baseBlobSha != nil {
                        pendingDeletedRemotePaths[folderId, default: []].insert(change.relativePath)
                    }
                    removeNoteSilently(id: existing.id)
                }
            }
        }
        suppressSpacePushScheduling = false
        saveIndexAtomically()

        let appliedPaths = Set(chosen.map(\.relativePath))
        let remaining = pending.filter { !appliedPaths.contains($0.relativePath) }
        if remaining.isEmpty {
            spaceExternalChanges.removeValue(forKey: folderId)
        } else {
            spaceExternalChanges[folderId] = remaining
        }

        if sharedSpace(forFolderId: folderId)?.role.canEditDirectly == true {
            try await pushSpace(folderId: folderId)
        }
    }

    func dismissExternalChanges(folderId: String) {
        spaceExternalChanges.removeValue(forKey: folderId)
    }

    func revealSharedSpaceInFinder(folderId: String) {
        guard let dir = materializeSpaceToDisk(folderId: folderId, promptIfNeeded: true) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([dir])
    }

    // MARK: Shared Spaces — Version History & Restore

    func fetchNoteHistory(noteId: String, limit: Int = 30) async throws -> [SpaceCommit] {
        guard let note = index.notes.first(where: { $0.id == noteId }),
              let path = note.remote?.path,
              let space = sharedSpace(forFolderId: note.folderId) else {
            return []
        }
        return try await spaceSyncEngine.fetchHistory(config: space, path: path, limit: limit)
    }

    func fetchNoteVersion(noteId: String, commitSha: String) async throws -> String {
        guard let note = index.notes.first(where: { $0.id == noteId }),
              let path = note.remote?.path,
              let space = sharedSpace(forFolderId: note.folderId) else {
            throw SharedSpaceError.notFound("Note is not part of a shared folder.")
        }
        return try await spaceSyncEngine.fetchVersionContent(config: space, path: path, commitSha: commitSha)
    }

    func restoreNoteVersion(noteId: String, commitSha: String) async throws {
        guard let note = index.notes.first(where: { $0.id == noteId }),
              let space = sharedSpace(forFolderId: note.folderId) else {
            throw SharedSpaceError.notFound("Note is not part of a shared folder.")
        }
        let restoredText = try await fetchNoteVersion(noteId: noteId, commitSha: commitSha)
        suppressSpacePushScheduling = true
        replaceNoteContentThroughStore(noteId: noteId, newContent: restoredText)
        suppressSpacePushScheduling = false

        if let dir = materializedDirectoryURL(forFolderId: note.folderId),
           let remotePath = note.remote?.path {
            writeMaterializedMutation(folderId: note.folderId) {
                spaceSyncEngine.diskManager.writeSingleMaterializedFile(relativePath: remotePath, content: restoredText, in: dir)
            }
        }

        if space.role.canEditDirectly {
            try await pushSpace(
                folderId: note.folderId,
                commitMessageOverride: SpaceSyncEngine.autoCommitMessage(for: .restore(title: note.title))
            )
        }
    }

    // MARK: Shared Spaces — Phase 3 People, Lookups & Suggestions

    func lookupGitHubUser(username: String) async throws -> GitHubUserProfile? {
        guard SharedSpacesFeatureGate.isActive else { return nil }
        return try await spaceSyncEngine.client.fetchUserProfile(username: username)
    }

    func lookupGitHubUserByEmail(_ email: String) async throws -> SpaceEmailLookupResult {
        guard SharedSpacesFeatureGate.isActive else {
            return .noUniqueMatch(email: email)
        }
        return try await spaceSyncEngine.client.searchUserByEmail(email)
    }

    func localizedShareInviteMessage(folderId: String, language: AppLanguage? = nil) -> String? {
        guard let folder = index.folders.first(where: { $0.id == folderId }),
              let space = folder.sharedSpace else {
            return nil
        }
        return SpaceTemplates.localizedShareInviteMessage(
            folderName: folder.name,
            url: space.webShareURLString,
            language: language ?? ClarityL10n.shared.language
        )
    }

    @discardableResult
    func refreshSpacePeople(folderId: String) async throws -> [SpaceCollaborator] {
        guard let space = sharedSpace(forFolderId: folderId) else { return [] }
        let people = try await spaceSyncEngine.listPeople(config: space)
        spaceCollaborators[folderId] = people
        if let idx = index.folders.firstIndex(where: { $0.id == folderId }) {
            index.folders[idx].sharedSpace?.cachedCollaboratorCount = people.count
            saveIndexAtomically()
        }
        return people
    }

    func inviteCollaborator(folderId: String, username: String) async throws {
        guard let space = sharedSpace(forFolderId: folderId) else { return }
        do {
            try await spaceSyncEngine.invitePerson(config: space, username: username)
            clearSpaceErrorPresentation(forFolderId: folderId)
            _ = try? await refreshSpacePeople(folderId: folderId)
        } catch {
            presentSpaceError(error, forFolderId: folderId)
            throw error
        }
    }

    func removeCollaborator(folderId: String, collaborator: SpaceCollaborator) async throws {
        guard let space = sharedSpace(forFolderId: folderId) else { return }
        try await spaceSyncEngine.removePerson(config: space, collaborator: collaborator)
        _ = try? await refreshSpacePeople(folderId: folderId)
    }

    func submitSuggestion(forNoteId noteId: String, message: String) async throws -> SpaceSuggestion {
        flushPendingSaves()
        guard let noteIdx = index.notes.firstIndex(where: { $0.id == noteId }),
              let space = sharedSpace(forFolderId: index.notes[noteIdx].folderId) else {
            throw SharedSpaceError.notFound("Note is not part of a shared folder.")
        }
        let note = index.notes[noteIdx]
        let path: String
        if let existingPath = note.remote?.path {
            path = existingPath
        } else {
            let generated = uniqueRemotePath(inFolderId: note.folderId, title: note.title, excludingNoteId: noteId)
            index.notes[noteIdx].remote = SharedNoteRemote(path: generated)
            path = generated
        }
        if githubAccount == nil {
            await refreshGitHubAccountIfSignedIn()
        }
        let login = githubAccount?.login ?? "contributor"
        let content = contentForNote(id: noteId)
        let suggestion = try await spaceSyncEngine.submitSuggestion(
            config: space,
            noteTitle: note.title,
            notePath: path,
            newContent: content,
            message: message,
            currentUserLogin: login,
            useSameRepositoryBranch: space.role.canEditDirectly
        )
        pendingContributorNoteIds.remove(noteId)
        if let refreshedIdx = index.notes.firstIndex(where: { $0.id == noteId }) {
            index.notes[refreshedIdx].remote?.pendingSuggestionSentAt = Date()
            saveIndexAtomically()
        }
        return suggestion
    }

    @discardableResult
    func refreshSpaceSuggestions(folderId: String) async throws -> [SpaceSuggestion] {
        guard let space = sharedSpace(forFolderId: folderId) else { return [] }
        let remoteSuggestions = try await spaceSyncEngine.listSuggestions(config: space)
        let offlineSuggestions = (spaceSuggestions[folderId] ?? []).filter(\.isOfflineFile)
        let combined = offlineSuggestions + remoteSuggestions
        spaceSuggestions[folderId] = combined
        return combined
    }

    func loadSuggestionFiles(
        folderId: String,
        suggestion: SpaceSuggestion
    ) async throws -> [SpaceSuggestionFile] {
        guard let space = sharedSpace(forFolderId: folderId) else { return suggestion.files }
        return try await spaceSyncEngine.loadSuggestionFiles(config: space, suggestion: suggestion)
    }

    func acceptSuggestion(
        folderId: String,
        suggestion: SpaceSuggestion,
        asSeparateNote: Bool = false
    ) async throws {
        guard let space = sharedSpace(forFolderId: folderId) else { return }

        if suggestion.isOfflineFile || asSeparateNote {
            let files = suggestion.files.isEmpty
                ? try await spaceSyncEngine.loadSuggestionFiles(config: space, suggestion: suggestion)
                : suggestion.files

            suppressSpacePushScheduling = true
            for file in files {
                if asSeparateNote {
                    let parsed = SpaceFrontmatterDocument.parse(file.proposedContent)
                    let baseTitle = parsed.title ?? URL(fileURLWithPath: file.path).deletingPathExtension().lastPathComponent
                    let sepTitle = "\(baseTitle) (suggestion by \(suggestion.authorLogin))"
                    let sepPath = uniqueRemotePath(inFolderId: folderId, title: sepTitle)
                    let created = createNote(
                        in: folderId,
                        title: sepTitle,
                        content: file.proposedContent,
                        kind: .markdownFile,
                        titleManual: true,
                        select: false
                    )
                    if let idx = index.notes.firstIndex(where: { $0.id == created.id }) {
                        index.notes[idx].remote = SharedNoteRemote(path: sepPath, baseBlobSha: nil, lastSyncedAt: nil)
                    }
                } else if let existing = index.notes.first(where: { $0.folderId == folderId && $0.remote?.path == file.path }) {
                    replaceNoteContentThroughStore(noteId: existing.id, newContent: file.proposedContent)
                } else {
                    let parsed = SpaceFrontmatterDocument.parse(file.proposedContent)
                    let fallback = URL(fileURLWithPath: file.path).deletingPathExtension().lastPathComponent
                    let created = createNote(
                        in: folderId,
                        title: parsed.title ?? fallback,
                        content: file.proposedContent,
                        kind: .markdownFile,
                        titleManual: true,
                        select: false
                    )
                    if let idx = index.notes.firstIndex(where: { $0.id == created.id }) {
                        index.notes[idx].remote = SharedNoteRemote(path: file.path, baseBlobSha: nil, lastSyncedAt: nil)
                    }
                }
            }
            suppressSpacePushScheduling = false
            saveIndexAtomically()

            if !suggestion.isOfflineFile {
                try? await spaceSyncEngine.declineSuggestion(config: space, suggestion: suggestion)
            }
            spaceSuggestions[folderId]?.removeAll { $0.id == suggestion.id }
            if space.role.canEditDirectly {
                try await pushSpace(folderId: folderId)
            }
            return
        }

        try await spaceSyncEngine.acceptSuggestion(config: space, suggestion: suggestion)
        spaceSuggestions[folderId]?.removeAll { $0.id == suggestion.id }
        try await pullSpace(folderId: folderId)
    }

    func declineSuggestion(folderId: String, suggestion: SpaceSuggestion) async throws {
        if !suggestion.isOfflineFile, let space = sharedSpace(forFolderId: folderId) {
            try await spaceSyncEngine.declineSuggestion(config: space, suggestion: suggestion)
        }
        spaceSuggestions[folderId]?.removeAll { $0.id == suggestion.id }
    }

    func exportSuggestionFile(forNoteId noteId: String, message: String) -> (filename: String, content: String)? {
        guard let note = index.notes.first(where: { $0.id == noteId }),
              let path = note.remote?.path,
              let space = sharedSpace(forFolderId: note.folderId) else {
            return nil
        }
        return SpaceSyncEngine.exportSuggestionFile(
            config: space,
            noteTitle: note.title,
            notePath: path,
            content: contentForNote(id: noteId),
            message: message
        )
    }

    @discardableResult
    func importSuggestionFile(url: URL, intoFolderId folderId: String) -> SpaceSuggestion? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url),
              let decoded = MarkdownDocument.decode(data) else {
            return nil
        }
        let normalized = MarkdownDocument.normalizeLineEndings(decoded)
        let parsed = SpaceFrontmatterDocument.parse(normalized)
        guard let target = parsed.suggestionFor else { return nil }
        let parts = target.split(separator: "/", maxSplits: 2).map(String.init)
        let targetPath = parts.count == 3 ? parts[2] : nil
        let baseContent = targetPath.flatMap { path in
            index.notes.first(where: { $0.folderId == folderId && $0.remote?.path == path }).map { contentForNote(id: $0.id) }
        } ?? ""
        guard let suggestion = SpaceSyncEngine.parseSuggestionFile(rawMarkdown: normalized, existingBaseContent: baseContent) else {
            return nil
        }
        spaceSuggestions[folderId, default: []].insert(suggestion, at: 0)
        return suggestion
    }

    // MARK: Shared Spaces — Phase 4 AI Hand-Off

    func buildCopyForAIPack(folderId: String, noteIds: [String]? = nil) -> SpaceAIPack? {
        guard let folder = index.folders.first(where: { $0.id == folderId }),
              let space = folder.sharedSpace else {
            return nil
        }
        let lang = SpaceTemplates.resolveLanguage(space.language)
        let folderNotes = index.notes
            .filter { $0.folderId == folderId && !$0.isConflictLocalCopy }
            .sorted { $0.order < $1.order }

        let selectedNotes: [LibraryNote]
        if let noteIds {
            let allowed = Set(noteIds)
            selectedNotes = folderNotes.filter { allowed.contains($0.id) }
        } else {
            selectedNotes = folderNotes
        }

        let allIndexEntries = folderNotes.map { note in
            SpaceIndexNoteEntry(
                path: note.remote?.path ?? SpacePathValidator.slugifyNoteFilename(note.title),
                title: note.title,
                content: contentForNote(id: note.id)
            )
        }
        let agentsMd = cachedSpaceSystemFiles[folderId]?["AGENTS.md"]
            ?? SpaceTemplates.agentsMarkdown(name: folder.name, language: lang)
        let indexMd = SpaceTemplates.indexMarkdown(spaceName: folder.name, language: lang, notes: allIndexEntries)
        let packedNotes: [(path: String, content: String)] = selectedNotes.map { note in
            let path = note.remote?.path ?? SpacePathValidator.slugifyNoteFilename(note.title)
            return (path: path, content: contentForNote(id: note.id))
        }

        return SpaceSyncEngine.buildCopyForAIPack(
            spaceName: folder.name,
            agentsMd: agentsMd,
            indexMd: indexMd,
            notes: packedNotes
        )
    }

    func promptsForSpace(folderId: String) -> [SpacePromptTemplate] {
        guard let folder = index.folders.first(where: { $0.id == folderId }),
              let space = folder.sharedSpace else {
            return []
        }
        let lang = SpaceTemplates.resolveLanguage(space.language)
        let dir = materializedDirectoryURL(forFolderId: folderId)
        return SpaceSyncEngine.loadPrompts(spaceName: folder.name, language: lang, materializedSpaceDir: dir)
    }

    @discardableResult
    func pasteAIOutputAsNote(_ rawText: String, inFolderId folderId: String? = nil) -> LibraryNote {
        let draft = SpaceSyncEngine.parsePastedAIOutput(rawText)
        let targetFolderId = folderId ?? activeTargetFolderId()
        return createNote(
            in: targetFolderId,
            title: draft.title,
            content: draft.content,
            kind: .markdownFile,
            sourceFileName: draft.suggestedFilename,
            titleManual: true,
            select: true,
            promptForSaveOnLeave: false
        )
    }

    // MARK: Shared Spaces — Internal Helpers

    private func buildSyncNoteInputs(
        forFolderId folderId: String
    ) -> [(id: String, title: String, path: String, baseBlobSha: String?, isConflictLocalCopy: Bool)] {
        index.notes
            .filter { $0.folderId == folderId }
            .map { note in
                let path = note.remote?.path ?? SpacePathValidator.slugifyNoteFilename(note.title)
                return (
                    id: note.id,
                    title: note.title,
                    path: path,
                    baseBlobSha: note.remote?.baseBlobSha,
                    isConflictLocalCopy: note.isConflictLocalCopy
                )
            }
    }

    private func uniqueRemotePath(
        inFolderId folderId: String,
        title: String? = nil,
        preferredPath: String? = nil,
        excludingNoteId: String? = nil
    ) -> String {
        let usedLower = Set(
            index.notes
                .filter { $0.folderId == folderId && $0.id != excludingNoteId }
                .compactMap { $0.remote?.path.lowercased() }
        )
        let rawCandidate = preferredPath ?? SpacePathValidator.slugifyNoteFilename(title ?? NoteTextUtilities.defaultNoteTitle)
        let validation = SpacePathValidator.validateNotePath(rawCandidate)
        let dir = validation.directory ?? ""
        let baseName = validation.basename ?? SpacePathValidator.slugifyNoteFilename(title ?? NoteTextUtilities.defaultNoteTitle)
        let stem = baseName.lowercased().hasSuffix(".md") ? String(baseName.dropLast(3)) : baseName

        var idx = 1
        while true {
            let suffix = idx == 1 ? "" : "-\(idx)"
            let fname = "\(stem)\(suffix).md"
            let candidate = dir.isEmpty ? fname : "\(dir)/\(fname)"
            if !usedLower.contains(candidate.lowercased()) && !SharedSpacesConstants.systemPaths.contains(candidate) {
                return candidate
            }
            idx += 1
        }
    }

    private func handleSavedSharedNote(noteId: String, content: String) {
        guard let idx = index.notes.firstIndex(where: { $0.id == noteId }),
              let folder = index.folders.first(where: { $0.id == index.notes[idx].folderId }),
              let space = folder.sharedSpace else {
            return
        }

        if index.notes[idx].remote == nil {
            index.notes[idx].remote = SharedNoteRemote(
                path: uniqueRemotePath(inFolderId: folder.id, title: index.notes[idx].title, excludingNoteId: noteId),
                baseBlobSha: nil,
                lastSyncedAt: nil
            )
            saveIndexAtomically()
        }

        guard let remote = index.notes[idx].remote else { return }

        if remote.isConflictLocalCopy != true,
           let dir = materializedDirectoryURL(forFolderId: folder.id) {
            writeMaterializedMutation(folderId: folder.id) {
                spaceSyncEngine.diskManager.writeSingleMaterializedFile(relativePath: remote.path, content: content, in: dir)
            }
        }

        guard SharedSpacesFeatureGate.isActive else { return }

        if space.role.canEditDirectly && space.effectiveMode == .editing {
            if remote.isConflictLocalCopy != true {
                scheduleDebouncedSpacePush(forFolderId: folder.id)
            }
        } else if space.effectiveMode == .suggesting {
            let localSha = GitBlobHash.sha1Hex(of: content)
            if remote.baseBlobSha != localSha {
                pendingContributorNoteIds.insert(noteId)
                if index.notes[idx].remote?.pendingSuggestionSentAt != nil {
                    index.notes[idx].remote?.pendingSuggestionSentAt = nil
                    saveIndexAtomically()
                }
            } else {
                pendingContributorNoteIds.remove(noteId)
            }
        } else if space.role == .reader {
            let localSha = GitBlobHash.sha1Hex(of: content)
            let isModified = (remote.baseBlobSha != localSha)
            if index.notes[idx].remote?.localOnlyEdit != isModified {
                index.notes[idx].remote?.localOnlyEdit = isModified
                saveIndexAtomically()
            }
        }
    }

    private func scheduleDebouncedSpacePush(forFolderId folderId: String) {
        guard SharedSpacesFeatureGate.isActive else { return }
        spacePushTasks[folderId]?.cancel()
        spacePushTasks[folderId] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.spacePushDebounceNanoseconds)
            guard !Task.isCancelled, let self else { return }
            try? await self.pushSpace(folderId: folderId)
        }
    }

    private func triggerScheduledPushImmediatelyIfNeeded(forFolderId folderId: String) {
        guard SharedSpacesFeatureGate.isActive,
              let task = spacePushTasks.removeValue(forKey: folderId) else {
            return
        }
        task.cancel()
        Task { [weak self] in
            try? await self?.pushSpace(folderId: folderId)
        }
    }

    private func applyPullPlan(_ plan: SpacePullApplyPlan, toFolderId folderId: String) {
        suppressSpacePushScheduling = true
        defer { suppressSpacePushScheduling = false }

        let now = Date()
        var needsFollowUpPush = false

        // 1. Apply system & metadata cache updates
        if !plan.systemFiles.isEmpty || !plan.metadataFiles.isEmpty {
            var existing = cachedSpaceSystemFiles[folderId] ?? [:]
            for (k, v) in plan.systemFiles { existing[k] = v }
            for (k, v) in plan.metadataFiles { existing[k] = v }
            cachedSpaceSystemFiles[folderId] = existing
        }

        let myLogin = githubAccount?.login ?? ""
        if !plan.creates.isEmpty || !plan.updates.isEmpty {
            dismissedChangedBannerFolderIds.remove(folderId)
        }

        // 2. Creates
        for item in plan.creates {
            let created = createNote(
                in: folderId,
                title: item.title,
                content: item.content,
                kind: .markdownFile,
                sourceFileName: URL(fileURLWithPath: item.path).lastPathComponent,
                titleManual: true,
                select: false,
                promptForSaveOnLeave: false
            )
            let isSelf = !myLogin.isEmpty && (item.authorLogin?.caseInsensitiveCompare(myLogin) == .orderedSame)
            if let idx = index.notes.firstIndex(where: { $0.id == created.id }) {
                index.notes[idx].remote = SharedNoteRemote(
                    path: item.path,
                    baseBlobSha: item.remoteSha,
                    lastSyncedAt: now,
                    lastSeenBlobSha: isSelf ? item.remoteSha : nil,
                    lastEditedByName: item.authorName,
                    lastEditedByLogin: item.authorLogin,
                    lastEditedByAvatarURL: item.authorAvatarURL,
                    lastEditedAt: item.editedAt ?? now,
                    lastEditedBySelf: isSelf ? true : false
                )
            }
        }

        // 3. Fast-forward & clean 3-way merge updates
        for item in plan.updates {
            let previousBase = index.notes.first(where: { $0.id == item.noteId })?.remote?.baseBlobSha
            let previousSeen = index.notes.first(where: { $0.id == item.noteId })?.remote?.lastSeenBlobSha ?? previousBase
            replaceNoteContentThroughStore(noteId: item.noteId, newContent: item.content)
            let isSelf = !myLogin.isEmpty && (item.authorLogin?.caseInsensitiveCompare(myLogin) == .orderedSame)
            if let idx = index.notes.firstIndex(where: { $0.id == item.noteId }) {
                index.notes[idx].remote?.baseBlobSha = item.baseBlobSha
                index.notes[idx].remote?.lastSyncedAt = now
                index.notes[idx].remote?.localOnlyEdit = false
                index.notes[idx].remote?.pendingSuggestionSentAt = nil
                index.notes[idx].remote?.lastSeenBlobSha = isSelf ? item.baseBlobSha : previousSeen
                if let authorName = item.authorName {
                    index.notes[idx].remote?.lastEditedByName = authorName
                }
                if let authorLogin = item.authorLogin {
                    index.notes[idx].remote?.lastEditedByLogin = authorLogin
                }
                if let authorAvatarURL = item.authorAvatarURL {
                    index.notes[idx].remote?.lastEditedByAvatarURL = authorAvatarURL
                }
                if let editedAt = item.editedAt {
                    index.notes[idx].remote?.lastEditedAt = editedAt
                }
                if item.authorLogin != nil {
                    index.notes[idx].remote?.lastEditedBySelf = isSelf
                } else {
                    index.notes[idx].remote?.lastEditedBySelf = false
                }
            }
            if item.markDirtyForNextPush {
                needsFollowUpPush = true
            }
        }

        // 4. Base-only updates (converged edits)
        for item in plan.baseOnlyUpdates {
            if let idx = index.notes.firstIndex(where: { $0.id == item.noteId }) {
                index.notes[idx].remote?.baseBlobSha = item.remoteSha
                index.notes[idx].remote?.lastSeenBlobSha = item.remoteSha
                index.notes[idx].remote?.lastSyncedAt = now
                index.notes[idx].remote?.pendingSuggestionSentAt = nil
            }
        }

        // 5. Remote clean deletions (undoable via existing 5-second undo!)
        for deletedNoteId in plan.deletes {
            _ = deleteNote(deletedNoteId)
        }

        // 6. Conflicts (keep remote as canonical note; create local sibling copy; never emit conflict markers)
        for conflict in plan.conflicts {
            let oldLastSeen = index.notes.first(where: { $0.id == conflict.existingNoteId })?.remote?.lastSeenBlobSha
                ?? index.notes.first(where: { $0.id == conflict.existingNoteId })?.remote?.baseBlobSha
            replaceNoteContentThroughStore(noteId: conflict.existingNoteId, newContent: conflict.remoteContent)
            let sibling = createNote(
                in: folderId,
                title: conflict.localCopyTitle,
                content: conflict.localCopyContent,
                kind: .markdownFile,
                sourceFileName: URL(fileURLWithPath: conflict.localCopyPath).lastPathComponent,
                titleManual: true,
                select: false,
                promptForSaveOnLeave: false
            )
            if let remoteIdx = index.notes.firstIndex(where: { $0.id == conflict.existingNoteId }) {
                index.notes[remoteIdx].remote?.baseBlobSha = conflict.remoteSha
                index.notes[remoteIdx].remote?.lastSeenBlobSha = oldLastSeen
                index.notes[remoteIdx].remote?.lastSyncedAt = now
                index.notes[remoteIdx].remote?.conflictPartnerNoteId = sibling.id
                index.notes[remoteIdx].remote?.isConflictLocalCopy = false
                index.notes[remoteIdx].remote?.conflictRemoteAuthorName = conflict.remoteAuthorName
                if let remoteAuthor = conflict.remoteAuthorName {
                    index.notes[remoteIdx].remote?.lastEditedByName = remoteAuthor
                }
                index.notes[remoteIdx].remote?.lastEditedBySelf = false
            }
            if let sibIdx = index.notes.firstIndex(where: { $0.id == sibling.id }) {
                index.notes[sibIdx].remote = SharedNoteRemote(
                    path: conflict.localCopyPath,
                    baseBlobSha: nil,
                    lastSyncedAt: now,
                    conflictPartnerNoteId: conflict.existingNoteId,
                    isConflictLocalCopy: true,
                    conflictRemoteAuthorName: conflict.remoteAuthorName
                )
            }
        }

        // 7. Update folder sync metadata & recent editors cache (§4.1#2)
        if let folderIdx = index.folders.firstIndex(where: { $0.id == folderId }) {
            index.folders[folderIdx].sharedSpace?.lastSyncedCommitSha = plan.newCommitSha
            index.folders[folderIdx].sharedSpace?.lastSyncedAt = now
            index.folders[folderIdx].sharedSpace?.etag = plan.newETag
            let hasConflicts = !plan.conflicts.isEmpty || hasUnresolvedConflicts(inFolderId: folderId)
            index.folders[folderIdx].sharedSpace?.status = hasConflicts ? .attention : .synced
            index.folders[folderIdx].sharedSpace?.lastErrorMessage = nil
            clearSpaceErrorPresentation(forFolderId: folderId)
            if !plan.recentEditors.isEmpty {
                index.folders[folderIdx].sharedSpace?.cachedRecentEditors = plan.recentEditors
                index.folders[folderIdx].sharedSpace?.recentEditorsCommitSha = plan.newCommitSha
                folderEditorAvatars[folderId] = plan.recentEditors
            }
        }

        pruneUnusedBaseCacheEntries()
        saveIndexAtomically()

        // 8. Mirror pulled updates to materialized disk folder if configured
        if materializedDirectoryURL(forFolderId: folderId) != nil {
            _ = materializeSpaceToDisk(folderId: folderId, promptIfNeeded: false)
        }

        if needsFollowUpPush,
           let space = sharedSpace(forFolderId: folderId),
           space.role.canEditDirectly,
           space.effectiveMode == .editing {
            scheduleDebouncedSpacePush(forFolderId: folderId)
        }
    }

    private func replaceNoteContentThroughStore(noteId: String, newContent: String) {
        guard let idx = index.notes.firstIndex(where: { $0.id == noteId }) else { return }
        let normalized = MarkdownDocument.normalizeLineEndings(newContent)
        let hash = NoteTextUtilities.contentHash(normalized)
        let bytes = normalized.utf8.count
        let note = index.notes[idx]
        let targetURL = noteFileURL(for: note)
        if !note.needsSaveLocation {
            if note.isExternalFile {
                try? writeExternalNoteContent(normalized, for: note, to: targetURL)
            } else {
                try? writeNoteContentAtomically(normalized, to: targetURL)
            }
        }
        dirtyContents.removeValue(forKey: noteId)
        cacheContent(normalized, for: noteId)
        index.notes[idx].byteSize = bytes
        index.notes[idx].contentHash = hash
        index.notes[idx].updatedAt = Date()
        index.notes[idx].snippet = NoteTextUtilities.extractSnippetFromContent(normalized, displayedTitle: index.notes[idx].title)
        index.notes[idx].searchText = NoteTextUtilities.buildSearchText(title: index.notes[idx].title, content: normalized)
        if index.activeNoteId == noteId {
            activeContent = normalized
        }
    }

    private func removeNoteSilently(id noteId: String) {
        guard let note = index.notes.first(where: { $0.id == noteId }) else { return }
        let folderId = note.folderId
        let wasActive = (index.activeNoteId == noteId)
        evictCache(for: noteId)
        dirtyContents.removeValue(forKey: noteId)
        if !note.isExternalFile && !note.needsSaveLocation {
            try? FileManager.default.removeItem(at: noteFileURL(for: note))
        }
        index.notes.removeAll { $0.id == noteId }
        reindexNotes(inFolder: folderId)
        if wasActive {
            selectMostRecentlyUpdatedNote(preservingSelectedFolder: index.ui.sidebarView == .folder)
        }
    }

    // MARK: Shared Spaces — UX-6 Coach Marks (§7.2), Errors (§8) & Links (§5.9)

    func sharedFolderGitHubURL(forFolderId folderId: String) -> URL? {
        guard let space = sharedSpace(forFolderId: folderId) else { return nil }
        return URL(string: "https://github.com/\(space.owner)/\(space.repo)")
    }

    func nextEligibleCoachMark() -> SpaceCoachMarkKind? {
        let currentNoteFolder = activeNote.flatMap { note in
            index.folders.first(where: { $0.id == note.folderId })
        }
        let targetFolder: LibraryFolder?
        if index.ui.sidebarView == .all {
            targetFolder = currentNoteFolder
        } else {
            targetFolder = activeFolder
        }
        let isActiveFolderShared = (targetFolder?.isSharedSpace == true)
        let hasAtLeastOneVisibleNote = index.notes.contains { note in
            if let path = note.remote?.path, LibraryNote.isHiddenSystemNotePath(path) {
                return false
            }
            return true
        }
        let hasOverlay = (pendingSpaceJoinPreview != nil)
            || (pendingSpaceJoinTarget != nil)
            || isSignInSheetPresented
            || (activeSpaceErrorPresentation != nil)

        return SpaceCoachMarkPlanner.nextCoachMark(
            isFeatureEnabled: SharedSpacesFeatureGate.isActive,
            coachMarkShownThisSession: coachMarkShownThisSession,
            hasSeenShareCoachMark: hasSeenShareCoachMark,
            hasSeenSharedFolderCoachMark: hasSeenSharedFolderCoachMark,
            hasAtLeastOneVisibleNote: hasAtLeastOneVisibleNote,
            isActiveFolderShared: isActiveFolderShared,
            isBlockingOverlayPresented: hasOverlay
        )
    }

    @discardableResult
    func evaluateCoachMarkIfNeeded() -> SpaceCoachMarkKind? {
        if let activeCoachMark {
            return activeCoachMark
        }
        guard let next = nextEligibleCoachMark() else { return nil }
        activeCoachMark = next
        coachMarkShownThisSession = true
        return next
    }

    func dismissActiveCoachMark(markAsSeen: Bool = true) {
        guard let current = activeCoachMark else { return }
        activeCoachMark = nil
        coachMarkShownThisSession = true
        guard markAsSeen else { return }
        switch current {
        case .shareButton:
            hasSeenShareCoachMark = true
        case .sharedFolderModeAndStatus:
            hasSeenSharedFolderCoachMark = true
        }
    }

    func errorPresentation(forFolderId folderId: String) -> SpaceErrorPresentation? {
        folderErrorPresentations[folderId]
    }

    func presentSpaceError(
        _ error: Error,
        forFolderId folderId: String? = nil,
        activeNoteTitleOverride: String? = nil
    ) {
        let folder = folderId.flatMap { fid in index.folders.first(where: { $0.id == fid }) }
        let noteTitle = activeNoteTitleOverride ?? folderId.flatMap { pushFailureNoteTitle(forFolderId: $0) }
        let presentation = SpaceErrorMapper.presentation(
            for: error,
            folderId: folderId,
            folderName: folder?.name,
            folderVisibility: folder?.sharedSpace?.visibility,
            activeNoteTitle: noteTitle,
            isSignedIn: isSignedInToGitHub,
            shareURLString: folder?.sharedSpace?.webShareURLString,
            language: ClarityL10n.shared.language
        )
        lastSpaceErrorMessage = presentation.message
        if let folderId {
            folderErrorPresentations[folderId] = presentation
        }
        activeSpaceErrorPresentation = presentation
    }

    func dismissSpaceErrorPresentation(forFolderId folderId: String? = nil) {
        if let folderId {
            clearSpaceErrorPresentation(forFolderId: folderId)
        } else {
            activeSpaceErrorPresentation = nil
        }
    }

    @discardableResult
    func checkStorageBookmarkStatusAndPromptIfNeeded(forFolderId folderId: String? = nil) -> Bool {
        guard SharedSpacesFeatureGate.isActive else { return false }
        let targetId = folderId ?? activeFolder?.id
        let expectsMaterializedPath = targetId.flatMap { sharedSpace(forFolderId: $0)?.localMaterializedPath } != nil
        let missing = spaceSyncEngine.diskManager.isParentDirectoryBookmarkStaleOrMissing
            || (expectsMaterializedPath && spaceSyncEngine.diskManager.resolveSpacesParentDirectory() == nil)
        guard missing else { return false }
        presentSpaceError(SharedSpaceError.noMaterializedParentDirectory, forFolderId: targetId)
        return true
    }

    @MainActor
    func performSpaceErrorAction(_ presentation: SpaceErrorPresentation) async {
        guard let action = presentation.primaryAction else {
            dismissSpaceErrorPresentation(forFolderId: presentation.folderId)
            return
        }
        switch action {
        case .copyLink:
            let link = presentation.shareURLString
                ?? presentation.folderId.flatMap { sharedSpace(forFolderId: $0)?.webShareURLString }
                ?? ""
            if !link.isEmpty {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(link, forType: .string)
            }
            dismissSpaceErrorPresentation(forFolderId: presentation.folderId)

        case .continueWithGitHub:
            dismissSpaceErrorPresentation(forFolderId: presentation.folderId)
            isSignInSheetPresented = true

        case .keepAsMyFolder:
            if let folderId = presentation.folderId {
                _ = keepSharedFolderAsLocalCopy(folderId: folderId)
            }
            dismissSpaceErrorPresentation(forFolderId: presentation.folderId)

        case .chooseStorageFolder:
            if chooseSpacesParentFolder() != nil {
                dismissSpaceErrorPresentation(forFolderId: presentation.folderId)
            }

        case .tryAgain:
            if let folderId = presentation.folderId {
                dismissSpaceErrorPresentation(forFolderId: folderId)
                try? await syncSpace(folderId: folderId)
            } else {
                dismissSpaceErrorPresentation(forFolderId: nil)
            }
        }
    }

    private func clearSpaceErrorPresentation(forFolderId folderId: String) {
        folderErrorPresentations.removeValue(forKey: folderId)
        if activeSpaceErrorPresentation?.folderId == folderId {
            activeSpaceErrorPresentation = nil
        }
        if folderErrorPresentations.isEmpty && activeSpaceErrorPresentation == nil {
            lastSpaceErrorMessage = nil
        }
    }

    private func pushFailureNoteTitle(forFolderId folderId: String) -> String {
        if let active = activeNote, active.folderId == folderId, !active.isConflictLocalCopy {
            return active.title
        }
        let dirtyCandidate = index.notes.first { note in
            guard note.folderId == folderId,
                  !note.isConflictLocalCopy,
                  !(note.remote.map { LibraryNote.isHiddenSystemNotePath($0.path) } ?? false) else {
                return false
            }
            let localSha = GitBlobHash.sha1Hex(of: contentForNote(id: note.id))
            return note.remote?.baseBlobSha != localSha
        }
        if let dirtyCandidate {
            return dirtyCandidate.title
        }
        return index.folders.first(where: { $0.id == folderId })?.name ?? "Shared folder"
    }

    private func updateSpaceStatusAfterError(
        _ error: Error,
        forFolderId folderId: String,
        activeNoteTitleOverride: String? = nil
    ) {
        presentSpaceError(error, forFolderId: folderId, activeNoteTitleOverride: activeNoteTitleOverride)
        let presentationMessage = folderErrorPresentations[folderId]?.message ?? error.localizedDescription
        guard let idx = index.folders.firstIndex(where: { $0.id == folderId }) else { return }
        if let spaceErr = error as? SharedSpaceError, case .offline = spaceErr {
            index.folders[idx].sharedSpace?.status = .offline
        } else {
            index.folders[idx].sharedSpace?.status = .attention
        }
        index.folders[idx].sharedSpace?.lastErrorMessage = presentationMessage
        saveIndexAtomically()
    }

    private func hasUnresolvedConflicts(inFolderId folderId: String) -> Bool {
        index.notes.contains { $0.folderId == folderId && $0.isConflictNote }
    }

    private func pruneUnusedBaseCacheEntries() {
        var referenced = Set<String>()
        for note in index.notes {
            if let sha = note.remote?.baseBlobSha {
                referenced.insert(sha)
            }
            if let seen = note.remote?.lastSeenBlobSha, !seen.isEmpty {
                referenced.insert(seen)
            }
        }
        for stashed in previousSeenBlobShaByNoteId.values where !stashed.isEmpty {
            referenced.insert(stashed)
        }
        spaceSyncEngine.baseCache.prune(keeping: referenced)
    }

    private func startWatchersForMaterializedSpaces() {
        for folder in sharedFolders {
            if let dir = materializedDirectoryURL(forFolderId: folder.id),
               FileManager.default.fileExists(atPath: dir.path) {
                startWatcher(forFolderId: folder.id, directoryURL: dir)
            }
        }
    }

    private func startWatcher(forFolderId folderId: String, directoryURL: URL) {
        stopWatcher(forFolderId: folderId)
        let watcher = SpaceDirectoryWatcher(rootURL: directoryURL) { [weak self] in
            Task { @MainActor [weak self] in
                self?.rescanExternalChanges(forFolderId: folderId)
            }
        }
        spaceWatchers[folderId] = watcher
        watcher.start()
    }

    private func stopWatcher(forFolderId folderId: String) {
        spaceWatchers.removeValue(forKey: folderId)?.stop()
    }

    private func writeMaterializedMutation(folderId: String, _ work: () -> Void) {
        selfWritingMaterializedFolderIds.insert(folderId)
        work()
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            self?.selfWritingMaterializedFolderIds.remove(folderId)
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
