import Foundation

// MARK: - Standalone LaTeX (.tex) Exporter

/// Converts a ClarityPad Markdown + Math note into a standalone, Overleaf / MacTeX
/// compilable `.tex` document with standard math, table, and code listing packages.
enum LaTeXExporter {

    static func exportDocument(markdown: String, title: String) -> String {
        let prepared = MarkdownPreprocessor.prepare(markdown, strictMarkdownMode: false).markdown
        var lines = prepared.components(separatedBy: "\n")

        // Strip leading YAML frontmatter into optional title metadata.
        var docTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if lines.count >= 3, lines[0].trimmingCharacters(in: .whitespaces) == "---" {
            for idx in 1..<min(lines.count, 60) {
                let t = lines[idx].trimmingCharacters(in: .whitespaces)
                if t == "---" || t == "..." {
                    for fmLine in lines[1..<idx] {
                        let s = fmLine.trimmingCharacters(in: .whitespaces)
                        if s.lowercased().hasPrefix("title:") {
                            let val = String(s.dropFirst(6))
                                .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"'")))
                            if !val.isEmpty { docTitle = val }
                        }
                    }
                    lines.removeFirst(idx + 1)
                    break
                }
            }
        }
        if docTitle.isEmpty { docTitle = "ClarityPad Note" }

        var body: [String] = []
        var i = 0
        var inList = false
        var listCommand = "itemize"

        func closeListIfNeeded() {
            if inList {
                body.append("\\end{\(listCommand)}")
                inList = false
            }
        }

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // Skip <think> blocks or render as quote block.
            if trimmed.lowercased().hasPrefix("<think>") {
                closeListIfNeeded()
                var thinkLines: [String] = []
                let inner = trimmed.replacingOccurrences(of: #"(?i)^<think>"#, with: "", options: .regularExpression)
                if let endRange = inner.range(of: "</think>", options: .caseInsensitive) {
                    thinkLines.append(String(inner[..<endRange.lowerBound]))
                    i += 1
                } else {
                    if !inner.isEmpty { thinkLines.append(inner) }
                    i += 1
                    while i < lines.count {
                        let cur = lines[i]
                        if let close = cur.range(of: "</think>", options: .caseInsensitive) {
                            let part = String(cur[..<close.lowerBound])
                            if !part.trimmingCharacters(in: .whitespaces).isEmpty { thinkLines.append(part) }
                            i += 1
                            break
                        }
                        thinkLines.append(cur)
                        i += 1
                    }
                }
                let joined = thinkLines.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                if !joined.isEmpty {
                    body.append("\\begin{quote}")
                    body.append("\\textbf{AI Thinking Process:} \\textit{\(formatInlineText(joined))}")
                    body.append("\\end{quote}")
                }
                continue
            }

            // Fenced code block.
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                closeListIfNeeded()
                let fenceChar = trimmed.first!
                let run = trimmed.prefix(while: { $0 == fenceChar }).count
                let lang = String(trimmed.dropFirst(run)).trimmingCharacters(in: .whitespaces)
                var codeLines: [String] = []
                i += 1
                while i < lines.count {
                    let cur = lines[i].trimmingCharacters(in: .whitespaces)
                    if cur.first == fenceChar && cur.prefix(while: { $0 == fenceChar }).count >= run {
                        i += 1
                        break
                    }
                    codeLines.append(lines[i])
                    i += 1
                }
                if lang.isEmpty {
                    body.append("\\begin{lstlisting}")
                } else {
                    body.append("\\begin{lstlisting}[caption={\(escapeTeXText(lang))}]")
                }
                body.append(contentsOf: codeLines)
                body.append("\\end{lstlisting}")
                continue
            }

            // Display math block $$...$$.
            if trimmed.hasPrefix("$$") {
                closeListIfNeeded()
                let rest = String(trimmed.dropFirst(2))
                if rest.hasSuffix("$$") && rest.count >= 2 {
                    let inner = String(rest.dropLast(2)).trimmingCharacters(in: .whitespaces)
                    body.append("\\[\n\(inner)\n\\]")
                    i += 1
                } else {
                    var mathLines: [String] = []
                    if !rest.trimmingCharacters(in: .whitespaces).isEmpty {
                        mathLines.append(rest)
                    }
                    i += 1
                    while i < lines.count {
                        let cur = lines[i].trimmingCharacters(in: .whitespaces)
                        if cur.hasSuffix("$$") {
                            let prefix = String(cur.dropLast(2)).trimmingCharacters(in: .whitespaces)
                            if !prefix.isEmpty { mathLines.append(prefix) }
                            i += 1
                            break
                        }
                        mathLines.append(lines[i])
                        i += 1
                    }
                    body.append("\\[\n\(mathLines.joined(separator: "\n"))\n\\]")
                }
                continue
            }

            // ATX headings.
            if let headingMatch = trimmed.range(of: #"^(#{1,6})\s+(.+)$"#, options: .regularExpression) {
                closeListIfNeeded()
                let hashes = trimmed[headingMatch].prefix(while: { $0 == "#" }).count
                let rawHeading = trimmed.dropFirst(hashes).trimmingCharacters(in: .whitespaces)
                let formatted = formatInlineText(rawHeading)
                switch hashes {
                case 1: body.append("\\section{\(formatted)}")
                case 2: body.append("\\subsection{\(formatted)}")
                case 3: body.append("\\subsubsection{\(formatted)}")
                default: body.append("\\paragraph{\(formatted)}")
                }
                i += 1
                continue
            }

            // GFM table.
            if trimmed.contains("|"), i + 1 < lines.count,
               lines[i + 1].trimmingCharacters(in: .whitespaces).range(of: #"^\|?(?:\s*:?-{3,}:?\s*\|)+\s*(?::?-{3,}:?\s*)?\|?$"#, options: .regularExpression) != nil {
                closeListIfNeeded()
                let headerCells = parsePipeRow(trimmed)
                let colCount = max(1, headerCells.count)
                var tableRows: [[String]] = []
                i += 2
                while i < lines.count {
                    let rowTrim = lines[i].trimmingCharacters(in: .whitespaces)
                    guard !rowTrim.isEmpty, rowTrim.contains("|") else { break }
                    tableRows.append(parsePipeRow(rowTrim))
                    i += 1
                }
                let colSpec = String(repeating: "l", count: colCount)
                body.append("\\begin{table}[h]")
                body.append("\\centering")
                body.append("\\begin{tabular}{\(colSpec)}")
                body.append("\\toprule")
                body.append(headerCells.map(formatInlineText).joined(separator: " & ") + " \\\\")
                body.append("\\midrule")
                for row in tableRows {
                    var normalized = row
                    while normalized.count < colCount { normalized.append("") }
                    body.append(normalized.prefix(colCount).map(formatInlineText).joined(separator: " & ") + " \\\\")
                }
                body.append("\\bottomrule")
                body.append("\\end{tabular}")
                body.append("\\end{table}")
                continue
            }

            // Lists.
            if let bulletRange = trimmed.range(of: #"^[-*+]\s+"#, options: .regularExpression) {
                if !inList || listCommand != "itemize" {
                    closeListIfNeeded()
                    listCommand = "itemize"
                    inList = true
                    body.append("\\begin{itemize}")
                }
                body.append("  \\item \(formatInlineText(String(trimmed[bulletRange.upperBound...])))")
                i += 1
                continue
            }

            if let numRange = trimmed.range(of: #"^\d+[.)]\s+"#, options: .regularExpression) {
                if !inList || listCommand != "enumerate" {
                    closeListIfNeeded()
                    listCommand = "enumerate"
                    inList = true
                    body.append("\\begin{enumerate}")
                }
                body.append("  \\item \(formatInlineText(String(trimmed[numRange.upperBound...])))")
                i += 1
                continue
            }

            // Blockquote.
            if trimmed.hasPrefix(">") {
                closeListIfNeeded()
                let inner = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
                if !inner.isEmpty {
                    body.append("\\begin{quote}")
                    body.append(formatInlineText(inner))
                    body.append("\\end{quote}")
                }
                i += 1
                continue
            }

            // Horizontal rule.
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                closeListIfNeeded()
                body.append("\\noindent\\rule{\\linewidth}{0.4pt}")
                i += 1
                continue
            }

            if trimmed.isEmpty {
                closeListIfNeeded()
                body.append("")
                i += 1
                continue
            }

            closeListIfNeeded()
            body.append(formatInlineText(trimmed))
            i += 1
        }
        closeListIfNeeded()

        return """
        \\documentclass[11pt,a4paper]{article}
        \\usepackage[utf8]{inputenc}
        \\usepackage[T1]{fontenc}
        \\usepackage{amsmath,amssymb,mathtools,bm}
        \\usepackage{booktabs}
        \\usepackage{listings}
        \\usepackage{hyperref}

        \\title{\(escapeTeXText(docTitle))}
        \\date{}

        \\begin{document}
        \\maketitle

        \(body.joined(separator: "\n"))

        \\end{document}
        """
    }

    // MARK: Formatting Helpers

    private static func parsePipeRow(_ row: String) -> [String] {
        var s = row.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") { s.removeLast() }
        return s.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    static func formatInlineText(_ text: String) -> String {
        var s = text
        var tokens: [String] = []
        func hold(_ latex: String) -> String {
            let key = "@@TEX\(tokens.count)@@"
            tokens.append(latex)
            return key
        }

        // Preserve inline $...$ formulas untouched.
        if let mathRe = try? NSRegularExpression(pattern: #"(^|[^\\])\$(?!\s)((?:\\.|[^$\\\n])*?(?:\\.|[^\s$\\]))\$(?!\d)"#) {
            let ns = s as NSString
            let matches = mathRe.matches(in: s, range: NSRange(location: 0, length: ns.length))
            for match in matches.reversed() where match.numberOfRanges >= 3 {
                guard let full = Range(match.range, in: s) else { continue }
                let prefix = ns.substring(with: match.range(at: 1))
                let inner = ns.substring(with: match.range(at: 2))
                s.replaceSubrange(full, with: prefix + hold("$\(inner)$"))
            }
        }

        // Preserve inline `code`.
        if let codeRe = try? NSRegularExpression(pattern: #"`([^`\n]+)`"#) {
            let ns = s as NSString
            for match in codeRe.matches(in: s, range: NSRange(location: 0, length: ns.length)).reversed() {
                guard let full = Range(match.range, in: s) else { continue }
                let inner = ns.substring(with: match.range(at: 1))
                s.replaceSubrange(full, with: hold("\\texttt{\(escapeTeXText(inner))}"))
            }
        }

        // Markdown links [text](url).
        if let linkRe = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\(([^)\s]+)\)"#) {
            let ns = s as NSString
            for match in linkRe.matches(in: s, range: NSRange(location: 0, length: ns.length)).reversed() {
                guard let full = Range(match.range, in: s) else { continue }
                let label = escapeTeXText(ns.substring(with: match.range(at: 1)))
                let url = ns.substring(with: match.range(at: 2))
                s.replaceSubrange(full, with: hold("\\href{\(url)}{\(label)}"))
            }
        }

        // Escape remaining prose text.
        s = escapeTeXText(s)

        // Convert bold **text** and italic *text* gently.
        if let boldRe = try? NSRegularExpression(pattern: #"\*\*([^*]+)\*\*"#) {
            s = boldRe.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: "\\\\textbf{$1}")
        }
        if let italicRe = try? NSRegularExpression(pattern: #"\*([^*]+)\*"#) {
            s = italicRe.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: "\\\\textit{$1}")
        }

        for idx in tokens.indices {
            s = s.replacingOccurrences(of: "@@TEX\(idx)@@", with: tokens[idx])
        }
        return s
    }

    static func escapeTeXText(_ raw: String) -> String {
        var s = raw
        s = s.replacingOccurrences(of: "\\", with: "\\textbackslash{}")
        for (ch, esc) in [
            ("&", "\\&"), ("%", "\\%"), ("$", "\\$"), ("#", "\\#"),
            ("_", "\\_"), ("{", "\\{"), ("}", "\\}"), ("~", "\\textasciitilde{}"), ("^", "\\textasciicircum{}")
        ] {
            s = s.replacingOccurrences(of: ch, with: esc)
        }
        return s
    }
}
