import CoreGraphics
import CryptoKit
import Foundation

// MARK: - Note Text, Title, Snippet & Hash Utilities

/// Pure Foundation text utilities ported from ClarityPad's tested metadata pipeline:
/// real-time first-line title derivation, body snippet extraction, prefix-capped
/// search excerpting, safe file naming, and SHA-256 content hashing.
enum NoteTextUtilities {

    static let defaultNoteTitle = "New Note"
    static let emptySnippetText = "No additional text"

    private static let supportedExtensions: Set<String> = ["md", "markdown", "mdown", "mkd", "txt"]
    private static let ignoredDirectoryNames: Set<String> = [".git", "node_modules", ".obsidian", ".trash", "DerivedData"]

    // MARK: - Hashing & IDs

    /// Lowercase SHA-256 hex digest of UTF-8 text. Used for incremental save skipping
    /// and incremental backup diffs.
    static func contentHash(_ text: String) -> String {
        let digest = SHA256.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Short 8-character lowercase SHA-256 hex prefix for binary asset filenames.
    static func shortContentHash(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.prefix(4).map { String(format: "%02x", $0) }.joined()
    }

    /// Generates sortable unique workspace identifiers (e.g. `fld_...` / `nte_...`).
    static func generateID(prefix: String) -> String {
        let millis = UInt64(Date().timeIntervalSince1970 * 1000)
        let uuid = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8).lowercased()
        return "\(prefix)_\(String(millis, radix: 36))_\(uuid)"
    }

    // MARK: - Title & Snippet Extraction

