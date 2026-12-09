import AppKit
import SwiftUI

// MARK: - Column 3 Stage View: Join a Shared Space (Preview, Add, Accept Invitation, Request Access)

struct JoinSpaceView: View {
    var onShowToast: ((String) -> Void)? = nil

    @ObservedObject private var store = LibraryStore.shared
    @ObservedObject private var l10n = ClarityL10n.shared
    @Environment(\.colorScheme) private var colorScheme

    @State private var inputDraft: String = ""
    @State private var selectedPreviewNotePath: String?
    @State private var isJoining: Bool = false
    @State private var joinError: String?
    @State private var joinErrorPresentation: SpaceErrorPresentation?
    @State private var showJoinErrorDetails: Bool = false

    private var palette: ClarityGlassPalette {
        ClarityGlassPalette.resolve(colorScheme: colorScheme)
    }

    var body: some View {
        VStack(spacing: 0) {
            Color.clear
                .frame(height: 52)

            topInputBar
                .padding(.horizontal, 20)
                .padding(.vertical, 12)

            Divider().overlay(palette.border)

            if store.isLoadingJoinPreview {
                loadingState
            } else if let preview = store.pendingSpaceJoinPreview {
                previewBody(preview)
            } else {
                emptyJoinPrompt
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            palette.canvas
                .ignoresSafeArea(.container, edges: .top)
        }
        .onAppear {
            if let target = store.pendingSpaceJoinTarget, inputDraft.isEmpty {
                inputDraft = target.fullName
            }
            selectFirstPreviewNoteIfNeeded()
            startPollingIfWaitingOnRequest()
        }
        .onChange(of: store.pendingSpaceJoinTarget) { newTarget in
            if let newTarget {
                inputDraft = newTarget.fullName
            }
        }
        .onChange(of: store.pendingSpaceJoinPreview?.target.fullName) { _ in
            selectFirstPreviewNoteIfNeeded()
            startPollingIfWaitingOnRequest()
        }
        .onChange(of: store.lastAutoJoinedFolderId) { joinedId in
            if joinedId != nil {
                onShowToast?(l10n[.youreInToast])
            }
        }
        .onDisappear {
            store.stopPendingInvitationPolling()
        }
    }

    // MARK: - Top Link Bar

    private var topInputBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "person.2")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(palette.folderBlue)

            TextField(l10n[.joinSpacePlaceholder], text: $inputDraft)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(palette.textPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(palette.glassInput, in: .rect(cornerRadius: 8, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(palette.border, lineWidth: 0.75)
                }
                .onSubmit {
                    Task { await inspectDraft() }
                }

            Button(l10n[.joinSpaceInspect]) {
                Task { await inspectDraft() }
            }
            .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: false, height: 28))
            .disabled(inputDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.isLoadingJoinPreview)

