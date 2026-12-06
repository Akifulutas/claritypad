import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Share Space Tab

enum ShareSpaceTab: String, CaseIterable, Identifiable {
    case link
    case people
    case suggestions

    var id: String { rawValue }
}

// MARK: - Single Share Dialog (§4.4, §5.2, §5.3 — replaces wizard & tabs)

struct ShareSpaceSheet: View {
    let folderId: String
    var initialTab: ShareSpaceTab = .link
    var onShowToast: ((String) -> Void)? = nil

    @ObservedObject private var store = LibraryStore.shared
    @ObservedObject private var l10n = ClarityL10n.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    private enum PendingDeferredAction: Equatable {
        case shareFolder
        case inviteInput
        case copyLink
        case shareVia
        case emailInvite(String)
    }

    // Add-people & lookup state
    @State private var inviteInput: String = ""
    @FocusState private var isInviteFieldFocused: Bool
    @State private var lookupTask: Task<Void, Never>?
    @State private var isLookingUp: Bool = false
    @State private var lookedUpProfile: GitHubUserProfile?
    @State private var notFoundUsername: String?
    @State private var emailLookupResult: SpaceEmailLookupResult?

    // People & access state
    @State private var isLoadingPeople: Bool = false
    @State private var isInviting: Bool = false
    @State private var busyRequestLogin: String?
    @State private var actionError: String?
    @State private var actionErrorPresentation: SpaceErrorPresentation?
    @State private var showErrorDetails: Bool = false
    @State private var showCopyLinkFallbackOnError: Bool = false

    // Share / visibility / More options state
    @State private var draftVisibility: SharedSpaceVisibility = .private
    @State private var templateLanguage: AppLanguage = ClarityL10n.shared.language
    @State private var isCreating: Bool = false
    @State private var isUpdatingVisibility: Bool = false
    @State private var showMakePublicConfirmation: Bool = false
    @State private var showMoreOptions: Bool = false
    @State private var copiedLinkFeedback: Bool = false
    @State private var showInlineSignInSheet: Bool = false
    @State private var deferredActionAfterSignIn: PendingDeferredAction?
    @StateObject private var sharePickerAnchor = ClaritySharingServiceAnchorHolder()

    private var palette: ClarityGlassPalette {
        ClarityGlassPalette.resolve(colorScheme: colorScheme)
    }

    private var folder: LibraryFolder? {
        store.index.folders.first(where: { $0.id == folderId })
    }

    private var space: SharedSpaceConfig? {
        folder?.sharedSpace
    }

    private var effectiveVisibility: SharedSpaceVisibility {
        space?.visibility ?? draftVisibility
    }

    private var canEditPeople: Bool {
        guard let space else { return true }
        return space.role.canEditDirectly
    }

    private var canChangeGeneralAccess: Bool {
        guard let space else { return true }
        return space.role == .owner
    }

    private var accessRequests: [SpaceAccessRequest] {
        store.pendingAccessRequests[folderId] ?? []
    }

