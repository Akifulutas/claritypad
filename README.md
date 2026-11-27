<p align="center">
  <img src="Liquid%20Glass%20Math%20Note%20Icon.png" width="96" height="96" alt="ClarityPad App Icon" />
</p>

# ClarityPad 🖋️📐

> **The Apple-grade, Folder-Organized Math & Markdown Notebook for AI Outputs & `.md` Files.**  
> Built with 2026 Liquid Glass UI, Anti-AI Slop design principles, folder-organized local storage, Mermaid diagram rendering, syntax highlighting, and comprehensive unit + headless Chromium E2E test suites. Instantly stores `.md` files and text notes in folders while converting messy AI formulas, bare LaTeX commands, and mangled tables into publication-quality documents.

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Design: Liquid Glass](https://img.shields.io/badge/Design-Liquid%20Glass%20UI-blueviolet.svg)](design.md)
[![Zero Dependencies](https://img.shields.io/badge/Dependencies-Zero%20Build-success.svg)](#features)
[![Privacy First](https://img.shields.io/badge/Privacy-100%25%20Local-purple.svg)](#privacy)

---

## 🌟 The Core Mission & Problem ClarityPad Solves

When working with technical notes, `.md` textbooks, or mathematical derivations copied from modern Large Language Models (**ChatGPT**, **Claude**, **Gemini**, **DeepSeek**, etc.):

1. **Broken Delimiters & Bare LaTeX**: AI models frequently output bare LaTeX (`\frac{a}{b}`, `\alpha + \beta = \gamma`, `\operatorname{softmax}`) with **no delimiters at all**, or inconsistent `\[...\]` and `\(...\)` mixes.
2. **Notes App Incompatibility**: Pasting this into **Apple Notes**, **Notion**, **Obsidian**, or **Slack** results in raw, unreadable TeX junk, mangled brackets, and broken symbols.
3. **Mangled Tables**: Tables copied from AI responses often paste as tab-separated or space-aligned plain text rather than valid Markdown tables.
4. **Piecewise Cases & Derivations**: Multi-line equations and `\begin{cases}` environments collapse across lines or fail to align.
5. **Currency False Positives**: Text mentioning multiple prices (`$15.50 and $3.00`) gets corrupted into broken math mode.

**ClarityPad v6.0 combines a clean folder-organized Markdown & note workspace with a zero-touch AI formatting engine.** Store notes and imported `.md` files in folders, rename and reorganize them anytime, and read or export publication-grade output—100% locally in your browser.

---

## ✨ Key Features & 2026 Architectural Innovations

- 🗂️ **Apple Notes-Style Folder & Note Hierarchy (`v6.1`)**:
  - **Clean Initial Entry**: Opens directly into a calm, distraction-free empty state (`#workspaceEmptyState`) with **zero pre-loaded sample content** and immediate zero-modal **`Add content`** (Compose) and **`Import .md`** buttons.
  - **2-Column Collapsible Liquid Glass Library (`Cmd / Ctrl + \`)**: Side-by-side **Folders** rail (`All Notes` across every folder + individual user folders with `+ Folder` inline creation and live counts) and **Notes** rail (live search `#librarySearchInput`, Apple Notes cards with **first-line auto-title**, timestamp, **body snippet preview**, and folder badge).
  - **Zero-Prompt Direct Creation & First-Line Auto-Title**: Clicking **`Add content`** or **New Note** jumps straight into `#input` with zero modal interruption—the first non-empty line of your note automatically becomes its title (`extractTitleFromFirstLine`) and the following text populates its card snippet in real time. Manual rename locks your custom title (`titleManual: true`).
  - **Multi-File `.md` / `.txt` Import**: Click **`Import .md`** / **`Open .md`**, press **`Cmd / Ctrl + O`**, or drag-and-drop `.md`, `.markdown`, `.mkd`, or `.txt` files anywhere to store them cleanly into folders.
  - **Inline Rename & Drag-and-Drop Organization**: Rename folders and notes inline via row actions, **double-click**, or **`F2`** (`Enter` commits, `Esc` cancels). Reorder notes inside folders with **Move Up / Move Down** or drag-and-drop, and move notes across folders by dragging directly onto any folder row or using **`Move to folder…`** (including inline `+ New folder & move`).
  - **5-Second Undo & Local Storage Persistence**: Deleted notes and folders (along with their contents) can be restored within 5 seconds via `#undoToast`, while `clarityPadWorkspace` and `clarityPadNote_<id>` persist locally across reloads (with one-time non-destructive migration of non-empty legacy `clarityPadText`).
- 💎 **Liquid Glass UI**:
  - Ultra-thin material physics: `backdrop-filter: blur(28px) saturate(190%)` with 1px specular light border glow and Law 4 double-nesting prohibition compliance.
  - Strict $H/2$ capsule geometry (`border-radius: 9999px` on all buttons, toggles, and badges) with zero native `<select>` dropdowns.
  - macOS 13pt desktop typography standard for crisp, compact readability.
- 🧠 **Smart AI Math Auto-Detection & Matrix Recovery**:
  - Automatically wraps bare LaTeX commands (`\alpha`, `\frac`, `\sum`, `\int`, `\operatorname{Attention}`, etc.) in proper math blocks.
  - **Multi-Line Matrix & Aligned Systems**: Formats and preserves `pmatrix`, `bmatrix`, `vmatrix`, `array`, `align`, `gather`, and piecewise environments without corrupting rows into headings.
  - Balances norms `||x - y|| <= ||x|| + ||y||` into proper `\lVert` and `\rVert` notation.
  - Intelligently isolates currency amounts (`$15.50 and $3.00`) from math formulas.
  - Formats piecewise `\begin{cases}` into clean LaTeX arrays.
  - Translates unicode mathematical symbols (`→`, `←`, `≥`, `≤`, `≠`, `≈`, `∞`, `·`, `×`) into standard TeX.
- 💡 **Full `.md` Reader, Mermaid Diagrams & AI Reasoning Blocks**:
  - **Mermaid Diagram Engine (`v11`)**: Automatically renders `flowchart`, `classDiagram`, `stateDiagram-v2`, `sequenceDiagram`, and `erDiagram` blocks into Light/Dark-synchronized SVGs with Source/Diagram toggle, Copy, SVG Download, and Fullscreen Pan/Zoom Lightbox.
  - **GitHub-Compatible Anchor Links & Outline Drawer**: Unicode-accurate slugification (including Turkish & German characters) makes Markdown Table of Contents links work smoothly alongside a toggleable `H1`–`H4` Document Outline with live scroll-spy.
  - **Syntax Highlighting & Full Typography**: Highlights fenced code blocks via `highlight.js` and renders `H1`–`H6`, nested lists, task lists, YAML frontmatter cards, `<mark>`, `<kbd>`, `<u>`, images, and wide scrollable tables.
  - **In-Preview Search**: Search rendered previews cleanly with `Cmd + Shift + F` (live match counter + *"No results"* state).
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
  - One-click collapse of the editor (`Cmd / Ctrl + E`) for full-width reading (persisted per workspace).
- 🎯 **Overleaf-Grade Ergonomics (SyncTeX Jump, LaTeX Export & Command Palette)**:
  - **SyncTeX Double-Click to Jump**: Double-clicking any equation, diagram, heading, code block, or paragraph in the preview pane instantly scrolls the editor and places the caret directly on that exact line.
  - **Jump-to-Error**: Clicking the pulsating red status dot or `#mathErrorBtn` pill instantly focuses and highlights the broken formula in the editor.
  - **Standalone LaTeX (`.tex`) Export**: Exports publication-ready, compilable `.tex` files configured with standard `amsmath`, `amssymb`, `hyperref`, and `listings` packages.
  - **Command Palette (`Cmd / Ctrl + K`)**: Switch folders and notes even when the sidebar is collapsed, create a new folder, jump to document headings (`H1`–`H4`), insert math snippets, and trigger exports.
- 📤 **One-Click Exports**:
  - **Copy Cleaned Markdown**, **Download Markdown (`.md`)**, **Download LaTeX (`.tex`)**, **Copy Preview HTML**, **Download Standalone HTML**, and **Print / PDF** (hiding sidebar, header, and editor input cleanly).
- 🔒 **100% Private & Local**:
  - Zero server calls, zero telemetry. All folders, notes, and UI preferences stay locally in browser `localStorage` (`clarityPadWorkspace` + `clarityPadNote_<id>`).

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

## 🧪 Automated Test Suites

ClarityPad includes two complementary zero-dependency test suites:

1. **Unit & Node `vm` Integration Suite (`tests/test_claritypad.js` — 25 Suites, 120 Assertions)**:
   ```bash
   # Using npm
   npm test

   # Or directly with Node.js
   node tests/test_claritypad.js
   ```
   - **Suites 1–20 (91 assertions)**: Currency vs math, norm delimiters, code fences, multi-column tables, heading heuristics, LaTeX vocabulary, piecewise cases, comparison operators, unicode math, DOMPurify security, Liquid Glass tokens, `<think>` cards, SyncTeX, LaTeX export, GitHub Unicode slugs, Mermaid, Outline, Find, and scroll-sync stability.
   - **Suites 21–25 (29 assertions)**: Clean empty state & corrupt JSON recovery, folder CRUD & 5s Undo, `.md`/`.txt` multi-file import & binary rejection, legacy `clarityPadText` migration, Apple Notes unified chrome/direct compose/`All Notes` view/snippets/date grouping/topmost note boot recovery, inline rename & within/cross-folder organization, multi-VM `localStorage` reload persistence, sidebar/print CSS contracts, and formatting pipeline integration.

2. **Headless Chromium E2E Suite (`tests/e2e/run.mjs` — 101 Tests across Tiers 1–4)**:
   ```bash
   # Run all 101 E2E tests (requires local Chrome/Chromium or Playwright cache)
   node tests/e2e/run.mjs --tier=all

   # Or run individual tiers
   node tests/e2e/run.mjs --tier=1   # 42 isolated feature tests (F1–F8 + Apple Notes All Notes/Search)
   node tests/e2e/run.mjs --tier=2   # 41 boundary, security & error tests
   node tests/e2e/run.mjs --tier=3   # 12 cross-feature integration tests
   node tests/e2e/run.mjs --tier=4   # 6 end-to-end daily workflow scenarios
   ```

---

## 📂 Project Structure

```
claritypad/
├── tests/
│   ├── e2e/                      # 101-test zero-dependency CDP Chromium E2E suite
│   │   ├── fixtures/             # Sample .md, .txt & invalid binary fixtures
│   │   ├── helpers/              # CDP driver & ClarityPadPage object
│   │   ├── tiers/                # Tier 1–4 E2E test definitions
│   │   └── run.mjs               # E2E CLI test runner
│   └── test_claritypad.js        # Automated Node vm test suite (Suites 1–25)
├── .gitignore                    # Git ignore configuration
├── design.md                     # Design system & v6.0 workspace specification
├── favicon.svg                   # Apple-grade vector SVG fallback icon
├── index.html                    # Main single-file application (Zero build)
├── LICENSE                       # MIT License
├── Liquid Glass Math Note Icon.png # Liquid Glass App Icon (1254×1254 RGBA)
├── package.json                  # NPM metadata & test script
└── README.md                     # Documentation
```

---

## 💡 Keyboard Shortcuts Cheatsheet

| Shortcut | Action |
| :--- | :--- |
| `Cmd / Ctrl + \` | Toggle Library Sidebar |
| `F2` | Rename focused folder or note inline |
| `Cmd / Ctrl + O` | Import local `.md` / `.markdown` / `.mkd` / `.txt` file(s) |
| `Cmd / Ctrl + Shift + O` | Toggle Document Outline (TOC) drawer |
| `Cmd / Ctrl + Shift + F` | Find in rendered preview (`Cmd+F` inside Reader Mode) |
| `Tab` | Indent line / selection by 2 spaces |
| `Shift + Tab` | Unindent line / selection by 2 spaces |
| `Cmd / Ctrl + K` | Open Floating Command Palette (Switch Notes/Folders, New Folder, Snippets, Headings) |
| `Cmd / Ctrl + S` | Save note immediately with toast confirmation |
| `Cmd / Ctrl + Enter` | Force refresh preview |
| `Cmd / Ctrl + E` | Toggle Reader Mode (hide/show input editor) |
| `Cmd / Ctrl + B` | Wrap selected text in `**bold**` |
| `Cmd / Ctrl + I` | Wrap selected text in `*italic*` |
| `Cmd / Ctrl + M` | Wrap selected text in `$math$` |
| `Alt + T` / `Cmd + Alt + T` | Download note as compilable Overleaf-grade LaTeX (`.tex`) |
| `Double Click` (in preview) | SyncTeX Jump: focuses and scrolls editor to matching element |
| `Double Click` (sidebar item) | Start inline rename on folder or note |
| `Esc` | Close active overlay, modal, popover, menu, Find bar, or cancel inline rename |

---

## 📜 License

Distributed under the MIT License. See [`LICENSE`](LICENSE) for more information.
