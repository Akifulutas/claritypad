import SwiftUI

// MARK: - Phase 3: Suggestion Review View (Rendered Side-by-Side / Inline Diff + Accept / Decline / Separate Note)

struct SuggestionReviewView: View {
    let folderId: String
    let suggestion: SpaceSuggestion
    var onShowToast: ((String) -> Void)? = nil

    @ObservedObject private var store = LibraryStore.shared
    @ObservedObject private var l10n = ClarityL10n.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    enum DiffLayoutMode: String, CaseIterable {
        case sideBySide
        case inline
    }

    @State private var files: [SpaceSuggestionFile] = []
    @State private var selectedFilePath: String?
    @State private var diffMode: DiffLayoutMode = .sideBySide
    @State private var isLoadingFiles: Bool = false
    @State private var isSubmittingAction: Bool = false
    @State private var errorMessage: String?

    private var palette: ClarityGlassPalette {
        ClarityGlassPalette.resolve(colorScheme: colorScheme)
    }

    private var space: SharedSpaceConfig? {
        store.sharedSpace(forFolderId: folderId)
    }

    private var canReviewActions: Bool {
        space?.role.canAcceptSuggestions == true
    }

    private var activeFile: SpaceSuggestionFile? {
        if let selectedFilePath, let match = files.first(where: { $0.path == selectedFilePath }) {
            return match
        }
        return files.first
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "text.badge.plus")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(palette.folderBlue)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(suggestion.title)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)

                        if suggestion.isOfflineFile {
                            Text(l10n[.offlineSuggestionBadge])
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(palette.accentText)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(palette.accentSurface, in: Capsule())
                        }
                    }

                    HStack(spacing: 6) {
                        Text("@\(suggestion.authorLogin)")
                            .fontWeight(.medium)
                        Text("·")
                        Text(l10n.relativeTimestamp(suggestion.createdAt))
                        if !suggestion.message.isEmpty && suggestion.message != suggestion.title {
                            Text("·")
                            Text(suggestion.message)
                                .lineLimit(1)
                        }
                    }
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.textSecondary)
                }

                Spacer()

                Picker("", selection: $diffMode) {
                    Text(l10n[.diffSideBySide]).tag(DiffLayoutMode.sideBySide)
                    Text(l10n[.diffInline]).tag(DiffLayoutMode.inline)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 190)

                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(palette.textMuted)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            if suggestion.hasConflict {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color.orange)
                    Text(l10n[.suggestionOutOfDate])
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.textPrimary)
                    Spacer()
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 9)
                .background(Color.orange.opacity(palette.isDark ? 0.18 : 0.12))
            }

            if let errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(palette.destructive)
                    Text(errorMessage)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.destructive)
                    Spacer()
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
                .background(palette.destructive.opacity(0.10))
            }

            if files.count > 1 {
                Divider().overlay(palette.border)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(files) { file in
                            let isSelected = activeFile?.path == file.path
                            Button(file.path) {
                                selectedFilePath = file.path
                            }
                            .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isActive: isSelected, height: 24))
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 8)
                }
                .background(palette.glassPanel.opacity(0.5))
            }

            Divider().overlay(palette.border)

            // Main diff area
            Group {
                if isLoadingFiles && files.isEmpty {
                    VStack(spacing: 10) {
                        Spacer()
                        ProgressView().controlSize(.regular)
                        Spacer()
                    }
                } else if let file = activeFile {
                    diffBody(for: file)
                } else {
                    VStack {
                        Spacer()
                        Text(l10n[.noOpenSuggestions])
                            .font(.system(size: 13))
                            .foregroundStyle(palette.textMuted)
                        Spacer()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider().overlay(palette.border)

            // Footer controls
            HStack(spacing: 10) {
                Button(l10n[.closePreview]) { dismiss() }
                    .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 30))
                    .disabled(isSubmittingAction)

                Spacer()

                if isSubmittingAction {
                    ProgressView().controlSize(.small)
                }

                if canReviewActions {
                    Button {
                        Task { await decline() }
                    } label: {
                        Text(l10n[.declineSuggestion])
                            .foregroundStyle(palette.destructive)
                    }
                    .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 30))
                    .disabled(isSubmittingAction)

                    if suggestion.hasConflict {
                        Button(l10n[.acceptAsSeparateNote]) {
                            Task { await accept(asSeparateNote: true) }
                        }
                        .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 30))
                        .disabled(isSubmittingAction)
                    } else {
                        Button(l10n[.saveAsSeparateNote]) {
                            Task { await accept(asSeparateNote: true) }
                        }
                        .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 30))
                        .disabled(isSubmittingAction)

                        Button(l10n[.acceptSuggestion]) {
                            Task { await accept(asSeparateNote: false) }
                        }
                        .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 30))
                        .disabled(isSubmittingAction)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .frame(width: 900, height: 590)
        .background(palette.canvas)
        .task {
            await loadFiles()
        }
    }

    @ViewBuilder
    private func diffBody(for file: SpaceSuggestionFile) -> some View {
        switch diffMode {
        case .inline:
            SpaceInlineRenderedDiffView(
                oldText: file.baseContent,
                newText: file.proposedContent,
                showLineDiff: false
            )

        case .sideBySide:
            let diff = MyersDiff.lineDiff(old: file.baseContent, new: file.proposedContent)
            let removedLines = Set(diff.compactMap { $0.kind == .removed ? $0.oldLineNumber : nil })
            let addedLines = Set(diff.compactMap { $0.kind == .added ? $0.newLineNumber : nil })

            HSplitView {
                VStack(spacing: 0) {
                    paneHeader(title: l10n[.beforeLabel], path: file.path, dotColor: Color.red)
                    Divider().overlay(palette.border)
                    SpaceRenderedMarkdownView(
                        markdown: file.baseContent,
                        highlightedLines: removedLines,
                        highlightTint: Color.red
                    )
                    .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
                }

                VStack(spacing: 0) {
                    paneHeader(title: l10n[.afterLabel], path: file.path, dotColor: Color.green)
                    Divider().overlay(palette.border)
                    SpaceRenderedMarkdownView(
                        markdown: file.proposedContent,
                        highlightedLines: addedLines,
                        highlightTint: Color.green
                    )
                    .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private func paneHeader(title: String, path: String, dotColor: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(dotColor).frame(width: 7, height: 7)
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.textPrimary)
            Text(path)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(palette.textMuted)
                .lineLimit(1)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(palette.glassPanel.opacity(0.6))
    }

    private func loadFiles() async {
        if !suggestion.files.isEmpty {
            files = suggestion.files
            selectedFilePath = suggestion.files.first?.path
            return
        }
        isLoadingFiles = true
        errorMessage = nil
        do {
            let loaded = try await store.loadSuggestionFiles(folderId: folderId, suggestion: suggestion)
            files = loaded
            selectedFilePath = loaded.first?.path
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoadingFiles = false
    }

    private func accept(asSeparateNote: Bool) async {
        guard !isSubmittingAction else { return }
        isSubmittingAction = true
        errorMessage = nil
        do {
            try await store.acceptSuggestion(folderId: folderId, suggestion: suggestion, asSeparateNote: asSeparateNote)
            onShowToast?(l10n[.suggestionAccepted])
            isSubmittingAction = false
            dismiss()
        } catch {
            isSubmittingAction = false
            errorMessage = error.localizedDescription
        }
    }

    private func decline() async {
        guard !isSubmittingAction else { return }
        isSubmittingAction = true
        errorMessage = nil
        do {
            try await store.declineSuggestion(folderId: folderId, suggestion: suggestion)
            onShowToast?(l10n[.suggestionDeclined])
            isSubmittingAction = false
            dismiss()
        } catch {
            isSubmittingAction = false
            errorMessage = error.localizedDescription
        }
    }
}
