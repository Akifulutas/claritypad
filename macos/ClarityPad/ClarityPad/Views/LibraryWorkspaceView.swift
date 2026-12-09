import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Main Apple Notes + Liquid Glass ClarityPad Library Workspace

/// Primary macOS workspace window combining ClarityPad's native SwiftMath/VirtualBlockList
/// performance with ClarityPad's Apple Notes 2-column folder rail, Liquid Glass surfaces,
/// Reader-first flow, universal auto-save, AI LaTeX auto-repair, `<think>` cards, `⌘K`, and SyncTeX.
struct LibraryWorkspaceView: View {
    @ObservedObject private var store = LibraryStore.shared
    @ObservedObject private var l10n = ClarityL10n.shared
    @StateObject private var editorHolder = LibraryEditorControllerHolder()

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(DefaultZoom.defaultsKey) private var defaultZoomSetting: Double = 1.0

    @State private var fontScale: Double = DefaultZoom.current
    @State private var appliedDefaultZoom: Double = DefaultZoom.current
    @State private var showOutline: Bool = false
    @State private var showSearch: Bool = false
    @State private var isFullScreen: Bool = false
    @State private var showCommandPalette: Bool = false
    @State private var isGraphicPreviewActive: Bool = false
    @State private var toastMessage: String?
    @State private var toastDismissTask: Task<Void, Never>?
    @State private var headings: [ToCEntry] = []
    @State private var isDropTargeted: Bool = false
    @State private var stageActions = LibraryStageActions()
    @State private var activeSpaceSheet: ActiveSpaceSheet?
    @State private var isSignInSheetVisibleInUI: Bool = false
    @State private var pendingSpaceSheetAfterSignInDismiss: ActiveSpaceSheet?
    @State private var contributorSuggestionMessage: String = ""
    @State private var isSendingSuggestion: Bool = false
    @State private var focusNotesSearchTrigger: Int = 0
    @State private var pendingLeaveFolder: LibraryFolder?
    @State private var pendingStopSharingFolder: LibraryFolder?
    @State private var activeVersionHistoryNoteId: String?
    @State private var attentionAlertFolder: LibraryFolder?
    @State private var showErrorTechnicalDetails: Bool = false
    @State private var selectedNoteIds: Set<String> = []

    private enum ActiveSpaceSheet: Identifiable {
        case shareSpace(folderId: String, tab: ShareSpaceTab)
        case joinSpacePrompt
        case versionHistory(noteId: String)
        case conflictCompare(SpaceConflictPair)
        case externalChanges(folderId: String)
        case suggestionReview(folderId: String, suggestion: SpaceSuggestion)
        case folderSuggestions(folderId: String)
        case copyForAI(folderId: String, noteIds: [String]?)
        case promptTemplate(SpacePromptTemplate)
        case pickDestinationForNewNote
        case pickDestinationForImport([URL])

        var id: String {
            switch self {
            case .shareSpace(let fid, let tab): return "share:\(fid):\(tab.rawValue)"
            case .joinSpacePrompt: return "join-prompt"
            case .versionHistory(let nid): return "history:\(nid)"
            case .conflictCompare(let pair): return "conflict:\(pair.id)"
            case .externalChanges(let fid): return "external:\(fid)"
            case .suggestionReview(let fid, let sug): return "suggestion:\(fid):\(sug.id)"
            case .folderSuggestions(let fid): return "suggestions-list:\(fid)"
            case .copyForAI(let fid, let nids): return "copyai:\(fid):\(nids?.joined(separator: ",") ?? "all")"
            case .promptTemplate(let prompt): return "prompt:\(prompt.id)"
            case .pickDestinationForNewNote: return "pick-dest-new-note"
            case .pickDestinationForImport(let urls): return "pick-dest-import:\(urls.map(\.path).joined(separator: ","))"
            }
        }
    }

    private let sidebarColumnWidth: CGFloat = 260

    private var isSidebarVisible: Bool {
        store.index.ui.sidebarMode != .collapsed
    }

    private var allUnreadNoteIds: Set<String> {
        var ids = Set<String>()
        for folder in store.sharedFolders {
            for note in store.unreadNotes(inFolderId: folder.id) {
                ids.insert(note.id)
            }
        }
        return ids
    }

    private var activeTheme: MarkdownTheme {
        let resolvedName = colorScheme == .dark ? ThemeName.clarityDark : ThemeName.clarityLight
        return MarkdownTheme.theme(named: resolvedName, colorScheme: colorScheme)
    }

    private var palette: ClarityGlassPalette {
        ClarityGlassPalette.resolve(colorScheme: colorScheme, theme: activeTheme)
    }

    private var activeNoteURL: URL? {
        store.activeNote.map { store.noteFileURL(for: $0) }
    }

    private var visibleNotesCount: Int {
        store.displayedSections.reduce(0) { $0 + $1.notes.count }
    }

    private var foldersById: [String: LibraryFolder] {
        Dictionary(uniqueKeysWithValues: store.index.folders.map { ($0.id, $0) })
    }

    var body: some View {
        withLibraryCommands
    }

    private var withLibraryCommands: some View {
        withSharedFolderCommands
        .focusedSceneValue(\.toggleReadingModeAction, {
            let next: LibraryEditorLayout = (store.index.ui.editorLayout == .readerOnly) ? .split : .readerOnly
            store.setEditorLayout(next)
        })
        .focusedSceneValue(\.toggleReaderSplitAction, {
            let next: LibraryEditorLayout = (store.index.ui.editorLayout == .readerOnly) ? .split : .readerOnly
            store.setEditorLayout(next)
        })
        .focusedSceneValue(\.isReadingMode, store.index.ui.editorLayout == .readerOnly)
        .focusedSceneValue(\.newLibraryNoteAction, { requestNewNoteFromPicker() })
        .focusedSceneValue(\.newLibraryFolderAction, { runOpenFolderPanel() })
        .focusedSceneValue(\.importMarkdownFilesAction, { runImportPanel(chooseDirectories: false) })
        .focusedSceneValue(\.openCommandPaletteAction, { showCommandPalette.toggle() })
        .focusedSceneValue(\.exportLaTeXAction, { exportLaTeX() })
        .focusedSceneValue(\.toggleLibrarySidebarAction, {
            runAccessibleAnimation(.easeInOut(duration: 0.18)) {
                store.setSidebarOpen(!isSidebarVisible)
            }
        })
    }

    private var withSharedFolderCommands: some View {
        let activeNote = store.activeNote
        let activeNoteIsShared = SharedSpacesFeatureGate.isActive
            && (activeNote.flatMap { store.sharedSpace(forNoteId: $0.id) } != nil)
        let shareTargetFolderId: String? = SharedSpacesFeatureGate.isActive
            ? (activeNote?.folderId ?? store.activeFolder?.id)
            : nil
        let newSharedAction: (() -> Void)? = SharedSpacesFeatureGate.isActive ? { createNewSharedFolder() } : nil
        let openInviteAction: (() -> Void)? = SharedSpacesFeatureGate.isActive ? { activeSpaceSheet = .joinSpacePrompt } : nil
        let shareAction: (() -> Void)? = shareTargetFolderId.map { fid in
            { openShareDialog(for: fid) }
        }
        let historyAction: (() -> Void)? = activeNoteIsShared ? activeNote.map { note in
            { activeVersionHistoryNoteId = note.id }
        } : nil
        let sendMdAction: (() -> Void)? = activeNote.map { note in
            { sendCopyMarkdown(for: note) }
        }
        let sendPdfAction: (() -> Void)? = activeNote.map { note in
            { sendCopyPDF(for: note) }
        }
        let sendSuggestionAction: (() -> Void)? = activeNoteIsShared ? activeNote.map { note in
            { exportSuggestionFile(for: note) }
        } : nil

        return withDocumentCommands
        .focusedSceneValue(\.newSharedFolderAction, newSharedAction)
        .focusedSceneValue(\.openInviteLinkAction, openInviteAction)
        .focusedSceneValue(\.shareFolderAction, shareAction)
        .focusedSceneValue(\.versionHistoryAction, historyAction)
        .focusedSceneValue(\.searchAllNotesAction, { focusAllNotesSearch() })
        .focusedSceneValue(\.showChangesAction, showChangesFocusedAction)
        .focusedSceneValue(\.openGettingStartedGuideAction, {
            _ = store.openGettingStartedGuide(language: l10n.language)
        })
        .focusedSceneValue(\.sendCopyMarkdownAction, sendMdAction)
        .focusedSceneValue(\.sendCopyPDFAction, sendPdfAction)
        .focusedSceneValue(\.sendCopySuggestionFileAction, sendSuggestionAction)
    }

    private var showChangesFocusedAction: (() -> Void)? {
        guard SharedSpacesFeatureGate.isActive else { return nil }
        if let activeFolder = store.activeFolder,
           !store.changedSinceLastVisitNoteIds(inFolderId: activeFolder.id).isEmpty {
            return { store.toggleShowChanges() }
        }
        if let activeFolder = store.activeFolder,
           !store.externalChanges(forFolderId: activeFolder.id).isEmpty {
            return { activeSpaceSheet = .externalChanges(folderId: activeFolder.id) }
        }
        if let activeNote = store.activeNote,
           let pair = store.conflictPair(forNoteId: activeNote.id) {
            return { activeSpaceSheet = .conflictCompare(pair) }
        }
        if let activeNote = store.activeNote,
           store.sharedSpace(forNoteId: activeNote.id) != nil {
            return { activeVersionHistoryNoteId = activeNote.id }
        }
        return nil
    }

    private func triggerFindInNote() {
        guard store.activeNote != nil else { return }
        if store.index.ui.editorLayout == .split {
            showSearch = true
            editorHolder.controller.showFind()
        } else {
            showSearch.toggle()
        }
    }

    private var withDocumentCommands: some View {
        stageFrame
        .focusedSceneValue(\.exportName, store.activeNote?.title ?? l10n[.untitled])
        .focusedSceneValue(\.exportDocumentLocation, ExportDocumentLocation(url: activeNoteURL))
        .focusedSceneValue(\.searchAction, {
            triggerFindInNote()
        })
        .focusedSceneValue(\.toggleToCAction, {
            if store.activeNote != nil {
                runAccessibleAnimation(.easeInOut(duration: 0.18)) { showOutline.toggle() }
            }
        })
        .focusedSceneValue(\.copyDocumentAction, { copyCleanMarkdown() })
        .focusedSceneValue(\.toggleDocumentListAction, {
            runAccessibleAnimation(.easeInOut(duration: 0.18)) { store.toggleSidebar() }
        })
        .focusedSceneValue(\.reloadDocumentAction, {
            store.reloadFromDisk()
            showToast(l10n[.reloadedLocalLibrary])
        })
        .focusedSceneValue(\.saveLibraryDraftAction, store.activeNote != nil ? {
            store.promptSaveForActiveDraftIfNeeded()
        } : nil)
        .focusedSceneValue(\.zoomAction, { zoom in applyZoom(zoom) })
    }

