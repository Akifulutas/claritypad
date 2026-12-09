import SwiftUI
import AppKit

// MARK: - Parser Output

/// Per-text-block precomputed metadata. Built on the parser's background thread so
/// the main thread doesn't have to do `String(attr.characters)` + regex per render.
struct TextBlockMeta: Sendable {
    let plain: String
    let hasInlineMath: Bool
}

/// Bundle of parser results so the background-detached parse returns one value.
struct ParsedDocument: Sendable {
    let blocks: [MarkdownBlock]
    let textMeta: [String: TextBlockMeta]
}

// MARK: - Shared Search Highlighting

/// Flexible, Unicode/locale-aware search matcher returning exact UTF-16
/// `NSRange`s into `string` (non-overlapping, in reading order).
///
/// General rules:
/// - Case-insensitive and diacritic-insensitive (including Turkish `İ/ı/ş/ğ/ü/ö/ç`
///   and German `ä/ö/ü/ß` → `ss`).
/// - Intra-word joiners (`-`, `–`, `—`, `‑`, `−`, `_`, `/`, `\`, `·`, `'`, `’`)
///   are optional, so `"stop and wait"`, `"stop-and-wait"`, and `"stopandwait"`
///   all match `"Stop-and-Wait"`, and `"tcp ip"` matches `"TCP/IP"`.
/// - Multi-token queries allow 0 or 1 collapsed separator between tokens, while
///   single tokens never jump across whitespace (preventing `"at"` from matching
///   `"a table"`).
/// - Pure-symbol queries (no letters or digits, e.g. `"->"` or `"---"`) fall back
///   to literal case-insensitive substring matching.
/// - Every folded character retains its exact original UTF-16 `[start, end)` span,
///   eliminating highlight drift on length-changing characters like `"İ"` or `"ß"`.
func searchMatchRanges(in string: String, term: String) -> [NSRange] {
    guard !term.isEmpty, !string.isEmpty else { return [] }

    // Preserve explicit leading/trailing whitespace queries (e.g. indentation searches like "    let").
    if term.first?.isWhitespace == true || term.last?.isWhitespace == true {
        return literalCaseInsensitiveRanges(in: string, term: term)
    }

    let tokens = flexibleSearchTokens(from: term)
    if tokens.isEmpty {
        // Pure-punctuation / whitespace query: literal case-insensitive fallback
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return literalCaseInsensitiveRanges(in: string, term: term)
    }

    let units = buildFlexibleHaystackUnits(from: string)
    guard !units.isEmpty else { return [] }

    var ranges: [NSRange] = []
    let unitCount = units.count
    var i = 0

    while i < unitCount {
        if units[i].isSpace {
            i += 1
            continue
        }
        if let endIdx = matchFlexibleTokens(tokens, in: units, startingAt: i) {
            let startUTF16 = units[i].utf16Start
            let endUTF16 = units[endIdx].utf16End
            if endUTF16 > startUTF16 {
                ranges.append(NSRange(location: startUTF16, length: endUTF16 - startUTF16))
            }
            i = endIdx + 1
        } else {
            i += 1
        }
    }

    return ranges
}

private struct FlexibleSearchUnit {
    let scalar: UInt32 // 0 represents a collapsed whitespace/word-break separator
    let utf16Start: Int
    let utf16End: Int
    var isSpace: Bool { scalar == 0 }
}

private func isFlexibleIntraWordJoiner(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.value {
    case 0x002D, // '-'
         0x2010, // '‐' hyphen
         0x2011, // '‑' non-breaking hyphen
         0x2012, // '‒' figure dash
         0x2013, // '–' en dash
         0x2014, // '—' em dash
         0x2212, // '−' minus sign
         0x005F, // '_'
         0x002F, // '/'
         0x005C, // '\\'
         0x00B7, // '·'
         0x0027, // '\''
         0x2019: // '’'
        return true
    default:
        return false
    }
}

private func isFlexibleAlnumScalar(_ scalar: Unicode.Scalar) -> Bool {
    scalar.properties.isAlphabetic || CharacterSet.decimalDigits.contains(scalar)
}

