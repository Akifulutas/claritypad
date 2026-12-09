import Foundation
import XCTest

final class FinderWritePathTests: XCTestCase {

    private var tempDirs: [URL] = []

    override func tearDownWithError() throws {
        for dir in tempDirs {
            try? FileManager.default.removeItem(at: dir)
        }
        tempDirs.removeAll()
    }

    private func makeScratchDir(prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClarityPad-F2-\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempDirs.append(dir)
        return dir
    }

    private func writeUTF8(_ content: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(content.utf8).write(to: url, options: .atomic)
    }

    private func readUTF8(_ url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(String(data: data, encoding: .utf8))
    }

    // MARK: - F2.1 New Note Creation & Single-Shot Heading Rename on First Leave

    @MainActor
    func testUntitledCreationCollisionAndSingleShotHeadingDerivation() async throws {
        let workspaceRoot = try makeScratchDir(prefix: "F21-Work")
        let projectDir = try makeScratchDir(prefix: "F21-Proj")
        try FileManager.default.createDirectory(
            at: projectDir.appendingPathComponent("Neuro", isDirectory: true),
            withIntermediateDirectories: true
        )
        // Pre-seed a colliding heading file so collision numbering is exercised too.
        try writeUTF8("# Renal Physiology\n\nExisting note.", to: projectDir.appendingPathComponent("Renal Physiology.md"))

        let store = LibraryStore(rootURL: workspaceRoot)
        let folder = store.openLinkedProject(at: projectDir)
        _ = await store.rescanLinkedProjectNow(folder.id)

        // 1. Clicking [✎] creates Untitled.md on disk and leaves it named Untitled.md while editing & flushing.
        let note1 = try XCTUnwrap(store.createNote(in: folder.id, content: "", promptForSaveOnLeave: true))
        XCTAssertEqual(note1.relativePath, "Untitled.md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: projectDir.appendingPathComponent("Untitled.md").path))

        store.updateActiveNoteContent("# Renal Physiology\n\nGlomerular filtration rate.")
        store.flushPendingSaves()
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: projectDir.appendingPathComponent("Untitled.md").path),
            "Typing & debounced saves must keep Untitled.md stable while editing"
        )
        XCTAssertEqual(
            try readUTF8(projectDir.appendingPathComponent("Untitled.md")),
            "# Renal Physiology\n\nGlomerular filtration rate."
        )

        // 2. First leave (creating/selecting another note) derives filename ONCE from first heading (collision-safe).
        let note2 = try XCTUnwrap(store.createLinkedNote(inFolderId: folder.id, subfolderRelativePath: "Neuro", select: true))
        XCTAssertFalse(FileManager.default.fileExists(atPath: projectDir.appendingPathComponent("Untitled.md").path))
        let renamedURL = projectDir.appendingPathComponent("Renal Physiology 2.md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: renamedURL.path))
        let refreshed1 = try XCTUnwrap(store.index.notes.first(where: { $0.id == note1.id }))
        XCTAssertEqual(refreshed1.relativePath, "Renal Physiology 2.md")
        XCTAssertEqual(refreshed1.title, "Renal Physiology")

        // 3. Note 2 created inside subfolder starts at Neuro/Untitled.md, derives Neuro/Brainstem.md on leave.
        XCTAssertEqual(note2.relativePath, "Neuro/Untitled.md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: projectDir.appendingPathComponent("Neuro/Untitled.md").path))
        store.updateActiveNoteContent("## Brainstem Tracts\n\nCorticospinal pathway.")
        store.selectNote(refreshed1.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: projectDir.appendingPathComponent("Neuro/Untitled.md").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: projectDir.appendingPathComponent("Neuro/Brainstem Tracts.md").path))

        // 4. Plain-prose untitled note without heading stays Untitled.md when left, and never re-derives later.
        try writeUTF8("# Preexisting Untitled", to: projectDir.appendingPathComponent("Untitled.md"))
        let note3 = try XCTUnwrap(store.createNote(in: folder.id, content: "", promptForSaveOnLeave: true))
        XCTAssertEqual(note3.relativePath, "Untitled 2.md")
        store.updateActiveNoteContent("Plain prose with no markdown heading at all.")
        store.selectNote(refreshed1.id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: projectDir.appendingPathComponent("Untitled 2.md").path))

