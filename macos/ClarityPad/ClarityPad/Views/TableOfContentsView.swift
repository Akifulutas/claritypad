import SwiftUI

// MARK: - Table of Contents View
// (`ToCEntry` lives in SectionExtractor.swift, next to the section-copy logic.)

/// Sidebar showing document headings with click-to-navigate
struct TableOfContentsView: View {
    let headings: [ToCEntry]
    let onSelect: (String) -> Void
    var onCopy: ((ToCEntry) -> Void)? = nil
    var onCollapse: () -> Void = {}
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = ClarityL10n.shared
    @AppStorage(ToCDepth.defaultsKey) private var maxLevel: Int = ToCDepth.all

    private var theme: MarkdownTheme {
        let resolvedName = colorScheme == .dark ? ThemeName.clarityDark : ThemeName.clarityLight
        return MarkdownTheme.theme(named: resolvedName, colorScheme: colorScheme)
    }

    var body: some View {
        let level = ToCDepth.normalized(maxLevel)
        let shown = ToCDepth.visible(headings, maxLevel: level)
        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack(spacing: 6) {
                Image(systemName: "list.bullet")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                Text(l10n[.contents])
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.secondary)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider()

            // Headings list
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(shown) { entry in
                        ToCEntryRow(entry: entry, theme: theme, onSelect: {
                            onSelect(entry.id)
                        }, onCopy: onCopy != nil ? {
                            onCopy?(entry)
                        } : nil)
                    }
                }
                .padding(.vertical, 4)

                // Every heading is deeper than the chosen depth
                if shown.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(l10n.noHeadingsUpTo(level))
                            .foregroundColor(.secondary)
                        Button(l10n[.showAllHeadings]) { maxLevel = ToCDepth.all }
                            .buttonStyle(.link)
                    }
                    .font(.system(size: 11))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                }
            }
        }
        .background(theme.backgroundColor.opacity(0.5))
        .contextMenu {
            Picker(l10n[.showHeadings], selection: Binding(get: { ToCDepth.normalized(maxLevel) },
                                                             set: { maxLevel = $0 })) {
                ForEach(ToCDepth.choices, id: \.maxLevel) { choice in
                    Text(l10n.tocDepthTitle(for: choice.maxLevel)).tag(choice.maxLevel)
                }
            }
        }
    }
}

// MARK: - ToC Entry Row

/// Individual ToC row with hover highlight and right-click context-menu copy
private struct ToCEntryRow: View {
    let entry: ToCEntry
    let theme: MarkdownTheme
    let onSelect: () -> Void
    let onCopy: (() -> Void)?
    @ObservedObject private var l10n = ClarityL10n.shared
    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let onCopy {
            rowContent
                .contextMenu {
                    Button {
                        onCopy()
                    } label: {
                        Label(l10n[.copySection], systemImage: "doc.on.doc")
                    }
                }
        } else {
            rowContent
        }
    }

    private var rowContent: some View {
        Button {
            onSelect()
        } label: {
            // The text the heading shows (markup gone, `Q&amp;A` → `Q&A`).
            Text(entry.shownTitle(renderer: MarkdownRenderer(theme: theme)))
                .font(.system(size: fontSize(for: entry.level), weight: fontWeight(for: entry.level)))
                .foregroundColor(theme.textColor)
                .lineLimit(2)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, indentation(for: entry.level))
                .padding(.trailing, 10)
                .padding(.vertical, 5)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Same hover language as the Documents sidebar rows: a quiet rounded
        // fill, inset 4 pt from the panel edges, with no trailing button that shifts text.
        .background(
            RoundedRectangle(cornerRadius: 4)
                .fill(isHovered ? Color.gray.opacity(0.12) : Color.clear)
                .padding(.horizontal, 4)
        )
        .contentShape(Rectangle())
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: isHovered)
        .onHover { hovering in
            isHovered = hovering
        }
    }

    private func fontSize(for level: Int) -> CGFloat {
        switch level {
        case 1: return 14
        case 2: return 13
        case 3: return 12.5
        default: return 12
        }
    }

    private func fontWeight(for level: Int) -> Font.Weight {
        switch level {
        case 1: return .bold
        case 2: return .semibold
        case 3: return .medium
        default: return .regular
        }
    }

    private func indentation(for level: Int) -> CGFloat {
        CGFloat(12 + (level - 1) * 14)
    }
}
