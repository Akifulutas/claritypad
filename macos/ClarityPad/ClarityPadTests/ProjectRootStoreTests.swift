import CoreServices
import Foundation
import XCTest

final class ProjectRootStoreTests: XCTestCase {

    private var tempDirs: [URL] = []

    override func tearDownWithError() throws {
        for dir in tempDirs {
            try? FileManager.default.removeItem(at: dir)
        }
        tempDirs.removeAll()
    }

    private func makeScratchDir(prefix: String = "F1Test") throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClarityPad-\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempDirs.append(dir)
        return dir
    }

    private func writeUTF8(_ content: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(content.utf8).write(to: url, options: .atomic)
    }

    private func snapshotTree(of root: URL) throws -> [String: Data] {
        var out: [String: Data] = [:]
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey]
        ) else {
            return out
        }
        for case let fileURL as URL in enumerator {
            let isRegular = (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false
            guard isRegular else { continue }
            let rel = fileURL.path.replacingOccurrences(of: root.path + "/", with: "")
            out[rel] = try Data(contentsOf: fileURL)
        }
        return out
    }

    @MainActor
    func testOpenLinkedProjectSubfolderTreeHeadingAndStemTitleAndNFCNormalization() async throws {
        let workspaceRoot = try makeScratchDir(prefix: "Workspace")
        let projectDir = try makeScratchDir(prefix: "Physiology")

        // Mix of headed Markdown, plain prose Markdown, nested subfolders, empty subfolder, and NFD Unicode filenames.
        try writeUTF8("# Cardiac Cycle\n\nStroke volume and preload.", to: projectDir.appendingPathComponent("cardiac.md"))
        try writeUTF8("Just plain prose without any markdown heading.", to: projectDir.appendingPathComponent("plain-note.md"))
        try writeUTF8("## Autonomic Control\n\nSympathetic tone.", to: projectDir.appendingPathComponent("Neuro/Autonomic.md"))
        try writeUTF8("# Week 1 Notes\n\nIntro concepts.", to: projectDir.appendingPathComponent("Neuro/Week 1/intro.md"))
        let nfdName = "I\u{0307}c\u{0327}indekiler U\u{0308}bung.md"
        try writeUTF8("Turkish & German file without heading.", to: projectDir.appendingPathComponent(nfdName))
        try FileManager.default.createDirectory(
            at: projectDir.appendingPathComponent("EmptyLab", isDirectory: true),
            withIntermediateDirectories: true
        )
        // Ignored folders/files should never leak into sidebar listing.
        try writeUTF8("ignored", to: projectDir.appendingPathComponent(".git/config.md"))
        try writeUTF8("ignored", to: projectDir.appendingPathComponent("node_modules/pkg/README.md"))

        let store = LibraryStore(rootURL: workspaceRoot)
        let folder = store.openLinkedProject(at: projectDir)
        XCTAssertTrue(folder.isLinkedFinderProject)
        XCTAssertEqual(folder.sortOrder, .dateModified)
        XCTAssertFalse(store.canDeleteFolder(folder.id), "Externally opened Finder projects must never be deletable")

        // Opening the exact same folder again deduplicates cleanly instead of pinning twice.
        let duplicate = store.openLinkedProject(at: projectDir)
        XCTAssertEqual(duplicate.id, folder.id)
        XCTAssertEqual(store.index.folders.filter(\.isLinkedFinderProject).count, 1)

        let snap = await store.rescanLinkedProjectNow(folder.id)
        XCTAssertEqual(snap?.status, .healthy)

        let subdirs = store.linkedProjectSubdirectories[folder.id] ?? []
        XCTAssertEqual(Set(subdirs), Set(["Neuro", "Neuro/Week 1", "EmptyLab"]))
        XCTAssertFalse(subdirs.contains(".git"))
        XCTAssertFalse(subdirs.contains("node_modules"))

        let folderNotes = store.index.notes.filter { $0.folderId == folder.id }
        XCTAssertEqual(folderNotes.count, 5)
        XCTAssertTrue(folderNotes.contains { $0.title == "Cardiac Cycle" && $0.relativePath == "cardiac.md" })
        XCTAssertTrue(folderNotes.contains { $0.title == "plain-note" && $0.relativePath == "plain-note.md" })
        XCTAssertTrue(folderNotes.contains { $0.title == "Autonomic Control" && $0.relativePath == "Neuro/Autonomic.md" })
        XCTAssertTrue(folderNotes.contains { $0.title == "Week 1 Notes" && $0.relativePath == "Neuro/Week 1/intro.md" })
        XCTAssertTrue(folderNotes.contains {
            $0.title == "İçindekiler Übung" && $0.relativePath == "İçindekiler Übung.md"
        })

        // Verify persistence across relaunch without copying notes into workspaceRoot.
        let relaunched = LibraryStore(rootURL: workspaceRoot, preloadActiveNote: false)
        let restoredFolder = try XCTUnwrap(relaunched.index.folders.first(where: { $0.id == folder.id }))
        XCTAssertTrue(restoredFolder.isLinkedFinderProject)
        XCTAssertNotNil(restoredFolder.linkedDirectoryBookmarkData)
        let relaunchSnap = await relaunched.rescanLinkedProjectNow(folder.id)
        XCTAssertEqual(relaunchSnap?.status, .healthy)
        XCTAssertEqual(relaunched.index.notes.filter { $0.folderId == folder.id }.count, 5)
    }

    @MainActor
    func testProjectSortOrderDateModifiedAndNameAndOrderingPersistence() async throws {
        let workspaceRoot = try makeScratchDir(prefix: "WorkspaceSort")
        let projectDir = try makeScratchDir(prefix: "SortProj")

        let alphaURL = projectDir.appendingPathComponent("alpha.md")
        let betaURL = projectDir.appendingPathComponent("beta.md")
        let gammaURL = projectDir.appendingPathComponent("gamma.md")
        try writeUTF8("# Alpha\nOldest", to: alphaURL)
        try writeUTF8("# Beta\nMiddle", to: betaURL)
        try writeUTF8("# Gamma\nNewest", to: gammaURL)

        let t1 = Date(timeIntervalSince1970: 1_700_000_000)
        let t2 = Date(timeIntervalSince1970: 1_700_001_000)
        let t3 = Date(timeIntervalSince1970: 1_700_002_000)
        try FileManager.default.setAttributes([.modificationDate: t1], ofItemAtPath: alphaURL.path)
        try FileManager.default.setAttributes([.modificationDate: t3], ofItemAtPath: betaURL.path)
        try FileManager.default.setAttributes([.modificationDate: t2], ofItemAtPath: gammaURL.path)

        let store = LibraryStore(rootURL: workspaceRoot)
        let folder = store.openLinkedProject(at: projectDir)
        _ = await store.rescanLinkedProjectNow(folder.id)

        // Default: Date modified descending -> Beta (t3), Gamma (t2), Alpha (t1)
        XCTAssertEqual(store.sortedNotes(for: folder.id).map(\.title), ["Beta", "Gamma", "Alpha"])

        // Switch to Name ascending -> Alpha, Beta, Gamma
        store.setProjectSortOrder(.name, for: folder.id)
        XCTAssertEqual(store.sortedNotes(for: folder.id).map(\.title), ["Alpha", "Beta", "Gamma"])

        // Persists across relaunch
        let relaunched = LibraryStore(rootURL: workspaceRoot, preloadActiveNote: false)
        XCTAssertEqual(relaunched.index.folders.first(where: { $0.id == folder.id })?.sortOrder, .name)
        _ = await relaunched.rescanLinkedProjectNow(folder.id)
        XCTAssertEqual(relaunched.sortedNotes(for: folder.id).map(\.title), ["Alpha", "Beta", "Gamma"])
    }

    @MainActor
    func testLiveExternalAddEditRenameDeleteAndOpenNoteAutoReload() async throws {
        let workspaceRoot = try makeScratchDir(prefix: "WorkspaceLive")
        let projectDir = try makeScratchDir(prefix: "LiveProj")

        let aURL = projectDir.appendingPathComponent("a.md")
        try writeUTF8("# Note A\nLine 1", to: aURL)

        // Content modification flag test (F1.2): disabled by default, enabled when includeContentModifications = true
        let rootCanon = FolderAccessBroker.canonicalPath(projectDir)
        let modFlags = UInt32(kFSEventStreamEventFlagItemModified | kFSEventStreamEventFlagItemIsFile)
        XCTAssertFalse(
            FolderListing.isRelevantChange(.init(path: aURL.path, flags: modFlags), roots: [rootCanon]),
            "Default FolderBrowserStore watcher must continue ignoring content writes"
        )
        XCTAssertTrue(
            FolderListing.isRelevantChange(.init(path: aURL.path, flags: modFlags), roots: [rootCanon], includeContentModifications: true),
            "ProjectRootStore watcher must catch content edits on .md files"
        )
        XCTAssertFalse(
            FolderListing.isRelevantChange(
                .init(path: projectDir.appendingPathComponent(".DS_Store").path, flags: modFlags),
                roots: [rootCanon],
                includeContentModifications: true
            ),
            "Non-markdown files must remain ignored even with content modifications enabled"
        )

        let store = LibraryStore(rootURL: workspaceRoot)
        let folder = store.openLinkedProject(at: projectDir)
        _ = await store.rescanLinkedProjectNow(folder.id)

        let noteA = try XCTUnwrap(store.index.notes.first(where: { $0.folderId == folder.id && $0.relativePath == "a.md" }))
        store.selectNote(noteA.id)
        XCTAssertEqual(store.activeContent, "# Note A\nLine 1")

        // External write to currently open non-dirty note -> live reload
        try writeUTF8("# Note A\nLine 1\nAppended from TextEdit", to: aURL)
        _ = await store.rescanLinkedProjectNow(folder.id)
        XCTAssertEqual(store.activeContent, "# Note A\nLine 1\nAppended from TextEdit")

        // External add + subfolder create
        let extraURL = projectDir.appendingPathComponent("Sub/b.md")
        try writeUTF8("# Note B\nSubfolder item", to: extraURL)
        _ = await store.rescanLinkedProjectNow(folder.id)
        XCTAssertTrue((store.linkedProjectSubdirectories[folder.id] ?? []).contains("Sub"))
        XCTAssertTrue(store.index.notes.contains { $0.folderId == folder.id && $0.relativePath == "Sub/b.md" && $0.title == "Note B" })

        // External rename & delete reflect cleanly
        let renamedURL = projectDir.appendingPathComponent("Sub/b-renamed.md")
        try FileManager.default.moveItem(at: extraURL, to: renamedURL)
        _ = await store.rescanLinkedProjectNow(folder.id)
        XCTAssertFalse(store.index.notes.contains { $0.relativePath == "Sub/b.md" })
        XCTAssertTrue(store.index.notes.contains { $0.relativePath == "Sub/b-renamed.md" })

        try FileManager.default.removeItem(at: renamedURL)
        _ = await store.rescanLinkedProjectNow(folder.id)
        XCTAssertFalse(store.index.notes.contains { $0.relativePath == "Sub/b-renamed.md" })
    }

    @MainActor
    func testMissingFolderDetectedAndLocateRelinksWithoutDataLoss() async throws {
        let workspaceRoot = try makeScratchDir(prefix: "WorkspaceMissing")
        let parentDir = try makeScratchDir(prefix: "MissingHost")
        let originalDir = parentDir.appendingPathComponent("Anatomy", isDirectory: true)
        let movedDir = parentDir.appendingPathComponent("Anatomy-Moved", isDirectory: true)

        try writeUTF8("# Thorax\nHeart chambers.", to: originalDir.appendingPathComponent("thorax.md"))

        let store = LibraryStore(rootURL: workspaceRoot)
        let folder = store.openLinkedProject(at: originalDir)
        _ = await store.rescanLinkedProjectNow(folder.id)
        XCTAssertEqual(store.linkedProjectStatuses[folder.id], .healthy)

        // Delete original folder on disk (simulating deleted / unmounted / moved-off-volume folder)
        try writeUTF8("# Thorax\nHeart chambers (relocated).", to: movedDir.appendingPathComponent("thorax.md"))
        try FileManager.default.removeItem(at: originalDir)
        let missingSnap = await store.rescanLinkedProjectNow(folder.id)
        XCTAssertTrue(missingSnap?.status.isMissing == true)
        XCTAssertTrue(store.linkedProjectStatuses[folder.id]?.isMissing == true)
        // Folder and cached note stay visible in sidebar until user chooses Locate… or Remove from Sidebar
        XCTAssertTrue(store.index.folders.contains { $0.id == folder.id })

        // Relink via Locate…
        XCTAssertTrue(store.relinkMissingProject(folder.id, to: movedDir))
        let recoveredSnap = await store.rescanLinkedProjectNow(folder.id)
        XCTAssertEqual(recoveredSnap?.status, .healthy)
        XCTAssertEqual(store.linkedProjectStatuses[folder.id], .healthy)
        XCTAssertEqual(store.index.folders.first(where: { $0.id == folder.id })?.name, "Anatomy-Moved")
        XCTAssertTrue(store.index.notes.contains { $0.folderId == folder.id && $0.title == "Thorax" })
    }

    @MainActor
    func testRemoveLinkedProjectFromSidebarLeavesDiskByteIdentical() async throws {
        let workspaceRoot = try makeScratchDir(prefix: "WorkspaceRemove")
        let projectDir = try makeScratchDir(prefix: "UntouchedDisk")

        try writeUTF8("# Keep Me Safe\nImportant text.", to: projectDir.appendingPathComponent("safe.md"))
        try writeUTF8("Nested note content", to: projectDir.appendingPathComponent("Unit 1/nested.md"))
        let beforeSnapshot = try snapshotTree(of: projectDir)

        let store = LibraryStore(rootURL: workspaceRoot)
        let folder = store.openLinkedProject(at: projectDir)
        _ = await store.rescanLinkedProjectNow(folder.id)
        XCTAssertEqual(store.index.notes.filter { $0.folderId == folder.id }.count, 2)

        XCTAssertTrue(store.removeLinkedProjectFromSidebar(folder.id))
        XCTAssertFalse(store.index.folders.contains { $0.id == folder.id })
        XCTAssertFalse(store.index.notes.contains { $0.folderId == folder.id })

        // Every byte on disk must remain 100% untouched.
        let afterSnapshot = try snapshotTree(of: projectDir)
        XCTAssertEqual(beforeSnapshot, afterSnapshot)
    }

    func testF1UIStructureUnifiedProjectsCopyLabelsAndClarityPadBranding() throws {
        // 1. Copy labels simplified across EN / TR / DE
        XCTAssertEqual(ClarityL10n.string(for: .copyForAI, language: .english), "Copy content")
        XCTAssertEqual(ClarityL10n.string(for: .copyForAI, language: .turkish), "İçeriği kopyala")
        XCTAssertEqual(ClarityL10n.string(for: .copyForAI, language: .german), "Inhalt kopieren")
        XCTAssertEqual(ClarityL10n.string(for: .copyFolderPath, language: .english), "Copy path")
        XCTAssertEqual(ClarityL10n.string(for: .copyFolderPath, language: .turkish), "Yolu kopyala")
        XCTAssertEqual(ClarityL10n.string(for: .copyFolderPath, language: .german), "Pfad kopieren")

        // 2. Unified single non-collapsible Projects header, zero Shared section header, 3-row [📁+] popover
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let viewsDir = projectRoot.appendingPathComponent("ClarityPad/Views", isDirectory: true)
        let appDir = projectRoot.appendingPathComponent("ClarityPad", isDirectory: true)

        let foldersColSource = try String(
            contentsOf: viewsDir.appendingPathComponent("LibraryFoldersColumnView.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(foldersColSource.contains("projects-section-header"))
        XCTAssertTrue(foldersColSource.contains("projects-add-button"))
        XCTAssertTrue(foldersColSource.contains("l10n[.joinSharedProjectMenu]"))
        XCTAssertFalse(foldersColSource.contains("projects-section-toggle"))
        XCTAssertFalse(foldersColSource.contains("l10n[.sharedHeader]"))
        XCTAssertTrue(foldersColSource.contains("LinkedProjectSubtreeView"))
        XCTAssertTrue(foldersColSource.contains("l10n[.removeFromSidebar]"))

        let workspaceSource = try String(
            contentsOf: viewsDir.appendingPathComponent("LibraryWorkspaceView.swift"),
            encoding: .utf8
        )
        XCTAssertFalse(workspaceSource.contains("newFolderToolbarButton"))
        XCTAssertFalse(workspaceSource.contains("l10n[.newProjectMenu]"))
        XCTAssertTrue(workspaceSource.contains("l10n[.openFolderMenu]"))
        XCTAssertTrue(workspaceSource.contains("ProjectDestinationPickerSheet"))
        XCTAssertTrue(workspaceSource.contains("pickDestinationForNewNote"))
        XCTAssertTrue(workspaceSource.contains("pickDestinationForImport"))
        XCTAssertTrue(workspaceSource.contains("handleLinkedProjectsAppBecameActive()"))

        // 3. User-facing branding uses "ClarityPad" cleanly (zero legacy branding strings)
        let appSource = try String(contentsOf: appDir.appendingPathComponent("ClarityPadApp.swift"), encoding: .utf8)
        XCTAssertTrue(appSource.contains("Window(\"ClarityPad\", id: \"library\")"))
        let legacyTitle = "Clarity" + "Pad2"
        let legacyEngineName = "Quick" + "MD"
        XCTAssertFalse(appSource.contains("Window(\"\(legacyTitle)\", id: \"library\")"))

        let tipJarSource = try String(contentsOf: appDir.appendingPathComponent("TipJarView.swift"), encoding: .utf8)
        XCTAssertFalse(tipJarSource.contains(legacyEngineName))
        XCTAssertTrue(tipJarSource.contains("Support ClarityPad"))

        let extMgrSource = try String(contentsOf: appDir.appendingPathComponent("ExternalEditorManager.swift"), encoding: .utf8)
        XCTAssertFalse(extMgrSource.contains("\(legacyEngineName) will open documents"))
        XCTAssertTrue(extMgrSource.contains("ClarityPad will open documents"))

        let extPickerSource = try String(contentsOf: viewsDir.appendingPathComponent("ExternalEditorPickerView.swift"), encoding: .utf8)
        XCTAssertFalse(extPickerSource.contains("\(legacyEngineName) becomes"))
        XCTAssertTrue(extPickerSource.contains("ClarityPad becomes"))
    }

    @MainActor
    func testLibraryStoreMaintainsCachedSortedNotesAcrossBurstEdits() async throws {
        let workspaceRoot = try makeScratchDir(prefix: "PerfCacheWork")
        let projectDir = try makeScratchDir(prefix: "PerfCacheProj")
        try writeUTF8("# Alpha\nFirst body", to: projectDir.appendingPathComponent("alpha.md"))
        try writeUTF8("# Beta\nSecond body", to: projectDir.appendingPathComponent("beta.md"))

        let store = LibraryStore(rootURL: workspaceRoot)
        let folder = store.openLinkedProject(at: projectDir)
        _ = await store.rescanLinkedProjectNow(folder.id)

        XCTAssertEqual(store.cachedSortedNotesByFolder[folder.id]?.count, 2)
        XCTAssertEqual(store.cachedTotalNoteCount, 2)
        XCTAssertEqual(store.cachedFolderNoteCounts[folder.id], 2)

        let alpha = try XCTUnwrap(store.index.notes.first(where: { $0.relativePath == "alpha.md" }))
        store.selectNote(alpha.id)
        store.updateActiveNoteContent("# Alpha\nEdited rapidly")
        XCTAssertEqual(store.editorSession.activeContent, "# Alpha\nEdited rapidly")
        XCTAssertEqual(store.activeContent, "# Alpha\nEdited rapidly")
        store.flushPendingSaves()
        XCTAssertEqual(store.cachedSortedNotesByFolder[folder.id]?.count, 2)
    }
}
