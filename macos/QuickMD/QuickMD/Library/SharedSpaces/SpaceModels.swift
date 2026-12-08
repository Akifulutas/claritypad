import Foundation

// MARK: - Feature Gate & Constants

/// Compile-time and UserDefaults feature gate for Shared Spaces.
/// Keeps Shared Spaces completely invisible and makes zero network calls until enabled.
enum SharedSpacesFeatureGate {
    /// Enabled after cross-platform Phase 4 verification (`flip_gate_approved` on SYNC_BOARD.jsonl).
    static let enabled: Bool = true

    /// Developer override key: `defaults write pl.falami.studio.ClarityPad2 SharedSpacesDev -bool YES`
    static let devOverrideDefaultsKey: String = "SharedSpacesDev"

    /// Public GitHub OAuth App client ID under `Akifulutas` (device flow, no client secret).
    static let githubClientID: String = "Ov23li6YBCBkquBUgdR1"

    static var isActive: Bool {
        isActive(defaults: .standard)
    }

    static func isActive(defaults: UserDefaults) -> Bool {
        enabled || defaults.bool(forKey: devOverrideDefaultsKey)
    }
}

enum SharedSpacesConstants {
    static let maxFileBytes: Int = 1_048_576
    static let systemPaths: Set<String> = ["README.md", "AGENTS.md", "INDEX.md"]
    static let metadataPrefix: String = ".claritypad/"
    static let repoTopic: String = "claritypad-space"
    static let keychainService: String = "pl.falami.studio.ClarityPad2.github-oauth"
    static let githubAPIVersion: String = "2022-11-28"
    static let webBaseURL: String = "https://akifulutas.github.io/claritypad/"
    static let aiTokenWarningThreshold: Int = 150_000
    static let maxPushRetryAttempts: Int = 3
    static let defaultProvider: String = "github"
    static let defaultBranch: String = "main"
}

// MARK: - Roles, Visibility & Sync Status

enum SharedSpaceVisibility: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case `private` = "private"
    case `public` = "public"
}

enum SharedSpaceSyncStatus: String, Codable, Equatable, Hashable, Sendable {
    case synced
    case syncing
    case offline
    case attention
}

enum SharedSpaceRole: String, Codable, Equatable, Hashable, Sendable {
    case reader = "reader"
    case contributor = "contributor"
    case editor = "editor"
    case owner = "owner"
    case invited = "invited"
    case noAccess = "no_access"

    var canEditDirectly: Bool {
        self == .editor || self == .owner
    }

    var canSuggestChanges: Bool {
        self == .contributor
    }

    var canAcceptSuggestions: Bool {
        self == .editor || self == .owner
    }

    var canManagePeople: Bool {
        self == .owner
    }

    static func derive(
        fromPermissions permissions: SharedSpacePermissions?,
        isAuthenticated: Bool,
        isPublic: Bool,
        hasPendingInvitation: Bool = false
    ) -> SharedSpaceRole {
        let repoInfo: SharedSpaceRepoInfo? = (isPublic || permissions != nil)
            ? SharedSpaceRepoInfo(isPrivate: !isPublic, permissions: permissions)
            : nil
        return deriveRoleAndCapabilities(
            signedIn: isAuthenticated,
            repo: repoInfo,
            hasPendingInvitation: hasPendingInvitation
        ).role
    }

    static func deriveRoleAndCapabilities(
        signedIn: Bool,
        repo: SharedSpaceRepoInfo?,
        hasPendingInvitation: Bool
    ) -> SharedSpaceRoleDerivation {
        if signedIn, let perms = repo?.permissions {
            if perms.admin {
                return SharedSpaceRoleDerivation(
                    role: .owner,
                    capabilities: SharedSpaceCapabilities(
                        canRead: true,
                        canEditDirect: true,
                        canSuggest: false,
                        canAcceptSuggestions: true,
                        canManagePeople: true
                    )
                )
            }
            if perms.maintain || perms.push {
                return SharedSpaceRoleDerivation(
                    role: .editor,
                    capabilities: SharedSpaceCapabilities(
                        canRead: true,
                        canEditDirect: true,
                        canSuggest: false,
                        canAcceptSuggestions: true,
                        canManagePeople: false
                    )
                )
            }
            if hasPendingInvitation {
                let isPublic = (repo?.isPrivate == false)
                let canRead = isPublic || perms.pull
                return SharedSpaceRoleDerivation(
                    role: .invited,
                    capabilities: SharedSpaceCapabilities(
                        canRead: canRead,
                        canEditDirect: false,
                        canSuggest: isPublic,
                        canAcceptSuggestions: false,
                        canManagePeople: false
                    )
                )
            }
            if repo?.isPrivate == false {
                return SharedSpaceRoleDerivation(
                    role: .contributor,
                    capabilities: SharedSpaceCapabilities(
                        canRead: true,
                        canEditDirect: false,
                        canSuggest: true,
                        canAcceptSuggestions: false,
                        canManagePeople: false
                    )
                )
            }
            if perms.pull {
                return SharedSpaceRoleDerivation(
                    role: .reader,
                    capabilities: SharedSpaceCapabilities(
                        canRead: true,
                        canEditDirect: false,
                        canSuggest: false,
                        canAcceptSuggestions: false,
                        canManagePeople: false
                    )
                )
            }
            return SharedSpaceRoleDerivation(role: .noAccess, capabilities: .none)
        }

        if signedIn && hasPendingInvitation {
            let isPublic = (repo?.isPrivate == false)
            return SharedSpaceRoleDerivation(
                role: .invited,
                capabilities: SharedSpaceCapabilities(
                    canRead: isPublic,
                    canEditDirect: false,
                    canSuggest: isPublic,
                    canAcceptSuggestions: false,
                    canManagePeople: false
                )
            )
        }

        if let repo, !repo.isPrivate {
            if signedIn {
                return SharedSpaceRoleDerivation(
                    role: .contributor,
                    capabilities: SharedSpaceCapabilities(
                        canRead: true,
                        canEditDirect: false,
                        canSuggest: true,
                        canAcceptSuggestions: false,
                        canManagePeople: false
                    )
                )
            }
            return SharedSpaceRoleDerivation(
                role: .reader,
                capabilities: SharedSpaceCapabilities(
                    canRead: true,
                    canEditDirect: false,
                    canSuggest: false,
                    canAcceptSuggestions: false,
                    canManagePeople: false
                )
            )
        }

        return SharedSpaceRoleDerivation(role: .noAccess, capabilities: .none)
    }
}

struct SharedSpacePermissions: Codable, Equatable, Hashable, Sendable {
    let admin: Bool
    let maintain: Bool
    let push: Bool
    let pull: Bool

    init(admin: Bool = false, maintain: Bool = false, push: Bool = false, pull: Bool = false) {
        self.admin = admin
        self.maintain = maintain
        self.push = push
        self.pull = pull
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        admin = try c.decodeIfPresent(Bool.self, forKey: .admin) ?? false
        maintain = try c.decodeIfPresent(Bool.self, forKey: .maintain) ?? false
        push = try c.decodeIfPresent(Bool.self, forKey: .push) ?? false
        pull = try c.decodeIfPresent(Bool.self, forKey: .pull) ?? false
    }
}

struct SharedSpaceRepoInfo: Codable, Equatable, Hashable, Sendable {
    let isPrivate: Bool
    let permissions: SharedSpacePermissions?

    enum CodingKeys: String, CodingKey {
        case isPrivate = "private"
        case permissions
    }

    init(isPrivate: Bool, permissions: SharedSpacePermissions? = nil) {
        self.isPrivate = isPrivate
        self.permissions = permissions
    }
}

struct SharedSpaceCapabilities: Codable, Equatable, Hashable, Sendable {
    let canRead: Bool
    let canEditDirect: Bool
    let canSuggest: Bool
    let canAcceptSuggestions: Bool
    let canManagePeople: Bool

    static let none = SharedSpaceCapabilities(
        canRead: false,
        canEditDirect: false,
        canSuggest: false,
        canAcceptSuggestions: false,
        canManagePeople: false
    )
}

struct SharedSpaceRoleDerivation: Equatable, Hashable, Sendable {
    let role: SharedSpaceRole
    let capabilities: SharedSpaceCapabilities
}

// MARK: - Folder & Note Shared Space Metadata (Codable & Backward-Compatible)

enum SpaceInteractionMode: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case editing
    case suggesting
    case viewing
}

struct SpaceEditorAvatar: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: String { (login ?? name).lowercased() }
    let login: String?
    let name: String
    let avatarURL: String?
    let lastEditedAt: Date

    var avatarNSURL: URL? {
        guard let avatarURL, !avatarURL.isEmpty else { return nil }
        return URL(string: avatarURL)
    }

    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return login.map { "@\($0)" } ?? "Collaborator"
    }

    var initials: String {
        let source = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (login ?? "C")
            : name.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = source.split { $0.isWhitespace || $0 == "-" || $0 == "_" }
        if parts.count >= 2 {
            let f = parts[0].first.map(String.init) ?? ""
            let s = parts[1].first.map(String.init) ?? ""
            let joined = (f + s).uppercased()
            if !joined.isEmpty { return joined }
        }
        return String(source.prefix(2)).uppercased()
    }
}

/// Provider-neutral metadata attached optionally to `LibraryFolder.sharedSpace`.
struct SharedSpaceConfig: Codable, Equatable, Hashable, Sendable {
    var provider: String
    var owner: String
    var repo: String
    var branch: String
    var role: SharedSpaceRole
    var visibility: SharedSpaceVisibility
    var lastSyncedCommitSha: String?
    var lastSyncedAt: Date?
    var etag: String?
    var status: SharedSpaceSyncStatus
    var language: String?
    var localMaterializedPath: String?
    var lastErrorMessage: String?
    var preferredMode: SpaceInteractionMode?
    var cachedRecentEditors: [SpaceEditorAvatar]?
    var cachedCollaboratorCount: Int?
    var recentEditorsCommitSha: String?

    var fullName: String { "\(owner)/\(repo)" }

    var webShareURLString: String {
        "\(SharedSpacesConstants.webBaseURL)#space=gh:\(owner)/\(repo)"
    }

    var macShareURLString: String {
        "claritypad://space/gh/\(owner)/\(repo)"
    }

    func noteWebShareURLString(for notePath: String) -> String {
        let encoded = Self.encodeNotePathForURL(notePath)
        return "\(SharedSpacesConstants.webBaseURL)#space=gh:\(owner)/\(repo)/\(encoded)"
    }

    func noteMacShareURLString(for notePath: String) -> String {
        let encoded = Self.encodeNotePathForURL(notePath)
        return "claritypad://space/gh/\(owner)/\(repo)?note=\(encoded)"
    }

    var githubSettingsURL: URL? {
        URL(string: "https://github.com/\(owner)/\(repo)/settings")
    }

    var capabilities: SharedSpaceCapabilities {
        switch role {
        case .owner:
            return SharedSpaceCapabilities(canRead: true, canEditDirect: true, canSuggest: false, canAcceptSuggestions: true, canManagePeople: true)
        case .editor:
            return SharedSpaceCapabilities(canRead: true, canEditDirect: true, canSuggest: false, canAcceptSuggestions: true, canManagePeople: false)
        case .contributor:
            return SharedSpaceCapabilities(canRead: true, canEditDirect: false, canSuggest: true, canAcceptSuggestions: false, canManagePeople: false)
        case .reader:
            return SharedSpaceCapabilities(canRead: true, canEditDirect: false, canSuggest: false, canAcceptSuggestions: false, canManagePeople: false)
        case .invited:
            let isPub = (visibility == .public)
            return SharedSpaceCapabilities(canRead: isPub, canEditDirect: false, canSuggest: isPub, canAcceptSuggestions: false, canManagePeople: false)
        case .noAccess:
            return .none
        }
    }

    var effectiveMode: SpaceInteractionMode {
        if role.canEditDirectly {
            if let preferredMode, preferredMode == .editing || preferredMode == .suggesting {
                return preferredMode
            }
            return .editing
        }
        if role.canSuggestChanges {
            return .suggesting
        }
        return .viewing
    }

