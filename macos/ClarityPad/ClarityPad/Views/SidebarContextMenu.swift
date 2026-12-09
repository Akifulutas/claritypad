import AppKit
import SwiftUI

// MARK: - Declarative Sidebar Context Menu Model

/// Declarative menu item model shared across both right-click context menus and `⋯` hover buttons
/// in the sidebar, enabling 100% parity and direct unit testing of icons, order, submenus, and actions.
enum SidebarMenuItem {
    case action(
        id: String,
        title: String,
        systemImage: String,
        isChecked: Bool = false,
        isDestructive: Bool = false,
        isEnabled: Bool = true,
        action: () -> Void
    )
    case submenu(
        id: String,
        title: String,
        systemImage: String,
        items: [SidebarMenuItem]
    )
    case separator

    var id: String? {
        switch self {
        case .action(let id, _, _, _, _, _, _): return id
        case .submenu(let id, _, _, _): return id
        case .separator: return nil
        }
    }

    var title: String? {
        switch self {
        case .action(_, let title, _, _, _, _, _): return title
        case .submenu(_, let title, _, _): return title
        case .separator: return nil
        }
    }

    var systemImage: String? {
        switch self {
        case .action(_, _, let systemImage, _, _, _, _): return systemImage
        case .submenu(_, _, let systemImage, _): return systemImage
        case .separator: return nil
        }
    }

    var isSeparator: Bool {
        if case .separator = self { return true }
        return false
    }

    var isChecked: Bool {
        if case .action(_, _, _, let isChecked, _, _, _) = self { return isChecked }
        return false
    }

    var isDestructive: Bool {
        if case .action(_, _, _, _, let isDestructive, _, _) = self { return isDestructive }
        return false
    }

    var isEnabled: Bool {
        switch self {
        case .action(_, _, _, _, _, let isEnabled, _): return isEnabled
        case .submenu: return true
        case .separator: return false
        }
    }

    var submenuItems: [SidebarMenuItem]? {
        if case .submenu(_, _, _, let items) = self { return items }
        return nil
    }

    /// Removes leading/trailing separators, collapses consecutive separators, and prunes empty submenus.
    static func normalized(_ items: [SidebarMenuItem]) -> [SidebarMenuItem] {
        var result: [SidebarMenuItem] = []
        result.reserveCapacity(items.count)

        for item in items {
            switch item {
            case .separator:
                if let last = result.last, !last.isSeparator {
                    result.append(.separator)
                }
            case .submenu(let id, let title, let systemImage, let subitems):
                let cleanedChildren = normalized(subitems)
                guard !cleanedChildren.isEmpty else { continue }
                result.append(.submenu(id: id, title: title, systemImage: systemImage, items: cleanedChildren))
            case .action:
                result.append(item)
            }
        }

        while result.last?.isSeparator == true {
            result.removeLast()
        }
        return result
    }
}

// MARK: - Native AppKit NSMenu Builder (Crisp SF Symbols on Every Item)

enum SidebarAppKitMenuBuilder {
    /// Retains a Swift closure safely for the exact lifetime of its owning `NSMenuItem`
    /// via `NSMenuItem.representedObject` (since `NSMenuItem.target` is weak).
    final class ActionTrampoline: NSObject {
        let handler: () -> Void

        init(_ handler: @escaping () -> Void) {
            self.handler = handler
        }

        @objc func invoke(_ sender: Any?) {
            handler()
        }
    }

    static func symbolImage(named systemName: String, isDestructive: Bool = false) -> NSImage? {
        guard !systemName.isEmpty,
              let base = NSImage(systemSymbolName: systemName, accessibilityDescription: nil) else {
            return nil
        }
        var config = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
        if isDestructive {
            config = config.applying(NSImage.SymbolConfiguration(paletteColors: [.systemRed]))
        }
        let configured = base.withSymbolConfiguration(config) ?? base
        configured.isTemplate = !isDestructive
        return configured
    }