    private var stageFrame: some View {
        baseWorkspace
        .frame(minWidth: 760, minHeight: 480)
        .background {
            palette.canvas
                .ignoresSafeArea(.container, edges: .top)
        }
        .background(
            LibraryWindowConfigurator(
                isFullScreen: $isFullScreen,
                palette: palette
            )
        )
        .toolbar {
            workspaceToolbar
        }
        .onAppear {
            wireSaveDestinationHandler()
            if SharedSpacesFeatureGate.isActive {
                wirePendingAuthActionHandler()
                store.startSharedSpacePollingIfNeeded()
                Task {
                    await store.refreshGitHubAccountIfSignedIn()
                    if let activeFolder = store.activeFolder, activeFolder.isSharedSpace {
                        _ = store.checkStorageBookmarkStatusAndPromptIfNeeded(forFolderId: activeFolder.id)
                        await store.refreshFolderEditorAvatars(folderId: activeFolder.id)
                    }
                    if let activeNote = store.activeNote, store.sharedSpace(forNoteId: activeNote.id) != nil {
                        await store.refreshNoteLastEditedAttribution(noteId: activeNote.id)
                    }
                }
                DispatchQueue.main.async {
                    _ = store.evaluateCoachMarkIfNeeded()
                }
            }
        }
        .onChange(of: store.activeFolder?.id) { newFolderId in
            guard SharedSpacesFeatureGate.isActive, let fid = newFolderId else { return }
            if store.sharedSpace(forFolderId: fid) != nil {
                _ = store.checkStorageBookmarkStatusAndPromptIfNeeded(forFolderId: fid)
                Task { await store.refreshFolderEditorAvatars(folderId: fid) }
            }
            DispatchQueue.main.async {
                _ = store.evaluateCoachMarkIfNeeded()
            }
        }
        .onChange(of: store.activeNote?.id) { newNoteId in
            if activeVersionHistoryNoteId != nil && activeVersionHistoryNoteId != newNoteId {
                activeVersionHistoryNoteId = nil
            }
            guard SharedSpacesFeatureGate.isActive else { return }
            DispatchQueue.main.async {
                _ = store.evaluateCoachMarkIfNeeded()
            }
            guard let nid = newNoteId, store.sharedSpace(forNoteId: nid) != nil else {
                return
            }
            Task { await store.refreshNoteLastEditedAttribution(noteId: nid) }
        }
        .onChange(of: store.index.notes.count) { _ in
            guard SharedSpacesFeatureGate.isActive else { return }
            DispatchQueue.main.async {
                _ = store.evaluateCoachMarkIfNeeded()
            }
        }
        .onChange(of: store.activeSpaceErrorPresentation?.id) { _ in
            showErrorTechnicalDetails = false
            guard SharedSpacesFeatureGate.isActive else { return }
            DispatchQueue.main.async {
                _ = store.evaluateCoachMarkIfNeeded()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            store.handleLinkedProjectsAppBecameActive()
            if SharedSpacesFeatureGate.isActive {
                store.handleAppBecameActive()
                _ = store.checkClipboardForInviteLink()
            }
        }
        .onChange(of: store.lastAutoJoinedFolderId) { joinedId in
            if joinedId != nil {
                showToast(l10n[.youreInToast])
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)) { _ in
            if SharedSpacesFeatureGate.isActive {
                store.flushSharedSpacesOnBackground()
            }
        }
        .sheet(item: $activeSpaceSheet) { sheet in
            switch sheet {
            case .shareSpace(let folderId, let tab):
                ShareSpaceSheet(folderId: folderId, initialTab: tab, onShowToast: { showToast($0) })
            case .joinSpacePrompt:
                JoinSpacePromptSheet()
            case .versionHistory(let noteId):
                VersionHistorySheet(noteId: noteId, onShowToast: { showToast($0) })
            case .conflictCompare(let conflict):
                SpaceConflictCompareView(conflict: conflict, onShowToast: { showToast($0) })
            case .externalChanges(let folderId):
                ExternalChangesReviewSheet(folderId: folderId, onShowToast: { showToast($0) })
            case .suggestionReview(let folderId, let suggestion):
                SuggestionReviewView(folderId: folderId, suggestion: suggestion, onShowToast: { showToast($0) })
            case .folderSuggestions(let folderId):
                FolderSuggestionsSheet(folderId: folderId, onShowToast: { showToast($0) })
            case .copyForAI(let folderId, let noteIds):
                CopyForAISheet(folderId: folderId, noteIds: noteIds, onShowToast: { showToast($0) })
            case .promptTemplate(let prompt):
                PromptTemplateSheet(prompt: prompt, onShowToast: { showToast($0) })
            case .pickDestinationForNewNote:
                ProjectDestinationPickerSheet(
                    title: l10n[.chooseTargetFolderForNote],
                    actionTitle: l10n[.create],
                    allowsNoteTitle: true,
                    folders: store.cachedSortedFolders,
                    subdirectoriesByFolderId: store.linkedProjectSubdirectories,
                    palette: palette,
                    l10n: l10n,
                    onConfirm: { folderId, subdir, noteTitle in
                        activeSpaceSheet = nil
                        createNewNote(in: folderId, subfolderRelativePath: subdir, title: noteTitle)
                    },
                    onChooseInFinder: { noteTitle in
                        activeSpaceSheet = nil
                        runSaveNewNoteInFinderPanel(initialName: noteTitle)
                    },
                    onCancel: {
                        activeSpaceSheet = nil
                    }
                )
            case .pickDestinationForImport(let urls):
                ProjectDestinationPickerSheet(
                    title: l10n[.chooseTargetFolderForImport],
                    actionTitle: l10n[.importPrompt],
                    allowsNoteTitle: false,
                    folders: store.cachedSortedFolders,
                    subdirectoriesByFolderId: store.linkedProjectSubdirectories,
                    palette: palette,
                    l10n: l10n,
                    onConfirm: { folderId, subdir, _ in
                        activeSpaceSheet = nil
                        performImport(urls: urls, intoFolderId: folderId, subfolderRelativePath: subdir)
                    },
                    onChooseInFinder: { _ in
                        activeSpaceSheet = nil
                        runOpenFolderPanel { pickedFolder in
                            performImport(urls: urls, intoFolderId: pickedFolder.id, subfolderRelativePath: "")
                        }
                    },
                    onCancel: {
                        activeSpaceSheet = nil
                    }
                )
            }
        }
        .sheet(isPresented: $store.isSignInSheetPresented, onDismiss: {
            handleSignInSheetDismissed()
        }) {
            GitHubSignInSheet()
                .onAppear {
                    isSignInSheetVisibleInUI = true
                }
        }
        .alert(
            l10n[.syncStatusAttention],
            isPresented: Binding(
                get: { attentionAlertFolder != nil },
                set: { if !$0 { attentionAlertFolder = nil } }
            ),
            presenting: attentionAlertFolder
        ) { folder in
            Button(l10n[.retry]) {
                let fid = folder.id
                attentionAlertFolder = nil
                syncSpaceNow(folderId: fid)
            }
            Button(l10n[.manageSpace]) {
                let fid = folder.id
                attentionAlertFolder = nil
                openShareDialog(for: fid)
            }
            Button(l10n[.cancel], role: .cancel) {
                attentionAlertFolder = nil
            }
        } message: { folder in
            Text(folder.sharedSpace?.lastErrorMessage ?? l10n[.syncStatusAttention])
        }
        .alert(
            l10n[.leaveFolder],
            isPresented: Binding(
                get: { pendingLeaveFolder != nil },
                set: { if !$0 { pendingLeaveFolder = nil } }
            ),
            presenting: pendingLeaveFolder
        ) { folder in
            Button(l10n[.leaveFolderConfirmButton], role: .destructive) {
                let targetId = folder.id
                pendingLeaveFolder = nil
                Task {
                    do {
                        _ = try await store.leaveSharedFolder(folderId: targetId)
                        showToast(l10n[.leftSharedFolderToast])
                    } catch {
                        showToast(error.localizedDescription)
                    }
                }
            }
            Button(l10n[.cancel], role: .cancel) {
                pendingLeaveFolder = nil
            }
        } message: { folder in
            Text(l10n.leaveFolderConfirmMessage(folder.name))
        }
        .sheet(item: $pendingStopSharingFolder) { folder in
            StopSharingConfirmationSheet(
                folder: folder,
                palette: palette,
                onConfirm: {
                    let targetId = folder.id
                    pendingStopSharingFolder = nil
                    Task {
                        do {
                            _ = try await store.stopSharingFolder(folderId: targetId)
                            showToast(l10n[.stoppedSharingToast])
                        } catch {
                            showToast(error.localizedDescription)
                        }
                    }
                },
                onCancel: {
                    pendingStopSharingFolder = nil
                }
            )
        }
        .alert(
            l10n[.showNotesInFinderTitle],
            isPresented: $store.shouldOfferMoveNotesToFinderPrompt
        ) {
            Button(l10n[.moveAction]) {
                if store.moveMigratedFoldersToFinderHome() {
                    showToast(l10n[.movedNotesToFinderToast])
                }
            }
            Button(l10n[.notNow], role: .cancel) {
                store.dismissMoveNotesToFinderPrompt()
            }
        } message: {
            Text(l10n[.showNotesInFinderMessage])
        }
        .background {
            // §4.7: Keep ⌘⇧F as Split-mode Find in Note alias alongside ⌘F
            Button("") {
                triggerFindInNote()
            }
            .keyboardShortcut("f", modifiers: [.command, .shift])
            .frame(width: 0, height: 0)
            .opacity(0)
            .accessibilityHidden(true)
        }
        .onChange(of: defaultZoomSetting) { newValue in
            let normalized = DefaultZoom.normalized(newValue)
            if fontScale == appliedDefaultZoom {
                fontScale = normalized
            }
            appliedDefaultZoom = normalized
        }
    }

    private var baseWorkspace: some View {
        ZStack {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    if isSidebarVisible {
                        LibraryFoldersColumnView(
                            folders: store.sortedFolders,
                            folderCounts: store.folderNoteCounts,
                            totalNoteCount: store.totalNoteCount,
                            isAllView: store.index.ui.sidebarView == .all,
                            activeFolderId: store.index.activeFolderId,
                            canDeleteFolder: { store.canDeleteFolder($0) },
                            isFullScreen: isFullScreen,
                            palette: palette,
                            onSelectAllNotes: { store.selectAllNotes() },
                            onSelectFolder: { store.selectFolder($0) },
                            onRenameFolder: { id, name in _ = store.renameFolder(id, to: name) },
                            onDeleteFolder: { id in _ = store.deleteFolder(id) },
                            onMoveNoteToFolder: { noteId, folderId in _ = store.moveNote(noteId, toFolder: folderId) },
                            notesByFolderId: store.cachedSortedNotesByFolder,
                            activeNoteId: store.index.activeNoteId,
                            searchQuery: $store.searchQuery,
                            focusSearchTrigger: focusNotesSearchTrigger,
                            unreadNoteIds: allUnreadNoteIds,
                            onSelectNote: { noteId in
                                store.selectNote(noteId, preserveAllView: false)
                            },
                            onRenameNote: { id, title in _ = store.renameNote(id, to: title) },
                            onDeleteNote: { noteId in _ = store.deleteNote(noteId) },
                            onRevealNoteInFinder: { note in
                                NSWorkspace.shared.activateFileViewerSelecting([store.noteFileURL(for: note)])
                            },
                            onOpenVersionHistory: { note in
                                activeVersionHistoryNoteId = note.id
                            },
                            onCopyLinkToNote: { note in
                                copyNoteLink(note)
                            },
                            onCopyNoteForAI: { note in
                                activeSpaceSheet = .copyForAI(folderId: note.folderId, noteIds: [note.id])
                            },
                            onSendCopyMarkdown: { note in
                                sendCopyMarkdown(for: note)
                            },
                            onSendCopyPDF: { note in
                                sendCopyPDF(for: note)
                            },
                            onCompareConflict: { note in
                                if let pair = store.conflictPair(forNoteId: note.id) {
                                    activeSpaceSheet = .conflictCompare(pair)
                                }
                            },
                            syncingFolderIds: store.activeSyncingFolderIds,
                            openSuggestionCounts: store.spaceSuggestions.mapValues(\.count),
                            unreadCounts: Dictionary(uniqueKeysWithValues: store.sharedFolders.map { ($0.id, store.unreadCount(inFolderId: $0.id)) }),
                            onCreateNoteInFolder: { folderId in
                                createNewNote(in: folderId)
                            },
                            onImportMarkdownInFolder: { folderId in
                                runImportPanel(intoFolderId: folderId, subfolderRelativePath: "")
                            },
                            onShareFolderAsSpace: { folderId in
                                openShareDialog(for: folderId)
                            },
                            onManageSpace: { folderId in
                                openShareDialog(for: folderId)
                            },
                            onReviewSuggestions: { folderId in
                                let cached = store.spaceSuggestions[folderId] ?? []
                                if cached.count == 1, let single = cached.first {
                                    activeSpaceSheet = .suggestionReview(folderId: folderId, suggestion: single)
                                } else {
                                    activeSpaceSheet = .folderSuggestions(folderId: folderId)
                                }
                            },
                            onSyncSpace: { folderId in
                                syncSpaceNow(folderId: folderId)
                            },
                            onCopySpaceLink: { folderId in
                                copySpaceLink(folderId: folderId)
                            },
                            onCopySpaceForAI: { folderId in
                                activeSpaceSheet = .copyForAI(folderId: folderId, noteIds: nil)
                            },
                            onCopySpaceFolderPath: { folderId in
                                copySpaceFolderPath(folderId: folderId)
                            },
                            onPasteAIOutputInFolder: { folderId in
                                pasteAIOutputFromClipboard(inFolderId: folderId)
                            },
                            onRevealSpaceInFinder: { folderId in
                                store.revealSharedSpaceInFinder(folderId: folderId)
                            },
                            onPromptsForSpace: { folderId in
                                store.promptsForSpace(folderId: folderId)
                            },
                            onCopyPrompt: { prompt in
                                activeSpaceSheet = .promptTemplate(prompt)
                            },
                            onLeaveSharedFolder: { folderId in
                                pendingLeaveFolder = store.index.folders.first(where: { $0.id == folderId })
                            },
                            onStopSharingFolder: { folderId in
                                pendingStopSharingFolder = store.index.folders.first(where: { $0.id == folderId })
                            },
                            onJoinSpace: {
                                activeSpaceSheet = .joinSpacePrompt
                            },
                            pendingInvitations: store.myPendingInvitations,
                            onAcceptInvitation: { invitation in
                                Task {
                                    do {
                                        _ = try await store.acceptPendingInvitation(invitation)
                                        showToast(l10n[.youreInToast])
                                    } catch {
                                        showToast(error.localizedDescription)
                                    }
                                }
                            },
                            onDeclineInvitation: { invitation in
                                Task {
                                    do {
                                        try await store.declinePendingInvitation(invitation)
                                    } catch {
                                        showToast(error.localizedDescription)
                                    }
                                }
                            },
                            githubAccount: store.githubAccountSession,
                            onSignIn: {
                                store.requestSignIn()
                            },
                            onManageGitHubAccount: {
                                if let url = store.githubAccountSession?.manageAccessURL ?? URL(string: "https://github.com/settings/applications") {
                                    NSWorkspace.shared.open(url)
                                }
                            },
                            onSignOut: {
                                store.signOutGitHub()
                            },
                            linkedSubdirectoriesByFolderId: store.linkedProjectSubdirectories,
                            linkedStatusesByFolderId: store.linkedProjectStatuses,
                            onSetProjectSortOrder: { folderId, sortOrder in
                                store.setProjectSortOrder(sortOrder, for: folderId)
                            },
                            onRemoveLinkedProject: { folderId in
                                _ = store.removeLinkedProjectFromSidebar(folderId)
                            },
                            onLocateLinkedProject: { folderId in
                                if let folder = store.index.folders.first(where: { $0.id == folderId }) {
                                    runLocateFolderPanel(for: folder)
                                }
                            },
                            onShowLinkedProjectInFinder: { folderId in
                                if let folder = store.index.folders.first(where: { $0.id == folderId }),
                                   let rootURL = store.linkedProjectRootURL(for: folder) {
                                    NSWorkspace.shared.activateFileViewerSelecting([rootURL])
                                }
                            },
                            onCopyLinkedProjectPath: { folderId in
                                if let folder = store.index.folders.first(where: { $0.id == folderId }),
                                   let rootURL = store.linkedProjectRootURL(for: folder) {
                                    _ = DocumentClipboard.write(plain: rootURL.path, rtf: nil)
                                    showToast(l10n[.folderPathCopied])
                                }
                            },
                            onCreateNoteInSubfolder: { folderId, subdir in
                                createNewNote(in: folderId, subfolderRelativePath: subdir)
                            },
                            onImportMarkdownInSubfolder: { folderId, subdir in
                                runImportPanel(intoFolderId: folderId, subfolderRelativePath: subdir)
                            },
                            onMoveNoteToSubfolder: { noteId, targetFolderId, subdir in
                                _ = store.moveNoteToLinkedDestination(
                                    noteId,
                                    toFolder: targetFolderId,
                                    subfolderRelativePath: subdir
                                )
                            },
                            onAddProjectFromFinder: {
                                runOpenFolderPanel()
                            },
                            onCopyNoteContent: { note in
                                let text = store.contentForNote(id: note.id)
                                _ = DocumentClipboard.write(plain: text, rtf: nil)
                                showToast(l10n.copiedSummary(for: text))
                            },
                            onCopyNotePath: { note in
                                let path = store.noteFileURL(for: note).path
                                _ = DocumentClipboard.write(plain: path, rtf: nil)
                                showToast(l10n[.folderPathCopied])
                            },
                            onCopySubfolderPath: { folderId, subdir in
                                if let folder = store.index.folders.first(where: { $0.id == folderId }),
                                   let rootURL = store.linkedProjectRootURL(for: folder) {
                                    let subURL = rootURL.appendingPathComponent(subdir, isDirectory: true)
                                    _ = DocumentClipboard.write(plain: subURL.path, rtf: nil)
                                    showToast(l10n[.folderPathCopied])
                                }
                            },
                            onShowSubfolderInFinder: { folderId, subdir in
                                if let folder = store.index.folders.first(where: { $0.id == folderId }),
                                   let rootURL = store.linkedProjectRootURL(for: folder) {
                                    let subURL = rootURL.appendingPathComponent(subdir, isDirectory: true)
                                    NSWorkspace.shared.activateFileViewerSelecting([subURL])
                                }
                            },
                            onUnlinkSubfolder: { folderId, subdir in
                                _ = store.unlinkSubfolder(inFolderId: folderId, subfolderRelativePath: subdir)
                            },
                            onRelinkAllNotes: { folderId in
                                _ = store.relinkAllNotes(inFolderId: folderId)
                            },
                            selectedNoteIds: $selectedNoteIds,
                            suppressKeyboardShortcuts: activeSpaceSheet != nil || showCommandPalette || attentionAlertFolder != nil || store.shouldOfferMoveNotesToFinderPrompt,
                            onDeleteNotes: { noteIds in
                                _ = store.deleteNotes(noteIds)
                            },
                            onMoveNotesToFolder: { noteIds, targetFolderId in
                                _ = store.moveNotes(noteIds, toFolder: targetFolderId)
                            },
                            onMoveNotesToSubfolder: { noteIds, targetFolderId, subdir in
                                _ = store.moveNotes(noteIds, toFolder: targetFolderId, subfolderRelativePath: subdir)
                            }
                        )
                        .frame(width: sidebarColumnWidth)
                    }

                    if SharedSpacesFeatureGate.isActive && (store.pendingSpaceJoinTarget != nil || store.pendingSpaceJoinPreview != nil || store.isLoadingJoinPreview) {
                        JoinSpaceView(onShowToast: { msg in showToast(msg) })
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if store.isEmptyWorkspace {
                        WorkspaceEmptyStateView(
                            palette: palette,
                            rootDisplayPath: store.rootDisplayPath,
                            isImporting: store.importProgress != nil,
                            onAddContent: { requestNewNoteFromPicker() },
                            onImportFiles: { runImportPanel(chooseDirectories: false) },
                            onChooseFolder: { runOpenFolderPanel() },
                            onDropURLs: { handleDroppedURLs($0) }
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if SharedSpacesFeatureGate.isActive,
                              let historyNoteId = activeVersionHistoryNoteId,
                              historyNoteId == store.activeNote?.id {
                        VersionHistoryStageView(
                            noteId: historyNoteId,
                            isFullScreen: isFullScreen,
                            onShowToast: { msg in showToast(msg) },
                            onClose: { activeVersionHistoryNoteId = nil }
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        let activeFrontmatter: SpaceFrontmatterDocument? = {
                            guard SharedSpacesFeatureGate.isActive,
                                  let activeNote = store.activeNote,
                                  store.sharedSpace(forNoteId: activeNote.id) != nil else {
                                return nil
                            }
                            return SpaceFrontmatterDocument.parse(store.editorSession.activeContent)
                        }()
                        let activeLastEditedCaption: String? = {
                            guard SharedSpacesFeatureGate.isActive,
                                  let activeNote = store.activeNote,
                                  store.sharedSpace(forNoteId: activeNote.id) != nil,
                                  let info = store.lastEditedDisplayInfo(forNoteId: activeNote.id, language: l10n.language) else {
                                return nil
                            }
                            return l10n.lastEditedBy(name: info.authorName, time: info.relativeTime)
                        }()
                        let highlightedAddedLines: Set<Int> = {
                            guard SharedSpacesFeatureGate.isActive,
                                  store.isShowingChangeHighlights,
                                  let activeNote = store.activeNote else {
                                return []
                            }
                            return Set(store.changedLinesSinceLastVisit(forNoteId: activeNote.id).compactMap {
                                $0.kind == .added ? $0.newLineNumber : nil
                            })
                        }()
                        let showsEmptySharedCard = SharedSpacesFeatureGate.isActive
                            && store.activeNote == nil
                            && store.activeFolder?.isSharedSpace == true
                            && visibleNotesCount == 0
                        LibraryEditorStageView(
                            note: store.activeNote,
                            noteURL: activeNoteURL,
                            editorSession: store.editorSession,
                            layout: store.index.ui.editorLayout,
                            sidebarOpen: store.showsNotesColumn,
                            isFullScreen: isFullScreen,
                            strictMarkdownMode: store.index.ui.strictMarkdownMode,
                            syncScrollEnabled: store.index.ui.syncScrollEnabled,
                            mathAlignMode: store.index.ui.mathAlignMode,
                            fontScale: fontScale,
                            palette: palette,
                            showOutline: $showOutline,
                            showSearch: $showSearch,
                            editorHolder: editorHolder,
                            stageActions: stageActions,
                            onTextEdited: { updatedText in
                                store.updateActiveNoteContent(updatedText)
                            },
                            onCreateNote: { requestNewNoteFromPicker() },
                            onImportFiles: { runImportPanel(chooseDirectories: false) },
                            isImporting: store.importProgress != nil,
                            onSwitchToSplit: { store.setEditorLayout(.split) },
                            onShowToast: { msg in showToast(msg) },
                            onHeadingsChanged: { toc in headings = toc },
                            onGraphicPreviewActiveChanged: { active in
                                isGraphicPreviewActive = active
                            },
                            hideFrontmatterInReader: activeFrontmatter != nil,
                            frontmatterType: activeFrontmatter?.type,
                            frontmatterStatus: activeFrontmatter?.status,
                            lastEditedCaption: activeLastEditedCaption,
                            highlightedAddedLines: highlightedAddedLines,
                            showsEmptySharedFolderCard: showsEmptySharedCard,
                            onPasteAIOutput: { pasteAIOutputFromClipboard(inFolderId: store.activeFolder?.id) },
                            onInvitePeople: {
                                if let fid = store.activeFolder?.id {
                                    openInviteDialog(for: fid)
                                }
                            },
                            onOpenExamPrompt: { openExamPromptForActiveSharedFolder() },
                            onPasteImage: { data, fileExt in
                                guard let activeNote = store.activeNote else { return nil }
                                return store.savePastedImageData(data, fileExtension: fileExt, for: activeNote)
                            }
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .ignoresSafeArea(.container, edges: .top)
                .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                    WorkspaceEmptyStateView.loadDroppedFileURLs(from: providers) { urls in
                        handleDroppedURLs(urls)
                    }
                    return true
                }
            }
            .overlay(alignment: .bottom) {
                bottomOverlayBanners
                    .padding(.bottom, 16)
            }
            .overlay {
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(palette.accent, lineWidth: 2)
                        .background(palette.accentSurface.opacity(0.35))
                        .padding(6)
                        .allowsHitTesting(false)
                }
            }

            if showCommandPalette {
                CommandPaletteView(
                    items: buildCommandPaletteItems(),
                    palette: palette,
                    onDismiss: { showCommandPalette = false }
                )
            }
        }
    }

    // MARK: Banners & Overlays

    @ViewBuilder
    private var bottomOverlayBanners: some View {
        VStack(spacing: 8) {
            if SharedSpacesFeatureGate.isActive {
                sharedSpaceContextualBanners
            }

            if let progress = store.importProgress {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text(l10n.importingProgress(completed: progress.completed, total: progress.total))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.textPrimary)
                    Button(l10n[.cancel]) {
                        store.cancelImport()
                    }
                    .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 24))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(palette.glassSurfaceRaised, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(palette.borderStrong, lineWidth: 0.75)
                }
                .shadow(color: Color.black.opacity(0.18), radius: 14, y: 6)
            }

            if let undo = store.activeUndo {
                HStack(spacing: 10) {
                    Text(l10n.localizedUndoMessage(kindRawValue: undo.kind.rawValue, rawMessage: undo.message))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.textPrimary)
                    Button(l10n[.undo]) {
                        _ = store.undoLastDestructiveAction()
                    }
                    .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 24))

                    Button {
                        store.dismissUndo()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(palette.textMuted)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(l10n[.errorGotIt])
                    .help(l10n[.errorGotIt])
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(palette.glassSurfaceRaised, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(palette.borderStrong, lineWidth: 0.75)
                }
                .shadow(color: Color.black.opacity(0.18), radius: 14, y: 6)
            }

            if let toastMessage {
                Text(toastMessage)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Color.black.opacity(0.8), in: Capsule())
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
    }

    // MARK: Actions & Command Palette

    private func wireSaveDestinationHandler() {
        store.saveDestinationHandler = { note, _ in
            let panel = NSSavePanel()
            panel.allowedContentTypes = [
                UTType(filenameExtension: "md") ?? .plainText,
                UTType(filenameExtension: "markdown") ?? .plainText,
                .plainText,
            ]
            panel.canCreateDirectories = true
            let baseName = NoteTextUtilities.sanitizeFileNameComponent(note.title, fallback: "Note")
            panel.nameFieldStringValue = baseName.lowercased().hasSuffix(".md") ? baseName : "\(baseName).md"
            return panel.runModal() == .OK ? panel.url : nil
        }
    }

    private func wirePendingAuthActionHandler() {
        store.openShareDialogHandler = { folderId in
            openShareDialog(for: folderId)
        }
        store.pendingAuthActionHandler = { action in
            switch action {
            case .share(let folderId):
                presentSpaceSheet(.shareSpace(folderId: folderId, tab: .link))
            case .invite(let folderId):
                presentSpaceSheet(.shareSpace(folderId: folderId, tab: .people))
            case .join:
                break
            case .suggest(let noteId):
                if let note = store.index.notes.first(where: { $0.id == noteId }) {
                    store.selectNote(note.id, preserveAllView: false)
                    if store.hasPendingSuggestionEdits(forNoteId: noteId) {
                        showToast(l10n[.contributorEditBarText])
                    }
                }
            case .newSharedFolder:
                let created = store.createFolder(name: l10n[.space], select: true)
                presentSpaceSheet(.shareSpace(folderId: created.id, tab: .link))
            }
        }
    }

    private func presentSpaceSheet(_ sheet: ActiveSpaceSheet) {
        if isSignInSheetVisibleInUI || store.isSignInSheetPresented {
            pendingSpaceSheetAfterSignInDismiss = sheet
            return
        }
        activeSpaceSheet = sheet
    }

    private func handleSignInSheetDismissed() {
        isSignInSheetVisibleInUI = false
        if let queued = pendingSpaceSheetAfterSignInDismiss {
            pendingSpaceSheetAfterSignInDismiss = nil
            DispatchQueue.main.async {
                activeSpaceSheet = queued
            }
            return
        }
        if store.isSignedInToGitHub && store.pendingAuthAction != nil {
            Task { @MainActor in
                _ = await store.resumePendingAuthAction()
            }
        }
    }

    private func openShareDialog(for folderId: String) {
        guard store.isSignedInToGitHub else {
            store.requestSignIn(for: .share(folderId: folderId))
            return
        }
        presentSpaceSheet(.shareSpace(folderId: folderId, tab: .link))
    }

    private func openInviteDialog(for folderId: String) {
        guard store.isSignedInToGitHub else {
            store.requestSignIn(for: .invite(folderId: folderId))
            return
        }
        presentSpaceSheet(.shareSpace(folderId: folderId, tab: .people))
    }

    private func requestNewNoteFromPicker() {
        if store.cachedSortedFolders.isEmpty {
            runSaveNewNoteInFinderPanel(initialName: nil)
        } else {
            activeSpaceSheet = .pickDestinationForNewNote
        }
    }

    private func createNewNote(in folderId: String? = nil, subfolderRelativePath: String? = nil, title: String? = nil) {
        let targetFolderId = folderId ?? store.activeFolder?.id
        if let targetFolderId,
           let folder = store.index.folders.first(where: { $0.id == targetFolderId }),
           folder.isLinkedFinderProject {
            _ = store.createLinkedNote(
                inFolderId: targetFolderId,
                subfolderRelativePath: subfolderRelativePath ?? "",
                title: title,
                select: true
            )
        } else {
            _ = store.createNote(in: folderId, title: title, content: "", promptForSaveOnLeave: true)
        }
        store.setEditorLayout(.split)
        DispatchQueue.main.async {
            editorHolder.controller.focus()
        }
    }

    private func runSaveNewNoteInFinderPanel(initialName: String?) {
        let savePanel = NSSavePanel()
        savePanel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        savePanel.canCreateDirectories = true
        let trimmed = initialName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let stem = trimmed.isEmpty ? "Untitled" : NoteTextUtilities.sanitizeFileNameComponent(trimmed, fallback: "Untitled")
        savePanel.nameFieldStringValue = "\(stem).md"
        savePanel.prompt = l10n[.create]
        savePanel.begin { response in
            guard response == .OK, let url = savePanel.url else { return }
            if store.createNoteInChosenFinderURL(url) != nil {
                store.setEditorLayout(.split)
                DispatchQueue.main.async {
                    editorHolder.controller.focus()
                }
            }
        }
    }

    private func createNewSharedFolder() {
        guard store.isSignedInToGitHub else {
            store.requestSignIn(for: .newSharedFolder)
            return
        }
        let created = store.createFolder(name: l10n[.space], select: true)
        presentSpaceSheet(.shareSpace(folderId: created.id, tab: .link))
    }

    private func focusAllNotesSearch() {
        if !store.showsNotesColumn {
            runAccessibleAnimation(.easeInOut(duration: 0.18)) {
                store.setSidebarOpen(true)
            }
        }
        store.selectAllNotes()
        focusNotesSearchTrigger &+= 1
    }

    // MARK: Native Unified Tahoe Toolbar

    @ToolbarContentBuilder
    private var workspaceToolbar: some ToolbarContent {
        if isGraphicPreviewActive {
            ToolbarItem(placement: .navigation) {
                Color.clear
                    .frame(width: 1, height: 36)
            }
            .hideSharedBackgroundIfAvailable()
        } else {
            ToolbarItem(placement: .navigation) {
                if isSidebarVisible {
                    HStack(spacing: 8) {
                        Spacer(minLength: 0)
                        toggleSidebarToolbarButton(help: l10n[.hideSidebarHelp], label: l10n[.toggleSidebar])
                    }
                    .frame(width: 158, height: 36)
                } else {
                    HStack(spacing: 8) {
                        toggleSidebarToolbarButton(help: l10n[.showSidebarShortcutHelp], label: l10n[.showSidebar])
                        importToolbarButton
                        newNoteToolbarButton
                    }
                    .frame(height: 36)
                }
            }
            .hideSharedBackgroundIfAvailable()

            if isSidebarVisible {
                ToolbarItem(placement: .navigation) {
                    HStack(spacing: 8) {
                        importToolbarButton
                        newNoteToolbarButton
                    }
                    .padding(.leading, 14)
                    .frame(height: 36)
                }
                .hideSharedBackgroundIfAvailable()
            }

            if #available(macOS 26.0, *) {
                ToolbarSpacer(.flexible)
            } else {
                ToolbarItem(placement: .principal) {
                    Spacer()
                }
            }

            if let activeNote = store.activeNote {
                let activeSpace = SharedSpacesFeatureGate.isActive ? store.sharedSpace(forNoteId: activeNote.id) : nil
                ToolbarItem(placement: .primaryAction) {
                    HStack(spacing: 8) {
                        if activeSpace == nil {
                            toolbarSaveStatus
                        }

                        LibraryViewModeButton(
                            layout: store.index.ui.editorLayout,
                            palette: palette,
                            onSelectLayout: { nextLayout in
                                store.setEditorLayout(nextLayout)
                            }
                        )

                        Button {
                            runAccessibleAnimation(.easeInOut(duration: 0.18)) {
                                showOutline.toggle()
                            }
                        } label: {
                            Image(systemName: "list.bullet")
                        }
                        .buttonStyle(ClarityIconButtonStyle(palette: palette, isActive: showOutline, size: 36))
                        .help(l10n[.contentsOutlineHelp])
                        .accessibilityLabel(l10n[.toggleOutline])

                        Button {
                            showSearch.toggle()
                        } label: {
                            Image(systemName: "magnifyingglass")
                        }
                        .buttonStyle(ClarityIconButtonStyle(palette: palette, isActive: showSearch, size: 36))
                        .help(l10n[.findShortcutHelp])
                        .accessibilityLabel(l10n[.find])

                        if SharedSpacesFeatureGate.isActive, let activeNote = store.activeNote {
                            shareToolbarButton(for: activeNote)
                        }
                    }
                    .frame(height: 36)
                }
                .hideSharedBackgroundIfAvailable()
            }
        }
    }

