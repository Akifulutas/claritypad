import SwiftUI

// MARK: - Stage View Mode Button (Single Click: Reader <-> Split)

/// Single floating circular Liquid Glass view-mode control placed beside Find & Outline.
/// Single click switches immediately between `Reader` and `Split`.
struct LibraryViewModeButton: View {
    let layout: LibraryEditorLayout
    let palette: ClarityGlassPalette
    let onSelectLayout: (LibraryEditorLayout) -> Void

    @ObservedObject private var l10n = ClarityL10n.shared

    private var isSplit: Bool { layout != .readerOnly }

    private var iconName: String {
        isSplit ? "rectangle.split.2x1" : "doc.plaintext"
    }

    var body: some View {
        Button {
            onSelectLayout(isSplit ? .readerOnly : .split)
        } label: {
            Image(systemName: iconName)
        }
        .buttonStyle(ClarityIconButtonStyle(palette: palette, isActive: isSplit, size: 36))
        .help(l10n[.viewModeHelp])
        .accessibilityLabel(l10n[.viewMode])
    }
}