        // Re-select note3, add a heading later, leave again -> single-shot already consumed!
        store.selectNote(note3.id)
        store.updateActiveNoteContent("# Added Later\nShould not retroactively rename.")
        store.selectNote(refreshed1.id)
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: projectDir.appendingPathComponent("Untitled 2.md").path),
            "Auto-rename must run at most once on first leave"
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: projectDir.appendingPathComponent("Added Later.md").path))
    }

    // MARK: - F2.2 Coordinated Auto-Save & Alternating External Edits (Zero Self-Echo / Zero Data Loss)

    @MainActor
    func testDebouncedAndFlushedSavesWithAlternatingExternalEditsZeroEchoOrDataLoss() async throws {
        let workspaceRoot = try makeScratchDir(prefix: "F22-Work")
        let projectDir = try makeScratchDir(prefix: "F22-Proj")
        let docURL = projectDir.appendingPathComponent("shared-doc.md")
        try writeUTF8("# Shared Doc\nInitial", to: docURL)

        let store = LibraryStore(rootURL: workspaceRoot)
        let folder = store.openLinkedProject(at: projectDir)
        _ = await store.rescanLinkedProjectNow(folder.id)

        let note = try XCTUnwrap(store.index.notes.first(where: { $0.folderId == folder.id && $0.relativePath == "shared-doc.md" }))
        store.selectNote(note.id)

        for step in 0..<10 {
            // Internal edit via store -> flushes atomically and records self-write in SelfWriteLedger.
            let internalText = "# Shared Doc\nInternal write \(step)"
            store.updateActiveNoteContent(internalText)
            store.flushPendingSaves()

            XCTAssertEqual(try readUTF8(docURL), internalText)
            let updatedNote = try XCTUnwrap(store.index.notes.first(where: { $0.id == note.id }))
            XCTAssertTrue(
                store.fileSystem.ledger.shouldIgnoreWatcherEvent(path: docURL.path, currentContentHash: updatedNote.contentHash),
                "Internal flush at step \(step) must be recorded in SelfWriteLedger"
            )

            // Rescan immediately: must neither revert nor corrupt internal write.
            _ = await store.rescanLinkedProjectNow(folder.id)
            XCTAssertEqual(store.activeContent, internalText)
            XCTAssertEqual(try readUTF8(docURL), internalText)

            // Clean external edit on disk -> reloads live into open clean editor.
            let externalText = "# Shared Doc\nExternal write \(step)"
            try writeUTF8(externalText, to: docURL)
            _ = await store.rescanLinkedProjectNow(folder.id)
            XCTAssertEqual(store.activeContent, externalText)
            XCTAssertEqual(try readUTF8(docURL), externalText)
        }
    }

    // MARK: - F2.3 Rename (incl. Case-Only), Move Across Projects/Subfolders, Delete to Trash + Undo

    @MainActor
    func testRenameCaseOnlyMoveAcrossFoldersAndSubfoldersAndTrashUndo() async throws {
        let workspaceRoot = try makeScratchDir(prefix: "F23-Work")
        let projADir = try makeScratchDir(prefix: "F23-ProjA")
        let projBDir = try makeScratchDir(prefix: "F23-ProjB")
        try FileManager.default.createDirectory(at: projADir.appendingPathComponent("SubA", isDirectory: true), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: projBDir.appendingPathComponent("SubB", isDirectory: true), withIntermediateDirectories: true)
        try writeUTF8("# Test Note\nHello from A.", to: projADir.appendingPathComponent("test.md"))

        let store = LibraryStore(rootURL: workspaceRoot)
        let workFolder = store.createFolder(name: "Workspace", select: false)
        let projA = store.openLinkedProject(at: projADir)
        let projB = store.openLinkedProject(at: projBDir)
        _ = await store.rescanLinkedProjectNow(projA.id)
        _ = await store.rescanLinkedProjectNow(projB.id)

        let note = try XCTUnwrap(store.index.notes.first(where: { $0.folderId == projA.id && $0.relativePath == "test.md" }))

        // 1. Case-only rename test.md -> Test.md (must update actual directory entry case even on case-insensitive APFS).
        XCTAssertTrue(store.renameNote(note.id, to: "Test"))
        let rootEntries = try FileManager.default.contentsOfDirectory(atPath: projADir.path)
        XCTAssertTrue(rootEntries.contains("Test.md"), "Directory entry must reflect uppercase T, got \(rootEntries)")
        XCTAssertFalse(rootEntries.contains("test.md"))
        XCTAssertEqual(store.index.notes.first(where: { $0.id == note.id })?.relativePath, "Test.md")

        // 2. Move root -> subfolder within same project, then back to root.
        XCTAssertTrue(store.moveNoteToLinkedDestination(note.id, toFolder: projA.id, subfolderRelativePath: "SubA"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: projADir.appendingPathComponent("SubA/Test.md").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: projADir.appendingPathComponent("Test.md").path))
        XCTAssertEqual(store.index.notes.first(where: { $0.id == note.id })?.relativePath, "SubA/Test.md")

        XCTAssertTrue(store.moveNote(note.id, toFolder: projA.id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: projADir.appendingPathComponent("Test.md").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: projADir.appendingPathComponent("SubA/Test.md").path))

        // 3. Move across two linked projects into SubB.
        XCTAssertTrue(store.moveNoteToLinkedDestination(note.id, toFolder: projB.id, subfolderRelativePath: "SubB"))
        let projBFile = projBDir.appendingPathComponent("SubB/Test.md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: projBFile.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: projADir.appendingPathComponent("Test.md").path))
        XCTAssertEqual(store.index.notes.first(where: { $0.id == note.id })?.folderId, projB.id)
        XCTAssertEqual(store.index.notes.first(where: { $0.id == note.id })?.relativePath, "SubB/Test.md")

        // 4. Move from regular workspace folder into linked project root.
        let workNote = try XCTUnwrap(store.createNote(in: workFolder.id, title: "WorkspaceOrigin", content: "# WorkspaceOrigin\nMoved in.", promptForSaveOnLeave: false))
        XCTAssertTrue(store.moveNote(workNote.id, toFolder: projA.id))
        XCTAssertEqual(store.index.notes.first(where: { $0.id == workNote.id })?.folderId, projA.id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: projADir.appendingPathComponent("WorkspaceOrigin.md").path))

        // 5. Unlink note in linked project removes only sidebar link, NEVER deletes Finder file,
        // stays hidden across FSEvents rescans via `unlinkedNoteRelativePaths`, and restores via Undo or Relink.
        let diskBytesBefore = try Data(contentsOf: projBFile)
        XCTAssertTrue(store.deleteNote(note.id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: projBFile.path), "Finder file must NEVER be deleted on unlink")
        XCTAssertEqual(try Data(contentsOf: projBFile), diskBytesBefore)
        XCTAssertFalse(store.index.notes.contains(where: { $0.id == note.id }))
        XCTAssertNotNil(store.activeUndo)

        // Rescanning must NOT resurrect the unlinked file while unlinked.
        _ = await store.rescanLinkedProjectNow(projB.id)
        XCTAssertFalse(store.index.notes.contains(where: { $0.folderId == projB.id && $0.relativePath == "SubB/Test.md" }))

        XCTAssertTrue(store.undoLastDestructiveAction())
        XCTAssertTrue(FileManager.default.fileExists(atPath: projBFile.path))
        XCTAssertEqual(try readUTF8(projBFile), "# Test Note\nHello from A.")
        XCTAssertTrue(store.index.notes.contains(where: { $0.id == note.id && $0.folderId == projB.id }))

        // After Undo expires (or dismissing undo), re-unlinking + relinkAllNotes restores the note cleanly.
        store.dismissUndo()
        XCTAssertTrue(store.deleteNote(note.id))
        XCTAssertFalse(store.index.notes.contains(where: { $0.folderId == projB.id && $0.relativePath == "SubB/Test.md" }))
        XCTAssertTrue(store.relinkAllNotes(inFolderId: projB.id))
        _ = await store.rescanLinkedProjectNow(projB.id)
        XCTAssertTrue(store.index.notes.contains(where: { $0.folderId == projB.id && $0.relativePath == "SubB/Test.md" }))
    }

    @MainActor
    func testCreateNoteInChosenFinderURLAndImportIntoLinkedDestination() async throws {
        let workspaceRoot = try makeScratchDir(prefix: "F2Import-Work")
        let pickerDir = try makeScratchDir(prefix: "F2Import-ChosenDir")
        let projDir = try makeScratchDir(prefix: "F2Import-Proj")
        let externalSourceDir = try makeScratchDir(prefix: "F2Import-Src")

        let subDir = projDir.appendingPathComponent("Lectures", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        let incomingFile = externalSourceDir.appendingPathComponent("Cardio.md")
        try writeUTF8("# Cardiac Output\nCO = HR * SV", to: incomingFile)
        let alreadyInsideFile = subDir.appendingPathComponent("AlreadyHere.md")
        try writeUTF8("# Already Here\nIn-place content", to: alreadyInsideFile)

        let store = LibraryStore(rootURL: workspaceRoot)

        // 1. Choosing a brand-new Finder file URL pins parent Finder folder and creates `.md` cleanly.
        let chosenFileURL = pickerDir.appendingPathComponent("First Finder Note.md")
        let created = try XCTUnwrap(store.createNoteInChosenFinderURL(chosenFileURL, initialContent: "# Finder Picked\nSaved directly in Finder."))
        XCTAssertTrue(FileManager.default.fileExists(atPath: chosenFileURL.path))
        XCTAssertEqual(store.index.activeNoteId, created.id)
        XCTAssertEqual(store.index.folders.filter(\.isLinkedFinderProject).count, 1)

        // 2. Importing into a specific linked project subfolder copies external files inside and selects last imported.
        let proj = store.openLinkedProject(at: projDir, select: false)
        _ = await store.rescanLinkedProjectNow(proj.id)
        let summary = await store.importURLsIntoLinkedDestination(
            [incomingFile, alreadyInsideFile],
            intoFolderId: proj.id,
            subfolderRelativePath: "Lectures",
            selectLastImported: true
        )
        XCTAssertGreaterThanOrEqual(summary.importedCount, 1)
        let copiedDest = subDir.appendingPathComponent("Cardio.md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: copiedDest.path))
        XCTAssertEqual(try readUTF8(copiedDest), "# Cardiac Output\nCO = HR * SV")
        XCTAssertTrue(FileManager.default.fileExists(atPath: incomingFile.path), "Original imported source stays untouched in Downloads/source")
        XCTAssertEqual(store.activeNote?.relativePath, "Lectures/AlreadyHere.md")
        // Verify no duplicate copy `- 2` was created for the file already inside the destination subfolder.
        let lectureEntries = try FileManager.default.contentsOfDirectory(atPath: subDir.path)
        XCTAssertEqual(Set(lectureEntries), Set(["Cardio.md", "AlreadyHere.md"]))
    }

    // MARK: - F2.4 Creating Real Subfolders on Disk

    @MainActor
    func testCreateSubfolderOnDiskAndCollisions() async throws {
        let workspaceRoot = try makeScratchDir(prefix: "F24-Work")
        let projectDir = try makeScratchDir(prefix: "F24-Proj")

        let store = LibraryStore(rootURL: workspaceRoot)
        let folder = store.openLinkedProject(at: projectDir)
        _ = await store.rescanLinkedProjectNow(folder.id)

        let first = try XCTUnwrap(store.createSubfolder(named: "Lectures", inFolderId: folder.id))
        XCTAssertEqual(first, "Lectures")
        var isDir: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: projectDir.appendingPathComponent("Lectures").path, isDirectory: &isDir) && isDir.boolValue)

        let second = try XCTUnwrap(store.createSubfolder(named: "Lectures", inFolderId: folder.id))
        XCTAssertEqual(second, "Lectures 2")
        XCTAssertTrue(FileManager.default.fileExists(atPath: projectDir.appendingPathComponent("Lectures 2").path))

        let nested = try XCTUnwrap(store.createSubfolder(named: "Week 01", inFolderId: folder.id, parentRelativePath: "Lectures"))
        XCTAssertEqual(nested, "Lectures/Week 01")
        XCTAssertTrue(FileManager.default.fileExists(atPath: projectDir.appendingPathComponent("Lectures/Week 01").path))
        let listed = store.linkedProjectSubdirectories[folder.id] ?? []
        XCTAssertTrue(listed.contains("Lectures"))
        XCTAssertTrue(listed.contains("Lectures 2"))
        XCTAssertTrue(listed.contains("Lectures/Week 01"))
    }

    // MARK: - F2.5 Dirty Editor Conflict Preserves Both Versions & Resolves Cleanly

    @MainActor
    func testExternalEditConflictWhileDirtyPreservesBothVersionsAndResolves() async throws {
        let workspaceRoot = try makeScratchDir(prefix: "F25-Work")
        let projectDir = try makeScratchDir(prefix: "F25-Proj")
        let targetURL = projectDir.appendingPathComponent("notes.md")
        try writeUTF8("# Notes\nBase content", to: targetURL)

        let store = LibraryStore(rootURL: workspaceRoot)
        let folder = store.openLinkedProject(at: projectDir)
        _ = await store.rescanLinkedProjectNow(folder.id)

        let orig = try XCTUnwrap(store.index.notes.first(where: { $0.folderId == folder.id && $0.relativePath == "notes.md" }))
        store.selectNote(orig.id)

        // Dirty editor WITHOUT flushing -> external change lands on disk.
        let unsavedText = "# Notes\nMy unsaved editor version"
        store.updateActiveNoteContent(unsavedText)

        let externalText = "# Notes\nExternal collaborator edit"
        try writeUTF8(externalText, to: targetURL)
        _ = await store.rescanLinkedProjectNow(folder.id)

        // Editor text preserved verbatim; active note switched to sibling conflict copy.
        XCTAssertEqual(store.activeContent, unsavedText)
        let sibling = try XCTUnwrap(store.activeNote)
        XCTAssertNotEqual(sibling.id, orig.id)
        XCTAssertTrue(sibling.localIsConflictCopy)
        XCTAssertTrue(sibling.relativePath.hasPrefix("notes (my version, "), "Expected conflict sibling name, got \(sibling.relativePath)")
        let siblingURL = projectDir.appendingPathComponent(sibling.relativePath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: siblingURL.path))
        XCTAssertEqual(try readUTF8(siblingURL), unsavedText)
        XCTAssertEqual(try readUTF8(targetURL), externalText)

        let pair = try XCTUnwrap(store.conflictPair(forNoteId: sibling.id))
        XCTAssertEqual(pair.remoteNoteId, orig.id)
        XCTAssertEqual(pair.localCopyNoteId, sibling.id)
        XCTAssertEqual(pair.localContent, unsavedText)
        XCTAssertEqual(pair.remoteContent, externalText)

        // Subsequent rescan must keep conflict flags intact.
        _ = await store.rescanLinkedProjectNow(folder.id)
        XCTAssertNotNil(store.conflictPair(forNoteId: sibling.id))

        // Resolution 1: Keep both -> both files remain on disk, conflict cleared.
        try await store.resolveConflict(noteId: orig.id, resolution: .keepBoth)
        XCTAssertNil(store.conflictPair(forNoteId: sibling.id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: targetURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: siblingURL.path))

        // Resolution 2: Keep mine -> overwrites original file on disk and trashes sibling.
        let mineURL = projectDir.appendingPathComponent("mine.md")
        try writeUTF8("# Mine\nOriginal", to: mineURL)
        _ = await store.rescanLinkedProjectNow(folder.id)
        let mineNote = try XCTUnwrap(store.index.notes.first(where: { $0.relativePath == "mine.md" }))
        store.selectNote(mineNote.id)
        store.updateActiveNoteContent("# Mine\nChosen mine")
        try writeUTF8("# Mine\nReplaced on disk", to: mineURL)
        _ = await store.rescanLinkedProjectNow(folder.id)
        let mineSibling = try XCTUnwrap(store.activeNote)
        let mineSiblingURL = projectDir.appendingPathComponent(mineSibling.relativePath)
        try await store.resolveConflict(noteId: mineNote.id, resolution: .keepMine)
        XCTAssertEqual(try readUTF8(mineURL), "# Mine\nChosen mine")
        XCTAssertFalse(FileManager.default.fileExists(atPath: mineSiblingURL.path))

        // Resolution 3: Keep theirs -> keeps external disk content and trashes sibling.
        let theirsURL = projectDir.appendingPathComponent("theirs.md")
        try writeUTF8("# Theirs\nOriginal", to: theirsURL)
        _ = await store.rescanLinkedProjectNow(folder.id)
        let theirsNote = try XCTUnwrap(store.index.notes.first(where: { $0.relativePath == "theirs.md" }))
        store.selectNote(theirsNote.id)
        store.updateActiveNoteContent("# Theirs\nDiscardable local")
        try writeUTF8("# Theirs\nKeep this external", to: theirsURL)
        _ = await store.rescanLinkedProjectNow(folder.id)
        let theirsSibling = try XCTUnwrap(store.activeNote)
        let theirsSiblingURL = projectDir.appendingPathComponent(theirsSibling.relativePath)
        try await store.resolveConflict(noteId: theirsNote.id, resolution: .keepTheirs)
        XCTAssertEqual(try readUTF8(theirsURL), "# Theirs\nKeep this external")
        XCTAssertFalse(FileManager.default.fileExists(atPath: theirsSiblingURL.path))
    }

    // MARK: - F2.6 Externally Opened Folders Never Expose Delete Folder UI & Leave Disk Untouched

    @MainActor
    func testLinkedProjectNeverExposesDeleteFolderAndSubfolderViewHooksExist() async throws {
        let workspaceRoot = try makeScratchDir(prefix: "F26-Work")
        let projectDir = try makeScratchDir(prefix: "F26-Proj")
        try writeUTF8("# Safe\nDo not delete folder.", to: projectDir.appendingPathComponent("safe.md"))

        let store = LibraryStore(rootURL: workspaceRoot)
        let linked = store.openLinkedProject(at: projectDir)
        XCTAssertFalse(store.canDeleteFolder(linked.id))
        XCTAssertFalse(store.deleteFolder(linked.id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: projectDir.appendingPathComponent("safe.md").path))

        let viewsDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("ClarityPad/Views", isDirectory: true)
        let foldersViewSource = try String(
            contentsOf: viewsDir.appendingPathComponent("LibraryFoldersColumnView.swift"),
            encoding: .utf8
        )
        let menuEngineSource = try String(
            contentsOf: viewsDir.appendingPathComponent("SidebarContextMenu.swift"),
            encoding: .utf8
        )

        // Verify unified AppKit menu engine powers BOTH right-click AND `⋯` on FolderRowView, LinkedSubfolderRowView, and TreeNoteRowView
        // with zero divergent popovers or SwiftUI .contextMenu calls, and zero standalone compose hover buttons.
        XCTAssertFalse(foldersViewSource.contains(".contextMenu {"))
        XCTAssertFalse(foldersViewSource.contains("folderActionsPopoverContent"))
        XCTAssertFalse(foldersViewSource.contains("noteActionsPopoverContent"))
        XCTAssertFalse(foldersViewSource.contains("subfolderActionsPopoverContent"))
        XCTAssertFalse(foldersViewSource.contains("l10n[.selectAllInProject]"))
        XCTAssertFalse(foldersViewSource.contains("Image(systemName: \"square.and.pencil\")"))
        XCTAssertTrue(foldersViewSource.contains("SidebarMenuFactory.projectMenuItems("))
        XCTAssertTrue(foldersViewSource.contains("SidebarMenuFactory.subfolderMenuItems("))
        XCTAssertTrue(foldersViewSource.contains("SidebarMenuFactory.treeNoteMenuItems("))
        XCTAssertTrue(foldersViewSource.contains("SidebarEllipsisMenuButton("))
        XCTAssertTrue(foldersViewSource.contains(".sidebarContextMenu("))

        // Verify linked-project menu branch in SidebarContextMenu.swift never exposes Delete Folder, New Folder, Move to Trash, or Select All Notes,
        // and exposes New Note / Import .md / Sort by / Copy Path / Show in Finder / Remove from Sidebar.
        let projectFn = try XCTUnwrap(menuEngineSource.range(of: "static func projectMenuItems("))
        let linkedStart = try XCTUnwrap(menuEngineSource.range(of: "} else if folder.isLinkedFinderProject {", range: projectFn.upperBound..<menuEngineSource.endIndex))
        let linkedEnd = try XCTUnwrap(menuEngineSource.range(of: "\n        } else {", range: linkedStart.upperBound..<menuEngineSource.endIndex))
        let linkedBlock = String(menuEngineSource[linkedStart.upperBound..<linkedEnd.lowerBound])
        XCTAssertFalse(linkedBlock.contains("l10n[.deleteFolder]"), "Linked Finder project menu must NEVER expose Delete Folder")
        XCTAssertFalse(linkedBlock.contains("l10n[.newSubfolder]"), "Linked Finder project menu must NEVER expose New Folder")
        XCTAssertFalse(linkedBlock.contains("l10n[.moveToTrash]"), "Linked Finder project menu must NEVER expose Move to Trash")
        XCTAssertFalse(linkedBlock.contains("l10n[.selectAllInProject]"), "Linked Finder project menu must NEVER expose Select All Notes")
        XCTAssertTrue(linkedBlock.contains("l10n[.newNote]"))
        XCTAssertTrue(linkedBlock.contains("l10n[.importMd]"))
        XCTAssertTrue(linkedBlock.contains("sortBySubmenu("))
        XCTAssertTrue(linkedBlock.contains("l10n[.copyFolderPath]"))
        XCTAssertTrue(linkedBlock.contains("l10n[.showInFinder]"))
        XCTAssertTrue(linkedBlock.contains("l10n[.removeFromSidebar]"))

        // Verify TreeNoteRowView & SidebarMenuFactory.treeNoteMenuItems expose `⋯` AppKit menu, direct Copy Content / Copy Path, and Unlink (no Send a Copy).
        let treeNoteFn = try XCTUnwrap(menuEngineSource.range(of: "static func treeNoteMenuItems("))
        let treeNoteBlock = String(menuEngineSource[treeNoteFn.lowerBound..<menuEngineSource.endIndex])
        XCTAssertTrue(foldersViewSource.contains("tree-note-more-"))
        XCTAssertTrue(treeNoteBlock.contains("l10n[.copyForAI]"))
        XCTAssertTrue(treeNoteBlock.contains("l10n[.copyFolderPath]"))
        XCTAssertTrue(treeNoteBlock.contains("l10n[.unlinkNote]"))
        XCTAssertFalse(treeNoteBlock.contains("l10n[.sendCopy]"))

        XCTAssertTrue(foldersViewSource.contains("LinkedSubfolderRowView"))
        XCTAssertTrue(foldersViewSource.contains("onMoveNoteToSubfolder"))
        XCTAssertTrue(foldersViewSource.contains("isInLinkedFinderProject"))
    }

    // MARK: - F2.7 Unlink Subfolders & Nested Notes Safely (Finder-First Unlink-Only)

    @MainActor
    func testUnlinkSubfolderLeavesDiskUntouchedRespectsPathBoundarySurvivesRescanAndRestoresViaUndoAndRelink() async throws {
        let workspaceRoot = try makeScratchDir(prefix: "F27-Work")
        let projectDir = try makeScratchDir(prefix: "F27-Proj")

        let docAlpha = projectDir.appendingPathComponent("doc/alpha.md")
        let docNestedBeta = projectDir.appendingPathComponent("doc/nested/beta.md")
        let docsGamma = projectDir.appendingPathComponent("docs/gamma.md")
        let rootNote = projectDir.appendingPathComponent("root.md")

        try writeUTF8("# Alpha\nInside doc.", to: docAlpha)
        try writeUTF8("# Beta\nInside doc/nested.", to: docNestedBeta)
        try writeUTF8("# Gamma\nInside sibling docs.", to: docsGamma)
        try writeUTF8("# Root\nTop level.", to: rootNote)

        let alphaBytes = try Data(contentsOf: docAlpha)
        let betaBytes = try Data(contentsOf: docNestedBeta)
        let gammaBytes = try Data(contentsOf: docsGamma)

        let store = LibraryStore(rootURL: workspaceRoot)
        let folder = store.openLinkedProject(at: projectDir)
        _ = await store.rescanLinkedProjectNow(folder.id)

        // Verify initial scan discovered all subdirectories and notes.
        let initialSubdirs = Set(store.linkedProjectSubdirectories[folder.id] ?? [])
        XCTAssertTrue(initialSubdirs.contains("doc"))
        XCTAssertTrue(initialSubdirs.contains("doc/nested"))
        XCTAssertTrue(initialSubdirs.contains("docs"))
        XCTAssertEqual(store.index.notes.filter { $0.folderId == folder.id }.count, 4)

        // Make a note inside `doc` active so we verify active-note fallback on unlink.
        let alphaNote = try XCTUnwrap(store.index.notes.first(where: { $0.folderId == folder.id && $0.relativePath == "doc/alpha.md" }))
        store.selectNote(alphaNote.id)
        XCTAssertEqual(store.index.activeNoteId, alphaNote.id)

        // 1. Unlink subfolder "doc": hides "doc", "doc/nested", and their notes; keeps sibling "docs" untouched.
        XCTAssertTrue(store.unlinkSubfolder(inFolderId: folder.id, subfolderRelativePath: "doc"))

        // Disk MUST be 100% untouched.
        XCTAssertTrue(FileManager.default.fileExists(atPath: docAlpha.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: docNestedBeta.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: docsGamma.path))
        XCTAssertEqual(try Data(contentsOf: docAlpha), alphaBytes)
        XCTAssertEqual(try Data(contentsOf: docNestedBeta), betaBytes)
        XCTAssertEqual(try Data(contentsOf: docsGamma), gammaBytes)

        let afterUnlinkFolder = try XCTUnwrap(store.index.folders.first(where: { $0.id == folder.id }))
        XCTAssertEqual(afterUnlinkFolder.unlinkedSubfolderRelativePaths, ["doc"])
        XCTAssertTrue(afterUnlinkFolder.hasUnlinkedItems)

        let afterUnlinkSubdirs = Set(store.linkedProjectSubdirectories[folder.id] ?? [])
        XCTAssertFalse(afterUnlinkSubdirs.contains("doc"))
        XCTAssertFalse(afterUnlinkSubdirs.contains("doc/nested"))
        XCTAssertTrue(afterUnlinkSubdirs.contains("docs"), "Unlinking 'doc' must NOT hide sibling prefix 'docs'")

        let afterUnlinkRelPaths = Set(store.index.notes.filter { $0.folderId == folder.id }.map(\.relativePath))
        XCTAssertEqual(afterUnlinkRelPaths, Set(["docs/gamma.md", "root.md"]))
        XCTAssertNotEqual(store.index.activeNoteId, alphaNote.id)

        // 2. Rescan must keep "doc" & descendants hidden and preserve sibling "docs".
        _ = await store.rescanLinkedProjectNow(folder.id)
        let afterRescanSubdirs = Set(store.linkedProjectSubdirectories[folder.id] ?? [])
        XCTAssertFalse(afterRescanSubdirs.contains("doc"))
        XCTAssertFalse(afterRescanSubdirs.contains("doc/nested"))
        XCTAssertTrue(afterRescanSubdirs.contains("docs"))
        XCTAssertEqual(
            Set(store.index.notes.filter { $0.folderId == folder.id }.map(\.relativePath)),
            Set(["docs/gamma.md", "root.md"])
        )

        // 3. Undo immediately restores "doc", "doc/nested", and their notes without touching disk.
        XCTAssertNotNil(store.activeUndo)
        XCTAssertTrue(store.undoLastDestructiveAction())
        let afterUndoFolder = try XCTUnwrap(store.index.folders.first(where: { $0.id == folder.id }))
        XCTAssertTrue(afterUndoFolder.unlinkedSubfolderRelativePaths.isEmpty)
        XCTAssertFalse(afterUndoFolder.hasUnlinkedItems)
        let afterUndoSubdirs = Set(store.linkedProjectSubdirectories[folder.id] ?? [])
        XCTAssertTrue(afterUndoSubdirs.contains("doc"))
        XCTAssertTrue(afterUndoSubdirs.contains("doc/nested"))
        XCTAssertTrue(afterUndoSubdirs.contains("docs"))
        XCTAssertEqual(
            Set(store.index.notes.filter { $0.folderId == folder.id }.map(\.relativePath)),
            Set(["doc/alpha.md", "doc/nested/beta.md", "docs/gamma.md", "root.md"])
        )

        // 4. After Undo expires, `relinkAllNotes` clears unlinked subfolders and rescans them back.
        store.dismissUndo()
        XCTAssertTrue(store.unlinkSubfolder(inFolderId: folder.id, subfolderRelativePath: "doc"))
        XCTAssertTrue(store.relinkAllNotes(inFolderId: folder.id))
        _ = await store.rescanLinkedProjectNow(folder.id)
        let afterRelinkSubdirs = Set(store.linkedProjectSubdirectories[folder.id] ?? [])
        XCTAssertTrue(afterRelinkSubdirs.contains("doc"))
        XCTAssertTrue(afterRelinkSubdirs.contains("doc/nested"))
        XCTAssertEqual(
            Set(store.index.notes.filter { $0.folderId == folder.id }.map(\.relativePath)),
            Set(["doc/alpha.md", "doc/nested/beta.md", "docs/gamma.md", "root.md"])
        )

        // 5. Creating a note explicitly inside an unlinked subfolder clears ancestor suppression and re-shows it.
        XCTAssertTrue(store.unlinkSubfolder(inFolderId: folder.id, subfolderRelativePath: "doc"))
        let createdInside = try XCTUnwrap(
            store.createLinkedNote(inFolderId: folder.id, subfolderRelativePath: "doc/nested", title: "Fresh", content: "# Fresh")
        )
        XCTAssertEqual(createdInside.relativePath, "doc/nested/Fresh.md")
        let afterCreateFolder = try XCTUnwrap(store.index.folders.first(where: { $0.id == folder.id }))
        XCTAssertTrue(afterCreateFolder.unlinkedSubfolderRelativePaths.isEmpty)
        let afterCreateSubdirs = Set(store.linkedProjectSubdirectories[folder.id] ?? [])
        XCTAssertTrue(afterCreateSubdirs.contains("doc"))
        XCTAssertTrue(afterCreateSubdirs.contains("doc/nested"))

        // 6. Unlinking a single nested note (`docs/gamma.md`) leaves disk untouched and survives rescan.
        let gammaNote = try XCTUnwrap(store.index.notes.first(where: { $0.folderId == folder.id && $0.relativePath == "docs/gamma.md" }))
        XCTAssertTrue(store.deleteNote(gammaNote.id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: docsGamma.path))
        XCTAssertEqual(try Data(contentsOf: docsGamma), gammaBytes)
        _ = await store.rescanLinkedProjectNow(folder.id)
        XCTAssertFalse(store.index.notes.contains(where: { $0.folderId == folder.id && $0.relativePath == "docs/gamma.md" }))
        XCTAssertTrue(store.index.folders.first(where: { $0.id == folder.id })?.hasUnlinkedItems == true)
        XCTAssertTrue(store.relinkAllNotes(inFolderId: folder.id))
        _ = await store.rescanLinkedProjectNow(folder.id)
        XCTAssertTrue(store.index.notes.contains(where: { $0.folderId == folder.id && $0.relativePath == "docs/gamma.md" }))

        // 7. Backward-compatible JSON decoding when `unlinkedSubfolderRelativePaths` is absent.
        let legacyJSON = """
        {
          "id": "fld_legacy",
          "name": "Legacy",
          "directoryName": "Legacy",
          "order": 0,
          "createdAt": 1700000000000,
          "updatedAt": 1700000000000
        }
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        let decodedLegacy = try decoder.decode(LibraryFolder.self, from: Data(legacyJSON.utf8))
        XCTAssertTrue(decodedLegacy.unlinkedSubfolderRelativePaths.isEmpty)
        XCTAssertFalse(decodedLegacy.hasUnlinkedItems)
    }
}