    init(
        provider: String = SharedSpacesConstants.defaultProvider,
        owner: String,
        repo: String,
        branch: String = SharedSpacesConstants.defaultBranch,
        role: SharedSpaceRole,
        visibility: SharedSpaceVisibility,
        lastSyncedCommitSha: String? = nil,
        lastSyncedAt: Date? = nil,
        etag: String? = nil,
        status: SharedSpaceSyncStatus = .synced,
        language: String? = nil,
        localMaterializedPath: String? = nil,
        lastErrorMessage: String? = nil,
        preferredMode: SpaceInteractionMode? = nil,
        cachedRecentEditors: [SpaceEditorAvatar]? = nil,
        cachedCollaboratorCount: Int? = nil,
        recentEditorsCommitSha: String? = nil
    ) {
        self.provider = provider
        self.owner = owner
        self.repo = repo
        self.branch = branch
        self.role = role
        self.visibility = visibility
        self.lastSyncedCommitSha = lastSyncedCommitSha
        self.lastSyncedAt = lastSyncedAt
        self.etag = etag
        self.status = status
        self.language = language
        self.localMaterializedPath = localMaterializedPath
        self.lastErrorMessage = lastErrorMessage
        self.preferredMode = preferredMode
        self.cachedRecentEditors = cachedRecentEditors
        self.cachedCollaboratorCount = cachedCollaboratorCount
        self.recentEditorsCommitSha = recentEditorsCommitSha
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        provider = try c.decodeIfPresent(String.self, forKey: .provider) ?? SharedSpacesConstants.defaultProvider
        owner = try c.decode(String.self, forKey: .owner)
        repo = try c.decode(String.self, forKey: .repo)
        branch = try c.decodeIfPresent(String.self, forKey: .branch) ?? SharedSpacesConstants.defaultBranch
        role = try c.decodeIfPresent(SharedSpaceRole.self, forKey: .role) ?? .reader
        visibility = try c.decodeIfPresent(SharedSpaceVisibility.self, forKey: .visibility) ?? .private
        lastSyncedCommitSha = try c.decodeIfPresent(String.self, forKey: .lastSyncedCommitSha)
        lastSyncedAt = try c.decodeIfPresent(Date.self, forKey: .lastSyncedAt)
        etag = try c.decodeIfPresent(String.self, forKey: .etag)
        status = try c.decodeIfPresent(SharedSpaceSyncStatus.self, forKey: .status) ?? .synced
        language = try c.decodeIfPresent(String.self, forKey: .language)
        localMaterializedPath = try c.decodeIfPresent(String.self, forKey: .localMaterializedPath)
        lastErrorMessage = try c.decodeIfPresent(String.self, forKey: .lastErrorMessage)
        preferredMode = try c.decodeIfPresent(SpaceInteractionMode.self, forKey: .preferredMode)
        cachedRecentEditors = try c.decodeIfPresent([SpaceEditorAvatar].self, forKey: .cachedRecentEditors)
        cachedCollaboratorCount = try c.decodeIfPresent(Int.self, forKey: .cachedCollaboratorCount)
        recentEditorsCommitSha = try c.decodeIfPresent(String.self, forKey: .recentEditorsCommitSha)
    }

    private static func encodeNotePathForURL(_ path: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=?+#")
        return path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path
    }
}

/// Optional remote sync metadata attached to `LibraryNote.remote`.
struct SharedNoteRemote: Codable, Equatable, Hashable, Sendable {
    var path: String
    var baseBlobSha: String?
    var lastSyncedAt: Date?
    var conflictPartnerNoteId: String?
    var isConflictLocalCopy: Bool?
    var localOnlyEdit: Bool?
    var lastSeenBlobSha: String?
    var lastEditedByName: String?
    var lastEditedByLogin: String?
    var lastEditedByAvatarURL: String?
    var lastEditedAt: Date?
    var lastEditedBySelf: Bool?
    var pendingSuggestionSentAt: Date?
    var conflictRemoteAuthorName: String?

    var subdirectory: String? {
        guard let slashIdx = path.lastIndex(of: "/") else { return nil }
        let dir = String(path[..<slashIdx])
        return dir.isEmpty ? nil : dir
    }

    init(
        path: String,
        baseBlobSha: String? = nil,
        lastSyncedAt: Date? = nil,
        conflictPartnerNoteId: String? = nil,
        isConflictLocalCopy: Bool? = nil,
        localOnlyEdit: Bool? = nil,
        lastSeenBlobSha: String? = nil,
        lastEditedByName: String? = nil,
        lastEditedByLogin: String? = nil,
        lastEditedByAvatarURL: String? = nil,
        lastEditedAt: Date? = nil,
        lastEditedBySelf: Bool? = nil,
        pendingSuggestionSentAt: Date? = nil,
        conflictRemoteAuthorName: String? = nil
    ) {
        self.path = path
        self.baseBlobSha = baseBlobSha
        self.lastSyncedAt = lastSyncedAt
        self.conflictPartnerNoteId = conflictPartnerNoteId
        self.isConflictLocalCopy = isConflictLocalCopy
        self.localOnlyEdit = localOnlyEdit
        self.lastSeenBlobSha = lastSeenBlobSha
        self.lastEditedByName = lastEditedByName
        self.lastEditedByLogin = lastEditedByLogin
        self.lastEditedByAvatarURL = lastEditedByAvatarURL
        self.lastEditedAt = lastEditedAt
        self.lastEditedBySelf = lastEditedBySelf
        self.pendingSuggestionSentAt = pendingSuggestionSentAt
        self.conflictRemoteAuthorName = conflictRemoteAuthorName
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        path = try c.decode(String.self, forKey: .path)
        baseBlobSha = try c.decodeIfPresent(String.self, forKey: .baseBlobSha)
        lastSyncedAt = try c.decodeIfPresent(Date.self, forKey: .lastSyncedAt)
        conflictPartnerNoteId = try c.decodeIfPresent(String.self, forKey: .conflictPartnerNoteId)
        isConflictLocalCopy = try c.decodeIfPresent(Bool.self, forKey: .isConflictLocalCopy)
        localOnlyEdit = try c.decodeIfPresent(Bool.self, forKey: .localOnlyEdit)
        lastSeenBlobSha = try c.decodeIfPresent(String.self, forKey: .lastSeenBlobSha)
        lastEditedByName = try c.decodeIfPresent(String.self, forKey: .lastEditedByName)
        lastEditedByLogin = try c.decodeIfPresent(String.self, forKey: .lastEditedByLogin)
        lastEditedByAvatarURL = try c.decodeIfPresent(String.self, forKey: .lastEditedByAvatarURL)
        lastEditedAt = try c.decodeIfPresent(Date.self, forKey: .lastEditedAt)
        lastEditedBySelf = try c.decodeIfPresent(Bool.self, forKey: .lastEditedBySelf)
        pendingSuggestionSentAt = try c.decodeIfPresent(Date.self, forKey: .pendingSuggestionSentAt)
        conflictRemoteAuthorName = try c.decodeIfPresent(String.self, forKey: .conflictRemoteAuthorName)
    }
}

// MARK: - Note Types, Status & Manifest (D7, §3)

enum SpaceNoteType: String, Codable, CaseIterable, Identifiable, Equatable, Hashable, Sendable {
    case lectureNotes = "lecture-notes"
    case examAnalysis = "exam-analysis"
    case solvedProblems = "solved-problems"
    case questionBank = "question-bank"
    case summary = "summary"
    case flashcards = "flashcards"
    case sourceTranscript = "source-transcript"
    case openQuestions = "open-questions"
    case other = "other"

    var id: String { rawValue }
}

enum SpaceNoteStatus: String, Codable, CaseIterable, Identifiable, Equatable, Hashable, Sendable {
    case draft = "draft"
    case needsReview = "needs-review"
    case reviewed = "reviewed"

    var id: String { rawValue }
}

struct SpaceManifest: Codable, Equatable, Sendable {
    static let currentSchema = 1

    var schema: Int
    var name: String
    var language: String
    var createdWith: String
    var noteTypes: [String]

    init(
        schema: Int = currentSchema,
        name: String,
        language: String,
        createdWith: String = "ClarityPad",
        noteTypes: [String] = SpaceNoteType.allCases.map(\.rawValue)
    ) {
        self.schema = schema
        self.name = name
        self.language = language
        self.createdWith = createdWith
        self.noteTypes = noteTypes
    }
}

// MARK: - Auth, History, Suggestions, Collaborators, Conflicts, External Changes & AI Pack

struct GitHubAccountSession: Codable, Equatable, Sendable {
    let login: String
    let name: String?
    let avatarURL: String?
    let scopes: [String]
    let isPublicOnly: Bool

    var handle: String { "@\(login)" }

    var avatarNSURL: URL? {
        guard let avatarURL, !avatarURL.isEmpty else { return nil }
        return URL(string: avatarURL)
    }

    var displayLabel: String {
        if let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
            return trimmed
        }
        return login
    }

    var initials: String {
        let source = displayLabel
        let words = source.split { $0.isWhitespace || $0 == "-" || $0 == "_" }
        if words.count >= 2 {
            let first = words[0].first.map(String.init) ?? ""
            let second = words[1].first.map(String.init) ?? ""
            let combined = (first + second).uppercased()
            if !combined.isEmpty { return combined }
        }
        return String(source.prefix(2)).uppercased()
    }

    var profileURL: URL? {
        URL(string: "https://github.com/\(login)")
    }

    var manageAccessURL: URL {
        URL(string: "https://github.com/settings/applications")!
    }
}

struct DeviceCodeChallenge: Codable, Equatable, Sendable {
    let deviceCode: String
    let userCode: String
    let verificationURI: String
    let expiresIn: Int
    let interval: Int

    var verificationURL: URL? {
        URL(string: verificationURI)
    }
}

/// Action initiated while signed out that resumes automatically after sign-in succeeds (§5.1-A).
enum PendingAuthAction: Equatable, Sendable {
    case share(folderId: String)
    case invite(folderId: String)
    case join(target: SpaceJoinTarget)
    case suggest(noteId: String)
    case newSharedFolder
}

struct SpaceCommit: Identifiable, Codable, Equatable, Sendable {
    var id: String { sha }
    let sha: String
    let message: String
    let authorName: String
    let authorLogin: String?
    let authorAvatarURL: String?
    let date: Date

    var authorAvatarNSURL: URL? {
        guard let authorAvatarURL, !authorAvatarURL.isEmpty else { return nil }
        return URL(string: authorAvatarURL)
    }

    var displayAuthor: String {
        let trimmed = authorName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return authorLogin.map { "@\($0)" } ?? "Collaborator"
    }

    /// Plain-language activity description for §5.8 Version History (zero Git jargon).
    func humanSummary(language: AppLanguage) -> String {
        let firstLine = message
            .split(separator: "\n", maxSplits: 1)
            .first
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        let lower = firstLine.lowercased()

        if lower.hasPrefix("restore ") || lower.hasPrefix("restored ") {
            switch language {
            case .english: return "Restored earlier version"
            case .turkish: return "Önceki sürüm geri yüklendi"
            case .german: return "Frühere Version wiederhergestellt"
            }
        }

        if lower.hasPrefix("create space ") || lower == "initial commit" {
            switch language {
            case .english: return "Created shared folder"
            case .turkish: return "Paylaşılan klasör oluşturuldu"
            case .german: return "Geteilter Ordner erstellt"
            }
        }

        if lower.hasPrefix("merge pull request #") || lower.hasPrefix("accept suggestion") || lower.contains("suggestion from @") {
            let suggestionAuthor: String? = {
                if let range = message.range(of: #"Suggestion from @?([A-Za-z0-9-]+)"#, options: [.regularExpression, .caseInsensitive]) {
                    return String(message[range])
                        .replacingOccurrences(of: "Suggestion from ", with: "", options: .caseInsensitive)
                        .replacingOccurrences(of: "@", with: "")
                }
                if let range = firstLine.range(of: #"from @?([A-Za-z0-9-]+)"#, options: [.regularExpression, .caseInsensitive]) {
                    return String(firstLine[range])
                        .replacingOccurrences(of: "from ", with: "", options: .caseInsensitive)
                        .replacingOccurrences(of: "@", with: "")
                }
                return nil
            }()
            if let raw = suggestionAuthor, !raw.isEmpty {
                switch language {
                case .english: return "Suggestion from @\(raw) accepted"
                case .turkish: return "@\(raw) önerisi kabul edildi"
                case .german: return "Vorschlag von @\(raw) angenommen"
                }
            }
            switch language {
            case .english: return "Suggestion accepted"
            case .turkish: return "Öneri kabul edildi"
            case .german: return "Vorschlag angenommen"
            }
        }

        if firstLine.range(of: #"\(#\d+\)$"#, options: .regularExpression) != nil {
            if let login = authorLogin, !login.isEmpty {
                switch language {
                case .english: return "Suggestion from @\(login) accepted"
                case .turkish: return "@\(login) önerisi kabul edildi"
                case .german: return "Vorschlag von @\(login) angenommen"
                }
            }
            switch language {
            case .english: return "Suggestion accepted"
            case .turkish: return "Öneri kabul edildi"
            case .german: return "Vorschlag angenommen"
            }
        }

        if lower.hasPrefix("update ") || lower.isEmpty {
            switch language {
            case .english: return "Edited"
            case .turkish: return "Düzenlendi"
            case .german: return "Bearbeitet"
            }
        }

        let editedFallback: String
        switch language {
        case .english: editedFallback = "Edited"
        case .turkish: editedFallback = "Düzenlendi"
        case .german: editedFallback = "Bearbeitet"
        }
        return SharedSpaceError.sanitizeUserFacingDetail(firstLine, fallback: editedFallback)
    }

