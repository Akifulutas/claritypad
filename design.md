# ClarityPad Design System Specification (design.md)
*Version: 6.0 (2026.2) — Liquid Glass UI, Anti-AI Slop Foundations & Folder-Organized Notebook Architecture*

---

## 1. Philosophy and Anti-AI Slop Design Laws

Default outputs from modern Large Language Models (ChatGPT, Claude, Gemini, DeepSeek, etc.) routinely assign equal visual weight to every element, mangle formulas, shatter markdown tables, and avoid visual hierarchy ("AI slop").

ClarityPad transforms these raw, disjointed technical outputs into a **publication-grade, human-crafted notebook** based on four foundational laws:

1. **Action-Oriented Information Architecture**:
   - Rather than passive statistics ("Total 31 items"), provide state-driven feedback addressing the user's immediate job-to-be-done:
     *"14 Formulas Compiled, 0 Syntax Errors, 2 Tables Formatted • Clean Markdown Ready to Copy"*.
2. **Zero-Touch AI Preprocessing**:
   - The instant raw text is pasted—without requiring extra clicks, prompts, or configuration toggles—bare LaTeX commands (`\alpha`, `\frac`, `\sum`), norms (`||x||`), piecewise environments (`\begin{cases}`), and currency amounts (`$15.50`) are automatically parsed and repaired.
3. **Consistency and Singular Behavior Rule**:
   - Singular, unambiguous action nomenclature across the entire application: `"Format"`, `"Copy"`, `"Download"`, `"Reader Mode"`, and for workspace library operations: `"Add content"`, `"New Folder"`, `"New Note"`, `"Import .md"`, `"Rename"`, `"Move to folder…"`, and `"Delete"`. Never alternate between disjointed synonyms for identical actions.
4. **The Double-Nesting Prohibition**:
   - Only 4 atomic building blocks: **Card**, **Text / Link**, **Visual / Media**, and **Input**.
   - A bordered card nested inside another bordered card ("padding on top of padding") is strictly forbidden. Visual grouping is achieved strictly through deliberate whitespace and subtle 1px specular dividers.

---

## 2. Liquid Glass UI & Material Physics Rules

Inspired by Apple macOS Sequoia and visionOS, the Liquid Glass design system is governed by three mathematical and optical rules:

### Rule 1: $H / 2$ Capsule Geometry
All interactive buttons, status badges, and filter capsules have a corner radius ($r$) exactly equal to half their height:
$$r = \frac{h}{2}$$
- `h = 28px` $\rightarrow$ `border-radius: 14px`
- `h = 36px` $\rightarrow$ `border-radius: 18px`
- `h = 44px` $\rightarrow$ `border-radius: 22px`
- Panels & App Windows: Fixed `20px` or `24px` continuous curvature (squircle).

### Rule 2: Refraction, Frost, and Specular Border Glow
- **Ultra-Thin Material Physics**:
  ```css
  background: rgba(255, 255, 255, 0.74); /* Light */
  background: rgba(22, 22, 26, 0.72);    /* Dark */
  backdrop-filter: blur(28px) saturate(190%);
  -webkit-backdrop-filter: blur(28px) saturate(190%);
  ```
- **1px Specular Border Glow**:
  Simulates physical light refracting across the top and left bevel of glass panels:
  ```css
  border: 1px solid var(--glass-border);
  box-shadow:
    inset 0 1px 1px 0 var(--glass-border-specular),
    var(--shadow-ambient);
  ```

### Rule 3: Dynamic Expanding Containers (Hug Contents & Spring Physics)
```css
transition: all 0.32s cubic-bezier(0.16, 1, 0.3, 1);
```

---

## 3. Color Palette & Design Tokens

