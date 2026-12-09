import XCTest
import SwiftUI

final class MarkdownPreprocessorTests: XCTestCase {

    // MARK: - Math Delimiters & AI Math Repair

    func testNormalizesBracketAndParenDelimitersToDollarBlocks() {
        let raw = """
        Consider \\(x^2 + y^2 = r^2\\) on the circle.

        \\[
        \\int_0^1 x^2 \\, dx = \\frac{1}{3}
        \\]
        """
        let prepared = MarkdownPreprocessor.prepare(raw, strictMarkdownMode: false)
        XCTAssertTrue(prepared.markdown.contains("$x^2 + y^2 = r^2$"))
        XCTAssertTrue(prepared.markdown.contains("$$\n\\int_0^1 x^2 \\, dx = \\frac{1}{3}\n$$"))
    }

    func testCurrencyPricesAndShellVarsRemainUntouched() {
        let raw = "The server costs $15.50 vs $3.00 per month, scaling to $100,000 or $HOME/$USER."
        let prepared = MarkdownPreprocessor.prepare(raw, strictMarkdownMode: false)
        XCTAssertEqual(prepared.markdown, raw)
    }

    func testSnakeCaseProseIdentifiersStayLiteralOutsideBackticks() {
        let raw = "We verified test_claritypad and quick_markdown_notes inside use_case workflows."
        let prepared = MarkdownPreprocessor.prepare(raw, strictMarkdownMode: false)
        XCTAssertFalse(prepared.markdown.contains("$test_claritypad$"))
        XCTAssertFalse(prepared.markdown.contains("$use_case$"))
    }

    func testBareLatexLinesAndEnvironmentsGetDelimited() {
        let raw = """
        Loss function definition:

        L(\\theta) = \\frac{1}{N} \\sum_{i=1}^N ||y_i - f(x_i)||

        \\begin{cases}
        x & x \\geq 0 \\\\
        -x & x < 0
        \\end{cases}
        """
        let prepared = MarkdownPreprocessor.prepare(raw, strictMarkdownMode: false)
        XCTAssertTrue(prepared.markdown.contains("\\|y_i - f(x_i)\\|"))
        XCTAssertTrue(prepared.markdown.contains("$$"))
        let blocks = MarkdownBlockParser(theme: .cached(for: .light)).parsePrepared(prepared)
        let mathCount = blocks.filter {
            if case .mathBlock = $0.content { return true }
            return false
        }.count
        XCTAssertEqual(mathCount, 2)
    }

    func testCodeFencesIsolatePreprocessorCompletely() {
        let raw = """
        ```bash
        echo $HOME
        \\[not math\\]
        a\tb\tc
        x\t1\t2
        ```
        """
        let prepared = MarkdownPreprocessor.prepare(raw, strictMarkdownMode: false)
        XCTAssertTrue(prepared.markdown.contains("\\[not math\\]"))
        XCTAssertTrue(prepared.markdown.contains("a\tb\tc"))
    }

    func testStrictMarkdownModeSkipsHeuristicTableAndBareMathRewrites() {
        let raw = """
        ColA\tColB
        1\t2

        \\frac{a}{b}
        """
        let prepared = MarkdownPreprocessor.prepare(raw, strictMarkdownMode: true)
        XCTAssertFalse(prepared.markdown.contains("| ColA | ColB |"))
        XCTAssertEqual(prepared.markdown.trimmingCharacters(in: .whitespacesAndNewlines), raw.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    // MARK: - <think> Chain of Thought Block Parsing & Line Mapping

    func testParserProducesNativeThinkCardAndPreservesLineMap() {
        let raw = """
        <think>
        Step 1: check \\(x > 0\\).
        </think>

        # Final Answer

        \\[
        E = mc^2
        \\]
        """
        let prepared = MarkdownPreprocessor.prepare(raw, strictMarkdownMode: false)
        let blocks = MarkdownBlockParser(theme: .cached(for: .light)).parsePrepared(prepared)

        let hasThink = blocks.contains {
            if case .thinkCard(let body) = $0.content {
                return body.contains("$x > 0$")
            }
            return false
        }
        XCTAssertTrue(hasThink)

        let headingBlock = blocks.first {
            if case .heading(_, let title, _) = $0.content { return title == "Final Answer" }
            return false
        }
        XCTAssertEqual(headingBlock?.sourceLine, 4)

        let mathBlock = blocks.first {
            if case .mathBlock = $0.content { return true }
            return false
        }
        XCTAssertEqual(mathBlock?.sourceLine, 6)
    }

    // MARK: - Standalone LaTeX Exporter

    func testLaTeXExporterGeneratesCompilableDocumentWithEscapedProseAndPreservedMath() {
        let md = """
        ---
        title: Optimization Notes
        ---
        # Gradient Descent

        Compute $x_t$ at 50% rate using **convex** steps & bounds.

        $$
        \\theta_{t+1} = \\theta_t - \\eta \\nabla L(\\theta_t)
        $$
        """
        let tex = LaTeXExporter.exportDocument(markdown: md, title: "Fallback")
        XCTAssertTrue(tex.contains("\\documentclass[11pt,a4paper]{article}"))
        XCTAssertTrue(tex.contains("\\title{Optimization Notes}"))
        XCTAssertTrue(tex.contains("\\section{Gradient Descent}"))
        XCTAssertTrue(tex.contains("$x_t$"))
        XCTAssertTrue(tex.contains("50\\% rate"))
        XCTAssertTrue(tex.contains("\\textbf{convex}"))
        XCTAssertTrue(tex.contains("\\& bounds"))
        XCTAssertTrue(tex.contains("\\[\n\\theta_{t+1} = \\theta_t - \\eta \\nabla L(\\theta_t)\n\\]"))
        XCTAssertTrue(tex.contains("\\end{document}"))
    }
}
