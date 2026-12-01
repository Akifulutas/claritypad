# ClarityPad — Development, Architecture & Build Guide

Technical documentation, repository layout, test suites, macOS Xcode build instructions, and local-first storage / backup internals for both the **Web App** (`index.html`) and the **Native macOS App** (`macos/`).

Back to overview: [README.md](README.md)

---

## 💻 Editions Overview

ClarityPad ships two editions inside the same repository with matching Apple Notes macOS 26 Tahoe design harmony, Adaptive Light & Dark **Minimal Fraction Document** icons, English / Türkçe / Deutsch localization, and Reader-First ergonomics:

| Feature | **Web App (`index.html`)** | **Native macOS App (`macos/`)** |
| :--- | :--- | :--- |
| **Runtime** | Any modern browser / GitHub Pages (Zero build) | Native SwiftUI + AppKit (macOS 13–26 Tahoe) |
| **3-Column Tahoe Chrome** | Edge-to-top `#1E1E20` / `#232326` / `#1E1E1E` (`#ECECEE` / `#F3F3F5` / `#FFFFFF` Light), standalone `36px` glass pills, calm cerulean blue folders | `52pt` unified `.sharedBackgroundVisibility(.hidden)` toolbar, `36px` Liquid Glass controls, 3-stage sidebar (`Cmd+\`), calm cerulean blue folders |
| **Storage Engine** | Local IndexedDB (1,000+ notes) + `FileSystemFileHandle` in-place write-back + Local Folder / iCloud / ZIP / Opt-in Drive backup | Direct zero-copy filesystem library of real `.md` files & folders with security-scoped bookmarks & `NSSavePanel` draft destination prompt |
| **Math, Diagrams & Search** | MathJax + Mermaid v11 + highlight.js + Compact `Find in note…` + `Contents` drawer + 3s header tooltips | Native Markdown/Math engine + KaTeX/MathJax + Mermaid + Compact `Find in note…` + `Contents` drawer + 3s tooltips |
| **View Modes & Navigation** | Single-click `Reader ↔ Split` (`Cmd+E`), direct Split+focus on New Note, Reader-First + top scroll reset on saved notes, smooth `Cmd+=`/`-`/`0` zoom, move-only drag reorder (incl. `All Notes`), trackpad swipe-to-delete | Single-click `Reader ↔ Split` (`Cmd+E`), direct Split+focus on New Note, Reader-First + top scroll reset on saved notes, smooth zoom, `.move` drag reorder (incl. `All Notes`), trackpad swipe-to-delete |
| **Localization & Theme** | English / Türkçe / Deutsch + Auto / Light / Dark + Light/Dark adaptive icons | English / Türkçe / Deutsch Settings switcher + System / Light / Dark + live Dock `ClarityBrandIcon` + `ClarityPadQuickLook` Finder Spacebar Quick Look |

---

## 🚀 Local Setup & Build Instructions

### Option 1 — Web App (Zero-Build Local HTML or GitHub Pages)
Hosted deployment: **`https://akifulutas.github.io/claritypad`**

Run locally without build tools:
```bash
git clone https://github.com/Akifulutas/claritypad.git
cd claritypad
open index.html
```
*(Or open `index.html` directly in Safari, Chrome, Arc, Firefox, or Edge.)*

### Option 2 — Native macOS App (`macos/`) & Finder Quick Look Extension
The macOS project lives under [`macos/QuickMD/QuickMD.xcodeproj`](macos/QuickMD/QuickMD.xcodeproj) (deployment target: macOS 13.0–26 Tahoe, including `ClarityPadQuickLook.appex` for Finder Spacebar Markdown previews):

1. Open in Xcode:
   ```bash
   open macos/QuickMD/QuickMD.xcodeproj
   ```
2. Build & run tests from the terminal:
   ```bash
   xcodebuild -project macos/QuickMD/QuickMD.xcodeproj -scheme QuickMD -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
   xcodebuild -project macos/QuickMD/QuickMD.xcodeproj -scheme QuickMD -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO test
   ```

*Attribution: The native macOS edition builds upon upstream [QuickMD (`b451c/quickmd`)](https://github.com/b451c/quickmd), distributed under the MIT License ([`macos/LICENSE`](macos/LICENSE)). See [`macos/PRIVACY.md`](macos/PRIVACY.md) for macOS privacy details.*

---

## ⚙️ Architecture & Local-First Storage Internals

- **IndexedDB Storage & Worker Import (Web)**:
  - Stores thousands of large (100 KB–5 MB) notes across 5 stores (`meta`, `notes`, `contents`, `handles`, `backupState`) with metadata-only startup, bounded LRU content cache, `navigator.storage.persist()` + `navigator.storage.estimate()`, verified crash-safe migration from `localStorage`, and graceful `localStorage` fallback.
  - Deduplicates re-imported `.md` files by `(folderId, sourcePath / sourceFileName)` so re-importing updates and focuses the existing note without duplicates, supports `window.showOpenFilePicker` / drop `getAsFileSystemHandle()` + `window.showSaveFilePicker` draft save prompts, and persists `FileSystemFileHandle` for serialized in-place write-back.
  - Incremental block renderer splits top-level atomic blocks, parses off-thread via an inline Web Worker (`marked@15.0.12`), runs `DOMPurify` on dirty blocks only, reconciles `data-block-key` DOM nodes cleanly, and hydrates off-screen MathJax / Mermaid / `highlight.js` lazily via `IntersectionObserver`.
- **100% Local by Default — Zero Telemetry**:
  - Zero server calls and zero analytics by default. Cloud backup via Google Drive (`GOOGLE_DRIVE_CLIENT_ID` empty by default) stays completely disabled unless explicitly configured.

### Backup & Restore Setup (Web)
Open **Settings (`⚙` / `Cmd / Ctrl + ,`) → Backup & Restore…** (or `Cmd / Ctrl + K` → **Backup & Restore**):
1. **Local Folder (Chrome / Edge / Arc)**: Select **Local Folder → Choose Folder** to write incremental human-readable `notes/<Folder>/<Title>.md`, `manifest.json`, and retention-managed `snapshots/`.
2. **iCloud Drive (macOS)**: Pick a **subfolder** inside iCloud Drive in Chromium (`File System Access API`), or use **ZIP Archive → Download ZIP** (`fflate@0.8.2`) in Safari / Firefox / `file://`.
3. **Optional AES-GCM Encryption**: Toggle **Encryption: AES-GCM On** for WebCrypto **AES-256-GCM + PBKDF2-SHA256 (210,000 iterations)** backups (passphrase never stored).
4. **Opt-In Google Drive Setup (HTTPS / GitHub Pages)**: Enable Google Drive API in Google Cloud Console with `https://www.googleapis.com/auth/drive.file` scope, create a Web OAuth Client ID for your origin, and set `const GOOGLE_DRIVE_CLIENT_ID = "...";` inside `index.html`. *(Google OAuth does not support `file://` URLs.)*

---

## 🧪 Automated Test Suites

1. **Web Unit & Node `vm` Integration Suite (`tests/test_claritypad.js` — 157 Assertions)**:
   ```bash
   npm test
   ```
   Covers currency isolation, math parsing & SVG/XSS sanitization, CDN SRI pinning, IndexedDB 5-store schema & crash-safe migration, decoupled save & folder hierarchy import, deduplication & handle write-back, atomic block splitting, incremental backup/retention/restore fidelity, mocked Google Drive flows, and Tahoe parity contracts.

2. **Web Headless Chromium E2E Suite (`tests/e2e/run.mjs` — 114 Tests across Tiers 1–4)**:
   ```bash
   node tests/e2e/run.mjs --tier=all
   ```
   Covers end-to-end flows, boundary/security/XSS invariants, IndexedDB migration & fallback, virtualized sidebar, swipe-left Trash pill, compact Find capsule, Settings modal, incremental block DOM reconciliation, drag reordering in `All Notes` and folders, encrypted ZIP backup/restore round-trip, and opt-in Google Drive zero-call verification.

3. **Native macOS XCTest Suite (`macos/` — 1,360 Tests)**:
   ```bash
   xcodebuild -project macos/QuickMD/QuickMD.xcodeproj -scheme QuickMD -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO test
   ```
   Covers Markdown parsing, `LibraryStore` persistence, zero-copy external `.md` linking, draft save prompts, `All Notes` / folder relative drag-reorder, 3-stage sidebar cycle, `ClarityL10n` (`EN/TR/DE`), and native components (including `ClarityPadQuickLook.appex`).

4. **1,000-File Web Performance Benchmark (`tests/perf/run.mjs`)**:
   ```bash
   npm run perf
   # Compare MathJax SVG vs CHTML output:
   node tests/perf/run.mjs --math-output=chtml
   ```

---

## 📂 Project Structure

```
claritypad/
├── macos/                             # Native SwiftUI/AppKit macOS App (macOS 13–26 Tahoe)
│   ├── QuickMD/                       # Xcode project, sources, ClarityPadQuickLook, ClarityBrandIcon & XCTests
│   ├── LICENSE                        # Upstream MIT License (QuickMD)
│   └── PRIVACY.md                     # Native app privacy documentation
├── tests/
│   ├── e2e/                           # 114-test zero-dependency CDP Chromium E2E suite
│   │   ├── fixtures/                  # Sample .md, .txt & invalid binary fixtures
│   │   ├── helpers/                   # CDP driver & ClarityPadPage object
│   │   ├── tiers/                     # Tier 1–4 E2E test definitions
│   │   └── run.mjs                    # E2E CLI test runner
│   ├── perf/                          # 1,000-file seeded CDP performance benchmark
│   │   ├── corpus.mjs                 # Deterministic 1000-file (~193 MB) generator
│   │   └── run.mjs                    # Import/startup/render/typing perf runner
│   └── test_claritypad.js             # Automated Node vm test suite (157 assertions)
├── .gitignore                         # Git ignore configuration
├── design.md                          # Design system & workspace specification
├── DEVELOPMENT.md                     # Technical setup, architecture & test documentation
├── favicon.svg                        # Adaptive Light/Dark vector SVG fallback icon
├── index.html                         # Main single-file web application (Zero build)
├── LICENSE                            # MIT License
├── Minimal Fraction Document Icon.png # ClarityPad App Icon — Light Mode (1254×1254 RGBA)
├── Dark Mode Fraction Document Icon.png # ClarityPad App Icon — Dark Mode (1254×1254 RGBA)
├── package.json                       # NPM metadata & test script
└── README.md                          # Overview
```

---

## ⌨️ Keyboard Shortcuts

| Shortcut | Action |
| :--- | :--- |
| `Cmd / Ctrl + \` | Cycle 3-Stage Sidebar (`Folders + Notes` → `Notes Only` → `Stage`) |
| `Cmd / Ctrl + ,` | Open Settings (Theme `Auto/Light/Dark`, Typography Zoom, Font, `EN/TR/DE`, Sync Scroll, Backup) |
| `Cmd / Ctrl + =` / `-` / `0` | Smoothly Zoom In / Zoom Out / Reset Typography Scale |
| `F2` | Rename focused folder or note inline |
| `Cmd / Ctrl + O` | Import local `.md` / `.markdown` / `.mkd` / `.txt` file(s) |
| `Cmd / Ctrl + Shift + O` | Toggle Document Contents Drawer |
| `Cmd / Ctrl + Shift + F` | Find in note (`Cmd+F` inside Reader Mode) |
| `Tab` / `Shift + Tab` | Indent / Unindent line or selection by 2 spaces |
| `Cmd / Ctrl + K` | Open Floating Command Palette |
| `Cmd / Ctrl + S` | Save note immediately (or prompt save destination for unsaved drafts) |
| `Cmd / Ctrl + Enter` | Force refresh preview |
| `Cmd / Ctrl + E` | Toggle Reader ↔ Split Mode (`Reader-First` on saved note switch) |
| `Cmd / Ctrl + B` / `I` / `M` | Wrap selection in `**bold**`, `*italic*`, or `$math$` |
| `Cmd / Ctrl + Alt + T` | Download note as standalone LaTeX (`.tex`) |
| `Double Click` (preview) | SyncTeX Jump: focus and scroll editor to matching element |
| `Double Click` (sidebar item) | Start inline rename on folder or note |
| `Esc` | Close active overlay, modal, popover, Find bar, or cancel inline rename |

---

## 📜 License

Distributed under the [MIT License](LICENSE).
