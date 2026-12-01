import Foundation

/// Pure-Swift static Markdown + LaTeX math to HTML renderer for the
/// sandboxed Finder Spacebar Quick Look extension (`QLPreviewReply` `.html`).
enum QuickLookMarkdownHTML {
    private static let maxBlockDepth = 16
    private static let maxMathDepth = 24

    static func render(markdown: String, title: String) -> String {
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var lines = normalized.components(separatedBy: "\n")

        var frontmatterHTML = ""
        if let fm = extractFrontmatter(from: &lines) {
            frontmatterHTML = renderFrontmatterHTML(fm)
        }

        let bodyHTML = renderBlocks(lines, depth: 0)
        let renderedBody = bodyHTML.isEmpty && frontmatterHTML.isEmpty
            ? "<p class=\"empty-doc\">Empty Markdown document</p>"
            : bodyHTML

        return """
        <!DOCTYPE html>
        <html lang="en">
        <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width, initial-scale=1.0" />
        <title>\(escapeHTML(title))</title>
        <style>
        \(stylesheet)
        </style>
        </head>
        <body>
          <main class="page">
            \(frontmatterHTML)
            \(renderedBody)
          </main>
        </body>
        </html>
        """
    }

    // MARK: - Frontmatter

    private static func extractFrontmatter(from lines: inout [String]) -> [(String, String)]? {
        guard lines.count >= 3,
              lines[0].trimmingCharacters(in: .whitespaces) == "---" else {
            return nil
        }

        let searchLimit = min(lines.count, 64)
        var closingIndex: Int?
        for i in 1..<searchLimit {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if trimmed == "---" || trimmed == "..." {
                closingIndex = i
                break
            }
        }
        guard let end = closingIndex, end > 1 else { return nil }

        var pairs: [(String, String)] = []
        for i in 1..<end {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            guard let colon = line.firstIndex(of: ":") else {
                if let lastIdx = pairs.indices.last, (line.hasPrefix("  ") || line.hasPrefix("\t")) {
                    let prev = pairs[lastIdx]
                    pairs[lastIdx] = (prev.0, prev.1.isEmpty ? trimmed : "\(prev.1), \(trimmed)")
                    continue
                }
                return nil
            }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            var value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            if (value.hasPrefix("\"") && value.hasSuffix("\"") && value.count >= 2)
                || (value.hasPrefix("'") && value.hasSuffix("'") && value.count >= 2) {
                value = String(value.dropFirst().dropLast())
            }
            if !key.isEmpty {
                pairs.append((key, value))
            }
        }

        guard !pairs.isEmpty else { return nil }
        lines.removeFirst(end + 1)
        return pairs
    }

    private static func renderFrontmatterHTML(_ pairs: [(String, String)]) -> String {
        var rows = ""
        for (key, value) in pairs {
            rows += "<tr><th>\(escapeHTML(key))</th><td>\(renderInline(value))</td></tr>\n"
        }
        return "<section class=\"frontmatter\"><table><tbody>\(rows)</tbody></table></section>\n"
    }

    // MARK: - Block Parser

    private static func renderBlocks(_ lines: [String], depth: Int) -> String {
        guard depth < maxBlockDepth else {
            let escaped = escapeHTML(lines.joined(separator: "\n"))
            return "<pre><code>\(escaped)</code></pre>\n"
        }

        var html = ""
        var i = 0
        let count = lines.count

        while i < count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                i += 1
                continue
            }

            if let fence = parseFenceOpener(trimmed) {
                i = consumeFencedCode(lines: lines, start: i, marker: fence.char, length: fence.length, info: fence.info, into: &html)
                continue
            }

            if isThinkOpener(trimmed) {
                i = consumeThinkBlock(lines: lines, start: i, depth: depth, into: &html)
                continue
            }

            if let mathResult = consumeDisplayMath(lines: lines, start: i) {
                html += "<div class=\"math-block\">\(renderMathHTML(mathResult.latex, depth: 0))</div>\n"
                i = mathResult.nextIndex
                continue
            }

            if let heading = parseATXHeading(trimmed) {
                html += "<h\(heading.level)>\(renderInline(heading.text))</h\(heading.level)>\n"
                i += 1
                continue
            }

            if isHorizontalRule(trimmed) {
                html += "<hr />\n"
                i += 1
                continue
            }

            if trimmed.hasPrefix(">") {
                i = consumeBlockquote(lines: lines, start: i, depth: depth, into: &html)
                continue
            }

            if let table = consumeTable(lines: lines, start: i) {
                html += table.html
                i = table.nextIndex
                continue
            }

            if parseListItem(line) != nil {
                let listResult = consumeList(lines: lines, start: i, depth: depth)
                html += listResult.html
                i = listResult.nextIndex
                continue
            }

            // Setext heading check
            if i + 1 < count, let setextLevel = parseSetextUnderline(lines[i + 1].trimmingCharacters(in: .whitespaces)) {
                html += "<h\(setextLevel)>\(renderInline(trimmed))</h\(setextLevel)>\n"
                i += 2
                continue
            }

            // Paragraph
            var paraLines: [String] = []
            while i < count {
                let current = lines[i]
                let currentTrimmed = current.trimmingCharacters(in: .whitespaces)
                if currentTrimmed.isEmpty { break }
                if !paraLines.isEmpty {
                    if parseFenceOpener(currentTrimmed) != nil
                        || isThinkOpener(currentTrimmed)
                        || startsDisplayMath(currentTrimmed)
                        || parseATXHeading(currentTrimmed) != nil
                        || isHorizontalRule(currentTrimmed)
                        || currentTrimmed.hasPrefix(">")
                        || parseListItem(current) != nil {
                        break
                    }
                    if i + 1 < count && isTableSeparator(lines[i + 1]) && current.contains("|") {
                        break
                    }
                    if let setextLevel = parseSetextUnderline(currentTrimmed) {
                        let text = joinParagraphLines(paraLines)
                        html += "<h\(setextLevel)>\(renderInline(text))</h\(setextLevel)>\n"
                        paraLines.removeAll()
                        i += 1
                        break
                    }
                }
                paraLines.append(current)
                i += 1
            }