    private func toggleSidebarToolbarButton(help: String, label: String) -> some View {
        Button {
            runAccessibleAnimation(.easeInOut(duration: 0.18)) {
                store.setSidebarOpen(!isSidebarVisible)
            }
        } label: {
            Image(systemName: "sidebar.leading")
        }
        .buttonStyle(ClarityIconButtonStyle(palette: palette, size: 36))
        .help(help)
        .accessibilityLabel(label)
    }

    private var importToolbarButton: some View {
        Button {
            runImportPanel(chooseDirectories: false)
        } label: {
            Image(systemName: "square.and.arrow.down")
        }
        .buttonStyle(ClarityIconButtonStyle(palette: palette, size: 36))
        .help(l10n[.importMdFilesShortcutHelp])
        .accessibilityLabel(l10n[.importMd])
    }

    private var newNoteToolbarButton: some View {
        Button {
            requestNewNoteFromPicker()
        } label: {
            Image(systemName: "square.and.pencil")
        }
        .buttonStyle(ClarityIconButtonStyle(palette: palette, size: 36))
        .help(l10n[.newNoteShortcutHelp])
        .accessibilityLabel(l10n[.newNote])
    }

    @ViewBuilder
    private func shareToolbarButton(for note: LibraryNote) -> some View {
        let activeSpace = store.sharedSpace(forFolderId: note.folderId)
        let folderName = store.index.folders.first(where: { $0.id == note.folderId })?.name ?? l10n[.space]

        if let space = activeSpace {
            let effectiveStatus: SharedSpaceSyncStatus = store.activeSyncingFolderIds.contains(note.folderId) ? .syncing : space.status
            SpaceUnifiedShareHubButton(
                folderName: folderName,
                status: effectiveStatus,
                errorMessage: space.lastErrorMessage,
                mode: store.interactionMode(forFolderId: note.folderId),
                canSwitchMode: store.canSwitchInteractionMode(forFolderId: note.folderId),
                isSignedIn: store.isSignedInToGitHub,
                avatars: store.recentEditorAvatars(forFolderId: note.folderId),
                collaboratorsCount: store.collaboratorsCount(forFolderId: note.folderId),
                shareURLString: "https://akifulutas.github.io/claritypad/#space=gh:\(space.owner)/\(space.repo)",
                palette: palette,
                onSyncNow: {
                    if effectiveStatus == .attention {
                        if let existing = store.errorPresentation(forFolderId: note.folderId) {
                            store.activeSpaceErrorPresentation = existing
                        } else if let errText = space.lastErrorMessage, !errText.isEmpty {
                            store.presentSpaceError(
                                SharedSpaceError.pushFailedAfterRetries(
                                    noteTitle: note.title,
                                    technicalDetails: errText
                                ),
                                forFolderId: note.folderId,
                                activeNoteTitleOverride: note.title
                            )
                        } else {
                            attentionAlertFolder = store.index.folders.first(where: { $0.id == note.folderId })
                        }
                    } else {
                        syncSpaceNow(folderId: note.folderId)
                    }
                },
                onSelectMode: { nextMode in
                    store.setInteractionMode(nextMode, forFolderId: note.folderId)
                },
                onSignInToSuggest: {
                    store.requestSignIn(for: .suggest(noteId: note.id))
                },
                onOpenShareDialog: {
                    openShareDialog(for: note.folderId)
                },
                onOpenHistory: {
                    runAccessibleAnimation(.easeInOut(duration: 0.18)) {
                        activeVersionHistoryNoteId = note.id
                    }
                },
                onCopyLink: { urlString in
                    _ = DocumentClipboard.write(plain: urlString, rtf: nil)
                    showToast(l10n[.linkCopiedWhatsAppToast])
                }
            )
            .popover(
                isPresented: Binding(
                    get: {
                        (store.activeCoachMark == .shareButton || store.activeCoachMark == .sharedFolderModeAndStatus)
                            && store.activeNote != nil
                    },
                    set: {
                        if !$0 && (store.activeCoachMark == .shareButton || store.activeCoachMark == .sharedFolderModeAndStatus) {
                            store.dismissActiveCoachMark()
                        }
                    }
                ),
                arrowEdge: .bottom
            ) {
                coachMarkPopover(
                    message: store.activeCoachMark == .sharedFolderModeAndStatus
                        ? l10n[.coachMarkSharedFolderStatus]
                        : l10n[.coachMarkShareButton],
                    identifier: store.activeCoachMark == .sharedFolderModeAndStatus
                        ? "coach-mark-shared-folder"
                        : "coach-mark-share-button"
                )
            }
        } else {
            Button {
                openShareDialog(for: note.folderId)
            } label: {
                Text(l10n[.createSpace])
                    .font(.system(size: 12.5, weight: .semibold))
            }
            .buttonStyle(
                ClarityToolbarShareButtonStyle(
                    palette: palette,
                    isShared: false
                )
            )
            .help(l10n.shareDialogTitle(for: folderName))
            .accessibilityLabel(l10n[.createSpace])
            .accessibilityIdentifier("toolbar-share-button")
            .popover(
                isPresented: Binding(
                    get: { store.activeCoachMark == .shareButton },
                    set: { if !$0 && store.activeCoachMark == .shareButton { store.dismissActiveCoachMark() } }
                ),
                arrowEdge: .bottom
            ) {
                coachMarkPopover(message: l10n[.coachMarkShareButton], identifier: "coach-mark-share-button")
            }
        }
    }

