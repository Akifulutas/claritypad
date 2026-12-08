import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - App URLs

enum AppURLs {
    static let github = URL(string: "https://github.com/Akifulutas/claritypad")!
    static let latestRelease = URL(string: "https://github.com/Akifulutas/claritypad/releases/latest")!
}

@main
struct QuickMDApp: App {
    @NSApplicationDelegateAdaptor(QuickMDAppDelegate.self) private var appDelegate
    @ObservedObject private var l10n = ClarityL10n.shared

    init() {
        UserDefaults.standard.set(3000, forKey: "NSInitialToolTipDelay")
        WindowTabbing.applyWindowPreferenceAtLaunch()
    }

    var body: some Scene {
        Window("ClarityPad", id: "library") {
            LibraryWorkspaceView()
                .onOpenURL { url in
                    LibraryStore.shared.handleIncomingURL(url)
                }
        }
        .handlesExternalEvents(matching: Set(["open", "space", "claritypad", "claritypad2"]))
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1180, height: 760)
        .commands {
            CommandGroup(after: .newItem) {
                NewLibraryNoteCommand()
                NewLibraryFolderCommand()
                NewSharedFolderCommand()
                OpenInviteLinkCommand()
                Divider()
                ShareFolderCommand()
                SendCopyMenuCommand()
                Divider()
                VersionHistoryCommand()
                Divider()
                ImportMarkdownCommand()
                OpenFolderCommand()
                ShowLibraryWindowCommand()
            }
            CommandGroup(replacing: .saveItem) {
                Button(l10n[.menuClose]) {
                    EditCloseGuard.requestClose(NSApp.keyWindow)
                }
                .keyboardShortcut("w", modifiers: .command)
                Divider()
                SourceEditCommands()
                Divider()
                Menu(ClarityAppMenuSpec.title(.exportMenu, language: l10n.language)) {
                    ExportLaTeXCommand()
                    ExportPDFCommand()
                }
                PrintCommand()
            }
            CommandGroup(replacing: .textEditing) {
                FindMenuCommand()
                Divider()
                CopyMarkdownCommand()
            }
            CommandGroup(after: .toolbar) {
                ReaderSplitCommand()
                ToggleToCCommand()
                ToggleLibrarySidebarCommand()
                ShowChangesCommand()
                Divider()
                CommandPaletteCommand()
                ReloadDocumentCommand()
                Divider()
                ZoomCommands()
                ToggleDocumentListCommand()
                Divider()
                ReadingModeCommand()
            }
            CommandGroup(replacing: .help) {
                GettingStartedGuideCommand()
                Divider()
                Button(l10n[.menuHelp]) {
                    NSWorkspace.shared.open(AppURLs.github)
                }
                #if !APPSTORE
                Divider()
                UpdateMenuButton()
                #endif
            }
        }

        DocumentGroup(viewing: MarkdownDocument.self) { file in
            MarkdownView(document: file.document, documentURL: file.fileURL)
        }
        .defaultSize(width: WindowSizeMemory.launchDefaultSize.width,
                     height: WindowSizeMemory.launchDefaultSize.height)

        Settings {
            SettingsView()
        }
    }
}

// MARK: - Open Folder (#62)

/// File ▸ Open Folder… (⌥⇧⌘O): choose a folder; the Documents sidebar lists
/// its Markdown files above the recent documents. App-level, enabled with no
/// window open. (`⇧⌘O` is reserved for View ▸ Contents per §4.6 / §4.7.)
struct OpenFolderCommand: View {
    @ObservedObject private var l10n = ClarityL10n.shared

    var body: some View {
        Button(l10n[.menuOpenFolder]) {
            OpenFolderFlow.run()
        }
        .keyboardShortcut("o", modifiers: [.command, .option, .shift])
    }
}