    var body: some View {
        VStack(spacing: 0) {
            if let folder {
                dialogHeader(folder: folder)

                Divider().overlay(palette.border)

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if canEditPeople {
                            inviteBarSection(folder: folder)
                        } else if space != nil {
                            spaceCallout(icon: "info.circle", tint: palette.textSecondary, text: l10n[.editorsOnlyPeopleNote])
                        }

                        if !accessRequests.isEmpty && canEditPeople {
                            incomingAccessRequestsSection
                        }

                        if let actionError {
                            errorBannerView(actionError)
                        }

                        peopleWithAccessSection

                        generalAccessSection

                        if space == nil && !store.hasShownFirstShareNotice {
                            Text(l10n[.deletedNotesHistoryNotice])
                                .font(.system(size: 11))
                                .foregroundStyle(palette.textMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        moreOptionsDisclosure
                    }
                    .padding(20)
                }

                Divider().overlay(palette.border)

                dialogFooter(folder: folder)
            } else {
                VStack(spacing: 12) {
                    Text(l10n[.shareSpaceTitle])
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                    Button(l10n[.done]) { dismiss() }
                        .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 30))
                }
                .padding(24)
            }
        }
        .frame(width: 520, height: 550)
        .background(palette.canvas)
        .onAppear {
            templateLanguage = l10n.language
            if let space {
                draftVisibility = space.visibility
                Task { await refreshPeopleList() }
            }
            if store.pendingShareRequestFolderId == folderId {
                store.pendingShareRequestFolderId = nil
            }
            if initialTab == .people && canEditPeople {
                DispatchQueue.main.async { isInviteFieldFocused = true }
            }
        }
        .onDisappear {
            lookupTask?.cancel()
        }
        .onChange(of: inviteInput) { newValue in
            scheduleLiveLookup(for: newValue)
        }
        .sheet(isPresented: $showInlineSignInSheet) {
            GitHubSignInSheet {
                Task { await executeDeferredActionAfterSignIn() }
            }
        }
        .alert(
            l10n[.makePublicConfirmTitle],
            isPresented: $showMakePublicConfirmation
        ) {
            Button(l10n[.makePublicConfirmButton], role: .destructive) {
                confirmMakePublic()
            }
            Button(l10n[.cancel], role: .cancel) {}
        } message: {
            Text(l10n[.publicVisibilityWarning])
        }
    }

    // MARK: - Header

    private func dialogHeader(folder: LibraryFolder) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "person.2")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(palette.folderBlue)

            Text(l10n.shareDialogTitle(for: folder.name))
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(palette.textPrimary)
                .lineLimit(1)

            Spacer()

            if let space {
                SpaceSyncStatusDot(
                    status: store.activeSyncingFolderIds.contains(folderId) ? .syncing : space.status,
                    errorMessage: space.lastErrorMessage,
                    palette: palette
                )
            }

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(palette.textMuted)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(l10n[.closePreview])
            .help(l10n[.closePreview])
            .keyboardShortcut(.escape, modifiers: [])
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 15)
    }

    // MARK: - Add People Bar & Live Classifier / Lookups (§4.4, §5.3-A/B)

    private func inviteBarSection(folder: LibraryFolder) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TextField(l10n[.invitePersonPlaceholder], text: $inviteInput)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(palette.textPrimary)
                    .focused($isInviteFieldFocused)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(palette.glassInput, in: .rect(cornerRadius: 8, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(isInviteFieldFocused ? palette.accentBorder : palette.border, lineWidth: 0.75)
                    }
                    .onSubmit {
                        handleInviteSubmit()
                    }

                Button {
                    handleInviteSubmit()
                } label: {
                    HStack(spacing: 5) {
                        if isInviting || isCreating {
                            ProgressView().controlSize(.mini)
                        }
                        Text(l10n[.inviteButton])
                    }
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 30))
                .disabled(
                    SpaceInviteClassifier.classify(inviteInput) == .empty
                        || isInviting
                        || isCreating
                )
            }

            if isLookingUp {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text(l10n[.lookupChecking])
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.textMuted)
                }
            } else if let profile = lookedUpProfile {
                liveProfilePreviewCard(profile: profile)
            } else if let notFound = notFoundUsername {
                spaceCallout(
                    icon: "person.crop.circle.badge.questionmark",
                    tint: palette.textSecondary,
                    text: l10n.userNotFoundHint(notFound)
                )
            } else if let emailResult = emailLookupResult {
                emailLookupCard(result: emailResult, folder: folder)
            }
        }
    }

    private func liveProfilePreviewCard(profile: GitHubUserProfile) -> some View {
        HStack(spacing: 10) {
            userAvatar(url: profile.avatarNSURL, initials: String(profile.displayLabel.prefix(2)).uppercased(), size: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(profile.displayLabel)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                Text(profile.handle)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(palette.textSecondary)
            }
            Spacer()
            Button(l10n[.inviteButton]) {
                inviteResolvedUsername(profile.login)
            }
            .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: false, height: 24))
            .disabled(isInviting || isCreating)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(palette.glassPanel, in: .rect(cornerRadius: 9, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(palette.accentBorder, lineWidth: 0.75)
        }
    }

    @ViewBuilder
    private func emailLookupCard(result: SpaceEmailLookupResult, folder: LibraryFolder) -> some View {
        switch result {
        case .uniqueMatch(let profile):
            HStack(spacing: 10) {
                userAvatar(url: profile.avatarNSURL, initials: String(profile.displayLabel.prefix(2)).uppercased(), size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(l10n.isThisGitHubUser(profile.login))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                    if profile.displayLabel != profile.login {
                        Text(profile.displayLabel)
                            .font(.system(size: 11))
                            .foregroundStyle(palette.textSecondary)
                    }
                }
                Spacer()
                Button(l10n[.inviteButton]) {
                    inviteResolvedUsername(profile.login)
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 24))
                .disabled(isInviting || isCreating)

                if case .email(let originalEmail) = SpaceInviteClassifier.classify(inviteInput) {
                    Button(l10n[.sendLinkByEmail]) {
                        emailLookupResult = .noUniqueMatch(email: originalEmail)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.textSecondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(palette.accentSurface.opacity(0.65), in: .rect(cornerRadius: 9, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(palette.accentBorder, lineWidth: 0.75)
            }

        case .noUniqueMatch(let email):
            VStack(alignment: .leading, spacing: 8) {
                Text(l10n.emailInviteNoMatchNotice(email))
                    .font(.system(size: 12))
                    .foregroundStyle(palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    triggerEmailInviteFallback(email: email, folder: folder)
                } label: {
                    Label(l10n[.sendLinkByEmail], systemImage: "envelope")
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: false, height: 26))
                .disabled(isCreating)
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.glassPanel, in: .rect(cornerRadius: 9, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(palette.border, lineWidth: 0.75)
            }
        }
    }

    // MARK: - Highlighted Incoming Access Requests (§5.3-C)

    private var incomingAccessRequestsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(accessRequests) { request in
                HStack(spacing: 10) {
                    userAvatar(
                        url: request.avatarNSURL,
                        initials: String(request.displayLabel.prefix(2)).uppercased(),
                        size: 28
                    )

                    VStack(alignment: .leading, spacing: 1) {
                        Text(l10n.userAsksForAccess(request.login))
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                        if request.displayLabel != request.login {
                            Text(request.displayLabel)
                                .font(.system(size: 11))
                                .foregroundStyle(palette.textSecondary)
                        }
                    }

                    Spacer()

                    Button {
                        Task { await acceptIncomingRequest(request) }
                    } label: {
                        HStack(spacing: 4) {
                            if busyRequestLogin == request.login {
                                ProgressView().controlSize(.mini)
                            }
                            Text(l10n[.addButton])
                        }
                    }
                    .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 26))
                    .disabled(busyRequestLogin != nil)

                    Button(l10n[.ignoreButton]) {
                        store.ignoreAccessRequest(folderId: folderId, requesterLogin: request.login)
                    }
                    .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 26))
                    .disabled(busyRequestLogin == request.login)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(palette.accentSurface, in: .rect(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(palette.accentBorder, lineWidth: 0.9)
                }
            }
        }
    }

    // MARK: - People With Access (§4.4)

    private var peopleWithAccessSection: some View {
        let members = store.spaceCollaborators[folderId] ?? []

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(l10n[.peopleWithAccess])
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.textSecondary)
                if isLoadingPeople {
                    ProgressView().controlSize(.mini)
                }
            }

            if space == nil || members.isEmpty {
                localOrCurrentOwnerRow
            } else {
                VStack(spacing: 6) {
                    ForEach(members) { person in
                        collaboratorRow(person)
                    }
                }
            }
        }
    }

    private var localOrCurrentOwnerRow: some View {
        let account = store.githubAccount
        let displayName = account?.displayLabel ?? l10n[.roleOwner]
        let initials = account?.initials ?? String(l10n[.roleOwner].prefix(1)).uppercased()
        let roleLabel = space.map { l10n.spaceRoleLabel(rawKey: $0.role.rawValue) } ?? l10n[.roleOwner]

        return HStack(spacing: 10) {
            userAvatar(url: account?.avatarNSURL, initials: initials, size: 28)

            VStack(alignment: .leading, spacing: 1) {
                Text(l10n.shareDialogYouLabel(displayName))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(palette.textPrimary)
                if let account {
                    Text(account.handle)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(palette.textMuted)
                }
            }

            Spacer()

            Text(roleLabel)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(palette.textSecondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(palette.glassPanel, in: .rect(cornerRadius: 9, style: .continuous))
    }

    private func collaboratorRow(_ person: SpaceCollaborator) -> some View {
        let isSelf = store.githubAccount?.login.caseInsensitiveCompare(person.login) == .orderedSame
        let displayTitle = isSelf ? l10n.shareDialogYouLabel(person.login) : "@\(person.login)"
        let canRemove = (space?.role.canManagePeople == true && person.role != .owner)
            || (person.isPendingInvitation && space?.role.canEditDirectly == true)

        return HStack(spacing: 10) {
            userAvatar(
                url: person.avatarURL.flatMap(URL.init(string:)),
                initials: String(person.login.prefix(2)).uppercased(),
                size: 28
            )

            VStack(alignment: .leading, spacing: 1) {
                Text(displayTitle)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(palette.textPrimary)
                if let email = person.inviteeEmail, !email.isEmpty {
                    Text(email)
                        .font(.system(size: 11))
                        .foregroundStyle(palette.textMuted)
                }
            }

            Spacer()

            Text(person.isPendingInvitation ? l10n[.roleInvited] : l10n.spaceRoleLabel(rawKey: person.role.rawValue))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(person.isPendingInvitation ? Color.orange : palette.textSecondary)

            if canRemove {
                Menu {
                    Button(
                        person.isPendingInvitation ? l10n[.cancelInvitation] : l10n[.removePerson],
                        role: .destructive
                    ) {
                        Task { await removePerson(person) }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.textSecondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .accessibilityLabel(person.isPendingInvitation ? l10n[.cancelInvitation] : l10n[.removePerson])
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(palette.glassPanel, in: .rect(cornerRadius: 9, style: .continuous))
    }

    // MARK: - General Access (§4.4)

    private var generalAccessSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(l10n[.generalAccess])
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.textSecondary)

            HStack(spacing: 10) {
                Image(systemName: effectiveVisibility == .private ? "lock.fill" : "globe")
                    .font(.system(size: 13))
                    .foregroundStyle(effectiveVisibility == .private ? palette.textSecondary : palette.folderBlue)
                    .frame(width: 20)

                if canChangeGeneralAccess {
                    Menu {
                        Button {
                            requestVisibilityChange(to: .private)
                        } label: {
                            Label(l10n[.onlyInvited], systemImage: "lock")
                        }

                        Button {
                            requestVisibilityChange(to: .public)
                        } label: {
                            Label(l10n[.anyoneWithLink], systemImage: "globe")
                        }
                    } label: {
                        HStack(spacing: 6) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(effectiveVisibility == .private ? l10n[.onlyInvited] : l10n[.anyoneWithLink])
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(palette.textPrimary)
                                if effectiveVisibility == .public {
                                    Text(l10n[.anyoneHint])
                                        .font(.system(size: 11))
                                        .foregroundStyle(palette.textSecondary)
                                }
                            }
                            Spacer()
                            if isUpdatingVisibility {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(palette.textMuted)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .disabled(isUpdatingVisibility || isCreating)
                } else {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(effectiveVisibility == .private ? l10n[.onlyInvited] : l10n[.anyoneWithLink])
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(palette.textPrimary)
                        if effectiveVisibility == .public {
                            Text(l10n[.anyoneHint])
                                .font(.system(size: 11))
                                .foregroundStyle(palette.textSecondary)
                        }
                    }
                    Spacer()
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(palette.glassPanel, in: .rect(cornerRadius: 9, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(palette.border, lineWidth: 0.75)
            }

            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "info.circle")
                    .font(.system(size: 11))
                    .foregroundStyle(palette.textMuted)
                    .padding(.top, 1)
                Text(l10n[.privateVisibilityHint])
                    .font(.system(size: 11))
                    .foregroundStyle(palette.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - More Options Disclosure (§4.4)

    private var moreOptionsDisclosure: some View {
        DisclosureGroup(l10n[.moreOptions], isExpanded: $showMoreOptions) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(l10n[.spaceLanguageLabel])
                        .font(.system(size: 12))
                        .foregroundStyle(palette.textSecondary)
                    Spacer()
                    if space == nil {
                        Picker("", selection: $templateLanguage) {
                            ForEach(AppLanguage.allCases) { lang in
                                Text(lang.displayName).tag(lang)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 140)
                    } else if let space {
                        let langCode = space.language ?? l10n.language.rawValue
                        Text(AppLanguage(rawValue: langCode)?.displayName ?? langCode)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(palette.textPrimary)
                    }
                }

                if space != nil {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(l10n[.localFolderLabel])
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(palette.textSecondary)

                        if let dirURL = store.materializedDirectoryURL(forFolderId: folderId) {
                            Text((dirURL.path as NSString).abbreviatingWithTildeInPath)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(palette.textPrimary)
                                .textSelection(.enabled)
                                .lineLimit(2)
                                .truncationMode(.middle)

                            HStack(spacing: 8) {
                                Button(l10n[.openSpaceFolderInFinder]) {
                                    store.revealSharedSpaceInFinder(folderId: folderId)
                                }
                                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 24))

                                Button(l10n[.copyFolderPath]) {
                                    _ = DocumentClipboard.write(plain: dirURL.path, rtf: nil)
                                    onShowToast?(l10n[.folderPathCopied])
                                }
                                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 24))
                            }
                        } else {
                            Button(l10n[.chooseSpacesFolder]) {
                                _ = store.materializeSpaceToDisk(folderId: folderId, promptIfNeeded: true)
                            }
                            .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 24))
                        }
                    }
                }

                if let space {
                    HStack(spacing: 12) {
                        if let settingsURL = space.githubSettingsURL {
                            Button {
                                NSWorkspace.shared.open(settingsURL)
                            } label: {
                                Label(l10n[.spaceSettingsOnGitHub], systemImage: "arrow.up.right.square")
                                    .font(.system(size: 11.5, weight: .medium))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(palette.accentText)
                        }

                        Button {
                            copyInviteLinkAndNotify(space.macShareURLString, showWhatsAppToast: false)
                        } label: {
                            Label(l10n[.copyMacLink], systemImage: "link")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(palette.textSecondary)
                    }
                }
            }
            .padding(.top, 10)
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(palette.textSecondary)
    }

    // MARK: - Footer (§4.4: Copy link + Share via… | Share or Done)

    private func dialogFooter(folder: LibraryFolder) -> some View {
        HStack(spacing: 10) {
            Button {
                triggerCopyLinkAction()
            } label: {
                Label(copiedLinkFeedback ? l10n[.linkCopied] : l10n[.copyLink], systemImage: "link")
            }
            .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 28))
            .disabled(isCreating)

            Button {
                triggerShareViaAction(folder: folder)
            } label: {
                Label(l10n[.shareVia], systemImage: "square.and.arrow.up")
            }
            .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 28))
            .background(SharingAnchorRepresentable(holder: sharePickerAnchor))
            .disabled(isCreating)

            Spacer()

            if space != nil {
                Button(l10n[.done]) {
                    dismiss()
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 28))
                .keyboardShortcut(.defaultAction)
            } else {
                Button {
                    triggerSilentShare(followUp: .shareFolder)
                } label: {
                    HStack(spacing: 6) {
                        if isCreating {
                            ProgressView().controlSize(.mini)
                        }
                        Text(isCreating ? l10n[.creatingSpace] : l10n[.createSpace])
                    }
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 28))
                .disabled(isCreating)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 13)
    }

    // MARK: - Actions & Resumption

    private func clearActionError() {
        actionError = nil
        actionErrorPresentation = nil
        showErrorDetails = false
        showCopyLinkFallbackOnError = false
    }

    private func setActionError(_ error: Error) {
        let presentation = SpaceErrorMapper.presentation(
            for: error,
            folderId: folderId,
            folderName: folder?.name,
            folderVisibility: space?.visibility ?? draftVisibility,
            isSignedIn: store.isSignedInToGitHub,
            shareURLString: space?.webShareURLString,
            language: l10n.language
        )
        actionErrorPresentation = presentation
        actionError = presentation.message
        showErrorDetails = false
        showCopyLinkFallbackOnError = (presentation.primaryAction == .copyLink)
    }

    private func scheduleLiveLookup(for raw: String) {
        lookupTask?.cancel()
        clearActionError()
        emailLookupResult = nil

        let kind = SpaceInviteClassifier.classify(raw)
        switch kind {
        case .empty:
            isLookingUp = false
            lookedUpProfile = nil
            notFoundUsername = nil
        case .email:
            isLookingUp = false
            lookedUpProfile = nil
            notFoundUsername = nil
        case .username(let username):
            notFoundUsername = nil
            guard store.isSignedInToGitHub, SpaceInviteClassifier.isValidGitHubUsername(username) else {
                isLookingUp = false
                lookedUpProfile = nil
                return
            }
            isLookingUp = true
            lookupTask = Task {
                try? await Task.sleep(for: .milliseconds(260))
                guard !Task.isCancelled else { return }
                do {
                    let profile = try await store.lookupGitHubUser(username: username)
                    guard !Task.isCancelled else { return }
                    isLookingUp = false
                    lookedUpProfile = profile
                    notFoundUsername = (profile == nil) ? username : nil
                } catch {
                    guard !Task.isCancelled else { return }
                    isLookingUp = false
                }
            }
        }
    }

    private func handleInviteSubmit() {
        let kind = SpaceInviteClassifier.classify(inviteInput)
        switch kind {
        case .empty:
            return
        case .username:
            if !store.isSignedInToGitHub {
                deferredActionAfterSignIn = .inviteInput
                showInlineSignInSheet = true
                return
            }
            Task { await submitUsernameInvite() }
        case .email(let email):
            if !store.isSignedInToGitHub {
                deferredActionAfterSignIn = .emailInvite(email)
                showInlineSignInSheet = true
                return
            }
            Task { await submitEmailLookup(email: email) }
        }
    }

    private func inviteResolvedUsername(_ username: String) {
        inviteInput = username
        handleInviteSubmit()
    }

    private func submitUsernameInvite() async {
        guard case .username(let rawUsername) = SpaceInviteClassifier.classify(inviteInput), !isInviting else {
            return
        }
        guard SpaceInviteClassifier.isValidGitHubUsername(rawUsername) else {
            notFoundUsername = rawUsername
            return
        }

        isInviting = true
        clearActionError()
        defer { isInviting = false }

        do {
            let folderNow = try await ensureFolderSharedSilentlyIfNeeded()
            if lookedUpProfile?.login.caseInsensitiveCompare(rawUsername) != .orderedSame {
                let verified = try await store.lookupGitHubUser(username: rawUsername)
                guard let verified else {
                    lookedUpProfile = nil
                    notFoundUsername = rawUsername
                    return
                }
                lookedUpProfile = verified
            }
            try await store.inviteCollaborator(folderId: folderNow.id, username: rawUsername)
            inviteInput = ""
            lookedUpProfile = nil
            notFoundUsername = nil
            onShowToast?(l10n[.inviteSent])
        } catch SharedSpaceError.userNotFound(let unknown) {
            notFoundUsername = unknown
        } catch {
            setActionError(error)
        }
    }

    private func submitEmailLookup(email: String) async {
        guard !isLookingUp else { return }
        isLookingUp = true
        clearActionError()
        do {
            let result = try await store.lookupGitHubUserByEmail(email)
            isLookingUp = false
            emailLookupResult = result
        } catch {
            isLookingUp = false
            emailLookupResult = .noUniqueMatch(email: email)
        }
    }

    private func triggerEmailInviteFallback(email: String, folder: LibraryFolder) {
        if space == nil && !store.isSignedInToGitHub {
            deferredActionAfterSignIn = .emailInvite(email)
            showInlineSignInSheet = true
            return
        }
        Task {
            do {
                let sharedFolder = try await ensureFolderSharedSilentlyIfNeeded()
                guard let shared = sharedFolder.sharedSpace,
                      let mailURL = SpaceInviteClassifier.mailtoInviteURL(
                        email: email,
                        folderName: sharedFolder.name,
                        inviteURL: shared.webShareURLString,
                        language: templateLanguage
                      ) else {
                    return
                }
                inviteInput = ""
                emailLookupResult = nil
                NSWorkspace.shared.open(mailURL)
            } catch {
                setActionError(error)
            }
        }
    }

    private func acceptIncomingRequest(_ request: SpaceAccessRequest) async {
        busyRequestLogin = request.login
        clearActionError()
        do {
            try await store.acceptAccessRequest(folderId: folderId, requesterLogin: request.login)
            onShowToast?(l10n[.inviteSent])
        } catch {
            setActionError(error)
        }
        busyRequestLogin = nil
    }

    private func removePerson(_ person: SpaceCollaborator) async {
        clearActionError()
        do {
            try await store.removeCollaborator(folderId: folderId, collaborator: person)
        } catch {
            setActionError(error)
        }
    }

    private func requestVisibilityChange(to next: SharedSpaceVisibility) {
        guard next != effectiveVisibility else { return }
        if next == .public {
            showMakePublicConfirmation = true
            return
        }
        applyVisibilityChange(to: .private)
    }

    private func confirmMakePublic() {
        applyVisibilityChange(to: .public)
    }

    private func applyVisibilityChange(to next: SharedSpaceVisibility) {
        if space == nil {
            draftVisibility = next
            return
        }
        Task {
            isUpdatingVisibility = true
            clearActionError()
            do {
                try await store.updateSpaceVisibility(folderId: folderId, visibility: next)
            } catch {
                setActionError(error)
            }
            isUpdatingVisibility = false
        }
    }

    private func triggerCopyLinkAction() {
        if let space {
            copyInviteLinkAndNotify(space.webShareURLString, showWhatsAppToast: true)
        } else {
            triggerSilentShare(followUp: .copyLink)
        }
    }

    private func triggerShareViaAction(folder: LibraryFolder) {
        if let space {
            presentShareViaPicker(folderName: folder.name, url: space.webShareURLString)
        } else {
            triggerSilentShare(followUp: .shareVia)
        }
    }

    private func triggerSilentShare(followUp: PendingDeferredAction) {
        guard store.isSignedInToGitHub else {
            deferredActionAfterSignIn = followUp
            showInlineSignInSheet = true
            return
        }
        Task {
            do {
                let sharedFolder = try await ensureFolderSharedSilentlyIfNeeded()
                guard let shared = sharedFolder.sharedSpace else { return }
                if followUp == .shareVia {
                    presentShareViaPicker(folderName: sharedFolder.name, url: shared.webShareURLString)
                }
            } catch {
                setActionError(error)
            }
        }
    }

    private func executeDeferredActionAfterSignIn() async {
        guard let pending = deferredActionAfterSignIn else { return }
        deferredActionAfterSignIn = nil
        switch pending {
        case .shareFolder, .copyLink:
            _ = try? await ensureFolderSharedSilentlyIfNeeded()
        case .shareVia:
            if let sharedFolder = try? await ensureFolderSharedSilentlyIfNeeded(),
               let shared = sharedFolder.sharedSpace {
                presentShareViaPicker(folderName: sharedFolder.name, url: shared.webShareURLString)
            }
        case .inviteInput:
            await submitUsernameInvite()
        case .emailInvite(let email):
            if let folder {
                triggerEmailInviteFallback(email: email, folder: folder)
            }
        }
    }

    private func ensureFolderSharedSilentlyIfNeeded() async throws -> LibraryFolder {
        if let folder, folder.sharedSpace != nil {
            return folder
        }
        guard let folder else {
            throw SharedSpaceError.notFound("Folder not found.")
        }
        guard !isCreating else {
            return folder
        }
        isCreating = true
        actionError = nil
        defer { isCreating = false }

        let sharedFolder = try await store.shareFolderAsSpace(
            folderId: folderId,
            spaceName: folder.name,
            visibility: draftVisibility,
            language: templateLanguage
        )
        if store.materializedDirectoryURL(forFolderId: folderId) == nil {
            _ = store.materializeSpaceToDisk(folderId: folderId, promptIfNeeded: false)
        }
        if let link = sharedFolder.sharedSpace?.webShareURLString {
            copyInviteLinkAndNotify(link, showWhatsAppToast: true)
        }
        await refreshPeopleList()
        return sharedFolder
    }

    private func presentShareViaPicker(folderName: String, url: String) {
        let message = SpaceTemplates.localizedShareInviteMessage(
            folderName: folderName,
            url: url,
            language: templateLanguage
        )
        store.noteSelfCopiedInviteText(message)
        sharePickerAnchor.present(items: [message]) {
            copyInviteLinkAndNotify(message, showWhatsAppToast: true)
        }
    }

    private func copyInviteLinkAndNotify(_ value: String, showWhatsAppToast: Bool) {
        store.noteSelfCopiedInviteText(value)
        _ = DocumentClipboard.write(plain: value, rtf: nil)
        copiedLinkFeedback = true
        onShowToast?(showWhatsAppToast ? l10n[.linkCopiedWhatsAppToast] : l10n[.linkCopied])
        Task {
            try? await Task.sleep(for: .milliseconds(1800))
            if copiedLinkFeedback {
                copiedLinkFeedback = false
            }
        }
    }

    private func refreshPeopleList() async {
        guard space != nil, !isLoadingPeople else { return }
        isLoadingPeople = true
        do {
            _ = try await store.refreshSpacePeople(folderId: folderId)
        } catch {
            // Keep cached/owner row visible silently when offline
        }
        isLoadingPeople = false
    }

    private func errorBannerView(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.destructive)
                    .padding(.top, 1)
                    .accessibilityHidden(true)
                Text(text)
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.destructive)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let presentation = actionErrorPresentation {
                HStack(spacing: 8) {
                    if let actionTitle = presentation.primaryActionTitle {
                        Button(actionTitle) {
                            Task {
                                await performShareDialogErrorAction(presentation)
                            }
                        }
                        .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 24))
                    } else if showCopyLinkFallbackOnError, let space {
                        Button(l10n[.copyLink]) {
                            copyInviteLinkAndNotify(space.webShareURLString, showWhatsAppToast: true)
                        }
                        .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 24))
                    }

                    if presentation.technicalDetails != nil {
                        Button(showErrorDetails ? l10n[.errorActionHideDetails] : l10n[.errorActionShowDetails]) {
                            showErrorDetails.toggle()
                        }
                        .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 24))
                    }
                }

                if showErrorDetails, let details = presentation.technicalDetails, !details.isEmpty {
                    Text(details)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(palette.textSecondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if showCopyLinkFallbackOnError, let space {
                Button(l10n[.copyLink]) {
                    copyInviteLinkAndNotify(space.webShareURLString, showWhatsAppToast: true)
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 24))
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.destructive.opacity(0.08), in: .rect(cornerRadius: 9, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(palette.destructive.opacity(0.24), lineWidth: 0.75)
        }
    }

    @MainActor
    private func performShareDialogErrorAction(_ presentation: SpaceErrorPresentation) async {
        guard let kind = presentation.primaryAction else { return }
        switch kind {
        case .copyLink:
            if let space {
                copyInviteLinkAndNotify(space.webShareURLString, showWhatsAppToast: true)
            } else {
                await store.performSpaceErrorAction(presentation)
                onShowToast?(l10n[.linkCopiedWhatsAppToast])
            }
        case .continueWithGitHub:
            clearActionError()
            showInlineSignInSheet = true
        case .keepAsMyFolder:
            _ = store.keepSharedFolderAsLocalCopy(folderId: folderId)
            dismiss()
        case .chooseStorageFolder, .tryAgain:
            clearActionError()
            await store.performSpaceErrorAction(presentation)
        }
    }

    private func spaceCallout(icon: String, tint: Color, text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
                .padding(.top, 1)
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(palette.isDark ? 0.14 : 0.08), in: .rect(cornerRadius: 9, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(tint.opacity(0.24), lineWidth: 0.75)
        }
    }

    @ViewBuilder
    private func userAvatar(url: URL?, initials: String, size: CGFloat) -> some View {
        if let url, store.isSignedInToGitHub {
            AsyncImage(url: url) { phase in
                if case .success(let image) = phase {
                    image.resizable().scaledToFill()
                } else {
                    initialsCircle(initials, size: size)
                }
            }
            .frame(width: size, height: size)
            .clipShape(Circle())
        } else {
            initialsCircle(initials, size: size)
        }
    }

    private func initialsCircle(_ initials: String, size: CGFloat) -> some View {
        Circle()
            .fill(palette.accentSurface)
            .frame(width: size, height: size)
            .overlay {
                Text(initials.isEmpty ? "?" : initials)
                    .font(.system(size: max(9, size * 0.39), weight: .semibold))
                    .foregroundStyle(palette.accentText)
            }
    }
}

