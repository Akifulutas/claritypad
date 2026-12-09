import Foundation

// MARK: - Library Data Model (ClarityPad-compatible Apple Notes Workspace)

/// How a note's title reacts to body edits.
enum LibraryNoteKind: String, Codable, Sendable, Equatable {
    /// Blank/pasted note: first non-empty visible line automatically updates `title`
    /// unless `titleManual == true`.
    case textNote = "text-note"
    /// Imported `.md`/text file: preserves explicit/file title (`titleManual == true` by default).
    case markdownFile = "markdown-file"

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        switch raw {
        case "text-note", "textNote":
            self = .textNote
        case "markdown-file", "markdownFile":
            self = .markdownFile
        default:
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unknown LibraryNoteKind: \(raw)")
        }
    }
}

/// Primary sidebar view selection.
enum LibrarySidebarViewMode: String, Codable, Sendable, Equatable {
    case all
    case folder
}

/// 3-stage Apple Notes sidebar visibility mode:
/// `.allOpen` (folders + notes) -> `.notesOnly` (notes list only) -> `.collapsed` (stage only).
enum LibrarySidebarMode: String, Codable, Sendable, Equatable {
    case allOpen
    case notesOnly
    case collapsed
}

/// Active workspace pane layout inside ClarityPad's Library window.
enum LibraryEditorLayout: String, Codable, Sendable, Equatable {
    case split
    case readerOnly = "reader"

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        switch raw {
        case "split", "editor":
            self = .split
        case "reader":
            self = .readerOnly
        default:
            self = .readerOnly
        }
    }
}

/// Math display block alignment mode.
enum LibraryMathAlignMode: String, Codable, Sendable, Equatable {
    case left
    case center
}

enum LibraryProjectSortOrder: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case dateModified
    case name
}

/// Folder or Finder-linked project in the ClarityPad Library workspace.
struct LibraryFolder: Identifiable, Codable, Equatable, Sendable {
    let id: String
    var name: String
    /// Actual subdirectory name on local disk under the workspace root (e.g. `"Notes"`).
    var directoryName: String
    var order: Int
    var createdAt: Date
    var updatedAt: Date
    /// Optional Shared Space sync metadata (nil for normal local-only folders).
    var sharedSpace: SharedSpaceConfig?
    /// Real Finder folder path when pinned via Open Folder… (F1). Nil for internal workspace folders.
    var linkedDirectoryPath: String?
    /// Security-scoped bookmark data persisted for pinned Finder folders (F1).
    var linkedDirectoryBookmarkData: Data?
    /// Display sort order for files inside a project (`dateModified` default).
    var sortOrder: LibraryProjectSortOrder
    /// Relative NFC paths intentionally unlinked from ClarityPad's sidebar (never deleted on disk).
    var unlinkedNoteRelativePaths: [String]
    /// Relative NFC subfolder paths intentionally unlinked from ClarityPad's sidebar (never deleted on disk).
    var unlinkedSubfolderRelativePaths: [String]

    var isSharedSpace: Bool { sharedSpace != nil }
    var isLinkedFinderProject: Bool {
        linkedDirectoryPath != nil || linkedDirectoryBookmarkData != nil
    }
    var hasUnlinkedItems: Bool {
        !unlinkedNoteRelativePaths.isEmpty || !unlinkedSubfolderRelativePaths.isEmpty
    }

    init(
        id: String,
        name: String,
        directoryName: String? = nil,
        order: Int,
        createdAt: Date,
        updatedAt: Date,
        sharedSpace: SharedSpaceConfig? = nil,
        linkedDirectoryPath: String? = nil,
        linkedDirectoryBookmarkData: Data? = nil,
        sortOrder: LibraryProjectSortOrder = .dateModified,
        unlinkedNoteRelativePaths: [String] = [],
        unlinkedSubfolderRelativePaths: [String] = []
    ) {
        self.id = id
        self.name = name
        self.directoryName = directoryName ?? NoteTextUtilities.sanitizeFileNameComponent(name, fallback: "Folder")
        self.order = order
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.sharedSpace = sharedSpace
        self.linkedDirectoryPath = linkedDirectoryPath.map(NoteTextUtilities.normalizeAbsoluteNFCPath)
        self.linkedDirectoryBookmarkData = linkedDirectoryBookmarkData
        self.sortOrder = sortOrder
        self.unlinkedNoteRelativePaths = unlinkedNoteRelativePaths.map(NoteTextUtilities.normalizeNFCPath)
        self.unlinkedSubfolderRelativePaths = unlinkedSubfolderRelativePaths.map(NoteTextUtilities.normalizeNFCPath)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        directoryName = try c.decodeIfPresent(String.self, forKey: .directoryName)
            ?? NoteTextUtilities.sanitizeFileNameComponent(name, fallback: "Folder")
        order = try c.decode(Int.self, forKey: .order)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
        sharedSpace = try c.decodeIfPresent(SharedSpaceConfig.self, forKey: .sharedSpace)
        linkedDirectoryPath = try c.decodeIfPresent(String.self, forKey: .linkedDirectoryPath)
            .map(NoteTextUtilities.normalizeAbsoluteNFCPath)
        linkedDirectoryBookmarkData = try c.decodeIfPresent(Data.self, forKey: .linkedDirectoryBookmarkData)
        sortOrder = try c.decodeIfPresent(LibraryProjectSortOrder.self, forKey: .sortOrder) ?? .dateModified
        unlinkedNoteRelativePaths = (try c.decodeIfPresent([String].self, forKey: .unlinkedNoteRelativePaths) ?? [])
            .map(NoteTextUtilities.normalizeNFCPath)
        unlinkedSubfolderRelativePaths = (try c.decodeIfPresent([String].self, forKey: .unlinkedSubfolderRelativePaths) ?? [])
            .map(NoteTextUtilities.normalizeNFCPath)
    }
}