    /// Groups commits into **Today / Yesterday / date** buckets (§5.8), preserving reverse-chronological order.
    static func groupByDay(
        _ commits: [SpaceCommit],
        language: AppLanguage,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> [SpaceCommitHistoryGroup] {
        guard !commits.isEmpty else { return [] }

        let todayLabel: String
        let yesterdayLabel: String
        switch language {
        case .english:
            todayLabel = "Today"
            yesterdayLabel = "Yesterday"
        case .turkish:
            todayLabel = "Bugün"
            yesterdayLabel = "Dün"
        case .german:
            todayLabel = "Heute"
            yesterdayLabel = "Gestern"
        }

        let yesterdayRef = calendar.date(byAdding: .day, value: -1, to: referenceDate)
        let dateFormatter = DateFormatter()
        dateFormatter.calendar = calendar
        dateFormatter.timeZone = calendar.timeZone
        dateFormatter.locale = language.locale
        dateFormatter.dateStyle = .medium
        dateFormatter.timeStyle = .none

        let isoDayFormatter = DateFormatter()
        isoDayFormatter.calendar = calendar
        isoDayFormatter.timeZone = calendar.timeZone
        isoDayFormatter.locale = Locale(identifier: "en_US_POSIX")
        isoDayFormatter.dateFormat = "yyyy-MM-dd"

        var bucketOrder: [String] = []
        var titlesByKey: [String: String] = [:]
        var commitsByKey: [String: [SpaceCommit]] = [:]

        for commit in commits {
            let dayStart = calendar.startOfDay(for: commit.date)
            let key: String
            let title: String
            if calendar.isDate(dayStart, inSameDayAs: referenceDate) {
                key = "today"
                title = todayLabel
            } else if let yesterdayRef, calendar.isDate(dayStart, inSameDayAs: yesterdayRef) {
                key = "yesterday"
                title = yesterdayLabel
            } else {
                key = isoDayFormatter.string(from: dayStart)
                title = dateFormatter.string(from: dayStart)
            }

            if titlesByKey[key] == nil {
                bucketOrder.append(key)
                titlesByKey[key] = title
            }
            commitsByKey[key, default: []].append(commit)
        }

        return bucketOrder.map { key in
            SpaceCommitHistoryGroup(
                id: key,
                title: titlesByKey[key] ?? key,
                commits: commitsByKey[key] ?? []
            )
        }
    }
}

struct SpaceCommitHistoryGroup: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let commits: [SpaceCommit]
}

struct SpaceSuggestionFile: Identifiable, Codable, Equatable, Sendable {
    var id: String { path }
    let path: String
    let status: String
    var baseContent: String
    var proposedContent: String
    let patch: String?
}

struct SpaceSuggestion: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let number: Int?
    let title: String
    let message: String
    let authorLogin: String
    let authorAvatarURL: String?
    let createdAt: Date
    let state: String
    let headRef: String?
    let headRepoFullName: String?
    let mergeable: Bool?
    let mergeableState: String?
    var files: [SpaceSuggestionFile]
    let isOfflineFile: Bool
    let targetPath: String?

    var hasConflict: Bool {
        if let mergeable, !mergeable { return true }
        return mergeableState == "dirty"
    }
}

struct SpaceCollaborator: Identifiable, Codable, Equatable, Sendable {
    let id: Int
    let login: String
    let avatarURL: String?
    let role: SharedSpaceRole
    let isPendingInvitation: Bool
    let invitationId: Int?
    let inviteeEmail: String?
    let createdAt: Date?
}

struct SpaceInvitation: Identifiable, Codable, Equatable, Sendable {
    let id: Int
    let owner: String
    let repo: String
    let inviterLogin: String
    let permissions: String
    let createdAt: Date

    var fullName: String { "\(owner)/\(repo)" }
}

enum SpaceConflictResolution: String, Equatable, Sendable {
    case keepMine
    case keepTheirs
    case keepBoth
}

struct SpaceConflictPair: Identifiable, Equatable, Sendable {
    var id: String { "\(remoteNoteId)::\(localCopyNoteId)" }
    let folderId: String
    let remoteNoteId: String
    let localCopyNoteId: String
    let remotePath: String
    let title: String
    let remoteContent: String
    let localContent: String
    let baseContent: String?
    let remoteAuthorName: String?

    init(
        folderId: String,
        remoteNoteId: String,
        localCopyNoteId: String,
        remotePath: String,
        title: String,
        remoteContent: String,
        localContent: String,
        baseContent: String?,
        remoteAuthorName: String? = nil
    ) {
        self.folderId = folderId
        self.remoteNoteId = remoteNoteId
        self.localCopyNoteId = localCopyNoteId
        self.remotePath = remotePath
        self.title = title
        self.remoteContent = remoteContent
        self.localContent = localContent
        self.baseContent = baseContent
        self.remoteAuthorName = remoteAuthorName
    }

    var displayRemoteAuthor: String {
        if let trimmed = remoteAuthorName?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
            return trimmed
        }
        return "Collaborator"
    }
}

struct SpaceExternalChange: Identifiable, Equatable, Sendable {
    enum Kind: String, Equatable, Sendable {
        case added
        case modified
        case deleted
    }

    var id: String { "\(folderId)::\(relativePath)" }
    let folderId: String
    let relativePath: String
    let kind: Kind
    let oldContent: String
    let newContent: String
    let detectedAt: Date
}

struct SpacePromptTemplate: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let path: String
    let content: String
}

struct SpaceAIPack: Equatable, Sendable {
    let markdown: String
    let estimatedTokens: Int
    let exceedsRecommendedLimit: Bool
    let includedNoteCount: Int

    /// Plain-language word estimate for UI display (§5.10: "≈ 12,000 words of context").
    var estimatedWords: Int {
        max(1, markdown.split { $0.isWhitespace || $0.isNewline }.count)
    }
}

struct ParsedAINoteDraft: Equatable, Sendable {
    let title: String
    let noteType: SpaceNoteType?
    let status: SpaceNoteStatus?
    let suggestedFilename: String
    let content: String
    let hasFrontmatter: Bool
}

struct SpaceJoinPreviewNote: Identifiable, Equatable, Sendable {
    var id: String { path }
    let path: String
    let title: String
    let summary: String
    let content: String

    /// Subdirectory breadcrumb for nested files (e.g. `docs/README` for `docs/README.md`, `nil` at root, §4.3).
    var subtitlePath: String? {
        guard path.contains("/") else { return nil }
        return path.lowercased().hasSuffix(".md") ? String(path.dropLast(3)) : path
    }
}

struct SpaceJoinPreview: Equatable, Sendable {
    let target: SpaceJoinTarget
    let displayName: String
    let description: String
    let visibility: SharedSpaceVisibility
    let branch: String
    let language: String
    let role: SharedSpaceRole
    let capabilities: SharedSpaceCapabilities
    let pendingInvitation: SpaceInvitation?
    let headCommitSha: String?
    let previewNotes: [SpaceJoinPreviewNote]
    let noteCount: Int
    let isAlreadyInLibrary: Bool
    let existingFolderId: String?
    let ownerAvatarURL: String?
    let updatedAt: Date?
    let hasClarityPadConfig: Bool

    var ownerLogin: String { target.owner }

    var ownerAvatarNSURL: URL? {
        guard let ownerAvatarURL, !ownerAvatarURL.isEmpty else { return nil }
        return URL(string: ownerAvatarURL)
    }

    init(
        target: SpaceJoinTarget,
        displayName: String,
        description: String,
        visibility: SharedSpaceVisibility,
        branch: String,
        language: String,
        role: SharedSpaceRole,
        capabilities: SharedSpaceCapabilities,
        pendingInvitation: SpaceInvitation?,
        headCommitSha: String?,
        previewNotes: [SpaceJoinPreviewNote],
        noteCount: Int,
        isAlreadyInLibrary: Bool,
        existingFolderId: String?,
        ownerAvatarURL: String? = nil,
        updatedAt: Date? = nil,
        hasClarityPadConfig: Bool = true
    ) {
        self.target = target
        self.displayName = displayName
        self.description = description
        self.visibility = visibility
        self.branch = branch
        self.language = language
        self.role = role
        self.capabilities = capabilities
        self.pendingInvitation = pendingInvitation
        self.headCommitSha = headCommitSha
        self.previewNotes = previewNotes
        self.noteCount = noteCount
        self.isAlreadyInLibrary = isAlreadyInLibrary
        self.existingFolderId = existingFolderId
        self.ownerAvatarURL = ownerAvatarURL
        self.updatedAt = updatedAt
        self.hasClarityPadConfig = hasClarityPadConfig
    }
}

// MARK: - Invite Input Classification & Profile DTOs (§4.4, §5.3)

enum SpaceInviteInputKind: Equatable, Sendable {
    case empty
    case username(String)
    case email(String)
}

struct GitHubUserProfile: Identifiable, Codable, Equatable, Sendable {
    let id: Int
    let login: String
    let name: String?
    let avatarURL: String?

    var handle: String { "@\(login)" }

    var avatarNSURL: URL? {
        guard let avatarURL, !avatarURL.isEmpty else { return nil }
        return URL(string: avatarURL)
    }

    var displayLabel: String {
        if let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
            return trimmed
        }
        return login
    }
}

enum SpaceEmailLookupResult: Equatable, Sendable {
    case uniqueMatch(GitHubUserProfile)
    case noUniqueMatch(email: String)
}

struct SpaceAccessRequest: Identifiable, Codable, Equatable, Sendable {
    var id: String { login.lowercased() }
    let folderId: String
    let login: String
    let name: String?
    let avatarURL: String?
    let requestedAt: Date

    var handle: String { "@\(login)" }

    var avatarNSURL: URL? {
        guard let avatarURL, !avatarURL.isEmpty else { return nil }
        return URL(string: avatarURL)
    }

    var displayLabel: String {
        if let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
            return trimmed
        }
        return login
    }
}

enum SpaceInviteClassifier {
    /// Classifies Invite input strictly per §4.4:
    /// - empty/whitespace -> `.empty`
    /// - contains `@` with non-empty local part and domain containing `.` -> `.email`
    /// - otherwise -> `.username` (leading `@` stripped)
    static func classify(_ rawInput: String) -> SpaceInviteInputKind {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .empty }

        let parts = trimmed.split(separator: "@", omittingEmptySubsequences: false)
        if parts.count == 2 {
            let local = String(parts[0])
            let domain = String(parts[1])
            if !local.isEmpty,
               !domain.isEmpty,
               !local.contains(where: \.isWhitespace),
               !domain.contains(where: \.isWhitespace),
               domain.contains("."),
               !domain.hasPrefix("."),
               !domain.hasSuffix(".") {
                return .email(trimmed)
            }
        }

