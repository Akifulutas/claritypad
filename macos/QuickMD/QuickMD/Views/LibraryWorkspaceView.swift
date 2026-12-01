import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Main Apple Notes + Liquid Glass QuickMD Library Workspace

/// Primary macOS workspace window combining QuickMD's native SwiftMath/VirtualBlockList
/// performance with ClarityPad's Apple Notes 2-column folder rail, Liquid Glass surfaces,
/// Reader-first flow, universal auto-save, AI LaTeX auto-repair, `<think>` cards, `⌘K`, and SyncTeX.
struct LibraryWorkspaceView: View {
    @ObservedObject private var store = LibraryStore.shared
    @ObservedObject private var l10n = ClarityL10n.shared
    @StateObject private var editorHolder = LibraryEditorControllerHolder()
    @StateObject private var toolbarModel = LibraryToolbarModel()

    @Environment(\.colorScheme) private var colorScheme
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

    private let foldersColumnWidth: CGFloat = 220
    private let notesColumnWidth: CGFloat = 272
    private let notesOnlyColumnWidth: CGFloat = 336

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

    private var toolbarSnapshot: ToolbarSnapshot {
        ToolbarSnapshot(
            sidebarMode: store.index.ui.sidebarMode,
            isEmptyWorkspace: store.isEmptyWorkspace,
            isGraphicPreviewActive: isGraphicPreviewActive,
            hasActiveNote: store.activeNote != nil,
            notesTitle: store.notesHeadingTitle,
            isAllView: store.index.ui.sidebarView == .all,
            visibleNotesCount: visibleNotesCount,
            editorLayout: store.index.ui.editorLayout,
            saveState: store.saveState,
            showSearch: showSearch,
            showOutline: showOutline,
            colorScheme: colorScheme
        )
    }

    var body: some View {
        withLibraryCommands
    }

    private var withLibraryCommands: some View {
        withDocumentCommands
        .focusedSceneValue(\.toggleReadingModeAction, {
            let next: LibraryEditorLayout = (store.index.ui.editorLayout == .readerOnly) ? .split : .readerOnly
            store.setEditorLayout(next)
        })
        .focusedSceneValue(\.isReadingMode, store.index.ui.editorLayout == .readerOnly)
        .focusedSceneValue(\.newLibraryNoteAction, { createNewNote() })
        .focusedSceneValue(\.newLibraryFolderAction, { promptNewFolder() })
        .focusedSceneValue(\.importMarkdownFilesAction, { runImportPanel(chooseDirectories: false) })
        .focusedSceneValue(\.openCommandPaletteAction, { showCommandPalette.toggle() })
        .focusedSceneValue(\.exportLaTeXAction, { exportLaTeX() })
        .focusedSceneValue(\.toggleLibrarySidebarAction, {
            withAnimation(.easeInOut(duration: 0.18)) { store.toggleSidebar() }
        })
    }

