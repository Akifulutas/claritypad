import Foundation

/// Coordinated disk layer for Finder-first projects:
/// - `NSFileCoordinator` for reads, atomic writes, collision-safe creates/renames/moves, and Trash.
/// - Injectable `trashHandler` so unit tests never touch `~/.Trash` (`F0.6`).
/// - Two-step Sandbox-safe `restoreFromTrash` (`F0.5`): tries moving back from Trash URL first,
///   then falls back cleanly to rewriting the pre-trash content snapshot into the granted folder.
final class ProjectFileSystem: @unchecked Sendable {

    struct TrashResult: Equatable, Sendable {
        let originalURL: URL
        let trashedURL: URL?
    }

    enum FileSystemError: LocalizedError {
        case coordinatorFailed(String)
        case encodingFailed
        case invalidDestination

        var errorDescription: String? {
            switch self {
            case .coordinatorFailed(let msg): return msg
            case .encodingFailed: return "Failed to encode UTF-8 text."
            case .invalidDestination: return "Invalid destination path."
            }
        }
    }

    typealias TrashHandler = @Sendable (URL) throws -> URL?

    let ledger: SelfWriteLedger
    private let trashHandler: TrashHandler

    init(
        trashHandler: TrashHandler? = nil,
        ledger: SelfWriteLedger = SelfWriteLedger()
    ) {
        self.trashHandler = trashHandler ?? Self.coordinatedSystemTrashHandler
        self.ledger = ledger
    }