    static func buildMenu(from items: [SidebarMenuItem]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        for item in SidebarMenuItem.normalized(items) {
            switch item {
            case .separator:
                menu.addItem(.separator())

            case .action(let id, let title, let systemImage, let isChecked, let isDestructive, let isEnabled, let action):
                let menuItem = NSMenuItem(
                    title: title,
                    action: #selector(ActionTrampoline.invoke(_:)),
                    keyEquivalent: ""
                )
                let trampoline = ActionTrampoline(action)
                menuItem.target = trampoline
                menuItem.representedObject = trampoline
                menuItem.identifier = NSUserInterfaceItemIdentifier(id)
                menuItem.isEnabled = isEnabled
                menuItem.state = isChecked ? .on : .off
                menuItem.image = symbolImage(named: systemImage, isDestructive: isDestructive)
                if isDestructive {
                    menuItem.attributedTitle = NSAttributedString(
                        string: title,
                        attributes: [
                            .foregroundColor: NSColor.systemRed,
                            .font: NSFont.menuFont(ofSize: 0),
                        ]
                    )
                }
                menu.addItem(menuItem)

            case .submenu(let id, let title, let systemImage, let subitems):
                let menuItem = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                menuItem.identifier = NSUserInterfaceItemIdentifier(id)
                menuItem.isEnabled = true
                menuItem.image = symbolImage(named: systemImage, isDestructive: false)
                menuItem.submenu = buildMenu(from: subitems)
                menu.addItem(menuItem)
            }
        }

        return menu
    }
}

// MARK: - Single Source of Truth Sidebar Menu Factories

enum SidebarMenuFactory {
    private static func sortBySubmenu(
        currentOrder: LibraryProjectSortOrder,
        l10n: ClarityL10n,
        onSetSortOrder: @escaping (LibraryProjectSortOrder) -> Void
    ) -> SidebarMenuItem {
        .submenu(
            id: "sort-by",
            title: l10n[.sortBy],
            systemImage: "arrow.up.arrow.down",
            items: [
                .action(
                    id: "sort-date-modified",
                    title: l10n[.sortDateModified],
                    systemImage: "calendar",
                    isChecked: currentOrder == .dateModified,
                    action: { onSetSortOrder(.dateModified) }
                ),
                .action(
                    id: "sort-name",
                    title: l10n[.sortName],
                    systemImage: "textformat",
                    isChecked: currentOrder == .name,
                    action: { onSetSortOrder(.name) }
                ),
            ]
        )
    }

