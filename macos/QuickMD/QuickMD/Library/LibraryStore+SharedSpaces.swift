import AppKit
import Foundation

extension LibraryStore {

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

    func clearPreviousSeenBaseline(inFolderId folderId: String) {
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
        guard let note = index.notes.first(where: { $0.id == noteId }) else {
            return nil
        }
        let partnerId = note.remote?.conflictPartnerNoteId ?? note.localConflictPartnerNoteId
        guard let partnerId,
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
            remotePath: remoteNote.remote?.path ?? remoteNote.relativePath,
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
                _ = try? fileSystem.trashItem(at: noteFileURL(for: note))
            }
        }
        let dirURL = folderDirectoryURL(for: folder)
        if let leftovers = try? FileManager.default.contentsOfDirectory(atPath: dirURL.path), leftovers.isEmpty {
            _ = try? fileSystem.trashItem(at: dirURL)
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
                index.notes[remoteIdx].localConflictPartnerNoteId = nil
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
                index.notes[remoteIdx].localConflictPartnerNoteId = nil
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
                index.notes[remoteIdx].localConflictPartnerNoteId = nil
            }
            if let localIdx = index.notes.firstIndex(where: { $0.id == pair.localCopyNoteId }) {
                index.notes[localIdx].remote?.conflictPartnerNoteId = nil
                index.notes[localIdx].remote?.isConflictLocalCopy = false
                index.notes[localIdx].remote?.baseBlobSha = nil
                index.notes[localIdx].localConflictPartnerNoteId = nil
                index.notes[localIdx].localIsConflictCopy = false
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
                let title = parsed.title ?? { let line = NoteTextUtilities.extractTitleFromFirstLine(change.newContent); return line.isEmpty ? nil : line }() ?? fallbackTitle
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

    func uniqueRemotePath(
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

    func handleSavedSharedNote(noteId: String, content: String) {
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

    func scheduleDebouncedSpacePush(forFolderId folderId: String) {
        guard SharedSpacesFeatureGate.isActive else { return }
        spacePushTasks[folderId]?.cancel()
        spacePushTasks[folderId] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.spacePushDebounceNanoseconds)
            guard !Task.isCancelled, let self else { return }
            try? await self.pushSpace(folderId: folderId)
        }
    }

    func triggerScheduledPushImmediatelyIfNeeded(forFolderId folderId: String) {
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
        let isInLinkedProject = index.folders.first(where: { $0.id == folderId })?.isLinkedFinderProject == true
        let wasActive = (index.activeNoteId == noteId)
        evictCache(for: noteId)
        dirtyContents.removeValue(forKey: noteId)
        if (isInLinkedProject || !note.isExternalFile) && !note.needsSaveLocation {
            _ = try? fileSystem.trashItem(at: noteFileURL(for: note))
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

    func startWatchersForMaterializedSpaces() {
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

    func stopWatcher(forFolderId folderId: String) {
        spaceWatchers.removeValue(forKey: folderId)?.stop()
    }

    func writeMaterializedMutation(folderId: String, _ work: () -> Void) {
        selfWritingMaterializedFolderIds.insert(folderId)
        work()
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            self?.selfWritingMaterializedFolderIds.remove(folderId)
        }
    }
}
