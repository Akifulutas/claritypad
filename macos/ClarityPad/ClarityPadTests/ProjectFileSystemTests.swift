import XCTest

final class ProjectFileSystemTests: XCTestCase {

    private var tempRoot: URL!
    private var trashDir: URL!
    private var fileSystem: ProjectFileSystem!

    override func setUpWithError() throws {
        try super.setUpWithError()
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClarityPad-F0Tests-\(UUID().uuidString)", isDirectory: true)
        tempRoot = base.appendingPathComponent("Workspace", isDirectory: true)
        trashDir = base.appendingPathComponent("TestTrash", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        fileSystem = ProjectFileSystem(trashHandler: ProjectFileSystem.tempTrashHandler(trashDirectory: trashDir))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRoot.deletingLastPathComponent())
        fileSystem = nil
        trashDir = nil
        tempRoot = nil
        try super.tearDownWithError()
    }

    // MARK: - F0.2 Coordinated Atomic Write, Create, Rename (incl. Case-Only), Move

    func testAtomicWriteCollisionCreateCaseOnlyRenameAndMove() throws {
        let projectDir = tempRoot.appendingPathComponent("Projects/Cardiology", isDirectory: true)
        let firstURL = try fileSystem.createUniqueFile(
            in: projectDir,
            preferredBaseName: "Kalp Döngüsü",
            initialContent: "# Kalp\nİlk içerik"
        )
        XCTAssertEqual(firstURL.lastPathComponent, "Kalp Döngüsü.md")
        XCTAssertEqual(try fileSystem.readString(at: firstURL), "# Kalp\nİlk içerik")

        let secondURL = try fileSystem.createUniqueFile(
            in: projectDir,
            preferredBaseName: "Kalp Döngüsü",
            initialContent: "# Kalp 2"
        )
        XCTAssertEqual(secondURL.lastPathComponent, "Kalp Döngüsü 2.md")

        // Case-only rename on APFS
        let lowerURL = try fileSystem.createUniqueFile(in: projectDir, preferredBaseName: "note", initialContent: "case")
        let upperURL = try fileSystem.renameItem(at: lowerURL, toPreferredBaseName: "Note")
        XCTAssertEqual(upperURL.lastPathComponent, "Note.md")
        XCTAssertEqual(try fileSystem.readString(at: upperURL), "case")

        // Move into subfolder
        let subDir = projectDir.appendingPathComponent("chapters", isDirectory: true)
        let movedURL = try fileSystem.moveItem(at: upperURL, toDirectory: subDir)
        XCTAssertEqual(movedURL.deletingLastPathComponent().lastPathComponent, "chapters")
        XCTAssertFalse(FileManager.default.fileExists(atPath: projectDir.appendingPathComponent("Note.md").path))
        XCTAssertEqual(try fileSystem.readString(at: movedURL), "case")
    }

    // MARK: - F0.3 SelfWriteLedger

    func testSelfWriteLedgerIgnoresOwnHashAndCatchesExternalEditsOrExpiry() {
        var now = Date(timeIntervalSince1970: 1_000)
        let ledger = SelfWriteLedger(defaultTTL: 2.0, nowProvider: { now })

        let targetURL = tempRoot.appendingPathComponent("Projects/demo/Çalışma.md")
        let nfdPath = tempRoot.appendingPathComponent("Projects/demo/C\u{0327}al\u{0131}s\u{0327}ma.md").path

        ledger.recordWrite(url: targetURL, content: "V1")
        let v1Hash = NoteTextUtilities.contentHash("V1")
        let v2Hash = NoteTextUtilities.contentHash("External Edit")

        XCTAssertTrue(ledger.shouldIgnoreWatcherEvent(path: nfdPath, currentContentHash: v1Hash), "Matching hash within TTL must be ignored even across NFD/NFC path spelling")
        XCTAssertFalse(ledger.shouldIgnoreWatcherEvent(path: nfdPath, currentContentHash: v2Hash), "External edit with different hash must NEVER be ignored")

        now = now.addingTimeInterval(2.5)
        XCTAssertFalse(ledger.shouldIgnoreWatcherEvent(path: nfdPath, currentContentHash: v1Hash), "Expired ledger entry must stop ignoring")
    }

    // MARK: - F0.4 NFC Path Normalization Shared Fixtures

    func testNFCPathNormalizationMatchesSharedFixtures() throws {
        let fixturesURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/shared-spaces/frontmatter-and-paths.json")
        let data = try Data(contentsOf: fixturesURL)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let cases = try XCTUnwrap(root["nfcPathCases"] as? [[String: String]])
        XCTAssertGreaterThanOrEqual(cases.count, 3)

        for item in cases {
            let input = try XCTUnwrap(item["input"])
            let expected = try XCTUnwrap(item["expected"])
            XCTAssertEqual(NoteTextUtilities.normalizeNFCPath(input), expected)
        }
    }