    static func projectMenuItems(
        folder: LibraryFolder,
        isMissing: Bool,
        canDelete: Bool,
        openSuggestionsCount: Int,
        isSharedSpacesEnabled: Bool = SharedSpacesFeatureGate.isActive,
        l10n: ClarityL10n,
        onCreateNote: (() -> Void)? = nil,
        onImportMarkdown: (() -> Void)? = nil,
        onLocateMissing: (() -> Void)? = nil,
        onSetSortOrder: ((LibraryProjectSortOrder) -> Void)? = nil,
        onManageSpace: (() -> Void)? = nil,
        onReviewSuggestions: (() -> Void)? = nil,
        onCopySpaceForAI: (() -> Void)? = nil,
        onCopySpaceFolderPath: (() -> Void)? = nil,
        onSyncSpace: (() -> Void)? = nil,
        onShareAsSpace: (() -> Void)? = nil,
        onBeginRename: @escaping () -> Void,
        onCopyLinkedPath: (() -> Void)? = nil,
        onRelinkAllNotes: (() -> Void)? = nil,
        onRevealSharedInFinder: (() -> Void)? = nil,
        onShowLinkedInFinder: (() -> Void)? = nil,
        onRemoveFromSidebar: (() -> Void)? = nil,
        onStopSharingFolder: (() -> Void)? = nil,
        onLeaveSharedFolder: (() -> Void)? = nil,
        onDeleteFolder: (() -> Void)? = nil
    ) -> [SidebarMenuItem] {
        var items: [SidebarMenuItem] = []

        if isSharedSpacesEnabled && folder.isSharedSpace {
            if let onCreateNote {
                items.append(.action(
                    id: "new-note",
                    title: l10n[.newNote],
                    systemImage: "square.and.pencil",
                    action: onCreateNote
                ))
            }
            if let onImportMarkdown {
                items.append(.action(
                    id: "import-md",
                    title: l10n[.importMd],
                    systemImage: "square.and.arrow.down",
                    action: onImportMarkdown
                ))
            }

            items.append(.separator)

            if let onManageSpace {
                items.append(.action(
                    id: "share-space",
                    title: l10n[.shareEllipsis],
                    systemImage: "person.2",
                    action: onManageSpace
                ))
            }
            if openSuggestionsCount > 0, let onReviewSuggestions {
                items.append(.action(
                    id: "review-suggestions",
                    title: l10n.reviewSuggestionsMenuTitle(openSuggestionsCount),
                    systemImage: "tray.and.arrow.down",
                    action: onReviewSuggestions
                ))
            }
            if let onSetSortOrder {
                items.append(sortBySubmenu(currentOrder: folder.sortOrder, l10n: l10n, onSetSortOrder: onSetSortOrder))
            }

            var aiSubitems: [SidebarMenuItem] = []
            if let onCopySpaceForAI {
                aiSubitems.append(.action(
                    id: "copy-space-content",
                    title: l10n[.copyForAI],
                    systemImage: "doc.on.doc",
                    action: onCopySpaceForAI
                ))
            }
            if let onCopySpaceFolderPath {
                aiSubitems.append(.action(
                    id: "copy-space-path",
                    title: l10n[.copyFolderPath],
                    systemImage: "link",
                    action: onCopySpaceFolderPath
                ))
            }
            if !aiSubitems.isEmpty {
                items.append(.submenu(
                    id: "use-with-ai",
                    title: l10n[.useWithAI],
                    systemImage: "sparkles",
                    items: aiSubitems
                ))
            }

            if let onSyncSpace {
                items.append(.action(
                    id: "sync-now",
                    title: l10n[.syncNow],
                    systemImage: "arrow.triangle.2.circlepath",
                    action: onSyncSpace
                ))
            }

            items.append(.action(
                id: "rename-folder",
                title: l10n[.renameOnThisDevice],
                systemImage: "pencil",
                action: onBeginRename
            ))

            if let onRelinkAllNotes {
                items.append(.action(
                    id: "show-unlinked",
                    title: l10n[.restoreUnlinkedNotes],
                    systemImage: "arrow.uturn.backward.circle",
                    action: onRelinkAllNotes
                ))
            }

            if let onRevealSharedInFinder {
                items.append(.separator)
                items.append(.action(
                    id: "show-in-finder",
                    title: l10n[.openSpaceFolderInFinder],
                    systemImage: "folder",
                    action: onRevealSharedInFinder
                ))
            }

            if let shared = folder.sharedSpace {
                if shared.role == .owner, let onStopSharingFolder {
                    items.append(.separator)
                    items.append(.action(
                        id: "stop-sharing",
                        title: l10n[.stopSharing],
                        systemImage: "xmark.circle",
                        isDestructive: true,
                        action: onStopSharingFolder
                    ))
                } else if shared.role != .owner, let onLeaveSharedFolder {
                    items.append(.separator)
                    items.append(.action(
                        id: "leave-folder",
                        title: l10n[.leaveFolder],
                        systemImage: "rectangle.portrait.and.arrow.right",
                        isDestructive: true,
                        action: onLeaveSharedFolder
                    ))
                }
            }
        } else if folder.isLinkedFinderProject {
            if isMissing {
                if let onLocateMissing {
                    items.append(.action(
                        id: "locate-folder",
                        title: l10n[.locateFolder],
                        systemImage: "folder.badge.questionmark",
                        action: onLocateMissing
                    ))
                }
            } else {
                if let onCreateNote {
                    items.append(.action(
                        id: "new-note",
                        title: l10n[.newNote],
                        systemImage: "square.and.pencil",
                        action: onCreateNote
                    ))
                }
                if let onImportMarkdown {
                    items.append(.action(
                        id: "import-md",
                        title: l10n[.importMd],
                        systemImage: "square.and.arrow.down",
                        action: onImportMarkdown
                    ))
                }
            }

            items.append(.separator)

            if let onSetSortOrder {
                items.append(sortBySubmenu(currentOrder: folder.sortOrder, l10n: l10n, onSetSortOrder: onSetSortOrder))
            }

            items.append(.action(
                id: "rename-folder",
                title: l10n[.rename],
                systemImage: "pencil",
                action: onBeginRename
            ))

            if let onCopyLinkedPath {
                items.append(.action(
                    id: "copy-path",
                    title: l10n[.copyFolderPath],
                    systemImage: "link",
                    action: onCopyLinkedPath
                ))
            }

            if let onRelinkAllNotes {
                items.append(.action(
                    id: "show-unlinked",
                    title: l10n[.restoreUnlinkedNotes],
                    systemImage: "arrow.uturn.backward.circle",
                    action: onRelinkAllNotes
                ))
            }

            if let onShowLinkedInFinder {
                items.append(.separator)
                items.append(.action(
                    id: "show-in-finder",
                    title: l10n[.showInFinder],
                    systemImage: "folder",
                    action: onShowLinkedInFinder
                ))
            }

            if let onRemoveFromSidebar {
                items.append(.separator)
                items.append(.action(
                    id: "remove-from-sidebar",
                    title: l10n[.removeFromSidebar],
                    systemImage: "folder.badge.minus",
                    isDestructive: false,
                    action: onRemoveFromSidebar
                ))
            }
        } else {
            if let onCreateNote {
                items.append(.action(
                    id: "new-note",
                    title: l10n[.newNote],
                    systemImage: "square.and.pencil",
                    action: onCreateNote
                ))
            }
            if let onImportMarkdown {
                items.append(.action(
                    id: "import-md",
                    title: l10n[.importMd],
                    systemImage: "square.and.arrow.down",
                    action: onImportMarkdown
                ))
            }

            items.append(.separator)

            if let onSetSortOrder {
                items.append(sortBySubmenu(currentOrder: folder.sortOrder, l10n: l10n, onSetSortOrder: onSetSortOrder))
            }

            if isSharedSpacesEnabled, let onShareAsSpace {
                items.append(.action(
                    id: "share-folder",
                    title: l10n[.shareAsSpace],
                    systemImage: "person.2",
                    action: onShareAsSpace
                ))
            }

            items.append(.action(
                id: "rename-folder",
                title: l10n[.rename],
                systemImage: "pencil",
                action: onBeginRename
            ))

            if canDelete, let onDeleteFolder {
                items.append(.separator)
                items.append(.action(
                    id: "delete-folder",
                    title: l10n[.deleteFolder],
                    systemImage: "trash",
                    isDestructive: true,
                    action: onDeleteFolder
                ))
            }
        }

        return SidebarMenuItem.normalized(items)
    }

