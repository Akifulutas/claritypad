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

// MARK: - Share Space Sheet (Pre-Share Wizard + Post-Share 3-Tab Sheet)

struct ShareSpaceSheet: View {
    let folderId: String
    var initialTab: ShareSpaceTab = .link
    var onShowToast: ((String) -> Void)? = nil

    @ObservedObject private var store = LibraryStore.shared
    @ObservedObject private var l10n = ClarityL10n.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    // Wizard state
    @State private var spaceName: String = ""
    @State private var visibility: SharedSpaceVisibility = .private
    @State private var templateLanguage: AppLanguage = ClarityL10n.shared.language
    @State private var isCreating: Bool = false
    @State private var wizardError: String?

    // Post-share tabs state
    @State private var selectedTab: ShareSpaceTab = .link
    @State private var copiedBadge: String?
    @State private var isUpdatingVisibility: Bool = false
    @State private var visibilityError: String?

    // People tab state
    @State private var inviteInput: String = ""
    @State private var isLoadingPeople: Bool = false
    @State private var isInviting: Bool = false
    @State private var peopleError: String?

    // Suggestions tab state
    @State private var isLoadingSuggestions: Bool = false
    @State private var suggestionsError: String?
    @State private var activeReviewSuggestion: SpaceSuggestion?

    private var palette: ClarityGlassPalette {
        ClarityGlassPalette.resolve(colorScheme: colorScheme)
    }

    private var folder: LibraryFolder? {
        store.index.folders.first(where: { $0.id == folderId })
    }

    private var space: SharedSpaceConfig? {
        folder?.sharedSpace
    }

