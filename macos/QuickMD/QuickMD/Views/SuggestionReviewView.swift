import SwiftUI

// MARK: - §5.6 Google-Docs-Style Suggestion Review (Left List + Word-Level Inline Diff + ✓ Accept / ✗ Reject + A/R/↓)

struct SuggestionReviewView: View {
    let folderId: String
    let suggestion: SpaceSuggestion
    var onShowToast: ((String) -> Void)? = nil

    @ObservedObject private var store = LibraryStore.shared
    @ObservedObject private var l10n = ClarityL10n.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    enum DiffLayoutMode: String, CaseIterable {
        case inline
        case sideBySide
    }

    @State private var selectedSuggestionId: String = ""
    @State private var filesBySuggestionId: [String: [SpaceSuggestionFile]] = [:]
    @State private var selectedFilePath: String?
    @State private var diffMode: DiffLayoutMode = .inline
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

    private var allSuggestions: [SpaceSuggestion] {
        let cached = store.spaceSuggestions[folderId] ?? []
        if cached.isEmpty { return [suggestion] }
        if cached.contains(where: { $0.id == suggestion.id }) { return cached }
        return [suggestion] + cached
    }

    private var activeSuggestion: SpaceSuggestion {
        if !selectedSuggestionId.isEmpty, let match = allSuggestions.first(where: { $0.id == selectedSuggestionId }) {
            return match
        }
        return allSuggestions.first ?? suggestion
    }

    private var files: [SpaceSuggestionFile] {
        filesBySuggestionId[activeSuggestion.id] ?? activeSuggestion.files
    }

    private var activeFile: SpaceSuggestionFile? {
        if let selectedFilePath, let match = files.first(where: { $0.path == selectedFilePath }) {
            return match
        }
        return files.first
    }

    var body: some View {
        VStack(spacing: 0) {
            // Top bar
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "text.badge.plus")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(palette.folderBlue)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(activeSuggestion.title)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)