    private var notesToolbarTitle: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(store.index.ui.sidebarView == .all ? l10n[.allNotes] : store.notesHeadingTitle)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(palette.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)

            Text(l10n.notesCount(visibleNotesCount))
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(palette.textMuted)
                .lineLimit(1)
        }
        .popover(
            isPresented: Binding(
                get: {
                    store.activeCoachMark == .sharedFolderModeAndStatus
                        && store.activeNote == nil
                        && store.activeFolder?.isSharedSpace == true
                },
                set: { if !$0 && store.activeCoachMark == .sharedFolderModeAndStatus { store.dismissActiveCoachMark() } }
            ),
            arrowEdge: .bottom
        ) {
            coachMarkPopover(message: l10n[.coachMarkSharedFolderStatus], identifier: "coach-mark-shared-folder")
        }
    }

    private func coachMarkPopover(message: String, identifier: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(message)
                .font(.system(size: 12.5))
                .foregroundStyle(palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button(l10n[.errorGotIt]) {
                    store.dismissActiveCoachMark()
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 24))
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(14)
        .frame(width: 270)
        .background(palette.canvas)
        .accessibilityIdentifier(identifier)
    }

    private var toolbarSaveStatus: some View {
        LibraryToolbarSaveStatusView(editorSession: store.editorSession, palette: palette, l10n: l10n)
    }

    private func runOpenFolderPanel(onLinked: ((LibraryFolder) -> Void)? = nil) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = l10n[.openFolderPrompt]
        panel.begin { response in
            guard response == .OK, let folderURL = panel.url else { return }
            _ = SandboxAccessManager.shared.registerUserChosenFolder(folderURL)
            let bookmark = ProjectRootStore.createSecurityScopedBookmark(for: folderURL)
            let linked = store.openLinkedProject(at: folderURL, bookmarkData: bookmark, select: true)
            onLinked?(linked)
        }
    }

    private func runLocateFolderPanel(for folder: LibraryFolder) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canCreateDirectories = false
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = l10n[.locateFolder]
        if let existing = folder.linkedDirectoryPath {
            let parent = URL(fileURLWithPath: existing, isDirectory: true).deletingLastPathComponent()
            if FileManager.default.fileExists(atPath: parent.path) {
                panel.directoryURL = parent
            }
        }
        panel.begin { response in
            guard response == .OK, let folderURL = panel.url else { return }
            _ = SandboxAccessManager.shared.registerUserChosenFolder(folderURL)
            let bookmark = ProjectRootStore.createSecurityScopedBookmark(for: folderURL)
            _ = store.relinkMissingProject(folder.id, to: folderURL, bookmarkData: bookmark)
        }
    }

    private func runImportPanel(chooseDirectories: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = !chooseDirectories
        panel.canChooseDirectories = chooseDirectories
        panel.allowsMultipleSelection = true
        if !chooseDirectories {
            panel.allowedContentTypes = [
                .plainText,
                UTType(filenameExtension: "md") ?? .plainText,
                UTType(filenameExtension: "markdown") ?? .plainText,
            ]
        }
        panel.prompt = l10n[.importPrompt]
        panel.begin { response in
            guard response == .OK, !panel.urls.isEmpty else { return }
            handleDroppedURLs(panel.urls)
        }
    }

    private func runImportPanel(intoFolderId folderId: String, subfolderRelativePath: String = "") {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [
            .plainText,
            UTType(filenameExtension: "md") ?? .plainText,
            UTType(filenameExtension: "markdown") ?? .plainText,
        ]
        panel.prompt = l10n[.importPrompt]
        panel.begin { response in
            guard response == .OK, !panel.urls.isEmpty else { return }
            performImport(urls: panel.urls, intoFolderId: folderId, subfolderRelativePath: subfolderRelativePath)
        }
    }

    private func handleDroppedURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        if store.cachedSortedFolders.isEmpty {
            runOpenFolderPanel { linkedFolder in
                performImport(urls: urls, intoFolderId: linkedFolder.id, subfolderRelativePath: "")
            }
        } else {
            activeSpaceSheet = .pickDestinationForImport(urls)
        }
    }

    private func performImport(urls: [URL], intoFolderId targetId: String, subfolderRelativePath: String) {
        var remainingURLs = urls
        if SharedSpacesFeatureGate.isActive,
           store.sharedSpace(forFolderId: targetId) != nil {
            var nonSuggestionURLs: [URL] = []
            var firstSuggestion: SpaceSuggestion?
            for url in urls {
                if url.pathExtension.lowercased() == "md",
                   let importedSuggestion = store.importSuggestionFile(url: url, intoFolderId: targetId) {
                    if firstSuggestion == nil {
                        firstSuggestion = importedSuggestion
                    }
                } else {
                    nonSuggestionURLs.append(url)
                }
            }
            if let firstSuggestion {
                showToast(l10n[.suggestionFileImported])
                activeSpaceSheet = .suggestionReview(folderId: targetId, suggestion: firstSuggestion)
            }
            remainingURLs = nonSuggestionURLs
            guard !remainingURLs.isEmpty else { return }
        }

        Task {
            let folder = store.index.folders.first(where: { $0.id == targetId })
            let summary: LibraryImportSummary
            if folder?.isLinkedFinderProject == true {
                summary = await store.importURLsIntoLinkedDestination(
                    remainingURLs,
                    intoFolderId: targetId,
                    subfolderRelativePath: subfolderRelativePath,
                    selectLastImported: true
                )
            } else {
                summary = await store.importURLs(remainingURLs, intoFolderId: targetId, selectLastImported: true)
            }
            if summary.wasCancelled {
                showToast(l10n.importCancelled(importedCount: summary.importedCount))
            } else if summary.importedCount > 0 {
                showToast(l10n.importedFiles(summary.importedCount))
            } else if summary.skippedCount > 0 {
                showToast(l10n[.noSupportedMarkdownFiles])
            }
        }
    }

    private func applyZoom(_ zoom: MarkdownZoom) {
        switch zoom {
        case .bigger:
            fontScale = min(2.2, ((fontScale + 0.06) * 100).rounded() / 100)
        case .smaller:
            fontScale = max(0.6, ((fontScale - 0.06) * 100).rounded() / 100)
        case .actualSize:
            fontScale = DefaultZoom.normalized(defaultZoomSetting)
        }
    }

    private func copyCleanMarkdown() {
        guard !store.activeContent.isEmpty else { return }
        let prepared = MarkdownPreprocessor.prepare(
            store.activeContent,
            strictMarkdownMode: store.index.ui.strictMarkdownMode
        )
        _ = DocumentClipboard.write(plain: prepared.markdown, rtf: nil)
        showToast(l10n.copiedSummary(for: prepared.markdown))
    }

    private func exportPDF() {
        guard !store.activeContent.isEmpty else { return }
        store.flushPendingSaves()
        let prepared = MarkdownPreprocessor.prepare(
            store.activeContent,
            strictMarkdownMode: store.index.ui.strictMarkdownMode
        )
        let title = store.activeNote?.title ?? "document"
        PDFExportManager.exportToPDF(documentText: prepared.markdown, suggestedName: title, documentURL: activeNoteURL)
    }

    private func exportLaTeX() {
        guard !store.activeContent.isEmpty else { return }
        store.flushPendingSaves()
        let title = store.activeNote?.title ?? l10n[.untitled]
        let tex = LaTeXExporter.exportDocument(markdown: store.activeContent, title: title)

        let savePanel = NSSavePanel()
        savePanel.allowedContentTypes = [UTType(filenameExtension: "tex") ?? .plainText]
        let safeStem = NoteTextUtilities.sanitizeFileNameComponent(title, fallback: "document")
        savePanel.nameFieldStringValue = "\(safeStem).tex"
        savePanel.title = l10n[.exportAsLaTeXTitle]
        savePanel.begin { response in
            guard response == .OK, let url = savePanel.url else { return }
            do {
                try tex.write(to: url, atomically: true, encoding: .utf8)
                showToast(l10n.exportedFile(url.lastPathComponent))
            } catch {
                showToast(l10n.exportFailed(error.localizedDescription))
            }
        }
    }

    private func runAccessibleAnimation(_ animation: Animation?, _ body: () -> Void) {
        if reduceMotion {
            body()
        } else {
            withAnimation(animation, body)
        }
    }

    private func showToast(_ text: String) {
        toastDismissTask?.cancel()
        runAccessibleAnimation(.easeInOut(duration: 0.15)) {
            toastMessage = text
        }
        toastDismissTask = Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard !Task.isCancelled else { return }
            runAccessibleAnimation(.easeInOut(duration: 0.15)) {
                toastMessage = nil
            }
        }
    }

    private func buildCommandPaletteItems() -> [CommandPaletteItem] {
        var items: [CommandPaletteItem] = [
            CommandPaletteItem(
                id: "cmd-new-note", title: l10n[.newNote], subtitle: l10n[.cmdNewNoteSubtitle],
                shortcut: "⌘N", icon: "square.and.pencil", section: .commands,
                perform: { requestNewNoteFromPicker() }
            ),
            CommandPaletteItem(
                id: "cmd-new-folder", title: l10n[.openFolderMenu], subtitle: l10n[.addProjectHelp],
                shortcut: "⇧⌘N", icon: "folder.badge.plus", section: .commands,
                perform: { runOpenFolderPanel() }
            ),
            CommandPaletteItem(
                id: "cmd-import", title: l10n[.cmdImportMarkdownTitle], subtitle: l10n[.cmdImportMarkdownSubtitle],
                shortcut: "⇧⌘I", icon: "square.and.arrow.down", section: .commands,
                perform: { runImportPanel(chooseDirectories: false) }
            ),
            CommandPaletteItem(
                id: "cmd-layout-reader", title: l10n[.cmdSwitchReaderTitle], subtitle: l10n[.cmdSwitchReaderSubtitle],
                shortcut: "⇧⌘R", icon: "doc.plaintext", section: .commands,
                perform: { store.setEditorLayout(.readerOnly) }
            ),
            CommandPaletteItem(
                id: "cmd-layout-split", title: l10n[.cmdSwitchSplitTitle], subtitle: l10n[.cmdSwitchSplitSubtitle],
                shortcut: nil, icon: "rectangle.split.2x1", section: .commands,
                perform: { store.setEditorLayout(.split) }
            ),
            CommandPaletteItem(
                id: "cmd-toggle-sidebar", title: l10n[.cmdToggleSidebarTitle], subtitle: l10n[.cmdToggleSidebarSubtitle],
                shortcut: "⌘\\", icon: "sidebar.leading", section: .commands,
                perform: { store.toggleSidebar() }
            ),
            CommandPaletteItem(
                id: "cmd-toggle-outline", title: l10n[.cmdToggleOutlineTitle], subtitle: l10n[.cmdToggleOutlineSubtitle],
                shortcut: "⇧⌘O", icon: "list.bullet", section: .commands,
                perform: { showOutline.toggle() }
            ),
            CommandPaletteItem(
                id: "cmd-toggle-sync-scroll",
                title: store.index.ui.syncScrollEnabled ? l10n[.cmdDisableSyncScroll] : l10n[.cmdEnableSyncScroll],
                subtitle: l10n[.cmdSyncScrollSubtitle],
                shortcut: nil, icon: "arrow.up.arrow.down", section: .commands,
                perform: { store.toggleSyncScroll() }
            ),
            CommandPaletteItem(
                id: "cmd-choose-root", title: l10n[.cmdChooseLibraryFolder], subtitle: store.rootDisplayPath,
                shortcut: nil, icon: "folder.fill", section: .commands,
                perform: { _ = store.chooseLocalRootFolder() }
            ),
            CommandPaletteItem(
                id: "cmd-export-pdf", title: l10n[.cmdExportPDF], subtitle: l10n[.cmdExportPDFSubtitle],
                shortcut: nil, icon: "doc.richtext", section: .commands,
                perform: { exportPDF() }
            ),
            CommandPaletteItem(
                id: "cmd-export-tex", title: l10n[.cmdExportLaTeX], subtitle: l10n[.cmdExportLaTeXSubtitle],
                shortcut: nil, icon: "doc.text", section: .commands,
                perform: { exportLaTeX() }
            ),
            CommandPaletteItem(
                id: "cmd-copy-clean", title: l10n[.cmdCopyCleanMarkdown], subtitle: l10n[.cmdCopyCleanMarkdownSubtitle],
                shortcut: nil, icon: "doc.on.doc", section: .commands,
                perform: { copyCleanMarkdown() }
            ),
        ]

        if SharedSpacesFeatureGate.isActive {
            items.append(CommandPaletteItem(
                id: "cmd-space-new-shared-folder",
                title: l10n[.newSharedFolder],
                subtitle: l10n[.space],
                shortcut: nil,
                icon: "folder.badge.person.crop",
                section: .commands,
                perform: { createNewSharedFolder() }
            ))

            items.append(CommandPaletteItem(
                id: "cmd-space-join",
                title: l10n[.joinASpace],
                subtitle: l10n[.joinSpacePlaceholder],
                shortcut: nil,
                icon: "person.2",
                section: .commands,
                perform: { activeSpaceSheet = .joinSpacePrompt }
            ))

            items.append(CommandPaletteItem(
                id: "cmd-space-paste-ai",
                title: l10n[.pasteAIOutputAsNote],
                subtitle: l10n[.copyForAISubtitle],
                shortcut: nil,
                icon: "doc.on.clipboard",
                section: .commands,
                perform: { pasteAIOutputFromClipboard() }
            ))

            items.append(CommandPaletteItem(
                id: "cmd-space-getting-started",
                title: l10n[.menuGettingStartedSharedFolders],
                subtitle: l10n[.space],
                shortcut: nil,
                icon: "book",
                section: .commands,
                perform: { _ = store.openGettingStartedGuide(language: l10n.language) }
            ))

            if let activeFolder = store.activeFolder {
                if let space = activeFolder.sharedSpace {
                    items.append(contentsOf: [
                        CommandPaletteItem(
                            id: "cmd-space-manage",
                            title: l10n[.manageSpace],
                            subtitle: space.fullName,
                            shortcut: nil,
                            icon: "person.2",
                            section: .commands,
                            perform: { openShareDialog(for: activeFolder.id) }
                        ),
                        CommandPaletteItem(
                            id: "cmd-space-sync",
                            title: l10n[.syncNow],
                            subtitle: activeFolder.name,
                            shortcut: nil,
                            icon: "arrow.triangle.2.circlepath",
                            section: .commands,
                            perform: { syncSpaceNow(folderId: activeFolder.id) }
                        ),
                        CommandPaletteItem(
                            id: "cmd-space-copy-ai",
                            title: l10n[.copyForAI],
                            subtitle: activeFolder.name,
                            shortcut: nil,
                            icon: "sparkles",
                            section: .commands,
                            perform: { activeSpaceSheet = .copyForAI(folderId: activeFolder.id, noteIds: nil) }
                        ),
                        CommandPaletteItem(
                            id: "cmd-space-copy-path",
                            title: l10n[.copyFolderPath],
                            subtitle: activeFolder.name,
                            shortcut: nil,
                            icon: "folder",
                            section: .commands,
                            perform: { copySpaceFolderPath(folderId: activeFolder.id) }
                        ),
                        CommandPaletteItem(
                            id: "cmd-space-leave-or-stop",
                            title: space.role == .owner ? l10n[.stopSharing] : l10n[.leaveFolder],
                            subtitle: activeFolder.name,
                            shortcut: nil,
                            icon: "person.2.slash",
                            section: .commands,
                            perform: {
                                if space.role == .owner {
                                    pendingStopSharingFolder = activeFolder
                                } else {
                                    pendingLeaveFolder = activeFolder
                                }
                            }
                        ),
                    ])
                } else {
                    items.append(CommandPaletteItem(
                        id: "cmd-space-share",
                        title: l10n[.shareAsSpace],
                        subtitle: activeFolder.name,
                        shortcut: nil,
                        icon: "person.2",
                        section: .commands,
                        perform: { openShareDialog(for: activeFolder.id) }
                    ))
                }
            }

            if let activeNote = store.activeNote, store.sharedSpace(forNoteId: activeNote.id) != nil {
                items.append(contentsOf: [
                    CommandPaletteItem(
                        id: "cmd-space-history",
                        title: l10n[.versionHistory],
                        subtitle: activeNote.title,
                        shortcut: "⌥⇧⌘H",
                        icon: "clock.arrow.circlepath",
                        section: .commands,
                        perform: { activeVersionHistoryNoteId = activeNote.id }
                    ),
                    CommandPaletteItem(
                        id: "cmd-space-copy-note-link",
                        title: l10n[.copyLinkToNote],
                        subtitle: activeNote.title,
                        shortcut: nil,
                        icon: "link",
                        section: .commands,
                        perform: { copyNoteLink(activeNote) }
                    ),
                    CommandPaletteItem(
                        id: "cmd-space-export-suggestion",
                        title: l10n[.exportSuggestionFile],
                        subtitle: activeNote.title,
                        shortcut: nil,
                        icon: "square.and.arrow.up",
                        section: .commands,
                        perform: { exportSuggestionFile(for: activeNote) }
                    ),
                ])
            }
        }

        if store.activeNote != nil {
            items.append(contentsOf: [
                CommandPaletteItem(
                    id: "tpl-aligned", title: l10n[.tplAlignedEquations], subtitle: "$$ \\begin{aligned} ... \\end{aligned} $$",
                    shortcut: nil, icon: "function", section: .latex,
                    perform: {
                        stageActions.insertSnippet?("$$\n\\begin{aligned}\n  a &= b + c \\\\\n  x &= y\n\\end{aligned}\n$$\n", 0)
                    }
                ),
                CommandPaletteItem(
                    id: "tpl-cases", title: l10n[.tplPiecewiseCases], subtitle: "$$ f(x) = \\begin{cases} ... \\end{cases} $$",
                    shortcut: nil, icon: "curlybraces", section: .latex,
                    perform: {
                        stageActions.insertSnippet?("$$\nf(x) = \\begin{cases}\n  x & x \\geq 0 \\\\\n  -x & x < 0\n\\end{cases}\n$$\n", 0)
                    }
                ),
                CommandPaletteItem(
                    id: "tpl-matrix", title: l10n[.tplMatrix2x2], subtitle: "$$ \\begin{pmatrix} ... \\end{pmatrix} $$",
                    shortcut: nil, icon: "square.grid.2x2", section: .latex,
                    perform: {
                        stageActions.insertSnippet?("$$\nA = \\begin{pmatrix}\n  a & b \\\\\n  c & d\n\\end{pmatrix}\n$$\n", 0)
                    }
                ),
                CommandPaletteItem(
                    id: "tpl-think", title: l10n[.tplThinkCard], subtitle: l10n[.tplThinkCardSubtitle],
                    shortcut: nil, icon: "brain.head.profile", section: .latex,
                    perform: {
                        stageActions.insertSnippet?("<think>\n\n</think>\n", 10)
                    }
                ),
                CommandPaletteItem(
                    id: "tpl-table", title: l10n[.tplMarkdownTable], subtitle: l10n[.tplMarkdownTableSubtitle],
                    shortcut: nil, icon: "tablecells", section: .latex,
                    perform: {
                        stageActions.insertSnippet?("| Column A | Column B |\n| --- | --- |\n| Value 1 | Value 2 |\n", 0)
                    }
                ),
            ])
        }

        for heading in headings {
            items.append(CommandPaletteItem(
                id: "hd_\(heading.id)",
                title: heading.title,
                subtitle: l10n.headingSubtitle(level: heading.level, line: heading.sourceLine + 1),
                shortcut: nil,
                icon: "number",
                section: .headings,
                perform: {
                    stageActions.jumpToHeading?(heading.id, heading.sourceLine)
                }
            ))
        }

        let folderNames = Dictionary(uniqueKeysWithValues: store.index.folders.map { ($0.id, $0.name) })
        for note in store.index.notes.prefix(100) {
            items.append(CommandPaletteItem(
                id: "nte_\(note.id)",
                title: note.title,
                subtitle: folderNames[note.folderId],
                shortcut: nil,
                icon: "doc.text",
                section: .notes,
                perform: {
                    store.selectNote(note.id, preserveAllView: false)
                }
            ))
        }

        return items
    }

    // MARK: Shared Spaces Contextual Banners & Actions

    @ViewBuilder
    private var sharedSpaceContextualBanners: some View {
        // -0.5 Actionable plain-language Shared Folder error banner (§8)
        if let errPresentation = store.activeSpaceErrorPresentation {
            SpaceErrorPresentationBanner(
                presentation: errPresentation,
                palette: palette,
                showDetails: $showErrorTechnicalDetails,
                onPerformAction: {
                    Task {
                        await store.performSpaceErrorAction(errPresentation)
                        if errPresentation.primaryAction == .copyLink {
                            showToast(l10n[.linkCopiedWhatsAppToast])
                        }
                    }
                },
                onDismiss: {
                    store.dismissSpaceErrorPresentation(forFolderId: errPresentation.folderId)
                }
            )
        }

        // 0. Window-focus clipboard invite prompt (§4.2)
        if let clipboardTarget = store.detectedClipboardInviteTarget {
            let folderLabel = store.index.folders.first(where: {
                $0.sharedSpace?.owner.caseInsensitiveCompare(clipboardTarget.owner) == .orderedSame
                    && $0.sharedSpace?.repo.caseInsensitiveCompare(clipboardTarget.repo) == .orderedSame
            })?.name ?? clipboardTarget.repo

            HStack(spacing: 10) {
                Image(systemName: "link.badge.plus")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.folderBlue)

                Text(l10n.openClipboardInvitePrompt(folderLabel))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)

                Button(l10n[.joinSpaceInspect]) {
                    store.acceptClipboardInviteBanner()
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 24))

                Button {
                    store.dismissClipboardInviteBanner()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(palette.textMuted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(l10n[.closePreview])
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(palette.glassSurfaceRaised, in: Capsule())
            .overlay {
                Capsule().strokeBorder(palette.accentBorder, lineWidth: 0.75)
            }
            .shadow(color: Color.black.opacity(0.18), radius: 14, y: 6)
        }

        // 1. External changes banner (§6.5)
        if let activeFolder = store.activeFolder {
            let extChanges = store.externalChanges(forFolderId: activeFolder.id)
            if !extChanges.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.triangle.2.circlepath.doc.on.clipboard")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.folderBlue)

                    Text(l10n.externalChangesBanner(extChanges.count))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.textPrimary)

                    Button(l10n[.reviewAndSend]) {
                        activeSpaceSheet = .externalChanges(folderId: activeFolder.id)
                    }
                    .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 24))

                    Button {
                        store.dismissExternalChanges(folderId: activeFolder.id)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(palette.textMuted)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(l10n[.errorGotIt])
                    .help(l10n[.errorGotIt])
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(palette.glassSurfaceRaised, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(palette.borderStrong, lineWidth: 0.75)
                }
                .shadow(color: Color.black.opacity(0.18), radius: 14, y: 6)
            }
        }

        // 1.5 Changed since last visit banner (§5.5)
        if let activeFolder = store.activeFolder, activeFolder.isSharedSpace {
            let changedIds = store.changedSinceLastVisitNoteIds(inFolderId: activeFolder.id)
            if !changedIds.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.folderBlue)

                    Text(l10n.notesChangedSinceLastVisit(changedIds.count))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)

                    Button(store.isShowingChangeHighlights ? l10n[.hideChanges] : l10n[.showChanges]) {
                        store.toggleShowChanges()
                    }
                    .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: !store.isShowingChangeHighlights, height: 24))

                    Button {
                        store.dismissChangedSinceLastVisitBanner(forFolderId: activeFolder.id)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(palette.textMuted)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(l10n[.closePreview])
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(palette.glassSurfaceRaised, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(palette.accentBorder, lineWidth: 0.75)
                }
                .shadow(color: Color.black.opacity(0.18), radius: 14, y: 6)
            }
        }

        // 1.8 Suggestions waiting banner (§5.6)
        if let activeFolder = store.activeFolder,
           let space = activeFolder.sharedSpace,
           space.role.canAcceptSuggestions {
            let openSuggestions = store.spaceSuggestions[activeFolder.id] ?? []
            if !openSuggestions.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "tray.full.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.folderBlue)

                    Text(l10n.suggestionsWaitingBanner(openSuggestions.count))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.textPrimary)

                    Button(l10n[.reviewSuggestion]) {
                        if let first = openSuggestions.first {
                            activeSpaceSheet = .suggestionReview(folderId: activeFolder.id, suggestion: first)
                        } else {
                            activeSpaceSheet = .folderSuggestions(folderId: activeFolder.id)
                        }
                    }
                    .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 24))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(palette.glassSurfaceRaised, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(palette.borderStrong, lineWidth: 0.75)
                }
                .shadow(color: Color.black.opacity(0.18), radius: 14, y: 6)
            }
        }

        // 2. Conflict compare banner (§5.7)
        if let activeNote = store.activeNote,
           let pair = store.conflictPair(forNoteId: activeNote.id) {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.orange)

                Text(
                    pair.remoteAuthorName.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
                        .map { l10n.bothVersionsKept(by: $0) }
                        ?? l10n[.twoVersionsCompare]
                )
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)

                Button(l10n[.reviewSuggestion]) {
                    activeSpaceSheet = .conflictCompare(pair)
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 24))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(palette.glassSurfaceRaised, in: Capsule())
            .overlay {
                Capsule().strokeBorder(Color.orange.opacity(0.45), lineWidth: 0.85)
            }
            .shadow(color: Color.black.opacity(0.18), radius: 14, y: 6)
        }

        // 3. Contributor / Editor-Suggesting non-blocking suggestion bar (§5.6)
        if let activeNote = store.activeNote,
           let space = store.sharedSpace(forNoteId: activeNote.id),
           (space.role.canSuggestChanges || store.interactionMode(forFolderId: activeNote.folderId) == .suggesting),
           store.hasPendingSuggestionEdits(forNoteId: activeNote.id) {
            HStack(spacing: 10) {
                Image(systemName: "text.badge.plus")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.folderBlue)

                Text(l10n[.contributorEditBarText])
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)

                TextField(l10n[.suggestionMessagePlaceholder], text: $contributorSuggestionMessage)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                    .frame(width: 180)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(palette.glassInput, in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(palette.border, lineWidth: 0.6)
                    }

                Button {
                    submitContributorSuggestion(for: activeNote)
                } label: {
                    HStack(spacing: 4) {
                        if isSendingSuggestion { ProgressView().controlSize(.mini) }
                        Text(l10n[.sendSuggestion])
                    }
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 24))
                .disabled(isSendingSuggestion)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(palette.glassSurfaceRaised, in: Capsule())
            .overlay {
                Capsule().strokeBorder(palette.borderStrong, lineWidth: 0.75)
            }
            .shadow(color: Color.black.opacity(0.18), radius: 14, y: 6)
        }

        // 4. Reader local-only edit hint (Phase 3)
        if let activeNote = store.activeNote,
           let space = store.sharedSpace(forNoteId: activeNote.id),
           space.role == .reader,
           activeNote.remote?.localOnlyEdit == true {
            HStack(spacing: 10) {
                Image(systemName: "eye")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.textSecondary)

                Text(l10n[.readerLocalOnlyBarText])
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)

                if !store.isSignedInToGitHub && space.visibility == .public {
                    Button(l10n[.signIn]) {
                        store.requestSignIn(for: .suggest(noteId: activeNote.id))
                    }
                    .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 24))
                    .help(l10n[.signInToSuggest])
                }

                Button(l10n[.exportSuggestionFile]) {
                    exportSuggestionFile(for: activeNote)
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: store.isSignedInToGitHub || space.visibility != .public, height: 24))

                Button(l10n[.saveAsOwnNote]) {
                    saveReaderNoteAsOwnNote(activeNote)
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 24))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(palette.glassSurfaceRaised, in: Capsule())
            .overlay {
                Capsule().strokeBorder(palette.borderStrong, lineWidth: 0.75)
            }
            .shadow(color: Color.black.opacity(0.18), radius: 14, y: 6)
        }
    }

    private func syncSpaceNow(folderId: String) {
        Task {
            do {
                try await store.syncSpace(folderId: folderId)
                showToast(l10n[.spaceSynced])
            } catch {
                store.presentSpaceError(error, forFolderId: folderId)
            }
        }
    }

    private func openExamPromptForActiveSharedFolder() {
        guard let folder = store.activeFolder else { return }
        let prompts = store.promptsForSpace(folderId: folder.id)
        let target = prompts.first(where: {
            $0.id == SpacePromptKind.convertSourceToMd.rawValue
                || $0.path.lowercased().contains("convert-source-to-md")
                || $0.name.lowercased().contains("convert-source-to-md")
        }) ?? prompts.first ?? SpacePromptTemplate(
            id: SpacePromptKind.convertSourceToMd.rawValue,
            name: SpacePromptKind.convertSourceToMd.displayName(language: l10n.language),
            path: SpacePromptKind.convertSourceToMd.filePath,
            content: SpaceTemplates.promptMarkdown(
                kind: .convertSourceToMd,
                spaceName: folder.name,
                language: l10n.language
            )
        )
        activeSpaceSheet = .promptTemplate(target)
    }

    private func copySpaceLink(folderId: String) {
        guard let space = store.sharedSpace(forFolderId: folderId) else { return }
        store.noteSelfCopiedInviteText(space.webShareURLString)
        _ = DocumentClipboard.write(plain: space.webShareURLString, rtf: nil)
        showToast(l10n[.linkCopiedWhatsAppToast])
    }

    private func copyNoteLink(_ note: LibraryNote) {
        guard let space = store.sharedSpace(forNoteId: note.id),
              let path = note.remote?.path else { return }
        let link = space.noteWebShareURLString(for: path)
        store.noteSelfCopiedInviteText(link)
        _ = DocumentClipboard.write(plain: link, rtf: nil)
        showToast(l10n[.linkCopied])
    }

    private func copySpaceFolderPath(folderId: String) {
        guard let dir = store.materializeSpaceToDisk(folderId: folderId, promptIfNeeded: true) else { return }
        _ = DocumentClipboard.write(plain: dir.path, rtf: nil)
        showToast(l10n[.folderPathCopied])
    }

    private func exportSuggestionFile(for note: LibraryNote) {
        store.flushPendingSaves()
        guard let payload = store.exportSuggestionFile(forNoteId: note.id, message: contributorSuggestionMessage) else {
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = payload.filename
        panel.title = l10n[.exportSuggestionFile]
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try payload.content.write(to: url, atomically: true, encoding: .utf8)
                showToast(l10n.exportedFile(url.lastPathComponent))
            } catch {
                showToast(l10n.exportFailed(error.localizedDescription))
            }
        }
    }

    private func submitContributorSuggestion(for note: LibraryNote) {
        guard !isSendingSuggestion else { return }
        isSendingSuggestion = true
        let message = contributorSuggestionMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            do {
                _ = try await store.submitSuggestion(forNoteId: note.id, message: message)
                contributorSuggestionMessage = ""
                isSendingSuggestion = false
                if let owner = store.sharedSpace(forNoteId: note.id)?.owner {
                    showToast(l10n.suggestionSentTo("@\(owner)"))
                } else {
                    showToast(l10n[.suggestionSent])
                }
            } catch {
                isSendingSuggestion = false
                store.presentSpaceError(error, forFolderId: note.folderId, activeNoteTitleOverride: note.title)
            }
        }
    }

    private func saveReaderNoteAsOwnNote(_ note: LibraryNote) {
        let localTargetId = store.localFolders.first?.id
        let content = store.index.activeNoteId == note.id
            ? store.activeContent
            : store.parsedFrontmatter(forNoteId: note.id).serializeLossless()
        let created = store.createNote(
            in: localTargetId,
            title: note.title,
            content: content,
            kind: .markdownFile,
            titleManual: true,
            select: true
        )
        showToast(l10n.pastedAIOutputCreated(created.title))
    }

    private func sendCopyMarkdown(for note: LibraryNote) {
        store.flushPendingSaves()
        let content = store.index.activeNoteId == note.id
            ? store.activeContent
            : store.parsedFrontmatter(forNoteId: note.id).serializeLossless()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        let safeStem = NoteTextUtilities.sanitizeFileNameComponent(note.title, fallback: "note")
        panel.nameFieldStringValue = "\(safeStem).md"
        panel.title = l10n[.sendCopy]
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try content.write(to: url, atomically: true, encoding: .utf8)
                showToast(l10n.exportedFile(url.lastPathComponent))
            } catch {
                showToast(l10n.exportFailed(error.localizedDescription))
            }
        }
    }

    private func sendCopyPDF(for note: LibraryNote) {
        store.flushPendingSaves()
        let content = store.index.activeNoteId == note.id
            ? store.activeContent
            : store.contentForNote(id: note.id)
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            showToast(l10n[.emptyNote])
            return
        }
        let prepared = MarkdownPreprocessor.prepare(
            content,
            strictMarkdownMode: store.index.ui.strictMarkdownMode
        )
        let documentText = prepared.markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? content
            : prepared.markdown
        let safeStem = NoteTextUtilities.sanitizeFileNameComponent(note.title, fallback: "document")
        PDFExportManager.exportToPDF(
            documentText: documentText,
            suggestedName: safeStem,
            documentURL: store.noteFileURL(for: note)
        )
    }

    private func pasteAIOutputFromClipboard(inFolderId folderId: String? = nil) {
        guard let raw = NSPasteboard.general.string(forType: .string),
              !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            showToast(l10n[.clipboardEmpty])
            return
        }
        let created = store.pasteAIOutputAsNote(raw, inFolderId: folderId ?? store.activeTargetFolderId())
        showToast(l10n.pastedAIOutputCreated(created.title))
    }
}