extension FolderBrowserStore {
    /// The app's folder (one at a time). Creating it does no I/O; the
    /// Documents sidebar starts `restore()` from a task when it first
    /// appears (an Open Folder before that makes the restore a no-op).
    static let shared: FolderBrowserStore = {
        FolderBrowserStore(environment: .init(
            defaults: .standard,
            restoreAccess: { folder in
                // Unsandboxed the path is enough; in the sandbox the
                // chooser's grant comes back through its bookmark.
                !SandboxAccessManager.isSandboxed || SandboxAccessManager.shared.restoreAccess(for: folder)
            },
            watch: { root, roots, onChange in
                // Called on the watcher's queue, once per relevant batch.
                FolderTreeWatcher(root: root, roots: roots) {
                    Task { @MainActor in onChange() }
                }
            }))
    }()
}

/// What File ▸ Open Folder does, start to end (F2, F7 of the 1.16 spec).
@MainActor
enum OpenFolderFlow {
    static func run() {
        let store = FolderBrowserStore.shared
        guard let folder = chooseFolder(startingAt: store.folder) else { return }
        // In the sandbox the chooser's answer is also a folder grant: the
        // documents' pictures and links in it never ask.
        SandboxAccessManager.shared.registerUserChosenFolder(folder)
        UserDefaults.standard.set(true, forKey: RecentDocumentsSidebar.visibilityDefaultsKey)
        Task { @MainActor in
            let name = folder.lastPathComponent
            switch await store.open(folder) {
            case .superseded:
                // The reader chose again (or closed it): that answer stands.
                return
            case .missing, .unreadable:
                // An explicit command: say so, window or not.
                alert(LocalLinkOpening.message(for: .openFailed, name: name))
                return
            case .listed:
                break
            }
            // With a document window open the list is all that changes.
            guard !hasDocumentWindow,
                  store.folder == folder.standardizedFileURL else { return }
            guard let file = FolderListing.Result(groups: store.groups, isTruncated: store.isTruncated)
                .preferredFile else {
                let shown = "\u{201C}\(LocalLinkSafety.displayName(name))\u{201D}"
                let l10n = ClarityL10n.shared
                // Truncated with nothing listed: there may well be files.
                alert(store.isTruncated ? l10n.folderTooLargeToList(shown) : l10n.noMarkdownFilesInFolder(shown))
                return
            }
            DocumentOpener.open(file) { alert($0) }
        }
    }

    /// The chooser: ONE panel, folders only, no message — a list to read
    /// from, not an access request (the sandbox grant comes with it).
    private static func chooseFolder(startingAt current: URL?) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = ClarityL10n.shared[.menuOpenPrompt]
        if let current { panel.directoryURL = current.deletingLastPathComponent() }
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    /// A visible (or minimised) document window exists.
    private static var hasDocumentWindow: Bool {
        WindowTabbing.documentWindows.contains { $0.isVisible || $0.isMiniaturized }
    }

    private static func alert(_ message: String) {
        MessageAlert.run(message)
    }
}

/// The app-modal message alert of the flows that may run with no window
/// (Open Folder, File ▸ Open Recent): one message, OK.
@MainActor
enum MessageAlert {
    static func run(_ message: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: ClarityL10n.shared[.alertOK])
        alert.runModal()
    }
}

// MARK: - Open Recent repair

extension OpenRecentMenu {
    /// The app's instance: the system's recent list (it follows the user's
    /// setting for the number of items), opened through `DocumentOpener`,
    /// cleared through `RecentDocumentsStore` (session list and system list
    /// together, as the sidebar's trash button does).
    static let shared = OpenRecentMenu(
        mainMenu: { NSApp.mainMenu },
        environment: .init(
            recents: { NSDocumentController.shared.recentDocumentURLs },
            open: { url, onFailure in DocumentOpener.open(url, onFailure: onFailure) },
            reportFailure: { MessageAlert.run($0) },
            clear: { RecentDocumentsStore.shared.clear() }))
}