// MARK: - Two-Step GitHub Sign-In Component (§5.1-A)

struct GitHubSignInView: View {
    let palette: ClarityGlassPalette
    var showsAppIcon: Bool = true
    var onAuthenticated: (() -> Void)? = nil
    var onSignedIn: (() -> Void)? = nil

    @ObservedObject private var store = LibraryStore.shared
    @ObservedObject private var l10n = ClarityL10n.shared

    @State private var publicOnly: Bool = false
    @State private var showWhyGitHub: Bool = false
    @State private var showOtherSignInOptions: Bool = false
    @State private var patDraft: String = ""
    @State private var copiedAgainFeedback: Bool = false
    @State private var completedAccount: GitHubAccountSession?
    @State private var localSharedError: SharedSpaceError?
    @State private var localErrorMessage: String?
    @State private var pollTask: Task<Void, Never>?
    @State private var confirmationTask: Task<Void, Never>?

    var body: some View {
        Group {
            if let account = completedAccount {
                signedInConfirmationView(account: account)
            } else if let challenge = store.activeDeviceChallenge {
                deviceCodeStepView(challenge: challenge)
            } else {
                introStepView
            }
        }
        .onDisappear {
            pollTask?.cancel()
            confirmationTask?.cancel()
        }
    }

    // MARK: Step 1 — Welcome & Single Primary CTA