/// Lightweight note metadata persisted in `.claritypad/workspace.json` so 1,000+ large notes
/// load instantaneously without reading megabyte note bodies at startup.
struct LibraryNote: Identifiable, Codable, Equatable, Sendable {
    let id: String
    var folderId: String
    /// Relative path on disk from workspace root (e.g. `"Notes/Linear Algebra.md"`).
    var relativePath: String
    var title: String
    var titleManual: Bool
    var kind: LibraryNoteKind
    var sourceFileName: String?
    var order: Int
    var createdAt: Date
    var updatedAt: Date
    var byteSize: Int
    var contentHash: String
    var snippet: String
    var searchText: String
    /// Original disk path when an imported Markdown file is linked in-place without copying.
    var externalFilePath: String?
    /// Optional macOS security-scoped bookmark for persistent in-place read/write access.
    var externalBookmarkData: Data?
    /// True for an unsaved in-memory draft whose save destination is chosen when leaving it.
    var needsSaveLocation: Bool
    /// Optional Shared Space remote sync metadata (nil for normal local-only notes).
    var remote: SharedNoteRemote?
    /// Partner note ID for external-edit local conflicts inside linked Finder projects (`F2.5`).
    var localConflictPartnerNoteId: String?
    /// True when this file is the preserved `(<Title> (my version, YYYY-MM-DD).md)` conflict sibling.
    var localIsConflictCopy: Bool

    var isExternalFile: Bool {
        externalFilePath != nil || externalBookmarkData != nil
    }

    var isSharedNote: Bool { remote != nil }
    var remoteSubdirectory: String? { remote?.subdirectory }
    var isConflictNote: Bool { remote?.conflictPartnerNoteId != nil || localConflictPartnerNoteId != nil }
    var isConflictLocalCopy: Bool { remote?.isConflictLocalCopy == true || localIsConflictCopy }

    var lastSeenBlobSha: String? {
        get { remote?.lastSeenBlobSha }
        set { remote?.lastSeenBlobSha = newValue }
    }

    var lastEditedByName: String? {
        get { remote?.lastEditedByName }
        set { remote?.lastEditedByName = newValue }
    }

    var lastEditedByLogin: String? {
        get { remote?.lastEditedByLogin }
        set { remote?.lastEditedByLogin = newValue }
    }

    var lastEditedByAvatarURL: String? {
        get { remote?.lastEditedByAvatarURL }
        set { remote?.lastEditedByAvatarURL = newValue }
    }

    var lastEditedAt: Date? {
        get { remote?.lastEditedAt }
        set { remote?.lastEditedAt = newValue }
    }

    var lastEditedBySelf: Bool? {
        get { remote?.lastEditedBySelf }
        set { remote?.lastEditedBySelf = newValue }
    }

    var pendingSuggestionSentAt: Date? {
        get { remote?.pendingSuggestionSentAt }
        set { remote?.pendingSuggestionSentAt = newValue }
    }

    var conflictRemoteAuthorName: String? {
        get { remote?.conflictRemoteAuthorName }
        set { remote?.conflictRemoteAuthorName = newValue }
    }

    /// Breadcrumb subtitle for nested shared notes (`docs/README` for `docs/README.md`, `nil` at root, §4.3).
    var sharedDisplayPathLabel: String? {
        guard let path = remote?.path, path.contains("/") else { return nil }
        return path.lowercased().hasSuffix(".md") ? String(path.dropLast(3)) : path
    }

