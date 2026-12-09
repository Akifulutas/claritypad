import AppKit
import SwiftUI

// MARK: - Search Bar

/// Compact floating capsule search pill for finding text within the document.
/// Supports Cmd+F toggle, Enter/Shift+Enter navigation, and Esc dismissal.
struct SearchBar: View {
    @Binding var searchText: String
    @Binding var isVisible: Bool
    let matchCount: Int
    let currentMatch: Int
    let onNext: () -> Void
    let onPrevious: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = ClarityL10n.shared
    @FocusState private var isSearchFieldFocused: Bool

    var body: some View {
        pillContent
            .frame(maxWidth: 290)
            .searchBarCapsuleGlass(colorScheme: colorScheme)
            .contentShape(Capsule())
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.35 : 0.10),
                radius: 10,
                y: 4
            )
            .frame(maxWidth: .infinity, alignment: .trailing)
            .onAppear {
                // Delay focus to allow SwiftUI to finish layout
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    isSearchFieldFocused = true
                }
            }
    }

    private var pillContent: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)

            TextField(l10n[.findInNotePlaceholder], text: $searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .frame(minWidth: 40, maxWidth: .infinity)
                .focused($isSearchFieldFocused)
                .onSubmit {
                    if NSEvent.modifierFlags.contains(.shift) {
                        onPrevious()
                    } else {
                        onNext()
                    }
                }
                .accessibilityLabel(l10n[.findInDocumentAccessibility])

            if !searchText.isEmpty {
                Text(matchSummary)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()

                if matchCount > 0 {
                    HStack(spacing: 2) {
                        SearchBarIconButton(
                            systemName: "chevron.left",
                            help: l10n[.previousMatch],
                            accessibilityLabel: l10n[.previousMatch],
                            action: onPrevious
                        )
                        .keyboardShortcut("g", modifiers: [.command, .shift])
                        SearchBarIconButton(
                            systemName: "chevron.right",
                            help: l10n[.nextMatch],
                            accessibilityLabel: l10n[.nextMatch],
                            action: onNext
                        )
                        .keyboardShortcut("g", modifiers: .command)
                    }
                }
            }

            SearchBarIconButton(
                systemName: "xmark",
                iconSize: 10,
                help: l10n[.closeSearchHelp],
                accessibilityLabel: l10n[.closeSearch],
                action: closeSearch
            )
        }
        .padding(.leading, 11)
        .padding(.trailing, 6)
        .frame(height: 32)
        .onExitCommand(perform: closeSearch)
    }

    private var matchSummary: String {
        guard matchCount > 0 else { return "0/0" }
        let clampedCurrent = min(max(currentMatch, 0) + 1, matchCount)
        return "\(clampedCurrent)/\(matchCount)"
    }

    private func closeSearch() {
        isVisible = false
        searchText = ""
    }
}

private struct SearchBarIconButton: View {
    let systemName: String
    var iconSize: CGFloat = 10.5
    let help: String
    let accessibilityLabel: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(isHovered ? Color.primary : Color.secondary)
                .frame(width: 24, height: 24)
                .background(
                    Circle()
                        .fill(isHovered ? Color.primary.opacity(0.08) : Color.clear)
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(help)
        .accessibilityLabel(accessibilityLabel)
    }
}

private extension View {
    @ViewBuilder
    func searchBarCapsuleGlass(colorScheme: ColorScheme) -> some View {
        if #available(macOS 26.0, *) {
            self
                .glassEffect(.regular, in: Capsule())
        } else {
            self
                .background(.ultraThinMaterial, in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(
                            colorScheme == .dark
                                ? Color.white.opacity(0.14)
                                : Color.black.opacity(0.09),
                            lineWidth: 0.75
                        )
                }
        }
    }
}
