import Foundation

// MARK: - Finder-Linked Projects (`F1` / `F2`)

extension LibraryStore {

    func createLinkedNote(
        inFolderId folderId: String,
        subfolderRelativePath: String = "",
        title: String? = nil,
        content: String = "",
        select: Bool = true
    ) -> LibraryNote? {
        guard let folderIdx = index.folders.firstIndex(where: { $0.id == folderId }),
              index.folders[folderIdx].isLinkedFinderProject,
              let rootURL = linkedProjectRootURL(for: index.folders[folderIdx]) else {
            return nil
        }
        if select {
            if let previousId = index.activeNoteId {
                resolveDraftSaveLocationIfNeeded(for: previousId, removeIfEmpty: true)
                deriveLinkedUntitledFilenameIfNeeded(for: previousId)
            }
            flushPendingSaves()
        }

        let cleanSubdir = NoteTextUtilities.normalizeNFCPath(subfolderRelativePath)
        let targetDir = cleanSubdir.isEmpty
            ? rootURL
            : rootURL.appendingPathComponent(cleanSubdir, isDirectory: true)
        let normalizedContent = MarkdownDocument.normalizeLineEndings(content)
        let explicitTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let isUntitledCreation = (explicitTitle == nil || explicitTitle?.isEmpty == true)
        let baseName = explicitTitle.flatMap { $0.isEmpty ? nil : $0 } ?? "Untitled"

        let scoped = rootURL.startAccessingSecurityScopedResource()
        defer { if scoped { rootURL.stopAccessingSecurityScopedResource() } }

        let createdURL: URL
        do {
            createdURL = try fileSystem.createUniqueFile(
                in: targetDir,
                preferredBaseName: baseName,
                fileExtension: "md",
                initialContent: normalizedContent
            )
        } catch {
            saveState = .error("Could not create note: \(error.localizedDescription)")
            return nil
        }

        let stdPath = NoteTextUtilities.normalizeAbsoluteNFCPath(createdURL.standardizedFileURL.path)
        let rootStd = NoteTextUtilities.normalizeAbsoluteNFCPath(rootURL.standardizedFileURL.path)
        let rootPrefix = rootStd.hasSuffix("/") ? rootStd : rootStd + "/"
        let relPath = stdPath.hasPrefix(rootPrefix)
            ? String(stdPath.dropFirst(rootPrefix.count))
            : NoteTextUtilities.normalizeNFCSegment(createdURL.lastPathComponent)

        let derivedHeading = NoteTextUtilities.extractFirstHeadingTitle(normalizedContent)
        let stem = NoteTextUtilities.normalizeNFCSegment(createdURL.deletingPathExtension().lastPathComponent)
        let displayTitle = explicitTitle.flatMap { $0.isEmpty ? nil : $0 }
            ?? derivedHeading
            ?? (stem.isEmpty ? "Untitled" : stem)

        let now = Date()
        let note = LibraryNote(
            id: NoteTextUtilities.generateID(prefix: "nte"),
            folderId: folderId,
            relativePath: relPath,
            title: displayTitle,
            titleManual: !isUntitledCreation,
            kind: isUntitledCreation ? .textNote : .markdownFile,
            sourceFileName: NoteTextUtilities.normalizeNFCSegment(createdURL.lastPathComponent),
            order: index.notes.filter { $0.folderId == folderId }.count,
            createdAt: now,
            updatedAt: now,
            byteSize: normalizedContent.utf8.count,
            contentHash: NoteTextUtilities.contentHash(normalizedContent),
            snippet: NoteTextUtilities.extractSnippetFromContent(normalizedContent, displayedTitle: displayTitle),
            searchText: NoteTextUtilities.buildSearchText(title: displayTitle, content: normalizedContent),
            externalFilePath: stdPath,
            externalBookmarkData: nil,
            needsSaveLocation: false,
            remote: nil
        )

        if isUntitledCreation {
            untitledAutoRenameCandidateIds.insert(note.id)
        }
        if !cleanSubdir.isEmpty {
            clearUnlinkedSubfoldersCovering(cleanSubdir, inFolderIndex: folderIdx)
            ensureSubfolderAncestorsVisible(cleanSubdir, inFolderId: folderId)
        }
        clearUnlinkedRelativePath(relPath, inFolderIndex: folderIdx)
        cacheContent(normalizedContent, for: note.id)
        index.notes.append(note)
        reapplyProjectSortOrder(for: folderId)

        if select || activeNote == nil {
            selectionSequence += 1
            if select {
                index.ui.editorLayout = .readerOnly
                index.activeFolderId = folderId
            } else if index.activeFolderId == nil {
                index.activeFolderId = folderId
            }
            index.activeNoteId = note.id
            activeContent = normalizedContent
            saveState = .saved
        } else if index.activeFolderId == nil {
            index.activeFolderId = folderId
        }

        saveIndexAtomically()
        return index.notes.first(where: { $0.id == note.id }) ?? note
    }

    /// Derives the filename from the note's first Markdown heading ONCE on first leave if the file is still `Untitled*.md` (`F2.1`).
    func deriveLinkedUntitledFilenameIfNeeded(for noteId: String) {
        guard untitledAutoRenameCandidateIds.contains(noteId) else { return }
        untitledAutoRenameCandidateIds.remove(noteId)
        flushPendingSaves()

        guard let idx = index.notes.firstIndex(where: { $0.id == noteId }),
              let folder = index.folders.first(where: { $0.id == index.notes[idx].folderId }),
              folder.isLinkedFinderProject,
              let rootURL = linkedProjectRootURL(for: folder) else {
            return
        }

        let currentURL = noteFileURL(for: index.notes[idx])
        let currentStem = currentURL.deletingPathExtension().lastPathComponent
        guard currentStem == "Untitled" || currentStem.hasPrefix("Untitled ") else { return }

        let currentText = contentForNote(id: noteId)
        guard let heading = NoteTextUtilities.extractFirstHeadingTitle(currentText) else { return }
        let cleanHeading = NoteTextUtilities.sanitizeFileNameComponent(heading, fallback: "")
        guard !cleanHeading.isEmpty, cleanHeading.lowercased() != "untitled" else { return }

        let scoped = rootURL.startAccessingSecurityScopedResource()
        defer { if scoped { rootURL.stopAccessingSecurityScopedResource() } }

        guard let renamedURL = try? fileSystem.renameItem(at: currentURL, toPreferredBaseName: cleanHeading, preservingExtension: true) else {
            return
        }
        let stdNewPath = NoteTextUtilities.normalizeAbsoluteNFCPath(renamedURL.standardizedFileURL.path)
        let rootStd = NoteTextUtilities.normalizeAbsoluteNFCPath(rootURL.standardizedFileURL.path)
        let rootPrefix = rootStd.hasSuffix("/") ? rootStd : rootStd + "/"
        let relPath = stdNewPath.hasPrefix(rootPrefix)
            ? String(stdNewPath.dropFirst(rootPrefix.count))
            : NoteTextUtilities.normalizeNFCSegment(renamedURL.lastPathComponent)

        index.notes[idx].externalFilePath = stdNewPath
        index.notes[idx].relativePath = relPath
        index.notes[idx].sourceFileName = NoteTextUtilities.normalizeNFCSegment(renamedURL.lastPathComponent)
        index.notes[idx].title = heading
        index.notes[idx].titleManual = true
        index.notes[idx].kind = .markdownFile
        saveIndexAtomically()
    }

    /// Creates a real Finder subdirectory inside a linked project or nested subfolder (`F2.4`).
    @discardableResult
    func createSubfolder(
        named rawName: String,
        inFolderId folderId: String,
        parentRelativePath: String = ""
    ) -> String? {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let folder = index.folders.first(where: { $0.id == folderId }),
              folder.isLinkedFinderProject,
              let rootURL = linkedProjectRootURL(for: folder) else {
            return nil
        }

        let cleanParent = NoteTextUtilities.normalizeNFCPath(parentRelativePath)
        let parentDir = cleanParent.isEmpty
            ? rootURL
            : rootURL.appendingPathComponent(cleanParent, isDirectory: true)
        let baseName = NoteTextUtilities.normalizeNFCSegment(
            NoteTextUtilities.sanitizeFileNameComponent(trimmed, fallback: "New Folder")
        )

        let scoped = rootURL.startAccessingSecurityScopedResource()
        defer { if scoped { rootURL.stopAccessingSecurityScopedResource() } }

        let fm = FileManager.default
        var candidate = baseName
        var suffix = 2
        while fm.fileExists(atPath: parentDir.appendingPathComponent(candidate, isDirectory: true).path) {
            candidate = "\(baseName) \(suffix)"
            suffix += 1
        }
        let targetDir = parentDir.appendingPathComponent(candidate, isDirectory: true)
        do {
            try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
        } catch {
            saveState = .error("Could not create folder: \(error.localizedDescription)")
            return nil
        }

        let relSubdir = cleanParent.isEmpty ? candidate : "\(cleanParent)/\(candidate)"
        if let fIdx = index.folders.firstIndex(where: { $0.id == folderId }) {
            clearUnlinkedSubfoldersCovering(relSubdir, inFolderIndex: fIdx)
            saveIndexAtomically()
        }
        ensureSubfolderAncestorsVisible(relSubdir, inFolderId: folderId)
        projectRootStore.triggerScan(folderId: folderId)
        return relSubdir
    }

