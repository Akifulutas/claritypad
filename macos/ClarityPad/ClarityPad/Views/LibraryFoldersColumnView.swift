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
    // Unified single-column Projects tree props
    var notesByFolderId: [String: [LibraryNote]] = [:]
    var activeNoteId: String? = nil
    @Binding var searchQuery: String
    var focusSearchTrigger: Int = 0
    var unreadNoteIds: Set<String> = []
    var onSelectNote: ((String) -> Void)? = nil
    var onRenameNote: ((String, String) -> Void)? = nil
    var onDeleteNote: ((String) -> Void)? = nil
    var onRevealNoteInFinder: ((LibraryNote) -> Void)? = nil
    var onOpenVersionHistory: ((LibraryNote) -> Void)? = nil
    var onCopyLinkToNote: ((LibraryNote) -> Void)? = nil
    var onCopyNoteForAI: ((LibraryNote) -> Void)? = nil
    var onSendCopyMarkdown: ((LibraryNote) -> Void)? = nil
    var onSendCopyPDF: ((LibraryNote) -> Void)? = nil
    var onCompareConflict: ((LibraryNote) -> Void)? = nil
    var syncingFolderIds: Set<String> = []
    var openSuggestionCounts: [String: Int] = [:]
    var unreadCounts: [String: Int] = [:]
    var onCreateNoteInFolder: ((String) -> Void)? = nil
    var onImportMarkdownInFolder: ((String) -> Void)? = nil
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
    // Finder-Linked Projects (F1)
    var linkedSubdirectoriesByFolderId: [String: [String]] = [:]
    var linkedStatusesByFolderId: [String: ProjectRootStore.RootStatus] = [:]
    var onSetProjectSortOrder: ((String, LibraryProjectSortOrder) -> Void)? = nil
    var onRemoveLinkedProject: ((String) -> Void)? = nil
    var onLocateLinkedProject: ((String) -> Void)? = nil
    var onShowLinkedProjectInFinder: ((String) -> Void)? = nil
    var onCopyLinkedProjectPath: ((String) -> Void)? = nil
    var onCreateNoteInSubfolder: ((String, String) -> Void)? = nil
    var onImportMarkdownInSubfolder: ((String, String) -> Void)? = nil
    var onCreateSubfolder: ((String, String, String) -> Void)? = nil
    var onMoveNoteToSubfolder: ((String, String, String) -> Void)? = nil
    // ClarityPad Home trash & Multi-Selection (`F3` + `⌘A`)
    var canTrashLinkedProject: ((String) -> Bool)? = nil
    var onTrashLinkedHomeProject: ((String) -> Void)? = nil
    var onAddProjectFromFinder: (() -> Void)? = nil
    var onCopyNoteContent: ((LibraryNote) -> Void)? = nil
    var onCopyNotePath: ((LibraryNote) -> Void)? = nil
    var onCopySubfolderPath: ((String, String) -> Void)? = nil
    var onShowSubfolderInFinder: ((String, String) -> Void)? = nil
    var onUnlinkSubfolder: ((String, String) -> Void)? = nil
    var onRelinkAllNotes: ((String) -> Void)? = nil
    @Binding var selectedNoteIds: Set<String>
    var suppressKeyboardShortcuts: Bool = false
    var onDeleteNotes: ((Set<String>) -> Void)? = nil
    var onMoveNotesToFolder: ((Set<String>, String) -> Void)? = nil
    var onMoveNotesToSubfolder: ((Set<String>, String, String) -> Void)? = nil

    private struct HoverScope: Equatable {
        let folderId: String
        let subfolderPath: String?
    }

    @ObservedObject private var l10n = ClarityL10n.shared
    @State private var renamingFolderId: String?
    @State private var renameDraft: String = ""
    @State private var renamingNoteId: String?
    @State private var renameNoteDraft: String = ""
    @State private var collapsedFolderIds: Set<String> = []
    @State private var collapsedSubfolderPaths: Set<String> = []
    @State private var selectionAnchorNoteId: String?
    @State private var hoveredScope: HoverScope?
    @State private var selectedScope: HoverScope?
    @State private var isSidebarHovered: Bool = false
    @State private var isAddProjectMenuOpen: Bool = false
    @FocusState private var isSearchFocused: Bool

    private var visibleProjects: [LibraryFolder] {
        guard SharedSpacesFeatureGate.isActive else {
            return folders.filter { !$0.isSharedSpace }
        }
        return folders
    }

    private var foldedSearchQuery: String {
        NoteTextUtilities.foldSearchText(searchQuery).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func visibleNotes(for folder: LibraryFolder) -> [LibraryNote] {
        LibraryStore.filteredVisibleNotes(for: folder, allNotes: notesByFolderId[folder.id] ?? [], searchQuery: searchQuery)
    }

    static func bulkSelectableNotes(
        folderId: String,
        subfolderRelativePath: String?,
        folders: [LibraryFolder],
        notesByFolderId: [String: [LibraryNote]],
        searchQuery: String
    ) -> [LibraryNote] {
        LibraryStore.bulkSelectableNotes(
            folderId: folderId,
            subfolderRelativePath: subfolderRelativePath,
            folders: folders,
            notesByFolderId: notesByFolderId,
            searchQuery: searchQuery
        )
    }

    private var orderedVisibleNotesFlat: [LibraryNote] {
        visibleProjects.flatMap { visibleNotes(for: $0) }
    }

    private func handleNoteTap(_ note: LibraryNote) {
        let modifiers = NSApp.currentEvent?.modifierFlags.intersection(.deviceIndependentFlagsMask) ?? []
        selectedScope = HoverScope(folderId: note.folderId, subfolderPath: nil)

        if modifiers.contains(.command) {
            if selectedNoteIds.contains(note.id) {
                selectedNoteIds.remove(note.id)
            } else {
                if selectedNoteIds.isEmpty,
                   let currentActive = activeNoteId,
                   currentActive != note.id {
                    selectedNoteIds.insert(currentActive)
                }
                selectedNoteIds.insert(note.id)
            }
            selectionAnchorNoteId = note.id
        } else if modifiers.contains(.shift) {
            let flat = visibleProjects.first(where: { $0.id == note.folderId }).map { visibleNotes(for: $0) } ?? orderedVisibleNotesFlat
            let anchorId = selectionAnchorNoteId ?? activeNoteId
            if let anchorId,
               let startIdx = flat.firstIndex(where: { $0.id == anchorId }),
               let endIdx = flat.firstIndex(where: { $0.id == note.id }) {
                let lo = min(startIdx, endIdx)
                let hi = max(startIdx, endIdx)
                selectedNoteIds = Set(flat[lo...hi].map(\.id))
            } else {
                selectedNoteIds = [note.id]
                selectionAnchorNoteId = note.id
            }
        } else {
            selectedNoteIds.removeAll()
            selectionAnchorNoteId = note.id
            onSelectNote?(note.id)
        }
    }

    @discardableResult
    private func performSelectAllInCurrentScope() -> Bool {
        let scope: HoverScope? = hoveredScope
            ?? selectedScope
            ?? activeFolderId.map { HoverScope(folderId: $0, subfolderPath: nil) }
            ?? activeNoteId.flatMap { nid in
                visibleProjects.first(where: { f in (notesByFolderId[f.id] ?? []).contains(where: { $0.id == nid }) })
                    .map { HoverScope(folderId: $0.id, subfolderPath: nil) }
            }
        guard let scope else { return false }
        let targets = Self.bulkSelectableNotes(
            folderId: scope.folderId,
            subfolderRelativePath: scope.subfolderPath,
            folders: visibleProjects,
            notesByFolderId: notesByFolderId,
            searchQuery: searchQuery
        )
        guard !targets.isEmpty else { return false }
        collapsedFolderIds.remove(scope.folderId)
        if let subdir = scope.subfolderPath, !subdir.isEmpty {
            collapsedSubfolderPaths.remove("\(scope.folderId)::\(subdir)")
        }
        selectedNoteIds = Set(targets.map(\.id))
        selectionAnchorNoteId = targets.first?.id
        return true
    }

    private func triggerBulkDeleteSelectedNotes() {
        let validIds = selectedNoteIds
        guard !validIds.isEmpty else { return }
        if let onDeleteNotes {
            onDeleteNotes(validIds)
        } else {
            for nid in validIds {
                onDeleteNote?(nid)
            }
        }
        selectedNoteIds.removeAll()
    }

    private func triggerBulkMoveSelectedNotes(toFolderId targetFolderId: String, subfolderRelativePath: String = "") {
        let validIds = selectedNoteIds
        guard !validIds.isEmpty else { return }
        collapsedFolderIds.remove(targetFolderId)
        if !subfolderRelativePath.isEmpty {
            collapsedSubfolderPaths.remove("\(targetFolderId)::\(subfolderRelativePath)")
        }
        if !subfolderRelativePath.isEmpty, let onMoveNotesToSubfolder {
            onMoveNotesToSubfolder(validIds, targetFolderId, subfolderRelativePath)
        } else if let onMoveNotesToFolder {
            onMoveNotesToFolder(validIds, targetFolderId)
        } else {
            for nid in validIds {
                if !subfolderRelativePath.isEmpty {
                    onMoveNoteToSubfolder?(nid, targetFolderId, subfolderRelativePath)
                } else {
                    onMoveNoteToFolder(nid, targetFolderId)
                }
            }
        }
        selectedNoteIds.removeAll()
    }

    private func moveDraggedNoteOrSelection(_ draggedNoteId: String, toFolderId targetFolderId: String, subfolderRelativePath: String = "") {
        collapsedFolderIds.remove(targetFolderId)
        if !subfolderRelativePath.isEmpty {
            collapsedSubfolderPaths.remove("\(targetFolderId)::\(subfolderRelativePath)")
        }
        if selectedNoteIds.contains(draggedNoteId) && selectedNoteIds.count > 1 {
            triggerBulkMoveSelectedNotes(toFolderId: targetFolderId, subfolderRelativePath: subfolderRelativePath)
        } else if !subfolderRelativePath.isEmpty {
            onMoveNoteToSubfolder?(draggedNoteId, targetFolderId, subfolderRelativePath)
        } else {
            onMoveNoteToFolder(draggedNoteId, targetFolderId)
        }
    }

    private func isFolderExpanded(_ folder: LibraryFolder) -> Bool {
        if !foldedSearchQuery.isEmpty {
            return !visibleNotes(for: folder).isEmpty
        }
        return !collapsedFolderIds.contains(folder.id)
    }

    var body: some View {
        VStack(spacing: 0) {
            Color.clear
                .frame(height: isFullScreen ? 4 : 52)

            // Compact Search Field at top of unified sidebar
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(palette.textMuted)

                TextField(l10n[.searchNotesPlaceholder], text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(palette.textPrimary)
                    .focused($isSearchFocused)
                    .onExitCommand { searchQuery = "" }
                    .accessibilityLabel(l10n[.searchNotesPlaceholder])

                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(palette.textMuted)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(l10n[.clearSearch])
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(palette.isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.05))
            )
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
            .onChange(of: focusSearchTrigger) { _ in
                isSearchFocused = true
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    // Static "Projects" / "Projeler" section header with Finder `+` button
                    HStack(spacing: 6) {
                        Text(l10n[.foldersHeader])
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(palette.textMuted)
                            .accessibilityIdentifier("projects-section-header")

                        Spacer(minLength: 4)

                        if let onAddProjectFromFinder {
                            Button(action: onAddProjectFromFinder) {
                                Image(systemName: "plus")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(palette.textMuted)
                                    .frame(width: 20, height: 20)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(l10n[.addProjectHelp])
                            .accessibilityLabel(l10n[.openFolderMenu])
                            .accessibilityIdentifier("projects-add-button")
                            .sidebarContextMenu(isOpen: $isAddProjectMenuOpen) {
                                var items: [SidebarMenuItem] = [
                                    .action(
                                        id: "open-folder",
                                        title: l10n[.openFolderMenu],
                                        systemImage: "folder.badge.plus",
                                        action: onAddProjectFromFinder
                                    ),
                                ]
                                if SharedSpacesFeatureGate.isActive, let onJoinSpace {
                                    items.append(.action(
                                        id: "join-shared-project",
                                        title: l10n[.joinSharedProjectMenu],
                                        systemImage: "link.badge.plus",
                                        action: onJoinSpace
                                    ))
                                }
                                return items
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)

                    if SharedSpacesFeatureGate.isActive && !pendingInvitations.isEmpty {
                        ForEach(pendingInvitations) { invitation in
                            PendingInvitationRowView(
                                invitation: invitation,
                                palette: palette,
                                l10n: l10n,
                                onAccept: { onAcceptInvitation?(invitation) },
                                onDecline: { onDeclineInvitation?(invitation) }
                            )
                        }
                    }

                    ForEach(visibleProjects) { folder in
                        projectTreeBranch(for: folder)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 2)
                .padding(.bottom, 12)
            }
            .scrollIndicators(.hidden)

            if selectedNoteIds.count > 1 {
                bulkSelectionActionBar
            }

            VStack(spacing: 0) {
                Rectangle()
                    .fill(palette.border.opacity(0.65))
                    .frame(height: 0.5)

                HStack(spacing: 4) {
                    if SharedSpacesFeatureGate.isActive {
                        SidebarAccountChipView(
                            account: githubAccount,
                            palette: palette,
                            l10n: l10n,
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
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Spacer(minLength: 0)
                    }

                    SidebarSettingsButton(palette: palette, l10n: l10n)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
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
        .onHover { hovering in
            isSidebarHovered = hovering
            if !hovering { hoveredScope = nil }
        }
        .onChange(of: notesByFolderId) { _ in
            if !selectedNoteIds.isEmpty {
                let allExisting = Set(notesByFolderId.values.flatMap { $0.map(\.id) })
                selectedNoteIds = selectedNoteIds.intersection(allExisting)
            }
        }
        .background(
            SidebarKeyboardMonitorView(
                isEnabled: !suppressKeyboardShortcuts && renamingFolderId == nil && renamingNoteId == nil,
                hasMultiSelection: !selectedNoteIds.isEmpty,
                isSidebarActive: isSidebarHovered || !selectedNoteIds.isEmpty,
                onSelectAll: { performSelectAllInCurrentScope() },
                onDeleteSelection: {
                    guard !selectedNoteIds.isEmpty else { return false }
                    triggerBulkDeleteSelectedNotes()
                    return true
                },
                onClearSelection: {
                    guard !selectedNoteIds.isEmpty else { return false }
                    selectedNoteIds.removeAll()
                    return true
                }
            )
            .frame(width: 0, height: 0)
        )
        .accessibilityIdentifier("library-folders-column")
    }

    private var bulkSelectionActionBar: some View {
        HStack(spacing: 8) {
            Text(l10n.bulkSelectedCount(selectedNoteIds.count))
                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(palette.textPrimary)
                .lineLimit(1)

            Spacer(minLength: 4)

            if folders.count > 1 || folders.contains(where: { !(linkedSubdirectoriesByFolderId[$0.id] ?? []).isEmpty }) {
                Menu {
                    ForEach(visibleProjects) { target in
                        let subdirs = linkedSubdirectoriesByFolderId[target.id] ?? []
                        if target.isLinkedFinderProject && !subdirs.isEmpty {
                            Menu(target.name) {
                                Button(target.name) {
                                    triggerBulkMoveSelectedNotes(toFolderId: target.id, subfolderRelativePath: "")
                                }
                                Divider()
                                ForEach(subdirs.sorted { FolderListing.finderOrder($0, $1) }, id: \.self) { subdir in
                                    Button(subdir) {
                                        triggerBulkMoveSelectedNotes(toFolderId: target.id, subfolderRelativePath: subdir)
                                    }
                                }
                            }
                        } else {
                            Button(target.name) {
                                triggerBulkMoveSelectedNotes(toFolderId: target.id)
                            }
                        }
                    }
                } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.textPrimary)
                        .frame(width: 22, height: 22)
                }
                .menuStyle(.borderlessButton)
                .help(l10n.moveNotesCountTo(selectedNoteIds.count))
            }

            Button {
                triggerBulkDeleteSelectedNotes()
            } label: {
                Image(systemName: "minus.circle")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(palette.textSecondary)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .help(l10n.unlinkNotesCount(selectedNoteIds.count))
            .accessibilityIdentifier("bulk-delete-selected-notes")

            Button {
                selectedNoteIds.removeAll()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(palette.textMuted)
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .help(l10n[.deselectAll])
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(palette.glassSurfaceRaised, in: .rect(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(palette.borderStrong, lineWidth: 0.6)
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 4)
        .accessibilityIdentifier("bulk-selection-action-bar")
    }

    @ViewBuilder
    private func projectTreeBranch(for folder: LibraryFolder) -> some View {
        let notes = visibleNotes(for: folder)
        let subdirs = linkedSubdirectoriesByFolderId[folder.id] ?? []
        let status = linkedStatusesByFolderId[folder.id]
        let expanded = isFolderExpanded(folder)
        let hasMatchingSubdir = !foldedSearchQuery.isEmpty && subdirs.contains {
            NoteTextUtilities.foldSearchText(($0 as NSString).lastPathComponent).contains(foldedSearchQuery)
        }
        let shouldShowBranch = foldedSearchQuery.isEmpty
            || !notes.isEmpty
            || hasMatchingSubdir
            || NoteTextUtilities.foldSearchText(folder.name).contains(foldedSearchQuery)

        if shouldShowBranch {
            folderRow(for: folder, isExpanded: expanded, isMissing: status?.isMissing == true)

            if folder.isLinkedFinderProject && status?.isMissing == true {
                missingLinkedFolderBanner(for: folder)
            } else if expanded {
                if folder.isLinkedFinderProject {
                    LinkedProjectSubtreeView(
                        folder: folder,
                        folders: folders,
                        parentRelativePath: "",
                        depth: 0,
                        allSubdirectories: subdirs,
                        notes: notes,
                        foldedSearchQuery: foldedSearchQuery,
                        activeNoteId: activeNoteId,
                        unreadNoteIds: unreadNoteIds,
                        renamingNoteId: $renamingNoteId,
                        renameNoteDraft: $renameNoteDraft,
                        collapsedSubfolderPaths: $collapsedSubfolderPaths,
                        palette: palette,
                        selectedNoteIds: selectedNoteIds,
                        linkedSubdirectoriesByFolderId: linkedSubdirectoriesByFolderId,
                        onSelectNoteItem: { note in handleNoteTap(note) },
                        onRenameNote: onRenameNote,
                        onDeleteNote: onDeleteNote,
                        onDeleteSelectedNotes: { triggerBulkDeleteSelectedNotes() },
                        onMoveSelectedNotesToFolder: { fid, subdir in triggerBulkMoveSelectedNotes(toFolderId: fid, subfolderRelativePath: subdir) },
                        onClearBulkSelection: { selectedNoteIds.removeAll() },
                        onHoverSubfolder: { fid, subdir, inside in
                            if inside {
                                hoveredScope = HoverScope(folderId: fid, subfolderPath: subdir)
                            } else if hoveredScope == HoverScope(folderId: fid, subfolderPath: subdir) {
                                hoveredScope = nil
                            }
                        },
                        onHoverNote: { fid, subdir, inside in
                            if inside {
                                hoveredScope = HoverScope(folderId: fid, subfolderPath: subdir)
                            } else if hoveredScope == HoverScope(folderId: fid, subfolderPath: subdir) {
                                hoveredScope = nil
                            }
                        },
                        onRevealNoteInFinder: onRevealNoteInFinder,
                        onMoveNoteToFolder: onMoveNoteToFolder,
                        onOpenVersionHistory: onOpenVersionHistory,
                        onCopyLinkToNote: onCopyLinkToNote,
                        onCopyNoteForAI: onCopyNoteForAI,
                        onSendCopyMarkdown: onSendCopyMarkdown,
                        onSendCopyPDF: onSendCopyPDF,
                        onCompareConflict: onCompareConflict,
                        onCopyNoteContent: onCopyNoteContent,
                        onCopyNotePath: onCopyNotePath,
                        onCopySubfolderPath: onCopySubfolderPath,
                        onShowSubfolderInFinder: onShowSubfolderInFinder,
                        onUnlinkSubfolder: onUnlinkSubfolder,
                        onCreateNoteInSubfolder: onCreateNoteInSubfolder,
                        onImportMarkdownInSubfolder: onImportMarkdownInSubfolder,
                        onMoveNoteToSubfolder: { draggedId, targetFolderId, subdir in
                            moveDraggedNoteOrSelection(draggedId, toFolderId: targetFolderId, subfolderRelativePath: subdir)
                        },
                        l10n: l10n
                    )
                } else {
                    ForEach(notes) { note in
                        noteRow(for: note, indentLeading: 32)
                    }
                }
            }
        }
    }

    private func missingLinkedFolderBanner(for folder: LibraryFolder) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                Text(l10n[.folderNotFound])
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
            }
            HStack(spacing: 8) {
                Button(l10n[.locateFolder]) {
                    onLocateLinkedProject?(folder.id)
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: false, height: 22))

                Button(l10n[.removeFromSidebar]) {
                    onRemoveLinkedProject?(folder.id)
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(palette.textMuted)
            }
        }
        .padding(.leading, 32)
        .padding(.trailing, 10)
        .padding(.vertical, 6)
        .accessibilityIdentifier("missing-folder-\(folder.id)")
    }

    private func noteRow(for note: LibraryNote, indentLeading: CGFloat) -> some View {
        TreeNoteRowView(
            note: note,
            folders: folders,
            indentLeading: indentLeading,
            isSelected: activeNoteId == note.id,
            isBulkSelected: selectedNoteIds.contains(note.id),
            selectedCount: selectedNoteIds.count,
            linkedSubdirectoriesByFolderId: linkedSubdirectoriesByFolderId,
            isUnread: unreadNoteIds.contains(note.id),
            isRenaming: renamingNoteId == note.id,
            renameDraft: renamingNoteId == note.id ? $renameNoteDraft : .constant(note.title),
            palette: palette,
            onSelect: {
                handleNoteTap(note)
            },
            onBeginRename: {
                renameNoteDraft = note.title
                renamingNoteId = note.id
            },
            onCommitRename: {
                let trimmed = renameNoteDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    onRenameNote?(note.id, trimmed)
                }
                renamingNoteId = nil
            },
            onCancelRename: {
                renamingNoteId = nil
            },
            onMoveToFolder: { targetFolderId in
                onMoveNoteToFolder(note.id, targetFolderId)
            },
            onMoveToSubfolder: { targetFolderId, subdir in
                moveDraggedNoteOrSelection(note.id, toFolderId: targetFolderId, subfolderRelativePath: subdir)
            },
            onMoveSelectionToFolder: { targetFolderId, subdir in
                triggerBulkMoveSelectedNotes(toFolderId: targetFolderId, subfolderRelativePath: subdir)
            },
            onDelete: {
                onDeleteNote?(note.id)
            },
            onDeleteSelection: {
                triggerBulkDeleteSelectedNotes()
            },
            onClearSelection: {
                selectedNoteIds.removeAll()
            },
            onHoverChange: { hovering in
                let scope = HoverScope(folderId: note.folderId, subfolderPath: nil)
                if hovering { hoveredScope = scope } else if hoveredScope == scope { hoveredScope = nil }
            },
            onRevealInFinder: {
                onRevealNoteInFinder?(note)
            },
            onOpenVersionHistory: onOpenVersionHistory.map { cb in { cb(note) } },
            onCopyLinkToNote: onCopyLinkToNote.map { cb in { cb(note) } },
            onCopyNoteForAI: onCopyNoteForAI.map { cb in { cb(note) } },
            onSendCopyMarkdown: onSendCopyMarkdown.map { cb in { cb(note) } },
            onSendCopyPDF: onSendCopyPDF.map { cb in { cb(note) } },
            onCompareConflict: onCompareConflict.map { cb in { cb(note) } },
            onCopyNoteContent: onCopyNoteContent.map { cb in { cb(note) } },
            onCopyNotePath: onCopyNotePath.map { cb in { cb(note) } },
            l10n: l10n
        )
    }

    private func folderRow(for folder: LibraryFolder, isExpanded: Bool, isMissing: Bool = false) -> some View {
        FolderRowView(
            folder: folder,
            count: folderCounts[folder.id, default: 0],
            openSuggestionsCount: openSuggestionCounts[folder.id, default: 0],
            unreadCount: unreadCounts[folder.id, default: 0],
            isSelected: activeFolderId == folder.id && activeNoteId == nil,
            isExpanded: isExpanded,
            isMissing: isMissing,
            canDelete: canDeleteFolder(folder.id),
            isRenaming: renamingFolderId == folder.id,
            isSyncing: syncingFolderIds.contains(folder.id),
            renameDraft: renamingFolderId == folder.id ? $renameDraft : .constant(folder.name),
            palette: palette,
            l10n: l10n,
            onSelect: {
                let willExpand = collapsedFolderIds.contains(folder.id)
                selectedNoteIds.removeAll()
                selectedScope = HoverScope(folderId: folder.id, subfolderPath: nil)
                var tx = Transaction()
                tx.disablesAnimations = true
                withTransaction(tx) {
                    if willExpand {
                        collapsedFolderIds.remove(folder.id)
                    } else {
                        collapsedFolderIds.insert(folder.id)
                    }
                }
                if willExpand && (visibleNotes(for: folder).isEmpty || activeNoteId == nil) {
                    onSelectFolder(folder.id)
                }
            },
            onRestoreExpanded: { shouldBeExpanded in
                var tx = Transaction()
                tx.disablesAnimations = true
                withTransaction(tx) {
                    if shouldBeExpanded {
                        collapsedFolderIds.remove(folder.id)
                    } else {
                        collapsedFolderIds.insert(folder.id)
                    }
                }
            },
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
                moveDraggedNoteOrSelection(noteId, toFolderId: folder.id, subfolderRelativePath: "")
            },
            onCreateNote: (folder.isLinkedFinderProject && isMissing) ? nil : onCreateNoteInFolder.map { cb in
                {
                    collapsedFolderIds.remove(folder.id)
                    cb(folder.id)
                }
            },
            onImportMarkdown: (folder.isLinkedFinderProject && isMissing) ? nil : onImportMarkdownInFolder.map { cb in
                {
                    collapsedFolderIds.remove(folder.id)
                    cb(folder.id)
                }
            },
            onShareAsSpace: folder.isLinkedFinderProject ? nil : onShareFolderAsSpace.map { cb in { cb(folder.id) } },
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
            onStopSharingFolder: onStopSharingFolder.map { cb in { cb(folder.id) } },
            onSetSortOrder: onSetProjectSortOrder.map { cb in { order in cb(folder.id, order) } },
            onRemoveFromSidebar: onRemoveLinkedProject.map { cb in { cb(folder.id) } },
            onLocateMissing: onLocateLinkedProject.map { cb in { cb(folder.id) } },
            onShowInFinder: onShowLinkedProjectInFinder.map { cb in { cb(folder.id) } },
            onCopyLinkedPath: onCopyLinkedProjectPath.map { cb in { cb(folder.id) } },
            onRelinkAllNotes: (folder.hasUnlinkedItems && onRelinkAllNotes != nil) ? {
                onRelinkAllNotes?(folder.id)
            } : nil,
            onHoverRow: { hovering in
                let scope = HoverScope(folderId: folder.id, subfolderPath: nil)
                if hovering { hoveredScope = scope } else if hoveredScope == scope { hoveredScope = nil }
            }
        )
    }
}

/// Custom vector open/closed folder icons matching the ChatGPT / Antigravity sidebar icons.
private struct ProjectFolderOutlineIcon: View {
    let isOpen: Bool
    let color: Color

    var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            let stroke = StrokeStyle(lineWidth: 1.35, lineCap: .round, lineJoin: .round)

            if isOpen {
                // Back folder body + tab
                var back = Path()
                back.move(to: CGPoint(x: w * 0.14, y: h * 0.84))
                back.addLine(to: CGPoint(x: w * 0.14, y: h * 0.24))
                back.addQuadCurve(to: CGPoint(x: w * 0.24, y: h * 0.14), control: CGPoint(x: w * 0.14, y: h * 0.14))
                back.addLine(to: CGPoint(x: w * 0.42, y: h * 0.14))
                back.addLine(to: CGPoint(x: w * 0.52, y: h * 0.26))
                back.addLine(to: CGPoint(x: w * 0.78, y: h * 0.26))
                back.addQuadCurve(to: CGPoint(x: w * 0.86, y: h * 0.35), control: CGPoint(x: w * 0.86, y: h * 0.26))
                back.addLine(to: CGPoint(x: w * 0.86, y: h * 0.44))
                context.stroke(back, with: .color(color), style: stroke)

                // Tilted open front flap
                var flap = Path()
                flap.move(to: CGPoint(x: w * 0.18, y: h * 0.86))
                flap.addLine(to: CGPoint(x: w * 0.28, y: h * 0.48))
                flap.addQuadCurve(to: CGPoint(x: w * 0.37, y: h * 0.42), control: CGPoint(x: w * 0.30, y: h * 0.42))
                flap.addLine(to: CGPoint(x: w * 0.88, y: h * 0.42))
                flap.addQuadCurve(to: CGPoint(x: w * 0.94, y: h * 0.50), control: CGPoint(x: w * 0.95, y: h * 0.42))
                flap.addLine(to: CGPoint(x: w * 0.84, y: h * 0.82))
                flap.addQuadCurve(to: CGPoint(x: w * 0.76, y: h * 0.88), control: CGPoint(x: w * 0.82, y: h * 0.88))
                flap.addLine(to: CGPoint(x: w * 0.22, y: h * 0.88))
                flap.addQuadCurve(to: CGPoint(x: w * 0.18, y: h * 0.86), control: CGPoint(x: w * 0.16, y: h * 0.88))
                context.stroke(flap, with: .color(color), style: stroke)
            } else {
                // Closed folder outline + upper horizontal divider line
                var body = Path()
                body.move(to: CGPoint(x: w * 0.14, y: h * 0.24))
                body.addQuadCurve(to: CGPoint(x: w * 0.24, y: h * 0.14), control: CGPoint(x: w * 0.14, y: h * 0.14))
                body.addLine(to: CGPoint(x: w * 0.42, y: h * 0.14))
                body.addLine(to: CGPoint(x: w * 0.52, y: h * 0.26))
                body.addLine(to: CGPoint(x: w * 0.80, y: h * 0.26))
                body.addQuadCurve(to: CGPoint(x: w * 0.88, y: h * 0.35), control: CGPoint(x: w * 0.88, y: h * 0.26))
                body.addLine(to: CGPoint(x: w * 0.88, y: h * 0.78))
                body.addQuadCurve(to: CGPoint(x: w * 0.80, y: h * 0.87), control: CGPoint(x: w * 0.88, y: h * 0.87))
                body.addLine(to: CGPoint(x: w * 0.22, y: h * 0.87))
                body.addQuadCurve(to: CGPoint(x: w * 0.14, y: h * 0.78), control: CGPoint(x: w * 0.14, y: h * 0.87))
                body.closeSubpath()
                context.stroke(body, with: .color(color), style: stroke)

                var line = Path()
                line.move(to: CGPoint(x: w * 0.15, y: h * 0.44))
                line.addLine(to: CGPoint(x: w * 0.87, y: h * 0.44))
                context.stroke(line, with: .color(color), style: stroke)
            }
        }
        .frame(width: 16, height: 14)
    }
}

/// Recursive subfolder & note branch for Finder-linked projects (`F1.4`).
private struct LinkedProjectSubtreeView: View {
    let folder: LibraryFolder
    let folders: [LibraryFolder]
    let parentRelativePath: String
    let depth: Int
    let allSubdirectories: [String]
    let notes: [LibraryNote]
    let foldedSearchQuery: String
    let activeNoteId: String?
    let unreadNoteIds: Set<String>
    @Binding var renamingNoteId: String?
    @Binding var renameNoteDraft: String
    @Binding var collapsedSubfolderPaths: Set<String>
    let palette: ClarityGlassPalette
    var selectedNoteIds: Set<String> = []
    var linkedSubdirectoriesByFolderId: [String: [String]] = [:]
    var onSelectNoteItem: ((LibraryNote) -> Void)? = nil
    let onRenameNote: ((String, String) -> Void)?
    let onDeleteNote: ((String) -> Void)?
    var onDeleteSelectedNotes: (() -> Void)? = nil
    var onMoveSelectedNotesToFolder: ((String, String) -> Void)? = nil
    var onClearBulkSelection: (() -> Void)? = nil
    var onHoverSubfolder: ((String, String, Bool) -> Void)? = nil
    var onHoverNote: ((String, String?, Bool) -> Void)? = nil
    let onRevealNoteInFinder: ((LibraryNote) -> Void)?
    let onMoveNoteToFolder: (String, String) -> Void
    let onOpenVersionHistory: ((LibraryNote) -> Void)?
    let onCopyLinkToNote: ((LibraryNote) -> Void)?
    let onCopyNoteForAI: ((LibraryNote) -> Void)?
    let onSendCopyMarkdown: ((LibraryNote) -> Void)?
    let onSendCopyPDF: ((LibraryNote) -> Void)?
    let onCompareConflict: ((LibraryNote) -> Void)?
    var onCopyNoteContent: ((LibraryNote) -> Void)? = nil
    var onCopyNotePath: ((LibraryNote) -> Void)? = nil
    var onCopySubfolderPath: ((String, String) -> Void)? = nil
    var onShowSubfolderInFinder: ((String, String) -> Void)? = nil
    var onUnlinkSubfolder: ((String, String) -> Void)? = nil
    var onCreateNoteInSubfolder: ((String, String) -> Void)? = nil
    var onImportMarkdownInSubfolder: ((String, String) -> Void)? = nil
    var onMoveNoteToSubfolder: ((String, String, String) -> Void)? = nil
    let l10n: ClarityL10n

    private var directNotes: [LibraryNote] {
        notes.filter { Self.parentDirectory(of: $0.relativePath) == parentRelativePath }
    }

    private var directChildSubdirs: [String] {
        let prefix = parentRelativePath.isEmpty ? "" : (parentRelativePath + "/")
        let candidates = allSubdirectories.filter { dir in
            guard Self.parentDirectory(of: dir) == parentRelativePath else { return false }
            if !prefix.isEmpty && !dir.hasPrefix(prefix) { return false }
            guard !foldedSearchQuery.isEmpty else { return true }
            let nameMatch = NoteTextUtilities.foldSearchText((dir as NSString).lastPathComponent)
                .contains(foldedSearchQuery)
            let descPrefix = dir + "/"
            let hasMatchingNote = notes.contains { $0.relativePath.hasPrefix(descPrefix) }
            let hasMatchingChildDir = allSubdirectories.contains {
                $0.hasPrefix(descPrefix)
                    && NoteTextUtilities.foldSearchText(($0 as NSString).lastPathComponent).contains(foldedSearchQuery)
            }
            return nameMatch || hasMatchingNote || hasMatchingChildDir
        }
        return candidates.sorted {
            FolderListing.finderOrder(($0 as NSString).lastPathComponent, ($1 as NSString).lastPathComponent)
        }
    }

    private func toggleKey(for subdir: String) -> String {
        "\(folder.id)::\(subdir)"
    }

    private func isSubdirExpanded(_ subdir: String) -> Bool {
        if !foldedSearchQuery.isEmpty { return true }
        return !collapsedSubfolderPaths.contains(toggleKey(for: subdir))
    }

    var body: some View {
        ForEach(directChildSubdirs, id: \.self) { subdir in
            let expanded = isSubdirExpanded(subdir)
            let name = NoteTextUtilities.normalizeNFCSegment((subdir as NSString).lastPathComponent)
            LinkedSubfolderRowView(
                name: name,
                indentLeading: CGFloat(24 + depth * 14),
                isExpanded: expanded,
                palette: palette,
                l10n: l10n,
                onToggleExpand: {
                    var tx = Transaction()
                    tx.disablesAnimations = true
                    withTransaction(tx) {
                        let key = toggleKey(for: subdir)
                        if collapsedSubfolderPaths.contains(key) {
                            collapsedSubfolderPaths.remove(key)
                        } else {
                            collapsedSubfolderPaths.insert(key)
                        }
                    }
                },
                onDropNoteId: onMoveNoteToSubfolder.map { cb in
                    { noteId in
                        collapsedSubfolderPaths.remove(toggleKey(for: subdir))
                        cb(noteId, folder.id, subdir)
                    }
                },
                onNewNote: onCreateNoteInSubfolder.map { cb in
                    {
                        collapsedSubfolderPaths.remove(toggleKey(for: subdir))
                        cb(folder.id, subdir)
                    }
                },
                onImportMarkdown: onImportMarkdownInSubfolder.map { cb in
                    {
                        collapsedSubfolderPaths.remove(toggleKey(for: subdir))
                        cb(folder.id, subdir)
                    }
                },
                onCopyPath: onCopySubfolderPath.map { cb in { cb(folder.id, subdir) } },
                onShowInFinder: onShowSubfolderInFinder.map { cb in { cb(folder.id, subdir) } },
                onUnlink: onUnlinkSubfolder.map { cb in { cb(folder.id, subdir) } },
                onHoverRow: { hovering in
                    onHoverSubfolder?(folder.id, subdir, hovering)
                }
            )

            if expanded {
                LinkedProjectSubtreeView(
                    folder: folder,
                    folders: folders,
                    parentRelativePath: subdir,
                    depth: depth + 1,
                    allSubdirectories: allSubdirectories,
                    notes: notes,
                    foldedSearchQuery: foldedSearchQuery,
                    activeNoteId: activeNoteId,
                    unreadNoteIds: unreadNoteIds,
                    renamingNoteId: $renamingNoteId,
                    renameNoteDraft: $renameNoteDraft,
                    collapsedSubfolderPaths: $collapsedSubfolderPaths,
                    palette: palette,
                    selectedNoteIds: selectedNoteIds,
                    linkedSubdirectoriesByFolderId: linkedSubdirectoriesByFolderId,
                    onSelectNoteItem: onSelectNoteItem,
                    onRenameNote: onRenameNote,
                    onDeleteNote: onDeleteNote,
                    onDeleteSelectedNotes: onDeleteSelectedNotes,
                    onMoveSelectedNotesToFolder: onMoveSelectedNotesToFolder,
                    onClearBulkSelection: onClearBulkSelection,
                    onHoverSubfolder: onHoverSubfolder,
                    onHoverNote: onHoverNote,
                    onRevealNoteInFinder: onRevealNoteInFinder,
                    onMoveNoteToFolder: onMoveNoteToFolder,
                    onOpenVersionHistory: onOpenVersionHistory,
                    onCopyLinkToNote: onCopyLinkToNote,
                    onCopyNoteForAI: onCopyNoteForAI,
                    onSendCopyMarkdown: onSendCopyMarkdown,
                    onSendCopyPDF: onSendCopyPDF,
                    onCompareConflict: onCompareConflict,
                    onCopyNoteContent: onCopyNoteContent,
                    onCopyNotePath: onCopyNotePath,
                    onCopySubfolderPath: onCopySubfolderPath,
                    onShowSubfolderInFinder: onShowSubfolderInFinder,
                    onUnlinkSubfolder: onUnlinkSubfolder,
                    onCreateNoteInSubfolder: onCreateNoteInSubfolder,
                    onImportMarkdownInSubfolder: onImportMarkdownInSubfolder,
                    onMoveNoteToSubfolder: onMoveNoteToSubfolder,
                    l10n: l10n
                )
            }
        }

        ForEach(directNotes) { note in
            let subdirScope = parentRelativePath.isEmpty ? nil : parentRelativePath
            TreeNoteRowView(
                note: note,
                folders: folders,
                indentLeading: CGFloat(28 + depth * 14),
                isSelected: activeNoteId == note.id,
                isBulkSelected: selectedNoteIds.contains(note.id),
                selectedCount: selectedNoteIds.count,
                linkedSubdirectoriesByFolderId: linkedSubdirectoriesByFolderId,
                isUnread: unreadNoteIds.contains(note.id),
                isRenaming: renamingNoteId == note.id,
                renameDraft: renamingNoteId == note.id ? $renameNoteDraft : .constant(note.title),
                palette: palette,
                onSelect: { onSelectNoteItem?(note) },
                onBeginRename: {
                    renameNoteDraft = note.title
                    renamingNoteId = note.id
                },
                onCommitRename: {
                    let trimmed = renameNoteDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        onRenameNote?(note.id, trimmed)
                    }
                    renamingNoteId = nil
                },
                onCancelRename: { renamingNoteId = nil },
                onMoveToFolder: { targetFolderId in onMoveNoteToFolder(note.id, targetFolderId) },
                onMoveToSubfolder: onMoveNoteToSubfolder.map { cb in
                    { targetFolderId, subdir in cb(note.id, targetFolderId, subdir) }
                },
                onMoveSelectionToFolder: onMoveSelectedNotesToFolder,
                onDelete: { onDeleteNote?(note.id) },
                onDeleteSelection: onDeleteSelectedNotes,
                onClearSelection: onClearBulkSelection,
                onHoverChange: { hovering in
                    onHoverNote?(folder.id, subdirScope, hovering)
                },
                onRevealInFinder: { onRevealNoteInFinder?(note) },
                onOpenVersionHistory: onOpenVersionHistory.map { cb in { cb(note) } },
                onCopyLinkToNote: onCopyLinkToNote.map { cb in { cb(note) } },
                onCopyNoteForAI: onCopyNoteForAI.map { cb in { cb(note) } },
                onSendCopyMarkdown: onSendCopyMarkdown.map { cb in { cb(note) } },
                onSendCopyPDF: onSendCopyPDF.map { cb in { cb(note) } },
                onCompareConflict: onCompareConflict.map { cb in { cb(note) } },
                onCopyNoteContent: onCopyNoteContent.map { cb in { cb(note) } },
                onCopyNotePath: onCopyNotePath.map { cb in { cb(note) } },
                l10n: l10n
            )
        }
    }

    static func parentDirectory(of relativePath: String) -> String {
        let norm = NoteTextUtilities.normalizeNFCPath(relativePath)
        guard let slash = norm.lastIndex(of: "/") else { return "" }
        return String(norm[..<slash])
    }
}