    // MARK: - F0.1, F0.5, F0.6 Trash + Sandbox-Safe Two-Step Undo

    @MainActor
    func testLibraryStoreDeleteAndTwoStepSandboxRestoreNeverUsePermanentDelete() throws {
        let store = LibraryStore(rootURL: tempRoot, preloadActiveNote: false, fileSystem: fileSystem)
        let folder = store.createFolder(name: "Physiology")
        let note = store.createNote(in: folder.id, title: "Cardiac Cycle", content: "# Cardiac Cycle\nPreload and afterload.")
        store.flushPendingSaves()

        let noteURL = store.noteFileURL(for: note)
        XCTAssertTrue(FileManager.default.fileExists(atPath: noteURL.path))

        // Delete note -> lands in injected temp trash (not real ~/.Trash!)
        XCTAssertTrue(store.deleteNote(note.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: noteURL.path))
        let trashedFiles = try FileManager.default.contentsOfDirectory(atPath: trashDir.path)
        XCTAssertEqual(trashedFiles.count, 1, "Deleted note must be moved into the Trash handler directory")

        // Step 1 Undo: moves back cleanly from Trash URL
        XCTAssertTrue(store.undoLastDestructiveAction())
        XCTAssertTrue(FileManager.default.fileExists(atPath: noteURL.path))
        XCTAssertEqual(try fileSystem.readString(at: noteURL), "# Cardiac Cycle\nPreload and afterload.")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: trashDir.path).count, 0)

        // Step 2 Undo fallback (F0.5): simulate Sandbox blocking access to ~/.Trash by deleting/withholding trashed item
        let deletedResult = try fileSystem.trashItem(at: noteURL)
        if let tURL = deletedResult.trashedURL {
            try FileManager.default.removeItem(at: tURL) // test cleanup only: simulate inaccessible Trash item
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: noteURL.path))
        try fileSystem.restoreFromTrash(
            trashedURL: deletedResult.trashedURL,
            to: deletedResult.originalURL,
            fallbackContent: "# Cardiac Cycle\nPreload and afterload."
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: noteURL.path))
        XCTAssertEqual(try fileSystem.readString(at: noteURL), "# Cardiac Cycle\nPreload and afterload.")
    }

    func testSpaceDiskManagerDeleteUsesInjectableTrashHandler() throws {
        let spaceDir = tempRoot.appendingPathComponent("SharedSpace", isDirectory: true)
        try fileSystem.writeStringAtomic("# Hello\nWorld", to: spaceDir.appendingPathComponent("hello.md"))
        let disk = SpaceDiskManager(
            defaults: UserDefaults(suiteName: "ProjectFileSystemTests.\(UUID().uuidString)")!,
            trashHandler: ProjectFileSystem.tempTrashHandler(trashDirectory: trashDir)
        )
        disk.removeSingleMaterializedFile(relativePath: "hello.md", in: spaceDir)
        XCTAssertFalse(FileManager.default.fileExists(atPath: spaceDir.appendingPathComponent("hello.md").path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: trashDir.path), ["hello.md"])
    }

    // MARK: - F0.1 & F0.7 Acceptance Guard: Zero removeItem on User Notes/Folders

    func testNoCodePathCallsRemoveItemOnUserNotesOrFolders() throws {
        let clarityPadDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("ClarityPad", isDirectory: true)

        let checkedFiles = [
            "Library/LibraryStore.swift",
            "Library/LibraryStore+SharedSpaces.swift",
            "Library/LibraryStore+ImportExport.swift",
            "Library/ProjectFileSystem.swift"
        ]
        for rel in checkedFiles {
            let content = try String(contentsOf: clarityPadDir.appendingPathComponent(rel), encoding: .utf8)
            XCTAssertFalse(
                content.contains("removeItem("),
                "\(rel) MUST NEVER call FileManager.removeItem on user notes or folders — use fileSystem.trashItem"
            )
        }

        let engineContent = try String(
            contentsOf: clarityPadDir.appendingPathComponent("Library/SharedSpaces/SpaceSyncEngine.swift"),
            encoding: .utf8
        )
        if let start = engineContent.range(of: "func removeSingleMaterializedFile("),
           let end = engineContent.range(of: "func scanExternalChanges(", range: start.upperBound..<engineContent.endIndex) {
            let fnBody = String(engineContent[start.lowerBound..<end.lowerBound])
            XCTAssertFalse(fnBody.contains("removeItem("), "removeSingleMaterializedFile must trash via trashHandler")
            XCTAssertTrue(fnBody.contains("trashHandler("))
        } else {
            XCTFail("Could not locate removeSingleMaterializedFile in SpaceSyncEngine.swift")
        }
    }
}
