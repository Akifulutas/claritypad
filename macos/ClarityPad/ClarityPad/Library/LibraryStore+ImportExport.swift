import AppKit
import Foundation

// MARK: - Library Store Import / Export & In-Note Asset Storage

extension LibraryStore {

    static let maxPastedImageBytes = 5 * 1024 * 1024

    /// Saves pasted binary image data (`<= 5 MB`) into `assets/{slug}-{shortHash}.{ext}`
    /// under the note's parent directory and returns the validated relative asset path.
    @discardableResult
    func savePastedImageData(
        _ data: Data,
        fileExtension: String = "png",
        for note: LibraryNote
    ) -> String? {
        guard !data.isEmpty, data.count <= Self.maxPastedImageBytes else {
            return nil
        }

        let rawExt = fileExtension
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let safeExt: String
        switch rawExt {
        case "png", "jpg", "jpeg", "webp", "gif":
            safeExt = rawExt
        default:
            safeExt = "png"
        }

        let slug = Self.safeAssetSlug(from: note.title)
        let shortHash = NoteTextUtilities.shortContentHash(data)
        let relativeAssetPath = "assets/\(slug)-\(shortHash).\(safeExt)"
        guard LibraryNote.isSafeAssetPath(relativeAssetPath) else {
            return nil
        }

        let parentDir: URL
        if note.needsSaveLocation,
           let folder = index.folders.first(where: { $0.id == note.folderId }) {
            parentDir = folderDirectoryURL(for: folder)
        } else {
            parentDir = noteFileURL(for: note).deletingLastPathComponent()
        }

        let assetsDir = parentDir.appendingPathComponent("assets", isDirectory: true)
        let destinationURL = parentDir.appendingPathComponent(relativeAssetPath, isDirectory: false).standardizedFileURL
        guard destinationURL.path.hasPrefix(assetsDir.standardizedFileURL.path + "/") else {
            return nil
        }

        do {
            try FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)
            try data.write(to: destinationURL, options: .atomic)
            return relativeAssetPath
        } catch {
            return nil
        }
    }

    private static func safeAssetSlug(from title: String) -> String {
        let folded = NoteTextUtilities.foldSearchText(title)
        var out = ""
        var prevHyphen = false
        for scalar in folded.unicodeScalars {
            let v = scalar.value
            let isAlnum = (v >= 97 && v <= 122) || (v >= 48 && v <= 57)
            if isAlnum {
                out.append(Character(scalar))
                prevHyphen = false
            } else if !prevHyphen && !out.isEmpty {
                out.append("-")
                prevHyphen = true
            }
        }
        while out.hasSuffix("-") {
            out.removeLast()
        }
        let limited = String(out.prefix(32))
        return limited.isEmpty ? "image" : limited
    }

    // MARK: - Concurrent Bulk Import

    func cancelImport() {
        importCancelled = true
    }

    private nonisolated static func collectImportCandidates(
        from urls: [URL],
        intoFolderId: String?
    ) -> [(fileURL: URL, folderName: String?, explicitTargetId: String?)] {
        var items: [(URL, String?, String?)] = []
        for url in urls {
            var isDir: ObjCBool = false
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }

            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                let resolvedBase = url.resolvingSymlinksInPath()
                let rootFolderName = resolvedBase.lastPathComponent
                let fallbackName = rootFolderName.isEmpty ? "Imported" : rootFolderName
                let baseComponents = resolvedBase.pathComponents
                if let enumerator = FileManager.default.enumerator(
                    at: resolvedBase,
                    includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
                    options: [.skipsHiddenFiles]
                ) {
                    while let nextObject = enumerator.nextObject() {
                        guard let child = nextObject as? URL else { continue }
                        let isChildDir = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                        if isChildDir {
                            if NoteTextUtilities.shouldSkipDirectory(child) {
                                enumerator.skipDescendants()
                            }
                            continue
                        }
                        guard NoteTextUtilities.isSupportedImportFile(child) else { continue }
                        let relComponents = child.deletingLastPathComponent().resolvingSymlinksInPath().pathComponents
                        let subFolderName: String
                        if relComponents.count > baseComponents.count {
                            let rel = relComponents.dropFirst(baseComponents.count).joined(separator: " / ")
                            subFolderName = "\(rootFolderName) / \(rel)"
                        } else {
                            subFolderName = fallbackName
                        }
                        items.append((child, subFolderName, nil))
                    }
                }
            } else {
                items.append((url, nil, intoFolderId))
            }
        }
        return items
    }

    /// Streams `.md`/`.markdown`/`.mkd`/`.txt` files or directories concurrently (max 4 workers)
    /// into real single-level local subfolders and `.md` files while reporting progress.
    func importURLs(
        _ urls: [URL],
        intoFolderId: String? = nil,
        selectLastImported: Bool = true
    ) async -> LibraryImportSummary {
        guard !urls.isEmpty else {
            return LibraryImportSummary(importedCount: 0, skippedCount: 0, failedCount: 0, createdFolders: 0, wasCancelled: false)
        }
        flushPendingSaves()
        importCancelled = false

        let scopedInputs = urls.filter { $0.startAccessingSecurityScopedResource() }
        defer {
            for scopedURL in scopedInputs {
                scopedURL.stopAccessingSecurityScopedResource()
            }
        }

        let discovered = await Task.detached(priority: .userInitiated) {
            Self.collectImportCandidates(from: urls, intoFolderId: intoFolderId)
        }.value

        let supported = discovered.filter { NoteTextUtilities.isSupportedImportFile($0.fileURL) }
        let skipped = discovered.count - supported.count

        guard !supported.isEmpty else {
            return LibraryImportSummary(importedCount: 0, skippedCount: skipped, failedCount: 0, createdFolders: 0, wasCancelled: false)
        }

        let totalBytes: Int64 = supported.reduce(0) { sum, item in
            let size = (try? FileManager.default.attributesOfItem(atPath: item.fileURL.path)[.size] as? NSNumber)?.int64Value ?? 0
            return sum + size
        }

        importProgress = LibraryImportProgress(completed: 0, total: supported.count, processedBytes: 0, totalBytes: totalBytes)

        var importedCount = 0
        var failedCount = 0
        var createdFolders = 0
        var processedBytes: Int64 = 0
        var lastMatchedOrImportedNoteId: String?

        var folderCache = Dictionary(index.folders.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        var folderById = Dictionary(index.folders.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var folderCountsSnapshot = folderNoteCounts

        func resolveFolder(named name: String?, explicitId: String?) -> LibraryFolder {
            if let explicitId, let match = folderById[explicitId] {
                return match
            }
            if let name {
                if let existing = folderCache[name] { return existing }
                let created = createFolder(name: name, select: false)
                folderCache[name] = created
                folderById[created.id] = created
                createdFolders += 1
                return created
            }
            if let activeTarget = activeTargetFolderId(), let match = folderById[activeTarget] {
                return match
            }
            if let notesFolder = folderCache[Self.defaultProtectedFolderName] {
                return notesFolder
            }
            let defaultFolder = createFolder(name: Self.defaultProtectedFolderName, select: false)
            folderCache[Self.defaultProtectedFolderName] = defaultFolder
            folderById[defaultFolder.id] = defaultFolder
            createdFolders += 1
            return defaultFolder
        }

        ensureRootDirectories()

        let concurrencyLimit = 4
        var cursor = 0
        struct PlannedImport {
            let folder: LibraryFolder
            let relativePath: String
            let fileName: String
            let sourceURL: URL
            let noteID: String
        }
        struct ProcessedImportItem: Sendable {
            let folderId: String
            let relativePath: String
            let fileName: String
            let normalizedText: String
            let hash: String
            let byteSize: Int
            let snippet: String
            let searchText: String
            let noteID: String
            let externalFilePath: String
            let externalBookmarkData: Data?
        }

        var existingNoteIndexByCanonicalPath: [String: Int] = [:]
        for (idx, existing) in index.notes.enumerated() where !existing.needsSaveLocation {
            existingNoteIndexByCanonicalPath[Self.canonicalPathKey(noteFileURL(for: existing))] = idx
            if let extPath = existing.externalFilePath, !extPath.isEmpty {
                existingNoteIndexByCanonicalPath[Self.canonicalPathKey(URL(fileURLWithPath: extPath))] = idx
            }
        }
        var seenBatchCanonicalPaths = Set<String>()

        while cursor < supported.count {
            if importCancelled { break }
            let end = min(supported.count, cursor + concurrencyLimit)
            let rawBatch = Array(supported[cursor..<end])
            cursor = end

            // Deduplicate already-linked files and reserve unique metadata paths without copying files on disk.
            var plannedBatch: [PlannedImport] = []
            plannedBatch.reserveCapacity(rawBatch.count)
            var reservedLowerPaths = Set(index.notes.map { Self.normalizedRelativePathKey($0.relativePath) })

            for item in rawBatch {
                let canonicalKey = Self.canonicalPathKey(item.fileURL)
                if let existingIdx = existingNoteIndexByCanonicalPath[canonicalKey] {
                    var existing = index.notes[existingIdx]
                    let scoped = item.fileURL.startAccessingSecurityScopedResource()
                    defer { if scoped { item.fileURL.stopAccessingSecurityScopedResource() } }

                    if let data = try? Data(contentsOf: item.fileURL),
                       let decoded = MarkdownDocument.decode(data) {
                        let normalized = MarkdownDocument.normalizeLineEndings(decoded)
                        let hash = NoteTextUtilities.contentHash(normalized)
                        existing.byteSize = normalized.utf8.count
                        existing.contentHash = hash
                        existing.snippet = NoteTextUtilities.extractSnippetFromContent(normalized, displayedTitle: existing.title)
                        existing.searchText = NoteTextUtilities.buildSearchText(title: existing.title, content: normalized)
                        existing.updatedAt = Date()
                        cacheContent(normalized, for: existing.id)
                        if index.activeNoteId == existing.id {
                            activeContent = normalized
                            saveState = .saved
                        }
                    }
                    if existing.isExternalFile || !canonicalKey.hasPrefix(Self.canonicalPathKey(rootURL) + "/") {
                        existing.externalFilePath = item.fileURL.standardizedFileURL.path
                        if let bookmark = Self.createExternalBookmark(for: item.fileURL) {
                            existing.externalBookmarkData = bookmark
                        }
                    }
                    index.notes[existingIdx] = existing
                    lastMatchedOrImportedNoteId = existing.id
                    continue
                }
                guard seenBatchCanonicalPaths.insert(canonicalKey).inserted else { continue }

                let targetFolder = resolveFolder(named: item.folderName, explicitId: item.explicitTargetId)
                let fileName = item.fileURL.lastPathComponent
                let stem = item.fileURL.deletingPathExtension().lastPathComponent
                let ext = item.fileURL.pathExtension.isEmpty ? "md" : item.fileURL.pathExtension
                let cleanStem = NoteTextUtilities.sanitizeFileNameComponent(stem, fallback: NoteTextUtilities.defaultNoteTitle)
                var suffixIdx = 1
                var candidateRel = ""
                while true {
                    let sfx = suffixIdx == 1 ? "" : "-\(suffixIdx)"
                    let fname = "\(cleanStem)\(sfx).\(ext)"
                    candidateRel = "\(targetFolder.directoryName)/\(fname)"
                    let normalizedCandidate = Self.normalizedRelativePathKey(candidateRel)
                    if !reservedLowerPaths.contains(normalizedCandidate) {
                        reservedLowerPaths.insert(normalizedCandidate)
                        break
                    }
                    suffixIdx += 1
                }
                let noteID = NoteTextUtilities.generateID(prefix: "nte")
                plannedBatch.append(PlannedImport(
                    folder: targetFolder,
                    relativePath: candidateRel,
                    fileName: fileName,
                    sourceURL: item.fileURL,
                    noteID: noteID
                ))
            }

            let batchResults: [Result<ProcessedImportItem, Error>] = await withTaskGroup(of: Result<ProcessedImportItem, Error>.self) { group in
                for plan in plannedBatch {
                    group.addTask(priority: .userInitiated) {
                        let scoped = plan.sourceURL.startAccessingSecurityScopedResource()
                        defer { if scoped { plan.sourceURL.stopAccessingSecurityScopedResource() } }

                        do {
                            let data = try Data(contentsOf: plan.sourceURL)
                            guard let decoded = MarkdownDocument.decode(data) else {
                                throw CocoaError(.fileReadCorruptFile)
                            }
                            let normalized = MarkdownDocument.normalizeLineEndings(decoded)
                            let hash = NoteTextUtilities.contentHash(normalized)
                            let stdPath = plan.sourceURL.standardizedFileURL.path
                            let bookmark = Self.createExternalBookmark(for: plan.sourceURL)
                            let snippet = NoteTextUtilities.extractSnippetFromContent(normalized, displayedTitle: plan.fileName)
                            let searchText = NoteTextUtilities.buildSearchText(title: plan.fileName, content: normalized)
                            return .success(ProcessedImportItem(
                                folderId: plan.folder.id,
                                relativePath: plan.relativePath,
                                fileName: plan.fileName,
                                normalizedText: normalized,
                                hash: hash,
                                byteSize: normalized.utf8.count,
                                snippet: snippet,
                                searchText: searchText,
                                noteID: plan.noteID,
                                externalFilePath: stdPath,
                                externalBookmarkData: bookmark
                            ))
                        } catch {
                            return .failure(error)
                        }
                    }
                }
                var collected: [Result<ProcessedImportItem, Error>] = []
                for await res in group {
                    collected.append(res)
                }
                return collected
            }

            let now = Date()
            var touchedFolders = Set<String>()
            for res in batchResults {
                switch res {
                case .success(let processed):
                    let order = folderCountsSnapshot[processed.folderId, default: 0]
                    folderCountsSnapshot[processed.folderId] = order + 1
                    let note = LibraryNote(
                        id: processed.noteID,
                        folderId: processed.folderId,
                        relativePath: processed.relativePath,
                        title: processed.fileName,
                        titleManual: true,
                        kind: .markdownFile,
                        sourceFileName: processed.fileName,
                        order: order,
                        createdAt: now,
                        updatedAt: now,
                        byteSize: processed.byteSize,
                        contentHash: processed.hash,
                        snippet: processed.snippet,
                        searchText: processed.searchText,
                        externalFilePath: processed.externalFilePath,
                        externalBookmarkData: processed.externalBookmarkData
                    )
                    let insertedIdx = index.notes.count
                    index.notes.append(note)
                    existingNoteIndexByCanonicalPath[Self.canonicalPathKey(URL(fileURLWithPath: processed.externalFilePath))] = insertedIdx
                    cacheContent(processed.normalizedText, for: note.id)
                    touchedFolders.insert(processed.folderId)
                    lastMatchedOrImportedNoteId = note.id
                    importedCount += 1
                    processedBytes += Int64(processed.byteSize)
                case .failure:
                    failedCount += 1
                }
            }
            for fid in touchedFolders {
                reindexNotes(inFolder: fid)
            }
            saveIndexAtomically()
            importProgress = LibraryImportProgress(
                completed: min(supported.count, importedCount + failedCount),
                total: supported.count,
                processedBytes: processedBytes,
                totalBytes: totalBytes
            )
            await Task.yield()
        }

        let cancelled = importCancelled
        importProgress = nil

        if selectLastImported, let lastMatchedOrImportedNoteId {
            selectNote(lastMatchedOrImportedNoteId)
        } else if activeNote == nil,
                  let fallbackId = lastMatchedOrImportedNoteId ?? Self.mostRecentlyUpdatedNote(in: index.notes)?.id {
            selectNote(fallbackId, preserveAllView: index.ui.sidebarView == .all)
        } else {
            saveIndexAtomically()
        }

        return LibraryImportSummary(
            importedCount: importedCount,
            skippedCount: skipped,
            failedCount: failedCount,
            createdFolders: createdFolders,
            wasCancelled: cancelled
        )
    }
}
