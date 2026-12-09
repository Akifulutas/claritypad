import Foundation

// MARK: - GitHub API DTOs & Rate Limit Tracking

struct GitHubRateLimitState: Equatable, Sendable {
    var limit: Int?
    var remaining: Int?
    var resetAt: Date?
    var retryAfterSeconds: TimeInterval?

    static let initial = GitHubRateLimitState()
}

struct GitHubRepositoryDetail: Equatable, Sendable {
    let id: Int
    let name: String
    let fullName: String
    let ownerLogin: String
    let ownerAvatarURL: String?
    let isPrivate: Bool
    let defaultBranch: String
    let description: String
    let permissions: SharedSpacePermissions?
    let topics: [String]
    let updatedAt: Date?

    init(
        id: Int,
        name: String,
        fullName: String,
        ownerLogin: String,
        ownerAvatarURL: String? = nil,
        isPrivate: Bool,
        defaultBranch: String,
        description: String,
        permissions: SharedSpacePermissions?,
        topics: [String],
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.fullName = fullName
        self.ownerLogin = ownerLogin
        self.ownerAvatarURL = ownerAvatarURL
        self.isPrivate = isPrivate
        self.defaultBranch = defaultBranch
        self.description = description
        self.permissions = permissions
        self.topics = topics
        self.updatedAt = updatedAt
    }

    var repoInfo: SharedSpaceRepoInfo {
        SharedSpaceRepoInfo(isPrivate: isPrivate, permissions: permissions)
    }
}

struct GitCommitObject: Equatable, Sendable {
    let sha: String
    let treeSha: String
    let message: String
    let authorName: String?
    let authoredAt: Date?

    init(
        sha: String,
        treeSha: String,
        message: String,
        authorName: String? = nil,
        authoredAt: Date? = nil
    ) {
        self.sha = sha
        self.treeSha = treeSha
        self.message = message
        self.authorName = authorName
        self.authoredAt = authoredAt
    }
}

struct GitHubPRFile: Identifiable, Equatable, Sendable {
    var id: String { filename }
    let filename: String
    let status: String
    let sha: String?
    let patch: String?
}

// MARK: - GitHub REST + Git Data API Client