private struct SaveLibraryDraftActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

extension FocusedValues {
    var saveLibraryDraftAction: (() -> Void)? {
        get { self[SaveLibraryDraftActionKey.self] }
        set { self[SaveLibraryDraftActionKey.self] = newValue }
    }
}

private extension ToolbarContent {
    @ToolbarContentBuilder
    func hideSharedBackgroundIfAvailable() -> some ToolbarContent {
        if #available(macOS 26.0, *) {
            self.sharedBackgroundVisibility(.hidden)
        } else {
            self
        }
    }
}

/// Ensures the Library window stays an independent workspace (`tabbingMode = .disallowed`)
/// while Finder `.md` documents continue tabbing among themselves via `WindowTabbing`.
private struct LibraryWindowConfigurator: NSViewRepresentable {
    @Binding var isFullScreen: Bool
    let palette: ClarityGlassPalette

    func makeCoordinator() -> Coordinator {
        Coordinator(isFullScreen: $isFullScreen)
    }

    func makeNSView(context: Context) -> WindowObserverView {
        let view = WindowObserverView()
        context.coordinator.isDark = palette.isDark
        view.onWindowAttached = { [weak coordinator = context.coordinator] window in
            coordinator?.configure(window: window)
        }
        DispatchQueue.main.async { [weak view, weak coordinator = context.coordinator] in
            guard let window = view?.window else { return }
            coordinator?.configure(window: window)
        }
        return view
    }