    private var introStepView: some View {
        VStack(spacing: 16) {
            if showsAppIcon {
                Image("ClarityBrandIcon")
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 52, height: 52)
                    .clipShape(.rect(cornerRadius: 12, style: .continuous))
                    .shadow(color: Color.black.opacity(0.14), radius: 8, y: 3)
                    .accessibilityHidden(true)
            }

            Text(l10n[.deviceFlowTitle])
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(palette.textPrimary)
                .multilineTextAlignment(.center)

            if let errorMessage = resolvedErrorMessage {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(palette.destructive)
                            .font(.system(size: 13))
                        Text(errorMessage)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(palette.destructive)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if isExpiredError {
                        Button(l10n[.getNewCode]) {
                            retryDeviceFlow()
                        }
                        .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 28))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(palette.destructive.opacity(0.08), in: .rect(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(palette.destructive.opacity(0.28), lineWidth: 0.75)
                }
            }

            VStack(spacing: 10) {
                Button {
                    startDeviceFlow()
                } label: {
                    HStack(spacing: 8) {
                        if store.isSigningInToGitHub && store.activeDeviceChallenge == nil {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text(l10n[.continueGitHub])
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .frame(maxWidth: 260)
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 36))
                .disabled(store.isSigningInToGitHub)
                .keyboardShortcut(.defaultAction)

                Button(l10n[.noAccount]) {
                    if let url = URL(string: "https://github.com/signup") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.link)
                .font(.system(size: 12))
            }

            Divider()
                .overlay(palette.border)
                .padding(.top, 4)

            VStack(alignment: .leading, spacing: 10) {
                DisclosureGroup(l10n[.whyGitHub], isExpanded: $showWhyGitHub) {
                    Text(l10n[.whyGitHubBody])
                        .font(.system(size: 12))
                        .foregroundStyle(palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 6)
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(palette.textPrimary)

                DisclosureGroup(l10n[.otherSignIn], isExpanded: $showOtherSignInOptions) {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle(l10n[.publicSpacesOnly], isOn: $publicOnly)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 12))
                            .foregroundStyle(palette.textSecondary)
                            .disabled(store.isSigningInToGitHub)

                        HStack(spacing: 8) {
                            SecureField(l10n[.tokenPlaceholder], text: $patDraft)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12, design: .monospaced))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(palette.glassInput, in: .rect(cornerRadius: 8, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(palette.border, lineWidth: 0.75)
                                }

                            Button(l10n[.useToken]) {
                                Task { await signInWithPAT() }
                            }
                            .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 28))
                            .disabled(patDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.isSigningInToGitHub)
                        }
                    }
                    .padding(.top, 8)
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(palette.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Step 2 — Code Screen (Auto-Copied + Browser Opened)

    private func deviceCodeStepView(challenge: DeviceCodeChallenge) -> some View {
        VStack(spacing: 16) {
            Text(challenge.userCode)
                .font(.system(size: 28, weight: .bold, design: .monospaced))
                .tracking(3)
                .foregroundStyle(palette.textPrimary)
                .textSelection(.enabled)
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
                .background(palette.glassInput, in: .rect(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(palette.accentBorder, lineWidth: 1)
                }

            HStack(spacing: 6) {
                Image(systemName: copiedAgainFeedback ? "checkmark.circle.fill" : "doc.on.clipboard")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(palette.accent)
                Text(l10n[.codeCopied])
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(palette.textPrimary)
            }

            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text(l10n[.waitingForAuthorization])
                    .font(.system(size: 12))
                    .foregroundStyle(palette.textMuted)
            }
            .padding(.top, 2)

            HStack(spacing: 10) {
                Button(l10n[.copyAgain]) {
                    _ = DocumentClipboard.write(plain: challenge.userCode, rtf: nil)
                    copiedAgainFeedback = true
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 28))

                Button(l10n[.openGitHubPageAgain]) {
                    openVerificationURL(for: challenge)
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 28))

                Button(l10n[.cancel]) {
                    localSharedError = nil
                    localErrorMessage = nil
                    pollTask?.cancel()
                    store.cancelGitHubDeviceSignIn()
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(palette.textSecondary)
                .padding(.horizontal, 8)
            }
            .padding(.top, 4)
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
    }

    // MARK: Step 3 — Brief Signed-In Confirmation (~1s)

    private func signedInConfirmationView(account: GitHubAccountSession) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 42))
                .foregroundStyle(Color.green)

            Text(l10n.signedInAs(account.login))
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(palette.textPrimary)

            if account.displayLabel != account.login {
                Text(account.displayLabel)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.textSecondary)
            }
        }
        .padding(.vertical, 36)
        .frame(maxWidth: .infinity)
    }

    private var activeSharedError: SharedSpaceError? {
        localSharedError ?? store.authError
    }

    private var isExpiredError: Bool {
        activeSharedError == .deviceFlowExpired
    }

    private var resolvedErrorMessage: String? {
        if let activeSharedError {
            return activeSharedError.localizedDescription(for: l10n.language)
        }
        return localErrorMessage ?? store.authErrorMessage
    }

    private func startDeviceFlow() {
        runDeviceFlow(isRetry: false)
    }

    private func retryDeviceFlow() {
        runDeviceFlow(isRetry: true)
    }

    private func runDeviceFlow(isRetry: Bool) {
        localSharedError = nil
        localErrorMessage = nil
        copiedAgainFeedback = false
        pollTask?.cancel()
        pollTask = Task {
            do {
                let challenge: DeviceCodeChallenge
                if isRetry {
                    challenge = try await store.retryGitHubDeviceSignIn(publicOnly: publicOnly)
                } else {
                    challenge = try await store.startGitHubDeviceSignIn(publicOnly: publicOnly)
                }
                guard !Task.isCancelled else { return }

                // §5.1-A: Automatically copy code and open GitHub verification page.
                _ = DocumentClipboard.write(plain: challenge.userCode, rtf: nil)
                openVerificationURL(for: challenge)

                let account = try await store.pollGitHubDeviceSignIn(
                    challenge: challenge,
                    publicOnly: publicOnly,
                    autoResumePendingAction: false
                )
                guard !Task.isCancelled else { return }
                handleAuthenticatedAccount(account)
            } catch is CancellationError {
                return
            } catch {
                captureError(error)
            }
        }
    }

    private func signInWithPAT() async {
        localSharedError = nil
        localErrorMessage = nil
        do {
            let account = try await store.signInWithPersonalAccessToken(
                patDraft,
                publicOnly: publicOnly,
                autoResumePendingAction: false
            )
            patDraft = ""
            handleAuthenticatedAccount(account)
        } catch {
            captureError(error)
        }
    }

    private func handleAuthenticatedAccount(_ account: GitHubAccountSession) {
        onAuthenticated?()
        completedAccount = account
        confirmationTask?.cancel()
        confirmationTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(950))
            guard !Task.isCancelled else { return }
            onSignedIn?()
            // Run pending-action resumption on an unowned main-actor task so dismissing the sheet
            // does not cancel resumption mid-flight.
            Task { @MainActor in
                if store.isSignInSheetPresented {
                    store.isSignInSheetPresented = false
                }
                try? await Task.sleep(for: .milliseconds(140))
                _ = await store.resumePendingAuthAction()
            }
        }
    }

    private func captureError(_ error: Error) {
        if let shared = error as? SharedSpaceError {
            if shared == .cancelled { return }
            localSharedError = shared
            localErrorMessage = shared.localizedDescription(for: l10n.language)
        } else {
            localSharedError = nil
            localErrorMessage = error.localizedDescription
        }
    }

    private func openVerificationURL(for challenge: DeviceCodeChallenge) {
        if let url = challenge.verificationURL ?? URL(string: challenge.verificationURI) {
            NSWorkspace.shared.open(url)
        }
    }
}