```css
:root {
  --bg-canvas: #f4f5f8;
  --glass-surface: rgba(255, 255, 255, 0.78);
  --glass-surface-raised: rgba(255, 255, 255, 0.92);
  --glass-panel: rgba(255, 255, 255, 0.64);
  --glass-input: rgba(255, 255, 255, 0.98);

  --glass-border: rgba(0, 0, 0, 0.08);
  --glass-border-specular: rgba(255, 255, 255, 0.85);
  --glass-border-strong: rgba(0, 0, 0, 0.16);

  --text-primary: #121214;
  --text-secondary: #52525b;
  --text-tertiary: #66666e;

  --accent: #0066cc;
  --accent-hover: #004e9e;
  --accent-text: #004c9e;
  --accent-surface: rgba(0, 102, 204, 0.12);
  --accent-border: rgba(0, 102, 204, 0.34);
  --accent-gradient: linear-gradient(90deg, #0058b8 0%, #1e78ff 100%);

  --status-success: #16a34a;
  --status-success-ink: #15803d;
  --status-success-bg: rgba(22, 163, 74, 0.12);
  --status-warning: #d97706;
  --status-warning-ink: #9a3412;
  --status-warning-bg: rgba(217, 119, 6, 0.12);
  --status-error: #dc2626;
  --status-error-ink: #b91c1c;
  --status-error-bg: rgba(220, 38, 38, 0.12);

  --shadow-ambient: 0 12px 36px -6px rgba(0, 0, 0, 0.07);
  --shadow-floating: 0 20px 52px -10px rgba(0, 0, 0, 0.14);
}

.dark {
  --bg-canvas: #09090b;
  --glass-surface: rgba(22, 22, 26, 0.78);
  --glass-surface-raised: rgba(30, 30, 36, 0.90);
  --glass-panel: rgba(18, 18, 22, 0.66);
  --glass-input: rgba(16, 16, 18, 0.98);

  --glass-border: rgba(255, 255, 255, 0.11);
  --glass-border-specular: rgba(255, 255, 255, 0.20);
  --glass-border-strong: rgba(255, 255, 255, 0.24);

  --text-primary: #f5f5f7;
  --text-secondary: #a1a1aa;
  --text-tertiary: #9898a1;

  --accent: #2f8cff;
  --accent-hover: #5aa6ff;
  --accent-text: #85c2ff;
  --accent-surface: rgba(47, 140, 255, 0.20);
  --accent-border: rgba(90, 166, 255, 0.44);

  --shadow-ambient: 0 14px 40px -6px rgba(0, 0, 0, 0.45);
  --shadow-floating: 0 24px 60px -10px rgba(0, 0, 0, 0.65);
}
```

---

## 4. Typography Scale (macOS 13pt Desktop Standard)

- **Base UI (Body)**: **13pt (13px)** / line-height: 1.55 / weight: 450
- **Editor Text**: 14px / line-height: 1.65 / `ui-monospace`
- **Rendered Reading**: 16px / line-height: 1.70
- **Headers**:
  - `Hero Display`: 40px / line-height: 1.15 / tracking: -0.035em / weight: 800
  - `Preview H1`: 30px / line-height: 1.20 / weight: 750
  - `Preview H2`: 22px / line-height: 1.25 / weight: 700
  - `Preview H3`: 17px / line-height: 1.35 / weight: 650

---

## 5. The 8-State Matrix — Tailored for AI Outputs

| State | Design & Behavioral Rule | ClarityPad AI Notebook Implementation |
| :--- | :--- | :--- |
| **1. Empty** | Minimalist zero-sample-content greeting and immediate onboarding CTA. | Fresh state renders `#workspaceEmptyState` with zero pre-loaded sample content, `#emptyAddContentBtn` (`Add content`), and `.md` drop hint; empty folders show `#folderEmptyState` with `#folderAddContentBtn` (`Add content`). |
| **2. Loading** | Real-time live compilation & save state. | Debounced amber status dot indicator (`saving` / `rendering`). |
| **3. Success** | Emerald status badge and formula counter. | `● All Formulas Compiled Cleanly (14 Formulas)` |
| **4. Error** | Actionable LaTeX syntax error badge and hints. | Pulsing error dot + clickable `#mathErrorBtn` pill (`2 syntax errors`) jumping straight to the broken formula. |
| **5. No Results** | Search / filter empty state. | Live in-preview Find Bar (`Cmd+Shift+F`) showing *"No results"* badge when no match exists in document. |
| **6. Disabled** | Micro-hint when editing is locked. | Read-only lock indicator when full-width Reader Mode is engaged. |
| **7. Confirmation** | 5-second non-blocking Undo window for destructive actions. | **5-Second "Undo (5s)"** floating toast (`#undoToast`) for `clearNote`, `deleteNote`, and `deleteFolder` (restoring deleted folder, notes, order, and raw contents). |
| **8. Recovery** | Resilient session recovery across disruptions. | Automatic instant restoration of `clarityPadWorkspace` + `clarityPadNote_<id>` across reloads, plus one-time non-destructive migration from legacy `clarityPadText` when non-empty. |

