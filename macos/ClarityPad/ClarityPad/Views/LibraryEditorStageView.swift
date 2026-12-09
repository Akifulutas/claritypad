import AppKit
import Combine
import SwiftUI

// MARK: - Persistent Editor Controller Holder

/// Owns a single `SourceEditorController` across layout / theme / zoom transitions
/// so NSTextView's TextKit 1 storage, undo stack, and find bar remain stable.
final class LibraryEditorControllerHolder: ObservableObject {
    let controller = SourceEditorController()
    var loadedNoteId: String?
}

/// Non-observed bridge letting `CommandPaletteView` / `LibraryWorkspaceView` jump
/// to headings or insert templates inside `LibraryEditorStageView`.
final class LibraryStageActions {
    var jumpToHeading: ((String, Int) -> Void)?
    var insertSnippet: ((String, Int) -> Void)?
}

// MARK: - Column 3: Reader-First Stage + Live Split Editor & SyncTeX

struct LibraryEditorStageView: View {
    let note: LibraryNote?
    let noteURL: URL?
    @ObservedObject var editorSession: LibraryEditorSession
    let layout: LibraryEditorLayout
    let sidebarOpen: Bool
    let isFullScreen: Bool
    let strictMarkdownMode: Bool
    let syncScrollEnabled: Bool
    let mathAlignMode: LibraryMathAlignMode
    let fontScale: Double
    let palette: ClarityGlassPalette
    @Binding var showOutline: Bool
    @Binding var showSearch: Bool
    @ObservedObject var editorHolder: LibraryEditorControllerHolder
    var stageActions: LibraryStageActions? = nil

    let onTextEdited: (String) -> Void
    let onCreateNote: () -> Void
    let onImportFiles: () -> Void
    var isImporting: Bool = false
    let onSwitchToSplit: () -> Void
    let onShowToast: (String) -> Void
    let onHeadingsChanged: ([ToCEntry]) -> Void
    var onGraphicPreviewActiveChanged: (Bool) -> Void = { _ in }
    var hideFrontmatterInReader: Bool = false
    var frontmatterType: SpaceNoteType? = nil
    var frontmatterStatus: SpaceNoteStatus? = nil
    var lastEditedCaption: String? = nil
    var highlightedAddedLines: Set<Int> = []
    var showsEmptySharedFolderCard: Bool = false
    var onPasteAIOutput: (() -> Void)? = nil
    var onInvitePeople: (() -> Void)? = nil
    var onOpenExamPrompt: (() -> Void)? = nil
    var onPasteImage: ((Data, String) -> String?)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var l10n = ClarityL10n.shared
    @AppStorage(DocumentFonts.bodyDefaultsKey) private var bodyFontFamily: String = ""
    @AppStorage(DocumentFonts.codeDefaultsKey) private var codeFontFamily: String = ""

    @State private var blocks: [MarkdownBlock] = []
    @State private var textBlockMeta: [String: TextBlockMeta] = [:]
    @State private var measured: MeasuredBlocks = .empty
    @State private var headings: [ToCEntry] = []
    @State private var contentWidth: CGFloat = 0
    @State private var contentVersion: Int = 0
    @State private var renderedNoteId: String = ""
    @State private var renderedFontScale: Double = 1.0
    @State private var searchText: String = ""
    @State private var matchBlockIds: [String] = []
    @State private var currentMatchIndex: Int = 0
    @State private var focusedBlockId: String?
    @State private var focusedOccInBlock: Int?
    @State private var scrollRequest: VirtualBlockList.ScrollRequest?
    @State private var scrollTrigger: Int = 0
    @State private var graphicPreview: GraphicPreview?
    @State private var showBackToTop: Bool = false
    @State private var parseGeneration: Int = 0
    @State private var parseTask: Task<Void, Never>?
    @State private var heightCache = BlockHeightCache()

    @State private var previewBridge = PreviewScrollBridge()
    @State private var documentColumn = DocumentColumn()
    @State private var isSyncingFromEditor = false
    @State private var pendingCaretLineOnMount: Int?

    private struct HeightsIdentity: Equatable {
        let contentVersion: Int
        let contentWidth: CGFloat
    }

    private var rawText: String { editorSession.activeContent }
    private var saveState: LibrarySaveState { editorSession.saveState }

    /// ClarityPad adaptive Light/Dark appearance (all manual theme overrides removed).
    var effectiveTheme: MarkdownTheme {
        let resolvedName = colorScheme == .dark ? ThemeName.clarityDark : ThemeName.clarityLight
        return MarkdownTheme.theme(named: resolvedName, colorScheme: colorScheme)
            .resolvingFonts(defaults: DocumentFonts(body: bodyFontFamily.nilIfEmpty, code: codeFontFamily.nilIfEmpty))
    }

