import Foundation
import XCTest

final class FinderMigrationAndMultiSelectTests: XCTestCase {

    private var tempDirs: [URL] = []

    override func tearDownWithError() throws {
        for dir in tempDirs {
            try? FileManager.default.removeItem(at: dir)
        }
        tempDirs.removeAll()
    }

    private func makeScratchDir(prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClarityPad-F3-\(prefix)-\(UUID().uuidString)", isDirectory: true)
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

    @MainActor
    private func makeIsolatedDiskManager(suite: TemporaryDefaults, pickedURL: URL? = nil, promptCounter: UnsafeMutablePointer<Int>? = nil) -> SpaceDiskManager {
        let mgr = SpaceDiskManager(defaults: suite.defaults)
        if let pickedURL {
            mgr.parentDirectoryPicker = {
                promptCounter?.pointee += 1
                return pickedURL
            }
        }
        return mgr
    }

    // MARK: - F3.1 Home Folder Grant & Legacy Key Reuse

    @MainActor
    func testHomeFolderSuggestsClarityPadAndReusesExistingGrantKey() throws {
        XCTAssertEqual(SpaceDiskManager.suggestedFolderName, "ClarityPad")

        // 1. Existing user with pre-granted `ClarityPad Spaces` parent must NEVER be re-prompted.
        let legacySuite = try TemporaryDefaults("F31-Legacy")
        defer { legacySuite.remove() }

        let scratch = try makeScratchDir(prefix: "F31-LegacySpaces")
        let legacySpacesDir = scratch.appendingPathComponent("ClarityPad Spaces", isDirectory: true)
        try FileManager.default.createDirectory(at: legacySpacesDir, withIntermediateDirectories: true)

        let seedMgr = SpaceDiskManager(defaults: legacySuite.defaults)
        seedMgr.registerSpacesParentDirectory(legacySpacesDir)

        var legacyPrompts = 0
        let reloadMgr = makeIsolatedDiskManager(suite: legacySuite, pickedURL: scratch, promptCounter: &legacyPrompts)
        let workspaceRoot = try makeScratchDir(prefix: "F31-Work")
        let engine = SpaceSyncEngine(baseCacheDirectory: workspaceRoot.appendingPathComponent("base", isDirectory: true), diskManager: reloadMgr)
        let store = LibraryStore(rootURL: workspaceRoot, spaceSyncEngine: engine)

        let resolvedHome = store.resolveOrPromptProjectsHomeDirectory(allowPrompt: true, allowTestFallbackToRoot: false)
        XCTAssertEqual(
            NoteTextUtilities.normalizeAbsoluteNFCPath(resolvedHome?.standardizedFileURL.path ?? ""),
            NoteTextUtilities.normalizeAbsoluteNFCPath(legacySpacesDir.standardizedFileURL.path)
        )
        XCTAssertEqual(legacyPrompts, 0, "Previously granted ClarityPad Spaces parent must reuse bookmark without prompting")

        // 2. First-time user without prior grant prompts ONCE, persists, and never re-prompts on subsequent calls.
        let freshSuite = try TemporaryDefaults("F31-Fresh")
        defer { freshSuite.remove() }
        let newHomeDir = scratch.appendingPathComponent("ClarityPad", isDirectory: true)
        try FileManager.default.createDirectory(at: newHomeDir, withIntermediateDirectories: true)

        var freshPrompts = 0
        let freshMgr = makeIsolatedDiskManager(suite: freshSuite, pickedURL: newHomeDir, promptCounter: &freshPrompts)
        let freshEngine = SpaceSyncEngine(baseCacheDirectory: workspaceRoot.appendingPathComponent("base2", isDirectory: true), diskManager: freshMgr)
        let freshStore = LibraryStore(rootURL: workspaceRoot, spaceSyncEngine: freshEngine)

        let first = freshStore.resolveOrPromptProjectsHomeDirectory(allowPrompt: true, allowTestFallbackToRoot: false)
        let second = freshStore.resolveOrPromptProjectsHomeDirectory(allowPrompt: true, allowTestFallbackToRoot: false)
        XCTAssertEqual(freshPrompts, 1)
        XCTAssertEqual(first?.standardizedFileURL.path, newHomeDir.standardizedFileURL.path)
        XCTAssertEqual(second?.standardizedFileURL.path, newHomeDir.standardizedFileURL.path)
    }

    // MARK: - F3.2 New Project Flow, Disk Rename, & Home-Only Trash Rule (§3.3)

    @MainActor
    func testCreateNewProjectOpensUntitledNoteRenameOnDiskAndTrashUndoOnlyInsideHome() async throws {
        let suite = try TemporaryDefaults("F32")
        defer { suite.remove() }

        let scratch = try makeScratchDir(prefix: "F32-Scratch")
        let homeDir = scratch.appendingPathComponent("Documents/ClarityPad", isDirectory: true)
        let extDir = scratch.appendingPathComponent("Desktop/ExternalRepo", isDirectory: true)
        let workspaceRoot = try makeScratchDir(prefix: "F32-Work")
        try FileManager.default.createDirectory(at: homeDir, withIntermediateDirectories: true)
        try writeUTF8("# Keep External\nDo not delete folder.", to: extDir.appendingPathComponent("repo-doc.md"))

        let mgr = makeIsolatedDiskManager(suite: suite, pickedURL: homeDir)
        let engine = SpaceSyncEngine(baseCacheDirectory: workspaceRoot.appendingPathComponent("base", isDirectory: true), diskManager: mgr)
        let store = LibraryStore(rootURL: workspaceRoot, spaceSyncEngine: engine)

        // 1. Create New Project -> folder created in ClarityPad Home, selected, and opens Untitled.md.
        let proj = try XCTUnwrap(store.createNewProject(named: "Physiology", createInitialNote: true, select: true))
        XCTAssertTrue(proj.isLinkedFinderProject)
        XCTAssertTrue(store.isProjectInsideClarityPadHome(proj))
        let projDir = homeDir.appendingPathComponent("Physiology", isDirectory: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: projDir.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: projDir.appendingPathComponent("Untitled.md").path))
        XCTAssertEqual(store.index.activeFolderId, proj.id)
        XCTAssertEqual(store.activeNote?.folderId, proj.id)
        XCTAssertEqual(store.activeNote?.relativePath, "Untitled.md")

        // Type & flush inside new project, then rename project on disk inside Home.
        store.updateActiveNoteContent("# Cardiac Physiology\nStroke volume.")
        store.flushPendingSaves()
        XCTAssertTrue(store.renameFolder(proj.id, to: "Cardiology"))
        let renamedDir = homeDir.appendingPathComponent("Cardiology", isDirectory: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: renamedDir.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: projDir.path))
        let updatedProj = try XCTUnwrap(store.index.folders.first(where: { $0.id == proj.id }))
        XCTAssertEqual(updatedProj.name, "Cardiology")