    static func subfolderMenuItems(
        l10n: ClarityL10n,
        onNewNote: (() -> Void)? = nil,
        onImportMarkdown: (() -> Void)? = nil,
        onCopyPath: (() -> Void)? = nil,
        onShowInFinder: (() -> Void)? = nil,
        onUnlink: (() -> Void)? = nil
    ) -> [SidebarMenuItem] {
        var items: [SidebarMenuItem] = []

        if let onNewNote {
            items.append(.action(
                id: "new-note",
                title: l10n[.newNote],
                systemImage: "square.and.pencil",
                action: onNewNote
            ))
        }
        if let onImportMarkdown {
            items.append(.action(
                id: "import-md",
                title: l10n[.importMd],
                systemImage: "square.and.arrow.down",
                action: onImportMarkdown
            ))
        }

        if let onCopyPath {
            items.append(.separator)
            items.append(.action(
                id: "copy-path",
                title: l10n[.copyFolderPath],
                systemImage: "link",
                action: onCopyPath
            ))
        }

        if let onShowInFinder {
            items.append(.separator)
            items.append(.action(
                id: "show-in-finder",
                title: l10n[.showInFinder],
                systemImage: "folder",
                action: onShowInFinder
            ))
        }

        if let onUnlink {
            items.append(.separator)
            items.append(.action(
                id: "unlink-subfolder",
                title: l10n[.unlinkNote],
                systemImage: "folder.badge.minus",
                isDestructive: false,
                action: onUnlink
            ))
        }

        return SidebarMenuItem.normalized(items)
    }

