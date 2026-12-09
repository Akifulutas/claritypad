import SwiftUI

// MARK: - Move Note to Folder Popover

struct MoveNotePopoverView: View {
    let folders: [LibraryFolder]
    let currentFolderId: String
    let palette: ClarityGlassPalette
    let onSelectFolder: (String) -> Void
    let onCreateFolderAndMove: (String) -> Void

    @ObservedObject private var l10n = ClarityL10n.shared
    @State private var newFolderName: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(l10n[.moveToFolder])
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.textSecondary)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(folders) { folder in
                        let isCurrent = folder.id == currentFolderId
                        Button {
                            if !isCurrent {
                                onSelectFolder(folder.id)
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: isCurrent ? "checkmark.circle.fill" : "folder")
                                    .font(.system(size: 12))
                                    .foregroundStyle(isCurrent ? palette.accent : palette.textSecondary)
                                Text(folder.name)
                                    .font(.system(size: 12, weight: isCurrent ? .semibold : .regular))
                                    .foregroundStyle(palette.textPrimary)
                                    .lineLimit(1)
                                Spacer()
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(
                                isCurrent ? palette.accentSurface : .clear,
                                in: .rect(cornerRadius: 6, style: .continuous)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(isCurrent)
                    }
                }
            }
            .frame(maxHeight: 200)

            Divider()
                .overlay(palette.border)

            HStack(spacing: 6) {
                TextField(l10n[.newFolderNamePlaceholder], text: $newFolderName)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(palette.glassInput, in: .rect(cornerRadius: 6, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(palette.border, lineWidth: 0.75)
                    }
                    .onSubmit(submitNewFolder)

                Button(l10n[.create], action: submitNewFolder)
                    .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 24))
                    .disabled(newFolderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(12)
        .frame(width: 240)
        .background(palette.canvas)
    }

    private func submitNewFolder() {
        let trimmed = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onCreateFolderAndMove(trimmed)
    }
}