private func foldFlexibleScalar(_ scalar: Unicode.Scalar) -> [UInt32] {
    switch scalar.value {
    case 0x0130, 0x0131, 0x0049, 0x0069: // İ, ı, I, i
        return [0x0069]
    case 0x015E, 0x015F: // Ş, ş
        return [0x0073]
    case 0x011E, 0x011F: // Ğ, ğ
        return [0x0067]
    case 0x00DC, 0x00FC: // Ü, ü
        return [0x0075]
    case 0x00D6, 0x00F6: // Ö, ö
        return [0x006F]
    case 0x00C7, 0x00E7: // Ç, ç
        return [0x0063]
    case 0x00C4, 0x00E4: // Ä, ä
        return [0x0061]
    case 0x00DF, 0x1E9E: // ß, ẞ
        return [0x0073, 0x0073]
    default:
        // Fast path for ASCII letters/digits
        if scalar.value >= 0x0041 && scalar.value <= 0x005A {
            return [scalar.value + 32]
        }
        if (scalar.value >= 0x0061 && scalar.value <= 0x007A) || (scalar.value >= 0x0030 && scalar.value <= 0x0039) {
            return [scalar.value]
        }
        let folded = String(scalar).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        var out: [UInt32] = []
        for s in folded.unicodeScalars where s.properties.generalCategory != .nonspacingMark {
            out.append(s.value)
        }
        return out
    }
}

private func flexibleSearchTokens(from term: String) -> [[UInt32]] {
    var tokens: [[UInt32]] = []
    var current: [UInt32] = []
    for scalar in term.unicodeScalars {
        if scalar.properties.generalCategory == .nonspacingMark {
            continue
        }
        if isFlexibleAlnumScalar(scalar) {
            current.append(contentsOf: foldFlexibleScalar(scalar))
        } else if !current.isEmpty {
            tokens.append(current)
            current.removeAll(keepingCapacity: true)
        }
    }
    if !current.isEmpty {
        tokens.append(current)
    }
    return tokens
}

private func buildFlexibleHaystackUnits(from string: String) -> [FlexibleSearchUnit] {
    var units: [FlexibleSearchUnit] = []
    units.reserveCapacity(string.utf16.count)
    var utf16Offset = 0
    var lastWasSpace = true

    for scalar in string.unicodeScalars {
        let scalarLen = scalar.utf16.count
        let start = utf16Offset
        let end = utf16Offset + scalarLen
        utf16Offset = end

        if scalar.properties.generalCategory == .nonspacingMark {
            // Attach combining mark's UTF-16 span to the preceding emitted character
            if let last = units.indices.last, !units[last].isSpace {
                units[last] = FlexibleSearchUnit(
                    scalar: units[last].scalar,
                    utf16Start: units[last].utf16Start,
                    utf16End: end
                )
            }
            continue
        }

        if isFlexibleAlnumScalar(scalar) {
            let folded = foldFlexibleScalar(scalar)
            for code in folded {
                units.append(FlexibleSearchUnit(scalar: code, utf16Start: start, utf16End: end))
            }
            lastWasSpace = false
        } else if isFlexibleIntraWordJoiner(scalar) {
            // Intra-word joiners (-, –, —, _, /, etc.) are transparent inside words
            continue
        } else {
            // Whitespace or other punctuation becomes a single collapsed word separator
            if !lastWasSpace {
                units.append(FlexibleSearchUnit(scalar: 0, utf16Start: start, utf16End: end))
                lastWasSpace = true
            }
        }
    }
    return units
}

private func matchFlexibleTokens(_ tokens: [[UInt32]], in units: [FlexibleSearchUnit], startingAt startIndex: Int) -> Int? {
    let unitCount = units.count
    var cursor = startIndex
    var lastMatchedIndex = startIndex

    for (tokenIdx, token) in tokens.enumerated() {
        if tokenIdx > 0 {
            if cursor < unitCount && units[cursor].isSpace {
                cursor += 1
            }
        }
        guard cursor + token.count <= unitCount else { return nil }
        for expected in token {
            let unit = units[cursor]
            if unit.isSpace || unit.scalar != expected {
                return nil
            }
            lastMatchedIndex = cursor
            cursor += 1
        }
    }
    return lastMatchedIndex
}

private func literalCaseInsensitiveRanges(in string: String, term: String) -> [NSRange] {
    let original = string as NSString
    let needle = term as NSString
    guard needle.length > 0, original.length >= needle.length else { return [] }
    var ranges: [NSRange] = []
    var location = 0
    while location < original.length {
        let searchRange = NSRange(location: location, length: original.length - location)
        let found = original.range(of: needle as String, options: .caseInsensitive, range: searchRange)
        if found.location == NSNotFound { break }
        ranges.append(found)
        location = found.location + max(found.length, 1)
    }
    return ranges
}