    /// Extracts the live display title from the first visible non-empty content line
    /// (ignoring YAML frontmatter and `<think>...</think>` blocks unless nothing else exists).
    static func extractTitleFromFirstLine(_ text: String) -> String {
        let lines = extractVisibleSummaryLines(text, maxLines: 1)
        guard let first = lines.first else { return "" }
        return String(first.prefix(80)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Extracts the first Markdown heading (`# Heading` or Setext heading) outside code fences
    /// and YAML frontmatter, returning nil when the document contains no explicit heading.
    static func extractFirstHeadingTitle(_ text: String) -> String? {
        guard !text.isEmpty else { return nil }
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let allLines = normalized.components(separatedBy: "\n")
        var startIdx = 0
        if allLines.count >= 3 && allLines[0].trimmingCharacters(in: .whitespaces) == "---" {
            for idx in 1..<min(allLines.count, 80) {
                let marker = allLines[idx].trimmingCharacters(in: .whitespaces)
                if marker == "---" || marker == "..." {
                    startIdx = idx + 1
                    break
                }
            }
        }
        var fenceChar: Character?
        var fenceLen = 0
        let scanEnd = min(allLines.count, startIdx + 200)
        for idx in startIdx..<scanEnd {
            let trimmed = allLines[idx].trimmingCharacters(in: .whitespaces)
            if fenceChar == nil {
                if let fence = parseFenceOpen(trimmed) {
                    fenceChar = fence.char
                    fenceLen = fence.length
                    continue
                }
            } else {
                if closesFence(trimmed, char: fenceChar!, length: fenceLen) {
                    fenceChar = nil
                    fenceLen = 0
                }
                continue
            }
            if trimmed.range(of: #"^#{1,6}[ \t]+.+"#, options: .regularExpression) != nil {
                let cleaned = normalizeNFCSegment(String(stripInlineMarkdownForTitle(trimmed).prefix(80)))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty { return cleaned }
            }
            if idx + 1 < scanEnd, !trimmed.isEmpty {
                let nextTrimmed = allLines[idx + 1].trimmingCharacters(in: .whitespaces)
                if nextTrimmed.count >= 2 && (nextTrimmed.allSatisfy({ $0 == "=" }) || nextTrimmed.allSatisfy({ $0 == "-" })) {
                    let cleaned = normalizeNFCSegment(String(stripInlineMarkdownForTitle(trimmed).prefix(80)))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cleaned.isEmpty { return cleaned }
                }
            }
        }
        return nil
    }

    /// Extracts a 1-2 line preview snippet from the body text, skipping the first line
    /// when it already matches `displayedTitle`.
    static func extractSnippetFromContent(_ text: String, displayedTitle: String = "") -> String {
        let lines = extractVisibleSummaryLines(text, maxLines: 5)
        guard !lines.isEmpty else { return emptySnippetText }

        let normalizedTitle = displayedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let firstLineClean = String(lines[0].prefix(80)).trimmingCharacters(in: .whitespacesAndNewlines)
        let skipFirst = !normalizedTitle.isEmpty && (firstLineClean == normalizedTitle || lines[0] == normalizedTitle)
        let bodyLines = skipFirst ? Array(lines.dropFirst()) : lines

        let joined = collapseWhitespace(bodyLines.joined(separator: " "))
        guard !joined.isEmpty else { return emptySnippetText }
        return String(joined.prefix(110)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Extracts a compact normalized body excerpt for sidebar search indexing without
    /// duplicating megabyte documents into `workspace.json`.
    static func extractSearchExcerpt(_ text: String, maxCharacters: Int = 4000) -> String {
        guard !text.isEmpty else { return "" }
        let slice = String(text.prefix(maxCharacters))
        return collapseWhitespace(slice)
    }

    /// Normalizes text for Turkish (`İ/ı/ş/Ş/ğ/Ğ/ü/Ü/ö/Ö/ç/Ç`), German (`ä/ö/ü/ß` -> `a/o/u/ss`),
    /// and general diacritic-insensitive library search filtering.
    static func foldSearchText(_ text: String) -> String {
        guard !text.isEmpty else { return "" }
        let mapped = text
            .replacingOccurrences(of: "İ", with: "i")
            .replacingOccurrences(of: "I\u{0307}", with: "i")
            .replacingOccurrences(of: "ı", with: "i")
            .replacingOccurrences(of: "ß", with: "ss")
            .replacingOccurrences(of: "ẞ", with: "ss")
        return mapped.folding(
            options: [.caseInsensitive, .diacriticInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        )
    }

    /// Combines note title and excerpt into folded lowercase `searchText`.
    static func buildSearchText(title: String, content: String) -> String {
        let excerpt = extractSearchExcerpt(content)
        return foldSearchText(title + "\n" + excerpt)
    }

    /// Extracts summary lines using a bounded 16 KB prefix on multi-megabyte documents
    /// so keystroke latency stays constant while typing in huge files.
    static func extractVisibleSummaryLines(_ text: String, maxLines: Int = 4) -> [String] {
        guard !text.isEmpty else { return [] }
        let prefixCap = 16_384
        if text.utf8.count <= prefixCap {
            return extractVisibleSummaryLinesCore(text, maxLines: maxLines, allowFallback: true)
        }

        let endIdx = cappedScanIndex(in: text, approximateLimit: prefixCap)
        let prefixSlice = String(text[..<endIdx])
        let partial = extractVisibleSummaryLinesCore(prefixSlice, maxLines: maxLines, allowFallback: false)
        if partial.count >= maxLines || partial.joined().count >= 240 {
            return partial
        }
        return extractVisibleSummaryLinesCore(text, maxLines: maxLines, allowFallback: true)
    }

    private static func cappedScanIndex(in text: String, approximateLimit: Int) -> String.Index {
        var idx = text.startIndex
        var count = 0
        while idx < text.endIndex && count < approximateLimit {
            idx = text.index(after: idx)
            count += 1
        }
        // Extend cleanly across YAML frontmatter if it sits near the limit.
        if text.hasPrefix("---\n") || text.hasPrefix("---\r\n") {
            let searchStart = text.index(text.startIndex, offsetBy: min(4, text.count))
            if let fmEnd = text.range(of: "\n---", range: searchStart..<text.endIndex) {
                let afterFm = text.index(fmEnd.upperBound, offsetBy: min(approximateLimit, text.distance(from: fmEnd.upperBound, to: text.endIndex)))
                if afterFm > idx { idx = afterFm }
            }
        }
        // Extend across an unclosed <think>...</think> block if needed so body lines remain reachable.
        let head = String(text[..<idx]).lowercased()
        if let lastOpen = head.range(of: "<think>", options: .backwards),
           (head.range(of: "</think>", options: .backwards)?.lowerBound ?? head.startIndex) < lastOpen.lowerBound {
            if let closeRange = text.range(of: "</think>", options: .caseInsensitive, range: idx..<text.endIndex) {
                idx = text.index(closeRange.upperBound, offsetBy: min(4096, text.distance(from: closeRange.upperBound, to: text.endIndex)))
            } else {
                idx = text.endIndex
            }
        }
        if idx < text.endIndex, let nl = text[idx...].firstIndex(of: "\n") {
            idx = text.index(after: nl)
        }
        return idx
    }

    private static func extractVisibleSummaryLinesCore(_ text: String, maxLines: Int, allowFallback: Bool) -> [String] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        var body = normalized
        var yamlTitle: String?

        // Strip leading YAML frontmatter.
        let lines = normalized.components(separatedBy: "\n")
        if lines.count >= 3 && lines[0].trimmingCharacters(in: .whitespaces) == "---" {
            for idx in 1..<min(lines.count, 80) {
                let trimmed = lines[idx].trimmingCharacters(in: .whitespaces)
                if trimmed == "---" || trimmed == "..." {
                    for fmLine in lines[1..<idx] {
                        let stripped = fmLine.trimmingCharacters(in: .whitespaces)
                        if stripped.lowercased().hasPrefix("title:") {
                            let value = String(stripped.dropFirst(6))
                                .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"'")))
                            if !value.isEmpty { yamlTitle = value }
                            break
                        }
                    }
                    body = lines[(idx + 1)...].joined(separator: "\n")
                    break
                }
            }
        }

        // Capture & strip <think>...</think> reasoning sections first.
        var thinkBlocks: [String] = []
        let thinkPattern = try? NSRegularExpression(pattern: "<think>([\\s\\S]*?)</think>", options: [.caseInsensitive])
        if let thinkPattern {
            let nsBody = body as NSString
            let matches = thinkPattern.matches(in: body, range: NSRange(location: 0, length: nsBody.length))
            for match in matches where match.numberOfRanges > 1 {
                let inner = nsBody.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !inner.isEmpty { thinkBlocks.append(inner) }
            }
            body = thinkPattern.stringByReplacingMatches(in: body, range: NSRange(location: 0, length: nsBody.length), withTemplate: "\n")
        }

        let primary = collectSummaryLines(from: body, maxLines: maxLines)
        if !primary.isEmpty || !allowFallback {
            return primary
        }

        for block in thinkBlocks {
            let fallback = collectSummaryLines(from: block, maxLines: maxLines)
            if !fallback.isEmpty { return fallback }
        }

        if let yamlTitle {
            let cleaned = stripInlineMarkdownForTitle(yamlTitle)
            if !cleaned.isEmpty { return [cleaned] }
        }
        return []
    }

    private static func collectSummaryLines(from text: String, maxLines: Int) -> [String] {
        var collected: [String] = []
        var activeFenceChar: Character?
        var activeFenceLength = 0

        for rawLine in text.components(separatedBy: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if activeFenceChar == nil {
                if let fence = parseFenceOpen(trimmed) {
                    activeFenceChar = fence.char
                    activeFenceLength = fence.length
                    continue
                }
            } else {
                if closesFence(trimmed, char: activeFenceChar!, length: activeFenceLength) {
                    activeFenceChar = nil
                    activeFenceLength = 0
                }
                continue
            }

            if trimmed.isEmpty { continue }
            if trimmed == "$$" || trimmed == "\\[" || trimmed == "\\]" { continue }
            if trimmed.allSatisfy({ $0 == "-" || $0 == "=" || $0 == "*" || $0 == "_" }) && trimmed.count >= 3 {
                continue
            }

            let cleaned = stripInlineMarkdownForTitle(trimmed)
            if !cleaned.isEmpty {
                collected.append(cleaned)
                if collected.count >= maxLines { break }
            }
        }
        return collected
    }

    private static func parseFenceOpen(_ trimmed: String) -> (char: Character, length: Int)? {
        guard let first = trimmed.first, first == "`" || first == "~" else { return nil }
        let run = trimmed.prefix(while: { $0 == first }).count
        guard run >= 3 else { return nil }
        if first == "`" && trimmed.dropFirst(run).contains("`") { return nil }
        return (first, run)
    }

    private static func closesFence(_ trimmed: String, char: Character, length: Int) -> Bool {
        guard let first = trimmed.first, first == char else { return false }
        let run = trimmed.prefix(while: { $0 == char }).count
        guard run >= length else { return false }
        return trimmed.dropFirst(run).trimmingCharacters(in: .whitespaces).isEmpty
    }

    static func stripInlineMarkdownForTitle(_ line: String) -> String {
        var s = line.trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip leading ATX headings, blockquote markers, task checkboxes, or list bullets.
        while true {
            if s.hasPrefix(">") {
                s = String(s.dropFirst()).trimmingCharacters(in: .whitespaces)
                continue
            }
            if let hashRange = s.range(of: #"^#{1,6}\s+"#, options: .regularExpression) {
                s.removeSubrange(hashRange)
                continue
            }
            if let taskRange = s.range(of: #"^(?:[-*+]|\d+[.)])\s+\[[ xX]\]\s+"#, options: .regularExpression) {
                s.removeSubrange(taskRange)
                continue
            }
            if let listRange = s.range(of: #"^(?:[-*+]|\d+[.)])\s+"#, options: .regularExpression) {
                s.removeSubrange(listRange)
                continue
            }
            break
        }
        // Replace markdown links `[label](url)` -> `label`
        if let linkRe = try? NSRegularExpression(pattern: #"!?\[([^\]]+)\]\([^)]+\)"#) {
            s = linkRe.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: "$1")
        }
        // Strip emphasis wrappers & backticks lightly for readable list cards
        s = s.replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "~~", with: "")
            .replacingOccurrences(of: "`", with: "")
        return collapseWhitespace(s)
    }

    private static func collapseWhitespace(_ string: String) -> String {
        string.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    // MARK: - Dates & Grouping

    static func dateGroup(
        for date: Date,
        relativeTo now: Date = Date(),
        calendar: Calendar = .current
    ) -> LibraryDateGroup {
        let todayStart = calendar.startOfDay(for: now)
        if date >= todayStart { return .today }
        if let yesterdayStart = calendar.date(byAdding: .day, value: -1, to: todayStart),
           date >= yesterdayStart {
            return .yesterday
        }
        if let weekStart = calendar.date(byAdding: .day, value: -7, to: todayStart),
           date >= weekStart {
            return .previous7Days
        }
        return .older
    }

    static func formatTimestamp(
        _ date: Date,
        relativeTo now: Date = Date(),
        calendar: Calendar = .current
    ) -> String {
        let todayStart = calendar.startOfDay(for: now)
        if date >= todayStart {
            return date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
        }
        if let yesterdayStart = calendar.date(byAdding: .day, value: -1, to: todayStart),
           date >= yesterdayStart {
            return "Yesterday"
        }
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            return date.formatted(.dateTime.month(.abbreviated).day())
        }
        return date.formatted(.dateTime.month(.abbreviated).day().year())
    }

    // MARK: - File Import & Safe Naming Helpers

    static func isSupportedImportFile(_ url: URL) -> Bool {
        supportedExtensions.contains(url.pathExtension.lowercased())
    }

    static func shouldSkipDirectory(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        return name.hasPrefix(".") || ignoredDirectoryNames.contains(name)
    }

    static func sanitizeFileNameComponent(_ raw: String, fallback: String = "Untitled") -> String {
        let invalid = CharacterSet(charactersIn: "/\\:*?\"<>|\0\n\r\t")
        let pieces = raw.components(separatedBy: invalid)
        var sanitized = pieces.joined(separator: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        while sanitized.hasPrefix(".") {
            sanitized.removeFirst()
        }
        sanitized = sanitized.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sanitized.isEmpty, sanitized != "..", sanitized != "." else {
            return fallback
        }
        return String(sanitized.prefix(120))
    }

    // MARK: - NFC Unicode Path Normalization (F0.4)

    /// Normalizes a single path component (file or directory name) to Unicode NFC
    /// so macOS APFS NFD filenames (e.g. Turkish `ş`, `İ`, `ğ` or German `ä`, `ö`, `ü`, `ß`)
    /// match GitHub and Web NFC paths identically.
    static func normalizeNFCSegment(_ segment: String) -> String {
        segment.precomposedStringWithCanonicalMapping
    }

    /// Normalizes a relative path (`dir/sub/file.md`) to clean forward slashes and Unicode NFC.
    static func normalizeNFCPath(_ path: String) -> String {
        let normalizedSlashes = path.replacingOccurrences(of: "\\", with: "/")
        let segments = normalizedSlashes
            .split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)
            .filter { $0 != "." }
            .map { $0.precomposedStringWithCanonicalMapping }
        return segments.joined(separator: "/")
    }

    /// Normalizes a POSIX filesystem path (`/Users/…`) to Unicode NFC while preserving any leading `/`.
    static func normalizeAbsoluteNFCPath(_ path: String) -> String {
        guard !path.isEmpty else { return "" }
        let hasLeadingSlash = path.hasPrefix("/")
        let core = normalizeNFCPath(path)
        return hasLeadingSlash ? "/" + core : core
    }
}