extension QuickMDAppDelegate {
    /// Lives here, not next to the delegate in `EditCloseGuard.swift`: the
    /// test target compiles that file but not the live dependencies above.
    /// Not earlier than this: SwiftUI installs its document controller in
    /// its own `applicationWillFinishLaunching`.
    @MainActor
    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.set(3000, forKey: "NSInitialToolTipDelay")
        ClarityDockIconController.shared.start()
        OpenRecentMenu.shared.install()
        QuickMDAppDelegate.flushExternalStoresBeforeTerminate = {
            LibraryStore.shared.flushPendingSaves()
            LibraryStore.shared.flushSharedSpacesOnBackground()
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in
                LibraryStore.shared.handleAppBecameActive()
            }
        }
    }
}

/// Keeps the Dock icon synchronized with `NSApp.effectiveAppearance` using the
/// Light / Dark variants inside `ClarityBrandIcon.imageset`.
@MainActor
private final class ClarityDockIconController {
    static let shared = ClarityDockIconController()

    private var appearanceObservation: NSKeyValueObservation?
    private var launchObserver: NSObjectProtocol?
    private var lastAppliedAppearanceName: NSAppearance.Name?

    private init() {}

    func start() {
        if let app = NSApp, appearanceObservation == nil {
            appearanceObservation = app.observe(\.effectiveAppearance, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    self?.refreshDockIcon()
                }
            }
        }
        if launchObserver == nil {
            launchObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didFinishLaunchingNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.start()
                    self?.refreshDockIcon(force: true)
                }
            }
        }
        refreshDockIcon()
    }

    func refreshDockIcon(force: Bool = false) {
        guard let app = NSApp else { return }
        let appearance = app.effectiveAppearance
        let match = appearance.bestMatch(from: [.darkAqua, .aqua]) ?? appearance.name
        guard force || lastAppliedAppearanceName != match else { return }
        guard let brandImage = NSImage(named: "ClarityBrandIcon") else { return }

        let targetSize = NSSize(width: 512, height: 512)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 512,
            pixelsHigh: 512,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return }
        rep.size = targetSize

        guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        appearance.performAsCurrentDrawingAppearance {
            brandImage.draw(
                in: NSRect(origin: .zero, size: targetSize),
                from: .zero,
                operation: .sourceOver,
                fraction: 1.0
            )
        }
        NSGraphicsContext.restoreGraphicsState()

        let rendered = NSImage(size: targetSize)
        rendered.addRepresentation(rep)
        app.applicationIconImage = rendered
        lastAppliedAppearanceName = match
    }
}

/// View ▸ Bigger / Smaller / Actual Size — scales the rendered text of the
/// frontmost document only, via @FocusedValue (same routing as ⌘F and ⌘⇧T),
/// so zooming one tab leaves the others alone.
struct ZoomCommands: View {
    @FocusedValue(\.zoomAction) var zoomAction
    @ObservedObject private var l10n = ClarityL10n.shared

    var body: some View {
        Button(l10n[.menuBigger]) { zoomAction?(.bigger) }
            .keyboardShortcut("+", modifiers: .command)
            .disabled(zoomAction == nil)

        Button(l10n[.menuSmaller]) { zoomAction?(.smaller) }
            .keyboardShortcut("-", modifiers: .command)
            .disabled(zoomAction == nil)

        Button(l10n[.menuActualSize]) { zoomAction?(.actualSize) }
            .keyboardShortcut("0", modifiers: .command)
            .disabled(zoomAction == nil)

        Divider()
    }
}

/// View ▸ Reading Mode (⌘⇧R) — distraction-free reading for the frontmost
/// document only, via @FocusedValue (same routing as ⌘F, ⌘⇧T and the zoom
/// commands), so one tab entering reading mode leaves the others alone.
struct ReadingModeCommand: View {
    @FocusedValue(\.toggleReadingModeAction) var toggleReadingModeAction
    /// Optional because that is how focused values arrive; `== true` therefore
    /// also covers "no document focused", where the title is moot anyway.
    @FocusedValue(\.isReadingMode) var isReadingMode
    @ObservedObject private var l10n = ClarityL10n.shared