/// Search highlighting for NSTextView-hosted blocks (code + text + headings +
/// blockquotes + tables). Applied via the layout manager's temporary
/// attributes — no rebuild of the text storage. Main-thread by convention
/// (called from updateNSView); not @MainActor for older-SDK compatibility (see
/// the BlockHeightCache note in TextBlockView.swift). Lives here, not with the
/// views, so the tests (which do not compile the views) can run it.
///
/// `focusedText`: the part of the FOCUSED match inside `ranges` is drawn in
/// `color` (a temporary foreground, removed on the next call). A front-matter
/// key is secondary-colour text, which on the orange focus read poorly; the
/// properties table passes its key cells and the theme's text colour, so a
/// focused key reads like a focused value.
func applyNSSearchHighlight(in textView: NSTextView, term: String, focusedOccurrence: Int?,
                            focusedText: (color: NSColor, ranges: [NSRange])? = nil) {
    guard let layoutManager = textView.layoutManager,
          let storage = textView.textStorage else { return }
    let fullRange = NSRange(location: 0, length: storage.length)
    layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: fullRange)
    // Unconditionally: a reused view may have shown a properties table before.
    layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: fullRange)

    let yellow = NSColor.systemYellow.withAlphaComponent(0.55)
    let orange = NSColor.systemOrange

    for (occurrenceIndex, found) in searchMatchRanges(in: storage.string, term: term).enumerated() {
        let safeRange = NSIntersectionRange(found, fullRange)
        if safeRange.length > 0 {
            let focused = focusedOccurrence == occurrenceIndex
            layoutManager.addTemporaryAttribute(.backgroundColor, value: focused ? orange : yellow,
                                                forCharacterRange: safeRange)
            if focused, let focusedText {
                for range in focusedText.ranges {
                    let part = NSIntersectionRange(safeRange, range)
                    guard part.length > 0 else { continue }
                    layoutManager.addTemporaryAttribute(.foregroundColor, value: focusedText.color,
                                                        forCharacterRange: part)
                }
            }
        }
    }
}

extension NSTextView {
    /// Where the `occurrence`-th match of `term` is in this view's text (view
    /// coordinates) — the matcher its highlight draws with, so the index is
    /// the block's focused occurrence. Nil past the last match.
    func searchMatchRect(term: String, occurrence: Int) -> NSRect? {
        guard let layoutManager, let textContainer, let storage = textStorage else { return nil }
        let ranges = searchMatchRanges(in: storage.string, term: term)
        guard occurrence >= 0, occurrence < ranges.count else { return nil }
        let range = NSIntersectionRange(ranges[occurrence], NSRange(location: 0, length: storage.length))
        guard range.length > 0 else { return nil }
        let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        layoutManager.ensureLayout(forGlyphRange: glyphs)
        let rect = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
        return rect.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
    }
}

// MARK: - Document Search

/// Pure search-match computation over parsed blocks. Free of any UI state so
/// MarkdownView can dispatch it to a background task for large documents
/// (typing in the find bar used to recompute every text block's highlight
/// synchronously on the main thread).
enum DocumentSearch {

    struct Results: Sendable {
        let matchBlockIds: [String]
    }

    // MARK: Focus after a (re-)run

    /// Why a search runs. Decides where the focused match lands and whether
    /// the document scrolls to it.
    enum Trigger: Equatable {
        /// The reader typed: focus the first match and scroll to it.
        case termChanged
        /// A new parse landed with the find bar open (reload, ⌘R, zoom, theme,
        /// fonts): the same term over new blocks. The focus stays where the
        /// reader left it and the document does NOT move — a reload must not
        /// jump the reader.
        case reparsed
    }

    /// The match index focused when a run's results land. `previous` is the
    /// index focused at that moment (⌘G may have moved it while the run was
    /// in flight); a re-parse keeps it when it still exists and clamps it to
    /// the last match otherwise.
    static func focusedIndex(after trigger: Trigger, previous: Int, matchCount: Int) -> Int {
        guard matchCount > 0 else { return 0 }
        switch trigger {
        case .termChanged: return 0
        case .reparsed: return min(max(previous, 0), matchCount - 1)
        }
    }

    /// Whether landing results scroll the document to the focused match.
    static func scrollsToFocus(after trigger: Trigger, matchCount: Int) -> Bool {
        trigger == .termChanged && matchCount > 0
    }

    /// What a ⌘G / ⇧⌘G step that moved the focus from `oldBlockId` to
    /// `newBlockId` scrolls: the new block into view, or — the same block —
    /// the new match within it (which moves only a block taller than the
    /// window). Nil without a focus.
    enum StepScroll: Equatable {
        case toBlock
        case withinBlock
    }