    static func defaultForEnvironment(
        workspaceRoot: URL,
        ledger: SelfWriteLedger = SelfWriteLedger()
    ) -> ProjectFileSystem {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            let tempTrash = workspaceRoot
                .appendingPathComponent(".claritypad", isDirectory: true)
                .appendingPathComponent(".test-trash", isDirectory: true)
            return ProjectFileSystem(
                trashHandler: tempTrashHandler(trashDirectory: tempTrash),
                ledger: ledger
            )
        }
        return ProjectFileSystem(trashHandler: coordinatedSystemTrashHandler, ledger: ledger)
    }

    /// Standard macOS Trash mover wrapped in `NSFileCoordinator`.
    static let coordinatedSystemTrashHandler: TrashHandler = { sourceURL in
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinationError: NSError?
        var moveError: Error?
        var resultingURL: NSURL?

        coordinator.coordinate(writingItemAt: sourceURL, options: .forDeleting, error: &coordinationError) { targetURL in
            guard FileManager.default.fileExists(atPath: targetURL.path) else { return }
            do {
                try FileManager.default.trashItem(at: targetURL, resultingItemURL: &resultingURL)
            } catch {
                moveError = error
            }
        }
        if let coordinationError { throw coordinationError }
        if let moveError { throw moveError }
        return resultingURL as URL?
    }

    /// Deterministic test-only trash handler that moves deleted files into a temporary directory
    /// inside test scratch storage, keeping the user's real `~/.Trash` untouched (`F0.6`).
    static func tempTrashHandler(trashDirectory: URL) -> TrashHandler {
        { sourceURL in
            let fm = FileManager.default
            guard fm.fileExists(atPath: sourceURL.path) else { return nil }
            try fm.createDirectory(at: trashDirectory, withIntermediateDirectories: true)

            let rawName = sourceURL.lastPathComponent
            let ext = (rawName as NSString).pathExtension
            let stem = ext.isEmpty ? rawName : (rawName as NSString).deletingPathExtension

            var candidate = trashDirectory.appendingPathComponent(rawName, isDirectory: false)
            var suffix = 2
            while fm.fileExists(atPath: candidate.path) {
                let nextName = ext.isEmpty ? "\(stem) \(suffix)" : "\(stem) \(suffix).\(ext)"
                candidate = trashDirectory.appendingPathComponent(nextName, isDirectory: false)
                suffix += 1
            }

            try fm.moveItem(at: sourceURL, to: candidate)
            return candidate
        }
    }

    // MARK: - Coordinated Reads & Atomic Writes

    func readData(at url: URL) throws -> Data {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordError: NSError?
        var readResult: Result<Data, Error>?

        coordinator.coordinate(readingItemAt: url, options: [], error: &coordError) { targetURL in
            do {
                readResult = .success(try Data(contentsOf: targetURL))
            } catch {
                readResult = .failure(error)
            }
        }
        if let coordError { throw coordError }
        switch readResult {
        case .success(let data): return data
        case .failure(let error): throw error
        case .none: throw FileSystemError.coordinatorFailed("Unable to read \(url.lastPathComponent).")
        }
    }

    func readString(at url: URL) throws -> String {
        let data = try readData(at: url)
        return MarkdownDocument.normalizeLineEndings(MarkdownDocument.decode(data) ?? String(decoding: data, as: UTF8.self))
    }

    func writeDataAtomic(_ data: Data, to url: URL) throws {
        let fm = FileManager.default
        let parent = url.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)

        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordError: NSError?
        var writeError: Error?

        coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: &coordError) { targetURL in
            do {
                try data.write(to: targetURL, options: .atomic)
            } catch {
                writeError = error
            }
        }
        if let coordError { throw coordError }
        if let writeError { throw writeError }
        ledger.recordWrite(url: url, data: data)
    }

    func writeStringAtomic(_ content: String, to url: URL) throws {
        guard let data = content.data(using: .utf8) else {
            throw FileSystemError.encodingFailed
        }
        try writeDataAtomic(data, to: url)
    }

    // MARK: - Collision-Safe Create / Rename / Move

    /// Returns a Finder-style collision-safe NFC URL inside `directory`
    /// (`Name.md`, `Name 2.md`, `Name 3.md`, ...).
    func uniqueFileURL(
        in directory: URL,
        preferredBaseName: String,
        fileExtension: String = "md",
        excludingURL: URL? = nil
    ) -> URL {
        let cleanStem = NoteTextUtilities.sanitizeFileNameComponent(
            NoteTextUtilities.normalizeNFCSegment(preferredBaseName),
            fallback: "Untitled"
        )
        let ext = fileExtension.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        let excludedPath = excludingURL?.standardizedFileURL.path.precomposedStringWithCanonicalMapping.lowercased()

        let fm = FileManager.default
        let existingLower: Set<String>
        if let entries = try? fm.contentsOfDirectory(atPath: directory.path) {
            existingLower = Set(entries.map { $0.precomposedStringWithCanonicalMapping.lowercased() })
        } else {
            existingLower = []
        }

        var idx = 1
        while true {
            let suffix = idx == 1 ? "" : " \(idx)"
            let fileName = ext.isEmpty
                ? "\(cleanStem)\(suffix)".precomposedStringWithCanonicalMapping
                : "\(cleanStem)\(suffix).\(ext)".precomposedStringWithCanonicalMapping
            let candidate = directory.appendingPathComponent(fileName, isDirectory: false)
            let candidatePath = candidate.standardizedFileURL.path.precomposedStringWithCanonicalMapping.lowercased()
            if excludedPath == candidatePath || !existingLower.contains(fileName.lowercased()) {
                return candidate
            }
            idx += 1
        }
    }

    @discardableResult
    func createUniqueFile(
        in directory: URL,
        preferredBaseName: String,
        fileExtension: String = "md",
        initialContent: String = ""
    ) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let targetURL = uniqueFileURL(in: directory, preferredBaseName: preferredBaseName, fileExtension: fileExtension)
        try writeStringAtomic(initialContent, to: targetURL)
        return targetURL
    }

    /// Renames `sourceURL` inside its directory, supporting case-only renames on case-insensitive APFS.
    @discardableResult
    func renameItem(
        at sourceURL: URL,
        toPreferredBaseName newBaseName: String,
        preservingExtension: Bool = true
    ) throws -> URL {
        let dir = sourceURL.deletingLastPathComponent()
        let ext = preservingExtension ? sourceURL.pathExtension : ""
        let targetURL = uniqueFileURL(
            in: dir,
            preferredBaseName: newBaseName,
            fileExtension: ext,
            excludingURL: sourceURL
        )

        let srcNorm = sourceURL.standardizedFileURL.path.precomposedStringWithCanonicalMapping
        let dstNorm = targetURL.standardizedFileURL.path.precomposedStringWithCanonicalMapping
        guard srcNorm != dstNorm else { return targetURL }

        let fm = FileManager.default
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordError: NSError?
        var moveError: Error?
        let isCaseOnlyRename = srcNorm.lowercased() == dstNorm.lowercased()

        coordinator.coordinate(
            writingItemAt: sourceURL,
            options: .forMoving,
            writingItemAt: targetURL,
            options: .forReplacing,
            error: &coordError
        ) { currentSrc, currentDst in
            do {
                if isCaseOnlyRename {
                    let tempURL = dir.appendingPathComponent(".clarity-rename-\(UUID().uuidString)", isDirectory: false)
                    try fm.moveItem(at: currentSrc, to: tempURL)
                    try fm.moveItem(at: tempURL, to: currentDst)
                } else {
                    try fm.moveItem(at: currentSrc, to: currentDst)
                }
            } catch {
                moveError = error
            }
        }

        if let coordError { throw coordError }
        if let moveError { throw moveError }

        ledger.recordDelete(url: sourceURL)
        if let data = try? Data(contentsOf: targetURL) {
            ledger.recordWrite(url: targetURL, data: data)
        }
        return targetURL
    }

    /// Moves `sourceURL` into `destinationDir` with Finder-style collision avoidance.
    @discardableResult
    func moveItem(
        at sourceURL: URL,
        toDirectory destinationDir: URL,
        preferredBaseName: String? = nil
    ) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: destinationDir, withIntermediateDirectories: true)

        let base = preferredBaseName ?? sourceURL.deletingPathExtension().lastPathComponent
        let ext = sourceURL.pathExtension
        let targetURL = uniqueFileURL(
            in: destinationDir,
            preferredBaseName: base,
            fileExtension: ext,
            excludingURL: sourceURL
        )
        guard sourceURL.standardizedFileURL != targetURL.standardizedFileURL else { return targetURL }

        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordError: NSError?
        var moveError: Error?

        coordinator.coordinate(
            writingItemAt: sourceURL,
            options: .forMoving,
            writingItemAt: targetURL,
            options: .forReplacing,
            error: &coordError
        ) { currentSrc, currentDst in
            do {
                try fm.moveItem(at: currentSrc, to: currentDst)
            } catch {
                moveError = error
            }
        }

        if let coordError { throw coordError }
        if let moveError { throw moveError }

        ledger.recordDelete(url: sourceURL)
        if let data = try? Data(contentsOf: targetURL) {
            ledger.recordWrite(url: targetURL, data: data)
        }
        return targetURL
    }

    // MARK: - Trash & Sandbox-Safe Undo Restore (F0.1, F0.5, F0.6)

    @discardableResult
    func trashItem(at url: URL) throws -> TrashResult {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else {
            return TrashResult(originalURL: url, trashedURL: nil)
        }
        let trashed = try trashHandler(url)
        ledger.recordDelete(url: url)
        return TrashResult(originalURL: url, trashedURL: trashed)
    }

    /// Restores a previously trashed file (`F0.5`):
    /// 1. Attempts to move `trashedURL` back to `originalURL` cleanly.
    /// 2. If moving out of `~/.Trash` is refused (e.g., App Sandbox) or unavailable,
    ///    writes `fallbackContent` / `fallbackData` atomically to `originalURL`.
    func restoreFromTrash(
        trashedURL: URL?,
        to originalURL: URL,
        fallbackContent: String?
    ) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: originalURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        if let trashedURL, fm.fileExists(atPath: trashedURL.path) {
            do {
                let coordinator = NSFileCoordinator(filePresenter: nil)
                var coordError: NSError?
                var restoreError: Error?
                coordinator.coordinate(
                    writingItemAt: trashedURL,
                    options: .forMoving,
                    writingItemAt: originalURL,
                    options: .forReplacing,
                    error: &coordError
                ) { src, dst in
                    do {
                        if fm.fileExists(atPath: dst.path) {
                            return
                        }
                        try fm.moveItem(at: src, to: dst)
                    } catch {
                        restoreError = error
                    }
                }
                if coordError == nil && restoreError == nil && fm.fileExists(atPath: originalURL.path) {
                    if let fallbackContent {
                        ledger.recordWrite(url: originalURL, content: fallbackContent)
                    } else if let data = try? Data(contentsOf: originalURL) {
                        ledger.recordWrite(url: originalURL, data: data)
                    }
                    return
                }
            } catch {
                // Sandbox or cross-volume restriction — fall through to guaranteed content rewrite below.
            }
        }

        if let fallbackContent {
            try writeStringAtomic(fallbackContent, to: originalURL)
        }
    }
}