---

## 6. AI Reasoning, Admonitions & Math Interaction Components

### 6.1 AI Chain of Thought (`.think-card`)
- Used for raw `<think>...</think>` reasoning outputs (DeepSeek-R1, OpenAI o1, Claude 3.7 Sonnet).
- Optical token: neutral frosted glass surface (`--glass-panel`) with `1px solid var(--glass-border-strong)`, avoiding generic purple AI gradients.
- Collapsible interactive `<details open>` with `<summary class="think-summary">` header, monochrome vector icon, and restrained capsule badge.
- Inner text italicized with 1.65 line-height and math delimiters preserved.

### 6.2 GitHub / AI Admonitions (`.callout`)
- Parses `> [!NOTE]`, `> [!TIP]`, `> [!IMPORTANT]`, `> [!WARNING]`, and `> [!CAUTION]`.
- Full semantic border and subtle surface tint (`--callout-border`) with uniform `1.75`-stroke monochrome SVG icons.
- Avoids double-nesting by styling markdown `blockquote` elements directly into Liquid Glass cards.

### 6.3 Formula Copy & Math Actions (`.math-copy-btn`)
- Every `.math-display` element stores the unparsed, pristine LaTeX equation in `data-tex`.
- On cursor hover, a smooth $H/2$ capsule button floats at the top-right corner (`opacity: 1`, `z-index: 5`), providing 1-click clipboard copy of raw LaTeX.

---

## 7. Overleaf-Grade Ergonomics (Zero-Clutter Interaction Design)

### 7.1 SyncTeX Double-Click Jump
- Double-clicking any compiled element (math display, equation, heading, code block, or blockquote) in the preview pane instantly computes the corresponding markdown location, moves the textarea cursor, and smoothly scrolls the editor to that exact line.
- Avoids UI buttons entirely, relying on native gesture interaction.

### 7.2 Jump-to-Error Telemetry & Navigation
- When a MathJax syntax error occurs, the preview status dot (`#mathStatusDot`) enters an error state with a gentle pulsing ambient shadow (`animation: pulse-dot 1.8s infinite`).
- Clicking the status dot or clicking directly on any inline `mjx-merror` element focuses and highlights the exact broken formula inside the textarea with an actionable toast alert.

### 7.3 Standalone Compilable LaTeX (`.tex`) Export
- Exports publication-grade, self-contained `.tex` files with standard preamble packages (`amsmath`, `amssymb`, `mathtools`, `bm`, `booktabs`, `hyperref`, `listings`).
- Directly openable and compilable in Overleaf, TeX Live, and MacTeX.

### 7.4 In-Palette Math Templates & Dynamic Outline
- Quick mathematical snippets ($2\times2$ matrix, $3\times3$ matrix, piecewise cases, and aligned systems) are accessible via `Cmd + K`, keeping the main editing interface 100% clean.
- The Command Palette dynamically indexes all `#`, `##`, `###` headings from the current document, enabling instant fuzzy search and zero-click section jumping.

---

## 8. ClarityPad v6.0 Folder-Organized Workspace & UX Architecture

