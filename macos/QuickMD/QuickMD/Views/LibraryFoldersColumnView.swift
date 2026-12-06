import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Column 1: Apple Notes Folders Rail

/// Pure policy helper describing §4.5 folder context menu destructive actions
/// so UI and tests share a single source of truth (shared folders NEVER offer "Delete Folder").
enum LibraryFolderDestructiveAction: Equatable, Sendable {
    case deleteFolder
    case leaveFolder
    case stopSharing

    static func resolve(for folder: LibraryFolder, canDeleteLocal: Bool) -> LibraryFolderDestructiveAction? {
        if let shared = folder.sharedSpace {
            return shared.role == .owner ? .stopSharing : .leaveFolder
        }
        return canDeleteLocal ? .deleteFolder : nil
    }

    func title(using l10n: ClarityL10n) -> String {
        switch self {
        case .deleteFolder: return l10n[.deleteFolder]
        case .leaveFolder: return l10n[.leaveFolder]
        case .stopSharing: return l10n[.stopSharing]
        }
    }
}

struct LibraryFoldersColumnView: View {
    let folders: [LibraryFolder]
    let folderCounts: [String: Int]
    let totalNoteCount: Int
    let isAllView: Bool
    let activeFolderId: String?
    let canDeleteFolder: (String) -> Bool
    let isFullScreen: Bool
    let palette: ClarityGlassPalette
    let onSelectAllNotes: () -> Void
    let onSelectFolder: (String) -> Void
    let onRenameFolder: (String, String) -> Void
    let onDeleteFolder: (String) -> Void
    let onMoveNoteToFolder: (String, String) -> Void
    var syncingFolderIds: Set<String> = []
    var openSuggestionCounts: [String: Int] = [:]
    var unreadCounts: [String: Int] = [:]
    var onCreateNoteInFolder: ((String) -> Void)? = nil
    var onShareFolderAsSpace: ((String) -> Void)? = nil
    var onManageSpace: ((String) -> Void)? = nil
    var onReviewSuggestions: ((String) -> Void)? = nil
    var onSyncSpace: ((String) -> Void)? = nil
    var onCopySpaceLink: ((String) -> Void)? = nil
    var onCopySpaceForAI: ((String) -> Void)? = nil
    var onCopySpaceFolderPath: ((String) -> Void)? = nil
    var onPasteAIOutputInFolder: ((String) -> Void)? = nil
    var onRevealSpaceInFinder: ((String) -> Void)? = nil
    var onPromptsForSpace: ((String) -> [SpacePromptTemplate])? = nil
    var onCopyPrompt: ((SpacePromptTemplate) -> Void)? = nil
    var onLeaveSharedFolder: ((String) -> Void)? = nil
    var onStopSharingFolder: ((String) -> Void)? = nil
    var onJoinSpace: (() -> Void)? = nil
    var pendingInvitations: [SpaceInvitation] = []
    var onAcceptInvitation: ((SpaceInvitation) -> Void)? = nil
    var onDeclineInvitation: ((SpaceInvitation) -> Void)? = nil
    var githubAccount: GitHubAccountSession? = nil
    var onSignIn: (() -> Void)? = nil
    var onManageGitHubAccount: (() -> Void)? = nil
    var onSignOut: (() -> Void)? = nil

    @ObservedObject private var l10n = ClarityL10n.shared
    @State private var renamingFolderId: String?
    @State private var renameDraft: String = ""

    private var localFolders: [LibraryFolder] {
        guard SharedSpacesFeatureGate.isActive else { return folders }
        return folders.filter { !$0.isSharedSpace }
    }