    var body: some View {
        Button(l10n[isReadingMode == true ? .menuExitReadingMode : .menuReadingMode]) {
            toggleReadingModeAction?()
        }
        .keyboardShortcut("r", modifiers: [.command, .shift])
        .disabled(toggleReadingModeAction == nil)
    }
}

struct ToggleToCCommand: View {
    @FocusedValue(\.toggleToCAction) var toggleToCAction
    @FocusedValue(\.newLibraryNoteAction) var newLibraryNoteAction
    @FocusedValue(\.isReadingMode) var isReadingMode
    @ObservedObject private var l10n = ClarityL10n.shared

    var body: some View {
        Button(ClarityAppMenuSpec.title(.contents, language: l10n.language)) {
            toggleToCAction?()
        }
        .keyboardShortcut("o", modifiers: [.command, .shift])
        // Standalone Reading mode hides both sidebars without touching their flags;
        // in the Library workspace (`newLibraryNoteAction != nil`), Reader mode still
        // supports toggling the Contents outline (`⇧⌘O`, §4.6 / §4.7).
        .disabled(toggleToCAction == nil || (newLibraryNoteAction == nil && isReadingMode == true))
    }
}

struct ToggleDocumentListCommand: View {
    @FocusedValue(\.toggleDocumentListAction) var toggleDocumentListAction
    @FocusedValue(\.isReadingMode) var isReadingMode
    @ObservedObject private var l10n = ClarityL10n.shared

    var body: some View {
        Button(l10n[.menuRecentDocuments]) {
            toggleDocumentListAction?()
        }
        .keyboardShortcut("d", modifiers: [.command, .shift])
        .disabled(isReadingMode == true)
    }
}

/// File ▸ Edit Source / Done Editing (⌥⌘E), Edit Side by Side / Editor Only
/// (⌥⇧⌘E), Save (⌘S), Discard Changes —
/// Source Edit for the frontmost document only, via @FocusedValue like every
/// other per-document command (an NSEvent monitor would act on every tab).
/// ⌘S belongs to Save only while there is something to save: the viewer has
/// no other Save, so a disabled item costs nothing.
struct SourceEditCommands: View {
    @FocusedValue(\.toggleSourceEditAction) var toggleSourceEditAction
    @FocusedValue(\.toggleSideBySideAction) var toggleSideBySideAction
    @FocusedValue(\.saveSourceAction) var saveSourceAction
    @FocusedValue(\.saveLibraryDraftAction) var saveLibraryDraftAction
    @FocusedValue(\.discardSourceChangesAction) var discardSourceChangesAction
    @FocusedValue(\.sourceEditState) var sourceEditState
    @ObservedObject private var l10n = ClarityL10n.shared

    private var isSideBySideEditing: Bool {
        sourceEditState?.isEditing == true && sourceEditState?.isSideBySide == true
    }

    var body: some View {
        Button(l10n[sourceEditState?.isEditing == true ? .menuDoneEditing : .menuEditSource]) {
            toggleSourceEditAction?()
        }
        .keyboardShortcut("e", modifiers: [.command, .option])
        .disabled(toggleSourceEditAction == nil)

        Button(l10n[isSideBySideEditing ? .menuEditorOnly : .menuEditSideBySide]) {
            toggleSideBySideAction?()
        }
        .keyboardShortcut("e", modifiers: [.command, .option, .shift])
        .disabled(toggleSideBySideAction == nil)

        Button(l10n[.menuSave]) {
            if let saveSourceAction {
                saveSourceAction()
            } else {
                saveLibraryDraftAction?()
            }
        }
        .keyboardShortcut("s", modifiers: .command)
        .disabled((saveSourceAction == nil || sourceEditState?.canSave != true) && saveLibraryDraftAction == nil)

        Button(l10n[.menuDiscardChanges]) {
            discardSourceChangesAction?()
        }
        .disabled(discardSourceChangesAction == nil || sourceEditState?.canSave != true)
    }
}