/// Modal sheet wrapper around `GitHubSignInView` used across workspace actions, Settings, and Join flow.
struct GitHubSignInSheet: View {
    var onSignedIn: (() -> Void)? = nil

    @ObservedObject private var store = LibraryStore.shared
    @ObservedObject private var l10n = ClarityL10n.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @State private var didCompleteSignIn: Bool = false

    private var palette: ClarityGlassPalette {
        ClarityGlassPalette.resolve(colorScheme: colorScheme)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button {
                    if !didCompleteSignIn {
                        store.dismissSignInPrompt()
                    }
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(palette.textMuted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(l10n[.closePreview])
                .help(l10n[.closePreview])
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 4)

            ScrollView {
                GitHubSignInView(
                    palette: palette,
                    showsAppIcon: true,
                    onAuthenticated: {
                        didCompleteSignIn = true
                    },
                    onSignedIn: {
                        didCompleteSignIn = true
                        onSignedIn?()
                        dismiss()
                    }
                )
                .padding(.horizontal, 24)
                .padding(.top, 6)
                .padding(.bottom, 22)
            }
        }
        .frame(width: 440, height: 420)
        .background(palette.canvas)
        .onDisappear {
            if !didCompleteSignIn {
                store.dismissSignInPrompt()
            }
        }
    }
}

// MARK: - Reusable Sync Status Dot (3000ms Tooltip)

struct SpaceSyncStatusDot: View {
    let status: SharedSpaceSyncStatus
    var errorMessage: String? = nil
    let palette: ClarityGlassPalette
    var size: CGFloat = 8

    @ObservedObject private var l10n = ClarityL10n.shared

    private var dotColor: Color {
        switch status {
        case .synced: return Color.green
        case .syncing: return palette.accent
        case .offline: return palette.textMuted
        case .attention: return Color.orange
        }
    }

    private var tooltipText: String {
        let base = l10n.spaceSyncStatusLabel(rawKey: status.rawValue)
        if status == .attention, let errorMessage, !errorMessage.isEmpty {
            return "\(base) — \(errorMessage)"
        }
        return base
    }

    var body: some View {
        Circle()
            .fill(dotColor)
            .frame(width: size, height: size)
            .overlay {
                if status == .syncing {
                    Circle()
                        .stroke(palette.accent.opacity(0.45), lineWidth: 2)
                        .scaleEffect(1.45)
                }
            }
            .help(tooltipText)
            .accessibilityLabel(tooltipText)
    }
}

// MARK: - Subtle Frontmatter Type / Status Chips (Reader Mode)

struct SpaceFrontmatterChipsView: View {
    let noteType: SpaceNoteType?
    let noteStatus: SpaceNoteStatus?
    let palette: ClarityGlassPalette

    @ObservedObject private var l10n = ClarityL10n.shared

    var body: some View {
        if noteType != nil || noteStatus != nil {
            HStack(spacing: 6) {
                if let noteType {
                    Text(l10n.spaceNoteTypeLabel(rawKey: noteType.rawValue))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(palette.accentText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(palette.accentSurface, in: Capsule())
                }

                if let noteStatus {
                    let chipTint = statusTint(for: noteStatus)
                    Text(l10n.spaceNoteStatusLabel(rawKey: noteStatus.rawValue))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(chipTint)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(chipTint.opacity(palette.isDark ? 0.18 : 0.12), in: Capsule())
                        .help(noteStatus == .reviewed ? l10n[.noteStatusReviewedTooltip] : l10n.spaceNoteStatusLabel(rawKey: noteStatus.rawValue))
                }
            }
        }
    }

    private func statusTint(for status: SpaceNoteStatus) -> Color {
        switch status {
        case .draft: return palette.textSecondary
        case .needsReview: return Color.orange
        case .reviewed: return Color.green
        }
    }
}

// MARK: - Native Rendered Markdown Reader & Diff Helpers (Reused by History, Conflict, Suggestions, External Changes, Join Preview)

struct SpaceRenderedMarkdownView: View {
    let markdown: String
    var highlightedLines: Set<Int> = []
    var highlightTint: Color = Color.green
    var hideFrontmatter: Bool = true
    var fontScale: CGFloat = 0.94

    @Environment(\.colorScheme) private var colorScheme

    private var theme: MarkdownTheme {
        let name = colorScheme == .dark ? ThemeName.clarityDark : ThemeName.clarityLight
        return MarkdownTheme.theme(named: name, colorScheme: colorScheme)
    }

    private var palette: ClarityGlassPalette {
        ClarityGlassPalette.resolve(colorScheme: colorScheme, theme: theme)
    }

    private var parsedDocument: (frontmatter: SpaceFrontmatterDocument, blocks: [MarkdownBlock]) {
        let fm = SpaceFrontmatterDocument.parse(markdown)
        let prepared = MarkdownPreprocessor.prepare(markdown, strictMarkdownMode: true)
        let parser = MarkdownBlockParser(theme: theme, fontScale: fontScale)
        var blocks = parser.parsePrepared(prepared)
        if hideFrontmatter {
            blocks.removeAll(where: \.isFrontMatter)
        }
        return (fm, blocks)
    }