// MARK: - Trackpad Swipe-to-Delete Physics

enum NoteSwipeOutcome: Equatable {
    case closed
    case open
    case triggerDelete
}

enum NoteSwipePhysics {
    static let revealOffset: CGFloat = -56
    static let openThreshold: CGFloat = -26
    static let closeFromOpenThreshold: CGFloat = -42
    static let fullDeleteThreshold: CGFloat = -118
    static let minOffset: CGFloat = -152
    static let maxRightBounce: CGFloat = 12

    static func physicalHorizontalDelta(scrollingDeltaX: CGFloat, isDirectionInvertedFromDevice: Bool) -> CGFloat {
        isDirectionInvertedFromDevice ? scrollingDeltaX : -scrollingDeltaX
    }

    static func clampedOffset(from current: CGFloat, adding deltaX: CGFloat) -> CGFloat {
        let raw = current + deltaX
        if raw > 0 {
            return min(raw * 0.25, maxRightBounce)
        }
        if raw < fullDeleteThreshold {
            let excess = raw - fullDeleteThreshold
            return max(fullDeleteThreshold + excess * 0.45, minOffset)
        }
        return raw
    }

    static func outcomeOnRelease(offsetX: CGFloat, startedOpen: Bool) -> NoteSwipeOutcome {
        if offsetX <= fullDeleteThreshold {
            return .triggerDelete
        }
        if startedOpen {
            return offsetX > closeFromOpenThreshold ? .closed : .open
        }
        return offsetX <= openThreshold ? .open : .closed
    }
}
