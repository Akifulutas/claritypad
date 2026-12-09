import CryptoKit
import Foundation

// MARK: - Git Blob SHA-1 (Matches git hash-object byte-for-byte)

enum GitBlobHash {
    /// Computes lowercase hex `SHA1("blob " + utf8ByteLength + "\0" + utf8Bytes)`.
    /// Preserves raw bytes verbatim (including CRLF and multi-byte UTF-8).
    static func sha1Hex(of content: String) -> String {
        sha1Hex(of: Data(content.utf8))
    }

    static func sha1Hex(of bytes: Data) -> String {
        let header = Data("blob \(bytes.count)\0".utf8)
        var hasher = Insecure.SHA1()
        hasher.update(data: header)
        hasher.update(data: bytes)
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Line Diff & Myers Shortest Edit Script

enum DiffLineKind: Equatable, Sendable {
    case unchanged
    case added
    case removed
}

struct DiffLine: Identifiable, Equatable, Sendable {
    let id: Int
    let kind: DiffLineKind
    let text: String
    let oldLineNumber: Int?
    let newLineNumber: Int?
}

struct LineEditHunk: Equatable, Sendable {
    /// Range in base line array `[baseStart, baseEnd)`.
    /// Pure insertion has `baseStart == baseEnd`.
    let baseStart: Int
    let baseEnd: Int
    let replacement: [String]
}

enum MyersDiff {

    private static let maxExactEditDistance = 1500

    /// Losslessly splits text into line tokens where every token keeps its trailing `\n` (or `\r\n`).
    /// `splitLinesLossless(s).joined() == s` always holds for every String.
    static func splitLinesLossless(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        var lines: [String] = []
        var lineStart = text.startIndex
        var idx = text.startIndex
        while idx < text.endIndex {
            if text[idx] == "\n" || text[idx] == "\r\n" {
                let nextIdx = text.index(after: idx)
                lines.append(String(text[lineStart..<nextIdx]))
                lineStart = nextIdx
                idx = nextIdx
            } else {
                idx = text.index(after: idx)
            }
        }
        if lineStart < text.endIndex {
            lines.append(String(text[lineStart..<text.endIndex]))
        }
        return lines
    }

    /// Computes coalesced minimal edit hunks transforming `base` into `target`.
    static func editHunks(from base: [String], to target: [String]) -> [LineEditHunk] {
        if base == target { return [] }

        // Trim identical prefix and suffix to shrink problem size dramatically.
        var prefix = 0
        let minLen = min(base.count, target.count)
        while prefix < minLen && base[prefix] == target[prefix] {
            prefix += 1
        }

        var suffix = 0
        while suffix < (minLen - prefix)
            && base[base.count - 1 - suffix] == target[target.count - 1 - suffix] {
            suffix += 1
        }

        let midBase = Array(base[prefix..<(base.count - suffix)])
        let midTarget = Array(target[prefix..<(target.count - suffix)])

        if midBase.isEmpty && midTarget.isEmpty { return [] }
        if midBase.isEmpty {
            return [LineEditHunk(baseStart: prefix, baseEnd: prefix, replacement: midTarget)]
        }
        if midTarget.isEmpty {
            return [LineEditHunk(baseStart: prefix, baseEnd: prefix + midBase.count, replacement: [])]
        }

        guard let ops = computeMyersOps(from: midBase, to: midTarget) else {
            // Safe conservative fallback for giant divergent edits
            return [LineEditHunk(baseStart: prefix, baseEnd: prefix + midBase.count, replacement: midTarget)]
        }

        return coalesceOpsToHunks(ops, baseOffset: prefix, target: midTarget)
    }

    /// Produces a visual line-by-line diff suitable for version history & suggestion review UI.
    static func lineDiff(old: String, new: String) -> [DiffLine] {
        let oldLines = splitLinesLossless(old)
        let newLines = splitLinesLossless(new)
        let hunks = editHunks(from: oldLines, to: newLines)

        var result: [DiffLine] = []
        var nextId = 0
        var oldCursor = 0
        var newCursor = 0

        func strippedNewline(_ line: String) -> String {
            var s = line
            if s.hasSuffix("\r\n") {
                s.removeLast()
            } else if s.hasSuffix("\n") || s.hasSuffix("\r") {
                s.removeLast()
            }
            return s
        }

        for hunk in hunks {
            while oldCursor < hunk.baseStart {
                result.append(DiffLine(
                    id: nextId,
                    kind: .unchanged,
                    text: strippedNewline(oldLines[oldCursor]),
                    oldLineNumber: oldCursor + 1,
                    newLineNumber: newCursor + 1
                ))
                nextId += 1
                oldCursor += 1
                newCursor += 1
            }

            for i in hunk.baseStart..<hunk.baseEnd {
                result.append(DiffLine(
                    id: nextId,
                    kind: .removed,
                    text: strippedNewline(oldLines[i]),
                    oldLineNumber: i + 1,
                    newLineNumber: nil
                ))
                nextId += 1
            }
            oldCursor = hunk.baseEnd

            for added in hunk.replacement {
                result.append(DiffLine(
                    id: nextId,
                    kind: .added,
                    text: strippedNewline(added),
                    oldLineNumber: nil,
                    newLineNumber: newCursor + 1
                ))
                nextId += 1
                newCursor += 1
            }
        }

        while oldCursor < oldLines.count {
            result.append(DiffLine(
                id: nextId,
                kind: .unchanged,
                text: strippedNewline(oldLines[oldCursor]),
                oldLineNumber: oldCursor + 1,
                newLineNumber: newCursor + 1
            ))
            nextId += 1
            oldCursor += 1
            newCursor += 1
        }

        return result
    }

    // MARK: - Core O(ND) Myers Algorithm

    private enum EditOp {
        case equal(baseIndex: Int, targetIndex: Int)
        case delete(baseIndex: Int)
        case insert(targetIndex: Int)
    }

    private static func computeMyersOps(from a: [String], to b: [String]) -> [EditOp]? {
        let n = a.count
        let m = b.count
        let maxD = min(n + m, maxExactEditDistance)
        let offset = maxD
        var v = Array(repeating: 0, count: 2 * maxD + 1)
        var trace: [[Int]] = []
        trace.reserveCapacity(min(maxD + 1, 256))

        for d in 0...maxD {
            trace.append(v)
            var k = -d
            while k <= d {
                var x: Int
                if k == -d || (k != d && v[k - 1 + offset] < v[k + 1 + offset]) {
                    x = v[k + 1 + offset]
                } else {
                    x = v[k - 1 + offset] + 1
                }
                var y = x - k
                while x < n && y < m && a[x] == b[y] {
                    x += 1
                    y += 1
                }
                v[k + offset] = x
                if x >= n && y >= m {
                    return backtrack(trace: trace, a: a, b: b, offset: offset, finalD: d)
                }
                k += 2
            }
        }
        return nil
    }

    private static func backtrack(
        trace: [[Int]],
        a: [String],
        b: [String],
        offset: Int,
        finalD: Int
    ) -> [EditOp] {
        var ops: [EditOp] = []
        var x = a.count
        var y = b.count

        var d = finalD
        while d > 0 {
            let v = trace[d]
            let k = x - y
            let prevK: Int
            if k == -d || (k != d && v[k - 1 + offset] < v[k + 1 + offset]) {
                prevK = k + 1
            } else {
                prevK = k - 1
            }

            let prevX = v[prevK + offset]
            let prevY = prevX - prevK

            while x > prevX && y > prevY {
                x -= 1
                y -= 1
                ops.append(.equal(baseIndex: x, targetIndex: y))
            }

            if x == prevX {
                y -= 1
                ops.append(.insert(targetIndex: y))
            } else {
                x -= 1
                ops.append(.delete(baseIndex: x))
            }
            d -= 1
        }

        while x > 0 && y > 0 {
            x -= 1
            y -= 1
            ops.append(.equal(baseIndex: x, targetIndex: y))
        }

        ops.reverse()
        return ops
    }

    private static func coalesceOpsToHunks(
        _ ops: [EditOp],
        baseOffset: Int,
        target: [String]
    ) -> [LineEditHunk] {
        var hunks: [LineEditHunk] = []
        var baseCursor = 0
        var openStart: Int? = nil
        var openEnd: Int = 0
        var openReplacement: [String] = []

        func flush() {
            if let s = openStart {
                hunks.append(LineEditHunk(
                    baseStart: baseOffset + s,
                    baseEnd: baseOffset + openEnd,
                    replacement: openReplacement
                ))
                openStart = nil
                openReplacement = []
            }
        }

        for op in ops {
            switch op {
            case .equal(let bi, _):
                flush()
                baseCursor = bi + 1
            case .delete(let bi):
                if openStart == nil {
                    openStart = bi
                    openEnd = bi + 1
                } else {
                    openEnd = bi + 1
                }
                baseCursor = bi + 1
            case .insert(let ti):
                if openStart == nil {
                    openStart = baseCursor
                    openEnd = baseCursor
                }
                openReplacement.append(target[ti])
            }
        }
        flush()
        return hunks
    }
}

// MARK: - Conservative 3-Way Line Merge (Matches diff3.json 100%)

struct Diff3Result: Equatable, Sendable {
    let clean: Bool
    let merged: String?
    let conflictCount: Int
}

enum Diff3 {

    /// Conservative line-based 3-way merge.
    /// - Clean merges combine non-overlapping edits deterministically with zero text loss.
    /// - Any overlapping edit, delete-vs-modify, or competing insert at the identical anchor
    ///   reports `clean = false` and `merged = nil` (NEVER emits `<<<<<<<` markers into note content).
    static func merge(base: String, ours: String, theirs: String) -> Diff3Result {
        if ours == theirs {
            return Diff3Result(clean: true, merged: ours, conflictCount: 0)
        }
        if ours == base {
            return Diff3Result(clean: true, merged: theirs, conflictCount: 0)
        }
        if theirs == base {
            return Diff3Result(clean: true, merged: ours, conflictCount: 0)
        }
        if base.isEmpty {
            return Diff3Result(clean: false, merged: nil, conflictCount: 1)
        }

        let baseLines = MyersDiff.splitLinesLossless(base)
        let oursLines = MyersDiff.splitLinesLossless(ours)
        let theirsLines = MyersDiff.splitLinesLossless(theirs)

        let oursHunks = MyersDiff.editHunks(from: baseLines, to: oursLines)
        let theirsHunks = MyersDiff.editHunks(from: baseLines, to: theirsLines)

        var mergedLines: [String] = []
        mergedLines.reserveCapacity(max(oursLines.count, theirsLines.count) + 8)

        var baseIdx = 0
        var i = 0
        var j = 0
        var conflicts = 0

        while i < oursHunks.count || j < theirsHunks.count {
            if i >= oursHunks.count {
                let t = theirsHunks[j]
                if baseIdx < t.baseStart {
                    mergedLines.append(contentsOf: baseLines[baseIdx..<t.baseStart])
                }
                mergedLines.append(contentsOf: t.replacement)
                baseIdx = t.baseEnd
                j += 1
                continue
            }
            if j >= theirsHunks.count {
                let o = oursHunks[i]
                if baseIdx < o.baseStart {
                    mergedLines.append(contentsOf: baseLines[baseIdx..<o.baseStart])
                }
                mergedLines.append(contentsOf: o.replacement)
                baseIdx = o.baseEnd
                i += 1
                continue
            }

            let o = oursHunks[i]
            let t = theirsHunks[j]

            if hunksCollide(o, t) {
                if o == t {
                    // Both sides made the exact same edit at the exact same range.
                    if baseIdx < o.baseStart {
                        mergedLines.append(contentsOf: baseLines[baseIdx..<o.baseStart])
                    }
                    mergedLines.append(contentsOf: o.replacement)
                    baseIdx = o.baseEnd
                    i += 1
                    j += 1
                } else {
                    conflicts += 1
                    return Diff3Result(clean: false, merged: nil, conflictCount: conflicts)
                }
            } else if comesBefore(o, t) {
                if baseIdx < o.baseStart {
                    mergedLines.append(contentsOf: baseLines[baseIdx..<o.baseStart])
                }
                mergedLines.append(contentsOf: o.replacement)
                baseIdx = o.baseEnd
                i += 1
            } else {
                if baseIdx < t.baseStart {
                    mergedLines.append(contentsOf: baseLines[baseIdx..<t.baseStart])
                }
                mergedLines.append(contentsOf: t.replacement)
                baseIdx = t.baseEnd
                j += 1
            }
        }

        if baseIdx < baseLines.count {
            mergedLines.append(contentsOf: baseLines[baseIdx..<baseLines.count])
        }

        return Diff3Result(clean: true, merged: mergedLines.joined(), conflictCount: 0)
    }

    private static func hunksCollide(_ a: LineEditHunk, _ b: LineEditHunk) -> Bool {
        let aIsInsert = (a.baseStart == a.baseEnd)
        let bIsInsert = (b.baseStart == b.baseEnd)

        if aIsInsert && bIsInsert {
            // Competing insertion at the exact same anchor position
            return a.baseStart == b.baseStart
        }
        if aIsInsert {
            // Insertion inside or touching the boundary of a modified/deleted range
            return b.baseStart <= a.baseStart && a.baseStart <= b.baseEnd
        }
        if bIsInsert {
            return a.baseStart <= b.baseStart && b.baseStart <= a.baseEnd
        }
        // Two non-empty ranges overlap iff max(start) < min(end)
        return max(a.baseStart, b.baseStart) < min(a.baseEnd, b.baseEnd)
    }

    private static func comesBefore(_ a: LineEditHunk, _ b: LineEditHunk) -> Bool {
        if a.baseStart != b.baseStart {
            return a.baseStart < b.baseStart
        }
        return a.baseEnd <= b.baseEnd
    }
}

// MARK: - Tree Diff Pull Planner (Matches tree-diff.json 100%)

struct LocalNoteSyncEntry: Codable, Equatable, Sendable {
    let id: String
    let path: String
    let localSha: String
    let baseBlobSha: String?
}

struct RemoteTreeEntry: Codable, Equatable, Sendable {
    let path: String
    let sha: String
    let type: String
    let size: Int?
}

enum TreeDiffActionKind: String, Codable, Equatable, Sendable {
    case noop = "noop"
    case fastForwardLocal = "fast_forward_local"
    case keepLocalDirty = "keep_local_dirty"
    case merge3Way = "merge_3way"
    case updateBaseOnly = "update_base_only"
    case createLocal = "create_local"
    case deleteLocal = "delete_local"
    case keepLocalReadd = "keep_local_readd"
    case syncSystemFile = "sync_system_file"
    case syncMetadata = "sync_metadata"
    case skipOversize = "skip_oversize"
    case skipDisallowed = "skip_disallowed"
}

struct TreeDiffAction: Codable, Equatable, Sendable {
    let path: String
    let action: TreeDiffActionKind
    let noteId: String?
    let remoteSha: String?

    init(
        path: String,
        action: TreeDiffActionKind,
        noteId: String? = nil,
        remoteSha: String? = nil
    ) {
        self.path = path
        self.action = action
        self.noteId = noteId
        self.remoteSha = remoteSha
    }
}

enum TreeDiffPlanner {

    /// Plans per-path pull actions given local note sync metadata and remote recursive Git tree entries.
    /// Enforces allow-list (`*.md` and `.claritypad/**`), 1 MiB max size, path safety, and zero-text-loss rules.
    static func plan(
        localNotes: [LocalNoteSyncEntry],
        remoteTree: [RemoteTreeEntry],
        maxFileBytes: Int = SharedSpacesConstants.maxFileBytes,
        systemPaths: Set<String> = SharedSpacesConstants.systemPaths,
        metadataPrefix: String = SharedSpacesConstants.metadataPrefix
    ) -> [TreeDiffAction] {
        var actions: [TreeDiffAction] = []
        let localByPath = Dictionary(localNotes.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        var matchedLocalPaths = Set<String>()

        var remoteNoteAndMetaActions: [TreeDiffAction] = []
        var systemAndMetaAndSkipActions: [TreeDiffAction] = []

        for entry in remoteTree {
            // Directory ("tree") entries are containers, not file actions.
            guard entry.type == "blob" else { continue }

            let path = entry.path
            let size = entry.size ?? 0

            // 1. Metadata paths (.claritypad/**)
            if path.hasPrefix(metadataPrefix) {
                if !SpacePathValidator.isValidMetadataPath(path) {
                    systemAndMetaAndSkipActions.append(TreeDiffAction(path: path, action: .skipDisallowed))
                } else if size > maxFileBytes {
                    systemAndMetaAndSkipActions.append(TreeDiffAction(path: path, action: .skipOversize, remoteSha: entry.sha))
                } else {
                    systemAndMetaAndSkipActions.append(TreeDiffAction(path: path, action: .syncMetadata, remoteSha: entry.sha))
                }
                continue
            }

            // 2. System files (README.md, AGENTS.md, INDEX.md)
            if systemPaths.contains(path) {
                if size > maxFileBytes {
                    systemAndMetaAndSkipActions.append(TreeDiffAction(path: path, action: .skipOversize, remoteSha: entry.sha))
                } else {
                    systemAndMetaAndSkipActions.append(TreeDiffAction(path: path, action: .syncSystemFile, remoteSha: entry.sha))
                }
                continue
            }

            // 3. Regular note paths (*.md with safe relative segments)
            guard SpacePathValidator.validateNotePath(path).isValid else {
                systemAndMetaAndSkipActions.append(TreeDiffAction(path: path, action: .skipDisallowed))
                continue
            }

            if size > maxFileBytes {
                systemAndMetaAndSkipActions.append(TreeDiffAction(path: path, action: .skipOversize, remoteSha: entry.sha))
                continue
            }

            guard let local = localByPath[path] else {
                remoteNoteAndMetaActions.append(TreeDiffAction(path: path, action: .createLocal, remoteSha: entry.sha))
                continue
            }

            matchedLocalPaths.insert(path)

            if local.localSha == entry.sha {
                if local.baseBlobSha == entry.sha {
                    remoteNoteAndMetaActions.append(TreeDiffAction(path: path, action: .noop, noteId: local.id))
                } else {
                    remoteNoteAndMetaActions.append(TreeDiffAction(path: path, action: .updateBaseOnly, noteId: local.id, remoteSha: entry.sha))
                }
            } else {
                let localChanged = (local.baseBlobSha == nil) || (local.localSha != local.baseBlobSha)
                let remoteChanged = (local.baseBlobSha == nil) || (entry.sha != local.baseBlobSha)

                if !localChanged && remoteChanged {
                    remoteNoteAndMetaActions.append(TreeDiffAction(path: path, action: .fastForwardLocal, noteId: local.id, remoteSha: entry.sha))
                } else if localChanged && !remoteChanged {
                    remoteNoteAndMetaActions.append(TreeDiffAction(path: path, action: .keepLocalDirty, noteId: local.id))
                } else {
                    remoteNoteAndMetaActions.append(TreeDiffAction(path: path, action: .merge3Way, noteId: local.id, remoteSha: entry.sha))
                }
            }
        }

        actions.append(contentsOf: remoteNoteAndMetaActions)

        // 4. Local notes absent from remote tree
        for local in localNotes where !matchedLocalPaths.contains(local.path) {
            if local.baseBlobSha == nil {
                actions.append(TreeDiffAction(path: local.path, action: .keepLocalDirty, noteId: local.id))
            } else if local.localSha == local.baseBlobSha {
                actions.append(TreeDiffAction(path: local.path, action: .deleteLocal, noteId: local.id))
            } else {
                actions.append(TreeDiffAction(path: local.path, action: .keepLocalReadd, noteId: local.id))
            }
        }

        actions.append(contentsOf: systemAndMetaAndSkipActions)
        return actions
    }
}

// MARK: - Word-Level Inline Diff Tokenizer (§5.6 Suggestions, §5.8 Version History)

enum WordDiffKind: Equatable, Sendable {
    case unchanged
    case added
    case removed
}

struct WordDiffToken: Identifiable, Equatable, Sendable {
    let id: Int
    let kind: WordDiffKind
    let text: String
}

enum WordDiff {
    /// Losslessly splits `text` into word, whitespace, and punctuation tokens (`tokenize(s).joined() == s`).
    static func tokenize(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        enum Bucket {
            case word
            case whitespace
            case symbol
        }
        func classify(_ ch: Character) -> Bucket {
            if ch.isWhitespace || ch.isNewline { return .whitespace }
            if ch.isLetter || ch.isNumber || ch == "_" || ch == "'" || ch == "’" { return .word }
            return .symbol
        }

        var tokens: [String] = []
        var buffer = ""
        var activeBucket: Bucket? = nil

        for ch in text {
            let b = classify(ch)
            if b == .symbol {
                if !buffer.isEmpty {
                    tokens.append(buffer)
                    buffer = ""
                }
                tokens.append(String(ch))
                activeBucket = nil
                continue
            }
            if let cur = activeBucket, cur == b {
                buffer.append(ch)
            } else {
                if !buffer.isEmpty {
                    tokens.append(buffer)
                }
                buffer = String(ch)
                activeBucket = b
            }
        }
        if !buffer.isEmpty {
            tokens.append(buffer)
        }
        return tokens
    }

    /// Computes coalesced word-level diff tokens transforming `old` into `new`.
    /// Uses `MyersDiff.editHunks` cleanly without duplicating diff logic, falling back
    /// per-line for very large documents to remain responsive.
    static func diff(old: String, new: String) -> [WordDiffToken] {
        if old == new {
            return old.isEmpty ? [] : [WordDiffToken(id: 0, kind: .unchanged, text: old)]
        }

        let oldTokens = tokenize(old)
        let newTokens = tokenize(new)

        // Guard against extreme token counts (> 3,500 tokens): run line-scoped word diff or hunk diff
        if oldTokens.count + newTokens.count > 3_500 {
            return lineScopedFallbackDiff(old: old, new: new)
        }

        let hunks = MyersDiff.editHunks(from: oldTokens, to: newTokens)
        return buildCoalescedTokens(oldTokens: oldTokens, hunks: hunks)
    }

    private static func lineScopedFallbackDiff(old: String, new: String) -> [WordDiffToken] {
        let oldLines = MyersDiff.splitLinesLossless(old)
        let newLines = MyersDiff.splitLinesLossless(new)
        let hunks = MyersDiff.editHunks(from: oldLines, to: newLines)

        var rawTokens: [(WordDiffKind, String)] = []
        var oldCursor = 0

        for hunk in hunks {
            if oldCursor < hunk.baseStart {
                rawTokens.append((.unchanged, oldLines[oldCursor..<hunk.baseStart].joined()))
            }

            let removedSlice = oldLines[hunk.baseStart..<hunk.baseEnd].joined()
            let addedSlice = hunk.replacement.joined()

            if !removedSlice.isEmpty && !addedSlice.isEmpty {
                let remTokens = tokenize(removedSlice)
                let addTokens = tokenize(addedSlice)
                var prefix = 0
                let minLen = min(remTokens.count, addTokens.count)
                while prefix < minLen && remTokens[prefix] == addTokens[prefix] {
                    prefix += 1
                }
                var suffix = 0
                while suffix < (minLen - prefix)
                    && remTokens[remTokens.count - 1 - suffix] == addTokens[addTokens.count - 1 - suffix] {
                    suffix += 1
                }

                if prefix > 0 {
                    rawTokens.append((.unchanged, remTokens[0..<prefix].joined()))
                }
                let midRem = Array(remTokens[prefix..<(remTokens.count - suffix)])
                let midAdd = Array(addTokens[prefix..<(addTokens.count - suffix)])
                if midRem.count + midAdd.count <= 1_500 && !midRem.isEmpty && !midAdd.isEmpty {
                    let subHunks = MyersDiff.editHunks(from: midRem, to: midAdd)
                    for token in buildCoalescedTokens(oldTokens: midRem, hunks: subHunks) {
                        rawTokens.append((token.kind, token.text))
                    }
                } else {
                    if !midRem.isEmpty { rawTokens.append((.removed, midRem.joined())) }
                    if !midAdd.isEmpty { rawTokens.append((.added, midAdd.joined())) }
                }
                if suffix > 0 {
                    rawTokens.append((.unchanged, remTokens[(remTokens.count - suffix)..<remTokens.count].joined()))
                }
            } else {
                if !removedSlice.isEmpty { rawTokens.append((.removed, removedSlice)) }
                if !addedSlice.isEmpty { rawTokens.append((.added, addedSlice)) }
            }

            oldCursor = hunk.baseEnd
        }

        if oldCursor < oldLines.count {
            rawTokens.append((.unchanged, oldLines[oldCursor..<oldLines.count].joined()))
        }

        return coalescePairs(rawTokens)
    }

    private static func buildCoalescedTokens(oldTokens: [String], hunks: [LineEditHunk]) -> [WordDiffToken] {
        var raw: [(WordDiffKind, String)] = []
        var oldCursor = 0

        for hunk in hunks {
            if oldCursor < hunk.baseStart {
                raw.append((.unchanged, oldTokens[oldCursor..<hunk.baseStart].joined()))
            }
            if hunk.baseStart < hunk.baseEnd {
                raw.append((.removed, oldTokens[hunk.baseStart..<hunk.baseEnd].joined()))
            }
            if !hunk.replacement.isEmpty {
                raw.append((.added, hunk.replacement.joined()))
            }
            oldCursor = hunk.baseEnd
        }

        if oldCursor < oldTokens.count {
            raw.append((.unchanged, oldTokens[oldCursor..<oldTokens.count].joined()))
        }

        return coalescePairs(raw)
    }

    private static func coalescePairs(_ raw: [(WordDiffKind, String)]) -> [WordDiffToken] {
        var out: [WordDiffToken] = []
        var nextId = 0
        for (kind, text) in raw where !text.isEmpty {
            if let last = out.last, last.kind == kind {
                out[out.count - 1] = WordDiffToken(id: last.id, kind: kind, text: last.text + text)
            } else {
                out.append(WordDiffToken(id: nextId, kind: kind, text: text))
                nextId += 1
            }
        }
        return out
    }
}