    /// Moves a note on disk into a linked Finder project (root or specific subfolder) or out of one (`F2.3`).
    @discardableResult
    func moveNoteToLinkedDestination(
        _ noteId: String,
        toFolder targetFolderId: String,
        subfolderRelativePath: String = ""
    ) -> Bool {
        flushPendingSaves()
        deriveLinkedUntitledFilenameIfNeeded(for: noteId)

        guard let noteIdx = index.notes.firstIndex(where: { $0.id == noteId }),
              let targetFolder = index.folders.first(where: { $0.id == targetFolderId }) else {
            return false
        }

        let cleanSubdir = NoteTextUtilities.normalizeNFCPath(subfolderRelativePath)
        let sourceFolderId = index.notes[noteIdx].folderId
        let oldRelDir = index.notes[noteIdx].relativePath.contains("/")
            ? NoteTextUtilities.normalizeNFCPath((index.notes[noteIdx].relativePath as NSString).deletingLastPathComponent)
            : ""
        if sourceFolderId == targetFolderId && oldRelDir == cleanSubdir {
            return false
        }

        let sourceURL = noteFileURL(for: index.notes[noteIdx])
        let srcFolder = index.folders.first(where: { $0.id == sourceFolderId })
        let srcScopedRoot = srcFolder.flatMap { linkedProjectRootURL(for: $0) }
        let dstScopedRoot = linkedProjectRootURL(for: targetFolder)

        let didStartSrc = srcScopedRoot?.startAccessingSecurityScopedResource() ?? false
        defer { if didStartSrc { srcScopedRoot?.stopAccessingSecurityScopedResource() } }
        let didStartDst = dstScopedRoot?.startAccessingSecurityScopedResource() ?? false
        defer { if didStartDst { dstScopedRoot?.stopAccessingSecurityScopedResource() } }

        let destDir: URL
        if targetFolder.isLinkedFinderProject, let targetRoot = dstScopedRoot {
            destDir = cleanSubdir.isEmpty
                ? targetRoot
                : targetRoot.appendingPathComponent(cleanSubdir, isDirectory: true)
        } else {
            ensureDirectory(for: targetFolder)
            destDir = folderDirectoryURL(for: targetFolder)
        }

        let stem = sourceURL.deletingPathExtension().lastPathComponent
        let movedURL: URL
        if FileManager.default.fileExists(atPath: sourceURL.path) {
            guard let nextURL = try? fileSystem.moveItem(at: sourceURL, toDirectory: destDir, preferredBaseName: stem) else {
                return false
            }
            movedURL = nextURL
        } else {
            let text = contentForNote(id: noteId)
            guard let nextURL = try? fileSystem.createUniqueFile(in: destDir, preferredBaseName: stem, fileExtension: sourceURL.pathExtension.isEmpty ? "md" : sourceURL.pathExtension, initialContent: text) else {
                return false
            }
            movedURL = nextURL
        }

        index.notes[noteIdx].folderId = targetFolderId
        index.notes[noteIdx].updatedAt = Date()
        index.notes[noteIdx].sourceFileName = NoteTextUtilities.normalizeNFCSegment(movedURL.lastPathComponent)

        if targetFolder.isLinkedFinderProject, let targetRoot = dstScopedRoot {
            let stdPath = NoteTextUtilities.normalizeAbsoluteNFCPath(movedURL.standardizedFileURL.path)
            let rootStd = NoteTextUtilities.normalizeAbsoluteNFCPath(targetRoot.standardizedFileURL.path)
            let prefix = rootStd.hasSuffix("/") ? rootStd : rootStd + "/"
            let computedRel = stdPath.hasPrefix(prefix)
                ? String(stdPath.dropFirst(prefix.count))
                : NoteTextUtilities.normalizeNFCSegment(movedURL.lastPathComponent)
            index.notes[noteIdx].externalFilePath = stdPath
            index.notes[noteIdx].externalBookmarkData = nil
            index.notes[noteIdx].relativePath = computedRel
            if let targetIdx = index.folders.firstIndex(where: { $0.id == targetFolderId }) {
                clearUnlinkedRelativePath(computedRel, inFolderIndex: targetIdx)
                if !cleanSubdir.isEmpty {
                    ensureSubfolderAncestorsVisible(cleanSubdir, inFolderId: targetFolderId)
                }
            }
        } else {
            index.notes[noteIdx].externalFilePath = nil
            index.notes[noteIdx].externalBookmarkData = nil
            index.notes[noteIdx].relativePath = "\(targetFolder.directoryName)/\(movedURL.lastPathComponent)"
        }

        reapplyProjectSortOrder(for: sourceFolderId)
        reapplyProjectSortOrder(for: targetFolderId)
        if index.activeNoteId == noteId {
            index.activeFolderId = targetFolderId
        }
        saveIndexAtomically()
        return true
    }

    private func reapplyProjectSortOrder(for folderId: String) {
        guard let folder = index.folders.first(where: { $0.id == folderId }) else { return }
        let sorted = folder.isLinkedFinderProject
            ? sortNotes(index.notes.filter { $0.folderId == folderId }, using: folder.sortOrder)
            : index.notes.filter { $0.folderId == folderId }.sorted { $0.order < $1.order }
        for (order, note) in sorted.enumerated() {
            if let noteIdx = index.notes.firstIndex(where: { $0.id == note.id }) {
                index.notes[noteIdx].order = order
            }
        }
    }

    /// Starts watching all persisted Finder-linked projects without doing synchronous I/O on MainActor.
    func startLinkedProjectsAtLaunch() {
        for folder in index.folders where folder.isLinkedFinderProject {
            startWatchingLinkedProject(folder, immediateScan: true)
        }
    }

    /// Pins an existing Finder folder in the sidebar, persists its security-scoped bookmark,
    /// starts FSEvents watching, and triggers an initial off-main scan.
    @discardableResult
    func openLinkedProject(
        at folderURL: URL,
        bookmarkData: Data? = nil,
        select: Bool = true,
        immediateScan: Bool = true
    ) -> LibraryFolder {
        let stdURL = folderURL.standardizedFileURL
        let nfcPath = NoteTextUtilities.normalizeAbsoluteNFCPath(stdURL.path)

        // Avoid duplicate pins for the same directory path (case/NFC insensitive).
        if let existing = index.folders.first(where: {
            guard let linkedPath = $0.linkedDirectoryPath else { return false }
            return Self.normalizedLinkedPathKey(linkedPath) == Self.normalizedLinkedPathKey(nfcPath)
        }) {
            if let bookmarkData,
               let idx = index.folders.firstIndex(where: { $0.id == existing.id }) {
                index.folders[idx].linkedDirectoryBookmarkData = bookmarkData
                saveIndexAtomically()
            }
            if select {
                selectFolder(existing.id)
            }
            startWatchingLinkedProject(index.folders.first(where: { $0.id == existing.id }) ?? existing, immediateScan: true)
            return index.folders.first(where: { $0.id == existing.id }) ?? existing
        }

        let resolvedBookmark = bookmarkData ?? ProjectRootStore.createSecurityScopedBookmark(for: folderURL)
        let rawName = NoteTextUtilities.normalizeNFCSegment(stdURL.lastPathComponent)
        let folderName = rawName.isEmpty ? "Folder" : rawName
        let now = Date()

        let folder = LibraryFolder(
            id: NoteTextUtilities.generateID(prefix: "fld"),
            name: folderName,
            directoryName: NoteTextUtilities.sanitizeFileNameComponent(folderName, fallback: "Folder"),
            order: index.folders.count,
            createdAt: now,
            updatedAt: now,
            sharedSpace: nil,
            linkedDirectoryPath: nfcPath,
            linkedDirectoryBookmarkData: resolvedBookmark,
            sortOrder: .dateModified
        )

        index.folders.append(folder)
        reindexFolders()
        linkedProjectStatuses[folder.id] = .scanning
        if select {
            index.ui.sidebarView = .folder
            index.activeFolderId = folder.id
        } else if index.activeFolderId == nil {
            index.activeFolderId = folder.id
        }
        saveIndexAtomically()
        startWatchingLinkedProject(folder, immediateScan: immediateScan)
        return folder
    }

    /// Re-links a missing/moved Finder project to a newly chosen directory (`Locate…`),
    /// preserving its `folder.id`, sort preference, and sidebar position.
    @discardableResult
    func relinkMissingProject(
        _ folderId: String,
        to newURL: URL,
        bookmarkData: Data? = nil
    ) -> Bool {
        guard let idx = index.folders.firstIndex(where: { $0.id == folderId }),
              index.folders[idx].isLinkedFinderProject else {
            return false
        }
        let stdURL = newURL.standardizedFileURL
        let nfcPath = NoteTextUtilities.normalizeAbsoluteNFCPath(stdURL.path)
        let nextBookmark = bookmarkData ?? ProjectRootStore.createSecurityScopedBookmark(for: newURL)
        let rawName = NoteTextUtilities.normalizeNFCSegment(stdURL.lastPathComponent)

        index.folders[idx].linkedDirectoryPath = nfcPath
        index.folders[idx].linkedDirectoryBookmarkData = nextBookmark
        if !rawName.isEmpty {
            index.folders[idx].name = rawName
            index.folders[idx].directoryName = NoteTextUtilities.sanitizeFileNameComponent(rawName, fallback: rawName)
        }
        index.folders[idx].updatedAt = Date()
        linkedProjectStatuses[folderId] = .scanning
        saveIndexAtomically()

        startWatchingLinkedProject(index.folders[idx], immediateScan: true)
        return true
    }

