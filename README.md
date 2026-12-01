<p align="center">
  <img src="Minimal%20Fraction%20Document%20Icon.png" width="96" height="96" alt="ClarityPad App Icon" />
</p>

# ClarityPad 🖋️📐

> **The Apple-grade, Folder-Organized Math & Markdown Notebook for AI Outputs & `.md` Files.**  
> Built with 2026 Liquid Glass UI, Anti-AI Slop design principles, folder-organized local storage, Mermaid diagram rendering, syntax highlighting, and comprehensive unit + headless Chromium E2E test suites. Instantly stores `.md` files and text notes in folders while converting messy AI formulas, bare LaTeX commands, and mangled tables into publication-quality documents.

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Design: Tahoe Liquid Glass](https://img.shields.io/badge/Design-Apple%20Notes%20Tahoe-blue.svg)](design.md)
[![Platforms: Web & macOS](https://img.shields.io/badge/Platforms-Web%20%2B%20macOS%2013--26-success.svg)](#choose-edition)
[![Zero Build Web](https://img.shields.io/badge/Web-Zero%20Build-success.svg)](#option-1-web)
[![Privacy First](https://img.shields.io/badge/Privacy-100%25%20Local-purple.svg)](#privacy)

---

## 💻 Choose Your Edition: Website vs Native macOS App {#choose-edition}

ClarityPad now ships two editions under the same repository with matching Apple Notes macOS 26 Tahoe design harmony, Adaptive Light & Dark **Minimal Fraction Document** icons, English / Türkçe / Deutsch localization, and Reader-First ergonomics:

| Feature | **Option 1 — Web App (`index.html`)** | **Option 2 — Native macOS App (`macos/`)** |
| :--- | :--- | :--- |
| **Runtime** | Any modern browser / GitHub Pages (Zero build) | Native SwiftUI + AppKit (macOS 13–26 Tahoe) |
| **3-Column Tahoe Chrome** | Edge-to-top `#1E1E20` / `#232326` / `#1E1E1E` (`#ECECEE` / `#F3F3F5` / `#FFFFFF` Light), `36px` glass pills, calm cerulean blue folders | `52pt` unified toolbar traffic lights, `36px` Liquid Glass controls, 3-stage sidebar (`Cmd+\`), calm cerulean blue folders |
| **Storage Engine** | Local IndexedDB (1,000+ notes) + File Handle in-place save-back + Local Folder / ZIP / Opt-in Drive backup | Zero-copy in-place `.md` file editing (edits save back directly to original files; Finder Spacebar Quick Look via `ClarityPadQuickLook.appex`) |
| **Math, Diagrams & Search** | MathJax + Mermaid v11 + highlight.js + Compact `Find in note…` + `Contents` drawer | Native Markdown/Math engine + KaTeX/MathJax + Mermaid + Compact `Find in note…` + `Contents` drawer |
| **View Modes & Navigation** | Reader-First + scroll-top reset, Single-click `Reader ↔ Split` (`Cmd+E`), smooth `Cmd+=`/`-`/`0` zoom, 3s header tooltips, trackpad swipe-to-delete | Reader-First + scroll-top reset, Single-click `Reader ↔ Split` (`Cmd+E`), smooth zoom, 3s tooltips, trackpad swipe-to-delete |
| **Localization & Theme** | English / Türkçe / Deutsch + Auto / Light / Dark + Light/Dark adaptive icons | English / Türkçe / Deutsch Settings switcher + System / Light / Dark + live Dock `ClarityBrandIcon` |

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
- 🧠 **Standard Markdown + Explicit LaTeX Math & Reasoning Cards**:
  - Faithfully renders `$...$`, `$$...$$`, `\(...\)`, and `\[...\]` formulas via MathJax SVG with Left or Centered display alignment.
  - **Multi-Line Matrix & Aligned Systems**: Supports `pmatrix`, `bmatrix`, `vmatrix`, `array`, `align`, `gather`, and `cases` inside math blocks cleanly.
  - **Zero-False-Positive Currency Isolation**: Keeps real-world prices (`$15.50 and $3.00`) untouched as plain prose while rendering mathematical variables accurately.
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
- 💾 **IndexedDB Storage for 1,000+ Large `.md` Files & Worker Bulk Import (`v6.2`)**:
  - **High-Capacity IndexedDB Storage**: Stores thousands of large (100 KB–5 MB) notes across 5 stores (`meta`, `notes`, `contents`, `handles`, `backupState`) with metadata-only startup (`~140 ms` with 1,000 notes), bounded LRU content cache, `navigator.storage.persist()` + live `navigator.storage.estimate()` display, verified crash-safe migration from `localStorage`, and graceful `localStorage` fallback.
  - **Non-Blocking Bulk & Folder Import**: Concurrency-limited file reader + inline Blob Web Worker metadata/hash computation, 50-note batched IndexedDB writes, floating Liquid Glass progress bar with **Cancel**, virtualized sidebar list for 1,000+ notes, and subfolder hierarchy preservation via **Import Folder** (`webkitdirectory`) or OS folder drag-and-drop.
  - **Incremental Block Renderer**: Top-level atomic block splitter + inline Web Worker (`marked@15.0.12` + AI math pipeline) + main-thread `DOMPurify` on dirty blocks only + `data-block-key` DOM reconciliation + `content-visibility: auto` + `IntersectionObserver` lazy MathJax/Mermaid/highlight.js with ordered `\newcommand` macro support and complete export/print materialization.
- 🛡️ **Local, iCloud Drive, ZIP & Opt-In Google Drive Backup (`v6.2`)**:
  - **Incremental Human-Readable Backups**: Writes `manifest.json`, point-in-time `snapshots/<timestamp>.json`, and readable `notes/<Folder>/<Title>.md` files (skipping unchanged SHA-256 notes), with configurable snapshot retention (default 10 recent + 7 daily + 4 weekly), periodic/tab-hide auto-backup, diff preview (**Merge** or **Replace**), mandatory automatic pre-restore safety backup, and optional **WebCrypto AES-256-GCM + PBKDF2** passphrase encryption (passphrase is never stored).
  - **Local Folder / iCloud Drive / ZIP**: Uses File System Access API (`showDirectoryPicker`) in Chrome/Edge/Arc with persisted folder handles, and pinned `fflate@0.8.2` ZIP archive export/restore in Safari, Firefox, and `file://`.
  - **100% Local by Default — Opt-In Cloud Backup**: Zero server calls and zero telemetry by default. Google Drive backup (Google Identity Services + Drive REST v3, `drive.file` scope only) stays **completely off** and loads zero Google scripts unless you explicitly configure a Client ID and sign in.

---

## 🚀 Quick Start

### Option 1 — Web App (GitHub Pages or Zero-Setup Local HTML) {#option-1-web}
Visit the hosted GitHub Pages deployment: **`https://akifulutas.github.io/claritypad`**

Or run locally with zero build tools or servers:
1. Clone this repository:
   ```bash
   git clone https://github.com/Akifulutas/claritypad.git
   cd claritypad
   ```
2. Double-click `index.html` to open it in any modern browser (Safari, Chrome, Arc, Firefox, Edge).

### Option 2 — Native macOS App (`macos/` — ClarityPad) {#option-2-macos}
ClarityPad for macOS lives under [`macos/QuickMD/QuickMD.xcodeproj`](macos/QuickMD/QuickMD.xcodeproj) (supporting macOS 13.0–26 Tahoe):
1. Open directly in Xcode:
   ```bash
   open macos/QuickMD/QuickMD.xcodeproj
   ```
2. Or build & run tests from the terminal:
   ```bash
   xcodebuild -project macos/QuickMD/QuickMD.xcodeproj -scheme QuickMD -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
   xcodebuild -project macos/QuickMD/QuickMD.xcodeproj -scheme QuickMD -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO test
   ```

*Attribution: The native macOS edition builds upon upstream [QuickMD (`b451c/quickmd`)](https://github.com/b451c/quickmd), distributed under the MIT License (`macos/LICENSE`).*

---

## 🔒 Privacy & Local-First Guarantee {#privacy}

ClarityPad is **100% local by default** — zero telemetry, zero analytics, and zero backend server calls. All folders, notes, and backups stay on your machine inside browser IndexedDB (or your chosen local folder / ZIP archive). Cloud backup via Google Drive is **strictly opt-in**: Google Identity Services is never loaded and no requests are sent to Google unless you configure `GOOGLE_DRIVE_CLIENT_ID` and explicitly click **Sign in with Google**.

---

## 🛡️ Yedekleme Nasıl Kurulur (Backup & Restore Setup)

Open **Settings (`⚙` / `Cmd / Ctrl + ,`) → Backup & Restore…** (or `Cmd / Ctrl + K` → **Backup & Restore**):

1. **Local Folder (Chrome / Edge / Arc)**:
   - Select **Local Folder → Choose Folder** and pick a backup directory.
   - Click **Backup Now** (or enable **Auto-backup** every 5/15/30 min). On the next browser session, click **Grant Permission** once to resume.
   - Your files are stored directly as readable `notes/<Folder>/<Title>.md` plus `manifest.json` and `snapshots/`.
2. **iCloud Drive (macOS)**:
   - **Chrome / Edge / Arc**: Select **iCloud Drive → Choose Folder** and pick (or create) a **subfolder** inside iCloud Drive (e.g., `iCloud Drive/ClarityPad Backups`). *Note: Chromium intentionally blocks selecting the root `iCloud Drive` directory directly (`kDontBlockChildren`), while subfolders inside it are allowed and synced automatically by macOS.*
   - **Safari / Firefox**: Select **ZIP Archive → Download ZIP**, save the `.zip` into `iCloud Drive/ClarityPad Backups`, and restore anytime via **Restore from ZIP**.
3. **Optional AES-GCM Encryption**:
   - Toggle **Encryption: AES-GCM On** and enter a passphrase before backing up. Notes are encrypted with **WebCrypto AES-256-GCM + PBKDF2-SHA256 (210,000 iterations)**. The passphrase is never saved anywhere.
4. **Opt-In Google Drive Setup (for GitHub Pages / HTTPS self-hosting)**:
   - By default `GOOGLE_DRIVE_CLIENT_ID` in `index.html` is empty and Google Drive is disabled.
   - To enable it for your deployment (e.g., `https://akifulutas.github.io`):
     1. Open [Google Cloud Console](https://console.cloud.google.com/) and create/select a project.
     2. Enable **Google Drive API** (*APIs & Services → Library → Google Drive API*).
     3. Configure **OAuth consent screen** (*External* or *Internal*) and add the non-sensitive scope: `https://www.googleapis.com/auth/drive.file`.
     4. Create credentials: **OAuth client ID → Web application**.
     5. Under **Authorized JavaScript origins**, add `https://akifulutas.github.io` (and `http://localhost` / `http://127.0.0.1` if testing locally).
     6. Copy the generated Client ID into `const GOOGLE_DRIVE_CLIENT_ID = "...";` in `index.html`.
   - Once configured, sign in from **Backup → Google Drive** to back up incrementally into a dedicated `ClarityPad Backups` folder (ClarityPad can only access files it creates itself). *Note: Google OAuth does not support `file://` URLs.*

---

## 🧪 Automated Test Suites

ClarityPad includes automated test suites covering both Web and Native macOS editions:

1. **Web Unit & Node `vm` Integration Suite (`tests/test_claritypad.js` — 25+ Suites, 157 Assertions)**:
   ```bash
   npm test
   ```
   Covers AI math repair, currency protection, SVG/XSS sanitization, CDN SRI pinning, IndexedDB 5-store schema & crash-safe migration, decoupled save & folder hierarchy import, atomic block splitting, incremental backup/retention/restore fidelity, mocked Google Drive flows, and 3-stage sidebar / Reader-First / zoom / Light+Dark icon / EN-TR-DE parity.

2. **Web Headless Chromium E2E Suite (`tests/e2e/run.mjs` — 114 Tests across Tiers 1–4)**:
   ```bash
   node tests/e2e/run.mjs --tier=all
   ```
   Exercises all features, boundary/security/XSS invariants, IndexedDB migration & fallback, virtualized sidebar, swipe-left Trash pill, compact Find capsule, Settings modal, incremental block DOM reconciliation & `\newcommand` macro ordering, encrypted ZIP backup/restore round-trip, and opt-in Google Drive zero-call verification.

3. **Native macOS XCTest Suite (`macos/` — 1,359 Tests)**:
   ```bash
   xcodebuild -project macos/QuickMD/QuickMD.xcodeproj -scheme QuickMD -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO test
   ```
   Covers Markdown parsing, `LibraryStore` launch persistence, zero-copy external `.md` linking, draft save prompts & 3-stage sidebar cycle, `ClarityL10n` (`EN/TR/DE`) localization, and native app components (including `ClarityPadQuickLook.appex` Finder Spacebar Quick Look).

4. **1,000-File Web Performance Benchmark (`tests/perf/run.mjs`)**:
   ```bash
   npm run perf
   # Compare MathJax SVG vs CHTML output:
   node tests/perf/run.mjs --math-output=chtml
   ```
   Generates a deterministic seeded corpus of 1,000 `.md` files (`~193 MB`, including canonical 1 MB / 3 MB / 5 MB notes) and measures bulk import, reload startup, 1 MB & 3 MB open/render latency, typing frame latency, long tasks, heap usage, and DOM node count.

---

## 📂 Project Structure

```
claritypad/
├── macos/                        # Native SwiftUI/AppKit macOS App (macOS 13–26 Tahoe)
│   ├── QuickMD/                  # Xcode project, sources, Finder Quick Look extension, ClarityBrandIcon & XCTests
│   ├── LICENSE                   # Upstream MIT License (QuickMD)
│   └── PRIVACY.md                # Native app privacy documentation
├── tests/
│   ├── e2e/                      # 114-test zero-dependency CDP Chromium E2E suite
│   │   ├── fixtures/             # Sample .md, .txt & invalid binary fixtures
│   │   ├── helpers/              # CDP driver & ClarityPadPage object
│   │   ├── tiers/                # Tier 1–4 E2E test definitions
│   │   └── run.mjs               # E2E CLI test runner
│   ├── perf/                     # 1,000-file seeded CDP performance benchmark
│   │   ├── corpus.mjs            # Deterministic 1000-file (~193 MB) generator
│   │   └── run.mjs               # Import/startup/render/typing perf runner
│   └── test_claritypad.js        # Automated Node vm test suite (157 assertions)
├── .gitignore                    # Git ignore configuration
├── design.md                     # Design system & v6.0 workspace specification
├── favicon.svg                   # Adaptive Light/Dark vector SVG fallback icon
├── index.html                    # Main single-file web application (Zero build)
├── LICENSE                       # MIT License
├── Minimal Fraction Document Icon.png   # ClarityPad App Icon — Light Mode (1254×1254 RGBA)
├── Dark Mode Fraction Document Icon.png # ClarityPad App Icon — Dark Mode (1254×1254 RGBA)
├── package.json                  # NPM metadata & test script
└── README.md                     # Documentation
```

---

## 💡 Keyboard Shortcuts Cheatsheet

| Shortcut | Action |
| :--- | :--- |
| `Cmd / Ctrl + \` | Cycle 3-Stage Sidebar (`Folders + Notes` → `Notes Only` → `Stage`) |
| `Cmd / Ctrl + ,` | Open Settings (Theme `Auto/Light/Dark`, Typography Zoom, Font, `EN/TR/DE`, Sync Scroll, Backup) |
| `Cmd / Ctrl + =` / `-` / `0` | Smoothly Zoom In / Zoom Out / Reset Typography Scale |
| `F2` | Rename focused folder or note inline |
| `Cmd / Ctrl + O` | Import local `.md` / `.markdown` / `.mkd` / `.txt` file(s) |
| `Cmd / Ctrl + Shift + O` | Toggle Document Contents Drawer |
| `Cmd / Ctrl + Shift + F` | Find in note (`Cmd+F` inside Reader Mode) |
| `Tab` | Indent line / selection by 2 spaces |
| `Shift + Tab` | Unindent line / selection by 2 spaces |
| `Cmd / Ctrl + K` | Open Floating Command Palette (Switch Notes/Folders, View Modes, Snippets, Headings) |
| `Cmd / Ctrl + S` | Save note immediately with toast confirmation |
| `Cmd / Ctrl + Enter` | Force refresh preview |
| `Cmd / Ctrl + E` | Toggle Reader / Split Mode (`Reader-First` on note switch) |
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