### 8.1 Product Architecture & Module Boundaries
- **100% Client-Side, Serverless Single-File Static Site**: All HTML, Liquid Glass CSS, and runtime JavaScript reside inside `index.html` with zero backend, zero build pipeline, and full compatibility across both HTTP(S) hosting and direct `file://` browser launch.
- **Zero OSS Code Copying**: All folder/note persistence, onboarding modals, inline rename, drag-and-drop ordering, and cross-folder organization interactions are authored cleanly from scratch.
- **Six Decoupled Subsystems Inside `index.html`** (with all runtime JS hosted inside the final `<script>` tag for Node `vm` testability):
  1. **Workspace Data & Persistence Engine**: Normalized `clarityPadWorkspace` v1 JSON index, per-note `clarityPadNote_<id>` raw UTF-8 storage, VM-safe ID generation (`generateId`), schema normalization/orphan repair, quota protection, legacy `clarityPadText` migration/sync, and 5-second Undo snapshots.
  2. **Clean Empty-State & Direct Instant Onboarding**: Zero-sample-content `#workspaceEmptyState` and `#folderEmptyState` with zero-modal instant Compose (`createNewNoteDirectly`) and direct `.md`/`.txt` import (`triggerDirectFileImport`).
  3. **Apple Notes-Inspired 2-Column Library Rail & Organization UI**: Collapsible `#librarySidebar` pairing a left Folders column (`All Notes` + user folders, counts, drag-drop targets, inline rename) with a right Notes column (header Compose & Import buttons, live search `#librarySearchInput`, date-grouped `All Notes` cards or ordered folder note cards showing live first-line title, timestamp, body snippet, and folder pill).
  4. **Preprocessing & Formatting Pipeline**: `protectMathFragments` $\rightarrow$ `preprocessCore` $\rightarrow$ `prepareDocument` $\rightarrow$ `marked.parse` $\rightarrow$ `restoreMathHtml` $\rightarrow$ `DOMPurify.sanitize`.
  5. **Preview Post-Processing & Note-Switch Lifecycle**: `enhancePreview`, `renderMermaidDiagrams`, `MathJax.typesetPromise` with `renderSequence` stale-render guard, `assignHeadingAnchorsAndOutline`, `runFindInPreview`, pre-switch debounce save flush, and scroll reset under `suppressScrollSync`.
  6. **File Ingestion, Export & Command Palette Integration**: Multi-file `.md`/`.markdown`/`.mkd`/`.txt` import into folders, active note title synchronization (`#activeFilePill`, `document.title`, `getExportBaseName()`), and `Cmd+K` workspace commands.

### 8.2 Data Model & `localStorage` Schema
- **Hierarchy Model**: Single-level `folders[]` containing ordered `notes[]` (`folderId` foreign key and contiguous `0..N-1` `order`). Choosing a single-level folder hierarchy avoids nested-card clutter in compliance with **Law 4 (The Double-Nesting Prohibition)** while keeping `parentId: null` reserved on folder records for future extensibility.
- **Index Key (`clarityPadWorkspace`, Version `1`)**:
  ```json
  {
    "version": 1,
    "activeFolderId": "fld_...",
    "activeNoteId": "nte_...",
    "ui": {
      "sidebarOpen": true,
      "mathAlignMode": "left",
      "strictMarkdownMode": false
    },
    "folders": [
      {
        "id": "fld_...",
        "name": "Notes",
        "order": 0,
        "parentId": null,
        "createdAt": 1700000000000,
        "updatedAt": 1700000000000
      }
    ],
    "notes": [
      {
        "id": "nte_...",
        "folderId": "fld_...",
        "title": "lecture1.md",
        "kind": "markdown-file",
        "sourceFileName": "lecture1.md",
        "order": 0,
        "createdAt": 1700000000000,
        "updatedAt": 1700000000000
      }
    ]
  }
  ```
- **Raw Content Keys (`clarityPadNote_<id>`)**: Each note's Markdown/text payload is stored directly as a raw UTF-8 string under `clarityPadNote_<id>`, avoiding JSON double-escaping of LaTeX backslashes, minimizing serialization overhead on $O(1)$ autosave, and allowing selective cleanup on note/folder deletion.
- **Legacy `clarityPadText` Migration & Zero-Sample Fresh Load**:
  - On startup when `clarityPadWorkspace` is absent or unparseable, ClarityPad inspects `safeGetStorage("clarityPadText")`:
    - If non-empty (`trim().length > 0`), it performs a one-time non-destructive migration into 1 folder (`"General"`) and 1 note (`kind: "text-note"`, title extracted from the first Markdown `# Heading` or `"Recovered Note"`).
    - If null, empty, or whitespace-only, ClarityPad initializes `{ version: 1, activeFolderId: null, activeNoteId: null, ui: { sidebarOpen: true, mathAlignMode: "left", strictMarkdownMode: false }, folders: [], notes: [] }` with **zero pre-loaded sample content** and **zero default folders**.
  - `clarityPadText` is mirrored best-effort with the active note's content on save, switch, and delete so legacy contracts remain satisfied without resurrecting deleted notes on subsequent reloads.
