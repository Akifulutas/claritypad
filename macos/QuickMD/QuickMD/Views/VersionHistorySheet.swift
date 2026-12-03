import AppKit
import SwiftUI

// MARK: - §5.8 Right-Side Stage Version History Panel & Legacy Modal Compatibility

/// Right-side Stage panel showing day-grouped version history (`Today` / `Yesterday` / date)
/// alongside live stage rendering and 1-click `Restore this version` + `Close` (`Esc`).
struct VersionHistoryStageView: View {
    let noteId: String
    var isFullScreen: Bool = false
    var onShowToast: ((String) -> Void)? = nil
    let onClose: () -> Void

    @ObservedObject private var store = LibraryStore.shared
    @ObservedObject private var l10n = ClarityL10n.shared
    @Environment(\.colorScheme) private var colorScheme

    @State private var entries: [SpaceCommit] = []
    @State private var selectedEntryId: String?
    @State private var versionContents: [String: String] = [:]
    @State private var isLoadingList: Bool = false
    @State private var isLoadingVersion: Bool = false
    @State private var isRestoring: Bool = false
    @State private var highlightChanges: Bool = true
    @State private var errorMessage: String?

    private var palette: ClarityGlassPalette {
        ClarityGlassPalette.resolve(colorScheme: colorScheme)
    }

    private var note: LibraryNote? {
        store.index.notes.first(where: { $0.id == noteId })
    }

    private var space: SharedSpaceConfig? {
        store.sharedSpace(forNoteId: noteId)
    }

    private var currentNoteContent: String {
        if store.index.activeNoteId == noteId {
            return store.activeContent
        }
        return store.parsedFrontmatter(forNoteId: noteId).serializeLossless()
    }

    private var selectedEntry: SpaceCommit? {
        guard let selectedEntryId else { return entries.first }
        return entries.first(where: { $0.id == selectedEntryId }) ?? entries.first
    }

    private var groupedEntries: [SpaceCommitHistoryGroup] {
        SpaceCommit.groupByDay(entries, language: l10n.language)
    }

    var body: some View {
        HStack(spacing: 0) {
            versionPreviewPane
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider().overlay(palette.border)

            historyRightPanel
                .frame(width: 280)
                .background(palette.glassPanel)
        }
        .background(palette.canvas)
        .task(id: noteId) {
            await loadHistory()
        }
        .onChange(of: selectedEntryId) { newId in
            if let newId {
                Task { await loadVersionAndPrevious(sha: newId) }
            }
        }
    }

    // MARK: - Left Stage Preview & Top Bar

    private var versionPreviewPane: some View {
        VStack(spacing: 0) {
            Color.clear
                .frame(height: isFullScreen ? 4 : 52)

            HStack(spacing: 10) {
                if let selected = selectedEntry {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(selected.humanSummary(language: l10n.language))
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            Text(selected.displayAuthor)
                            Text("·")
                            Text(selected.date.formatted(.dateTime.month(.abbreviated).day().year().hour().minute().locale(l10n.language.locale)))
                        }
                        .font(.system(size: 11))
                        .foregroundStyle(palette.textMuted)
                    }
                } else {
                    Text(l10n[.versionHistory])
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                }

                Spacer()

                Toggle(l10n[.changedBlocksHighlighted], isOn: $highlightChanges)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.textSecondary)

