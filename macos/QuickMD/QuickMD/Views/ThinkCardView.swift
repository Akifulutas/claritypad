import SwiftUI

// MARK: - AI Chain of Thought Card View (.thinkCard)

/// Renders raw `<think>...</think>` reasoning outputs (DeepSeek-R1, Claude, o1)
/// matching ClarityPad's neutral frosted Liquid Glass `.think-card` aesthetic
/// while keeping full `NSTextView` selection, search highlights, and exact row height.
struct ThinkCardView: View {
    let blockId: String
    let content: String
    let theme: MarkdownTheme
    var fontScale: CGFloat = 1.0
    var contentVersion: Int = 0
    var searchText: String = ""
    var focusedOccurrence: Int? = nil
    var preconverted: NSAttributedString? = nil
    let onLink: (URL) -> Void

    private let renderer: MarkdownRenderer

    init(
        blockId: String,
        content: String,
        theme: MarkdownTheme,
        fontScale: CGFloat = 1.0,
        contentVersion: Int = 0,
        searchText: String = "",
        focusedOccurrence: Int? = nil,
        preconverted: NSAttributedString? = nil,
        onLink: @escaping (URL) -> Void
    ) {
        self.blockId = blockId
        self.content = content
        self.theme = theme
        self.fontScale = fontScale
        self.contentVersion = contentVersion
        self.searchText = searchText
        self.focusedOccurrence = focusedOccurrence
        self.preconverted = preconverted
        self.onLink = onLink
        self.renderer = MarkdownRenderer(theme: theme, fontScale: fontScale)
    }

    typealias Metrics = BlockLayout.Alert

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.stackSpacing) {
            HStack(spacing: Metrics.titleRowSpacing) {
                Image(systemName: "brain.head.profile")
                    .font(.system(size: Metrics.iconFontSize * fontScale, weight: .semibold))
                Text("AI Thinking Process")
                    .font(theme.fonts.swiftUI(size: Metrics.titleFontSize * fontScale, weight: .semibold))
                Spacer(minLength: 4)
                Text("Chain of Thought")
                    .font(.system(size: max(10, 10.5 * fontScale), weight: .semibold))
                    .foregroundStyle(theme.secondaryTextColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(theme.borderColor.opacity(0.28), in: Capsule())
            }
            .foregroundStyle(theme.secondaryTextColor)
            .frame(height: Metrics.titleRowHeight(theme: theme, fontScale: fontScale))

            if !content.isEmpty {
                TextBlockView(
                    blockId: blockId,
                    attributed: renderedContent(),
                    theme: theme,
                    fontScale: fontScale,
                    contentVersion: contentVersion,
                    searchTerm: searchText,
                    focusedOccurrence: focusedOccurrence,
                    preconverted: preconverted,
                    typesetsTextKindMath: true,
                    onLink: onLink
                )
            }
        }
        .padding(.horizontal, Metrics.horizontalPadding)
        .padding(.vertical, Metrics.verticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            theme.codeBackgroundColor.opacity(theme.isDark ? 0.55 : 0.72),
            in: .rect(cornerRadius: 12)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .stroke(theme.borderColor.opacity(theme.isDark ? 0.9 : 0.75), lineWidth: 1)
        }
    }

    private func renderedContent() -> AttributedString {
        preconverted == nil ? renderer.renderQuotedBody(content) : AttributedString()
    }
}