struct CopyMarkdownCommand: View {
    @FocusedValue(\.copyDocumentAction) var copyDocumentAction
    @FocusedValue(\.sourceEditState) var sourceEditState
    @ObservedObject private var l10n = ClarityL10n.shared

    var body: some View {
        Button(l10n[.menuCopyMarkdown]) {
            copyDocumentAction?()
        }
        .keyboardShortcut("c", modifiers: [.command, .shift])
        // While editing it would copy the saved text, not the one on screen
        // (side by side included: the preview shows the buffer).
        .disabled(copyDocumentAction == nil || sourceEditState?.allowsSavedTextCommands == false)
    }
}

/// View ▸ Reload (⌘R) — re-reads the frontmost document from disk, for the
/// times auto-reload did not notice a change (network volumes, some editors'
/// save strategies). Off while Source Edit shows: the session owns the disk.
struct ReloadDocumentCommand: View {
    @FocusedValue(\.reloadDocumentAction) var reloadDocumentAction
    @FocusedValue(\.sourceEditState) var sourceEditState
    @ObservedObject private var l10n = ClarityL10n.shared

    var body: some View {
        Button(l10n[.reload]) {
            reloadDocumentAction?()
        }
        .keyboardShortcut("r", modifiers: .command)
        .disabled(reloadDocumentAction == nil || sourceEditState?.isEditing == true)
    }
}

struct NewLibraryNoteCommand: View {
    @FocusedValue(\.newLibraryNoteAction) var newLibraryNoteAction
    @Environment(\.openWindow) private var openWindow
    @ObservedObject private var l10n = ClarityL10n.shared

    var body: some View {
        Button(ClarityAppMenuSpec.title(.newNote, language: l10n.language)) {
            if let newLibraryNoteAction {
                newLibraryNoteAction()
            } else {
                openWindow(id: "library")
                DispatchQueue.main.async {
                    _ = LibraryStore.shared.createNote(content: "", promptForSaveOnLeave: true)
                    LibraryStore.shared.setEditorLayout(.split)
                }
            }
        }
        .keyboardShortcut("n", modifiers: .command)
    }
}

struct NewLibraryFolderCommand: View {
    @FocusedValue(\.newLibraryFolderAction) var newLibraryFolderAction
    @ObservedObject private var l10n = ClarityL10n.shared

    var body: some View {
        Button(ClarityAppMenuSpec.title(.newFolder, language: l10n.language)) {
            newLibraryFolderAction?()
        }
        .keyboardShortcut("n", modifiers: [.command, .shift])
        .disabled(newLibraryFolderAction == nil)
    }
}

struct NewSharedFolderCommand: View {
    @FocusedValue(\.newSharedFolderAction) var newSharedFolderAction
    @ObservedObject private var l10n = ClarityL10n.shared

    var body: some View {
        Button(ClarityAppMenuSpec.title(.newSharedFolder, language: l10n.language)) {
            newSharedFolderAction?()
        }
        .disabled(newSharedFolderAction == nil)
    }
}

struct OpenInviteLinkCommand: View {
    @FocusedValue(\.openInviteLinkAction) var openInviteLinkAction
    @ObservedObject private var l10n = ClarityL10n.shared

    var body: some View {
        Button(ClarityAppMenuSpec.title(.openInviteLink, language: l10n.language)) {
            openInviteLinkAction?()
        }
        .disabled(openInviteLinkAction == nil)
    }
}

struct ShareFolderCommand: View {
    @FocusedValue(\.shareFolderAction) var shareFolderAction
    @ObservedObject private var l10n = ClarityL10n.shared

    var body: some View {
        Button(ClarityAppMenuSpec.title(.share, language: l10n.language)) {
            shareFolderAction?()
        }
        .disabled(shareFolderAction == nil)
    }
}