                if let selected = selectedEntry,
                   space?.role.canEditDirectly == true,
                   selected.id != entries.first?.id {
                    Button {
                        Task { await restore(selected) }
                    } label: {
                        HStack(spacing: 6) {
                            if isRestoring { ProgressView().controlSize(.mini) }
                            Text(isRestoring ? l10n[.restoringVersion] : l10n[.restoreThisVersion])
                        }
                    }
                    .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 28))
                    .disabled(isRestoring || isLoadingVersion)
                }

                Button(l10n[.closePreview]) {
                    onClose()
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 28))
                .keyboardShortcut(.escape, modifiers: [])
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(palette.glassPanel.opacity(0.45))

            if let errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(palette.destructive)
                    Text(errorMessage)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.destructive)
                    Spacer()
                    Button(l10n[.retry]) {
                        Task { await loadHistory() }
                    }
                    .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 24))
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
                .background(palette.destructive.opacity(0.09))
            }

            Divider().overlay(palette.border)

            if let selected = selectedEntry {
                if isLoadingVersion && versionContents[selected.id] == nil {
                    VStack(spacing: 8) {
                        Spacer()
                        ProgressView().controlSize(.small)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let text = versionContents[selected.id] {
                    let comparisonBaseline: String = {
                        if let idx = entries.firstIndex(where: { $0.id == selected.id }),
                           idx + 1 < entries.count,
                           let prevText = versionContents[entries[idx + 1].id] {
                            return prevText
                        }
                        return currentNoteContent
                    }()
                    let changedLines: Set<Int> = highlightChanges
                        ? computeChangedNewLines(old: comparisonBaseline, new: text)
                        : []
                    SpaceRenderedMarkdownView(
                        markdown: text,
                        highlightedLines: changedLines,
                        highlightTint: palette.accent
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack {
                        Spacer()
                        Text(l10n[.selectVersionPrompt])
                            .font(.system(size: 12.5))
                            .foregroundStyle(palette.textMuted)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                VStack {
                    Spacer()
                    Text(isLoadingList ? l10n[.loadingVersionHistory] : l10n[.selectVersionPrompt])
                        .font(.system(size: 12.5))
                        .foregroundStyle(palette.textMuted)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    // MARK: - Right History List Panel

    private var historyRightPanel: some View {
        VStack(spacing: 0) {
            Color.clear
                .frame(height: isFullScreen ? 4 : 52)

            HStack(spacing: 8) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(palette.folderBlue)

                VStack(alignment: .leading, spacing: 1) {
                    Text(l10n[.versionHistory])
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                    if let note {
                        Text(note.title)
                            .font(.system(size: 11))
                            .foregroundStyle(palette.textMuted)
                            .lineLimit(1)
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider().overlay(palette.border)

            if isLoadingList && entries.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    ProgressView().controlSize(.small)
                    Text(l10n[.loadingVersionHistory])
                        .font(.system(size: 12))
                        .foregroundStyle(palette.textMuted)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if entries.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Text(l10n[.noVersionHistory])
                        .font(.system(size: 12.5))
                        .foregroundStyle(palette.textMuted)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(groupedEntries) { group in
                            Text(l10n.uppercased(group.title))
                                .font(.system(size: 10, weight: .semibold))
                                .tracking(0.5)
                                .foregroundStyle(palette.textMuted)
                                .padding(.horizontal, 10)
                                .padding(.top, 8)
                                .padding(.bottom, 2)

                            ForEach(group.commits) { entry in
                                let isSelected = selectedEntry?.id == entry.id
                                let isCurrent = entries.first?.id == entry.id
                                Button {
                                    selectedEntryId = entry.id
                                } label: {
                                    HStack(alignment: .top, spacing: 9) {
                                        authorAvatar(for: entry)

                                        VStack(alignment: .leading, spacing: 3) {
                                            HStack(spacing: 5) {
                                                Text(entry.displayAuthor)
                                                    .font(.system(size: 12.5, weight: .semibold))
                                                    .foregroundStyle(palette.textPrimary)
                                                    .lineLimit(1)

                                                if isCurrent {
                                                    Text(l10n[.currentVersionBadge])
                                                        .font(.system(size: 9.5, weight: .semibold))
                                                        .foregroundStyle(palette.accentText)
                                                        .padding(.horizontal, 6)
                                                        .padding(.vertical, 1.5)
                                                        .background(palette.accentSurface, in: Capsule())
                                                }
                                                Spacer(minLength: 2)
                                            }

                                            Text(entry.humanSummary(language: l10n.language))
                                                .font(.system(size: 11.5))
                                                .foregroundStyle(palette.textSecondary)
                                                .lineLimit(2)

                                            Text(SpaceRelativeTimeFormatter.format(entry.date, language: l10n.language))
                                                .font(.system(size: 10.5))
                                                .foregroundStyle(palette.textMuted)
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
                    }
                    .padding(8)
                }
            }
        }
    }

    @ViewBuilder
    private func authorAvatar(for entry: SpaceCommit) -> some View {
        let initial = String(entry.displayAuthor.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1)).uppercased()
        if let url = entry.authorAvatarNSURL, store.isSignedInToGitHub {
            AsyncImage(url: url) { phase in
                if case .success(let image) = phase {
                    image.resizable().scaledToFill()
                } else {
                    initialsAvatar(initial)
                }
            }
            .frame(width: 24, height: 24)
            .clipShape(Circle())
        } else {
            initialsAvatar(initial)
        }
    }

    private func initialsAvatar(_ initial: String) -> some View {
        Circle()
            .fill(palette.accentSurface)
            .frame(width: 24, height: 24)
            .overlay {
                Text(initial.isEmpty ? "?" : initial)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.accentText)
            }
    }

    // MARK: - Actions & Helpers

    private func loadHistory() async {
        isLoadingList = true
        errorMessage = nil
        do {
            let list = try await store.fetchNoteHistory(noteId: noteId, limit: 30)
            entries = list
            if let first = list.first {
                selectedEntryId = first.id
                await loadVersionAndPrevious(sha: first.id)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoadingList = false
    }

    private func loadVersionAndPrevious(sha: String) async {
        await loadVersionContent(sha: sha)
        if let idx = entries.firstIndex(where: { $0.id == sha }), idx + 1 < entries.count {
            let prevSha = entries[idx + 1].id
            if versionContents[prevSha] == nil, let text = try? await store.fetchNoteVersion(noteId: noteId, commitSha: prevSha) {
                versionContents[prevSha] = text
            }
        }
    }

    private func loadVersionContent(sha: String) async {
        if versionContents[sha] != nil { return }
        isLoadingVersion = true
        do {
            let text = try await store.fetchNoteVersion(noteId: noteId, commitSha: sha)
            versionContents[sha] = text
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoadingVersion = false
    }

    private func restore(_ entry: SpaceCommit) async {
        guard !isRestoring else { return }
        isRestoring = true
        errorMessage = nil
        do {
            try await store.restoreNoteVersion(noteId: noteId, commitSha: entry.sha)
            onShowToast?(l10n[.versionRestored])
            isRestoring = false
            onClose()
        } catch {
            isRestoring = false
            errorMessage = error.localizedDescription
        }
    }

    private func computeChangedNewLines(old: String, new: String) -> Set<Int> {
        let diff = MyersDiff.lineDiff(old: old, new: new)
        var lines = Set<Int>()
        for entry in diff where entry.kind == .added {
            if let lineNo = entry.newLineNumber {
                lines.insert(lineNo)
            }
        }
        return lines
    }
}

/// Modal compatibility wrapper around `VersionHistoryStageView`.
struct VersionHistorySheet: View {
    let noteId: String
    var onShowToast: ((String) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VersionHistoryStageView(
            noteId: noteId,
            isFullScreen: true,
            onShowToast: onShowToast,
            onClose: { dismiss() }
        )
        .frame(width: 860, height: 580)
    }
}