    /// True strictly for root system files (`README.md`, `AGENTS.md`, `INDEX.md`) and `.claritypad/**`.
    /// Never hides subdirectory files such as `docs/README.md` (§4.3).
    static func isHiddenSystemNotePath(_ path: String) -> Bool {
        SharedSpacesConstants.systemPaths.contains(path)
            || path.hasPrefix(SharedSpacesConstants.metadataPrefix)
    }

    /// Validates an in-note relative image path (`assets/<safe-name>.<ext>`), rejecting traversal (`..`),
    /// leading slashes, URL schemes, and non-image extensions.
    static func isSafeAssetPath(_ path: String) -> Bool {
        guard !path.isEmpty,
              !path.hasPrefix("/"),
              !path.contains(".."),
              !path.contains("\\"),
              !path.contains(":") else {
            return false
        }
        return path.range(
            of: #"^assets/[A-Za-z0-9._-]+\.(png|jpe?g|webp|gif)$"#,
            options: [.regularExpression]
        ) != nil
    }

    init(
        id: String,
        folderId: String,
        relativePath: String,
        title: String,
        titleManual: Bool,
        kind: LibraryNoteKind,
        sourceFileName: String? = nil,
        order: Int,
        createdAt: Date,
        updatedAt: Date,
        byteSize: Int,
        contentHash: String,
        snippet: String,
        searchText: String,
        externalFilePath: String? = nil,
        externalBookmarkData: Data? = nil,
        needsSaveLocation: Bool = false,
        remote: SharedNoteRemote? = nil,
        localConflictPartnerNoteId: String? = nil,
        localIsConflictCopy: Bool = false
    ) {
        self.id = id
        self.folderId = folderId
        self.relativePath = relativePath
        self.title = title
        self.titleManual = titleManual
        self.kind = kind
        self.sourceFileName = sourceFileName
        self.order = order
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.byteSize = byteSize
        self.contentHash = contentHash
        self.snippet = snippet
        self.searchText = searchText
        self.externalFilePath = externalFilePath
        self.externalBookmarkData = externalBookmarkData
        self.needsSaveLocation = needsSaveLocation
        self.remote = remote
        self.localConflictPartnerNoteId = localConflictPartnerNoteId
        self.localIsConflictCopy = localIsConflictCopy
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        folderId = try c.decode(String.self, forKey: .folderId)
        relativePath = try c.decodeIfPresent(String.self, forKey: .relativePath) ?? "notes/\(id).md"
        title = try c.decode(String.self, forKey: .title)
        titleManual = try c.decode(Bool.self, forKey: .titleManual)
        kind = try c.decode(LibraryNoteKind.self, forKey: .kind)
        sourceFileName = try c.decodeIfPresent(String.self, forKey: .sourceFileName)
        order = try c.decode(Int.self, forKey: .order)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        byteSize = try c.decode(Int.self, forKey: .byteSize)
        contentHash = try c.decode(String.self, forKey: .contentHash)
        snippet = try c.decode(String.self, forKey: .snippet)
        searchText = try c.decode(String.self, forKey: .searchText)
        externalFilePath = try c.decodeIfPresent(String.self, forKey: .externalFilePath)
        externalBookmarkData = try c.decodeIfPresent(Data.self, forKey: .externalBookmarkData)
        needsSaveLocation = try c.decodeIfPresent(Bool.self, forKey: .needsSaveLocation) ?? false
        remote = try c.decodeIfPresent(SharedNoteRemote.self, forKey: .remote)
        localConflictPartnerNoteId = try c.decodeIfPresent(String.self, forKey: .localConflictPartnerNoteId)
        localIsConflictCopy = try c.decodeIfPresent(Bool.self, forKey: .localIsConflictCopy) ?? false
    }
}

/// Persisted UI preferences scoped to the Library workspace.
struct LibraryUIPreferences: Codable, Equatable, Sendable {
    var sidebarOpen: Bool = true
    var sidebarMode: LibrarySidebarMode = .allOpen
    var sidebarView: LibrarySidebarViewMode = .folder
    var editorLayout: LibraryEditorLayout = .readerOnly
    var strictMarkdownMode: Bool = false
    var syncScrollEnabled: Bool = true
    var mathAlignMode: LibraryMathAlignMode = .center
    var didMigrateFinderFirstF3: Bool = false
    var didOfferFinderHomeMove: Bool = false

