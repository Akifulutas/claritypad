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

        // Verify BOTH linked-project menu branches never offer Delete Folder, New Folder, or Move to Trash,
        // and always wire New Note / Copy Path / Show in Finder / Remove from Sidebar + note hover ⋯ actions.
        let menuFn = try XCTUnwrap(foldersViewSource.range(of: "private var folderMenuButtons: some View"))
        let linkedCtxStart = try XCTUnwrap(foldersViewSource.range(of: "if folder.isLinkedFinderProject {", range: menuFn.upperBound..<foldersViewSource.endIndex))
        let linkedCtxEnd = try XCTUnwrap(foldersViewSource.range(of: "\n            } else {", range: linkedCtxStart.upperBound..<foldersViewSource.endIndex))
        let linkedCtxBlock = String(foldersViewSource[linkedCtxStart.upperBound..<linkedCtxEnd.lowerBound])
        XCTAssertFalse(linkedCtxBlock.contains("l10n[.deleteFolder]"), "Linked Finder project context menu must NEVER expose Delete Folder")
        XCTAssertFalse(linkedCtxBlock.contains("l10n[.newSubfolder]"), "Linked Finder project context menu must NEVER expose New Folder")
        XCTAssertFalse(linkedCtxBlock.contains("l10n[.moveToTrash]"), "Linked Finder project context menu must NEVER expose Move to Trash")
        XCTAssertTrue(linkedCtxBlock.contains("l10n[.removeFromSidebar]"))
        XCTAssertTrue(linkedCtxBlock.contains("l10n[.newNote]"))
        XCTAssertTrue(linkedCtxBlock.contains("l10n[.copyFolderPath]"))
        XCTAssertTrue(linkedCtxBlock.contains("l10n[.showInFinder]"))

        let popoverFn = try XCTUnwrap(foldersViewSource.range(of: "private var folderActionsPopoverContent: some View"))
        let linkedPopStart = try XCTUnwrap(foldersViewSource.range(of: "if folder.isLinkedFinderProject {", range: popoverFn.upperBound..<foldersViewSource.endIndex))
        let linkedPopEnd = try XCTUnwrap(foldersViewSource.range(of: "\n                } else {", range: linkedPopStart.upperBound..<foldersViewSource.endIndex))
        let linkedPopBlock = String(foldersViewSource[linkedPopStart.upperBound..<linkedPopEnd.lowerBound])
        XCTAssertFalse(linkedPopBlock.contains("l10n[.deleteFolder]"), "Linked Finder project popover menu must NEVER expose Delete Folder")
        XCTAssertFalse(linkedPopBlock.contains("l10n[.newSubfolder]"), "Linked Finder project popover menu must NEVER expose New Folder")
        XCTAssertFalse(linkedPopBlock.contains("l10n[.moveToTrash]"), "Linked Finder project popover menu must NEVER expose Move to Trash")
        XCTAssertTrue(linkedPopBlock.contains("l10n[.removeFromSidebar]"))
        XCTAssertTrue(linkedPopBlock.contains("l10n[.newNote]"))
        XCTAssertTrue(linkedPopBlock.contains("l10n[.copyFolderPath]"))
        XCTAssertTrue(linkedPopBlock.contains("l10n[.showInFinder]"))

        // Verify TreeNoteRowView exposes hover `⋯` popover, direct Copy Content / Copy Path, and Unlink (no Send a Copy).
        let treeNoteFn = try XCTUnwrap(foldersViewSource.range(of: "private struct TreeNoteRowView: View"))
        let treeNoteBlock = String(foldersViewSource[treeNoteFn.lowerBound..<menuFn.lowerBound])
        XCTAssertTrue(treeNoteBlock.contains("noteActionsPopoverContent"))
        XCTAssertTrue(treeNoteBlock.contains("tree-note-more-"))
        XCTAssertTrue(treeNoteBlock.contains("l10n[.copyForAI]"))
        XCTAssertTrue(treeNoteBlock.contains("l10n[.copyFolderPath]"))
        XCTAssertTrue(treeNoteBlock.contains("l10n[.unlinkNote]"))
        XCTAssertFalse(treeNoteBlock.contains("l10n[.sendCopy]"))

        XCTAssertTrue(foldersViewSource.contains("LinkedSubfolderRowView"))
        XCTAssertTrue(foldersViewSource.contains("onMoveNoteToSubfolder"))
        XCTAssertTrue(foldersViewSource.contains("isInLinkedFinderProject"))
    }
}