    private var sharedFolders: [LibraryFolder] {
        guard SharedSpacesFeatureGate.isActive else { return [] }
        return folders
            .filter { $0.isSharedSpace }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        VStack(spacing: 0) {
            Color.clear
                .frame(height: isFullScreen ? 4 : 52)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    AllNotesRowView(
                        count: totalNoteCount,
                        isSelected: isAllView,
                        palette: palette,
                        onSelect: onSelectAllNotes
                    )
                    .padding(.bottom, 6)

                    Text(l10n[.foldersHeader])
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(0.6)
                        .foregroundStyle(palette.textMuted)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 2)

                    ForEach(localFolders) { folder in
                        folderRow(for: folder)
                    }

                    if SharedSpacesFeatureGate.isActive && (!sharedFolders.isEmpty || !pendingInvitations.isEmpty) {
                        HStack {
                            Text(l10n.uppercased(l10n[.sharedHeader]))
                                .font(.system(size: 10, weight: .semibold))
                                .tracking(0.6)
                                .foregroundStyle(palette.textMuted)

                            Spacer(minLength: 4)

                            if let onJoinSpace {
                                Button(action: onJoinSpace) {
                                    Image(systemName: "plus")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(palette.textMuted)
                                }
                                .buttonStyle(.plain)
                                .help(l10n[.joinASpace])
                                .accessibilityLabel(l10n[.joinASpace])
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.top, 10)
                        .padding(.bottom, 2)

                        ForEach(pendingInvitations) { invitation in
                            PendingInvitationRowView(
                                invitation: invitation,
                                palette: palette,
                                onAccept: { onAcceptInvitation?(invitation) },
                                onDecline: { onDeclineInvitation?(invitation) }
                            )
                        }

                        ForEach(sharedFolders) { folder in
                            folderRow(for: folder)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 4)
                .padding(.bottom, 12)
            }
            .scrollIndicators(.hidden)

            if SharedSpacesFeatureGate.isActive {
                SidebarAccountChipView(
                    account: githubAccount,
                    palette: palette,
                    onSignIn: { onSignIn?() },
                    onManageGitHubAccount: {
                        if let onManageGitHubAccount {
                            onManageGitHubAccount()
                        } else if let githubAccount {
                            NSWorkspace.shared.open(githubAccount.manageAccessURL)
                        }
                    },
                    onSignOut: { onSignOut?() }
                )
            }
        }
        .background {
            VisualEffectSurface(material: .sidebar, blendingMode: .behindWindow, isDark: palette.isDark)
                .overlay(palette.sidebarTint)
                .ignoresSafeArea(.container, edges: .top)
        }
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(palette.border)
                .frame(width: 1)
                .ignoresSafeArea(.container, edges: .top)
        }
        .accessibilityIdentifier("library-folders-column")
    }

    private func folderRow(for folder: LibraryFolder) -> some View {
        FolderRowView(
            folder: folder,
            count: folderCounts[folder.id, default: 0],
            openSuggestionsCount: openSuggestionCounts[folder.id, default: 0],
            unreadCount: unreadCounts[folder.id, default: 0],
            isSelected: !isAllView && activeFolderId == folder.id,
            canDelete: canDeleteFolder(folder.id),
            isRenaming: renamingFolderId == folder.id,
            isSyncing: syncingFolderIds.contains(folder.id),
            renameDraft: renamingFolderId == folder.id ? $renameDraft : .constant(folder.name),
            palette: palette,
            onSelect: { onSelectFolder(folder.id) },
            onBeginRename: {
                renameDraft = folder.name
                renamingFolderId = folder.id
            },
            onCommitRename: {
                let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    onRenameFolder(folder.id, trimmed)
                }
                renamingFolderId = nil
            },
            onCancelRename: {
                renamingFolderId = nil
            },
            onDelete: { onDeleteFolder(folder.id) },
            onDropNoteId: { noteId in
                onMoveNoteToFolder(noteId, folder.id)
            },
            onCreateNote: onCreateNoteInFolder.map { cb in { cb(folder.id) } },
            onShareAsSpace: onShareFolderAsSpace.map { cb in { cb(folder.id) } },
            onManageSpace: onManageSpace.map { cb in { cb(folder.id) } },
            onReviewSuggestions: onReviewSuggestions.map { cb in { cb(folder.id) } },
            onSyncSpace: onSyncSpace.map { cb in { cb(folder.id) } },
            onCopySpaceLink: onCopySpaceLink.map { cb in { cb(folder.id) } },
            onCopySpaceForAI: onCopySpaceForAI.map { cb in { cb(folder.id) } },
            onCopySpaceFolderPath: onCopySpaceFolderPath.map { cb in { cb(folder.id) } },
            onPasteAIOutput: onPasteAIOutputInFolder.map { cb in { cb(folder.id) } },
            onRevealInFinder: onRevealSpaceInFinder.map { cb in { cb(folder.id) } },
            prompts: (SharedSpacesFeatureGate.isActive && folder.isSharedSpace)
                ? (onPromptsForSpace?(folder.id) ?? [])
                : [],
            onCopyPrompt: onCopyPrompt,
            onLeaveSharedFolder: onLeaveSharedFolder.map { cb in { cb(folder.id) } },
            onStopSharingFolder: onStopSharingFolder.map { cb in { cb(folder.id) } }
        )
    }
}