    private var withDocumentCommands: some View {
        stageFrame
        .focusedSceneValue(\.documentText, store.activeContent)
        .focusedSceneValue(\.exportName, store.activeNote?.title ?? l10n[.untitled])
        .focusedSceneValue(\.exportDocumentLocation, ExportDocumentLocation(url: activeNoteURL))
        .focusedSceneValue(\.searchAction, {
            if store.activeNote != nil { showSearch.toggle() }
        })
        .focusedSceneValue(\.toggleToCAction, {
            if store.activeNote != nil {
                withAnimation(.easeInOut(duration: 0.18)) { showOutline.toggle() }
            }
        })
        .focusedSceneValue(\.copyDocumentAction, { copyCleanMarkdown() })
        .focusedSceneValue(\.toggleDocumentListAction, {
            withAnimation(.easeInOut(duration: 0.18)) { store.toggleSidebar() }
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
                palette: palette,
                toolbarModel: toolbarModel,
                toolbarSnapshot: toolbarSnapshot
            )
        )
        .onAppear {
            wireSaveDestinationHandler()
            syncToolbarModel()
        }
        .onChange(of: toolbarSnapshot) { _ in
            syncToolbarModel()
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
                if store.isEmptyWorkspace {
                    ZStack(alignment: .top) {
                        WorkspaceEmptyStateView(
                            palette: palette,
                            rootDisplayPath: store.rootDisplayPath,
                            isImporting: store.importProgress != nil,
                            onAddContent: { createNewNote() },
                            onImportFiles: { runImportPanel(chooseDirectories: false) },
                            onChooseFolder: { _ = store.chooseLocalRootFolder() },
                            onDropURLs: { handleDroppedURLs($0) }
                        )
                        LibraryWindowDragHandle()
                            .frame(height: 52)
                    }
                    .ignoresSafeArea(.container, edges: .top)
                } else {
                    HStack(spacing: 0) {
                        if store.showsFoldersColumn {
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
                                onMoveNoteToFolder: { noteId, folderId in _ = store.moveNote(noteId, toFolder: folderId) }
                            )
                            .frame(width: foldersColumnWidth)
                        }

                        if store.showsNotesColumn {
                            LibraryNotesColumnView(
                                headingTitle: store.notesHeadingTitle,
                                visibleCount: visibleNotesCount,
                                sections: store.displayedSections,
                                folders: store.sortedFolders,
                                foldersById: foldersById,
                                isAllView: store.index.ui.sidebarView == .all,
                                activeNoteId: store.index.activeNoteId,
                                searchQuery: $store.searchQuery,
                                isFullScreen: isFullScreen,
                                palette: palette,
                                onSelectNote: { noteId in
                                    store.selectNote(noteId, preserveAllView: store.index.ui.sidebarView == .all)
                                },
                                onRenameNote: { id, title in _ = store.renameNote(id, to: title) },
                                onMoveNoteToFolder: { noteId, targetFolderId in
                                    _ = store.moveNote(noteId, toFolder: targetFolderId)
                                },
                                onCreateFolderAndMove: { noteId, folderName in
                                    let created = store.createFolder(name: folderName, select: false)
                                    _ = store.moveNote(noteId, toFolder: created.id)
                                },
                                onReorderNoteInFolder: { noteId, index in
                                    _ = store.reorderNoteInFolder(noteId, toIndex: index)
                                },
                                onMoveNoteStep: { noteId, delta in
                                    _ = store.moveNoteStep(noteId, delta: delta)
                                },
                                onDeleteNote: { noteId in _ = store.deleteNote(noteId) },
                                onRevealNoteInFinder: { note in
                                    NSWorkspace.shared.activateFileViewerSelecting([store.noteFileURL(for: note)])
                                }
                            )
                            .frame(width: store.showsFoldersColumn ? notesColumnWidth : notesOnlyColumnWidth)
                        }

                        LibraryEditorStageView(
                            note: store.activeNote,
                            noteURL: activeNoteURL,
                            rawText: store.activeContent,
                            layout: store.index.ui.editorLayout,
                            saveState: store.saveState,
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
                            onCreateNote: { createNewNote() },
                            onImportFiles: { runImportPanel(chooseDirectories: false) },
                            isImporting: store.importProgress != nil,
                            onSwitchToSplit: { store.setEditorLayout(.split) },
                            onShowToast: { msg in showToast(msg) },
                            onHeadingsChanged: { toc in headings = toc },
                            onGraphicPreviewActiveChanged: { active in
                                isGraphicPreviewActive = active
                            }
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .ignoresSafeArea(.container, edges: .top)
                    .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                        WorkspaceEmptyStateView.loadDroppedFileURLs(from: providers) { urls in
                            handleDroppedURLs(urls)
                        }
                        return true
                    }
                }
            }
            .overlay(alignment: .bottom) {
                bottomOverlayBanners
                    .padding(.bottom, 16)
            }
            .overlay {
                if isDropTargeted && !store.isEmptyWorkspace {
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

    private func createNewNote() {
        _ = store.createNote(content: "", promptForSaveOnLeave: true)
        store.setEditorLayout(.split)
        DispatchQueue.main.async {
            editorHolder.controller.focus()
        }
    }

    private func syncToolbarModel() {
        toolbarModel.sidebarMode = store.index.ui.sidebarMode
        toolbarModel.isEmptyWorkspace = store.isEmptyWorkspace
        toolbarModel.isGraphicPreviewActive = isGraphicPreviewActive
        toolbarModel.hasActiveNote = store.activeNote != nil
        toolbarModel.notesTitle = store.notesHeadingTitle
        toolbarModel.isAllView = store.index.ui.sidebarView == .all
        toolbarModel.notesCount = visibleNotesCount
        toolbarModel.editorLayout = store.index.ui.editorLayout
        toolbarModel.saveState = store.saveState
        toolbarModel.showSearch = showSearch
        toolbarModel.showOutline = showOutline
        toolbarModel.palette = palette
        toolbarModel.colorScheme = colorScheme

        toolbarModel.onNewFolder = { promptNewFolder() }
        toolbarModel.onCommitNewFolder = { commitNewFolder() }
        toolbarModel.onToggleSidebar = {
            withAnimation(.easeInOut(duration: 0.18)) {
                store.toggleSidebar()
            }
        }
        toolbarModel.onImportFiles = { runImportPanel(chooseDirectories: false) }
        toolbarModel.onNewNote = { createNewNote() }
        toolbarModel.onSelectLayout = { nextLayout in
            store.setEditorLayout(nextLayout)
        }
        toolbarModel.onToggleSearch = { showSearch.toggle() }
        toolbarModel.onToggleOutline = {
            withAnimation(.easeInOut(duration: 0.18)) {
                showOutline.toggle()
            }
        }
        if !store.showsFoldersColumn && toolbarModel.showNewFolderPrompt {
            toolbarModel.showNewFolderPrompt = false
        }
    }

    private func promptNewFolder() {
        toolbarModel.newFolderDraft = ""
        if !store.showsFoldersColumn {
            withAnimation(.easeInOut(duration: 0.18)) {
                store.setSidebarOpen(true)
            }
            DispatchQueue.main.async {
                toolbarModel.showNewFolderPrompt = true
            }
        } else {
            toolbarModel.showNewFolderPrompt = true
        }
    }

    private func commitNewFolder() {
        let trimmed = toolbarModel.newFolderDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        _ = store.createFolder(name: trimmed, select: true)
        toolbarModel.showNewFolderPrompt = false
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

    private func handleDroppedURLs(_ urls: [URL]) {
        let targetId = store.activeTargetFolderId()
        Task {
            let summary = await store.importURLs(urls, intoFolderId: targetId, selectLastImported: true)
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

    private func showToast(_ text: String) {
        toastDismissTask?.cancel()
        withAnimation(.easeInOut(duration: 0.15)) {
            toastMessage = text
        }
        toastDismissTask = Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.15)) {
                toastMessage = nil
            }
        }
    }

    private func buildCommandPaletteItems() -> [CommandPaletteItem] {
        var items: [CommandPaletteItem] = [
            CommandPaletteItem(
                id: "cmd-new-note", title: l10n[.newNote], subtitle: l10n[.cmdNewNoteSubtitle],
                shortcut: "⌘N", icon: "square.and.pencil", section: .commands,
                perform: { createNewNote() }
            ),
            CommandPaletteItem(
                id: "cmd-new-folder", title: l10n[.newFolder], subtitle: l10n[.cmdNewFolderSubtitle],
                shortcut: "⇧⌘N", icon: "folder.badge.plus", section: .commands,
                perform: { promptNewFolder() }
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
                shortcut: "⇧⌘T", icon: "list.bullet", section: .commands,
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

private struct ToolbarSnapshot: Equatable {
    let sidebarMode: LibrarySidebarMode
    let isEmptyWorkspace: Bool
    let isGraphicPreviewActive: Bool
    let hasActiveNote: Bool
    let notesTitle: String
    let isAllView: Bool
    let visibleNotesCount: Int
    let editorLayout: LibraryEditorLayout
    let saveState: LibrarySaveState
    let showSearch: Bool
    let showOutline: Bool
    let colorScheme: ColorScheme
}

/// Hosting view subclass preventing AppKit window drags when interacting with toolbar buttons.
final class NonDraggableToolbarHostingView<Content: View>: NSHostingView<Content> {
    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class LibraryToolbarModel: ObservableObject {
    @Published var sidebarMode: LibrarySidebarMode = .allOpen
    @Published var isEmptyWorkspace: Bool = false
    @Published var isGraphicPreviewActive: Bool = false
    @Published var hasActiveNote: Bool = false
    @Published var notesTitle: String = ""
    @Published var isAllView: Bool = true
    @Published var notesCount: Int = 0
    @Published var editorLayout: LibraryEditorLayout = .readerOnly
    @Published var saveState: LibrarySaveState = .idle
    @Published var showSearch: Bool = false
    @Published var showOutline: Bool = false
    @Published var palette: ClarityGlassPalette = .light
    @Published var colorScheme: ColorScheme = .light
    @Published var showNewFolderPrompt: Bool = false
    @Published var newFolderDraft: String = ""

    var onNewFolder: () -> Void = {}
    var onCommitNewFolder: () -> Void = {}
    var onToggleSidebar: () -> Void = {}
    var onImportFiles: () -> Void = {}
    var onNewNote: () -> Void = {}
    var onSelectLayout: (LibraryEditorLayout) -> Void = { _ in }
    var onToggleSearch: () -> Void = {}
    var onToggleOutline: () -> Void = {}
}

private struct LibraryToolbarNotesTitle: View {
    @ObservedObject var model: LibraryToolbarModel
    @ObservedObject private var l10n = ClarityL10n.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(model.isAllView ? l10n[.allNotes] : model.notesTitle)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(model.palette.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)

            Text(l10n.notesCount(model.notesCount))
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(model.palette.textMuted)
                .lineLimit(1)
        }
    }
}

private struct LibraryNewFolderPopover: View {
    @ObservedObject var model: LibraryToolbarModel
    @ObservedObject private var l10n = ClarityL10n.shared
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(l10n[.newFolder])
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(model.palette.textPrimary)

            TextField(l10n[.folderNamePlaceholder], text: $model.newFolderDraft)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(model.palette.glassInput, in: .rect(cornerRadius: 8, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(model.palette.border, lineWidth: 0.75)
                }
                .focused($isFocused)
                .onAppear {
                    DispatchQueue.main.async {
                        isFocused = true
                    }
                }
                .onSubmit {
                    model.onCommitNewFolder()
                }

            HStack {
                Button(l10n[.cancel]) {
                    model.showNewFolderPrompt = false
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: model.palette, height: 26))

                Spacer()

                Button(l10n[.create]) {
                    model.onCommitNewFolder()
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: model.palette, isProminent: true, height: 26))
                .disabled(model.newFolderDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(14)
        .frame(width: 240)
        .background(model.palette.canvas)
        .colorScheme(model.colorScheme)
    }
}

private struct LibraryLeftToolbarView: View {
    @ObservedObject var model: LibraryToolbarModel
    @ObservedObject private var l10n = ClarityL10n.shared

    var body: some View {
        Group {
            if model.isEmptyWorkspace || model.isGraphicPreviewActive {
                Color.clear
                    .frame(width: 1, height: 36)
            } else if model.sidebarMode == .allOpen {
                HStack(spacing: 8) {
                    Spacer(minLength: 0)

                    Button(action: model.onNewFolder) {
                        Image(systemName: "folder.badge.plus")
                    }
                    .buttonStyle(ClarityIconButtonStyle(palette: model.palette, size: 36))
                    .help(l10n[.newFolderShortcutHelp])
                    .accessibilityLabel(l10n[.newFolder])
                    .popover(isPresented: $model.showNewFolderPrompt, arrowEdge: .bottom) {
                        LibraryNewFolderPopover(model: model)
                    }

                    Button(action: model.onToggleSidebar) {
                        Image(systemName: "sidebar.leading")
                    }
                    .buttonStyle(ClarityIconButtonStyle(palette: model.palette, size: 36))
                    .help(l10n[.hideSidebarHelp])
                    .accessibilityLabel(l10n[.toggleSidebar])
                }
                .frame(width: 114, height: 36)
            } else if model.sidebarMode == .notesOnly {
                HStack(spacing: 8) {
                    Button(action: model.onToggleSidebar) {
                        Image(systemName: "sidebar.leading")
                    }
                    .buttonStyle(ClarityIconButtonStyle(palette: model.palette, size: 36))
                    .help(l10n[.hideNotesListShortcutHelp])
                    .accessibilityLabel(l10n[.hideNotesList])

                    LibraryToolbarNotesTitle(model: model)

                    Spacer(minLength: 4)

                    Button(action: model.onImportFiles) {
                        Image(systemName: "square.and.arrow.down")
                    }
                    .buttonStyle(ClarityIconButtonStyle(palette: model.palette, size: 36))
                    .help(l10n[.importMdFilesShortcutHelp])
                    .accessibilityLabel(l10n[.importMd])

                    Button(action: model.onNewNote) {
                        Image(systemName: "square.and.pencil")
                    }
                    .buttonStyle(ClarityIconButtonStyle(palette: model.palette, size: 36))
                    .help(l10n[.newNoteShortcutHelp])
                    .accessibilityLabel(l10n[.newNote])
                }
                .frame(width: 232, height: 36)
            } else {
                HStack(spacing: 8) {
                    Button(action: model.onToggleSidebar) {
                        Image(systemName: "sidebar.leading")
                    }
                    .buttonStyle(ClarityIconButtonStyle(palette: model.palette, size: 36))
                    .help(l10n[.showSidebarShortcutHelp])
                    .accessibilityLabel(l10n[.showSidebar])

                    Button(action: model.onImportFiles) {
                        Image(systemName: "square.and.arrow.down")
                    }
                    .buttonStyle(ClarityIconButtonStyle(palette: model.palette, size: 36))
                    .help(l10n[.importMdFilesShortcutHelp])
                    .accessibilityLabel(l10n[.importMd])

                    Button(action: model.onNewNote) {
                        Image(systemName: "square.and.pencil")
                    }
                    .buttonStyle(ClarityIconButtonStyle(palette: model.palette, size: 36))
                    .help(l10n[.newNoteShortcutHelp])
                    .accessibilityLabel(l10n[.newNote])

                    Spacer(minLength: 0)
                }
                .frame(width: 124, height: 36)
            }
        }
        .colorScheme(model.colorScheme)
    }
}

private struct LibraryNotesToolbarView: View {
    @ObservedObject var model: LibraryToolbarModel
    @ObservedObject private var l10n = ClarityL10n.shared

    var body: some View {
        HStack(spacing: 8) {
            LibraryToolbarNotesTitle(model: model)

            Spacer(minLength: 4)

            Button(action: model.onImportFiles) {
                Image(systemName: "square.and.arrow.down")
            }
            .buttonStyle(ClarityIconButtonStyle(palette: model.palette, size: 36))
            .help(l10n[.importMdFilesShortcutHelp])
            .accessibilityLabel(l10n[.importMd])

            Button(action: model.onNewNote) {
                Image(systemName: "square.and.pencil")
            }
            .buttonStyle(ClarityIconButtonStyle(palette: model.palette, size: 36))
            .help(l10n[.newNoteShortcutHelp])
            .accessibilityLabel(l10n[.newNote])
        }
        .padding(.leading, 18)
        .padding(.trailing, 4)
        .frame(width: 272, height: 36)
        .colorScheme(model.colorScheme)
    }
}

private struct LibraryStageToolbarView: View {
    @ObservedObject var model: LibraryToolbarModel
    @ObservedObject private var l10n = ClarityL10n.shared

    var body: some View {
        HStack(spacing: 8) {
            saveStatusView

            LibraryViewModeButton(
                layout: model.editorLayout,
                palette: model.palette,
                onSelectLayout: model.onSelectLayout
            )

            Button(action: model.onToggleSearch) {
                Image(systemName: "magnifyingglass")
            }
            .buttonStyle(ClarityIconButtonStyle(palette: model.palette, isActive: model.showSearch, size: 36))
            .help(l10n[.findShortcutHelp])
            .accessibilityLabel(l10n[.find])

            Button(action: model.onToggleOutline) {
                Image(systemName: "list.bullet")
            }
            .buttonStyle(ClarityIconButtonStyle(palette: model.palette, isActive: model.showOutline, size: 36))
            .help(l10n[.contentsOutlineHelp])
            .accessibilityLabel(l10n[.toggleOutline])
        }
        .fixedSize()
        .frame(height: 36)
        .colorScheme(model.colorScheme)
    }

    @ViewBuilder
    private var saveStatusView: some View {
        switch model.saveState {
        case .saving:
            HStack(spacing: 4) {
                Circle()
                    .fill(Color.orange)
                    .frame(width: 6, height: 6)
                Text(l10n[.saving])
                    .font(.system(size: 11))
                    .foregroundStyle(model.palette.textMuted)
            }
            .padding(.horizontal, 6)
        case .error(let msg):
            Text(msg)
                .font(.system(size: 11))
                .foregroundStyle(model.palette.destructive)
                .lineLimit(1)
                .padding(.horizontal, 6)
        default:
            EmptyView()
        }
    }
}

@MainActor
final class LibraryToolbarController: NSObject, NSToolbarDelegate {
    nonisolated private static let toolbarIdentifier = NSToolbar.Identifier("ClarityPadLibraryToolbar")
    nonisolated private static let leftItemIdentifier = NSToolbarItem.Identifier("ClarityPad.LeftControls")
    nonisolated private static let notesItemIdentifier = NSToolbarItem.Identifier("ClarityPad.NotesControls")
    nonisolated private static let stageItemIdentifier = NSToolbarItem.Identifier("ClarityPad.StageControls")

    private let model: LibraryToolbarModel
    private lazy var leftHost: NonDraggableToolbarHostingView<LibraryLeftToolbarView> = {
        let host = NonDraggableToolbarHostingView(rootView: LibraryLeftToolbarView(model: model))
        host.sizingOptions = [.intrinsicContentSize]
        return host
    }()
    private lazy var notesHost: NonDraggableToolbarHostingView<LibraryNotesToolbarView> = {
        let host = NonDraggableToolbarHostingView(rootView: LibraryNotesToolbarView(model: model))
        host.sizingOptions = [.intrinsicContentSize]
        return host
    }()
    private lazy var stageHost: NonDraggableToolbarHostingView<LibraryStageToolbarView> = {
        let host = NonDraggableToolbarHostingView(rootView: LibraryStageToolbarView(model: model))
        host.sizingOptions = [.intrinsicContentSize]
        return host
    }()

    nonisolated init(model: LibraryToolbarModel) {
        self.model = model
    }

    fileprivate func attach(to window: NSWindow, snapshot: ToolbarSnapshot? = nil) {
        let toolbar: NSToolbar
        if let existing = window.toolbar, existing.identifier == Self.toolbarIdentifier {
            toolbar = existing
        } else {
            toolbar = NSToolbar(identifier: Self.toolbarIdentifier)
            toolbar.displayMode = .iconOnly
            toolbar.allowsUserCustomization = false
            toolbar.autosavesConfiguration = false
            toolbar.delegate = self
            window.toolbar = toolbar
        }
        if toolbar.delegate !== self {
            toolbar.delegate = self
        }
        if window.toolbarStyle != .unified {
            window.toolbarStyle = .unified
        }
        syncToolbarItems(on: toolbar, snapshot: snapshot)
    }

    fileprivate func syncToolbarItems(on toolbar: NSToolbar?, snapshot: ToolbarSnapshot? = nil) {
        guard let toolbar else { return }
        let isEmpty = snapshot?.isEmptyWorkspace ?? model.isEmptyWorkspace
        let isGraphic = snapshot?.isGraphicPreviewActive ?? model.isGraphicPreviewActive
        let mode = snapshot?.sidebarMode ?? model.sidebarMode
        let hasNote = snapshot?.hasActiveNote ?? model.hasActiveNote

        let showsControls = !isEmpty && !isGraphic
        let showsCenterNotes = showsControls && mode == .allOpen
        let showsStageControls = showsControls && hasNote

        var desired: [NSToolbarItem.Identifier] = [Self.leftItemIdentifier]
        if showsCenterNotes {
            desired.append(Self.notesItemIdentifier)
        }
        desired.append(.flexibleSpace)
        if showsStageControls {
            desired.append(Self.stageItemIdentifier)
        }

        let current = toolbar.items.map(\.itemIdentifier)
        guard current != desired else { return }

        for index in toolbar.items.indices.reversed() {
            let id = toolbar.items[index].itemIdentifier
            if id != Self.leftItemIdentifier && !desired.contains(id) {
                toolbar.removeItem(at: index)
            }
        }

        for (targetIndex, id) in desired.enumerated() {
            let now = toolbar.items.map(\.itemIdentifier)
            if now.indices.contains(targetIndex), now[targetIndex] == id {
                continue
            }
            if let existingIndex = now.firstIndex(of: id) {
                if existingIndex != targetIndex {
                    toolbar.removeItem(at: existingIndex)
                    toolbar.insertItem(withItemIdentifier: id, at: min(targetIndex, toolbar.items.count))
                }
            } else {
                toolbar.insertItem(withItemIdentifier: id, at: min(targetIndex, toolbar.items.count))
            }
        }
    }

    nonisolated func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.leftItemIdentifier, Self.notesItemIdentifier, .flexibleSpace, Self.stageItemIdentifier]
    }

    nonisolated func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.leftItemIdentifier, Self.notesItemIdentifier, .flexibleSpace, Self.stageItemIdentifier]
    }

    nonisolated func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        MainActor.assumeIsolated {
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            switch itemIdentifier {
            case Self.leftItemIdentifier:
                item.view = leftHost
            case Self.notesItemIdentifier:
                item.view = notesHost
            case Self.stageItemIdentifier:
                item.view = stageHost
            default:
                return nil
            }
            return item
        }
    }
}

/// Ensures the Library window stays an independent workspace (`tabbingMode = .disallowed`)
/// while Finder `.md` documents continue tabbing among themselves via `WindowTabbing`.
private struct LibraryWindowConfigurator: NSViewRepresentable {
    @Binding var isFullScreen: Bool
    let palette: ClarityGlassPalette
    let toolbarModel: LibraryToolbarModel
    let toolbarSnapshot: ToolbarSnapshot