    static func stepScroll(from oldBlockId: String?, to newBlockId: String?) -> StepScroll? {
        guard let newBlockId else { return nil }
        return newBlockId == oldBlockId ? .withinBlock : .toBlock
    }

    /// The focused block and the occurrence within it that the block's
    /// highlight paints orange: match `index` is the k-th entry of its block
    /// in `matchBlockIds` (one entry per occurrence, reading order). Nil when
    /// `index` is out of range.
    static func focus(in matchBlockIds: [String], at index: Int) -> (blockId: String, occurrence: Int)? {
        guard index >= 0, index < matchBlockIds.count else { return nil }
        let blockId = matchBlockIds[index]
        let occurrence = matchBlockIds[..<index].lazy.filter { $0 == blockId }.count
        return (blockId, occurrence)
    }

    /// Every block a `TextBlockView` draws (paragraphs, quote and alert
    /// bodies, headings) and every table is counted on the string its view
    /// SHOWS, with the matcher its highlight uses — so a block's count is its
    /// number of highlights and the focused occurrence indexes them in
    /// reading order (TS-D9 for tables, since 1.14.1 for the text kinds; until
    /// then quotes, alerts and headings were counted on their markdown and an
    /// inline-math paragraph on its `$…$` source, so a term in markup, a URL
    /// or a formula was counted but never drawn and ⌘G drifted).
    ///
    /// `converted` and `tables` are the measurer's strings for THESE blocks
    /// (`MeasuredBlocks` of the same parse — the views install exactly those);
    /// a missing entry falls back to `displayedString`'s own construction,
    /// which yields the same characters. A table's `TableText` is only used
    /// when it was built from this block for this look (the rule
    /// `TableTextRepresentable` applies — pass the theme the view renders
    /// with). Rendered characters do not depend on the theme or the scale, so
    /// the defaults are exact for callers without a view (tests);
    /// `MarkdownView` passes its own so the measured strings are reused.
    ///
    /// Off-main safe: the renderer and `BlockTextConverter` are what the
    /// background measurer runs, and the math engine is never touched
    /// (`displayedString`).
    static func computeMatches(in blocks: [MarkdownBlock], term: String,
                               converted: [String: NSAttributedString] = [:],
                               tables: [String: TableText] = [:],
                               theme: MarkdownTheme = .cached(for: .light),
                               fontScale: CGFloat = 1) -> Results {
        guard !term.isEmpty else { return Results(matchBlockIds: []) }

        var matches: [String] = []
        let renderer = MarkdownRenderer(theme: theme, fontScale: fontScale)

        for block in blocks {
            // Text kinds: the string their TextBlockView shows.
            if let shown = displayedString(of: block, converted: converted, renderer: renderer) {
                let count = searchMatchRanges(in: shown, term: term).count
                matches.append(contentsOf: repeatElement(block.id, count: count))
                continue
            }

            // Collect the text segments for this block
            let segments: [String]
            switch block.content {
            case .text, .blockquote, .alert, .thinkCard, .heading:
                // Handled above (`displayedString` covers every one of them;
                // an alert without a body has no text view and counts 0).
                segments = []
            case .table(let headers, let rows, let alignments, let style):
                // Counted on the RENDERED string the table view shows (no
                // markup, no link URLs), with the matcher its highlight uses:
                // every counted match is drawn, and the block's focused
                // occurrence is an index into exactly the highlights, in
                // reading order (TS-D9). 1.12 counted the cells' markdown.
                let string: String
                if let measured = tables[block.id],
                   measured.matches(headers: headers, rows: rows, alignments: alignments, style: style,
                                    theme: theme, fontScale: fontScale) {
                    string = measured.string.string
                } else {
                    string = TableTextBuilder.plainString(headers: headers, rows: rows, alignments: alignments,
                                                          style: style, theme: theme, fontScale: fontScale)
                }
                let count = searchMatchRanges(in: string, term: term).count
                matches.append(contentsOf: repeatElement(block.id, count: count))
                continue
            case .codeBlock(let code, _):
                segments = [code]
            case .image(_, let alt, _, _):
                segments = [alt]
            case .imageRow:
                // Not searched: a row draws no captions, and the count must
                // be what the views SHOW. (A picture that cannot show draws
                // its alt in a chip — still not counted, so the count never
                // depends on what has loaded.) A lone image keeps counting
                // its caption.
                segments = []
            case .mathBlock(let latex):
                segments = [latex]
            case .mermaidDiagram(let source):
                segments = [source]
            case .svgImage:
                // Markup, not prose: a hit inside `<path d="...">` could be
                // neither shown nor highlighted, so SVG blocks are not searched.
                segments = []
            }

            // Count individual occurrences across all segments — with the
            // matcher `applyNSSearchHighlight` draws with, so a text row's
            // count is its number of highlights (a length-changing lowercase,
            // "İ", switches both to `.caseInsensitive` on the original).
            for segment in segments {
                let count = searchMatchRanges(in: segment, term: term).count
                matches.append(contentsOf: repeatElement(block.id, count: count))
            }
        }

        return Results(matchBlockIds: matches)
    }