    func updateNSView(_ nsView: WindowObserverView, context: Context) {
        context.coordinator.isDark = palette.isDark
        if let window = nsView.window {
            context.coordinator.ensureUnifiedToolbarStyle(on: window)
            context.coordinator.applyBackgroundColor(to: window)
        }
    }

    final class WindowObserverView: NSView {
        var onWindowAttached: ((NSWindow) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window {
                onWindowAttached?(window)
            }
        }
    }

    final class Coordinator {
        @Binding var isFullScreen: Bool
        var isDark: Bool = false
        private var appliedIsDark: Bool?
        private var observers: [NSObjectProtocol] = []
        private weak var observedWindow: NSWindow?

        init(isFullScreen: Binding<Bool>) {
            _isFullScreen = isFullScreen
        }

        deinit {
            observers.forEach { NotificationCenter.default.removeObserver($0) }
        }

        func configure(window: NSWindow) {
            window.tabbingMode = .disallowed
            window.isRestorable = true
            window.styleMask.insert(.fullSizeContentView)
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            ensureUnifiedToolbarStyle(on: window)
            applyBackgroundColor(to: window)
            attach(to: window)
        }

        func ensureUnifiedToolbarStyle(on window: NSWindow) {
            if window.toolbar != nil && window.toolbarStyle != .unified {
                window.toolbarStyle = .unified
            }
        }

