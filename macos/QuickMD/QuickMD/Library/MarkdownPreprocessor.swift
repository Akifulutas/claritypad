import Foundation

// MARK: - Preprocessed Markdown Output

/// Result of preparing raw AI / Markdown notes for parsing and rendering.
struct PreparedMarkdown: Equatable, Sendable {
    let markdown: String
    /// Maps each 0-based line of `markdown` back to the 0-based line in the original input
    /// so SyncTeX jumps, Outline headings, and error navigation target exact editor lines.
    let lineMap: [Int]
}

// MARK: - ClarityPad Smart AI Math & Markdown Preprocessor

/// Zero-touch AI preprocessor ported from ClarityPad's tested preprocessing core:
/// - Converts `\[...\]` display delimiters and `\(...\)` inline delimiters into `$$...$$` / `$...$`.
/// - Normalizes LaTeX idioms for SwiftMath (`\lVert`/`\rVert` -> `\|`, `\operatorname x`,
///   `\mathbb R`, Unicode symbols `→ ≥ ≤ ≠ ≈ ∞ × · ±`, `align`/`align*` -> `aligned`).
/// - In Smart Auto mode (`strictMarkdownMode == false`):
///   - Wraps bare display equations (`\frac`, `\sum`, `||x||`, `\begin{cases}`, `\begin{align}`, etc.)
///   - Auto-wraps inline bare Greek/equation expressions inside prose while strictly protecting
///     prices (`$15.50 vs $3.00`, `$100,000`), env vars (`$HOME/$USER`), URLs, code, and `snake_case`.
///   - Promotes `INFO` / numbered subheadings outside structured Markdown docs.
///   - Repairs tab-delimited or multi-space tabular blocks into GFM Markdown tables.
enum MarkdownPreprocessor {

    // MARK: Constants & Patterns

    private static let latexEnvs: [String] = [
        "cases", "matrix", "pmatrix", "bmatrix", "vmatrix", "Vmatrix", "Bmatrix",
        "smallmatrix", "array", "align", "align\\*", "aligned", "gather", "gather\\*",
        "gathered", "split", "multline", "equation", "equation\\*"
    ]

    private static let latexEnvRegex = try! NSRegularExpression(
        pattern: "\\\\begin\\{(" + latexEnvs.joined(separator: "|") + ")\\}"
    )

    private static let cmds: [String] = [
        "\\theta", "\\alpha", "\\beta", "\\gamma", "\\lambda", "\\rho", "\\phi", "\\varphi", "\\psi", "\\Omega", "\\omega", "\\zeta", "\\eta", "\\xi", "\\chi",
        "\\sum", "\\frac", "\\dfrac", "\\binom", "\\partial", "\\nabla", "\\operatorname", "\\rightarrow", "\\leftarrow", "\\Rightarrow", "\\Longrightarrow", "\\leftrightarrow", "\\xrightarrow", "\\to",
        "\\max", "\\min", "\\sup", "\\lim", "\\limsup", "\\arg", "\\in", "\\notin", "\\subset", "\\subseteq", "\\cup", "\\cap", "\\bigcup", "\\bigcap", "\\cdot", "\\times",
        "\\sigma", "\\mu", "\\delta", "\\Theta", "\\Delta", "\\Gamma", "\\Lambda", "\\Sigma", "\\Phi", "\\Psi", "\\odot", "\\otimes", "\\oplus", "\\infty",
        "\\leq", "\\geq", "\\neq", "\\ne", "\\sim", "\\approx", "\\equiv", "\\propto", "\\pm", "\\prod", "\\sqrt", "\\text", "\\mathbf", "\\mathbb", "\\mathcal", "\\mathrm", "\\mathfrak", "\\mathsf",
        "\\begin", "\\end", "\\pi", "\\tau", "\\epsilon", "\\varepsilon", "\\quad", "\\qquad", "\\dots", "\\ldots", "\\cdots", "\\ddots", "\\vdots", "\\left", "\\right",
        "\\boxed", "\\sin", "\\cos", "\\tan", "\\cot", "\\log", "\\ln", "\\exp", "\\arctan", "\\sinh", "\\cosh", "\\tanh", "\\int", "\\iint", "\\oint",
        "\\lVert", "\\rVert", "\\Vert", "\\langle", "\\rangle", "\\hbar", "\\dagger", "\\hat", "\\tilde", "\\vec", "\\bar"
    ]

    // MARK: Entry Point