private struct TreeNoteRowView: View {
    let note: LibraryNote
    let folders: [LibraryFolder]
    var indentLeading: CGFloat = 32
    let isSelected: Bool
    var isBulkSelected: Bool = false
    var selectedCount: Int = 0
    var linkedSubdirectoriesByFolderId: [String: [String]] = [:]
    let isUnread: Bool
    let isRenaming: Bool
    @Binding var renameDraft: String
    let palette: ClarityGlassPalette
    let onSelect: () -> Void
    let onBeginRename: () -> Void
    let onCommitRename: () -> Void
    let onCancelRename: () -> Void
    let onMoveToFolder: (String) -> Void
    var onMoveToSubfolder: ((String, String) -> Void)? = nil
    var onMoveSelectionToFolder: ((String, String) -> Void)? = nil
    let onDelete: () -> Void
    var onDeleteSelection: (() -> Void)? = nil
    var onClearSelection: (() -> Void)? = nil
    var onHoverChange: ((Bool) -> Void)? = nil
    let onRevealInFinder: () -> Void
    let onOpenVersionHistory: (() -> Void)?
    let onCopyLinkToNote: (() -> Void)?
    let onCopyNoteForAI: (() -> Void)?
    let onSendCopyMarkdown: (() -> Void)?
    let onSendCopyPDF: (() -> Void)?
    let onCompareConflict: (() -> Void)?
    var onCopyNoteContent: (() -> Void)? = nil
    var onCopyNotePath: (() -> Void)? = nil
    let l10n: ClarityL10n

