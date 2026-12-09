import AppKit
import Foundation
import XCTest

final class SidebarContextMenuTests: XCTestCase {

    private var tempDirs: [URL] = []

    override func tearDownWithError() throws {
        for dir in tempDirs {
            try? FileManager.default.removeItem(at: dir)
        }
        tempDirs.removeAll()
    }

    private func makeScratchDir(prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClarityPad-Menu-\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempDirs.append(dir)
        return dir
    }

    private func makeL10n(_ language: AppLanguage = .english) throws -> (ClarityL10n, TemporaryDefaults) {
        let suite = try TemporaryDefaults("SidebarMenu-\(language.rawValue)")
        let l10n = ClarityL10n(defaults: suite.defaults)
        l10n.language = language
        return (l10n, suite)
    }

    /// Recursively asserts every non-separator `SidebarMenuItem` has a non-empty `systemImage`
    /// and every built AppKit `NSMenuItem` (including submenu parents & children) has a non-nil `NSImage`.
    private func assertEveryItemHasSFSymbol(
        items: [SidebarMenuItem],
        menu: NSMenu,
        context: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let normalized = SidebarMenuItem.normalized(items)
        XCTAssertEqual(menu.items.count, normalized.count, "\(context): built NSMenu count must match normalized items", file: file, line: line)
        XCTAssertFalse(menu.autoenablesItems, "\(context): NSMenu must disable autoenablesItems", file: file, line: line)

        for (idx, model) in normalized.enumerated() {
            let nsItem = menu.items[idx]
            switch model {
            case .separator:
                XCTAssertTrue(nsItem.isSeparatorItem, "\(context)[\(idx)] expected separator", file: file, line: line)

            case .action(let id, let title, let symbol, let isChecked, let isDestructive, let isEnabled, _):
                XCTAssertFalse(nsItem.isSeparatorItem, "\(context)[\(idx)] (\(id)) unexpected separator", file: file, line: line)
                XCTAssertFalse(symbol.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(context)[\(idx)] (\(id)) missing SF Symbol name", file: file, line: line)
                XCTAssertEqual(nsItem.title, title, "\(context)[\(idx)] (\(id)) title mismatch", file: file, line: line)
                XCTAssertNotNil(nsItem.image, "\(context)[\(idx)] (\(id)) NSMenuItem.image must be non-nil for symbol '\(symbol)'", file: file, line: line)
                XCTAssertEqual(nsItem.state, isChecked ? .on : .off, "\(context)[\(idx)] (\(id)) checkmark state mismatch", file: file, line: line)
                XCTAssertEqual(nsItem.isEnabled, isEnabled, "\(context)[\(idx)] (\(id)) enabled mismatch", file: file, line: line)
                if isDestructive {
                    XCTAssertNotNil(nsItem.attributedTitle, "\(context)[\(idx)] (\(id)) destructive item should style attributedTitle", file: file, line: line)
                } else {
                    XCTAssertTrue(nsItem.image?.isTemplate == true, "\(context)[\(idx)] (\(id)) non-destructive symbol must be template", file: file, line: line)
                }

            case .submenu(let id, let title, let symbol, let children):
                XCTAssertFalse(nsItem.isSeparatorItem, "\(context)[\(idx)] (\(id)) unexpected separator", file: file, line: line)
                XCTAssertFalse(symbol.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(context)[\(idx)] (\(id)) submenu parent missing SF Symbol name", file: file, line: line)
                XCTAssertEqual(nsItem.title, title, "\(context)[\(idx)] (\(id)) submenu title mismatch", file: file, line: line)
                XCTAssertNotNil(nsItem.image, "\(context)[\(idx)] (\(id)) submenu parent NSMenuItem.image must be non-nil for symbol '\(symbol)'", file: file, line: line)
                XCTAssertTrue(nsItem.image?.isTemplate == true, "\(context)[\(idx)] (\(id)) submenu symbol must be template", file: file, line: line)
                guard let submenu = nsItem.submenu else {
                    XCTFail("\(context)[\(idx)] (\(id)) missing submenu", file: file, line: line)
                    continue
                }
                assertEveryItemHasSFSymbol(items: children, menu: submenu, context: "\(context) > \(id)", file: file, line: line)
            }
        }
    }

    private func collectAllTitles(from items: [SidebarMenuItem]) -> [String] {
        var titles: [String] = []
        for item in items {
            switch item {
            case .action(_, let title, _, _, _, _, _):
                titles.append(title)
            case .submenu(_, let title, _, let children):
                titles.append(title)
                titles.append(contentsOf: collectAllTitles(from: children))
            case .separator:
                break
            }
        }
        return titles
    }

    private func structureTokens(_ items: [SidebarMenuItem]) -> [String] {
        items.map { item in
            if item.isSeparator { return "---" }
            return item.id ?? ""
        }
    }

    // MARK: - 1. Linked Finder Project Menu (Healthy & Missing)

    func testLinkedFinderProjectMenuOrderIconsSubmenuAndSafetyInvariants() throws {
        let (l10n, suite) = try makeL10n(.english)
        defer { suite.remove() }

        let now = Date()
        let linked = LibraryFolder(
            id: "fld_linked",
            name: "Physiology",
            order: 0,
            createdAt: now,
            updatedAt: now,
            linkedDirectoryPath: "/tmp/Physiology",
            sortOrder: .name,
            unlinkedNoteRelativePaths: ["hidden.md"]
        )

        var invoked: [String] = []
        let items = SidebarMenuFactory.projectMenuItems(
            folder: linked,
            isMissing: false,
            canDelete: false,
            openSuggestionsCount: 0,
            l10n: l10n,
            onCreateNote: { invoked.append("new-note") },
            onImportMarkdown: { invoked.append("import-md") },
            onLocateMissing: { invoked.append("locate") },
            onSetSortOrder: { invoked.append("sort:\($0.rawValue)") },
            onBeginRename: { invoked.append("rename") },
            onCopyLinkedPath: { invoked.append("copy-path") },
            onRelinkAllNotes: { invoked.append("show-unlinked") },
            onShowLinkedInFinder: { invoked.append("show-in-finder") },
            onRemoveFromSidebar: { invoked.append("remove-from-sidebar") }
        )
        let menu = SidebarAppKitMenuBuilder.buildMenu(from: items)
        assertEveryItemHasSFSymbol(items: items, menu: menu, context: "LinkedFinderProject")

        // Exact section order: creation | sort+actions | Show in Finder | Remove from Sidebar
        XCTAssertEqual(
            structureTokens(items),
            [
                "new-note",
                "import-md",
                "---",
                "sort-by",
                "rename-folder",
                "copy-path",
                "show-unlinked",
                "---",
                "show-in-finder",
                "---",
                "remove-from-sidebar",
            ]
        )

        // Sort by submenu checks active sortOrder (.name) and carries SF symbols on both entries
        let sortItem = try XCTUnwrap(menu.items.first(where: { $0.identifier?.rawValue == "sort-by" }))
        let sortSubmenu = try XCTUnwrap(sortItem.submenu)
        XCTAssertEqual(sortSubmenu.items.map { $0.identifier?.rawValue }, ["sort-date-modified", "sort-name"])
        XCTAssertEqual(sortSubmenu.items[0].state, .off)
        XCTAssertEqual(sortSubmenu.items[1].state, .on)

        // Never exposes forbidden items on linked Finder projects
        let allTitles = collectAllTitles(from: items)
        XCTAssertFalse(allTitles.contains(l10n[.deleteFolder]))
        XCTAssertFalse(allTitles.contains(l10n[.newSubfolder]))
        XCTAssertFalse(allTitles.contains(l10n[.moveToTrash]))
        XCTAssertFalse(allTitles.contains(l10n[.selectAllInProject]))

        // Verify AppKit ActionTrampoline invokes closures cleanly for top-level AND submenu items
        let importItem = try XCTUnwrap(menu.items.first(where: { $0.identifier?.rawValue == "import-md" }))
        _ = importItem.target?.perform(importItem.action, with: importItem)
        _ = sortSubmenu.items[0].target?.perform(sortSubmenu.items[0].action, with: sortSubmenu.items[0])
        let removeItem = try XCTUnwrap(menu.items.first(where: { $0.identifier?.rawValue == "remove-from-sidebar" }))
        _ = removeItem.target?.perform(removeItem.action, with: removeItem)
        XCTAssertEqual(invoked, ["import-md", "sort:dateModified", "remove-from-sidebar"])

        // Missing linked project shows Locate… at top instead of New Note / Import .md
        let missingItems = SidebarMenuFactory.projectMenuItems(
            folder: linked,
            isMissing: true,
            canDelete: false,
            openSuggestionsCount: 0,
            l10n: l10n,
            onCreateNote: nil,
            onImportMarkdown: nil,
            onLocateMissing: {},
            onSetSortOrder: { _ in },
            onBeginRename: {},
            onCopyLinkedPath: {},
            onShowLinkedInFinder: {},
            onRemoveFromSidebar: {}
        )
        let missingMenu = SidebarAppKitMenuBuilder.buildMenu(from: missingItems)
        assertEveryItemHasSFSymbol(items: missingItems, menu: missingMenu, context: "MissingLinkedProject")
        XCTAssertEqual(
            structureTokens(missingItems),
            [
                "locate-folder",
                "---",
                "sort-by",
                "rename-folder",
                "copy-path",
                "---",
                "show-in-finder",
                "---",
                "remove-from-sidebar",
            ]
        )
    }

    // MARK: - 2. Shared Project Menu (Owner & Member)

    func testSharedProjectMenuOrderIconsAndOwnerVsMemberDestructiveActions() throws {
        let (l10n, suite) = try makeL10n(.english)
        defer { suite.remove() }

        let now = Date()
        let ownerFolder = LibraryFolder(
            id: "fld_shared_owner",
            name: "Neuro Shared",
            order: 0,
            createdAt: now,
            updatedAt: now,
            sharedSpace: SharedSpaceConfig(owner: "akif", repo: "neuro", role: .owner, visibility: .private),
            sortOrder: .dateModified
        )
        let ownerItems = SidebarMenuFactory.projectMenuItems(
            folder: ownerFolder,
            isMissing: false,
            canDelete: false,
            openSuggestionsCount: 3,
            isSharedSpacesEnabled: true,
            l10n: l10n,
            onCreateNote: {},
            onImportMarkdown: {},
            onSetSortOrder: { _ in },
            onManageSpace: {},
            onReviewSuggestions: {},
            onCopySpaceForAI: {},
            onCopySpaceFolderPath: {},
            onSyncSpace: {},
            onBeginRename: {},
            onRelinkAllNotes: {},
            onRevealSharedInFinder: {},
            onStopSharingFolder: {},
            onLeaveSharedFolder: {},
            onDeleteFolder: {}
        )
        let ownerMenu = SidebarAppKitMenuBuilder.buildMenu(from: ownerItems)
        assertEveryItemHasSFSymbol(items: ownerItems, menu: ownerMenu, context: "SharedOwnerProject")
        XCTAssertEqual(
            structureTokens(ownerItems),
            [
                "new-note",
                "import-md",
                "---",
                "share-space",
                "review-suggestions",
                "sort-by",
                "use-with-ai",
                "sync-now",
                "rename-folder",
                "show-unlinked",
                "---",
                "show-in-finder",
                "---",
                "stop-sharing",
            ]
        )
        let ownerTitles = collectAllTitles(from: ownerItems)
        XCTAssertFalse(ownerTitles.contains(l10n[.deleteFolder]))
        XCTAssertFalse(ownerTitles.contains(l10n[.selectAllInProject]))
        XCTAssertFalse(ownerTitles.contains(l10n[.leaveFolder]))
        XCTAssertTrue(ownerItems.last?.isDestructive == true)

        // Member shared folder ends with Leave Folder… (never Delete Folder or Stop Sharing…)
        let memberFolder = LibraryFolder(
            id: "fld_shared_member",
            name: "Bio Shared",
            order: 1,
            createdAt: now,
            updatedAt: now,
            sharedSpace: SharedSpaceConfig(owner: "akif", repo: "bio", role: .editor, visibility: .private),
            sortOrder: .dateModified
        )
        let memberItems = SidebarMenuFactory.projectMenuItems(
            folder: memberFolder,
            isMissing: false,
            canDelete: false,
            openSuggestionsCount: 0,
            isSharedSpacesEnabled: true,
            l10n: l10n,
            onCreateNote: {},
            onImportMarkdown: {},
            onSetSortOrder: { _ in },
            onManageSpace: {},
            onCopySpaceForAI: {},
            onCopySpaceFolderPath: {},
            onSyncSpace: {},
            onBeginRename: {},
            onRevealSharedInFinder: {},
            onStopSharingFolder: {},
            onLeaveSharedFolder: {},
            onDeleteFolder: {}
        )
        let memberMenu = SidebarAppKitMenuBuilder.buildMenu(from: memberItems)
        assertEveryItemHasSFSymbol(items: memberItems, menu: memberMenu, context: "SharedMemberProject")
        XCTAssertEqual(memberItems.last?.id, "leave-folder")
        XCTAssertTrue(memberItems.last?.isDestructive == true)
        XCTAssertFalse(collectAllTitles(from: memberItems).contains(l10n[.deleteFolder]))
        XCTAssertFalse(collectAllTitles(from: memberItems).contains(l10n[.stopSharing]))
    }

    // MARK: - 3. Plain Local Project & Subfolder Menus

    func testPlainLocalProjectAndSubfolderMenusHaveCompleteIconsAndNoSelectAll() throws {
        let (l10n, suite) = try makeL10n(.english)
        defer { suite.remove() }

        let now = Date()
        let localFolder = LibraryFolder(id: "fld_local", name: "Archive", order: 0, createdAt: now, updatedAt: now)
        let localItems = SidebarMenuFactory.projectMenuItems(
            folder: localFolder,
            isMissing: false,
            canDelete: true,
            openSuggestionsCount: 0,
            isSharedSpacesEnabled: true,
            l10n: l10n,
            onCreateNote: {},
            onImportMarkdown: {},
            onSetSortOrder: { _ in },
            onShareAsSpace: {},
            onBeginRename: {},
            onDeleteFolder: {}
        )
        let localMenu = SidebarAppKitMenuBuilder.buildMenu(from: localItems)
        assertEveryItemHasSFSymbol(items: localItems, menu: localMenu, context: "PlainLocalProject")
        XCTAssertEqual(
            structureTokens(localItems),
            [
                "new-note",
                "import-md",
                "---",
                "sort-by",
                "share-folder",
                "rename-folder",
                "---",
                "delete-folder",
            ]
        )
        XCTAssertTrue(localItems.last?.isDestructive == true)
        XCTAssertFalse(collectAllTitles(from: localItems).contains(l10n[.selectAllInProject]))

        // Non-deletable local folder omits Delete Folder cleanly without trailing separator
        let protectedItems = SidebarMenuFactory.projectMenuItems(
            folder: localFolder,
            isMissing: false,
            canDelete: false,
            openSuggestionsCount: 0,
            isSharedSpacesEnabled: true,
            l10n: l10n,
            onCreateNote: {},
            onImportMarkdown: {},
            onSetSortOrder: { _ in },
            onShareAsSpace: {},
            onBeginRename: {},
            onDeleteFolder: {}
        )
        XCTAssertEqual(
            structureTokens(protectedItems),
            ["new-note", "import-md", "---", "sort-by", "share-folder", "rename-folder"]
        )

        // Subfolder menu: New Note + Import .md | Copy Path | Show in Finder | Unlink (`folder.badge.minus`) (NO Select All Notes)
        var didUnlinkSubfolder = false
        let subfolderItems = SidebarMenuFactory.subfolderMenuItems(
            l10n: l10n,
            onNewNote: {},
            onImportMarkdown: {},
            onCopyPath: {},
            onShowInFinder: {},
            onUnlink: { didUnlinkSubfolder = true }
        )
        let subfolderMenu = SidebarAppKitMenuBuilder.buildMenu(from: subfolderItems)
        assertEveryItemHasSFSymbol(items: subfolderItems, menu: subfolderMenu, context: "SubfolderMenu")
        XCTAssertEqual(
            structureTokens(subfolderItems),
            ["new-note", "import-md", "---", "copy-path", "---", "show-in-finder", "---", "unlink-subfolder"]
        )
        XCTAssertFalse(collectAllTitles(from: subfolderItems).contains(l10n[.selectAllInProject]))
        XCTAssertEqual(subfolderItems.last?.systemImage, "folder.badge.minus")
        XCTAssertFalse(subfolderItems.last?.isDestructive == true)
        let unlinkSubfolderItem = try XCTUnwrap(subfolderMenu.items.first(where: { $0.identifier?.rawValue == "unlink-subfolder" }))
        XCTAssertEqual(unlinkSubfolderItem.title, l10n[.unlinkNote])
        XCTAssertNotNil(unlinkSubfolderItem.image)
        _ = unlinkSubfolderItem.target?.perform(unlinkSubfolderItem.action, with: unlinkSubfolderItem)
        XCTAssertTrue(didUnlinkSubfolder)
    }

    // MARK: - 4. Tree Note Menu (Single Note with Subfolders + Bulk Selection)

    func testTreeNoteMenuIconsSubfolderMoveShowInFinderPlacementAndDeleteVsUnlink() throws {
        let (l10n, suite) = try makeL10n(.english)
        defer { suite.remove() }

        let now = Date()
        let linkedFolder = LibraryFolder(
            id: "fld_linked",
            name: "Course",
            order: 0,
            createdAt: now,
            updatedAt: now,
            linkedDirectoryPath: "/tmp/Course"
        )
        let localFolder = LibraryFolder(id: "fld_local", name: "Notes", order: 1, createdAt: now, updatedAt: now)
        let linkedNote = LibraryNote(
            id: "nte_1",
            folderId: linkedFolder.id,
            relativePath: "cardiac.md",
            title: "Cardiac",
            titleManual: true,
            kind: .markdownFile,
            order: 0,
            createdAt: now,
            updatedAt: now,
            byteSize: 10,
            contentHash: "abc",
            snippet: "",
            searchText: "Cardiac",
            externalFilePath: "/tmp/Course/cardiac.md",
            localIsConflictCopy: true
        )
        let localNote = LibraryNote(
            id: "nte_2",
            folderId: localFolder.id,
            relativePath: "Notes/local.md",
            title: "Local",
            titleManual: true,
            kind: .textNote,
            order: 0,
            createdAt: now,
            updatedAt: now,
            byteSize: 10,
            contentHash: "def",
            snippet: "",
            searchText: "Local"
        )

        var movedTarget: (String, String)?
        var didCreatePDF = false
        let linkedNoteItems = SidebarMenuFactory.treeNoteMenuItems(
            note: linkedNote,
            folders: [linkedFolder, localFolder],
            linkedSubdirectoriesByFolderId: [linkedFolder.id: ["Lectures", "Labs"]],
            l10n: l10n,
            onBeginRename: {},
            onMoveToFolder: { movedTarget = ($0, "") },
            onMoveToSubfolder: { movedTarget = ($0, $1) },
            onCompareConflict: {},
            onCopyNoteContent: {},
            onCopyNotePath: {},
            onCreatePDF: { didCreatePDF = true },
            onRevealInFinder: {},
            onDelete: {}
        )
        let linkedNoteMenu = SidebarAppKitMenuBuilder.buildMenu(from: linkedNoteItems)
        assertEveryItemHasSFSymbol(items: linkedNoteItems, menu: linkedNoteMenu, context: "LinkedTreeNote")
        XCTAssertEqual(
            structureTokens(linkedNoteItems),
            [
                "rename-note",
                "move-to-folder",
                "compare-conflict",
                "---",
                "copy-note-content",
                "copy-note-path",
                "create-pdf",
                "---",
                "show-in-finder",
                "---",
                "unlink-note",
            ]
        )
        XCTAssertFalse(linkedNoteItems.last?.isDestructive == true)
        XCTAssertEqual(linkedNoteItems.last?.systemImage, "minus.circle")

        // Verify Create PDF carries `doc.richtext` SF Symbol and invokes its closure cleanly
        let createPDFItem = try XCTUnwrap(linkedNoteMenu.items.first(where: { $0.identifier?.rawValue == "create-pdf" }))
        XCTAssertEqual(createPDFItem.title, l10n[.createPDF])
        XCTAssertNotNil(createPDFItem.image)
        _ = createPDFItem.target?.perform(createPDFItem.action, with: createPDFItem)
        XCTAssertTrue(didCreatePDF)

        // Verify Move to Folder includes nested subfolder action and invokes onMoveToSubfolder
        let moveSubmenu = try XCTUnwrap(linkedNoteMenu.items.first(where: { $0.identifier?.rawValue == "move-to-folder" })?.submenu)
        let courseSubmenu = try XCTUnwrap(moveSubmenu.items.first(where: { $0.identifier?.rawValue == "move-folder-fld_linked" })?.submenu)
        let lecturesItem = try XCTUnwrap(courseSubmenu.items.first(where: { $0.title == "Lectures" }))
        _ = lecturesItem.target?.perform(lecturesItem.action, with: lecturesItem)
        XCTAssertEqual(movedTarget?.0, linkedFolder.id)
        XCTAssertEqual(movedTarget?.1, "Lectures")

        // Plain local internal note ends with destructive Delete Note (`trash`)
        let localNoteItems = SidebarMenuFactory.treeNoteMenuItems(
            note: localNote,
            folders: [linkedFolder, localFolder],
            linkedSubdirectoriesByFolderId: [linkedFolder.id: ["Lectures"]],
            l10n: l10n,
            onBeginRename: {},
            onMoveToFolder: { _ in },
            onMoveToSubfolder: { _, _ in },
            onCopyNoteContent: {},
            onCopyNotePath: {},
            onRevealInFinder: {},
            onDelete: {}
        )
        let localNoteMenu = SidebarAppKitMenuBuilder.buildMenu(from: localNoteItems)
        assertEveryItemHasSFSymbol(items: localNoteItems, menu: localNoteMenu, context: "LocalTreeNote")
        XCTAssertEqual(localNoteItems.last?.id, "delete-note")
        XCTAssertEqual(localNoteItems.last?.systemImage, "trash")
        XCTAssertTrue(localNoteItems.last?.isDestructive == true)

        // Bulk selection menu has SF symbols on every item including nested move subfolders
        let bulkItems = SidebarMenuFactory.treeNoteMenuItems(
            note: linkedNote,
            folders: [linkedFolder, localFolder],
            linkedSubdirectoriesByFolderId: [linkedFolder.id: ["Lectures"]],
            isBulkSelected: true,
            selectedCount: 3,
            l10n: l10n,
            onBeginRename: {},
            onMoveToFolder: { _ in },
            onMoveSelectionToFolder: { _, _ in },
            onClearSelection: {},
            onRevealInFinder: {},
            onDelete: {},
            onDeleteSelection: {}
        )
        let bulkMenu = SidebarAppKitMenuBuilder.buildMenu(from: bulkItems)
        assertEveryItemHasSFSymbol(items: bulkItems, menu: bulkMenu, context: "BulkTreeNote")
        XCTAssertEqual(structureTokens(bulkItems), ["move-selection", "clear-selection", "---", "unlink-selection"])
    }

    // MARK: - 5. Sort Order Works Across Plain Local, Shared, AND Linked Folders

    @MainActor
    func testSetProjectSortOrderWorksForLocalAndSharedFoldersWithoutBreakingManualReorder() throws {
        let workspaceRoot = try makeScratchDir(prefix: "SortAllTypes")
        let store = LibraryStore(rootURL: workspaceRoot)

        let localFolder = store.createFolder(name: "Local Notes")
        let zNote = store.createNote(in: localFolder.id, title: "Zebra", content: "# Zebra\nOldest", kind: .markdownFile, titleManual: true)
        let aNote = store.createNote(in: localFolder.id, title: "Alpha", content: "# Alpha\nMiddle", kind: .markdownFile, titleManual: true)
        let mNote = store.createNote(in: localFolder.id, title: "Mid", content: "# Mid\nNewest", kind: .markdownFile, titleManual: true)

        let t1 = Date(timeIntervalSince1970: 1_700_000_000)
        let t2 = Date(timeIntervalSince1970: 1_700_001_000)
        let t3 = Date(timeIntervalSince1970: 1_700_002_000)
        if let idx = store.index.notes.firstIndex(where: { $0.id == zNote.id }) { store.index.notes[idx].updatedAt = t1 }
        if let idx = store.index.notes.firstIndex(where: { $0.id == aNote.id }) { store.index.notes[idx].updatedAt = t2 }
        if let idx = store.index.notes.firstIndex(where: { $0.id == mNote.id }) { store.index.notes[idx].updatedAt = t3 }

        // Manual drag-reorder still works undisturbed when setProjectSortOrder isn't called
        XCTAssertTrue(store.reorderNoteInFolder(mNote.id, toIndex: 0))
        XCTAssertEqual(store.cachedSortedNotesByFolder[localFolder.id]?.map(\.id), [mNote.id, zNote.id, aNote.id])

        // Sort by Name updates order and derived sidebar caches for local folders
        store.setProjectSortOrder(.name, for: localFolder.id)
        XCTAssertEqual(store.index.folders.first(where: { $0.id == localFolder.id })?.sortOrder, .name)
        XCTAssertEqual(store.sortedNotes(for: localFolder.id).map(\.title), ["Alpha", "Mid", "Zebra"])
        XCTAssertEqual(store.cachedSortedNotesByFolder[localFolder.id]?.map(\.title), ["Alpha", "Mid", "Zebra"])

        // Sort by Date modified updates order descending (Mid t3, Alpha t2, Zebra t1)
        store.setProjectSortOrder(.dateModified, for: localFolder.id)
        XCTAssertEqual(store.index.folders.first(where: { $0.id == localFolder.id })?.sortOrder, .dateModified)
        XCTAssertEqual(store.sortedNotes(for: localFolder.id).map(\.title), ["Mid", "Alpha", "Zebra"])
        XCTAssertEqual(store.cachedSortedNotesByFolder[localFolder.id]?.map(\.title), ["Mid", "Alpha", "Zebra"])

        // Re-applying Date modified after timestamps change re-sorts cleanly even when sortOrder was already .dateModified
        XCTAssertTrue(store.reorderNoteInFolder(zNote.id, toIndex: 0))
        if let idx = store.index.notes.firstIndex(where: { $0.id == zNote.id }) { store.index.notes[idx].updatedAt = t1 }
        XCTAssertEqual(store.sortedNotes(for: localFolder.id).map(\.title), ["Zebra", "Mid", "Alpha"])
        store.setProjectSortOrder(.dateModified, for: localFolder.id)
        XCTAssertEqual(store.sortedNotes(for: localFolder.id).map(\.title), ["Mid", "Alpha", "Zebra"])

        // Also verify Shared folders sort cleanly by Name and Date modified
        var sharedFolder = store.createFolder(name: "Shared Course")
        let s1 = store.createNote(in: sharedFolder.id, title: "Zygote", content: "# Zygote", kind: .markdownFile, titleManual: true)
        let s2 = store.createNote(in: sharedFolder.id, title: "Axon", content: "# Axon", kind: .markdownFile, titleManual: true)
        if let fIdx = store.index.folders.firstIndex(where: { $0.id == sharedFolder.id }) {
            store.index.folders[fIdx].sharedSpace = SharedSpaceConfig(owner: "akif", repo: "shared-course", role: .owner, visibility: .private)
            sharedFolder = store.index.folders[fIdx]
        }
        if let idx = store.index.notes.firstIndex(where: { $0.id == s1.id }) { store.index.notes[idx].updatedAt = t3 }
        if let idx = store.index.notes.firstIndex(where: { $0.id == s2.id }) { store.index.notes[idx].updatedAt = t1 }

        store.setProjectSortOrder(.name, for: sharedFolder.id)
        XCTAssertEqual(store.sortedNotes(for: sharedFolder.id).map(\.title), ["Axon", "Zygote"])
        XCTAssertEqual(store.cachedSortedNotesByFolder[sharedFolder.id]?.map(\.title), ["Axon", "Zygote"])

        store.setProjectSortOrder(.dateModified, for: sharedFolder.id)
        XCTAssertEqual(store.sortedNotes(for: sharedFolder.id).map(\.title), ["Zygote", "Axon"])
        XCTAssertEqual(store.cachedSortedNotesByFolder[sharedFolder.id]?.map(\.title), ["Zygote", "Axon"])

        // Persists across relaunch
        store.flushPendingSaves()
        let relaunched = LibraryStore(rootURL: workspaceRoot, preloadActiveNote: false)
        XCTAssertEqual(relaunched.sortedNotes(for: localFolder.id).map(\.title), ["Mid", "Alpha", "Zebra"])
        XCTAssertEqual(relaunched.sortedNotes(for: sharedFolder.id).map(\.title), ["Zygote", "Axon"])
    }

    // MARK: - 6. UI Wiring & Tahoe Liquid Glass Share Button Parity

    func testSidebarSingleMenuEngineAndTahoeCapsuleShareButtonParity() throws {
        let clarityPadDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("ClarityPad", isDirectory: true)
        let viewsDir = clarityPadDir.appendingPathComponent("Views", isDirectory: true)
        let libraryDir = clarityPadDir.appendingPathComponent("Library", isDirectory: true)

        let foldersSource = try String(contentsOf: viewsDir.appendingPathComponent("LibraryFoldersColumnView.swift"), encoding: .utf8)
        let notesColumnSource = try String(contentsOf: viewsDir.appendingPathComponent("LibraryNotesColumnView.swift"), encoding: .utf8)
        let menuEngineSource = try String(contentsOf: viewsDir.appendingPathComponent("SidebarContextMenu.swift"), encoding: .utf8)
        let workspaceSource = try String(contentsOf: viewsDir.appendingPathComponent("LibraryWorkspaceView.swift"), encoding: .utf8)
        let themeSource = try String(contentsOf: libraryDir.appendingPathComponent("ClarityGlassTheme.swift"), encoding: .utf8)
        let shareSource = try String(contentsOf: viewsDir.appendingPathComponent("ShareSpaceSheet.swift"), encoding: .utf8)

        // Zero non-existent SF Symbol `"link.badge.minus"` anywhere in sidebar menus
        XCTAssertFalse(foldersSource.contains("link.badge.minus"))
        XCTAssertFalse(notesColumnSource.contains("link.badge.minus"))
        XCTAssertFalse(menuEngineSource.contains("link.badge.minus"))

        // Single shared AppKit menu engine — zero SwiftUI .contextMenu or divergent popovers in sidebar rows
        XCTAssertFalse(foldersSource.contains(".contextMenu {"))
        XCTAssertFalse(foldersSource.contains("folderActionsPopoverContent"))
        XCTAssertFalse(foldersSource.contains("noteActionsPopoverContent"))
        XCTAssertFalse(foldersSource.contains("subfolderActionsPopoverContent"))
        XCTAssertFalse(foldersSource.contains("l10n[.selectAllInProject]"))
        XCTAssertTrue(foldersSource.contains("SidebarMenuFactory.projectMenuItems("))
        XCTAssertTrue(foldersSource.contains("SidebarMenuFactory.subfolderMenuItems("))
        XCTAssertTrue(foldersSource.contains("SidebarMenuFactory.treeNoteMenuItems("))
        XCTAssertTrue(foldersSource.contains("SidebarEllipsisMenuButton("))
        XCTAssertTrue(foldersSource.contains(".sidebarContextMenu("))
        // Subfolder unlink + hasUnlinkedItems + Create PDF wiring
        XCTAssertTrue(foldersSource.contains("onUnlinkSubfolder:"))
        XCTAssertTrue(foldersSource.contains("folder.hasUnlinkedItems"))
        XCTAssertTrue(foldersSource.contains("onCreatePDF: onSendCopyPDF"))
        XCTAssertTrue(workspaceSource.contains("onUnlinkSubfolder:"))
        XCTAssertTrue(workspaceSource.contains("store.unlinkSubfolder(inFolderId: folderId, subfolderRelativePath: subdir)"))
        // Instant 0ms expand/collapse: zero .onTapGesture(count: 2) delay & zero 140ms animation lag
        XCTAssertFalse(foldersSource.contains(".onTapGesture(count: 2)"))
        XCTAssertFalse(foldersSource.contains("withAnimation(.easeOut(duration: 0.14))"))
        XCTAssertTrue(foldersSource.contains("tx.disablesAnimations = true"))
        XCTAssertTrue(foldersSource.contains("NSApp.currentEvent?.clickCount"))
        // Bottom sidebar footer Settings gear button
        XCTAssertTrue(foldersSource.contains("SidebarSettingsButton("))
        XCTAssertTrue(foldersSource.contains("accessibilityIdentifier(\"sidebar-settings-button\")"))
        XCTAssertTrue(foldersSource.contains("Image(systemName: \"gearshape\")"))
        XCTAssertTrue(foldersSource.contains("@Environment(\\.openSettings)"))
        // Hardened sendCopyPDF reads contentForNote + shows toast on empty note
        XCTAssertTrue(workspaceSource.contains("store.contentForNote(id: note.id)"))
        XCTAssertTrue(workspaceSource.contains("showToast(l10n[.emptyNote])"))
        // Cmd+A keyboard monitor remains intact
        XCTAssertTrue(foldersSource.contains("SidebarKeyboardMonitorView("))
        XCTAssertTrue(foldersSource.contains("performSelectAllInCurrentScope()"))

        // Standalone compose (`square.and.pencil`) hover buttons removed from FolderRowView & LinkedSubfolderRowView
        XCTAssertFalse(foldersSource.contains("Image(systemName: \"square.and.pencil\")"))

        // Direct per-project / per-subfolder Import .md wired through LibraryWorkspaceView
        XCTAssertTrue(workspaceSource.contains("onImportMarkdownInFolder:"))
        XCTAssertTrue(workspaceSource.contains("onImportMarkdownInSubfolder:"))
        XCTAssertTrue(workspaceSource.contains("private func runImportPanel(intoFolderId folderId: String, subfolderRelativePath: String = \"\")"))

        // Tahoe Liquid Glass capsule parity for Share button (36pt height + glassEffect + accessible tint)
        XCTAssertTrue(themeSource.contains("func clarityTahoeCapsuleGlass(palette: ClarityGlassPalette, isActive: Bool = false, isPressed: Bool = false)"))
        XCTAssertTrue(themeSource.contains(".background(isActive ? palette.accentSurface.opacity(0.60) : Color.clear, in: Capsule())"))
        XCTAssertTrue(themeSource.contains(".glassEffect(.regular.interactive(), in: Capsule())"))

        let shareStyleRange = try XCTUnwrap(workspaceSource.range(of: "struct ClarityToolbarShareButtonStyle: ButtonStyle"))
        let nextTypeRange = try XCTUnwrap(workspaceSource.range(of: "private struct LibraryToolbarSaveStatusView", range: shareStyleRange.upperBound..<workspaceSource.endIndex))
        let shareStyleBlock = String(workspaceSource[shareStyleRange.lowerBound..<nextTypeRange.lowerBound])
        XCTAssertTrue(shareStyleBlock.contains(".frame(minHeight: 36, maxHeight: 36)"))
        XCTAssertTrue(shareStyleBlock.contains(".clarityTahoeCapsuleGlass(palette: palette, isActive: isShared, isPressed: configuration.isPressed)"))
        XCTAssertTrue(shareStyleBlock.contains(".foregroundStyle(isShared ? palette.accentText : palette.textPrimary)"))

        // SpaceUnifiedShareHubButton syncing & offline indicators use accessible contrast over translucent glass
        let hubRange = try XCTUnwrap(shareSource.range(of: "struct SpaceUnifiedShareHubButton: View"))
        let hubBlock = String(shareSource[hubRange.lowerBound..<shareSource.endIndex])
        XCTAssertTrue(hubBlock.contains("case .syncing: return palette.accentText"))
        XCTAssertTrue(hubBlock.contains("case .offline: return palette.textMuted"))
        XCTAssertTrue(hubBlock.contains(".tint(palette.accentText)"))
    }
}