    static func prepare(_ rawText: String, strictMarkdownMode: Bool = false) -> PreparedMarkdown {
        let normalized = normalizeSourceLines(rawText)
        let rawLines = normalized.components(separatedBy: "\n")
        if rawLines.isEmpty {
            return PreparedMarkdown(markdown: "", lineMap: [0])
        }

        // Preserve optional leading YAML frontmatter verbatim.
        var bodyStartIndex = 0
        var outLines: [String] = []
        var outMap: [Int] = []

        if rawLines.count >= 3, rawLines[0].trimmingCharacters(in: .whitespaces) == "---",
           !rawLines[1].trimmingCharacters(in: .whitespaces).isEmpty {
            for idx in 1..<min(rawLines.count, 60) {
                let t = rawLines[idx].trimmingCharacters(in: .whitespaces)
                if t == "---" || t == "..." {
                    let fmBody = rawLines[1..<idx].joined(separator: "\n")
                    if fmBody.range(of: #"^[A-Za-z0-9_-]+\s*:"#, options: .regularExpression) != nil {
                        for k in 0...idx {
                            outLines.append(rawLines[k])
                            outMap.append(k)
                        }
                        bodyStartIndex = idx + 1
                    }
                    break
                }
            }
        }

        let bodySlice = Array(rawLines[bodyStartIndex...])
        let bodyIndices = Array(bodyStartIndex..<rawLines.count)

        // Check whether document is already structured markdown.
        let structuredMd = strictMarkdownMode || hasAtLeastTwoHeadings(in: bodySlice)

        // Convert fenced regions to placeholder tokens first so regex transforms stay 100% blind to code blocks.
        let isolated = isolateFences(bodySlice, originalIndices: bodyIndices)
        let workingLines = isolated.lines
        var workingMap = isolated.lineMap

        // Normalize `\[...\]` multi-line/single-line blocks & `\(...\)` inline delimiters cleanly.
        let delimNormalized = normalizeExplicitDelimiters(lines: workingLines, lineMap: workingMap)
        var currentLines = delimNormalized.lines
        workingMap = delimNormalized.lineMap

        // Clean explicit $$...$$ display math content for SwiftMath compatibility (e.g. \lVert -> \|, align -> aligned).
        let mathCleaned = sanitizeExplicitMathBlocks(lines: currentLines, lineMap: workingMap)
        currentLines = mathCleaned.lines
        workingMap = mathCleaned.lineMap

        if !strictMarkdownMode {
            let gfmMask = computeGFMTableMask(currentLines)
            let repairedTables = repairTabularBlocks(lines: currentLines, lineMap: workingMap, gfmMask: gfmMask)
            currentLines = repairedTables.lines
            workingMap = repairedTables.lineMap

            let postTableMask = computeGFMTableMask(currentLines)
            currentLines = promoteUnstructuredHeadings(lines: currentLines, structuredMd: structuredMd)

            let mathRepaired = repairSmartMath(lines: currentLines, lineMap: workingMap, gfmMask: postTableMask)
            currentLines = mathRepaired.lines
            workingMap = mathRepaired.lineMap
        }

        // Expand fence tokens back out preserving original lines and sourceLine mapping.
        for idx in currentLines.indices {
            let line = currentLines[idx]
            let mapped = workingMap[idx]
            if let fence = isolated.fencesByToken[line.trimmingCharacters(in: .whitespaces)] {
                for fOffset in fence.rawLines.indices {
                    outLines.append(fence.rawLines[fOffset])
                    outMap.append(fence.startOriginalLine + fOffset)
                }
            } else {
                outLines.append(line)
                outMap.append(mapped)
            }
        }

        return PreparedMarkdown(markdown: outLines.joined(separator: "\n"), lineMap: outMap)
    }

    // MARK: Line Normalization