        let cleanedUsername = trimmed.hasPrefix("@") ? String(trimmed.dropFirst()) : trimmed
        return cleanedUsername.isEmpty ? .empty : .username(cleanedUsername)
    }

    /// Strict GitHub username validation (`[A-Za-z0-9-]`, 1...39 chars, never leading/trailing hyphen).
    static func isValidGitHubUsername(_ raw: String) -> Bool {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned.count <= 39 else { return false }
        guard !cleaned.hasPrefix("-"), !cleaned.hasSuffix("-") else { return false }
        for scalar in cleaned.unicodeScalars {
            let ok = (scalar.value >= 48 && scalar.value <= 57)     // 0-9
                || (scalar.value >= 65 && scalar.value <= 90)       // A-Z
                || (scalar.value >= 97 && scalar.value <= 122)      // a-z
                || scalar == "-"
            if !ok { return false }
        }
        return true
    }

    /// Validates & sanitizes an incoming `?request=@username` parameter so untrusted links
    /// can never inject invalid characters, paths, or markup.
    static func sanitizeAccessRequester(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let decoded = (raw.removingPercentEncoding ?? raw).trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = decoded.hasPrefix("@") ? String(decoded.dropFirst()) : decoded
        guard isValidGitHubUsername(stripped) else { return nil }
        return stripped
    }

    /// Builds a clean `mailto:` URL for inviting someone by e-mail without Git jargon (§5.3-B).
    static func mailtoInviteURL(
        email: String,
        folderName: String,
        inviteURL: String,
        language: AppLanguage
    ) -> URL? {
        let body = SpaceTemplates.localizedShareInviteMessage(
            folderName: folderName,
            url: inviteURL,
            language: language
        )
        let subject: String
        switch language {
        case .english: subject = "ClarityPad notes: \(folderName)"
        case .turkish: subject = "ClarityPad notları: \(folderName)"
        case .german: subject = "ClarityPad-Notizen: \(folderName)"
        }
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = email.trimmingCharacters(in: .whitespacesAndNewlines)
        components.queryItems = [
            URLQueryItem(name: "subject", value: subject),
            URLQueryItem(name: "body", value: body),
        ]
        return components.url
    }
}

// MARK: - Join Target Parser

/// Parses all supported ClarityPad shared folder link & shorthand formats:
/// - `claritypad://space/gh/<owner>/<repo>` (+ optional `?note=<path>` & `?request=@<user>`)
/// - `claritypad2://space/gh/<owner>/<repo>` (+ optional `?note=<path>` & `?request=@<user>`)
/// - `https://akifulutas.github.io/claritypad/#space=gh:<owner>/<repo>` (+ optional `/<path>`, `?note=`, `&request=@<user>`)
/// - `https://github.com/<owner>/<repo>` (+ optional `?request=@<user>`)
/// - `gh:<owner>/<repo>` (+ optional `/<path>`)
/// - `<owner>/<repo>`
struct SpaceJoinTarget: Equatable, Hashable, Codable, Sendable {
    let provider: String
    let owner: String
    let repo: String
    let notePath: String?
    let requesterLogin: String?

    init(
        provider: String = SharedSpacesConstants.defaultProvider,
        owner: String,
        repo: String,
        notePath: String? = nil,
        requesterLogin: String? = nil
    ) {
        self.provider = provider
        self.owner = owner
        self.repo = repo
        self.notePath = notePath
        self.requesterLogin = requesterLogin
    }

    var fullName: String { "\(owner)/\(repo)" }

    var webShareURLString: String {
        "\(SharedSpacesConstants.webBaseURL)#space=gh:\(owner)/\(repo)"
    }

    var macShareURLString: String {
        "claritypad://space/gh/\(owner)/\(repo)"
    }

    func webRequestAccessURLString(requesterLogin: String) -> String {
        let clean = SpaceInviteClassifier.sanitizeAccessRequester(requesterLogin) ?? requesterLogin
        return "\(webShareURLString)&request=@\(clean)"
    }

    func macRequestAccessURLString(requesterLogin: String) -> String {
        let clean = SpaceInviteClassifier.sanitizeAccessRequester(requesterLogin) ?? requesterLogin
        return "\(macShareURLString)?request=@\(clean)"
    }

    /// Detects explicit ClarityPad invite/request links on the clipboard (or inside a pasted chat message),
    /// while ignoring arbitrary plain `word/word` text to avoid false positives (§4.2).
    static func detectClipboardInviteTarget(_ clipboardText: String?) -> SpaceJoinTarget? {
        guard let clipboardText else { return nil }
        let bounded = String(clipboardText.prefix(8_192)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bounded.isEmpty else { return nil }

        let pattern = #"(?:claritypad2?://[^\s<>\"'`]+|https?://[^\s<>\"'`]+|#space=(?:gh|github):[^\s<>\"'`]+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let nsRange = NSRange(bounded.startIndex..<bounded.endIndex, in: bounded)
        for match in regex.matches(in: bounded, options: [], range: nsRange) {
            guard let range = Range(match.range, in: bounded) else { continue }
            var candidate = String(bounded[range])
            while let last = candidate.last, [".", ",", ";", ")", "]", "!"].contains(String(last)) {
                candidate.removeLast()
            }
            let lower = candidate.lowercased()
            let isExplicitClarityInvite = lower.hasPrefix("claritypad://")
                || lower.hasPrefix("claritypad2://")
                || lower.contains("#space=")
                || (lower.contains("github.com/") && lower.contains("request="))
            guard isExplicitClarityInvite, let parsed = parse(candidate) else {
                continue
            }
            return parsed
        }
        return nil
    }

    static func parse(_ rawInput: String) -> SpaceJoinTarget? {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // 1. Custom URL scheme:
        //    - claritypad://space/gh/<owner>/<repo>?note=<path>&request=@<user>
        //    - claritypad2://space/gh/<owner>/<repo>?note=<path>&request=@<user>
        //    - claritypad2://open?space=gh:<owner>/<repo>&note=<path>&request=@<user>
        if let components = URLComponents(string: trimmed),
           let scheme = components.scheme?.lowercased(),
           (scheme == "claritypad" || scheme == "claritypad2") {
            let host = components.host?.lowercased() ?? ""
            if (host == "open" || host == "space" || host.isEmpty),
               let rawSpaceParam = components.queryItems?.first(where: { $0.name == "space" })?.value {
                let decodedSpace = rawSpaceParam.removingPercentEncoding ?? rawSpaceParam
                if let parsed = parseShorthand(decodedSpace) {
                    let queryNote = components.queryItems?.first(where: { $0.name == "note" })?.value
                    let queryRequester = SpaceInviteClassifier.sanitizeAccessRequester(
                        components.queryItems?.first(where: { $0.name == "request" })?.value
                    )
                    return SpaceJoinTarget(
                        provider: parsed.provider,
                        owner: parsed.owner,
                        repo: parsed.repo,
                        notePath: parsed.notePath ?? sanitizeOptionalNotePath(queryNote),
                        requesterLogin: queryRequester ?? parsed.requesterLogin
                    )
                }
            }
            var segments = components.path.split(separator: "/").map(String.init)
            if host == "space" {
                // claritypad://space/gh/<owner>/<repo>
                if segments.first?.lowercased() == "gh" || segments.first?.lowercased() == "github" {
                    segments.removeFirst()
                }
            } else if host == "gh" || host == "github" {
                // claritypad://gh/<owner>/<repo>
            } else {
                return nil
            }
            guard segments.count >= 2 else { return nil }
            let owner = segments[0]
            let repo = stripGitSuffix(segments[1])
            guard isValidGitHubSlug(owner), isValidGitHubSlug(repo) else { return nil }

            var rawNote = components.queryItems?.first(where: { $0.name == "note" })?.value
            if rawNote == nil && segments.count > 2 {
                rawNote = segments.dropFirst(2).joined(separator: "/")
            }
            let validatedNote = sanitizeOptionalNotePath(rawNote)
            let requester = SpaceInviteClassifier.sanitizeAccessRequester(
                components.queryItems?.first(where: { $0.name == "request" })?.value
            )
            return SpaceJoinTarget(
                provider: SharedSpacesConstants.defaultProvider,
                owner: owner,
                repo: repo,
                notePath: validatedNote,
                requesterLogin: requester
            )
        }

        // 2. Web share link with hash: https://akifulutas.github.io/claritypad/#space=gh:<owner>/<repo>[/<path>][&request=@<user>]
        if let components = URLComponents(string: trimmed),
           let scheme = components.scheme?.lowercased(),
           (scheme == "https" || scheme == "http") {
            let queryNote = components.queryItems?.first(where: { $0.name == "note" })?.value
            let queryRequester = SpaceInviteClassifier.sanitizeAccessRequester(
                components.queryItems?.first(where: { $0.name == "request" })?.value
            )

            if let fragment = components.fragment, !fragment.isEmpty {
                let fragParts = fragment.split(separator: "&")
                var parsedSpace: SpaceJoinTarget? = nil
                var fragRequester: String? = nil
                var fragNote: String? = nil

                for part in fragParts {
                    let s = String(part)
                    if s.hasPrefix("space=") {
                        let value = String(s.dropFirst("space=".count))
                        let decoded = value.removingPercentEncoding ?? value
                        parsedSpace = parseShorthand(decoded)
                    } else if s.hasPrefix("request=") {
                        let value = String(s.dropFirst("request=".count))
                        let decoded = value.removingPercentEncoding ?? value
                        fragRequester = SpaceInviteClassifier.sanitizeAccessRequester(decoded)
                    } else if s.hasPrefix("note=") {
                        let value = String(s.dropFirst("note=".count))
                        let decoded = value.removingPercentEncoding ?? value
                        fragNote = sanitizeOptionalNotePath(decoded)
                    }
                }

                if let parsed = parsedSpace {
                    let finalNote = parsed.notePath ?? fragNote ?? sanitizeOptionalNotePath(queryNote)
                    let finalRequester = fragRequester ?? parsed.requesterLogin ?? queryRequester
                    return SpaceJoinTarget(
                        provider: parsed.provider,
                        owner: parsed.owner,
                        repo: parsed.repo,
                        notePath: finalNote,
                        requesterLogin: finalRequester
                    )
                }
            }
            // Also support direct GitHub repo URL: https://github.com/<owner>/<repo>
            if components.host?.lowercased() == "github.com" {
                let segments = components.path.split(separator: "/").map(String.init)
                guard segments.count >= 2 else { return nil }
                let owner = segments[0]
                let repo = stripGitSuffix(segments[1])
                guard isValidGitHubSlug(owner), isValidGitHubSlug(repo) else { return nil }
                var notePath: String? = nil
                if segments.count >= 5 && segments[2] == "blob" {
                    notePath = sanitizeOptionalNotePath(segments.dropFirst(4).joined(separator: "/"))
                }
                return SpaceJoinTarget(
                    provider: SharedSpacesConstants.defaultProvider,
                    owner: owner,
                    repo: repo,
                    notePath: notePath,
                    requesterLogin: queryRequester
                )
            }
            return nil
        }

        // 3. Shorthand: gh:<owner>/<repo>[/<path>] or <owner>/<repo>
        return parseShorthand(trimmed)
    }

    private static func parseShorthand(_ input: String) -> SpaceJoinTarget? {
        var working = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if working.hasPrefix("#") {
            working.removeFirst()
        }
        var extraRequester: String? = nil
        var extraNote: String? = nil
        if working.lowercased().hasPrefix("space=") {
            working = String(working.dropFirst("space=".count))
            if !working.contains("?") {
                if let ampIdx = working.firstIndex(of: "&") {
                    let tail = String(working[working.index(after: ampIdx)...])
                    for part in tail.split(separator: "&") {
                        let kv = part.split(separator: "=", maxSplits: 1)
                        if kv.count == 2 {
                            let val = String(kv[1]).removingPercentEncoding ?? String(kv[1])
                            if kv[0] == "request" {
                                extraRequester = SpaceInviteClassifier.sanitizeAccessRequester(val)
                            } else if kv[0] == "note" {
                                extraNote = val
                            }
                        }
                    }
                    working = String(working[..<ampIdx])
                }
                working = working.removingPercentEncoding ?? working
            }
        }
        var provider = SharedSpacesConstants.defaultProvider
        if working.lowercased().hasPrefix("gh:") {
            working = String(working.dropFirst(3))
            provider = "github"
        } else if working.lowercased().hasPrefix("github:") {
            working = String(working.dropFirst(7))
            provider = "github"
        }

        var queryNote: String? = extraNote
        var queryRequester: String? = extraRequester
        if let qIdx = working.firstIndex(of: "?") {
            let query = String(working[working.index(after: qIdx)...])
            working = String(working[..<qIdx])
            for pair in query.split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1)
                if kv.count == 2 {
                    let val = String(kv[1]).removingPercentEncoding ?? String(kv[1])
                    if kv[0] == "note" {
                        queryNote = val
                    } else if kv[0] == "request" {
                        queryRequester = SpaceInviteClassifier.sanitizeAccessRequester(val)
                    }
                }
            }
        }