    /// Removes a linked Finder project (and its sidebar note entries) from the sidebar ONLY.
    /// Never modifies, moves, or trashes any file on disk.
    @discardableResult
    func removeLinkedProjectFromSidebar(_ folderId: String) -> Bool {
        guard let idx = index.folders.firstIndex(where: { $0.id == folderId }),
              index.folders[idx].isLinkedFinderProject else {
            return false
        }
        flushPendingSaves()

        projectRootStore.unwatch(folderId: folderId)
        linkedProjectStatuses.removeValue(forKey: folderId)
        linkedProjectSubdirectories.removeValue(forKey: folderId)

        let removedNoteIds = Set(index.notes.filter { $0.folderId == folderId }.map(\.id))
        for nid in removedNoteIds {
            evictCache(for: nid)
            dirtyContents.removeValue(forKey: nid)
        }
        index.notes.removeAll { $0.folderId == folderId }
        index.folders.remove(at: idx)
        reindexFolders()

        let wasActiveFolder = (index.activeFolderId == folderId)
        let wasActiveNote = index.activeNoteId.map { removedNoteIds.contains($0) } ?? false

        if wasActiveFolder {
            let nextFolder = index.folders[safe: min(idx, max(0, index.folders.count - 1))]
            index.activeFolderId = nextFolder?.id
            if let nextFolder,
               let firstNote = sortedNotes(for: nextFolder.id).first {
                selectNote(firstNote.id)
            } else if wasActiveNote || index.notes.isEmpty {
                selectionSequence += 1
                index.activeNoteId = nil
                activeContent = ""
                saveState = .idle
            } else {
                selectMostRecentlyUpdatedNote(preservingSelectedFolder: index.ui.sidebarView == .folder)
            }
        } else if wasActiveNote {
            selectMostRecentlyUpdatedNote(preservingSelectedFolder: index.ui.sidebarView == .folder)
        }

        saveIndexAtomically()
        return true
    }

    /// Changes the display sort order (`dateModified` or `name`) for files inside any project
    /// (linked Finder, shared, or local), updating note `order` and derived sidebar caches
    /// without overriding manual drag-reorder when `setProjectSortOrder` is not called.
    func setProjectSortOrder(_ sortOrder: LibraryProjectSortOrder, for folderId: String) {
        guard let idx = index.folders.firstIndex(where: { $0.id == folderId }) else {
            return
        }
        let existingFolderNotes = index.notes.filter { $0.folderId == folderId }
        let sorted = sortNotes(existingFolderNotes, using: sortOrder)
        let orderChanged = sorted.enumerated().contains { order, note in
            note.order != order
        }
        guard index.folders[idx].sortOrder != sortOrder || orderChanged else {
            return
        }
        index.folders[idx].sortOrder = sortOrder
        for (order, note) in sorted.enumerated() {
            if let noteIdx = index.notes.firstIndex(where: { $0.id == note.id }) {
                index.notes[noteIdx].order = order
            }
        }
        rebuildSidebarCaches()
        saveIndexAtomically()
    }

    /// Returns notes in a folder sorted according to its `sortOrder` when linked, or `order` otherwise.
    func sortedNotes(for folderId: String) -> [LibraryNote] {
        let folder = index.folders.first(where: { $0.id == folderId })
        let raw = index.notes.filter { note in
            guard note.folderId == folderId else { return false }
            if let remotePath = note.remote?.path, LibraryNote.isHiddenSystemNotePath(remotePath) {
                return false
            }
            if folder?.isSharedSpace == true && LibraryNote.isHiddenSystemNotePath(note.relativePath) {
                return false
            }
            return true
        }
        guard let folder, folder.isLinkedFinderProject else {
            return raw.sorted { $0.order < $1.order }
        }
        return sortNotes(raw, using: folder.sortOrder)
    }

    func sortNotes(_ notes: [LibraryNote], using sortOrder: LibraryProjectSortOrder) -> [LibraryNote] {
        switch sortOrder {
        case .dateModified:
            return notes.sorted { lhs, rhs in
                if lhs.updatedAt != rhs.updatedAt {
                    return lhs.updatedAt > rhs.updatedAt
                }
                let titleOrder = lhs.title.localizedStandardCompare(rhs.title)
                if titleOrder != .orderedSame {
                    return titleOrder == .orderedAscending
                }
                return lhs.relativePath < rhs.relativePath
            }
        case .name:
            return notes.sorted { lhs, rhs in
                let titleOrder = lhs.title.localizedStandardCompare(rhs.title)
                if titleOrder != .orderedSame {
                    return titleOrder == .orderedAscending
                }
                return lhs.relativePath.localizedStandardCompare(rhs.relativePath) == .orderedAscending
            }
        }
    }

    /// Triggers an immediate off-main scan of all linked Finder projects when ClarityPad becomes active,
    /// catching missed background FSEvents while avoiding duplicate burst scans within 1.0s.
    func handleLinkedProjectsAppBecameActive() {
        let now = Date()
        if let last = lastBecameActiveScanAt, now.timeIntervalSince(last) < 1.0 {
            return
        }
        lastBecameActiveScanAt = now
        projectRootStore.triggerAllScans()
    }

    /// Runs an explicit awaitable scan for one linked project and reconciles state cleanly.
    @discardableResult
    func rescanLinkedProjectNow(_ folderId: String) async -> ProjectRootStore.ScanSnapshot? {
        guard let folder = index.folders.first(where: { $0.id == folderId }),
              folder.isLinkedFinderProject else {
            return nil
        }
        ensureLinkedProjectWatchSession(for: folder)
        return await projectRootStore.scanNow(folderId: folderId)
    }

    /// Reconciles scanned Finder folder status, subdirectories, and `.md` files into `index`.
    func applyLinkedProjectScan(_ snapshot: ProjectRootStore.ScanSnapshot) {
        guard let folderIdx = index.folders.firstIndex(where: { $0.id == snapshot.folderId }) else {
            return
        }
        linkedProjectStatuses[snapshot.folderId] = snapshot.status

        if let refreshed = snapshot.refreshedBookmarkData {
            index.folders[folderIdx].linkedDirectoryBookmarkData = refreshed
        }
        if snapshot.status == .healthy || snapshot.status.isMissing || snapshot.status.isUnreadable {
            let normPath = NoteTextUtilities.normalizeAbsoluteNFCPath(snapshot.resolvedRootURL.path)
            if index.folders[folderIdx].linkedDirectoryPath != normPath && !normPath.isEmpty {
                index.folders[folderIdx].linkedDirectoryPath = normPath
            }
        }

        // Preserve note entries in-memory if folder is temporarily missing or unreadable (`F1.4` UI renders missing prompt).
        guard snapshot.status == .healthy else {
            saveIndexAtomically()
            return
        }

        let unlinkedSubfolders = index.folders[folderIdx].unlinkedSubfolderRelativePaths
        linkedProjectSubdirectories[snapshot.folderId] = snapshot.subDirectories.filter { dir in
            !unlinkedSubfolders.contains { sub in
                Self.isRelativePath(dir, equalOrInsideSubfolder: sub)
            }
        }

        // Map existing notes by normalized NFC file path so note IDs stay stable across edits & rescans.
        var existingByFileKey: [String: LibraryNote] = [:]
        for note in index.notes where note.folderId == snapshot.folderId {
            if let ext = note.externalFilePath {
                existingByFileKey[Self.normalizedLinkedPathKey(ext)] = note
            }
        }

        let unlinkedKeys = Set(
            index.folders[folderIdx].unlinkedNoteRelativePaths.map { Self.normalizedRelativePathKey($0) }
        )

        var updatedFolderNotes: [LibraryNote] = []
        updatedFolderNotes.reserveCapacity(snapshot.notes.count)

        var activeNoteDidChangeExternally = false
        var activeNoteNewText = ""
        var externalConflictToCreate: (noteId: String, scanned: ProjectRootStore.ScannedNoteSnapshot, dirtyText: String)?

        for (idx, scanned) in snapshot.notes.enumerated() {
            let relKey = Self.normalizedRelativePathKey(scanned.relativePath)
            if unlinkedKeys.contains(relKey)
                || unlinkedSubfolders.contains(where: { Self.isRelativePath(scanned.relativePath, equalOrInsideSubfolder: $0) }) {
                continue
            }
            let stdPath = NoteTextUtilities.normalizeAbsoluteNFCPath(scanned.url.standardizedFileURL.path)
            let key = Self.normalizedLinkedPathKey(stdPath)
            let isOwnEcho = fileSystem.ledger.shouldIgnoreWatcherEvent(
                path: stdPath,
                currentContentHash: scanned.contentHash
            )

            if var existing = existingByFileKey[key] {
                let hashChanged = existing.contentHash != scanned.contentHash
                existing.relativePath = scanned.relativePath
                existing.externalFilePath = stdPath
                existing.externalBookmarkData = nil
                existing.sourceFileName = NoteTextUtilities.normalizeNFCSegment(scanned.url.lastPathComponent)
                if !existing.titleManual {
                    existing.title = scanned.title
                }
                existing.updatedAt = scanned.modifiedAt
                existing.byteSize = scanned.byteSize
                existing.contentHash = scanned.contentHash
                existing.snippet = scanned.snippet
                existing.searchText = scanned.searchText
                existing.order = idx

                if hashChanged && !isOwnEcho {
                    evictCache(for: existing.id)
                    if let dirtyText = dirtyContents[existing.id],
                       index.activeNoteId == existing.id,
                       existing.localConflictPartnerNoteId == nil {
                        // F2.5: Open note has unsaved edits while external app changed disk -> preserve editor text as sibling.
                        externalConflictToCreate = (existing.id, scanned, dirtyText)
                    } else if index.activeNoteId == existing.id && dirtyContents[existing.id] == nil {
                        if let diskText = try? fileSystem.readString(at: scanned.url) {
                            activeNoteDidChangeExternally = true
                            activeNoteNewText = diskText
                        }
                    }
                }
                updatedFolderNotes.append(existing)
            } else {
                let newNote = LibraryNote(
                    id: NoteTextUtilities.generateID(prefix: "nte"),
                    folderId: snapshot.folderId,
                    relativePath: scanned.relativePath,
                    title: scanned.title,
                    titleManual: false,
                    kind: .markdownFile,
                    sourceFileName: NoteTextUtilities.normalizeNFCSegment(scanned.url.lastPathComponent),
                    order: idx,
                    createdAt: scanned.createdAt,
                    updatedAt: scanned.modifiedAt,
                    byteSize: scanned.byteSize,
                    contentHash: scanned.contentHash,
                    snippet: scanned.snippet,
                    searchText: scanned.searchText,
                    externalFilePath: stdPath,
                    externalBookmarkData: nil,
                    needsSaveLocation: false,
                    remote: nil
                )
                updatedFolderNotes.append(newNote)
            }
        }

        let rootStd = NoteTextUtilities.normalizeAbsoluteNFCPath(snapshot.resolvedRootURL.standardizedFileURL.path)
        let rootPrefix = rootStd.hasSuffix("/") ? rootStd : rootStd + "/"

        // Preserve unsaved drafts and standalone external files pinned inside this folder
        // that live outside the linked Finder root directory (e.g. Desktop-pinned files or loose root notes).
        for existing in index.notes where existing.folderId == snapshot.folderId {
            if existing.needsSaveLocation {
                updatedFolderNotes.append(existing)
                continue
            }
            if let extPath = existing.externalFilePath {
                let extStd = NoteTextUtilities.normalizeAbsoluteNFCPath(
                    URL(fileURLWithPath: extPath, isDirectory: false).standardizedFileURL.path
                )
                if !extStd.hasPrefix(rootPrefix) && Self.normalizedLinkedPathKey(extStd) != Self.normalizedLinkedPathKey(rootStd) {
                    updatedFolderNotes.append(existing)
                } else if fileSystem.ledger.shouldIgnoreWatcherEvent(path: extStd, currentContentHash: existing.contentHash),
                          !updatedFolderNotes.contains(where: { $0.id == existing.id }) {
                    updatedFolderNotes.append(existing)
                }
            }
        }

        let survivingIds = Set(updatedFolderNotes.map(\.id))
        let removedIds = index.notes
            .filter { $0.folderId == snapshot.folderId && !survivingIds.contains($0.id) }
            .map(\.id)
        for nid in removedIds {
            evictCache(for: nid)
            dirtyContents.removeValue(forKey: nid)
        }

        let sortedFolderNotes = sortNotes(updatedFolderNotes, using: index.folders[folderIdx].sortOrder)
            .enumerated()
            .map { order, note in
                var copy = note
                copy.order = order
                return copy
            }

        index.notes.removeAll { $0.folderId == snapshot.folderId }
        index.notes.append(contentsOf: sortedFolderNotes)

        if let conflict = externalConflictToCreate {
            finalizeExternalEditConflictSibling(
                originalNoteId: conflict.noteId,
                folderId: snapshot.folderId,
                scanned: conflict.scanned,
                unsavedEditorText: conflict.dirtyText
            )
            saveIndexAtomically()
            return
        }

        if activeNoteDidChangeExternally, let activeId = index.activeNoteId {
            activeContent = activeNoteNewText
            cacheContent(activeNoteNewText, for: activeId)
            saveState = .saved
        } else if let activeId = index.activeNoteId, removedIds.contains(activeId) {
            if let fallback = sortedFolderNotes.first {
                selectNote(fallback.id, preserveAllView: index.ui.sidebarView == .all)
                return
            } else {
                selectionSequence += 1
                index.activeNoteId = nil
                activeContent = ""
                saveState = .idle
            }
        } else if index.activeFolderId == snapshot.folderId && index.activeNoteId == nil,
                  let firstNote = sortedFolderNotes.first {
            selectNote(firstNote.id, preserveAllView: index.ui.sidebarView == .all)
            return
        }

        saveIndexAtomically()
    }