struct SendCopyMenuCommand: View {
    @FocusedValue(\.sendCopyMarkdownAction) var sendCopyMarkdownAction
    @FocusedValue(\.sendCopyPDFAction) var sendCopyPDFAction
    @FocusedValue(\.sendCopySuggestionFileAction) var sendCopySuggestionFileAction
    @FocusedValue(\.documentText) var documentText
    @FocusedValue(\.exportName) var exportName
    @FocusedValue(\.exportDocumentLocation) var documentLocation
    @FocusedValue(\.sourceEditState) var sourceEditState
    @ObservedObject private var l10n = ClarityL10n.shared

    private var canFallbackPDF: Bool {
        !(documentText?.isEmpty ?? true) && sourceEditState?.allowsSavedTextCommands != false
    }

    var body: some View {
        Menu(ClarityAppMenuSpec.title(.sendCopyMenu, language: l10n.language)) {
            Button(ClarityAppMenuSpec.title(.sendCopyMarkdown, language: l10n.language)) {
                sendCopyMarkdownAction?()
            }
            .disabled(sendCopyMarkdownAction == nil)

            Button(ClarityAppMenuSpec.title(.sendCopyPDF, language: l10n.language)) {
                if let sendCopyPDFAction {
                    sendCopyPDFAction()
                } else if let text = documentText {
                    PDFExportManager.exportToPDF(
                        documentText: text,
                        suggestedName: exportName ?? "document",
                        documentURL: documentLocation?.url
                    )
                }
            }
            .disabled(sendCopyPDFAction == nil && !canFallbackPDF)

            Button(ClarityAppMenuSpec.title(.sendCopySuggestionFile, language: l10n.language)) {
                sendCopySuggestionFileAction?()
            }
            .disabled(sendCopySuggestionFileAction == nil)
        }
    }
}

struct VersionHistoryCommand: View {
    @FocusedValue(\.versionHistoryAction) var versionHistoryAction
    @ObservedObject private var l10n = ClarityL10n.shared

    var body: some View {
        Button(ClarityAppMenuSpec.title(.versionHistory, language: l10n.language)) {
            versionHistoryAction?()
        }
        .keyboardShortcut("h", modifiers: [.command, .option, .shift])
        .disabled(versionHistoryAction == nil)
    }
}

struct ReaderSplitCommand: View {
    @FocusedValue(\.toggleReaderSplitAction) var toggleReaderSplitAction
    @FocusedValue(\.toggleReadingModeAction) var toggleReadingModeAction
    @ObservedObject private var l10n = ClarityL10n.shared

    var body: some View {
        Button(ClarityAppMenuSpec.title(.readerSplit, language: l10n.language)) {
            if let toggleReaderSplitAction {
                toggleReaderSplitAction()
            } else {
                toggleReadingModeAction?()
            }
        }
        .keyboardShortcut("e", modifiers: .command)
        .disabled(toggleReaderSplitAction == nil && toggleReadingModeAction == nil)
    }
}

struct ShowChangesCommand: View {
    @FocusedValue(\.showChangesAction) var showChangesAction
    @ObservedObject private var l10n = ClarityL10n.shared

    var body: some View {
        Button(ClarityAppMenuSpec.title(.showChanges, language: l10n.language)) {
            showChangesAction?()
        }
        .disabled(showChangesAction == nil)
    }
}

struct GettingStartedGuideCommand: View {
    @FocusedValue(\.openGettingStartedGuideAction) var openGettingStartedGuideAction
    @Environment(\.openWindow) private var openWindow
    @ObservedObject private var l10n = ClarityL10n.shared

    var body: some View {
        Button(ClarityAppMenuSpec.title(.gettingStartedGuide, language: l10n.language)) {
            if let openGettingStartedGuideAction {
                openGettingStartedGuideAction()
            } else {
                openWindow(id: "library")
                DispatchQueue.main.async {
                    _ = LibraryStore.shared.openGettingStartedGuide()
                }
            }
        }
    }
}