    var body: some View {
        ZStack(alignment: .top) {
            Group {
                if let note {
                    activeStage(for: note)
                } else {
                    noNoteSelectedState
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let preview = graphicPreview {
                GraphicPreviewOverlay(
                    preview: preview,
                    theme: effectiveTheme,
                    leadingInset: (!sidebarOpen && !isFullScreen) ? 88 : 16
                ) {
                    graphicPreview = nil
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            effectiveTheme.backgroundColor
                .ignoresSafeArea(.container, edges: .top)
        }
        .onAppear {
            wireEditorCallbacks()
            stageActions?.jumpToHeading = { blockId, sourceLine in
                jumpToHeading(blockId: blockId, sourceLine: sourceLine)
            }
            stageActions?.insertSnippet = { snippet, backOffset in
                insertSnippet(snippet, cursorBackOffset: backOffset)
            }
            onGraphicPreviewActiveChanged(graphicPreview != nil)
            if let note {
                syncEditorBuffer(noteId: note.id, text: rawText, forceReload: true)
                scheduleParse(rawText: rawText, noteChanged: true)
            }
        }
        .onDisappear {
            parseTask?.cancel()
            editorHolder.controller.onChange = nil
            editorHolder.controller.onUserScrollFraction = nil
            editorHolder.controller.onPasteImage = nil
            onGraphicPreviewActiveChanged(false)
        }
        .onChange(of: graphicPreview != nil) { active in
            onGraphicPreviewActiveChanged(active)
        }
        .onChange(of: note?.id) { newId in
            showBackToTop = false
            graphicPreview = nil
            searchText = ""
            matchBlockIds = []
            focusedBlockId = nil
            focusedOccInBlock = nil
            heightCache.removeAll()
            if let newId {
                parseTask?.cancel()
                parseGeneration &+= 1
                scrollRequest = nil
                blocks = []
                textBlockMeta = [:]
                measured = .empty
                headings = []
                onHeadingsChanged([])
                renderedNoteId = ""
                contentVersion &+= 1
                syncEditorBuffer(noteId: newId, text: rawText, forceReload: true)
                editorHolder.controller.scrollToTopImmediate()
                scheduleParse(rawText: rawText, noteChanged: true)
                if layout == .split && rawText.isEmpty {
                    DispatchQueue.main.async {
                        editorHolder.controller.focus()
                    }
                }
            } else {
                parseTask?.cancel()
                parseGeneration &+= 1
                scrollRequest = nil
                editorHolder.loadedNoteId = nil
                renderedNoteId = ""
                blocks = []
                headings = []
                onHeadingsChanged([])
                measured = .empty
                contentWidth = 0
            }
        }
        .onChange(of: rawText) { newText in
            if let note, editorHolder.controller.text != newText {
                syncEditorBuffer(noteId: note.id, text: newText, forceReload: false)
            }
            scheduleParse(rawText: newText, noteChanged: note?.id != renderedNoteId)
        }
        .onChange(of: strictMarkdownMode) { _ in
            heightCache.removeAll()
            scheduleParse(rawText: rawText, noteChanged: true)
        }
        .onChange(of: colorScheme) { _ in
            scheduleParse(rawText: rawText, noteChanged: true)
        }
        .onChange(of: fontScale) { _ in
            heightCache.removeAll()
            scheduleParse(rawText: rawText, noteChanged: false, zoomDebounce: true)
        }
        .onChange(of: syncScrollEnabled) { newSync in
            wireEditorCallbacks(activeLayout: layout, syncScroll: newSync)
        }
        .onChange(of: bodyFontFamily) { _ in
            scheduleParse(rawText: rawText, noteChanged: true)
        }
        .onChange(of: codeFontFamily) { _ in
            scheduleParse(rawText: rawText, noteChanged: true)
        }
        .onChange(of: layout) { newLayout in
            wireEditorCallbacks(activeLayout: newLayout, syncScroll: syncScrollEnabled)
            if newLayout == .split {
                if let pendingLine = pendingCaretLineOnMount {
                    pendingCaretLineOnMount = nil
                    DispatchQueue.main.async {
                        editorHolder.controller.placeCaret(atLine: pendingLine)
                        editorHolder.controller.focus()
                    }
                } else if rawText.isEmpty {
                    DispatchQueue.main.async {
                        editorHolder.controller.focus()
                    }
                }
                if showSearch {
                    editorHolder.controller.showFind()
                }
            } else {
                editorHolder.controller.hideFind()
            }
            if hideFrontmatterInReader {
                heightCache.removeAll()
                scheduleParse(rawText: rawText, noteChanged: true)
            }
        }
        .onChange(of: hideFrontmatterInReader) { _ in
            wireEditorCallbacks(activeLayout: layout, syncScroll: syncScrollEnabled)
            heightCache.removeAll()
            scheduleParse(rawText: rawText, noteChanged: true)
        }
        .onChange(of: showSearch) { visible in
            if layout == .split {
                if visible {
                    editorHolder.controller.showFind()
                } else {
                    editorHolder.controller.hideFind()
                }
            }
            if !visible {
                searchText = ""
                updatePreviewSearch("")
            }
        }
        .onChange(of: searchText) { newTerm in
            updatePreviewSearch(newTerm)
        }
        .focusedSceneValue(\.documentText, editorSession.activeContent)
    }

    // MARK: Active Note Stage

    private var showsReaderSharedHeader: Bool {
        SharedSpacesFeatureGate.isActive
            && layout == .readerOnly
            && ((hideFrontmatterInReader && (frontmatterType != nil || frontmatterStatus != nil)) || lastEditedCaption != nil)
    }

    private func activeStage(for note: LibraryNote) -> some View {
        VStack(spacing: 0) {
            ReadingProgressHairline(
                bridge: previewBridge,
                accentColor: NSColor(palette.accent)
            )
            .frame(height: 2)
            .frame(maxWidth: .infinity)
            .opacity(showBackToTop ? 0.9 : 0)

            if showsReaderSharedHeader {
                HStack(spacing: 10) {
                    if let lastEditedCaption {
                        Text(lastEditedCaption)
                            .font(.system(size: 11.5))
                            .foregroundStyle(palette.textMuted)
                            .lineLimit(1)
                    }
                    if hideFrontmatterInReader && (frontmatterType != nil || frontmatterStatus != nil) {
                        SpaceFrontmatterChipsView(
                            noteType: frontmatterType,
                            noteStatus: frontmatterStatus,
                            palette: palette
                        )
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 24)
                .padding(.top, isFullScreen ? 8 : 54)
                .padding(.bottom, 4)
            }

            stageContent(noteId: note.id)
                .padding(.top, layout == .readerOnly ? 0 : (isFullScreen ? 4 : 52))
        }
        .overlay(alignment: .topTrailing) {
            Group {
                if showSearch {
                    SearchBar(
                        searchText: $searchText,
                        isVisible: $showSearch,
                        matchCount: matchBlockIds.count,
                        currentMatch: currentMatchIndex,
                        onNext: { stepSearchMatch(delta: 1) },
                        onPrevious: { stepSearchMatch(delta: -1) }
                    )
                    .padding(.top, isFullScreen ? 8 : 58)
                    .padding(.trailing, 14)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.95, anchor: .topTrailing)))
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: showSearch)
        }
    }

    @ViewBuilder
    private func stageContent(noteId: String) -> some View {
        switch layout {
        case .readerOnly:
            HStack(spacing: 0) {
                previewPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if showOutline {
                    Divider().overlay(palette.border)
                    outlineDrawer
                        .padding(.top, isFullScreen ? 4 : 52)
                }
            }

        case .split:
            HSplitView {
                SourceEditorView(
                    controller: editorHolder.controller,
                    style: SourceEditorController.Style(
                        theme: effectiveTheme,
                        fontScale: fontScale,
                        isReadingLayout: false
                    )
                )
                .frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity)

                HStack(spacing: 0) {
                    previewPane
                        .frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity)
                    if showOutline {
                        Divider().overlay(palette.border)
                        outlineDrawer
                    }
                }
            }
        }
    }

    private var previewPane: some View {
        ZStack(alignment: .bottomTrailing) {
            VirtualBlockList(
                blocks: blocks,
                table: measured.table,
                contentVersion: contentVersion,
                documentID: renderedNoteId,
                zoomScale: renderedFontScale,
                searchText: searchText,
                focusedBlockId: focusedBlockId,
                focusedOccInBlock: focusedOccInBlock,
                scrollRequest: scrollRequest,
                layoutStyle: layout == .readerOnly ? VirtualBlockList.LayoutStyle(maxContentWidth: nil, verticalPadding: showsReaderSharedHeader ? 12 : (isFullScreen ? 8 : 56)) : .standard,
                contentWidth: $contentWidth,
                onHeightReport: { blockId, row, height in
                    guard row >= 0, row < blocks.count, blocks[row].id == blockId else { return }
                    let table = measured.table
                    guard row < table.kinds.count, table.kinds[row] == .reported else { return }
                    guard row < table.heights.count, abs(table.heights[row] - height) >= 0.5 else { return }
                    heightCache.set(height, for: blockId)
                    measured = measured.replacingHeight(height, at: row)
                },
                content: { block in AnyView(highlightedBlockView(for: block)) },
                selectableText: { block, installedVersion in
                    selectableText(for: block, installedVersion: installedVersion)
                },
                selectableTable: { block, installedVersion in
                    selectableTable(for: block, installedVersion: installedVersion)
                },
                onCopySelection: { output in
                    _ = DocumentClipboard.write(plain: output.plain, rtf: output.rtf)
                    onShowToast(l10n.copiedSummary(for: output.plain))
                },
                column: documentColumn,
                scrollBridge: previewBridge,
                onSyncTeXJump: { sourceLine in
                    jumpToSourceLine(sourceLine)
                }
            )
            .id(note?.id ?? "no-note")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear {
                previewBridge.onFractionChange = { fraction in
                    let shouldShow = fraction > 0.04
                    DispatchQueue.main.async {
                        if showBackToTop != shouldShow {
                            showBackToTop = shouldShow
                        }
                        if syncScrollEnabled, layout == .split, !isSyncingFromEditor {
                            editorHolder.controller.scrollToFraction(fraction)
                        }
                    }
                }
            }

            if showBackToTop {
                Button {
                    previewBridge.scrollToTop?()
                    if syncScrollEnabled || layout == .split {
                        editorHolder.controller.scrollToTopImmediate()
                    }
                } label: {
                    Label(l10n[.top], systemImage: "arrow.up")
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 28))
                .shadow(color: Color.black.opacity(palette.isDark ? 0.35 : 0.10), radius: 10, y: 4)
                .padding(.trailing, 18)
                .padding(.bottom, 16)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.94)))
                .accessibilityIdentifier("preview-back-to-top")
            }
        }
        .task(id: HeightsIdentity(contentVersion: contentVersion, contentWidth: contentWidth)) {
            await remeasureHeightsIfNeeded()
        }
    }

    private var outlineDrawer: some View {
        TableOfContentsView(
            headings: headings,
            onSelect: { blockId in
                scrollTrigger &+= 1
                scrollRequest = VirtualBlockList.ScrollRequest(
                    blockId: blockId, anchor: .top, animated: true, token: scrollTrigger
                )
                if let entry = headings.first(where: { $0.id == blockId }), layout != .readerOnly {
                    editorHolder.controller.scroll(toLine: entry.sourceLine)
                }
            },
            onCopy: { entry in
                if let section = SectionExtractor.extractSection(from: rawText, entry: entry, headings: headings) {
                    _ = DocumentClipboard.write(plain: section, rtf: nil)
                    onShowToast(l10n.copiedSummary(for: section))
                }
            },
            onCollapse: {
                if reduceMotion {
                    showOutline = false
                } else {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        showOutline = false
                    }
                }
            }
        )
        .frame(width: 220)
    }

    @ViewBuilder
    private var noNoteSelectedState: some View {
        if SharedSpacesFeatureGate.isActive && showsEmptySharedFolderCard {
            EmptySharedFolderCardView(
                palette: palette,
                isImporting: isImporting,
                onWriteNote: onCreateNote,
                onImportFiles: onImportFiles,
                onPasteAIOutput: { onPasteAIOutput?() },
                onInvitePeople: { onInvitePeople?() },
                onOpenExamPrompt: { onOpenExamPrompt?() }
            )
        } else {
            VStack(spacing: 12) {
                Text(l10n[.noNoteSelected])
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(palette.textSecondary)

                HStack(spacing: 10) {
                    Button(action: onCreateNote) {
                        Label(l10n[.newNote], systemImage: "square.and.pencil")
                    }
                    .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 30))
                    .accessibilityIdentifier("stage-new-note-btn")

                    Button(action: onImportFiles) {
                        Label(l10n[.importMd], systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: false, height: 30))
                    .disabled(isImporting)
                    .accessibilityIdentifier("stage-import-md-btn")
                }
            }
        }
    }

    // MARK: Editor Sync, SyncTeX & Scroll Bridge

    private func wireEditorCallbacks(activeLayout: LibraryEditorLayout? = nil, syncScroll: Bool? = nil) {
        let resolvedLayout = activeLayout ?? layout
        let resolvedSyncScroll = syncScroll ?? syncScrollEnabled
        editorHolder.controller.onChange = { [weak controller = editorHolder.controller] in
            guard let controller else { return }
            onTextEdited(controller.text)
        }
        editorHolder.controller.onUserScrollFraction = { fraction in
            guard resolvedSyncScroll, resolvedLayout == .split else { return }
            isSyncingFromEditor = true
            previewBridge.scrollToFraction?(fraction)
            DispatchQueue.main.async {
                isSyncingFromEditor = false
            }
        }
        editorHolder.controller.onPasteImage = onPasteImage
    }

    private func syncEditorBuffer(noteId: String, text: String, forceReload: Bool) {
        if editorHolder.loadedNoteId != noteId || forceReload {
            editorHolder.loadedNoteId = noteId
            editorHolder.controller.load(text)
        } else if editorHolder.controller.text != text {
            editorHolder.controller.reload(text)
        }
    }

    func jumpToSourceLine(_ sourceLine: Int) {
        if layout == .readerOnly {
            pendingCaretLineOnMount = sourceLine
            onSwitchToSplit()
        } else {
            editorHolder.controller.placeCaret(atLine: sourceLine)
            editorHolder.controller.focus()
        }
    }

    func jumpToHeading(blockId: String, sourceLine: Int) {
        scrollTrigger &+= 1
        scrollRequest = VirtualBlockList.ScrollRequest(
            blockId: blockId, anchor: .top, animated: true, token: scrollTrigger
        )
        if layout != .readerOnly {
            editorHolder.controller.scroll(toLine: sourceLine)
        }
    }

    func insertSnippet(_ snippet: String, cursorBackOffset: Int = 0) {
        if layout == .readerOnly {
            onSwitchToSplit()
            DispatchQueue.main.async {
                editorHolder.controller.insertSnippet(snippet, cursorBackOffset: cursorBackOffset)
            }
        } else {
            editorHolder.controller.insertSnippet(snippet, cursorBackOffset: cursorBackOffset)
        }
    }

    // MARK: Background Parse & Height Measurement

    private func scheduleParse(rawText: String, noteChanged: Bool, zoomDebounce: Bool = false) {
        parseTask?.cancel()
        parseGeneration &+= 1
        let gen = parseGeneration
        let noteIdSnapshot = note?.id ?? ""
        if rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            renderedNoteId = noteIdSnapshot
            renderedFontScale = fontScale
            contentVersion &+= 1
            blocks = []
            textBlockMeta = [:]
            measured = .empty
            headings = []
            onHeadingsChanged([])
            return
        }
        let themeSnapshot = effectiveTheme
        let scaleSnapshot = CGFloat(fontScale)
        let widthSnapshot = BlockLayout.Document.parseWidth(
            contentWidth: contentWidth,
            inner: documentColumn.innerWidth?() ?? 0,
            readingFontScale: nil
        )
        let strictSnapshot = true
        let stripFrontmatterSnapshot = SharedSpacesFeatureGate.isActive && hideFrontmatterInReader && layout == .readerOnly
        let seedsSnapshot = heightCache.snapshot
        let imageSizesSnapshot = heightCache.imageSizesSnapshot

        let needsImmediateParse = noteChanged || (noteIdSnapshot != renderedNoteId)

        parseTask = Task {
            if zoomDebounce {
                try? await Task.sleep(nanoseconds: 55_000_000)
                guard !Task.isCancelled else { return }
            } else if !needsImmediateParse {
                try? await Task.sleep(nanoseconds: 85_000_000)
                guard !Task.isCancelled else { return }
            }
            let offMain = await Task.detached(priority: .userInitiated) {
                let prepared = MarkdownPreprocessor.prepare(rawText, strictMarkdownMode: strictSnapshot)
                let parser = MarkdownBlockParser(theme: themeSnapshot, fontScale: scaleSnapshot)
                var parsedBlocks = parser.parsePrepared(prepared)
                if stripFrontmatterSnapshot {
                    parsedBlocks.removeAll(where: \.isFrontMatter)
                }
                var meta: [String: TextBlockMeta] = [:]
                meta.reserveCapacity(parsedBlocks.count)
                for block in parsedBlocks {
                    if case .text(let attr) = block.content {
                        meta[block.id] = TextBlockMeta(
                            plain: String(attr.characters),
                            hasInlineMath: BlockTextConverter.containsInlineMath(attr)
                        )
                    }
                }
                let measuredOffMain: MeasuredBlocks? = widthSnapshot > 0
                    ? BlockHeightMeasurer.measure(
                        blocks: parsedBlocks,
                        theme: themeSnapshot,
                        fontScale: scaleSnapshot,
                        contentWidth: widthSnapshot,
                        heightSeeds: seedsSnapshot,
                        imageSizes: imageSizesSnapshot,
                        math: nil
                    )
                    : nil
                return (parsedBlocks, meta, measuredOffMain)
            }.value

            guard !Task.isCancelled, gen == parseGeneration, noteIdSnapshot == (note?.id ?? "") else { return }

            let finalBlocks = MathRendering.swiftMath.substitutingUntypesettableMath(in: offMain.0)
            let newTable: MeasuredBlocks
            if widthSnapshot > 0, let rawMeasured = offMain.2 {
                newTable = BlockHeightMeasurer.measureMathRows(
                    rawMeasured.mathPendingRows,
                    in: rawMeasured,
                    blocks: finalBlocks,
                    theme: themeSnapshot,
                    fontScale: scaleSnapshot,
                    contentWidth: widthSnapshot,
                    math: .swiftMath
                )
            } else {
                newTable = .empty
            }

            renderedNoteId = noteIdSnapshot
            renderedFontScale = fontScale
            contentVersion &+= 1
            blocks = finalBlocks
            textBlockMeta = offMain.1
            measured = newTable
            let toc = ToCEntry.entries(of: finalBlocks)
            headings = toc
            onHeadingsChanged(toc)

            if !searchText.isEmpty {
                updatePreviewSearch(searchText)
            }
        }
    }

    private func remeasureHeightsIfNeeded() async {
        let width = contentWidth
        guard width > 0, !blocks.isEmpty else { return }
        guard measured.table.count != blocks.count || measured.table.contentWidth != width else { return }

        let currentBlocks = blocks
        let currentTheme = effectiveTheme
        let scale = CGFloat(renderedFontScale)
        let version = contentVersion
        let seeds = heightCache.snapshot
        let imageSizes = heightCache.imageSizesSnapshot
        let reusableStrings = measured.converted
        let reusableTables = measured.tables

        let raw = await Task.detached(priority: .userInitiated) {
            BlockHeightMeasurer.measure(
                blocks: currentBlocks,
                theme: currentTheme,
                fontScale: scale,
                contentWidth: width,
                heightSeeds: seeds,
                imageSizes: imageSizes,
                reusing: reusableStrings,
                math: nil
            )
        }.value

        guard !Task.isCancelled, version == contentVersion, width == contentWidth else { return }

        measured = BlockHeightMeasurer.measureMathRows(
            raw.mathPendingRows,
            in: raw,
            blocks: currentBlocks,
            theme: currentTheme,
            fontScale: scale,
            contentWidth: width,
            math: .swiftMath,
            reusing: reusableStrings,
            reusingTables: reusableTables
        )
    }

    // MARK: Search Highlights & Navigation

    private func updatePreviewSearch(_ term: String) {
        let clean = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            matchBlockIds = []
            currentMatchIndex = 0
            focusedBlockId = nil
            focusedOccInBlock = nil
            return
        }
        let results = DocumentSearch.computeMatches(
            in: blocks,
            term: clean,
            converted: measured.converted,
            tables: measured.tables,
            theme: effectiveTheme,
            fontScale: CGFloat(renderedFontScale)
        )
        matchBlockIds = results.matchBlockIds
        currentMatchIndex = 0
        focusMatch(at: 0, scrollToMatch: !matchBlockIds.isEmpty, isStep: false)
    }

    private func stepSearchMatch(delta: Int) {
        guard !matchBlockIds.isEmpty else { return }
        let count = matchBlockIds.count
        let next = (currentMatchIndex + delta + count) % count
        currentMatchIndex = next
        focusMatch(at: next, scrollToMatch: true, isStep: true)
    }

    private func focusMatch(at index: Int, scrollToMatch: Bool, isStep: Bool) {
        let previousBlockId = focusedBlockId
        guard let focus = DocumentSearch.focus(in: matchBlockIds, at: index) else {
            focusedBlockId = nil
            focusedOccInBlock = nil
            return
        }
        focusedBlockId = focus.blockId
        focusedOccInBlock = focus.occurrence
        if scrollToMatch {
            scrollTrigger &+= 1
            scrollRequest = VirtualBlockList.ScrollRequest(
                blockId: focus.blockId,
                anchor: (isStep && previousBlockId == focus.blockId) ? .match : .center,
                animated: false,
                token: scrollTrigger
            )
        }
    }

    // MARK: Block Views & Selection

    @ViewBuilder
    private func highlightedBlockView(for block: MarkdownBlock) -> some View {
        if highlightedAddedLines.isEmpty || layout != .readerOnly {
            blockView(for: block)
        } else {
            let startZero = block.sourceLine
            let nextStart: Int = {
                if let idx = blocks.firstIndex(where: { $0.id == block.id }), idx + 1 < blocks.count {
                    return max(startZero + 1, blocks[idx + 1].sourceLine)
                }
                return Int.max
            }()
            let isHighlighted = highlightedAddedLines.contains { lineOneBased in
                let zeroBased = lineOneBased - 1
                return zeroBased >= startZero && zeroBased < nextStart
            }
            if isHighlighted {
                blockView(for: block)
                    .padding(.leading, 10)
                    .overlay(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(palette.accent)
                            .frame(width: 3)
                    }
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(palette.accentSurface.opacity(0.35))
                    )
            } else {
                blockView(for: block)
            }
        }
    }

    @ViewBuilder
    private func blockView(for block: MarkdownBlock) -> some View {
        let focusedOcc = (block.id == focusedBlockId) ? focusedOccInBlock : nil
        let scale = CGFloat(renderedFontScale)
        let theme = effectiveTheme
        let onLink: (URL) -> Void = { url in handleLink(url) }

        switch block.content {
        case .text(let attributed):
            TextBlockView(
                blockId: block.id,
                attributed: attributed,
                hasInlineMath: textBlockMeta[block.id]?.hasInlineMath ?? false,
                theme: theme,
                fontScale: scale,
                contentVersion: contentVersion,
                searchTerm: searchText,
                focusedOccurrence: focusedOcc,
                preconverted: measured.converted[block.id],
                onLink: onLink
            )
            .id(block.id)

        case .table(let headers, let rows, let alignments, let style):
            TableTextBlockView(
                headers: headers, rows: rows, alignments: alignments, style: style,
                theme: theme, fontScale: scale, searchText: searchText,
                focusedOccurrence: focusedOcc, preconverted: measured.tables[block.id],
                onLink: onLink
            )
            .padding(.vertical, BlockLayout.Document.tableOuterVerticalPadding)
            .id(block.id)

        case .codeBlock(let code, let language):
            CodeBlockView(
                code: code, language: language, theme: theme, fontScale: scale,
                searchText: searchText, focusedOccurrence: focusedOcc,
                onCopy: { copiedCode in
                    _ = DocumentClipboard.write(plain: copiedCode, rtf: nil)
                    onShowToast(l10n.copiedSummary(for: copiedCode))
                }
            )
            .padding(.leading, BlockLayout.Code.leadingInset(
                listIndent: block.listIndent,
                contentWidth: measured.table.contentWidth
            ))
            .padding(.vertical, BlockLayout.Document.codeOuterVerticalPadding)
            .id(block.id)

        case .image(let url, let alt, let width, let link):
            ImageBlockView(
                url: url, alt: alt, width: width, link: link, theme: theme,
                documentURL: noteURL, fontScale: scale, contentWidth: contentWidth,
                heightCache: heightCache, onEnlarge: { graphicPreview = $0 }, onLink: onLink
            )
            .padding(.vertical, BlockLayout.Document.imageOuterVerticalPadding)
            .id(block.id)

        case .imageRow(let images):
            ImageRowView(
                images: images, theme: theme, documentURL: noteURL, fontScale: scale,
                contentWidth: contentWidth, heightCache: heightCache,
                onEnlarge: { graphicPreview = $0 }, onLink: onLink
            )
            .padding(.vertical, BlockLayout.Document.imageOuterVerticalPadding)
            .id(block.id)

        case .blockquote(let content, let level):
            BlockquoteView(
                blockId: block.id, content: content, level: level, theme: theme,
                fontScale: scale, contentVersion: contentVersion, searchText: searchText,
                focusedOccurrence: focusedOcc, preconverted: measured.converted[block.id],
                onLink: onLink
            )
            .id(block.id)

        case .alert(let kind, let content):
            AlertBlockView(
                blockId: block.id, kind: kind, content: content, theme: theme,
                fontScale: scale, contentVersion: contentVersion, searchText: searchText,
                focusedOccurrence: focusedOcc, preconverted: measured.converted[block.id],
                onLink: onLink
            )
            .padding(.vertical, BlockLayout.Document.alertOuterVerticalPadding)
            .id(block.id)

        case .thinkCard(let content):
            ThinkCardView(
                blockId: block.id, content: content, theme: theme,
                fontScale: scale, contentVersion: contentVersion, searchText: searchText,
                focusedOccurrence: focusedOcc, preconverted: measured.converted[block.id],
                onLink: onLink
            )
            .padding(.vertical, BlockLayout.Document.alertOuterVerticalPadding)
            .id(block.id)

        case .heading(let level, let title, _):
            HeadingBlockView(
                id: block.id,
                level: level,
                title: title,
                theme: theme,
                fontScale: scale,
                contentVersion: contentVersion,
                searchText: searchText,
                focusedOccurrence: focusedOcc,
                onLink: onLink,
                onCopySection: {
                    if let entry = headings.first(where: { $0.id == block.id }),
                       let section = SectionExtractor.extractSection(from: rawText, entry: entry, headings: headings) {
                        _ = DocumentClipboard.write(plain: section, rtf: nil)
                        onShowToast(l10n.copiedSummary(for: section))
                    }
                },
                isReadingMode: layout == .readerOnly
            )
            .id(block.id)

        case .mathBlock(let latex):
            MathBlockView(
                latex: latex,
                theme: theme,
                fontScale: scale,
                alignment: mathAlignMode == .left ? .left : .center
            )
            .padding(.vertical, BlockLayout.Document.mathOuterVerticalPadding)
            .id(block.id)

        case .svgImage(let source):
            SVGBlockView(
                source: source, theme: theme, fontScale: scale,
                contentWidth: contentWidth, onEnlarge: { graphicPreview = $0 }
            )
            .padding(.vertical, BlockLayout.Document.imageOuterVerticalPadding)
            .id(block.id)

        case .mermaidDiagram(let source):
            MermaidBlockView(
                blockId: block.id, source: source, theme: theme,
                heightCache: heightCache, fontScale: scale,
                contentWidth: contentWidth, onEnlarge: { graphicPreview = $0 }
            )
            .id("\(block.id)|\(scale)|\(contentWidth)|\(theme.isDark)")
            .padding(.vertical, BlockLayout.Document.mermaidOuterVerticalPadding)
        }
    }

    private func selectableText(for block: MarkdownBlock, installedVersion: Int) -> NSAttributedString? {
        let scale = CGFloat(renderedFontScale)
        let theme = effectiveTheme
        let cached = installedVersion == contentVersion ? measured.converted[block.id] : nil
        switch block.content {
        case .text(let attributed):
            if let cached { return cached }
            return TextBlockView.makeNSAttributedString(
                from: attributed,
                hasInlineMath: BlockTextConverter.containsInlineMath(attributed),
                theme: theme, fontScale: scale
            )
        case .blockquote(let content, _):
            if let cached { return cached }
            let renderer = MarkdownRenderer(theme: theme, fontScale: scale)
            return BlockTextConverter.quotedBody(renderer.renderQuotedBody(content), renderer: renderer, math: .swiftMath)
        case .alert(_, let content), .thinkCard(let content):
            guard !content.isEmpty else { return nil }
            if let cached { return cached }
            let renderer = MarkdownRenderer(theme: theme, fontScale: scale)
            return BlockTextConverter.quotedBody(renderer.renderQuotedBody(content), renderer: renderer, math: .swiftMath)
        case .codeBlock(let code, _):
            return BlockTextConverter.plainCode(code, theme: theme, fontScale: scale)
        case .heading(let level, let title, _):
            if let cached { return cached }
            let renderer = MarkdownRenderer(theme: theme, fontScale: scale)
            return BlockTextConverter.headingTitle(renderer.renderHeader(title, level: level), level: level, renderer: renderer, math: .swiftMath)
        case .table:
            return selectableTable(for: block, installedVersion: installedVersion)?.string
        case .image, .imageRow, .svgImage, .mathBlock, .mermaidDiagram:
            return nil
        }
    }

    private func selectableTable(for block: MarkdownBlock, installedVersion: Int) -> TableText? {
        guard case .table(let headers, let rows, let alignments, let style) = block.content else { return nil }
        let scale = CGFloat(renderedFontScale)
        let theme = effectiveTheme
        if installedVersion == contentVersion, let table = measured.tables[block.id],
           table.matches(headers: headers, rows: rows, alignments: alignments, style: style, theme: theme, fontScale: scale) {
            return table
        }
        return TableTextBuilder.build(
            headers: headers, rows: rows, alignments: alignments, style: style,
            theme: theme, fontScale: scale, math: .swiftMath
        )
    }

    private func handleLink(_ url: URL) {
        if let fragment = url.fragment, url.scheme == nil || url.scheme == "" {
            if let target = headings.first(where: { HeadingAnchors.slug($0.title) == fragment.lowercased() }) {
                jumpToHeading(blockId: target.id, sourceLine: target.sourceLine)
                return
            }
        }
        if let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" || scheme == "mailto" {
            NSWorkspace.shared.open(url)
            return
        }
        if url.isFileURL || (url.scheme == nil && noteURL != nil) {
            let resolved: URL
            if url.isFileURL {
                resolved = url
            } else if let base = noteURL {
                resolved = URL(fileURLWithPath: url.path, relativeTo: base.deletingLastPathComponent()).standardizedFileURL
            } else {
                return
            }
            if NoteTextUtilities.isSupportedImportFile(resolved) && FileManager.default.fileExists(atPath: resolved.path) {
                DocumentOpener.open(resolved) { err in onShowToast(err) }
            }
        }
    }
}