    /// URL of a linked Finder project root directory on disk, if linked.
    func linkedProjectRootURL(for folder: LibraryFolder) -> URL? {
        guard folder.isLinkedFinderProject else { return nil }
        if let active = projectRootStore.resolvedRootURL(for: folder.id) {
            return active
        }
        guard let path = folder.linkedDirectoryPath, !path.isEmpty else { return nil }
        return URL(fileURLWithPath: NoteTextUtilities.normalizeAbsoluteNFCPath(path), isDirectory: true)
    }

    // MARK: - Unlink Subfolders & Relink Helpers

    /// Boundary-safe NFC/case-insensitive relative path containment check (`"doc"` matches `"doc"` and `"doc/a.md"`,
    /// NEVER `"docs"` or `"docs/a.md"`).
    static func isRelativePath(_ relativePath: String, equalOrInsideSubfolder subfolderRelativePath: String) -> Bool {
        let pathKey = normalizedRelativePathKey(relativePath)
        let subKey = normalizedRelativePathKey(subfolderRelativePath)
        guard !pathKey.isEmpty, !subKey.isEmpty else { return false }
        return pathKey == subKey || pathKey.hasPrefix(subKey + "/")
    }

    /// Unlinks a subfolder (and all nested subfolders & notes under it) from ClarityPad's sidebar ONLY.
    /// Finder-First safety: NEVER deletes, moves, or modifies anything on disk. Supports 5s Undo and `Show Unlinked Files`.
    @discardableResult
    func unlinkSubfolder(inFolderId folderId: String, subfolderRelativePath: String) -> Bool {
        flushPendingSaves()
        guard let folderIdx = index.folders.firstIndex(where: { $0.id == folderId }),
              index.folders[folderIdx].isLinkedFinderProject else {
            return false
        }

        let trimmedSub = subfolderRelativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let cleanSub = NoteTextUtilities.normalizeNFCPath(trimmedSub)
        let subKey = Self.normalizedRelativePathKey(cleanSub)
        guard !subKey.isEmpty else { return false }

        let alreadyRecorded = index.folders[folderIdx].unlinkedSubfolderRelativePaths.contains {
            Self.normalizedRelativePathKey($0) == subKey
        }
        let existingSubdirs = linkedProjectSubdirectories[folderId] ?? []
        let hasMatchingSubdir = existingSubdirs.contains { Self.isRelativePath($0, equalOrInsideSubfolder: cleanSub) }
        let matchingNotes = index.notes.filter {
            $0.folderId == folderId && Self.isRelativePath($0.relativePath, equalOrInsideSubfolder: cleanSub)
        }
        guard !alreadyRecorded || hasMatchingSubdir || !matchingNotes.isEmpty else {
            return false
        }

        let indexSnapshot = index
        let subdirsSnapshot = linkedProjectSubdirectories
        var savedContents: [String: String] = [:]
        for note in matchingNotes {
            savedContents[note.id] = (note.id == index.activeNoteId) ? activeContent : contentForNote(id: note.id)
        }

        let displayName = NoteTextUtilities.normalizeNFCSegment((cleanSub as NSString).lastPathComponent)
        let undoMessage = "Removed \u{201C}\(displayName.isEmpty ? cleanSub : displayName)\u{201D} from library."

        if !alreadyRecorded {
            index.folders[folderIdx].unlinkedSubfolderRelativePaths.append(cleanSub)
        }
        if var subdirs = linkedProjectSubdirectories[folderId] {
            subdirs.removeAll { Self.isRelativePath($0, equalOrInsideSubfolder: cleanSub) }
            linkedProjectSubdirectories[folderId] = subdirs
        }

        let removedNoteIds = Set(matchingNotes.map(\.id))
        let activeRemovedOrder = matchingNotes.first(where: { $0.id == index.activeNoteId })?.order ?? 0
        let wasActiveRemoved = index.activeNoteId.map { removedNoteIds.contains($0) } ?? false

        for note in matchingNotes {
            evictCache(for: note.id)
            dirtyContents.removeValue(forKey: note.id)
            untitledAutoRenameCandidateIds.remove(note.id)
        }

        registerUndoAction(
            kind: .deleteNote,
            message: undoMessage,
            indexSnapshot: indexSnapshot,
            savedContents: savedContents,
            trashedItems: [],
            linkedSubdirectoriesSnapshot: subdirsSnapshot
        )

        if !removedNoteIds.isEmpty {
            index.notes.removeAll { removedNoteIds.contains($0.id) }
            reindexNotes(inFolder: folderId)
        }

        if wasActiveRemoved {
            selectionSequence += 1
            let remaining = sortedNotes(for: folderId)
            if !remaining.isEmpty {
                let nextNote = remaining[min(activeRemovedOrder, remaining.count - 1)]
                index.activeNoteId = nextNote.id
                let loaded = readNoteContentSynchronously(id: nextNote.id)
                activeContent = loaded
                cacheContent(loaded, for: nextNote.id)
            } else {
                selectMostRecentlyUpdatedNote(preservingSelectedFolder: index.ui.sidebarView == .folder)
            }
        } else {
            ensureActiveNoteIfNotesExist(preservingSelectedFolder: index.ui.sidebarView == .folder)
        }

        rebuildSidebarCaches()
        saveState = .idle
        saveIndexAtomically()
        return true
    }

    /// Clears unlinked note & subfolder suppressions in a linked project and rescans so unlinked items reappear.
    @discardableResult
    func relinkAllNotes(inFolderId folderId: String) -> Bool {
        guard let idx = index.folders.firstIndex(where: { $0.id == folderId }),
              index.folders[idx].isLinkedFinderProject,
              index.folders[idx].hasUnlinkedItems else {
            return false
        }
        index.folders[idx].unlinkedNoteRelativePaths.removeAll()
        index.folders[idx].unlinkedSubfolderRelativePaths.removeAll()
        saveIndexAtomically()
        projectRootStore.triggerScan(folderId: folderId)
        return true
    }

    private func clearUnlinkedRelativePath(_ relativePath: String, inFolderIndex folderIdx: Int) {
        let targetKey = Self.normalizedRelativePathKey(relativePath)
        guard !targetKey.isEmpty else { return }
        index.folders[folderIdx].unlinkedNoteRelativePaths.removeAll {
            Self.normalizedRelativePathKey($0) == targetKey
        }
        clearUnlinkedSubfoldersCovering(relativePath, inFolderIndex: folderIdx)
    }