        let segments = working.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard segments.count >= 2 else { return nil }
        let owner = segments[0]
        let repo = stripGitSuffix(segments[1])
        guard isValidGitHubSlug(owner), isValidGitHubSlug(repo) else { return nil }

        let extraPath: String?
        if segments.count > 2 {
            let joined = segments.dropFirst(2).joined(separator: "/")
            extraPath = joined.removingPercentEncoding ?? joined
        } else {
            extraPath = queryNote
        }

        return SpaceJoinTarget(
            provider: provider,
            owner: owner,
            repo: repo,
            notePath: sanitizeOptionalNotePath(extraPath),
            requesterLogin: queryRequester
        )
    }

    private static func stripGitSuffix(_ repo: String) -> String {
        repo.hasSuffix(".git") ? String(repo.dropLast(4)) : repo
    }

    private static func isValidGitHubSlug(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= 100, value != ".", !value.contains("..") else { return false }
        for scalar in value.unicodeScalars {
            let ok = (scalar.value >= 48 && scalar.value <= 57)     // 0-9
                || (scalar.value >= 65 && scalar.value <= 90)       // A-Z
                || (scalar.value >= 97 && scalar.value <= 122)      // a-z
                || scalar == "-" || scalar == "_" || scalar == "."
            if !ok { return false }
        }
        return true
    }

    private static func sanitizeOptionalNotePath(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let decoded = (raw.removingPercentEncoding ?? raw).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !decoded.isEmpty else { return nil }
        return SpacePathValidator.validateNotePath(decoded).isValid ? decoded : nil
    }
}

// MARK: - Slugging & Path Validation (Matches frontmatter-and-paths.json 100%)

struct SpacePathValidation: Equatable, Sendable {
    let isValid: Bool
    let directory: String?
    let basename: String?
}

enum SpacePathValidator {

    /// Transliterates Turkish/German characters prior to NFD diacritic stripping:
    /// `ı->i`, `İ->i`, `ğ/Ğ->g`, `ş/Ş->s`, `ç/Ç->c`, `ö/Ö->o`, `ü/Ü->u`, `ä/Ä->a`, `ß->ss`.
    /// Then lowercases, maps non-`[a-z0-9]` runs to `-`, collapses and trims `-`.
    static func slugify(_ input: String, fallback: String) -> String {
        var mapped = ""
        mapped.reserveCapacity(input.count + 8)
        for ch in input {
            switch ch {
            case "ı", "İ": mapped.append("i")
            case "ğ", "Ğ": mapped.append("g")
            case "ş", "Ş": mapped.append("s")
            case "ç", "Ç": mapped.append("c")
            case "ö", "Ö": mapped.append("o")
            case "ü", "Ü": mapped.append("u")
            case "ä", "Ä": mapped.append("a")
            case "ß": mapped.append("ss")
            default: mapped.append(ch)
            }
        }

        let decomposed = mapped.decomposedStringWithCanonicalMapping.lowercased()
        var result = ""
        result.reserveCapacity(decomposed.count)
        var lastWasHyphen = true

        for scalar in decomposed.unicodeScalars {
            // Skip combining diacritical marks (Mn)
            if scalar.properties.generalCategory == .nonspacingMark {
                continue
            }
            let v = scalar.value
            if (v >= 97 && v <= 122) || (v >= 48 && v <= 57) {
                result.append(Character(scalar))
                lastWasHyphen = false
            } else if !lastWasHyphen {
                result.append("-")
                lastWasHyphen = true
            }
        }

        while result.hasSuffix("-") {
            result.removeLast()
        }
        return result.isEmpty ? fallback : result
    }

    /// Repository name slugging per D11: lowercase ASCII slug (`a-z0-9-`), fallback `claritypad-space`,
    /// appending `-2`, `-3`, ... on collision with `existing`.
    static func slugifyRepoName(_ input: String, existing: [String] = []) -> String {
        let base = slugify(input, fallback: "claritypad-space")
        let taken = Set(existing.map { $0.lowercased() })
        if !taken.contains(base.lowercased()) {
            return base
        }
        var suffix = 2
        while taken.contains("\(base)-\(suffix)".lowercased()) {
            suffix += 1
        }
        return "\(base)-\(suffix)"
    }

    /// Note filename slugging: lowercase ASCII slug + `.md`, fallback `untitled.md`.
    static func slugifyNoteFilename(_ title: String) -> String {
        "\(slugify(title, fallback: "untitled")).md"
    }

    /// Validates a repo-relative note path against traversal, absolute paths, hidden files,
    /// swap/temp files, `.DS_Store`, and non-Markdown extensions.
    static func validateNotePath(_ path: String) -> SpacePathValidation {
        guard !path.isEmpty,
              !path.hasPrefix("/"),
              !path.hasPrefix("\\"),
              !path.contains("\\"),
              !path.contains("\0") else {
            return SpacePathValidation(isValid: false, directory: nil, basename: nil)
        }

        let segments = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !segments.isEmpty else {
            return SpacePathValidation(isValid: false, directory: nil, basename: nil)
        }

        for segment in segments {
            if segment.isEmpty || segment == "." || segment == ".." || segment.hasPrefix(".") {
                return SpacePathValidation(isValid: false, directory: nil, basename: nil)
            }
        }

        let basename = segments.last!
        let lowerBase = basename.lowercased()
        if basename.hasPrefix("~") || basename.hasPrefix("#") || basename.hasSuffix("~")
            || lowerBase == ".ds_store"
            || lowerBase.hasSuffix(".swp") || lowerBase.hasSuffix(".swo") || lowerBase.hasSuffix(".tmp") {
            return SpacePathValidation(isValid: false, directory: nil, basename: nil)
        }

        guard lowerBase.hasSuffix(".md"), basename.count > 3 else {
            return SpacePathValidation(isValid: false, directory: nil, basename: nil)
        }

        let dir = segments.count > 1 ? segments.dropLast().joined(separator: "/") : ""
        return SpacePathValidation(isValid: true, directory: dir, basename: basename)
    }

    /// Validates a `.claritypad/**` metadata path against traversal and swap/junk files.
    static func isValidMetadataPath(_ path: String) -> Bool {
        guard path.hasPrefix(SharedSpacesConstants.metadataPrefix),
              !path.contains("\\"),
              !path.contains("\0") else {
            return false
        }
        let rest = String(path.dropFirst(SharedSpacesConstants.metadataPrefix.count))
        guard !rest.isEmpty else { return false }
        let segments = rest.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !segments.isEmpty else { return false }
        for segment in segments {
            if segment.isEmpty || segment == "." || segment == ".." || segment.hasPrefix(".") {
                return false
            }
        }
        let basename = segments.last!
        let lower = basename.lowercased()
        if basename.hasPrefix("~") || basename.hasPrefix("#") || basename.hasSuffix("~")
            || lower == ".ds_store"
            || lower.hasSuffix(".swp") || lower.hasSuffix(".swo") || lower.hasSuffix(".tmp") {
            return false
        }
        return true
    }

    static func isAllowedSyncPath(_ path: String) -> Bool {
        if isValidMetadataPath(path) { return true }
        if SharedSpacesConstants.systemPaths.contains(path) { return true }
        return validateNotePath(path).isValid
    }

    static func isWithinSizeLimit(_ byteCount: Int, maxBytes: Int = SharedSpacesConstants.maxFileBytes) -> Bool {
        byteCount >= 0 && byteCount <= maxBytes
    }
}

// MARK: - Lossless YAML Frontmatter Parser & Serializer

/// Lossless frontmatter representation for Shared Space notes.
/// Preserves unknown YAML keys, key ordering, comments, and formatting byte-for-byte.
struct SpaceFrontmatterDocument: Equatable, Sendable {
    static let knownKeys: Set<String> = [
        "title",
        "type",
        "course",
        "topic",
        "sources",
        "generated_with",
        "status",
        "suggestion_for",
        "suggestion_message",
    ]

    let hasFrontmatter: Bool
    var title: String?
    var type: SpaceNoteType?
    var rawType: String?
    var course: String?
    var topic: String?
    var sources: [String]
    var generatedWith: String?
    var status: SpaceNoteStatus?
    var rawStatus: String?
    var suggestionFor: String?
    var suggestionMessage: String?
    var unknownKeys: [String]
    var body: String
    var summary: String

    // Lossless round-trip components
    private let rawFrontmatterLines: [String]
    private let lineEnding: String
    private let closingDelimiter: String
    private let postDelimiterWhitespace: String