    func makeCoordinator() -> Coordinator {
        Coordinator(isFullScreen: $isFullScreen, toolbarModel: toolbarModel)
    }

    func makeNSView(context: Context) -> WindowObserverView {
        let view = WindowObserverView()
        context.coordinator.isDark = palette.isDark
        context.coordinator.latestSnapshot = toolbarSnapshot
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
        context.coordinator.latestSnapshot = toolbarSnapshot
        if let window = nsView.window {
            context.coordinator.toolbarController.attach(to: window, snapshot: toolbarSnapshot)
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
        var latestSnapshot: ToolbarSnapshot?
        let toolbarController: LibraryToolbarController
        private var appliedIsDark: Bool?
        private var observers: [NSObjectProtocol] = []
        private weak var observedWindow: NSWindow?

        init(isFullScreen: Binding<Bool>, toolbarModel: LibraryToolbarModel) {
            _isFullScreen = isFullScreen
            self.toolbarController = LibraryToolbarController(model: toolbarModel)
        }

        deinit {
            observers.forEach { NotificationCenter.default.removeObserver($0) }
        }

        @MainActor
        func configure(window: NSWindow) {
            window.tabbingMode = .disallowed
            window.isRestorable = true
            window.styleMask.insert(.fullSizeContentView)
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            toolbarController.attach(to: window, snapshot: latestSnapshot)
            applyBackgroundColor(to: window)
            attach(to: window)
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
                    Task { @MainActor [weak self, weak window] in
                        if let window {
                            self?.toolbarController.attach(to: window, snapshot: self?.latestSnapshot)
                        }
                    }
                }
            })
        }
    }
}