    var body: some View {
        let doc = parsedDocument
        let blocks = doc.blocks
        let totalLines = max(1, markdown.components(separatedBy: "\n").count)

        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if hideFrontmatter && (doc.frontmatter.type != nil || doc.frontmatter.status != nil) {
                    SpaceFrontmatterChipsView(
                        noteType: doc.frontmatter.type,
                        noteStatus: doc.frontmatter.status,
                        palette: palette
                    )
                    .padding(.bottom, 4)
                }

                ForEach(Array(blocks.enumerated()), id: \.element.id) { idx, block in
                    let startLine = block.sourceLine + 1
                    let endLine = (idx + 1 < blocks.count) ? max(startLine, blocks[idx + 1].sourceLine) : totalLines
                    let isChanged = !highlightedLines.isEmpty && (startLine...endLine).contains(where: { highlightedLines.contains($0) })

                    renderedBlock(block)
                        .padding(.horizontal, isChanged ? 10 : 0)
                        .padding(.vertical, isChanged ? 5 : 0)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background {
                            if isChanged {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(highlightTint.opacity(palette.isDark ? 0.16 : 0.10))
                            }
                        }
                        .overlay(alignment: .leading) {
                            if isChanged {
                                RoundedRectangle(cornerRadius: 2, style: .continuous)
                                    .fill(highlightTint)
                                    .frame(width: 3)
                            }
                        }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(theme.backgroundColor)
    }

    @ViewBuilder
    private func renderedBlock(_ block: MarkdownBlock) -> some View {
        let onLink: (URL) -> Void = { url in
            if let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" || scheme == "mailto" {
                NSWorkspace.shared.open(url)
            }
        }

        switch block.content {
        case .text(let attributed):
            TextBlockView(
                blockId: block.id,
                attributed: attributed,
                hasInlineMath: BlockTextConverter.containsInlineMath(attributed),
                theme: theme,
                fontScale: fontScale,
                onLink: onLink
            )

        case .heading(let level, let title, _):
            HeadingBlockView(
                id: block.id,
                level: level,
                title: title,
                theme: theme,
                fontScale: fontScale,
                searchText: "",
                focusedOccurrence: nil,
                onLink: onLink,
                onCopySection: {},
                isReadingMode: true
            )

        case .codeBlock(let code, let language):
            CodeBlockView(
                code: code,
                language: language,
                theme: theme,
                fontScale: fontScale,
                onCopy: { _ = DocumentClipboard.write(plain: $0, rtf: nil) }
            )

        case .table(let headers, let rows, let alignments, let style):
            TableTextBlockView(
                headers: headers,
                rows: rows,
                alignments: alignments,
                style: style,
                theme: theme,
                fontScale: fontScale,
                onLink: onLink
            )

        case .blockquote(let content, let level):
            BlockquoteView(
                blockId: block.id,
                content: content,
                level: level,
                theme: theme,
                fontScale: fontScale,
                onLink: onLink
            )

        case .alert(let kind, let content):
            AlertBlockView(
                blockId: block.id,
                kind: kind,
                content: content,
                theme: theme,
                fontScale: fontScale,
                onLink: onLink
            )

        case .thinkCard(let content):
            ThinkCardView(
                blockId: block.id,
                content: content,
                theme: theme,
                fontScale: fontScale,
                onLink: onLink
            )

        case .mathBlock(let latex):
            MathBlockView(latex: latex, theme: theme, fontScale: fontScale, alignment: .center)

        case .image(_, let alt, _, _):
            Label(alt.isEmpty ? "Image" : alt, systemImage: "photo")
                .font(.system(size: 12))
                .foregroundStyle(palette.textMuted)

        case .imageRow(let images):
            Label("\(images.count) images", systemImage: "photo.on.rectangle")
                .font(.system(size: 12))
                .foregroundStyle(palette.textMuted)

        case .svgImage:
            Label("SVG graphic", systemImage: "square.on.circle")
                .font(.system(size: 12))
                .foregroundStyle(palette.textMuted)

        case .mermaidDiagram:
            Label("Diagram", systemImage: "flowchart")
                .font(.system(size: 12))
                .foregroundStyle(palette.textMuted)
        }
    }
}

/// Renders an inline block-level Markdown diff (unchanged / removed / added chunks) or monospaced line diff.
struct SpaceInlineRenderedDiffView: View {
    let oldText: String
    let newText: String
    var showLineDiff: Bool = false

    @Environment(\.colorScheme) private var colorScheme

    private var palette: ClarityGlassPalette {
        ClarityGlassPalette.resolve(colorScheme: colorScheme)
    }

    private struct DiffChunk: Identifiable {
        let id: Int
        let kind: DiffLineKind
        let text: String
    }

    private var lineDiffs: [DiffLine] {
        MyersDiff.lineDiff(old: oldText, new: newText)
    }

    private var chunks: [DiffChunk] {
        var out: [DiffChunk] = []
        var currentKind: DiffLineKind?
        var buffer: [String] = []
        var nextId = 0

        for line in lineDiffs {
            if let k = currentKind, k == line.kind {
                buffer.append(line.text)
            } else {
                if let k = currentKind, !buffer.isEmpty {
                    out.append(DiffChunk(id: nextId, kind: k, text: buffer.joined(separator: "\n")))
                    nextId += 1
                }
                currentKind = line.kind
                buffer = [line.text]
            }
        }
        if let k = currentKind, !buffer.isEmpty {
            out.append(DiffChunk(id: nextId, kind: k, text: buffer.joined(separator: "\n")))
        }
        return out
    }

    var body: some View {
        ScrollView {
            if showLineDiff {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(lineDiffs) { line in
                        HStack(alignment: .top, spacing: 8) {
                            Text(prefixSymbol(for: line.kind))
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(lineAccent(for: line.kind))
                                .frame(width: 14, alignment: .center)

                            Text(line.text.isEmpty ? " " : line.text)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(palette.textPrimary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 2)
                        .background(lineBackground(for: line.kind))
                    }
                }
                .padding(.vertical, 8)
            } else {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(chunks) { chunk in
                        diffChunkRow(chunk)
                    }
                }
                .padding(14)
            }
        }
        .background(palette.canvas)
    }

    @ViewBuilder
    private func diffChunkRow(_ chunk: DiffChunk) -> some View {
        let tint = lineAccent(for: chunk.kind)
        VStack(alignment: .leading, spacing: 0) {
            SpaceCompactMarkdownChunk(markdown: chunk.text, colorScheme: colorScheme)
        }
        .padding(.horizontal, chunk.kind == .unchanged ? 4 : 10)
        .padding(.vertical, chunk.kind == .unchanged ? 2 : 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if chunk.kind != .unchanged {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(tint.opacity(palette.isDark ? 0.16 : 0.10))
            }
        }
        .overlay(alignment: .leading) {
            if chunk.kind != .unchanged {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(tint)
                    .frame(width: 3)
            }
        }
    }

    private func prefixSymbol(for kind: DiffLineKind) -> String {
        switch kind {
        case .unchanged: return " "
        case .added: return "+"
        case .removed: return "−"
        }
    }

    private func lineAccent(for kind: DiffLineKind) -> Color {
        switch kind {
        case .unchanged: return palette.textMuted
        case .added: return Color.green
        case .removed: return Color.red
        }
    }

    private func lineBackground(for kind: DiffLineKind) -> Color {
        switch kind {
        case .unchanged: return .clear
        case .added: return Color.green.opacity(palette.isDark ? 0.15 : 0.10)
        case .removed: return Color.red.opacity(palette.isDark ? 0.15 : 0.10)
        }
    }
}

private struct SpaceCompactMarkdownChunk: View {
    let markdown: String
    let colorScheme: ColorScheme

    private var theme: MarkdownTheme {
        let name = colorScheme == .dark ? ThemeName.clarityDark : ThemeName.clarityLight
        return MarkdownTheme.theme(named: name, colorScheme: colorScheme)
    }

    var body: some View {
        let prepared = MarkdownPreprocessor.prepare(markdown, strictMarkdownMode: true)
        let blocks = MarkdownBlockParser(theme: theme, fontScale: 0.92).parsePrepared(prepared)
            .filter { !$0.isFrontMatter }

        if blocks.isEmpty {
            Text(markdown)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(blocks) { block in
                    switch block.content {
                    case .text(let attributed):
                        TextBlockView(
                            blockId: block.id,
                            attributed: attributed,
                            hasInlineMath: BlockTextConverter.containsInlineMath(attributed),
                            theme: theme,
                            fontScale: 0.92,
                            onLink: { _ in }
                        )
                    case .heading(let level, let title, _):
                        HeadingBlockView(
                            id: block.id,
                            level: level,
                            title: title,
                            theme: theme,
                            fontScale: 0.92,
                            searchText: "",
                            focusedOccurrence: nil,
                            onLink: { _ in },
                            onCopySection: {},
                            isReadingMode: true
                        )
                    case .codeBlock(let code, let language):
                        CodeBlockView(code: code, language: language, theme: theme, fontScale: 0.92, onCopy: { _ in })
                    case .table(let headers, let rows, let alignments, let style):
                        TableTextBlockView(
                            headers: headers,
                            rows: rows,
                            alignments: alignments,
                            style: style,
                            theme: theme,
                            fontScale: 0.92,
                            onLink: { _ in }
                        )
                    case .blockquote(let content, let level):
                        BlockquoteView(blockId: block.id, content: content, level: level, theme: theme, fontScale: 0.92, onLink: { _ in })
                    case .alert(let kind, let content):
                        AlertBlockView(blockId: block.id, kind: kind, content: content, theme: theme, fontScale: 0.92, onLink: { _ in })
                    case .thinkCard(let content):
                        ThinkCardView(blockId: block.id, content: content, theme: theme, fontScale: 0.92, onLink: { _ in })
                    case .mathBlock(let latex):
                        MathBlockView(latex: latex, theme: theme, fontScale: 0.92, alignment: .center)
                    default:
                        EmptyView()
                    }
                }
            }
        }
    }
}

// MARK: - Phase 4: Copy for AI Sheet