- **Schema Normalization & Quota Safety**:
  - `normalizeWorkspaceState` deduplicates IDs, enforces `parentId: null`, repairs orphaned notes (synthesizing `"General"` only when orphaned notes exist without folders), maintains contiguous `0..N-1` `order` per folder and across folders, and reconciles `activeFolderId`/`activeNoteId`.
  - `QuotaExceededError` on primary `clarityPadWorkspace` or `clarityPadNote_<id>` writes triggers a single non-blocking quota warning toast (`notifyStorageQuotaOnce`), while secondary `clarityPadText` mirror quota errors fail gracefully by removing the mirror rather than failing primary note storage.

### 8.3 Clean Empty-State & Content Onboarding Flow (R3)
1. **Minimal Initial Entry (`folders.length === 0 && notes.length === 0`)**:
   - `#librarySidebar`, `#wrap`, `#newFolderBtn`, `#libraryToggleBtn`, and `.chrome-notes-slot` remain hidden.
   - `#workspaceEmptyState` presents an ultra-minimal icon + `"ClarityPad"` title + immediate primary $H/2$ capsule CTAs **`Add content`** (`#emptyAddContentBtn`) and **`Import .md`** (`#emptyImportBtn`) with **zero pre-loaded sample note** and zero subtitle/shortcut banner clutter.
2. **Zero-Modal Compose & Direct `.md` Import (Apple Notes Pattern)**:
   - Triggered directly by `#emptyAddContentBtn` or `#headerAddContentBtn` (plus `#emptyImportBtn`, `#headerImportBtn`). Built purely with Liquid Glass panels and $H/2$ capsule controls (**zero native `<select>` elements** and zero blocking modal dialogs).
   - **Folder Target**: Targets the active folder (`Notes` created automatically on first note if no folder exists yet, or when currently viewing `All Notes`).
   - **Path A — Direct New Text Note (`createNewNoteDirectly`)**: Clicking Compose/`Add content` immediately creates a blank note (`kind: "text-note"`, `titleManual: false`, fallback display `"New Note"`), opens the unified two-column workspace sidebar + editor/preview, and focuses `#input`. As the user types or pastes, `extractTitleFromFirstLine()` dynamically assigns the first non-empty line as the note's title in real time while `extractSnippetFromContent()` renders line 2+ in the sidebar note card.
   - **Path B — Direct Import `.md` File(s) (`triggerDirectFileImport`)**: Import buttons, `Cmd+O`, and OS drag-and-drop (`#dropOverlay`) open/accept `.md,.markdown,.mkd,.txt` directly into the active/target folder (`kind: "markdown-file"`, `title: file.name`, `sourceFileName: file.name`, `titleManual: true`), selecting the last imported file and rendering it immediately.
3. **Auto-Open Topmost Note & Empty Folder Recovery**:
   - On launch (`loadWorkspace`), whenever stored notes exist (`notes.length > 0`), ClarityPad automatically opens directly into the active/topmost note (`activeNoteId` recovered cleanly even if the prior folder was empty).
   - When explicitly selecting an empty folder during a session, `#folderEmptyState` displays only quiet centered empty-folder text (`"No notes yet"` / `"No notes in <Folder>"`) with zero redundant stage buttons since `#headerAddContentBtn` & `#headerImportBtn` target the active folder directly.
4. **Protected Default Folder & Minimum-Folder Invariant**:
   - Once inside the workspace (`folders.length >= 1`), the default `"Notes"` folder and any sole remaining folder (`folders.length <= 1`) are protected (`canDeleteFolder`) so the workspace never collapses back to zero folders (`deleteFolder` rejects and the Delete icon is hidden on protected rows). Custom folders delete cleanly with 5-second `#undoToast` recovery.