    /// Parses optional leading YAML frontmatter (`---\n...\n---`).
    /// Unclosed frontmatter or mid-document `---` horizontal rules are treated safely as plain body.
    static func parse(_ raw: String) -> SpaceFrontmatterDocument {
        let lineEnding = raw.contains("\r\n") ? "\r\n" : "\n"
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        guard lines.count >= 2,
              lines[0].trimmingCharacters(in: .whitespaces) == "---" else {
            return SpaceFrontmatterDocument(
                hasFrontmatter: false,
                title: nil,
                type: nil,
                rawType: nil,
                course: nil,
                topic: nil,
                sources: [],
                generatedWith: nil,
                status: nil,
                rawStatus: nil,
                suggestionFor: nil,
                suggestionMessage: nil,
                unknownKeys: [],
                body: raw,
                summary: extractFirstParagraphSummary(from: raw),
                rawFrontmatterLines: [],
                lineEnding: lineEnding,
                closingDelimiter: "---",
                postDelimiterWhitespace: ""
            )
        }

        var closingIndex: Int? = nil
        var closingDelimiter = "---"
        for idx in 1..<lines.count {
            let trimmed = lines[idx].trimmingCharacters(in: .whitespaces)
            if trimmed == "---" || trimmed == "..." {
                closingIndex = idx
                closingDelimiter = trimmed
                break
            }
        }

        guard let closeIdx = closingIndex else {
            // Unclosed frontmatter: leave intact as plain body
            return SpaceFrontmatterDocument(
                hasFrontmatter: false,
                title: nil,
                type: nil,
                rawType: nil,
                course: nil,
                topic: nil,
                sources: [],
                generatedWith: nil,
                status: nil,
                rawStatus: nil,
                suggestionFor: nil,
                suggestionMessage: nil,
                unknownKeys: [],
                body: raw,
                summary: extractFirstParagraphSummary(from: raw),
                rawFrontmatterLines: [],
                lineEnding: lineEnding,
                closingDelimiter: "---",
                postDelimiterWhitespace: ""
            )
        }

        let fmLines = Array(lines[1..<closeIdx])
        let afterLines = Array(lines[(closeIdx + 1)...])
        let rawAfterBody = afterLines.joined(separator: lineEnding)

        // Compute leading newline prefix after the closing `---` line for lossless round-trip
        var leadingNewlineCount = 0
        for line in afterLines {
            if line.isEmpty {
                leadingNewlineCount += 1
            } else {
                break
            }
        }
        let bodyLines = Array(afterLines.dropFirst(leadingNewlineCount))
        let body = bodyLines.joined(separator: lineEnding)
        let separatorNewlineCount = bodyLines.isEmpty ? afterLines.count : (leadingNewlineCount + 1)
        let postDelimiterWhitespace = String(repeating: lineEnding, count: separatorNewlineCount)

        // Parse top-level YAML keys
        var title: String?
        var rawType: String?
        var course: String?
        var topic: String?
        var sources: [String] = []
        var generatedWith: String?
        var rawStatus: String?
        var suggestionFor: String?
        var suggestionMessage: String?
        var unknownKeys: [String] = []
        var seenUnknown = Set<String>()
        var activeBlockListKey: String? = nil

        for line in fmLines {
            let trimmedLeading = line.drop(while: { $0 == " " || $0 == "\t" })
            if trimmedLeading.isEmpty || trimmedLeading.hasPrefix("#") {
                continue
            }
            if let listKey = activeBlockListKey,
               (trimmedLeading.hasPrefix("- ") || trimmedLeading == "-") {
                let itemRaw = String(trimmedLeading.dropFirst()).trimmingCharacters(in: .whitespaces)
                if listKey == "sources", !itemRaw.isEmpty {
                    sources.append(unquoteYAML(itemRaw))
                }
                continue
            }

            // Indented non-list line belongs to previous key
            if line.hasPrefix(" ") || line.hasPrefix("\t") {
                continue
            }

            activeBlockListKey = nil
            guard let colonIdx = line.firstIndex(of: ":") else { continue }
            let rawKey = String(line[..<colonIdx]).trimmingCharacters(in: .whitespaces)
            guard !rawKey.isEmpty else { continue }
            let key = rawKey
            let valueStr = String(line[line.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)

            if !knownKeys.contains(key) {
                if seenUnknown.insert(key).inserted {
                    unknownKeys.append(key)
                }
                continue
            }

            switch key {
            case "title":
                title = valueStr.isEmpty ? nil : unquoteYAML(valueStr)
            case "type":
                rawType = valueStr.isEmpty ? nil : unquoteYAML(valueStr)
            case "course":
                course = valueStr.isEmpty ? nil : unquoteYAML(valueStr)
            case "topic":
                topic = valueStr.isEmpty ? nil : unquoteYAML(valueStr)
            case "sources":
                if valueStr.isEmpty {
                    activeBlockListKey = "sources"
                } else {
                    sources = parseFlowList(valueStr)
                }
            case "generated_with":
                generatedWith = valueStr.isEmpty ? nil : unquoteYAML(valueStr)
            case "status":
                rawStatus = valueStr.isEmpty ? nil : unquoteYAML(valueStr)
            case "suggestion_for":
                suggestionFor = valueStr.isEmpty ? nil : unquoteYAML(valueStr)
            case "suggestion_message":
                suggestionMessage = valueStr.isEmpty ? nil : unquoteYAML(valueStr)
            default:
                break
            }
        }

        let normalizedType: SpaceNoteType?
        if let rawType {
            normalizedType = SpaceNoteType(rawValue: rawType) ?? .other
        } else {
            normalizedType = nil
        }

        let normalizedStatus: SpaceNoteStatus?
        if let rawStatus {
            normalizedStatus = SpaceNoteStatus(rawValue: rawStatus)
        } else {
            normalizedStatus = nil
        }

        let summary = extractFirstParagraphSummary(from: rawAfterBody)

        return SpaceFrontmatterDocument(
            hasFrontmatter: true,
            title: title,
            type: normalizedType,
            rawType: rawType,
            course: course,
            topic: topic,
            sources: sources,
            generatedWith: generatedWith,
            status: normalizedStatus,
            rawStatus: rawStatus,
            suggestionFor: suggestionFor,
            suggestionMessage: suggestionMessage,
            unknownKeys: unknownKeys,
            body: body,
            summary: summary,
            rawFrontmatterLines: fmLines,
            lineEnding: lineEnding,
            closingDelimiter: closingDelimiter,
            postDelimiterWhitespace: postDelimiterWhitespace
        )
    }

    /// Losslessly updates or adds key/value pairs in frontmatter while preserving every
    /// unknown key, comment, ordering, and body byte-for-byte.
    static func updating(_ raw: String, fields: [(key: String, value: String)]) -> String {
        let doc = parse(raw)
        let nl = doc.lineEnding
        if !doc.hasFrontmatter {
            let headerLines = fields.map { "\($0.key): \(formatScalarIfNeeded($0.value))" }
            let frontmatter = "---\(nl)\(headerLines.joined(separator: nl))\(nl)---\(nl)\(nl)"
            return frontmatter + raw
        }

        var lines = doc.rawFrontmatterLines
        for (key, value) in fields {
            let formatted = "\(key): \(formatScalarIfNeeded(value))"
            if let existingIdx = lines.firstIndex(where: { line in
                guard !line.hasPrefix(" ") && !line.hasPrefix("\t"),
                      let colon = line.firstIndex(of: ":") else { return false }
                return line[..<colon].trimmingCharacters(in: .whitespaces) == key
            }) {
                lines[existingIdx] = formatted
            } else {
                lines.append(formatted)
            }
        }

        let fmBlock = "---\(nl)\(lines.joined(separator: nl))\(nl)\(doc.closingDelimiter)"
        if doc.body.isEmpty && doc.postDelimiterWhitespace.isEmpty {
            return fmBlock
        }
        return fmBlock + doc.postDelimiterWhitespace + doc.body
    }

    /// Re-serializes the parsed document losslessly without altering unknown keys or formatting.
    func serializeLossless() -> String {
        guard hasFrontmatter else { return body }
        let fmBlock = "---\(lineEnding)\(rawFrontmatterLines.joined(separator: lineEnding))\(lineEnding)\(closingDelimiter)"
        if body.isEmpty && postDelimiterWhitespace.isEmpty {
            return fmBlock
        }
        return fmBlock + postDelimiterWhitespace + body
    }

    /// Extracts the first prose paragraph from a Markdown body (skipping headings, horizontal rules,
    /// fenced code blocks, and blank lines) for `INDEX.md` summaries with zero AI calls.
    static func extractFirstParagraphSummary(from markdownBody: String, maxLength: Int = 220) -> String {
        let normalized = markdownBody
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var paragraphLines: [String] = []
        var inFence = false

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                if !paragraphLines.isEmpty { break }
                inFence.toggle()
                continue
            }
            if inFence { continue }

            if trimmed.isEmpty {
                if !paragraphLines.isEmpty { break }
                continue
            }

            // Skip ATX headings & horizontal rules when searching for first paragraph
            if paragraphLines.isEmpty {
                if trimmed.hasPrefix("#") || isHorizontalRule(trimmed) {
                    continue
                }
            } else if trimmed.hasPrefix("#") || isHorizontalRule(trimmed) {
                break
            }

            paragraphLines.append(trimmed)
        }

        let joined = paragraphLines
            .joined(separator: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if joined.count <= maxLength {
            return joined
        }
        let prefix = String(joined.prefix(maxLength - 1)).trimmingCharacters(in: .whitespacesAndNewlines)
        return prefix + "…"
    }

    private static func isHorizontalRule(_ trimmed: String) -> Bool {
        let noSpaces = trimmed.replacingOccurrences(of: " ", with: "")
        guard noSpaces.count >= 3 else { return false }
        let chars = Set(noSpaces)
        return chars.count == 1 && (chars.contains("-") || chars.contains("*") || chars.contains("_"))
    }

    private static func unquoteYAML(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        if trimmed.count >= 2 && trimmed.hasPrefix("\"") && trimmed.hasSuffix("\"") {
            let inner = String(trimmed.dropFirst().dropLast())
            return inner
                .replacingOccurrences(of: "\\\"", with: "\"")
                .replacingOccurrences(of: "\\\\", with: "\\")
        }
        if trimmed.count >= 2 && trimmed.hasPrefix("'") && trimmed.hasSuffix("'") {
            let inner = String(trimmed.dropFirst().dropLast())
            return inner.replacingOccurrences(of: "''", with: "'")
        }
        return trimmed
    }

    private static func parseFlowList(_ raw: String) -> [String] {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("[") && trimmed.hasSuffix("]") else {
            let single = unquoteYAML(trimmed)
            return single.isEmpty ? [] : [single]
        }
        let inner = String(trimmed.dropFirst().dropLast())
        var items: [String] = []
        var current = ""
        var quoteChar: Character? = nil
        var escaped = false

        for ch in inner {
            if escaped {
                current.append(ch)
                escaped = false
                continue
            }
            if let q = quoteChar {
                if q == "\"" && ch == "\\" {
                    current.append(ch)
                    escaped = true
                } else if ch == q {
                    current.append(ch)
                    quoteChar = nil
                } else {
                    current.append(ch)
                }
            } else {
                if ch == "\"" || ch == "'" {
                    quoteChar = ch
                    current.append(ch)
                } else if ch == "," {
                    let item = unquoteYAML(current)
                    if !item.isEmpty { items.append(item) }
                    current = ""
                } else {
                    current.append(ch)
                }
            }
        }
        let tail = unquoteYAML(current)
        if !tail.isEmpty { items.append(tail) }
        return items
    }

    private static func formatScalarIfNeeded(_ value: String) -> String {
        let hasLineBreak = value.unicodeScalars.contains {
            $0 == "\n" || $0 == "\r" || $0 == "\u{2028}" || $0 == "\u{2029}"
        }
        let needsQuotes = value.isEmpty
            || value.hasPrefix(" ") || value.hasSuffix(" ")
            || value.contains(": ") || hasLineBreak
            || value.hasPrefix("#") || value.hasPrefix("[") || value.hasPrefix("{")
            || value.hasPrefix("\"") || value.hasPrefix("'")
        guard needsQuotes else { return value }
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\u{2028}", with: " ")
            .replacingOccurrences(of: "\u{2029}", with: " ")
        return "\"\(escaped)\""
    }
}

// MARK: - Typed Errors (Zero Git Jargon in User Descriptions)

enum SharedSpaceError: LocalizedError, Equatable, Sendable {
    case featureDisabled
    case notConfigured
    case notSignedIn
    case unauthorized
    case forbidden(String)
    case notFound(String)
    case rateLimited(resetAt: Date?)
    case invitationLimitReached
    case userNotFound(username: String)
    case lostAccess(folderName: String)
    case folderDeletedRemotely(folderName: String)
    case pushFailedAfterRetries(noteTitle: String, technicalDetails: String)
    case nonFastForward
    case fileTooLarge(path: String, bytes: Int)
    case invalidPath(String)
    case invalidJoinLink
    case deviceFlowExpired
    case deviceFlowDenied
    case cancelled
    case offline
    case noMaterializedParentDirectory
    case networkError(String)
    case unexpectedResponse(Int, String)

    /// Sanitizes raw upstream API error strings so technical Git jargon (`git`, `commit`, `push`,
    /// `pull`, `branch`, `merge`, `PR`, `fork`, `repo`, `repository`, `SHA`, `reference`) never
    /// surfaces in user-facing UI messages.
    static func sanitizeUserFacingDetail(_ rawDetail: String, fallback: String) -> String {
        let trimmed = rawDetail.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return fallback }
        let lower = trimmed.lowercased()

        if lower.contains("merge") || lower.contains("pull request") || lower.contains("not mergeable") {
            return "This suggestion is out of date with the latest version of the folder."
        }
        if lower.contains("reference") || lower.contains("fast forward") || lower.contains("fast-forward") || lower.contains("conflict") {
            return "Someone else updated this folder at the same time. Please sync and try again."
        }
        if lower.contains("already exists") {
            return "A shared folder with that name already exists."
        }