// MARK: - Shared Folders Menu FocusedValue Keys (§4.6)

private struct FocusedNewSharedFolderKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct FocusedOpenInviteLinkKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct FocusedShareFolderKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct FocusedVersionHistoryKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct FocusedSearchAllNotesKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct FocusedShowChangesKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct FocusedOpenGettingStartedGuideKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct FocusedSendCopyMarkdownKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct FocusedSendCopyPDFKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct FocusedSendCopySuggestionFileKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct FocusedToggleReaderSplitKey: FocusedValueKey {
    typealias Value = () -> Void
}

extension FocusedValues {
    var newSharedFolderAction: (() -> Void)? {
        get { self[FocusedNewSharedFolderKey.self] }
        set { self[FocusedNewSharedFolderKey.self] = newValue }
    }

    var openInviteLinkAction: (() -> Void)? {
        get { self[FocusedOpenInviteLinkKey.self] }
        set { self[FocusedOpenInviteLinkKey.self] = newValue }
    }

    var shareFolderAction: (() -> Void)? {
        get { self[FocusedShareFolderKey.self] }
        set { self[FocusedShareFolderKey.self] = newValue }
    }

    var versionHistoryAction: (() -> Void)? {
        get { self[FocusedVersionHistoryKey.self] }
        set { self[FocusedVersionHistoryKey.self] = newValue }
    }

    var searchAllNotesAction: (() -> Void)? {
        get { self[FocusedSearchAllNotesKey.self] }
        set { self[FocusedSearchAllNotesKey.self] = newValue }
    }

    var showChangesAction: (() -> Void)? {
        get { self[FocusedShowChangesKey.self] }
        set { self[FocusedShowChangesKey.self] = newValue }
    }

    var openGettingStartedGuideAction: (() -> Void)? {
        get { self[FocusedOpenGettingStartedGuideKey.self] }
        set { self[FocusedOpenGettingStartedGuideKey.self] = newValue }
    }

    var sendCopyMarkdownAction: (() -> Void)? {
        get { self[FocusedSendCopyMarkdownKey.self] }
        set { self[FocusedSendCopyMarkdownKey.self] = newValue }
    }

    var sendCopyPDFAction: (() -> Void)? {
        get { self[FocusedSendCopyPDFKey.self] }
        set { self[FocusedSendCopyPDFKey.self] = newValue }
    }

    var sendCopySuggestionFileAction: (() -> Void)? {
        get { self[FocusedSendCopySuggestionFileKey.self] }
        set { self[FocusedSendCopySuggestionFileKey.self] = newValue }
    }

    var toggleReaderSplitAction: (() -> Void)? {
        get { self[FocusedToggleReaderSplitKey.self] }
        set { self[FocusedToggleReaderSplitKey.self] = newValue }
    }
}

struct ImportMarkdownCommand: View {
    @FocusedValue(\.importMarkdownFilesAction) var importMarkdownFilesAction
    @ObservedObject private var l10n = ClarityL10n.shared

    var body: some View {
        Button(l10n[.menuImportMarkdown]) {
            importMarkdownFilesAction?()
        }
        .keyboardShortcut("i", modifiers: [.command, .shift])
        .disabled(importMarkdownFilesAction == nil)
    }
}

struct ShowLibraryWindowCommand: View {
    @Environment(\.openWindow) private var openWindow
    @ObservedObject private var l10n = ClarityL10n.shared

    var body: some View {
        Button(l10n[.menuClarityPadLibrary]) {
            openWindow(id: "library")
        }
        .keyboardShortcut("l", modifiers: [.command, .shift])
    }
}

struct CommandPaletteCommand: View {
    @FocusedValue(\.openCommandPaletteAction) var openCommandPaletteAction
    @ObservedObject private var l10n = ClarityL10n.shared