    static func treeNoteMenuItems(
        note: LibraryNote,
        folders: [LibraryFolder],
        linkedSubdirectoriesByFolderId: [String: [String]] = [:],
        isBulkSelected: Bool = false,
        selectedCount: Int = 0,
        isSharedSpacesEnabled: Bool = SharedSpacesFeatureGate.isActive,
        l10n: ClarityL10n,
        onBeginRename: @escaping () -> Void,
        onMoveToFolder: @escaping (String) -> Void,
        onMoveToSubfolder: ((String, String) -> Void)? = nil,
        onMoveSelectionToFolder: ((String, String) -> Void)? = nil,
        onClearSelection: (() -> Void)? = nil,
        onCompareConflict: (() -> Void)? = nil,
        onOpenVersionHistory: (() -> Void)? = nil,
        onCopyNoteContent: (() -> Void)? = nil,
        onCopyNotePath: (() -> Void)? = nil,
        onCreatePDF: (() -> Void)? = nil,
        onRevealInFinder: @escaping () -> Void,
        onDelete: @escaping () -> Void,
        onDeleteSelection: (() -> Void)? = nil
    ) -> [SidebarMenuItem] {
        var items: [SidebarMenuItem] = []

        if isBulkSelected && selectedCount > 1 {
            if let onMoveSelectionToFolder {
                let destinations = moveDestinationItems(
                    folders: folders,
                    excludedPlainFolderId: nil,
                    linkedSubdirectoriesByFolderId: linkedSubdirectoriesByFolderId,
                    onMove: onMoveSelectionToFolder
                )
                if !destinations.isEmpty {
                    items.append(.submenu(
                        id: "move-selection",
                        title: l10n.moveNotesCountTo(selectedCount),
                        systemImage: "folder",
                        items: destinations
                    ))
                }
            }

            if let onClearSelection {
                items.append(.action(
                    id: "clear-selection",
                    title: l10n[.deselectAll],
                    systemImage: "xmark.circle",
                    action: onClearSelection
                ))
            }

            if let onDeleteSelection {
                items.append(.separator)
                items.append(.action(
                    id: "unlink-selection",
                    title: l10n.unlinkNotesCount(selectedCount),
                    systemImage: "minus.circle",
                    isDestructive: false,
                    action: onDeleteSelection
                ))
            }

            return SidebarMenuItem.normalized(items)
        }

        items.append(.action(
            id: "rename-note",
            title: l10n[.rename],
            systemImage: "pencil",
            action: onBeginRename
        ))

        let moveTargets = moveDestinationItems(
            folders: folders,
            excludedPlainFolderId: note.folderId,
            linkedSubdirectoriesByFolderId: linkedSubdirectoriesByFolderId,
            onMove: { targetFolderId, subdir in
                if !subdir.isEmpty, let onMoveToSubfolder {
                    onMoveToSubfolder(targetFolderId, subdir)
                } else if let onMoveToSubfolder, targetFolderId == note.folderId {
                    onMoveToSubfolder(targetFolderId, "")
                } else {
                    onMoveToFolder(targetFolderId)
                }
            }
        )
        if !moveTargets.isEmpty {
            items.append(.submenu(
                id: "move-to-folder",
                title: l10n[.moveToFolder],
                systemImage: "folder",
                items: moveTargets
            ))
        }

        if note.isConflictLocalCopy, let onCompareConflict {
            items.append(.action(
                id: "compare-conflict",
                title: l10n[.twoVersionsCompare],
                systemImage: "arrow.left.arrow.right",
                action: onCompareConflict
            ))
        }

        if isSharedSpacesEnabled && note.remote != nil, let onOpenVersionHistory {
            items.append(.action(
                id: "version-history",
                title: l10n[.versionHistory],
                systemImage: "clock.arrow.circlepath",
                action: onOpenVersionHistory
            ))
        }

        if onCopyNoteContent != nil || onCopyNotePath != nil || onCreatePDF != nil {
            items.append(.separator)
            if let onCopyNoteContent {
                items.append(.action(
                    id: "copy-note-content",
                    title: l10n[.copyForAI],
                    systemImage: "doc.on.doc",
                    action: onCopyNoteContent
                ))
            }
            if let onCopyNotePath {
                items.append(.action(
                    id: "copy-note-path",
                    title: l10n[.copyFolderPath],
                    systemImage: "link",
                    action: onCopyNotePath
                ))
            }
            if let onCreatePDF {
                items.append(.action(
                    id: "create-pdf",
                    title: l10n[.createPDF],
                    systemImage: "doc.richtext",
                    action: onCreatePDF
                ))
            }
        }

        items.append(.separator)
        items.append(.action(
            id: "show-in-finder",
            title: l10n[.showInFinder],
            systemImage: "folder",
            action: onRevealInFinder
        ))

        let isInLinkedFinderProject = folders.first(where: { $0.id == note.folderId })?.isLinkedFinderProject == true
        let isUnlink = isInLinkedFinderProject || note.isExternalFile
        items.append(.separator)
        items.append(.action(
            id: isUnlink ? "unlink-note" : "delete-note",
            title: isUnlink ? l10n[.unlinkNote] : l10n[.deleteNote],
            systemImage: isUnlink ? "minus.circle" : "trash",
            isDestructive: !isUnlink,
            action: onDelete
        ))

        return SidebarMenuItem.normalized(items)
    }