### 8.4 Unified Apple Notes Chrome, Sidebar & Organization Interactions (R2)
- **Unified Seamless Window Chrome (`#appHeader`)**:
  - Top bar aligns column-for-column with `#librarySidebar` when open: **Folders slot** (`#newFolderBtn` folder-plus icon + `#libraryToggleBtn` sidebar toggle icon side-by-side right over `.sidebar-folders-pane`), **Notes slot** (`#sidebarNotesHeading` + `#noteCountLabel`, zero duplicate compose/import buttons), and **Workspace toolbar** (`#headerAddContentBtn`, `#headerImportBtn`, `#syncScroll`, `#moreButton`).
  - Toggled via `#libraryToggleBtn` or `Cmd/Ctrl+\`, persisting `ui.sidebarOpen` and `ui.sidebarView` (`"all" | "folder"`) in `clarityPadWorkspace`.
  - Viewports `<=820px` convert `#librarySidebar` into a frosted overlay drawer; `@media print` hides `#librarySidebar` and `#appHeader` completely.
  - Editor & preview panes render cleanly with **zero bottom telemetry/stats footers**; preview header replaces verbose `"Find"` text with a compact circular magnifying glass icon (`#findToggleBtn`), and Reader Mode places `#showEditorButton` cleanly inline inside Preview's `.pane-title-left`.
  - Compact `#moreMenu` groups `.md`/`.tex`/`.html`/`PDF` export pills, `Copy MD`/`Copy HTML`, `Theme`, `Sync Scroll`, `Storage`, `Backup`, `Import Folder`, and `Clear Note` (without parser/alignment or duplicate Reader Mode toggle clutter).
- **Folder Operations**:
  - `+ Folder` (`#newFolderBtn`) creates a folder (`createFolder`), `#folderList` displays folders with note counts, inline rename (`renameFolder`), and delete with 5s Undo (`deleteFolder`). Clicking a folder invokes `selectFolder(folderId)`.
- **Inline Rename (`renameFolder`, `renameNote`)**:
  - Activated via row action button, `F2`, or double-click on the folder/note label. Commits on `Enter` or `blur` (rejecting blank/whitespace names) and cancels on `Escape`. Renaming a note manually marks `titleManual: true` so subsequent content edits never overwrite the custom title, and immediately syncs `#activeFilePill`, `document.title`, and `getExportBaseName()`.
- **Within-Folder Reordering (`reorderNoteInFolder`)**:
  - Supports explicit Move Up / Move Down buttons (keyboard-accessible) and HTML5 drag-and-drop within `#noteList` using custom MIME type `"application/x-claritypad-note"` (never `"Files"`, ensuring internal drags never trigger the OS file `#dropOverlay`).
- **Cross-Folder Organization (`moveNoteToFolder`)**:
  - Supports `"Move to folder…"` via a Liquid Glass `#moveNotePopover` (zero `<select>`, listing destination folders and quick `"+ New folder & move"`) as well as dragging a note row onto any folder row in `#folderList`. Both source and destination folders normalize contiguous `0..N-1` `order`.