            Button {
                store.dismissPendingSpaceJoin()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(palette.textMuted)
            }
            .buttonStyle(.plain)
            .help(l10n[.closePreview])
            .accessibilityLabel(l10n[.closePreview])
        }
    }

    // MARK: - States

    private var loadingState: some View {
        VStack(spacing: 12) {
            Spacer()
            ProgressView().controlSize(.regular)
            Text(l10n[.loadingSpacePreview])
                .font(.system(size: 13))
                .foregroundStyle(palette.textSecondary)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyJoinPrompt: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "person.2")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(palette.folderBlue)

            Text(l10n[.joinSpaceTitle])
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(palette.textPrimary)

            if let presentation = activeJoinErrorPresentation {
                VStack(spacing: 10) {
                    Text(presentation.message)
                        .font(.system(size: 12.5))
                        .foregroundStyle(palette.destructive)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 440)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 8) {
                        if presentation.primaryAction == .continueWithGitHub {
                            Button(presentation.primaryActionTitle ?? l10n[.continueGitHub]) {
                                if let target = store.pendingSpaceJoinTarget {
                                    store.requestSignIn(for: .join(target: target))
                                } else {
                                    store.isSignInSheetPresented = true
                                }
                            }
                            .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 28))
                        } else if let actionTitle = presentation.primaryActionTitle {
                            Button(actionTitle) {
                                Task {
                                    if presentation.primaryAction == .tryAgain {
                                        await reinspectCurrentTarget()
                                    } else {
                                        await store.performSpaceErrorAction(presentation)
                                    }
                                }
                            }
                            .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 28))
                        }

                        if presentation.technicalDetails != nil {
                            Button(showJoinErrorDetails ? l10n[.errorActionHideDetails] : l10n[.errorActionShowDetails]) {
                                showJoinErrorDetails.toggle()
                            }
                            .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 28))
                        }
                    }

                    if showJoinErrorDetails, let details = presentation.technicalDetails, !details.isEmpty {
                        Text(details)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(palette.textSecondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: 440, alignment: .leading)
                            .padding(8)
                            .background(palette.glassPanel, in: .rect(cornerRadius: 8, style: .continuous))
                    }
                }
            }

            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Preview Body (§5.4 State Matrix & §5.4.1 Folder Home)

    private func previewBody(_ preview: SpaceJoinPreview) -> some View {
        let resolution = JoinStateActionResolver.resolve(for: preview, isSignedIn: store.isSignedInToGitHub)

        return VStack(spacing: 0) {
            // Folder Home Banner
            HStack(alignment: .center, spacing: 14) {
                ownerAvatarBadge(ownerLogin: preview.ownerLogin, avatarURL: preview.ownerAvatarNSURL)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(preview.displayName)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)

                        if resolution.showsSuggestingBadge {
                            Text(l10n[.modeSuggesting])
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(palette.accentText)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(palette.accentSurface, in: Capsule())
                        } else {
                            Text(preview.visibility == .public ? l10n[.publicReadOnlyBadge] : l10n[.visibilityPrivate])
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(preview.visibility == .public ? palette.accentText : palette.textSecondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(preview.visibility == .public ? palette.accentSurface : palette.glassPanel, in: Capsule())
                        }
                    }

                    Text(
                        l10n.sharedByMeta(
                            owner: preview.ownerLogin,
                            count: preview.noteCount,
                            updatedAgo: preview.updatedAt.map { SpaceRelativeTimeFormatter.format($0, language: l10n.language) }
                        )
                    )
                    .font(.system(size: 12))
                    .foregroundStyle(palette.textSecondary)

                    if !preview.hasClarityPadConfig {
                        Text(l10n[.notCreatedWithClarityPad])
                            .font(.system(size: 11))
                            .foregroundStyle(palette.textMuted)
                    } else if !preview.description.isEmpty {
                        Text(preview.description)
                            .font(.system(size: 12))
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(2)
                    }
                }

                Spacer()

                if resolution.showsFolderHome {
                    actionControls(for: preview, resolution: resolution)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(palette.glassPanel.opacity(0.65))

            if let invitation = preview.pendingInvitation {
                HStack(spacing: 10) {
                    Image(systemName: "envelope.open.fill")
                        .foregroundStyle(palette.accent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(l10n[.invitationFoundBanner])
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                        Text(l10n.invitedBy(invitation.inviterLogin))
                            .font(.system(size: 11))
                            .foregroundStyle(palette.textSecondary)
                    }
                    Spacer()
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(palette.accentSurface)
            }

            if let err = joinError ?? store.spaceJoinErrorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(palette.destructive)
                    Text(err)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.destructive)
                    Spacer()
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .background(palette.destructive.opacity(0.10))
            }

            Divider().overlay(palette.border)

            if !resolution.showsFolderHome {
                privateAccessCard(preview, resolution: resolution)
            } else {
                publicNotesPreviewSplit(preview)
            }
        }
    }

    @ViewBuilder
    private func actionControls(for preview: SpaceJoinPreview, resolution: JoinStateResolution) -> some View {
        HStack(spacing: 10) {
            if let secondary = resolution.secondary {
                switch secondary {
                case .signInToSuggest:
                    Button(l10n[.signInToSuggest]) {
                        store.requestSignIn(for: .join(target: preview.target))
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(palette.accentText)

                case .declineInvitation:
                    if let invitation = preview.pendingInvitation {
                        Button(l10n[.declineInvitation]) {
                            Task {
                                isJoining = true
                                do {
                                    try await store.declinePendingInvitation(invitation)
                                    await reinspectCurrentTarget()
                                } catch {
                                    joinError = error.localizedDescription
                                }
                                isJoining = false
                            }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.textSecondary)
                        .disabled(isJoining)
                    }

                case .signInWithAnotherAccount:
                    Button(l10n[.signInWithAnotherAccount]) {
                        store.signOutGitHub()
                        store.requestSignIn(for: .join(target: preview.target))
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(palette.textSecondary)
                }
            }

            switch resolution.primary {
            case .open:
                Button(l10n[.openSpace]) {
                    Task { await performJoin(preview: preview, acceptInvitation: false) }
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 32))
                .disabled(isJoining)

            case .joinFolder:
                Button {
                    Task { await performJoin(preview: preview, acceptInvitation: true) }
                } label: {
                    HStack(spacing: 6) {
                        if isJoining { ProgressView().controlSize(.mini) }
                        Text(l10n[.joinFolder])
                    }
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 32))
                .disabled(isJoining)

            case .addToMyNotes:
                Button {
                    Task { await performJoin(preview: preview, acceptInvitation: false) }
                } label: {
                    HStack(spacing: 6) {
                        if isJoining { ProgressView().controlSize(.mini) }
                        Text(l10n[.addToMyLibrary])
                    }
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 32))
                .disabled(isJoining)

            case .continueWithGitHub:
                Button(l10n[.continueGitHub]) {
                    store.requestSignIn(for: .join(target: preview.target))
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 32))

            case .requestAccess:
                EmptyView()
            }
        }
    }

    private func privateAccessCard(_ preview: SpaceJoinPreview, resolution: JoinStateResolution) -> some View {
        VStack(spacing: 14) {
            Spacer()

            VStack(spacing: 14) {
                ownerAvatarBadge(ownerLogin: preview.ownerLogin, avatarURL: preview.ownerAvatarNSURL)

                Text(
                    resolution.primary == .continueWithGitHub
                        ? l10n.signInToOpenFolder(preview.displayName)
                        : l10n.needAccessToFolder(preview.displayName)
                )
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(palette.textPrimary)
                .multilineTextAlignment(.center)

                Text("@\(preview.ownerLogin)")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(palette.textMuted)

                if resolution.primary == .requestAccess, let account = store.githubAccount {
                    let requestLink = preview.target.webRequestAccessURLString(requesterLogin: account.login)
                    let requestMessage = SpaceTemplates.localizedRequestAccessMessage(
                        owner: "@\(preview.target.owner)",
                        folderName: preview.displayName,
                        requestURL: requestLink,
                        language: l10n.language
                    )
                    let hasRequested = store.hasRequestedAccess(owner: preview.target.owner, repo: preview.target.repo)

                    ShareViaPickerButton(
                        title: l10n[.requestAccess],
                        systemImage: "paperplane.fill",
                        palette: palette,
                        isProminent: true,
                        height: 32,
                        makeShareItems: { [requestMessage] },
                        onPresented: {
                            store.markAccessRequested(owner: preview.target.owner, repo: preview.target.repo)
                            store.noteSelfCopiedInviteText(requestMessage)
                            store.startPendingInvitationPolling()
                        },
                        onFallbackCopy: {
                            _ = DocumentClipboard.write(plain: requestMessage, rtf: nil)
                            onShowToast?(l10n[.linkCopied])
                        }
                    )

                    if hasRequested {
                        HStack(spacing: 7) {
                            ProgressView().controlSize(.mini)
                            Text(l10n[.requestAccessWaitingNote])
                                .font(.system(size: 11.5))
                                .foregroundStyle(palette.textSecondary)
                                .multilineTextAlignment(.center)
                        }
                        .padding(.top, 2)
                    }

                    HStack(spacing: 14) {
                        Button(l10n[.retry]) {
                            Task {
                                _ = await store.refreshMyPendingInvitations(autoAcceptRequested: true)
                                await reinspectCurrentTarget()
                            }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(palette.accentText)

                        Button(l10n[.signInWithAnotherAccount]) {
                            store.signOutGitHub()
                            store.requestSignIn(for: .join(target: preview.target))
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(palette.textSecondary)
                    }
                    .padding(.top, 2)
                } else {
                    Text(l10n[.signInToCheckAccess])
                        .font(.system(size: 13))
                        .foregroundStyle(palette.textSecondary)
                        .multilineTextAlignment(.center)

                    Button(l10n[.continueGitHub]) {
                        store.requestSignIn(for: .join(target: preview.target))
                    }
                    .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 32))
                }
            }
            .padding(26)
            .frame(maxWidth: 440)
            .background(palette.glassSurface, in: .rect(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(palette.border, lineWidth: 0.75)
            }

            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func startPollingIfWaitingOnRequest() {
        guard store.isSignedInToGitHub,
              let preview = store.pendingSpaceJoinPreview,
              store.hasRequestedAccess(owner: preview.target.owner, repo: preview.target.repo) else {
            return
        }
        store.startPendingInvitationPolling()
    }

    @ViewBuilder
    private func ownerAvatarBadge(ownerLogin: String, avatarURL: URL? = nil) -> some View {
        let fallback = Circle()
            .fill(palette.accentSurface)
            .frame(width: 44, height: 44)
            .overlay {
                Text(String(ownerLogin.prefix(2)).uppercased())
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.accentText)
            }

        if let resolvedURL = avatarURL ?? (store.isSignedInToGitHub ? URL(string: "https://github.com/\(ownerLogin).png?size=88") : nil) {
            AsyncImage(url: resolvedURL) { phase in
                if case .success(let image) = phase {
                    image.resizable().scaledToFill()
                } else {
                    fallback
                }
            }
            .frame(width: 44, height: 44)
            .clipShape(Circle())
            .overlay {
                Circle().strokeBorder(palette.accentBorder, lineWidth: 1)
            }
        } else {
            fallback
        }
    }

    private func publicNotesPreviewSplit(_ preview: SpaceJoinPreview) -> some View {
        let notes = preview.previewNotes
        let selectedNote = notes.first(where: { $0.path == selectedPreviewNotePath }) ?? notes.first

        return Group {
            if notes.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Text(l10n[.noPreviewNotes])
                        .font(.system(size: 13))
                        .foregroundStyle(palette.textMuted)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(l10n[.notesPreviewHeader])
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(palette.textMuted)
                                .padding(.horizontal, 10)
                                .padding(.top, 10)
                                .padding(.bottom, 4)

                            ForEach(notes) { note in
                                let isSelected = selectedNote?.path == note.path
                                Button {
                                    selectedPreviewNotePath = note.path
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(note.title)
                                            .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                                            .foregroundStyle(palette.textPrimary)
                                            .lineLimit(1)
                                        if let subtitlePath = note.subtitlePath {
                                            Text(subtitlePath)
                                                .font(.system(size: 10.5, design: .monospaced))
                                                .foregroundStyle(palette.textMuted)
                                                .lineLimit(1)
                                        }
                                        if !note.summary.isEmpty {
                                            Text(note.summary)
                                                .font(.system(size: 11))
                                                .foregroundStyle(palette.textSecondary)
                                                .lineLimit(2)
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(
                                        isSelected ? palette.neutralSelectionFill : Color.clear,
                                        in: .rect(cornerRadius: 8, style: .continuous)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.bottom, 12)
                    }
                    .frame(width: 240)
                    .background(palette.glassPanel.opacity(0.45))

                    Divider().overlay(palette.border)

                    if let selectedNote {
                        SpaceRenderedMarkdownView(markdown: selectedNote.content)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
    }

    // MARK: - Actions

    private func selectFirstPreviewNoteIfNeeded() {
        guard let preview = store.pendingSpaceJoinPreview else { return }
        if let targetPath = preview.target.notePath,
           preview.previewNotes.contains(where: { $0.path == targetPath }) {
            selectedPreviewNotePath = targetPath
        } else {
            selectedPreviewNotePath = preview.previewNotes.first?.path
        }
    }

    private var activeJoinErrorPresentation: SpaceErrorPresentation? {
        if let joinErrorPresentation {
            return joinErrorPresentation
        }
        guard let err = joinError ?? store.spaceJoinErrorMessage, !err.isEmpty else {
            return nil
        }
        let rateLimitText = SharedSpaceError.rateLimited(resetAt: nil).localizedDescription(for: l10n.language)
        if err == rateLimitText && !store.isSignedInToGitHub {
            return SpaceErrorMapper.presentation(
                for: SharedSpaceError.rateLimited(resetAt: nil),
                folderName: store.pendingSpaceJoinTarget?.repo,
                isSignedIn: store.isSignedInToGitHub,
                language: l10n.language
            )
        }
        return SpaceErrorPresentation(
            id: "join::\(err)",
            folderId: nil,
            folderName: store.pendingSpaceJoinTarget?.repo,
            message: err,
            primaryAction: nil,
            primaryActionTitle: nil,
            technicalDetails: nil,
            shareURLString: nil
        )
    }

    private func recordJoinError(_ error: Error) {
        let presentation = SpaceErrorMapper.presentation(
            for: error,
            folderName: store.pendingSpaceJoinTarget?.repo,
            isSignedIn: store.isSignedInToGitHub,
            language: l10n.language
        )
        joinErrorPresentation = presentation
        joinError = presentation.message
        showJoinErrorDetails = false
    }

    private func inspectDraft() async {
        joinError = nil
        joinErrorPresentation = nil
        do {
            _ = try await store.inspectSpaceLink(inputDraft)
        } catch {
            recordJoinError(error)
        }
    }

    private func reinspectCurrentTarget() async {
        let query = store.pendingSpaceJoinTarget?.fullName ?? inputDraft
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        joinError = nil
        joinErrorPresentation = nil
        do {
            _ = try await store.inspectSpaceLink(query)
        } catch {
            recordJoinError(error)
        }
    }

    private func performJoin(preview: SpaceJoinPreview, acceptInvitation: Bool) async {
        guard !isJoining else { return }
        isJoining = true
        joinError = nil
        joinErrorPresentation = nil
        do {
            let folder = try await store.joinSpace(preview: preview, acceptInvitation: acceptInvitation)
            if store.materializedDirectoryURL(forFolderId: folder.id) == nil {
                _ = store.materializeSpaceToDisk(folderId: folder.id, promptIfNeeded: true)
            }
            isJoining = false
        } catch {
            isJoining = false
            recordJoinError(error)
        }
    }
}

// MARK: - Join Space Link Prompt Sheet (Triggered from + Folder Menu or Command Palette)

struct JoinSpacePromptSheet: View {
    @ObservedObject private var store = LibraryStore.shared
    @ObservedObject private var l10n = ClarityL10n.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    @State private var input: String = ""
    @State private var errorMessage: String?
    @FocusState private var isFocused: Bool

    private var palette: ClarityGlassPalette {
        ClarityGlassPalette.resolve(colorScheme: colorScheme)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "person.2")
                        .foregroundStyle(palette.folderBlue)
                    Text(l10n[.joinSpaceTitle])
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(palette.textMuted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(l10n[.closePreview])
                .help(l10n[.closePreview])
                .keyboardShortcut(.escape, modifiers: [])
            }

            TextField(l10n[.joinSpacePlaceholder], text: $input)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(palette.glassInput, in: .rect(cornerRadius: 8, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(palette.border, lineWidth: 0.75)
                }
                .focused($isFocused)
                .onAppear {
                    DispatchQueue.main.async { isFocused = true }
                }
                .onSubmit {
                    submit()
                }

            if let errorMessage {
                Text(errorMessage)
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.destructive)
            }

            HStack {
                Button(l10n[.cancel]) { dismiss() }
                    .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 28))

                Spacer()

                Button(l10n[.joinSpaceInspect]) {
                    submit()
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 28))
                .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 440)
        .background(palette.canvas)
    }

    private func submit() {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard SpaceJoinTarget.parse(trimmed) != nil else {
            errorMessage = SharedSpaceError.invalidJoinLink.localizedDescription
            return
        }
        errorMessage = nil
        dismiss()
        Task {
            _ = try? await store.inspectSpaceLink(trimmed)
        }
    }
}
