import AppKit
import Combine
import Foundation

// MARK: - Library Store (100% Local Apple Notes Folder Engine + Real .md Files)

/// Scalable 100% local Workspace & Library engine modeled on ClarityPad's Apple Notes
/// folder architecture.
///
/// Storage layout under the chosen local root directory (default `~/Documents/ClarityPad`
/// or sandbox container Documents/ClarityPad):
/// - `<Root>/<FolderName>/<NoteTitle>.md`: real single-level folders & real UTF-8 `.md` files
/// - `<Root>/.claritypad/workspace.json`: compact metadata index (order, timestamps, manual titles, UI prefs)
///
/// Startup parses `.claritypad/workspace.json` and reconciles the single-level folder tree
/// in O(stat) without reading megabyte note bodies into memory, backed by a bounded LRU cache
/// (24 entries / 32 MB), 300ms debounced async atomic auto-saves, concurrent bulk import,
/// and 5-second undo snapshots for destructive actions.
@MainActor
final class LibraryEditorSession: ObservableObject {
    @Published var activeContent: String = ""
    @Published var saveState: LibrarySaveState = .idle
}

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

    private static let rootBookmarkDefaultsKey = "ClarityPad.LibraryRootBookmark"
    private static let rootPathDefaultsKey = "ClarityPad.LibraryRootPath"
    static let hasShownFirstShareNoticeDefaultsKey = "ClarityPad.HasShownFirstShareNotice"
    static let hasSeenShareCoachMarkDefaultsKey = "ClarityPad.HasSeenShareCoachMark"
    static let hasSeenSharedFolderCoachMarkDefaultsKey = "ClarityPad.HasSeenSharedFolderCoachMark"
    static let requestedAccessKeysDefaultsKey = "ClarityPad.RequestedAccessSpaceKeys"

    // MARK: Published State

    @Published var index: LibraryWorkspaceIndex {
        didSet {
            if !isSuppressingCacheRebuild {
                rebuildSidebarCaches()
            }
        }
    }
    let editorSession = LibraryEditorSession()

    var activeContent: String {
        get { editorSession.activeContent }
        set {
            if editorSession.activeContent != newValue {
                editorSession.activeContent = newValue
            }
        }
    }

    var saveState: LibrarySaveState {
        get { editorSession.saveState }
        set {
            if editorSession.saveState != newValue {
                editorSession.saveState = newValue
            }
        }
    }

    @Published var searchQuery: String = ""
    @Published var importProgress: LibraryImportProgress?
    @Published private(set) var activeUndo: LibraryUndoAction?
    @Published private(set) var rootURL: URL
    @Published private(set) var cachedSortedFolders: [LibraryFolder] = []
    @Published private(set) var cachedSortedNotesByFolder: [String: [LibraryNote]] = [:]
    @Published private(set) var cachedFolderNoteCounts: [String: Int] = [:]
    @Published private(set) var cachedTotalNoteCount: Int = 0

    // MARK: Shared Spaces Published State

    @Published var githubAccount: GitHubAccountSession?
    @Published var activeDeviceChallenge: DeviceCodeChallenge?
    @Published var isSigningInToGitHub: Bool = false
    @Published var authError: SharedSpaceError?
    @Published var authErrorMessage: String?
    @Published var pendingAuthAction: PendingAuthAction?
    @Published var isSignInSheetPresented: Bool = false
    @Published var lastResumedAuthAction: PendingAuthAction?
    @Published var pendingSpaceJoinTarget: SpaceJoinTarget?
    @Published var pendingSpaceJoinPreview: SpaceJoinPreview?
    @Published var isLoadingJoinPreview: Bool = false
    @Published var spaceJoinErrorMessage: String?
    @Published var spaceExternalChanges: [String: [SpaceExternalChange]] = [:]
    @Published var spaceSuggestions: [String: [SpaceSuggestion]] = [:]
    @Published var spaceCollaborators: [String: [SpaceCollaborator]] = [:]
    @Published var folderEditorAvatars: [String: [SpaceEditorAvatar]] = [:]
    @Published var myPendingInvitations: [SpaceInvitation] = []
    @Published var pendingAccessRequests: [String: [SpaceAccessRequest]] = [:]
    @Published var pendingShareRequestFolderId: String?
    @Published var requestedSpaceKeys: Set<String> = []
    @Published var lastAutoJoinedFolderId: String?
    @Published var detectedClipboardInviteTarget: SpaceJoinTarget?
    @Published var isShowingChangeHighlights: Bool = false
    @Published var dismissedChangedBannerFolderIds: Set<String> = []
    @Published var previousSeenBlobShaByNoteId: [String: String] = [:]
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
    @Published var activeSyncingFolderIds: Set<String> = []
    @Published var pendingContributorNoteIds: Set<String> = []
    @Published var lastSpaceErrorMessage: String?
    @Published var folderErrorPresentations: [String: SpaceErrorPresentation] = [:]
    @Published var activeSpaceErrorPresentation: SpaceErrorPresentation?

    // MARK: Finder-Linked Projects Published State (F1)

    @Published var linkedProjectStatuses: [String: ProjectRootStore.RootStatus] = [:]
    @Published var linkedProjectSubdirectories: [String: [String]] = [:]
    @Published var shouldOfferMoveNotesToFinderPrompt: Bool = false

    // MARK: Paths & Caches

    var metadataDirectoryURL: URL { rootURL.appendingPathComponent(".claritypad", isDirectory: true) }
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
    var dirtyContents: [String: String] = [:]

    private var saveTask: Task<Void, Never>?
    private var undoDismissTask: Task<Void, Never>?
    var importCancelled = false
    var selectionSequence: Int = 0
    private var resolvingDraftNoteIds = Set<String>()
    var untitledAutoRenameCandidateIds = Set<String>()
    private var isSuppressingCacheRebuild = true
    private var pendingBurstMetadataNoteId: String?
    private static let indexSaveQueue = DispatchQueue(label: "ClarityPad.WorkspaceIndexSave", qos: .utility)
    private var pendingIndexSnapshot: LibraryWorkspaceIndex?
    private var indexSaveGeneration: Int = 0
    private var isIndexSaveQueued: Bool = false
    var lastBecameActiveScanAt: Date?

    private static var isRunningUnderTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    let spaceSyncEngine: SpaceSyncEngine
    let fileSystem: ProjectFileSystem
    let projectRootStore: ProjectRootStore
    var spacePushTasks: [String: Task<Void, Never>] = [:]
    var spacePollTask: Task<Void, Never>?
    var invitationPollTask: Task<Void, Never>?
    var spaceWatchers: [String: SpaceDirectoryWatcher] = [:]
    var pendingDeletedRemotePaths: [String: Set<String>] = [:]
    var suppressSpacePushScheduling = false
    var selfWritingMaterializedFolderIds = Set<String>()
    var authPollTask: Task<Void, Never>?
    var cachedSpaceSystemFiles: [String: [String: String]] = [:]
    var handledClipboardInviteKeys = Set<String>()
    var cachedNoteAttributionByBlobKey: [String: SpaceEditorAvatar] = [:]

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
        cachedSortedFolders
    }

    var localFolders: [LibraryFolder] {
        cachedSortedFolders.filter { !$0.isSharedSpace }
    }

    var sharedFolders: [LibraryFolder] {
        cachedSortedFolders.filter { $0.isSharedSpace }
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

    /// Cached single-pass folder note counts for smooth 1,000+ note rendering.
    var folderNoteCounts: [String: Int] {
        cachedFolderNoteCounts
    }

    var totalNoteCount: Int {
        cachedTotalNoteCount
    }

    func rebuildSidebarCaches() {
        let nextFolders = index.folders.sorted {
            if $0.order != $1.order { return $0.order < $1.order }
            return $0.createdAt < $1.createdAt
        }
        let foldersById = Dictionary(uniqueKeysWithValues: nextFolders.map { ($0.id, $0) })

        var groupedRaw: [String: [LibraryNote]] = [:]
        groupedRaw.reserveCapacity(nextFolders.count)
        var counts: [String: Int] = [:]
        counts.reserveCapacity(nextFolders.count)
        var total = 0

        for note in index.notes {
            let folder = foldersById[note.folderId]
            if folder?.isSharedSpace == true,
               LibraryNote.isHiddenSystemNotePath(note.remote?.path ?? note.relativePath) {
                continue
            }
            groupedRaw[note.folderId, default: []].append(note)
            counts[note.folderId, default: 0] += 1
            total += 1
        }

        var nextSortedByFolder: [String: [LibraryNote]] = [:]
        nextSortedByFolder.reserveCapacity(nextFolders.count)
        for folder in nextFolders {
            let raw = groupedRaw[folder.id] ?? []
            if folder.isLinkedFinderProject {
                nextSortedByFolder[folder.id] = sortNotes(raw, using: folder.sortOrder)
            } else {
                nextSortedByFolder[folder.id] = raw.sorted { $0.order < $1.order }
            }
        }

        if cachedSortedFolders != nextFolders { cachedSortedFolders = nextFolders }
        if cachedSortedNotesByFolder != nextSortedByFolder { cachedSortedNotesByFolder = nextSortedByFolder }
        if cachedFolderNoteCounts != counts { cachedFolderNoteCounts = counts }
        if cachedTotalNoteCount != total { cachedTotalNoteCount = total }
    }

    /// Filtered & sectioned note rows ready for the Notes rail (`All Notes` grouped by date
    /// or folder notes sorted by user drag order).
    var displayedSections: [LibraryNotesSection] {
        let isAllView = index.ui.sidebarView == .all
        let query = NoteTextUtilities.foldSearchText(searchQuery.trimmingCharacters(in: .whitespacesAndNewlines))
        let sharedFolderIds = Set(sharedFolders.map(\.id))

        let visibleNotes: [LibraryNote] = index.notes.filter { note in
            if sharedFolderIds.contains(note.folderId),
               LibraryNote.isHiddenSystemNotePath(note.remote?.path ?? note.relativePath) {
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
            let folderNames = Dictionary(uniqueKeysWithValues: index.folders.map { ($0.id, NoteTextUtilities.foldSearchText($0.name)) })
            filtered = baseNotes.filter { note in
                NoteTextUtilities.foldSearchText(note.searchText).contains(query)
                    || NoteTextUtilities.foldSearchText(note.title).contains(query)
                    || (folderNames[note.folderId]?.contains(query) ?? false)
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
        spaceSyncEngine: SpaceSyncEngine? = nil,
        fileSystem: ProjectFileSystem? = nil,
        enableFinderFirstMigration: Bool? = nil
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
        let fs = fileSystem ?? ProjectFileSystem.defaultForEnvironment(workspaceRoot: resolvedRoot)
        self.fileSystem = fs
        self.projectRootStore = ProjectRootStore(fileSystem: fs)
        let defaultBaseCacheDir = resolvedRoot
            .appendingPathComponent(".claritypad", isDirectory: true)
            .appendingPathComponent("shared-base", isDirectory: true)
        let hasInjectedEngine = (spaceSyncEngine != nil)
        let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        self.spaceSyncEngine = spaceSyncEngine ?? SpaceSyncEngine(baseCacheDirectory: defaultBaseCacheDir)
        self.index = LibraryWorkspaceIndex()
        ensureRootDirectories()
        loadAndSyncWorkspace()
        let shouldRunMigration = enableFinderFirstMigration ?? (rootURL == nil && !isRunningTests)
        if shouldRunMigration {
            migrateLegacyFoldersToLinkedProjectsIfNeeded()
        }
        self.index.ui.editorLayout = .readerOnly
        self.isSuppressingCacheRebuild = false
        rebuildSidebarCaches()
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
            if (hasInjectedEngine || !isRunningTests),
               !(self.spaceSyncEngine.auth.usesPersistentKeychain && isRunningTests) {
                self.githubAccount = self.spaceSyncEngine.auth.currentSession()
            }
            startWatchersForMaterializedSpaces()
        }
        startLinkedProjectsAtLaunch()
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

    /// Presents a standard macOS folder chooser so the user can point ClarityPad's local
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

    func ensureRootDirectories() {
        try? FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: metadataDirectoryURL, withIntermediateDirectories: true)
    }

    func folderDirectoryURL(for folder: LibraryFolder) -> URL {
        rootURL.appendingPathComponent(folder.directoryName, isDirectory: true)
    }

    func ensureDirectory(for folder: LibraryFolder) {
        ensureRootDirectories()
        try? FileManager.default.createDirectory(at: folderDirectoryURL(for: folder), withIntermediateDirectories: true)
    }

    // MARK: - Persistence, Normalization & Disk Sync

    static func normalizedRelativePathKey(_ relativePath: String) -> String {
        var trimmed = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        while trimmed.hasPrefix("./") {
            trimmed.removeFirst(2)
        }
        return trimmed.precomposedStringWithCanonicalMapping.lowercased()
    }

    nonisolated static func canonicalPathKey(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path.precomposedStringWithCanonicalMapping.lowercased()
    }

    nonisolated static func createExternalBookmark(for url: URL) -> Data? {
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

    static func mostRecentlyUpdatedNote(in notes: [LibraryNote]) -> LibraryNote? {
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

    /// Reconciles `.claritypad/workspace.json` with the actual single-level subfolders and `.md`
    /// files on disk inside `rootURL`. Unchanged files use metadata without reading bodies.
    func reloadFromDisk() {
        flushPendingSaves()
        syncWithDisk()
        handleLinkedProjectsAppBecameActive()
        selectionSequence += 1
        if let activeId = index.activeNoteId {
            evictCache(for: activeId)
            activeContent = readNoteContentSynchronously(id: activeId)
            cacheContent(activeContent, for: activeId)
        } else {
            activeContent = ""
        }
    }

    func syncWithDisk(forceSaveIfNeeded: Bool = false) {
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
        let linkedFolderIds = Set(folders.filter(\.isLinkedFinderProject).map(\.id))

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

        // Preserve externally-linked notes, linked-project notes (reconciled by ProjectRootStore),
        // and active unsaved drafts across in-session reloads.
        for var extNote in notes where extNote.isExternalFile || linkedFolderIds.contains(extNote.folderId) || (extNote.needsSaveLocation && (dirtyContents[extNote.id] != nil || contentCache[extNote.id] != nil)) {
            if linkedFolderIds.contains(extNote.folderId) {
                if let ext = extNote.externalFilePath {
                    seenCanonicalPaths.insert(Self.canonicalPathKey(URL(fileURLWithPath: ext, isDirectory: false)))
                }
                reconciledNotes.append(extNote)
                continue
            }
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

        // Scan immediate files inside every known workspace folder (linked Finder projects scan via ProjectRootStore).
        for folder in folders where !folder.isLinkedFinderProject {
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

    func saveIndexAtomically(sync: Bool = false) {
        ensureRootDirectories()
        let snapshot = index
        pendingIndexSnapshot = snapshot
        let targetURL = indexURL
        if sync || Self.isRunningUnderTests {
            indexSaveGeneration &+= 1
            isIndexSaveQueued = false
            pendingIndexSnapshot = nil
            Self.indexSaveQueue.sync { }
            do {
                try Self.encodeAndWriteIndex(snapshot, to: targetURL)
            } catch {
                saveState = .error("Could not save workspace index: \(error.localizedDescription)")
            }
            return
        }
        guard !isIndexSaveQueued else { return }
        isIndexSaveQueued = true
        let gen = indexSaveGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self, self.indexSaveGeneration == gen else { return }
            self.isIndexSaveQueued = false
            guard let latest = self.pendingIndexSnapshot else { return }
            self.pendingIndexSnapshot = nil
            Self.indexSaveQueue.async {
                do {
                    try Self.encodeAndWriteIndex(latest, to: targetURL)
                } catch {
                    Task { @MainActor [weak self] in
                        self?.saveState = .error("Could not save workspace index: \(error.localizedDescription)")
                    }
                }
            }
        }
    }

    private nonisolated static func encodeAndWriteIndex(_ snapshot: LibraryWorkspaceIndex, to targetURL: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(snapshot)
        try data.write(to: targetURL, options: .atomic)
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
        if let folder = index.folders.first(where: { $0.id == note.folderId }),
           folder.isLinkedFinderProject {
            if let ext = note.externalFilePath, !ext.isEmpty {
                return URL(fileURLWithPath: ext, isDirectory: false).standardizedFileURL
            }
            if let root = linkedProjectRootURL(for: folder) {
                return root.appendingPathComponent(note.relativePath, isDirectory: false).standardizedFileURL
            }
        }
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

    func uniqueDirectoryName(for displayName: String, excludingFolderId: String? = nil) -> String {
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

    func uniqueRelativePath(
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

    func writeNoteContentAtomically(_ content: String, to fileURL: URL) throws {
        let parent = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        guard let data = content.data(using: .utf8) else { return }
        try data.write(to: fileURL, options: .atomic)
    }

    func writeExternalNoteContent(_ content: String, for note: LibraryNote, to targetURL: URL) throws {
        try withSecurityScopedAccess(to: note, urlOverride: targetURL) { scopedURL in
            try fileSystem.writeStringAtomic(content, to: scopedURL)
        }
    }

    func readNoteContentSynchronously(id: String) -> String {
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

    func cachedContent(for id: String) -> String? {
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

    func cacheContent(_ text: String, for id: String) {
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

    func evictCache(for id: String) {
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

    /// Protected default `"Notes"` folder, Finder-linked projects (`F1`), shared folders (`§4.5`/`§5.9`),
    /// and the sole remaining folder can never be deleted to Trash from folder deletion.
    func canDeleteFolder(_ folderId: String) -> Bool {
        guard index.folders.count > 1,
              let folder = index.folders.first(where: { $0.id == folderId }) else {
            return false
        }
        guard !folder.isSharedSpace, !folder.isLinkedFinderProject else { return false }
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
        if oldFolder.isLinkedFinderProject {
            return renameLinkedProject(folderId, to: trimmed)
        }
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
        if let currentNoteId = index.activeNoteId,
           let currentFolderId = index.notes.first(where: { $0.id == currentNoteId })?.folderId,
           currentFolderId != folderId {
            deriveLinkedUntitledFilenameIfNeeded(for: currentNoteId)
        }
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

        if let first = sortedNotes(for: folderId).first {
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

        var trashedItems: [LibraryUndoAction.TrashedItem] = []
        for note in removedNotes {
            evictCache(for: note.id)
            dirtyContents.removeValue(forKey: note.id)
            if !note.isExternalFile && !note.needsSaveLocation {
                let targetURL = noteFileURL(for: note)
                if let res = try? fileSystem.trashItem(at: targetURL) {
                    trashedItems.append(
                        LibraryUndoAction.TrashedItem(
                            noteId: note.id,
                            originalURL: res.originalURL,
                            trashedURL: res.trashedURL,
                            fallbackContent: snapshotContents[note.id]
                        )
                    )
                }
            }
        }
        let dirURL = folderDirectoryURL(for: folder)
        if let leftovers = try? FileManager.default.contentsOfDirectory(atPath: dirURL.path), leftovers.isEmpty {
            if let dirRes = try? fileSystem.trashItem(at: dirURL) {
                trashedItems.append(
                    LibraryUndoAction.TrashedItem(
                        noteId: nil,
                        originalURL: dirRes.originalURL,
                        trashedURL: dirRes.trashedURL,
                        fallbackContent: nil
                    )
                )
            }
        }

        registerUndoAction(
            kind: .deleteFolder,
            message: "Folder \u{201C}\(folder.name)\u{201D} deleted.",
            indexSnapshot: index,
            savedContents: snapshotContents,
            trashedItems: trashedItems
        )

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

        if targetFolder.isLinkedFinderProject,
           let created = createLinkedNote(
               inFolderId: targetFolder.id,
               subfolderRelativePath: "",
               title: title,
               content: content,
               select: select
           ) {
            return created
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
            deriveLinkedUntitledFilenameIfNeeded(for: previousId)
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

        if folder.isLinkedFinderProject {
            let oldURL = noteFileURL(for: index.notes[idx])
            if let rootURL = linkedProjectRootURL(for: folder) {
                let scoped = rootURL.startAccessingSecurityScopedResource()
                defer { if scoped { rootURL.stopAccessingSecurityScopedResource() } }
                if let renamedURL = try? fileSystem.renameItem(at: oldURL, toPreferredBaseName: trimmed, preservingExtension: true) {
                    let stdNewPath = NoteTextUtilities.normalizeAbsoluteNFCPath(renamedURL.standardizedFileURL.path)
                    let rootStd = NoteTextUtilities.normalizeAbsoluteNFCPath(rootURL.standardizedFileURL.path)
                    let prefix = rootStd.hasSuffix("/") ? rootStd : rootStd + "/"
                    let relPath = stdNewPath.hasPrefix(prefix)
                        ? String(stdNewPath.dropFirst(prefix.count))
                        : NoteTextUtilities.normalizeNFCSegment(renamedURL.lastPathComponent)
                    index.notes[idx].externalFilePath = stdNewPath
                    index.notes[idx].relativePath = relPath
                    index.notes[idx].sourceFileName = NoteTextUtilities.normalizeNFCSegment(renamedURL.lastPathComponent)
                }
            }
            untitledAutoRenameCandidateIds.remove(noteId)
        } else if !index.notes[idx].isExternalFile && !index.notes[idx].needsSaveLocation {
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
        if saveState != .saving {
            saveState = .saving
        }

        let currentNote = index.notes[noteIdx]
        var nextTitle = currentNote.title
        if currentNote.kind != .markdownFile && !currentNote.titleManual {
            let derived = NoteTextUtilities.extractTitleFromFirstLine(normalized)
            nextTitle = derived.isEmpty ? NoteTextUtilities.defaultNoteTitle : derived
        }
        let titleChanged = (nextTitle != currentNote.title)
        let isFirstBurstEdit = (pendingBurstMetadataNoteId != noteId)

        // Mutate @Published index only when the displayed title changes, on the first edit of a typing burst,
        // or under tests — avoiding O(N) sidebar diffing on every keystroke while typing smoothly.
        if titleChanged || isFirstBurstEdit || Self.isRunningUnderTests {
            pendingBurstMetadataNoteId = noteId
            var note = currentNote
            note.title = nextTitle
            note.updatedAt = Date()
            note.snippet = NoteTextUtilities.extractSnippetFromContent(normalized, displayedTitle: nextTitle)
            index.notes[noteIdx] = note
        }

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
            for candidateId in Array(untitledAutoRenameCandidateIds) {
                deriveLinkedUntitledFilenameIfNeeded(for: candidateId)
            }
        }
        let pendingIds = Array(dirtyContents.keys)
        for noteId in pendingIds {
            commitPendingSave(for: noteId)
        }
        if resolvingDrafts || pendingIndexSnapshot != nil || isIndexSaveQueued {
            saveIndexAtomically(sync: true)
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
        if pendingBurstMetadataNoteId == noteId {
            pendingBurstMetadataNoteId = nil
        }
        var updatedNote = index.notes[idx]
        if updatedNote.kind != .markdownFile && !updatedNote.titleManual {
            let derived = NoteTextUtilities.extractTitleFromFirstLine(text)
            let nextTitle = derived.isEmpty ? NoteTextUtilities.defaultNoteTitle : derived
            if updatedNote.title != nextTitle {
                updatedNote.title = nextTitle
            }
        }
        updatedNote.updatedAt = Date()
        updatedNote.contentHash = hash
        updatedNote.byteSize = bytes
        updatedNote.searchText = NoteTextUtilities.buildSearchText(title: updatedNote.title, content: text)
        updatedNote.snippet = NoteTextUtilities.extractSnippetFromContent(text, displayedTitle: updatedNote.title)
        index.notes[idx] = updatedNote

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
        let sourceIsLinked = index.folders.first(where: { $0.id == sourceFolderId })?.isLinkedFinderProject == true
        if sourceIsLinked || targetFolder.isLinkedFinderProject {
            return moveNoteToLinkedDestination(noteId, toFolder: targetFolderId, subfolderRelativePath: "")
        }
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
        deleteNotes([noteId]) > 0
    }

    /// Removes selected notes from ClarityPad (strictly unlink-only for all Finder projects & external files;
    /// Finder files and folders on disk are NEVER deleted or trashed). Registers one 5s Undo.
    @discardableResult
    func deleteNotes(_ noteIds: Set<String>) -> Int {
        let targets = index.notes.filter { noteIds.contains($0.id) }
        guard !targets.isEmpty else { return 0 }
        flushPendingSaves()

        let indexSnapshot = index
        var savedContents: [String: String] = [:]
        savedContents.reserveCapacity(targets.count)
        for note in targets {
            savedContents[note.id] = contentForNote(id: note.id)
        }

        let deletedIds = Set(targets.map(\.id))
        let affectedFolders = Set(targets.map(\.folderId))
        let firstTarget = targets[0]
        let firstFolder = index.folders.first(where: { $0.id == firstTarget.folderId })
        let firstIsFinderOrExternal = (firstFolder?.isLinkedFinderProject == true) || firstTarget.isExternalFile || firstTarget.needsSaveLocation
        let undoMessage: String
        if targets.count == 1 {
            undoMessage = firstIsFinderOrExternal
                ? "Removed \u{201C}\(firstTarget.title)\u{201D} from library."
                : "Note \u{201C}\(firstTarget.title)\u{201D} deleted."
        } else {
            let allFinderOrExternal = targets.allSatisfy { note in
                let fld = index.folders.first(where: { $0.id == note.folderId })
                return (fld?.isLinkedFinderProject == true) || note.isExternalFile || note.needsSaveLocation
            }
            undoMessage = allFinderOrExternal
                ? "Removed \(targets.count) notes from library."
                : "\(targets.count) notes deleted."
        }

        let activeDeletedOrder = targets.first(where: { $0.id == index.activeNoteId })?.order ?? 0
        let activeDeletedFolderId = targets.first(where: { $0.id == index.activeNoteId })?.folderId
        let wasActiveDeleted = index.activeNoteId.map { deletedIds.contains($0) } ?? false

        var trashedItems: [LibraryUndoAction.TrashedItem] = []

        for note in targets {
            let sourceFolderId = note.folderId
            let folderIdx = index.folders.firstIndex(where: { $0.id == sourceFolderId })
            let isInLinkedProject = folderIdx.map { index.folders[$0].isLinkedFinderProject } ?? false

            evictCache(for: note.id)
            dirtyContents.removeValue(forKey: note.id)
            untitledAutoRenameCandidateIds.remove(note.id)

            if isInLinkedProject, let fIdx = folderIdx {
                // Strictly unlink-only: never delete or trash any Finder file or remote document.
                if !note.needsSaveLocation {
                    let normRel = NoteTextUtilities.normalizeNFCPath(note.relativePath)
                    let normKey = Self.normalizedRelativePathKey(normRel)
                    let alreadyRecorded = index.folders[fIdx].unlinkedNoteRelativePaths.contains {
                        Self.normalizedRelativePathKey($0) == normKey
                    }
                    if !normKey.isEmpty && !alreadyRecorded {
                        index.folders[fIdx].unlinkedNoteRelativePaths.append(normRel)
                    }
                }
            } else if !note.isExternalFile && !note.needsSaveLocation {
                let targetURL = noteFileURL(for: note)
                if let res = try? fileSystem.trashItem(at: targetURL) {
                    trashedItems.append(
                        LibraryUndoAction.TrashedItem(
                            noteId: note.id,
                            originalURL: res.originalURL,
                            trashedURL: res.trashedURL,
                            fallbackContent: savedContents[note.id]
                        )
                    )
                }
            }
        }

        registerUndoAction(
            kind: .deleteNote,
            message: undoMessage,
            indexSnapshot: indexSnapshot,
            savedContents: savedContents,
            trashedItems: trashedItems
        )

        index.notes.removeAll { deletedIds.contains($0.id) }
        for fid in affectedFolders {
            reindexNotes(inFolder: fid)
        }

        if wasActiveDeleted {
            selectionSequence += 1
            let remaining = activeDeletedFolderId.map { fid in
                index.notes.filter { $0.folderId == fid }.sorted { $0.order < $1.order }
            } ?? []
            if !remaining.isEmpty {
                let nextNote = remaining[min(activeDeletedOrder, remaining.count - 1)]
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
        return targets.count
    }

    /// Bulk-moves a set of notes to a target project/folder (or subfolder inside a linked project).
    @discardableResult
    func moveNotes(_ noteIds: Set<String>, toFolder targetFolderId: String, subfolderRelativePath: String = "") -> Int {
        flushPendingSaves()
        let orderedIds = index.notes.filter { noteIds.contains($0.id) }.map(\.id)
        guard !orderedIds.isEmpty,
              let targetFolder = index.folders.first(where: { $0.id == targetFolderId }) else {
            return 0
        }
        var moved = 0
        let cleanSubdir = NoteTextUtilities.normalizeNFCPath(subfolderRelativePath)
        for nid in orderedIds {
            let srcFolderId = index.notes.first(where: { $0.id == nid })?.folderId
            let srcIsLinked = srcFolderId.flatMap { sid in index.folders.first(where: { $0.id == sid })?.isLinkedFinderProject } ?? false
            if targetFolder.isLinkedFinderProject || srcIsLinked || !cleanSubdir.isEmpty {
                if moveNoteToLinkedDestination(nid, toFolder: targetFolderId, subfolderRelativePath: cleanSubdir) {
                    moved += 1
                }
            } else if moveNote(nid, toFolder: targetFolderId) {
                moved += 1
            }
        }
        return moved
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

    func registerUndoAction(
        kind: LibraryUndoAction.Kind,
        message: String,
        indexSnapshot: LibraryWorkspaceIndex,
        savedContents: [String: String],
        trashedItems: [LibraryUndoAction.TrashedItem] = [],
        linkedSubdirectoriesSnapshot: [String: [String]]? = nil
    ) {
        undoDismissTask?.cancel()
        let action = LibraryUndoAction(
            id: UUID(),
            kind: kind,
            message: message,
            indexSnapshot: indexSnapshot,
            savedContents: savedContents,
            trashedItems: trashedItems,
            linkedSubdirectoriesSnapshot: linkedSubdirectoriesSnapshot,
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
        for folder in restored.folders where !folder.isLinkedFinderProject {
            ensureDirectory(for: folder)
        }
        for folderItem in undo.trashedItems where folderItem.noteId == nil {
            try? fileSystem.restoreFromTrash(
                trashedURL: folderItem.trashedURL,
                to: folderItem.originalURL,
                fallbackContent: nil
            )
        }
        let trashedByNoteId = Dictionary(
            undo.trashedItems.compactMap { item in item.noteId.map { ($0, item) } },
            uniquingKeysWith: { first, _ in first }
        )
        let notesById = Dictionary(uniqueKeysWithValues: restored.notes.map { ($0.id, $0) })
        for (noteId, text) in undo.savedContents {
            if let note = notesById[noteId] {
                if let remote = note.remote {
                    pendingDeletedRemotePaths[note.folderId]?.remove(remote.path)
                }
                if note.needsSaveLocation {
                    dirtyContents[noteId] = text
                } else if let trashed = trashedByNoteId[noteId] {
                    if trashed.trashedURL != nil || !FileManager.default.fileExists(atPath: trashed.originalURL.path) {
                        try? fileSystem.restoreFromTrash(
                            trashedURL: trashed.trashedURL,
                            to: trashed.originalURL,
                            fallbackContent: trashed.fallbackContent ?? text
                        )
                    }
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
        if let restoredSubdirs = undo.linkedSubdirectoriesSnapshot {
            linkedProjectSubdirectories = restoredSubdirs
        }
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
        startLinkedProjectsAtLaunch()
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

    // MARK: - Internal Order Normalization

    func selectMostRecentlyUpdatedNote(preservingSelectedFolder: Bool) {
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

    func ensureActiveNoteIfNotesExist(preservingSelectedFolder: Bool) {
        guard activeNote == nil else { return }
        selectMostRecentlyUpdatedNote(preservingSelectedFolder: preservingSelectedFolder)
    }

    func reindexFolders() {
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

    func reindexNotes(inFolder folderId: String) {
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

}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