    private func clearUnlinkedSubfoldersCovering(_ relativePath: String, inFolderIndex folderIdx: Int) {
        let targetKey = Self.normalizedRelativePathKey(relativePath)
        guard !targetKey.isEmpty else { return }
        index.folders[folderIdx].unlinkedSubfolderRelativePaths.removeAll { unlinkedSub in
            Self.isRelativePath(relativePath, equalOrInsideSubfolder: unlinkedSub)
        }
    }

    private func ensureSubfolderAncestorsVisible(_ subfolderRelativePath: String, inFolderId folderId: String) {
        let clean = NoteTextUtilities.normalizeNFCPath(
            subfolderRelativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        )
        guard !clean.isEmpty else { return }
        let parts = clean.split(separator: "/").map(String.init)
        var existing = linkedProjectSubdirectories[folderId] ?? []
        var existingKeys = Set(existing.map { Self.normalizedRelativePathKey($0) })
        var running = ""
        var changed = false
        for part in parts {
            running = running.isEmpty ? part : "\(running)/\(part)"
            let key = Self.normalizedRelativePathKey(running)
            if existingKeys.insert(key).inserted {
                existing.append(running)
                changed = true
            }
        }
        if changed {
            linkedProjectSubdirectories[folderId] = existing
        }
    }

    /// Creates a real `.md` note at a Finder URL chosen via NSSavePanel, automatically pinning/matching
    /// its parent Finder directory so ClarityPad never creates orphaned unlinked notes.
    @discardableResult
    func createNoteInChosenFinderURL(_ chosenFileURL: URL, initialContent: String = "") -> LibraryNote? {
        flushPendingSaves()
        let stdFile = chosenFileURL.standardizedFileURL
        let scopedFile = chosenFileURL.startAccessingSecurityScopedResource()
        defer { if scopedFile { chosenFileURL.stopAccessingSecurityScopedResource() } }

        let parentURL = stdFile.deletingLastPathComponent()
        let scopedParent = parentURL.startAccessingSecurityScopedResource()
        defer { if scopedParent { parentURL.stopAccessingSecurityScopedResource() } }

        // Match if file lives inside an already-pinned linked Finder project (including subfolders),
        // or pin its parent directory cleanly as a linked Finder project.
        var targetFolder = index.folders.first { folder in
            guard folder.isLinkedFinderProject, let root = linkedProjectRootURL(for: folder) else { return false }
            let rootStd = NoteTextUtilities.normalizeAbsoluteNFCPath(root.standardizedFileURL.path)
            let parentStd = NoteTextUtilities.normalizeAbsoluteNFCPath(parentURL.path)
            return Self.normalizedLinkedPathKey(rootStd) == Self.normalizedLinkedPathKey(parentStd)
                || isPath(parentStd, insideDirectory: root)
        }
        if targetFolder == nil {
            let bookmark = ProjectRootStore.createSecurityScopedBookmark(for: parentURL)
            targetFolder = openLinkedProject(at: parentURL, bookmarkData: bookmark, select: true, immediateScan: false)
        }
        guard let folder = targetFolder,
              let rootURL = linkedProjectRootURL(for: folder) else {
            return nil
        }

        let rootStd = NoteTextUtilities.normalizeAbsoluteNFCPath(rootURL.standardizedFileURL.path)
        let parentStd = NoteTextUtilities.normalizeAbsoluteNFCPath(parentURL.path)
        let rootPrefix = rootStd.hasSuffix("/") ? rootStd : rootStd + "/"
        let subfolderRel = parentStd.hasPrefix(rootPrefix) ? String(parentStd.dropFirst(rootPrefix.count)) : ""
        let stem = NoteTextUtilities.normalizeNFCSegment(stdFile.deletingPathExtension().lastPathComponent)
        let resolvedTitle = stem.isEmpty ? nil : stem
        return createLinkedNote(
            inFolderId: folder.id,
            subfolderRelativePath: subfolderRel,
            title: resolvedTitle,
            content: initialContent,
            select: true
        )
    }

    /// Copies selected/dropped `.md` files into a specific pinned Finder project (or subfolder),
    /// clearing any prior unlink entry for matching paths and selecting the last imported note.
    func importURLsIntoLinkedDestination(
        _ urls: [URL],
        intoFolderId folderId: String,
        subfolderRelativePath: String = "",
        selectLastImported: Bool = true
    ) async -> LibraryImportSummary {
        flushPendingSaves()
        guard let folderIdx = index.folders.firstIndex(where: { $0.id == folderId }),
              index.folders[folderIdx].isLinkedFinderProject,
              let rootURL = linkedProjectRootURL(for: index.folders[folderIdx]) else {
            return await importURLs(urls, intoFolderId: folderId, selectLastImported: selectLastImported)
        }

        let cleanSubdir = NoteTextUtilities.normalizeNFCPath(subfolderRelativePath)
        if !cleanSubdir.isEmpty {
            clearUnlinkedSubfoldersCovering(cleanSubdir, inFolderIndex: folderIdx)
            ensureSubfolderAncestorsVisible(cleanSubdir, inFolderId: folderId)
        }
        let destDir = cleanSubdir.isEmpty ? rootURL : rootURL.appendingPathComponent(cleanSubdir, isDirectory: true)

        let scopedRoot = rootURL.startAccessingSecurityScopedResource()
        defer { if scopedRoot { rootURL.stopAccessingSecurityScopedResource() } }

        try? FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)

        let collected = Self.collectSupportedImportURLs(from: urls)
        let fileURLs = collected.files
        let skippedCount = collected.skippedCount
        var failedCount = 0

        guard !fileURLs.isEmpty else {
            return LibraryImportSummary(
                importedCount: 0,
                skippedCount: skippedCount,
                failedCount: 0,
                createdFolders: 0,
                wasCancelled: false
            )
        }

        let rootStd = NoteTextUtilities.normalizeAbsoluteNFCPath(rootURL.standardizedFileURL.path)
        let rootPrefix = rootStd.hasSuffix("/") ? rootStd : rootStd + "/"
        let destDirKey = Self.canonicalPathKey(destDir)
        var importedCount = 0
        var lastImportedNoteId: String?

        for srcURL in fileURLs {
            let scoped = srcURL.startAccessingSecurityScopedResource()
            defer { if scoped { srcURL.stopAccessingSecurityScopedResource() } }

            let srcParentKey = Self.canonicalPathKey(srcURL.standardizedFileURL.deletingLastPathComponent())
            if srcParentKey == destDirKey {
                // Already living in this exact target folder: ensure unlinked suppression is cleared and select it.
                let stdPath = NoteTextUtilities.normalizeAbsoluteNFCPath(srcURL.standardizedFileURL.path)
                let relPath = stdPath.hasPrefix(rootPrefix)
                    ? String(stdPath.dropFirst(rootPrefix.count))
                    : NoteTextUtilities.normalizeNFCSegment(srcURL.lastPathComponent)
                clearUnlinkedRelativePath(relPath, inFolderIndex: folderIdx)
                if let existing = index.notes.first(where: {
                    $0.folderId == folderId && Self.normalizedRelativePathKey($0.relativePath) == Self.normalizedRelativePathKey(relPath)
                }) {
                    lastImportedNoteId = existing.id
                } else if let text = try? fileSystem.readString(at: srcURL) {
                    let norm = MarkdownDocument.normalizeLineEndings(text)
                    let stem = NoteTextUtilities.normalizeNFCSegment(srcURL.deletingPathExtension().lastPathComponent)
                    let title = NoteTextUtilities.extractFirstHeadingTitle(norm) ?? (stem.isEmpty ? "Untitled" : stem)
                    let now = Date()
                    let added = LibraryNote(
                        id: NoteTextUtilities.generateID(prefix: "nte"),
                        folderId: folderId,
                        relativePath: relPath,
                        title: title,
                        titleManual: true,
                        kind: .markdownFile,
                        sourceFileName: NoteTextUtilities.normalizeNFCSegment(srcURL.lastPathComponent),
                        order: index.notes.filter { $0.folderId == folderId }.count,
                        createdAt: now,
                        updatedAt: now,
                        byteSize: norm.utf8.count,
                        contentHash: NoteTextUtilities.contentHash(norm),
                        snippet: NoteTextUtilities.extractSnippetFromContent(norm, displayedTitle: title),
                        searchText: NoteTextUtilities.buildSearchText(title: title, content: norm),
                        externalFilePath: stdPath,
                        externalBookmarkData: nil,
                        needsSaveLocation: false,
                        remote: nil
                    )
                    index.notes.append(added)
                    lastImportedNoteId = added.id
                    importedCount += 1
                }
                continue
            }

            guard let rawText = try? fileSystem.readString(at: srcURL) else {
                failedCount += 1
                continue
            }
            let norm = MarkdownDocument.normalizeLineEndings(rawText)
            let stem = NoteTextUtilities.normalizeNFCSegment(srcURL.deletingPathExtension().lastPathComponent)
            let ext = srcURL.pathExtension.isEmpty ? "md" : srcURL.pathExtension
            guard let createdURL = try? fileSystem.createUniqueFile(
                in: destDir,
                preferredBaseName: stem.isEmpty ? "Imported Note" : stem,
                fileExtension: ext,
                initialContent: norm
            ) else {
                failedCount += 1
                continue
            }

            let stdPath = NoteTextUtilities.normalizeAbsoluteNFCPath(createdURL.standardizedFileURL.path)
            let relPath = stdPath.hasPrefix(rootPrefix)
                ? String(stdPath.dropFirst(rootPrefix.count))
                : NoteTextUtilities.normalizeNFCSegment(createdURL.lastPathComponent)
            clearUnlinkedRelativePath(relPath, inFolderIndex: folderIdx)

            let createdStem = NoteTextUtilities.normalizeNFCSegment(createdURL.deletingPathExtension().lastPathComponent)
            let title = NoteTextUtilities.extractFirstHeadingTitle(norm) ?? (createdStem.isEmpty ? "Untitled" : createdStem)
            let now = Date()
            let added = LibraryNote(
                id: NoteTextUtilities.generateID(prefix: "nte"),
                folderId: folderId,
                relativePath: relPath,
                title: title,
                titleManual: true,
                kind: .markdownFile,
                sourceFileName: NoteTextUtilities.normalizeNFCSegment(createdURL.lastPathComponent),
                order: index.notes.filter { $0.folderId == folderId }.count,
                createdAt: now,
                updatedAt: now,
                byteSize: norm.utf8.count,
                contentHash: NoteTextUtilities.contentHash(norm),
                snippet: NoteTextUtilities.extractSnippetFromContent(norm, displayedTitle: title),
                searchText: NoteTextUtilities.buildSearchText(title: title, content: norm),
                externalFilePath: stdPath,
                externalBookmarkData: nil,
                needsSaveLocation: false,
                remote: nil
            )
            cacheContent(norm, for: added.id)
            index.notes.append(added)
            lastImportedNoteId = added.id
            importedCount += 1
        }