    private static func moveDestinationItems(
        folders: [LibraryFolder],
        excludedPlainFolderId: String?,
        linkedSubdirectoriesByFolderId: [String: [String]],
        onMove: @escaping (String, String) -> Void
    ) -> [SidebarMenuItem] {
        var result: [SidebarMenuItem] = []

        for target in folders {
            let subdirs = (linkedSubdirectoriesByFolderId[target.id] ?? [])
                .sorted { FolderListing.finderOrder($0, $1) }
            if target.isLinkedFinderProject && !subdirs.isEmpty {
                var subitems: [SidebarMenuItem] = [
                    .action(
                        id: "move-folder-root-\(target.id)",
                        title: target.name,
                        systemImage: "folder",
                        action: { onMove(target.id, "") }
                    ),
                    .separator,
                ]
                for subdir in subdirs {
                    subitems.append(.action(
                        id: "move-subfolder-\(target.id)-\(subdir)",
                        title: subdir,
                        systemImage: "folder",
                        action: { onMove(target.id, subdir) }
                    ))
                }
                result.append(.submenu(
                    id: "move-folder-\(target.id)",
                    title: target.name,
                    systemImage: "folder",
                    items: subitems
                ))
            } else if target.id != excludedPlainFolderId {
                result.append(.action(
                    id: "move-folder-\(target.id)",
                    title: target.name,
                    systemImage: "folder",
                    action: { onMove(target.id, "") }
                ))
            }
        }

        return result
    }
}

// MARK: - Non-Intrusive Right-Click / Control-Click AppKit Overlay Modifier

/// Intercepts ONLY right-click (and Control+left-click) via `hitTest(_:)`, returning `nil`
/// for all other events so left-click, double-click rename, hover, scroll, and drag-and-drop
/// pass through completely untouched.
struct SidebarRightClickMenuModifier: ViewModifier {
    @Binding var isMenuOpen: Bool
    var isEnabled: Bool = true
    let itemsProvider: () -> [SidebarMenuItem]

    func body(content: Content) -> some View {
        content.overlay {
            SidebarRightClickCatcherView(
                isEnabled: isEnabled,
                itemsProvider: itemsProvider,
                onMenuOpenChange: { open in
                    if isMenuOpen != open {
                        isMenuOpen = open
                    }
                }
            )
        }
    }
}

extension View {
    func sidebarContextMenu(
        isOpen: Binding<Bool>,
        isEnabled: Bool = true,
        items: @escaping () -> [SidebarMenuItem]
    ) -> some View {
        modifier(SidebarRightClickMenuModifier(isMenuOpen: isOpen, isEnabled: isEnabled, itemsProvider: items))
    }
}

private struct SidebarRightClickCatcherView: NSViewRepresentable {
    let isEnabled: Bool
    let itemsProvider: () -> [SidebarMenuItem]
    let onMenuOpenChange: (Bool) -> Void

    func makeNSView(context: Context) -> RightClickCatcherNSView {
        let view = RightClickCatcherNSView()
        view.isEnabled = isEnabled
        view.itemsProvider = itemsProvider
        view.onMenuOpenChange = onMenuOpenChange
        return view
    }

