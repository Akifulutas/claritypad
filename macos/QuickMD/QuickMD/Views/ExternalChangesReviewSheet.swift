import SwiftUI

// MARK: - External Changes Review Sheet (§6.5 — AI Agents / Finder / External Editors)

struct ExternalChangesReviewSheet: View {
    let folderId: String
    var onShowToast: ((String) -> Void)? = nil

    @ObservedObject private var store = LibraryStore.shared
    @ObservedObject private var l10n = ClarityL10n.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    @State private var selectedPaths: Set<String> = []
    @State private var activePath: String?
    @State private var showLineDiff: Bool = false
    @State private var isSyncing: Bool = false
    @State private var errorMessage: String?

    private var palette: ClarityGlassPalette {
        ClarityGlassPalette.resolve(colorScheme: colorScheme)
    }

    private var folder: LibraryFolder? {
        store.index.folders.first(where: { $0.id == folderId })
    }

    private var changes: [SpaceExternalChange] {
        store.externalChanges(forFolderId: folderId)
    }

    private var activeChange: SpaceExternalChange? {
        if let activePath, let match = changes.first(where: { $0.relativePath == activePath }) {
            return match
        }
        return changes.first
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 10) {
                Image(systemName: "arrow.triangle.2.circlepath.doc.on.clipboard")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(palette.folderBlue)

                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n[.externalChangesTitle])
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                    Text(l10n[.externalChangesSubtitle])
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.textSecondary)
                }

                Spacer()

                Picker("", selection: $showLineDiff) {
                    Text(l10n[.renderedDiff]).tag(false)
                    Text(l10n[.lineDiff]).tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 170)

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
            .padding(.horizontal, 18)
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
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
                .background(palette.destructive.opacity(0.10))
            }

            Divider().overlay(palette.border)

            if changes.isEmpty {
                VStack(spacing: 10) {
                    Spacer()
                    Text(l10n[.noExternalChanges])
                        .font(.system(size: 13))
                        .foregroundStyle(palette.textMuted)
                    Button(l10n[.rescan]) {
                        store.rescanExternalChanges(forFolderId: folderId)
                        syncSelectionWithChanges()
                    }
                    .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 28))
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    // File list
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(changes) { change in
                                let isActive = activeChange?.relativePath == change.relativePath
                                let isChecked = selectedPaths.contains(change.relativePath)
                                HStack(spacing: 8) {
                                    Toggle("", isOn: Binding(
                                        get: { isChecked },
                                        set: { enabled in
                                            if enabled {
                                                selectedPaths.insert(change.relativePath)
                                            } else {
                                                selectedPaths.remove(change.relativePath)
                                            }
                                        }
                                    ))
                                    .toggleStyle(.checkbox)
                                    .labelsHidden()

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(change.relativePath)
                                            .font(.system(size: 12, weight: isActive ? .semibold : .medium, design: .monospaced))
                                            .foregroundStyle(palette.textPrimary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)

                                        kindBadge(for: change.kind)
                                    }

                                    Spacer(minLength: 4)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(
                                    isActive ? palette.neutralSelectionFill : Color.clear,
                                    in: .rect(cornerRadius: 8, style: .continuous)
                                )
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    activePath = change.relativePath
                                }
                            }
                        }
                        .padding(8)
                    }
                    .frame(width: 260)
                    .background(palette.glassPanel.opacity(0.6))

                    Divider().overlay(palette.border)

                    // Per-file rendered diff
                    if let current = activeChange {
                        VStack(spacing: 0) {
                            HStack(spacing: 8) {
                                Text(current.relativePath)
                                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(palette.textPrimary)
                                kindBadge(for: current.kind)
                                Spacer()
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(palette.glassPanel.opacity(0.4))

                            Divider().overlay(palette.border)

                            SpaceInlineRenderedDiffView(
                                oldText: current.oldContent,
                                newText: current.newContent,
                                showLineDiff: showLineDiff
                            )
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                }
            }

            Divider().overlay(palette.border)

            // Footer
            HStack(spacing: 10) {
                Button(l10n[.rescan]) {
                    store.rescanExternalChanges(forFolderId: folderId)
                    syncSelectionWithChanges()
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 28))
                .disabled(isSyncing)

                Button(l10n[.dismiss]) {
                    store.dismissExternalChanges(folderId: folderId)
                    dismiss()
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, height: 28))
                .disabled(isSyncing)

                Spacer()

                if !changes.isEmpty {
                    Text(l10n.selectedChangesCount(selectedPaths.count, total: changes.count))
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.textMuted)

                    Button {
                        Task { await syncSelected() }
                    } label: {
                        HStack(spacing: 6) {
                            if isSyncing { ProgressView().controlSize(.mini) }
                            Text(l10n[.syncAllChanges])
                        }
                    }
                    .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 30))
                    .disabled(isSyncing || selectedPaths.isEmpty)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .frame(width: 860, height: 560)
        .background(palette.canvas)
        .onAppear {
            syncSelectionWithChanges()
        }
        .onChange(of: changes.map(\.relativePath)) { _ in
            syncSelectionWithChanges()
        }
    }

    private func kindBadge(for kind: SpaceExternalChange.Kind) -> some View {
        let (label, color): (String, Color) = {
            switch kind {
            case .added: return (l10n[.externalAdded], Color.green)
            case .modified: return (l10n[.externalModified], palette.accent)
            case .deleted: return (l10n[.externalDeleted], Color.red)
            }
        }()
        return Text(label)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(color.opacity(palette.isDark ? 0.18 : 0.12), in: Capsule())
    }

    private func syncSelectionWithChanges() {
        let allPaths = Set(changes.map(\.relativePath))
        if selectedPaths.isEmpty {
            selectedPaths = allPaths
        } else {
            selectedPaths = selectedPaths.intersection(allPaths)
            if selectedPaths.isEmpty { selectedPaths = allPaths }
        }
        if activePath == nil || !allPaths.contains(activePath ?? "") {
            activePath = changes.first?.relativePath
        }
    }

    private func syncSelected() async {
        guard !isSyncing, !selectedPaths.isEmpty else { return }
        isSyncing = true
        errorMessage = nil
        do {
            try await store.applyAndSyncExternalChanges(folderId: folderId, selectedPaths: selectedPaths)
            onShowToast?(l10n[.externalChangesSynced])
            isSyncing = false
            dismiss()
        } catch {
            isSyncing = false
            errorMessage = error.localizedDescription
        }
    }
}