        reapplyProjectSortOrder(for: folderId)
        saveIndexAtomically()
        if selectLastImported, let targetNoteId = lastImportedNoteId {
            selectNote(targetNoteId, preserveAllView: false)
        }
        _ = await rescanLinkedProjectNow(folderId)
        return LibraryImportSummary(
            importedCount: importedCount,
            skippedCount: skippedCount,
            failedCount: failedCount,
            createdFolders: 0,
            wasCancelled: false
        )
    }

    private nonisolated static func collectSupportedImportURLs(from urls: [URL]) -> (files: [URL], skippedCount: Int) {
        var files: [URL] = []
        var skippedCount = 0
        let fm = FileManager.default
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else {
                skippedCount += 1
                continue
            }
            if isDir.boolValue {
                if let enumerator = fm.enumerator(
                    at: url,
                    includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey],
                    options: [.skipsHiddenFiles, .skipsPackageDescendants]
                ) {
                    for case let child as URL in enumerator {
                        let vals = try? child.resourceValues(forKeys: [.isRegularFileKey])
                        if vals?.isRegularFile == true && NoteTextUtilities.isSupportedImportFile(child) {
                            files.append(child)
                        }
                    }
                }
            } else if NoteTextUtilities.isSupportedImportFile(url) {
                files.append(url)
            } else {
                skippedCount += 1
            }
        }
        return (files, skippedCount)
    }

    private func ensureLinkedProjectWatchSession(for folder: LibraryFolder) {
        guard folder.isLinkedFinderProject else { return }
        startWatchingLinkedProject(folder, immediateScan: false)
    }

    private func startWatchingLinkedProject(_ folder: LibraryFolder, immediateScan: Bool) {
        guard folder.isLinkedFinderProject else { return }
        projectRootStore.watch(
            folderId: folder.id,
            rootPath: folder.linkedDirectoryPath,
            bookmarkData: folder.linkedDirectoryBookmarkData,
            immediateScan: immediateScan
        ) { [weak self] snapshot in
            self?.applyLinkedProjectScan(snapshot)
        }
    }

    /// F2.5: When an open note has unsaved local edits AND an external write lands on disk,
    /// preserves the user's unsaved editor text verbatim in `<Stem> (my version, YYYY-MM-DD).md`
    /// and links it with the disk version for the existing conflict banner & comparison sheet.
    private func finalizeExternalEditConflictSibling(
        originalNoteId: String,
        folderId: String,
        scanned: ProjectRootStore.ScannedNoteSnapshot,
        unsavedEditorText: String
    ) {
        guard let origIdx = index.notes.firstIndex(where: { $0.id == originalNoteId }),
              let folder = index.folders.first(where: { $0.id == folderId }),
              let rootURL = linkedProjectRootURL(for: folder) else {
            return
        }

        let dateFmt = DateFormatter()
        dateFmt.calendar = Calendar(identifier: .gregorian)
        dateFmt.locale = Locale(identifier: "en_US_POSIX")
        dateFmt.dateFormat = "yyyy-MM-dd"
        let dateStr = dateFmt.string(from: Date())

        let origURL = scanned.url.standardizedFileURL
        let parentDir = origURL.deletingLastPathComponent()
        let stem = NoteTextUtilities.normalizeNFCSegment(origURL.deletingPathExtension().lastPathComponent)
        let ext = origURL.pathExtension.isEmpty ? "md" : origURL.pathExtension
        let siblingBaseName = "\(stem) (my version, \(dateStr))"

        let scoped = rootURL.startAccessingSecurityScopedResource()
        defer { if scoped { rootURL.stopAccessingSecurityScopedResource() } }

        guard let siblingURL = try? fileSystem.createUniqueFile(
            in: parentDir,
            preferredBaseName: siblingBaseName,
            fileExtension: ext,
            initialContent: unsavedEditorText
        ) else {
            return
        }

        // Prevent pending debounced save on original note from overwriting the external edit on disk.
        dirtyContents.removeValue(forKey: originalNoteId)
        untitledAutoRenameCandidateIds.remove(originalNoteId)

        let stdSiblingPath = NoteTextUtilities.normalizeAbsoluteNFCPath(siblingURL.standardizedFileURL.path)
        let rootStd = NoteTextUtilities.normalizeAbsoluteNFCPath(rootURL.standardizedFileURL.path)
        let prefix = rootStd.hasSuffix("/") ? rootStd : rootStd + "/"
        let siblingRel = stdSiblingPath.hasPrefix(prefix)
            ? String(stdSiblingPath.dropFirst(prefix.count))
            : NoteTextUtilities.normalizeNFCSegment(siblingURL.lastPathComponent)
        let siblingTitle = NoteTextUtilities.normalizeNFCSegment(siblingURL.deletingPathExtension().lastPathComponent)

        let now = Date()
        let siblingNote = LibraryNote(
            id: NoteTextUtilities.generateID(prefix: "nte"),
            folderId: folderId,
            relativePath: siblingRel,
            title: siblingTitle,
            titleManual: true,
            kind: .markdownFile,
            sourceFileName: NoteTextUtilities.normalizeNFCSegment(siblingURL.lastPathComponent),
            order: index.notes.filter { $0.folderId == folderId }.count,
            createdAt: now,
            updatedAt: now,
            byteSize: unsavedEditorText.utf8.count,
            contentHash: NoteTextUtilities.contentHash(unsavedEditorText),
            snippet: NoteTextUtilities.extractSnippetFromContent(unsavedEditorText, displayedTitle: siblingTitle),
            searchText: NoteTextUtilities.buildSearchText(title: siblingTitle, content: unsavedEditorText),
            externalFilePath: stdSiblingPath,
            externalBookmarkData: nil,
            needsSaveLocation: false,
            remote: nil,
            localConflictPartnerNoteId: originalNoteId,
            localIsConflictCopy: true
        )

        index.notes[origIdx].localConflictPartnerNoteId = siblingNote.id
        index.notes.append(siblingNote)
        reapplyProjectSortOrder(for: folderId)

        // Keep user's editor text untouched and route subsequent typing safely to the conflict sibling.
        cacheContent(unsavedEditorText, for: siblingNote.id)
        index.activeNoteId = siblingNote.id
        activeContent = unsavedEditorText
        saveState = .saved
    }

    // MARK: - ClarityPad Home, Creation & F3 Migration (`F3.1`–`F3.4`)

    var isWorkspaceRootInsideSandboxContainer: Bool {
        let stdPath = NoteTextUtilities.normalizeAbsoluteNFCPath(rootURL.standardizedFileURL.path)
        return stdPath.contains("/Library/Containers/")
    }

    func resolveOrPromptProjectsHomeDirectory(
        allowPrompt: Bool = true,
        allowTestFallbackToRoot: Bool = true
    ) -> URL? {
        if let granted = spaceSyncEngine.diskManager.resolveSpacesParentDirectory() {
            return granted
        }
        let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        if isRunningTests && allowTestFallbackToRoot && spaceSyncEngine.diskManager.parentDirectoryPicker == nil {
            ensureRootDirectories()
            return rootURL
        }
        guard allowPrompt else { return nil }
        return spaceSyncEngine.diskManager.chooseSpacesParentDirectory()
    }

    /// True ONLY for non-shared linked projects located inside ClarityPad's granted Home folder
    /// (e.g. `~/Documents/ClarityPad/<Project>`) or migrated workspace root (`rootURL/<Project>`).
    /// Externally opened folders (`Open Folder…` from Desktop, Code, etc.) ALWAYS return `false`.
    func isProjectInsideClarityPadHome(_ folder: LibraryFolder) -> Bool {
        guard folder.isLinkedFinderProject,
              !folder.isSharedSpace,
              let projectURL = linkedProjectRootURL(for: folder) else {
            return false
        }
        let projectParentKey = Self.normalizedLinkedPathKey(
            projectURL.standardizedFileURL.deletingLastPathComponent().path
        )
        if let homeDir = spaceSyncEngine.diskManager.resolveSpacesParentDirectory(),
           Self.normalizedLinkedPathKey(homeDir.standardizedFileURL.path) == projectParentKey {
            return true
        }
        if Self.normalizedLinkedPathKey(rootURL.standardizedFileURL.path) == projectParentKey {
            return true
        }
        return false
    }

    /// `F3.2`: Creates `<ClarityPad Home>/<Name>/`, pins it as a linked Finder project, selects it,
    /// and opens a new note (`Untitled.md`) ready for writing.
    @discardableResult
    func createNewProject(
        named rawName: String,
        createInitialNote: Bool = true,
        select: Bool = true
    ) -> LibraryFolder? {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let homeDir = resolveOrPromptProjectsHomeDirectory(allowPrompt: true, allowTestFallbackToRoot: true) else {
            return nil
        }

        let scoped = homeDir.startAccessingSecurityScopedResource()
        defer { if scoped { homeDir.stopAccessingSecurityScopedResource() } }

        let safeBase = NoteTextUtilities.sanitizeFileNameComponent(trimmed, fallback: "Project")
        let fm = FileManager.default
        try? fm.createDirectory(at: homeDir, withIntermediateDirectories: true)

        var candidate = safeBase
        var suffix = 2
        while fm.fileExists(atPath: homeDir.appendingPathComponent(candidate, isDirectory: true).path) {
            candidate = "\(safeBase) \(suffix)"
            suffix += 1
        }
        let targetDir = homeDir.appendingPathComponent(candidate, isDirectory: true)
        do {
            try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
        } catch {
            saveState = .error("Could not create project folder: \(error.localizedDescription)")
            return nil
        }

        let bookmark = ProjectRootStore.createSecurityScopedBookmark(for: targetDir)
        let folder = openLinkedProject(at: targetDir, bookmarkData: bookmark, select: select, immediateScan: !createInitialNote)
        if let idx = index.folders.firstIndex(where: { $0.id == folder.id }),
           trimmed != index.folders[idx].name {
            index.folders[idx].name = trimmed
            saveIndexAtomically()
        }
        if createInitialNote {
            _ = createLinkedNote(inFolderId: folder.id, subfolderRelativePath: "", content: "", select: select)
            projectRootStore.triggerScan(folderId: folder.id)
        }
        return index.folders.first(where: { $0.id == folder.id }) ?? folder
    }

    /// Renames a linked project: inside ClarityPad Home renames the Finder directory too;
    /// externally opened projects update only their sidebar display label (`§3.3` / `§4.4 #3`).
    @discardableResult
    func renameLinkedProject(_ folderId: String, to trimmedName: String) -> Bool {
        guard !trimmedName.isEmpty,
              let idx = index.folders.firstIndex(where: { $0.id == folderId }),
              index.folders[idx].isLinkedFinderProject else {
            return false
        }
        flushPendingSaves()
        let folder = index.folders[idx]

        guard !folder.isSharedSpace,
              isProjectInsideClarityPadHome(folder),
              let oldURL = linkedProjectRootURL(for: folder) else {
            index.folders[idx].name = trimmedName
            index.folders[idx].updatedAt = Date()
            saveIndexAtomically()
            return true
        }

        let parentURL = oldURL.deletingLastPathComponent()
        let scoped = parentURL.startAccessingSecurityScopedResource()
        defer { if scoped { parentURL.stopAccessingSecurityScopedResource() } }

        let desiredDir = NoteTextUtilities.sanitizeFileNameComponent(trimmedName, fallback: folder.directoryName)
        let oldPrefixKey = Self.normalizedLinkedPathKey(oldURL.standardizedFileURL.path)
        let oldPrefixSlash = NoteTextUtilities.normalizeAbsoluteNFCPath(oldURL.standardizedFileURL.path)
        let oldPrefixWithSlash = oldPrefixSlash.hasSuffix("/") ? oldPrefixSlash : oldPrefixSlash + "/"

        var nextURL = oldURL
        if desiredDir != oldURL.lastPathComponent {
            let candidateURL = parentURL.appendingPathComponent(desiredDir, isDirectory: true)
            let isCaseOnly = desiredDir.lowercased() == oldURL.lastPathComponent.lowercased()
            let finalURL: URL
            if isCaseOnly {
                finalURL = candidateURL
            } else {
                var suffixName = desiredDir
                var suffix = 2
                while FileManager.default.fileExists(atPath: parentURL.appendingPathComponent(suffixName, isDirectory: true).path) {
                    suffixName = "\(desiredDir) \(suffix)"
                    suffix += 1
                }
                finalURL = parentURL.appendingPathComponent(suffixName, isDirectory: true)
            }
            if FileManager.default.fileExists(atPath: oldURL.path),
               Self.normalizedLinkedPathKey(finalURL.standardizedFileURL.path) != oldPrefixKey || isCaseOnly {
                do {
                    try FileManager.default.moveItem(at: oldURL, to: finalURL)
                    nextURL = finalURL
                } catch {
                    index.folders[idx].name = trimmedName
                    index.folders[idx].updatedAt = Date()
                    saveIndexAtomically()
                    return true
                }
            }
        }

        let newStdPath = NoteTextUtilities.normalizeAbsoluteNFCPath(nextURL.standardizedFileURL.path)
        let newPrefixWithSlash = newStdPath.hasSuffix("/") ? newStdPath : newStdPath + "/"
        projectRootStore.unwatch(folderId: folderId)

        index.folders[idx].name = trimmedName
        index.folders[idx].directoryName = nextURL.lastPathComponent
        index.folders[idx].linkedDirectoryPath = newStdPath
        index.folders[idx].linkedDirectoryBookmarkData = ProjectRootStore.createSecurityScopedBookmark(for: nextURL)
        index.folders[idx].updatedAt = Date()

        for noteIdx in index.notes.indices where index.notes[noteIdx].folderId == folderId {
            if let ext = index.notes[noteIdx].externalFilePath {
                let normExt = NoteTextUtilities.normalizeAbsoluteNFCPath(ext)
                if normExt.hasPrefix(oldPrefixWithSlash) {
                    let tail = String(normExt.dropFirst(oldPrefixWithSlash.count))
                    index.notes[noteIdx].externalFilePath = newPrefixWithSlash + tail
                }
            }
        }

        saveIndexAtomically()
        startWatchingLinkedProject(index.folders[idx], immediateScan: true)
        return true
    }

    /// Runs `F3.3` + `F3.4` one-time workspace migration from internal virtual folders to Finder-linked projects.
    func migrateLegacyFoldersToLinkedProjectsIfNeeded() {
        guard !index.ui.didMigrateFinderFirstF3 else { return }
        migrateLegacyFoldersToLinkedProjects()
    }

    func migrateLegacyFoldersToLinkedProjects() {
        index.ui.didMigrateFinderFirstF3 = true
        guard !index.folders.isEmpty else {
            saveIndexAtomically()
            return
        }

        _ = spaceSyncEngine.diskManager.resolveSpacesParentDirectory()

        for folderIdx in index.folders.indices {
            guard !index.folders[folderIdx].isLinkedFinderProject else { continue }
            let folder = index.folders[folderIdx]

            if let space = folder.sharedSpace,
               let matURL = resolvedHealthyMaterializedURL(for: folder, space: space) {
                // F3.4: Link shared space to materialized Finder folder when it exists and matches remote.
                let stdMatPath = NoteTextUtilities.normalizeAbsoluteNFCPath(matURL.standardizedFileURL.path)
                let matPrefix = stdMatPath.hasSuffix("/") ? stdMatPath : stdMatPath + "/"

                var resolvedMatNoteUpdates: [(Int, String, String)] = []
                for noteIdx in index.notes.indices where index.notes[noteIdx].folderId == folder.id {
                    let note = index.notes[noteIdx]
                    if note.isConflictLocalCopy || note.needsSaveLocation { continue }
                    let currentURL = noteFileURL(for: note)
                    let relTarget = NoteTextUtilities.normalizeNFCPath(note.remote?.path ?? currentURL.lastPathComponent)
                    let targetURL = matURL.appendingPathComponent(relTarget, isDirectory: false)
                    let stdFilePath = NoteTextUtilities.normalizeAbsoluteNFCPath(targetURL.standardizedFileURL.path)
                    if stdFilePath.hasPrefix(matPrefix) {
                        resolvedMatNoteUpdates.append((noteIdx, stdFilePath, relTarget))
                    }
                }

                index.folders[folderIdx].linkedDirectoryPath = stdMatPath
                index.folders[folderIdx].linkedDirectoryBookmarkData = ProjectRootStore.createSecurityScopedBookmark(for: matURL)
                for (noteIdx, extPath, relTarget) in resolvedMatNoteUpdates {
                    index.notes[noteIdx].externalFilePath = extPath
                    index.notes[noteIdx].externalBookmarkData = nil
                    index.notes[noteIdx].relativePath = relTarget
                }
            } else {
                // F3.3 (and F3.4 fallback when materialized folder missing/diverged): link in-place to rootURL/<directoryName>.
                ensureDirectory(for: folder)
                let dirURL = folderDirectoryURL(for: folder)
                let stdDirPath = NoteTextUtilities.normalizeAbsoluteNFCPath(dirURL.standardizedFileURL.path)
                let dirPrefix = stdDirPath.hasSuffix("/") ? stdDirPath : stdDirPath + "/"

                // Resolve note URLs BEFORE setting linkedDirectoryPath so `noteFileURL(for:)` uses
                // legacy `rootURL + relativePath` rather than double-prepending `dirURL`.
                var resolvedLocalNoteUpdates: [(Int, String, String?)] = []
                for noteIdx in index.notes.indices where index.notes[noteIdx].folderId == folder.id {
                    let note = index.notes[noteIdx]
                    if note.isExternalFile || note.needsSaveLocation { continue }
                    let currentURL = noteFileURL(for: note)
                    let stdNotePath = NoteTextUtilities.normalizeAbsoluteNFCPath(currentURL.standardizedFileURL.path)
                    if stdNotePath.hasPrefix(dirPrefix) {
                        let relInside = String(stdNotePath.dropFirst(dirPrefix.count))
                        resolvedLocalNoteUpdates.append((noteIdx, stdNotePath, relInside))
                    } else {
                        // Preserve loose root / legacy `notes/` files at their exact path without moving anything.
                        resolvedLocalNoteUpdates.append((noteIdx, stdNotePath, nil))
                    }
                }

                index.folders[folderIdx].linkedDirectoryPath = stdDirPath
                index.folders[folderIdx].linkedDirectoryBookmarkData = ProjectRootStore.createSecurityScopedBookmark(for: dirURL)
                for (noteIdx, extPath, relInside) in resolvedLocalNoteUpdates {
                    index.notes[noteIdx].externalFilePath = extPath
                    if let relInside {
                        index.notes[noteIdx].externalBookmarkData = nil
                        index.notes[noteIdx].relativePath = relInside
                    }
                }
            }
        }

        let hasLocalFolderInSandboxRoot = index.folders.contains { folder in
            folder.isLinkedFinderProject && !folder.isSharedSpace && isPath(folder.linkedDirectoryPath, insideDirectory: rootURL)
        }
        if isWorkspaceRootInsideSandboxContainer && !index.ui.didOfferFinderHomeMove && hasLocalFolderInSandboxRoot {
            shouldOfferMoveNotesToFinderPrompt = true
        }

        saveIndexAtomically()
    }

    /// Moves migrated local folders out of the sandbox container into ClarityPad Home (`Documents/ClarityPad`)
    /// using one `moveItem` per folder (`F3.3`), leaving shared spaces untouched until `F4`.
    @discardableResult
    func moveMigratedFoldersToFinderHome() -> Bool {
        guard let homeDir = resolveOrPromptProjectsHomeDirectory(allowPrompt: true, allowTestFallbackToRoot: false) else {
            return false
        }
        flushPendingSaves()

        let homeStd = NoteTextUtilities.normalizeAbsoluteNFCPath(homeDir.standardizedFileURL.path)
        let rootStd = NoteTextUtilities.normalizeAbsoluteNFCPath(rootURL.standardizedFileURL.path)
        guard Self.normalizedLinkedPathKey(homeStd) != Self.normalizedLinkedPathKey(rootStd) else {
            index.ui.didOfferFinderHomeMove = true
            shouldOfferMoveNotesToFinderPrompt = false
            saveIndexAtomically()
            return true
        }

        let scopedHome = homeDir.startAccessingSecurityScopedResource()
        defer { if scopedHome { homeDir.stopAccessingSecurityScopedResource() } }

        let fm = FileManager.default
        try? fm.createDirectory(at: homeDir, withIntermediateDirectories: true)

        for folderIdx in index.folders.indices {
            let folder = index.folders[folderIdx]
            guard folder.isLinkedFinderProject,
                  !folder.isSharedSpace,
                  let oldPath = folder.linkedDirectoryPath,
                  isPath(oldPath, insideDirectory: rootURL) else {
                continue
            }
            let oldURL = URL(fileURLWithPath: oldPath, isDirectory: true)
            guard fm.fileExists(atPath: oldURL.path) else { continue }

            let desiredName = NoteTextUtilities.sanitizeFileNameComponent(folder.directoryName, fallback: folder.name)
            var candidate = desiredName
            var suffix = 2
            while fm.fileExists(atPath: homeDir.appendingPathComponent(candidate, isDirectory: true).path) {
                candidate = "\(desiredName) \(suffix)"
                suffix += 1
            }
            let newURL = homeDir.appendingPathComponent(candidate, isDirectory: true)
            do {
                try fm.moveItem(at: oldURL, to: newURL)
            } catch {
                saveState = .error("Could not move folder to Finder: \(error.localizedDescription)")
                return false
            }

            let oldStd = NoteTextUtilities.normalizeAbsoluteNFCPath(oldURL.standardizedFileURL.path)
            let oldPrefix = oldStd.hasSuffix("/") ? oldStd : oldStd + "/"
            let newStd = NoteTextUtilities.normalizeAbsoluteNFCPath(newURL.standardizedFileURL.path)
            let newPrefix = newStd.hasSuffix("/") ? newStd : newStd + "/"

            projectRootStore.unwatch(folderId: folder.id)
            index.folders[folderIdx].directoryName = newURL.lastPathComponent
            index.folders[folderIdx].linkedDirectoryPath = newStd
            index.folders[folderIdx].linkedDirectoryBookmarkData = ProjectRootStore.createSecurityScopedBookmark(for: newURL)
            index.folders[folderIdx].updatedAt = Date()

            for noteIdx in index.notes.indices where index.notes[noteIdx].folderId == folder.id {
                if let ext = index.notes[noteIdx].externalFilePath {
                    let normExt = NoteTextUtilities.normalizeAbsoluteNFCPath(ext)
                    if normExt.hasPrefix(oldPrefix) {
                        let tail = String(normExt.dropFirst(oldPrefix.count))
                        index.notes[noteIdx].externalFilePath = newPrefix + tail
                    }
                }
            }
            startWatchingLinkedProject(index.folders[folderIdx], immediateScan: true)
        }

        index.ui.didOfferFinderHomeMove = true
        shouldOfferMoveNotesToFinderPrompt = false
        saveIndexAtomically()
        return true
    }

    func dismissMoveNotesToFinderPrompt() {
        index.ui.didOfferFinderHomeMove = true
        shouldOfferMoveNotesToFinderPrompt = false
        saveIndexAtomically()
    }

    private func resolvedHealthyMaterializedURL(for folder: LibraryFolder, space: SharedSpaceConfig) -> URL? {
        guard let rawPath = space.localMaterializedPath, !rawPath.isEmpty else { return nil }
        let matURL = URL(fileURLWithPath: NoteTextUtilities.normalizeAbsoluteNFCPath(rawPath), isDirectory: true)
        var isDir: ObjCBool = false
        let fm = FileManager.default
        guard fm.fileExists(atPath: matURL.path, isDirectory: &isDir), isDir.boolValue else { return nil }

        let scopedMat = matURL.startAccessingSecurityScopedResource()
        defer { if scopedMat { matURL.stopAccessingSecurityScopedResource() } }

        let stdMatPath = NoteTextUtilities.normalizeAbsoluteNFCPath(matURL.standardizedFileURL.path)
        let matPrefix = stdMatPath.hasSuffix("/") ? stdMatPath : stdMatPath + "/"

        let syncedNotes = index.notes.filter { note in
            guard note.folderId == folder.id, !note.isConflictLocalCopy else { return false }
            let pathKey = note.remote?.path ?? note.relativePath
            return !LibraryNote.isHiddenSystemNotePath(pathKey)
        }
        for note in syncedNotes {
            guard let remotePath = note.remote?.path else {
                // Local unsynced note must also match on disk if we choose materialized path.
                return nil
            }
            let fileURL = matURL.appendingPathComponent(remotePath, isDirectory: false)
            let stdFilePath = NoteTextUtilities.normalizeAbsoluteNFCPath(fileURL.standardizedFileURL.path)
            guard stdFilePath.hasPrefix(matPrefix),
                  fm.fileExists(atPath: fileURL.path),
                  let data = try? Data(contentsOf: fileURL),
                  let decoded = MarkdownDocument.decode(data) else {
                return nil
            }
            let diskHash = NoteTextUtilities.contentHash(MarkdownDocument.normalizeLineEndings(decoded))
            if diskHash != note.contentHash {
                return nil
            }
        }
        return matURL
    }

    private func isPath(_ candidatePath: String?, insideDirectory directoryURL: URL) -> Bool {
        guard let candidatePath, !candidatePath.isEmpty else { return false }
        let stdCand = NoteTextUtilities.normalizeAbsoluteNFCPath(
            URL(fileURLWithPath: candidatePath, isDirectory: true).resolvingSymlinksInPath().standardizedFileURL.path
        )
        let stdDir = NoteTextUtilities.normalizeAbsoluteNFCPath(
            directoryURL.resolvingSymlinksInPath().standardizedFileURL.path
        )
        let prefix = stdDir.hasSuffix("/") ? stdDir : stdDir + "/"
        return stdCand.hasPrefix(prefix)
    }

    static func filteredVisibleNotes(
        for folder: LibraryFolder,
        allNotes: [LibraryNote],
        searchQuery: String
    ) -> [LibraryNote] {
        let q = NoteTextUtilities.foldSearchText(searchQuery).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return allNotes }
        let folderFolded = NoteTextUtilities.foldSearchText(folder.name)
        if folderFolded.contains(q) { return allNotes }
        return allNotes.filter { note in
            NoteTextUtilities.foldSearchText(note.searchText).contains(q)
                || NoteTextUtilities.foldSearchText(note.title).contains(q)
        }
    }

    /// Resolves the notes selected by Cmd+A for a project or specific subfolder scope.
    static func bulkSelectableNotes(
        folderId: String,
        subfolderRelativePath: String?,
        folders: [LibraryFolder],
        notesByFolderId: [String: [LibraryNote]],
        searchQuery: String
    ) -> [LibraryNote] {
        guard let folder = folders.first(where: { $0.id == folderId }) else { return [] }
        let base = filteredVisibleNotes(for: folder, allNotes: notesByFolderId[folderId] ?? [], searchQuery: searchQuery)
        guard let rawSubdir = subfolderRelativePath, !rawSubdir.isEmpty else {
            return base
        }
        let normSubdir = NoteTextUtilities.normalizeNFCPath(rawSubdir)
        let prefix = normSubdir + "/"
        return base.filter { note in
            let rel = NoteTextUtilities.normalizeNFCPath(note.relativePath)
            return rel.hasPrefix(prefix)
        }
    }

    private static func normalizedLinkedPathKey(_ path: String) -> String {
        NoteTextUtilities.normalizeAbsoluteNFCPath(
            URL(fileURLWithPath: path, isDirectory: false).resolvingSymlinksInPath().standardizedFileURL.path
        ).lowercased()
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