private struct AllNotesRowView: View {
    let count: Int
    let isSelected: Bool
    let palette: ClarityGlassPalette
    let onSelect: () -> Void

    @ObservedObject private var l10n = ClarityL10n.shared
    @State private var isHovered = false

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 8) {
                Image(systemName: "tray.full")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(palette.folderBlue)
                    .frame(width: 18)

                Text(l10n[.allNotes])
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Text("\(count)")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(isSelected ? palette.textSecondary : palette.textMuted)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(rowFill, in: .rect(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityIdentifier("library-all-notes-row")
    }

    private var rowFill: Color {
        if isSelected { return palette.neutralSelectionFill }
        if isHovered { return palette.glassSurface.opacity(0.65) }
        return .clear
    }
}

private struct FolderRowView: View {
    let folder: LibraryFolder
    let count: Int
    let openSuggestionsCount: Int
    let unreadCount: Int
    let isSelected: Bool
    let canDelete: Bool
    let isRenaming: Bool
    let isSyncing: Bool
    @Binding var renameDraft: String
    let palette: ClarityGlassPalette
    let onSelect: () -> Void
    let onBeginRename: () -> Void
    let onCommitRename: () -> Void
    let onCancelRename: () -> Void
    let onDelete: () -> Void
    let onDropNoteId: (String) -> Void
    let onCreateNote: (() -> Void)?
    let onShareAsSpace: (() -> Void)?
    let onManageSpace: (() -> Void)?
    let onReviewSuggestions: (() -> Void)?
    let onSyncSpace: (() -> Void)?
    let onCopySpaceLink: (() -> Void)?
    let onCopySpaceForAI: (() -> Void)?
    let onCopySpaceFolderPath: (() -> Void)?
    let onPasteAIOutput: (() -> Void)?
    let onRevealInFinder: (() -> Void)?
    let prompts: [SpacePromptTemplate]
    let onCopyPrompt: ((SpacePromptTemplate) -> Void)?
    let onLeaveSharedFolder: (() -> Void)?
    let onStopSharingFolder: (() -> Void)?

    @ObservedObject private var l10n = ClarityL10n.shared
    @State private var isHovered = false
    @State private var isDropTargeted = false
    @FocusState private var isNameFieldFocused: Bool

    private var isSharedVisible: Bool {
        SharedSpacesFeatureGate.isActive && folder.isSharedSpace
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: isSharedVisible ? "person.2" : (isSelected ? "folder.fill" : "folder"))
                .font(.system(size: isSharedVisible ? 12 : 13))
                .foregroundStyle(palette.folderBlue)
                .frame(width: 18)

            if isRenaming {
                TextField(l10n[.folderNamePlaceholder], text: $renameDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(palette.textPrimary)
                    .focused($isNameFieldFocused)
                    .onAppear { isNameFieldFocused = true }
                    .onSubmit(onCommitRename)
                    .onExitCommand(perform: onCancelRename)
                    .onChange(of: isNameFieldFocused) { focused in
                        if !focused && isRenaming {
                            onCommitRename()
                        }
                    }
            } else {
                Text(folder.name)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 4)

            if isSharedVisible, let space = folder.sharedSpace {
                let effectiveStatus: SharedSpaceSyncStatus = isSyncing ? .syncing : space.status
                if effectiveStatus != .synced {
                    SpaceSyncStatusDot(
                        status: effectiveStatus,
                        errorMessage: space.lastErrorMessage,
                        palette: palette,
                        size: 6
                    )
                }
                if space.role.canAcceptSuggestions && openSuggestionsCount > 0 {
                    Text("\(openSuggestionsCount)")
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(
                            palette.isDark
                                ? Color(red: 0.145, green: 0.388, blue: 0.922)
                                : Color(red: 0.114, green: 0.392, blue: 0.847),
                            in: Capsule()
                        )
                        .help(l10n.reviewSuggestionsMenuTitle(openSuggestionsCount))
                        .accessibilityLabel(l10n.suggestionsWaitingBanner(openSuggestionsCount))
                }
                if unreadCount > 0 {
                    Circle()
                        .fill(palette.folderBlue)
                        .frame(width: 7, height: 7)
                        .help(l10n.notesChangedSinceLastVisit(unreadCount))
                        .accessibilityLabel(l10n.notesChangedSinceLastVisit(unreadCount))
                }
            }

            // §4.5: Shared folders NEVER show Delete Folder (trash hover icon is local-only)
            if !isSharedVisible && canDelete && isHovered && !isRenaming {
                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .font(.system(size: 11))
                        .foregroundStyle(palette.textMuted)
                }
                .buttonStyle(.plain)
                .help(l10n[.deleteFolderTooltip])
                .accessibilityLabel(l10n[.deleteFolder])
            }

            Text("\(count)")
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(isSelected ? palette.textSecondary : palette.textMuted)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(backgroundFill, in: .rect(cornerRadius: 8, style: .continuous))
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(palette.accent, lineWidth: 1.5)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            onBeginRename()
        }
        .onTapGesture(count: 1) {
            if !isRenaming {
                onSelect()
            }
        }
        .onHover { isHovered = $0 }
        .contextMenu {
            if SharedSpacesFeatureGate.isActive && folder.isSharedSpace {
                // §4.5 Shared folder context menu (frequent first, destructive last, NEVER "Delete Folder")
                if let onCreateNote {
                    Button(l10n[.newNote], action: onCreateNote)
                }
                if let onManageSpace {
                    Button(l10n[.shareEllipsis], action: onManageSpace)
                }
                if let onCopySpaceLink {
                    Button(l10n[.copyLink], action: onCopySpaceLink)
                }
                if openSuggestionsCount > 0, let onReviewSuggestions {
                    Button(l10n.reviewSuggestionsMenuTitle(openSuggestionsCount), action: onReviewSuggestions)
                }

                Divider()

                Menu(l10n[.useWithAI]) {
                    if let onCopySpaceForAI {
                        Button(l10n[.copyForAI], action: onCopySpaceForAI)
                    }
                    if let onCopySpaceFolderPath {
                        Button(l10n[.copyFolderPath], action: onCopySpaceFolderPath)
                    }
                }

                if let onRevealInFinder {
                    Button(l10n[.openSpaceFolderInFinder], action: onRevealInFinder)
                }
                if let onSyncSpace {
                    Button(l10n[.syncNow], action: onSyncSpace)
                }

                Divider()

                Button(l10n[.renameOnThisDevice], action: onBeginRename)

                if let destructive = LibraryFolderDestructiveAction.resolve(for: folder, canDeleteLocal: canDelete) {
                    Divider()
                    switch destructive {
                    case .stopSharing:
                        if let onStopSharingFolder {
                            Button(destructive.title(using: l10n), role: .destructive, action: onStopSharingFolder)
                        }
                    case .leaveFolder:
                        if let onLeaveSharedFolder {
                            Button(destructive.title(using: l10n), role: .destructive, action: onLeaveSharedFolder)
                        }
                    case .deleteFolder:
                        EmptyView()
                    }
                }
            } else {
                // §4.5 Local folder context menu: New Note · Share Folder… · ─ · Rename · ─ · Delete Folder
                if let onCreateNote {
                    Button(l10n[.newNote], action: onCreateNote)
                }
                if SharedSpacesFeatureGate.isActive, let onShareAsSpace {
                    Button(l10n[.shareAsSpace], action: onShareAsSpace)
                }
                Divider()
                Button(l10n[.rename], action: onBeginRename)
                if canDelete {
                    Divider()
                    Button(l10n[.deleteFolder], role: .destructive, action: onDelete)
                }
            }
        }
        .onDrop(
            of: [.plainText, .text],
            delegate: FolderMoveDropDelegate(
                isDropTargeted: $isDropTargeted,
                onDropNoteId: onDropNoteId
            )
        )
    }

    private var backgroundFill: Color {
        if isDropTargeted { return palette.accentSurface }
        if isSelected { return palette.neutralSelectionFill }
        if isHovered { return palette.glassSurface.opacity(0.65) }
        return .clear
    }
}