    func updateNSView(_ nsView: RightClickCatcherNSView, context: Context) {
        nsView.isEnabled = isEnabled
        nsView.itemsProvider = itemsProvider
        nsView.onMenuOpenChange = onMenuOpenChange
    }

    final class RightClickCatcherNSView: NSView, NSMenuDelegate {
        var isEnabled: Bool = true
        var itemsProvider: () -> [SidebarMenuItem] = { [] }
        var onMenuOpenChange: ((Bool) -> Void)?
        private var activeMenu: NSMenu?

        override var isOpaque: Bool { false }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard isEnabled, let event = NSApp.currentEvent else { return nil }
            let isContextClick = event.type == .rightMouseDown
                || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
            guard isContextClick else { return nil }
            return super.hitTest(point)
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            guard isEnabled else { return nil }
            let items = itemsProvider()
            guard !items.isEmpty else { return nil }
            let menu = SidebarAppKitMenuBuilder.buildMenu(from: items)
            guard !menu.items.isEmpty else { return nil }
            menu.delegate = self
            activeMenu = menu
            return menu
        }

        override func rightMouseDown(with event: NSEvent) {
            if let menu = menu(for: event) {
                NSMenu.popUpContextMenu(menu, with: event, for: self)
                return
            }
            super.rightMouseDown(with: event)
        }

        override func mouseDown(with event: NSEvent) {
            if event.modifierFlags.contains(.control), let menu = menu(for: event) {
                NSMenu.popUpContextMenu(menu, with: event, for: self)
                return
            }
            super.mouseDown(with: event)
        }

        func menuWillOpen(_ menu: NSMenu) {
            onMenuOpenChange?(true)
        }

        func menuDidClose(_ menu: NSMenu) {
            onMenuOpenChange?(false)
            DispatchQueue.main.async { [weak self] in
                if self?.activeMenu === menu {
                    self?.activeMenu = nil
                }
            }
        }
    }
}

// MARK: - Native AppKit `⋯` Hover Menu Button

/// Hover `⋯` trigger button that pops up the EXACT SAME AppKit `NSMenu` as right-click,
/// anchored cleanly below the button while keeping the row highlighted until closed.
struct SidebarEllipsisMenuButton: View {
    @Binding var isMenuOpen: Bool
    let iconColor: Color
    let helpText: String
    let itemsProvider: () -> [SidebarMenuItem]

    @StateObject private var presenter = SidebarEllipsisMenuPresenter()

    var body: some View {
        Button {
            presenter.popUpMenu(items: itemsProvider()) { open in
                if isMenuOpen != open {
                    isMenuOpen = open
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(iconColor)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(helpText)
        .accessibilityLabel(helpText)
        .background(SidebarMenuAnchorRepresentable(presenter: presenter))
    }
}

private final class SidebarEllipsisMenuPresenter: NSObject, ObservableObject, NSMenuDelegate {
    weak var anchorView: NSView?
    private var onOpenChange: ((Bool) -> Void)?
    private var activeMenu: NSMenu?

    func popUpMenu(items: [SidebarMenuItem], onOpenChange: @escaping (Bool) -> Void) {
        guard let view = anchorView, !items.isEmpty else { return }
        let menu = SidebarAppKitMenuBuilder.buildMenu(from: items)
        guard !menu.items.isEmpty else { return }

        self.onOpenChange = onOpenChange
        self.activeMenu = menu
        menu.delegate = self

        onOpenChange(true)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.bounds.height + 4), in: view)
        onOpenChange(false)

        DispatchQueue.main.async { [weak self] in
            if self?.activeMenu === menu {
                self?.activeMenu = nil
            }
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        onOpenChange?(true)
    }

    func menuDidClose(_ menu: NSMenu) {
        onOpenChange?(false)
    }
}

private struct SidebarMenuAnchorRepresentable: NSViewRepresentable {
    let presenter: SidebarEllipsisMenuPresenter

    func makeNSView(context: Context) -> FlippedAnchorNSView {
        let view = FlippedAnchorNSView()
        presenter.anchorView = view
        return view
    }

    func updateNSView(_ nsView: FlippedAnchorNSView, context: Context) {
        presenter.anchorView = nsView
    }

    final class FlippedAnchorNSView: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