        func applyBackgroundColor(to window: NSWindow) {
            guard appliedIsDark != isDark else { return }
            appliedIsDark = isDark
            window.backgroundColor = isDark ? NSColor(red: 0.118, green: 0.118, blue: 0.125, alpha: 1) : NSColor.white
        }

        func attach(to window: NSWindow) {
            guard observedWindow !== window else { return }
            observedWindow = window
            observers.forEach { NotificationCenter.default.removeObserver($0) }
            observers.removeAll()
            let nowFull = window.styleMask.contains(.fullScreen)
            if isFullScreen != nowFull {
                DispatchQueue.main.async { [weak self] in
                    self?.isFullScreen = nowFull
                }
            }
            let nc = NotificationCenter.default
            observers.append(nc.addObserver(forName: NSWindow.didEnterFullScreenNotification, object: window, queue: .main) { [weak self] _ in
                self?.isFullScreen = true
            })
            observers.append(nc.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { [weak self, weak window] _ in
                self?.isFullScreen = false
                if let window {
                    self?.ensureUnifiedToolbarStyle(on: window)
                }
            })
        }
    }
}

/// §5.9 Owner Stop Sharing confirmation sheet — makes folder private and removes collaborators/invitations,
/// never deleting notes from GitHub or from this device.
private struct StopSharingConfirmationSheet: View {
    let folder: LibraryFolder
    let palette: ClarityGlassPalette
    let onConfirm: () -> Void
    let onCancel: () -> Void