private struct FolderMoveDropDelegate: DropDelegate {
    @Binding var isDropTargeted: Bool
    let onDropNoteId: (String) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.plainText, .text])
    }

    func dropEntered(info: DropInfo) {
        isDropTargeted = validateDrop(info: info)
    }

    func dropExited(info: DropInfo) {
        isDropTargeted = false
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: validateDrop(info: info) ? .move : .cancel)
    }

    func performDrop(info: DropInfo) -> Bool {
        isDropTargeted = false
        let providers = info.itemProviders(for: [.plainText, .text])
        guard let provider = providers.first else { return false }
        provider.loadObject(ofClass: NSString.self) { item, _ in
            guard let noteId = item as? String, noteId.hasPrefix("nte_") else { return }
            DispatchQueue.main.async {
                onDropNoteId(noteId)
            }
        }
        return true
    }
}

private struct SidebarAccountChipView: View {
    let account: GitHubAccountSession?
    let palette: ClarityGlassPalette
    let onSignIn: () -> Void
    let onManageGitHubAccount: () -> Void
    let onSignOut: () -> Void

    @ObservedObject private var l10n = ClarityL10n.shared
    @State private var isHovered: Bool = false
    @State private var isAccountPopoverPresented: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(palette.border.opacity(0.65))
                .frame(height: 0.5)

