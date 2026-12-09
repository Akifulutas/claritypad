import SwiftUI
import UniformTypeIdentifiers

// MARK: - Workspace Empty State (Clean Launch + Import .md Dropzone)

/// Clean initial empty launch surface shown when the local ClarityPad library has zero
/// notes and zero folders. Zero sample notes, strictly `Add content` and `Import .md`.
struct WorkspaceEmptyStateView: View {
    let palette: ClarityGlassPalette
    let rootDisplayPath: String
    let isImporting: Bool
    let onAddContent: () -> Void
    let onImportFiles: () -> Void
    let onChooseFolder: () -> Void
    let onDropURLs: ([URL]) -> Void

    @ObservedObject private var l10n = ClarityL10n.shared
    @State private var isDropTargeted = false

    var body: some View {
        VStack(spacing: 18) {
            Image("ClarityBrandIcon")
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 64, height: 64)
                .shadow(color: Color.black.opacity(palette.isDark ? 0.36 : 0.14), radius: 10, y: 4)

            VStack(spacing: 6) {
                Text("ClarityPad")
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .foregroundStyle(palette.textPrimary)

                Text(l10n[.emptyStateTagline])
                    .font(.system(size: 13))
                    .foregroundStyle(palette.textSecondary)

                Text(rootDisplayPath)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(palette.textMuted)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.top, 2)
            }

            HStack(spacing: 10) {
                Button(action: onAddContent) {
                    Label(l10n[.addContent], systemImage: "square.and.pencil")
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: true, height: 34))
                .accessibilityIdentifier("workspace-add-content-btn")

                Button(action: onImportFiles) {
                    Label(l10n[.importMd], systemImage: "square.and.arrow.down")
                }
                .buttonStyle(ClarityCapsuleButtonStyle(palette: palette, isProminent: false, height: 34))
                .disabled(isImporting)
                .accessibilityIdentifier("workspace-import-btn")
            }

            Button(l10n[.chooseLocalFolder], action: onChooseFolder)
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(palette.accentText)
                .padding(.top, 2)
        }
        .padding(28)
        .frame(maxWidth: 440)
        .background {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(palette.glassSurface)
                .overlay {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(isDropTargeted ? palette.accent : palette.border, lineWidth: isDropTargeted ? 1.5 : 0.75)
                }
        }
        .shadow(color: Color.black.opacity(palette.isDark ? 0.28 : 0.06), radius: 20, y: 8)
        .padding(.horizontal, 24)
        .padding(.top, 44)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            palette.canvas
                .ignoresSafeArea(.container, edges: .top)
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            Self.loadDroppedFileURLs(from: providers, deliver: onDropURLs)
            return true
        }
        .ignoresSafeArea(.container, edges: .top)
    }

    static func loadDroppedFileURLs(from providers: [NSItemProvider], deliver: @escaping ([URL]) -> Void) {
        let group = DispatchGroup()
        var urls: [URL] = []
        let lock = NSLock()

        for provider in providers {
            guard provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) else { continue }
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    lock.lock()
                    urls.append(url)
                    lock.unlock()
                } else if let url = item as? URL {
                    lock.lock()
                    urls.append(url)
                    lock.unlock()
                }
            }
        }

        group.notify(queue: .main) {
            if !urls.isEmpty {
                deliver(urls)
            }
        }
    }
}
