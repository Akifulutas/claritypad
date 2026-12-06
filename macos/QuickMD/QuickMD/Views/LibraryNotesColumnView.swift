import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Column 2: Apple Notes List Rail

struct LibraryNotesColumnView: View {
    let headingTitle: String
    let visibleCount: Int
    let sections: [LibraryNotesSection]
    let folders: [LibraryFolder]
    let foldersById: [String: LibraryFolder]
    let isAllView: Bool
    let activeNoteId: String?
    @Binding var searchQuery: String
    let isFullScreen: Bool
    let palette: ClarityGlassPalette
    let onSelectNote: (String) -> Void
    let onRenameNote: (String, String) -> Void
    let onMoveNoteToFolder: (String, String) -> Void
    let onCreateFolderAndMove: (String, String) -> Void
    let onReorderNoteInFolder: (String, Int) -> Void
    let onMoveNoteStep: (String, Int) -> Void
    let onDeleteNote: (String) -> Void
    let onRevealNoteInFinder: (LibraryNote) -> Void
    var focusSearchTrigger: Int = 0
    var activeFolder: LibraryFolder? = nil
    var collaboratorsCount: Int = 1
    var unreadNoteIds: Set<String> = []
    var onOpenShareDialog: (() -> Void)? = nil
    var onOpenVersionHistory: ((LibraryNote) -> Void)? = nil
    var onCopyLinkToNote: ((LibraryNote) -> Void)? = nil
    var onCopyNoteForAI: ((LibraryNote) -> Void)? = nil
    var onPromptsForFolder: ((String) -> [SpacePromptTemplate])? = nil
    var onCopyPrompt: ((SpacePromptTemplate) -> Void)? = nil
    var onPasteAIOutputInFolder: ((String) -> Void)? = nil
    var onSendCopyMarkdown: ((LibraryNote) -> Void)? = nil
    var onSendCopyPDF: ((LibraryNote) -> Void)? = nil
    var onExportSuggestionFile: ((LibraryNote) -> Void)? = nil
    var onCompareConflict: ((LibraryNote) -> Void)? = nil

    @ObservedObject private var l10n = ClarityL10n.shared
    @State private var renamingNoteId: String?
    @State private var renameDraft: String = ""
    @State private var movingNoteId: String?
    @FocusState private var isListSearchFocused: Bool
    @StateObject private var swipeCoordinator = NotesSwipeCoordinator()

