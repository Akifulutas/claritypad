import AppKit
import SwiftUI

// MARK: - Version History & Restore Sheet (Zero Git Jargon)

struct VersionHistorySheet: View {
    let noteId: String
    var onShowToast: ((String) -> Void)? = nil

    @ObservedObject private var store = LibraryStore.shared
    @ObservedObject private var l10n = ClarityL10n.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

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

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 10) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(palette.folderBlue)

                VStack(alignment: .leading, spacing: 1) {
                    Text(l10n[.versionHistory])
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                    if let note {
                        Text(note.title)
                            .font(.system(size: 11.5))
                            .foregroundStyle(palette.textMuted)
                            .lineLimit(1)
                    }
                }

                Spacer()

                Toggle(l10n[.changedBlocksHighlighted], isOn: $highlightChanges)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.textSecondary)

                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(palette.textMuted)
                }
                .buttonStyle(.plain)
                .help(l10n[.closePreview])
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            Divider().overlay(palette.border)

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
                Divider().overlay(palette.border)
            }

            HStack(spacing: 0) {
                historySidebar
                    .frame(width: 268)
                    .background(palette.glassPanel.opacity(0.65))

                Divider().overlay(palette.border)

                versionPreviewPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: 820, height: 560)
        .background(palette.canvas)
        .task {
            await loadHistory()
        }
        .onChange(of: selectedEntryId) { newId in
            if let newId {
                Task { await loadVersionContent(sha: newId) }
            }
        }
    }

    // MARK: - Left History List

    private var historySidebar: some View {
        Group {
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
                        ForEach(Array(entries.enumerated()), id: \.element.id) { idx, entry in
                            let isSelected = selectedEntry?.id == entry.id
                            Button {
                                selectedEntryId = entry.id
                            } label: {
                                HStack(alignment: .top, spacing: 9) {
                                    authorAvatar(for: entry)

                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 5) {
                                            Text(entry.authorName)
                                                .font(.system(size: 12.5, weight: .semibold))
                                                .foregroundStyle(palette.textPrimary)
                                                .lineLimit(1)

                                            if idx == 0 {
                                                Text(l10n[.currentVersionBadge])
                                                    .font(.system(size: 9.5, weight: .semibold))
                                                    .foregroundStyle(palette.accentText)
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 1.5)
                                                    .background(palette.accentSurface, in: Capsule())
                                            }
                                            Spacer(minLength: 2)
                                        }

                                        Text(friendlyDescription(for: entry.message))
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(palette.textSecondary)
                                            .lineLimit(2)

                                        Text(l10n.relativeTimestamp(entry.date))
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
                    .padding(8)
                }
            }
        }
    }

    @ViewBuilder
    private func authorAvatar(for entry: SpaceCommit) -> some View {
        let initial = String(entry.authorName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1)).uppercased()
        if let urlStr = entry.authorAvatarURL, let url = URL(string: urlStr) {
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

    // MARK: - Right Version Preview

    private var versionPreviewPane: some View {
        VStack(spacing: 0) {
            if let selected = selectedEntry {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(friendlyDescription(for: selected.message))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            Text(selected.authorName)
                            Text("·")
                            Text(selected.date.formatted(.dateTime.month(.abbreviated).day().year().hour().minute().locale(l10n.language.locale)))
                        }
                        .font(.system(size: 11))
                        .foregroundStyle(palette.textMuted)
                    }

                    Spacer()

                    if space?.role.canEditDirectly == true, selected.id != entries.first?.id {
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
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(palette.glassPanel.opacity(0.4))

                Divider().overlay(palette.border)

                if isLoadingVersion && versionContents[selected.id] == nil {
                    VStack(spacing: 8) {
                        Spacer()
                        ProgressView().controlSize(.small)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let text = versionContents[selected.id] {
                    let changedLines: Set<Int> = highlightChanges
                        ? computeChangedNewLines(current: currentNoteContent, selectedVersion: text)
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
                    Text(l10n[.selectVersionPrompt])
                        .font(.system(size: 12.5))
                        .foregroundStyle(palette.textMuted)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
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
                await loadVersionContent(sha: first.id)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoadingList = false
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
            dismiss()
        } catch {
            isRestoring = false
            errorMessage = error.localizedDescription
        }
    }

    private func computeChangedNewLines(current: String, selectedVersion: String) -> Set<Int> {
        let diff = MyersDiff.lineDiff(old: current, new: selectedVersion)
        var lines = Set<Int>()
        for entry in diff where entry.kind == .added {
            if let lineNo = entry.newLineNumber {
                lines.insert(lineNo)
            }
        }
        return lines
    }

    private func friendlyDescription(for raw: String) -> String {
        let firstLine = raw.components(separatedBy: .newlines).first ?? raw
        return SharedSpaceError.sanitizeUserFacingDetail(firstLine, fallback: l10n[.versionHistory])
    }
}