/// §7.3 Empty shared folder stage card: three primary actions (Write a note, Import files, Paste AI answer)
/// plus subtle links to Invite people and open the exam-to-notes prompt.
struct EmptySharedFolderCardView: View {
    let palette: ClarityGlassPalette
    let isImporting: Bool
    let onWriteNote: () -> Void
    let onImportFiles: () -> Void
    let onPasteAIOutput: () -> Void
    let onInvitePeople: () -> Void
    let onOpenExamPrompt: () -> Void

    @ObservedObject private var l10n = ClarityL10n.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var accessibleProminentFill: Color {
        palette.isDark
            ? Color(red: 0.145, green: 0.388, blue: 0.922)
            : Color(red: 0.114, green: 0.392, blue: 0.847)
    }

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "person.2")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(palette.folderBlue)
                .accessibilityHidden(true)

            Text(l10n[.emptySharedFolderTitle])
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(palette.textPrimary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    primaryButtons
                }
                VStack(spacing: 8) {
                    primaryButtons
                }
            }

            HStack(spacing: 16) {
                Button(l10n[.emptySharedFolderInvitePeople], action: onInvitePeople)
                    .buttonStyle(.plain)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(palette.accentText)
                    .accessibilityIdentifier("empty-shared-invite-people-btn")

                Text("·")
                    .foregroundStyle(palette.textMuted)
                    .accessibilityHidden(true)

                Button(l10n[.emptySharedFolderExamPromptLink], action: onOpenExamPrompt)
                    .buttonStyle(.plain)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(palette.accentText)
                    .accessibilityIdentifier("empty-shared-exam-prompt-btn")
            }
            .padding(.top, 2)
        }
        .padding(28)
        .frame(maxWidth: 520)
        .background(palette.glassSurface, in: .rect(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(palette.border, lineWidth: 0.75)
        }
        .shadow(color: Color.black.opacity(palette.isDark ? 0.28 : 0.06), radius: 20, y: 8)
        .padding(.horizontal, 24)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: isImporting)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("empty-shared-folder-card")
    }

    @ViewBuilder
    private var primaryButtons: some View {
        Button(action: onWriteNote) {
            Label(l10n[.emptySharedFolderWriteNote], systemImage: "square.and.pencil")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(minHeight: 34)
                .background(accessibleProminentFill, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("empty-shared-write-note-btn")

        Button(action: onImportFiles) {
            Label(l10n[.emptySharedFolderImportFiles], systemImage: "square.and.arrow.down")
        }
        .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: false, height: 34))
        .disabled(isImporting)
        .accessibilityIdentifier("empty-shared-import-btn")

        Button(action: onPasteAIOutput) {
            Label(l10n[.emptySharedFolderPasteAI], systemImage: "doc.on.clipboard")
        }
        .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: false, height: 34))
        .accessibilityIdentifier("empty-shared-paste-ai-btn")
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