### 8.5 Formatting Integration & Note-Switch Lifecycle (R4)
Every folder/note switch (`selectNote`, `selectFolder`, `createNote` with `select: true`, `deleteNote`, `deleteFolder`) executes a deterministic pipeline to guarantee zero data loss and clean rendering:
1. **`flushActiveNoteSave()`**: Cancels any pending `#input` debounce timer (`window.__inputTimer`), clears `#saveDot` `"saving"`, and persists `#input.value` immediately to the outgoing note's `clarityPadNote_<id>` key.
2. **Search & Scroll Reset**: Clears active Find highlights (`clearFindMarks()`), resets `input.scrollTop`, `previewShell.scrollTop`, and `pendingRenderScrollTop` to `0` under `suppressScrollSync("both", 300)` so outgoing scroll offsets never bleed into the incoming note.
3. **Content Load & Metadata Sync**: Loads `getNoteContent(noteId)` into `#input.value`, updates `#activeFilePill`, `document.title`, and `getExportBaseName()` via `setActiveFileName(note.title)`, mirrors `clarityPadText`, and updates `#librarySidebar` selection.
4. **Full Formatting Render (`renderPreview()`)**: Executes `protectMathFragments` $\rightarrow$ `preprocessCore` $\rightarrow$ `prepareDocument` (including YAML frontmatter, `<think>` cards, callouts, and smart AI math repair unless `strictMarkdownMode` is active) $\rightarrow$ `marked.parse` (GFM) $\rightarrow$ `restoreMathHtml` $\rightarrow$ `DOMPurify.sanitize` $\rightarrow$ `enhancePreview` (highlight.js code cards, formula copy buttons, anchors) $\rightarrow$ `renderMermaidDiagrams` (with post-render `sanitizeRenderedSvgContainer` defense against SVG/`foreignObject` DOM clobbering) & `MathJax.typesetPromise` guarded by `renderSequence` to discard stale async renders $\rightarrow$ `assignHeadingAnchorsAndOutline` & `runFindInPreview`.
5. **Command Palette (`Cmd+K`)**: Extends palette actions with library navigation and creation commands (`Quick New Note`, `New Folder`, `Add Content`, `Import .md`, `Toggle Library Sidebar`, and note switching) alongside existing math snippets, outline headings, and `.md`/`.tex`/HTML exports.

### 8.6 Compatibility & DOM Contracts
- **Preserved v5.5 Contracts**: All existing DOM IDs (`#wrap`, `#input`, `#preview`, `#previewShell`, `#syncScroll`, `#moreMenu`, `#moreButton`, `#outlineDrawer`, `#findBar`, `#cmdInput`, `#mathErrorBtn`, `#mathStatusDot`, `#dropOverlay`, `#undoToast`, `#activeFilePill`, `#mdModeBtn`, `#mathAlignBtn`), `.preview-shell` CSS properties (`overflow-anchor: none`, no `scroll-behavior: smooth`), Liquid Glass tokens, and `clarityPadText` compatibility are preserved intact.
- **Stable v6.1 DOM IDs**:
  - Empty states: `#workspaceEmptyState`, `#emptyAddContentBtn`, `#emptyImportBtn`, `#folderEmptyState`, `#folderEmptyStateTitle`
  - Unified Apple Notes top chrome & sidebar: `#appHeader`, `#chromeFoldersSlot`, `#chromeNotesSlot`, `#librarySidebar`, `#libraryToggleBtn`, `#newFolderBtn`, `#allNotesBtn`, `#folderList`, `#librarySearchInput`, `#librarySearchClearBtn`, `#noteList`, `#sidebarNotesHeading`, `#noteCountLabel`
  - Toolbar, preview & move UI: `#headerAddContentBtn`, `#headerImportBtn`, `#findToggleBtn`, `#showEditorButton`, `#moveNotePopover` (zero `#addContentModal`, zero `#sidebarAddContentBtn`/`#sidebarImportBtn` duplicates, zero pane `.hint` footers, zero `<select>`)
- **Hard UI & Token Prohibitions**: Zero native `<select>` elements anywhere in `index.html`; zero AI-slop purple gradients (`#af52de`, `#9333ea`) or undersized `10.5px` text; all runtime JS kept inside the single final `<script>` block with full Node `vm` guard safety.

---

## 9. ClarityPad v6.2 High-Scale Performance, IndexedDB & Backup Architecture

### 9.1 IndexedDB Storage Engine (`claritypad_db` v1)
To support **1,000+ large (100 KB–5 MB) `.md` files** without hitting `localStorage`'s ~5–10 MB synchronous ceiling, ClarityPad uses a zero-dependency Promise-based IndexedDB wrapper with 5 object stores:
- `meta` (`keyPath: "key"`): Workspace state (`"workspace"` — `folders`, `activeFolderId`, `activeNoteId`, `ui`) and migration state (`"migration"`).
- `notes` (`keyPath: "id"`, indexes `folderId`, `updatedAt`): Lightweight note metadata (`id, folderId, title, titleManual, kind, sourceFileName, order, createdAt, updatedAt, size, hash, snippet, searchText`).
- `contents` (`keyPath: "id"`): Raw UTF-8 Markdown content read lazily only when a note is opened (backed by a bounded 24-entry / 32 MB LRU cache).
- `handles` (`keyPath: "key"`): Persisted `FileSystemDirectoryHandle` references for Local Folder and iCloud Drive backup destinations.
- `backupState` (`keyPath: "key"`): Backup settings, last incremental manifest summary, and automatic `preRestoreSafetySnapshot`.