/// Complete REST + Git Data API client for Shared Spaces.
/// - Makes ZERO network calls whenever `featureGateCheck()` is false.
/// - Sends `X-GitHub-Api-Version: 2022-11-28` on every API request.
/// - Caches GET responses via `If-None-Match` ETags (304 responses reuse cached payload).
/// - Tracks rate-limit headers with bounded automatic backoff.
/// - Performs atomic 3-request commits via Git Data API (`POST git/trees` inline content -> `POST git/commits` -> `PATCH git/refs` with `force: false`).
actor GitHubClient {

    private struct CachedResponse {
        let etag: String
        let data: Data
    }

    let apiBaseURL: URL
    let rawBaseURL: URL
    private let session: URLSession
    private let tokenProvider: @Sendable () -> String?
    private let featureGateCheck: @Sendable () -> Bool
    private let sleep: @Sendable (UInt64) async throws -> Void

    private var etagCache: [String: CachedResponse] = [:]
    private(set) var rateLimitState: GitHubRateLimitState = .initial

    init(
        session: URLSession = .shared,
        tokenProvider: @escaping @Sendable () -> String?,
        featureGateCheck: @escaping @Sendable () -> Bool = { SharedSpacesFeatureGate.isActive },
        apiBaseURL: URL = URL(string: "https://api.github.com")!,
        rawBaseURL: URL = URL(string: "https://raw.githubusercontent.com")!,
        sleep: @escaping @Sendable (UInt64) async throws -> Void = { try await Task.sleep(nanoseconds: $0) }
    ) {
        self.session = session
        self.tokenProvider = tokenProvider
        self.featureGateCheck = featureGateCheck
        self.apiBaseURL = apiBaseURL
        self.rawBaseURL = rawBaseURL
        self.sleep = sleep
    }

    func currentRateLimitState() -> GitHubRateLimitState {
        rateLimitState
    }

    func clearETagCache() {
        etagCache.removeAll()
    }

    // MARK: - User & Auth

    func fetchAuthenticatedUser() async throws -> GitHubAccountSession {
        try requireFeatureEnabled()
        guard tokenProvider() != nil else { throw SharedSpaceError.notSignedIn }

        struct UserPayload: Decodable {
            let login: String
            let name: String?
            let avatar_url: String?
        }

        let (data, http, _) = try await apiRequest(method: "GET", path: "/user", useETag: false)
        let user = try decodeJSON(UserPayload.self, from: data, status: http.statusCode)
        let headerScopes = (http.value(forHTTPHeaderField: "X-OAuth-Scopes") ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let isPublicOnly = headerScopes.contains("public_repo") && !headerScopes.contains("repo")
        return GitHubAccountSession(
            login: user.login,
            name: user.name,
            avatarURL: user.avatar_url,
            scopes: headerScopes,
            isPublicOnly: isPublicOnly
        )
    }

    // MARK: - Repositories

    func fetchRepository(owner: String, repo: String) async throws -> GitHubRepositoryDetail? {
        try requireFeatureEnabled()
        let path = "/repos/\(encodeSegment(owner))/\(encodeSegment(repo))"
        do {
            let (data, http, _) = try await apiRequest(method: "GET", path: path, useETag: true)
            return try decodeRepository(from: data, status: http.statusCode)
        } catch SharedSpaceError.notFound {
            return nil
        }
    }

    /// Creates a repository under the signed-in user with `auto_init: true`.
    /// On name collision (HTTP 422), automatically retries with `-2`, `-3`, ... per D11.
    func createRepository(
        name: String,
        description: String = "",
        isPrivate: Bool
    ) async throws -> GitHubRepositoryDetail {
        try requireFeatureEnabled()
        guard tokenProvider() != nil else { throw SharedSpaceError.notSignedIn }

        let baseSlug = SpacePathValidator.slugifyRepoName(name)
        var lastError: Error = SharedSpaceError.unexpectedResponse(422, "Could not create shared folder.")

        for attempt in 1...10 {
            let candidate = attempt == 1 ? baseSlug : "\(baseSlug)-\(attempt)"
            let body: [String: Any] = [
                "name": candidate,
                "description": description,
                "private": isPrivate,
                "auto_init": true,
            ]
            do {
                let (data, http, _) = try await apiRequest(
                    method: "POST",
                    path: "/user/repos",
                    jsonBody: body,
                    useETag: false
                )
                return try decodeRepository(from: data, status: http.statusCode)
            } catch SharedSpaceError.unexpectedResponse(let code, let msg) where code == 422 {
                lastError = SharedSpaceError.unexpectedResponse(code, msg)
                let lower = msg.lowercased()
                if lower.contains("already exists") || lower.contains("name") || attempt < 10 {
                    continue
                }
                throw lastError
            }
        }
        throw lastError
    }

    func setRepositoryTopics(owner: String, repo: String, topics: [String]) async throws {
        try requireFeatureEnabled()
        let path = "/repos/\(encodeSegment(owner))/\(encodeSegment(repo))/topics"
        _ = try await apiRequest(
            method: "PUT",
            path: path,
            jsonBody: ["names": topics],
            useETag: false
        )
    }

    func updateRepositoryVisibility(
        owner: String,
        repo: String,
        isPrivate: Bool
    ) async throws -> GitHubRepositoryDetail {
        try requireFeatureEnabled()
        let path = "/repos/\(encodeSegment(owner))/\(encodeSegment(repo))"
        let (data, http, _) = try await apiRequest(
            method: "PATCH",
            path: path,
            jsonBody: ["private": isPrivate],
            useETag: false
        )
        return try decodeRepository(from: data, status: http.statusCode)
    }

    // MARK: - Git Data API (Read)

    func fetchBranchHeadSha(
        owner: String,
        repo: String,
        branch: String,
        knownETag: String? = nil
    ) async throws -> (sha: String, etag: String?, notModified: Bool) {
        try requireFeatureEnabled()
        let path = "/repos/\(encodeSegment(owner))/\(encodeSegment(repo))/git/ref/heads/\(encodeGitHubPath(branch))"
        let (data, http, notModified) = try await apiRequest(
            method: "GET",
            path: path,
            useETag: true,
            overrideETag: knownETag
        )
        let newETag = http.value(forHTTPHeaderField: "ETag") ?? knownETag
        if notModified && data.isEmpty {
            return ("", newETag, true)
        }
        struct RefPayload: Decodable {
            struct ObjectRef: Decodable { let sha: String }
            let object: ObjectRef
        }
        let ref = try decodeJSON(RefPayload.self, from: data, status: http.statusCode)
        return (ref.object.sha, newETag, notModified)
    }

    func fetchCommit(owner: String, repo: String, sha: String) async throws -> GitCommitObject {
        try requireFeatureEnabled()
        let path = "/repos/\(encodeSegment(owner))/\(encodeSegment(repo))/git/commits/\(encodeSegment(sha))"
        let (data, http, _) = try await apiRequest(method: "GET", path: path, useETag: true)
        struct CommitPayload: Decodable {
            struct TreeRef: Decodable { let sha: String }
            struct PersonRef: Decodable {
                let name: String?
                let date: String?
            }
            let sha: String
            let message: String
            let tree: TreeRef
            let author: PersonRef?
        }
        let decoded = try decodeJSON(CommitPayload.self, from: data, status: http.statusCode)
        return GitCommitObject(
            sha: decoded.sha,
            treeSha: decoded.tree.sha,
            message: decoded.message,
            authorName: decoded.author?.name,
            authoredAt: parseISO8601(decoded.author?.date)
        )
    }

    func fetchRecursiveTree(owner: String, repo: String, treeSha: String) async throws -> [RemoteTreeEntry] {
        try requireFeatureEnabled()
        let path = "/repos/\(encodeSegment(owner))/\(encodeSegment(repo))/git/trees/\(encodeSegment(treeSha))?recursive=1"
        let (data, http, _) = try await apiRequest(method: "GET", path: path, useETag: true)
        struct TreePayload: Decodable {
            let tree: [RemoteTreeEntry]
        }
        let decoded = try decodeJSON(TreePayload.self, from: data, status: http.statusCode)
        return decoded.tree
    }

    /// Fetches a UTF-8 file blob.
    /// For unauthenticated public spaces (or as fallback when `/git/blobs/` is unavailable on a public repo),
    /// uses `raw.githubusercontent.com/<o>/<r>/<commitSha>/<path>` to stay inside API rate limits (§5.1).
    func fetchBlobText(
        owner: String,
        repo: String,
        sha: String,
        commitSha: String? = nil,
        path filePath: String? = nil,
        isPublic: Bool = false
    ) async throws -> String {
        try requireFeatureEnabled()

        let hasToken = (tokenProvider() != nil)
        if !hasToken, isPublic, let commitSha, let filePath, !commitSha.isEmpty, !filePath.isEmpty,
           let rawText = try await fetchRawPublicBlob(owner: owner, repo: repo, commitSha: commitSha, filePath: filePath) {
            return rawText
        }

        let apiPath = "/repos/\(encodeSegment(owner))/\(encodeSegment(repo))/git/blobs/\(encodeSegment(sha))"
        do {
            let (data, http, _) = try await apiRequest(method: "GET", path: apiPath, useETag: true)
            struct BlobPayload: Decodable {
                let content: String?
                let encoding: String?
                let size: Int?
            }
            let blob = try decodeJSON(BlobPayload.self, from: data, status: http.statusCode)
            if let size = blob.size, size > SharedSpacesConstants.maxFileBytes {
                throw SharedSpaceError.fileTooLarge(path: filePath ?? sha, bytes: size)
            }
            guard let rawContent = blob.content else { return "" }
            if blob.encoding == "base64" {
                let cleaned = rawContent.replacingOccurrences(of: "\n", with: "").replacingOccurrences(of: "\r", with: "")
                guard let decodedData = Data(base64Encoded: cleaned) else {
                    throw SharedSpaceError.unexpectedResponse(http.statusCode, "Unable to decode note content.")
                }
                guard decodedData.count <= SharedSpacesConstants.maxFileBytes else {
                    throw SharedSpaceError.fileTooLarge(path: filePath ?? sha, bytes: decodedData.count)
                }
                return String(decoding: decodedData, as: UTF8.self)
            }
            return rawContent
        } catch {
            if case SharedSpaceError.fileTooLarge = error {
                throw error
            }
            if isPublic, let commitSha, let filePath, !commitSha.isEmpty, !filePath.isEmpty,
               let rawText = try await fetchRawPublicBlob(owner: owner, repo: repo, commitSha: commitSha, filePath: filePath) {
                return rawText
            }
            throw error
        }
    }

    private func fetchRawPublicBlob(
        owner: String,
        repo: String,
        commitSha: String,
        filePath: String
    ) async throws -> String? {
        let encodedPath = encodeGitHubPath(filePath)
        let rawURLString = "\(rawBaseURL.absoluteString)/\(encodeSegment(owner))/\(encodeSegment(repo))/\(encodeSegment(commitSha))/\(encodedPath)"
        guard let url = URL(string: rawURLString) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("ClarityPad-macOS", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20
        let (data, response) = try await performURLRequest(request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            return nil
        }
        guard data.count <= SharedSpacesConstants.maxFileBytes else {
            throw SharedSpaceError.fileTooLarge(path: filePath, bytes: data.count)
        }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - Git Data API (Atomic 3-Request Write)

    /// Creates one atomic commit via Git Data API (3 requests regardless of file count):
    /// 1. `POST /repos/{o}/{r}/git/trees` with `base_tree`, inline `content` updates, and `sha: null` deletes
    /// 2. `POST /repos/{o}/{r}/git/commits`
    /// 3. `PATCH /repos/{o}/{r}/git/refs/heads/{branch}` with `force: false`
    func commitFiles(
        owner: String,
        repo: String,
        branch: String,
        parentCommitSha: String,
        baseTreeSha: String,
        changes: [String: String],
        deletions: [String],
        message: String
    ) async throws -> String {
        try requireFeatureEnabled()
        guard tokenProvider() != nil else { throw SharedSpaceError.notSignedIn }

        var treeItems: [[String: Any]] = []
        treeItems.reserveCapacity(changes.count + deletions.count)

        for path in changes.keys.sorted() {
            guard SpacePathValidator.isAllowedSyncPath(path) else {
                throw SharedSpaceError.invalidPath(path)
            }
            let content = changes[path] ?? ""
            let byteCount = content.utf8.count
            guard SpacePathValidator.isWithinSizeLimit(byteCount) else {
                throw SharedSpaceError.fileTooLarge(path: path, bytes: byteCount)
            }
            treeItems.append([
                "path": path,
                "mode": "100644",
                "type": "blob",
                "content": content,
            ])
        }

        for delPath in deletions.sorted() where changes[delPath] == nil {
            guard SpacePathValidator.isAllowedSyncPath(delPath) else { continue }
            treeItems.append([
                "path": delPath,
                "mode": "100644",
                "type": "blob",
                "sha": NSNull(),
            ])
        }

        guard !treeItems.isEmpty else {
            return parentCommitSha
        }

        let ownerSeg = encodeSegment(owner)
        let repoSeg = encodeSegment(repo)

        // 1. Create tree
        struct ShaPayload: Decodable { let sha: String }
        let (treeData, treeHttp, _) = try await apiRequest(
            method: "POST",
            path: "/repos/\(ownerSeg)/\(repoSeg)/git/trees",
            jsonBody: [
                "base_tree": baseTreeSha,
                "tree": treeItems,
            ],
            useETag: false
        )
        let newTree = try decodeJSON(ShaPayload.self, from: treeData, status: treeHttp.statusCode)

        // 2. Create commit
        let (commitData, commitHttp, _) = try await apiRequest(
            method: "POST",
            path: "/repos/\(ownerSeg)/\(repoSeg)/git/commits",
            jsonBody: [
                "message": message,
                "tree": newTree.sha,
                "parents": [parentCommitSha],
            ],
            useETag: false
        )
        let newCommit = try decodeJSON(ShaPayload.self, from: commitData, status: commitHttp.statusCode)

        // 3. Fast-forward branch ref (`force: false` — never rewrite history!)
        do {
            _ = try await apiRequest(
                method: "PATCH",
                path: "/repos/\(ownerSeg)/\(repoSeg)/git/refs/heads/\(encodeGitHubPath(branch))",
                jsonBody: [
                    "sha": newCommit.sha,
                    "force": false,
                ],
                useETag: false
            )
        } catch SharedSpaceError.unexpectedResponse(let status, _) where status == 422 {
            throw SharedSpaceError.nonFastForward
        }

        // Invalidate cached head ref ETag since we just updated HEAD
        let refCacheKey = "\(apiBaseURL.absoluteString)/repos/\(ownerSeg)/\(repoSeg)/git/ref/heads/\(encodeGitHubPath(branch))"
        etagCache.removeValue(forKey: refCacheKey)

        return newCommit.sha
    }

    // MARK: - Version History

    func fetchCommits(
        owner: String,
        repo: String,
        branch: String,
        path filePath: String? = nil,
        perPage: Int = 30
    ) async throws -> [SpaceCommit] {
        try requireFeatureEnabled()
        var queryItems = [
            "sha=\(encodeQueryValue(branch))",
            "per_page=\(max(1, min(100, perPage)))",
        ]
        if let filePath, !filePath.isEmpty {
            queryItems.append("path=\(encodeQueryValue(filePath))")
        }
        let path = "/repos/\(encodeSegment(owner))/\(encodeSegment(repo))/commits?\(queryItems.joined(separator: "&"))"
        let (data, http, _) = try await apiRequest(method: "GET", path: path, useETag: true)

        struct CommitListItem: Decodable {
            struct CommitInfo: Decodable {
                struct Person: Decodable {
                    let name: String?
                    let date: String?
                }
                let message: String
                let author: Person?
            }
            struct AuthorUser: Decodable {
                let login: String?
                let avatar_url: String?
            }
            let sha: String
            let commit: CommitInfo
            let author: AuthorUser?
        }

        let items = try decodeJSON([CommitListItem].self, from: data, status: http.statusCode)
        return items.map { item in
            let parsedDate = parseISO8601(item.commit.author?.date) ?? Date()
            return SpaceCommit(
                sha: item.sha,
                message: item.commit.message,
                authorName: item.commit.author?.name ?? item.author?.login ?? "Collaborator",
                authorLogin: item.author?.login,
                authorAvatarURL: item.author?.avatar_url,
                date: parsedDate
            )
        }
    }

    func fetchFileContentAtRef(
        owner: String,
        repo: String,
        path filePath: String,
        ref: String,
        isPublic: Bool = false
    ) async throws -> String {
        try requireFeatureEnabled()
        let hasToken = (tokenProvider() != nil)
        if !hasToken, isPublic {
            let encodedPath = encodeGitHubPath(filePath)
            let rawURLString = "\(rawBaseURL.absoluteString)/\(encodeSegment(owner))/\(encodeSegment(repo))/\(encodeSegment(ref))/\(encodedPath)"
            if let url = URL(string: rawURLString) {
                var request = URLRequest(url: url)
                request.httpMethod = "GET"
                request.setValue("ClarityPad-macOS", forHTTPHeaderField: "User-Agent")
                let (data, response) = try await performURLRequest(request)
                if let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) {
                    return String(decoding: data, as: UTF8.self)
                }
            }
        }

        let apiPath = "/repos/\(encodeSegment(owner))/\(encodeSegment(repo))/contents/\(encodeGitHubPath(filePath))?ref=\(encodeQueryValue(ref))"
        let (data, http, _) = try await apiRequest(method: "GET", path: apiPath, useETag: true)
        struct ContentPayload: Decodable {
            let content: String?
            let encoding: String?
            let size: Int?
        }
        let payload = try decodeJSON(ContentPayload.self, from: data, status: http.statusCode)
        if let size = payload.size, size > SharedSpacesConstants.maxFileBytes {
            throw SharedSpaceError.fileTooLarge(path: filePath, bytes: size)
        }
        guard let raw = payload.content else { return "" }
        if payload.encoding == "base64" {
            let cleaned = raw.replacingOccurrences(of: "\n", with: "").replacingOccurrences(of: "\r", with: "")
            guard let decodedData = Data(base64Encoded: cleaned) else { return "" }
            return String(decoding: decodedData, as: UTF8.self)
        }
        return raw
    }

    // MARK: - Invitations & Collaborators (People Tab)

    func fetchMyPendingInvitations() async throws -> [SpaceInvitation] {
        try requireFeatureEnabled()
        guard tokenProvider() != nil else { return [] }

        struct InvitationItem: Decodable {
            struct RepoRef: Decodable {
                struct OwnerRef: Decodable { let login: String }
                let name: String
                let owner: OwnerRef
            }
            struct InviterRef: Decodable { let login: String }
            let id: Int
            let repository: RepoRef
            let inviter: InviterRef?
            let permissions: String?
            let created_at: String?
        }

        let (data, http, _) = try await apiRequest(method: "GET", path: "/user/repository_invitations", useETag: false)
        let items = try decodeJSON([InvitationItem].self, from: data, status: http.statusCode)
        return items.map { item in
            SpaceInvitation(
                id: item.id,
                owner: item.repository.owner.login,
                repo: item.repository.name,
                inviterLogin: item.inviter?.login ?? item.repository.owner.login,
                permissions: item.permissions ?? "write",
                createdAt: parseISO8601(item.created_at) ?? Date()
            )
        }
    }

    func acceptInvitation(id: Int) async throws {
        try requireFeatureEnabled()
        guard tokenProvider() != nil else { throw SharedSpaceError.notSignedIn }
        _ = try await apiRequest(
            method: "PATCH",
            path: "/user/repository_invitations/\(id)",
            useETag: false
        )
    }

    func declineInvitation(id: Int) async throws {
        try requireFeatureEnabled()
        guard tokenProvider() != nil else { throw SharedSpaceError.notSignedIn }
        _ = try await apiRequest(
            method: "DELETE",
            path: "/user/repository_invitations/\(id)",
            useETag: false
        )
    }

    func listCollaborators(owner: String, repo: String) async throws -> [SpaceCollaborator] {
        try requireFeatureEnabled()
        guard tokenProvider() != nil else { throw SharedSpaceError.notSignedIn }

        struct CollabItem: Decodable {
            let id: Int
            let login: String
            let avatar_url: String?
            let permissions: SharedSpacePermissions?
        }

        let path = "/repos/\(encodeSegment(owner))/\(encodeSegment(repo))/collaborators"
        let (data, http, _) = try await apiRequest(method: "GET", path: path, useETag: false)
        let items = try decodeJSON([CollabItem].self, from: data, status: http.statusCode)
        return items.map { item in
            let role: SharedSpaceRole
            if item.permissions?.admin == true {
                role = .owner
            } else if item.permissions?.push == true || item.permissions?.maintain == true {
                role = .editor
            } else {
                role = .reader
            }
            return SpaceCollaborator(
                id: item.id,
                login: item.login,
                avatarURL: item.avatar_url,
                role: role,
                isPendingInvitation: false,
                invitationId: nil,
                inviteeEmail: nil,
                createdAt: nil
            )
        }
    }

    func listRepoInvitations(owner: String, repo: String) async throws -> [SpaceCollaborator] {
        try requireFeatureEnabled()
        guard tokenProvider() != nil else { throw SharedSpaceError.notSignedIn }

        struct RepoInviteItem: Decodable {
            struct InviteeRef: Decodable {
                let id: Int?
                let login: String?
                let avatar_url: String?
            }
            let id: Int
            let invitee: InviteeRef?
            let created_at: String?
        }

        let path = "/repos/\(encodeSegment(owner))/\(encodeSegment(repo))/invitations"
        let (data, http, _) = try await apiRequest(method: "GET", path: path, useETag: false)
        let items = try decodeJSON([RepoInviteItem].self, from: data, status: http.statusCode)
        return items.map { item in
            SpaceCollaborator(
                id: item.invitee?.id ?? item.id,
                login: item.invitee?.login ?? "Pending invitee",
                avatarURL: item.invitee?.avatar_url,
                role: .invited,
                isPendingInvitation: true,
                invitationId: item.id,
                inviteeEmail: nil,
                createdAt: parseISO8601(item.created_at)
            )
        }
    }

    func inviteCollaborator(owner: String, repo: String, username: String) async throws {
        try requireFeatureEnabled()
        guard tokenProvider() != nil else { throw SharedSpaceError.notSignedIn }
        let trimmed = username.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "@", with: "")
        guard !trimmed.isEmpty else {
            throw SharedSpaceError.unexpectedResponse(422, "Enter a GitHub username.")
        }
        let path = "/repos/\(encodeSegment(owner))/\(encodeSegment(repo))/collaborators/\(encodeSegment(trimmed))"
        do {
            _ = try await apiRequest(method: "PUT", path: path, jsonBody: ["permission": "push"], useETag: false)
        } catch SharedSpaceError.forbidden(let detail) {
            if detail.lowercased().contains("50") || detail.lowercased().contains("limit") || detail.lowercased().contains("invitation") {
                throw SharedSpaceError.invitationLimitReached
            }
            throw SharedSpaceError.forbidden(detail)
        } catch SharedSpaceError.notFound(let detail) {
            if (try? await fetchUserProfile(username: trimmed)) == nil {
                throw SharedSpaceError.userNotFound(username: trimmed)
            }
            throw SharedSpaceError.notFound(detail)
        } catch SharedSpaceError.unexpectedResponse(let status, let detail) where status == 422 {
            if detail.lowercased().contains("50") || detail.lowercased().contains("limit") || detail.lowercased().contains("24") {
                throw SharedSpaceError.invitationLimitReached
            }
            throw SharedSpaceError.unexpectedResponse(status, detail)
        }
    }

    func removeCollaborator(owner: String, repo: String, username: String) async throws {
        try requireFeatureEnabled()
        guard tokenProvider() != nil else { throw SharedSpaceError.notSignedIn }
        let path = "/repos/\(encodeSegment(owner))/\(encodeSegment(repo))/collaborators/\(encodeSegment(username))"
        _ = try await apiRequest(method: "DELETE", path: path, useETag: false)
    }

    func cancelRepoInvitation(owner: String, repo: String, invitationId: Int) async throws {
        try requireFeatureEnabled()
        guard tokenProvider() != nil else { throw SharedSpaceError.notSignedIn }
        let path = "/repos/\(encodeSegment(owner))/\(encodeSegment(repo))/invitations/\(invitationId)"
        _ = try await apiRequest(method: "DELETE", path: path, useETag: false)
    }

    /// Looks up a GitHub user profile for live `@username` validation or incoming access requests (§4.4, §5.3).
    /// Returns `nil` when HTTP 404 (no user with that handle exists).
    func fetchUserProfile(username: String) async throws -> GitHubUserProfile? {
        try requireFeatureEnabled()
        let cleaned = username.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "@", with: "")
        guard SpaceInviteClassifier.isValidGitHubUsername(cleaned) else {
            return nil
        }
        let path = "/users/\(encodeSegment(cleaned))"
        do {
            let (data, http, _) = try await apiRequest(method: "GET", path: path, useETag: true)
            struct RawUser: Decodable {
                let id: Int
                let login: String
                let name: String?
                let avatar_url: String?
            }
            let decoded = try decodeJSON(RawUser.self, from: data, status: http.statusCode)
            return GitHubUserProfile(
                id: decoded.id,
                login: decoded.login,
                name: decoded.name,
                avatarURL: decoded.avatar_url
            )
        } catch SharedSpaceError.notFound {
            return nil
        }
    }

    /// Searches GitHub by public e-mail (`GET /search/users?q={email}+in:email`) per §5.3-B.
    /// Returns `.uniqueMatch(profile)` ONLY when exactly 1 match exists; never sends an email via GitHub.
    func searchUserByEmail(_ email: String) async throws -> SpaceEmailLookupResult {
        try requireFeatureEnabled()
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard case .email(let validEmail) = SpaceInviteClassifier.classify(trimmed) else {
            return .noUniqueMatch(email: trimmed)
        }
        let path = "/search/users?q=\(encodeQueryValue(validEmail))+in:email&per_page=2"
        let (data, http, _) = try await apiRequest(method: "GET", path: path, useETag: false)
        struct SearchUsersPayload: Decodable {
            struct Item: Decodable {
                let id: Int
                let login: String
                let name: String?
                let avatar_url: String?
            }
            let total_count: Int?
            let items: [Item]
        }
        let payload = try decodeJSON(SearchUsersPayload.self, from: data, status: http.statusCode)
        let count = payload.total_count ?? payload.items.count
        if count == 1, payload.items.count == 1, let only = payload.items.first {
            return .uniqueMatch(GitHubUserProfile(
                id: only.id,
                login: only.login,
                name: only.name,
                avatarURL: only.avatar_url
            ))
        }
        return .noUniqueMatch(email: validEmail)
    }

    // MARK: - Suggestions (Fork + Branch + PR — Phase 3)

    func createOrGetFork(owner: String, repo: String) async throws -> GitHubRepositoryDetail {
        try requireFeatureEnabled()
        guard tokenProvider() != nil else { throw SharedSpaceError.notSignedIn }
        let path = "/repos/\(encodeSegment(owner))/\(encodeSegment(repo))/forks"
        let (data, http, _) = try await apiRequest(method: "POST", path: path, jsonBody: [:], useETag: false)
        return try decodeRepository(from: data, status: http.statusCode)
    }

    func createBranch(owner: String, repo: String, branchName: String, fromSha: String) async throws {
        try requireFeatureEnabled()
        guard tokenProvider() != nil else { throw SharedSpaceError.notSignedIn }
        let path = "/repos/\(encodeSegment(owner))/\(encodeSegment(repo))/git/refs"
        _ = try await apiRequest(
            method: "POST",
            path: path,
            jsonBody: [
                "ref": "refs/heads/\(branchName)",
                "sha": fromSha,
            ],
            useETag: false
        )
    }

    func createPullRequest(
        owner: String,
        repo: String,
        title: String,
        body: String,
        head: String,
        base: String
    ) async throws -> SpaceSuggestion {
        try requireFeatureEnabled()
        guard tokenProvider() != nil else { throw SharedSpaceError.notSignedIn }
        let path = "/repos/\(encodeSegment(owner))/\(encodeSegment(repo))/pulls"
        let (data, http, _) = try await apiRequest(
            method: "POST",
            path: path,
            jsonBody: [
                "title": title,
                "body": body,
                "head": head,
                "base": base,
            ],
            useETag: false
        )
        return try decodePullRequest(from: data, status: http.statusCode)
    }

    func listPullRequests(
        owner: String,
        repo: String,
        state: String = "open"
    ) async throws -> [SpaceSuggestion] {
        try requireFeatureEnabled()
        let path = "/repos/\(encodeSegment(owner))/\(encodeSegment(repo))/pulls?state=\(encodeQueryValue(state))&per_page=50"
        let (data, http, _) = try await apiRequest(method: "GET", path: path, useETag: false)
        let payloads = try decodeJSON([PullRequestPayload].self, from: data, status: http.statusCode)
        return payloads.map(mapPullRequestPayload)
    }

    func fetchPullRequestFiles(owner: String, repo: String, number: Int) async throws -> [GitHubPRFile] {
        try requireFeatureEnabled()
        let path = "/repos/\(encodeSegment(owner))/\(encodeSegment(repo))/pulls/\(number)/files?per_page=100"
        let (data, http, _) = try await apiRequest(method: "GET", path: path, useETag: false)
        struct FileItem: Decodable {
            let filename: String
            let status: String
            let sha: String?
            let patch: String?
        }
        let items = try decodeJSON([FileItem].self, from: data, status: http.statusCode)
        return items.map { GitHubPRFile(filename: $0.filename, status: $0.status, sha: $0.sha, patch: $0.patch) }
    }

    func mergePullRequest(owner: String, repo: String, number: Int, commitTitle: String? = nil) async throws {
        try requireFeatureEnabled()
        guard tokenProvider() != nil else { throw SharedSpaceError.notSignedIn }
        var body: [String: Any] = ["merge_method": "squash"]
        if let commitTitle, !commitTitle.isEmpty {
            body["commit_title"] = commitTitle
        }
        let path = "/repos/\(encodeSegment(owner))/\(encodeSegment(repo))/pulls/\(number)/merge"
        do {
            _ = try await apiRequest(method: "PUT", path: path, jsonBody: body, useETag: false)
        } catch SharedSpaceError.unexpectedResponse(let status, _) where status == 405 || status == 409 {
            throw SharedSpaceError.nonFastForward
        }
    }

    func closePullRequest(owner: String, repo: String, number: Int) async throws {
        try requireFeatureEnabled()
        guard tokenProvider() != nil else { throw SharedSpaceError.notSignedIn }
        let path = "/repos/\(encodeSegment(owner))/\(encodeSegment(repo))/pulls/\(number)"
        _ = try await apiRequest(method: "PATCH", path: path, jsonBody: ["state": "closed"], useETag: false)
    }

    // MARK: - Core HTTP Engine (ETag + Rate-Limit + Retry)

    private func requireFeatureEnabled() throws {
        guard featureGateCheck() else {
            throw SharedSpaceError.featureDisabled
        }
    }

    private func apiRequest(
        method: String,
        path: String,
        jsonBody: [String: Any]? = nil,
        useETag: Bool,
        overrideETag: String? = nil
    ) async throws -> (data: Data, response: HTTPURLResponse, notModified: Bool) {
        let fullURLString = apiBaseURL.absoluteString + path
        guard let url = URL(string: fullURLString) else {
            throw SharedSpaceError.networkError("Malformed URL")
        }

        let bodyData: Data?
        if let jsonBody {
            bodyData = try JSONSerialization.data(withJSONObject: jsonBody, options: [])
        } else {
            bodyData = nil
        }

        let maxRetries = 2
        for attempt in 0...maxRetries {
            var request = URLRequest(url: url)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.httpMethod = method
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue(SharedSpacesConstants.githubAPIVersion, forHTTPHeaderField: "X-GitHub-Api-Version")
            request.setValue("ClarityPad-macOS", forHTTPHeaderField: "User-Agent")
            request.timeoutInterval = 25

            if let token = tokenProvider(), !token.isEmpty {
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }

            if method == "GET", useETag {
                let candidateETag = overrideETag ?? etagCache[fullURLString]?.etag
                if let candidateETag, !candidateETag.isEmpty {
                    request.setValue(candidateETag, forHTTPHeaderField: "If-None-Match")
                }
            }

            if let bodyData {
                request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
                request.httpBody = bodyData
            }

            let (data, rawResponse) = try await performURLRequest(request)
            guard let http = rawResponse as? HTTPURLResponse else {
                throw SharedSpaceError.networkError("Invalid HTTP response")
            }

            updateRateLimit(from: http)

            if http.statusCode == 304 {
                if let cached = etagCache[fullURLString], !cached.data.isEmpty {
                    return (cached.data, http, true)
                }
                return (Data(), http, true)
            }

            if (200..<300).contains(http.statusCode) {
                if method == "GET", useETag, let newETag = http.value(forHTTPHeaderField: "ETag"), !newETag.isEmpty {
                    etagCache[fullURLString] = CachedResponse(etag: newETag, data: data)
                }
                return (data, http, false)
            }

            // Handle rate-limit / secondary limit with bounded backoff
            let errorMessage = extractGitHubErrorMessage(from: data)
            let isRateLimit = http.statusCode == 429
                || (http.statusCode == 403 && (rateLimitState.remaining == 0 || errorMessage.lowercased().contains("rate limit")))

            if isRateLimit {
                if let retryAfter = rateLimitState.retryAfterSeconds,
                   retryAfter > 0,
                   retryAfter <= 5.0,
                   attempt < maxRetries {
                    try await sleep(UInt64(retryAfter * 1_000_000_000))
                    continue
                }
                throw SharedSpaceError.rateLimited(resetAt: rateLimitState.resetAt)
            }

            switch http.statusCode {
            case 401:
                throw SharedSpaceError.unauthorized
            case 403:
                throw SharedSpaceError.forbidden(errorMessage)
            case 404:
                throw SharedSpaceError.notFound(errorMessage)
            case 409:
                throw SharedSpaceError.nonFastForward
            default:
                throw SharedSpaceError.unexpectedResponse(http.statusCode, errorMessage)
            }
        }

        throw SharedSpaceError.rateLimited(resetAt: rateLimitState.resetAt)
    }

    private func performURLRequest(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch is CancellationError {
            throw SharedSpaceError.cancelled
        } catch let urlErr as URLError {
            if urlErr.code == .cancelled { throw SharedSpaceError.cancelled }
            if urlErr.code == .notConnectedToInternet
                || urlErr.code == .networkConnectionLost
                || urlErr.code == .timedOut
                || urlErr.code == .dataNotAllowed
                || urlErr.code == .cannotFindHost
                || urlErr.code == .cannotConnectToHost {
                throw SharedSpaceError.offline
            }
            throw SharedSpaceError.networkError(urlErr.localizedDescription)
        } catch {
            throw SharedSpaceError.networkError(error.localizedDescription)
        }
    }

    private func updateRateLimit(from http: HTTPURLResponse) {
        if let rawLimit = http.value(forHTTPHeaderField: "X-RateLimit-Limit"), let v = Int(rawLimit) {
            rateLimitState.limit = v
        }
        if let rawRem = http.value(forHTTPHeaderField: "X-RateLimit-Remaining"), let v = Int(rawRem) {
            rateLimitState.remaining = v
        }
        if let rawReset = http.value(forHTTPHeaderField: "X-RateLimit-Reset"), let epoch = TimeInterval(rawReset) {
            rateLimitState.resetAt = Date(timeIntervalSince1970: epoch)
        }
        if let rawRetry = http.value(forHTTPHeaderField: "Retry-After"), let secs = TimeInterval(rawRetry) {
            rateLimitState.retryAfterSeconds = secs
        } else {
            rateLimitState.retryAfterSeconds = nil
        }
    }

    private func extractGitHubErrorMessage(from data: Data) -> String {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ""
        }
        if let msg = obj["message"] as? String {
            if let errors = obj["errors"] as? [[String: Any]],
               let firstDetail = errors.first?["message"] as? String {
                return "\(msg): \(firstDetail)"
            }
            return msg
        }
        return ""
    }

    // MARK: - Decoders & Encoders

    private func decodeJSON<T: Decodable>(_ type: T.Type, from data: Data, status: Int) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw SharedSpaceError.unexpectedResponse(
                status,
                "Could not decode GitHub API response (\(String(describing: type)), HTTP \(status))."
            )
        }
    }

    private func decodeRepository(from data: Data, status: Int) throws -> GitHubRepositoryDetail {
        struct RepoPayload: Decodable {
            struct OwnerRef: Decodable {
                let login: String
                let avatar_url: String?
            }
            let id: Int
            let name: String
            let full_name: String
            let owner: OwnerRef
            let `private`: Bool
            let default_branch: String?
            let description: String?
            let permissions: SharedSpacePermissions?
            let topics: [String]?
            let pushed_at: String?
            let updated_at: String?
        }
        let p = try decodeJSON(RepoPayload.self, from: data, status: status)
        let resolvedUpdatedAt = parseISO8601(p.pushed_at) ?? parseISO8601(p.updated_at)
        return GitHubRepositoryDetail(
            id: p.id,
            name: p.name,
            fullName: p.full_name,
            ownerLogin: p.owner.login,
            ownerAvatarURL: p.owner.avatar_url,
            isPrivate: p.private,
            defaultBranch: p.default_branch ?? SharedSpacesConstants.defaultBranch,
            description: p.description ?? "",
            permissions: p.permissions,
            topics: p.topics ?? [],
            updatedAt: resolvedUpdatedAt
        )
    }

    private struct PullRequestPayload: Decodable {
        struct UserRef: Decodable {
            let login: String
            let avatar_url: String?
        }
        struct HeadRef: Decodable {
            struct RepoRef: Decodable { let full_name: String? }
            let ref: String?
            let repo: RepoRef?
        }
        let id: Int
        let number: Int
        let title: String
        let body: String?
        let state: String
        let created_at: String?
        let user: UserRef?
        let head: HeadRef?
        let mergeable: Bool?
        let mergeable_state: String?
    }

    private func decodePullRequest(from data: Data, status: Int) throws -> SpaceSuggestion {
        let p = try decodeJSON(PullRequestPayload.self, from: data, status: status)
        return mapPullRequestPayload(p)
    }

    private func mapPullRequestPayload(_ p: PullRequestPayload) -> SpaceSuggestion {
        SpaceSuggestion(
            id: "pr-\(p.number)",
            number: p.number,
            title: p.title,
            message: p.body ?? "",
            authorLogin: p.user?.login ?? "contributor",
            authorAvatarURL: p.user?.avatar_url,
            createdAt: parseISO8601(p.created_at) ?? Date(),
            state: p.state,
            headRef: p.head?.ref,
            headRepoFullName: p.head?.repo?.full_name,
            mergeable: p.mergeable,
            mergeableState: p.mergeable_state,
            files: [],
            isOfflineFile: false,
            targetPath: nil
        )
    }

    private func encodeSegment(_ segment: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#&")
        return segment.addingPercentEncoding(withAllowedCharacters: allowed) ?? segment
    }

    private func encodeGitHubPath(_ path: String) -> String {
        path.split(separator: "/").map { encodeSegment(String($0)) }.joined(separator: "/")
    }

    private func encodeQueryValue(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=?+#")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private func parseISO8601(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = formatter.date(from: raw) { return d }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: raw)
    }
}