                        if activeSuggestion.isOfflineFile {
                            Text(l10n[.offlineSuggestionBadge])
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(palette.accentText)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(palette.accentSurface, in: Capsule())
                        }
                    }

                    HStack(spacing: 6) {
                        Text("@\(activeSuggestion.authorLogin)")
                            .fontWeight(.medium)
                        Text("·")
                        Text(SpaceRelativeTimeFormatter.format(activeSuggestion.createdAt, language: l10n.language))
                        if !activeSuggestion.message.isEmpty && activeSuggestion.message != activeSuggestion.title {
                            Text("·")
                            Text(activeSuggestion.message)
                                .lineLimit(1)
                        }
                    }
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.textSecondary)
                }

                Spacer()

                Picker("", selection: $diffMode) {
                    Text(l10n[.diffInline]).tag(DiffLayoutMode.inline)
                    Text(l10n[.diffSideBySide]).tag(DiffLayoutMode.sideBySide)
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
                .accessibilityLabel(l10n[.closePreview])
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            if activeSuggestion.hasConflict {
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

            Divider().overlay(palette.border)

            // Left list + right diff
            HStack(spacing: 0) {
                suggestionsLeftRail
                    .frame(width: 248)
                    .background(palette.glassPanel.opacity(0.5))

                Divider().overlay(palette.border)

                VStack(spacing: 0) {
                    if files.count > 1 {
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
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                        }
                        .background(palette.glassPanel.opacity(0.35))
                        Divider().overlay(palette.border)
                    }

                    Group {
                        if isLoadingFiles && files.isEmpty {
                            VStack { Spacer(); ProgressView().controlSize(.regular); Spacer() }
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
                }
            }

            Divider().overlay(palette.border)

            // Footer: Close | [✗ Reject] [✓ Accept] [⋯ -> Accept as separate note]
            HStack(spacing: 10) {
                Button(l10n[.closePreview]) { dismiss() }
                    .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 30))
                    .disabled(isSubmittingAction)
                    .keyboardShortcut(.escape, modifiers: [])

                Spacer()

                if isSubmittingAction {
                    ProgressView().controlSize(.small)
                }

                if canReviewActions {
                    Button {
                        Task { await decline() }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "xmark")
                                .font(.system(size: 11, weight: .bold))
                            Text(l10n[.declineSuggestion])
                        }
                        .foregroundStyle(palette.destructive)
                    }
                    .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 30))
                    .disabled(isSubmittingAction)
                    .keyboardShortcut("r", modifiers: [])

                    Button {
                        Task { await accept(asSeparateNote: false) }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                            Text(l10n[.acceptSuggestion])
                        }
                    }
                    .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 30))
                    .disabled(isSubmittingAction || activeSuggestion.hasConflict)
                    .keyboardShortcut("a", modifiers: [])

                    Menu {
                        Button(activeSuggestion.hasConflict ? l10n[.acceptAsSeparateNote] : l10n[.saveAsSeparateNote]) {
                            Task { await accept(asSeparateNote: true) }
                        }
                        .disabled(isSubmittingAction)
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.textSecondary)
                            .frame(width: 28, height: 28)
                            .background(palette.glassPanel, in: Circle())
                            .overlay {
                                Circle().strokeBorder(palette.border, lineWidth: 0.75)
                            }
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .accessibilityLabel(l10n[.moreOptions])
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .background {
            // §5.6: ↑ / ↓ navigate suggestions cleanly.
            Button("") { selectPreviousSuggestion() }
                .keyboardShortcut(.upArrow, modifiers: [])
                .frame(width: 0, height: 0)
                .opacity(0)
                .accessibilityHidden(true)
            Button("") { selectNextSuggestion() }
                .keyboardShortcut(.downArrow, modifiers: [])
                .frame(width: 0, height: 0)
                .opacity(0)
                .accessibilityHidden(true)
        }
        .frame(width: 960, height: 610)
        .background(palette.canvas)
        .onAppear {
            selectedSuggestionId = suggestion.id
        }
        .task(id: activeSuggestion.id) {
            await loadFiles(for: activeSuggestion)
        }
    }

    private var suggestionsLeftRail: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(allSuggestions) { item in
                    let isSelected = item.id == activeSuggestion.id
                    Button {
                        selectedSuggestionId = item.id
                        selectedFilePath = nil
                        errorMessage = nil
                    } label: {
                        HStack(alignment: .top, spacing: 9) {
                            suggestionAvatar(item)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title)
                                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                                    .foregroundStyle(palette.textPrimary)
                                    .lineLimit(1)
                                if !item.message.isEmpty && item.message != item.title {
                                    Text(item.message)
                                        .font(.system(size: 11))
                                        .foregroundStyle(palette.textSecondary)
                                        .lineLimit(1)
                                }
                                Text("@\(item.authorLogin) · \(SpaceRelativeTimeFormatter.format(item.createdAt, language: l10n.language))")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(palette.textMuted)
                                    .lineLimit(1)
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

    @ViewBuilder
    private func suggestionAvatar(_ item: SpaceSuggestion) -> some View {
        let initial = String(item.authorLogin.prefix(2)).uppercased()
        let fallback = Circle()
            .fill(palette.accentSurface)
            .frame(width: 26, height: 26)
            .overlay {
                Text(initial.isEmpty ? "?" : initial)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(palette.accentText)
            }

        if let urlStr = item.authorAvatarURL, let url = URL(string: urlStr), store.isSignedInToGitHub {
            AsyncImage(url: url) { phase in
                if case .success(let image) = phase {
                    image.resizable().scaledToFill()
                } else {
                    fallback
                }
            }
            .frame(width: 26, height: 26)
            .clipShape(Circle())
        } else {
            fallback
        }
    }

    @ViewBuilder
    private func diffBody(for file: SpaceSuggestionFile) -> some View {
        switch diffMode {
        case .inline:
            SpaceWordDiffView(oldText: file.baseContent, newText: file.proposedContent)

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
                    .frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity)
                }

                VStack(spacing: 0) {
                    paneHeader(title: l10n[.afterLabel], path: file.path, dotColor: Color.green)
                    Divider().overlay(palette.border)
                    SpaceRenderedMarkdownView(
                        markdown: file.proposedContent,
                        highlightedLines: addedLines,
                        highlightTint: Color.green
                    )
                    .frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity)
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

    private func selectPreviousSuggestion() {
        let list = allSuggestions
        guard list.count > 1,
              let idx = list.firstIndex(where: { $0.id == activeSuggestion.id }) else {
            return
        }
        let prevIdx = (idx - 1 + list.count) % list.count
        selectedSuggestionId = list[prevIdx].id
        selectedFilePath = nil
        errorMessage = nil
    }

    private func selectNextSuggestion() {
        let list = allSuggestions
        guard list.count > 1,
              let idx = list.firstIndex(where: { $0.id == activeSuggestion.id }) else {
            return
        }
        let nextIdx = (idx + 1) % list.count
        selectedSuggestionId = list[nextIdx].id
        selectedFilePath = nil
        errorMessage = nil
    }

    private func loadFiles(for targetSuggestion: SpaceSuggestion) async {
        if !targetSuggestion.files.isEmpty {
            filesBySuggestionId[targetSuggestion.id] = targetSuggestion.files
            if selectedFilePath == nil {
                selectedFilePath = targetSuggestion.files.first?.path
            }
            return
        }
        isLoadingFiles = true
        errorMessage = nil
        do {
            let loaded = try await store.loadSuggestionFiles(folderId: folderId, suggestion: targetSuggestion)
            filesBySuggestionId[targetSuggestion.id] = loaded
            selectedFilePath = loaded.first?.path
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoadingFiles = false
    }

    private func accept(asSeparateNote: Bool) async {
        guard !isSubmittingAction else { return }
        let target = activeSuggestion
        isSubmittingAction = true
        errorMessage = nil
        do {
            try await store.acceptSuggestion(folderId: folderId, suggestion: target, asSeparateNote: asSeparateNote)
            onShowToast?(l10n[.suggestionAccepted])
            isSubmittingAction = false
            advanceOrDismiss(afterRemoving: target.id)
        } catch {
            isSubmittingAction = false
            errorMessage = error.localizedDescription
        }
    }

    private func decline() async {
        guard !isSubmittingAction else { return }
        let target = activeSuggestion
        isSubmittingAction = true
        errorMessage = nil
        do {
            try await store.declineSuggestion(folderId: folderId, suggestion: target)
            onShowToast?(l10n[.suggestionDeclined])
            isSubmittingAction = false
            advanceOrDismiss(afterRemoving: target.id)
        } catch {
            isSubmittingAction = false
            errorMessage = error.localizedDescription
        }
    }

    private func advanceOrDismiss(afterRemoving id: String) {
        let remaining = (store.spaceSuggestions[folderId] ?? []).filter { $0.id != id }
        if let next = remaining.first {
            selectedSuggestionId = next.id
            selectedFilePath = nil
        } else {
            dismiss()
        }
    }
}

/// Google-Docs-style inline word-level diff view (`WordDiff.diff`) showing green insertions and red strikethrough deletions.
private struct SpaceWordDiffView: View {
    let oldText: String
    let newText: String

    @Environment(\.colorScheme) private var colorScheme

    private var palette: ClarityGlassPalette {
        ClarityGlassPalette.resolve(colorScheme: colorScheme)
    }

    private var attributedDiff: AttributedString {
        let tokens = WordDiff.diff(old: oldText, new: newText)
        var result = AttributedString()
        for token in tokens {
            var part = AttributedString(token.text)
            switch token.kind {
            case .unchanged:
                part.foregroundColor = palette.textPrimary
            case .added:
                part.foregroundColor = palette.isDark
                    ? Color(red: 0.525, green: 0.937, blue: 0.675)
                    : Color(red: 0.082, green: 0.502, blue: 0.239)
                part.backgroundColor = Color.green.opacity(palette.isDark ? 0.22 : 0.14)
            case .removed:
                let removedFg = palette.isDark
                    ? Color(red: 0.988, green: 0.647, blue: 0.647)
                    : Color(red: 0.725, green: 0.110, blue: 0.110)
                part.foregroundColor = removedFg
                part.strikethroughStyle = Text.LineStyle(pattern: .solid, color: removedFg)
                part.backgroundColor = Color.red.opacity(palette.isDark ? 0.20 : 0.12)
            }
            result.append(part)
        }
        return result
    }

    var body: some View {
        ScrollView {
            Text(attributedDiff)
                .font(.system(size: 13.5))
                .lineSpacing(5)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
        }
        .background(palette.canvas)
    }
}

/// Lightweight folder suggestions picker opened from Column 1's `Review Suggestions (N)` action (§4.4 removed suggestions from Share dialog).
struct FolderSuggestionsSheet: View {
    let folderId: String
    var onShowToast: ((String) -> Void)? = nil

    @ObservedObject private var store = LibraryStore.shared
    @ObservedObject private var l10n = ClarityL10n.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    @State private var isLoading: Bool = false
    @State private var errorText: String?
    @State private var activeReviewSuggestion: SpaceSuggestion?

    private var palette: ClarityGlassPalette {
        ClarityGlassPalette.resolve(colorScheme: colorScheme)
    }

    private var suggestions: [SpaceSuggestion] {
        store.spaceSuggestions[folderId] ?? []
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "tray.full")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.folderBlue)
                Text(l10n[.tabSuggestions])
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                Spacer()
                Button {
                    Task { await reload() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.textSecondary)
                }
                .buttonStyle(.plain)
                .disabled(isLoading)
                .help(l10n[.syncNow])
                .accessibilityLabel(l10n[.syncNow])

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

            Divider().overlay(palette.border)

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let errorText {
                        Text(errorText)
                            .font(.system(size: 12))
                            .foregroundStyle(palette.destructive)
                    }

                    if isLoading && suggestions.isEmpty {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(l10n[.loadingSuggestions])
                                .font(.system(size: 12))
                                .foregroundStyle(palette.textMuted)
                        }
                        .padding(.vertical, 24)
                        .frame(maxWidth: .infinity)
                    } else if suggestions.isEmpty {
                        Text(l10n[.noOpenSuggestions])
                            .font(.system(size: 13))
                            .foregroundStyle(palette.textMuted)
                            .padding(.vertical, 28)
                            .frame(maxWidth: .infinity)
                    } else {
                        ForEach(suggestions) { suggestion in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(suggestion.title)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(palette.textPrimary)
                                        .lineLimit(1)

                                    HStack(spacing: 6) {
                                        Text("@\(suggestion.authorLogin)")
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(palette.textSecondary)
                                        Text("·")
                                            .foregroundStyle(palette.textMuted)
                                        Text(l10n.relativeTimestamp(suggestion.createdAt))
                                            .font(.system(size: 11))
                                            .foregroundStyle(palette.textMuted)
                                    }
                                }
                                Spacer()
                                Button(l10n[.reviewSuggestion]) {
                                    activeReviewSuggestion = suggestion
                                }
                                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 26))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(palette.glassPanel, in: .rect(cornerRadius: 10, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(palette.border, lineWidth: 0.75)
                            }
                        }
                    }
                }
                .padding(20)
            }

            Divider().overlay(palette.border)

            HStack {
                Spacer()
                Button(l10n[.done]) { dismiss() }
                    .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 28))
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 500, height: 420)
        .background(palette.canvas)
        .onAppear {
            Task { await reload() }
        }
        .sheet(item: $activeReviewSuggestion) { suggestion in
            SuggestionReviewView(folderId: folderId, suggestion: suggestion, onShowToast: onShowToast)
        }
    }

    private func reload() async {
        guard !isLoading else { return }
        isLoading = true
        errorText = nil
        do {
            _ = try await store.refreshSpaceSuggestions(folderId: folderId)
        } catch {
            errorText = error.localizedDescription
        }
        isLoading = false
    }
}