    var body: some View {
        VStack(spacing: 0) {
            Color.clear
                .frame(height: isFullScreen ? 4 : 52)

            if SharedSpacesFeatureGate.isActive,
               !isAllView,
               let activeFolder,
               activeFolder.isSharedSpace {
                Button {
                    onOpenShareDialog?()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(activeFolder.name)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)
                        Text(l10n.sharedWithPeopleCount(max(1, collaboratorsCount)))
                            .font(.system(size: 11))
                            .foregroundStyle(palette.folderBlue)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.top, 2)
                .padding(.bottom, 6)
                .help(l10n.shareDialogTitle(for: activeFolder.name))
                .accessibilityIdentifier("notes-shared-folder-header")
            }

            searchBar
                .padding(.horizontal, 10)
                .padding(.top, 2)
                .padding(.bottom, 6)

            if sections.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(sections) { section in
                            Section {
                                ForEach(Array(section.notes.enumerated()), id: \.element.id) { idx, note in
                                    let hasNext = idx + 1 < section.notes.count
                                    let nextNoteId = hasNext ? section.notes[idx + 1].id : nil
                                    let isSearchEmpty = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    NoteCardRowView(
                                        note: note,
                                        folderName: foldersById[note.folderId]?.name,
                                        showFolderPill: isAllView,
                                        allowReorder: !isAllView && isSearchEmpty,
                                        allowDragReorder: isSearchEmpty,
                                        isSelected: activeNoteId == note.id,
                                        showsBottomDivider: hasNext && activeNoteId != note.id && activeNoteId != nextNoteId,
                                        isRenaming: renamingNoteId == note.id,
                                        renameDraft: renamingNoteId == note.id ? $renameDraft : .constant(note.title),
                                        isMovingPopoverPresented: Binding(
                                            get: { movingNoteId == note.id },
                                            set: { shown in movingNoteId = shown ? note.id : nil }
                                        ),
                                        folders: folders,
                                        palette: palette,
                                        swipeCoordinator: swipeCoordinator,
                                        swipeState: swipeCoordinator.state(for: note.id),
                                        onSelect: {
                                            swipeCoordinator.closeAll()
                                            onSelectNote(note.id)
                                        },
                                        onBeginRename: {
                                            swipeCoordinator.closeAll()
                                            isListSearchFocused = false
                                            renameDraft = note.title
                                            renamingNoteId = note.id
                                        },
                                        onCommitRename: {
                                            guard !isListSearchFocused else {
                                                renamingNoteId = nil
                                                return
                                            }
                                            let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                                            if !trimmed.isEmpty {
                                                onRenameNote(note.id, trimmed)
                                            }
                                            renamingNoteId = nil
                                        },
                                        onCancelRename: { renamingNoteId = nil },
                                        onMoveStep: { delta in onMoveNoteStep(note.id, delta) },
                                        onMoveToFolder: { targetId in
                                            movingNoteId = nil
                                            onMoveNoteToFolder(note.id, targetId)
                                        },
                                        onCreateFolderAndMove: { folderName in
                                            movingNoteId = nil
                                            onCreateFolderAndMove(note.id, folderName)
                                        },
                                        onDropReorder: { draggedNoteId in
                                            if isAllView {
                                                _ = LibraryStore.shared.reorderNote(
                                                    draggedNoteId,
                                                    relativeTo: note.id,
                                                    inAllNotes: true
                                                )
                                            } else {
                                                onReorderNoteInFolder(draggedNoteId, idx)
                                            }
                                        },
                                        onRevealInFinder: { onRevealNoteInFinder(note) },
                                        onDelete: {
                                            swipeCoordinator.closeAll(animated: false)
                                            onDeleteNote(note.id)
                                        },
                                        isInSharedSpace: SharedSpacesFeatureGate.isActive && (foldersById[note.folderId]?.isSharedSpace == true),
                                        isUnread: SharedSpacesFeatureGate.isActive && unreadNoteIds.contains(note.id),
                                        prompts: (SharedSpacesFeatureGate.isActive && foldersById[note.folderId]?.isSharedSpace == true)
                                            ? (onPromptsForFolder?(note.folderId) ?? [])
                                            : [],
                                        onOpenVersionHistory: onOpenVersionHistory.map { cb in { cb(note) } },
                                        onCopyLinkToNote: onCopyLinkToNote.map { cb in { cb(note) } },
                                        onCopyNoteForAI: onCopyNoteForAI.map { cb in { cb(note) } },
                                        onCopyPrompt: onCopyPrompt,
                                        onPasteAIOutput: onPasteAIOutputInFolder.map { cb in { cb(note.folderId) } },
                                        onSendCopyMarkdown: onSendCopyMarkdown.map { cb in { cb(note) } },
                                        onSendCopyPDF: onSendCopyPDF.map { cb in { cb(note) } },
                                        onExportSuggestionFile: onExportSuggestionFile.map { cb in { cb(note) } },
                                        onCompareConflict: onCompareConflict.map { cb in { cb(note) } }
                                    )
                                }
                            } header: {
                                if let title = section.title {
                                    Text(l10n.uppercased(l10n.dateGroupTitle(rawKey: title)))
                                        .font(.system(size: 10, weight: .semibold))
                                        .tracking(0.5)
                                        .foregroundStyle(palette.textMuted)
                                        .padding(.horizontal, 8)
                                        .padding(.top, 8)
                                        .padding(.bottom, 3)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 12)
                }
                .clipped()
                .scrollIndicators(.hidden)
                .background(NotesSwipeMonitorAnchor(coordinator: swipeCoordinator))
            }
        }
        .onChange(of: isListSearchFocused) { focused in
            if focused {
                renamingNoteId = nil
            }
        }
        .onChange(of: focusSearchTrigger) { _ in
            renamingNoteId = nil
            DispatchQueue.main.async {
                isListSearchFocused = true
            }
        }
        .onChange(of: searchQuery) { _ in
            renamingNoteId = nil
            swipeCoordinator.closeAll(animated: false)
        }
        .onChange(of: sections.flatMap { $0.notes.map(\.id) }) { _ in
            swipeCoordinator.closeAll(animated: false)
        }
        .onDisappear {
            swipeCoordinator.stopMonitoring()
        }
        .background {
            palette.glassPanel
                .ignoresSafeArea(.container, edges: .top)
        }
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(palette.border)
                .frame(width: 1)
                .ignoresSafeArea(.container, edges: .top)
        }
        .accessibilityIdentifier("library-notes-column")
    }

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(palette.textMuted)

            TextField(l10n[.searchNotesPlaceholder], text: $searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(palette.textPrimary)
                .focused($isListSearchFocused)

            if !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(palette.textMuted)
                }
                .buttonStyle(.plain)
                .help(l10n[.clearSearch])
                .accessibilityLabel(l10n[.clearSearch])
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(palette.glassInput.opacity(0.9), in: Capsule())
        .overlay {
            Capsule().strokeBorder(palette.border.opacity(0.6), lineWidth: 0.5)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Spacer()
            Text(searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? l10n[.noNotesInFolder] : l10n[.noMatchingNotes])
                .font(.system(size: 12))
                .foregroundStyle(palette.textMuted)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct NoteCardRowView: View {
    let note: LibraryNote
    let folderName: String?
    let showFolderPill: Bool
    let allowReorder: Bool
    let allowDragReorder: Bool
    let isSelected: Bool
    let showsBottomDivider: Bool
    let isRenaming: Bool
    @Binding var renameDraft: String
    @Binding var isMovingPopoverPresented: Bool
    let folders: [LibraryFolder]
    let palette: ClarityGlassPalette
    let swipeCoordinator: NotesSwipeCoordinator
    @ObservedObject var swipeState: RowSwipeState
    let onSelect: () -> Void
    let onBeginRename: () -> Void
    let onCommitRename: () -> Void
    let onCancelRename: () -> Void
    let onMoveStep: (Int) -> Void
    let onMoveToFolder: (String) -> Void
    let onCreateFolderAndMove: (String) -> Void
    let onDropReorder: @MainActor (String) -> Void
    let onRevealInFinder: () -> Void
    let onDelete: () -> Void
    let isInSharedSpace: Bool
    let isUnread: Bool
    let prompts: [SpacePromptTemplate]
    let onOpenVersionHistory: (() -> Void)?
    let onCopyLinkToNote: (() -> Void)?
    let onCopyNoteForAI: (() -> Void)?
    let onCopyPrompt: ((SpacePromptTemplate) -> Void)?
    let onPasteAIOutput: (() -> Void)?
    let onSendCopyMarkdown: (() -> Void)?
    let onSendCopyPDF: (() -> Void)?
    let onExportSuggestionFile: (() -> Void)?
    let onCompareConflict: (() -> Void)?

    @ObservedObject private var l10n = ClarityL10n.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    @State private var isDropTargeted = false
    @FocusState private var isRenameFocused: Bool

    var body: some View {
        ZStack(alignment: .trailing) {
            if swipeState.offsetX < -1 {
                swipeDeleteAction
            }

            cardContent
                .offset(x: swipeState.offsetX)
        }
        .clipped()
        .overlay(alignment: .bottom) {
            if showsBottomDivider && !isSelected && !isHovered && swipeState.offsetX > -1 {
                Rectangle()
                    .fill(palette.border.opacity(0.55))
                    .frame(height: 0.5)
                    .padding(.leading, 10)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .onHover { hovered in
            isHovered = hovered
            swipeCoordinator.setHovered(hovered, noteId: note.id)
        }
        .onDisappear {
            isHovered = false
            swipeCoordinator.setHovered(false, noteId: note.id)
        }
        .background(
            NoteRowSwipeBoundsAnchor(
                noteId: note.id,
                allowSwipe: !isRenaming,
                coordinator: swipeCoordinator,
                onDelete: onDelete
            )
        )
        .popover(isPresented: $isMovingPopoverPresented, arrowEdge: .trailing) {
            MoveNotePopoverView(
                folders: folders,
                currentFolderId: note.folderId,
                palette: palette,
                onSelectFolder: onMoveToFolder,
                onCreateFolderAndMove: onCreateFolderAndMove
            )
        }
    }

    private var swipeDeleteAction: some View {
        let revealProgress = min(max(-swipeState.offsetX / abs(NoteSwipePhysics.revealOffset), 0), 1)
        let isFullSwipeArmed = swipeState.offsetX <= NoteSwipePhysics.fullDeleteThreshold
        let pillWidth: CGFloat = isFullSwipeArmed ? max(34, -swipeState.offsetX - 18) : 34

        return HStack(spacing: 0) {
            Spacer(minLength: 0)
            Button(action: onDelete) {
                ZStack {
                    Capsule()
                        .fill(Color(nsColor: .systemRed))
                        .frame(width: pillWidth, height: 34)
                    Image(systemName: isFullSwipeArmed ? "trash.fill" : "trash")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(l10n[.deleteNote])
            .accessibilityLabel(l10n[.deleteNote])
            .accessibilityIdentifier("swipe-delete-note-\(note.id)")
            .padding(.trailing, 8)
            .scaleEffect(0.55 + 0.45 * revealProgress)
            .opacity(revealProgress)
            .allowsHitTesting(swipeState.offsetX <= NoteSwipePhysics.openThreshold)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isFullSwipeArmed)
        }
    }

    private var cardContent: some View {
        VStack(alignment: .leading, spacing: 4) {
            if isRenaming {
                TextField(l10n[.noteTitlePlaceholder], text: $renameDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(palette.glassInput, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(palette.accent, lineWidth: 1)
                    }
                    .focused($isRenameFocused)
                    .onAppear {
                        DispatchQueue.main.async {
                            if isRenaming {
                                isRenameFocused = true
                            }
                        }
                    }
                    .onSubmit(onCommitRename)
                    .onExitCommand(perform: onCancelRename)
                    .onChange(of: isRenameFocused) { focused in
                        if !focused && isRenaming {
                            onCommitRename()
                        }
                    }
            } else {
                HStack(spacing: 6) {
                    if isUnread {
                        Circle()
                            .fill(palette.folderBlue)
                            .frame(width: 6.5, height: 6.5)
                            .accessibilityHidden(true)
                    }
                    Text((!note.titleManual && note.title == NoteTextUtilities.defaultNoteTitle) ? l10n[.newNote] : note.title)
                        .font(.system(size: 13, weight: isUnread ? .bold : .semibold))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }

            HStack(spacing: 6) {
                Text(l10n.formatTimestamp(note.updatedAt))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(palette.textMuted)

                Text(note.snippet == NoteTextUtilities.emptySnippetText ? l10n[.emptyNoteSnippet] : note.snippet)
                    .font(.system(size: 11))
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            if showFolderPill, let folderName {
                HStack(spacing: 4) {
                    Image(systemName: isInSharedSpace ? "person.2" : "folder")
                        .font(.system(size: 9))
                    Text(folderName)
                        .font(.system(size: 10, weight: .medium))
                        .lineLimit(1)
                }
                .foregroundStyle(palette.textMuted)
                .padding(.top, 1)
            }

            if isInSharedSpace, let pathLabel = note.sharedDisplayPathLabel, !pathLabel.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "folder")
                        .font(.system(size: 9))
                    Text(pathLabel)
                        .font(.system(size: 10, weight: .regular))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .foregroundStyle(palette.textMuted)
                .padding(.top, 1)
            } else if isInSharedSpace, let lastAuthor = note.remote?.lastEditedByName, !lastAuthor.isEmpty {
                Text(note.remote?.lastEditedBySelf == true ? l10n[.youAuthorName] : lastAuthor)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(palette.textMuted)
                    .lineLimit(1)
                    .padding(.top, 1)
            }

            if isInSharedSpace && note.pendingSuggestionSentAt != nil {
                Text(l10n[.suggestedWaiting])
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(palette.accentText)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(palette.accentSurface, in: Capsule())
                    .padding(.top, 2)
            }

            if isInSharedSpace && note.isConflictNote {
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9))
                        .accessibilityHidden(true)
                    Text(l10n[.twoVersionsCompare])
                        .font(.system(size: 10, weight: .medium))
                        .lineLimit(1)
                }
                .foregroundStyle(palette.isDark ? Color.orange : Color(red: 0.706, green: 0.325, blue: 0.035))
                .padding(.top, 1)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(backgroundFill, in: .rect(cornerRadius: 10, style: .continuous))
        .overlay(alignment: .top) {
            if isDropTargeted {
                Capsule()
                    .fill(palette.accent)
                    .frame(height: 2)
                    .padding(.horizontal, 6)
                    .allowsHitTesting(false)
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
        .onDrag {
            NSItemProvider(object: note.id as NSString)
        }
        .onDrop(
            of: [.plainText, .text],
            delegate: NoteReorderDropDelegate(
                targetNoteId: note.id,
                canReorder: allowDragReorder,
                isTargeted: $isDropTargeted,
                onDropReorder: onDropReorder
            )
        )
        .contextMenu {
            if isInSharedSpace {
                // §4.5 Note in shared folder: frequent first, destructive last
                if note.isConflictNote, let onCompareConflict {
                    Button(l10n[.twoVersionsCompare], action: onCompareConflict)
                }
                if let onCopyLinkToNote {
                    Button(l10n[.copyLinkToNote], action: onCopyLinkToNote)
                }
                if let onOpenVersionHistory {
                    Button(l10n[.versionHistory], action: onOpenVersionHistory)
                }

                Menu(l10n[.useWithAI]) {
                    if let onCopyNoteForAI {
                        Button(l10n[.copyForAI], action: onCopyNoteForAI)
                    }
                    if !prompts.isEmpty, let onCopyPrompt {
                        Menu(l10n[.promptsMenu]) {
                            ForEach(prompts) { prompt in
                                Button(l10n.spacePromptDisplayName(fileName: prompt.name)) {
                                    onCopyPrompt(prompt)
                                }
                            }
                        }
                    }
                    if let onPasteAIOutput {
                        Button(l10n[.pasteAIOutputAsNote], action: onPasteAIOutput)
                    }
                }

                Menu(l10n[.sendCopy]) {
                    if let onSendCopyMarkdown {
                        Button(l10n[.markdownFile], action: onSendCopyMarkdown)
                    }
                    if let onSendCopyPDF {
                        Button(l10n[.pdfFile], action: onSendCopyPDF)
                    }
                    if let onExportSuggestionFile {
                        Button(l10n[.suggestionFileForNoAccount], action: onExportSuggestionFile)
                    }
                }

                Divider()
                Button(l10n[.rename], action: onBeginRename)
                Button(l10n[.moveToFolder]) { isMovingPopoverPresented = true }
                if allowReorder {
                    Button(l10n[.moveUp]) { onMoveStep(-1) }
                    Button(l10n[.moveDown]) { onMoveStep(1) }
                }
                Button(l10n[.revealInFinder], action: onRevealInFinder)
                Divider()
                Button(note.isExternalFile ? l10n[.unlinkFromLibrary] : l10n[.deleteNote], role: .destructive, action: onDelete)
            } else {
                // §4.5 Note in local folder: existing items + Send a Copy ▸, destructive last
                Button(l10n[.rename], action: onBeginRename)
                Button(l10n[.moveToFolder]) { isMovingPopoverPresented = true }
                if allowReorder {
                    Button(l10n[.moveUp]) { onMoveStep(-1) }
                    Button(l10n[.moveDown]) { onMoveStep(1) }
                }
                if onSendCopyMarkdown != nil || onSendCopyPDF != nil {
                    Divider()
                    Menu(l10n[.sendCopy]) {
                        if let onSendCopyMarkdown {
                            Button(l10n[.markdownFile], action: onSendCopyMarkdown)
                        }
                        if let onSendCopyPDF {
                            Button(l10n[.pdfFile], action: onSendCopyPDF)
                        }
                    }
                }
                Divider()
                Button(l10n[.revealInFinder], action: onRevealInFinder)
                Divider()
                Button(note.isExternalFile ? l10n[.unlinkFromLibrary] : l10n[.deleteNote], role: .destructive, action: onDelete)
            }
        }
    }

    private var backgroundFill: Color {
        if isSelected {
            return palette.isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.08)
        }
        if isHovered { return palette.glassSurface.opacity(0.68) }
        return .clear
    }
}

private struct NoteReorderDropDelegate: DropDelegate {
    let targetNoteId: String
    let canReorder: Bool
    @Binding var isTargeted: Bool
    let onDropReorder: @MainActor (String) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        canReorder && info.hasItemsConforming(to: [.plainText, .text])
    }

    func dropEntered(info: DropInfo) {
        isTargeted = validateDrop(info: info)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        let valid = validateDrop(info: info)
        if isTargeted != valid {
            isTargeted = valid
        }
        return DropProposal(operation: valid ? .move : .cancel)
    }

    func dropExited(info: DropInfo) {
        isTargeted = false
    }

    func performDrop(info: DropInfo) -> Bool {
        isTargeted = false
        guard validateDrop(info: info),
              let provider = info.itemProviders(for: [.plainText, .text]).first else {
            return false
        }
        let targetId = targetNoteId
        let handleDrop = onDropReorder
        provider.loadObject(ofClass: NSString.self) { item, _ in
            guard let draggedId = item as? String,
                  draggedId.hasPrefix("nte_"),
                  draggedId != targetId else {
                return
            }
            Task { @MainActor in
                handleDrop(draggedId)
            }
        }
        return true
    }
}

// MARK: - Trackpad Horizontal Swipe Coordinator

private final class RowSwipeState: ObservableObject {
    @Published var offsetX: CGFloat = 0
}

private final class NotesSwipeCoordinator: ObservableObject {
    private enum GestureAxis {
        case undecided
        case vertical
        case horizontal
    }

    private struct AnchorEntry {
        weak var view: NSView?
        var allowSwipe: Bool
        var onDelete: () -> Void
    }

    private var states: [String: RowSwipeState] = [:]
    private var anchors: [String: AnchorEntry] = [:]
    private weak var hostView: NSView?
    private var monitor: Any?

    private var revealedNoteId: String?
    private var hoveredNoteId: String?
    private var trackingAxis: GestureAxis = .undecided
    private var trackingNoteId: String?
    private var gestureStartOffset: CGFloat = 0
    private var crossedFullDeleteHaptic = false

    deinit {
        stopMonitoring()
    }

    func state(for noteId: String) -> RowSwipeState {
        if let existing = states[noteId] {
            return existing
        }
        let created = RowSwipeState()
        states[noteId] = created
        return created
    }

    func setHovered(_ hovered: Bool, noteId: String) {
        if hovered {
            hoveredNoteId = noteId
        } else if hoveredNoteId == noteId {
            hoveredNoteId = nil
        }
    }

    func registerAnchor(noteId: String, view: NSView, allowSwipe: Bool, onDelete: @escaping () -> Void) {
        anchors[noteId] = AnchorEntry(view: view, allowSwipe: allowSwipe, onDelete: onDelete)
    }

    func unregisterAnchor(noteId: String, view: NSView) {
        if let existing = anchors[noteId], existing.view === view || existing.view == nil {
            anchors.removeValue(forKey: noteId)
            if hoveredNoteId == noteId {
                hoveredNoteId = nil
            }
        }
    }

    func pruneDetachedAnchors() {
        let staleIds = anchors.compactMap { noteId, entry -> String? in
            guard let view = entry.view, view.window != nil else { return noteId }
            return nil
        }
        for noteId in staleIds {
            anchors.removeValue(forKey: noteId)
            if hoveredNoteId == noteId {
                hoveredNoteId = nil
            }
        }
    }

    func attach(hostView: NSView) {
        self.hostView = hostView
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            self?.handleScrollWheel(event) ?? event
        }
    }

    func detach(hostView: NSView) {
        guard self.hostView === hostView else { return }
        self.hostView = nil
        stopMonitoring()
        pruneDetachedAnchors()
    }

    func stopMonitoring() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        trackingAxis = .undecided
        trackingNoteId = nil
        hoveredNoteId = nil
    }

    func closeAll(animated: Bool = true) {
        trackingAxis = .undecided
        trackingNoteId = nil
        guard let revealedNoteId else { return }
        self.revealedNoteId = nil
        close(noteId: revealedNoteId, animated: animated)
    }

    private func close(noteId: String, animated: Bool) {
        let rowState = state(for: noteId)
        guard rowState.offsetX != 0 else { return }
        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                rowState.offsetX = 0
            }
        } else {
            rowState.offsetX = 0
        }
    }

    private func resolvedWindowPoint(for event: NSEvent, in hostWindow: NSWindow) -> NSPoint {
        let livePoint = hostWindow.mouseLocationOutsideOfEventStream
        let windowBounds = NSRect(origin: .zero, size: hostWindow.frame.size)
        if livePoint.x.isFinite, livePoint.y.isFinite, windowBounds.contains(livePoint) {
            return livePoint
        }
        return event.locationInWindow
    }

    private func isAnchorEligible(
        _ entry: AnchorEntry,
        hostWindow: NSWindow,
        atWindowPoint windowPoint: NSPoint
    ) -> (view: NSView, localPoint: NSPoint)? {
        guard entry.allowSwipe,
              let view = entry.view,
              view.window === hostWindow,
              !view.isHiddenOrHasHiddenAncestor
        else {
            return nil
        }

        let visibleRect = view.visibleRect
        guard !visibleRect.isEmpty else {
            return nil
        }

        let localPoint = view.convert(windowPoint, from: nil)
        guard NSPointInRect(localPoint, view.bounds),
              visibleRect.contains(localPoint)
        else {
            return nil
        }

        return (view, localPoint)
    }

    private func hitNoteId(atWindowPoint windowPoint: NSPoint) -> String? {
        guard let hostWindow = hostView?.window else { return nil }

        if let hoveredNoteId,
           let hoveredEntry = anchors[hoveredNoteId],
           isAnchorEligible(hoveredEntry, hostWindow: hostWindow, atWindowPoint: windowPoint) != nil {
            return hoveredNoteId
        }

        var bestMatch: (noteId: String, verticalDistance: CGFloat)?
        for (noteId, entry) in anchors {
            guard let hit = isAnchorEligible(entry, hostWindow: hostWindow, atWindowPoint: windowPoint) else {
                continue
            }
            let verticalDistance = abs(hit.localPoint.y - hit.view.bounds.midY)
            if let current = bestMatch {
                if verticalDistance < current.verticalDistance ||
                    (verticalDistance == current.verticalDistance && noteId < current.noteId) {
                    bestMatch = (noteId, verticalDistance)
                }
            } else {
                bestMatch = (noteId, verticalDistance)
            }
        }
        return bestMatch?.noteId
    }

    private func handleScrollWheel(_ event: NSEvent) -> NSEvent? {
        guard let hostView, let hostWindow = hostView.window, event.window === hostWindow else {
            return event
        }
        guard event.hasPreciseScrollingDeltas else {
            return event
        }
        guard event.momentumPhase == [] else {
            return event
        }

        switch event.phase {
        case .mayBegin:
            return event

        case .began:
            let windowPoint = resolvedWindowPoint(for: event, in: hostWindow)
            let pointInHost = hostView.convert(windowPoint, from: nil)
            guard !hostView.visibleRect.isEmpty, hostView.visibleRect.contains(pointInHost) else {
                trackingAxis = .vertical
                trackingNoteId = nil
                return event
            }
            trackingAxis = .undecided
            trackingNoteId = hitNoteId(atWindowPoint: windowPoint)
            gestureStartOffset = trackingNoteId.map { state(for: $0).offsetX } ?? 0
            crossedFullDeleteHaptic = false
            return event

        case .changed:
            if trackingAxis == .undecided && trackingNoteId == nil {
                let windowPoint = resolvedWindowPoint(for: event, in: hostWindow)
                let pointInHost = hostView.convert(windowPoint, from: nil)
                if !hostView.visibleRect.isEmpty, hostView.visibleRect.contains(pointInHost) {
                    trackingNoteId = hitNoteId(atWindowPoint: windowPoint)
                    gestureStartOffset = trackingNoteId.map { state(for: $0).offsetX } ?? 0
                    crossedFullDeleteHaptic = false
                }
            }

            if trackingAxis == .undecided {
                let dx = event.scrollingDeltaX
                let dy = event.scrollingDeltaY
                if abs(dx) < 0.8 && abs(dy) < 0.8 {
                    return event
                }
                if abs(dy) >= abs(dx) * 1.15 {
                    trackingAxis = .vertical
                    trackingNoteId = nil
                    if revealedNoteId != nil {
                        closeAll(animated: true)
                    }
                    return event
                }
                guard let noteId = trackingNoteId else {
                    trackingAxis = .vertical
                    return event
                }
                trackingAxis = .horizontal
                if let openId = revealedNoteId, openId != noteId {
                    revealedNoteId = nil
                    close(noteId: openId, animated: true)
                }
            }

            guard trackingAxis == .horizontal, let noteId = trackingNoteId else {
                return event
            }
            let deltaX = NoteSwipePhysics.physicalHorizontalDelta(
                scrollingDeltaX: event.scrollingDeltaX,
                isDirectionInvertedFromDevice: event.isDirectionInvertedFromDevice
            )
            let rowState = state(for: noteId)
            let next = NoteSwipePhysics.clampedOffset(from: rowState.offsetX, adding: deltaX)
            let armed = next <= NoteSwipePhysics.fullDeleteThreshold
            if armed != crossedFullDeleteHaptic {
                crossedFullDeleteHaptic = armed
                NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
            }
            rowState.offsetX = next
            return nil

        case .ended, .cancelled:
            guard trackingAxis == .horizontal, let noteId = trackingNoteId else {
                trackingAxis = .undecided
                trackingNoteId = nil
                return event
            }
            let rowState = state(for: noteId)
            let outcome = NoteSwipePhysics.outcomeOnRelease(
                offsetX: rowState.offsetX,
                startedOpen: gestureStartOffset <= NoteSwipePhysics.openThreshold
            )
            trackingAxis = .undecided
            trackingNoteId = nil
            crossedFullDeleteHaptic = false

            switch outcome {
            case .triggerDelete:
                revealedNoteId = nil
                rowState.offsetX = 0
                anchors[noteId]?.onDelete()
            case .open:
                revealedNoteId = noteId
                if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    rowState.offsetX = NoteSwipePhysics.revealOffset
                } else {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                        rowState.offsetX = NoteSwipePhysics.revealOffset
                    }
                }
            case .closed:
                if revealedNoteId == noteId {
                    revealedNoteId = nil
                }
                if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    rowState.offsetX = 0
                } else {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                        rowState.offsetX = 0
                    }
                }
            }
            return nil

        default:
            return event
        }
    }
}