    /// The characters a `TextBlockView`-hosted block shows — the string its
    /// `applyNSSearchHighlight` searches — or nil for the other kinds.
    ///
    /// - The measurer's converted string when there is one: it IS the string
    ///   the view installs (`preconverted`, v1.9 D12).
    /// - Otherwise the construction the view itself runs: the renderer's
    ///   output (`renderQuotedBody` for quote and alert bodies, `renderHeader`
    ///   for headings, the parsed paragraph for `.text`) through
    ///   `BlockTextConverter.makeNSAttributedString`. Without inline math the
    ///   converter's string is the AttributedString's characters (it only
    ///   bridges attributes), so those are taken directly — pinned by
    ///   `SearchTests`. A paragraph WITH inline math — and since v1.15 a
    ///   quote or alert body or a heading with a formula (`$…$` or a quote's
    ///   display `$$…$$`) — shows one attachment character (U+FFFC) per
    ///   formula: its LaTeX is neither counted nor highlighted, the text
    ///   around it is. The converter is run with
    ///   `searchMathPlaceholder`, an engine that never touches SwiftMath
    ///   (main-thread only), so the characters come out of the same code.
    ///   Known limit of this fallback only: a formula SwiftMath refuses to
    ///   typeset is drawn as its italic LaTeX, which the placeholder cannot
    ///   know. `MarkdownView` passes the measured strings (built with the real
    ///   engine) and re-runs the search when they land, so the fallback is
    ///   used only before the first layout.
    static func displayedString(of block: MarkdownBlock,
                                converted: [String: NSAttributedString],
                                renderer: MarkdownRenderer) -> String? {
        switch block.content {
        case .text(let attributed):
            if let shown = converted[block.id] { return shown.string }
            let plain = String(attributed.characters)
            guard BlockTextConverter.containsInlineMath(attributed) else { return plain }
            return BlockTextConverter.makeNSAttributedString(
                from: attributed, hasInlineMath: true,
                theme: renderer.theme, fontScale: renderer.fontScale,
                math: searchMathPlaceholder).string
        case .blockquote(let content, _):
            if let shown = converted[block.id] { return shown.string }
            return shownWithFormulas(renderer.renderQuotedBody(content)) {
                BlockTextConverter.quotedBody($0, renderer: renderer, math: searchMathPlaceholder)
            }
        case .alert(_, let content), .thinkCard(let content):
            // The title is chrome; an empty body has no text view at all.
            guard !content.isEmpty else { return "" }
            if let shown = converted[block.id] { return shown.string }
            return shownWithFormulas(renderer.renderQuotedBody(content)) {
                BlockTextConverter.quotedBody($0, renderer: renderer, math: searchMathPlaceholder)
            }
        case .heading(let level, let title, _):
            // The measurer keeps the title it measured; without it, rendered
            // here exactly as `HeadingBlockView` renders it.
            if let shown = converted[block.id] { return shown.string }
            return shownWithFormulas(renderer.renderHeader(title, level: level)) {
                BlockTextConverter.headingTitle($0, level: level, renderer: renderer, math: searchMathPlaceholder)
            }
        case .table, .codeBlock, .image, .imageRow, .svgImage, .mathBlock, .mermaidDiagram:
            return nil
        }
    }

    /// Quote and alert bodies, headings (v1.15): the rendered characters, or
    /// — when the text has a formula — the converter's string with each
    /// formula as its attachment character, as a math paragraph is counted.
    private static func shownWithFormulas(_ attributed: AttributedString,
                                          convert: (AttributedString) -> NSAttributedString) -> String {
        BlockTextConverter.needsMath(attributed) ? convert(attributed).string : String(attributed.characters)
    }

    /// A math engine for `displayedString` (and `TableTextBuilder.plainString`) only: every formula "typesets" to
    /// an empty 1×1 image, so the converter emits the attachment character a
    /// typeset formula is drawn as. Thread-safe (no SwiftMath, just NSImage).
    static let searchMathPlaceholder = MathRendering(
        inlineImage: { _, _, _ in NSImage(size: NSSize(width: 1, height: 1)) },
        displayHeight: { _, _, _ in 0 })
}