        let forbiddenJargonPattern = #"\b(git|commit|commits|push|pushes|pushed|pull|pulls|branch|branches|merge|merges|merged|pr|prs|fork|forks|forked|repo|repos|repository|repositories|sha|sha1|ref|refs|blob|tree)\b"#
        if trimmed.range(of: forbiddenJargonPattern, options: [.regularExpression, .caseInsensitive]) != nil {
            return fallback
        }
        return trimmed
    }

    var errorDescription: String? {
        localizedDescription(for: .english)
    }

    func localizedDescription(for language: AppLanguage) -> String {
        switch self {
        case .featureDisabled:
            switch language {
            case .english: return "Shared folders are not enabled."
            case .turkish: return "Paylaşılan klasörler etkin değil."
            case .german: return "Geteilte Ordner sind nicht aktiviert."
            }
        case .notConfigured:
            switch language {
            case .english: return "GitHub sign-in is not configured in this build."
            case .turkish: return "GitHub ile giriş bu sürümde yapılandırılmamış."
            case .german: return "Die GitHub-Anmeldung ist in dieser Version nicht eingerichtet."
            }
        case .notSignedIn:
            switch language {
            case .english: return "Sign in with your GitHub account to continue."
            case .turkish: return "Devam etmek için GitHub hesabınızla giriş yapın."
            case .german: return "Melde dich mit deinem GitHub-Konto an, um fortzufahren."
            }
        case .unauthorized:
            switch language {
            case .english: return "Your GitHub sign-in expired. Please sign in again."
            case .turkish: return "GitHub oturumunuzun süresi doldu. Lütfen yeniden giriş yapın."
            case .german: return "Deine GitHub-Anmeldung ist abgelaufen. Bitte melde dich erneut an."
            }
        case .forbidden(let detail):
            let fallback: String
            switch language {
            case .english: fallback = "You do not have permission to perform this action in this folder."
            case .turkish: fallback = "Bu klasörde bu işlemi yapmak için izniniz yok."
            case .german: fallback = "Du hast keine Berechtigung für diese Aktion in diesem Ordner."
            }
            return Self.sanitizeUserFacingDetail(detail, fallback: fallback)
        case .notFound(let detail):
            let fallback: String
            switch language {
            case .english: fallback = "This shared folder could not be found or is private."
            case .turkish: fallback = "Bu paylaşılan klasör bulunamadı veya gizli."
            case .german: fallback = "Dieser geteilte Ordner wurde nicht gefunden oder ist privat."
            }
            return Self.sanitizeUserFacingDetail(detail, fallback: fallback)
        case .rateLimited(let resetAt):
            if let resetAt {
                let mins = max(1, Int(ceil(resetAt.timeIntervalSinceNow / 60)))
                switch language {
                case .english: return "GitHub is busy. Sign in to load faster, or try again in about \(mins) min."
                case .turkish: return "GitHub şu anda yoğun. Daha hızlı yüklemek için giriş yapın veya yaklaşık \(mins) dk sonra tekrar deneyin."
                case .german: return "GitHub ist gerade ausgelastet. Melde dich an, um schneller zu laden, oder versuche es in etwa \(mins) Min. erneut."
                }
            }
            switch language {
            case .english: return "GitHub is busy. Sign in to load faster, or try again in a few minutes."
            case .turkish: return "GitHub şu anda yoğun. Daha hızlı yüklemek için giriş yapın veya birkaç dakika sonra tekrar deneyin."
            case .german: return "GitHub ist gerade ausgelastet. Melde dich an, um schneller zu laden, oder versuche es in ein paar Minuten erneut."
            }
        case .invitationLimitReached:
            switch language {
            case .english:
                return "You've invited many people today. GitHub allows 50 a day — try again tomorrow, or share the link and let people request access."
            case .turkish:
                return "Bugün çok fazla kişi davet ettiniz. GitHub günde en fazla 50 davete izin verir — yarın tekrar deneyin veya bağlantıyı paylaşıp erişim istemelerini sağlayın."
            case .german:
                return "Du hast heute viele Personen eingeladen. GitHub erlaubt 50 pro Tag — versuche es morgen erneut oder teile den Link, damit andere Zugriff anfordern können."
            }
        case .userNotFound(let username):
            switch language {
            case .english:
                return "No GitHub user called \"\(username)\". Check the spelling or invite by e-mail."
            case .turkish:
                return "\"\(username)\" adında bir GitHub kullanıcısı bulunamadı. Yazımı kontrol edin veya e-posta ile davet edin."
            case .german:
                return "Kein GitHub-Konto namens \u{201E}\(username)\u{201C} gefunden. Schreibweise prüfen oder per E-Mail einladen."
            }
        case .lostAccess(let folderName):
            switch language {
            case .english:
                return "You no longer have access to \"\(folderName)\". Your copy stays on this device as a normal folder."
            case .turkish:
                return "\"\(folderName)\" klasörüne artık erişiminiz yok. Kopyanız bu cihazda normal bir klasör olarak kalır."
            case .german:
                return "Du hast keinen Zugriff mehr auf \u{201E}\(folderName)\u{201C}. Deine Kopie bleibt auf diesem Gerät als normaler Ordner erhalten."
            }
        case .folderDeletedRemotely(let folderName):
            switch language {
            case .english:
                return "\"\(folderName)\" was removed by its owner. Your copy stays on this device as a normal folder."
            case .turkish:
                return "\"\(folderName)\" sahibi tarafından kaldırıldı. Kopyanız bu cihazda normal bir klasör olarak kalır."
            case .german:
                return "\u{201E}\(folderName)\u{201C} wurde vom Eigentümer entfernt. Deine Kopie bleibt auf diesem Gerät als normaler Ordner erhalten."
            }
        case .pushFailedAfterRetries(let noteTitle, _):
            switch language {
            case .english:
                return "Couldn't sync \"\(noteTitle)\". Your text is safe on this device."
            case .turkish:
                return "\"\(noteTitle)\" eşitlenemedi. Metnin bu cihazda güvende."
            case .german:
                return "\u{201E}\(noteTitle)\u{201C} konnte nicht synchronisiert werden. Dein Text ist auf diesem Gerät sicher."
            }
        case .nonFastForward:
            switch language {
            case .english: return "Someone else updated this folder at the same time. Syncing changes before retrying."
            case .turkish: return "Başka biri bu klasörü aynı anda güncelledi. Yeniden denemeden önce değişiklikler eşitleniyor."
            case .german: return "Jemand anderes hat diesen Ordner gleichzeitig aktualisiert. Änderungen werden vor dem erneuten Versuch synchronisiert."
            }
        case .fileTooLarge(let path, let bytes):
            let mb = String(format: "%.2f", Double(bytes) / 1_048_576.0)
            switch language {
            case .english: return "\(path) (\(mb) MB) exceeds the 1 MB per-note sync limit."
            case .turkish: return "\(path) (\(mb) MB), not başına 1 MB eşitleme sınırını aşıyor."
            case .german: return "\(path) (\(mb) MB) überschreitet das Synchronisierungslimit von 1 MB pro Notiz."
            }
        case .invalidPath(let path):
            switch language {
            case .english: return "Unsupported note path: \(path)"
            case .turkish: return "Desteklenmeyen not yolu: \(path)"
            case .german: return "Nicht unterstützter Notizpfad: \(path)"
            }
        case .invalidJoinLink:
            switch language {
            case .english: return "Enter a valid ClarityPad invite link or owner/name."
            case .turkish: return "Geçerli bir ClarityPad davet bağlantısı veya sahip/ad girin."
            case .german: return "Gib einen gültigen ClarityPad-Einladungslink oder Eigentümer/Name ein."
            }
        case .deviceFlowExpired:
            switch language {
            case .english: return "The code expired."
            case .turkish: return "Kodun süresi doldu."
            case .german: return "Der Code ist abgelaufen."
            }
        case .deviceFlowDenied:
            switch language {
            case .english: return "Sign-in was cancelled on GitHub."
            case .turkish: return "GitHub'da oturum açma iptal edildi."
            case .german: return "Anmeldung bei GitHub abgebrochen."
            }
        case .cancelled:
            switch language {
            case .english: return "Operation cancelled."
            case .turkish: return "İşlem iptal edildi."
            case .german: return "Vorgang abgebrochen."
            }
        case .offline:
            switch language {
            case .english: return "You're offline. Your changes are saved on this device and will sync later."
            case .turkish: return "Çevrimdışısınız. Değişiklikleriniz bu cihaza kaydedildi ve daha sonra eşitlenecek."
            case .german: return "Du bist offline. Deine Änderungen wurden auf diesem Gerät gespeichert und werden später synchronisiert."
            }
        case .noMaterializedParentDirectory:
            switch language {
            case .english: return "ClarityPad needs to know where to keep shared folders on this Mac."
            case .turkish: return "ClarityPad'in paylaşılan klasörleri bu Mac'te nerede saklayacağını bilmesi gerekiyor."
            case .german: return "ClarityPad muss wissen, wo geteilte Ordner auf diesem Mac gespeichert werden sollen."
            }
        case .networkError(let msg):
            let fallback: String
            switch language {
            case .english: fallback = "Connection error. Please try again."
            case .turkish: fallback = "Bağlantı hatası. Lütfen tekrar deneyin."
            case .german: fallback = "Verbindungsfehler. Bitte versuche es erneut."
            }
            return Self.sanitizeUserFacingDetail(msg, fallback: fallback)
        case .unexpectedResponse(let status, let msg):
            let fallback: String
            switch language {
            case .english: fallback = "Sync request failed (status \(status))."
            case .turkish: fallback = "Eşitleme isteği başarısız oldu (durum \(status))."
            case .german: fallback = "Synchronisierungsanfrage fehlgeschlagen (Status \(status))."
            }
            return Self.sanitizeUserFacingDetail(msg, fallback: fallback)
        }
    }
}

// MARK: - macOS Menu Bar & Keyboard Shortcut Specification (§4.6, §4.7)

/// Single source of truth for ClarityPad's macOS menu bar items (§4.6) and keyboard shortcuts (§4.7),
/// shared between `QuickMDApp.swift` and `QuickMDTests` so EN/TR/DE copy and shortcut alignment stay
/// verified without Git jargon or legacy "Space"/"Alan"/"Bereich" wording.
enum ClarityAppMenuItem: String, CaseIterable, Sendable {
    // File menu
    case newNote
    case newFolder
    case newSharedFolder
    case openInviteLink
    case share
    case sendCopyMenu
    case sendCopyMarkdown
    case sendCopyPDF
    case sendCopySuggestionFile
    case versionHistory
    case exportMenu

    // Edit menu
    case findMenu
    case findInNote
    case searchAllNotes

    // View menu
    case readerSplit
    case contents
    case showSidebar
    case showChanges

    // Help menu
    case gettingStartedGuide
}

struct ClarityAppShortcutSpec: Equatable, Sendable {
    let item: ClarityAppMenuItem
    let primary: String
    let aliases: [String]
}

enum ClarityAppMenuSpec {

    static func title(_ item: ClarityAppMenuItem, language: AppLanguage) -> String {
        switch (item, language) {
        // File
        case (.newNote, .english): return "New Note"
        case (.newNote, .turkish): return "Yeni Not"
        case (.newNote, .german): return "Neue Notiz"

        case (.newFolder, .english): return "New Project"
        case (.newFolder, .turkish): return "Yeni Proje"
        case (.newFolder, .german): return "Neues Projekt"

        case (.newSharedFolder, .english): return "New Shared Project…"
        case (.newSharedFolder, .turkish): return "Yeni Paylaşılan Proje…"
        case (.newSharedFolder, .german): return "Neues geteiltes Projekt…"

        case (.openInviteLink, .english): return "Open Invite Link…"
        case (.openInviteLink, .turkish): return "Davet Bağlantısını Aç…"
        case (.openInviteLink, .german): return "Einladungslink öffnen…"

        case (.share, .english): return "Share…"
        case (.share, .turkish): return "Paylaş…"
        case (.share, .german): return "Teilen…"

        case (.sendCopyMenu, .english): return "Send a Copy"
        case (.sendCopyMenu, .turkish): return "Kopya Gönder"
        case (.sendCopyMenu, .german): return "Kopie senden"

        case (.sendCopyMarkdown, .english): return "Markdown File…"
        case (.sendCopyMarkdown, .turkish): return "Markdown Dosyası…"
        case (.sendCopyMarkdown, .german): return "Markdown-Datei…"

        case (.sendCopyPDF, .english): return "PDF…"
        case (.sendCopyPDF, .turkish): return "PDF…"
        case (.sendCopyPDF, .german): return "PDF…"

        case (.sendCopySuggestionFile, .english): return "Suggestion File for Someone Without an Account…"
        case (.sendCopySuggestionFile, .turkish): return "Hesabı Olmayan Biri İçin Öneri Dosyası…"
        case (.sendCopySuggestionFile, .german): return "Vorschlagsdatei für jemanden ohne Konto…"

        case (.versionHistory, .english): return "Version History…"
        case (.versionHistory, .turkish): return "Sürüm Geçmişi…"
        case (.versionHistory, .german): return "Versionsverlauf…"

        case (.exportMenu, .english): return "Export"
        case (.exportMenu, .turkish): return "Dışa Aktar"
        case (.exportMenu, .german): return "Exportieren"

        // Edit
        case (.findMenu, .english): return "Find"
        case (.findMenu, .turkish): return "Bul"
        case (.findMenu, .german): return "Suchen"

        case (.findInNote, .english): return "Find in Note"
        case (.findInNote, .turkish): return "Notta Bul"
        case (.findInNote, .german): return "In Notiz suchen"

        case (.searchAllNotes, .english): return "Search All Notes"
        case (.searchAllNotes, .turkish): return "Tüm Notlarda Ara"
        case (.searchAllNotes, .german): return "Alle Notizen durchsuchen"

        // View
        case (.readerSplit, .english): return "Reader / Split"
        case (.readerSplit, .turkish): return "Okuyucu / Bölünmüş"
        case (.readerSplit, .german): return "Lesemodus / Geteilt"

        case (.contents, .english): return "Contents"
        case (.contents, .turkish): return "İçindekiler"
        case (.contents, .german): return "Inhalt"

        case (.showSidebar, .english): return "Show Sidebar"
        case (.showSidebar, .turkish): return "Kenar Çubuğunu Göster"
        case (.showSidebar, .german): return "Seitenleiste einblenden"

        case (.showChanges, .english): return "Show Changes"
        case (.showChanges, .turkish): return "Değişiklikleri Göster"
        case (.showChanges, .german): return "Änderungen anzeigen"

        // Help
        case (.gettingStartedGuide, .english): return "Getting started with shared folders"
        case (.gettingStartedGuide, .turkish): return "Paylaşılan klasörlere başlarken"
        case (.gettingStartedGuide, .german): return "Erste Schritte mit geteilten Ordnern"
        }
    }

