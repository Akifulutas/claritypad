import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Column 1: Apple Notes Folders Rail

struct LibraryFoldersColumnView: View {
    let folders: [LibraryFolder]
    let folderCounts: [String: Int]
    let totalNoteCount: Int
    let isAllView: Bool
    let activeFolderId: String?
    let canDeleteFolder: (String) -> Bool
    let isFullScreen: Bool
    let palette: ClarityGlassPalette
    @Binding var showNewFolderPrompt: Bool
    @Binding var newFolderDraft: String
    let onToggleSidebar: () -> Void
    let onNewFolder: () -> Void
    let onCommitNewFolder: () -> Void
    let onSelectAllNotes: () -> Void
    let onSelectFolder: (String) -> Void
    let onRenameFolder: (String, String) -> Void
    let onDeleteFolder: (String) -> Void
    let onMoveNoteToFolder: (String, String) -> Void

    @ObservedObject private var l10n = ClarityL10n.shared
    @State private var renamingFolderId: String?
    @State private var renameDraft: String = ""
    @FocusState private var isNewFolderFieldFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                LibraryWindowDragHandle()
                    .frame(minWidth: isFullScreen ? 8 : 80, maxWidth: .infinity, maxHeight: .infinity)

                Button(action: onNewFolder) {
                    Image(systemName: "folder.badge.plus")
                }
                .buttonStyle(ClarityIconButtonStyle(palette: palette, size: 36))
                .help(l10n[.newFolderShortcutHelp])
                .accessibilityLabel(l10n[.newFolder])
                .popover(isPresented: $showNewFolderPrompt, arrowEdge: .bottom) {
                    newFolderPopover
                }

                Button(action: onToggleSidebar) {
                    Image(systemName: "sidebar.leading")
                }
                .buttonStyle(ClarityIconButtonStyle(palette: palette, size: 36))
                .help(l10n[.hideSidebarHelp])
                .accessibilityLabel(l10n[.toggleSidebar])
            }
            .padding(.trailing, 10)
            .frame(height: 52)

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

                    ForEach(folders) { folder in
                        FolderRowView(
                            folder: folder,
                            count: folderCounts[folder.id, default: 0],
                            isSelected: !isAllView && activeFolderId == folder.id,
                            canDelete: canDeleteFolder(folder.id),
                            isRenaming: renamingFolderId == folder.id,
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
                            }
                        )
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 4)
                .padding(.bottom, 12)
            }
            .scrollIndicators(.hidden)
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

    private var newFolderPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(l10n[.newFolder])
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(palette.textPrimary)

            TextField(l10n[.folderNamePlaceholder], text: $newFolderDraft)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(palette.glassInput, in: .rect(cornerRadius: 8, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(palette.border, lineWidth: 0.75)
                }
                .focused($isNewFolderFieldFocused)
                .onAppear {
                    DispatchQueue.main.async {
                        isNewFolderFieldFocused = true
                    }
                }
                .onSubmit(onCommitNewFolder)

            HStack {
                Button(l10n[.cancel]) {
                    showNewFolderPrompt = false
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 26))

                Spacer()

                Button(l10n[.create]) {
                    onCommitNewFolder()
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 26))
                .disabled(newFolderDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(14)
        .frame(width: 240)
        .background(palette.canvas)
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
    let isSelected: Bool
    let canDelete: Bool
    let isRenaming: Bool
    @Binding var renameDraft: String
    let palette: ClarityGlassPalette
    let onSelect: () -> Void
    let onBeginRename: () -> Void
    let onCommitRename: () -> Void
    let onCancelRename: () -> Void
    let onDelete: () -> Void
    let onDropNoteId: (String) -> Void

    @ObservedObject private var l10n = ClarityL10n.shared
    @State private var isHovered = false
    @State private var isDropTargeted = false
    @FocusState private var isNameFieldFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: isSelected ? "folder.fill" : "folder")
                .font(.system(size: 13))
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

            if canDelete && isHovered && !isRenaming {
                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .font(.system(size: 11))
                        .foregroundStyle(palette.textMuted)
                }
                .buttonStyle(.plain)
                .help(l10n[.deleteFolderTooltip])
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
            Button(l10n[.rename], action: onBeginRename)
            if canDelete {
                Divider()
                Button(l10n[.deleteFolder], role: .destructive, action: onDelete)
            }
        }
        .onDrop(of: [.plainText, .text], isTargeted: $isDropTargeted) { providers in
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

    private var backgroundFill: Color {
        if isDropTargeted { return palette.accentSurface }
        if isSelected { return palette.neutralSelectionFill }
        if isHovered { return palette.glassSurface.opacity(0.65) }
        return .clear
    }
}