**Startup & Migration Invariants**:
- Startup reads only `meta("workspace")`, `notes` metadata, and the single active note's content (`~140 ms`, `0` long tasks with 1,000 notes).
- One-time crash-safe migration copies `clarityPadWorkspace`, `clarityPadNote_*`, and `clarityPadText` to IndexedDB, verifies counts and FNV-1a hashes from IDB, and clears `localStorage` **only after verification succeeds**.
- When IndexedDB is blocked or unavailable, ClarityPad displays an explicit toast warning and falls back gracefully to `localStorage`.

### 9.2 Decoupled Save, Concurrent Worker Import & Virtualized Sidebar
- **Decoupled Persistence**: `#input` schedules async saves (`window.__saveTimer`, 300 ms) independently of preview rendering (`window.__inputTimer`), using in-memory hash/size signatures (zero read-back) and Worker-offloaded metadata hashing for `>256 KB` notes. Pending writes flush automatically on `visibilitychange` (`hidden`), `pagehide`, and `beforeunload`.
- **Streaming Bulk Import**: Reads files with concurrency limit `4`, computes metadata/hashes in an inline Blob Web Worker, commits 50-note IndexedDB batches, preserves subfolder paths (`webkitdirectory` & recursive `webkitGetAsEntry`), displays `#importProgressBar` with **Cancel**, and renders only the final selected note.
- **Virtualized Sidebar**: Folder counts are computed in one $O(N)$ pass; `#noteList` activates window virtualization above 60 rows (`data-virtualized="true"`) using `[data-placeholder="true"]` spacers so 1,000+ notes scroll smoothly with `< 45` DOM rows mounted.

### 9.3 Incremental Block Rendering & Lazy Viewport Hydration
- **Atomic Block Splitter**: Splits documents into top-level blocks without ever splitting inside YAML frontmatter, fenced code blocks, `$$...$$`, `\[...\]`, `\begin{...}...\end{...}`, tables, or `<think>` blocks; coalesces offscreen blocks on large (`>160` blocks) documents into ~8 KB chunks on atomic boundaries.
- **Inline Render Worker & Main-Thread Sanitization**: `prepareDocument` + `marked@15.0.12` + `restoreMathHtml` + prefix/suffix block diffing run inside a persistent inline Blob Web Worker. Main-thread `DOMPurify.sanitize` runs strictly on dirty/uncached blocks (backed by a 2,500-entry sanitized HTML LRU cache and 4,000-entry measured height LRU cache).
- **Reconciliation & Lazy Hydration**: `.preview-block` nodes reconcile by `data-block-key` (preserving untouched compiled MathJax SVGs in place), use `content-visibility: auto` + `contain-intrinsic-size`, and hydrate offscreen blocks via `IntersectionObserver` (`700px` rootMargin) with 16-host time-sliced MathJax batches and ordered `\newcommand` macro evaluation. Full-document Outline, Find, line-ranged SyncTeX jump, and export/print materialization cover unrendered blocks seamlessly.

### 9.4 Liquid Glass Backup & Restore Panel (`#backupModal`)
- Implements a common `BackupProvider` contract (`local-fs`, `icloud-drive`, `local-zip` via pinned `fflate@0.8.2`, and opt-in `google-drive` via GIS + Drive REST v3 `drive.file` scope).
- Uses a single frosted `.backup-panel` (Law 4 zero double-nesting, zero native `<select>` elements, $H/2$ capsule tabs/actions) covering all **8-State Matrix** states: Empty (not configured), Loading (live note count progress), Success (timestamp + written/unchanged counts), Error (actionable permission/passphrase/iCloud root alerts), No Results (empty snapshot list), Disabled (Safari FS / unconfigured or `file://` Google Drive reason), Confirmation (diff preview `+added / ~changed / -removed` with automatic pre-restore safety backup), and Recovery (handle permission reconnect & pre-restore safety backup restore).