    var body: some View {
        Button(l10n[.menuCommandPalette]) {
            openCommandPaletteAction?()
        }
        .keyboardShortcut("k", modifiers: .command)
        .disabled(openCommandPaletteAction == nil)
    }
}

struct ToggleLibrarySidebarCommand: View {
    @FocusedValue(\.toggleLibrarySidebarAction) var toggleLibrarySidebarAction
    @ObservedObject private var l10n = ClarityL10n.shared

    var body: some View {
        Button(ClarityAppMenuSpec.title(.showSidebar, language: l10n.language)) {
            toggleLibrarySidebarAction?()
        }
        .keyboardShortcut("\\", modifiers: .command)
        .disabled(toggleLibrarySidebarAction == nil)
    }
}

struct ExportLaTeXCommand: View {
    @FocusedValue(\.exportLaTeXAction) var exportLaTeXAction
    @ObservedObject private var l10n = ClarityL10n.shared

    var body: some View {
        Button(l10n[.cmdExportLaTeX]) {
            exportLaTeXAction?()
        }
        .disabled(exportLaTeXAction == nil)
    }
}

/// Edit ▸ Find ▸ (Find in Note ⌘F, Search All Notes ⌥⌘F) per §4.6 / §4.7.
struct FindMenuCommand: View {
    @FocusedValue(\.searchAction) var searchAction
    @FocusedValue(\.searchAllNotesAction) var searchAllNotesAction
    @ObservedObject private var l10n = ClarityL10n.shared

    var body: some View {
        Menu(ClarityAppMenuSpec.title(.findMenu, language: l10n.language)) {
            Button(ClarityAppMenuSpec.title(.findInNote, language: l10n.language)) {
                searchAction?()
            }
            .keyboardShortcut("f", modifiers: .command)
            .disabled(searchAction == nil)

            Button(ClarityAppMenuSpec.title(.searchAllNotes, language: l10n.language)) {
                searchAllNotesAction?()
            }
            .keyboardShortcut("f", modifiers: [.command, .option])
            .disabled(searchAllNotesAction == nil)
        }
    }
}

// MARK: - Update Checker (GitHub version only)

#if !APPSTORE
struct UpdateMenuButton: View {
    @ObservedObject private var l10n = ClarityL10n.shared
    @State private var latestVersion: String?
    /// Transient status shown after a check that found no update (or failed) —
    /// previously the menu item silently stayed "Check for Updates…" and the
    /// click looked like it did nothing.
    @State private var statusText: String?

    private var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    private var updateAvailable: Bool {
        guard let latest = latestVersion else { return false }
        return latest.compare(currentVersion, options: .numeric) == .orderedDescending
    }

    var body: some View {
        if updateAvailable, let latest = latestVersion {
            Button(l10n.updateAvailable(latest)) {
                NSWorkspace.shared.open(AppURLs.latestRelease)
            }
        } else if let status = statusText {
            Button(status) {}
                .disabled(true)
        } else {
            Button(l10n[.menuCheckForUpdates]) {
                Task { await checkForUpdate() }
            }
        }
    }

    private func checkForUpdate() async {
        let fetched = await UpdateChecker.fetchLatestVersion()
        latestVersion = fetched
        if fetched == nil {
            statusText = l10n[.menuUpdateCheckFailed]
        } else if !updateAvailable {
            statusText = l10n.upToDate(currentVersion)
        } else {
            return
        }
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        statusText = nil
    }
}

enum UpdateChecker {
    private static let releaseURL = URL(string: "https://api.github.com/repos/Akifulutas/claritypad/releases/latest")!

    /// Fetches the latest release tag from GitHub. Returns version string (e.g. "1.3.3") or nil.
    static func fetchLatestVersion() async -> String? {
        do {
            var request = URLRequest(url: releaseURL)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.timeoutInterval = 10
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return nil }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = json["tag_name"] as? String else { return nil }
            // Strip leading "v" from tag (e.g. "v1.3.3" → "1.3.3")
            return tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        } catch {
            return nil
        }
    }
}
#endif