private struct NotesSwipeMonitorAnchor: NSViewRepresentable {
    let coordinator: NotesSwipeCoordinator

    func makeNSView(context: Context) -> SwipeMonitorHostView {
        let view = SwipeMonitorHostView()
        view.coordinator = coordinator
        return view
    }

    func updateNSView(_ nsView: SwipeMonitorHostView, context: Context) {
        nsView.coordinator = coordinator
        if nsView.window != nil {
            coordinator.attach(hostView: nsView)
        }
    }

    static func dismantleNSView(_ nsView: SwipeMonitorHostView, coordinator: ()) {
        nsView.coordinator?.detach(hostView: nsView)
        nsView.coordinator = nil
    }

    final class SwipeMonitorHostView: NSView {
        weak var coordinator: NotesSwipeCoordinator?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil {
                coordinator?.attach(hostView: self)
            } else {
                coordinator?.detach(hostView: self)
            }
        }
    }
}

private struct NoteRowSwipeBoundsAnchor: NSViewRepresentable {
    let noteId: String
    let allowSwipe: Bool
    let coordinator: NotesSwipeCoordinator
    let onDelete: () -> Void

    func makeNSView(context: Context) -> SwipeBoundsHostView {
        let view = SwipeBoundsHostView()
        view.coordinator = coordinator
        view.noteId = noteId
        view.allowSwipe = allowSwipe
        view.onDelete = onDelete
        coordinator.registerAnchor(noteId: noteId, view: view, allowSwipe: allowSwipe, onDelete: onDelete)
        return view
    }