            if !paraLines.isEmpty {
                html += "<p>\(renderParagraphInline(paraLines))</p>\n"
            }
        }

        return html
    }

    private static func joinParagraphLines(_ lines: [String]) -> String {
        lines.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
    }

    private static func renderParagraphInline(_ lines: [String]) -> String {
        var out = ""
        for (idx, raw) in lines.enumerated() {
            let trimmedLeading = raw.drop(while: { $0 == " " || $0 == "\t" })
            let hasHardBreak = raw.hasSuffix("  ") || trimmedLeading.hasSuffix("\\")
            var clean = String(trimmedLeading)
            if clean.hasSuffix("\\") && idx + 1 < lines.count {
                clean.removeLast()
            } else {
                clean = clean.trimmingCharacters(in: .whitespaces)
            }
            out += renderInline(clean)
            if idx + 1 < lines.count {
                out += hasHardBreak ? "<br />\n" : " "
            }
        }
        return out
    }

    // MARK: - Fenced Code

    private struct FenceOpener {
        let char: Character
        let length: Int
        let info: String
    }

    private static func parseFenceOpener(_ trimmed: String) -> FenceOpener? {
        guard let first = trimmed.first, first == "`" || first == "~" else { return nil }
        let count = trimmed.prefix(while: { $0 == first }).count
        guard count >= 3 else { return nil }
        let info = String(trimmed.dropFirst(count)).trimmingCharacters(in: .whitespaces)
        if first == "`" && info.contains("`") { return nil }
        return FenceOpener(char: first, length: count, info: info)
    }

    private static func consumeFencedCode(
        lines: [String],
        start: Int,
        marker: Character,
        length: Int,
        info: String,
        into html: inout String
    ) -> Int {
        var codeLines: [String] = []
        var i = start + 1
        while i < lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            let run = trimmed.prefix(while: { $0 == marker }).count
            if run >= length && trimmed.dropFirst(run).trimmingCharacters(in: .whitespaces).isEmpty {
                i += 1
                break
            }
            codeLines.append(lines[i])
            i += 1
        }

        let lang = info.split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? ""
        let headerHTML = lang.isEmpty
            ? ""
            : "<div class=\"code-header\"><span class=\"code-lang\">\(escapeHTML(lang))</span></div>"
        let escapedCode = escapeHTML(codeLines.joined(separator: "\n"))
        html += "<div class=\"code-block\">\(headerHTML)<pre><code>\(escapedCode)</code></pre></div>\n"
        return i
    }

    // MARK: - Think Blocks

    private static func isThinkOpener(_ trimmed: String) -> Bool {
        let lower = trimmed.lowercased()
        return lower.hasPrefix("<think>") || lower.hasPrefix("<thinking>")
    }

    private static func consumeThinkBlock(lines: [String], start: Int, depth: Int, into html: inout String) -> Int {
        let first = lines[start].trimmingCharacters(in: .whitespaces)
        let lowerFirst = first.lowercased()
        let openTagLen = lowerFirst.hasPrefix("<thinking>") ? 10 : 7
        let afterOpen = String(first.dropFirst(openTagLen))

        var innerLines: [String] = []
        if let closeRange = afterOpen.range(of: "</think>", options: .caseInsensitive)
            ?? afterOpen.range(of: "</thinking>", options: .caseInsensitive) {
            let single = String(afterOpen[..<closeRange.lowerBound]).trimmingCharacters(in: .whitespaces)
            if !single.isEmpty { innerLines.append(single) }
            let rendered = renderBlocks(innerLines, depth: depth + 1)
            html += "<details class=\"think-card\"><summary>Reasoning</summary><div class=\"think-body\">\(rendered)</div></details>\n"
            return start + 1
        }

        if !afterOpen.trimmingCharacters(in: .whitespaces).isEmpty {
            innerLines.append(afterOpen)
        }

        var i = start + 1
        while i < lines.count {
            let line = lines[i]
            if let closeRange = line.range(of: "</think>", options: .caseInsensitive)
                ?? line.range(of: "</thinking>", options: .caseInsensitive) {
                let before = String(line[..<closeRange.lowerBound])
                if !before.trimmingCharacters(in: .whitespaces).isEmpty {
                    innerLines.append(before)
                }
                i += 1
                break
            }
            innerLines.append(line)
            i += 1
        }

        let rendered = renderBlocks(innerLines, depth: depth + 1)
        html += "<details class=\"think-card\"><summary>Reasoning</summary><div class=\"think-body\">\(rendered)</div></details>\n"
        return i
    }

    // MARK: - Display Math Blocks

    private static func startsDisplayMath(_ trimmed: String) -> Bool {
        trimmed.hasPrefix("$$") || trimmed.hasPrefix("\\[")
    }

    private static func consumeDisplayMath(lines: [String], start: Int) -> (latex: String, nextIndex: Int)? {
        let trimmed = lines[start].trimmingCharacters(in: .whitespaces)
        let openDelimiter: String
        let closeDelimiter: String
        if trimmed.hasPrefix("$$") {
            openDelimiter = "$$"
            closeDelimiter = "$$"
        } else if trimmed.hasPrefix("\\[") {
            openDelimiter = "\\["
            closeDelimiter = "\\]"
        } else {
            return nil
        }

        let rest = String(trimmed.dropFirst(openDelimiter.count))
        if let closeRange = rest.range(of: closeDelimiter) {
            let afterClose = String(rest[closeRange.upperBound...]).trimmingCharacters(in: .whitespaces)
            if afterClose.isEmpty {
                let inner = String(rest[..<closeRange.lowerBound]).trimmingCharacters(in: .whitespaces)
                return (inner, start + 1)
            }
            return nil
        }

        var mathLines: [String] = []
        if !rest.trimmingCharacters(in: .whitespaces).isEmpty {
            mathLines.append(rest)
        }

        var i = start + 1
        while i < lines.count {
            let line = lines[i]
            let lineTrimmed = line.trimmingCharacters(in: .whitespaces)
            if lineTrimmed == closeDelimiter {
                return (mathLines.joined(separator: "\n"), i + 1)
            }
            if let closeRange = line.range(of: closeDelimiter),
               line[closeRange.upperBound...].trimmingCharacters(in: .whitespaces).isEmpty {
                let prefix = String(line[..<closeRange.lowerBound])
                if !prefix.trimmingCharacters(in: .whitespaces).isEmpty {
                    mathLines.append(prefix)
                }
                return (mathLines.joined(separator: "\n"), i + 1)
            }
            mathLines.append(line)
            i += 1
        }

        return (mathLines.joined(separator: "\n"), i)
    }

    // MARK: - Headings & Rules

    private static func parseATXHeading(_ trimmed: String) -> (level: Int, text: String)? {
        let hashes = trimmed.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(hashes) else { return nil }
        let rest = trimmed.dropFirst(hashes)
        guard rest.isEmpty || rest.first == " " || rest.first == "\t" else { return nil }
        var text = String(rest).trimmingCharacters(in: .whitespaces)
        // Strip optional closing ATX hashes (`## Title ##`)
        if text.hasSuffix("#") {
            let withoutTrailingHashes = text.reversed().drop(while: { $0 == "#" }).reversed()
            if withoutTrailingHashes.isEmpty || withoutTrailingHashes.last == " " || withoutTrailingHashes.last == "\t" {
                text = String(withoutTrailingHashes).trimmingCharacters(in: .whitespaces)
            }
        }
        return (hashes, text)
    }

    private static func parseSetextUnderline(_ trimmed: String) -> Int? {
        guard !trimmed.isEmpty else { return nil }
        if trimmed.allSatisfy({ $0 == "=" }) { return 1 }
        if trimmed.count >= 2 && trimmed.allSatisfy({ $0 == "-" }) { return 2 }
        return nil
    }

    private static func isHorizontalRule(_ trimmed: String) -> Bool {
        let compact = trimmed.filter { $0 != " " && $0 != "\t" }
        guard compact.count >= 3, let first = compact.first,
              first == "-" || first == "*" || first == "_" else {
            return false
        }
        return compact.allSatisfy { $0 == first }
    }

    // MARK: - Blockquotes & GitHub Admonitions

    private static func consumeBlockquote(lines: [String], start: Int, depth: Int, into html: inout String) -> Int {
        var innerLines: [String] = []
        var i = start
        while i < lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix(">") else { break }
            var dropped = String(trimmed.dropFirst())
            if dropped.hasPrefix(" ") { dropped.removeFirst() }
            innerLines.append(dropped)
            i += 1
        }

        if let firstNonEmptyIdx = innerLines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }),
           let alert = parseAlertMarker(innerLines[firstNonEmptyIdx]) {
            var bodyLines = Array(innerLines.dropFirst(firstNonEmptyIdx + 1))
            if !alert.remainder.isEmpty {
                bodyLines.insert(alert.remainder, at: 0)
            }
            let renderedBody = renderBlocks(bodyLines, depth: depth + 1)
            html += """
            <aside class="callout callout-\(alert.cssKind)">
              <div class="callout-title">\(escapeHTML(alert.label))</div>
              <div class="callout-body">\(renderedBody)</div>
            </aside>

            """
            return i
        }

        let rendered = renderBlocks(innerLines, depth: depth + 1)
        html += "<blockquote>\(rendered)</blockquote>\n"
        return i
    }

    private static func parseAlertMarker(_ line: String) -> (cssKind: String, label: String, remainder: String)? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let kinds: [(tag: String, css: String, label: String)] = [
            ("[!NOTE]", "note", "Note"),
            ("[!TIP]", "tip", "Tip"),
            ("[!IMPORTANT]", "important", "Important"),
            ("[!WARNING]", "warning", "Warning"),
            ("[!CAUTION]", "caution", "Caution"),
        ]
        let upper = trimmed.uppercased()
        for entry in kinds where upper.hasPrefix(entry.tag) {
            let rem = String(trimmed.dropFirst(entry.tag.count)).trimmingCharacters(in: .whitespaces)
            return (entry.css, entry.label, rem)
        }
        return nil
    }

    // MARK: - GFM Tables

    private enum TableAlign {
        case left, center, right
        var cssText: String {
            switch self {
            case .left: return "left"
            case .center: return "center"
            case .right: return "right"
            }
        }
    }

    private static func consumeTable(lines: [String], start: Int) -> (html: String, nextIndex: Int)? {
        guard start + 1 < lines.count else { return nil }
        let headerLine = lines[start]
        let sepLine = lines[start + 1]
        guard headerLine.contains("|"), isTableSeparator(sepLine) else { return nil }

        let headers = splitTableCells(headerLine)
        let sepCells = splitTableCells(sepLine)
        guard !headers.isEmpty, headers.count == sepCells.count else { return nil }

        let alignments: [TableAlign] = sepCells.map { cell in
            let t = cell.trimmingCharacters(in: .whitespaces)
            let left = t.hasPrefix(":")
            let right = t.hasSuffix(":")
            if left && right { return .center }
            if right { return .right }
            return .left
        }

        var bodyRows: [[String]] = []
        var i = start + 2
        while i < lines.count {
            let rowLine = lines[i]
            let rowTrimmed = rowLine.trimmingCharacters(in: .whitespaces)
            if rowTrimmed.isEmpty || !rowTrimmed.contains("|") { break }
            if parseFenceOpener(rowTrimmed) != nil || rowTrimmed.hasPrefix(">") { break }
            bodyRows.append(splitTableCells(rowLine))
            i += 1
        }

        var tableHTML = "<div class=\"table-wrap\"><table>\n<thead><tr>"
        for (idx, cell) in headers.enumerated() {
            let align = alignments[idx].cssText
            tableHTML += "<th style=\"text-align:\(align)\">\(renderInline(cell))</th>"
        }
        tableHTML += "</tr></thead>\n<tbody>\n"
        for row in bodyRows {
            tableHTML += "<tr>"
            for col in 0..<headers.count {
                let cellText = col < row.count ? row[col] : ""
                let align = alignments[col].cssText
                tableHTML += "<td style=\"text-align:\(align)\">\(renderInline(cellText))</td>"
            }
            tableHTML += "</tr>\n"
        }
        tableHTML += "</tbody></table></div>\n"
        return (tableHTML, i)
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("|") || trimmed.contains("-") else { return false }
        let cells = splitTableCells(trimmed)
        guard !cells.isEmpty else { return false }
        return cells.allSatisfy { cell in
            var c = cell.trimmingCharacters(in: .whitespaces)
            guard !c.isEmpty else { return false }
            if c.hasPrefix(":") { c.removeFirst() }
            if c.hasSuffix(":") { c.removeLast() }
            return !c.isEmpty && c.allSatisfy { $0 == "-" }
        }
    }

    private static func splitTableCells(_ line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") && !trimmed.hasSuffix("\\|") { trimmed.removeLast() }

        var cells: [String] = []
        var current = ""
        let chars = Array(trimmed)
        var i = 0
        var inCode = false

        while i < chars.count {
            let ch = chars[i]
            if ch == "\\" && i + 1 < chars.count && chars[i + 1] == "|" {
                current.append("|")
                i += 2
                continue
            }
            if ch == "`" {
                inCode.toggle()
                current.append(ch)
                i += 1
                continue
            }
            if ch == "|" && !inCode {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
                i += 1
                continue
            }
            current.append(ch)
            i += 1
        }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }

    // MARK: - Lists & Checklists

    private struct ParsedListItem {
        let indent: Int
        let ordered: Bool
        let startNumber: Int
        let content: String
        let taskChecked: Bool?
    }

    private static func parseListItem(_ line: String) -> ParsedListItem? {
        var indent = 0
        var idx = line.startIndex
        while idx < line.endIndex {
            let ch = line[idx]
            if ch == " " {
                indent += 1
            } else if ch == "\t" {
                indent += 2
            } else {
                break
            }
            idx = line.index(after: idx)
        }
        let rest = line[idx...]
        guard let first = rest.first else { return nil }

        if first == "-" || first == "*" || first == "+" {
            let afterMarker = rest.dropFirst()
            guard afterMarker.first == " " || afterMarker.first == "\t" else { return nil }
            let rawContent = String(afterMarker.dropFirst()).trimmingCharacters(in: .whitespaces)
            let (checked, finalContent) = extractTaskPrefix(rawContent)
            return ParsedListItem(indent: indent, ordered: false, startNumber: 1, content: finalContent, taskChecked: checked)
        }

        if first.isNumber {
            let digits = rest.prefix(while: { $0.isNumber })
            guard digits.count <= 6 else { return nil }
            let afterDigits = rest.dropFirst(digits.count)
            guard let delim = afterDigits.first, delim == "." || delim == ")" else { return nil }
            let afterDelim = afterDigits.dropFirst()
            guard afterDelim.first == " " || afterDelim.first == "\t" else { return nil }
            let rawContent = String(afterDelim.dropFirst()).trimmingCharacters(in: .whitespaces)
            let (checked, finalContent) = extractTaskPrefix(rawContent)
            return ParsedListItem(
                indent: indent,
                ordered: true,
                startNumber: Int(digits) ?? 1,
                content: finalContent,
                taskChecked: checked
            )
        }

        return nil
    }

    private static func extractTaskPrefix(_ text: String) -> (Bool?, String) {
        if text.hasPrefix("[ ] ") {
            return (false, String(text.dropFirst(4)))
        }
        if text.hasPrefix("[x] ") || text.hasPrefix("[X] ") {
            return (true, String(text.dropFirst(4)))
        }
        return (nil, text)
    }

    private static func consumeList(lines: [String], start: Int, depth: Int) -> (html: String, nextIndex: Int) {
        guard let first = parseListItem(lines[start]), depth < maxBlockDepth else {
            return ("", start + 1)
        }

        let baseIndent = first.indent
        let isOrdered = first.ordered
        let tag = isOrdered ? "ol" : "ul"
        let startAttr = (isOrdered && first.startNumber != 1) ? " start=\"\(first.startNumber)\"" : ""

        var itemsHTML = ""
        var i = start

        while i < lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                var peek = i + 1
                while peek < lines.count && lines[peek].trimmingCharacters(in: .whitespaces).isEmpty {
                    peek += 1
                }
                if peek < lines.count,
                   let nextItem = parseListItem(lines[peek]),
                   nextItem.indent >= baseIndent,
                   nextItem.indent > baseIndent || nextItem.ordered == isOrdered {
                    i = peek
                    continue
                }
                break
            }

            guard let parsed = parseListItem(lines[i]) else { break }
            if parsed.indent < baseIndent || (parsed.indent == baseIndent && parsed.ordered != isOrdered) {
                break
            }
            if parsed.indent > baseIndent {
                let nested = consumeList(lines: lines, start: i, depth: depth + 1)
                itemsHTML += nested.html
                i = nested.nextIndex
                continue
            }

            // Collect continuation lines or sub-lists belonging to this item
            var bodyParts = [parsed.content]
            var nestedHTML = ""
            i += 1

            while i < lines.count {
                let cont = lines[i]
                let contTrimmed = cont.trimmingCharacters(in: .whitespaces)
                if contTrimmed.isEmpty { break }
                if let nextItem = parseListItem(cont) {
                    if nextItem.indent > baseIndent {
                        let nested = consumeList(lines: lines, start: i, depth: depth + 1)
                        nestedHTML += nested.html
                        i = nested.nextIndex
                        continue
                    }
                    break
                }
                if parseFenceOpener(contTrimmed) != nil || parseATXHeading(contTrimmed) != nil
                    || isHorizontalRule(contTrimmed) || contTrimmed.hasPrefix(">") {
                    break
                }
                if cont.hasPrefix("  ") || cont.hasPrefix("\t") {
                    bodyParts.append(contTrimmed)
                    i += 1
                } else {
                    break
                }
            }

            let textHTML = renderInline(bodyParts.joined(separator: " "))
            if let checked = parsed.taskChecked {
                let cls = checked ? "checked" : "unchecked"
                let glyph = checked ? "&#10003;" : ""
                itemsHTML += "<li class=\"task-item\"><span class=\"task-box \(cls)\">\(glyph)</span><span class=\"task-text \(cls)\">\(textHTML)</span>\(nestedHTML)</li>\n"
            } else {
                itemsHTML += "<li>\(textHTML)\(nestedHTML)</li>\n"
            }
        }

        return ("<\(tag)\(startAttr)>\n\(itemsHTML)</\(tag)>\n", i)
    }

    // MARK: - Inline Scanner

    private static func renderInline(_ text: String, depth: Int = 0) -> String {
        guard depth < 8 else { return escapeHTML(text) }
        let chars = Array(text)
        let n = chars.count
        var out = ""
        var i = 0

        while i < n {
            let ch = chars[i]

            // Backslash escape
            if ch == "\\" && i + 1 < n {
                let next = chars[i + 1]
                if next == "(" {
                    if let closeIdx = findInlineDelimiter(chars, from: i + 2, delimiter: ["\\", ")"]) {
                        let latex = String(chars[(i + 2)..<closeIdx])
                        out += "<span class=\"math-inline\">\(renderMathHTML(latex, depth: 0))</span>"
                        i = closeIdx + 2
                        continue
                    }
                }
                if next.isASCIIPunctuation {
                    out += escapeHTML(String(next))
                    i += 2
                    continue
                }
            }

            // Inline code span
            if ch == "`" {
                let tickCount = countRun(chars, from: i, char: "`")
                if let closeIdx = findClosingBackticks(chars, from: i + tickCount, count: tickCount) {
                    var code = String(chars[(i + tickCount)..<closeIdx])
                    if code.count >= 2 && code.first == " " && code.last == " "
                        && !code.allSatisfy({ $0 == " " }) {
                        code = String(code.dropFirst().dropLast())
                    }
                    out += "<code>\(escapeHTML(code))</code>"
                    i = closeIdx + tickCount
                    continue
                }
            }

            // Inline math $...$
            if ch == "$" && (i + 1 < n && chars[i + 1] != "$") {
                if let closeIdx = findClosingDollar(chars, from: i + 1) {
                    let latex = String(chars[(i + 1)..<closeIdx])
                    out += "<span class=\"math-inline\">\(renderMathHTML(latex, depth: 0))</span>"
                    i = closeIdx + 1
                    continue
                }
            }

            // Image ![alt](url)
            if ch == "!" && i + 1 < n && chars[i + 1] == "[" {
                if let parsed = parseBracketLink(chars, from: i + 1) {
                    let alt = escapeHTML(parsed.label)
                    if let safe = sanitizeURL(parsed.url) {
                        out += "<img src=\"\(escapeHTML(safe))\" alt=\"\(alt)\" />"
                    } else {
                        out += "<span class=\"img-fallback\">[\(alt)]</span>"
                    }
                    i = parsed.nextIndex
                    continue
                }
            }

            // Link [label](url)
            if ch == "[" {
                if let parsed = parseBracketLink(chars, from: i) {
                    let labelHTML = renderInline(parsed.label, depth: depth + 1)
                    if let safe = sanitizeURL(parsed.url) {
                        out += "<a href=\"\(escapeHTML(safe))\">\(labelHTML)</a>"
                    } else {
                        out += labelHTML
                    }
                    i = parsed.nextIndex
                    continue
                }
            }

            // Autolink <https://...>
            if ch == "<", let gt = chars[i...].firstIndex(of: ">") {
                let candidate = String(chars[(i + 1)..<gt])
                if (candidate.hasPrefix("https://") || candidate.hasPrefix("http://") || candidate.hasPrefix("mailto:"))
                    && !candidate.contains(" ") {
                    let escaped = escapeHTML(candidate)
                    out += "<a href=\"\(escaped)\">\(escaped)</a>"
                    i = gt + 1
                    continue
                }
            }

            // Highlight ==...==
            if ch == "=" && i + 1 < n && chars[i + 1] == "=" {
                if let closeIdx = findClosingPair(chars, from: i + 2, char: "=", len: 2) {
                    let inner = String(chars[(i + 2)..<closeIdx])
                    out += "<mark>\(renderInline(inner, depth: depth + 1))</mark>"
                    i = closeIdx + 2
                    continue
                }
            }

            // Strikethrough ~~...~~
            if ch == "~" && i + 1 < n && chars[i + 1] == "~" {
                if let closeIdx = findClosingPair(chars, from: i + 2, char: "~", len: 2) {
                    let inner = String(chars[(i + 2)..<closeIdx])
                    out += "<del>\(renderInline(inner, depth: depth + 1))</del>"
                    i = closeIdx + 2
                    continue
                }
            }

            // Bold / Italic (* or _)
            if ch == "*" || ch == "_" {
                let run = countRun(chars, from: i, char: ch)
                let canOpen = ch == "*" || i == 0 || !chars[i - 1].isAlphanumeric
                if canOpen && run >= 1 {
                    let len = min(run, 3)
                    if let closeIdx = findClosingEmphasis(chars, from: i + len, char: ch, len: len) {
                        let inner = String(chars[(i + len)..<closeIdx])
                        let innerHTML = renderInline(inner, depth: depth + 1)
                        switch len {
                        case 3: out += "<strong><em>\(innerHTML)</em></strong>"
                        case 2: out += "<strong>\(innerHTML)</strong>"
                        default: out += "<em>\(innerHTML)</em>"
                        }
                        i = closeIdx + len
                        continue
                    }
                }
            }

            out += escapeHTML(String(ch))
            i += 1
        }

        return out
    }

    private static func countRun(_ chars: [Character], from start: Int, char: Character) -> Int {
        var idx = start
        while idx < chars.count && chars[idx] == char { idx += 1 }
        return idx - start
    }

    private static func findClosingBackticks(_ chars: [Character], from start: Int, count: Int) -> Int? {
        var i = start
        while i < chars.count {
            if chars[i] == "`" {
                let run = countRun(chars, from: i, char: "`")
                if run == count { return i }
                i += run
                continue
            }
            i += 1
        }
        return nil
    }

    private static func findInlineDelimiter(_ chars: [Character], from start: Int, delimiter: [Character]) -> Int? {
        guard delimiter.count == 2 else { return nil }
        var i = start
        while i + 1 < chars.count {
            if chars[i] == delimiter[0] && chars[i + 1] == delimiter[1] {
                return i
            }
            i += 1
        }
        return nil
    }

    private static func findClosingDollar(_ chars: [Character], from start: Int) -> Int? {
        guard start < chars.count, !chars[start].isWhitespace else { return nil }
        // Avoid treating currency like `$120` or `$5.00` as math when there's no closing $
        var i = start
        while i < chars.count {
            let ch = chars[i]
            if ch == "\\" {
                i += 2
                continue
            }
            if ch == "$" {
                guard i > start, !chars[i - 1].isWhitespace else { return nil }
                if i + 1 < chars.count && chars[i + 1].isNumber { return nil }
                return i
            }
            i += 1
        }
        return nil
    }

    private static func findClosingPair(_ chars: [Character], from start: Int, char: Character, len: Int) -> Int? {
        var i = start
        while i + len <= chars.count {
            if chars[i] == "\\" {
                i += 2
                continue
            }
            if chars[i] == char && countRun(chars, from: i, char: char) >= len {
                if i > start { return i }
            }
            i += 1
        }
        return nil
    }

    private static func findClosingEmphasis(_ chars: [Character], from start: Int, char: Character, len: Int) -> Int? {
        guard start < chars.count, !chars[start].isWhitespace else { return nil }
        var i = start
        while i + len <= chars.count {
            if chars[i] == "\\" {
                i += 2
                continue
            }
            if chars[i] == "`" {
                let tickRun = countRun(chars, from: i, char: "`")
                if let endTick = findClosingBackticks(chars, from: i + tickRun, count: tickRun) {
                    i = endTick + tickRun
                    continue
                }
            }
            if chars[i] == char && countRun(chars, from: i, char: char) >= len {
                let prevOK = i > start && !chars[i - 1].isWhitespace
                let nextIdx = i + len
                let boundaryOK = char == "*" || nextIdx >= chars.count || !chars[nextIdx].isAlphanumeric
                if prevOK && boundaryOK {
                    return i
                }
            }
            i += 1
        }
        return nil
    }

    private static func parseBracketLink(_ chars: [Character], from start: Int) -> (label: String, url: String, nextIndex: Int)? {
        guard start < chars.count, chars[start] == "[" else { return nil }
        var depth = 1
        var i = start + 1
        while i < chars.count && depth > 0 {
            if chars[i] == "\\" {
                i += 2
                continue
            }
            if chars[i] == "[" { depth += 1 }
            else if chars[i] == "]" { depth -= 1 }
            if depth == 0 { break }
            i += 1
        }
        guard depth == 0, i + 1 < chars.count, chars[i + 1] == "(" else { return nil }

        let label = String(chars[(start + 1)..<i])
        var pDepth = 1
        var j = i + 2
        while j < chars.count && pDepth > 0 {
            if chars[j] == "\\" {
                j += 2
                continue
            }
            if chars[j] == "(" { pDepth += 1 }
            else if chars[j] == ")" { pDepth -= 1 }
            if pDepth == 0 { break }
            j += 1
        }
        guard pDepth == 0 else { return nil }

        var rawDest = String(chars[(i + 2)..<j]).trimmingCharacters(in: .whitespaces)
        // Strip optional title `"title"` at end
        if rawDest.hasPrefix("<"), let gt = rawDest.firstIndex(of: ">") {
            rawDest = String(rawDest[rawDest.index(after: rawDest.startIndex)..<gt])
        } else if let spaceIdx = rawDest.firstIndex(where: { $0.isWhitespace }) {
            rawDest = String(rawDest[..<spaceIdx])
        }
        return (label, rawDest, j + 1)
    }

    private static func sanitizeURL(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("javascript:") || lower.hasPrefix("vbscript:") || lower.hasPrefix("data:text/") {
            return nil
        }
        if lower.hasPrefix("data:") {
            let safeImage = lower.hasPrefix("data:image/png")
                || lower.hasPrefix("data:image/jpeg")
                || lower.hasPrefix("data:image/jpg")
                || lower.hasPrefix("data:image/gif")
                || lower.hasPrefix("data:image/webp")
            return safeImage ? trimmed : nil
        }
        return trimmed
    }

    // MARK: - Static LaTeX-to-HTML Math Renderer

    private static func renderMathHTML(_ latex: String, depth: Int) -> String {
        guard depth < maxMathDepth else { return escapeHTML(latex) }
        let chars = Array(latex.trimmingCharacters(in: .whitespacesAndNewlines))
        let n = chars.count
        var out = ""
        var i = 0

        while i < n {
            let ch = chars[i]

            if ch == "\\" {
                if let env = parseBeginEnvironment(chars, from: i) {
                    out += renderEnvironment(name: env.name, body: env.body, depth: depth + 1)
                    i = env.nextIndex
                    continue
                }

                if i + 1 < n {
                    let next = chars[i + 1]
                    if !next.isLetter {
                        out += renderEscapedMathChar(next)
                        i += 2
                        continue
                    }
                }

                let cmdStart = i + 1
                var cmdEnd = cmdStart
                while cmdEnd < n && chars[cmdEnd].isLetter {
                    cmdEnd += 1
                }
                let cmd = String(chars[cmdStart..<cmdEnd])
                i = cmdEnd

                // Skip optional whitespace between command and brace argument
                while i < n && chars[i] == " " { i += 1 }

                switch cmd {
                case "frac", "dfrac", "tfrac", "cfrac":
                    let num = readMathArg(chars, from: &i)
                    let den = readMathArg(chars, from: &i)
                    out += "<span class=\"math-frac\"><span class=\"math-num\">\(renderMathHTML(num, depth: depth + 1))</span><span class=\"math-den\">\(renderMathHTML(den, depth: depth + 1))</span></span>"
                case "binom":
                    let top = readMathArg(chars, from: &i)
                    let bot = readMathArg(chars, from: &i)
                    out += "(<span class=\"math-frac nobar\"><span class=\"math-num\">\(renderMathHTML(top, depth: depth + 1))</span><span class=\"math-den\">\(renderMathHTML(bot, depth: depth + 1))</span></span>)"
                case "sqrt":
                    var rootIndexHTML = ""
                    if i < n && chars[i] == "[" {
                        if let closeBracket = chars[i...].firstIndex(of: "]") {
                            let idxExpr = String(chars[(i + 1)..<closeBracket])
                            rootIndexHTML = "<sup class=\"math-root-idx\">\(renderMathHTML(idxExpr, depth: depth + 1))</sup>"
                            i = closeBracket + 1
                        }
                    }
                    let radicand = readMathArg(chars, from: &i)
                    out += "<span class=\"math-sqrt-wrap\">\(rootIndexHTML)<span class=\"math-radic\">&radic;</span><span class=\"math-sqrt\">\(renderMathHTML(radicand, depth: depth + 1))</span></span>"
                case "text", "textrm", "mbox", "mathrm", "operatorname":
                    let txt = readMathArg(chars, from: &i)
                    out += "<span class=\"math-rm\">\(escapeHTML(txt))</span>"
                case "textbf", "mathbf":
                    let txt = readMathArg(chars, from: &i)
                    out += "<strong class=\"math-bf\">\(renderMathHTML(txt, depth: depth + 1))</strong>"
                case "mathbb":
                    let txt = readMathArg(chars, from: &i)
                    out += "<span class=\"math-bb\">\(renderBlackboardBold(txt))</span>"
                case "mathcal", "mathscr":
                    let txt = readMathArg(chars, from: &i)
                    out += "<span class=\"math-cal\">\(escapeHTML(txt))</span>"
                case "overline", "bar":
                    let arg = readMathArg(chars, from: &i)
                    out += "<span class=\"math-overbar\">\(renderMathHTML(arg, depth: depth + 1))</span>"
                case "hat":
                    let arg = readMathArg(chars, from: &i)
                    out += "\(renderMathHTML(arg, depth: depth + 1))&#770;"
                case "vec":
                    let arg = readMathArg(chars, from: &i)
                    out += "\(renderMathHTML(arg, depth: depth + 1))&#8407;"
                case "tilde":
                    let arg = readMathArg(chars, from: &i)
                    out += "\(renderMathHTML(arg, depth: depth + 1))&#771;"
                case "dot":
                    let arg = readMathArg(chars, from: &i)
                    out += "\(renderMathHTML(arg, depth: depth + 1))&#775;"
                case "left", "right", "big", "Big", "bigg", "Bigg":
                    if i < n {
                        let delim = chars[i]
                        if delim == "." {
                            i += 1
                        } else if delim == "\\" && i + 1 < n {
                            i += 1
                            if chars[i] == "{" || chars[i] == "}" || chars[i] == "|" {
                                out += escapeHTML(String(chars[i]))
                                i += 1
                            }
                        } else {
                            out += escapeHTML(String(delim))
                            i += 1
                        }
                    }
                case "quad":
                    out += "&emsp;"
                case "qquad":
                    out += "&emsp;&emsp;"
                default:
                    if let symbol = mathSymbols[cmd] {
                        out += symbol
                    } else if uprightMathFunctions.contains(cmd) {
                        out += "<span class=\"math-op\">\(escapeHTML(cmd))</span>"
                    } else {
                        out += "<span class=\"math-rm\">\(escapeHTML(cmd))</span>"
                    }
                }
                continue
            }

            if ch == "^" || ch == "_" {
                let tag = ch == "^" ? "sup" : "sub"
                i += 1
                while i < n && chars[i] == " " { i += 1 }
                let arg = readMathArg(chars, from: &i)
                out += "<\(tag)>\(renderMathHTML(arg, depth: depth + 1))</\(tag)>"
                continue
            }

            if ch == "{" {
                let group = readBracedGroup(chars, from: &i)
                out += renderMathHTML(group, depth: depth + 1)
                continue
            }

            if ch == "}" {
                i += 1
                continue
            }

            if ch == "\n" {
                out += " "
                i += 1
                continue
            }

            if ch.isLetter {
                out += "<var>\(escapeHTML(String(ch)))</var>"
                i += 1
                continue
            }

            out += escapeHTML(String(ch))
            i += 1
        }

        return out
    }

    private static func readMathArg(_ chars: [Character], from i: inout Int) -> String {
        while i < chars.count && chars[i] == " " { i += 1 }
        guard i < chars.count else { return "" }
        if chars[i] == "{" {
            return readBracedGroup(chars, from: &i)
        }
        if chars[i] == "\\" {
            var end = i + 1
            if end < chars.count && chars[end].isLetter {
                while end < chars.count && chars[end].isLetter { end += 1 }
            } else if end < chars.count {
                end += 1
            }
            let tok = String(chars[i..<end])
            i = end
            return tok
        }
        let single = String(chars[i])
        i += 1
        return single
    }

    private static func readBracedGroup(_ chars: [Character], from i: inout Int) -> String {
        guard i < chars.count, chars[i] == "{" else { return "" }
        var depth = 1
        i += 1
        let start = i
        while i < chars.count && depth > 0 {
            if chars[i] == "\\" && i + 1 < chars.count {
                i += 2
                continue
            }
            if chars[i] == "{" { depth += 1 }
            else if chars[i] == "}" { depth -= 1 }
            if depth == 0 {
                let content = String(chars[start..<i])
                i += 1
                return content
            }
            i += 1
        }
        return String(chars[start..<chars.count])
    }

    private static func parseBeginEnvironment(_ chars: [Character], from start: Int) -> (name: String, body: String, nextIndex: Int)? {
        let prefix: [Character] = ["\\", "b", "e", "g", "i", "n", "{"]
        guard start + prefix.count < chars.count else { return nil }
        for offset in 0..<prefix.count where chars[start + offset] != prefix[offset] {
            return nil
        }
        var idx = start + prefix.count
        guard let closeBrace = chars[idx...].firstIndex(of: "}") else { return nil }
        let envName = String(chars[idx..<closeBrace]).trimmingCharacters(in: .whitespaces)
        idx = closeBrace + 1

        let endToken: [Character] = Array("\\end{\(envName)}")
        var scan = idx
        var endStart: Int?
        while scan + endToken.count <= chars.count {
            var matched = true
            for k in 0..<endToken.count where chars[scan + k] != endToken[k] {
                matched = false
                break
            }
            if matched {
                endStart = scan
                break
            }
            scan += 1
        }
        guard let endPos = endStart else { return nil }
        let body = String(chars[idx..<endPos])
        return (envName, body, endPos + endToken.count)
    }

    private static func renderEnvironment(name: String, body: String, depth: Int) -> String {
        let rows = body
            .components(separatedBy: "\\\\")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var rowsHTML = ""
        for row in rows {
            let cols = row.components(separatedBy: "&")
            rowsHTML += "<tr>"
            for col in cols {
                rowsHTML += "<td>\(renderMathHTML(col, depth: depth + 1))</td>"
            }
            rowsHTML += "</tr>"
        }

        let table = "<table class=\"math-matrix\">\(rowsHTML)</table>"
        switch name {
        case "cases":
            return "<span class=\"math-fence\">{</span>\(table)"
        case "pmatrix":
            return "<span class=\"math-fence\">(</span>\(table)<span class=\"math-fence\">)</span>"
        case "bmatrix":
            return "<span class=\"math-fence\">[</span>\(table)<span class=\"math-fence\">]</span>"
        case "vmatrix":
            return "<span class=\"math-fence\">|</span>\(table)<span class=\"math-fence\">|</span>"
        default:
            return table
        }
    }

    private static func renderEscapedMathChar(_ ch: Character) -> String {
        switch ch {
        case "\\": return "<br />"
        case ",", ";", ":", " ": return "&thinsp;"
        case "!": return ""
        case "{", "}", "$", "%", "#", "&", "_": return escapeHTML(String(ch))
        case "|": return "&Vert;"
        default: return escapeHTML(String(ch))
        }
    }

    private static func renderBlackboardBold(_ text: String) -> String {
        let map: [Character: String] = [
            "R": "&#8477;", "N": "&#8469;", "Z": "&#8484;", "Q": "&#8474;", "C": "&#8450;",
            "P": "&#8473;", "H": "&#8461;", "E": "&#120124;"
        ]
        var out = ""
        for ch in text {
            out += map[ch] ?? escapeHTML(String(ch))
        }
        return out
    }

    private static let uprightMathFunctions: Set<String> = [
        "sin", "cos", "tan", "cot", "sec", "csc",
        "arcsin", "arccos", "arctan", "sinh", "cosh", "tanh",
        "log", "ln", "lg", "exp", "lim", "limsup", "liminf",
        "max", "min", "sup", "inf", "arg", "det", "dim", "gcd", "mod", "Pr"
    ]

    private static let mathSymbols: [String: String] = [
        // Greek lowercase
        "alpha": "&alpha;", "beta": "&beta;", "gamma": "&gamma;", "delta": "&delta;",
        "epsilon": "&epsilon;", "varepsilon": "&epsilon;", "zeta": "&zeta;", "eta": "&eta;",
        "theta": "&theta;", "vartheta": "&thetasym;", "iota": "&iota;", "kappa": "&kappa;",
        "lambda": "&lambda;", "mu": "&mu;", "nu": "&nu;", "xi": "&xi;",
        "pi": "&pi;", "varpi": "&piv;", "rho": "&rho;", "sigma": "&sigma;",
        "varsigma": "&sigmaf;", "tau": "&tau;", "upsilon": "&upsilon;", "phi": "&phi;",
        "varphi": "&phi;", "chi": "&chi;", "psi": "&psi;", "omega": "&omega;",
        // Greek uppercase
        "Gamma": "&Gamma;", "Delta": "&Delta;", "Theta": "&Theta;", "Lambda": "&Lambda;",
        "Xi": "&Xi;", "Pi": "&Pi;", "Sigma": "&Sigma;", "Upsilon": "&Upsilon;",
        "Phi": "&Phi;", "Psi": "&Psi;", "Omega": "&Omega;",
        // Operators & delimiters
        "sum": "&sum;", "prod": "&prod;", "coprod": "&#8720;", "int": "&int;",
        "iint": "&#8748;", "iiint": "&#8749;", "oint": "&#8750;",
        "partial": "&part;", "nabla": "&nabla;", "infty": "&infin;",
        "pm": "&plusmn;", "mp": "&#8723;", "times": "&times;", "cdot": "&middot;",
        "div": "&divide;", "ast": "&lowast;", "star": "&#8902;", "circ": "&#8728;",
        "bullet": "&bull;", "oplus": "&oplus;", "otimes": "&otimes;",
        // Relations
        "leq": "&le;", "le": "&le;", "geq": "&ge;", "ge": "&ge;",
        "neq": "&ne;", "ne": "&ne;", "approx": "&approx;", "equiv": "&equiv;",
        "sim": "&sim;", "simeq": "&#8771;", "cong": "&cong;", "propto": "&prop;",
        "ll": "&#8810;", "gg": "&#8811;",
        // Set theory & logic
        "in": "&isin;", "notin": "&notin;", "ni": "&ni;",
        "subset": "&sub;", "subseteq": "&sube;", "supset": "&sup;", "supseteq": "&supe;",
        "cup": "&cup;", "cap": "&cap;", "emptyset": "&empty;", "varnothing": "&empty;",
        "forall": "&forall;", "exists": "&exist;", "nexists": "&#8708;",
        "neg": "&not;", "land": "&and;", "lor": "&or;", "wedge": "&and;", "vee": "&or;",
        "therefore": "&there4;", "because": "&#8757;",
        // Arrows
        "to": "&rarr;", "rightarrow": "&rarr;", "leftarrow": "&larr;", "leftrightarrow": "&harr;",
        "Rightarrow": "&rArr;", "implies": "&rArr;", "Leftarrow": "&lArr;",
        "Leftrightarrow": "&hArr;", "iff": "&hArr;", "mapsto": "&#8614;",
        "uparrow": "&uarr;", "downarrow": "&darr;",
        // Miscellaneous
        "ldots": "&hellip;", "dots": "&hellip;", "cdots": "&#8943;", "vdots": "&#8942;",
        "angle": "&ang;", "perp": "&perp;", "parallel": "&#8741;", "degree": "&deg;",
        "prime": "&prime;", "ell": "&#8467;", "hbar": "&#8463;", "Re": "&real;", "Im": "&image;"
    ]

    // MARK: - Escaping & Stylesheet

    private static func escapeHTML(_ string: String) -> String {
        var escaped = ""
        escaped.reserveCapacity(string.count)
        for ch in string {
            switch ch {
            case "&": escaped += "&amp;"
            case "<": escaped += "&lt;"
            case ">": escaped += "&gt;"
            case "\"": escaped += "&quot;"
            case "'": escaped += "&#39;"
            default: escaped.append(ch)
            }
        }
        return escaped
    }

    private static let stylesheet = """
    :root {
      --bg: #ffffff;
      --text: #1d1d1f;
      --text-secondary: #5e626a;
      --muted: #868b94;
      --surface: #f5f6f8;
      --surface-elevated: #eceef2;
      --border: #e4e6eb;
      --accent: #2b7ef0;
      --accent-soft: rgba(43, 126, 240, 0.10);
      --code-bg: #f4f5f7;
      --quote-border: #2b7ef0;
      --mark-bg: rgba(250, 204, 21, 0.30);
    }

    @media (prefers-color-scheme: dark) {
      :root {
        --bg: #1e1e1e;
        --text: #f2f2f7;
        --text-secondary: #aeaeb2;
        --muted: #8e8e93;
        --surface: #252528;
        --surface-elevated: #2c2c30;
        --border: #38383d;
        --accent: #60a5fa;
        --accent-soft: rgba(96, 165, 250, 0.14);
        --code-bg: #26262a;
        --quote-border: #60a5fa;
        --mark-bg: rgba(250, 204, 21, 0.22);
      }
    }

    * { box-sizing: border-box; }

    html, body {
      margin: 0;
      padding: 0;
      background: var(--bg);
      color: var(--text);
      font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Helvetica Neue", sans-serif;
      font-size: 15px;
      line-height: 1.65;
      -webkit-font-smoothing: antialiased;
    }

    .page {
      max-width: 780px;
      margin: 0 auto;
      padding: 28px 34px 40px;
    }

    .empty-doc {
      color: var(--muted);
      font-style: italic;
    }

    h1, h2, h3, h4, h5, h6 {
      margin: 1.35em 0 0.55em;
      font-weight: 650;
      line-height: 1.28;
      letter-spacing: -0.015em;
    }

    h1:first-child, h2:first-child, h3:first-child { margin-top: 0; }
    h1 { font-size: 1.9em; padding-bottom: 0.28em; border-bottom: 1px solid var(--border); }
    h2 { font-size: 1.45em; padding-bottom: 0.2em; border-bottom: 1px solid var(--border); }
    h3 { font-size: 1.2em; }
    h4 { font-size: 1.05em; }
    h5, h6 { font-size: 0.96em; color: var(--text-secondary); }

    p { margin: 0 0 0.9em; }

    a {
      color: var(--accent);
      text-decoration: none;
    }
    a:hover { text-decoration: underline; }

    hr {
      border: 0;
      border-top: 1px solid var(--border);
      margin: 1.5em 0;
    }

    code {
      font-family: ui-monospace, "SF Mono", Menlo, monospace;
      font-size: 0.88em;
      background: var(--code-bg);
      padding: 0.14em 0.38em;
      border-radius: 5px;
    }

    .code-block {
      margin: 1em 0;
      background: var(--code-bg);
      border: 1px solid var(--border);
      border-radius: 10px;
      overflow: hidden;
    }

    .code-header {
      display: flex;
      justify-content: flex-end;
      padding: 6px 12px 0;
    }

    .code-lang {
      font-family: ui-monospace, "SF Mono", Menlo, monospace;
      font-size: 11px;
      font-weight: 600;
      color: var(--accent);
      background: var(--accent-soft);
      padding: 2px 8px;
      border-radius: 999px;
      text-transform: lowercase;
    }

    .code-block pre {
      margin: 0;
      padding: 12px 16px;
      overflow-x: auto;
      line-height: 1.5;
    }

    .code-block pre code {
      background: transparent;
      padding: 0;
      font-size: 13px;
    }

    blockquote {
      margin: 1em 0;
      padding: 4px 0 4px 16px;
      border-left: 3px solid var(--quote-border);
      color: var(--text-secondary);
    }
    blockquote > :last-child { margin-bottom: 0; }

    .callout {
      margin: 1em 0;
      padding: 10px 14px;
      border-radius: 10px;
      border-left: 3.5px solid var(--accent);
      background: var(--surface);
    }
    .callout-title {
      font-size: 12px;
      font-weight: 700;
      text-transform: uppercase;
      letter-spacing: 0.04em;
      margin-bottom: 4px;
      color: var(--accent);
    }
    .callout-body > :last-child { margin-bottom: 0; }
    .callout-tip { border-left-color: #22c55e; }
    .callout-tip .callout-title { color: #22c55e; }
    .callout-important { border-left-color: #a855f7; }
    .callout-important .callout-title { color: #a855f7; }
    .callout-warning { border-left-color: #f59e0b; }
    .callout-warning .callout-title { color: #f59e0b; }
    .callout-caution { border-left-color: #ef4444; }
    .callout-caution .callout-title { color: #ef4444; }

    .think-card {
      margin: 1em 0;
      padding: 10px 14px;
      border-radius: 10px;
      border: 1px solid var(--border);
      background: var(--surface);
    }
    .think-card summary {
      cursor: pointer;
      font-size: 12.5px;
      font-weight: 600;
      color: var(--accent);
    }
    .think-body {
      margin-top: 8px;
      color: var(--text-secondary);
      font-size: 0.95em;
    }
    .think-body > :last-child { margin-bottom: 0; }

    .frontmatter {
      margin-bottom: 1.4em;
      border: 1px solid var(--border);
      border-radius: 10px;
      overflow: hidden;
      background: var(--surface);
    }
    .frontmatter table {
      width: 100%;
      border-collapse: collapse;
      font-size: 13px;
    }
    .frontmatter th, .frontmatter td {
      padding: 6px 12px;
      border-bottom: 1px solid var(--border);
      text-align: left;
    }
    .frontmatter tr:last-child th, .frontmatter tr:last-child td { border-bottom: 0; }
    .frontmatter th {
      width: 140px;
      color: var(--text-secondary);
      font-weight: 600;
      background: var(--surface-elevated);
    }

    .table-wrap {
      margin: 1em 0;
      overflow-x: auto;
      border: 1px solid var(--border);
      border-radius: 10px;
    }
    .table-wrap table {
      width: 100%;
      border-collapse: collapse;
      font-size: 14px;
    }
    .table-wrap th, .table-wrap td {
      padding: 8px 12px;
      border-bottom: 1px solid var(--border);
      border-right: 1px solid var(--border);
    }
    .table-wrap th:last-child, .table-wrap td:last-child { border-right: 0; }
    .table-wrap tbody tr:last-child td { border-bottom: 0; }
    .table-wrap th {
      background: var(--surface);
      font-weight: 600;
    }

    ul, ol {
      margin: 0.5em 0 0.9em;
      padding-left: 1.6em;
    }
    li { margin: 0.28em 0; }
    li.task-item {
      list-style: none;
      margin-left: -1.4em;
      display: flex;
      align-items: baseline;
      gap: 8px;
    }
    .task-box {
      display: inline-flex;
      align-items: center;
      justify-content: center;
      width: 15px;
      height: 15px;
      border-radius: 4px;
      border: 1.5px solid var(--muted);
      font-size: 11px;
      font-weight: 700;
      flex-shrink: 0;
      transform: translateY(2px);
    }
    .task-box.checked {
      background: var(--accent);
      border-color: var(--accent);
      color: #ffffff;
    }
    .task-text.checked {
      color: var(--text-secondary);
    }

    img {
      max-width: 100%;
      height: auto;
      border-radius: 8px;
    }
    .img-fallback {
      color: var(--text-secondary);
      font-style: italic;
    }
    mark {
      background: var(--mark-bg);
      color: inherit;
      padding: 0 3px;
      border-radius: 3px;
    }

    .math-block {
      margin: 1em 0;
      padding: 12px 16px;
      background: var(--surface);
      border: 1px solid var(--border);
      border-radius: 10px;
      text-align: center;
      overflow-x: auto;
      font-family: "STIX Two Math", "Times New Roman", Georgia, serif;
      font-size: 1.12em;
    }
    .math-inline {
      font-family: "STIX Two Math", "Times New Roman", Georgia, serif;
      font-size: 1.05em;
      padding: 0 2px;
    }
    .math-inline var, .math-block var {
      font-style: italic;
      font-family: inherit;
    }
    .math-rm, .math-op {
      font-style: normal;
      font-family: "STIX Two Math", "Times New Roman", Georgia, serif;
    }
    .math-op { margin-right: 0.18em; }
    .math-frac {
      display: inline-flex;
      flex-direction: column;
      align-items: center;
      vertical-align: middle;
      margin: 0 0.18em;
      line-height: 1.15;
      font-size: 0.88em;
    }
    .math-num {
      padding: 0 4px 2px;
      border-bottom: 1.2px solid currentColor;
    }
    .math-frac.nobar .math-num { border-bottom: 0; }
    .math-den {
      padding: 2px 4px 0;
    }
    .math-sqrt-wrap {
      display: inline-flex;
      align-items: baseline;
    }
    .math-root-idx {
      font-size: 0.68em;
      margin-right: -0.15em;
    }
    .math-sqrt {
      border-top: 1.2px solid currentColor;
      padding: 1px 3px 0 2px;
    }
    .math-overbar {
      border-top: 1.2px solid currentColor;
      padding-top: 1px;
    }
    .math-matrix {
      display: inline-table;
      vertical-align: middle;
      border-collapse: collapse;
      margin: 0 4px;
    }
    .math-matrix td {
      padding: 2px 8px;
      text-align: left;
    }
    .math-fence {
      font-size: 1.35em;
      vertical-align: middle;
      font-weight: 300;
    }
    """
}

private extension Character {
    var isAlphanumeric: Bool { isLetter || isNumber }
    var isASCIIPunctuation: Bool {
        guard let ascii = asciiValue else { return false }
        return (33...47).contains(ascii)
            || (58...64).contains(ascii)
            || (91...96).contains(ascii)
            || (123...126).contains(ascii)
    }
}
