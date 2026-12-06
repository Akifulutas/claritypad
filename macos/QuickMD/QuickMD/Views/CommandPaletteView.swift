import SwiftUI

// MARK: - Command Palette Item Model

enum CommandPaletteSection: String {
    case commands = "Commands"
    case latex = "LaTeX & Snippets"
    case headings = "Outline"
    case notes = "Notes"
}

struct CommandPaletteItem: Identifiable {
    let id: String
    let title: String
    let subtitle: String?
    let shortcut: String?
    let icon: String
    let section: CommandPaletteSection
    let perform: () -> Void
}

// MARK: - Command Palette Overlay (⌘K)

/// Floating Liquid Glass command palette searching actions, LaTeX templates,
/// current-document outline headings, and library notes.
struct CommandPaletteView: View {
    let items: [CommandPaletteItem]
    let palette: ClarityGlassPalette
    let onDismiss: () -> Void

    @ObservedObject private var l10n = ClarityL10n.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var query: String = ""
    @State private var selectedIndex: Int = 0
    @FocusState private var isSearchFocused: Bool

    private var filteredItems: [CommandPaletteItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return Array(items.prefix(36)) }
        return items.filter { item in
            item.title.lowercased().contains(trimmed)
                || (item.subtitle?.lowercased().contains(trimmed) ?? false)
                || item.section.rawValue.lowercased().contains(trimmed)
                || l10n.commandPaletteSectionTitle(rawKey: item.section.rawValue).lowercased().contains(trimmed)
        }
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(palette.isDark ? 0.45 : 0.22)
                .ignoresSafeArea()
                .onTapGesture(perform: onDismiss)

            VStack(spacing: 0) {
                headerInput
                Divider().overlay(palette.border)
                resultsList
            }
            .frame(maxWidth: 560)
            .background {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(palette.glassSurfaceRaised)
                    .background {
                        VisualEffectSurface(material: .popover, blendingMode: .withinWindow, isDark: palette.isDark)
                            .clipShape(.rect(cornerRadius: 14, style: .continuous))
                    }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(palette.borderStrong, lineWidth: 0.75)
            }
            .shadow(color: Color.black.opacity(palette.isDark ? 0.45 : 0.16), radius: 28, y: 14)
            .padding(.top, 76)
            .padding(.horizontal, 24)
        }
        .onAppear {
            selectedIndex = 0
            isSearchFocused = true
        }
        .onChange(of: query) { _ in
            selectedIndex = 0
        }
        .onExitCommand(perform: onDismiss)
        .onMoveCommand { direction in
            let total = filteredItems.count
            guard total > 0 else { return }
            switch direction {
            case .down:
                selectedIndex = (selectedIndex + 1) % total
            case .up:
                selectedIndex = (selectedIndex - 1 + total) % total
            default:
                break
            }
        }
        .accessibilityIdentifier("command-palette-overlay")
    }

    private var headerInput: some View {
        HStack(spacing: 10) {
            Image(systemName: "command")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(palette.accent)

            TextField(l10n[.commandPalettePlaceholder], text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .foregroundStyle(palette.textPrimary)
                .focused($isSearchFocused)
                .onSubmit {
                    executeSelected()
                }

            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(palette.textMuted)
                }
                .buttonStyle(.plain)
                .help(l10n[.clearSearch])
                .accessibilityLabel(l10n[.clearSearch])
            }

            Text(l10n[.commandPaletteEsc])
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(palette.textMuted)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(palette.glassPanel, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(palette.border, lineWidth: 0.5)
                }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private var resultsList: some View {
        let visible = filteredItems
        return Group {
            if visible.isEmpty {
                VStack(spacing: 6) {
                    Text(l10n[.commandPaletteNoResults])
                        .font(.system(size: 13))
                        .foregroundStyle(palette.textMuted)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(visible.enumerated()), id: \.element.id) { idx, item in
                                Button {
                                    onDismiss()
                                    item.perform()
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: item.icon)
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundStyle(idx == selectedIndex ? palette.accentText : palette.textSecondary)
                                            .frame(width: 20)

                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(item.title)
                                                .font(.system(size: 13, weight: .medium))
                                                .foregroundStyle(idx == selectedIndex ? palette.accentText : palette.textPrimary)
                                                .lineLimit(1)
                                            if let subtitle = item.subtitle {
                                                Text(subtitle)
                                                    .font(.system(size: 11))
                                                    .foregroundStyle(palette.textMuted)
                                                    .lineLimit(1)
                                            }
                                        }

                                        Spacer(minLength: 8)

                                        Text(l10n.commandPaletteSectionTitle(rawKey: item.section.rawValue))
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundStyle(palette.textMuted)

                                        if let shortcut = item.shortcut {
                                            Text(shortcut)
                                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                                .foregroundStyle(palette.textSecondary)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(palette.glassPanel, in: .rect(cornerRadius: 4, style: .continuous))
                                                .overlay {
                                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                        .strokeBorder(palette.border, lineWidth: 0.5)
                                                }
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background(
                                        idx == selectedIndex ? palette.accentSurface : .clear,
                                        in: .rect(cornerRadius: 8, style: .continuous)
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .id(item.id)
                                .onHover { hovered in
                                    if hovered {
                                        selectedIndex = idx
                                    }
                                }
                            }
                        }
                        .padding(8)
                    }
                    .frame(maxHeight: 360)
                    .onChange(of: selectedIndex) { idx in
                        if visible.indices.contains(idx) {
                            if reduceMotion {
                                proxy.scrollTo(visible[idx].id, anchor: .center)
                            } else {
                                withAnimation(.easeOut(duration: 0.1)) {
                                    proxy.scrollTo(visible[idx].id, anchor: .center)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func executeSelected() {
        let visible = filteredItems
        guard visible.indices.contains(selectedIndex) else { return }
        let chosen = visible[selectedIndex]
        onDismiss()
        chosen.perform()
    }
}