    func updateNSView(_ nsView: SwipeBoundsHostView, context: Context) {
        if nsView.noteId != noteId {
            coordinator.unregisterAnchor(noteId: nsView.noteId, view: nsView)
        }
        nsView.coordinator = coordinator
        nsView.noteId = noteId
        nsView.allowSwipe = allowSwipe
        nsView.onDelete = onDelete
        coordinator.registerAnchor(noteId: noteId, view: nsView, allowSwipe: allowSwipe, onDelete: onDelete)
    }

    static func dismantleNSView(_ nsView: SwipeBoundsHostView, coordinator: ()) {
        nsView.coordinator?.unregisterAnchor(noteId: nsView.noteId, view: nsView)
        nsView.coordinator?.pruneDetachedAnchors()
        nsView.coordinator = nil
        nsView.onDelete = {}
    }

    final class SwipeBoundsHostView: NSView {
        weak var coordinator: NotesSwipeCoordinator?
        var noteId: String = ""
        var allowSwipe: Bool = true
        var onDelete: () -> Void = {}

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let coordinator else { return }
            if window != nil {
                if !noteId.isEmpty {
                    coordinator.registerAnchor(
                        noteId: noteId,
                        view: self,
                        allowSwipe: allowSwipe,
                        onDelete: onDelete
                    )
                }
            } else {
                coordinator.unregisterAnchor(noteId: noteId, view: self)
                coordinator.pruneDetachedAnchors()
            }
        }

        deinit {
            coordinator?.unregisterAnchor(noteId: noteId, view: self)
        }
    }
}