    private static func normalizeSourceLines(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\u{2028}", with: "\n")
            .replacingOccurrences(of: "\u{2029}", with: "\n")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{201C}", with: "\"")
            .replacingOccurrences(of: "\u{201D}", with: "\"")
    }

    private static func hasAtLeastTwoHeadings(in lines: [String]) -> Bool {
        var count = 0
        var activeFence: FenceOpen?
        for line in lines {
            if let fence = activeFence {
                if isFenceClose(line, fence: fence) { activeFence = nil }
                continue
            }
            if let open = parseFenceOpen(line) {
                activeFence = open
                continue
            }
            if line.range(of: #"^ {0,3}#{1,6}\s+\S"#, options: .regularExpression) != nil {
                count += 1
                if count >= 2 { return true }
            }
        }
        return false
    }

    // MARK: Fence Isolation

    private struct FenceOpen {
        let char: Character
        let length: Int
    }

    private struct FenceChunk {
        let rawLines: [String]
        let startOriginalLine: Int
    }

    private struct IsolatedResult {
        let lines: [String]
        let lineMap: [Int]
        let fencesByToken: [String: FenceChunk]
    }

    private static func parseFenceOpen(_ line: String) -> FenceOpen? {
        guard let match = line.range(of: #"^ {0,3}(`{3,}|~{3,})"#, options: .regularExpression) else { return nil }
        let fenceSeq = line[match].trimmingCharacters(in: .whitespaces)
        guard let first = fenceSeq.first else { return nil }
        let rest = line[match.upperBound...]
        if first == "`" && rest.contains("`") { return nil }
        return FenceOpen(char: first, length: fenceSeq.count)
    }

    private static func isFenceClose(_ line: String, fence: FenceOpen) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard let first = trimmed.first, first == fence.char else { return false }
        let run = trimmed.prefix(while: { $0 == fence.char }).count
        guard run >= fence.length else { return false }
        return trimmed.dropFirst(run).trimmingCharacters(in: .whitespaces).isEmpty
    }

    private static func isolateFences(_ lines: [String], originalIndices: [Int]) -> IsolatedResult {
        var outLines: [String] = []
        var outMap: [Int] = []
        var fences: [String: FenceChunk] = [:]

        var active: FenceOpen?
        var buf: [String] = []
        var bufStart = 0

        for i in lines.indices {
            let line = lines[i]
            let orig = originalIndices[i]
            if active == nil {
                if let open = parseFenceOpen(line) {
                    active = open
                    buf = [line]
                    bufStart = orig
                } else {
                    outLines.append(line)
                    outMap.append(orig)
                }
            } else if let fence = active {
                buf.append(line)
                if isFenceClose(line, fence: fence) {
                    let token = "__QMD_FENCE_\(fences.count)__"
                    fences[token] = FenceChunk(rawLines: buf, startOriginalLine: bufStart)
                    outLines.append(token)
                    outMap.append(bufStart)
                    active = nil
                    buf = []
                }
            }
        }
        if active != nil, !buf.isEmpty {
            let token = "__QMD_FENCE_\(fences.count)__"
            fences[token] = FenceChunk(rawLines: buf, startOriginalLine: bufStart)
            outLines.append(token)
            outMap.append(bufStart)
        }

        return IsolatedResult(lines: outLines, lineMap: outMap, fencesByToken: fences)
    }

    // MARK: Delimiter Normalization (\[...\] & \(...\))

    private static func normalizeExplicitDelimiters(lines: [String], lineMap: [Int]) -> (lines: [String], lineMap: [Int]) {
        var outLines: [String] = []
        var outMap: [Int] = []
        var i = 0

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let orig = lineMap[i]

            if trimmed.hasPrefix("__QMD_FENCE_") {
                outLines.append(line)
                outMap.append(orig)
                i += 1
                continue
            }

            // Single-line \[ ... \] display block
            if trimmed.hasPrefix("\\[") && trimmed.hasSuffix("\\]") && trimmed.count >= 4 {
                let inner = String(trimmed.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
                if !inner.isEmpty {
                    let cleaned = normalizeTex(inner)
                    outLines.append("$$")
                    outMap.append(orig)
                    for subLine in cleaned.components(separatedBy: "\n") {
                        outLines.append(subLine)
                        outMap.append(orig)
                    }
                    outLines.append("$$")
                    outMap.append(orig)
                    i += 1
                    continue
                }
            }

            // Multi-line \[ ... \] display block
            if trimmed.hasPrefix("\\[") && !trimmed.contains("\\]") {
                var collected: [String] = []
                let afterOpen = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                if !afterOpen.isEmpty { collected.append(afterOpen) }

                var j = i + 1
                var foundClose = false
                while j < lines.count && j - i < 80 {
                    let nextTrim = lines[j].trimmingCharacters(in: .whitespaces)
                    if nextTrim.hasPrefix("__QMD_FENCE_") { break }
                    if let closeRange = nextTrim.range(of: "\\]") {
                        let before = String(nextTrim[..<closeRange.lowerBound]).trimmingCharacters(in: .whitespaces)
                        if !before.isEmpty { collected.append(before) }
                        foundClose = true
                        break
                    }
                    collected.append(lines[j])
                    j += 1
                }

                if foundClose {
                    let body = normalizeTex(collected.joined(separator: "\n"))
                    outLines.append("$$")
                    outMap.append(orig)
                    for subLine in body.components(separatedBy: "\n") {
                        outLines.append(subLine)
                        outMap.append(orig)
                    }
                    outLines.append("$$")
                    outMap.append(orig)
                    i = j + 1
                    continue
                }
            }

            // Replace inline \(...\) outside backticks on normal text lines.
            let inlineConverted = replaceInlineParenMath(in: line)
            outLines.append(inlineConverted)
            outMap.append(orig)
            i += 1
        }

        return (outLines, outMap)
    }

    private static func replaceInlineParenMath(in line: String) -> String {
        guard line.contains("\\(") else { return line }
        // Protect inline code spans first so `\(a\)` inside code stays literal.
        var holders: [String] = []
        var working = line
        if let codeRe = try? NSRegularExpression(pattern: #"(`+)([^\n]*?)\1"#) {
            working = replaceMatches(in: working, regex: codeRe) { match in
                let token = "@@QMDCODE\(holders.count)@@"
                holders.append(match)
                return token
            }
        }
        if let inlineRe = try? NSRegularExpression(pattern: #"\\\(([^\n]*?)\\\)"#) {
            working = replaceMatches(in: working, regex: inlineRe) { full in
                let inner = String(full.dropFirst(2).dropLast(2))
                return "$\(normalizeTex(inner))$"
            }
        }
        for (idx, val) in holders.enumerated() {
            working = working.replacingOccurrences(of: "@@QMDCODE\(idx)@@", with: val)
        }
        return working
    }

    // MARK: Sanitize Explicit Math Blocks (SwiftMath Compat)

    private static func sanitizeExplicitMathBlocks(lines: [String], lineMap: [Int]) -> (lines: [String], lineMap: [Int]) {
        var out: [String] = []
        var inDisplay = false

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("__QMD_FENCE_") {
                inDisplay = false
                out.append(line)
                continue
            }
            if trimmed == "$$" {
                inDisplay.toggle()
                out.append(line)
                continue
            }
            if trimmed.hasPrefix("$$") && trimmed.hasSuffix("$$") && trimmed.count > 4 {
                let inner = String(trimmed.dropFirst(2).dropLast(2))
                out.append("$$ \(normalizeTex(inner)) $$")
                continue
            }
            if trimmed.hasPrefix("$$") {
                inDisplay = true
                let rest = String(trimmed.dropFirst(2))
                out.append("$$" + normalizeTex(rest))
                continue
            }
            if inDisplay {
                if trimmed.hasSuffix("$$") {
                    inDisplay = false
                    let prefix = String(trimmed.dropLast(2))
                    out.append(normalizeTex(prefix) + "$$")
                } else {
                    out.append(normalizeTex(line))
                }
            } else {
                out.append(sanitizeExplicitInlineMath(in: line))
            }
        }
        return (out, lineMap)
    }

    private static func sanitizeExplicitInlineMath(in line: String) -> String {
        guard line.contains("$") else { return line }
        guard let re = try? NSRegularExpression(pattern: #"(^|[^\\])\$(?!\s)((?:\\.|[^$\\\n])*?(?:\\.|[^\s$\\]))\$(?!\d)"#) else {
            return line
        }
        let ns = line as NSString
        let matches = re.matches(in: line, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return line }

        var result = line
        for match in matches.reversed() where match.numberOfRanges >= 3 {
            let innerRange = match.range(at: 2)
            let inner = ns.substring(with: innerRange)
            guard !isStrictCurrencyFragment(inner) else { continue }
            let cleaned = normalizeTex(inner)
            if cleaned != inner {
                let swiftRange = Range(innerRange, in: result)!
                result.replaceSubrange(swiftRange, with: cleaned)
            }
        }
        return result
    }

    // MARK: TeX Normalization & Currency Safety

    static func normalizeTex(_ tex: String) -> String {
        var s = tex
            .replacingOccurrences(of: "\u{00a0}", with: " ")
            .replacingOccurrences(of: "→", with: "\\rightarrow ")
            .replacingOccurrences(of: "←", with: "\\leftarrow ")
            .replacingOccurrences(of: "⇒", with: "\\Rightarrow ")
            .replacingOccurrences(of: "⇔", with: "\\Leftrightarrow ")
            .replacingOccurrences(of: "≥", with: "\\geq ")
            .replacingOccurrences(of: "≤", with: "\\leq ")
            .replacingOccurrences(of: "≠", with: "\\neq ")
            .replacingOccurrences(of: "≈", with: "\\approx ")
            .replacingOccurrences(of: "∞", with: "\\infty ")
            .replacingOccurrences(of: "…", with: "\\dots ")
            .replacingOccurrences(of: "×", with: "\\times ")
            .replacingOccurrences(of: "·", with: "\\cdot ")
            .replacingOccurrences(of: "±", with: "\\pm ")
            .replacingOccurrences(of: "\\lVert", with: "\\|")
            .replacingOccurrences(of: "\\rVert", with: "\\|")
            .replacingOccurrences(of: "\\begin{align*}", with: "\\begin{aligned}")
            .replacingOccurrences(of: "\\end{align*}", with: "\\end{aligned}")
            .replacingOccurrences(of: "\\begin{align}", with: "\\begin{aligned}")
            .replacingOccurrences(of: "\\end{align}", with: "\\end{aligned}")
            .replacingOccurrences(of: "\\begin{gather*}", with: "\\begin{gather}")
            .replacingOccurrences(of: "\\end{gather*}", with: "\\end{gather}")
            .replacingOccurrences(of: "\\begin{equation*}", with: "\\begin{aligned}")
            .replacingOccurrences(of: "\\end{equation*}", with: "\\end{aligned}")
            .replacingOccurrences(of: "\\begin{equation}", with: "\\begin{aligned}")
            .replacingOccurrences(of: "\\end{equation}", with: "\\end{aligned}")

        if let fontArgRe = try? NSRegularExpression(pattern: #"\\(mathcal|mathbb|mathbf|mathrm|mathfrak|mathsf|mathtt)\s+([A-Za-z0-9])"#) {
            s = fontArgRe.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: "\\\\$1{$2}")
        }
        if let compactFontRe = try? NSRegularExpression(pattern: #"\\(mathcal|mathbb|mathbf|mathrm|mathfrak|mathsf|mathtt)([A-Za-z0-9])"#) {
            s = compactFontRe.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: "\\\\$1{$2}")
        }
        if let opRe = try? NSRegularExpression(pattern: #"\\operatorname\s+([A-Za-z]+)"#) {
            s = opRe.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: "\\\\operatorname{$1}")
        }
        if let lrRe = try? NSRegularExpression(pattern: #"\\(left|right)\s+"#) {
            s = lrRe.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: "\\\\$1")
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isStrictCurrencyFragment(_ inner: String) -> Bool {
        let trimmed = inner.trimmingCharacters(in: .whitespaces)
        if trimmed.range(of: #"^\d+(?:[.,]\d{1,3})*(?:[kKmMbB])?$"#, options: .regularExpression) != nil {
            return true
        }
        if trimmed.range(of: #"[\\_=^<>{}]"#, options: .regularExpression) == nil,
           trimmed.range(of: #"^\d[\d,.\s]*(?:[kKmMbB]|USD|EUR|TL)?\s+[A-Za-zÇĞİÖŞÜçğıöşü]{2,}"#, options: .regularExpression) != nil {
            return true
        }
        return false
    }

    // MARK: Smart Auto: Table Repair

    private static func isGFMTableSeparator(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.contains("|") else { return false }
        return t.range(of: #"^\|?(?:\s*:?-{3,}:?\s*\|)+\s*(?::?-{3,}:?\s*)?\|?$"#, options: .regularExpression) != nil
    }

    private static func computeGFMTableMask(_ lines: [String]) -> [Bool] {
        var mask = [Bool](repeating: false, count: lines.count)
        guard lines.count >= 2 else { return mask }
        for i in 1..<lines.count {
            if isGFMTableSeparator(lines[i]), lines[i - 1].contains("|"), !lines[i - 1].trimmingCharacters(in: .whitespaces).hasPrefix("__QMD_") {
                mask[i - 1] = true
                mask[i] = true
                var j = i + 1
                while j < lines.count {
                    let t = lines[j].trimmingCharacters(in: .whitespaces)
                    guard !t.isEmpty, t.contains("|"), !t.hasPrefix("__QMD_") else { break }
                    mask[j] = true
                    j += 1
                }
            }
        }
        return mask
    }

    private static func splitTabularRow(_ line: String) -> [String]? {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        if isExistingSyntaxLine(t) || isFormulaLine(t) || isSeparatorLine(t) || detectHeading(line) != nil {
            return nil
        }
        if t.contains("\t") {
            let cells = t.components(separatedBy: CharacterSet(charactersIn: "\t")).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            return cells.count >= 2 ? cells : nil
        }
        if let multiSpace = try? NSRegularExpression(pattern: #"\s{2,}"#) {
            let sentinel = "\u{001F}"
            let ns = t as NSString
            let replaced = multiSpace.stringByReplacingMatches(in: t, range: NSRange(location: 0, length: ns.length), withTemplate: sentinel)
            let cells = replaced.components(separatedBy: sentinel).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            return cells.count >= 2 ? cells : nil
        }
        return nil
    }

    private static func repairTabularBlocks(lines: [String], lineMap: [Int], gfmMask: [Bool]) -> (lines: [String], lineMap: [Int]) {
        var out: [String] = []
        var outMap: [Int] = []
        var i = 0

        while i < lines.count {
            if gfmMask[i] {
                out.append(lines[i])
                outMap.append(lineMap[i])
                i += 1
                continue
            }
            if splitTabularRow(lines[i]) != nil {
                var block: [String] = []
                var blockMap: [Int] = []
                var j = i
                while j < lines.count, !gfmMask[j], splitTabularRow(lines[j]) != nil {
                    block.append(lines[j])
                    blockMap.append(lineMap[j])
                    j += 1
                }
                let parsedRows = block.compactMap(splitTabularRow)
                if parsedRows.count >= 2, let colCount = parsedRows.first?.count, colCount >= 2,
                   parsedRows.allSatisfy({ $0.count == colCount }) {
                    out.append("| " + parsedRows[0].joined(separator: " | ") + " |")
                    outMap.append(blockMap[0])
                    out.append("| " + Array(repeating: "---", count: colCount).joined(separator: " | ") + " |")
                    outMap.append(blockMap[0])
                    for idx in 1..<parsedRows.count {
                        out.append("| " + parsedRows[idx].joined(separator: " | ") + " |")
                        outMap.append(blockMap[idx])
                    }
                    i = j
                    continue
                }
            }
            out.append(lines[i])
            outMap.append(lineMap[i])
            i += 1
        }
        return (out, outMap)
    }

    // MARK: Smart Auto: Heading Promotion

    private static func detectHeading(_ line: String) -> String? {
        if line.range(of: #"^\s{2,}"#, options: .regularExpression) != nil { return nil }
        let t = line.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, !isExistingSyntaxLine(t), latexEnvBegin(in: t) == nil else { return nil }
        if t.range(of: #"[&\\=]"#, options: .regularExpression) != nil,
           t.range(of: #"^INFO"#, options: [.regularExpression, .caseInsensitive]) == nil {
            return nil
        }
        guard t.count <= 110 else { return nil }
        if t.range(of: #"^INFO\s*\d*"#, options: [.regularExpression, .caseInsensitive]) != nil { return "# " }
        if t.range(of: #"^\d+\.\d+(?:\.\d+)?\s+[A-Za-zÇĞİÖŞÜçğıöşü]"#, options: .regularExpression) != nil { return "### " }
        if t.range(of: #"^\d+\.\s+[A-Za-zÇĞİÖŞÜçğıöşü]"#, options: .regularExpression) != nil {
            let body = t.replacingOccurrences(of: #"^\d+\.\s+"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
            if body.count <= 85, !body.hasSuffix("."), !body.hasSuffix("!"), !body.hasSuffix("?") {
                return "## "
            }
        }
        return nil
    }

    private static func promoteUnstructuredHeadings(lines: [String], structuredMd: Bool) -> [String] {
        guard !structuredMd else { return lines }
        return lines.map { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            if isExistingSyntaxLine(t) || isSeparatorLine(t) { return line }
            if let prefix = detectHeading(line) {
                return prefix + t
            }
            return line
        }
    }

    // MARK: Smart Auto: Display & Inline Math Repair

    private static func isSeparatorLine(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        return t == "⸻" || t.range(of: #"^[-⸻—–]{3,}$"#, options: .regularExpression) != nil
    }

    private static func isExistingSyntaxLine(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("__QMD_FENCE_") { return true }
        if t.range(of: #"^(?:#{1,6}\s|```|~~~|\$\$|\\\[|<div\b|</?think\b)"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return true
        }
        if isGFMTableSeparator(t) { return true }
        if t.hasPrefix("|") && t.hasSuffix("|") && !t.hasPrefix("||") {
            let pipeCount = t.replacingOccurrences(of: "\\|", with: "").filter { $0 == "|" }.count
            if pipeCount >= 3 { return true }
        }
        return false
    }

    private static func isListLine(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.range(of: #"^[-*+]\s+"#, options: .regularExpression) != nil { return true }
        if t.range(of: #"^\d+\.\s+"#, options: .regularExpression) != nil {
            if !line.hasPrefix("  ") && detectHeading(t) != nil { return false }
            return true
        }
        return false
    }

    private static func latexEnvBegin(in trimmed: String) -> String? {
        let ns = trimmed as NSString
        guard let match = latexEnvRegex.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 1 else {
            return nil
        }
        return ns.substring(with: match.range(at: 1))
    }

    private static func hasLatexCmd(_ t: String) -> Bool {
        guard t.contains("\\") else { return false }
        return cmds.contains { t.contains($0) }
    }

    private static func hasNaturalText(_ t: String) -> Bool {
        let s = t.trimmingCharacters(in: .whitespaces)
        if s.range(of: #"^(Let|Set|Suppose|Assume|Given|Where|Then|If|Since|Hence|Notice|Note|Here|Therefore)\b"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return true
        }
        if (s.hasSuffix(".") || s.hasSuffix("!") || s.hasSuffix("?")),
           s.range(of: #"\\(?:dots|ldots|cdots|[.!?])$"#, options: .regularExpression) == nil {
            return true
        }
        let stripped = s.replacingOccurrences(of: #"\\[A-Za-z]+"#, with: "", options: .regularExpression)
        return matchesCount(in: stripped, pattern: #"[A-Za-zÇĞİÖŞÜçğıöşü]{3,}"#) >= 2
    }

    private static func startsMath(_ t: String) -> Bool {
        t.trimmingCharacters(in: .whitespaces).range(
            of: #"^(?:\\[A-Za-z]+|[A-Za-z](?:_|\^|\(|\{|=)|[-+]?\d|[(\[\]{}|])"#,
            options: .regularExpression
        ) != nil
    }

    private static func isFormulaLine(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty,
              !isSeparatorLine(t),
              !isExistingSyntaxLine(t),
              !isListLine(t),
              detectHeading(line) == nil else {
            return false
        }
        if t.range(of: #"^(?:Here|Example|Examples|Because|If|Then|Result|Update|Gradient|Formula|Derivative|Wrong|Correct|Short|Exam|Translation|Advantage|Disadvantage|Logic|Target|Total|Average|Errors|Products|Prompt|Structure|Colors|Typography|Accents|Decorations|Note|Warning|Definition):?$"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return false
        }
        if t.range(of: #"^</?(?:div|details|summary|span|p|pre|code|table|thead|tbody|tr|td|th|section|aside|think|button|a|u|hr|br)\b[^>]*>$"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return false
        }
        if t.range(of: #"^\d{4}-\d{1,2}-\d{1,2}$|^--?[A-Za-z0-9-]+$|^[A-Za-z](?:#|\+\+)$"#, options: .regularExpression) != nil {
            return false
        }
        if t.range(of: #"[A-Za-zÇĞİÖŞÜçğıöşü]{2,}-[A-Za-zÇĞİÖŞÜçğıöşü]{2,}"#, options: .regularExpression) != nil,
           t.range(of: #"[=<>\\^_{}]"#, options: .regularExpression) == nil {
            return false
        }
        if t.contains("$") { return false }
        if t.count > 250 && !hasLatexCmd(t) { return false }
        if hasNaturalText(t) && !startsMath(t) { return false }
        if (t.hasSuffix(".") || t.hasSuffix("!") || t.hasSuffix("?")) &&
            t.range(of: #"\\(?:dots|ldots|cdots|[.!?])$"#, options: .regularExpression) == nil &&
            !hasLatexCmd(t) {
            return false
        }
        if hasLatexCmd(t) {
            if hasNaturalText(t) &&
                t.range(of: #"^[A-Za-zÇĞİÖŞÜçğıöşü]"#, options: .regularExpression) != nil &&
                !startsMath(t) {
                return false
            }
            return true
        }
        // Compact algebraic lines (`||x||`, `y = mx + b`, `f(x) = ...`).
        let compact = t.replacingOccurrences(of: " ", with: "")
        if compact.count <= 160,
           compact.range(of: #"[=+\-*/^_{}()[\]|<>&]"#, options: .regularExpression) != nil,
           compact.range(of: #"^[A-Za-z0-9_{}()[\]|.,;:'+\-*/^=<>€\\%&]+$"#, options: .regularExpression) != nil {
            return !hasNaturalText(t)
        }
        return false
    }

    private static func cleanFormulaGroup(_ group: [String]) -> String {
        var joined = group.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
        joined = normalizeTex(joined)
        if let wsRe = try? NSRegularExpression(pattern: #"\s+"#) {
            joined = wsRe.stringByReplacingMatches(in: joined, range: NSRange(location: 0, length: (joined as NSString).length), withTemplate: " ")
        }
        if let normRe = try? NSRegularExpression(pattern: #"\|\|([^|]+?)\|\|"#) {
            joined = normRe.stringByReplacingMatches(in: joined, range: NSRange(location: 0, length: (joined as NSString).length), withTemplate: "\\\\|$1\\\\|")
        }
        joined = joined.replacingOccurrences(of: "||", with: "\\Vert ")
        joined = joined.replacingOccurrences(of: " <= ", with: " \\leq ")
            .replacingOccurrences(of: " >= ", with: " \\geq ")
            .replacingOccurrences(of: " != ", with: " \\neq ")
        return joined.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func repairSmartMath(lines: [String], lineMap: [Int], gfmMask: [Bool]) -> (lines: [String], lineMap: [Int]) {
        var out: [String] = []
        var outMap: [Int] = []
        var i = 0
        var inManual = false

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let orig = lineMap[i]

            if trimmed.hasPrefix("__QMD_FENCE_") {
                inManual = false
                out.append(line)
                outMap.append(orig)
                i += 1
                continue
            }
            if trimmed == "$$" || (trimmed.hasPrefix("$$") && !trimmed.dropFirst(2).contains("$$")) {
                inManual.toggle()
                out.append(line)
                outMap.append(orig)
                i += 1
                continue
            }
            if gfmMask[i] {
                out.append(line)
                outMap.append(orig)
                i += 1
                continue
            }
            if !inManual && isSeparatorLine(trimmed) {
                out.append("---")
                outMap.append(orig)
                i += 1
                continue
            }

            // Detect un-delimited \begin{cases} / \begin{align} / \begin{bmatrix} etc.
            let candidateEnv = latexEnvBegin(in: trimmed)
                ?? (isFormulaLine(line) && i + 1 < lines.count ? latexEnvBegin(in: lines[i + 1].trimmingCharacters(in: .whitespaces)) : nil)
            if !inManual, !isListLine(trimmed), detectHeading(line) == nil, let env = candidateEnv {
                let endToken = "\\end{\(env)}"
                var j = i
                var group: [String] = []
                var found = false
                while j < lines.count && j - i < 60 {
                    group.append(lines[j])
                    if lines[j].contains(endToken) {
                        found = true
                        j += 1
                        break
                    }
                    j += 1
                }
                if found {
                    let isQuoted = group.allSatisfy { $0.trimmingCharacters(in: .whitespaces).hasPrefix(">") }
                    let cleanedLines = isQuoted
                        ? group.map { $0.replacingOccurrences(of: #"^\s*>+\s*"#, with: "", options: .regularExpression) }
                        : group
                    let body = normalizeTex(cleanedLines.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n"))
                    let quotePrefix = isQuoted ? "> " : ""
                    out.append("\(quotePrefix)$$ \(body.replacingOccurrences(of: "\n", with: " ")) $$")
                    outMap.append(orig)
                    i = j
                    continue
                }
            }

            // Detect standalone formula lines.
            if !inManual && isFormulaLine(line) {
                var group: [String] = []
                while i < lines.count && isFormulaLine(lines[i]) && latexEnvBegin(in: lines[i].trimmingCharacters(in: .whitespaces)) == nil {
                    group.append(lines[i])
                    i += 1
                }
                let isQuoted = group.allSatisfy { $0.trimmingCharacters(in: .whitespaces).hasPrefix(">") }
                let cleanedLines = isQuoted
                    ? group.map { $0.replacingOccurrences(of: #"^\s*>+\s*"#, with: "", options: .regularExpression) }
                    : group
                let formula = cleanFormulaGroup(cleanedLines)
                if isQuoted {
                    out.append("> $$")
                    outMap.append(orig)
                    out.append("> \(formula)")
                    outMap.append(orig)
                    out.append("> $$")
                    outMap.append(orig)
                } else {
                    out.append("$$")
                    outMap.append(orig)
                    out.append(formula)
                    outMap.append(orig)
                    out.append("$$")
                    outMap.append(orig)
                }
                continue
            }

            out.append(!inManual ? repairInlineMath(in: line) : line)
            outMap.append(orig)
            i += 1
        }
        return (out, outMap)
    }

    private static func repairInlineMath(in line: String) -> String {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !isExistingSyntaxLine(trimmed), !isSeparatorLine(trimmed) else {
            return line
        }

        // Preserve leading quote/list marker.
        let prefix: String
        let body: String
        if let prefixMatch = line.range(of: #"^(\s*(?:>+\s*)*(?:[-*+]\s+|\d+\.\s+)?)"#, options: .regularExpression) {
            prefix = String(line[prefixMatch])
            body = String(line[prefixMatch.upperBound...])
        } else {
            prefix = ""
            body = line
        }

        var holders: [String] = []
        func holdLiteral(_ s: String) -> String {
            let key = "@@QMDDOM\(holders.count)@@"
            holders.append(s)
            return key
        }
        func holdMath(_ s: String) -> String {
            let key = "@@QMDDOM\(holders.count)@@"
            holders.append("$" + normalizeTex(s) + "$")
            return key
        }

        var s = body
        // Protect existing inline $...$, code spans, links, URLs, HTML tags.
        let protectPatterns = [
            #"(^|[^\\])\$(?!\s)((?:\\.|[^$\\\n])*?(?:\\.|[^\s$\\]))\$(?!\d)"#,
            #"(`+)([^\n]*?)\1"#,
            #"!?\[[^\]\n]*\]\([^\s)]+(?:\s+"[^"]*")?\)"#,
            #"https?://[^\s<]+"#,
            #"<[a-z/][^>]*>"#
        ]
        for pat in protectPatterns {
            if let re = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]) {
                s = replaceMatches(in: s, regex: re) { holdLiteral($0) }
            }
        }

        func isMathyChunk(_ x: String) -> Bool {
            let t = x.trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty, !t.contains("@@QMDDOM") else { return false }
            guard t.range(of: #"[\\_^=<>+*/]|\\frac|\\sqrt|\\sum|\\max|\\min|\\sigma|\\theta|\\lambda|\\gamma|\\delta|\\epsilon"#, options: .regularExpression) != nil else {
                return false
            }
            let cleaned = t.replacingOccurrences(of: #"\\text\{[^}]*\}"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"\\[A-Za-z]+"#, with: "", options: .regularExpression)
            return matchesCount(in: cleaned, pattern: #"[A-Za-zÇĞİÖŞÜçğıöşü]{4,}"#) <= 2
        }

        if let bigMathRe = try? NSRegularExpression(
            pattern: #"(?:\\[A-Za-z]+(?:\{[^{}]*(?:\{[^{}]*\}[^{}]*)*\})*|[A-Za-z][A-Za-z0-9]*)(?:\([^)]*\))?(?:_\{[^}]+\}|_[A-Za-z0-9]+|\^\{[^}]+\}|\^[A-Za-z0-9]+)*(?:\s*(?:=|:=|<|>|\\leq|\\geq|\\neq)\s*(?:\\[A-Za-z]+(?:\{[^{}]*(?:\{[^{}]*\}[^{}]*)*\})*|[A-Za-z0-9_{}()^'.+\-*/\\%]+))+"#
        ) {
            s = replaceMatches(in: s, regex: bigMathRe) { candidate in
                isMathyChunk(candidate) ? holdMath(candidate) : candidate
            }
        }

        if let fracRe = try? NSRegularExpression(pattern: #"\\(?:frac|sqrt)\{[^{}]*(?:\{[^{}]*\}[^{}]*)*\}\{[^{}]*(?:\{[^{}]*\}[^{}]*)*\}"#) {
            s = replaceMatches(in: s, regex: fracRe) { candidate in
                candidate.contains("@@QMDDOM") ? candidate : holdMath(candidate)
            }
        }

        let inlineTokenPatterns = [
            #"\\(?:theta|alpha|beta|gamma|lambda|sigma|mu|delta|Theta|Delta|pi|tau|epsilon|omega|phi|psi)(?:_\{[^}]+\}|_[A-Za-z0-9]+)?(?:\^\{[^}]+\}|\^[A-Za-z0-9]+)?"#,
            #"\b[A-Za-z][A-Za-z0-9]*(?:_\{[^}]+\}|_[A-Za-z0-9]+)(?:\^\{[^}]+\}|\^[A-Za-z0-9]+)?"#,
            #"\b[A-Za-z][A-Za-z0-9]*(?:\^\{[^}]+\}|\^[A-Za-z0-9]+)(?:_\{[^}]+\}|_[A-Za-z0-9]+)?"#
        ]
        for pat in inlineTokenPatterns {
            if let re = try? NSRegularExpression(pattern: pat) {
                s = replaceMatches(in: s, regex: re) { candidate in
                    guard !candidate.contains("@@QMDDOM") else { return candidate }
                    // Keep snake_case identifiers in prose untouched (e.g. test_claritypad).
                    if candidate.range(of: #"^[A-Za-z]{3,}_[a-z_]{3,}$"#, options: .regularExpression) != nil {
                        return candidate
                    }
                    return holdMath(candidate)
                }
            }
        }

        for idx in holders.indices {
            s = s.replacingOccurrences(of: "@@QMDDOM\(idx)@@", with: holders[idx])
        }
        return prefix + s
    }

    // MARK: Regex Helpers

    private static func matchesCount(in string: String, pattern: String) -> Int {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return 0 }
        return re.numberOfMatches(in: string, range: NSRange(location: 0, length: (string as NSString).length))
    }

    private static func replaceMatches(in string: String, regex: NSRegularExpression, transform: (String) -> String) -> String {
        let ns = string as NSString
        let matches = regex.matches(in: string, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return string }
        var result = string
        for match in matches.reversed() {
            guard let range = Range(match.range, in: result) else { continue }
            let substr = String(result[range])
            result.replaceSubrange(range, with: transform(substr))
        }
        return result
    }
}