        // Collision on second project with same name -> "Cardiology 2".
        let proj2 = try XCTUnwrap(store.createNewProject(named: "Cardiology", createInitialNote: true, select: false))
        XCTAssertTrue(FileManager.default.fileExists(atPath: homeDir.appendingPathComponent("Cardiology 2").path))
        _ = proj2

        // 2. Externally opened folder NEVER deletes folder and NEVER renames disk directory on renameFolder.
        let extProj = store.openLinkedProject(at: extDir, select: false)
        XCTAssertFalse(store.isProjectInsideClarityPadHome(extProj))
        XCTAssertFalse(store.deleteFolder(extProj.id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: extDir.appendingPathComponent("repo-doc.md").path))

        XCTAssertTrue(store.renameFolder(extProj.id, to: "Renamed Display Only"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: extDir.path), "External folder path on disk must remain untouched")
        XCTAssertEqual(store.index.folders.first(where: { $0.id == extProj.id })?.name, "Renamed Display Only")

        // 3. Removing ANY linked project (even inside Home) only unlinks from sidebar and NEVER deletes/trashes disk files.
        XCTAssertFalse(store.deleteFolder(proj.id))
        XCTAssertTrue(store.removeLinkedProjectFromSidebar(proj.id))
        XCTAssertFalse(store.index.folders.contains(where: { $0.id == proj.id }))
        XCTAssertTrue(FileManager.default.fileExists(atPath: renamedDir.path))
        let preservedText = try readUTF8(renamedDir.appendingPathComponent("Untitled.md"))
        XCTAssertEqual(preservedText, "# Cardiac Physiology\nStroke volume.")
    }

    // MARK: - F3.3 Zero-Copy Workspace Migration & Optional Sandbox Move Prompt

    @MainActor
    func testLegacyWorkspaceZeroCopyMigrationAndOneTimeSandboxFinderMove() async throws {
        // Simulate a legacy pre-F3 workspace living inside macOS sandbox container path.
        let sandboxBase = try makeScratchDir(prefix: "F33-Sandbox")
        let containerRoot = sandboxBase
            .appendingPathComponent("Library/Containers/pl.falami.studio.ClarityPad/Data/Documents/ClarityPad", isDirectory: true)
        let desktopDir = try makeScratchDir(prefix: "F33-Desktop")
        let pinnedExternal = desktopDir.appendingPathComponent("PinnedSpec.md")
        try writeUTF8("# External Spec\nPinned on Desktop", to: pinnedExternal)

        // Seed pre-F3 workspace with two local folders + notes + active selection + pinned external note.
        let legacyStore = LibraryStore(rootURL: containerRoot, enableFinderFirstMigration: false)
        let notesFolder = legacyStore.createFolder(name: "Notes", select: true)
        let studyFolder = legacyStore.createFolder(name: "Study", select: false)
        let n1 = legacyStore.createNote(in: notesFolder.id, title: "Syllabus", content: "# Syllabus\nWeek 1-12", promptForSaveOnLeave: false)
        let n2 = legacyStore.createNote(in: studyFolder.id, title: "Anatomy", content: "# Anatomy\nBrachial plexus", promptForSaveOnLeave: false)
        _ = await legacyStore.importURLs([pinnedExternal], intoFolderId: notesFolder.id)
        legacyStore.selectNote(n2.id)
        legacyStore.flushPendingSaves()

        let preNotesCount = legacyStore.folderNoteCounts[notesFolder.id]
        let preStudyCount = legacyStore.folderNoteCounts[studyFolder.id]
        XCTAssertEqual(preNotesCount, 2)
        XCTAssertEqual(preStudyCount, 1)

        // Upgrade via Finder-First F3 migration (first launch): MUST NOT move any file until user clicks [Move].
        let suiteNotNow = try TemporaryDefaults("F33-NotNow")
        defer { suiteNotNow.remove() }
        let upgraded = LibraryStore(rootURL: containerRoot, spaceSyncEngine: SpaceSyncEngine(baseCacheDirectory: containerRoot.appendingPathComponent(".claritypad/shared-base"), diskManager: makeIsolatedDiskManager(suite: suiteNotNow)), enableFinderFirstMigration: true)

        XCTAssertTrue(upgraded.index.ui.didMigrateFinderFirstF3)
        XCTAssertTrue(upgraded.shouldOfferMoveNotesToFinderPrompt, "Sandbox container workspace should offer Move once")
        XCTAssertEqual(upgraded.index.activeNoteId, n2.id)
        XCTAssertEqual(upgraded.activeContent, "# Anatomy\nBrachial plexus")
        XCTAssertEqual(upgraded.folderNoteCounts[notesFolder.id], preNotesCount)
        XCTAssertEqual(upgraded.folderNoteCounts[studyFolder.id], preStudyCount)

        // Zero files moved on launch.
        XCTAssertTrue(FileManager.default.fileExists(atPath: containerRoot.appendingPathComponent("Notes/Syllabus.md").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: containerRoot.appendingPathComponent("Study/Anatomy.md").path))
        for folder in upgraded.index.folders {
            XCTAssertTrue(folder.isLinkedFinderProject)
            _ = await upgraded.rescanLinkedProjectNow(folder.id)
        }
        // Counts & pinned external file must remain intact after initial scan!
        XCTAssertEqual(upgraded.folderNoteCounts[notesFolder.id], preNotesCount)
        XCTAssertEqual(upgraded.folderNoteCounts[studyFolder.id], preStudyCount)
        XCTAssertEqual(upgraded.index.activeNoteId, n2.id)
        _ = n1

        // Clicking [Not now] persists `didOfferFinderHomeMove = true` and never re-prompts on relaunch.
        upgraded.dismissMoveNotesToFinderPrompt()
        XCTAssertFalse(upgraded.shouldOfferMoveNotesToFinderPrompt)
        XCTAssertTrue(upgraded.index.ui.didOfferFinderHomeMove)
        let relaunchedAfterDismiss = LibraryStore(rootURL: containerRoot, enableFinderFirstMigration: true)
        XCTAssertFalse(relaunchedAfterDismiss.shouldOfferMoveNotesToFinderPrompt)

        // Now test clicking [Move] on a second copy of a legacy sandbox workspace -> moves each folder cleanly to Documents/ClarityPad!
        let containerCopy = sandboxBase
            .appendingPathComponent("Library/Containers/copy2/Data/Documents/ClarityPad", isDirectory: true)
        let finderHome = try makeScratchDir(prefix: "F33-FinderHome")
        let legacyCopy = LibraryStore(rootURL: containerCopy, enableFinderFirstMigration: false)
        let fA = legacyCopy.createFolder(name: "Notes", select: true)
        let fB = legacyCopy.createFolder(name: "Projects", select: false)
        let fANote = legacyCopy.createNote(in: fA.id, title: "Alpha", content: "# Alpha\nContainer note", promptForSaveOnLeave: false)
        let fBNote = legacyCopy.createNote(in: fB.id, title: "Beta", content: "# Beta\nProject note", promptForSaveOnLeave: false)
        _ = await legacyCopy.importURLs([pinnedExternal], intoFolderId: fA.id)
        legacyCopy.selectNote(fBNote.id)
        legacyCopy.flushPendingSaves()

        let moveSuite = try TemporaryDefaults("F33-Move")
        defer { moveSuite.remove() }
        let moveMgr = makeIsolatedDiskManager(suite: moveSuite, pickedURL: finderHome)
        let moveEngine = SpaceSyncEngine(baseCacheDirectory: containerCopy.appendingPathComponent(".claritypad/shared-base"), diskManager: moveMgr)
        let upgradedForMove = LibraryStore(rootURL: containerCopy, spaceSyncEngine: moveEngine, enableFinderFirstMigration: true)
        XCTAssertTrue(upgradedForMove.shouldOfferMoveNotesToFinderPrompt)

        XCTAssertTrue(upgradedForMove.moveMigratedFoldersToFinderHome())
        XCTAssertFalse(upgradedForMove.shouldOfferMoveNotesToFinderPrompt)
        XCTAssertTrue(upgradedForMove.index.ui.didOfferFinderHomeMove)

        // Folders moved to finderHome and removed from sandbox containerRoot.
        XCTAssertTrue(FileManager.default.fileExists(atPath: finderHome.appendingPathComponent("Notes/Alpha.md").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: finderHome.appendingPathComponent("Projects/Beta.md").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: containerCopy.appendingPathComponent("Notes").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: containerCopy.appendingPathComponent("Projects").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: pinnedExternal.path), "Standalone Desktop file must remain in place")

        XCTAssertEqual(upgradedForMove.contentForNote(id: fANote.id), "# Alpha\nContainer note")
        XCTAssertEqual(upgradedForMove.activeContent, "# Beta\nProject note")
        XCTAssertEqual(upgradedForMove.folderNoteCounts[fA.id], 2)
        XCTAssertEqual(upgradedForMove.folderNoteCounts[fB.id], 1)
    }

    // MARK: - F3.4 Shared Space Migration Links Healthy Materialized or Falls Back to Workspace Copy

    @MainActor
    func testSharedSpaceMigrationUsesHealthyMaterializedFolderOrFallsBackWithoutDeletingCopies() async throws {
        let workspaceRoot = try makeScratchDir(prefix: "F34-Work")
        let spacesParent = try makeScratchDir(prefix: "F34-SpacesParent")
        let healthyMatDir = spacesParent.appendingPathComponent("TeamSpaceA", isDirectory: true)
        let staleMatDir = spacesParent.appendingPathComponent("TeamSpaceB", isDirectory: true)

        let bodyA = "# Shared Doc A\nSynchronized content."
        let bodyB = "# Shared Doc B\nWorkspace newer edit."
        let shaA = NoteTextUtilities.contentHash(bodyA)
        let shaB = NoteTextUtilities.contentHash(bodyB)

        // Seed materialized directory A matching remote + including hidden system files (README/AGENTS/INDEX).
        try writeUTF8(bodyA, to: healthyMatDir.appendingPathComponent("docs/doc-a.md"))
        try writeUTF8("# Space Agents", to: healthyMatDir.appendingPathComponent("AGENTS.md"))
        try writeUTF8("# Space Index", to: healthyMatDir.appendingPathComponent("INDEX.md"))
        try writeUTF8("# Space Readme", to: healthyMatDir.appendingPathComponent("README.md"))

        // Seed materialized directory B with STALE diverged content.
        try writeUTF8("# Shared Doc B\nOLD STALE CONTENT ON DISK", to: staleMatDir.appendingPathComponent("doc-b.md"))

        // Build pre-F3 workspace index & workspace copies on disk.
        try writeUTF8(bodyA, to: workspaceRoot.appendingPathComponent("TeamSpaceA/doc-a.md"))
        try writeUTF8(bodyB, to: workspaceRoot.appendingPathComponent("TeamSpaceB/doc-b.md"))

        let now = Date()
        let folderA = LibraryFolder(
            id: "fld_sha_a",
            name: "TeamSpaceA",
            directoryName: "TeamSpaceA",
            order: 0,
            createdAt: now,
            updatedAt: now,
            sharedSpace: SharedSpaceConfig(
                owner: "alice",
                repo: "team-space-a",
                branch: "main",
                role: .owner,
                visibility: .private,
                localMaterializedPath: healthyMatDir.path
            )
        )
        let folderB = LibraryFolder(
            id: "fld_sha_b",
            name: "TeamSpaceB",
            directoryName: "TeamSpaceB",
            order: 1,
            createdAt: now,
            updatedAt: now,
            sharedSpace: SharedSpaceConfig(
                owner: "alice",
                repo: "team-space-b",
                branch: "main",
                role: .editor,
                visibility: .private,
                localMaterializedPath: staleMatDir.path
            )
        )
        let noteA = LibraryNote(
            id: "nte_sha_a",
            folderId: folderA.id,
            relativePath: "TeamSpaceA/doc-a.md",
            title: "Shared Doc A",
            titleManual: true,
            kind: .markdownFile,
            order: 0,
            createdAt: now,
            updatedAt: now,
            byteSize: bodyA.utf8.count,
            contentHash: shaA,
            snippet: "",
            searchText: "Shared Doc A",
            remote: SharedNoteRemote(path: "docs/doc-a.md", baseBlobSha: "blobA")
        )
        let noteB = LibraryNote(
            id: "nte_sha_b",
            folderId: folderB.id,
            relativePath: "TeamSpaceB/doc-b.md",
            title: "Shared Doc B",
            titleManual: true,
            kind: .markdownFile,
            order: 0,
            createdAt: now,
            updatedAt: now,
            byteSize: bodyB.utf8.count,
            contentHash: shaB,
            snippet: "",
            searchText: "Shared Doc B",
            remote: SharedNoteRemote(path: "doc-b.md", baseBlobSha: "blobB")
        )
        let seedIndex = LibraryWorkspaceIndex(
            activeFolderId: folderA.id,
            activeNoteId: noteA.id,
            folders: [folderA, folderB],
            notes: [noteA, noteB]
        )
        let metaDir = workspaceRoot.appendingPathComponent(".claritypad", isDirectory: true)
        try FileManager.default.createDirectory(at: metaDir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        try encoder.encode(seedIndex).write(to: metaDir.appendingPathComponent("workspace.json"))

        // Launch with F3 migration enabled.
        let store = LibraryStore(rootURL: workspaceRoot, enableFinderFirstMigration: true)
        let migratedA = try XCTUnwrap(store.index.folders.first(where: { $0.id == folderA.id }))
        let migratedB = try XCTUnwrap(store.index.folders.first(where: { $0.id == folderB.id }))

        XCTAssertTrue(migratedA.isLinkedFinderProject)
        XCTAssertEqual(
            NoteTextUtilities.normalizeAbsoluteNFCPath(migratedA.linkedDirectoryPath ?? ""),
            NoteTextUtilities.normalizeAbsoluteNFCPath(healthyMatDir.standardizedFileURL.path)
        )
        XCTAssertTrue(migratedB.isLinkedFinderProject)
        XCTAssertEqual(
            NoteTextUtilities.normalizeAbsoluteNFCPath(migratedB.linkedDirectoryPath ?? ""),
            NoteTextUtilities.normalizeAbsoluteNFCPath(workspaceRoot.appendingPathComponent("TeamSpaceB").standardizedFileURL.path),
            "Mismatched materialized directory must fall back cleanly to workspace copy"
        )

        _ = await store.rescanLinkedProjectNow(folderA.id)
        _ = await store.rescanLinkedProjectNow(folderB.id)

        // Note counts match exact pre-migration user counts (hidden AGENTS/INDEX/README excluded!).
        XCTAssertEqual(store.folderNoteCounts[folderA.id], 1)
        XCTAssertEqual(store.sortedNotes(for: folderA.id).map(\.id), [noteA.id])
        XCTAssertEqual(store.folderNoteCounts[folderB.id], 1)

        // Neither disk copy was deleted automatically before F4!
        XCTAssertTrue(FileManager.default.fileExists(atPath: healthyMatDir.appendingPathComponent("docs/doc-a.md").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: workspaceRoot.appendingPathComponent("TeamSpaceA/doc-a.md").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: staleMatDir.appendingPathComponent("doc-b.md").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: workspaceRoot.appendingPathComponent("TeamSpaceB/doc-b.md").path))
    }

    // MARK: - Bulk Selection Scope (Cmd+A), Bulk Move & Bulk Delete + Single Undo

    @MainActor
    func testBulkSelectAllScopeAndBulkDeleteMoveWithSingleUndo() async throws {
        let workspaceRoot = try makeScratchDir(prefix: "F3-BulkWork")
        let projADir = try makeScratchDir(prefix: "F3-BulkProjA")
        let projBDir = try makeScratchDir(prefix: "F3-BulkProjB")

        try writeUTF8("# Root 1\nBody R1", to: projADir.appendingPathComponent("r1.md"))
        try writeUTF8("# Root 2\nBody R2", to: projADir.appendingPathComponent("r2.md"))
        try writeUTF8("# Sub 1\nBody S1", to: projADir.appendingPathComponent("SubA/s1.md"))
        try writeUTF8("# Özet Ders\nTurkish/German match", to: projADir.appendingPathComponent("SubA/Özet.md"))
        try writeUTF8("# Sub 3\nBody S3", to: projADir.appendingPathComponent("SubA/s3.md"))
        try FileManager.default.createDirectory(at: projBDir.appendingPathComponent("SubB", isDirectory: true), withIntermediateDirectories: true)

        let store = LibraryStore(rootURL: workspaceRoot)
        let projA = store.openLinkedProject(at: projADir)
        let projB = store.openLinkedProject(at: projBDir, select: false)
        _ = await store.rescanLinkedProjectNow(projA.id)
        _ = await store.rescanLinkedProjectNow(projB.id)

        let grouped: [String: [LibraryNote]] = [
            projA.id: store.sortedNotes(for: projA.id),
            projB.id: store.sortedNotes(for: projB.id),
        ]

        // 1. Cmd+A scope when hovering/selecting project vs specific subfolder vs active search filter
        let allInProjA = LibraryStore.bulkSelectableNotes(
            folderId: projA.id,
            subfolderRelativePath: nil,
            folders: store.sortedFolders,
            notesByFolderId: grouped,
            searchQuery: ""
        )
        XCTAssertEqual(allInProjA.count, 5)

        let onlySubA = LibraryStore.bulkSelectableNotes(
            folderId: projA.id,
            subfolderRelativePath: "SubA",
            folders: store.sortedFolders,
            notesByFolderId: grouped,
            searchQuery: ""
        )
        XCTAssertEqual(onlySubA.count, 3)
        XCTAssertEqual(Set(onlySubA.map(\.relativePath)), Set(["SubA/s1.md", "SubA/Özet.md", "SubA/s3.md"]))

        let filteredSubA = LibraryStore.bulkSelectableNotes(
            folderId: projA.id,
            subfolderRelativePath: "SubA",
            folders: store.sortedFolders,
            notesByFolderId: grouped,
            searchQuery: "ozet"
        )
        XCTAssertEqual(filteredSubA.map(\.relativePath), ["SubA/Özet.md"])

        // 2. Bulk Move: move all 3 SubA notes at once into ProjB/SubB.
        let movedCount = store.moveNotes(Set(onlySubA.map(\.id)), toFolder: projB.id, subfolderRelativePath: "SubB")
        XCTAssertEqual(movedCount, 3)
        XCTAssertEqual(store.folderNoteCounts[projA.id], 2)
        XCTAssertEqual(store.folderNoteCounts[projB.id], 3)
        XCTAssertTrue(FileManager.default.fileExists(atPath: projBDir.appendingPathComponent("SubB/s1.md").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: projBDir.appendingPathComponent("SubB/Özet.md").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: projBDir.appendingPathComponent("SubB/s3.md").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: projADir.appendingPathComponent("SubA/s1.md").path))

        // 3. Bulk Unlink -> removes all 3 from sidebar in one atomic batch, LEAVES ALL FINDER FILES ON DISK,
        // persists unlink suppression across rescan, and 5s Undo restores ALL 3!
        let idsToDelete = Set(onlySubA.map(\.id))
        let deletedCount = store.deleteNotes(idsToDelete)
        XCTAssertEqual(deletedCount, 3)
        XCTAssertEqual(store.folderNoteCounts[projB.id, default: 0], 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: projBDir.appendingPathComponent("SubB/s1.md").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: projBDir.appendingPathComponent("SubB/Özet.md").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: projBDir.appendingPathComponent("SubB/s3.md").path))
        XCTAssertEqual(store.activeUndo?.message, "Removed 3 notes from library.")
        XCTAssertEqual(ClarityL10n.string(for: .notNow, language: .turkish), "Şimdi değil")

        // Rescanning must keep unlinked notes hidden until Undo or explicit relink.
        _ = await store.rescanLinkedProjectNow(projB.id)
        XCTAssertEqual(store.folderNoteCounts[projB.id, default: 0], 0)

        XCTAssertTrue(store.undoLastDestructiveAction())
        XCTAssertEqual(store.folderNoteCounts[projB.id], 3)
        XCTAssertTrue(FileManager.default.fileExists(atPath: projBDir.appendingPathComponent("SubB/s1.md").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: projBDir.appendingPathComponent("SubB/Özet.md").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: projBDir.appendingPathComponent("SubB/s3.md").path))
        XCTAssertEqual(try readUTF8(projBDir.appendingPathComponent("SubB/Özet.md")), "# Özet Ders\nTurkish/German match")
    }
}