struct CopyForAISheet: View {
    let folderId: String
    var noteIds: [String]? = nil
    var onShowToast: ((String) -> Void)? = nil

    @ObservedObject private var store = LibraryStore.shared
    @ObservedObject private var l10n = ClarityL10n.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    private var palette: ClarityGlassPalette {
        ClarityGlassPalette.resolve(colorScheme: colorScheme)
    }

    private var folder: LibraryFolder? {
        store.index.folders.first(where: { $0.id == folderId })
    }

    private var pack: SpaceAIPack? {
        store.buildCopyForAIPack(folderId: folderId, noteIds: noteIds)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n[.copyForAI])
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                    Text(l10n[.copyForAISubtitle])
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.textSecondary)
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
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider().overlay(palette.border)

            if let pack {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        Label(l10n.notesCount(pack.includedNoteCount), systemImage: "doc.text")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(palette.textPrimary)

                        Text("·")
                            .foregroundStyle(palette.textMuted)

                        Text(l10n.approxWordsOfContext(pack.estimatedWords))
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(pack.exceedsRecommendedLimit ? Color.orange : palette.accentText)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                (pack.exceedsRecommendedLimit ? Color.orange.opacity(0.15) : palette.accentSurface),
                                in: Capsule()
                            )

                        Spacer()
                    }

                    if pack.exceedsRecommendedLimit {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(Color.orange)
                                .font(.system(size: 12))
                            Text(l10n[.largeContextWarning])
                                .font(.system(size: 11.5))
                                .foregroundStyle(palette.textSecondary)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(palette.isDark ? 0.16 : 0.10), in: .rect(cornerRadius: 8, style: .continuous))
                    }

                    ScrollView {
                        Text(String(pack.markdown.prefix(12_000)))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(palette.textSecondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                    }
                    .background(palette.glassPanel, in: .rect(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(palette.border, lineWidth: 0.75)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                Divider().overlay(palette.border)

                HStack(spacing: 8) {
                    if let dir = store.materializedDirectoryURL(forFolderId: folderId) {
                        Button(l10n[.copyFolderPath]) {
                            _ = DocumentClipboard.write(plain: dir.path, rtf: nil)
                            onShowToast?(l10n[.folderPathCopied])
                        }
                        .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 28))
                    }

                    Button(l10n[.downloadAsOneMd]) {
                        savePackToDisk(pack.markdown)
                    }
                    .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 28))

                    Spacer()

                    Button(l10n[.copyToClipboard]) {
                        _ = DocumentClipboard.write(plain: pack.markdown, rtf: nil)
                        onShowToast?(l10n[.aiPackCopied])
                        dismiss()
                    }
                    .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 28))
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            } else {
                Spacer()
                Text(l10n[.noNotesInFolder])
                    .font(.system(size: 13))
                    .foregroundStyle(palette.textMuted)
                Spacer()
            }
        }
        .frame(width: 620, height: 480)
        .background(palette.canvas)
    }

    private func savePackToDisk(_ markdown: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        let stem = NoteTextUtilities.sanitizeFileNameComponent(folder?.name ?? "folder", fallback: "folder")
        panel.nameFieldStringValue = "\(stem)-ai-context.md"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try markdown.write(to: url, atomically: true, encoding: .utf8)
                onShowToast?(l10n.exportedFile(url.lastPathComponent))
            } catch {
                onShowToast?(l10n.exportFailed(error.localizedDescription))
            }
        }
    }
}

// MARK: - Native NSSharingServicePicker Anchor Button (§4.4, §5.3-C)

@MainActor
final class ClaritySharingServiceAnchorHolder: ObservableObject {
    weak var anchorView: NSView?
    static var onPresentShareItems: (([Any]) -> Void)?

    func present(items: [Any], onFallbackCopy: (() -> Void)? = nil) {
        guard !items.isEmpty else { return }
        Self.onPresentShareItems?(items)
        if let anchorView, anchorView.window != nil {
            let picker = NSSharingServicePicker(items: items)
            picker.show(relativeTo: anchorView.bounds, of: anchorView, preferredEdge: .minY)
        } else {
            _ = NSSharingServicePicker(items: items)
            onFallbackCopy?()
        }
    }
}

private struct SharingAnchorRepresentable: NSViewRepresentable {
    let holder: ClaritySharingServiceAnchorHolder

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async {
            holder.anchorView = view
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            holder.anchorView = nsView
        }
    }
}

struct ShareViaPickerButton: View {
    let title: String
    var systemImage: String = "square.and.arrow.up"
    let palette: ClarityGlassPalette
    var isProminent: Bool = false
    var height: CGFloat = 28
    var disabled: Bool = false
    let makeShareItems: () -> [Any]
    var onPresented: (() -> Void)? = nil
    var onFallbackCopy: (() -> Void)? = nil

    @StateObject private var anchorHolder = ClaritySharingServiceAnchorHolder()

    var body: some View {
        Button {
            let items = makeShareItems()
            anchorHolder.present(items: items, onFallbackCopy: onFallbackCopy)
            onPresented?()
        } label: {
            Label(title, systemImage: systemImage)
        }
        .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: isProminent, height: height))
        .background(SharingAnchorRepresentable(holder: anchorHolder))
        .disabled(disabled)
    }
}

// MARK: - §4.1 Stage Toolbar Sync Status, Recent Editor Avatars & Mode Pill

struct SpaceSyncStatusToolbarPill: View {
    let status: SharedSpaceSyncStatus
    var errorMessage: String? = nil
    let palette: ClarityGlassPalette
    let onTap: () -> Void

    @ObservedObject private var l10n = ClarityL10n.shared

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 5) {
                if status == .syncing {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: symbolName)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(tintColor)
                }

                Text(statusLabel)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(status == .attention ? Color.orange : palette.textSecondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(pillFill, in: Capsule())
            .overlay {
                Capsule().strokeBorder(pillBorder, lineWidth: 0.75)
            }
        }
        .buttonStyle(.plain)
        .help(tooltipText)
        .accessibilityLabel(statusLabel)
        .accessibilityIdentifier("space-sync-status-dot")
    }

    private var symbolName: String {
        switch status {
        case .synced: return "checkmark.icloud"
        case .syncing: return "arrow.triangle.2.circlepath"
        case .offline: return "icloud.slash"
        case .attention: return "exclamationmark.triangle.fill"
        }
    }

    private var tintColor: Color {
        switch status {
        case .synced: return palette.textSecondary
        case .syncing: return palette.accent
        case .offline: return palette.textMuted
        case .attention: return .orange
        }
    }

    private var pillFill: Color {
        if status == .attention {
            return Color.orange.opacity(palette.isDark ? 0.16 : 0.10)
        }
        return palette.glassPanel.opacity(0.65)
    }

    private var pillBorder: Color {
        if status == .attention {
            return Color.orange.opacity(0.45)
        }
        return palette.border
    }

    private var statusLabel: String {
        l10n.spaceSyncStatusLabel(rawKey: status.rawValue)
    }

    private var tooltipText: String {
        if status == .attention, let errorMessage, !errorMessage.isEmpty {
            return "\(statusLabel): \(SharedSpaceError.sanitizeUserFacingDetail(errorMessage, fallback: statusLabel))"
        }
        return statusLabel
    }
}

struct SpaceToolbarAvatarsPill: View {
    let avatars: [SpaceEditorAvatar]
    let palette: ClarityGlassPalette
    let onTap: () -> Void

    @ObservedObject private var store = LibraryStore.shared
    @ObservedObject private var l10n = ClarityL10n.shared

    var body: some View {
        let visible = Array(avatars.prefix(3))
        let overflow = max(0, avatars.count - visible.count)

        if !visible.isEmpty {
            Button(action: onTap) {
                HStack(spacing: -6) {
                    ForEach(visible) { editor in
                        editorCircle(editor)
                            .overlay {
                                Circle().strokeBorder(palette.canvas, lineWidth: 1.5)
                            }
                    }

                    if overflow > 0 {
                        Circle()
                            .fill(palette.glassSurfaceRaised)
                            .frame(width: 24, height: 24)
                            .overlay {
                                Text("+\(overflow)")
                                    .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(palette.textSecondary)
                            }
                            .overlay {
                                Circle().strokeBorder(palette.canvas, lineWidth: 1.5)
                            }
                    }
                }
                .padding(.horizontal, 2)
                .frame(height: 28)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(l10n[.peopleWithAccess])
            .accessibilityLabel(l10n[.peopleWithAccess])
            .accessibilityIdentifier("toolbar-editor-avatars")
        }
    }

    @ViewBuilder
    private func editorCircle(_ editor: SpaceEditorAvatar) -> some View {
        let fallback = Circle()
            .fill(palette.accentSurface)
            .frame(width: 24, height: 24)
            .overlay {
                Text(editor.initials)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(palette.accentText)
            }

        if let url = editor.avatarNSURL, store.isSignedInToGitHub || store.hasSharedSpaces {
            AsyncImage(url: url) { phase in
                if case .success(let image) = phase {
                    image.resizable().scaledToFill()
                } else {
                    fallback
                }
            }
            .frame(width: 24, height: 24)
            .clipShape(Circle())
        } else {
            fallback
        }
    }
}

struct SpaceInteractionModeToolbarPill: View {
    let mode: SpaceInteractionMode
    let canSwitch: Bool
    let isSignedIn: Bool
    let palette: ClarityGlassPalette
    let onSelectMode: (SpaceInteractionMode) -> Void
    let onSignInToSuggest: () -> Void

    @ObservedObject private var l10n = ClarityL10n.shared