    @State private var isHovered = false
    @State private var isMenuOpen = false
    @FocusState private var isRenameFocused: Bool

    private var isInLinkedFinderProject: Bool {
        folders.first(where: { $0.id == note.folderId })?.isLinkedFinderProject == true
    }

    private func buildMenuItems() -> [SidebarMenuItem] {
        SidebarMenuFactory.treeNoteMenuItems(
            note: note,
            folders: folders,
            linkedSubdirectoriesByFolderId: linkedSubdirectoriesByFolderId,
            isBulkSelected: isBulkSelected,
            selectedCount: selectedCount,
            l10n: l10n,
            onBeginRename: onBeginRename,
            onMoveToFolder: onMoveToFolder,
            onMoveToSubfolder: onMoveToSubfolder,
            onMoveSelectionToFolder: onMoveSelectionToFolder,
            onClearSelection: onClearSelection,
            onCompareConflict: onCompareConflict,
            onOpenVersionHistory: onOpenVersionHistory,
            onCopyNoteContent: onCopyNoteContent,
            onCopyNotePath: onCopyNotePath,
            onCreatePDF: onSendCopyPDF,
            onRevealInFinder: onRevealInFinder,
            onDelete: onDelete,
            onDeleteSelection: onDeleteSelection
        )
    }