    var body: some View {
        VStack(spacing: 0) {
            if let folder, let space {
                postShareBody(folder: folder, space: space)
            } else if let folder {
                preShareWizard(folder: folder)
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
        .frame(width: 560, height: space == nil ? 580 : 540)
        .background(palette.canvas)
        .onAppear {
            selectedTab = initialTab
            if let folder {
                spaceName = folder.name
            }
            templateLanguage = l10n.language
            if space != nil {
                Task { await refreshActiveTabData() }
            }
        }
        .onChange(of: selectedTab) { _ in
            Task { await refreshActiveTabData() }
        }
        .sheet(item: $activeReviewSuggestion) { suggestion in
            SuggestionReviewView(folderId: folderId, suggestion: suggestion)
        }
    }

    // MARK: - Mode A: Pre-Share Wizard

    private func preShareWizard(folder: LibraryFolder) -> some View {
        VStack(spacing: 0) {
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "person.2")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(palette.folderBlue)
                    Text(l10n.shareDialogTitle(for: folder.name))
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                }
                Spacer()
                Button {
                    store.cancelGitHubDeviceSignIn()
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(palette.textMuted)
                }
                .buttonStyle(.plain)
                .help(l10n[.closePreview])
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)

            Divider().overlay(palette.border)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !store.isSignedInToGitHub {
                        GitHubSignInView(palette: palette, showsAppIcon: false) {
                            wizardError = nil
                        }
                    } else {
                        if let account = store.githubAccount {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(Color.green)
                                    .font(.system(size: 13))
                                Text(l10n.signedInAs(account.login))
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(palette.textPrimary)
                                if account.isPublicOnly {
                                    Text(l10n[.publicSpacesOnly])
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(palette.accentText)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(palette.accentSurface, in: Capsule())
                                }
                                Spacer()
                                Button(l10n[.signOut]) {
                                    store.signOutGitHub()
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(palette.textSecondary)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(palette.glassPanel, in: .rect(cornerRadius: 10, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(palette.border, lineWidth: 0.75)
                            }
                        }

                        // Space name
                        VStack(alignment: .leading, spacing: 6) {
                            Text(l10n[.spaceNameLabel])
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(palette.textSecondary)
                            TextField(folder.name, text: $spaceName)
                                .textFieldStyle(.plain)
                                .font(.system(size: 13))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(palette.glassInput, in: .rect(cornerRadius: 8, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(palette.border, lineWidth: 0.75)
                                }
                        }

                        // Visibility (Private default / Public)
                        VStack(alignment: .leading, spacing: 8) {
                            Text(l10n[.spaceVisibilityLabel])
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(palette.textSecondary)

                            Picker(l10n[.spaceVisibilityLabel], selection: $visibility) {
                                Text(l10n[.visibilityPrivate]).tag(SharedSpaceVisibility.private)
                                Text(l10n[.visibilityPublic]).tag(SharedSpaceVisibility.public)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()

                            if visibility == .private {
                                spaceCallout(
                                    icon: "lock.fill",
                                    tint: palette.accent,
                                    text: l10n[.privateVisibilityHint]
                                )
                            } else {
                                spaceCallout(
                                    icon: "exclamationmark.triangle.fill",
                                    tint: Color.orange,
                                    text: l10n[.publicVisibilityWarning]
                                )
                            }
                        }

                        // Template language (EN / TR / DE, default = current UI language)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(l10n[.spaceLanguageLabel])
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(palette.textSecondary)

                            Picker(l10n[.spaceLanguageLabel], selection: $templateLanguage) {
                                ForEach(AppLanguage.allCases) { lang in
                                    Text(lang.displayName).tag(lang)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                        }

                        // GDPR / Deleted-notes-stay-in-history notice
                        spaceCallout(
                            icon: "clock.arrow.circlepath",
                            tint: palette.textSecondary,
                            text: l10n[.deletedNotesHistoryNotice]
                        )

                        if let wizardError {
                            spaceCallout(
                                icon: "exclamationmark.circle.fill",
                                tint: palette.destructive,
                                text: wizardError
                            )
                        }
                    }
                }
                .padding(20)
            }

            Divider().overlay(palette.border)

            HStack {
                Button(l10n[.cancel]) {
                    store.cancelGitHubDeviceSignIn()
                    dismiss()
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 30))

                Spacer()

                if store.isSignedInToGitHub {
                    Button {
                        Task { await createSharedSpace() }
                    } label: {
                        HStack(spacing: 6) {
                            if isCreating {
                                ProgressView()
                                    .controlSize(.small)
                            }
                            Text(isCreating ? l10n[.creatingSpace] : l10n[.createSpace])
                        }
                    }
                    .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 30))
                    .disabled(isCreating || spaceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
    }

    private func createSharedSpace() async {
        guard !isCreating else { return }
        isCreating = true
        wizardError = nil
        do {
            _ = try await store.shareFolderAsSpace(
                folderId: folderId,
                spaceName: spaceName,
                visibility: visibility,
                language: templateLanguage
            )
            // §6.5: offer sandbox folder selection once when first space is created
            if store.materializedDirectoryURL(forFolderId: folderId) == nil {
                _ = store.materializeSpaceToDisk(folderId: folderId, promptIfNeeded: true)
            }
            selectedTab = .link
            isCreating = false
        } catch {
            isCreating = false
            wizardError = error.localizedDescription
        }
    }

    // MARK: - Mode B: Post-Share 3-Tab Sheet (Link | People | Suggestions)

    private func postShareBody(folder: LibraryFolder, space: SharedSpaceConfig) -> some View {
        let openSuggestionsCount = (store.spaceSuggestions[folderId] ?? []).count

        return VStack(spacing: 0) {
            // Header
            HStack(spacing: 10) {
                Image(systemName: "person.2")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(palette.folderBlue)

                VStack(alignment: .leading, spacing: 2) {
                    Text(folder.name)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        Text(space.fullName)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(palette.textMuted)

                        pillBadge(
                            text: l10n.spaceRoleLabel(rawKey: space.role.rawValue),
                            tint: palette.accentText,
                            background: palette.accentSurface
                        )

                        pillBadge(
                            text: space.visibility == .private ? l10n[.visibilityPrivate] : l10n[.visibilityPublic],
                            tint: palette.textSecondary,
                            background: palette.glassPanel
                        )
                    }
                }

                Spacer()

                SpaceSyncStatusDot(
                    status: store.activeSyncingFolderIds.contains(folderId) ? .syncing : space.status,
                    errorMessage: space.lastErrorMessage,
                    palette: palette
                )

                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(palette.textMuted)
                }
                .buttonStyle(.plain)
                .help(l10n[.closePreview])
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 12)

            // Segmented Tabs
            Picker("", selection: $selectedTab) {
                Text(l10n[.tabLink]).tag(ShareSpaceTab.link)
                Text(l10n[.tabPeople]).tag(ShareSpaceTab.people)
                Text(openSuggestionsCount > 0 ? "\(l10n[.tabSuggestions]) (\(openSuggestionsCount))" : l10n[.tabSuggestions])
                    .tag(ShareSpaceTab.suggestions)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 20)
            .padding(.bottom, 12)

            Divider().overlay(palette.border)

            Group {
                switch selectedTab {
                case .link:
                    linkTab(space: space)
                case .people:
                    peopleTab(space: space)
                case .suggestions:
                    suggestionsTab(space: space)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider().overlay(palette.border)

            HStack {
                Button {
                    Task {
                        do {
                            try await store.syncSpace(folderId: folderId)
                            onShowToast?(l10n[.spaceSynced])
                        } catch {
                            visibilityError = error.localizedDescription
                        }
                    }
                } label: {
                    Label(l10n[.syncNow], systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 28))
                .disabled(store.activeSyncingFolderIds.contains(folderId))

                Spacer()

                Button(l10n[.done]) { dismiss() }
                    .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 28))
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
    }

    // MARK: Tab 1 — Link

    private func linkTab(space: SharedSpaceConfig) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Mac App Link
                linkCopyRow(
                    title: l10n[.macAppLinkLabel],
                    value: space.macShareURLString,
                    buttonTitle: copiedBadge == "mac" ? l10n[.linkCopied] : l10n[.copyMacLink],
                    onCopy: {
                        copyTextToClipboard(space.macShareURLString, badgeKey: "mac")
                    }
                )

                // Web Link
                VStack(alignment: .leading, spacing: 6) {
                    linkCopyRow(
                        title: l10n[.webLinkLabel],
                        value: space.webShareURLString,
                        buttonTitle: copiedBadge == "web" ? l10n[.linkCopied] : l10n[.copyWebLink],
                        onCopy: {
                            copyTextToClipboard(space.webShareURLString, badgeKey: "web")
                        }
                    )
                    if let url = URL(string: space.webShareURLString) {
                        Button {
                            NSWorkspace.shared.open(url)
                        } label: {
                            Label(l10n[.openWebLink], systemImage: "safari")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(palette.accentText)
                    }
                }

                Divider().overlay(palette.border)

                // Local materialized disk folder (§6.5)
                VStack(alignment: .leading, spacing: 8) {
                    Text(l10n[.localFolderLabel])
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.textSecondary)

                    if let dirURL = store.materializedDirectoryURL(forFolderId: folderId) {
                        Text((dirURL.path as NSString).abbreviatingWithTildeInPath)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(palette.textPrimary)
                            .textSelection(.enabled)
                            .lineLimit(2)
                            .truncationMode(.middle)

                        HStack(spacing: 8) {
                            Button(copiedBadge == "path" ? l10n[.folderPathCopied] : l10n[.copyFolderPath]) {
                                copyTextToClipboard(dirURL.path, badgeKey: "path")
                            }
                            .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 26))

                            Button(l10n[.openSpaceFolderInFinder]) {
                                store.revealSharedSpaceInFinder(folderId: folderId)
                            }
                            .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 26))
                        }
                    } else {
                        Text(l10n[.notMaterializedYet])
                            .font(.system(size: 12))
                            .foregroundStyle(palette.textMuted)
                        Button(l10n[.chooseSpacesFolder]) {
                            _ = store.materializeSpaceToDisk(folderId: folderId, promptIfNeeded: true)
                        }
                        .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 26))
                    }
                }

                // Owner visibility toggle
                if space.role == .owner {
                    Divider().overlay(palette.border)

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(l10n[.spaceVisibilityLabel])
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(palette.textSecondary)
                            if isUpdatingVisibility {
                                ProgressView().controlSize(.mini)
                            }
                        }

                        Picker(
                            l10n[.spaceVisibilityLabel],
                            selection: Binding(
                                get: { space.visibility },
                                set: { newVis in
                                    guard newVis != space.visibility else { return }
                                    Task { await changeVisibility(to: newVis) }
                                }
                            )
                        ) {
                            Text(l10n[.visibilityPrivate]).tag(SharedSpaceVisibility.private)
                            Text(l10n[.visibilityPublic]).tag(SharedSpaceVisibility.public)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .disabled(isUpdatingVisibility)

                        if space.visibility == .private {
                            spaceCallout(icon: "lock.fill", tint: palette.accent, text: l10n[.privateVisibilityHint])
                        } else {
                            spaceCallout(icon: "exclamationmark.triangle.fill", tint: .orange, text: l10n[.publicVisibilityWarning])
                        }

                        if let settingsURL = space.githubSettingsURL {
                            Button {
                                NSWorkspace.shared.open(settingsURL)
                            } label: {
                                Label(l10n[.spaceSettingsOnGitHub], systemImage: "arrow.up.right.square")
                                    .font(.system(size: 11, weight: .medium))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(palette.textSecondary)
                            .padding(.top, 2)
                        }
                    }
                }

                if let visibilityError {
                    spaceCallout(icon: "exclamationmark.circle.fill", tint: palette.destructive, text: visibilityError)
                }
            }
            .padding(20)
        }
    }

    private func linkCopyRow(
        title: String,
        value: String,
        buttonTitle: String,
        onCopy: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.textSecondary)

            HStack(spacing: 8) {
                Text(value)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.glassInput, in: .rect(cornerRadius: 8, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(palette.border, lineWidth: 0.75)
                    }

                Button(buttonTitle, action: onCopy)
                    .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 28))
            }
        }
    }

    private func changeVisibility(to next: SharedSpaceVisibility) async {
        isUpdatingVisibility = true
        visibilityError = nil
        do {
            try await store.updateSpaceVisibility(folderId: folderId, visibility: next)
        } catch {
            visibilityError = error.localizedDescription
        }
        isUpdatingVisibility = false
    }

    // MARK: Tab 2 — People (Phase 3)

    private func peopleTab(space: SharedSpaceConfig) -> some View {
        let members = store.spaceCollaborators[folderId] ?? []
        let activeMembers = members.filter { !$0.isPendingInvitation }
        let pendingMembers = members.filter { $0.isPendingInvitation }
        let canEditPeople = space.role.canEditDirectly

        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if space.visibility == .private {
                    spaceCallout(icon: "lock.fill", tint: palette.accent, text: l10n[.privateVisibilityHint])
                }

                if canEditPeople {
                    HStack(spacing: 8) {
                        TextField(l10n[.invitePersonPlaceholder], text: $inviteInput)
                            .textFieldStyle(.plain)
                            .font(.system(size: 13))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(palette.glassInput, in: .rect(cornerRadius: 8, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(palette.border, lineWidth: 0.75)
                            }
                            .onSubmit {
                                Task { await sendInvite() }
                            }

                        Button {
                            Task { await sendInvite() }
                        } label: {
                            HStack(spacing: 5) {
                                if isInviting { ProgressView().controlSize(.mini) }
                                Text(l10n[.inviteButton])
                            }
                        }
                        .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 30))
                        .disabled(isInviting || inviteInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                } else {
                    spaceCallout(icon: "info.circle", tint: palette.textSecondary, text: l10n[.editorsOnlyPeopleNote])
                }

                if let peopleError {
                    spaceCallout(icon: "exclamationmark.triangle.fill", tint: palette.destructive, text: peopleError)
                }

                if isLoadingPeople && members.isEmpty {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(l10n[.loadingPeople])
                            .font(.system(size: 12))
                            .foregroundStyle(palette.textMuted)
                    }
                    .padding(.vertical, 12)
                } else if members.isEmpty {
                    Text(l10n[.noMembersYet])
                        .font(.system(size: 12))
                        .foregroundStyle(palette.textMuted)
                        .padding(.vertical, 8)
                } else {
                    if !activeMembers.isEmpty {
                        Text(l10n[.activeMembers])
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(palette.textMuted)
                        ForEach(activeMembers) { person in
                            collaboratorRow(person, canRemove: space.role.canManagePeople && person.role != .owner)
                        }
                    }

                    if !pendingMembers.isEmpty {
                        Text(l10n[.pendingInvitations])
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(palette.textMuted)
                            .padding(.top, 6)
                        ForEach(pendingMembers) { person in
                            collaboratorRow(person, canRemove: canEditPeople)
                        }
                    }
                }
            }
            .padding(20)
        }
    }

    private func collaboratorRow(_ person: SpaceCollaborator, canRemove: Bool) -> some View {
        HStack(spacing: 10) {
            Circle()
                .fill(palette.accentSurface)
                .frame(width: 28, height: 28)
                .overlay {
                    Text(String(person.login.prefix(1)).uppercased())
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.accentText)
                }

            VStack(alignment: .leading, spacing: 1) {
                Text("@\(person.login)")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(palette.textPrimary)
                if let email = person.inviteeEmail, !email.isEmpty {
                    Text(email)
                        .font(.system(size: 11))
                        .foregroundStyle(palette.textMuted)
                }
            }

            Spacer()

            pillBadge(
                text: person.isPendingInvitation ? l10n[.roleInvited] : l10n.spaceRoleLabel(rawKey: person.role.rawValue),
                tint: person.isPendingInvitation ? Color.orange : palette.textSecondary,
                background: person.isPendingInvitation ? Color.orange.opacity(0.14) : palette.glassPanel
            )

            if canRemove {
                Button(person.isPendingInvitation ? l10n[.cancelInvitation] : l10n[.removePerson]) {
                    Task {
                        peopleError = nil
                        do {
                            try await store.removeCollaborator(folderId: folderId, collaborator: person)
                        } catch {
                            peopleError = error.localizedDescription
                        }
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(palette.destructive)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(palette.glassPanel, in: .rect(cornerRadius: 8, style: .continuous))
    }

    private func sendInvite() async {
        let username = inviteInput
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "@"))
        guard !username.isEmpty, !isInviting else { return }
        isInviting = true
        peopleError = nil
        do {
            try await store.inviteCollaborator(folderId: folderId, username: username)
            inviteInput = ""
            onShowToast?(l10n[.inviteSent])
        } catch SharedSpaceError.invitationLimitReached {
            peopleError = l10n[.inviteLimitReached]
        } catch {
            peopleError = error.localizedDescription
        }
        isInviting = false
    }

    // MARK: Tab 3 — Suggestions (Phase 3)

    private func suggestionsTab(space: SharedSpaceConfig) -> some View {
        let suggestions = store.spaceSuggestions[folderId] ?? []

        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    importSuggestionFilePanel()
                } label: {
                    Label(l10n[.importSuggestionFile], systemImage: "doc.badge.plus")
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 26))

                Spacer()

                Button {
                    Task { await refreshSuggestions() }
                } label: {
                    Label(l10n[.refresh], systemImage: "arrow.clockwise")
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 26))
                .disabled(isLoadingSuggestions)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)

            Divider().overlay(palette.border)

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let suggestionsError {
                        spaceCallout(icon: "exclamationmark.triangle.fill", tint: palette.destructive, text: suggestionsError)
                    }

                    if isLoadingSuggestions && suggestions.isEmpty {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(l10n[.loadingSuggestions])
                                .font(.system(size: 12))
                                .foregroundStyle(palette.textMuted)
                        }
                        .padding(.vertical, 24)
                        .frame(maxWidth: .infinity)
                    } else if suggestions.isEmpty {
                        Text(l10n[.noOpenSuggestions])
                            .font(.system(size: 13))
                            .foregroundStyle(palette.textMuted)
                            .padding(.vertical, 32)
                            .frame(maxWidth: .infinity)
                    } else {
                        ForEach(suggestions) { suggestion in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(suggestion.title)
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(palette.textPrimary)
                                            .lineLimit(1)

                                        if suggestion.isOfflineFile {
                                            pillBadge(
                                                text: l10n[.offlineSuggestionBadge],
                                                tint: palette.accentText,
                                                background: palette.accentSurface
                                            )
                                        }

                                        if suggestion.hasConflict {
                                            Image(systemName: "exclamationmark.triangle.fill")
                                                .font(.system(size: 11))
                                                .foregroundStyle(Color.orange)
                                                .help(l10n[.suggestionOutOfDate])
                                        }
                                    }

                                    HStack(spacing: 6) {
                                        Text("@\(suggestion.authorLogin)")
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(palette.textSecondary)
                                        Text("·")
                                            .foregroundStyle(palette.textMuted)
                                        Text(l10n.relativeTimestamp(suggestion.createdAt))
                                            .font(.system(size: 11))
                                            .foregroundStyle(palette.textMuted)
                                        if let targetPath = suggestion.targetPath {
                                            Text("·")
                                                .foregroundStyle(palette.textMuted)
                                            Text(targetPath)
                                                .font(.system(size: 11, design: .monospaced))
                                                .foregroundStyle(palette.textMuted)
                                                .lineLimit(1)
                                        }
                                    }
                                }

                                Spacer()

                                Button(l10n[.reviewSuggestion]) {
                                    activeReviewSuggestion = suggestion
                                }
                                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: space.role.canAcceptSuggestions, height: 26))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(palette.glassPanel, in: .rect(cornerRadius: 10, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(palette.border, lineWidth: 0.75)
                            }
                        }
                    }
                }
                .padding(20)
            }
        }
    }

    private func importSuggestionFilePanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [
            UTType(filenameExtension: "md") ?? .plainText,
            .plainText,
        ]
        panel.prompt = l10n[.importPrompt]
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            if let suggestion = store.importSuggestionFile(url: url, intoFolderId: folderId) {
                onShowToast?(l10n[.suggestionFileImported])
                activeReviewSuggestion = suggestion
            } else {
                suggestionsError = l10n[.noSupportedMarkdownFiles]
            }
        }
    }

    // MARK: Helpers

    private func refreshActiveTabData() async {
        guard space != nil else { return }
        switch selectedTab {
        case .link:
            break
        case .people:
            guard !isLoadingPeople else { return }
            isLoadingPeople = true
            peopleError = nil
            do {
                _ = try await store.refreshSpacePeople(folderId: folderId)
            } catch {
                peopleError = error.localizedDescription
            }
            isLoadingPeople = false
        case .suggestions:
            await refreshSuggestions()
        }
    }

    private func refreshSuggestions() async {
        guard !isLoadingSuggestions else { return }
        isLoadingSuggestions = true
        suggestionsError = nil
        do {
            _ = try await store.refreshSpaceSuggestions(folderId: folderId)
        } catch {
            suggestionsError = error.localizedDescription
        }
        isLoadingSuggestions = false
    }

    private func copyTextToClipboard(_ text: String, badgeKey: String) {
        _ = DocumentClipboard.write(plain: text, rtf: nil)
        copiedBadge = badgeKey
        Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            if copiedBadge == badgeKey {
                copiedBadge = nil
            }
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

    private func pillBadge(text: String, tint: Color, background: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(background, in: Capsule())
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
