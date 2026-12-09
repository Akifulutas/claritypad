import XCTest

@MainActor
final class LibraryStoreTests: XCTestCase {

    private var tempRoot: URL!
    private var store: LibraryStore!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClarityPad-LibraryTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        store = LibraryStore(rootURL: tempRoot)
    }

    override func tearDownWithError() throws {
        store?.flushPendingSaves()
        store = nil
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
    }

    // MARK: - Empty State & Folder Protections

    func testFreshWorkspaceStartsEmptyWithZeroSampleContent() {
        XCTAssertTrue(store.isEmptyWorkspace)
        XCTAssertTrue(store.index.folders.isEmpty)
        XCTAssertTrue(store.index.notes.isEmpty)
        XCTAssertNil(store.index.activeNoteId)
        XCTAssertEqual(store.activeContent, "")
    }

    func testFirstNoteAutoCreatesProtectedNotesFolder() {
        let note = store.createNote(content: "# Quantum Mechanics\nWave function notes")
        XCTAssertFalse(store.isEmptyWorkspace)
        XCTAssertEqual(store.index.folders.count, 1)
        XCTAssertEqual(store.index.folders[0].name, LibraryStore.defaultProtectedFolderName)
        XCTAssertFalse(store.canDeleteFolder(store.index.folders[0].id))
        XCTAssertFalse(store.deleteFolder(store.index.folders[0].id))
        XCTAssertEqual(note.title, "Quantum Mechanics")
        XCTAssertEqual(store.index.activeNoteId, note.id)
    }

    func testProtectedDefaultNotesFolderAndSoleRemainingFolderCannotBeDeleted() {
        let notesFolder = store.createFolder(name: "Notes")
        let work = store.createFolder(name: "Work")

        XCTAssertFalse(store.canDeleteFolder(notesFolder.id))
        XCTAssertFalse(store.deleteFolder(notesFolder.id))
        XCTAssertTrue(store.canDeleteFolder(work.id))
        XCTAssertTrue(store.deleteFolder(work.id))
        XCTAssertEqual(store.index.folders.count, 1)

        // Custom-only workspace cannot delete its last remaining folder either.
        let root2 = tempRoot.appendingPathComponent("custom-only", isDirectory: true)
        let customStore = LibraryStore(rootURL: root2)
        let solo = customStore.createFolder(name: "Solo")
        XCTAssertFalse(customStore.canDeleteFolder(solo.id))
        XCTAssertFalse(customStore.deleteFolder(solo.id))
    }

    // MARK: - Real-Time Titles, Snippets & Inline Rename

    func testTextNoteTitleUpdatesFromFirstLineUnlessManual() {
        let note = store.createNote(content: "")
        XCTAssertEqual(note.title, NoteTextUtilities.defaultNoteTitle)
        XCTAssertFalse(note.titleManual)

        store.updateActiveNoteContent("## Linear Algebra\nMatrix eigenvalues and eigenvectors.")
        XCTAssertEqual(store.activeNote?.title, "Linear Algebra")
        XCTAssertEqual(store.activeNote?.snippet, "Matrix eigenvalues and eigenvectors.")

        XCTAssertTrue(store.renameNote(note.id, to: "Custom Lecture Title"))
        XCTAssertEqual(store.activeNote?.titleManual, true)

        store.updateActiveNoteContent("# Completely Different Line\nStill keeps manual name")
        XCTAssertEqual(store.activeNote?.title, "Custom Lecture Title")
        XCTAssertEqual(store.activeNote?.snippet, "Completely Different Line Still keeps manual name")

        // Whitespace-only rename must be rejected.
        XCTAssertFalse(store.renameNote(note.id, to: "   \n  "))
        XCTAssertEqual(store.activeNote?.title, "Custom Lecture Title")
    }

    func testTitleAndSnippetIgnoreFrontmatterAndThinkBlocks() {
        let md = """
        ---
        title: Ignored YAML Until Body Missing
        date: 2026-11-30
        ---
        <think>
        Hidden chain of thought line
        </think>

        # Visible Result Heading
        Second line body preview here.
        """
        XCTAssertEqual(NoteTextUtilities.extractTitleFromFirstLine(md), "Visible Result Heading")
        XCTAssertEqual(
            NoteTextUtilities.extractSnippetFromContent(md, displayedTitle: "Visible Result Heading"),
            "Second line body preview here."
        )
    }

    // MARK: - Persistence & Reload Recovery

    func testFlushAndReloadPreservesWorkspaceAndContent() {
        let folder = store.createFolder(name: "Research")
        let n1 = store.createNote(in: folder.id, content: "# Draft 1\n$$E = mc^2$$")
        store.updateActiveNoteContent("# Draft 1\n$$E = mc^2$$\n\nUpdated paragraph.")
        store.flushPendingSaves()

        let reloaded = LibraryStore(rootURL: tempRoot)
        XCTAssertEqual(reloaded.index.folders.count, 1)
        XCTAssertEqual(reloaded.index.notes.count, 1)
        XCTAssertEqual(reloaded.index.activeNoteId, n1.id)
        XCTAssertEqual(reloaded.activeContent, "# Draft 1\n$$E = mc^2$$\n\nUpdated paragraph.")
    }

    // MARK: - Reorder, Move & 5s Undo

    func testReorderMoveAndUndoRestoreDeletedFolderWithContents() {
        let f1 = store.createFolder(name: "Notes")
        let f2 = store.createFolder(name: "Archive")
        let a = store.createNote(in: f1.id, content: "Alpha note")
        let b = store.createNote(in: f1.id, content: "Beta note")
        let c = store.createNote(in: f1.id, content: "Gamma note")

        // Move bottom note to index 0 within folder.
        XCTAssertTrue(store.reorderNoteInFolder(c.id, toIndex: 0))
        let f1Notes = store.index.notes.filter { $0.folderId == f1.id }.sorted { $0.order < $1.order }
        XCTAssertEqual(f1Notes.map(\.id), [c.id, a.id, b.id])
        XCTAssertEqual(f1Notes.map(\.order), [0, 1, 2])

        // Move Beta across to Archive folder.
        XCTAssertTrue(store.moveNote(b.id, toFolder: f2.id))
        store.flushPendingSaves()
        XCTAssertEqual(store.folderNoteCounts[f1.id], 2)
        XCTAssertEqual(store.folderNoteCounts[f2.id], 1)

        // Delete Archive folder -> 5s undo restores Archive + Beta + Beta's text!
        XCTAssertTrue(store.deleteFolder(f2.id))
        XCTAssertEqual(store.index.folders.count, 1)
        XCTAssertEqual(store.index.notes.count, 2)
        XCTAssertNotNil(store.activeUndo)

        XCTAssertTrue(store.undoLastDestructiveAction())
        XCTAssertEqual(store.index.folders.count, 2)
        XCTAssertEqual(store.index.notes.count, 3)
        XCTAssertEqual(store.contentForNote(id: b.id), "Beta note")
    }

    // MARK: - Concurrent Bulk Import & 1,000-Note Scale Sanity

    func testBulkImportPreservesSubfoldersAndSkipsUnsupportedFiles() async throws {
        let dropRoot = tempRoot.appendingPathComponent("CourseNotes", isDirectory: true)
        let week1 = dropRoot.appendingPathComponent("Week1", isDirectory: true)
        try FileManager.default.createDirectory(at: week1, withIntermediateDirectories: true)

        try "# Overview\nSyllabus text".write(to: dropRoot.appendingPathComponent("syllabus.md"), atomically: true, encoding: .utf8)
        try "# Lecture 1\n$$x^2$$".write(to: week1.appendingPathComponent("lecture1.md"), atomically: true, encoding: .utf8)
        try "binary".write(to: week1.appendingPathComponent("image.png"), atomically: true, encoding: .utf8)

        let summary = await store.importURLs([dropRoot])
        XCTAssertFalse(summary.wasCancelled)
        XCTAssertEqual(summary.importedCount, 2)
        XCTAssertEqual(summary.failedCount, 0)
        XCTAssertTrue(store.index.folders.contains { $0.name == "CourseNotes / Week1" })
        XCTAssertTrue(store.index.folders.contains { $0.name == "CourseNotes" })
        XCTAssertEqual(store.index.notes.count, 2)
    }

    func testSearchFiltersAllNotesWithFolderNames() {
        let math = store.createFolder(name: "Mathematics")
        let phys = store.createFolder(name: "Physics")
        _ = store.createNote(in: math.id, content: "# Topology\nOpen sets and manifolds")
        _ = store.createNote(in: phys.id, content: "# Thermodynamics\nEntropy increase")

        store.selectAllNotes()
        store.searchQuery = "entropy"
        let results = store.displayedSections.flatMap(\.notes)
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results[0].title, "Thermodynamics")

        store.searchQuery = "mathematics"
        let folderMatches = store.displayedSections.flatMap(\.notes)
        XCTAssertEqual(folderMatches.count, 1)
        XCTAssertEqual(folderMatches[0].title, "Topology")
    }

    func testDefaultEditorLayoutIsReaderFirst() throws {
        XCTAssertEqual(store.index.ui.editorLayout, .readerOnly)
        let first = store.createNote(content: "# First")
        store.setEditorLayout(.split)
        let second = store.createNote(content: "# Second")
        XCTAssertEqual(store.index.ui.editorLayout, .readerOnly)

        store.setEditorLayout(.split)
        store.selectNote(first.id)
        XCTAssertEqual(store.index.ui.editorLayout, .readerOnly)

        let other = store.createFolder(name: "Other")
        store.setEditorLayout(.split)
        store.selectFolder(other.id)
        XCTAssertEqual(store.index.ui.editorLayout, .readerOnly)

        let legacyEditorLayout = try JSONDecoder().decode(LibraryEditorLayout.self, from: Data(#""editor""#.utf8))
        XCTAssertEqual(legacyEditorLayout, .split)
        _ = second
    }

    func testRealSubfoldersAndMarkdownFilesSyncBiDirectionallyOnDisk() throws {
        let physics = store.createFolder(name: "Physics")
        let physDir = tempRoot.appendingPathComponent(physics.directoryName, isDirectory: true)
        var isDir: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: physDir.path, isDirectory: &isDir) && isDir.boolValue)

        let note = store.createNote(in: physics.id, content: "# Relativity\nSpacetime interval $$ds^2$$")
        let noteURL = store.noteFileURL(for: note)
        XCTAssertTrue(FileManager.default.fileExists(atPath: noteURL.path))
        XCTAssertEqual(noteURL.deletingLastPathComponent().lastPathComponent, physics.directoryName)

        // Move note to another folder -> real file moves across folder directories on disk.
        let math = store.createFolder(name: "Math")
        XCTAssertTrue(store.moveNote(note.id, toFolder: math.id))
        let movedNote = try XCTUnwrap(store.index.notes.first(where: { $0.id == note.id }))
        let movedURL = store.noteFileURL(for: movedNote)
        XCTAssertFalse(FileManager.default.fileExists(atPath: noteURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: movedURL.path))
        XCTAssertEqual(movedURL.deletingLastPathComponent().lastPathComponent, math.directoryName)

        // Rename note -> real filename updates on disk.
        XCTAssertTrue(store.renameNote(note.id, to: "General Relativity"))
        let renamedNote = try XCTUnwrap(store.index.notes.first(where: { $0.id == note.id }))
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.noteFileURL(for: renamedNote).path))
        XCTAssertEqual(store.noteFileURL(for: renamedNote).lastPathComponent, "General Relativity.md")

        // Rename folder -> real folder directory on disk renames and preserves child note paths.
        XCTAssertTrue(store.renameFolder(math.id, to: "Applied Math"))
        let renamedFolder = try XCTUnwrap(store.index.folders.first(where: { $0.id == math.id }))
        XCTAssertEqual(renamedFolder.directoryName, "Applied Math")
        XCTAssertFalse(FileManager.default.fileExists(atPath: tempRoot.appendingPathComponent("Math").path))
        let noteAfterFolderRename = try XCTUnwrap(store.index.notes.first(where: { $0.id == note.id }))
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.noteFileURL(for: noteAfterFolderRename).path))
        XCTAssertEqual(store.contentForNote(id: note.id), "# Relativity\nSpacetime interval $$ds^2$$")

        // External folder & `.md` dropped on disk is discovered cleanly on reload.
        let externalDir = tempRoot.appendingPathComponent("FinderDropped", isDirectory: true)
        try FileManager.default.createDirectory(at: externalDir, withIntermediateDirectories: true)
        try "# Finder Note\nHello from Finder".write(
            to: externalDir.appendingPathComponent("FinderNote.md"),
            atomically: true,
            encoding: .utf8
        )
        store.reloadFromDisk()
        XCTAssertTrue(store.index.folders.contains { $0.name == "FinderDropped" })
        XCTAssertTrue(store.index.notes.contains { $0.title == "FinderNote" })
    }

    func testNoteSwipePhysicsSignClampingAndOutcomes() {
        // Natural scrolling ON: left swipe produces negative scrollingDeltaX.
        XCTAssertEqual(NoteSwipePhysics.physicalHorizontalDelta(scrollingDeltaX: -18, isDirectionInvertedFromDevice: true), -18)
        // Classic scrolling (natural OFF): left swipe produces positive scrollingDeltaX, mapped negative physically.
        XCTAssertEqual(NoteSwipePhysics.physicalHorizontalDelta(scrollingDeltaX: 18, isDirectionInvertedFromDevice: false), -18)

        // Rightward overshoot from 0 is softly damped & capped; left overshoot past fullDelete is bounded.
        XCTAssertEqual(NoteSwipePhysics.clampedOffset(from: 0, adding: 40), 10)
        XCTAssertEqual(NoteSwipePhysics.clampedOffset(from: 0, adding: 200), NoteSwipePhysics.maxRightBounce)
        XCTAssertEqual(NoteSwipePhysics.clampedOffset(from: 0, adding: -200), NoteSwipePhysics.minOffset)

        // Release outcomes from closed state
        XCTAssertEqual(NoteSwipePhysics.outcomeOnRelease(offsetX: -12, startedOpen: false), .closed)
        XCTAssertEqual(NoteSwipePhysics.outcomeOnRelease(offsetX: -56, startedOpen: false), .open)
        XCTAssertEqual(NoteSwipePhysics.outcomeOnRelease(offsetX: -125, startedOpen: false), .triggerDelete)

        // Release outcomes when gesture started open (-56)
        XCTAssertEqual(NoteSwipePhysics.outcomeOnRelease(offsetX: -48, startedOpen: true), .open)
        XCTAssertEqual(NoteSwipePhysics.outcomeOnRelease(offsetX: -36, startedOpen: true), .closed)
        XCTAssertEqual(NoteSwipePhysics.outcomeOnRelease(offsetX: -120, startedOpen: true), .triggerDelete)
    }

    // MARK: - Launch Restore, Never-Empty Selection & 3-Stage Sidebar Cycle

    func testSecondStoreReopensLastActiveNoteAndContentAndPreservesIDsAcrossReloads() throws {
        let notesFolder = store.createFolder(name: "Notes")
        let physics = store.createFolder(name: "Physics")
        let n1 = store.createNote(in: notesFolder.id, content: "# First\nBody one")
        let n2 = store.createNote(in: physics.id, content: "# Second\nBody two")
        let n3 = store.createNote(in: physics.id, content: "# Third\nBody three")

        store.selectNote(n2.id)
        store.flushPendingSaves()
        XCTAssertEqual(store.index.activeNoteId, n2.id)
        let expectedIDs = Dictionary(uniqueKeysWithValues: store.index.notes.map { ($0.relativePath, $0.id) })

        // Reopen on the same root -> must keep exact same activeNoteId, content, and IDs.
        let second = LibraryStore(rootURL: tempRoot)
        XCTAssertEqual(second.index.activeNoteId, n2.id)
        XCTAssertEqual(second.index.activeFolderId, physics.id)
        XCTAssertEqual(second.activeContent, "# Second\nBody two")
        XCTAssertEqual(
            Dictionary(uniqueKeysWithValues: second.index.notes.map { ($0.relativePath, $0.id) }),
            expectedIDs
        )

        // Two consecutive reloads must keep note IDs stable and keep n2 active.
        second.reloadFromDisk()
        XCTAssertEqual(second.index.activeNoteId, n2.id)
        XCTAssertEqual(
            Dictionary(uniqueKeysWithValues: second.index.notes.map { ($0.relativePath, $0.id) }),
            expectedIDs
        )

        let third = LibraryStore(rootURL: tempRoot)
        XCTAssertEqual(third.index.activeNoteId, n2.id)
        XCTAssertEqual(third.activeContent, "# Second\nBody two")
        XCTAssertEqual(
            Dictionary(uniqueKeysWithValues: third.index.notes.map { ($0.relativePath, $0.id) }),
            expectedIDs
        )

        // Notes created directly on disk without workspace.json:
        // initial launch selects the most recently updated note, and subsequent selection persists.
        let diskRoot = tempRoot.appendingPathComponent("disk-seeded", isDirectory: true)
        let folderDir = diskRoot.appendingPathComponent("Work", isDirectory: true)
        try FileManager.default.createDirectory(at: folderDir, withIntermediateDirectories: true)

        let olderURL = folderDir.appendingPathComponent("Alpha.md")
        let newerURL = folderDir.appendingPathComponent("Beta.md")
        try "# Alpha\nOlder file body".write(to: olderURL, atomically: true, encoding: .utf8)
        try "# Beta\nNewer file body".write(to: newerURL, atomically: true, encoding: .utf8)
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: baseDate], ofItemAtPath: olderURL.path)
        try FileManager.default.setAttributes([.modificationDate: baseDate.addingTimeInterval(600)], ofItemAtPath: newerURL.path)

        let diskStore1 = LibraryStore(rootURL: diskRoot)
        let betaNote = try XCTUnwrap(diskStore1.index.notes.first(where: { $0.title == "Beta" }))
        let alphaNote = try XCTUnwrap(diskStore1.index.notes.first(where: { $0.title == "Alpha" }))
        XCTAssertEqual(diskStore1.index.activeNoteId, betaNote.id)
        XCTAssertEqual(diskStore1.activeContent, "# Beta\nNewer file body")

        diskStore1.selectNote(alphaNote.id)
        let diskIDs = Dictionary(uniqueKeysWithValues: diskStore1.index.notes.map { ($0.relativePath, $0.id) })

        let diskStore2 = LibraryStore(rootURL: diskRoot)
        XCTAssertEqual(diskStore2.index.activeNoteId, alphaNote.id)
        XCTAssertEqual(diskStore2.activeContent, "# Alpha\nOlder file body")
        XCTAssertEqual(
            Dictionary(uniqueKeysWithValues: diskStore2.index.notes.map { ($0.relativePath, $0.id) }),
            diskIDs
        )

        // External deletion of active file on disk falls back to remaining most recently updated note.
        try FileManager.default.removeItem(at: olderURL)
        diskStore2.reloadFromDisk()
        XCTAssertEqual(diskStore2.index.activeNoteId, betaNote.id)
        XCTAssertEqual(diskStore2.activeContent, "# Beta\nNewer file body")

        _ = (n1, n3)
    }

    func testSelectingOrCreatingEmptyFolderKeepsActiveNoteNonNil() {
        let notes = store.createFolder(name: "Notes")
        let active = store.createNote(in: notes.id, content: "# Keep Open\nStill visible in stage")

        // Creating and auto-selecting an empty folder must keep the active note open.
        let empty = store.createFolder(name: "Empty", select: true)
        XCTAssertEqual(store.index.activeFolderId, empty.id)
        XCTAssertTrue(store.displayedSections.isEmpty)
        XCTAssertEqual(store.index.activeNoteId, active.id)
        XCTAssertEqual(store.activeContent, "# Keep Open\nStill visible in stage")

        // Switching back to Notes and then selecting Empty must also keep the active note open.
        store.selectFolder(notes.id)
        XCTAssertEqual(store.index.activeNoteId, active.id)
        store.selectFolder(empty.id)
        XCTAssertEqual(store.index.activeFolderId, empty.id)
        XCTAssertTrue(store.displayedSections.isEmpty)
        XCTAssertEqual(store.index.activeNoteId, active.id)
        XCTAssertEqual(store.activeContent, "# Keep Open\nStill visible in stage")

        // Relaunching preserves both the selected empty folder and the active note.
        let reloaded = LibraryStore(rootURL: tempRoot)
        XCTAssertEqual(reloaded.index.activeFolderId, empty.id)
        XCTAssertEqual(reloaded.index.activeNoteId, active.id)
        XCTAssertEqual(reloaded.activeContent, "# Keep Open\nStill visible in stage")
    }

    func testDeletingActiveNoteAndFolderKeepsSelectionNonNilWhileNotesRemain() {
        let notes = store.createFolder(name: "Notes")
        let work = store.createFolder(name: "Work")
        let empty = store.createFolder(name: "Empty", select: false)

        let a = store.createNote(in: notes.id, content: "Alpha")
        let b = store.createNote(in: notes.id, content: "Beta")
        let c = store.createNote(in: work.id, content: "Gamma")

        // Delete active note `a` -> selects next note `b` in the same folder.
        store.selectNote(a.id)
        XCTAssertTrue(store.deleteNote(a.id))
        XCTAssertEqual(store.index.activeNoteId, b.id)
        XCTAssertEqual(store.activeContent, "Beta")

        // Delete last note `b` in `Notes` -> falls back to `c` in `Work`.
        XCTAssertTrue(store.deleteNote(b.id))
        XCTAssertEqual(store.index.activeNoteId, c.id)
        XCTAssertEqual(store.activeContent, "Gamma")

        // Delete folder containing active note `c` while an empty folder is adjacent -> selects `d` in `Notes`.
        let d = store.createNote(in: notes.id, content: "Delta", select: false)
        XCTAssertEqual(store.index.activeNoteId, c.id)
        XCTAssertTrue(store.deleteFolder(work.id))
        XCTAssertEqual(store.index.activeNoteId, d.id)
        XCTAssertEqual(store.activeContent, "Delta")

        // Clearing active note body never nils activeNoteId.
        XCTAssertTrue(store.clearActiveNote())
        XCTAssertEqual(store.index.activeNoteId, d.id)
        XCTAssertEqual(store.activeContent, "")

        // Deleting the very last note in the library allows activeNoteId to become nil.
        XCTAssertTrue(store.deleteNote(d.id))
        XCTAssertTrue(store.index.notes.isEmpty)
        XCTAssertNil(store.index.activeNoteId)
        _ = empty
    }

    func testThreeStageSidebarCycleAndLegacyPreferencesDecoding() throws {
        XCTAssertEqual(store.index.ui.sidebarMode, .allOpen)
        XCTAssertTrue(store.index.ui.sidebarOpen)
        XCTAssertTrue(store.showsFoldersColumn)
        XCTAssertTrue(store.showsNotesColumn)

        // Stage 1 -> 2: .allOpen -> .notesOnly
        store.toggleSidebar()
        XCTAssertEqual(store.index.ui.sidebarMode, .notesOnly)
        XCTAssertTrue(store.index.ui.sidebarOpen)
        XCTAssertFalse(store.showsFoldersColumn)
        XCTAssertTrue(store.showsNotesColumn)

        // Persists .notesOnly across launch
        let reloaded = LibraryStore(rootURL: tempRoot)
        XCTAssertEqual(reloaded.index.ui.sidebarMode, .notesOnly)
        XCTAssertFalse(reloaded.showsFoldersColumn)
        XCTAssertTrue(reloaded.showsNotesColumn)

        // Stage 2 -> 3: .notesOnly -> .collapsed
        reloaded.toggleSidebar()
        XCTAssertEqual(reloaded.index.ui.sidebarMode, .collapsed)
        XCTAssertFalse(reloaded.index.ui.sidebarOpen)
        XCTAssertFalse(reloaded.showsFoldersColumn)
        XCTAssertFalse(reloaded.showsNotesColumn)

        // Stage 3 -> 1: .collapsed -> .allOpen
        reloaded.toggleSidebar()
        XCTAssertEqual(reloaded.index.ui.sidebarMode, .allOpen)
        XCTAssertTrue(reloaded.index.ui.sidebarOpen)
        XCTAssertTrue(reloaded.showsFoldersColumn)
        XCTAssertTrue(reloaded.showsNotesColumn)

        reloaded.setSidebarOpen(false)
        XCTAssertEqual(reloaded.index.ui.sidebarMode, .collapsed)
        XCTAssertFalse(reloaded.index.ui.sidebarOpen)
        reloaded.setSidebarOpen(true)
        XCTAssertEqual(reloaded.index.ui.sidebarMode, .allOpen)
        XCTAssertTrue(reloaded.index.ui.sidebarOpen)

        // Backward-compatible decoding when older workspace.json only has `sidebarOpen`.
        let legacyCollapsed = try JSONDecoder().decode(
            LibraryUIPreferences.self,
            from: Data(#"{"sidebarOpen":false}"#.utf8)
        )
        XCTAssertEqual(legacyCollapsed.sidebarMode, .collapsed)
        XCTAssertFalse(legacyCollapsed.sidebarOpen)

        let legacyOpen = try JSONDecoder().decode(
            LibraryUIPreferences.self,
            from: Data(#"{"sidebarOpen":true}"#.utf8)
        )
        XCTAssertEqual(legacyOpen.sidebarMode, .allOpen)
        XCTAssertTrue(legacyOpen.sidebarOpen)
    }

    func testExternalImportLinksInPlaceSavesDirectlyAndDeduplicates() async throws {
        let externalRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClarityPad-External-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: externalRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: externalRoot) }

        let externalFile = externalRoot.appendingPathComponent("OriginalSpec.md")
        try "# Original Spec\nInitial content".write(to: externalFile, atomically: true, encoding: .utf8)

        let firstSummary = await store.importURLs([externalFile])
        XCTAssertEqual(firstSummary.importedCount, 1)
        XCTAssertEqual(store.index.notes.count, 1)

        let linkedNote = try XCTUnwrap(store.index.notes.first)
        XCTAssertTrue(linkedNote.isExternalFile)
        XCTAssertEqual(store.noteFileURL(for: linkedNote).standardizedFileURL, externalFile.standardizedFileURL)
        XCTAssertEqual(store.activeContent, "# Original Spec\nInitial content")

        // No copy should exist inside store.rootURL/Notes.
        let notesDir = tempRoot.appendingPathComponent("Notes", isDirectory: true)
        let copiedFile = notesDir.appendingPathComponent("OriginalSpec.md")
        XCTAssertFalse(FileManager.default.fileExists(atPath: copiedFile.path))

        // Edits save directly back onto the original external file.
        store.updateActiveNoteContent("# Original Spec\nEdited in-place")
        store.flushPendingSaves()
        let diskText = try String(contentsOf: externalFile, encoding: .utf8)
        XCTAssertEqual(diskText, "# Original Spec\nEdited in-place")

        // Re-importing the exact same external file must deduplicate (no -2 copy).
        let secondNote = store.createNote(content: "# Another Note")
        XCTAssertEqual(store.index.activeNoteId, secondNote.id)
        let reimportSummary = await store.importURLs([externalFile])
        XCTAssertEqual(reimportSummary.importedCount, 0)
        XCTAssertEqual(store.index.notes.count, 2)
        XCTAssertEqual(store.index.activeNoteId, linkedNote.id)

        // Reloading from disk preserves externally-linked notes outside rootURL.
        let reloaded = LibraryStore(rootURL: tempRoot)
        XCTAssertEqual(reloaded.index.notes.count, 2)
        XCTAssertEqual(reloaded.index.activeNoteId, linkedNote.id)
        XCTAssertEqual(reloaded.activeContent, "# Original Spec\nEdited in-place")

        // Deleting an externally-linked note unlinks it without deleting the original file on disk.
        XCTAssertTrue(reloaded.deleteNote(linkedNote.id))
        XCTAssertEqual(reloaded.index.notes.count, 1)
        XCTAssertEqual(reloaded.index.activeNoteId, secondNote.id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: externalFile.path))
    }

    func testPromptForSaveOnLeaveWritesChosenURLInPlaceAndDiscardsEmptyDrafts() async throws {
        let existing = store.createNote(content: "# Existing\nStay selected")
        let notesDir = tempRoot.appendingPathComponent("Notes", isDirectory: true)

        let destinationDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClarityPad-SavePrompt-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: destinationDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: destinationDir) }
        let chosenURL = destinationDir.appendingPathComponent("ChosenNote.md")

        var promptCalls = 0
        store.saveDestinationHandler = { _, _ in
            promptCalls += 1
            return chosenURL
        }

        // Empty draft created with promptForSaveOnLeave: true writes no file to rootURL and is discarded on leave.
        let emptyDraft = store.createNote(content: "", promptForSaveOnLeave: true)
        XCTAssertTrue(emptyDraft.needsSaveLocation)
        XCTAssertFalse(FileManager.default.fileExists(atPath: notesDir.appendingPathComponent("New Note.md").path))

        store.selectNote(existing.id)
        XCTAssertEqual(promptCalls, 0)
        XCTAssertFalse(store.index.notes.contains(where: { $0.id == emptyDraft.id }))

        // Non-empty draft skips premature write in rootURL until leaving, then writes chosen URL in-place.
        let draft = store.createNote(content: "", promptForSaveOnLeave: true)
        store.updateActiveNoteContent("# Draft Note\nSaved via prompt")
        store.flushPendingSaves()
        XCTAssertFalse(FileManager.default.fileExists(atPath: notesDir.appendingPathComponent("Draft Note.md").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: chosenURL.path))

        store.selectNote(existing.id)
        XCTAssertEqual(promptCalls, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: chosenURL.path))
        XCTAssertEqual(try String(contentsOf: chosenURL, encoding: .utf8), "# Draft Note\nSaved via prompt")
        XCTAssertFalse(FileManager.default.fileExists(atPath: notesDir.appendingPathComponent("Draft Note.md").path))

        let savedDraft = try XCTUnwrap(store.index.notes.first(where: { $0.id == draft.id }))
        XCTAssertFalse(savedDraft.needsSaveLocation)
        XCTAssertEqual(savedDraft.externalFilePath, chosenURL.standardizedFileURL.path)
        XCTAssertEqual(savedDraft.title, "ChosenNote")

        // Subsequent edits write directly to chosenURL and re-importing chosenURL does not duplicate it.
        store.selectNote(draft.id)
        store.updateActiveNoteContent("# Draft Note\nUpdated in place")
        store.flushPendingSaves()
        XCTAssertEqual(try String(contentsOf: chosenURL, encoding: .utf8), "# Draft Note\nUpdated in place")

        let countBeforeReimport = store.index.notes.count
        let reimport = await store.importURLs([chosenURL])
        XCTAssertEqual(reimport.importedCount, 0)
        XCTAssertEqual(store.index.notes.count, countBeforeReimport)
    }

    func testReorderNoteRelativeInAllNotesAndInFolder() {
        let f1 = store.createFolder(name: "Notes")
        let f2 = store.createFolder(name: "Work")
        let a = store.createNote(in: f1.id, content: "Alpha")
        let b = store.createNote(in: f1.id, content: "Beta")
        let c = store.createNote(in: f2.id, content: "Gamma")

        // Folder-relative reorder: move bottom note `b` to `a`'s top slot inside `f1`.
        XCTAssertTrue(store.reorderNote(b.id, relativeTo: a.id, inAllNotes: false))
        let f1Ordered = store.index.notes
            .filter { $0.folderId == f1.id }
            .sorted { $0.order < $1.order }
            .map(\.id)
        XCTAssertEqual(f1Ordered, [b.id, a.id])
        // Cross-folder reorder is rejected when inAllNotes == false.
        XCTAssertFalse(store.reorderNote(c.id, relativeTo: a.id, inAllNotes: false))

        // All-Notes relative reorder: place `a` above the topmost note in displayedSections, then below bottommost.
        store.selectAllNotes()
        let beforeAll = store.displayedSections.flatMap(\.notes).map(\.id)
        XCTAssertEqual(beforeAll.count, 3)
        let topId = beforeAll[0]
        let bottomId = beforeAll[2]
        let movingId = (topId == a.id) ? b.id : a.id

        XCTAssertTrue(store.reorderNote(movingId, relativeTo: topId, inAllNotes: true))
        XCTAssertEqual(store.displayedSections.flatMap(\.notes).first?.id, movingId)

        let currentBottomId = store.displayedSections.flatMap(\.notes).last?.id ?? bottomId
        XCTAssertTrue(store.reorderNote(movingId, relativeTo: currentBottomId, inAllNotes: true))
        XCTAssertEqual(store.displayedSections.flatMap(\.notes).last?.id, movingId)
    }
}