    var body: some View {
        HStack(spacing: 6) {
            if isRenaming {
                TextField(l10n[.noteTitlePlaceholder], text: $renameDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(palette.textPrimary)
                    .focused($isRenameFocused)
                    .onAppear { isRenameFocused = true }
                    .onSubmit(onCommitRename)
                    .onExitCommand(perform: onCancelRename)
                    .onChange(of: isRenameFocused) { focused in
                        if !focused && isRenaming { onCommitRename() }
                    }
            } else {
                Text(note.title)
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(isSelected ? palette.textPrimary : palette.textPrimary.opacity(0.88))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 4)

            if (isHovered || isMenuOpen) && !isRenaming {
                SidebarEllipsisMenuButton(
                    isMenuOpen: $isMenuOpen,
                    iconColor: palette.textSecondary,
                    helpText: l10n[.moreOptions],
                    itemsProvider: buildMenuItems
                )
                .accessibilityIdentifier("tree-note-more-\(note.id)")
            } else if note.isConflictLocalCopy {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.orange)
            } else if isUnread {
                Circle()
                    .fill(palette.folderBlue)
                    .frame(width: 6, height: 6)
            }
        }
        .padding(.leading, indentLeading)
        .padding(.trailing, 10)
        .padding(.vertical, 6)
        .background(backgroundFill, in: .rect(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture {
            guard !isRenaming else { return }
            let clicks = NSApp.currentEvent?.clickCount ?? 1
            if clicks >= 2 {
                onBeginRename()
            } else {
                onSelect()
            }
        }
        .onHover { hovering in
            isHovered = hovering
            onHoverChange?(hovering)
        }
        .onDrag {
            NSItemProvider(object: note.id as NSString)
        }
        .sidebarContextMenu(isOpen: $isMenuOpen, isEnabled: !isRenaming, items: buildMenuItems)
        .accessibilityIdentifier("tree-note-row-\(note.id)")
    }

    private var backgroundFill: Color {
        if isBulkSelected { return palette.accentSurface }
        if isSelected { return palette.neutralSelectionFill }
        if isHovered || isMenuOpen { return palette.glassSurface.opacity(0.60) }
        return .clear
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
    let isExpanded: Bool
    var isMissing: Bool = false
    let canDelete: Bool
    let isRenaming: Bool
    let isSyncing: Bool
    @Binding var renameDraft: String
    let palette: ClarityGlassPalette
    let l10n: ClarityL10n
    let onSelect: () -> Void
    var onRestoreExpanded: ((Bool) -> Void)? = nil
    let onBeginRename: () -> Void
    let onCommitRename: () -> Void
    let onCancelRename: () -> Void
    let onDelete: () -> Void
    let onDropNoteId: (String) -> Void
    let onCreateNote: (() -> Void)?
    var onImportMarkdown: (() -> Void)? = nil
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
    var onSetSortOrder: ((LibraryProjectSortOrder) -> Void)? = nil
    var onRemoveFromSidebar: (() -> Void)? = nil
    var onLocateMissing: (() -> Void)? = nil
    var onShowInFinder: (() -> Void)? = nil
    var onCopyLinkedPath: (() -> Void)? = nil
    var onRelinkAllNotes: (() -> Void)? = nil
    var onHoverRow: ((Bool) -> Void)? = nil

    @State private var isHovered = false
    @State private var isDropTargeted = false
    @State private var isMenuOpen = false
    @State private var expandedBeforeSingleTap: Bool? = nil
    @FocusState private var isNameFieldFocused: Bool

    private var isSharedVisible: Bool {
        SharedSpacesFeatureGate.isActive && folder.isSharedSpace
    }

    private func buildMenuItems() -> [SidebarMenuItem] {
        SidebarMenuFactory.projectMenuItems(
            folder: folder,
            isMissing: isMissing,
            canDelete: canDelete,
            openSuggestionsCount: openSuggestionsCount,
            l10n: l10n,
            onCreateNote: onCreateNote,
            onImportMarkdown: onImportMarkdown,
            onLocateMissing: onLocateMissing,
            onSetSortOrder: onSetSortOrder,
            onManageSpace: onManageSpace,
            onReviewSuggestions: onReviewSuggestions,
            onCopySpaceForAI: onCopySpaceForAI,
            onCopySpaceFolderPath: onCopySpaceFolderPath,
            onSyncSpace: onSyncSpace,
            onShareAsSpace: onShareAsSpace,
            onBeginRename: onBeginRename,
            onCopyLinkedPath: onCopyLinkedPath,
            onRelinkAllNotes: onRelinkAllNotes,
            onRevealSharedInFinder: onRevealInFinder,
            onShowLinkedInFinder: onShowInFinder,
            onRemoveFromSidebar: onRemoveFromSidebar,
            onStopSharingFolder: onStopSharingFolder,
            onLeaveSharedFolder: onLeaveSharedFolder,
            onDeleteFolder: onDelete
        )
    }

    var body: some View {
        HStack(spacing: 8) {
            ProjectFolderOutlineIcon(
                isOpen: isExpanded,
                color: isSharedVisible ? palette.folderBlue : palette.textSecondary
            )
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
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(isMissing ? palette.textMuted : palette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 4)

            if !isHovered && !isMenuOpen {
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
            }

            if (isHovered || isMenuOpen) && !isRenaming {
                SidebarEllipsisMenuButton(
                    isMenuOpen: $isMenuOpen,
                    iconColor: palette.textSecondary,
                    helpText: l10n[.moreOptions],
                    itemsProvider: buildMenuItems
                )
                .accessibilityIdentifier("folder-more-\(folder.id)")
            }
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
        .onTapGesture {
            guard !isRenaming else { return }
            let clicks = NSApp.currentEvent?.clickCount ?? 1
            if clicks >= 2 {
                if let previous = expandedBeforeSingleTap {
                    onRestoreExpanded?(previous)
                    expandedBeforeSingleTap = nil
                }
                onBeginRename()
            } else {
                expandedBeforeSingleTap = isExpanded
                onSelect()
            }
        }
        .onHover { hovering in
            isHovered = hovering
            onHoverRow?(hovering)
        }
        .sidebarContextMenu(isOpen: $isMenuOpen, isEnabled: !isRenaming, items: buildMenuItems)
        .onDrop(
            of: [.plainText, .text],
            delegate: FolderMoveDropDelegate(
                isDropTargeted: $isDropTargeted,
                onDropNoteId: { noteId in
                    isDropTargeted = false
                    isHovered = false
                    onDropNoteId(noteId)
                    DispatchQueue.main.async {
                        isDropTargeted = false
                        isHovered = false
                    }
                }
            )
        )
    }

    private var backgroundFill: Color {
        if isDropTargeted { return palette.accentSurface }
        if isHovered || isMenuOpen { return palette.glassSurface.opacity(0.65) }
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

/// Captures ⌘A (Select All), ⌫ / ⌘⌫ (Bulk Delete), and Esc (Clear Selection) when focus is not
/// inside an editable text field or NSTextView.
private struct SidebarKeyboardMonitorView: NSViewRepresentable {
    let isEnabled: Bool
    let hasMultiSelection: Bool
    let isSidebarActive: Bool
    let onSelectAll: () -> Bool
    let onDeleteSelection: () -> Bool
    let onClearSelection: () -> Bool

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> MonitorHostView {
        let view = MonitorHostView()
        context.coordinator.update(parent: self, view: view)
        return view
    }

    func updateNSView(_ nsView: MonitorHostView, context: Context) {
        context.coordinator.update(parent: self, view: nsView)
    }

    static func dismantleNSView(_ nsView: MonitorHostView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    final class MonitorHostView: NSView {
        var onWindowChanged: ((NSWindow?) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindowChanged?(window)
        }
    }

    final class Coordinator {
        private var monitorToken: Any?
        private weak var hostWindow: NSWindow?
        private var isEnabled: Bool = false
        private var hasMultiSelection: Bool = false
        private var isSidebarActive: Bool = false
        private var onSelectAll: (() -> Bool)?
        private var onDeleteSelection: (() -> Bool)?
        private var onClearSelection: (() -> Bool)?

        deinit {
            teardown()
        }

        func update(parent: SidebarKeyboardMonitorView, view: MonitorHostView) {
            isEnabled = parent.isEnabled
            hasMultiSelection = parent.hasMultiSelection
            isSidebarActive = parent.isSidebarActive
            onSelectAll = parent.onSelectAll
            onDeleteSelection = parent.onDeleteSelection
            onClearSelection = parent.onClearSelection
            view.onWindowChanged = { [weak self] win in
                self?.hostWindow = win
            }
            hostWindow = view.window
            ensureMonitor()
        }

        private func ensureMonitor() {
            guard monitorToken == nil else { return }
            monitorToken = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.isEnabled,
                      let keyWin = NSApp.keyWindow,
                      self.hostWindow == nil || keyWin === self.hostWindow,
                      keyWin.attachedSheet == nil else {
                    return event
                }
                if let textView = keyWin.firstResponder as? NSTextView, textView.isEditable {
                    return event
                }

                let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                let key = event.charactersIgnoringModifiers?.lowercased() ?? ""

                // Cmd+A: Select all notes in hovered or active folder/subfolder when sidebar is active
                if mods == .command && key == "a" && self.isSidebarActive {
                    if self.onSelectAll?() == true {
                        return nil
                    }
                }

                // Backspace / Forward Delete (or Cmd+Backspace): bulk delete selected notes
                if (event.keyCode == 51 || event.keyCode == 117),
                   (mods.isEmpty || mods == .command),
                   self.hasMultiSelection {
                    if self.onDeleteSelection?() == true {
                        return nil
                    }
                }

                // Escape: clear multi-selection
                if event.keyCode == 53 && mods.isEmpty && self.hasMultiSelection {
                    if self.onClearSelection?() == true {
                        return nil
                    }
                }

                return event
            }
        }

        func teardown() {
            if let token = monitorToken {
                NSEvent.removeMonitor(token)
                monitorToken = nil
            }
        }
    }
}

private struct LinkedSubfolderRowView: View {
    let name: String
    let indentLeading: CGFloat
    let isExpanded: Bool
    let palette: ClarityGlassPalette
    let l10n: ClarityL10n
    let onToggleExpand: () -> Void
    var onDropNoteId: ((String) -> Void)? = nil
    var onNewNote: (() -> Void)? = nil
    var onImportMarkdown: (() -> Void)? = nil
    var onCopyPath: (() -> Void)? = nil
    var onShowInFinder: (() -> Void)? = nil
    var onUnlink: (() -> Void)? = nil
    var onHoverRow: ((Bool) -> Void)? = nil

    @State private var isHovered = false
    @State private var isDropTargeted = false
    @State private var isMenuOpen = false

    private func buildMenuItems() -> [SidebarMenuItem] {
        SidebarMenuFactory.subfolderMenuItems(
            l10n: l10n,
            onNewNote: onNewNote,
            onImportMarkdown: onImportMarkdown,
            onCopyPath: onCopyPath,
            onShowInFinder: onShowInFinder,
            onUnlink: onUnlink
        )
    }

    var body: some View {
        HStack(spacing: 7) {
            ProjectFolderOutlineIcon(isOpen: isExpanded, color: palette.textSecondary)
                .frame(width: 16)
            Text(name)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(palette.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)

            if isHovered || isMenuOpen {
                SidebarEllipsisMenuButton(
                    isMenuOpen: $isMenuOpen,
                    iconColor: palette.textSecondary,
                    helpText: l10n[.moreOptions],
                    itemsProvider: buildMenuItems
                )
                .accessibilityIdentifier("subfolder-more-\(name)")
            }
        }
        .padding(.leading, indentLeading)
        .padding(.trailing, 10)
        .padding(.vertical, 5)
        .background(
            (isHovered || isMenuOpen) ? palette.glassSurface.opacity(0.55) : .clear,
            in: .rect(cornerRadius: 8, style: .continuous)
        )
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(palette.accent, lineWidth: 1.5)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onToggleExpand)
        .onHover { hovering in
            isHovered = hovering
            onHoverRow?(hovering)
        }
        .sidebarContextMenu(isOpen: $isMenuOpen, items: buildMenuItems)
        .onDrop(
            of: [.plainText, .text],
            delegate: FolderMoveDropDelegate(
                isDropTargeted: $isDropTargeted,
                onDropNoteId: { noteId in
                    isDropTargeted = false
                    isHovered = false
                    onDropNoteId?(noteId)
                    DispatchQueue.main.async {
                        isDropTargeted = false
                        isHovered = false
                    }
                }
            )
        )
    }
}

private struct SidebarAccountChipView: View {
    let account: GitHubAccountSession?
    let palette: ClarityGlassPalette
    let l10n: ClarityL10n
    let onSignIn: () -> Void
    let onManageGitHubAccount: () -> Void
    let onSignOut: () -> Void

    @State private var isHovered: Bool = false
    @State private var isAccountPopoverPresented: Bool = false

    var body: some View {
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
        .onHover { hovering in
            isHovered = hovering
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

private struct SidebarSettingsButton: View {
    let palette: ClarityGlassPalette
    let l10n: ClarityL10n

    @State private var isHovered: Bool = false

    var body: some View {
        if #available(macOS 14.0, *) {
            ModernSettingsButton(isHovered: $isHovered, palette: palette, l10n: l10n)
        } else {
            Button {
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
            } label: {
                iconLabel
            }
            .buttonStyle(.plain)
            .help(l10n[.settingsShortcutHelp])
            .accessibilityLabel(l10n[.settings])
            .accessibilityIdentifier("sidebar-settings-button")
            .onHover { isHovered = $0 }
        }
    }

    private var iconLabel: some View {
        Image(systemName: "gearshape")
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(isHovered ? palette.textPrimary : palette.textSecondary)
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
            .background(
                isHovered ? palette.glassSurface.opacity(0.65) : .clear,
                in: .rect(cornerRadius: 8, style: .continuous)
            )
    }

    @available(macOS 14.0, *)
    private struct ModernSettingsButton: View {
        @Binding var isHovered: Bool
        let palette: ClarityGlassPalette
        let l10n: ClarityL10n
        @Environment(\.openSettings) private var openSettings

        var body: some View {
            Button {
                openSettings()
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isHovered ? palette.textPrimary : palette.textSecondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
                    .background(
                        isHovered ? palette.glassSurface.opacity(0.65) : .clear,
                        in: .rect(cornerRadius: 8, style: .continuous)
                    )
            }
            .buttonStyle(.plain)
            .help(l10n[.settingsShortcutHelp])
            .accessibilityLabel(l10n[.settings])
            .accessibilityIdentifier("sidebar-settings-button")
            .onHover { isHovered = $0 }
        }
    }
}

private struct PendingInvitationRowView: View {
    let invitation: SpaceInvitation
    let palette: ClarityGlassPalette
    let l10n: ClarityL10n
    let onAccept: () -> Void
    let onDecline: () -> Void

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
