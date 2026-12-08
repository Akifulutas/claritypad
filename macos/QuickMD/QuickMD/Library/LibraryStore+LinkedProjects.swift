import Foundation

// MARK: - Finder-Linked Projects (`F1` / `F2`)

extension LibraryStore {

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
        select: Bool = true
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
        startWatchingLinkedProject(folder, immediateScan: true)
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

    /// Changes the display sort order (`dateModified` or `name`) for files inside a project.
    func setProjectSortOrder(_ sortOrder: LibraryProjectSortOrder, for folderId: String) {
        guard let idx = index.folders.firstIndex(where: { $0.id == folderId }),
              index.folders[idx].sortOrder != sortOrder else {
            return
        }
        index.folders[idx].sortOrder = sortOrder
        let sorted = sortNotes(index.notes.filter { $0.folderId == folderId }, using: sortOrder)
        for (order, note) in sorted.enumerated() {
            if let noteIdx = index.notes.firstIndex(where: { $0.id == note.id }) {
                index.notes[noteIdx].order = order
            }
        }
        saveIndexAtomically()
    }

    /// Returns notes in a folder sorted according to its `sortOrder` when linked, or `order` otherwise.
    func sortedNotes(for folderId: String) -> [LibraryNote] {
        let raw = index.notes.filter { note in
            guard note.folderId == folderId else { return false }
            if let remotePath = note.remote?.path, LibraryNote.isHiddenSystemNotePath(remotePath) {
                return false
            }
            return true
        }
        guard let folder = index.folders.first(where: { $0.id == folderId }),
              folder.isLinkedFinderProject else {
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
    /// catching missed background FSEvents and reloading an open non-dirty note if edited externally.
    func handleLinkedProjectsAppBecameActive() {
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

        linkedProjectSubdirectories[snapshot.folderId] = snapshot.subDirectories

        // Map existing notes by normalized NFC file path so note IDs stay stable across edits & rescans.
        var existingByFileKey: [String: LibraryNote] = [:]
        for note in index.notes where note.folderId == snapshot.folderId {
            if let ext = note.externalFilePath {
                existingByFileKey[Self.normalizedLinkedPathKey(ext)] = note
            }
        }

        var updatedFolderNotes: [LibraryNote] = []
        updatedFolderNotes.reserveCapacity(snapshot.notes.count)

        var activeNoteDidChangeExternally = false
        var activeNoteNewText = ""

        for (idx, scanned) in snapshot.notes.enumerated() {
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
                existing.title = scanned.title
                existing.updatedAt = scanned.modifiedAt
                existing.byteSize = scanned.byteSize
                existing.contentHash = scanned.contentHash
                existing.snippet = scanned.snippet
                existing.searchText = scanned.searchText
                existing.order = idx

                if hashChanged && !isOwnEcho {
                    evictCache(for: existing.id)
                    if index.activeNoteId == existing.id && dirtyContents[existing.id] == nil {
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

    // MARK: - Private Helpers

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

    private static func normalizedLinkedPathKey(_ path: String) -> String {
        NoteTextUtilities.normalizeAbsoluteNFCPath(
            URL(fileURLWithPath: path, isDirectory: false).standardizedFileURL.path
        ).lowercased()
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