            Group {
                if let account {
                    Button {
                        isAccountPopoverPresented.toggle()
                    } label: {
                        HStack(spacing: 8) {
                            avatarView(for: account)
                            Text(account.handle)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(palette.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer(minLength: 4)
                            Image(systemName: "ellipsis")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(palette.textMuted)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .background(
                            isHovered ? palette.glassSurface.opacity(0.65) : .clear,
                            in: .rect(cornerRadius: 8, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $isAccountPopoverPresented, arrowEdge: .top) {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                avatarView(for: account)
                                Text(l10n.signedInAs(account.login))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(palette.textPrimary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 6)
                            .padding(.top, 2)

                            Divider().overlay(palette.border)

                            Button {
                                isAccountPopoverPresented = false
                                onManageGitHubAccount()
                            } label: {
                                Label(l10n[.manageOnGitHub], systemImage: "arrow.up.right.square")
                                    .font(.system(size: 12.5))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 5)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Button(role: .destructive) {
                                isAccountPopoverPresented = false
                                onSignOut()
                            } label: {
                                Label(l10n[.signOut], systemImage: "rectangle.portrait.and.arrow.right")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(palette.destructive)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 5)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(10)
                        .frame(width: 220)
                        .background(palette.canvas)
                    }
                    .accessibilityLabel(l10n.signedInAs(account.login))
                    .accessibilityIdentifier("library-account-chip")
                } else {
                    Button(action: onSignIn) {
                        HStack(spacing: 6) {
                            Image(systemName: "person.crop.circle")
                                .font(.system(size: 12.5))
                                .foregroundStyle(palette.textMuted)
                            Text(l10n[.signIn])
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(palette.textSecondary)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .background(
                            isHovered ? palette.glassSurface.opacity(0.65) : .clear,
                            in: .rect(cornerRadius: 8, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                    .help(l10n[.continueGitHub])
                    .accessibilityLabel(l10n[.signIn])
                    .accessibilityIdentifier("library-account-sign-in")
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .onHover { hovering in
                isHovered = hovering
            }
        }
    }

    @ViewBuilder
    private func avatarView(for account: GitHubAccountSession) -> some View {
        if let url = account.avatarNSURL {
            AsyncImage(url: url) { phase in
                if case .success(let image) = phase {
                    image
                        .resizable()
                        .scaledToFill()
                        .frame(width: 20, height: 20)
                        .clipped()
                } else {
                    initialsBadge(account.initials)
                }
            }
            .frame(width: 20, height: 20)
            .clipped()
            .clipShape(Circle())
            .fixedSize()
        } else {
            initialsBadge(account.initials)
        }
    }

    private func initialsBadge(_ initials: String) -> some View {
        Circle()
            .fill(palette.accentSurface)
            .frame(width: 20, height: 20)
            .overlay {
                Text(initials.isEmpty ? "?" : initials)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(palette.accentText)
            }
    }
}

private struct PendingInvitationRowView: View {
    let invitation: SpaceInvitation
    let palette: ClarityGlassPalette
    let onAccept: () -> Void
    let onDecline: () -> Void

    @ObservedObject private var l10n = ClarityL10n.shared

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "envelope.fill")
                .font(.system(size: 12))
                .foregroundStyle(palette.folderBlue)

            Text(l10n.sidebarInvitationTitle(folderName: invitation.repo, owner: invitation.inviterLogin))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(palette.textPrimary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: onAccept) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(palette.accent)
            }
            .buttonStyle(.plain)
            .help(l10n[.acceptInvitation])
            .accessibilityLabel(l10n[.acceptInvitation])

            Button(action: onDecline) {
                Image(systemName: "xmark.circle")
                    .font(.system(size: 13.5))
                    .foregroundStyle(palette.textMuted)
            }
            .buttonStyle(.plain)
            .help(l10n[.declineInvitation])
            .accessibilityLabel(l10n[.declineInvitation])
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(palette.accentSurface.opacity(0.45), in: .rect(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(palette.accentBorder, lineWidth: 0.6)
        }
    }
}