    @ObservedObject private var l10n = ClarityL10n.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "person.2.slash")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(palette.destructive)
                Text(l10n[.stopSharing])
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                Spacer()
            }

            Text(l10n.stopSharingConfirmMessage(folder.name))
                .font(.system(size: 12.5))
                .foregroundStyle(palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            if let settingsURL = folder.sharedSpace?.githubSettingsURL {
                Button {
                    NSWorkspace.shared.open(settingsURL)
                } label: {
                    Label(l10n[.stopSharingDeleteHint], systemImage: "arrow.up.right.square")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.plain)
                .foregroundStyle(palette.accentText)
            }

            Divider().overlay(palette.border)

            HStack {
                Button(l10n[.cancel], action: onCancel)
                    .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 28))

                Spacer()

                Button(action: onConfirm) {
                    Text(l10n[.stopSharingConfirmButton])
                        .foregroundStyle(palette.destructive)
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 28))
            }
        }
        .padding(20)
        .frame(width: 440)
        .background(palette.canvas)
    }
}

/// §8 Actionable plain-language shared folder error card with primary recovery CTA,
/// optional collapsible technical details, and single-click dismiss.
private struct SpaceErrorPresentationBanner: View {
    let presentation: SpaceErrorPresentation
    let palette: ClarityGlassPalette
    @Binding var showDetails: Bool
    let onPerformAction: () -> Void
    let onDismiss: () -> Void

    @ObservedObject private var l10n = ClarityL10n.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var accessibleProminentFill: Color {
        palette.isDark
            ? Color(red: 0.145, green: 0.388, blue: 0.922)
            : Color(red: 0.114, green: 0.392, blue: 0.847)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.destructive)
                    .padding(.top, 2)
                    .accessibilityHidden(true)

                Text(presentation.message)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if let actionTitle = presentation.primaryActionTitle {
                    Button(actionTitle, action: onPerformAction)
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .frame(minHeight: 24)
                        .background(accessibleProminentFill, in: Capsule())
                        .accessibilityIdentifier("space-error-primary-action")
                }

                if presentation.technicalDetails != nil {
                    Button(showDetails ? l10n[.errorActionHideDetails] : l10n[.errorActionShowDetails]) {
                        if reduceMotion {
                            showDetails.toggle()
                        } else {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                showDetails.toggle()
                            }
                        }
                    }
                    .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 24))
                    .accessibilityIdentifier("space-error-toggle-details")
                }

                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(palette.textMuted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(l10n[.errorGotIt])
                .help(l10n[.errorGotIt])
                .accessibilityIdentifier("space-error-dismiss")
            }

            if showDetails, let details = presentation.technicalDetails, !details.isEmpty {
                ScrollView {
                    Text(details)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(palette.textSecondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 88)
                .padding(8)
                .background(palette.glassPanel, in: .rect(cornerRadius: 8, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(palette.border, lineWidth: 0.5)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: 640)
        .background(palette.glassSurfaceRaised, in: .rect(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(palette.destructive.opacity(0.45), lineWidth: 0.85)
        }
        .shadow(color: Color.black.opacity(0.18), radius: 14, y: 6)
        .accessibilityIdentifier("space-error-presentation-banner")
    }
}

/// Toolbar Share button style matching neighboring 36pt Tahoe Liquid Glass controls
/// for both unshared and shared folders.
struct ClarityToolbarShareButtonStyle: ButtonStyle {
    let palette: ClarityGlassPalette
    let isShared: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isShared ? palette.accentText : palette.textPrimary)
            .padding(.horizontal, 14)
            .frame(minHeight: 36, maxHeight: 36)
            .clarityTahoeCapsuleGlass(palette: palette, isActive: isShared, isPressed: configuration.isPressed)
            .contentShape(Capsule())
            .scaleEffect((configuration.isPressed && !reduceMotion) ? 0.96 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private struct LibraryToolbarSaveStatusView: View {
    @ObservedObject var editorSession: LibraryEditorSession
    let palette: ClarityGlassPalette
    let l10n: ClarityL10n

    var body: some View {
        switch editorSession.saveState {
        case .saving:
            HStack(spacing: 4) {
                Circle()
                    .fill(Color.orange)
                    .frame(width: 6, height: 6)
                Text(l10n[.saving])
                    .font(.system(size: 11))
                    .foregroundStyle(palette.textMuted)
            }
            .padding(.horizontal, 6)
        case .error(let msg):
            Text(msg)
                .font(.system(size: 11))
                .foregroundStyle(palette.destructive)
                .lineLimit(1)
                .padding(.horizontal, 6)
        default:
            EmptyView()
        }
    }
}

private struct ProjectDestinationPickerSheet: View {
    let title: String
    let actionTitle: String
    let allowsNoteTitle: Bool
    let folders: [LibraryFolder]
    let subdirectoriesByFolderId: [String: [String]]
    let palette: ClarityGlassPalette
    let l10n: ClarityL10n
    let onConfirm: (String, String, String?) -> Void
    let onChooseInFinder: (String?) -> Void
    let onCancel: () -> Void

    @State private var selectedFolderId: String?
    @State private var selectedSubdir: String = ""
    @State private var noteTitleDraft: String = ""

    private var availableFolders: [LibraryFolder] {
        folders.sorted {
            if $0.order != $1.order { return $0.order < $1.order }
            return $0.createdAt < $1.createdAt
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(palette.textPrimary)

            if allowsNoteTitle {
                TextField(l10n[.noteTitlePlaceholder], text: $noteTitleDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(palette.glassInput, in: .rect(cornerRadius: 8, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(palette.border, lineWidth: 0.75)
                    }
            }

            if availableFolders.isEmpty {
                Text(l10n[.noLinkedProjectsPrompt])
                    .font(.system(size: 12.5))
                    .foregroundStyle(palette.textSecondary)
                    .padding(.vertical, 12)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(availableFolders) { folder in
                            destinationRow(
                                label: folder.name,
                                systemImage: "folder.fill",
                                iconColor: (SharedSpacesFeatureGate.isActive && folder.isSharedSpace) ? palette.folderBlue : palette.textSecondary,
                                indent: 0,
                                isSelected: selectedFolderId == folder.id && selectedSubdir.isEmpty
                            ) {
                                selectedFolderId = folder.id
                                selectedSubdir = ""
                            }

                            if folder.isLinkedFinderProject {
                                let subdirs = (subdirectoriesByFolderId[folder.id] ?? [])
                                    .sorted { FolderListing.finderOrder($0, $1) }
                                ForEach(subdirs, id: \.self) { subdir in
                                    let depth = subdir.split(separator: "/").count
                                    let name = NoteTextUtilities.normalizeNFCSegment((subdir as NSString).lastPathComponent)
                                    destinationRow(
                                        label: name,
                                        systemImage: "folder",
                                        iconColor: palette.textSecondary,
                                        indent: CGFloat(depth * 18),
                                        isSelected: selectedFolderId == folder.id && selectedSubdir == subdir
                                    ) {
                                        selectedFolderId = folder.id
                                        selectedSubdir = subdir
                                    }
                                }
                            }
                        }
                    }
                    .padding(4)
                }
                .frame(maxHeight: 240)
                .background(palette.glassSurface, in: .rect(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(palette.border, lineWidth: 0.6)
                }
            }

            HStack(spacing: 8) {
                Button(allowsNoteTitle ? l10n[.chooseFinderLocation] : l10n[.openFolderMenu]) {
                    let cleanTitle = noteTitleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    onChooseInFinder(cleanTitle.isEmpty ? nil : cleanTitle)
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 28))

                Spacer()

                Button(l10n[.cancel], action: onCancel)
                    .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 28))
                    .keyboardShortcut(.cancelAction)

                Button(actionTitle) {
                    guard let fid = selectedFolderId else { return }
                    let cleanTitle = noteTitleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    onConfirm(fid, selectedSubdir, cleanTitle.isEmpty ? nil : cleanTitle)
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 28))
                .disabled(selectedFolderId == nil)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 400)
        .background(palette.canvas)
    }

    private func destinationRow(
        label: String,
        systemImage: String,
        iconColor: Color,
        indent: CGFloat,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(iconColor)
                    .frame(width: 16)
                Text(label)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(palette.accent)
                }
            }
            .padding(.leading, 8 + indent)
            .padding(.trailing, 8)
            .padding(.vertical, 6)
            .background(
                isSelected ? palette.accentSurface : .clear,
                in: .rect(cornerRadius: 7, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