    /// Canonical macOS keyboard shortcuts per §4.7 (aligned with Apple Notes where they collide).
    static let shortcuts: [ClarityAppShortcutSpec] = [
        ClarityAppShortcutSpec(item: .newNote, primary: "⌘N", aliases: []),
        ClarityAppShortcutSpec(item: .newFolder, primary: "⇧⌘N", aliases: []),
        ClarityAppShortcutSpec(item: .findInNote, primary: "⌘F", aliases: ["⇧⌘F"]),
        ClarityAppShortcutSpec(item: .searchAllNotes, primary: "⌥⌘F", aliases: []),
        ClarityAppShortcutSpec(item: .readerSplit, primary: "⌘E", aliases: []),
        ClarityAppShortcutSpec(item: .contents, primary: "⇧⌘O", aliases: []),
        ClarityAppShortcutSpec(item: .versionHistory, primary: "⌥⇧⌘H", aliases: []),
        ClarityAppShortcutSpec(item: .showSidebar, primary: "⌘\\", aliases: []),
    ]
}

// MARK: - Join State Matrix (§5.4 — Strictly One Primary CTA per Visitor State)

enum JoinPrimaryActionKind: String, Equatable, CaseIterable, Sendable {
    case open
    case joinFolder
    case addToMyNotes
    case continueWithGitHub
    case requestAccess
}

enum JoinSecondaryActionKind: String, Equatable, CaseIterable, Sendable {
    case signInToSuggest
    case declineInvitation
    case signInWithAnotherAccount
}

struct JoinStateResolution: Equatable, Sendable {
    let primary: JoinPrimaryActionKind
    let secondary: JoinSecondaryActionKind?
    let showsFolderHome: Bool
    let showsSuggestingBadge: Bool
}

enum JoinStateActionResolver {
    /// Resolves exact §5.4 primary + optional secondary CTA for all 6 visitor states.
    /// Never offers `.joinFolder` without an actual `hasPendingInvitation == true`.
    static func resolve(
        isSignedIn: Bool,
        isAlreadyInLibrary: Bool,
        visibility: SharedSpaceVisibility,
        role: SharedSpaceRole,
        hasPendingInvitation: Bool
    ) -> JoinStateResolution {
        if isAlreadyInLibrary {
            return JoinStateResolution(
                primary: .open,
                secondary: nil,
                showsFolderHome: true,
                showsSuggestingBadge: false
            )
        }

        if isSignedIn && hasPendingInvitation {
            return JoinStateResolution(
                primary: .joinFolder,
                secondary: .declineInvitation,
                showsFolderHome: true,
                showsSuggestingBadge: false
            )
        }

        if !isSignedIn && visibility == .public {
            return JoinStateResolution(
                primary: .addToMyNotes,
                secondary: .signInToSuggest,
                showsFolderHome: true,
                showsSuggestingBadge: false
            )
        }

        if !isSignedIn && visibility == .private {
            return JoinStateResolution(
                primary: .continueWithGitHub,
                secondary: nil,
                showsFolderHome: false,
                showsSuggestingBadge: false
            )
        }

        if isSignedIn && visibility == .private && role == .noAccess {
            return JoinStateResolution(
                primary: .requestAccess,
                secondary: .signInWithAnotherAccount,
                showsFolderHome: false,
                showsSuggestingBadge: false
            )
        }

        let isSuggesting = (visibility == .public && !role.canEditDirectly)
        return JoinStateResolution(
            primary: .addToMyNotes,
            secondary: nil,
            showsFolderHome: true,
            showsSuggestingBadge: isSuggesting
        )
    }

    static func resolve(for preview: SpaceJoinPreview, isSignedIn: Bool) -> JoinStateResolution {
        resolve(
            isSignedIn: isSignedIn,
            isAlreadyInLibrary: preview.isAlreadyInLibrary,
            visibility: preview.visibility,
            role: preview.role,
            hasPendingInvitation: preview.pendingInvitation != nil
        )
    }
}

// MARK: - Relative Time Formatter (EN / TR / DE, Deterministic Reference Date)

enum SpaceRelativeTimeFormatter {
    static func format(
        _ date: Date,
        relativeTo referenceDate: Date = Date(),
        language: AppLanguage
    ) -> String {
        let elapsed = max(0, Int(referenceDate.timeIntervalSince(date)))
        if elapsed < 60 {
            switch language {
            case .english: return "just now"
            case .turkish: return "az önce"
            case .german: return "gerade eben"
            }
        }
        let mins = elapsed / 60
        if mins < 60 {
            switch language {
            case .english: return "\(mins) min ago"
            case .turkish: return "\(mins) dk önce"
            case .german: return "vor \(mins) Min."
            }
        }
        let hours = mins / 60
        if hours < 24 {
            switch language {
            case .english: return "\(hours) h ago"
            case .turkish: return "\(hours) sa önce"
            case .german: return "vor \(hours) Std."
            }
        }
        let days = hours / 24
        if days < 7 {
            switch language {
            case .english: return "\(days) d ago"
            case .turkish: return "\(days) gün önce"
            case .german: return "vor \(days) T."
            }
        }
        let fmt = DateFormatter()
        fmt.locale = language.locale
        fmt.dateStyle = .medium
        fmt.timeStyle = .none
        return fmt.string(from: date)
    }
}

// MARK: - First-Run Coach Marks (§7.2 — Max 1 per Session, Never Blocking Boot)

enum SpaceCoachMarkKind: String, Equatable, Hashable, Sendable {
    case shareButton
    case sharedFolderModeAndStatus
}

enum SpaceCoachMarkPlanner {
    static func nextCoachMark(
        isFeatureEnabled: Bool,
        coachMarkShownThisSession: Bool,
        hasSeenShareCoachMark: Bool,
        hasSeenSharedFolderCoachMark: Bool,
        hasAtLeastOneVisibleNote: Bool,
        isActiveFolderShared: Bool,
        isBlockingOverlayPresented: Bool = false
    ) -> SpaceCoachMarkKind? {
        guard isFeatureEnabled,
              !coachMarkShownThisSession,
              !isBlockingOverlayPresented else {
            return nil
        }
        if isActiveFolderShared && !hasSeenSharedFolderCoachMark {
            return .sharedFolderModeAndStatus
        }
        if !isActiveFolderShared && hasAtLeastOneVisibleNote && !hasSeenShareCoachMark {
            return .shareButton
        }
        return nil
    }
}

// MARK: - Actionable Plain-Language Error Presentations (§8)

enum SpaceErrorActionKind: String, Equatable, Hashable, Sendable {
    case copyLink
    case continueWithGitHub
    case keepAsMyFolder
    case chooseStorageFolder
    case tryAgain
}

struct SpaceErrorPresentation: Identifiable, Equatable, Sendable {
    let id: String
    let folderId: String?
    let folderName: String?
    let message: String
    let primaryAction: SpaceErrorActionKind?
    let primaryActionTitle: String?
    let technicalDetails: String?
    let shareURLString: String?
}

enum SpaceErrorMapper {
    static func actionTitle(for kind: SpaceErrorActionKind, language: AppLanguage) -> String {
        switch (kind, language) {
        case (.copyLink, .english): return "Copy link"
        case (.copyLink, .turkish): return "Bağlantıyı kopyala"
        case (.copyLink, .german): return "Link kopieren"
        case (.continueWithGitHub, .english): return "Continue with GitHub"
        case (.continueWithGitHub, .turkish): return "GitHub ile devam et"
        case (.continueWithGitHub, .german): return "Mit GitHub fortfahren"
        case (.keepAsMyFolder, .english): return "Keep as my folder"
        case (.keepAsMyFolder, .turkish): return "Klasörüm olarak tut"
        case (.keepAsMyFolder, .german): return "Als meinen Ordner behalten"
        case (.chooseStorageFolder, .english): return "Choose folder…"
        case (.chooseStorageFolder, .turkish): return "Klasör seç…"
        case (.chooseStorageFolder, .german): return "Ordner wählen…"
        case (.tryAgain, .english): return "Try again"
        case (.tryAgain, .turkish): return "Tekrar dene"
        case (.tryAgain, .german): return "Erneut versuchen"
        }
    }

    static func presentation(
        for error: Error,
        folderId: String? = nil,
        folderName: String? = nil,
        folderVisibility: SharedSpaceVisibility? = nil,
        activeNoteTitle: String? = nil,
        isSignedIn: Bool,
        shareURLString: String? = nil,
        language: AppLanguage
    ) -> SpaceErrorPresentation {
        let trimmedFolder = folderName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedFolder = trimmedFolder.isEmpty ? "Shared folder" : trimmedFolder
        let trimmedNote = activeNoteTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedNote = trimmedNote.isEmpty ? resolvedFolder : trimmedNote

        let mappedError: SharedSpaceError
        if let spaceErr = error as? SharedSpaceError {
            switch spaceErr {
            case .forbidden where folderId != nil:
                mappedError = .lostAccess(folderName: resolvedFolder)
            case .notFound(let detail) where folderId != nil:
                if folderVisibility == .public || detail.lowercased().contains("removed") || detail.lowercased().contains("deleted") {
                    mappedError = .folderDeletedRemotely(folderName: resolvedFolder)
                } else {
                    mappedError = .lostAccess(folderName: resolvedFolder)
                }
            case .nonFastForward:
                mappedError = .pushFailedAfterRetries(noteTitle: resolvedNote, technicalDetails: spaceErr.localizedDescription(for: language))
            default:
                mappedError = spaceErr
            }
        } else {
            mappedError = .networkError(error.localizedDescription)
        }

        let primaryAction: SpaceErrorActionKind?
        let technicalDetails: String?
        switch mappedError {
        case .invitationLimitReached:
            primaryAction = .copyLink
            technicalDetails = nil
        case .rateLimited:
            primaryAction = isSignedIn ? nil : .continueWithGitHub
            technicalDetails = nil
        case .lostAccess, .folderDeletedRemotely:
            primaryAction = (folderId != nil) ? .keepAsMyFolder : nil
            technicalDetails = nil
        case .noMaterializedParentDirectory:
            primaryAction = .chooseStorageFolder
            technicalDetails = nil
        case .pushFailedAfterRetries(_, let details):
            primaryAction = (folderId != nil) ? .tryAgain : nil
            technicalDetails = details.isEmpty ? nil : details
        case .unexpectedResponse(let status, let msg):
            primaryAction = (folderId != nil) ? .tryAgain : nil
            technicalDetails = "Status \(status): \(msg)"
        case .networkError(let msg):
            primaryAction = (folderId != nil) ? .tryAgain : nil
            technicalDetails = msg.isEmpty ? nil : msg
        default:
            primaryAction = nil
            technicalDetails = nil
        }

        let message = mappedError.localizedDescription(for: language)
        let actionTitleText = primaryAction.map { actionTitle(for: $0, language: language) }
        return SpaceErrorPresentation(
            id: "\(folderId ?? "global")::\(message)",
            folderId: folderId,
            folderName: folderName,
            message: message,
            primaryAction: primaryAction,
            primaryActionTitle: actionTitleText,
            technicalDetails: technicalDetails,
            shareURLString: shareURLString
        )
    }
}