    init(
        sidebarOpen: Bool = true,
        sidebarMode: LibrarySidebarMode? = nil,
        sidebarView: LibrarySidebarViewMode = .folder,
        editorLayout: LibraryEditorLayout = .readerOnly,
        strictMarkdownMode: Bool = false,
        syncScrollEnabled: Bool = true,
        mathAlignMode: LibraryMathAlignMode = .center,
        didMigrateFinderFirstF3: Bool = false,
        didOfferFinderHomeMove: Bool = false
    ) {
        let resolvedMode = sidebarMode ?? (sidebarOpen ? .allOpen : .collapsed)
        self.sidebarMode = resolvedMode
        self.sidebarOpen = resolvedMode != .collapsed
        self.sidebarView = sidebarView
        self.editorLayout = editorLayout
        self.strictMarkdownMode = strictMarkdownMode
        self.syncScrollEnabled = syncScrollEnabled
        self.mathAlignMode = mathAlignMode
        self.didMigrateFinderFirstF3 = didMigrateFinderFirstF3
        self.didOfferFinderHomeMove = didOfferFinderHomeMove
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedOpen = try c.decodeIfPresent(Bool.self, forKey: .sidebarOpen) ?? true
        let decodedMode = try c.decodeIfPresent(LibrarySidebarMode.self, forKey: .sidebarMode)
            ?? (decodedOpen ? .allOpen : .collapsed)
        sidebarMode = decodedMode
        sidebarOpen = decodedMode != .collapsed
        sidebarView = try c.decodeIfPresent(LibrarySidebarViewMode.self, forKey: .sidebarView) ?? .folder
        editorLayout = try c.decodeIfPresent(LibraryEditorLayout.self, forKey: .editorLayout) ?? .readerOnly
        strictMarkdownMode = try c.decodeIfPresent(Bool.self, forKey: .strictMarkdownMode) ?? false
        syncScrollEnabled = try c.decodeIfPresent(Bool.self, forKey: .syncScrollEnabled) ?? true
        mathAlignMode = try c.decodeIfPresent(LibraryMathAlignMode.self, forKey: .mathAlignMode) ?? .center
        didMigrateFinderFirstF3 = try c.decodeIfPresent(Bool.self, forKey: .didMigrateFinderFirstF3) ?? false
        didOfferFinderHomeMove = try c.decodeIfPresent(Bool.self, forKey: .didOfferFinderHomeMove) ?? false
    }
}

/// Versioned `workspace.json` root index.
struct LibraryWorkspaceIndex: Codable, Equatable, Sendable {
    static let currentVersion = 1

    var version: Int = currentVersion
    var activeFolderId: String?
    var activeNoteId: String?
    var ui: LibraryUIPreferences = LibraryUIPreferences()
    var folders: [LibraryFolder] = []
    var notes: [LibraryNote] = []
}

/// Date bucket headings for the `All Notes` timeline rail.
enum LibraryDateGroup: String, CaseIterable, Hashable, Sendable {
    case today = "Today"
    case yesterday = "Yesterday"
    case previous7Days = "Previous 7 Days"
    case older = "Older"
}

/// Sectioned item list ready for rendering the Notes column.
struct LibraryNotesSection: Identifiable, Equatable, Sendable {
    let id: String
    let title: String?
    let notes: [LibraryNote]
}

/// Five-second non-blocking Undo record for destructive Library actions.
struct LibraryUndoAction: Equatable, Sendable {
    enum Kind: String, Sendable {
        case deleteFolder
        case deleteNote
        case clearNote
    }

    struct TrashedItem: Equatable, Sendable {
        let noteId: String?
        let originalURL: URL
        let trashedURL: URL?
        let fallbackContent: String?
    }

    let id: UUID
    let kind: Kind
    let message: String
    let indexSnapshot: LibraryWorkspaceIndex
    let savedContents: [String: String]
    let trashedItems: [TrashedItem]
    let linkedSubdirectoriesSnapshot: [String: [String]]?
    let expiresAt: Date

    init(
        id: UUID,
        kind: Kind,
        message: String,
        indexSnapshot: LibraryWorkspaceIndex,
        savedContents: [String: String],
        trashedItems: [TrashedItem] = [],
        linkedSubdirectoriesSnapshot: [String: [String]]? = nil,
        expiresAt: Date
    ) {
        self.id = id
        self.kind = kind
        self.message = message
        self.indexSnapshot = indexSnapshot
        self.savedContents = savedContents
        self.trashedItems = trashedItems
        self.linkedSubdirectoriesSnapshot = linkedSubdirectoriesSnapshot
        self.expiresAt = expiresAt
    }
}

/// Progress snapshot reported during concurrent bulk `.md` / folder import.
struct LibraryImportProgress: Equatable, Sendable {
    let completed: Int
    let total: Int
    let processedBytes: Int64
    let totalBytes: Int64
}

/// Result returned when a bulk import finishes or is cancelled.
struct LibraryImportSummary: Equatable, Sendable {
    let importedCount: Int
    let skippedCount: Int
    let failedCount: Int
    let createdFolders: Int
    let wasCancelled: Bool
}

/// Save badge state for the live editor header.
enum LibrarySaveState: Equatable, Sendable {
    case idle
    case saving
    case saved
    case error(String)
}