    var body: some View {
        Group {
            if canSwitch {
                Menu {
                    Button {
                        onSelectMode(.editing)
                    } label: {
                        if mode == .editing {
                            Label(l10n[.modeEditing], systemImage: "checkmark")
                        } else {
                            Text(l10n[.modeEditing])
                        }
                    }

                    Button {
                        onSelectMode(.suggesting)
                    } label: {
                        if mode == .suggesting {
                            Label(l10n[.modeSuggesting], systemImage: "checkmark")
                        } else {
                            Text(l10n[.modeSuggesting])
                        }
                    }
                } label: {
                    pillLabel(showsChevron: true)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(modeTitle)
                .accessibilityLabel(modeTitle)
                .accessibilityIdentifier("toolbar-mode-pill")
            } else if mode == .viewing && !isSignedIn {
                Menu {
                    Button(l10n[.signInToSuggest], action: onSignInToSuggest)
                } label: {
                    pillLabel(showsChevron: true)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(modeTitle)
                .accessibilityLabel(modeTitle)
                .accessibilityIdentifier("toolbar-mode-pill")
            } else {
                pillLabel(showsChevron: false)
                    .help(mode == .suggesting ? l10n[.contributorEditBarText] : modeTitle)
                    .accessibilityLabel(modeTitle)
                    .accessibilityIdentifier("toolbar-mode-pill")
            }
        }
    }

    private func pillLabel(showsChevron: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: modeIcon)
                .font(.system(size: 10.5, weight: .semibold))
            Text(modeTitle)
                .font(.system(size: 11.5, weight: .semibold))
            if showsChevron {
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .bold))
            }
        }
        .foregroundStyle(mode == .suggesting ? palette.accentText : palette.textPrimary)
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(
            mode == .suggesting ? palette.accentSurface : palette.glassPanel.opacity(0.75),
            in: Capsule()
        )
        .overlay {
            Capsule().strokeBorder(mode == .suggesting ? palette.accentBorder : palette.border, lineWidth: 0.75)
        }
    }

    private var modeTitle: String {
        switch mode {
        case .editing: return l10n[.modeEditing]
        case .suggesting: return l10n[.modeSuggesting]
        case .viewing: return l10n[.modeViewing]
        }
    }

    private var modeIcon: String {
        switch mode {
        case .editing: return "pencil"
        case .suggesting: return "text.badge.plus"
        case .viewing: return "eye"
        }
    }
}

// MARK: - §5.10 Ready-Made AI Prompt Sheet

struct PromptTemplateSheet: View {
    let prompt: SpacePromptTemplate
    var onShowToast: ((String) -> Void)? = nil

    @ObservedObject private var l10n = ClarityL10n.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    private var palette: ClarityGlassPalette {
        ClarityGlassPalette.resolve(colorScheme: colorScheme)
    }

    private var displayTitle: String {
        l10n.spacePromptDisplayName(fileName: prompt.name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.folderBlue)

                VStack(alignment: .leading, spacing: 2) {
                    Text(displayTitle)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                    Text(l10n.spacePromptDescription(fileName: prompt.name))
                        .font(.system(size: 12))
                        .foregroundStyle(palette.textSecondary)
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

            ScrollView {
                Text(prompt.content)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(palette.textSecondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .frame(height: 190)
            .background(palette.glassPanel, in: .rect(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(palette.border, lineWidth: 0.75)
            }

            HStack(spacing: 6) {
                Image(systemName: "info.circle")
                    .font(.system(size: 11))
                    .foregroundStyle(palette.textMuted)
                Text(l10n[.promptPasteHint])
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.textSecondary)
            }

            Divider().overlay(palette.border)

            HStack {
                Button(l10n[.closePreview]) { dismiss() }
                    .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 28))

                Spacer()

                Button {
                    _ = DocumentClipboard.write(plain: prompt.content, rtf: nil)
                    onShowToast?(l10n.promptCopied(displayTitle))
                    dismiss()
                } label: {
                    Label(l10n[.copyPromptButton], systemImage: "doc.on.doc")
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 30))
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 500)
        .background(palette.canvas)
    }
}

// MARK: - Unified 1-Control Shared Folder Toolbar Hub (NEXT-0)

struct SpaceUnifiedShareHubButton: View {
    let folderName: String
    let status: SharedSpaceSyncStatus
    var errorMessage: String? = nil
    let mode: SpaceInteractionMode
    let canSwitchMode: Bool
    let isSignedIn: Bool
    let avatars: [SpaceEditorAvatar]
    let collaboratorsCount: Int
    let shareURLString: String?
    let palette: ClarityGlassPalette
    let onSyncNow: () -> Void
    let onSelectMode: (SpaceInteractionMode) -> Void
    let onSignInToSuggest: () -> Void
    let onOpenShareDialog: () -> Void
    let onOpenHistory: () -> Void
    let onCopyLink: (String) -> Void

    @ObservedObject private var l10n = ClarityL10n.shared
    @State private var isHubPresented: Bool = false

    private var statusDotColor: Color {
        switch status {
        case .synced: return Color(hex: "#22C55E")
        case .syncing: return Color.white
        case .offline: return Color.white.opacity(0.65)
        case .attention: return Color(hex: "#F59E0B")
        }
    }

    private var statusLabel: String {
        l10n.spaceSyncStatusLabel(rawKey: status.rawValue)
    }

    private var buttonLabelText: String {
        l10n[.createSpace]
    }

    var body: some View {
        Button {
            isHubPresented.toggle()
        } label: {
            HStack(spacing: 6) {
                if status == .syncing {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(.white)
                } else {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 7, height: 7)
                }
                Text(buttonLabelText)
                    .font(.system(size: 12.5, weight: .semibold))
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .opacity(0.85)
            }
        }
        .buttonStyle(
            ClarityToolbarShareButtonStyle(
                palette: palette,
                isShared: true
            )
        )
        .help("\(folderName) · \(statusLabel)")
        .accessibilityLabel("\(buttonLabelText), \(statusLabel)")
        .accessibilityIdentifier("toolbar-share-button")
        .popover(isPresented: $isHubPresented, arrowEdge: .bottom) {
            hubPopoverContent
        }
    }

    private var hubPopoverContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Circle()
                    .fill(status == .syncing ? palette.accent : statusDotColor)
                    .frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 1) {
                    Text(statusLabel)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(status == .attention ? Color.orange : palette.textPrimary)
                    Text(l10n.sharedWithPeopleCount(max(1, collaboratorsCount)))
                        .font(.system(size: 11))
                        .foregroundStyle(palette.textSecondary)
                }
                Spacer(minLength: 8)
                Button {
                    isHubPresented = false
                    onSyncNow()
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(ClarityIconButtonStyle(palette: palette, size: 28))
                .help(l10n[.syncNow])
                .accessibilityLabel(l10n[.syncNow])

                Button {
                    isHubPresented = false
                    onOpenHistory()
                } label: {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(ClarityIconButtonStyle(palette: palette, size: 28))
                .help(l10n[.versionHistory])
                .accessibilityLabel(l10n[.versionHistory])
            }

            if status == .attention, let errorMessage, !errorMessage.isEmpty {
                Text(SharedSpaceError.sanitizeUserFacingDetail(errorMessage, fallback: statusLabel))
                    .font(.system(size: 11))
                    .foregroundStyle(Color.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider().overlay(palette.border)

            if canSwitchMode {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        modeSegmentButton(
                            title: l10n[.modeEditing],
                            icon: "pencil",
                            selected: mode == .editing
                        ) {
                            onSelectMode(.editing)
                        }
                        modeSegmentButton(
                            title: l10n[.modeSuggesting],
                            icon: "text.badge.plus",
                            selected: mode == .suggesting
                        ) {
                            onSelectMode(.suggesting)
                        }
                    }
                    .accessibilityIdentifier("toolbar-mode-pill")
                    Text(mode == .suggesting ? l10n[.contributorEditBarText] : statusLabel)
                        .font(.system(size: 11))
                        .foregroundStyle(palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if mode == .viewing && !isSignedIn {
                Button {
                    isHubPresented = false
                    onSignInToSuggest()
                } label: {
                    Label(l10n[.signInToSuggest], systemImage: "person.badge.plus")
                        .font(.system(size: 12, weight: .medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 28))
                .accessibilityIdentifier("toolbar-mode-pill")
            } else {
                HStack(spacing: 6) {
                    Image(systemName: mode == .suggesting ? "text.badge.plus" : "eye")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.accentText)
                    Text(mode == .suggesting ? l10n[.modeSuggesting] : l10n[.modeViewing])
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                }
                .accessibilityIdentifier("toolbar-mode-pill")
            }

            Divider().overlay(palette.border)

            HStack(spacing: 8) {
                if let shareURLString, !shareURLString.isEmpty {
                    Button {
                        isHubPresented = false
                        onCopyLink(shareURLString)
                    } label: {
                        Label(l10n[.copyLink], systemImage: "link")
                    }
                    .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 28))
                }

                Button {
                    isHubPresented = false
                    onOpenShareDialog()
                } label: {
                    Label(l10n[.createSpace], systemImage: "person.2")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 28))
            }
        }
        .padding(14)
        .frame(width: 276)
        .background(palette.canvas)
        .accessibilityIdentifier("shared-folder-hub-popover")
    }

    private func modeSegmentButton(title: String, icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 28)
            .foregroundStyle(selected ? palette.accentText : palette.textSecondary)
            .background(selected ? palette.accentSurface : palette.glassPanel, in: Capsule())
            .overlay {
                Capsule().strokeBorder(selected ? palette.accentBorder : palette.border, lineWidth: 0.75)
            }
        }
        .buttonStyle(.plain)
    }
}
