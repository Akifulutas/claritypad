<p align="center">
  <img src="Liquid%20Glass%20Math%20Note%20Icon.png" width="96" height="96" alt="ClarityPad App Icon" />
</p>

# ClarityPad 🖋️📐

> **The Apple-grade Math & Markdown Notebook & Reader for AI Outputs & `.md` Files.**  
> Built with 2026 Liquid Glass UI, Anti-AI Slop design principles, Mermaid diagram rendering, syntax highlighting, and an automated 91-assertion test suite. Instantly renders full `.md` textbooks and converts messy AI formulas, bare LaTeX commands, and mangled tables into publication-quality notes.

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Design: Liquid Glass](https://img.shields.io/badge/Design-Liquid%20Glass%20UI-blueviolet.svg)](design.md)
[![Zero Dependencies](https://img.shields.io/badge/Dependencies-Zero%20Build-success.svg)](#features)
[![Privacy First](https://img.shields.io/badge/Privacy-100%25%20Local-purple.svg)](#privacy)

---

## 🌟 The Core Mission & Problem ClarityPad Solves

When copying technical explanations, mathematical derivations, or benchmark tables from modern Large Language Models (**ChatGPT**, **Claude**, **Gemini**, **DeepSeek**, etc.):

1. **Broken Delimiters & Bare LaTeX**: AI models frequently output bare LaTeX (`\frac{a}{b}`, `\alpha + \beta = \gamma`, `\operatorname{softmax}`) with **no delimiters at all**, or inconsistent `\[...\]` and `\(...\)` mixes.
2. **Notes App Incompatibility**: Pasting this into **Apple Notes**, **Notion**, **Obsidian**, or **Slack** results in raw, unreadable TeX junk, mangled brackets, and broken symbols.
3. **Mangled Tables**: Tables copied from AI responses often paste as tab-separated or space-aligned plain text rather than valid Markdown tables.
4. **Piecewise Cases & Derivations**: Multi-line equations and `\begin{cases}` environments collapse across lines or fail to align.
5. **Currency False Positives**: Text mentioning multiple prices (`$15.50 and $3.00`) gets corrupted into broken math mode.

**ClarityPad is designed to be the ultimate drop-in clipboard companion for AI outputs.** Paste any AI response into the editor; ClarityPad’s intelligent heuristic engine automatically detects, repairs, and renders it in real time.

---

## ✨ Key Features & 2026 Architectural Innovations

- 💎 **Liquid Glass UI**:
  - Ultra-thin material physics: `backdrop-filter: blur(28px) saturate(190%)` with 1px specular light border glow.
  - Strict $H/2$ capsule geometry (`border-radius: 9999px` on all buttons, toggles, and badges).
  - macOS 13pt desktop typography standard for crisp, compact readability.
- 🧠 **Smart AI Math Auto-Detection & Matrix Recovery**:
  - Automatically wraps bare LaTeX commands (`\alpha`, `\frac`, `\sum`, `\int`, `\operatorname{Attention}`, etc.) in proper display math blocks.
  - **Multi-Line Matrix & Aligned Systems**: Formats and preserves `pmatrix`, `bmatrix`, `vmatrix`, `array`, `align`, `gather`, and piecewise environments without corrupting rows into headings.
  - Balances norms `||x - y|| <= ||x|| + ||y||` into proper `\lVert` and `\rVert` notation.
  - Intelligently isolates currency amounts (`$15.50 and $3.00`) from math formulas.
  - Formats piecewise `\begin{cases}` into clean LaTeX arrays.
  - Translates unicode mathematical symbols (`→`, `←`, `≥`, `≤`, `≠`, `≈`, `∞`, `·`, `×`) into standard TeX.
- 💡 **Full `.md` Reader, Mermaid Diagrams & AI Reasoning Blocks**:
  - **Mermaid Diagram Engine (`v11`)**: Automatically renders `flowchart`, `classDiagram`, `stateDiagram-v2`, `sequenceDiagram`, and `erDiagram` blocks into Light/Dark-synchronized SVGs with Source/Diagram toggle, Copy, SVG Download, and Fullscreen Pan/Zoom Lightbox.
  - **GitHub-Compatible Anchor Links & Outline Drawer**: Unicode-accurate slugification (including Turkish & German characters) makes Markdown Table of Contents links work smoothly alongside a toggleable `H1`–`H4` Document Outline with live scroll-spy.
  - **Syntax Highlighting & Full Typography**: Highlights fenced code blocks via `highlight.js` and renders `H1`–`H6`, nested lists, task lists, YAML frontmatter cards, `<mark>`, `<kbd>`, `<u>`, images, and wide scrollable tables.
  - **Native `.md` File Loading & In-Preview Search**: Open local `.md` files via `Open .md` (`Cmd + O`) or full-window drag-and-drop, and search rendered previews cleanly with `Cmd + Shift + F` (live match counter + *"No results"* state).
  - Automatically transforms `<think>...</think>` reasoning streams from **DeepSeek-R1**, **o1**, and **Claude 3.7** into collapsible Liquid Glass thinking cards, plus GitHub admonitions (`[!NOTE]`, `[!TIP]`, `[!IMPORTANT]`, `[!WARNING]`, `[!CAUTION]`).
- 📋 **Interactive Formula & Code Actions**:
  - **1-Click Copy LaTeX**: Hovering any compiled display math block reveals an instant "Copy LaTeX" button reading from the formula's pristine `data-tex` attribute.
  - Code blocks include a language indicator badge and an instant "Copy" button.
- 📊 **Table Auto-Converter & Real-time Token Estimator**:
  - Converts tab-separated or multi-space column data (from 2 to 50+ columns) directly into GFM Markdown tables without corrupting fenced code blocks.
  - Live character, word, and estimated LLM token counter (`Math.round(chars / 3.8)`).
- 📐 **The 8-State Matrix**:
  - Interactive coverage for **Empty**, **Loading**, **Success**, **Error (Actionable LaTeX warning)**, **No Results**, **Disabled**, **Confirmation (5s Undo)**, and **Recovery**.
- ⚡ **Dual-Pane Synchronized Scrolling & Reader Mode**:
  - Smooth, jitter-free scroll synchronization between the Markdown editor and preview pane, plus a reading progress bar and Back-to-Top button.
  - One-click collapse of the editor (`Cmd / Ctrl + E`) for full-width reading.
- ⌨️ **Developer-Friendly Keyboard Ergonomics**:
  - `Cmd / Ctrl + O`: Open a local `.md` / `.markdown` / `.txt` file.
  - `Cmd / Ctrl + Shift + O`: Toggle Document Outline drawer.
  - `Cmd / Ctrl + Shift + F`: Find in Preview (`Cmd / Ctrl + F` in Reader Mode).
  - `Tab`: Indent 2 spaces (`Shift + Tab` unindents).
  - `Cmd / Ctrl + K`: Floating Command Palette (Snippets, Full Heading Jump, Clear Note, Theme & Reader Mode).
  - `Cmd / Ctrl + S`: Instant manual save confirmation.
  - `Cmd / Ctrl + Enter`: Force re-render preview.
  - `Cmd / Ctrl + E`: Toggle Reader Mode.
  - `Cmd / Ctrl + B`: Wrap in `**bold**`.
  - `Cmd / Ctrl + I`: Wrap in `*italic*`.
  - `Cmd / Ctrl + M`: Wrap in `$math$`.
- 🎯 **Overleaf-Grade Ergonomics (SyncTeX Jump & LaTeX Export)**:
  - **SyncTeX Double-Click to Jump**: Double-clicking any equation, diagram, heading, code block, or paragraph in the preview pane instantly scrolls the editor and places the caret directly on that exact line.
  - **Jump-to-Error**: Clicking the pulsating red status dot or any inline formula error instantly focuses and highlights the broken formula in the editor with an actionable toast hint.
  - **Standalone LaTeX (`.tex`) Export**: Exports publication-ready, compilable `.tex` files configured with standard `amsmath`, `amssymb`, `hyperref`, and `listings` packages—100% compatible with Overleaf, TeX Live, and MacTeX.
  - **Math Snippets in Command Palette**: Instant insertion of $2\times2$ and $3\times3$ matrices, piecewise cases, and aligned equation systems via `Cmd + K` without adding visual button clutter.
  - **Dynamic Table of Contents (Outline)**: `Cmd + K` and the Outline drawer dynamically index document headings (`H1`–`H4`) across the entire document without touching code fences.
- 📤 **One-Click Exports**:
  - **Copy Cleaned Markdown**: Exports standard, cleaned GitHub Flavored Markdown with proper `$$` and `$` delimiters.
  - **Download Markdown (`.md`)**: Save the note directly to your filesystem.
  - **Download LaTeX (`.tex`)**: Export standard TeX document ready for Overleaf compilation.
  - **Copy Preview HTML**: Copy the rendered HTML markup.
  - **Download Standalone HTML**: Exports an offline HTML file with embedded styling and MathJax.
  - **Print / PDF**: Custom print stylesheet hides editor controls and formats the preview for paper/PDF.
- 🔒 **100% Private & Local**:
  - Zero server calls, zero telemetry. All text is stored locally in your browser's `localStorage`.

---

## 🚀 Quick Start

### Option 1: Live Demo (GitHub Pages)
Visit your published GitHub Pages deployment: **`https://akifulutas.github.io/claritypad`**

### Option 2: Run Locally (Zero Setup)
No build tools, bundlers, or servers required!
1. Clone this repository:
   ```bash
   git clone https://github.com/Akifulutas/claritypad.git
   cd claritypad
   ```
2. Double-click `index.html` to open it in any modern browser (Safari, Chrome, Arc, Firefox, Edge).

---

## 🧪 Automated Test Suite

ClarityPad includes an automated test harness with **91 comprehensive tests** testing edge cases in `.md` file viewing, AI outputs, formula detection, table formatting, security, responsive layouts, and Liquid Glass design tokens.

To run the test suite:

```bash
# Using npm
npm test

# Or directly with Node.js
node tests/test_claritypad.js
```

### Test Coverage Breakdown (91 Tests across 20 Suites):
- **Suite 1: Currency vs Math** — Prevents `$10 ... $5` from becoming broken math.
- **Suite 2: Math Norms & Formula Delimiters** — Ensures `||x||` balances `\lVert` and `\rVert`.
- **Suite 3: Code Blocks & Inline Code** — Ensures backticks and fenced code blocks remain untouched.
- **Suite 4: Table Recognition & Scalability** — Supports wide benchmark tables with 6+ columns.
- **Suite 5: Heading Heuristics** — Differentiates numbered headings (`1. Introduction`) from lists (`1. Turn off lights.`).
- **Suite 6: LaTeX & Deep Learning Vocabulary** — Supports Attention, Loss functions, Softmax, matrices, etc.
- **Suite 7: Piecewise Cases** — Cleans and aligns `\begin{cases}`.
- **Suite 8: Comparison Operators** — Preserves `<` and `>` without HTML/DOMPurify stripping.
- **Suite 9: Unicode Math Translations** — Converts unicode arrows, inequalities, and dots.
- **Suite 10: Security & XSS** — Verifies DOMPurify sanitization and `rel="noopener noreferrer"`.
- **Suite 11: Architecture, Shortcuts & Brand Icon** — Tests autosave, print styles, Tab key indentation, clean empty-state architecture without preset clutter, and vector SVG favicon/brand mark.
- **Suite 12: Liquid Glass UI & Minimalist Architecture** — Verifies material physics, H/2 geometry, distraction-free layout (no debug banners or clutter bars), and 5-second Undo confirmation toast.
- **Suite 13: Deterministic Audit Bug Fixes & Heuristics** — Validates math within markdown tables, signed deltas, English prose heuristics ('Set/Let'), preserved user HTML wrappers, 3-column cases environments, safe storage fallback resilience, and bold labels with LaTeX formulas.
- **Suite 14: Multi-line LaTeX Matrix Environments** — Tests `pmatrix`, `bmatrix`, decimal matrix cells, and prevents row corruption into headings.
- **Suite 15: AI Reasoning `<think>` Blocks** — Verifies DeepSeek-R1 / o1 collapsible thinking cards and formula containment.
- **Suite 16: Blockquote Math & Admonitions** — Tests blockquote prefix isolation and GitHub callouts.
- **Suite 17: Token Estimation & Copy LaTeX Attribute** — Verifies token heuristics, `data-tex` attributes, and Command Palette actions.
- **Suite 18: Overleaf-grade Ergonomics** — Verifies standalone `.tex` document conversion, More menu / Command palette export bindings, $2\times2$ / $3\times3$ / cases / aligned snippet templates, SyncTeX double-click jump to editor line, Jump-to-Error interaction, and dynamic document outline headings.
- **Suite 19: Clean Markdown (`.md`) Fidelity & Pipeline Hardening** — Verifies code fence isolation against aligned comments, ordered list protection, literal `$$` preservation across `replaceAll`, prose/date/snake_case guards, YAML frontmatter cards, and blockquoted display math.
- **Suite 20: Mermaid Diagrams, Turkish/German Anchors, Outline & File Open** — Verifies GitHub Unicode heading slugification, Mermaid strict SVG rendering + zoom modal integration, highlight.js integration, Outline drawer, in-preview Find bar, `.md` drag-and-drop, and enhanced LaTeX export.

---

## 📂 Project Structure

```
claritypad/
├── tests/
│   └── test_claritypad.js        # Automated 91-assertion test suite
├── .gitignore                    # Git ignore configuration
├── design.md                     # Design system specification (Liquid Glass UI tokens)
├── favicon.svg                   # Apple-grade vector SVG fallback icon
├── index.html                    # Main application file (Zero build)
├── LICENSE                       # MIT License
├── Liquid Glass Math Note Icon.png # Liquid Glass App Icon (1254×1254 RGBA)
├── package.json                  # NPM metadata & test script
└── README.md                     # Documentation
```

---

## 💡 Keyboard Shortcuts Cheatsheet

| Shortcut | Action |
| :--- | :--- |
| `Cmd / Ctrl + O` | Open local `.md` / `.markdown` / `.txt` file |
| `Cmd / Ctrl + Shift + O` | Toggle Document Outline (TOC) drawer |
| `Cmd / Ctrl + Shift + F` | Find in rendered preview (`Cmd+F` inside Reader Mode) |
| `Tab` | Indent line / selection by 2 spaces |
| `Shift + Tab` | Unindent line / selection by 2 spaces |
| `Cmd / Ctrl + K` | Open Floating Command Palette (Snippets, Clear Note, Section Jump) |
| `Cmd / Ctrl + S` | Save note immediately with toast confirmation |
| `Cmd / Ctrl + Enter` | Force refresh preview |
| `Cmd / Ctrl + E` | Toggle Reader Mode (hide/show input editor) |
| `Cmd / Ctrl + B` | Wrap selected text in `**bold**` |
| `Cmd / Ctrl + I` | Wrap selected text in `*italic*` |
| `Cmd / Ctrl + M` | Wrap selected text in `$math$` |
| `Alt + T` / `Cmd + Alt + T` | Download note as compilable Overleaf-grade LaTeX (`.tex`) |
| `Double Click` (in preview) | SyncTeX Jump: focuses and scrolls editor to matching element |
| `Esc` | Close diagram modal, Find bar, menus, and Command Palette |

---

## 📜 License

Distributed under the MIT License. See [`LICENSE`](LICENSE) for more information.
