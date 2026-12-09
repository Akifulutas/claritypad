import SwiftUI

// MARK: - Side-by-Side Conflict Compare View (§6.4 — Zero Conflict Markers)

struct SpaceConflictCompareView: View {
    let conflict: SpaceConflictPair
    var onShowToast: ((String) -> Void)? = nil

    @ObservedObject private var store = LibraryStore.shared
    @ObservedObject private var l10n = ClarityL10n.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    @State private var isResolving: Bool = false
    @State private var errorMessage: String?

    private var palette: ClarityGlassPalette {
        ClarityGlassPalette.resolve(colorScheme: colorScheme)
    }

    private var namedRemoteAuthor: String? {
        guard let raw = conflict.remoteAuthorName?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        return raw
    }

    private var diffLines: (localChanged: Set<Int>, remoteChanged: Set<Int>) {
        let diff = MyersDiff.lineDiff(old: conflict.remoteContent, new: conflict.localContent)
        var localSet = Set<Int>()
        var remoteSet = Set<Int>()
        for line in diff {
            switch line.kind {
            case .added:
                if let n = line.newLineNumber { localSet.insert(n) }
            case .removed:
                if let o = line.oldLineNumber { remoteSet.insert(o) }
            case .unchanged:
                break
            }
        }
        return (localSet, remoteSet)
    }

    var body: some View {
        let highlights = diffLines

        VStack(spacing: 0) {
            // Header
            HStack(spacing: 10) {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.orange)

                VStack(alignment: .leading, spacing: 2) {
                    Text("\(l10n[.twoVersionsCompare]) — \(conflict.title)")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                    Text(namedRemoteAuthor.map { l10n.bothVersionsKept(by: $0) } ?? l10n[.conflictCompareSubtitle])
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
                .accessibilityLabel(l10n[.closePreview])
                .help(l10n[.closePreview])
                .keyboardShortcut(.escape, modifiers: [])
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            if let errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(palette.destructive)
                    Text(errorMessage)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.destructive)
                    Spacer()
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .background(palette.destructive.opacity(0.10))
            }

            Divider().overlay(palette.border)

            // Side-by-side rendered Markdown comparison
            HSplitView {
                comparePane(
                    title: l10n[.yourVersionHeader],
                    accent: palette.accent,
                    markdown: conflict.localContent,
                    highlightedLines: highlights.localChanged
                )

                comparePane(
                    title: namedRemoteAuthor ?? l10n[.remoteVersionHeader],
                    accent: Color.green,
                    markdown: conflict.remoteContent,
                    highlightedLines: highlights.remoteChanged
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider().overlay(palette.border)

            // Action footer: Keep mine / Keep {name}'s / Keep both
            HStack(spacing: 10) {
                Button(l10n[.cancel]) { dismiss() }
                    .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 30))
                    .disabled(isResolving)

                Spacer()

                if isResolving {
                    ProgressView().controlSize(.small)
                }

                Button(l10n[.keepBoth]) {
                    Task { await resolve(.keepBoth) }
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 30))
                .disabled(isResolving)

                Button(namedRemoteAuthor.map { l10n.keepOthersVersion($0) } ?? l10n[.keepTheirs]) {
                    Task { await resolve(.keepTheirs) }
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 30))
                .disabled(isResolving)

                Button(l10n[.keepMine]) {
                    Task { await resolve(.keepMine) }
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 30))
                .disabled(isResolving)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .frame(width: 900, height: 580)
        .background(palette.canvas)
    }

    private func comparePane(
        title: String,
        accent: Color,
        markdown: String,
        highlightedLines: Set<Int>
    ) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Circle()
                    .fill(accent)
                    .frame(width: 7, height: 7)
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(palette.glassPanel.opacity(0.6))

            Divider().overlay(palette.border)

            SpaceRenderedMarkdownView(
                markdown: markdown,
                highlightedLines: highlightedLines,
                highlightTint: accent
            )
            .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func resolve(_ resolution: SpaceConflictResolution) async {
        guard !isResolving else { return }
        isResolving = true
        errorMessage = nil
        do {
            try await store.resolveConflict(noteId: conflict.remoteNoteId, resolution: resolution)
            onShowToast?(l10n[.conflictResolved])
            isResolving = false
            dismiss()
        } catch {
            isResolving = false
            errorMessage = error.localizedDescription
        }
    }
}
