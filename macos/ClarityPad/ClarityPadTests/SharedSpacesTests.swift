import Foundation
import XCTest

// MARK: - Deterministic URLProtocol Mock Harness

private struct RecordedHTTPRequest: Sendable {
    let method: String
    let url: URL
    let headers: [String: String]
    let bodyData: Data

    var bodyString: String {
        String(decoding: bodyData, as: UTF8.self)
    }

    func header(_ name: String) -> String? {
        headers.first(where: { $0.key.caseInsensitiveCompare(name) == .orderedSame })?.value
    }

    func jsonObject() -> [String: Any]? {
        guard !bodyData.isEmpty else { return nil }
        return try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any]
    }
}

private final class MockSharedSpacesURLProtocol: URLProtocol {

    typealias Handler = @Sendable (RecordedHTTPRequest) throws -> (HTTPURLResponse, Data)

    private static let lock = NSLock()
    private static var handlers: [String: Handler] = [:]
    private static var recordedBySession: [String: [RecordedHTTPRequest]] = [:]

    static let sessionHeaderKey = "X-ClarityPad-Mock-Session"

    static func makeSession(
        handler: @escaping Handler
    ) -> (session: URLSession, sessionID: String) {
        let id = UUID().uuidString
        lock.lock()
        handlers[id] = handler
        recordedBySession[id] = []
        lock.unlock()

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockSharedSpacesURLProtocol.self]
        config.httpAdditionalHeaders = [sessionHeaderKey: id]
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        let session = URLSession(configuration: config)
        return (session, id)
    }

    static func recordedRequests(for sessionID: String) -> [RecordedHTTPRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recordedBySession[sessionID] ?? []
    }

    static func unregister(_ sessionID: String) {
        lock.lock()
        handlers.removeValue(forKey: sessionID)
        recordedBySession.removeValue(forKey: sessionID)
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        let headers = request.allHTTPHeaderFields ?? [:]
        let sessionID = headers.first(where: { $0.key.caseInsensitiveCompare(Self.sessionHeaderKey) == .orderedSame })?.value ?? ""
        let bodyData = Self.extractBody(from: request)
        let recorded = RecordedHTTPRequest(
            method: request.httpMethod ?? "GET",
            url: url,
            headers: headers,
            bodyData: bodyData
        )

        Self.lock.lock()
        Self.recordedBySession[sessionID, default: []].append(recorded)
        let handler = Self.handlers[sessionID]
        Self.lock.unlock()

        guard let handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }

        do {
            let (response, data) = try handler(recorded)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}

    private static func extractBody(from request: URLRequest) -> Data {
        if let body = request.httpBody {
            return body
        }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read > 0 {
                data.append(buffer, count: read)
            } else {
                break
            }
        }
        return data
    }
}

private func mockJSONResponse(
    url: URL,
    status: Int = 200,
    headers: [String: String] = [:],
    json: Any
) -> (HTTPURLResponse, Data) {
    var mergedHeaders = headers
    if mergedHeaders["Content-Type"] == nil {
        mergedHeaders["Content-Type"] = "application/json; charset=utf-8"
    }
    let data = (try? JSONSerialization.data(withJSONObject: json, options: [])) ?? Data()
    let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: mergedHeaders)!
    return (response, data)
}

private func mockTextResponse(
    url: URL,
    status: Int = 200,
    headers: [String: String] = [:],
    text: String
) -> (HTTPURLResponse, Data) {
    let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
    return (response, Data(text.utf8))
}

private func mockEmptyResponse(
    url: URL,
    status: Int,
    headers: [String: String] = [:]
) -> (HTTPURLResponse, Data) {
    let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
    return (response, Data())
}

// MARK: - Thread-Safe Counter & Value Box Helpers for Async Mock Tests

private final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) {
        self.value = value
    }

    func withLock<R>(_ body: (inout Value) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }

    var current: Value {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

// MARK: - Shared Spaces Comprehensive Test Suite

final class SharedSpacesTests: XCTestCase {

    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClarityPad-SharedSpacesTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
    }

    // MARK: - Fixture Loading Helper

    private func loadFixtureData(named name: String) throws -> Data {
        let bundle = Bundle(for: SharedSpacesTests.self)
        if let url = bundle.url(forResource: name, withExtension: "json") {
            return try Data(contentsOf: url)
        }
        if let url = bundle.url(forResource: name, withExtension: "json", subdirectory: "shared-spaces") {
            return try Data(contentsOf: url)
        }
        // Fallback to source tree alongside SharedSpacesTests.swift
        let sourceURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/shared-spaces/\(name).json")
        return try Data(contentsOf: sourceURL)
    }

    @MainActor
    private func makeMockStore(
        subDirectory: String = "workspace",
        token: String? = "gho_test_token_12345",
        account: GitHubAccountSession? = GitHubAccountSession(
            login: "Akifulutas",
            name: "Levent",
            avatarURL: "https://avatars.githubusercontent.com/u/1",
            scopes: ["repo"],
            isPublicOnly: false
        ),
        isFeatureActive: @escaping @Sendable () -> Bool = { true },
        defaults: UserDefaults? = nil,
        sleepRecorder: LockedBox<[UInt64]>? = nil,
        handler: @escaping MockSharedSpacesURLProtocol.Handler
    ) throws -> (store: LibraryStore, engine: SpaceSyncEngine, sessionID: String, rootURL: URL) {
        let root = tempRoot.appendingPathComponent(subDirectory, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let (urlSession, sessionID) = MockSharedSpacesURLProtocol.makeSession(handler: handler)
        let tokenStore = InMemorySpaceTokenStore(token: token, session: account)
        let sleepClosure: @Sendable (UInt64) async throws -> Void = { nanos in
            sleepRecorder?.withLock { $0.append(nanos) }
        }
        let auth = DeviceFlowAuth(
            clientID: SharedSpacesFeatureGate.githubClientID,
            session: urlSession,
            tokenStore: tokenStore,
            isFeatureActive: isFeatureActive,
            sleepHandler: sleepClosure
        )
        let client = GitHubClient(
            session: urlSession,
            tokenProvider: { tokenStore.loadToken() },
            featureGateCheck: isFeatureActive,
            sleep: sleepClosure
        )
        let baseCacheDir = root.appendingPathComponent(".claritypad/shared-base", isDirectory: true)
        let baseCache = SharedBaseCache(directoryURL: baseCacheDir)
        let diskManager = SpaceDiskManager(defaults: defaults ?? UserDefaults.standard)
        let engine = SpaceSyncEngine(
            auth: auth,
            client: client,
            baseCache: baseCache,
            diskManager: diskManager,
            forkRetrySleep: sleepClosure
        )
        let store = LibraryStore(rootURL: root, preloadActiveNote: true, spaceSyncEngine: engine)
        return (store, engine, sessionID, root)
    }

    // =========================================================================
    // MARK: - 1. Cross-Platform Parity Fixtures (100% of all 5 JSON files)
    // =========================================================================

    func testParityFixtureBlobSHA1Vectors() throws {
        struct BlobSHAFixture: Decodable {
            struct CaseItem: Decodable {
                let id: String
                let description: String
                let content: String
                let byteLength: Int
                let expectedSha: String
            }
            let schema: Int
            let algorithm: String
            let cases: [CaseItem]
        }

        let data = try loadFixtureData(named: "blob-sha")
        let fixture = try JSONDecoder().decode(BlobSHAFixture.self, from: data)
        XCTAssertEqual(fixture.schema, 1)
        XCTAssertEqual(fixture.algorithm, "git-blob-sha1")
        XCTAssertFalse(fixture.cases.isEmpty)

        for vector in fixture.cases {
            XCTAssertEqual(
                vector.content.utf8.count,
                vector.byteLength,
                "UTF-8 byteLength mismatch for fixture '\(vector.id)'"
            )
            let actual = GitBlobHash.sha1Hex(of: vector.content)
            XCTAssertEqual(
                actual,
                vector.expectedSha,
                "Git blob SHA-1 mismatch for '\(vector.id)' (\(vector.description))"
            )
            XCTAssertEqual(actual.count, 40)
            XCTAssertEqual(actual, actual.lowercased(), "SHA-1 hex must be lowercase")
        }
    }

    func testParityFixtureDiff3VectorsAndZeroConflictMarkers() throws {
        struct Diff3Fixture: Decodable {
            struct CaseItem: Decodable {
                let id: String
                let description: String
                let base: String
                let ours: String
                let theirs: String
                let expectedClean: Bool
                let expectedMerged: String?
            }
            let schema: Int
            let algorithm: String
            let cases: [CaseItem]
        }

        let data = try loadFixtureData(named: "diff3")
        let fixture = try JSONDecoder().decode(Diff3Fixture.self, from: data)
        XCTAssertEqual(fixture.schema, 1)
        XCTAssertEqual(fixture.algorithm, "line-diff3")
        XCTAssertGreaterThanOrEqual(fixture.cases.count, 13)

        for vector in fixture.cases {
            let result = Diff3.merge(base: vector.base, ours: vector.ours, theirs: vector.theirs)
            XCTAssertEqual(
                result.clean,
                vector.expectedClean,
                "diff3 clean mismatch for '\(vector.id)' (\(vector.description))"
            )
            XCTAssertEqual(
                result.merged,
                vector.expectedMerged,
                "diff3 merged output mismatch for '\(vector.id)' (\(vector.description))"
            )

            if result.clean {
                let merged = try XCTUnwrap(result.merged, "Clean merge must produce text for '\(vector.id)'")
                XCTAssertFalse(merged.contains("<<<<<<<"), "Clean merge must never emit conflict markers")
                XCTAssertFalse(merged.contains("======="), "Clean merge must never emit conflict markers")
                XCTAssertFalse(merged.contains(">>>>>>>"), "Clean merge must never emit conflict markers")
                XCTAssertEqual(result.conflictCount, 0)
            } else {
                XCTAssertNil(result.merged, "Conflict must return nil merged text (never conflict markers) for '\(vector.id)'")
                XCTAssertGreaterThan(result.conflictCount, 0)
            }
        }

        // Verify MyersDiff lossless line splitting (including CRLF grapheme clusters) & lineDiff visual helper
        let samples = ["", "single", "a\nb\n", "a\r\nb\r\n", "# Türkçe\n\nÄrzte 🩺\n"]
        for sample in samples {
            XCTAssertEqual(MyersDiff.splitLinesLossless(sample).joined(), sample)
        }
        XCTAssertEqual(MyersDiff.splitLinesLossless("a\r\nb\r\n"), ["a\r\n", "b\r\n"])
        let crlfDiff = MyersDiff.lineDiff(old: "a\r\nb\r\n", new: "a\r\nc\r\n")
        XCTAssertEqual(crlfDiff.map(\.kind), [.unchanged, .removed, .added])
        XCTAssertEqual(crlfDiff.map(\.text), ["a", "b", "c"])

        let visual = MyersDiff.lineDiff(old: "Line 1\nOld line\nLine 3\n", new: "Line 1\nNew line\nLine 3\n")
        XCTAssertEqual(visual.map(\.kind), [.unchanged, .removed, .added, .unchanged])
        XCTAssertEqual(visual[1].text, "Old line")
        XCTAssertEqual(visual[2].text, "New line")
    }

    func testParityFixtureTreeDiffPullPlannerVectors() throws {
        struct TreeDiffFixture: Decodable {
            struct CaseItem: Decodable {
                let id: String
                let description: String
                let localNotes: [LocalNoteSyncEntry]
                let remoteTree: [RemoteTreeEntry]
                let expectedActions: [TreeDiffAction]
            }
            let schema: Int
            let algorithm: String
            let maxFileBytes: Int
            let systemPaths: [String]
            let metadataPrefix: String
            let cases: [CaseItem]
        }

        let data = try loadFixtureData(named: "tree-diff")
        let fixture = try JSONDecoder().decode(TreeDiffFixture.self, from: data)
        XCTAssertEqual(fixture.schema, 1)
        XCTAssertEqual(fixture.maxFileBytes, SharedSpacesConstants.maxFileBytes)
        XCTAssertEqual(Set(fixture.systemPaths), SharedSpacesConstants.systemPaths)
        XCTAssertEqual(fixture.metadataPrefix, SharedSpacesConstants.metadataPrefix)
        XCTAssertFalse(fixture.cases.isEmpty)

        for vector in fixture.cases {
            let actual = TreeDiffPlanner.plan(
                localNotes: vector.localNotes,
                remoteTree: vector.remoteTree,
                maxFileBytes: fixture.maxFileBytes,
                systemPaths: Set(fixture.systemPaths),
                metadataPrefix: fixture.metadataPrefix
            )
            XCTAssertEqual(
                actual,
                vector.expectedActions,
                "TreeDiffPlanner mismatch for '\(vector.id)' (\(vector.description))"
            )
        }
    }

    func testParityFixtureFrontmatterSlugsAndPathsVectors() throws {
        struct FrontmatterAndPathsFixture: Decodable {
            struct FrontmatterCase: Decodable {
                let id: String
                let raw: String
                let expectedHasFrontmatter: Bool
                let expectedTitle: String?
                let expectedType: String?
                let expectedRawType: String?
                let expectedStatus: String?
                let expectedSuggestionFor: String?
                let expectedSuggestionMessage: String?
                let expectedUnknownKeys: [String]
                let expectedBodyStartsWith: String
                let expectedSummary: String
            }
            struct RepoSlugCase: Decodable {
                let input: String
                let existing: [String]
                let expected: String
            }
            struct NoteFilenameCase: Decodable {
                let input: String
                let expected: String
            }
            struct PathValidationCase: Decodable {
                let path: String
                let expectedValidNote: Bool
                let expectedDir: String?
                let expectedBasename: String?
            }

            let schema: Int
            let validNoteTypes: [String]
            let validStatuses: [String]
            let frontmatterCases: [FrontmatterCase]
            let repoSlugCases: [RepoSlugCase]
            let noteFilenameCases: [NoteFilenameCase]
            let pathValidationCases: [PathValidationCase]
        }

        let data = try loadFixtureData(named: "frontmatter-and-paths")
        let fixture = try JSONDecoder().decode(FrontmatterAndPathsFixture.self, from: data)
        XCTAssertEqual(fixture.schema, 1)
        XCTAssertEqual(SpaceNoteType.allCases.map(\.rawValue), fixture.validNoteTypes)
        XCTAssertEqual(SpaceNoteStatus.allCases.map(\.rawValue), fixture.validStatuses)

        // 1. Frontmatter cases + byte-for-byte unknown key preservation
        for c in fixture.frontmatterCases {
            let parsed = SpaceFrontmatterDocument.parse(c.raw)
            XCTAssertEqual(parsed.hasFrontmatter, c.expectedHasFrontmatter, "hasFrontmatter mismatch for \(c.id)")
            XCTAssertEqual(parsed.title, c.expectedTitle, "title mismatch for \(c.id)")
            XCTAssertEqual(parsed.type?.rawValue, c.expectedType, "type mismatch for \(c.id)")
            if let expectedRawType = c.expectedRawType {
                XCTAssertEqual(parsed.rawType, expectedRawType, "rawType mismatch for \(c.id)")
            }
            XCTAssertEqual(parsed.status?.rawValue, c.expectedStatus, "status mismatch for \(c.id)")
            if let expectedFor = c.expectedSuggestionFor {
                XCTAssertEqual(parsed.suggestionFor, expectedFor, "suggestion_for mismatch for \(c.id)")
            }
            if let expectedMsg = c.expectedSuggestionMessage {
                XCTAssertEqual(parsed.suggestionMessage, expectedMsg, "suggestion_message mismatch for \(c.id)")
            }
            XCTAssertEqual(parsed.unknownKeys, c.expectedUnknownKeys, "unknownKeys mismatch for \(c.id)")
            XCTAssertTrue(
                parsed.body.hasPrefix(c.expectedBodyStartsWith),
                "body prefix mismatch for \(c.id): got '\(parsed.body.prefix(40))'"
            )
            XCTAssertEqual(parsed.summary, c.expectedSummary, "summary mismatch for \(c.id)")

            // Lossless round-trip must preserve raw bytes identically
            XCTAssertEqual(
                parsed.serializeLossless(),
                c.raw,
                "Lossless serialization altered bytes for '\(c.id)'"
            )
        }

        // Verify updating frontmatter preserves unknown keys byte-for-byte AND blocks CRLF YAML key injection
        let standardCase = try XCTUnwrap(fixture.frontmatterCases.first(where: { $0.id == "standard_with_unknown_keys" }))
        let updated = SpaceFrontmatterDocument.updating(
            standardCase.raw,
            fields: [
                ("status", "needs-review"),
                ("suggestion_message", "Line 1\r\nstatus: reviewed"),
            ]
        )
        XCTAssertTrue(updated.contains("custom_department: Cardiology\n"), "Unknown key custom_department must survive byte-for-byte")
        XCTAssertTrue(updated.contains("semester_code: WS2026\n"), "Unknown key semester_code must survive byte-for-byte")
        XCTAssertTrue(updated.contains("status: needs-review\n"))
        XCTAssertFalse(updated.unicodeScalars.contains("\r"), "Injected CR scalar must be sanitized in frontmatter values")
        let reparsed = SpaceFrontmatterDocument.parse(updated)
        XCTAssertEqual(reparsed.status, .needsReview, "CRLF value must never inject or override YAML keys")
        XCTAssertEqual(reparsed.unknownKeys, ["custom_department", "semester_code"])
        XCTAssertEqual(reparsed.suggestionMessage, "Line 1 status: reviewed")

        // 2. Repo slugging (D11)
        for c in fixture.repoSlugCases {
            XCTAssertEqual(
                SpacePathValidator.slugifyRepoName(c.input, existing: c.existing),
                c.expected,
                "Repo slug mismatch for '\(c.input)' with existing \(c.existing)"
            )
        }

        // 3. Note filename slugging
        for c in fixture.noteFilenameCases {
            XCTAssertEqual(
                SpacePathValidator.slugifyNoteFilename(c.input),
                c.expected,
                "Note filename slug mismatch for '\(c.input)'"
            )
        }

        // 4. Path validation
        for c in fixture.pathValidationCases {
            let result = SpacePathValidator.validateNotePath(c.path)
            XCTAssertEqual(result.isValid, c.expectedValidNote, "Path validity mismatch for '\(c.path)'")
            XCTAssertEqual(result.directory, c.expectedDir, "Path directory mismatch for '\(c.path)'")
            XCTAssertEqual(result.basename, c.expectedBasename, "Path basename mismatch for '\(c.path)'")
        }
    }

    func testParityFixtureRolesAndCapabilitiesVectors() throws {
        struct RolesFixture: Decodable {
            struct CaseItem: Decodable {
                let id: String
                let signedIn: Bool
                let repo: SharedSpaceRepoInfo?
                let hasPendingInvitation: Bool
                let expectedRole: SharedSpaceRole
                let expectedCapabilities: SharedSpaceCapabilities
            }
            let schema: Int
            let algorithm: String
            let cases: [CaseItem]
        }

        let data = try loadFixtureData(named: "roles")
        let fixture = try JSONDecoder().decode(RolesFixture.self, from: data)
        XCTAssertEqual(fixture.schema, 1)
        XCTAssertEqual(fixture.algorithm, "github-role-derivation")
        XCTAssertEqual(fixture.cases.count, 9)

        for c in fixture.cases {
            let derived = SharedSpaceRole.deriveRoleAndCapabilities(
                signedIn: c.signedIn,
                repo: c.repo,
                hasPendingInvitation: c.hasPendingInvitation
            )
            XCTAssertEqual(derived.role, c.expectedRole, "Role mismatch for '\(c.id)'")
            XCTAssertEqual(derived.capabilities, c.expectedCapabilities, "Capabilities mismatch for '\(c.id)'")
        }

        // Also verify convenience derive(fromPermissions:isAuthenticated:isPublic:hasPendingInvitation:)
        XCTAssertEqual(
            SharedSpaceRole.derive(fromPermissions: nil, isAuthenticated: false, isPublic: true),
            .reader
        )
        XCTAssertEqual(
            SharedSpaceRole.derive(
                fromPermissions: SharedSpacePermissions(admin: false, maintain: false, push: false, pull: true),
                isAuthenticated: true,
                isPublic: true
            ),
            .contributor
        )
        XCTAssertEqual(
            SharedSpaceRole.derive(
                fromPermissions: SharedSpacePermissions(admin: false, maintain: false, push: true, pull: true),
                isAuthenticated: true,
                isPublic: false
            ),
            .editor
        )
        XCTAssertEqual(
            SharedSpaceRole.derive(
                fromPermissions: SharedSpacePermissions(admin: true, maintain: true, push: true, pull: true),
                isAuthenticated: true,
                isPublic: false
            ),
            .owner
        )
    }

    // =========================================================================
    // MARK: - 2. Backward Compatibility, Feature Gate & Isolation Identifiers
    // =========================================================================

    @MainActor
    func testLegacyWorkspaceJSONDecodesCleanlyWithZeroSharedFieldsAndZeroDataLoss() throws {
        let workspaceRoot = tempRoot.appendingPathComponent("legacy-workspace", isDirectory: true)
        let metaDir = workspaceRoot.appendingPathComponent(".claritypad", isDirectory: true)
        let notesDir = workspaceRoot.appendingPathComponent("Physiology", isDirectory: true)
        try FileManager.default.createDirectory(at: metaDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: notesDir, withIntermediateDirectories: true)

        let noteBody = "# Cardiac Cycle\n\n$$CO = HR \\times SV$$\n\nPreload increases stroke volume.\n"
        let noteURL = notesDir.appendingPathComponent("Cardiac Cycle.md")
        try noteBody.write(to: noteURL, atomically: true, encoding: .utf8)

        // Legacy workspace.json: ZERO `sharedSpace` on folders, ZERO `remote` on notes!
        let legacyJSON = """
        {
          "version": 1,
          "activeFolderId": "fld_legacy_1",
          "activeNoteId": "nte_legacy_1",
          "ui": {
            "sidebarOpen": true,
            "sidebarMode": "allOpen",
            "sidebarView": "folder",
            "editorLayout": "reader",
            "strictMarkdownMode": false,
            "syncScrollEnabled": true,
            "mathAlignMode": "center"
          },
          "folders": [
            {
              "id": "fld_legacy_1",
              "name": "Physiology",
              "directoryName": "Physiology",
              "order": 0,
              "createdAt": 1764620000000,
              "updatedAt": 1764620000000
            }
          ],
          "notes": [
            {
              "id": "nte_legacy_1",
              "folderId": "fld_legacy_1",
              "relativePath": "Physiology/Cardiac Cycle.md",
              "title": "Cardiac Cycle",
              "titleManual": true,
              "kind": "markdown-file",
              "sourceFileName": "Cardiac Cycle.md",
              "order": 0,
              "createdAt": 1764620000000,
              "updatedAt": 1764620000000,
              "byteSize": \(noteBody.utf8.count),
              "contentHash": "\(NoteTextUtilities.contentHash(noteBody))",
              "snippet": "Preload increases stroke volume.",
              "searchText": "cardiac cycle preload increases stroke volume",
              "needsSaveLocation": false
            }
          ]
        }
        """
        try Data(legacyJSON.utf8).write(to: metaDir.appendingPathComponent("workspace.json"))

        // 1. Direct Codable decoding check
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        let decodedIndex = try decoder.decode(LibraryWorkspaceIndex.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decodedIndex.folders.count, 1)
        XCTAssertNil(decodedIndex.folders[0].sharedSpace)
        XCTAssertFalse(decodedIndex.folders[0].isSharedSpace)
        XCTAssertEqual(decodedIndex.notes.count, 1)
        XCTAssertNil(decodedIndex.notes[0].remote)
        XCTAssertFalse(decodedIndex.notes[0].isSharedNote)

        // 2. Full LibraryStore bootstrap check
        let store = LibraryStore(rootURL: workspaceRoot)
        defer { store.flushPendingSaves() }
        XCTAssertEqual(store.index.folders.count, 1)
        XCTAssertEqual(store.index.folders[0].id, "fld_legacy_1")
        XCTAssertEqual(store.index.folders[0].name, "Physiology")
        XCTAssertNil(store.index.folders[0].sharedSpace)
        XCTAssertFalse(store.hasSharedSpaces)
        XCTAssertEqual(store.localFolders.count, 1)
        XCTAssertTrue(store.sharedFolders.isEmpty)

        XCTAssertEqual(store.index.notes.count, 1)
        XCTAssertEqual(store.index.notes[0].id, "nte_legacy_1")
        XCTAssertNil(store.index.notes[0].remote)
        XCTAssertEqual(store.activeContent, noteBody)

        // 3. Round-trip persistence check
        store.flushPendingSaves()
        let reloaded = LibraryStore(rootURL: workspaceRoot)
        XCTAssertEqual(reloaded.index.folders.count, 1)
        XCTAssertEqual(reloaded.index.notes.count, 1)
        XCTAssertEqual(reloaded.contentForNote(id: "nte_legacy_1"), noteBody)
    }

    @MainActor
    func testFeatureGateEnabledAndMakesZeroNetworkCallsWhenDisabledEmptyClientOrSignedOutBoot() async throws {
        // Post-flip_gate_approved: Shared Spaces feature gate is enabled by default
        XCTAssertTrue(SharedSpacesFeatureGate.enabled)

        let tempDefaults = try TemporaryDefaults("FeatureGate")
        defer { tempDefaults.remove() }
        XCTAssertTrue(SharedSpacesFeatureGate.isActive(defaults: tempDefaults.defaults))

        // 1. Explicit disabled gate closure MUST throw .featureDisabled with ZERO network calls
        let (_, disabledEngine, disabledSessionID, _) = try makeMockStore(
            subDirectory: "gate-disabled",
            token: "gho_should_never_be_sent",
            isFeatureActive: { false },
            handler: { req in
                XCTFail("Network request leaked while SharedSpacesFeatureGate is disabled: \(req.method) \(req.url)")
                return mockEmptyResponse(url: req.url, status: 500)
            }
        )
        defer { MockSharedSpacesURLProtocol.unregister(disabledSessionID) }

        do {
            _ = try await disabledEngine.auth.requestDeviceCode(publicOnly: false)
            XCTFail("Expected SharedSpaceError.featureDisabled")
        } catch let error as SharedSpaceError {
            XCTAssertEqual(error, .featureDisabled)
        }

        do {
            _ = try await disabledEngine.auth.pollAccessTokenOnce(deviceCode: "dev-123")
            XCTFail("Expected SharedSpaceError.featureDisabled")
        } catch let error as SharedSpaceError {
            XCTAssertEqual(error, .featureDisabled)
        }

        do {
            _ = try await disabledEngine.client.fetchAuthenticatedUser()
            XCTFail("Expected SharedSpaceError.featureDisabled")
        } catch let error as SharedSpaceError {
            XCTAssertEqual(error, .featureDisabled)
        }

        do {
            _ = try await disabledEngine.client.fetchRepository(owner: "Akifulutas", repo: "physiology-1")
            XCTFail("Expected SharedSpaceError.featureDisabled")
        } catch let error as SharedSpaceError {
            XCTAssertEqual(error, .featureDisabled)
        }

        do {
            _ = try await disabledEngine.client.commitFiles(
                owner: "Akifulutas",
                repo: "physiology-1",
                branch: "main",
                parentCommitSha: "aaa",
                baseTreeSha: "bbb",
                changes: ["note.md": "hello"],
                deletions: [],
                message: "Update note"
            )
            XCTFail("Expected SharedSpaceError.featureDisabled")
        } catch let error as SharedSpaceError {
            XCTAssertEqual(error, .featureDisabled)
        }

        XCTAssertEqual(
            MockSharedSpacesURLProtocol.recordedRequests(for: disabledSessionID).count,
            0,
            "Zero network requests are permitted when SharedSpacesFeatureGate is disabled"
        )

        // 2. Empty clientID MUST fail cleanly with .notConfigured and ZERO network calls
        let (emptyClientSession, emptyClientSessionID) = MockSharedSpacesURLProtocol.makeSession { req in
            XCTFail("Network request leaked with empty GITHUB_CLIENT_ID: \(req.method) \(req.url)")
            return mockEmptyResponse(url: req.url, status: 500)
        }
        defer { MockSharedSpacesURLProtocol.unregister(emptyClientSessionID) }
        let unconfiguredAuth = DeviceFlowAuth(
            clientID: "",
            session: emptyClientSession,
            tokenStore: InMemorySpaceTokenStore(),
            isFeatureActive: { true }
        )
        do {
            _ = try await unconfiguredAuth.requestDeviceCode(publicOnly: false)
            XCTFail("Expected SharedSpaceError.notConfigured")
        } catch let error as SharedSpaceError {
            XCTAssertEqual(error, .notConfigured)
        }
        XCTAssertEqual(MockSharedSpacesURLProtocol.recordedRequests(for: emptyClientSessionID).count, 0)

        // 3. Enabled gate on fresh signed-out boot + local-only workspace MUST make ZERO network calls (zero telemetry)
        let (signedOutStore, _, bootSessionID, _) = try makeMockStore(
            subDirectory: "gate-enabled-signedout-boot",
            token: nil,
            account: nil,
            isFeatureActive: { true },
            handler: { req in
                XCTFail("Unexpected telemetry/network request on fresh signed-out boot: \(req.method) \(req.url)")
                return mockEmptyResponse(url: req.url, status: 500)
            }
        )
        defer { MockSharedSpacesURLProtocol.unregister(bootSessionID) }

        XCTAssertTrue(signedOutStore.isEmptyWorkspace)
        XCTAssertFalse(signedOutStore.isSignedInToGitHub)
        await signedOutStore.refreshGitHubAccountIfSignedIn()
        await signedOutStore.syncAllSharedSpaces()
        signedOutStore.flushSharedSpacesOnBackground()
        XCTAssertFalse(signedOutStore.handleIncomingURL(URL(string: "claritypad://unknown/path")!))
        let localFolder = signedOutStore.createFolder(name: "Local Notes")
        _ = signedOutStore.createNote(in: localFolder.id, content: "# Private Local Note\nZero network.")
        signedOutStore.flushPendingSaves()

        XCTAssertEqual(
            MockSharedSpacesURLProtocol.recordedRequests(for: bootSessionID).count,
            0,
            "Fresh signed-out boot and local-only notes MUST make zero network requests even with SharedSpacesFeatureGate enabled"
        )
    }

    func testIsolationIdentifiersAndURLSchemeParser() throws {
        // Constants contract
        XCTAssertEqual(SharedSpacesFeatureGate.githubClientID, "Ov23li6YBCBkquBUgdR1")
        XCTAssertEqual(SharedSpacesConstants.keychainService, "pl.falami.studio.ClarityPad.github-oauth")
        XCTAssertEqual(SharedSpacesConstants.githubAPIVersion, "2022-11-28")
        XCTAssertEqual(SharedSpacesConstants.repoTopic, "claritypad-space")
        XCTAssertEqual(SharedSpacesConstants.maxFileBytes, 1_048_576)

        // Verify Info.plist & QuickLook Info.plist & project.pbxproj isolation identifiers
        let projectDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // ClarityPadTests
            .deletingLastPathComponent() // ClarityPad (project root)

        let appPlistURL = projectDir.appendingPathComponent("ClarityPad/Info.plist")
        let appPlistData = try Data(contentsOf: appPlistURL)
        let appPlist = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: appPlistData, format: nil) as? [String: Any]
        )
        XCTAssertEqual(appPlist["CFBundleName"] as? String, "ClarityPad")
        XCTAssertEqual(appPlist["CFBundleDisplayName"] as? String, "ClarityPad")
        let urlTypes = try XCTUnwrap(appPlist["CFBundleURLTypes"] as? [[String: Any]])
        let allSchemes = urlTypes.flatMap { ($0["CFBundleURLSchemes"] as? [String]) ?? [] }
        XCTAssertTrue(allSchemes.contains("claritypad"), "Info.plist must register claritypad:// scheme")
        XCTAssertFalse(allSchemes.contains("claritypad" + "2"), "Info.plist must register only claritypad:// scheme")

        let qlPlistURL = projectDir.appendingPathComponent("ClarityPadQuickLook/Info.plist")
        let qlPlistData = try Data(contentsOf: qlPlistURL)
        let qlPlist = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: qlPlistData, format: nil) as? [String: Any]
        )
        XCTAssertEqual(qlPlist["CFBundleDisplayName"] as? String, "ClarityPad Quick Look")

        let pbxprojURL = projectDir.appendingPathComponent("ClarityPad.xcodeproj/project.pbxproj")
        let pbxprojText = try String(contentsOf: pbxprojURL, encoding: .utf8)
        XCTAssertTrue(pbxprojText.contains("PRODUCT_BUNDLE_IDENTIFIER = pl.falami.studio.ClarityPad;"))
        XCTAssertTrue(pbxprojText.contains("PRODUCT_BUNDLE_IDENTIFIER = pl.falami.studio.ClarityPad.QuickLookExtension;"))
        XCTAssertTrue(pbxprojText.contains("PRODUCT_MODULE_NAME = ClarityPad;"))

        // URL scheme & shorthand parser
        let mac1 = SpaceJoinTarget.parse("claritypad://space/gh/Akifulutas/physiology-1")
        XCTAssertEqual(mac1, SpaceJoinTarget(provider: "github", owner: "Akifulutas", repo: "physiology-1", notePath: nil))

        let mac2 = SpaceJoinTarget.parse("claritypad://space/gh/Akifulutas/physiology-1?note=topics%2Fcardiac-cycle.md")
        XCTAssertEqual(mac2, SpaceJoinTarget(provider: "github", owner: "Akifulutas", repo: "physiology-1", notePath: "topics/cardiac-cycle.md"))

        let webFull = SpaceJoinTarget.parse("https://akifulutas.github.io/claritypad/#space=gh:Akifulutas/physiology-1")
        XCTAssertEqual(webFull, SpaceJoinTarget(provider: "github", owner: "Akifulutas", repo: "physiology-1", notePath: nil))

        let webWithNote = SpaceJoinTarget.parse("https://akifulutas.github.io/claritypad/#space=gh:Akifulutas/physiology-1/sources/final-2023.md")
        XCTAssertEqual(webWithNote, SpaceJoinTarget(provider: "github", owner: "Akifulutas", repo: "physiology-1", notePath: "sources/final-2023.md"))

        let bareHash = SpaceJoinTarget.parse("#space=gh:Akifulutas/physiology-1")
        XCTAssertEqual(bareHash, SpaceJoinTarget(provider: "github", owner: "Akifulutas", repo: "physiology-1", notePath: nil))

        let bareHashNote = SpaceJoinTarget.parse("#space=gh:Akifulutas/physiology-1/topics/cardiac-cycle.md")
        XCTAssertEqual(bareHashNote, SpaceJoinTarget(provider: "github", owner: "Akifulutas", repo: "physiology-1", notePath: "topics/cardiac-cycle.md"))

        let shorthand = SpaceJoinTarget.parse("Akifulutas/physiology-1")
        XCTAssertEqual(shorthand, SpaceJoinTarget(provider: "github", owner: "Akifulutas", repo: "physiology-1", notePath: nil))

        let ghShorthand = SpaceJoinTarget.parse("gh:Akifulutas/physiology-1")
        XCTAssertEqual(ghShorthand, SpaceJoinTarget(provider: "github", owner: "Akifulutas", repo: "physiology-1", notePath: nil))

        let githubURL = SpaceJoinTarget.parse("https://github.com/Akifulutas/physiology-1.git")
        XCTAssertEqual(githubURL, SpaceJoinTarget(provider: "github", owner: "Akifulutas", repo: "physiology-1", notePath: nil))

        // Path traversal note query must be stripped safely
        let traversalNote = SpaceJoinTarget.parse("claritypad://space/gh/Akifulutas/physiology-1?note=../secret.md")
        XCTAssertEqual(traversalNote?.owner, "Akifulutas")
        XCTAssertEqual(traversalNote?.repo, "physiology-1")
        XCTAssertNil(traversalNote?.notePath)

        // Invalid targets must return nil
        XCTAssertNil(SpaceJoinTarget.parse(""))
        XCTAssertNil(SpaceJoinTarget.parse("   "))
        XCTAssertNil(SpaceJoinTarget.parse("single-segment-only"))
        XCTAssertNil(SpaceJoinTarget.parse("../escape/repo"))
    }

    // =========================================================================
    // MARK: - 3. Phase 2 URLProtocol Integration Tests
    // =========================================================================

    func testDeviceFlowPollingPendingSlowDownAuthorizedAndErrors() async throws {
        let pollCounter = LockedBox(0)
        let sleepRecorder = LockedBox<[UInt64]>([])
        let (urlSession, sessionID) = MockSharedSpacesURLProtocol.makeSession { req in
            switch req.url.path {
            case "/login/device/code":
                return mockJSONResponse(url: req.url, json: [
                    "device_code": "dev_code_abc",
                    "user_code": "ABCD-1234",
                    "verification_uri": "https://github.com/login/device",
                    "expires_in": 900,
                    "interval": 2,
                ])
            case "/login/oauth/access_token":
                let n = pollCounter.withLock { c -> Int in
                    c += 1
                    return c
                }
                if n == 1 {
                    return mockJSONResponse(url: req.url, json: ["error": "authorization_pending"])
                } else if n == 2 {
                    return mockJSONResponse(url: req.url, json: ["error": "slow_down", "interval": 7])
                } else {
                    return mockJSONResponse(url: req.url, json: [
                        "access_token": "gho_device_flow_token_xyz",
                        "token_type": "bearer",
                        "scope": "repo",
                    ])
                }
            default:
                return mockEmptyResponse(url: req.url, status: 404)
            }
        }
        defer { MockSharedSpacesURLProtocol.unregister(sessionID) }

        let tokenStore = InMemorySpaceTokenStore()
        let auth = DeviceFlowAuth(
            clientID: SharedSpacesFeatureGate.githubClientID,
            session: urlSession,
            tokenStore: tokenStore,
            isFeatureActive: { true },
            sleepHandler: { nanos in sleepRecorder.withLock { $0.append(nanos) } }
        )

        let challenge = try await auth.requestDeviceCode(publicOnly: false)
        XCTAssertEqual(challenge.userCode, "ABCD-1234")
        XCTAssertEqual(challenge.verificationURI, "https://github.com/login/device")
        XCTAssertEqual(challenge.interval, 2)

        let (token, scopes) = try await auth.pollForAccessToken(challenge: challenge, publicOnly: false)
        XCTAssertEqual(token, "gho_device_flow_token_xyz")
        XCTAssertEqual(scopes, ["repo"])
        XCTAssertEqual(auth.currentToken(), "gho_device_flow_token_xyz")
        XCTAssertTrue(auth.isSignedIn)

        // Verify sleep respected initial interval (2s) then increased after slow_down (7s)
        XCTAssertEqual(sleepRecorder.current, [2_000_000_000, 2_000_000_000, 7_000_000_000])

        // Verify NO client_secret was sent, and exact public client_id + scope were transmitted
        let requests = MockSharedSpacesURLProtocol.recordedRequests(for: sessionID)
        XCTAssertEqual(requests.count, 4)
        XCTAssertTrue(requests[0].bodyString.contains("client_id=\(SharedSpacesFeatureGate.githubClientID)"))
        XCTAssertTrue(requests[0].bodyString.contains("scope=repo"))
        XCTAssertFalse(requests[0].bodyString.contains("client_secret"))
        XCTAssertTrue(requests[1].bodyString.contains("device_code=dev_code_abc"))
        XCTAssertTrue(requests[1].bodyString.contains("grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Adevice_code"))
        XCTAssertFalse(requests[1].bodyString.contains("client_secret"))

        // Public-only scope check
        _ = try await auth.requestDeviceCode(publicOnly: true)
        let publicReq = try XCTUnwrap(MockSharedSpacesURLProtocol.recordedRequests(for: sessionID).last)
        XCTAssertTrue(publicReq.bodyString.contains("scope=public_repo"))

        // Sign out clears local token + session
        auth.signOut()
        XCTAssertNil(auth.currentToken())
        XCTAssertFalse(auth.isSignedIn)

        // Verify access_denied & expired_token errors
        let (errSession, errID) = MockSharedSpacesURLProtocol.makeSession { req in
            if req.bodyString.contains("denied_code") {
                return mockJSONResponse(url: req.url, json: ["error": "access_denied"])
            }
            return mockJSONResponse(url: req.url, json: ["error": "expired_token"])
        }
        defer { MockSharedSpacesURLProtocol.unregister(errID) }
        let errAuth = DeviceFlowAuth(session: errSession, tokenStore: InMemorySpaceTokenStore(), isFeatureActive: { true })
        do {
            _ = try await errAuth.pollAccessTokenOnce(deviceCode: "denied_code")
            XCTFail("Expected deviceFlowDenied")
        } catch let err as SharedSpaceError {
            XCTAssertEqual(err, .deviceFlowDenied)
        }
        do {
            _ = try await errAuth.pollAccessTokenOnce(deviceCode: "expired_code")
            XCTFail("Expected deviceFlowExpired")
        } catch let err as SharedSpaceError {
            XCTAssertEqual(err, .deviceFlowExpired)
        }
    }

    @MainActor
    func testShareFolderRepoCreationCollisionTopicAndAtomicThreeRequestCommit() async throws {
        let createAttempt = LockedBox(0)
        let (store, _, sessionID, _) = try makeMockStore(subDirectory: "create-space") { req in
            // Every API call MUST send X-GitHub-Api-Version: 2022-11-28
            XCTAssertEqual(req.header("X-GitHub-Api-Version"), "2022-11-28")

            switch (req.method, req.url.path) {
            case ("POST", "/user/repos"):
                let n = createAttempt.withLock { c -> Int in c += 1; return c }
                let body = req.jsonObject() ?? [:]
                XCTAssertEqual(body["auto_init"] as? Bool, true)
                XCTAssertEqual(body["private"] as? Bool, true)
                if n == 1 {
                    XCTAssertEqual(body["name"] as? String, "physiology-1")
                    return mockJSONResponse(url: req.url, status: 422, json: [
                        "message": "Repository creation failed.",
                        "errors": [["message": "name already exists on this account"]],
                    ])
                } else {
                    XCTAssertEqual(body["name"] as? String, "physiology-1-2")
                    return mockJSONResponse(url: req.url, status: 201, json: [
                        "id": 1001,
                        "name": "physiology-1-2",
                        "full_name": "Akifulutas/physiology-1-2",
                        "owner": ["login": "Akifulutas"],
                        "private": true,
                        "default_branch": "main",
                        "description": "ClarityPad Shared Space: Physiology 1",
                        "permissions": ["admin": true, "maintain": true, "push": true, "pull": true],
                    ])
                }

            case ("PUT", "/repos/Akifulutas/physiology-1-2/topics"):
                let names = (req.jsonObject()?["names"] as? [String]) ?? []
                XCTAssertEqual(names, ["claritypad-space"])
                return mockJSONResponse(url: req.url, json: ["names": names])

            case ("GET", "/repos/Akifulutas/physiology-1-2/git/ref/heads/main"):
                return mockJSONResponse(url: req.url, json: ["object": ["sha": "init_commit_sha_000"]])

            case ("GET", "/repos/Akifulutas/physiology-1-2/git/commits/init_commit_sha_000"):
                return mockJSONResponse(url: req.url, json: [
                    "sha": "init_commit_sha_000",
                    "message": "Initial commit",
                    "tree": ["sha": "init_tree_sha_000"],
                ])

            case ("POST", "/repos/Akifulutas/physiology-1-2/git/trees"):
                return mockJSONResponse(url: req.url, status: 201, json: ["sha": "new_tree_sha_111"])

            case ("POST", "/repos/Akifulutas/physiology-1-2/git/commits"):
                return mockJSONResponse(url: req.url, status: 201, json: ["sha": "new_commit_sha_111"])

            case ("PATCH", "/repos/Akifulutas/physiology-1-2/git/refs/heads/main"):
                return mockJSONResponse(url: req.url, json: ["object": ["sha": "new_commit_sha_111"]])

            default:
                XCTFail("Unexpected request: \(req.method) \(req.url)")
                return mockEmptyResponse(url: req.url, status: 404)
            }
        }
        defer { MockSharedSpacesURLProtocol.unregister(sessionID) }

        let folder = store.createFolder(name: "Physiology 1")
        let n1 = store.createNote(in: folder.id, content: "# Cardiac Cycle\n\nStroke volume depends on preload.")
        let n2 = store.createNote(in: folder.id, content: "# Renal Filtration\n\nGFR is regulated by arterioles.")

        let sharedFolder = try await store.shareFolderAsSpace(
            folderId: folder.id,
            spaceName: "Physiology 1",
            visibility: .private,
            language: .english
        )

        XCTAssertTrue(sharedFolder.isSharedSpace)
        XCTAssertEqual(sharedFolder.sharedSpace?.owner, "Akifulutas")
        XCTAssertEqual(sharedFolder.sharedSpace?.repo, "physiology-1-2")
        XCTAssertEqual(sharedFolder.sharedSpace?.role, .owner)
        XCTAssertEqual(sharedFolder.sharedSpace?.visibility, .private)
        XCTAssertEqual(sharedFolder.sharedSpace?.lastSyncedCommitSha, "new_commit_sha_111")
        XCTAssertEqual(sharedFolder.sharedSpace?.status, .synced)

        // Verify atomic 3-request write payload
        let requests = MockSharedSpacesURLProtocol.recordedRequests(for: sessionID)
        let treeReq = try XCTUnwrap(requests.first(where: { $0.method == "POST" && $0.url.path.hasSuffix("/git/trees") }))
        let commitReq = try XCTUnwrap(requests.first(where: { $0.method == "POST" && $0.url.path.hasSuffix("/git/commits") }))
        let refReq = try XCTUnwrap(requests.first(where: { $0.method == "PATCH" && $0.url.path.hasSuffix("/git/refs/heads/main") }))

        let treeBody = try XCTUnwrap(treeReq.jsonObject())
        XCTAssertEqual(treeBody["base_tree"] as? String, "init_tree_sha_000")
        let items = try XCTUnwrap(treeBody["tree"] as? [[String: Any]])
        let paths = Set(items.compactMap { $0["path"] as? String })
        XCTAssertTrue(paths.contains("README.md"))
        XCTAssertTrue(paths.contains("AGENTS.md"))
        XCTAssertTrue(paths.contains("INDEX.md"))
        XCTAssertTrue(paths.contains(".claritypad/space.json"))
        XCTAssertTrue(paths.contains(".claritypad/prompts/convert-source-to-md.md"))
        XCTAssertTrue(paths.contains(".claritypad/prompts/contribute.md"))
        XCTAssertTrue(paths.contains(".claritypad/prompts/merge-into-main.md"))
        XCTAssertTrue(paths.contains(".claritypad/prompts/lint-space.md"))
        XCTAssertTrue(paths.contains("cardiac-cycle.md"))
        XCTAssertTrue(paths.contains("renal-filtration.md"))
        // Every entry uses inline content (zero separate POST /git/blobs calls!)
        XCTAssertTrue(items.allSatisfy { ($0["content"] as? String) != nil })
        XCTAssertFalse(requests.contains(where: { $0.url.path.contains("/git/blobs") }))

        let commitBody = try XCTUnwrap(commitReq.jsonObject())
        XCTAssertEqual(commitBody["message"] as? String, "Create space Physiology 1")
        XCTAssertEqual(commitBody["tree"] as? String, "new_tree_sha_111")
        XCTAssertEqual(commitBody["parents"] as? [String], ["init_commit_sha_000"])

        let refBody = try XCTUnwrap(refReq.jsonObject())
        XCTAssertEqual(refBody["sha"] as? String, "new_commit_sha_111")
        XCTAssertEqual(refBody["force"] as? Bool, false)

        // Notes have remote SHAs persisted and base cache populated
        let updatedN1 = try XCTUnwrap(store.index.notes.first(where: { $0.id == n1.id }))
        let updatedN2 = try XCTUnwrap(store.index.notes.first(where: { $0.id == n2.id }))
        XCTAssertEqual(updatedN1.remote?.path, "cardiac-cycle.md")
        XCTAssertEqual(updatedN1.remote?.baseBlobSha, GitBlobHash.sha1Hex(of: "# Cardiac Cycle\n\nStroke volume depends on preload."))
        XCTAssertEqual(updatedN2.remote?.path, "renal-filtration.md")
    }

    func testAtomicCommitDeletionUsesNullShaAndForceFalse() async throws {
        let (urlSession, sessionID) = MockSharedSpacesURLProtocol.makeSession { req in
            XCTAssertEqual(req.header("X-GitHub-Api-Version"), "2022-11-28")
            if req.method == "POST" && req.url.path.hasSuffix("/git/trees") {
                return mockJSONResponse(url: req.url, status: 201, json: ["sha": "tree_after_del"])
            }
            if req.method == "POST" && req.url.path.hasSuffix("/git/commits") {
                return mockJSONResponse(url: req.url, status: 201, json: ["sha": "commit_after_del"])
            }
            if req.method == "PATCH" && req.url.path.hasSuffix("/git/refs/heads/main") {
                return mockJSONResponse(url: req.url, json: ["object": ["sha": "commit_after_del"]])
            }
            return mockEmptyResponse(url: req.url, status: 404)
        }
        defer { MockSharedSpacesURLProtocol.unregister(sessionID) }

        let client = GitHubClient(session: urlSession, tokenProvider: { "tok" }, featureGateCheck: { true })
        let newSha = try await client.commitFiles(
            owner: "Akifulutas",
            repo: "phys",
            branch: "main",
            parentCommitSha: "parent_1",
            baseTreeSha: "tree_1",
            changes: ["kept.md": "# Kept\n"],
            deletions: ["removed.md"],
            message: SpaceSyncEngine.autoCommitMessage(for: .update(titles: ["Kept", "Removed"]))
        )
        XCTAssertEqual(newSha, "commit_after_del")

        let requests = MockSharedSpacesURLProtocol.recordedRequests(for: sessionID)
        XCTAssertEqual(requests.count, 3, "Atomic write MUST use exactly 3 Git Data API requests")

        let treeItems = try XCTUnwrap(requests[0].jsonObject()?["tree"] as? [[String: Any]])
        let delEntry = try XCTUnwrap(treeItems.first(where: { ($0["path"] as? String) == "removed.md" }))
        XCTAssertTrue(delEntry["sha"] is NSNull, "Deleted path must serialize sha: null")
        XCTAssertNil(delEntry["content"])

        let addEntry = try XCTUnwrap(treeItems.first(where: { ($0["path"] as? String) == "kept.md" }))
        XCTAssertEqual(addEntry["content"] as? String, "# Kept\n")

        XCTAssertEqual(requests[1].jsonObject()?["message"] as? String, "Update 2 notes")
        XCTAssertEqual(requests[2].jsonObject()?["force"] as? Bool, false)
    }

    func testETagCachingSendsIfNoneMatchAndHandles304NotModified() async throws {
        let callCount = LockedBox(0)
        let (urlSession, sessionID) = MockSharedSpacesURLProtocol.makeSession { req in
            XCTAssertEqual(req.header("X-GitHub-Api-Version"), "2022-11-28")
            let n = callCount.withLock { c -> Int in c += 1; return c }
            if n == 1 {
                XCTAssertNil(req.header("If-None-Match"))
                return mockJSONResponse(
                    url: req.url,
                    status: 200,
                    headers: ["ETag": "\"etag-head-v1\""],
                    json: ["object": ["sha": "commit_sha_v1"]]
                )
            } else {
                XCTAssertEqual(req.header("If-None-Match"), "\"etag-head-v1\"")
                return mockEmptyResponse(
                    url: req.url,
                    status: 304,
                    headers: ["ETag": "\"etag-head-v1\""]
                )
            }
        }
        defer { MockSharedSpacesURLProtocol.unregister(sessionID) }

        let client = GitHubClient(session: urlSession, tokenProvider: { "tok" }, featureGateCheck: { true })
        let first = try await client.fetchBranchHeadSha(owner: "Akifulutas", repo: "phys", branch: "main")
        XCTAssertEqual(first.sha, "commit_sha_v1")
        XCTAssertEqual(first.etag, "\"etag-head-v1\"")
        XCTAssertFalse(first.notModified)

        let second = try await client.fetchBranchHeadSha(owner: "Akifulutas", repo: "phys", branch: "main", knownETag: first.etag)
        XCTAssertEqual(second.sha, "commit_sha_v1")
        XCTAssertEqual(second.etag, "\"etag-head-v1\"")
        XCTAssertTrue(second.notModified)
    }

    func testRateLimitBackoffRetriesThenThrowsRateLimitedWhenExhausted() async throws {
        let attempts = LockedBox(0)
        let sleepRecorder = LockedBox<[UInt64]>([])
        let (urlSession, sessionID) = MockSharedSpacesURLProtocol.makeSession { req in
            let n = attempts.withLock { c -> Int in c += 1; return c }
            if n == 1 {
                return mockJSONResponse(
                    url: req.url,
                    status: 429,
                    headers: [
                        "X-RateLimit-Limit": "5000",
                        "X-RateLimit-Remaining": "0",
                        "X-RateLimit-Reset": "1800000000",
                        "Retry-After": "1",
                    ],
                    json: ["message": "Secondary rate limit exceeded"]
                )
            } else if n == 2 {
                return mockJSONResponse(
                    url: req.url,
                    status: 200,
                    headers: [
                        "X-RateLimit-Limit": "5000",
                        "X-RateLimit-Remaining": "4999",
                    ],
                    json: ["object": ["sha": "commit_after_backoff"]]
                )
            } else {
                // Hard primary rate limit without short Retry-After
                return mockJSONResponse(
                    url: req.url,
                    status: 403,
                    headers: [
                        "X-RateLimit-Limit": "60",
                        "X-RateLimit-Remaining": "0",
                        "X-RateLimit-Reset": "1800003600",
                    ],
                    json: ["message": "API rate limit exceeded"]
                )
            }
        }
        defer { MockSharedSpacesURLProtocol.unregister(sessionID) }

        let client = GitHubClient(
            session: urlSession,
            tokenProvider: { "tok" },
            featureGateCheck: { true },
            sleep: { nanos in sleepRecorder.withLock { $0.append(nanos) } }
        )

        // First call backs off 1s and succeeds on retry
        let head = try await client.fetchBranchHeadSha(owner: "Akifulutas", repo: "phys", branch: "main")
        XCTAssertEqual(head.sha, "commit_after_backoff")
        XCTAssertEqual(sleepRecorder.current, [1_000_000_000])
        let stateAfterSuccess = await client.currentRateLimitState()
        XCTAssertEqual(stateAfterSuccess.limit, 5000)
        XCTAssertEqual(stateAfterSuccess.remaining, 4999)

        // Next call hits primary 403 rate limit and surfaces typed error
        do {
            _ = try await client.fetchBranchHeadSha(owner: "Akifulutas", repo: "phys", branch: "other")
            XCTFail("Expected SharedSpaceError.rateLimited")
        } catch let err as SharedSpaceError {
            if case .rateLimited(let resetAt) = err {
                XCTAssertEqual(resetAt?.timeIntervalSince1970, 1_800_003_600)
            } else {
                XCTFail("Expected .rateLimited, got \(err)")
            }
        }
    }

    @MainActor
    func testNonFastForwardPushTriggersPullCleanMergeAndRetry() async throws {
        let baseText = "# Physiology\n\n## Systole\nOld systole text\n\n## Diastole\nOld diastole text\n"
        let oursText = "# Physiology\n\n## Systole\nLocal systole update\n\n## Diastole\nOld diastole text\n"
        let theirsText = "# Physiology\n\n## Systole\nOld systole text\n\n## Diastole\nRemote diastole update\n"
        let expectedMerged = "# Physiology\n\n## Systole\nLocal systole update\n\n## Diastole\nRemote diastole update\n"

        let baseSha = GitBlobHash.sha1Hex(of: baseText)
        let theirsSha = GitBlobHash.sha1Hex(of: theirsText)
        let patchAttempts = LockedBox(0)
        let lastCommittedNote = LockedBox<String?>(nil)

        let (store, engine, sessionID, _) = try makeMockStore(subDirectory: "nff-merge-retry") { req in
            switch (req.method, req.url.path) {
            case ("GET", "/repos/Akifulutas/phys/git/commits/commit_base"):
                return mockJSONResponse(url: req.url, json: [
                    "sha": "commit_base",
                    "message": "Base",
                    "tree": ["sha": "tree_base"],
                ])
            case ("GET", "/repos/Akifulutas/phys/git/ref/heads/main"):
                return mockJSONResponse(url: req.url, json: ["object": ["sha": "commit_remote_2"]])
            case ("GET", "/repos/Akifulutas/phys/git/commits/commit_remote_2"):
                return mockJSONResponse(url: req.url, json: [
                    "sha": "commit_remote_2",
                    "message": "Remote edit",
                    "tree": ["sha": "tree_remote_2"],
                ])
            case ("GET", "/repos/Akifulutas/phys/git/trees/tree_remote_2"):
                return mockJSONResponse(url: req.url, json: [
                    "tree": [
                        ["path": "cardiac-cycle.md", "sha": theirsSha, "type": "blob", "size": theirsText.utf8.count],
                    ],
                ])
            case ("GET", "/repos/Akifulutas/phys/git/blobs/\(theirsSha)"):
                return mockJSONResponse(url: req.url, json: [
                    "content": Data(theirsText.utf8).base64EncodedString(),
                    "encoding": "base64",
                    "size": theirsText.utf8.count,
                ])
            case ("POST", "/repos/Akifulutas/phys/git/trees"):
                if let items = req.jsonObject()?["tree"] as? [[String: Any]],
                   let note = items.first(where: { ($0["path"] as? String) == "cardiac-cycle.md" }),
                   let content = note["content"] as? String {
                    lastCommittedNote.withLock { $0 = content }
                }
                return mockJSONResponse(url: req.url, status: 201, json: ["sha": "tree_pushed"])
            case ("POST", "/repos/Akifulutas/phys/git/commits"):
                let parents = (req.jsonObject()?["parents"] as? [String]) ?? []
                let sha = parents == ["commit_remote_2"] ? "commit_merged_3" : "commit_stale_attempt"
                return mockJSONResponse(url: req.url, status: 201, json: ["sha": sha])
            case ("PATCH", "/repos/Akifulutas/phys/git/refs/heads/main"):
                let n = patchAttempts.withLock { c -> Int in c += 1; return c }
                if n == 1 {
                    // Simulate remote moved ahead -> non-fast-forward 422
                    return mockJSONResponse(url: req.url, status: 422, json: ["message": "Update is not a fast forward"])
                }
                return mockJSONResponse(url: req.url, json: ["object": ["sha": "commit_merged_3"]])
            default:
                XCTFail("Unexpected request: \(req.method) \(req.url)")
                return mockEmptyResponse(url: req.url, status: 404)
            }
        }
        defer { MockSharedSpacesURLProtocol.unregister(sessionID) }

        let folder = store.createFolder(name: "Phys")
        let note = store.createNote(in: folder.id, title: "Cardiac Cycle", content: oursText, kind: .markdownFile, titleManual: true)
        engine.baseCache.save(baseText, forSha: baseSha)

        // Attach sharedSpace + remote metadata as if previously synced at commit_base
        let reloadedStore = try attachSharedSpaceMetadata(
            store: store,
            folderId: folder.id,
            config: SharedSpaceConfig(
                owner: "Akifulutas",
                repo: "phys",
                role: .editor,
                visibility: .private,
                lastSyncedCommitSha: "commit_base",
                status: .synced,
                language: "en"
            ),
            noteId: note.id,
            remote: SharedNoteRemote(path: "cardiac-cycle.md", baseBlobSha: baseSha, lastSyncedAt: Date())
        )

        try await reloadedStore.pushSpace(folderId: folder.id)

        XCTAssertEqual(patchAttempts.current, 2, "Must retry PATCH once after non-fast-forward pull+merge")
        XCTAssertEqual(lastCommittedNote.current, expectedMerged, "Merged note must preserve both local and remote edits")
        XCTAssertEqual(reloadedStore.contentForNote(id: note.id), expectedMerged)
        XCTAssertEqual(reloadedStore.sharedSpace(forFolderId: folder.id)?.lastSyncedCommitSha, "commit_merged_3")
        XCTAssertEqual(reloadedStore.sharedSpace(forFolderId: folder.id)?.status, .synced)
    }

    @MainActor
    func testNonFastForwardPushExhaustsThreeRetriesAndSetsAttentionStatus() async throws {
        let baseText = "# Notes\n\nBase line\n"
        let oursText = "# Notes\n\nLocal edit\n"
        let baseSha = GitBlobHash.sha1Hex(of: baseText)
        let patchAttempts = LockedBox(0)

        let (store, engine, sessionID, _) = try makeMockStore(subDirectory: "nff-exhaust-3") { req in
            switch (req.method, req.url.path) {
            case ("GET", "/repos/Akifulutas/phys/git/ref/heads/main"):
                return mockJSONResponse(url: req.url, json: ["object": ["sha": "commit_base"]])
            case ("GET", "/repos/Akifulutas/phys/git/commits/commit_base"):
                return mockJSONResponse(url: req.url, json: ["sha": "commit_base", "message": "Base", "tree": ["sha": "tree_base"]])
            case ("POST", "/repos/Akifulutas/phys/git/trees"):
                return mockJSONResponse(url: req.url, status: 201, json: ["sha": "tree_new"])
            case ("POST", "/repos/Akifulutas/phys/git/commits"):
                return mockJSONResponse(url: req.url, status: 201, json: ["sha": "commit_new"])
            case ("PATCH", "/repos/Akifulutas/phys/git/refs/heads/main"):
                patchAttempts.withLock { $0 += 1 }
                return mockJSONResponse(url: req.url, status: 422, json: ["message": "Update is not a fast forward"])
            default:
                return mockEmptyResponse(url: req.url, status: 404)
            }
        }
        defer { MockSharedSpacesURLProtocol.unregister(sessionID) }

        let folder = store.createFolder(name: "Phys")
        let note = store.createNote(in: folder.id, title: "Notes", content: oursText, kind: .markdownFile, titleManual: true)
        engine.baseCache.save(baseText, forSha: baseSha)
        let reloadedStore = try attachSharedSpaceMetadata(
            store: store,
            folderId: folder.id,
            config: SharedSpaceConfig(
                owner: "Akifulutas",
                repo: "phys",
                role: .editor,
                visibility: .private,
                lastSyncedCommitSha: "commit_base",
                status: .synced,
                language: "en"
            ),
            noteId: note.id,
            remote: SharedNoteRemote(path: "notes.md", baseBlobSha: baseSha, lastSyncedAt: Date())
        )

        do {
            try await reloadedStore.pushSpace(folderId: folder.id)
            XCTFail("Expected SharedSpaceError.nonFastForward after 3 attempts")
        } catch let err as SharedSpaceError {
            XCTAssertEqual(err, .nonFastForward)
        }
        XCTAssertEqual(patchAttempts.current, SharedSpacesConstants.maxPushRetryAttempts)
        XCTAssertEqual(reloadedStore.sharedSpace(forFolderId: folder.id)?.status, .attention)
    }

    @MainActor
    func testNonFastForwardPushConflictPreservesAttentionAndResolvesKeepMineAndKeepTheirs() async throws {
        let baseText = "# Notes\n\nValue = 10\n"
        let oursText = "# Notes\n\nValue = 20 (local)\n"
        let theirsText = "# Notes\n\nValue = 30 (remote)\n"
        let baseSha = GitBlobHash.sha1Hex(of: baseText)
        let theirsSha = GitBlobHash.sha1Hex(of: theirsText)
        let lastPushedNote = LockedBox<String?>(nil)
        let patchCalls = LockedBox(0)

        let (store, engine, sessionID, _) = try makeMockStore(subDirectory: "nff-conflict-status") { req in
            switch (req.method, req.url.path) {
            case ("GET", "/repos/Akifulutas/phys/git/commits/commit_base"):
                return mockJSONResponse(url: req.url, json: ["sha": "commit_base", "message": "Base", "tree": ["sha": "tree_base"]])
            case ("GET", "/repos/Akifulutas/phys/git/ref/heads/main"):
                return mockJSONResponse(url: req.url, json: ["object": ["sha": "commit_remote_conflict"]])
            case ("GET", "/repos/Akifulutas/phys/git/commits/commit_remote_conflict"):
                return mockJSONResponse(url: req.url, json: ["sha": "commit_remote_conflict", "message": "Remote", "tree": ["sha": "tree_remote_conflict"]])
            case ("GET", "/repos/Akifulutas/phys/git/trees/tree_remote_conflict"):
                return mockJSONResponse(url: req.url, json: [
                    "tree": [
                        ["path": "notes.md", "sha": theirsSha, "type": "blob", "size": theirsText.utf8.count],
                    ],
                ])
            case ("GET", "/repos/Akifulutas/phys/git/blobs/\(theirsSha)"):
                return mockJSONResponse(url: req.url, json: [
                    "content": Data(theirsText.utf8).base64EncodedString(),
                    "encoding": "base64",
                    "size": theirsText.utf8.count,
                ])
            case ("POST", "/repos/Akifulutas/phys/git/trees"):
                if let items = req.jsonObject()?["tree"] as? [[String: Any]],
                   let entry = items.first(where: { ($0["path"] as? String) == "notes.md" }) {
                    lastPushedNote.withLock { $0 = entry["content"] as? String }
                }
                return mockJSONResponse(url: req.url, status: 201, json: ["sha": "tree_push"])
            case ("POST", "/repos/Akifulutas/phys/git/commits"):
                return mockJSONResponse(url: req.url, status: 201, json: ["sha": "commit_push"])
            case ("PATCH", "/repos/Akifulutas/phys/git/refs/heads/main"):
                let n = patchCalls.withLock { c -> Int in c += 1; return c }
                if n == 1 {
                    return mockJSONResponse(url: req.url, status: 422, json: ["message": "Update is not a fast forward"])
                }
                return mockJSONResponse(url: req.url, json: ["object": ["sha": "commit_push"]])
            default:
                return mockEmptyResponse(url: req.url, status: 404)
            }
        }
        defer { MockSharedSpacesURLProtocol.unregister(sessionID) }

        let folder = store.createFolder(name: "Phys")
        let note = store.createNote(in: folder.id, title: "Notes", content: oursText, kind: .markdownFile, titleManual: true)
        engine.baseCache.save(baseText, forSha: baseSha)
        let reloadedStore = try attachSharedSpaceMetadata(
            store: store,
            folderId: folder.id,
            config: SharedSpaceConfig(
                owner: "Akifulutas",
                repo: "phys",
                role: .editor,
                visibility: .private,
                lastSyncedCommitSha: "commit_base",
                status: .synced,
                language: "en"
            ),
            noteId: note.id,
            remote: SharedNoteRemote(path: "notes.md", baseBlobSha: baseSha, lastSyncedAt: Date())
        )

        // Push hits 422 -> pulls -> creates conflict -> second retry sees nothingToPush -> status MUST stay .attention!
        try await reloadedStore.pushSpace(folderId: folder.id)
        XCTAssertEqual(reloadedStore.sharedSpace(forFolderId: folder.id)?.status, .attention)
        XCTAssertNotNil(reloadedStore.conflictPair(forNoteId: note.id))

        // Resolve .keepMine -> replaces canonical note with oursText, deletes sibling, pushes, and clears .attention
        try await reloadedStore.resolveConflict(noteId: note.id, resolution: .keepMine)
        XCTAssertNil(reloadedStore.conflictPair(forNoteId: note.id))
        XCTAssertEqual(reloadedStore.contentForNote(id: note.id), oursText)
        XCTAssertEqual(lastPushedNote.current, oursText)
        XCTAssertEqual(reloadedStore.sharedSpace(forFolderId: folder.id)?.status, .synced)
        XCTAssertEqual(reloadedStore.index.notes.filter { $0.folderId == folder.id }.count, 1)
    }

    @MainActor
    func testConflictResolveKeepTheirsDeletesSiblingAndRestoresSyncedStatus() async throws {
        let baseText = "# Renal\n\nGFR = 100\n"
        let oursText = "# Renal\n\nGFR = 110 (local)\n"
        let theirsText = "# Renal\n\nGFR = 125 (remote)\n"
        let baseSha = GitBlobHash.sha1Hex(of: baseText)
        let theirsSha = GitBlobHash.sha1Hex(of: theirsText)

        let (initialStore, engine, sessionID, _) = try makeMockStore(subDirectory: "conflict-keep-theirs") { req in
            switch (req.method, req.url.path) {
            case ("GET", "/repos/Akifulutas/phys/git/ref/heads/main"):
                return mockJSONResponse(url: req.url, json: ["object": ["sha": "commit_r2"]])
            case ("GET", "/repos/Akifulutas/phys/git/commits/commit_r2"):
                return mockJSONResponse(url: req.url, json: ["sha": "commit_r2", "message": "Remote", "tree": ["sha": "tree_r2"]])
            case ("GET", "/repos/Akifulutas/phys/git/trees/tree_r2"):
                return mockJSONResponse(url: req.url, json: [
                    "tree": [["path": "renal.md", "sha": theirsSha, "type": "blob", "size": theirsText.utf8.count]],
                ])
            case ("GET", "/repos/Akifulutas/phys/git/blobs/\(theirsSha)"):
                return mockJSONResponse(url: req.url, json: [
                    "content": Data(theirsText.utf8).base64EncodedString(),
                    "encoding": "base64",
                    "size": theirsText.utf8.count,
                ])
            default:
                XCTFail("Unexpected network call during .keepTheirs resolution: \(req.method) \(req.url)")
                return mockEmptyResponse(url: req.url, status: 404)
            }
        }
        defer { MockSharedSpacesURLProtocol.unregister(sessionID) }

        var store = initialStore
        let folder = store.createFolder(name: "Phys")
        let note = store.createNote(in: folder.id, title: "Renal", content: oursText, kind: .markdownFile, titleManual: true)
        engine.baseCache.save(baseText, forSha: baseSha)
        store = try attachSharedSpaceMetadata(
            store: store,
            folderId: folder.id,
            config: SharedSpaceConfig(
                owner: "Akifulutas",
                repo: "phys",
                role: .editor,
                visibility: .private,
                lastSyncedCommitSha: "commit_base",
                status: .synced,
                language: "en"
            ),
            noteId: note.id,
            remote: SharedNoteRemote(path: "renal.md", baseBlobSha: baseSha, lastSyncedAt: Date())
        )

        try await store.pullSpace(folderId: folder.id)
        XCTAssertEqual(store.sharedSpace(forFolderId: folder.id)?.status, .attention)
        XCTAssertEqual(store.index.notes.filter { $0.folderId == folder.id }.count, 2)

        try await store.resolveConflict(noteId: note.id, resolution: .keepTheirs)
        XCTAssertNil(store.conflictPair(forNoteId: note.id))
        XCTAssertEqual(store.contentForNote(id: note.id), theirsText)
        XCTAssertEqual(store.index.notes.filter { $0.folderId == folder.id }.count, 1)
        XCTAssertEqual(store.sharedSpace(forFolderId: folder.id)?.status, .synced)
    }

    @MainActor
    func testPullConflictCreatesSiblingNoteWithoutMarkersAndResolvesKeepMineTheirsBoth() async throws {
        let baseText = "# Cardiac Cycle\n\nNormal HR = 70 bpm.\n"
        let oursText = "# Cardiac Cycle\n\nNormal HR = 60-100 bpm (local).\n"
        let theirsText = "# Cardiac Cycle\n\nNormal HR = 65-95 bpm (remote).\n"
        let baseSha = GitBlobHash.sha1Hex(of: baseText)
        let theirsSha = GitBlobHash.sha1Hex(of: theirsText)

        let fixedDate = Date(timeIntervalSince1970: 1_796_083_200) // 2026-12-01 00:00:00 UTC
        XCTAssertEqual(SpaceSyncEngine.conflictSiblingTitle(for: "Cardiac Cycle", date: fixedDate), "Cardiac Cycle (my version, 2026-12-01)")
        XCTAssertEqual(SpaceSyncEngine.conflictSiblingPath(for: "topics/cardiac-cycle.md", date: fixedDate), "topics/cardiac-cycle-my-version-2026-12-01.md")

        let pushedChanges = LockedBox<[String: String]>([:])
        let (initialStore, engine, sessionID, _) = try makeMockStore(subDirectory: "conflict-test") { req in
            switch (req.method, req.url.path) {
            case ("GET", "/repos/Akifulutas/phys/git/ref/heads/main"):
                return mockJSONResponse(url: req.url, json: ["object": ["sha": "commit_remote_conflict"]])
            case ("GET", "/repos/Akifulutas/phys/git/commits/commit_remote_conflict"):
                return mockJSONResponse(url: req.url, json: [
                    "sha": "commit_remote_conflict",
                    "message": "Remote edit",
                    "tree": ["sha": "tree_remote_conflict"],
                ])
            case ("GET", "/repos/Akifulutas/phys/git/trees/tree_remote_conflict"):
                return mockJSONResponse(url: req.url, json: [
                    "tree": [
                        ["path": "topics/cardiac-cycle.md", "sha": theirsSha, "type": "blob", "size": theirsText.utf8.count],
                    ],
                ])
            case ("GET", "/repos/Akifulutas/phys/git/blobs/\(theirsSha)"):
                return mockJSONResponse(url: req.url, json: [
                    "content": Data(theirsText.utf8).base64EncodedString(),
                    "encoding": "base64",
                    "size": theirsText.utf8.count,
                ])
            case ("POST", "/repos/Akifulutas/phys/git/trees"):
                if let items = req.jsonObject()?["tree"] as? [[String: Any]] {
                    pushedChanges.withLock { dict in
                        for item in items {
                            if let p = item["path"] as? String, let c = item["content"] as? String {
                                dict[p] = c
                            }
                        }
                    }
                }
                return mockJSONResponse(url: req.url, status: 201, json: ["sha": "tree_resolved"])
            case ("POST", "/repos/Akifulutas/phys/git/commits"):
                return mockJSONResponse(url: req.url, status: 201, json: ["sha": "commit_resolved"])
            case ("PATCH", "/repos/Akifulutas/phys/git/refs/heads/main"):
                return mockJSONResponse(url: req.url, json: ["object": ["sha": "commit_resolved"]])
            default:
                return mockEmptyResponse(url: req.url, status: 404)
            }
        }
        defer { MockSharedSpacesURLProtocol.unregister(sessionID) }

        var store = initialStore
        let folder = store.createFolder(name: "Phys")
        let note = store.createNote(in: folder.id, title: "Cardiac Cycle", content: oursText, kind: .markdownFile, titleManual: true)
        engine.baseCache.save(baseText, forSha: baseSha)
        store = try attachSharedSpaceMetadata(
            store: store,
            folderId: folder.id,
            config: SharedSpaceConfig(
                owner: "Akifulutas",
                repo: "phys",
                role: .editor,
                visibility: .private,
                lastSyncedCommitSha: "commit_base",
                status: .synced,
                language: "en"
            ),
            noteId: note.id,
            remote: SharedNoteRemote(path: "topics/cardiac-cycle.md", baseBlobSha: baseSha, lastSyncedAt: Date())
        )

        try await store.pullSpace(folderId: folder.id)

        // Canonical note now has remote text; sibling note preserves local text; ZERO conflict markers
        XCTAssertEqual(store.contentForNote(id: note.id), theirsText)
        XCTAssertFalse(store.contentForNote(id: note.id).contains("<<<<<<<"))
        XCTAssertEqual(store.sharedSpace(forFolderId: folder.id)?.status, .attention)

        let pair = try XCTUnwrap(store.conflictPair(forNoteId: note.id))
        XCTAssertEqual(pair.remoteNoteId, note.id)
        XCTAssertEqual(pair.remoteContent, theirsText)
        XCTAssertEqual(pair.localContent, oursText)
        XCTAssertFalse(pair.localContent.contains("<<<<<<<"))

        let sibling = try XCTUnwrap(store.index.notes.first(where: { $0.id == pair.localCopyNoteId }))
        XCTAssertTrue(sibling.isConflictLocalCopy)
        XCTAssertTrue(sibling.title.hasPrefix("Cardiac Cycle (my version, "))
        XCTAssertTrue(sibling.title.hasSuffix(")"))
        XCTAssertEqual(sibling.remoteSubdirectory, "topics")

        // Resolution: .keepBoth pushes sibling as a real note and clears conflict link
        try await store.resolveConflict(noteId: note.id, resolution: .keepBoth)
        XCTAssertNil(store.conflictPair(forNoteId: note.id))
        XCTAssertEqual(store.index.notes.filter { $0.folderId == folder.id }.count, 2)
        let keptSibling = try XCTUnwrap(store.index.notes.first(where: { $0.id == sibling.id }))
        XCTAssertFalse(keptSibling.isConflictLocalCopy)
        XCTAssertEqual(pushedChanges.current[keptSibling.remote?.path ?? ""], oursText)
    }

    @MainActor
    func testVersionHistoryListAndRestoreCreatesNewCommitNeverRewritesHistory() async throws {
        let oldContent = "# Cardiac Cycle\n\nOriginal version 1.\n"
        let currentContent = "# Cardiac Cycle\n\nVersion 2 with mistake.\n"
        let currentSha = GitBlobHash.sha1Hex(of: currentContent)
        let commitMessages = LockedBox<[String]>([])
        let patchForceFlags = LockedBox<[Bool]>([])

        let (initialStore, _, sessionID, _) = try makeMockStore(subDirectory: "history-restore") { req in
            switch (req.method, req.url.path) {
            case ("GET", "/repos/Akifulutas/phys/commits"):
                XCTAssertTrue(req.url.query?.contains("path=cardiac-cycle.md") == true)
                return mockJSONResponse(url: req.url, json: [
                    [
                        "sha": "commit_v2",
                        "commit": [
                            "message": "Update Cardiac Cycle",
                            "author": ["name": "Levent", "date": "2026-12-01T12:00:00Z"],
                        ],
                        "author": ["login": "Akifulutas", "avatar_url": "https://avatars.githubusercontent.com/u/1"],
                    ],
                    [
                        "sha": "commit_v1",
                        "commit": [
                            "message": "Create space Phys",
                            "author": ["name": "Levent", "date": "2026-11-30T10:00:00Z"],
                        ],
                        "author": ["login": "Akifulutas", "avatar_url": "https://avatars.githubusercontent.com/u/1"],
                    ],
                ])
            case ("GET", "/repos/Akifulutas/phys/contents/cardiac-cycle.md"):
                XCTAssertEqual(req.url.query, "ref=commit_v1")
                return mockJSONResponse(url: req.url, json: [
                    "content": Data(oldContent.utf8).base64EncodedString(),
                    "encoding": "base64",
                    "size": oldContent.utf8.count,
                ])
            case ("GET", "/repos/Akifulutas/phys/git/commits/commit_v2"):
                return mockJSONResponse(url: req.url, json: [
                    "sha": "commit_v2",
                    "message": "Update Cardiac Cycle",
                    "tree": ["sha": "tree_v2"],
                ])
            case ("POST", "/repos/Akifulutas/phys/git/trees"):
                return mockJSONResponse(url: req.url, status: 201, json: ["sha": "tree_v3_restore"])
            case ("POST", "/repos/Akifulutas/phys/git/commits"):
                let body = req.jsonObject() ?? [:]
                XCTAssertEqual(body["parents"] as? [String], ["commit_v2"], "Restore MUST append a new commit on HEAD")
                if let msg = body["message"] as? String {
                    commitMessages.withLock { $0.append(msg) }
                }
                return mockJSONResponse(url: req.url, status: 201, json: ["sha": "commit_v3_restore"])
            case ("PATCH", "/repos/Akifulutas/phys/git/refs/heads/main"):
                if let force = req.jsonObject()?["force"] as? Bool {
                    patchForceFlags.withLock { $0.append(force) }
                }
                return mockJSONResponse(url: req.url, json: ["object": ["sha": "commit_v3_restore"]])
            default:
                XCTFail("Unexpected request: \(req.method) \(req.url)")
                return mockEmptyResponse(url: req.url, status: 404)
            }
        }
        defer { MockSharedSpacesURLProtocol.unregister(sessionID) }

        var store = initialStore
        let folder = store.createFolder(name: "Phys")
        let note = store.createNote(in: folder.id, title: "Cardiac Cycle", content: currentContent, kind: .markdownFile, titleManual: true)
        store = try attachSharedSpaceMetadata(
            store: store,
            folderId: folder.id,
            config: SharedSpaceConfig(
                owner: "Akifulutas",
                repo: "phys",
                role: .owner,
                visibility: .private,
                lastSyncedCommitSha: "commit_v2",
                status: .synced,
                language: "en"
            ),
            noteId: note.id,
            remote: SharedNoteRemote(path: "cardiac-cycle.md", baseBlobSha: currentSha, lastSyncedAt: Date())
        )

        let commits = try await store.fetchNoteHistory(noteId: note.id)
        XCTAssertEqual(commits.count, 2)
        XCTAssertEqual(commits[0].sha, "commit_v2")
        XCTAssertEqual(commits[1].sha, "commit_v1")

        let previewV1 = try await store.fetchNoteVersion(noteId: note.id, commitSha: "commit_v1")
        XCTAssertEqual(previewV1, oldContent)

        try await store.restoreNoteVersion(noteId: note.id, commitSha: "commit_v1")

        XCTAssertEqual(store.contentForNote(id: note.id), oldContent)
        XCTAssertEqual(commitMessages.current, ["Restore Cardiac Cycle"])
        XCTAssertEqual(patchForceFlags.current, [false])
        XCTAssertEqual(store.sharedSpace(forFolderId: folder.id)?.lastSyncedCommitSha, "commit_v3_restore")
    }

    @MainActor
    func testPublicReadOnlySpaceFetchesBlobsViaRawGitHubUserContentWithoutSignIn() async throws {
        let manifestJSON = SpaceTemplates.spaceManifestJSON(name: "Public Course", language: .english)
        let noteText = "---\ntitle: Welcome Note\ntype: lecture-notes\n---\n\nPublic physiology notes.\n"
        let manifestSha = GitBlobHash.sha1Hex(of: manifestJSON)
        let noteSha = GitBlobHash.sha1Hex(of: noteText)

        let (store, _, sessionID, _) = try makeMockStore(
            subDirectory: "public-readonly",
            token: nil,
            account: nil
        ) { req in
            if req.url.host == "raw.githubusercontent.com" {
                if req.url.path == "/Akifulutas/public-course/pub_commit_1/.claritypad/space.json" {
                    return mockTextResponse(url: req.url, text: manifestJSON)
                }
                if req.url.path == "/Akifulutas/public-course/pub_commit_1/welcome.md" {
                    return mockTextResponse(url: req.url, text: noteText)
                }
                return mockEmptyResponse(url: req.url, status: 404)
            }

            // Unauthenticated public API calls
            XCTAssertNil(req.header("Authorization"), "Signed-out public fetch must not send Authorization header")
            switch req.url.path {
            case "/repos/Akifulutas/public-course":
                return mockJSONResponse(url: req.url, json: [
                    "id": 2002,
                    "name": "public-course",
                    "full_name": "Akifulutas/public-course",
                    "owner": ["login": "Akifulutas"],
                    "private": false,
                    "default_branch": "main",
                    "description": "Open notes",
                ])
            case "/repos/Akifulutas/public-course/git/ref/heads/main":
                return mockJSONResponse(url: req.url, json: ["object": ["sha": "pub_commit_1"]])
            case "/repos/Akifulutas/public-course/git/commits/pub_commit_1":
                return mockJSONResponse(url: req.url, json: [
                    "sha": "pub_commit_1",
                    "message": "Init",
                    "tree": ["sha": "pub_tree_1"],
                ])
            case "/repos/Akifulutas/public-course/git/trees/pub_tree_1":
                return mockJSONResponse(url: req.url, json: [
                    "tree": [
                        ["path": ".claritypad/space.json", "sha": manifestSha, "type": "blob", "size": manifestJSON.utf8.count],
                        ["path": "welcome.md", "sha": noteSha, "type": "blob", "size": noteText.utf8.count],
                    ],
                ])
            default:
                XCTFail("Unexpected API request (blobs should come from raw.githubusercontent.com): \(req.method) \(req.url)")
                return mockEmptyResponse(url: req.url, status: 404)
            }
        }
        defer { MockSharedSpacesURLProtocol.unregister(sessionID) }

        let preview = try await store.inspectSpaceLink("https://akifulutas.github.io/claritypad/#space=gh:Akifulutas/public-course")
        XCTAssertEqual(preview.displayName, "Public Course")
        XCTAssertEqual(preview.role, .reader)
        XCTAssertTrue(preview.capabilities.canRead)
        XCTAssertFalse(preview.capabilities.canEditDirect)
        XCTAssertEqual(preview.previewNotes.count, 1)
        XCTAssertEqual(preview.previewNotes[0].title, "Welcome Note")

        let joinedFolder = try await store.joinSpace(preview: preview)
        XCTAssertEqual(joinedFolder.sharedSpace?.role, .reader)
        XCTAssertEqual(joinedFolder.sharedSpace?.visibility, .public)
        let pulledNote = try XCTUnwrap(store.index.notes.first(where: { $0.folderId == joinedFolder.id }))
        XCTAssertEqual(store.contentForNote(id: pulledNote.id), noteText)

        let requests = MockSharedSpacesURLProtocol.recordedRequests(for: sessionID)
        XCTAssertTrue(
            requests.contains(where: { $0.url.host == "raw.githubusercontent.com" && $0.url.path.hasSuffix("/welcome.md") }),
            "Signed-out public blobs must be fetched via raw.githubusercontent.com"
        )
        XCTAssertFalse(
            requests.contains(where: { $0.url.path.contains("/git/blobs/") }),
            "Signed-out public fetch must avoid /git/blobs/ API rate limit"
        )
    }

    @MainActor
    func testOnDiskMaterializationAllowListSizeLimitAndExternalEditDetection() async throws {
        let tempDefaults = try TemporaryDefaults("DiskMaterialize")
        defer { tempDefaults.remove() }
        let parentDir = tempRoot.appendingPathComponent("ClarityPad Spaces", isDirectory: true)
        try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)

        let diskManager = SpaceDiskManager(defaults: tempDefaults.defaults)
        diskManager.registerSpacesParentDirectory(parentDir)
        XCTAssertEqual(diskManager.resolveSpacesParentDirectory()?.standardizedFileURL.path, parentDir.standardizedFileURL.path)

        let exactLimitContent = String(repeating: "a", count: SharedSpacesConstants.maxFileBytes)
        let overLimitContent = String(repeating: "b", count: SharedSpacesConstants.maxFileBytes + 1)

        let spaceDir = try diskManager.materializeFiles(
            [
                "cardiac-cycle.md": "# Cardiac Cycle\n\nOriginal.\n",
                "topics/renal.md": "# Renal\n\nOriginal renal.\n",
                ".claritypad/space.json": SpaceTemplates.spaceManifestJSON(name: "Physiology", language: .english),
                ".claritypad/prompts/contribute.md": "# Prompt\n",
                "exact-1mb.md": exactLimitContent,
                "over-1mb.md": overLimitContent,
                ".DS_Store": "junk",
                "cardiac-cycle.md.swp": "vim swap",
                "exam.pdf": "%PDF-1.7",
                "../escaped.md": "traversal",
            ],
            spaceName: "Physiology",
            parentURL: parentDir
        )

        let fm = FileManager.default
        XCTAssertTrue(fm.fileExists(atPath: spaceDir.appendingPathComponent("cardiac-cycle.md").path))
        XCTAssertTrue(fm.fileExists(atPath: spaceDir.appendingPathComponent("topics/renal.md").path))
        XCTAssertTrue(fm.fileExists(atPath: spaceDir.appendingPathComponent(".claritypad/space.json").path))
        XCTAssertTrue(fm.fileExists(atPath: spaceDir.appendingPathComponent(".claritypad/prompts/contribute.md").path))
        XCTAssertTrue(fm.fileExists(atPath: spaceDir.appendingPathComponent("exact-1mb.md").path))
        // Disallowed & oversize files MUST NOT be written
        XCTAssertFalse(fm.fileExists(atPath: spaceDir.appendingPathComponent("over-1mb.md").path))
        XCTAssertFalse(fm.fileExists(atPath: spaceDir.appendingPathComponent(".DS_Store").path))
        XCTAssertFalse(fm.fileExists(atPath: spaceDir.appendingPathComponent("cardiac-cycle.md.swp").path))
        XCTAssertFalse(fm.fileExists(atPath: spaceDir.appendingPathComponent("exam.pdf").path))
        XCTAssertFalse(fm.fileExists(atPath: parentDir.appendingPathComponent("escaped.md").path))

        // Simulate external AI agent (Claude Code / Codex) editing, adding, deleting, AND dropping junk files
        try "# Cardiac Cycle\n\nEdited by external AI agent.\n".write(
            to: spaceDir.appendingPathComponent("cardiac-cycle.md"),
            atomically: true,
            encoding: .utf8
        )
        try "# Neuro\n\nAdded by external agent.\n".write(
            to: spaceDir.appendingPathComponent("neuro.md"),
            atomically: true,
            encoding: .utf8
        )
        try fm.removeItem(at: spaceDir.appendingPathComponent("topics/renal.md"))
        try fm.removeItem(at: spaceDir.appendingPathComponent("exact-1mb.md"))
        try "finder junk".write(to: spaceDir.appendingPathComponent(".DS_Store"), atomically: true, encoding: .utf8)
        try "swap".write(to: spaceDir.appendingPathComponent("neuro.md.swp"), atomically: true, encoding: .utf8)
        try "binary".write(to: spaceDir.appendingPathComponent("slides.pdf"), atomically: true, encoding: .utf8)
        try overLimitContent.write(to: spaceDir.appendingPathComponent("too-big.md"), atomically: true, encoding: .utf8)

        // End-to-end store rescan + applyAndSyncExternalChanges
        let committedPaths = LockedBox<[String]>([])
        let deletedPaths = LockedBox<[String]>([])
        let (initialStore, _, sessionID, _) = try makeMockStore(
            subDirectory: "ext-changes-store",
            defaults: tempDefaults.defaults
        ) { req in
            switch (req.method, req.url.path) {
            case ("GET", "/repos/Akifulutas/phys/git/commits/commit_1"):
                return mockJSONResponse(url: req.url, json: [
                    "sha": "commit_1",
                    "message": "Init",
                    "tree": ["sha": "tree_1"],
                ])
            case ("POST", "/repos/Akifulutas/phys/git/trees"):
                if let items = req.jsonObject()?["tree"] as? [[String: Any]] {
                    for item in items {
                        guard let path = item["path"] as? String else { continue }
                        if item["sha"] is NSNull {
                            deletedPaths.withLock { $0.append(path) }
                        } else if item["content"] != nil {
                            committedPaths.withLock { $0.append(path) }
                        }
                    }
                }
                return mockJSONResponse(url: req.url, status: 201, json: ["sha": "tree_ext_2"])
            case ("POST", "/repos/Akifulutas/phys/git/commits"):
                return mockJSONResponse(url: req.url, status: 201, json: ["sha": "commit_ext_2"])
            case ("PATCH", "/repos/Akifulutas/phys/git/refs/heads/main"):
                return mockJSONResponse(url: req.url, json: ["object": ["sha": "commit_ext_2"]])
            default:
                return mockEmptyResponse(url: req.url, status: 404)
            }
        }
        defer { MockSharedSpacesURLProtocol.unregister(sessionID) }

        var store = initialStore
        let folder = store.createFolder(name: "Physiology")
        let n1 = store.createNote(in: folder.id, title: "Cardiac Cycle", content: "# Cardiac Cycle\n\nOriginal.\n", kind: .markdownFile, titleManual: true)
        let n2 = store.createNote(in: folder.id, title: "Renal", content: "# Renal\n\nOriginal renal.\n", kind: .markdownFile, titleManual: true)
        store = try attachSharedSpaceMetadata(
            store: store,
            folderId: folder.id,
            config: SharedSpaceConfig(
                owner: "Akifulutas",
                repo: "phys",
                role: .owner,
                visibility: .private,
                lastSyncedCommitSha: "commit_1",
                status: .synced,
                language: "en",
                localMaterializedPath: spaceDir.path
            ),
            noteRemotes: [
                n1.id: SharedNoteRemote(path: "cardiac-cycle.md", baseBlobSha: GitBlobHash.sha1Hex(of: "# Cardiac Cycle\n\nOriginal.\n")),
                n2.id: SharedNoteRemote(path: "topics/renal.md", baseBlobSha: GitBlobHash.sha1Hex(of: "# Renal\n\nOriginal renal.\n")),
            ]
        )

        store.rescanExternalChanges(forFolderId: folder.id)
        let detected = store.externalChanges(forFolderId: folder.id)
        XCTAssertEqual(detected.count, 3, "Only valid .md changes should be detected (ignoring .DS_Store, .swp, .pdf, >1MB)")
        XCTAssertEqual(detected.first(where: { $0.relativePath == "cardiac-cycle.md" })?.kind, .modified)
        XCTAssertEqual(detected.first(where: { $0.relativePath == "neuro.md" })?.kind, .added)
        XCTAssertEqual(detected.first(where: { $0.relativePath == "topics/renal.md" })?.kind, .deleted)

        try await store.applyAndSyncExternalChanges(folderId: folder.id)
        XCTAssertTrue(store.externalChanges(forFolderId: folder.id).isEmpty)
        XCTAssertEqual(store.contentForNote(id: n1.id), "# Cardiac Cycle\n\nEdited by external AI agent.\n")
        XCTAssertTrue(store.index.notes.contains(where: { $0.folderId == folder.id && $0.remote?.path == "neuro.md" }))
        XCTAssertFalse(store.index.notes.contains(where: { $0.id == n2.id }))
        XCTAssertTrue(committedPaths.current.contains("cardiac-cycle.md"))
        XCTAssertTrue(committedPaths.current.contains("neuro.md"))
        XCTAssertEqual(deletedPaths.current, ["topics/renal.md"])
    }

    // =========================================================================
    // MARK: - 4. Phase 3 URLProtocol Integration Tests (People & Suggestions)
    // =========================================================================

    @MainActor
    func testCollaboratorInviteListRemoveAcceptAndDailyLimitError() async throws {
        let invitedHitLimit = LockedBox(false)
        let acceptedInviteID = LockedBox<Int?>(nil)
        let removedUsers = LockedBox<[String]>([])
        let cancelledInvites = LockedBox<[Int]>([])

        let (initialStore, _, sessionID, _) = try makeMockStore(subDirectory: "phase3-people") { req in
            switch (req.method, req.url.path) {
            case ("PUT", "/repos/Akifulutas/phys/collaborators/alice"):
                return mockJSONResponse(url: req.url, status: 201, json: ["id": 501])
            case ("PUT", "/repos/Akifulutas/phys/collaborators/user51"):
                invitedHitLimit.withLock { $0 = true }
                return mockJSONResponse(url: req.url, status: 403, json: [
                    "message": "You cannot send more than 50 invitations in a 24 hour period.",
                ])
            case ("GET", "/repos/Akifulutas/phys/collaborators"):
                return mockJSONResponse(url: req.url, json: [
                    [
                        "id": 1,
                        "login": "Akifulutas",
                        "permissions": ["admin": true, "maintain": true, "push": true, "pull": true],
                    ],
                    [
                        "id": 2,
                        "login": "bob",
                        "permissions": ["admin": false, "maintain": false, "push": true, "pull": true],
                    ],
                ])
            case ("GET", "/repos/Akifulutas/phys/invitations"):
                return mockJSONResponse(url: req.url, json: [
                    [
                        "id": 501,
                        "invitee": ["id": 3, "login": "alice"],
                        "created_at": "2026-12-01T11:00:00Z",
                    ],
                ])
            case ("DELETE", "/repos/Akifulutas/phys/collaborators/bob"):
                removedUsers.withLock { $0.append("bob") }
                return mockEmptyResponse(url: req.url, status: 204)
            case ("DELETE", "/repos/Akifulutas/phys/invitations/501"):
                cancelledInvites.withLock { $0.append(501) }
                return mockEmptyResponse(url: req.url, status: 204)
            case ("GET", "/repos/owner2/shared-notes"):
                // Before accepting invite: private -> 404; after accepting -> accessible with push
                if acceptedInviteID.current == 777 {
                    return mockJSONResponse(url: req.url, json: [
                        "id": 900,
                        "name": "shared-notes",
                        "full_name": "owner2/shared-notes",
                        "owner": ["login": "owner2"],
                        "private": true,
                        "default_branch": "main",
                        "permissions": ["admin": false, "maintain": false, "push": true, "pull": true],
                    ])
                }
                return mockJSONResponse(url: req.url, status: 404, json: ["message": "Not Found"])
            case ("GET", "/user/repository_invitations"):
                return mockJSONResponse(url: req.url, json: [
                    [
                        "id": 777,
                        "repository": ["name": "shared-notes", "owner": ["login": "owner2"]],
                        "inviter": ["login": "owner2"],
                        "permissions": "write",
                        "created_at": "2026-12-01T10:00:00Z",
                    ],
                ])
            case ("PATCH", "/user/repository_invitations/777"):
                acceptedInviteID.withLock { $0 = 777 }
                return mockEmptyResponse(url: req.url, status: 204)
            case ("GET", "/repos/owner2/shared-notes/git/ref/heads/main"):
                return mockJSONResponse(url: req.url, json: ["object": ["sha": "invited_head_1"]])
            case ("GET", "/repos/owner2/shared-notes/git/commits/invited_head_1"):
                return mockJSONResponse(url: req.url, json: ["sha": "invited_head_1", "message": "Init", "tree": ["sha": "invited_tree_1"]])
            case ("GET", "/repos/owner2/shared-notes/git/trees/invited_tree_1"):
                return mockJSONResponse(url: req.url, json: ["tree": []])
            default:
                return mockEmptyResponse(url: req.url, status: 404)
            }
        }
        defer { MockSharedSpacesURLProtocol.unregister(sessionID) }

        var store = initialStore
        let folder = store.createFolder(name: "Phys")
        store = try attachSharedSpaceMetadata(
            store: store,
            folderId: folder.id,
            config: SharedSpaceConfig(owner: "Akifulutas", repo: "phys", role: .owner, visibility: .private)
        )

        // Invite + list people (active + pending)
        try await store.inviteCollaborator(folderId: folder.id, username: "@alice")
        let people = try await store.refreshSpacePeople(folderId: folder.id)
        XCTAssertEqual(people.count, 3)
        XCTAssertTrue(people.contains(where: { $0.login == "Akifulutas" && $0.role == .owner && !$0.isPendingInvitation }))
        XCTAssertTrue(people.contains(where: { $0.login == "bob" && $0.role == .editor && !$0.isPendingInvitation }))
        XCTAssertTrue(people.contains(where: { $0.login == "alice" && $0.isPendingInvitation && $0.invitationId == 501 }))

        // Remove active collaborator & cancel pending invitation
        let bob = try XCTUnwrap(people.first(where: { $0.login == "bob" }))
        let alicePending = try XCTUnwrap(people.first(where: { $0.login == "alice" }))
        try await store.removeCollaborator(folderId: folder.id, collaborator: bob)
        try await store.removeCollaborator(folderId: folder.id, collaborator: alicePending)
        XCTAssertEqual(removedUsers.current, ["bob"])
        XCTAssertEqual(cancelledInvites.current, [501])

        // 50/day limit friendly error
        do {
            try await store.inviteCollaborator(folderId: folder.id, username: "user51")
            XCTFail("Expected SharedSpaceError.invitationLimitReached")
        } catch let err as SharedSpaceError {
            XCTAssertEqual(err, .invitationLimitReached)
            XCTAssertTrue(invitedHitLimit.current)
            let desc = err.errorDescription ?? ""
            XCTAssertTrue(desc.contains("50"), "Friendly error should mention the 50/day invitation limit")
        }

        // Accepting a pending private space invitation upgrades role to .editor
        let preview = try await store.inspectSpaceLink("owner2/shared-notes")
        XCTAssertEqual(preview.role, .invited)
        XCTAssertEqual(preview.pendingInvitation?.id, 777)
        let joined = try await store.joinSpace(preview: preview, acceptInvitation: true)
        XCTAssertEqual(acceptedInviteID.current, 777)
        XCTAssertEqual(joined.sharedSpace?.role, .editor)
    }

    @MainActor
    func testContributorForkBranchAndPRSubmissionWithAsyncForkRetry() async throws {
        let fixedDate = Date(timeIntervalSince1970: 1_796_083_200) // 2026-12-01
        let expectedBranch = SpaceSyncEngine.suggestionBranchName(
            username: "medstudent",
            notePathOrTitle: "topics/cardiac-cycle.md",
            date: fixedDate
        )
        XCTAssertEqual(expectedBranch, "claritypad/medstudent/cardiac-cycle-20261201")

        let createBranchAttempts = LockedBox(0)
        let prPayload = LockedBox<[String: Any]>([:])
        let sleepRecorder = LockedBox<[UInt64]>([])

        let (_, engine, sessionID, _) = try makeMockStore(
            subDirectory: "phase3-contributor-pr",
            token: "gho_contributor",
            account: GitHubAccountSession(login: "medstudent", name: "Med Student", avatarURL: nil, scopes: ["public_repo"], isPublicOnly: true),
            sleepRecorder: sleepRecorder
        ) { req in
            switch (req.method, req.url.path) {
            case ("POST", "/repos/Akifulutas/physiology-1/forks"):
                return mockJSONResponse(url: req.url, status: 202, json: [
                    "id": 3001,
                    "name": "physiology-1",
                    "full_name": "medstudent/physiology-1",
                    "owner": ["login": "medstudent"],
                    "private": false,
                    "default_branch": "main",
                ])
            case ("GET", "/repos/Akifulutas/physiology-1/git/ref/heads/main"):
                return mockJSONResponse(url: req.url, json: ["object": ["sha": "upstream_head_sha"]])
            case ("GET", "/repos/Akifulutas/physiology-1/git/commits/upstream_head_sha"):
                return mockJSONResponse(url: req.url, json: [
                    "sha": "upstream_head_sha",
                    "message": "Upstream",
                    "tree": ["sha": "upstream_tree_sha"],
                ])
            case ("POST", "/repos/medstudent/physiology-1/git/refs"):
                let n = createBranchAttempts.withLock { c -> Int in c += 1; return c }
                XCTAssertEqual(req.jsonObject()?["ref"] as? String, "refs/heads/\(expectedBranch)")
                if n == 1 {
                    // Simulate async fork clone still initializing
                    return mockJSONResponse(url: req.url, status: 404, json: ["message": "Not Found"])
                }
                return mockJSONResponse(url: req.url, status: 201, json: ["ref": "refs/heads/\(expectedBranch)"])
            case ("POST", "/repos/medstudent/physiology-1/git/trees"):
                return mockJSONResponse(url: req.url, status: 201, json: ["sha": "fork_tree_sha"])
            case ("POST", "/repos/medstudent/physiology-1/git/commits"):
                return mockJSONResponse(url: req.url, status: 201, json: ["sha": "fork_commit_sha"])
            case ("PATCH", "/repos/medstudent/physiology-1/git/refs/heads/\(expectedBranch)"):
                return mockJSONResponse(url: req.url, json: ["object": ["sha": "fork_commit_sha"]])
            case ("POST", "/repos/Akifulutas/physiology-1/pulls"):
                prPayload.withLock { $0 = req.jsonObject() ?? [:] }
                return mockJSONResponse(url: req.url, status: 201, json: [
                    "id": 88,
                    "number": 42,
                    "title": "Fix Frank-Starling curve note",
                    "body": "Fix Frank-Starling curve note",
                    "state": "open",
                    "created_at": "2026-12-01T14:00:00Z",
                    "user": ["login": "medstudent"],
                    "head": ["ref": expectedBranch, "repo": ["full_name": "medstudent/physiology-1"]],
                    "mergeable": true,
                    "mergeable_state": "clean",
                ])
            default:
                XCTFail("Unexpected request: \(req.method) \(req.url)")
                return mockEmptyResponse(url: req.url, status: 404)
            }
        }
        defer { MockSharedSpacesURLProtocol.unregister(sessionID) }

        let config = SharedSpaceConfig(owner: "Akifulutas", repo: "physiology-1", role: .contributor, visibility: .public)
        let suggestion = try await engine.submitSuggestion(
            config: config,
            noteTitle: "Cardiac Cycle",
            notePath: "topics/cardiac-cycle.md",
            newContent: "# Cardiac Cycle\n\nUpdated Frank-Starling law explanation.\n",
            message: "Fix Frank-Starling curve note",
            currentUserLogin: "medstudent",
            date: fixedDate
        )

        XCTAssertEqual(createBranchAttempts.current, 2, "Must retry fork branch creation after HTTP 202 / transient 404")
        XCTAssertEqual(sleepRecorder.current, [500_000_000])
        XCTAssertEqual(suggestion.number, 42)
        XCTAssertEqual(suggestion.authorLogin, "medstudent")
        XCTAssertEqual(suggestion.headRef, expectedBranch)
        XCTAssertEqual(prPayload.current["head"] as? String, "medstudent:\(expectedBranch)")
        XCTAssertEqual(prPayload.current["base"] as? String, "main")
    }

    @MainActor
    func testEditorSuggestionListDiffMergeDeclineAndAcceptAsSeparateNote() async throws {
        let baseNote = "# Cardiac Cycle\n\nOriginal paragraph.\n"
        let proposedNote = "# Cardiac Cycle\n\nImproved paragraph from medstudent.\n"
        let mergedPRs = LockedBox<[Int]>([])
        let closedPRs = LockedBox<[Int]>([])
        let pushedSeparateNoteTitle = LockedBox<String?>(nil)

        let (initialStore, _, sessionID, _) = try makeMockStore(subDirectory: "phase3-editor-review") { req in
            switch (req.method, req.url.path) {
            case ("GET", "/repos/Akifulutas/phys/pulls"):
                return mockJSONResponse(url: req.url, json: [
                    [
                        "id": 10,
                        "number": 10,
                        "title": "Improve cardiac cycle",
                        "body": "Clarified systole",
                        "state": "open",
                        "created_at": "2026-12-01T10:00:00Z",
                        "user": ["login": "medstudent"],
                        "head": ["ref": "claritypad/medstudent/cardiac-20261201", "repo": ["full_name": "medstudent/phys"]],
                        "mergeable": true,
                        "mergeable_state": "clean",
                    ],
                    [
                        "id": 11,
                        "number": 11,
                        "title": "Outdated conflicting suggestion",
                        "body": "Alternate explanation",
                        "state": "open",
                        "created_at": "2026-12-01T11:00:00Z",
                        "user": ["login": "student2"],
                        "head": ["ref": "claritypad/student2/cardiac-20261201", "repo": ["full_name": "student2/phys"]],
                        "mergeable": false,
                        "mergeable_state": "dirty",
                    ],
                    [
                        "id": 12,
                        "number": 12,
                        "title": "Spam suggestion",
                        "body": "Decline me",
                        "state": "open",
                        "created_at": "2026-12-01T12:00:00Z",
                        "user": ["login": "student3"],
                        "head": ["ref": "claritypad/student3/spam-20261201", "repo": ["full_name": "student3/phys"]],
                        "mergeable": true,
                        "mergeable_state": "clean",
                    ],
                ])
            case ("GET", "/repos/Akifulutas/phys/pulls/10/files"),
                 ("GET", "/repos/Akifulutas/phys/pulls/11/files"):
                return mockJSONResponse(url: req.url, json: [
                    ["filename": "cardiac-cycle.md", "status": "modified", "sha": "abc", "patch": "@@ -1,3 +1,3 @@"],
                ])
            case ("GET", "/repos/Akifulutas/phys/contents/cardiac-cycle.md"):
                return mockJSONResponse(url: req.url, json: [
                    "content": Data(baseNote.utf8).base64EncodedString(),
                    "encoding": "base64",
                    "size": baseNote.utf8.count,
                ])
            case ("GET", "/repos/medstudent/phys/contents/cardiac-cycle.md"),
                 ("GET", "/repos/student2/phys/contents/cardiac-cycle.md"):
                return mockJSONResponse(url: req.url, json: [
                    "content": Data(proposedNote.utf8).base64EncodedString(),
                    "encoding": "base64",
                    "size": proposedNote.utf8.count,
                ])
            case ("PUT", "/repos/Akifulutas/phys/pulls/10/merge"):
                mergedPRs.withLock { $0.append(10) }
                return mockJSONResponse(url: req.url, json: ["merged": true, "sha": "commit_after_pr10"])
            case ("PATCH", "/repos/Akifulutas/phys/pulls/11"):
                closedPRs.withLock { $0.append(11) }
                return mockJSONResponse(url: req.url, json: ["state": "closed"])
            case ("PATCH", "/repos/Akifulutas/phys/pulls/12"):
                closedPRs.withLock { $0.append(12) }
                return mockJSONResponse(url: req.url, json: ["state": "closed"])
            case ("GET", "/repos/Akifulutas/phys/git/ref/heads/main"):
                return mockJSONResponse(url: req.url, json: ["object": ["sha": "commit_after_pr10"]])
            case ("GET", "/repos/Akifulutas/phys/git/commits/commit_after_pr10"):
                return mockJSONResponse(url: req.url, json: ["sha": "commit_after_pr10", "message": "Merge", "tree": ["sha": "tree_after_pr10"]])
            case ("GET", "/repos/Akifulutas/phys/git/trees/tree_after_pr10"):
                return mockJSONResponse(url: req.url, json: [
                    "tree": [
                        ["path": "cardiac-cycle.md", "sha": GitBlobHash.sha1Hex(of: proposedNote), "type": "blob", "size": proposedNote.utf8.count],
                    ],
                ])
            case ("GET", "/repos/Akifulutas/phys/git/blobs/\(GitBlobHash.sha1Hex(of: proposedNote))"):
                return mockJSONResponse(url: req.url, json: [
                    "content": Data(proposedNote.utf8).base64EncodedString(),
                    "encoding": "base64",
                    "size": proposedNote.utf8.count,
                ])
            case ("POST", "/repos/Akifulutas/phys/git/trees"):
                if let items = req.jsonObject()?["tree"] as? [[String: Any]],
                   let sep = items.first(where: { ($0["path"] as? String)?.contains("suggestion-by-student2") == true }) {
                    pushedSeparateNoteTitle.withLock { $0 = sep["path"] as? String }
                }
                return mockJSONResponse(url: req.url, status: 201, json: ["sha": "tree_sep"])
            case ("POST", "/repos/Akifulutas/phys/git/commits"):
                return mockJSONResponse(url: req.url, status: 201, json: ["sha": "commit_sep"])
            case ("PATCH", "/repos/Akifulutas/phys/git/refs/heads/main"):
                return mockJSONResponse(url: req.url, json: ["object": ["sha": "commit_sep"]])
            default:
                return mockEmptyResponse(url: req.url, status: 404)
            }
        }
        defer { MockSharedSpacesURLProtocol.unregister(sessionID) }

        var store = initialStore
        let folder = store.createFolder(name: "Phys")
        let note = store.createNote(in: folder.id, title: "Cardiac Cycle", content: baseNote, kind: .markdownFile, titleManual: true)
        store = try attachSharedSpaceMetadata(
            store: store,
            folderId: folder.id,
            config: SharedSpaceConfig(
                owner: "Akifulutas",
                repo: "phys",
                role: .editor,
                visibility: .public,
                lastSyncedCommitSha: "commit_base",
                status: .synced,
                language: "en"
            ),
            noteId: note.id,
            remote: SharedNoteRemote(path: "cardiac-cycle.md", baseBlobSha: GitBlobHash.sha1Hex(of: baseNote))
        )

        let suggestions = try await store.refreshSpaceSuggestions(folderId: folder.id)
        XCTAssertEqual(suggestions.count, 3)
        guard suggestions.count == 3 else { return }
        XCTAssertFalse(suggestions[0].hasConflict)
        XCTAssertTrue(suggestions[1].hasConflict)

        // Diff files load cleanly
        let diffFiles = try await store.loadSuggestionFiles(folderId: folder.id, suggestion: suggestions[0])
        XCTAssertEqual(diffFiles.count, 1)
        XCTAssertEqual(diffFiles[0].baseContent, baseNote)
        XCTAssertEqual(diffFiles[0].proposedContent, proposedNote)

        // 1. Accept (merge PR + pull)
        try await store.acceptSuggestion(folderId: folder.id, suggestion: suggestions[0], asSeparateNote: false)
        XCTAssertEqual(mergedPRs.current, [10])
        XCTAssertEqual(store.contentForNote(id: note.id), proposedNote)

        // 2. Decline (close PR)
        try await store.declineSuggestion(folderId: folder.id, suggestion: suggestions[2])
        XCTAssertTrue(closedPRs.current.contains(12))

        // 3. Accept conflicting suggestion as separate note (creates new note, closes PR, pushes)
        try await store.acceptSuggestion(folderId: folder.id, suggestion: suggestions[1], asSeparateNote: true)
        XCTAssertTrue(closedPRs.current.contains(11))
        XCTAssertNotNil(pushedSeparateNoteTitle.current)
        XCTAssertTrue(store.index.notes.contains(where: { $0.title.contains("(suggestion by student2)") }))
    }

    @MainActor
    func testAccountlessSuggestionFileExportAndDropParseRoundTrip() async throws {
        let pushedText = LockedBox<String?>(nil)
        let (initialStore, _, sessionID, _) = try makeMockStore(subDirectory: "phase3-offline-suggestion") { req in
            switch (req.method, req.url.path) {
            case ("GET", "/repos/Akifulutas/physiology-1/git/commits/head_1"):
                return mockJSONResponse(url: req.url, json: ["sha": "head_1", "message": "Init", "tree": ["sha": "tree_1"]])
            case ("POST", "/repos/Akifulutas/physiology-1/git/trees"):
                if let items = req.jsonObject()?["tree"] as? [[String: Any]],
                   let target = items.first(where: { ($0["path"] as? String) == "topics/cardiac-cycle.md" }) {
                    pushedText.withLock { $0 = target["content"] as? String }
                }
                return mockJSONResponse(url: req.url, status: 201, json: ["sha": "tree_2"])
            case ("POST", "/repos/Akifulutas/physiology-1/git/commits"):
                return mockJSONResponse(url: req.url, status: 201, json: ["sha": "head_2"])
            case ("PATCH", "/repos/Akifulutas/physiology-1/git/refs/heads/main"):
                return mockJSONResponse(url: req.url, json: ["object": ["sha": "head_2"]])
            default:
                return mockEmptyResponse(url: req.url, status: 404)
            }
        }
        defer { MockSharedSpacesURLProtocol.unregister(sessionID) }

        let originalWithUnknownKey = """
        ---
        title: Cardiac cycle
        type: lecture-notes
        custom_tag: exam-high-yield
        ---

        # Cardiac cycle

        Updated by guest student without GitHub account.
        """
        let baseContent = """
        ---
        title: Cardiac cycle
        type: lecture-notes
        custom_tag: exam-high-yield
        ---

        # Cardiac cycle

        Original content.
        """

        var store = initialStore
        let folder = store.createFolder(name: "Physiology 1")
        let note = store.createNote(in: folder.id, title: "Cardiac cycle", content: originalWithUnknownKey, kind: .markdownFile, titleManual: true)
        store = try attachSharedSpaceMetadata(
            store: store,
            folderId: folder.id,
            config: SharedSpaceConfig(
                owner: "Akifulutas",
                repo: "physiology-1",
                role: .editor,
                visibility: .public,
                lastSyncedCommitSha: "head_1",
                status: .synced,
                language: "en"
            ),
            noteId: note.id,
            remote: SharedNoteRemote(path: "topics/cardiac-cycle.md", baseBlobSha: GitBlobHash.sha1Hex(of: baseContent))
        )

        // Export suggestion file (works without GitHub account!)
        let exported = try XCTUnwrap(store.exportSuggestionFile(forNoteId: note.id, message: "Added preload formula"))
        XCTAssertEqual(exported.filename, "cardiac-cycle-suggestion.md")
        XCTAssertTrue(exported.content.contains("suggestion_for: Akifulutas/physiology-1/topics/cardiac-cycle.md"))
        XCTAssertTrue(exported.content.contains("suggestion_message: Added preload formula"))
        XCTAssertTrue(exported.content.contains("custom_tag: exam-high-yield"), "Export must preserve unknown frontmatter keys")

        // Restore note to base on Editor's side, then drop/import the exported .md file
        store.selectNote(note.id)
        store.updateActiveNoteContent(baseContent)
        store.flushPendingSaves()

        let dropFileURL = tempRoot.appendingPathComponent(exported.filename)
        try exported.content.write(to: dropFileURL, atomically: true, encoding: .utf8)

        let imported = try XCTUnwrap(store.importSuggestionFile(url: dropFileURL, intoFolderId: folder.id))
        XCTAssertTrue(imported.isOfflineFile)
        XCTAssertEqual(imported.targetPath, "topics/cardiac-cycle.md")
        XCTAssertEqual(imported.message, "Added preload formula")
        XCTAssertEqual(imported.files.count, 1)
        XCTAssertEqual(imported.files[0].baseContent, baseContent)
        XCTAssertEqual(imported.files[0].proposedContent, exported.content)

        // Editor accepts the imported suggestion file -> updates note and pushes
        try await store.acceptSuggestion(folderId: folder.id, suggestion: imported, asSeparateNote: false)
        XCTAssertEqual(store.contentForNote(id: note.id), exported.content)
        XCTAssertEqual(pushedText.current, exported.content)
    }

    // =========================================================================
    // MARK: - 5. Phase 4 Tests (EN/TR/DE Templates, Copy for AI, Paste AI)
    // =========================================================================

    @MainActor
    func testLocalizedTemplatesENTRDEIndexSummariesAndFourPrompts() throws {
        let notes = [
            SpaceIndexNoteEntry(
                path: "topics/cardiac-cycle.md",
                title: "Cardiac Cycle",
                content: "---\ntitle: Cardiac Cycle\ntype: exam-analysis\nstatus: reviewed\n---\n\n# Cardiac Cycle\n\nStroke volume depends on preload, afterload, and contractility.\n"
            ),
            SpaceIndexNoteEntry(
                path: "sources/final-2023.md",
                title: "Final 2023",
                content: "# Final 2023\n\nComplete question breakdown | Part A.\n"
            ),
        ]

        for lang in AppLanguage.allCases {
            let files = SpaceTemplates.initialSpaceFiles(
                name: "Physiology I",
                owner: "Akifulutas",
                repo: "physiology-1",
                language: lang,
                notes: notes
            )

            // Exact scaffold file set
            XCTAssertEqual(files.count, 8, "Initial space scaffold must contain 8 files for \(lang.rawValue)")
            let manifestRaw = try XCTUnwrap(files[".claritypad/space.json"])
            let manifest = try JSONDecoder().decode(SpaceManifest.self, from: Data(manifestRaw.utf8))
            XCTAssertEqual(manifest.schema, 1)
            XCTAssertEqual(manifest.name, "Physiology I")
            XCTAssertEqual(manifest.language, lang.rawValue)
            XCTAssertEqual(manifest.createdWith, "ClarityPad")
            XCTAssertEqual(manifest.noteTypes, SpaceNoteType.allCases.map(\.rawValue))

            let readme = try XCTUnwrap(files["README.md"])
            XCTAssertTrue(readme.contains("# Physiology I"))
            XCTAssertTrue(readme.contains("claritypad://space/gh/Akifulutas/physiology-1"))
            XCTAssertTrue(readme.contains("https://akifulutas.github.io/claritypad/#space=gh:Akifulutas/physiology-1"))

            let agents = try XCTUnwrap(files["AGENTS.md"])
            XCTAssertTrue(agents.contains("Physiology I"))
            XCTAssertTrue(agents.contains("INDEX.md"))
            XCTAssertTrue(agents.contains("lecture-notes | exam-analysis"))
            XCTAssertTrue(agents.contains("status: draft | needs-review | reviewed"))
            // Prompt-injection defense rule present in every language
            XCTAssertTrue(
                agents.contains("Prompt Injection") || agents.contains("İstem Enjeksiyonu") || agents.contains("Prompt-Injection"),
                "AGENTS.md in \(lang.rawValue) must include prompt-injection safety rule"
            )

            let indexMd = try XCTUnwrap(files["INDEX.md"])
            XCTAssertTrue(indexMd.contains("[Cardiac Cycle](topics/cardiac-cycle.md)"))
            XCTAssertTrue(indexMd.contains("exam-analysis"))
            XCTAssertTrue(indexMd.contains("reviewed"))
            XCTAssertTrue(indexMd.contains("Stroke volume depends on preload, afterload, and contractility."))
            XCTAssertTrue(indexMd.contains("Complete question breakdown \\| Part A."), "Pipe character must be escaped in Markdown table cell")

            for kind in SpacePromptKind.allCases {
                let prompt = try XCTUnwrap(files[kind.filePath], "Missing prompt \(kind.filePath) in \(lang.rawValue)")
                XCTAssertTrue(prompt.contains("Physiology I"))
                XCTAssertFalse(prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }

        // Verify EN / TR / DE actually produce distinct localized templates
        let enReadme = SpaceTemplates.readmeMarkdown(name: "Test", owner: "o", repo: "r", language: .english)
        let trReadme = SpaceTemplates.readmeMarkdown(name: "Test", owner: "o", repo: "r", language: .turkish)
        let deReadme = SpaceTemplates.readmeMarkdown(name: "Test", owner: "o", repo: "r", language: .german)
        XCTAssertNotEqual(enReadme, trReadme)
        XCTAssertNotEqual(enReadme, deReadme)
        XCTAssertNotEqual(trReadme, deReadme)
    }

    @MainActor
    func testCopyForAIPackTokenEstimateWarningCustomPromptsAndPasteAIOutput() throws {
        var store = LibraryStore(rootURL: tempRoot.appendingPathComponent("phase4-ai", isDirectory: true))
        defer { store.flushPendingSaves() }

        let folder = store.createFolder(name: "Physiology")
        let n1 = store.createNote(in: folder.id, title: "Cardiac Cycle", content: "# Cardiac Cycle\n\nPreload and afterload.\n", kind: .markdownFile, titleManual: true)
        let n2 = store.createNote(in: folder.id, title: "Renal", content: "# Renal\n\nGFR regulation.\n", kind: .markdownFile, titleManual: true)

        // Materialized dir with a custom prompt override
        let customSpaceDir = tempRoot.appendingPathComponent("mat-phys", isDirectory: true)
        let promptsDir = customSpaceDir.appendingPathComponent(".claritypad/prompts", isDirectory: true)
        try FileManager.default.createDirectory(at: promptsDir, withIntermediateDirectories: true)
        try "# Custom Course Prompt\nUse Turkish medical terms.\n".write(
            to: promptsDir.appendingPathComponent("contribute.md"),
            atomically: true,
            encoding: .utf8
        )

        store = try attachSharedSpaceMetadata(
            store: store,
            folderId: folder.id,
            config: SharedSpaceConfig(
                owner: "Akifulutas",
                repo: "physiology",
                role: .owner,
                visibility: .private,
                status: .synced,
                language: "en",
                localMaterializedPath: customSpaceDir.path
            ),
            noteRemotes: [
                n1.id: SharedNoteRemote(path: "cardiac-cycle.md"),
                n2.id: SharedNoteRemote(path: "renal.md"),
            ]
        )

        // 1. Copy for AI pack (all notes + subset)
        let fullPack = try XCTUnwrap(store.buildCopyForAIPack(folderId: folder.id))
        XCTAssertEqual(fullPack.includedNoteCount, 2)
        XCTAssertTrue(fullPack.markdown.contains("## FILE: AGENTS.md"))
        XCTAssertTrue(fullPack.markdown.contains("## FILE: INDEX.md"))
        XCTAssertTrue(fullPack.markdown.contains("## FILE: cardiac-cycle.md"))
        XCTAssertTrue(fullPack.markdown.contains("## FILE: renal.md"))
        XCTAssertEqual(fullPack.estimatedTokens, Int(ceil(Double(fullPack.markdown.count) / 4.0)))
        XCTAssertFalse(fullPack.exceedsRecommendedLimit)

        let singlePack = try XCTUnwrap(store.buildCopyForAIPack(folderId: folder.id, noteIds: [n1.id]))
        XCTAssertEqual(singlePack.includedNoteCount, 1)
        XCTAssertTrue(singlePack.markdown.contains("## FILE: cardiac-cycle.md"))
        XCTAssertFalse(singlePack.markdown.contains("## FILE: renal.md"))

        // 2. >150k token warning boundary
        let giantNote = String(repeating: "word ", count: 130_000) // 650,000 chars => ~162,500 tokens > 150,000
        let largePack = SpaceSyncEngine.buildCopyForAIPack(
            spaceName: "Giant",
            agentsMd: "# AGENTS",
            indexMd: "# INDEX",
            notes: [("giant.md", giantNote)]
        )
        XCTAssertGreaterThan(largePack.estimatedTokens, 150_000)
        XCTAssertTrue(largePack.exceedsRecommendedLimit)

        // 3. Prompts menu loads customized disk prompt + built-in fallback for remaining 3
        let prompts = store.promptsForSpace(folderId: folder.id)
        XCTAssertEqual(prompts.count, 4)
        let customContribute = try XCTUnwrap(prompts.first(where: { $0.id == "contribute" }))
        XCTAssertTrue(customContribute.content.contains("Custom Course Prompt"))

        // 4. Paste AI output frontmatter detection
        let aiOutput = """
        ---
        title: Neurophysiology — Synapses
        type: exam-analysis
        course: Physiology
        status: needs-review
        generated_with: Claude
        ---

        # Neurophysiology — Synapses

        Action potentials trigger neurotransmitter release.
        """
        let draft = SpaceSyncEngine.parsePastedAIOutput(aiOutput)
        XCTAssertTrue(draft.hasFrontmatter)
        XCTAssertEqual(draft.title, "Neurophysiology — Synapses")
        XCTAssertEqual(draft.noteType, .examAnalysis)
        XCTAssertEqual(draft.status, .needsReview)
        XCTAssertEqual(draft.suggestedFilename, "neurophysiology-synapses.md")

        let pastedNote = store.pasteAIOutputAsNote(aiOutput, inFolderId: folder.id)
        XCTAssertEqual(pastedNote.title, "Neurophysiology — Synapses")
        XCTAssertEqual(pastedNote.sourceFileName, "neurophysiology-synapses.md")
        XCTAssertEqual(store.contentForNote(id: pastedNote.id), aiOutput)

        // Plain Markdown without frontmatter also pastes cleanly
        let plainDraft = SpaceSyncEngine.parsePastedAIOutput("# Acid-Base Balance\n\nHenderson-Hasselbalch equation.")
        XCTAssertFalse(plainDraft.hasFrontmatter)
        XCTAssertEqual(plainDraft.title, "Acid-Base Balance")
        XCTAssertNil(plainDraft.noteType)
    }

    // =========================================================================
    // MARK: - 6. Zero Git Jargon Localization Guard (EN / TR / DE)
    // =========================================================================

    func testZeroGitJargonAcrossAllSharedSpacesLocalizedStringsAndErrors() throws {
        // Forbidden Git jargon regex (whole-word, case-insensitive).
        // Note: "GitHub" (as in allowed sign-in "GitHub account" / "GitHub hesabı" / "GitHub-Konto")
        // does NOT match `\bgit\b` because `h` follows `t`.
        let forbiddenGitPattern = #"\b(git|commit|commits|push|pushes|pushed|pull|pulls|pulled|branch|branches|merge|merges|merged|pull\s+request|pull\s+requests|pr|prs|fork|forks|forked|repo|repos|repository|repositories|sha|sha1)\b"#
        let gitRegex = try NSRegularExpression(pattern: forbiddenGitPattern, options: [.caseInsensitive])

        // §3 rule: "token" must not appear in primary UI ("access token" / "Zugriffstoken" allowed ONLY
        // inside "Other sign-in options", i.e. `.tokenPlaceholder`).
        let forbiddenTokenPattern = #"\b(tokens?|zugriffstoken)\b"#
        let tokenRegex = try NSRegularExpression(pattern: forbiddenTokenPattern, options: [.caseInsensitive])

        func assertNoGitJargon(_ text: String, context: String, allowAccessToken: Bool = false) {
            // Strip explicitly permitted GitHub account / device URL phrases before auditing
            let scrubbed = text
                .replacingOccurrences(of: "github.com/login/device", with: "", options: .caseInsensitive)
                .replacingOccurrences(of: "GitHub account", with: "", options: .caseInsensitive)
                .replacingOccurrences(of: "GitHub hesabı", with: "", options: .caseInsensitive)
                .replacingOccurrences(of: "GitHub hesabıyla", with: "", options: .caseInsensitive)
                .replacingOccurrences(of: "GitHub hesabınıza", with: "", options: .caseInsensitive)
                .replacingOccurrences(of: "GitHub hesabınızı", with: "", options: .caseInsensitive)
                .replacingOccurrences(of: "GitHub hesabında", with: "", options: .caseInsensitive)
                .replacingOccurrences(of: "GitHub hesabınızda", with: "", options: .caseInsensitive)
                .replacingOccurrences(of: "GitHub-Konto", with: "", options: .caseInsensitive)
                .replacingOccurrences(of: "GitHub-Kontos", with: "", options: .caseInsensitive)
                .replacingOccurrences(of: "GitHub", with: "", options: .caseInsensitive)

            let range = NSRange(scrubbed.startIndex..<scrubbed.endIndex, in: scrubbed)
            if let match = gitRegex.firstMatch(in: scrubbed, options: [], range: range),
               let swiftRange = Range(match.range, in: scrubbed) {
                XCTFail("Forbidden Git jargon '\(scrubbed[swiftRange])' found in \(context): \"\(text)\"")
            }

            if !allowAccessToken {
                if let match = tokenRegex.firstMatch(in: scrubbed, options: [], range: range),
                   let swiftRange = Range(match.range, in: scrubbed) {
                    XCTFail("Forbidden primary-UI token wording '\(scrubbed[swiftRange])' found in \(context): \"\(text)\"")
                }
            }
        }

        // 1. Audit EVERY key in ClarityL10n.Key from `.sharedHeader` onward across EN, TR, DE
        let sharedStartIdx = try XCTUnwrap(ClarityL10n.Key.allCases.firstIndex(of: .sharedHeader))
        let sharedKeys = Array(ClarityL10n.Key.allCases[sharedStartIdx...])
        XCTAssertGreaterThanOrEqual(sharedKeys.count, 130, "Expected full Shared Folders + UX-1 localization catalog")

        for key in sharedKeys {
            for language in AppLanguage.allCases {
                let value = ClarityL10n.string(for: key, language: language)
                XCTAssertFalse(
                    value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    "Empty translation for key '\(key.rawValue)' in \(language.rawValue)"
                )
                assertNoGitJargon(
                    value,
                    context: "ClarityL10n.Key.\(key.rawValue) [\(language.rawValue)]",
                    allowAccessToken: key == .tokenPlaceholder
                )
            }
        }

        // 2. Audit parameterized Shared Folder localization helpers, Menu Bar spec, prompts & guide across EN, TR, DE
        let suite = try TemporaryDefaults("JargonAudit")
        defer { suite.remove() }
        let l10n = ClarityL10n(defaults: suite.defaults)
        for language in AppLanguage.allCases {
            l10n.language = language
            for type in SpaceNoteType.allCases {
                assertNoGitJargon(l10n.spaceNoteTypeLabel(rawKey: type.rawValue), context: "spaceNoteTypeLabel(\(type.rawValue)) [\(language.rawValue)]")
            }
            for status in SpaceNoteStatus.allCases {
                assertNoGitJargon(l10n.spaceNoteStatusLabel(rawKey: status.rawValue), context: "spaceNoteStatusLabel(\(status.rawValue)) [\(language.rawValue)]")
            }
            for role in ["reader", "contributor", "editor", "owner", "invited", "no_access"] {
                assertNoGitJargon(l10n.spaceRoleLabel(rawKey: role), context: "spaceRoleLabel(\(role)) [\(language.rawValue)]")
            }
            for syncStatus in ["synced", "syncing", "offline", "attention"] {
                assertNoGitJargon(l10n.spaceSyncStatusLabel(rawKey: syncStatus), context: "spaceSyncStatusLabel(\(syncStatus)) [\(language.rawValue)]")
            }
            assertNoGitJargon(l10n.signedInAs("alice"), context: "signedInAs [\(language.rawValue)]")
            assertNoGitJargon(l10n.askOwnerToAdd("alice"), context: "askOwnerToAdd [\(language.rawValue)]")
            assertNoGitJargon(l10n.externalChangesBanner(1), context: "externalChangesBanner(1) [\(language.rawValue)]")
            assertNoGitJargon(l10n.externalChangesBanner(5), context: "externalChangesBanner(5) [\(language.rawValue)]")
            assertNoGitJargon(l10n.approxTokens(42_000), context: "approxTokens [\(language.rawValue)]")
            assertNoGitJargon(l10n.approxWordsOfContext(12_000), context: "approxWordsOfContext [\(language.rawValue)]")
            assertNoGitJargon(l10n.promptCopied("Write a note"), context: "promptCopied [\(language.rawValue)]")
            assertNoGitJargon(l10n.pastedAIOutputCreated("Cardiac Cycle"), context: "pastedAIOutputCreated [\(language.rawValue)]")
            assertNoGitJargon(l10n.invitedBy("ali"), context: "invitedBy [\(language.rawValue)]")
            assertNoGitJargon(l10n.selectedChangesCount(2, total: 5), context: "selectedChangesCount [\(language.rawValue)]")
            assertNoGitJargon(l10n.shareDialogTitle(for: "Physiology"), context: "shareDialogTitle [\(language.rawValue)]")
            assertNoGitJargon(l10n.lastEditedBy(name: "Ali", time: "5 min ago"), context: "lastEditedBy [\(language.rawValue)]")
            assertNoGitJargon(l10n.notesChangedSinceLastVisit(3), context: "notesChangedSinceLastVisit [\(language.rawValue)]")
            assertNoGitJargon(l10n.bothVersionsKept(by: "Ali"), context: "bothVersionsKept [\(language.rawValue)]")
            assertNoGitJargon(l10n.keepOthersVersion("Ali"), context: "keepOthersVersion [\(language.rawValue)]")
            assertNoGitJargon(l10n.conflictCopyTitle(title: "Cardiac", author: "Ali", date: "2026-12-02"), context: "conflictCopyTitle [\(language.rawValue)]")
            assertNoGitJargon(l10n.reviewSuggestionsMenuTitle(2), context: "reviewSuggestionsMenuTitle [\(language.rawValue)]")
            assertNoGitJargon(l10n.leaveFolderConfirmMessage("Physiology"), context: "leaveFolderConfirmMessage [\(language.rawValue)]")
            assertNoGitJargon(l10n.stopSharingConfirmMessage("Physiology"), context: "stopSharingConfirmMessage [\(language.rawValue)]")

            for kind in SpacePromptKind.allCases {
                assertNoGitJargon(kind.displayName(language: language), context: "SpacePromptKind.displayName(\(kind.rawValue)) [\(language.rawValue)]")
                assertNoGitJargon(kind.summary(language: language), context: "SpacePromptKind.summary(\(kind.rawValue)) [\(language.rawValue)]")
                assertNoGitJargon(l10n.spacePromptDisplayName(fileName: "\(kind.rawValue).md"), context: "spacePromptDisplayName(\(kind.rawValue)) [\(language.rawValue)]")
            }
            for item in ClarityAppMenuItem.allCases {
                assertNoGitJargon(ClarityAppMenuSpec.title(item, language: language), context: "ClarityAppMenuSpec.\(item.rawValue) [\(language.rawValue)]")
            }
            let guide = SpaceTemplates.gettingStartedGuideMarkdown(language: language)
            assertNoGitJargon(guide.title, context: "gettingStartedGuide.title [\(language.rawValue)]")
            assertNoGitJargon(guide.content, context: "gettingStartedGuide.content [\(language.rawValue)]")
        }

        // 3. Audit all SharedSpaceError user-facing descriptions & raw API jargon scrubbing
        let errorSamples: [SharedSpaceError] = [
            .featureDisabled,
            .notConfigured,
            .notSignedIn,
            .unauthorized,
            .forbidden("Pull request is not mergeable on branch main"),
            .notFound("Repository not found for git ref"),
            .rateLimited(resetAt: Date().addingTimeInterval(180)),
            .invitationLimitReached,
            .nonFastForward,
            .fileTooLarge(path: "big.md", bytes: 2_000_000),
            .invalidPath("../bad.md"),
            .invalidJoinLink,
            .deviceFlowExpired,
            .deviceFlowDenied,
            .cancelled,
            .offline,
            .noMaterializedParentDirectory,
            .networkError("Failed to push commit SHA to fork"),
            .unexpectedResponse(422, "Update is not a fast forward reference"),
        ]
        for err in errorSamples {
            let description = try XCTUnwrap(err.errorDescription)
            assertNoGitJargon(description, context: "SharedSpaceError.\(err)")
        }
    }

    // =========================================================================
    // MARK: - 7. UX-1 Vocabulary (§3), No Legacy "Space" Noun, Safe Leave/Stop & Menus (§4.5–§4.7)
    // =========================================================================

    func testUX1VocabularyCompletenessAndNoLegacySpaceNounInUIStringsAndTemplates() throws {
        // 1. Exact §3 Vocabulary Table verification across EN / TR / DE
        let expectedSection3Table: [(ClarityL10n.Key, en: String, tr: String, de: String)] = [
            (.share, "Share", "Paylaş", "Teilen"),
            (.sharedHeader, "Shared", "Paylaşılanlar", "Geteilt"),
            (.space, "Shared folder", "Paylaşılan klasör", "Geteilter Ordner"),
            (.newSharedFolder, "New Shared Project…", "Yeni Paylaşılan Proje…", "Neues geteiltes Projekt…"),
            (.joinASpace, "Open Invite Link…", "Davet Bağlantısını Aç…", "Einladungslink öffnen…"),
            (.invitePersonPlaceholder, "Add people (GitHub username or e-mail)", "Kişi ekle (GitHub kullanıcı adı veya e-posta)", "Personen hinzufügen (GitHub-Name oder E-Mail)"),
            (.peopleWithAccess, "People with access", "Erişimi olan kişiler", "Personen mit Zugriff"),
            (.roleOwner, "Owner", "Sahibi", "Eigentümer"),
            (.roleEditor, "Can edit", "Düzenleyebilir", "Kann bearbeiten"),
            (.roleInvited, "Invited", "Davet edildi", "Eingeladen"),
            (.generalAccess, "General access", "Genel erişim", "Allgemeiner Zugriff"),
            (.onlyInvited, "Only people added", "Yalnızca eklenen kişiler", "Nur hinzugefügte Personen"),
            (.anyoneWithLink, "Anyone with the link can view", "Bağlantıya sahip herkes görüntüleyebilir", "Jeder mit dem Link kann ansehen"),
            (.anyoneHint, "Signed-in visitors can suggest changes", "Giriş yapanlar değişiklik önerebilir", "Angemeldete können Änderungen vorschlagen"),
            (.copyLink, "Copy link", "Bağlantıyı kopyala", "Link kopieren"),
            (.done, "Done", "Bitti", "Fertig"),
            (.linkCopied, "Link copied", "Bağlantı kopyalandı", "Link kopiert"),
            (.shareVia, "Share via…", "Şununla paylaş…", "Teilen über…"),
            (.requestAccess, "Request access", "Erişim iste", "Zugriff anfordern"),
            (.addToMyLibrary, "Add to my notes", "Notlarıma ekle", "Zu meinen Notizen"),
            (.joinFolder, "Join folder", "Klasöre katıl", "Ordner beitreten"),
            (.openSpace, "Open", "Aç", "Öffnen"),
            (.modeEditing, "Editing", "Düzenleme", "Bearbeiten"),
            (.modeSuggesting, "Suggesting", "Öneride bulunma", "Vorschlagen"),
            (.modeViewing, "Viewing", "Görüntüleme", "Ansehen"),
            (.tabSuggestions, "Suggestions", "Öneriler", "Vorschläge"),
            (.reviewSuggestion, "Review", "İncele", "Prüfen"),
            (.acceptSuggestion, "Accept", "Kabul et", "Annehmen"),
            (.declineSuggestion, "Reject", "Reddet", "Ablehnen"),
            (.sendSuggestion, "Send suggestion", "Öneriyi gönder", "Vorschlag senden"),
            (.versionHistory, "Version History", "Sürüm Geçmişi", "Versionsverlauf"),
            (.restoreThisVersion, "Restore this version", "Bu sürümü geri yükle", "Diese Version wiederherstellen"),
            (.syncStatusSaved, "Saved", "Kaydedildi", "Gespeichert"),
            (.syncStatusSynced, "Synced", "Eşitlendi", "Synchronisiert"),
            (.syncStatusSyncing, "Syncing…", "Eşitleniyor…", "Wird synchronisiert…"),
            (.syncStatusOffline, "Offline — saved on this device", "Çevrimdışı — bu cihaza kaydedildi", "Offline — auf diesem Gerät gespeichert"),
            (.syncStatusAttention, "Check needed", "Kontrol gerekiyor", "Bitte prüfen"),
            (.showChanges, "Show changes", "Değişiklikleri göster", "Änderungen anzeigen"),
            (.leaveFolder, "Leave Folder…", "Klasörden Ayrıl…", "Ordner verlassen…"),
            (.stopSharing, "Stop Sharing…", "Paylaşımı Durdur…", "Freigabe beenden…"),
            (.useWithAI, "Use with AI", "Yapay zekâ ile kullan", "Mit KI verwenden"),
            (.copyForAI, "Copy content", "İçeriği kopyala", "Inhalt kopieren"),
            (.promptsMenu, "Ready-made prompts", "Hazır komutlar", "Fertige Prompts"),
            (.pasteAIOutputAsNote, "Paste AI answer as new note", "Yapay zekâ cevabını yeni not olarak yapıştır", "KI-Antwort als neue Notiz einfügen"),
            (.copyFolderPath, "Copy path", "Yolu kopyala", "Pfad kopieren"),
            (.sendCopy, "Send a Copy", "Kopya Gönder", "Kopie senden"),
            (.continueGitHub, "Continue with GitHub", "GitHub ile devam et", "Mit GitHub fortfahren"),
            (.noAccount, "No GitHub account? Create one free (1 min)", "GitHub hesabın yok mu? Ücretsiz oluştur (1 dk)", "Kein GitHub-Konto? Kostenlos erstellen (1 Min.)"),
            (.whyGitHub, "Why GitHub?", "Neden GitHub?", "Warum GitHub?"),
            (.whyGitHubBody, "Your shared notes are stored free and private in your own GitHub account. ClarityPad has no servers and never sees your notes.", "Paylaşılan notların kendi GitHub hesabında ücretsiz ve gizli saklanır. ClarityPad'in sunucusu yoktur, notlarını görmez.", "Deine geteilten Notizen liegen kostenlos und privat in deinem eigenen GitHub-Konto. ClarityPad hat keine Server und sieht deine Notizen nie."),
            (.codeCopied, "Code copied — paste it on the GitHub page", "Kod kopyalandı — GitHub sayfasına yapıştır", "Code kopiert — auf der GitHub-Seite einfügen"),
            (.waitingForAuthorization, "Waiting for GitHub…", "GitHub bekleniyor…", "Warte auf GitHub…"),
            (.otherSignIn, "Other sign-in options", "Diğer giriş seçenekleri", "Weitere Anmeldeoptionen"),
        ]

        for row in expectedSection3Table {
            XCTAssertEqual(ClarityL10n.string(for: row.0, language: .english), row.en, "EN §3 mismatch for \(row.0.rawValue)")
            XCTAssertEqual(ClarityL10n.string(for: row.0, language: .turkish), row.tr, "TR §3 mismatch for \(row.0.rawValue)")
            XCTAssertEqual(ClarityL10n.string(for: row.0, language: .german), row.de, "DE §3 mismatch for \(row.0.rawValue)")
        }

        // Verify parameterized §3 templates across EN / TR / DE
        let suite = try TemporaryDefaults("UX1Vocab")
        defer { suite.remove() }
        let l10n = ClarityL10n(defaults: suite.defaults)

        l10n.language = .english
        XCTAssertEqual(l10n.shareDialogTitle(for: "Physiology"), "Share \"Physiology\"")
        XCTAssertEqual(l10n.lastEditedBy(name: "Ali", time: "5 min ago"), "Last edited by Ali · 5 min ago")
        XCTAssertEqual(l10n.notesChangedSinceLastVisit(3), "3 notes changed since your last visit")
        XCTAssertEqual(l10n.bothVersionsKept(by: "Ali"), "Ali edited this at the same time. Both versions were kept.")
        XCTAssertEqual(l10n.keepOthersVersion("Ali"), "Keep Ali's")
        XCTAssertEqual(l10n.conflictCopyTitle(title: "Cardiac", author: "Ali", date: "2026-12-02"), "Cardiac (Ali's copy, 2026-12-02)")
        XCTAssertEqual(l10n.signedInAs("levent"), "Signed in as @levent")

        l10n.language = .turkish
        XCTAssertEqual(l10n.shareDialogTitle(for: "Fizyoloji"), "\"Fizyoloji\" klasörünü paylaş")
        XCTAssertEqual(l10n.lastEditedBy(name: "Ali", time: "5 dk önce"), "Son düzenleyen: Ali · 5 dk önce")
        XCTAssertEqual(l10n.notesChangedSinceLastVisit(3), "Son ziyaretinden beri 3 not değişti")
        XCTAssertEqual(l10n.bothVersionsKept(by: "Ali"), "Ali bu notu aynı anda düzenledi. İki sürüm de saklandı.")
        XCTAssertEqual(l10n.keepOthersVersion("Ali"), "Ali sürümünü tut")
        XCTAssertEqual(l10n.conflictCopyTitle(title: "Kalp", author: "Ali", date: "2026-12-02"), "Kalp (Ali kopyası, 2026-12-02)")
        XCTAssertEqual(l10n.signedInAs("levent"), "@levent olarak giriş yapıldı")

        l10n.language = .german
        XCTAssertEqual(l10n.shareDialogTitle(for: "Physiologie"), "\u{201E}Physiologie\u{201C} teilen")
        XCTAssertEqual(l10n.lastEditedBy(name: "Ali", time: "vor 5 Min."), "Zuletzt bearbeitet von Ali · vor 5 Min.")
        XCTAssertEqual(l10n.notesChangedSinceLastVisit(3), "3 Notizen seit deinem letzten Besuch geändert")
        XCTAssertEqual(l10n.bothVersionsKept(by: "Ali"), "Ali hat gleichzeitig bearbeitet. Beide Versionen wurden behalten.")
        XCTAssertEqual(l10n.keepOthersVersion("Ali"), "Version von Ali behalten")
        XCTAssertEqual(l10n.conflictCopyTitle(title: "Herz", author: "Ali", date: "2026-12-02"), "Herz (Kopie von Ali, 2026-12-02)")
        XCTAssertEqual(l10n.signedInAs("levent"), "Angemeldet als @levent")

        // 2. Assert ZERO legacy "Space" / "Ortak Alan" / "Alan" / "Geteilter Bereich" / "Bereich" in ALL UI strings
        let forbiddenLegacyNounPattern = #"\b(spaces?|ortak\s+alan\w*|alan(ı|ın|ına|ında|ından|lar|ları|ların|lara|larda|lardan)?|geteilte[rn]?\s+bereich\w*|bereich\w*)\b"#
        let legacyRegex = try NSRegularExpression(pattern: forbiddenLegacyNounPattern, options: [.caseInsensitive])

        func assertNoLegacySpaceNoun(_ text: String, context: String) {
            // Strip machine URLs / filenames if inspecting generated Markdown templates
            let scrubbed = text
                .replacingOccurrences(of: "claritypad://space/gh/", with: "", options: .caseInsensitive)
                .replacingOccurrences(of: "#space=gh:", with: "", options: .caseInsensitive)
                .replacingOccurrences(of: ".claritypad/space.json", with: "", options: .caseInsensitive)
                .replacingOccurrences(of: "lint-space.md", with: "", options: .caseInsensitive)
                .replacingOccurrences(of: "claritypad-space", with: "", options: .caseInsensitive)
            let range = NSRange(scrubbed.startIndex..<scrubbed.endIndex, in: scrubbed)
            if let match = legacyRegex.firstMatch(in: scrubbed, options: [], range: range),
               let swiftRange = Range(match.range, in: scrubbed) {
                XCTFail("Legacy noun '\(scrubbed[swiftRange])' found in \(context): \"\(text)\"")
            }
        }

        let sharedStartIdx = try XCTUnwrap(ClarityL10n.Key.allCases.firstIndex(of: .sharedHeader))
        for key in ClarityL10n.Key.allCases[sharedStartIdx...] {
            for lang in AppLanguage.allCases {
                assertNoLegacySpaceNoun(
                    ClarityL10n.string(for: key, language: lang),
                    context: "ClarityL10n.Key.\(key.rawValue) [\(lang.rawValue)]"
                )
            }
        }

        for lang in AppLanguage.allCases {
            l10n.language = lang
            assertNoLegacySpaceNoun(l10n.askOwnerToAdd("ali"), context: "askOwnerToAdd [\(lang.rawValue)]")
            assertNoLegacySpaceNoun(l10n.leaveFolderConfirmMessage("Physiology"), context: "leaveFolderConfirmMessage [\(lang.rawValue)]")
            assertNoLegacySpaceNoun(l10n.stopSharingConfirmMessage("Physiology"), context: "stopSharingConfirmMessage [\(lang.rawValue)]")
            assertNoLegacySpaceNoun(l10n.approxWordsOfContext(12_000), context: "approxWordsOfContext [\(lang.rawValue)]")
            for item in ClarityAppMenuItem.allCases {
                assertNoLegacySpaceNoun(ClarityAppMenuSpec.title(item, language: lang), context: "ClarityAppMenuSpec.\(item.rawValue) [\(lang.rawValue)]")
            }
            for kind in SpacePromptKind.allCases {
                assertNoLegacySpaceNoun(kind.displayName(language: lang), context: "SpacePromptKind.displayName(\(kind.rawValue)) [\(lang.rawValue)]")
                assertNoLegacySpaceNoun(kind.summary(language: lang), context: "SpacePromptKind.summary(\(kind.rawValue)) [\(lang.rawValue)]")
            }

            // Human-facing sentences in generated README.md, AGENTS.md, INDEX.md, prompts & guide
            let files = SpaceTemplates.initialSpaceFiles(
                name: "Physiology",
                owner: "Akifulutas",
                repo: "physiology",
                language: lang,
                notes: []
            )
            for (path, content) in files where path != ".claritypad/space.json" {
                assertNoLegacySpaceNoun(content, context: "SpaceTemplates[\(path)] [\(lang.rawValue)]")
            }
            let guide = SpaceTemplates.gettingStartedGuideMarkdown(language: lang)
            assertNoLegacySpaceNoun(guide.title, context: "gettingStartedGuide.title [\(lang.rawValue)]")
            assertNoLegacySpaceNoun(guide.content, context: "gettingStartedGuide.content [\(lang.rawValue)]")
        }

        let errors: [SharedSpaceError] = [
            .featureDisabled, .notConfigured, .notSignedIn, .unauthorized,
            .forbidden("Forbidden"), .notFound("Missing"), .rateLimited(resetAt: nil),
            .invitationLimitReached, .nonFastForward, .fileTooLarge(path: "a.md", bytes: 2_000_000),
            .invalidPath("a"), .invalidJoinLink, .deviceFlowExpired, .deviceFlowDenied,
            .cancelled, .offline, .noMaterializedParentDirectory,
            .networkError("Connection failed"), .unexpectedResponse(500, "Server error"),
        ]
        for err in errors {
            assertNoLegacySpaceNoun(try XCTUnwrap(err.errorDescription), context: "SharedSpaceError.\(err)")
        }
    }

    @MainActor
    func testSharedFolderCannotBeDeletedAndLeaveStopSharingNeverDeleteRepository() async throws {
        // 1. Source-level UI guard: shared folder context menu & hover button NEVER show Delete Folder
        let viewsDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("ClarityPad/Views")
        let foldersViewSource = try String(
            contentsOf: viewsDir.appendingPathComponent("LibraryFoldersColumnView.swift"),
            encoding: .utf8
        )
        let menuEngineSource = try String(
            contentsOf: viewsDir.appendingPathComponent("SidebarContextMenu.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(
            foldersViewSource.contains("ProjectFolderOutlineIcon("),
            "Unified Projects tree must render custom open/closed folder outline icons"
        )
        XCTAssertTrue(
            foldersViewSource.contains("return shared.role == .owner ? .stopSharing : .leaveFolder"),
            "LibraryFolderDestructiveAction must resolve shared folders strictly to .stopSharing (owner) or .leaveFolder (member)"
        )
        if let ctxRange = menuEngineSource.range(of: "if isSharedSpacesEnabled && folder.isSharedSpace {"),
           let elseRange = menuEngineSource.range(of: "} else if folder.isLinkedFinderProject {", range: ctxRange.upperBound..<menuEngineSource.endIndex) {
            let sharedMenuBlock = String(menuEngineSource[ctxRange.upperBound..<elseRange.lowerBound])
            XCTAssertFalse(
                sharedMenuBlock.contains("l10n[.deleteFolder]"),
                "Shared folder context menu MUST NEVER render Delete Folder button"
            )
            XCTAssertTrue(sharedMenuBlock.contains("l10n[.stopSharing]"), "Owner shared folder menu must handle stopSharing")
            XCTAssertTrue(sharedMenuBlock.contains("l10n[.leaveFolder]"), "Member shared folder menu must handle leaveFolder")
            XCTAssertTrue(sharedMenuBlock.contains("l10n[.useWithAI]"), "Shared folder menu must group AI actions under Use with AI")
            XCTAssertTrue(sharedMenuBlock.contains("sortBySubmenu("), "Shared folder menu must include Sort by submenu")
        } else {
            XCTFail("Could not inspect shared folder branch in SidebarContextMenu.swift")
        }

        let notesViewSource = try String(
            contentsOf: viewsDir.appendingPathComponent("LibraryNotesColumnView.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(notesViewSource.contains("l10n[.useWithAI]"), "Note context menu must include Use with AI submenu (§4.5)")
        XCTAssertTrue(notesViewSource.contains("l10n[.sendCopy]"), "Note context menu must include Send a Copy submenu (§4.5)")

        // 2. Store-level protection + member Leave Folder (best-effort self-removal, NEVER calls DELETE /repos/{o}/{r})
        let memberRemovedSelf = LockedBox(false)
        let repoDeleteAttempted = LockedBox(false)
        let (initialMemberStore, _, memberSessionID, _) = try makeMockStore(
            subDirectory: "ux1-leave-folder",
            account: GitHubAccountSession(login: "medstudent", name: "Student", avatarURL: nil, scopes: ["repo"], isPublicOnly: false)
        ) { req in
            if req.method == "DELETE" && req.url.path == "/repos/Akifulutas/phys" {
                repoDeleteAttempted.withLock { $0 = true }
                XCTFail("Leave Folder MUST NEVER delete a repository on GitHub")
            }
            switch (req.method, req.url.path) {
            case ("GET", "/user"):
                return mockJSONResponse(url: req.url, json: ["login": "medstudent", "name": "Student"])
            case ("DELETE", "/repos/Akifulutas/phys/collaborators/medstudent"):
                memberRemovedSelf.withLock { $0 = true }
                return mockEmptyResponse(url: req.url, status: 204)
            default:
                return mockEmptyResponse(url: req.url, status: 404)
            }
        }
        defer { MockSharedSpacesURLProtocol.unregister(memberSessionID) }

        var memberStore = initialMemberStore
        _ = memberStore.createFolder(name: "Notes")
        let shared = memberStore.createFolder(name: "Physiology")
        _ = memberStore.createNote(in: shared.id, title: "Cardiac Cycle", content: "# Cardiac Cycle\nNotes")
        memberStore = try attachSharedSpaceMetadata(
            store: memberStore,
            folderId: shared.id,
            config: SharedSpaceConfig(owner: "Akifulutas", repo: "phys", role: .editor, visibility: .private)
        )

        // Delete protection MUST refuse deleting shared folders
        XCTAssertFalse(memberStore.canDeleteFolder(shared.id), "Shared folders must never be deletable via deleteFolder")
        XCTAssertFalse(memberStore.deleteFolder(shared.id))
        XCTAssertTrue(memberStore.index.folders.contains(where: { $0.id == shared.id }))

        // Leave Folder succeeds cleanly, removes local copy, never deletes remote repo
        let didLeave = try await memberStore.leaveSharedFolder(folderId: shared.id)
        XCTAssertTrue(didLeave)
        XCTAssertTrue(memberRemovedSelf.current)
        XCTAssertFalse(repoDeleteAttempted.current)
        XCTAssertFalse(memberStore.index.folders.contains(where: { $0.id == shared.id }))
        XCTAssertTrue(memberStore.index.folders.contains(where: { $0.name == "Notes" }))

        // 3. Owner Stop Sharing (sets private, removes collaborators & invites, keeps owner & local notes, NEVER deletes repo)
        let patchedPrivate = LockedBox(false)
        let removedCollab = LockedBox<[String]>([])
        let cancelledInvites = LockedBox<[Int]>([])
        let ownerRepoDeleteAttempted = LockedBox(false)
        let (initialOwnerStore, _, ownerSessionID, _) = try makeMockStore(subDirectory: "ux1-stop-sharing") { req in
            if req.method == "DELETE" && req.url.path == "/repos/Akifulutas/phys" {
                ownerRepoDeleteAttempted.withLock { $0 = true }
                XCTFail("Stop Sharing MUST NEVER delete a repository on GitHub")
            }
            switch (req.method, req.url.path) {
            case ("PATCH", "/repos/Akifulutas/phys"):
                if req.jsonObject()?["private"] as? Bool == true {
                    patchedPrivate.withLock { $0 = true }
                }
                return mockJSONResponse(url: req.url, json: [
                    "id": 100,
                    "name": "phys",
                    "full_name": "Akifulutas/phys",
                    "owner": ["login": "Akifulutas"],
                    "private": true,
                    "default_branch": "main",
                    "permissions": ["admin": true, "maintain": true, "push": true, "pull": true],
                ])
            case ("GET", "/repos/Akifulutas/phys/collaborators"):
                return mockJSONResponse(url: req.url, json: [
                    ["id": 1, "login": "Akifulutas", "permissions": ["admin": true, "push": true, "pull": true]],
                    ["id": 2, "login": "ali", "permissions": ["admin": false, "push": true, "pull": true]],
                ])
            case ("GET", "/repos/Akifulutas/phys/invitations"):
                return mockJSONResponse(url: req.url, json: [
                    ["id": 808, "invitee": ["id": 3, "login": "zeynep"], "created_at": "2026-12-02T05:00:00Z"],
                ])
            case ("DELETE", "/repos/Akifulutas/phys/collaborators/ali"):
                removedCollab.withLock { $0.append("ali") }
                return mockEmptyResponse(url: req.url, status: 204)
            case ("DELETE", "/repos/Akifulutas/phys/invitations/808"):
                cancelledInvites.withLock { $0.append(808) }
                return mockEmptyResponse(url: req.url, status: 204)
            default:
                return mockEmptyResponse(url: req.url, status: 404)
            }
        }
        defer { MockSharedSpacesURLProtocol.unregister(ownerSessionID) }

        var ownerStore = initialOwnerStore
        let ownerFolder = ownerStore.createFolder(name: "Physiology")
        let ownerNote = ownerStore.createNote(in: ownerFolder.id, title: "Cardiac Cycle", content: "# Cardiac\nKeep safe.")
        ownerStore = try attachSharedSpaceMetadata(
            store: ownerStore,
            folderId: ownerFolder.id,
            config: SharedSpaceConfig(owner: "Akifulutas", repo: "phys", role: .owner, visibility: .public),
            noteId: ownerNote.id,
            remote: SharedNoteRemote(path: "cardiac.md", baseBlobSha: "abc123")
        )

        let stopped = try await ownerStore.stopSharingFolder(folderId: ownerFolder.id)
        XCTAssertTrue(stopped)
        XCTAssertTrue(patchedPrivate.current)
        XCTAssertEqual(removedCollab.current, ["ali"])
        XCTAssertEqual(cancelledInvites.current, [808])
        XCTAssertFalse(ownerRepoDeleteAttempted.current)
        XCTAssertEqual(ownerStore.sharedSpace(forFolderId: ownerFolder.id)?.visibility, .private)
        XCTAssertEqual(ownerStore.contentForNote(id: ownerNote.id), "# Cardiac\nKeep safe.")

        // 4. Keep as local copy makes zero network calls and detaches metadata cleanly
        let countBeforeDetach = MockSharedSpacesURLProtocol.recordedRequests(for: ownerSessionID).count
        XCTAssertTrue(ownerStore.keepSharedFolderAsLocalCopy(folderId: ownerFolder.id))
        XCTAssertEqual(MockSharedSpacesURLProtocol.recordedRequests(for: ownerSessionID).count, countBeforeDetach)
        XCTAssertNil(ownerStore.sharedSpace(forFolderId: ownerFolder.id))
        XCTAssertNil(ownerStore.index.notes.first(where: { $0.id == ownerNote.id })?.remote)
        XCTAssertEqual(ownerStore.contentForNote(id: ownerNote.id), "# Cardiac\nKeep safe.")
    }

    @MainActor
    func testUX1MenuBarSpecShortcutsAndGettingStartedGuide() throws {
        // 1. All 19 macOS menu bar items (§4.6) present and localized across EN / TR / DE
        XCTAssertEqual(ClarityAppMenuItem.allCases.count, 19)
        for item in ClarityAppMenuItem.allCases {
            for lang in AppLanguage.allCases {
                let title = ClarityAppMenuSpec.title(item, language: lang)
                XCTAssertFalse(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        XCTAssertEqual(ClarityAppMenuSpec.title(.newSharedFolder, language: .english), "New Shared Project…")
        XCTAssertEqual(ClarityAppMenuSpec.title(.openInviteLink, language: .english), "Open Invite Link…")
        XCTAssertEqual(ClarityAppMenuSpec.title(.sendCopyMenu, language: .english), "Send a Copy")
        XCTAssertEqual(ClarityAppMenuSpec.title(.versionHistory, language: .english), "Version History…")
        XCTAssertEqual(ClarityAppMenuSpec.title(.findInNote, language: .english), "Find in Note")
        XCTAssertEqual(ClarityAppMenuSpec.title(.searchAllNotes, language: .english), "Search All Notes")
        XCTAssertEqual(ClarityAppMenuSpec.title(.showChanges, language: .english), "Show Changes")
        XCTAssertEqual(ClarityAppMenuSpec.title(.gettingStartedGuide, language: .english), "Getting started with shared folders")

        // 2. Canonical shortcuts (§4.7) aligned with Apple Notes
        let byItem = Dictionary(uniqueKeysWithValues: ClarityAppMenuSpec.shortcuts.map { ($0.item, $0) })
        XCTAssertEqual(byItem[.newNote]?.primary, "⌘N")
        XCTAssertEqual(byItem[.newFolder]?.primary, "⇧⌘N")
        XCTAssertEqual(byItem[.findInNote]?.primary, "⌘F")
        XCTAssertEqual(byItem[.findInNote]?.aliases, ["⇧⌘F"])
        XCTAssertEqual(byItem[.searchAllNotes]?.primary, "⌥⌘F")
        XCTAssertEqual(byItem[.readerSplit]?.primary, "⌘E")
        XCTAssertEqual(byItem[.contents]?.primary, "⇧⌘O")
        XCTAssertEqual(byItem[.versionHistory]?.primary, "⌥⇧⌘H")
        XCTAssertEqual(byItem[.showSidebar]?.primary, "⌘\\")

        // 3. Verify ClarityPadApp.swift wires all new UX-1 menu commands, FocusedValues & shortcuts
        let appFileURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("ClarityPad/ClarityPadApp.swift")
        let appSource = try String(contentsOf: appFileURL, encoding: .utf8)
        for symbol in [
            "newSharedFolderAction",
            "openInviteLinkAction",
            "shareFolderAction",
            "versionHistoryAction",
            "searchAllNotesAction",
            "showChangesAction",
            "openGettingStartedGuideAction",
            "sendCopyMarkdownAction",
            "sendCopyPDFAction",
            "sendCopySuggestionFileAction",
            "toggleReaderSplitAction",
        ] {
            XCTAssertTrue(appSource.contains(symbol), "ClarityPadApp.swift must expose FocusedValue '\(symbol)'")
        }
        XCTAssertTrue(appSource.contains(".keyboardShortcut(\"f\", modifiers: .command)"), "⌘F Find in Note binding required")
        XCTAssertTrue(appSource.contains(".keyboardShortcut(\"f\", modifiers: [.command, .option])"), "⌥⌘F Search All Notes binding required")
        XCTAssertTrue(
            appSource.contains(".keyboardShortcut(\"h\", modifiers: [.command, .option, .shift])")
                || appSource.contains(".keyboardShortcut(\"h\", modifiers: [.command, .shift, .option])"),
            "⌥⇧⌘H Version History binding required"
        )
        XCTAssertTrue(appSource.contains(".keyboardShortcut(\"n\", modifiers: [.command, .shift])"), "⇧⌘N New Folder binding required")
        XCTAssertTrue(appSource.contains(".keyboardShortcut(\"o\", modifiers: [.command, .shift])"), "⇧⌘O Contents binding required")

        // 4. Built-in Getting Started guide note (§4.6, §7.4): created on demand in Reader mode, deduplicated & localized
        let store = LibraryStore(rootURL: tempRoot.appendingPathComponent("ux1-guide", isDirectory: true))
        defer { store.flushPendingSaves() }
        XCTAssertTrue(store.isEmptyWorkspace, "Guide note must NEVER be auto-inserted on boot")

        let enGuide = store.openGettingStartedGuide(language: .english)
        XCTAssertEqual(enGuide.title, "Getting started with shared folders")
        XCTAssertEqual(store.index.ui.editorLayout, .readerOnly)
        XCTAssertEqual(store.index.notes.count, 1)

        // Calling again in Turkish updates/reuses the same note instead of creating duplicates
        let trGuide = store.openGettingStartedGuide(language: .turkish)
        XCTAssertEqual(trGuide.id, enGuide.id)
        XCTAssertEqual(trGuide.title, "Paylaşılan klasörlere başlarken")
        XCTAssertEqual(store.index.notes.count, 1)

        let deGuide = store.openGettingStartedGuide(language: .german)
        XCTAssertEqual(deGuide.id, enGuide.id)
        XCTAssertEqual(deGuide.title, "Erste Schritte mit geteilten Ordnern")
        XCTAssertEqual(store.index.notes.count, 1)

        // 5. SpaceAIPack.estimatedWords helper (§5.10)
        let pack = SpaceSyncEngine.buildCopyForAIPack(
            spaceName: "Physiology",
            agentsMd: "# AGENTS",
            indexMd: "# INDEX",
            notes: [("a.md", "One two three four five six seven eight.")]
        )
        XCTAssertGreaterThan(pack.estimatedWords, 0)
    }

    // =========================================================================
    // MARK: - 8. UX-2 Two-Step Sign-In, Pending Action Resumption & Account Chip
    // =========================================================================

    @MainActor
    func testUX2PendingAuthActionResumptionAccountChipAndSignOut() async throws {
        let userJSON: [String: Any] = [
            "login": "levent",
            "name": "Levent Aydogan",
            "avatar_url": "https://avatars.githubusercontent.com/u/42?v=4",
        ]
        let noteText = "# Heart Sounds\n\nS1 and S2."
        let editedNoteText = "# Heart Sounds\n\nS1, S2, and S3 gallop."
        let noteSha = GitBlobHash.sha1Hex(of: noteText)

        let (initialStore, _, sessionID, _) = try makeMockStore(
            subDirectory: "ux2-auth-resumption",
            token: nil,
            account: nil
        ) { req in
            switch (req.method, req.url.path) {
            case ("POST", "/login/device/code"):
                return mockJSONResponse(url: req.url, json: [
                    "device_code": "ux2_dev_123",
                    "user_code": "UX22-9988",
                    "verification_uri": "https://github.com/login/device",
                    "expires_in": 900,
                    "interval": 1,
                ])
            case ("POST", "/login/oauth/access_token"):
                return mockJSONResponse(url: req.url, json: [
                    "access_token": "gho_ux2_token_abc",
                    "token_type": "bearer",
                    "scope": "repo",
                ])
            case ("GET", "/user"):
                let scopeHeader = req.header("Authorization")?.contains("ghp_test_fallback_pat") == true ? "public_repo" : "repo"
                return mockJSONResponse(url: req.url, headers: ["X-OAuth-Scopes": scopeHeader], json: userJSON)
            case ("GET", "/repos/Akifulutas/anatomy"):
                return mockJSONResponse(url: req.url, json: [
                    "id": 444,
                    "name": "anatomy",
                    "full_name": "Akifulutas/anatomy",
                    "owner": ["login": "Akifulutas"],
                    "private": true,
                    "default_branch": "main",
                    "permissions": ["admin": false, "maintain": false, "push": true, "pull": true],
                ])
            case ("GET", "/user/repository_invitations"):
                return mockJSONResponse(url: req.url, json: [])
            case ("GET", "/repos/Akifulutas/anatomy/git/ref/heads/main"):
                return mockJSONResponse(url: req.url, json: ["object": ["sha": "anat_head_1"]])
            case ("GET", "/repos/Akifulutas/anatomy/git/commits/anat_head_1"):
                return mockJSONResponse(url: req.url, json: ["sha": "anat_head_1", "message": "Init", "tree": ["sha": "anat_tree_1"]])
            case ("GET", "/repos/Akifulutas/anatomy/git/trees/anat_tree_1"):
                return mockJSONResponse(url: req.url, json: ["tree": []])
            default:
                return mockEmptyResponse(url: req.url, status: 404)
            }
        }
        defer { MockSharedSpacesURLProtocol.unregister(sessionID) }

        var store = initialStore
        let localFolder = store.createFolder(name: "Local Bio")
        let publicFolder = store.createFolder(name: "Public Course")
        let publicNote = store.createNote(in: publicFolder.id, title: "Heart Sounds", content: editedNoteText)
        store = try attachSharedSpaceMetadata(
            store: store,
            folderId: publicFolder.id,
            config: SharedSpaceConfig(
                owner: "Akifulutas",
                repo: "public-course",
                role: .reader,
                visibility: .public,
                lastSyncedCommitSha: "pub_1",
                status: .synced
            ),
            noteId: publicNote.id,
            remote: SharedNoteRemote(path: "heart-sounds.md", baseBlobSha: noteSha)
        )

        var handledActions: [PendingAuthAction] = []
        store.pendingAuthActionHandler = { action in
            handledActions.append(action)
        }

        // 1. Signed out -> requestSignIn opens sheet and stores pending action
        XCTAssertNil(store.githubAccountSession)
        store.requestSignIn(for: .share(folderId: localFolder.id))
        XCTAssertTrue(store.isSignInSheetPresented)
        XCTAssertEqual(store.pendingAuthAction, .share(folderId: localFolder.id))

        // Dismiss clears pending action & sheet cleanly
        store.dismissSignInPrompt()
        XCTAssertFalse(store.isSignInSheetPresented)
        XCTAssertNil(store.pendingAuthAction)

        // 2. Two-step Device Flow with deferred resumption (UI shows 1s success check, then calls resumePendingAuthAction)
        store.requestSignIn(for: .share(folderId: localFolder.id))
        let challenge = try await store.startGitHubDeviceSignIn(publicOnly: false)
        XCTAssertEqual(challenge.userCode, "UX22-9988")
        XCTAssertEqual(challenge.verificationURL?.absoluteString, "https://github.com/login/device")

        let account = try await store.pollGitHubDeviceSignIn(
            challenge: challenge,
            publicOnly: false,
            autoResumePendingAction: false
        )
        // Session & Account Chip helpers populated immediately
        XCTAssertEqual(account.login, "levent")
        XCTAssertEqual(account.handle, "@levent")
        XCTAssertEqual(account.displayLabel, "Levent Aydogan")
        XCTAssertEqual(account.initials, "LA")
        XCTAssertEqual(account.avatarNSURL?.absoluteString, "https://avatars.githubusercontent.com/u/42?v=4")
        XCTAssertEqual(account.profileURL?.absoluteString, "https://github.com/levent")
        XCTAssertEqual(account.manageAccessURL, DeviceFlowAuth.revokeApplicationsURL)
        XCTAssertEqual(store.githubAccountSession, account)

        // With autoResumePendingAction: false, pending action waits for explicit UI dismissal + resume
        XCTAssertEqual(store.pendingAuthAction, .share(folderId: localFolder.id))
        let resumedShare = await store.resumePendingAuthAction()
        XCTAssertEqual(resumedShare, .share(folderId: localFolder.id))
        XCTAssertNil(store.pendingAuthAction)
        XCTAssertEqual(store.lastResumedAuthAction, .share(folderId: localFolder.id))
        XCTAssertEqual(handledActions, [.share(folderId: localFolder.id)])

        // Note: signing in also upgraded public .reader folder -> .contributor
        XCTAssertEqual(store.sharedSpace(forFolderId: publicFolder.id)?.role, .contributor)

        // 3. When already signed in, requestSignIn(for:) immediately resumes without presenting sign-in sheet
        store.isSignInSheetPresented = false
        let joinTarget = SpaceJoinTarget(provider: "github", owner: "Akifulutas", repo: "anatomy", notePath: nil)
        store.requestSignIn(for: .join(target: joinTarget))
        try await Task.sleep(nanoseconds: 80_000_000)
        XCTAssertFalse(store.isSignInSheetPresented)
        XCTAssertEqual(store.pendingSpaceJoinTarget, joinTarget)
        XCTAssertEqual(store.pendingSpaceJoinPreview?.role, .editor)

        // 4. Suggest pending action tracks unsynced local edits on public folder
        let suggestResult: PendingAuthAction? = await {
            store.pendingAuthAction = .suggest(noteId: publicNote.id)
            return await store.resumePendingAuthAction()
        }()
        XCTAssertEqual(suggestResult, .suggest(noteId: publicNote.id))
        XCTAssertTrue(store.pendingContributorNoteIds.contains(publicNote.id))

        // 5. Sign out reverts public .contributor -> .reader and clears account chip + pending actions
        store.signOutGitHub()
        XCTAssertFalse(store.isSignedInToGitHub)
        XCTAssertNil(store.githubAccountSession)
        XCTAssertNil(store.pendingAuthAction)
        XCTAssertNil(store.lastResumedAuthAction)
        XCTAssertFalse(store.pendingContributorNoteIds.contains(publicNote.id))
        XCTAssertEqual(store.sharedSpace(forFolderId: publicFolder.id)?.role, .reader)

        // 6. PAT sign-in auto-resumes pending .newSharedFolder action
        store.requestSignIn(for: .newSharedFolder)
        XCTAssertTrue(store.isSignInSheetPresented)
        let patSession = try await store.signInWithPersonalAccessToken("ghp_test_fallback_pat", publicOnly: true)
        XCTAssertEqual(patSession.login, "levent")
        XCTAssertTrue(patSession.isPublicOnly)
        XCTAssertFalse(store.isSignInSheetPresented)
        XCTAssertNil(store.pendingAuthAction)
        XCTAssertEqual(store.lastResumedAuthAction, .newSharedFolder)

        // Verify single-word displayName initials fallback
        let singleWordSession = GitHubAccountSession(login: "ali", name: nil, avatarURL: nil, scopes: [], isPublicOnly: false)
        XCTAssertEqual(singleWordSession.displayLabel, "ali")
        XCTAssertEqual(singleWordSession.initials, "AL")
        XCTAssertEqual(singleWordSession.handle, "@ali")
    }

    @MainActor
    func testUX2PlainDeviceFlowExpiredAndDeniedErrorsAndRetryPreservesPendingAction() async throws {
        // Plain-language error wording in EN / TR / DE (zero Git jargon, no "Space")
        XCTAssertEqual(SharedSpaceError.deviceFlowExpired.errorDescription, "The code expired.")
        XCTAssertEqual(SharedSpaceError.deviceFlowDenied.errorDescription, "Sign-in was cancelled on GitHub.")
        XCTAssertEqual(SharedSpaceError.deviceFlowExpired.localizedDescription(for: .english), "The code expired.")
        XCTAssertEqual(SharedSpaceError.deviceFlowExpired.localizedDescription(for: .turkish), "Kodun süresi doldu.")
        XCTAssertEqual(SharedSpaceError.deviceFlowExpired.localizedDescription(for: .german), "Der Code ist abgelaufen.")
        XCTAssertEqual(SharedSpaceError.deviceFlowDenied.localizedDescription(for: .english), "Sign-in was cancelled on GitHub.")
        XCTAssertEqual(SharedSpaceError.deviceFlowDenied.localizedDescription(for: .turkish), "GitHub'da oturum açma iptal edildi.")
        XCTAssertEqual(SharedSpaceError.deviceFlowDenied.localizedDescription(for: .german), "Anmeldung bei GitHub abgebrochen.")

        let deviceCodeCalls = LockedBox(0)
        let pollCalls = LockedBox(0)

        let (store, _, sessionID, _) = try makeMockStore(
            subDirectory: "ux2-auth-errors",
            token: nil,
            account: nil
        ) { req in
            switch (req.method, req.url.path) {
            case ("POST", "/login/device/code"):
                let n = deviceCodeCalls.withLock { c -> Int in c += 1; return c }
                return mockJSONResponse(url: req.url, json: [
                    "device_code": "dev_\(n)",
                    "user_code": n == 1 ? "EXP1-0001" : "NEW2-0002",
                    "verification_uri": "https://github.com/login/device",
                    "expires_in": 900,
                    "interval": 1,
                ])
            case ("POST", "/login/oauth/access_token"):
                let p = pollCalls.withLock { c -> Int in c += 1; return c }
                if p == 1 {
                    // Test HTTP 400 OAuth JSON expired_token handling
                    return mockJSONResponse(url: req.url, status: 400, json: ["error": "expired_token"])
                }
                if p == 2 {
                    return mockJSONResponse(url: req.url, status: 400, json: ["error": "access_denied"])
                }
                return mockJSONResponse(url: req.url, status: 200, json: [
                    "access_token": "gho_retry_success",
                    "token_type": "bearer",
                    "scope": "repo",
                ])
            case ("GET", "/user"):
                return mockJSONResponse(url: req.url, json: ["login": "Akifulutas", "name": "Levent"])
            default:
                return mockEmptyResponse(url: req.url, status: 404)
            }
        }
        defer { MockSharedSpacesURLProtocol.unregister(sessionID) }

        let folder = store.createFolder(name: "Anatomy")
        store.requestSignIn(for: .invite(folderId: folder.id))

        let firstChallenge = try await store.startGitHubDeviceSignIn()
        do {
            _ = try await store.pollGitHubDeviceSignIn(challenge: firstChallenge)
            XCTFail("Expected .deviceFlowExpired")
        } catch let err as SharedSpaceError {
            XCTAssertEqual(err, .deviceFlowExpired)
        }
        XCTAssertEqual(store.authError, .deviceFlowExpired)
        XCTAssertEqual(store.authErrorMessage, "The code expired.")
        XCTAssertEqual(store.pendingAuthAction, .invite(folderId: folder.id), "Pending action must survive expired code for retry")

        // Second attempt hits access_denied -> plain error stored, pending action still intact for retry
        let secondChallenge = try await store.retryGitHubDeviceSignIn()
        XCTAssertEqual(secondChallenge.userCode, "NEW2-0002")
        do {
            _ = try await store.pollGitHubDeviceSignIn(challenge: secondChallenge)
            XCTFail("Expected .deviceFlowDenied")
        } catch let err as SharedSpaceError {
            XCTAssertEqual(err, .deviceFlowDenied)
        }
        XCTAssertEqual(store.authError, .deviceFlowDenied)
        XCTAssertEqual(store.authErrorMessage, "Sign-in was cancelled on GitHub.")
        XCTAssertEqual(store.pendingAuthAction, .invite(folderId: folder.id))

        // Third poll succeeds and automatically resumes the original .invite action
        let resumedAccount = try await store.pollGitHubDeviceSignIn(challenge: secondChallenge)
        XCTAssertEqual(resumedAccount.login, "Akifulutas")
        XCTAssertNil(store.authError)
        XCTAssertNil(store.pendingAuthAction)
        XCTAssertEqual(store.lastResumedAuthAction, .invite(folderId: folder.id))
        XCTAssertFalse(store.isSignInSheetPresented)

        // Cancelling polling clears active challenge/signing state without surfacing an error
        _ = try await store.startGitHubDeviceSignIn()
        XCTAssertNotNil(store.activeDeviceChallenge)
        XCTAssertTrue(store.isSigningInToGitHub)
        store.cancelGitHubDeviceSignIn()
        XCTAssertNil(store.activeDeviceChallenge)
        XCTAssertFalse(store.isSigningInToGitHub)
        XCTAssertNil(store.authError)
        XCTAssertNil(store.authErrorMessage)

        // Cached offline session hydrates Column 1 account chip immediately without network failure clearing it
        let cachedSession = GitHubAccountSession(
            login: "offlineuser",
            name: "Offline User",
            avatarURL: "https://avatars.githubusercontent.com/u/99",
            scopes: ["repo"],
            isPublicOnly: false
        )
        let (offlineStore, _, offlineSessionID, _) = try makeMockStore(
            subDirectory: "ux2-offline-chip",
            token: "gho_cached",
            account: cachedSession
        ) { req in
            return mockEmptyResponse(url: req.url, status: 503)
        }
        defer { MockSharedSpacesURLProtocol.unregister(offlineSessionID) }
        XCTAssertEqual(offlineStore.githubAccountSession, cachedSession)
        await offlineStore.refreshGitHubAccountIfSignedIn()
        XCTAssertEqual(offlineStore.githubAccountSession, cachedSession, "Transient network error must preserve cached offline account chip")
    }

    func testUX2TwoStepSignInSheetAndAccountChipUIStructure() throws {
        let viewsDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("ClarityPad/Views")

        let shareSheetSource = try String(
            contentsOf: viewsDir.appendingPathComponent("ShareSpaceSheet.swift"),
            encoding: .utf8
        )
        let foldersViewSource = try String(
            contentsOf: viewsDir.appendingPathComponent("LibraryFoldersColumnView.swift"),
            encoding: .utf8
        )
        let workspaceViewSource = try String(
            contentsOf: viewsDir.appendingPathComponent("LibraryWorkspaceView.swift"),
            encoding: .utf8
        )

        // 1. Two-step GitHubSignInView (§5.1-A)
        XCTAssertTrue(shareSheetSource.contains("private var introStepView: some View"))
        XCTAssertTrue(shareSheetSource.contains("private func deviceCodeStepView(challenge: DeviceCodeChallenge) -> some View"))
        XCTAssertTrue(shareSheetSource.contains("private func signedInConfirmationView(account: GitHubAccountSession) -> some View"))
        XCTAssertTrue(shareSheetSource.contains("@State private var showWhyGitHub: Bool = false"))
        XCTAssertTrue(shareSheetSource.contains("@State private var showOtherSignInOptions: Bool = false"))
        XCTAssertTrue(shareSheetSource.contains("https://github.com/signup"))
        XCTAssertTrue(shareSheetSource.contains("l10n[.continueGitHub]"))
        XCTAssertTrue(shareSheetSource.contains("l10n[.noAccount]"))
        XCTAssertTrue(shareSheetSource.contains("l10n[.whyGitHub]"))
        XCTAssertTrue(shareSheetSource.contains("l10n[.otherSignIn]"))

        // Verify token SecureField and publicOnly toggle ONLY live inside collapsed "Other sign-in options" disclosure
        if let otherRange = shareSheetSource.range(of: "DisclosureGroup(l10n[.otherSignIn]"),
           let step2Range = shareSheetSource.range(of: "// MARK: Step 2", range: otherRange.upperBound..<shareSheetSource.endIndex) {
            let disclosureBlock = String(shareSheetSource[otherRange.lowerBound..<step2Range.lowerBound])
            XCTAssertTrue(disclosureBlock.contains("l10n[.publicSpacesOnly]"))
            XCTAssertTrue(disclosureBlock.contains("SecureField(l10n[.tokenPlaceholder]"))

            if let step1Start = shareSheetSource.range(of: "// MARK: Step 1") {
                let primaryStep1 = String(shareSheetSource[step1Start.lowerBound..<otherRange.lowerBound])
                XCTAssertFalse(primaryStep1.contains("tokenPlaceholder"), "Primary sign-in screen must not expose access token field")
                XCTAssertFalse(primaryStep1.contains("publicSpacesOnly"), "Primary sign-in screen must not expose Public folders only checkbox")
            }
        } else {
            XCTFail("Expected collapsed 'Other sign-in options' disclosure in GitHubSignInView")
        }

        // Step 2 auto-copies code, opens verification URL, polls with autoResumePendingAction: false, then resumes
        XCTAssertTrue(shareSheetSource.contains("_ = DocumentClipboard.write(plain: challenge.userCode, rtf: nil)"))
        XCTAssertTrue(shareSheetSource.contains("openVerificationURL(for: challenge)"))
        XCTAssertTrue(shareSheetSource.contains("autoResumePendingAction: false"))
        XCTAssertTrue(shareSheetSource.contains("store.resumePendingAuthAction()"))
        XCTAssertTrue(shareSheetSource.contains("l10n[.copyAgain]"))
        XCTAssertTrue(shareSheetSource.contains("l10n[.openGitHubPageAgain]"))
        XCTAssertTrue(shareSheetSource.contains("l10n[.getNewCode]"))

        // 2. Column 1 Bottom Account Chip (§4.2) gated behind SharedSpacesFeatureGate.isActive + Settings gear button
        XCTAssertTrue(foldersViewSource.contains("if SharedSpacesFeatureGate.isActive {"))
        XCTAssertTrue(foldersViewSource.contains("SidebarAccountChipView("))
        XCTAssertTrue(foldersViewSource.contains("SidebarSettingsButton("))
        XCTAssertTrue(foldersViewSource.contains("accessibilityIdentifier(\"sidebar-settings-button\")"))
        XCTAssertTrue(foldersViewSource.contains("accessibilityIdentifier(\"library-account-chip\")"))
        XCTAssertTrue(foldersViewSource.contains("accessibilityIdentifier(\"library-account-sign-in\")"))
        XCTAssertTrue(foldersViewSource.contains("l10n[.manageOnGitHub]"))
        XCTAssertTrue(foldersViewSource.contains("l10n[.signOut]"))
        XCTAssertTrue(foldersViewSource.contains("if let url = account.avatarNSURL"))

        // 3. LibraryWorkspaceView binds sign-in sheet & pendingAuthActionHandler
        XCTAssertTrue(workspaceViewSource.contains("$store.isSignInSheetPresented"))
        XCTAssertTrue(workspaceViewSource.contains("store.pendingAuthActionHandler"))
        XCTAssertTrue(workspaceViewSource.contains("store.requestSignIn(for:"))

        // 4. UX-2 localization strings present across EN / TR / DE
        for key in [ClarityL10n.Key.copyAgain, .openGitHubPageAgain, .getNewCode, .manageOnGitHub] {
            for lang in AppLanguage.allCases {
                XCTAssertFalse(ClarityL10n.string(for: key, language: lang).isEmpty)
            }
        }
    }

    // =========================================================================
    // MARK: - 9. UX-3 Tests (Invite Classifier, Silent Share, Request-Access & Clipboard)
    // =========================================================================

    @MainActor
    func testUX3InviteClassifierProfileAndEmailLookupWithMailtoFallback() async throws {
        // 1. SpaceInviteClassifier.classify & username/requester validation
        XCTAssertEqual(SpaceInviteClassifier.classify(""), .empty)
        XCTAssertEqual(SpaceInviteClassifier.classify("   \n\t "), .empty)
        XCTAssertEqual(SpaceInviteClassifier.classify("@"), .empty)
        XCTAssertEqual(SpaceInviteClassifier.classify("@octo-cat"), .username("octo-cat"))
        XCTAssertEqual(SpaceInviteClassifier.classify("octo-cat"), .username("octo-cat"))
        XCTAssertEqual(SpaceInviteClassifier.classify("ali@example.com"), .email("ali@example.com"))
        XCTAssertEqual(SpaceInviteClassifier.classify("  ayse.yilmaz+med@uni.edu.tr  "), .email("ayse.yilmaz+med@uni.edu.tr"))
        XCTAssertEqual(SpaceInviteClassifier.classify("user@localhost"), .username("user@localhost"))
        XCTAssertEqual(SpaceInviteClassifier.classify("user@.bad.com"), .username("user@.bad.com"))
        XCTAssertEqual(SpaceInviteClassifier.classify("foo bar@example.com"), .username("foo bar@example.com"))

        XCTAssertTrue(SpaceInviteClassifier.isValidGitHubUsername("a"))
        XCTAssertTrue(SpaceInviteClassifier.isValidGitHubUsername("octo-cat-99"))
        XCTAssertFalse(SpaceInviteClassifier.isValidGitHubUsername("-leading"))
        XCTAssertFalse(SpaceInviteClassifier.isValidGitHubUsername("trailing-"))
        XCTAssertFalse(SpaceInviteClassifier.isValidGitHubUsername("bad_underscore"))
        XCTAssertFalse(SpaceInviteClassifier.isValidGitHubUsername("bad/slash"))
        XCTAssertFalse(SpaceInviteClassifier.isValidGitHubUsername(String(repeating: "a", count: 40)))

        XCTAssertEqual(SpaceInviteClassifier.sanitizeAccessRequester("@Ayse-1"), "Ayse-1")
        XCTAssertEqual(SpaceInviteClassifier.sanitizeAccessRequester("ali"), "ali")
        XCTAssertNil(SpaceInviteClassifier.sanitizeAccessRequester("../evil"))
        XCTAssertNil(SpaceInviteClassifier.sanitizeAccessRequester("-bad"))

        // 2. Mocked live profile lookup & public email search (0/1/2+ matches)
        let (store, _, sessionID, _) = try makeMockStore(subDirectory: "ux3-lookup") { req in
            switch (req.method, req.url.path) {
            case ("GET", "/users/ali"):
                return mockJSONResponse(url: req.url, json: [
                    "id": 202,
                    "login": "ali",
                    "name": "Ali Demir",
                    "avatar_url": "https://avatars.githubusercontent.com/u/202?v=4",
                ])
            case ("GET", "/users/ghost-nobody"):
                return mockJSONResponse(url: req.url, status: 404, json: ["message": "Not Found"])
            case ("GET", "/search/users"):
                let query = URLComponents(url: req.url, resolvingAgainstBaseURL: false)?
                    .queryItems?.first(where: { $0.name == "q" })?.value ?? ""
                if query.contains("unique@example.com") {
                    return mockJSONResponse(url: req.url, json: [
                        "total_count": 1,
                        "items": [[
                            "id": 303,
                            "login": "selin",
                            "name": "",
                            "avatar_url": "https://avatars.githubusercontent.com/u/303?v=4",
                        ]],
                    ])
                } else if query.contains("ambiguous@example.com") {
                    return mockJSONResponse(url: req.url, json: [
                        "total_count": 2,
                        "items": [
                            ["id": 10, "login": "one", "name": "One", "avatar_url": ""],
                            ["id": 11, "login": "two", "name": "Two", "avatar_url": ""],
                        ],
                    ])
                } else {
                    return mockJSONResponse(url: req.url, json: [
                        "total_count": 0,
                        "items": [],
                    ])
                }
            default:
                return mockEmptyResponse(url: req.url, status: 404)
            }
        }
        defer { MockSharedSpacesURLProtocol.unregister(sessionID) }

        let ali = try await store.lookupGitHubUser(username: "@ali")
        XCTAssertEqual(ali?.login, "ali")
        XCTAssertEqual(ali?.handle, "@ali")
        XCTAssertEqual(ali?.displayLabel, "Ali Demir")
        XCTAssertEqual(ali?.avatarNSURL?.absoluteString, "https://avatars.githubusercontent.com/u/202?v=4")

        let missing = try await store.lookupGitHubUser(username: "ghost-nobody")
        XCTAssertNil(missing)

        let requestsBeforeInvalid = MockSharedSpacesURLProtocol.recordedRequests(for: sessionID).count
        let invalid = try await store.lookupGitHubUser(username: "not a valid/handle")
        XCTAssertNil(invalid)
        XCTAssertEqual(
            MockSharedSpacesURLProtocol.recordedRequests(for: sessionID).count,
            requestsBeforeInvalid,
            "Invalid GitHub usernames must be rejected client-side with zero network calls"
        )

        let uniqueEmail = try await store.lookupGitHubUserByEmail("unique@example.com")
        if case .uniqueMatch(let matched) = uniqueEmail {
            XCTAssertEqual(matched.login, "selin")
            XCTAssertEqual(matched.displayLabel, "selin", "Empty name falls back cleanly to login")
        } else {
            XCTFail("Expected unique email match")
        }

        let ambiguousEmail = try await store.lookupGitHubUserByEmail("ambiguous@example.com")
        XCTAssertEqual(ambiguousEmail, .noUniqueMatch(email: "ambiguous@example.com"))

        let missingEmail = try await store.lookupGitHubUserByEmail("private@example.com")
        XCTAssertEqual(missingEmail, .noUniqueMatch(email: "private@example.com"))

        let requests = MockSharedSpacesURLProtocol.recordedRequests(for: sessionID)
        XCTAssertTrue(requests.contains(where: {
            $0.url.path == "/search/users" && ($0.url.query ?? "").contains("in:email")
        }))

        // 3. Localized invite text & mailto: fallback across EN/TR/DE (zero Git jargon)
        let folder = store.createFolder(name: "Neurology")
        let shareURL = "https://akifulutas.github.io/claritypad/#space=gh:Akifulutas/neurology"
        for lang in AppLanguage.allCases {
            let inviteMsg = SpaceTemplates.localizedShareInviteMessage(
                folderName: folder.name,
                url: shareURL,
                language: lang
            )
            XCTAssertTrue(inviteMsg.contains("Neurology"))
            XCTAssertTrue(inviteMsg.contains(shareURL))
            XCTAssertTrue(inviteMsg.localizedCaseInsensitiveContains("GitHub"))
            for forbidden in ["commit", "push", "pull", "branch", "merge", "repository", "fork", "token", "SHA"] {
                XCTAssertFalse(inviteMsg.localizedCaseInsensitiveContains(forbidden), "Unexpected jargon '\(forbidden)' in \(lang) invite message")
            }

            let mailto = try XCTUnwrap(SpaceInviteClassifier.mailtoInviteURL(
                email: "friend@example.com",
                folderName: folder.name,
                inviteURL: shareURL,
                language: lang
            ))
            XCTAssertEqual(mailto.scheme, "mailto")
            XCTAssertTrue(mailto.absoluteString.contains("mailto:friend@example.com"))
            let comps = URLComponents(url: mailto, resolvingAgainstBaseURL: false)
            let subject = comps?.queryItems?.first(where: { $0.name == "subject" })?.value ?? ""
            let body = comps?.queryItems?.first(where: { $0.name == "body" })?.value ?? ""
            XCTAssertTrue(subject.contains("Neurology"))
            XCTAssertTrue(body.contains(shareURL))

            let reqMsg = SpaceTemplates.localizedRequestAccessMessage(
                owner: "Akifulutas",
                folderName: folder.name,
                requestURL: "\(shareURL)&request=@levent",
                language: lang
            )
            XCTAssertTrue(reqMsg.contains("Akifulutas"))
            XCTAssertTrue(reqMsg.contains("&request=@levent"))
        }

        // Attached folder exposes localizedShareInviteMessage(folderId:)
        var mutableStore = store
        mutableStore = try attachSharedSpaceMetadata(
            store: mutableStore,
            folderId: folder.id,
            config: SharedSpaceConfig(owner: "Akifulutas", repo: "neurology", role: .owner, visibility: .private)
        )
        let attachedInvite = try XCTUnwrap(mutableStore.localizedShareInviteMessage(folderId: folder.id, language: .turkish))
        XCTAssertTrue(attachedInvite.contains("#space=gh:Akifulutas/neurology"))
        XCTAssertTrue(attachedInvite.contains("Okumak için hesap gerekmez"))
    }

    @MainActor
    func testUX3SilentShareDefaultsRequestAccessHandshakeInvitationsAndClipboardDetector() async throws {
        let suiteName = "ClarityPadTests.UX3.\(UUID().uuidString)"
        let isolatedDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }

        let previousLang = ClarityL10n.shared.language
        ClarityL10n.shared.language = .german
        defer { ClarityL10n.shared.language = previousLang }

        let invitedRequesters = LockedBox<[String]>([])
        let declinedInvitationIDs = LockedBox<[Int]>([])
        let acceptedInvitationIDs = LockedBox<[Int]>([])
        let friendMode = LockedBox(false)
        let friendRequestedAccepted = LockedBox(false)

        let (initialOwnerStore, _, sessionID, rootURL) = try makeMockStore(
            subDirectory: "ux3-owner",
            defaults: isolatedDefaults
        ) { req in
            switch (req.method, req.url.path) {
            case ("POST", "/user/repos"):
                let body = req.jsonObject() ?? [:]
                XCTAssertEqual(body["name"] as? String, "anatomie-kurs")
                XCTAssertEqual(body["private"] as? Bool, true, "Silent share must default to private visibility")
                return mockJSONResponse(url: req.url, status: 201, json: [
                    "id": 8801,
                    "name": "anatomie-kurs",
                    "full_name": "Akifulutas/anatomie-kurs",
                    "owner": ["login": "Akifulutas"],
                    "private": true,
                    "default_branch": "main",
                    "description": "ClarityPad Shared Folder: Anatomie Kurs",
                    "permissions": ["admin": true, "maintain": true, "push": true, "pull": true],
                ])
            case ("PUT", "/repos/Akifulutas/anatomie-kurs/topics"):
                return mockJSONResponse(url: req.url, json: ["names": ["claritypad-space"]])
            case ("GET", "/repos/Akifulutas/anatomie-kurs/git/ref/heads/main"):
                return mockJSONResponse(url: req.url, json: ["object": ["sha": "anat_init_0"]])
            case ("GET", "/repos/Akifulutas/anatomie-kurs/git/commits/anat_init_0"):
                return mockJSONResponse(url: req.url, json: [
                    "sha": "anat_init_0",
                    "message": "Init",
                    "tree": ["sha": "anat_tree_0"],
                ])
            case ("POST", "/repos/Akifulutas/anatomie-kurs/git/trees"):
                let body = req.jsonObject() ?? [:]
                let items = (body["tree"] as? [[String: Any]]) ?? []
                if let spaceJSONItem = items.first(where: { ($0["path"] as? String) == ".claritypad/space.json" }),
                   let spaceJSONText = spaceJSONItem["content"] as? String {
                    XCTAssertTrue(spaceJSONText.contains("\"language\" : \"de\"") || spaceJSONText.contains("\"language\":\"de\""),
                                  "Silent share must inherit app language (.german -> de)")
                }
                return mockJSONResponse(url: req.url, status: 201, json: ["sha": "anat_tree_1"])
            case ("POST", "/repos/Akifulutas/anatomie-kurs/git/commits"):
                return mockJSONResponse(url: req.url, status: 201, json: ["sha": "anat_commit_1"])
            case ("PATCH", "/repos/Akifulutas/anatomie-kurs/git/refs/heads/main"):
                return mockJSONResponse(url: req.url, json: ["object": ["sha": "anat_commit_1"]])
            case ("GET", "/users/ali"):
                return mockJSONResponse(url: req.url, json: [
                    "id": 901,
                    "login": "ali",
                    "name": "Ali Can",
                    "avatar_url": "https://avatars.githubusercontent.com/u/901?v=4",
                ])
            case ("GET", "/users/selin"):
                return mockJSONResponse(url: req.url, json: [
                    "id": 902,
                    "login": "selin",
                    "name": "Selin Kaya",
                    "avatar_url": "https://avatars.githubusercontent.com/u/902?v=4",
                ])
            case ("GET", "/users/nonexistent-handle"):
                return mockJSONResponse(url: req.url, status: 404, json: ["message": "Not Found"])
            case ("PUT", "/repos/Akifulutas/anatomie-kurs/collaborators/ali"):
                invitedRequesters.withLock { $0.append("ali") }
                return mockJSONResponse(url: req.url, status: 201, json: ["id": 9901])
            case ("GET", "/repos/Akifulutas/anatomie-kurs/collaborators"):
                return mockJSONResponse(url: req.url, json: [
                    ["id": 1, "login": "Akifulutas", "permissions": ["admin": true, "maintain": true, "push": true, "pull": true]],
                ])
            case ("GET", "/repos/Akifulutas/anatomie-kurs/invitations"):
                return mockJSONResponse(url: req.url, json: [
                    ["id": 9901, "invitee": ["id": 901, "login": "ali"], "created_at": "2026-12-02T12:00:00Z"],
                ])
            case ("GET", "/user/repository_invitations"):
                if friendMode.current {
                    var list: [[String: Any]] = [[
                        "id": 8802,
                        "repository": ["name": "optional-notes", "owner": ["login": "prof-smith"]],
                        "inviter": ["login": "prof-smith"],
                        "permissions": "write",
                        "created_at": "2026-12-02T12:00:00Z",
                    ]]
                    if !friendRequestedAccepted.current {
                        list.append([
                            "id": 8801,
                            "repository": ["name": "biochem-lab", "owner": ["login": "owner-ayse"]],
                            "inviter": ["login": "owner-ayse"],
                            "permissions": "write",
                            "created_at": "2026-12-02T12:05:00Z",
                        ])
                    }
                    return mockJSONResponse(url: req.url, json: list)
                }
                return mockJSONResponse(url: req.url, json: [])
            case ("PATCH", "/user/repository_invitations/8801"):
                acceptedInvitationIDs.withLock { $0.append(8801) }
                friendRequestedAccepted.withLock { $0 = true }
                return mockEmptyResponse(url: req.url, status: 204)
            case ("DELETE", "/user/repository_invitations/8802"):
                declinedInvitationIDs.withLock { $0.append(8802) }
                return mockEmptyResponse(url: req.url, status: 204)
            case ("GET", "/repos/owner-ayse/biochem-lab"):
                return mockJSONResponse(url: req.url, json: [
                    "id": 551,
                    "name": "biochem-lab",
                    "full_name": "owner-ayse/biochem-lab",
                    "owner": ["login": "owner-ayse"],
                    "private": true,
                    "default_branch": "main",
                    "permissions": ["admin": false, "maintain": false, "push": true, "pull": true],
                ])
            case ("GET", "/repos/owner-ayse/biochem-lab/git/ref/heads/main"):
                return mockJSONResponse(url: req.url, json: ["object": ["sha": "bio_head_1"]])
            case ("GET", "/repos/owner-ayse/biochem-lab/git/commits/bio_head_1"):
                return mockJSONResponse(url: req.url, json: ["sha": "bio_head_1", "message": "Init", "tree": ["sha": "bio_tree_1"]])
            case ("GET", "/repos/owner-ayse/biochem-lab/git/trees/bio_tree_1"):
                return mockJSONResponse(url: req.url, json: ["tree": []])
            default:
                return mockEmptyResponse(url: req.url, status: 404)
            }
        }
        defer { MockSharedSpacesURLProtocol.unregister(sessionID) }

        // 1. Silent Share defaults & hasShownFirstShareNotice persistence
        XCTAssertFalse(initialOwnerStore.hasShownFirstShareNotice)
        let localFolder = initialOwnerStore.createFolder(name: "Anatomie Kurs")
        _ = initialOwnerStore.createNote(in: localFolder.id, title: "Synapsen", content: "# Synapsen\n\nAcetylcholin.")

        let sharedFolder = try await initialOwnerStore.shareFolderAsSpace(folderId: localFolder.id)
        XCTAssertEqual(sharedFolder.name, "Anatomie Kurs")
        XCTAssertEqual(sharedFolder.sharedSpace?.visibility, .private)
        XCTAssertEqual(sharedFolder.sharedSpace?.language, "de")
        XCTAssertTrue(initialOwnerStore.hasShownFirstShareNotice)

        // Reload fresh store sharing same root & defaults -> hasShownFirstShareNotice persists
        let reloadedOwnerStore = LibraryStore(
            rootURL: rootURL,
            preloadActiveNote: true,
            spaceSyncEngine: initialOwnerStore.spaceSyncEngine
        )
        XCTAssertTrue(reloadedOwnerStore.hasShownFirstShareNotice)

        // 2. Request-Access URL parsing & injection defense
        let webReqTarget = try XCTUnwrap(SpaceJoinTarget.parse("https://akifulutas.github.io/claritypad/#space=gh:Akifulutas/anatomie-kurs&request=@ali"))
        XCTAssertEqual(webReqTarget.owner, "Akifulutas")
        XCTAssertEqual(webReqTarget.repo, "anatomie-kurs")
        XCTAssertEqual(webReqTarget.requesterLogin, "ali")
        XCTAssertEqual(webReqTarget.webRequestAccessURLString(requesterLogin: "@ali"),
                       "https://akifulutas.github.io/claritypad/#space=gh:Akifulutas/anatomie-kurs&request=@ali")
        XCTAssertEqual(webReqTarget.macRequestAccessURLString(requesterLogin: "ali"),
                       "claritypad://space/gh/Akifulutas/anatomie-kurs?request=@ali")

        let macReqTarget = try XCTUnwrap(SpaceJoinTarget.parse("claritypad://space/gh/Akifulutas/anatomie-kurs?note=synapsen.md&request=@ali"))
        XCTAssertEqual(macReqTarget.notePath, "synapsen.md")
        XCTAssertEqual(macReqTarget.requesterLogin, "ali")

        let injectedReqTarget = try XCTUnwrap(SpaceJoinTarget.parse("claritypad://space/gh/Akifulutas/anatomie-kurs?request=../../evil"))
        XCTAssertNil(injectedReqTarget.requesterLogin, "Malicious requester value must be sanitized out")

        // 3. Owner receives incoming request link -> NEVER auto-invites without [Add] click!
        var openedShareFolderIds: [String] = []
        reloadedOwnerStore.openShareDialogHandler = { fid in
            openedShareFolderIds.append(fid)
        }
        let handled = reloadedOwnerStore.handleIncomingURL(
            URL(string: "claritypad://space/gh/Akifulutas/anatomie-kurs?request=@ali")!
        )
        XCTAssertTrue(handled)
        let deadline = Date().addingTimeInterval(2.0)
        while (reloadedOwnerStore.pendingAccessRequests[sharedFolder.id] ?? []).isEmpty && Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }

        XCTAssertEqual(openedShareFolderIds, [sharedFolder.id])
        XCTAssertEqual(reloadedOwnerStore.pendingShareRequestFolderId, sharedFolder.id)
        let pendingReqs = reloadedOwnerStore.pendingAccessRequests[sharedFolder.id] ?? []
        XCTAssertEqual(pendingReqs.map(\.login), ["ali"])
        XCTAssertEqual(pendingReqs.first?.name, "Ali Can")
        XCTAssertTrue(invitedRequesters.current.isEmpty, "SECURITY: opening a ?request= link must NEVER auto-invite without confirmation")

        // Unknown GitHub username request returns nil without polluting pendingAccessRequests
        let unknownReq = await reloadedOwnerStore.recordIncomingAccessRequest(
            folderId: sharedFolder.id,
            requesterLogin: "nonexistent-handle"
        )
        XCTAssertNil(unknownReq)

        // Owner clicking [Ignore] dismisses without calling PUT /collaborators
        reloadedOwnerStore.ignoreAccessRequest(folderId: sharedFolder.id, requesterLogin: "ali")
        XCTAssertNil(reloadedOwnerStore.pendingAccessRequests[sharedFolder.id])
        XCTAssertTrue(invitedRequesters.current.isEmpty)

        // Owner re-receives and clicks [Add] -> invites & clears request row
        let recordedAgain = await reloadedOwnerStore.recordIncomingAccessRequest(
            folderId: sharedFolder.id,
            requesterLogin: "@ali"
        )
        XCTAssertNotNil(recordedAgain)
        try await reloadedOwnerStore.acceptAccessRequest(folderId: sharedFolder.id, requesterLogin: "ali")
        XCTAssertEqual(invitedRequesters.current, ["ali"])
        XCTAssertNil(reloadedOwnerStore.pendingAccessRequests[sharedFolder.id])

        // 4. Clipboard invite detector ignores plain "word/word", ignores self-copied, surfaces explicit invite/request
        XCTAssertNil(LibraryStore.detectClipboardInviteTarget("Check out folder/note or 12/31 ratio"))
        XCTAssertNil(LibraryStore.detectClipboardInviteTarget("https://github.com/apple/swift"))
        let detectedFromChat = try XCTUnwrap(LibraryStore.detectClipboardInviteTarget(
            "Hey, join here: https://akifulutas.github.io/claritypad/#space=gh:other-owner/class-notes — thanks!"
        ))
        XCTAssertEqual(detectedFromChat.owner, "other-owner")
        XCTAssertEqual(detectedFromChat.repo, "class-notes")

        let selfCopyMsg = "📚 Join: https://akifulutas.github.io/claritypad/#space=gh:other-owner/self-copied"
        reloadedOwnerStore.noteSelfCopiedInviteText(selfCopyMsg)
        XCTAssertNil(
            reloadedOwnerStore.checkClipboardForInviteLink(selfCopyMsg),
            "Self-copied invite link must not trigger incoming banner"
        )

        let incomingInviteSnippet = "Open this claritypad://space/gh/friend-owner/cardio-2026 right now!"
        let bannerTarget = reloadedOwnerStore.checkClipboardForInviteLink(incomingInviteSnippet)
        XCTAssertEqual(bannerTarget?.owner, "friend-owner")
        XCTAssertEqual(bannerTarget?.repo, "cardio-2026")
        XCTAssertEqual(reloadedOwnerStore.detectedClipboardInviteTarget?.repo, "cardio-2026")
        // Second identical clipboard check stays deduplicated
        XCTAssertNil(reloadedOwnerStore.checkClipboardForInviteLink(incomingInviteSnippet))
        reloadedOwnerStore.dismissClipboardInviteBanner()
        XCTAssertNil(reloadedOwnerStore.detectedClipboardInviteTarget)

        // Clipboard request link addressed to owner's existing shared folder opens Share dialog
        let ownerReqSnippet = "Bitte Zugriff: claritypad://space/gh/Akifulutas/anatomie-kurs?request=@ali"
        let detectedReqBanner = reloadedOwnerStore.checkClipboardForInviteLink(ownerReqSnippet)
        XCTAssertEqual(detectedReqBanner?.requesterLogin, "ali")
        reloadedOwnerStore.acceptClipboardInviteBanner()
        XCTAssertEqual(openedShareFolderIds.count, 2)
        XCTAssertNil(reloadedOwnerStore.detectedClipboardInviteTarget)

        // 5. Friend side: requestedSpaceKeys persistence + automatic acceptance of matching invitation
        friendMode.withLock { $0 = true }
        let friendSuite = "ClarityPadTests.UX3.Friend.\(UUID().uuidString)"
        let friendDefaults = try XCTUnwrap(UserDefaults(suiteName: friendSuite))
        defer { friendDefaults.removePersistentDomain(forName: friendSuite) }

        let (friendInitialStore, friendEngine, friendSessionID, friendRoot) = try makeMockStore(
            subDirectory: "ux3-friend",
            account: GitHubAccountSession(
                login: "ali",
                name: "Ali Can",
                avatarURL: "https://avatars.githubusercontent.com/u/901?v=4",
                scopes: ["repo"],
                isPublicOnly: false
            ),
            defaults: friendDefaults
        ) { req in
            switch (req.method, req.url.path) {
            case ("GET", "/user/repository_invitations"):
                var list: [[String: Any]] = [[
                    "id": 8802,
                    "repository": ["name": "optional-notes", "owner": ["login": "prof-smith"]],
                    "inviter": ["login": "prof-smith"],
                    "permissions": "write",
                    "created_at": "2026-12-02T12:00:00Z",
                ]]
                if !friendRequestedAccepted.current {
                    list.append([
                        "id": 8801,
                        "repository": ["name": "biochem-lab", "owner": ["login": "owner-ayse"]],
                        "inviter": ["login": "owner-ayse"],
                        "permissions": "write",
                        "created_at": "2026-12-02T12:05:00Z",
                    ])
                }
                return mockJSONResponse(url: req.url, json: list)
            case ("PATCH", "/user/repository_invitations/8801"):
                acceptedInvitationIDs.withLock { $0.append(8801) }
                friendRequestedAccepted.withLock { $0 = true }
                return mockEmptyResponse(url: req.url, status: 204)
            case ("DELETE", "/user/repository_invitations/8802"):
                declinedInvitationIDs.withLock { $0.append(8802) }
                return mockEmptyResponse(url: req.url, status: 204)
            case ("GET", "/repos/owner-ayse/biochem-lab"):
                return mockJSONResponse(url: req.url, json: [
                    "id": 551,
                    "name": "biochem-lab",
                    "full_name": "owner-ayse/biochem-lab",
                    "owner": ["login": "owner-ayse"],
                    "private": true,
                    "default_branch": "main",
                    "permissions": ["admin": false, "maintain": false, "push": true, "pull": true],
                ])
            case ("GET", "/repos/owner-ayse/biochem-lab/git/ref/heads/main"):
                return mockJSONResponse(url: req.url, json: ["object": ["sha": "bio_head_1"]])
            case ("GET", "/repos/owner-ayse/biochem-lab/git/commits/bio_head_1"):
                return mockJSONResponse(url: req.url, json: ["sha": "bio_head_1", "message": "Init", "tree": ["sha": "bio_tree_1"]])
            case ("GET", "/repos/owner-ayse/biochem-lab/git/trees/bio_tree_1"):
                return mockJSONResponse(url: req.url, json: ["tree": []])
            default:
                return mockEmptyResponse(url: req.url, status: 404)
            }
        }
        defer { MockSharedSpacesURLProtocol.unregister(friendSessionID) }

        friendInitialStore.markAccessRequested(owner: "Owner-Ayse", repo: "Biochem-Lab")
        XCTAssertTrue(friendInitialStore.hasRequestedAccess(owner: "owner-ayse", repo: "biochem-lab"))

        // Reload friend store -> requestedSpaceKeys survives relaunch
        let friendStore = LibraryStore(rootURL: friendRoot, preloadActiveNote: true, spaceSyncEngine: friendEngine)
        XCTAssertTrue(friendStore.hasRequestedAccess(owner: "owner-ayse", repo: "biochem-lab"))

        let remainingInvites = await friendStore.refreshMyPendingInvitations(autoAcceptRequested: true)
        XCTAssertEqual(acceptedInvitationIDs.current, [8801])
        XCTAssertFalse(friendStore.hasRequestedAccess(owner: "owner-ayse", repo: "biochem-lab"))
        XCTAssertNotNil(friendStore.lastAutoJoinedFolderId)
        XCTAssertTrue(friendStore.index.folders.contains {
            $0.id == friendStore.lastAutoJoinedFolderId && $0.sharedSpace?.repo == "biochem-lab"
        })
        XCTAssertEqual(remainingInvites.map(\.id), [8802])
        XCTAssertEqual(friendStore.myPendingInvitations.map(\.id), [8802])

        // Declining unrelated sidebar invitation removes it cleanly
        let optionalInvite = try XCTUnwrap(friendStore.myPendingInvitations.first)
        try await friendStore.declinePendingInvitation(optionalInvite)
        XCTAssertEqual(declinedInvitationIDs.current, [8802])
        XCTAssertTrue(friendStore.myPendingInvitations.isEmpty)
    }

    @MainActor
    func testUX3SingleShareDialogToolbarButtonInvitationsAndLocalization() throws {
        let viewsDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("ClarityPad/Views")

        let shareSheetSource = try String(contentsOf: viewsDir.appendingPathComponent("ShareSpaceSheet.swift"), encoding: .utf8)
        let workspaceSource = try String(contentsOf: viewsDir.appendingPathComponent("LibraryWorkspaceView.swift"), encoding: .utf8)
        let joinViewSource = try String(contentsOf: viewsDir.appendingPathComponent("JoinSpaceView.swift"), encoding: .utf8)
        let foldersViewSource = try String(contentsOf: viewsDir.appendingPathComponent("LibraryFoldersColumnView.swift"), encoding: .utf8)
        let suggestionViewSource = try String(contentsOf: viewsDir.appendingPathComponent("SuggestionReviewView.swift"), encoding: .utf8)

        // 1. Single Share Dialog (§4.4) replaces wizard + 3-tab Manage dialog
        XCTAssertTrue(shareSheetSource.contains("l10n.shareDialogTitle(for: folder.name)"))
        XCTAssertTrue(shareSheetSource.contains("private func inviteBarSection(folder: LibraryFolder) -> some View"))
        XCTAssertTrue(shareSheetSource.contains("SpaceInviteClassifier.classify(raw)"))
        XCTAssertTrue(shareSheetSource.contains("store.lookupGitHubUser(username: username)"))
        XCTAssertTrue(shareSheetSource.contains("store.lookupGitHubUserByEmail("))
        XCTAssertTrue(shareSheetSource.contains("SpaceInviteClassifier.mailtoInviteURL("))
        XCTAssertTrue(shareSheetSource.contains("private var incomingAccessRequestsSection: some View"))
        XCTAssertTrue(shareSheetSource.contains("l10n.userAsksForAccess(request.login)"))
        XCTAssertTrue(shareSheetSource.contains("Text(l10n[.addButton])"))
        XCTAssertTrue(shareSheetSource.contains("Button(l10n[.ignoreButton])"))
        XCTAssertTrue(shareSheetSource.contains("private var peopleWithAccessSection: some View"))
        XCTAssertTrue(shareSheetSource.contains("private var generalAccessSection: some View"))
        XCTAssertTrue(shareSheetSource.contains("l10n[.makePublicConfirmTitle]"))
        XCTAssertTrue(shareSheetSource.contains("l10n[.publicVisibilityWarning]"))
        XCTAssertTrue(shareSheetSource.contains("if space == nil && !store.hasShownFirstShareNotice"))
        XCTAssertTrue(shareSheetSource.contains("DisclosureGroup(l10n[.moreOptions], isExpanded: $showMoreOptions)"))
        XCTAssertTrue(shareSheetSource.contains("NSSharingServicePicker(items: items)"))
        XCTAssertTrue(shareSheetSource.contains("SpaceTemplates.localizedShareInviteMessage("))
        XCTAssertTrue(shareSheetSource.contains("store.noteSelfCopiedInviteText("))
        XCTAssertTrue(shareSheetSource.contains("triggerSilentShare(followUp: .shareFolder)"))
        XCTAssertFalse(shareSheetSource.contains("SpaceSettingsSheet"), "Legacy multi-tab Manage sheet must not exist in ShareSpaceSheet.swift")
        XCTAssertFalse(shareSheetSource.contains("tabSuggestions"), "Suggestions tab was removed from Share dialog (§4.4)")
        XCTAssertTrue(suggestionViewSource.contains("struct FolderSuggestionsSheet: View"))

        // 2. Far-right Share toolbar button (§0.2, §4.1 item 5) + clipboard focus toast + Share dialog handler
        XCTAssertTrue(workspaceSource.contains("if SharedSpacesFeatureGate.isActive, let activeNote = store.activeNote {\n                            shareToolbarButton(for: activeNote)\n                        }"))
        XCTAssertTrue(workspaceSource.contains(".hideSharedBackgroundIfAvailable()"))
        XCTAssertTrue(workspaceSource.contains(".accessibilityIdentifier(\"toolbar-share-button\")"))
        XCTAssertTrue(workspaceSource.contains("ClarityToolbarShareButtonStyle("))
        XCTAssertTrue(workspaceSource.contains("NSApplication.didBecomeActiveNotification"))
        XCTAssertTrue(workspaceSource.contains("store.checkClipboardForInviteLink()"))
        XCTAssertTrue(workspaceSource.contains("if let clipboardTarget = store.detectedClipboardInviteTarget"))
        XCTAssertTrue(workspaceSource.contains("store.acceptClipboardInviteBanner()"))
        XCTAssertTrue(workspaceSource.contains("store.openShareDialogHandler = { folderId in"))
        XCTAssertTrue(workspaceSource.contains("FolderSuggestionsSheet(folderId: folderId"))

        // 3. Join view Request-access handshake (§5.3-C)
        XCTAssertTrue(joinViewSource.contains("l10n.needAccessToFolder(preview.displayName)"))
        XCTAssertTrue(joinViewSource.contains("SpaceTemplates.localizedRequestAccessMessage("))
        XCTAssertTrue(joinViewSource.contains("store.markAccessRequested(owner: preview.target.owner, repo: preview.target.repo)"))
        XCTAssertTrue(joinViewSource.contains("store.startPendingInvitationPolling()"))
        XCTAssertTrue(joinViewSource.contains("l10n[.requestAccessWaitingNote]"))
        XCTAssertTrue(joinViewSource.contains("l10n[.signInWithAnotherAccount]"))
        XCTAssertTrue(joinViewSource.contains("l10n[.youreInToast]"))
        XCTAssertTrue(joinViewSource.contains("l10n[.declineInvitation]"))

        // 4. Sidebar Pending Invitations + Zero "Delete Folder" on shared folders
        let menuEngineSource = try String(contentsOf: viewsDir.appendingPathComponent("SidebarContextMenu.swift"), encoding: .utf8)
        XCTAssertTrue(foldersViewSource.contains("ForEach(pendingInvitations) { invitation in"))
        XCTAssertTrue(foldersViewSource.contains("private struct PendingInvitationRowView: View"))
        XCTAssertTrue(foldersViewSource.contains("l10n.sidebarInvitationTitle(folderName: invitation.repo, owner: invitation.inviterLogin)"))
        XCTAssertTrue(foldersViewSource.contains("struct TreeNoteRowView: View"))
        if let ctxStart = menuEngineSource.range(of: "if isSharedSpacesEnabled && folder.isSharedSpace {"),
           let ctxElse = menuEngineSource.range(of: "} else if folder.isLinkedFinderProject {", range: ctxStart.upperBound..<menuEngineSource.endIndex) {
            let sharedMenuBlock = String(menuEngineSource[ctxStart.lowerBound..<ctxElse.lowerBound])
            XCTAssertFalse(sharedMenuBlock.contains("l10n[.deleteFolder]"), "Shared folder context menu must never render Delete Folder")
            XCTAssertFalse(sharedMenuBlock.contains("onDeleteFolder"), "Shared folder context menu must never wire Delete Folder action")
        } else {
            XCTFail("Expected split shared vs linked folder branches in SidebarContextMenu.swift")
        }

        // 5. All UX-3 localization keys & helpers across EN / TR / DE (zero Git jargon, zero legacy nouns)
        let ux3Keys: [ClarityL10n.Key] = [
            .moreOptions,
            .makePublicConfirmTitle,
            .makePublicConfirmButton,
            .linkCopiedWhatsAppToast,
            .sendLinkByEmail,
            .addButton,
            .ignoreButton,
            .requestAccessWaitingNote,
            .youreInToast,
            .signInWithAnotherAccount,
            .declineInvitation,
            .shareViaPrompt,
            .lookupChecking,
        ]
        let previousLang = ClarityL10n.shared.language
        defer { ClarityL10n.shared.language = previousLang }

        let forbiddenRegex = try NSRegularExpression(
            pattern: #"\b(git|commit|commits|push|pushes|pushed|pull|pulls|pulled|branch|branches|merge|merges|merged|pull\s+request|pull\s+requests|pr|prs|repository|repositories|fork|forks|forked|token|tokens|relay|sha|sha1|ortak\s+alan|geteilter\s+bereich|space|spaces)\b"#,
            options: [.caseInsensitive]
        )
        for lang in AppLanguage.allCases {
            ClarityL10n.shared.language = lang
            let l10n = ClarityL10n.shared
            var samples = ux3Keys.map { ClarityL10n.string(for: $0, language: lang) }
            samples.append(contentsOf: [
                l10n.shareDialogTitle(for: "Anatomy"),
                l10n.shareDialogYouLabel("akif"),
                l10n.isThisGitHubUser("ali"),
                l10n.emailInviteNoMatchNotice("ali@example.com"),
                l10n.userNotFoundHint("ghost"),
                l10n.userAsksForAccess("ali"),
                l10n.needAccessToFolder("Anatomy"),
                l10n.sidebarInvitationTitle(folderName: "Anatomy", owner: "akif"),
                l10n.openClipboardInvitePrompt("Anatomy"),
                l10n.shareViaInviteMessage(folderName: "Anatomy", link: "https://example.invalid/notes"),
                l10n.accessRequestShareMessage(owner: "@akif", folderName: "Anatomy", link: "https://example.invalid/notes"),
            ])

            for sample in samples {
                let scrubbed = sample
                    .replacingOccurrences(of: "https://example.invalid/notes", with: "")
                XCTAssertFalse(scrubbed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                let range = NSRange(scrubbed.startIndex..<scrubbed.endIndex, in: scrubbed)
                if let match = forbiddenRegex.firstMatch(in: scrubbed, options: [], range: range),
                   let swiftRange = Range(match.range, in: scrubbed) {
                    XCTFail("Forbidden term '\(scrubbed[swiftRange])' leaked into UX-3 \(lang.rawValue) string: \(sample)")
                }
            }
        }
    }

    // =========================================================================
    // MARK: - 10. UX-4 Tests (Join Matrix, Hidden Files, Awareness/Unread, Mode Pill, WordDiff, History)
    // =========================================================================

    @MainActor
    func testUX4JoinStateMatrixHiddenSystemNotesFolderMetadataAndBackwardCompatWorkspaceJSON() async throws {
        // 1. All 6 JoinStateActionResolver visitor states strictly return 1 primary CTA (§5.4)
        // State 1: Already in library -> Open (any role/visibility)
        let inLib = JoinStateActionResolver.resolve(
            isSignedIn: false, isAlreadyInLibrary: true, visibility: .public, role: .reader, hasPendingInvitation: false
        )
        XCTAssertEqual(inLib.primary, .open)
        XCTAssertNil(inLib.secondary)
        XCTAssertTrue(inLib.showsFolderHome)
        XCTAssertFalse(inLib.showsSuggestingBadge)

        // State 2: Signed in + Pending Invitation -> Join folder (+ Decline)
        let invited = JoinStateActionResolver.resolve(
            isSignedIn: true, isAlreadyInLibrary: false, visibility: .private, role: .invited, hasPendingInvitation: true
        )
        XCTAssertEqual(invited.primary, .joinFolder)
        XCTAssertEqual(invited.secondary, .declineInvitation)
        XCTAssertTrue(invited.showsFolderHome)

        // State 3: Signed out + Public -> Add to my notes (+ Sign in to suggest)
        let pubAnon = JoinStateActionResolver.resolve(
            isSignedIn: false, isAlreadyInLibrary: false, visibility: .public, role: .reader, hasPendingInvitation: false
        )
        XCTAssertEqual(pubAnon.primary, .addToMyNotes)
        XCTAssertEqual(pubAnon.secondary, .signInToSuggest)
        XCTAssertTrue(pubAnon.showsFolderHome)

        // State 4: Signed out + Private -> Continue with GitHub (no Folder Home)
        let privAnon = JoinStateActionResolver.resolve(
            isSignedIn: false, isAlreadyInLibrary: false, visibility: .private, role: .noAccess, hasPendingInvitation: false
        )
        XCTAssertEqual(privAnon.primary, .continueWithGitHub)
        XCTAssertNil(privAnon.secondary)
        XCTAssertFalse(privAnon.showsFolderHome)

        // State 5: Signed in + Private + noAccess + no invitation -> Request access (NEVER .joinFolder!)
        let privNoAccess = JoinStateActionResolver.resolve(
            isSignedIn: true, isAlreadyInLibrary: false, visibility: .private, role: .noAccess, hasPendingInvitation: false
        )
        XCTAssertEqual(privNoAccess.primary, .requestAccess)
        XCTAssertEqual(privNoAccess.secondary, .signInWithAnotherAccount)
        XCTAssertFalse(privNoAccess.showsFolderHome)
        XCTAssertNotEqual(privNoAccess.primary, .joinFolder)

        // State 6: Signed in + Public (contributor vs editor) -> Add to my notes + Suggesting badge only when !canEditDirectly
        let pubContrib = JoinStateActionResolver.resolve(
            isSignedIn: true, isAlreadyInLibrary: false, visibility: .public, role: .contributor, hasPendingInvitation: false
        )
        XCTAssertEqual(pubContrib.primary, .addToMyNotes)
        XCTAssertNil(pubContrib.secondary)
        XCTAssertTrue(pubContrib.showsFolderHome)
        XCTAssertTrue(pubContrib.showsSuggestingBadge)

        let pubEditor = JoinStateActionResolver.resolve(
            isSignedIn: true, isAlreadyInLibrary: false, visibility: .public, role: .editor, hasPendingInvitation: false
        )
        XCTAssertEqual(pubEditor.primary, .addToMyNotes)
        XCTAssertTrue(pubEditor.showsFolderHome)
        XCTAssertFalse(pubEditor.showsSuggestingBadge)

        // 2. Hidden root system files vs visible nested docs/README.md (§4.3)
        XCTAssertTrue(LibraryNote.isHiddenSystemNotePath("README.md"))
        XCTAssertTrue(LibraryNote.isHiddenSystemNotePath("AGENTS.md"))
        XCTAssertTrue(LibraryNote.isHiddenSystemNotePath("INDEX.md"))
        XCTAssertTrue(LibraryNote.isHiddenSystemNotePath(".claritypad/space.json"))
        XCTAssertTrue(LibraryNote.isHiddenSystemNotePath(".claritypad/prompts/contribute.md"))
        XCTAssertFalse(LibraryNote.isHiddenSystemNotePath("docs/README.md"))
        XCTAssertFalse(LibraryNote.isHiddenSystemNotePath("guides/AGENTS.md"))
        XCTAssertFalse(LibraryNote.isHiddenSystemNotePath("cardiac-cycle.md"))

        // 3. SpaceJoinPreview metadata: hasClarityPadConfig == false when .claritypad/space.json is absent + subtitlePath
        let nestedBody = "# Nested Guide\n\nSubdirectory doc."
        let rootReadmeBody = "# Plain Repo README"
        let nestedSha = GitBlobHash.sha1Hex(of: nestedBody)
        let rootReadmeSha = GitBlobHash.sha1Hex(of: rootReadmeBody)
        let (store, _, sessionID, _) = try makeMockStore(subDirectory: "ux4-join-preview") { req in
            switch (req.method, req.url.path) {
            case ("GET", "/repos/nonclarity/plain-docs"):
                return mockJSONResponse(url: req.url, json: [
                    "id": 4010,
                    "name": "plain-docs",
                    "full_name": "nonclarity/plain-docs",
                    "owner": ["login": "nonclarity", "avatar_url": "https://avatars.githubusercontent.com/u/4010"],
                    "private": false,
                    "default_branch": "main",
                    "updated_at": "2026-12-02T10:00:00Z",
                    "permissions": ["admin": false, "maintain": false, "push": false, "pull": true],
                ])
            case ("GET", "/user/repository_invitations"):
                return mockJSONResponse(url: req.url, json: [])
            case ("GET", "/repos/nonclarity/plain-docs/git/ref/heads/main"):
                return mockJSONResponse(url: req.url, json: ["object": ["sha": "plain_head"]])
            case ("GET", "/repos/nonclarity/plain-docs/git/commits/plain_head"):
                return mockJSONResponse(url: req.url, json: [
                    "sha": "plain_head",
                    "message": "Docs commit",
                    "tree": ["sha": "plain_tree"],
                    "author": ["name": "Nora", "date": "2026-12-02T11:30:00Z"],
                ])
            case ("GET", "/repos/nonclarity/plain-docs/git/trees/plain_tree"):
                return mockJSONResponse(url: req.url, json: [
                    "tree": [
                        ["path": "README.md", "mode": "100644", "type": "blob", "sha": rootReadmeSha, "size": rootReadmeBody.utf8.count],
                        ["path": "docs/README.md", "mode": "100644", "type": "blob", "sha": nestedSha, "size": nestedBody.utf8.count],
                    ],
                ])
            case ("GET", "/repos/nonclarity/plain-docs/git/blobs/\(nestedSha)"):
                return mockJSONResponse(url: req.url, json: [
                    "content": Data(nestedBody.utf8).base64EncodedString(),
                    "encoding": "base64",
                    "size": nestedBody.utf8.count,
                ])
            case ("GET", "/repos/nonclarity/plain-docs/git/blobs/\(rootReadmeSha)"):
                return mockJSONResponse(url: req.url, json: [
                    "content": Data(rootReadmeBody.utf8).base64EncodedString(),
                    "encoding": "base64",
                    "size": rootReadmeBody.utf8.count,
                ])
            default:
                if req.url.host == "raw.githubusercontent.com" {
                    if req.url.path.hasSuffix("/docs/README.md") {
                        return mockTextResponse(url: req.url, text: nestedBody)
                    }
                    if req.url.path.hasSuffix("/README.md") {
                        return mockTextResponse(url: req.url, text: rootReadmeBody)
                    }
                }
                return mockEmptyResponse(url: req.url, status: 404)
            }
        }
        defer { MockSharedSpacesURLProtocol.unregister(sessionID) }

        let preview = try await store.inspectSpaceLink("https://akifulutas.github.io/claritypad/#space=gh:nonclarity/plain-docs")
        XCTAssertFalse(preview.hasClarityPadConfig, "Missing .claritypad/space.json must set hasClarityPadConfig = false (§5.4.1)")
        XCTAssertEqual(preview.ownerLogin, "nonclarity")
        XCTAssertEqual(preview.noteCount, 1, "Root README.md is hidden; nested docs/README.md is counted")
        XCTAssertEqual(preview.previewNotes.map(\.path), ["docs/README.md"])
        XCTAssertEqual(preview.previewNotes.first?.subtitlePath, "docs/README")
        let joinRes = JoinStateActionResolver.resolve(for: preview, isSignedIn: true)
        XCTAssertEqual(joinRes.primary, .addToMyNotes)
        XCTAssertTrue(joinRes.showsSuggestingBadge)

        // 4. Hidden files filter in LibraryStore counts, sections & sharedDisplayPathLabel
        var s = store
        let sharedFolder = s.createFolder(name: "Bio Notes")
        let rootSys = s.createNote(in: sharedFolder.id, title: "README", content: rootReadmeBody, kind: .markdownFile, titleManual: true, select: false)
        let nestedDoc = s.createNote(in: sharedFolder.id, title: "Nested Guide", content: nestedBody, kind: .markdownFile, titleManual: true, select: false)
        let regular = s.createNote(in: sharedFolder.id, title: "Enzymes", content: "# Enzymes\n\nKm and Vmax.", kind: .markdownFile, titleManual: true, select: false)
        s = try attachSharedSpaceMetadata(
            store: s,
            folderId: sharedFolder.id,
            config: SharedSpaceConfig(owner: "Akifulutas", repo: "bio-notes", role: .owner, visibility: .private),
            noteRemotes: [
                rootSys.id: SharedNoteRemote(path: "README.md", baseBlobSha: GitBlobHash.sha1Hex(of: rootReadmeBody)),
                nestedDoc.id: SharedNoteRemote(path: "docs/README.md", baseBlobSha: GitBlobHash.sha1Hex(of: nestedBody)),
                regular.id: SharedNoteRemote(path: "enzymes.md", baseBlobSha: "enz_sha"),
            ]
        )
        s.selectFolder(sharedFolder.id)
        let visibleIDs = Set(s.displayedSections.flatMap(\.notes).map(\.id))
        XCTAssertFalse(visibleIDs.contains(rootSys.id), "Root README.md must be hidden in Column 2")
        XCTAssertTrue(visibleIDs.contains(nestedDoc.id), "Nested docs/README.md must remain visible")
        XCTAssertTrue(visibleIDs.contains(regular.id))
        XCTAssertEqual(s.folderNoteCounts[sharedFolder.id], 2)
        let fetchedNested = try XCTUnwrap(s.index.notes.first(where: { $0.id == nestedDoc.id }))
        XCTAssertEqual(fetchedNested.sharedDisplayPathLabel, "docs/README")

        // 5. Backward compatibility: pre-UX-4 workspace.json (lacking preferredMode, cachedRecentEditors, lastSeenBlobSha, lastEditedBy*) decodes cleanly
        let preUX4JSON = """
        {
          "version": 1,
          "folders": [
            {
              "id": "f1",
              "name": "Legacy Shared",
              "directoryName": "Legacy Shared",
              "createdAt": 1764547200000,
              "updatedAt": 1764547200000,
              "order": 0,
              "sharedSpace": {
                "provider": "github",
                "owner": "akif",
                "repo": "legacy-shared",
                "branch": "main",
                "role": "editor",
                "visibility": "private",
                "language": "en",
                "lastSyncedCommitSha": "abc123",
                "status": "synced"
              }
            }
          ],
          "notes": [
            {
              "id": "n1",
              "folderId": "f1",
              "relativePath": "notes/n1.md",
              "title": "Legacy Note",
              "titleManual": false,
              "kind": "markdown-file",
              "order": 0,
              "createdAt": 1764547200000,
              "updatedAt": 1764547200000,
              "byteSize": 20,
              "contentHash": "hash1",
              "snippet": "Hello",
              "searchText": "Hello",
              "remote": {
                "path": "legacy-note.md",
                "baseBlobSha": "blob_old_1",
                "lastSyncedAt": 1764547200000,
                "conflictState": "none"
              }
            }
          ],
          "ui": {}
        }
        """
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .millisecondsSince1970
        let decodedLegacy = try dec.decode(LibraryWorkspaceIndex.self, from: Data(preUX4JSON.utf8))
        XCTAssertEqual(decodedLegacy.folders.first?.sharedSpace?.effectiveMode, .editing)
        XCTAssertNil(decodedLegacy.folders.first?.sharedSpace?.preferredMode)
        XCTAssertNil(decodedLegacy.folders.first?.sharedSpace?.cachedRecentEditors)
        XCTAssertNil(decodedLegacy.notes.first?.remote?.lastSeenBlobSha)
        XCTAssertNil(decodedLegacy.notes.first?.remote?.lastEditedByName)
        XCTAssertNil(decodedLegacy.notes.first?.remote?.pendingSuggestionSentAt)
    }

    @MainActor
    func testUX4UnreadTrackingShowChangesAvatarsModePillSameRepoSuggestionWordDiffAndGroupedHistory() async throws {
        let suiteName = "ClarityPadTests.UX4.\(UUID().uuidString)"
        let isolatedDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }

        let prevSeenText = "# Action Potential\n\nResting potential is -70 mV.\n"
        let prevSeenSha = GitBlobHash.sha1Hex(of: prevSeenText)
        let currentRemoteText = "# Action Potential\n\nResting potential is -70 mV.\nDepolarization opens sodium channels.\n"
        let currentRemoteSha = GitBlobHash.sha1Hex(of: currentRemoteText)

        let forkRequested = LockedBox(false)
        let sameRepoBranches = LockedBox<[String]>([])
        let prHeadSent = LockedBox<String?>(nil)

        let (initialStore, engine, sessionID, rootURL) = try makeMockStore(
            subDirectory: "ux4-awareness-mode",
            account: GitHubAccountSession(
                login: "levent",
                name: "Levent",
                avatarURL: "https://avatars.githubusercontent.com/u/77?v=4",
                scopes: ["repo"],
                isPublicOnly: false
            ),
            defaults: isolatedDefaults
        ) { req in
            switch (req.method, req.url.path) {
            case ("GET", "/repos/Akifulutas/neuro/commits"):
                return mockJSONResponse(url: req.url, json: [
                    [
                        "sha": "comm_2",
                        "commit": [
                            "message": "Update Action Potential",
                            "author": ["name": "Selin Kaya", "date": "2026-12-02T14:00:00Z"],
                        ],
                        "author": ["login": "selin", "avatar_url": "https://avatars.githubusercontent.com/u/902?v=4"],
                    ],
                    [
                        "sha": "comm_1",
                        "commit": [
                            "message": "Update Synapse",
                            "author": ["name": "Selin Kaya", "date": "2026-12-02T13:00:00Z"],
                        ],
                        "author": ["login": "selin", "avatar_url": "https://avatars.githubusercontent.com/u/902?v=4"],
                    ],
                    [
                        "sha": "comm_0",
                        "commit": [
                            "message": "Create space Neuro",
                            "author": ["name": "Akif Ulutas", "date": "2026-12-01T10:00:00Z"],
                        ],
                        "author": ["login": "Akifulutas", "avatar_url": "https://avatars.githubusercontent.com/u/1?v=4"],
                    ],
                ])
            case ("POST", "/repos/Akifulutas/neuro/forks"):
                forkRequested.withLock { $0 = true }
                return mockEmptyResponse(url: req.url, status: 500)
            case ("GET", "/repos/Akifulutas/neuro/git/ref/heads/main"):
                return mockJSONResponse(url: req.url, json: ["object": ["sha": "head_main_42"]])
            case ("GET", "/repos/Akifulutas/neuro/git/commits/head_main_42"):
                return mockJSONResponse(url: req.url, json: ["sha": "head_main_42", "message": "HEAD", "tree": ["sha": "tree_main_42"]])
            case ("POST", "/repos/Akifulutas/neuro/git/refs"):
                if let ref = req.jsonObject()?["ref"] as? String {
                    sameRepoBranches.withLock { $0.append(ref) }
                }
                return mockJSONResponse(url: req.url, status: 201, json: ["ref": req.jsonObject()?["ref"] as? String ?? ""])
            case ("POST", "/repos/Akifulutas/neuro/git/trees"):
                return mockJSONResponse(url: req.url, status: 201, json: ["sha": "sugg_tree_sha"])
            case ("POST", "/repos/Akifulutas/neuro/git/commits"):
                return mockJSONResponse(url: req.url, status: 201, json: ["sha": "sugg_commit_sha"])
            case ("PATCH", "/repos/Akifulutas/neuro/git/refs/heads/main"):
                return mockJSONResponse(url: req.url, json: ["object": ["sha": "sugg_commit_sha"]])
            default:
                if req.method == "PATCH", req.url.path.hasPrefix("/repos/Akifulutas/neuro/git/refs/heads/claritypad/") {
                    return mockJSONResponse(url: req.url, json: ["object": ["sha": "sugg_commit_sha"]])
                }
                if req.method == "POST", req.url.path == "/repos/Akifulutas/neuro/pulls" {
                    let body = req.jsonObject() ?? [:]
                    let head = body["head"] as? String
                    prHeadSent.withLock { $0 = head }
                    return mockJSONResponse(url: req.url, status: 201, json: [
                        "id": 910,
                        "number": 19,
                        "title": body["title"] as? String ?? "Suggestion",
                        "body": body["body"] as? String ?? "",
                        "state": "open",
                        "created_at": "2026-12-02T14:30:00Z",
                        "user": ["login": "levent", "avatar_url": "https://avatars.githubusercontent.com/u/77?v=4"],
                        "head": ["ref": head ?? "", "repo": ["full_name": "Akifulutas/neuro"]],
                        "base": ["ref": "main"],
                    ])
                }
                return mockEmptyResponse(url: req.url, status: 404)
            }
        }
        defer { MockSharedSpacesURLProtocol.unregister(sessionID) }

        var store = initialStore
        let folder = store.createFolder(name: "Neuro")
        let unreadNote = store.createNote(in: folder.id, title: "Action Potential", content: currentRemoteText, kind: .markdownFile, titleManual: true, select: false)
        let selfEditedNote = store.createNote(in: folder.id, title: "Synapse", content: "# Synapse\n\nSelf edit.", kind: .markdownFile, titleManual: true, select: false)
        let sysReadme = store.createNote(in: folder.id, title: "README", content: "# README", kind: .markdownFile, titleManual: true, select: false)
        let otherFolder = store.createFolder(name: "Local")
        let otherNote = store.createNote(in: otherFolder.id, title: "Other", content: "# Other", select: true)
        XCTAssertEqual(store.index.activeNoteId, otherNote.id)

        engine.baseCache.save(prevSeenText, forSha: prevSeenSha)

        store = try attachSharedSpaceMetadata(
            store: store,
            folderId: folder.id,
            config: SharedSpaceConfig(
                owner: "Akifulutas",
                repo: "neuro",
                role: .editor,
                visibility: .private,
                lastSyncedCommitSha: "head_main_42",
                status: .synced
            ),
            noteRemotes: [
                unreadNote.id: SharedNoteRemote(
                    path: "action-potential.md",
                    baseBlobSha: currentRemoteSha,
                    lastSeenBlobSha: prevSeenSha,
                    lastEditedByName: "Selin Kaya",
                    lastEditedByLogin: "selin",
                    lastEditedAt: Date(timeIntervalSince1970: 1_796_220_000),
                    lastEditedBySelf: false
                ),
                selfEditedNote.id: SharedNoteRemote(
                    path: "synapse.md",
                    baseBlobSha: "syn_new",
                    lastSeenBlobSha: "syn_old",
                    lastEditedBySelf: true
                ),
                sysReadme.id: SharedNoteRemote(
                    path: "README.md",
                    baseBlobSha: "readme_new",
                    lastSeenBlobSha: "readme_old",
                    lastEditedBySelf: false
                ),
            ]
        )

        // 1. Unread count, hidden exclusion & self-edit exclusion
        XCTAssertTrue(store.isNoteUnread(unreadNote.id))
        XCTAssertFalse(store.isNoteUnread(selfEditedNote.id), "Own edits must never count as unread")
        XCTAssertFalse(store.isNoteUnread(sysReadme.id), "Hidden system files must never count as unread")
        XCTAssertEqual(store.unreadCount(inFolderId: folder.id), 1)
        XCTAssertEqual(store.changedSinceLastVisitNoteIds(inFolderId: folder.id), [unreadNote.id])

        // 2. Selecting unread note marks seen while preserving baseline for Show changes!
        store.selectNote(unreadNote.id)
        XCTAssertFalse(store.isNoteUnread(unreadNote.id), "Opening an unread note clears its unread dot")
        XCTAssertEqual(store.unreadCount(inFolderId: folder.id), 0)
        XCTAssertEqual(store.changedSinceLastVisitNoteIds(inFolderId: folder.id), [unreadNote.id],
                       "Banner note ID stays active after opening until dismissed")

        store.toggleShowChanges()
        XCTAssertTrue(store.isShowingChangeHighlights)
        let changedLines = store.changedLinesSinceLastVisit(forNoteId: unreadNote.id)
        XCTAssertTrue(changedLines.contains(where: { $0.kind == .added && $0.text.contains("Depolarization opens sodium channels.") }))

        store.dismissChangedSinceLastVisitBanner(forFolderId: folder.id)
        XCTAssertFalse(store.isShowingChangeHighlights)
        XCTAssertTrue(store.changedSinceLastVisitNoteIds(inFolderId: folder.id).isEmpty)

        // 3. Editor avatars deduped & lastEditedDisplayInfo localized
        let avatars = await store.refreshFolderEditorAvatars(folderId: folder.id)
        XCTAssertEqual(avatars.map(\.login), ["selin", "Akifulutas"])
        XCTAssertEqual(avatars.first?.initials, "SK")
        await store.refreshNoteLastEditedAttribution(noteId: unreadNote.id)
        let attrInfo = try XCTUnwrap(store.lastEditedDisplayInfo(
            forNoteId: unreadNote.id,
            referenceDate: Date(timeIntervalSince1970: 1_796_220_300), // +5 min
            language: .english
        ))
        XCTAssertEqual(attrInfo.authorName, "Selin Kaya")
        XCTAssertEqual(attrInfo.relativeTime, "5 min ago")
        XCTAssertFalse(attrInfo.isSelf)

        // 4. Mode pill (editing <-> suggesting) persistence & Editor same-repo branch PR (§5.6)
        XCTAssertEqual(store.availableInteractionModes(forFolderId: folder.id), [.editing, .suggesting])
        XCTAssertTrue(store.canSwitchInteractionMode(forFolderId: folder.id))
        store.setInteractionMode(.suggesting, forFolderId: folder.id)
        XCTAssertEqual(store.interactionMode(forFolderId: folder.id), .suggesting)

        let reloaded = LibraryStore(rootURL: rootURL, preloadActiveNote: true, spaceSyncEngine: engine)
        XCTAssertEqual(reloaded.interactionMode(forFolderId: folder.id), .suggesting)

        let suggestion = try await reloaded.submitSuggestion(forNoteId: unreadNote.id, message: "Clarify sodium channel timing")
        XCTAssertEqual(suggestion.number, 19)
        XCTAssertFalse(forkRequested.current, "Editors in Suggesting mode must create a same-repo branch without forking")
        XCTAssertEqual(sameRepoBranches.current.count, 1)
        XCTAssertTrue(sameRepoBranches.current.first?.hasPrefix("refs/heads/claritypad/levent/") == true)
        XCTAssertFalse(prHeadSent.current?.contains(":") == true, "Same-repo PR head must be branch name without fork owner prefix")
        let updatedNote = try XCTUnwrap(reloaded.index.notes.first(where: { $0.id == unreadNote.id }))
        XCTAssertNotNil(updatedNote.remote?.pendingSuggestionSentAt, "Submitting suggestion marks Suggested · waiting timestamp")

        // Reader & contributor modes
        let readerFolder = reloaded.createFolder(name: "Read Only")
        let sRead = try attachSharedSpaceMetadata(
            store: reloaded,
            folderId: readerFolder.id,
            config: SharedSpaceConfig(owner: "x", repo: "r", role: .reader, visibility: .public)
        )
        XCTAssertEqual(sRead.availableInteractionModes(forFolderId: readerFolder.id), [.viewing])
        XCTAssertFalse(sRead.canSwitchInteractionMode(forFolderId: readerFolder.id))

        // 5. Named conflict copy (§5.7) across EN/TR/DE + fallback
        let conflictDate = Date(timeIntervalSince1970: 1_796_169_600) // 2026-12-02 UTC
        XCTAssertEqual(
            SpaceSyncEngine.conflictSiblingTitle(for: "Cardiac", authorName: "Ali Demir", date: conflictDate, language: .english),
            "Cardiac (Ali Demir's copy, 2026-12-02)"
        )
        XCTAssertEqual(
            SpaceSyncEngine.conflictSiblingTitle(for: "Cardiac", authorName: "Ali Demir", date: conflictDate, language: .turkish),
            "Cardiac (Ali Demir kopyası, 2026-12-02)"
        )
        XCTAssertEqual(
            SpaceSyncEngine.conflictSiblingTitle(for: "Cardiac", authorName: "Ali Demir", date: conflictDate, language: .german),
            "Cardiac (Kopie von Ali Demir, 2026-12-02)"
        )
        XCTAssertEqual(
            SpaceSyncEngine.conflictSiblingTitle(for: "Cardiac", authorName: nil, date: conflictDate, language: .english),
            "Cardiac (my version, 2026-12-02)"
        )

        // 6. WordDiff lossless tokenization, inline changes & >3500 token line fallback
        let sampleMD = "Hello, world! Resting -70 mV.\nNext line."
        XCTAssertEqual(WordDiff.tokenize(sampleMD).joined(), sampleMD)
        let wordTokens = WordDiff.diff(old: "The sodium channel opens slowly.", new: "The potassium channel closes quickly.")
        XCTAssertTrue(wordTokens.contains(where: { $0.kind == .removed && $0.text.contains("sodium") }))
        XCTAssertTrue(wordTokens.contains(where: { $0.kind == .added && $0.text.contains("potassium") }))
        XCTAssertEqual(
            wordTokens.filter { $0.kind != .added }.map(\.text).joined(),
            "The sodium channel opens slowly."
        )
        XCTAssertEqual(
            wordTokens.filter { $0.kind != .removed }.map(\.text).joined(),
            "The potassium channel closes quickly."
        )

        // Large-doc >3500 token fallback reconstructs both sides accurately
        let hugeOld = (0..<2000).map { "word\($0)" }.joined(separator: " ")
        let hugeNew = hugeOld + " appended"
        let hugeTokens = WordDiff.diff(old: hugeOld, new: hugeNew)
        XCTAssertEqual(hugeTokens.filter { $0.kind != .added }.map(\.text).joined(), hugeOld)
        XCTAssertEqual(hugeTokens.filter { $0.kind != .removed }.map(\.text).joined(), hugeNew)

        // 7. Day-grouped version history & plain human summaries + relative times (§5.8)
        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = TimeZone(secondsFromGMT: 0)!
        let refNow = utcCal.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 15, minute: 0))!
        let todayCommit = SpaceCommit(sha: "c1", message: "Update notes.md", authorName: "Ali", authorLogin: "ali", authorAvatarURL: nil, date: refNow.addingTimeInterval(-300))
        let yesterdayCommit = SpaceCommit(sha: "c2", message: "Merge pull request #7 from selin/claritypad-note", authorName: "Akif", authorLogin: "akif", authorAvatarURL: nil, date: refNow.addingTimeInterval(-86_400))
        let squashCommit = SpaceCommit(sha: "c2b", message: "Fix wording (#8)", authorName: "Selin", authorLogin: "selin", authorAvatarURL: nil, date: refNow.addingTimeInterval(-86_400))
        let olderCommit = SpaceCommit(sha: "c3", message: "Restore notes.md from older commit", authorName: "Akif", authorLogin: "akif", authorAvatarURL: nil, date: refNow.addingTimeInterval(-86_400 * 5))

        XCTAssertEqual(todayCommit.humanSummary(language: .english), "Edited")
        XCTAssertEqual(yesterdayCommit.humanSummary(language: .english), "Suggestion from @selin accepted")
        XCTAssertEqual(squashCommit.humanSummary(language: .english), "Suggestion from @selin accepted")
        XCTAssertEqual(olderCommit.humanSummary(language: .english), "Restored earlier version")
        XCTAssertEqual(olderCommit.humanSummary(language: .german), "Frühere Version wiederhergestellt")

        let enGroups = SpaceCommit.groupByDay([todayCommit, yesterdayCommit, olderCommit], language: .english, referenceDate: refNow, calendar: utcCal)
        XCTAssertEqual(enGroups.map(\.title).prefix(2).map { $0 }, ["Today", "Yesterday"])
        XCTAssertEqual(enGroups.count, 3)

        let trGroups = SpaceCommit.groupByDay([todayCommit, yesterdayCommit], language: .turkish, referenceDate: refNow, calendar: utcCal)
        XCTAssertEqual(trGroups.map(\.title), ["Bugün", "Dün"])

        let deGroups = SpaceCommit.groupByDay([todayCommit, yesterdayCommit], language: .german, referenceDate: refNow, calendar: utcCal)
        XCTAssertEqual(deGroups.map(\.title), ["Heute", "Gestern"])

        XCTAssertEqual(SpaceRelativeTimeFormatter.format(refNow.addingTimeInterval(-20), relativeTo: refNow, language: .english), "just now")
        XCTAssertEqual(SpaceRelativeTimeFormatter.format(refNow.addingTimeInterval(-300), relativeTo: refNow, language: .turkish), "5 dk önce")
        XCTAssertEqual(SpaceRelativeTimeFormatter.format(refNow.addingTimeInterval(-7200), relativeTo: refNow, language: .german), "vor 2 Std.")
    }

    @MainActor
    func testUX4UIStructureToolbarOrderHistoryPanelWordDiffAndLocalization() throws {
        let viewsDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("ClarityPad/Views")

        let workspaceSource = try String(contentsOf: viewsDir.appendingPathComponent("LibraryWorkspaceView.swift"), encoding: .utf8)
        let foldersSource = try String(contentsOf: viewsDir.appendingPathComponent("LibraryFoldersColumnView.swift"), encoding: .utf8)
        let notesSource = try String(contentsOf: viewsDir.appendingPathComponent("LibraryNotesColumnView.swift"), encoding: .utf8)
        let stageSource = try String(contentsOf: viewsDir.appendingPathComponent("LibraryEditorStageView.swift"), encoding: .utf8)
        let joinSource = try String(contentsOf: viewsDir.appendingPathComponent("JoinSpaceView.swift"), encoding: .utf8)
        let historySource = try String(contentsOf: viewsDir.appendingPathComponent("VersionHistorySheet.swift"), encoding: .utf8)
        let conflictSource = try String(contentsOf: viewsDir.appendingPathComponent("SpaceConflictCompareView.swift"), encoding: .utf8)
        let suggestionSource = try String(contentsOf: viewsDir.appendingPathComponent("SuggestionReviewView.swift"), encoding: .utf8)
        let shareSource = try String(contentsOf: viewsDir.appendingPathComponent("ShareSpaceSheet.swift"), encoding: .utf8)

        // 1. Unified 1-Control Stage toolbar (NEXT-0: Sync/Mode/People/Share consolidated into single Hub) & zero standalone Save Status on shared notes
        XCTAssertTrue(workspaceSource.contains("if activeSpace == nil {\n                            toolbarSaveStatus\n                        }"))
        XCTAssertFalse(workspaceSource.contains("SpaceSyncStatusToolbarPill("))
        XCTAssertFalse(workspaceSource.contains("SpaceToolbarAvatarsPill("))
        XCTAssertFalse(workspaceSource.contains("SpaceInteractionModeToolbarPill("))
        let toolbarMarkers = [
            "LibraryViewModeButton(",
            "shareToolbarButton(for: activeNote)",
        ]
        var cursor = workspaceSource.startIndex
        for marker in toolbarMarkers {
            let found = workspaceSource.range(of: marker, range: cursor..<workspaceSource.endIndex)
            XCTAssertNotNil(found, "Missing toolbar element '\(marker)' in unified toolbar order")
            if let found { cursor = found.upperBound }
        }
        XCTAssertTrue(workspaceSource.contains("SpaceUnifiedShareHubButton("))
        XCTAssertTrue(shareSource.contains("struct SpaceUnifiedShareHubButton"))
        // Sidebar account chip must never nest AsyncImage inside AppKit Menu label (causes unclipped full-res avatar)
        XCTAssertTrue(foldersSource.contains("isAccountPopoverPresented"))
        XCTAssertTrue(foldersSource.contains(".clipped()\n            .clipShape(Circle())"))

        // 2. Column 1 & Column 2 awareness, unread dots, headers & badges (§4.2, §4.3)
        XCTAssertTrue(foldersSource.contains("if unreadCount > 0 {"))
        XCTAssertTrue(foldersSource.contains("l10n.notesChangedSinceLastVisit(unreadCount)"))
        XCTAssertTrue(notesSource.contains("l10n.sharedWithPeopleCount(max(1, collaboratorsCount))"))
        XCTAssertTrue(notesSource.contains(".accessibilityIdentifier(\"notes-shared-folder-header\")"))
        XCTAssertTrue(notesSource.contains("if isInSharedSpace && note.pendingSuggestionSentAt != nil {"))
        XCTAssertTrue(notesSource.contains("Text(l10n[.suggestedWaiting])"))

        // 3. Join View 1-button matrix & Folder Home (§5.4, §5.4.1)
        XCTAssertTrue(joinSource.contains("let resolution = JoinStateActionResolver.resolve(for: preview, isSignedIn: store.isSignedInToGitHub)"))
        XCTAssertTrue(joinSource.contains("if resolution.showsFolderHome"))
        XCTAssertTrue(joinSource.contains("l10n.sharedByMeta("))
        XCTAssertTrue(joinSource.contains("if !preview.hasClarityPadConfig {"))
        XCTAssertTrue(joinSource.contains("l10n[.notCreatedWithClarityPad]"))

        // 4. Stage banners, last-edited attribution & change highlights (§5.5, §5.6)
        XCTAssertTrue(workspaceSource.contains("store.lastEditedDisplayInfo(forNoteId: activeNote.id"))
        XCTAssertTrue(workspaceSource.contains("l10n.lastEditedBy(name: info.authorName, time: info.relativeTime)"))
        XCTAssertTrue(workspaceSource.contains("let changedIds = store.changedSinceLastVisitNoteIds(inFolderId: activeFolder.id)"))
        XCTAssertTrue(workspaceSource.contains("l10n.notesChangedSinceLastVisit(changedIds.count)"))
        XCTAssertTrue(workspaceSource.contains("store.toggleShowChanges()"))
        XCTAssertTrue(workspaceSource.contains("l10n.suggestionsWaitingBanner(openSuggestions.count)"))
        XCTAssertTrue(stageSource.contains("var lastEditedCaption: String? = nil"))
        XCTAssertTrue(stageSource.contains("var highlightedAddedLines: Set<Int> = []"))

        // 5. Right-side Stage Version History panel (§5.8) + named conflict copies (§5.7)
        XCTAssertTrue(workspaceSource.contains("VersionHistoryStageView("))
        XCTAssertTrue(historySource.contains("struct VersionHistoryStageView: View"))
        XCTAssertTrue(historySource.contains("SpaceCommit.groupByDay(entries, language: l10n.language)"))
        XCTAssertTrue(historySource.contains("selected.humanSummary(language: l10n.language)"))
        XCTAssertTrue(historySource.contains("l10n[.restoreThisVersion]"))
        XCTAssertTrue(historySource.contains(".keyboardShortcut(.escape, modifiers: [])"))
        XCTAssertTrue(historySource.contains("onShowToast?(l10n[.versionRestored])"))
        XCTAssertTrue(conflictSource.contains("namedRemoteAuthor.map { l10n.bothVersionsKept(by: $0) }"))
        XCTAssertTrue(conflictSource.contains("namedRemoteAuthor.map { l10n.keepOthersVersion($0) }"))

        // 6. Suggestion review word-level diff, shortcuts A/R/Down & separate-note inside ellipsis (§5.6)
        XCTAssertTrue(suggestionSource.contains("private struct SpaceWordDiffView: View"))
        XCTAssertTrue(suggestionSource.contains("WordDiff.diff(old: oldText, new: newText)"))
        XCTAssertTrue(suggestionSource.contains(".keyboardShortcut(\"a\", modifiers: [])"))
        XCTAssertTrue(suggestionSource.contains(".keyboardShortcut(\"r\", modifiers: [])"))
        XCTAssertTrue(suggestionSource.contains(".keyboardShortcut(.downArrow, modifiers: [])"))
        XCTAssertTrue(suggestionSource.contains("l10n[.acceptAsSeparateNote]"))

        // 7. Ready-made AI Prompt Sheet & words-count warning (§5.10)
        XCTAssertTrue(shareSource.contains("struct PromptTemplateSheet: View"))
        XCTAssertTrue(shareSource.contains("Label(l10n[.copyPromptButton], systemImage: \"doc.on.doc\")"))
        XCTAssertTrue(shareSource.contains("Text(l10n[.promptPasteHint])"))
        XCTAssertTrue(shareSource.contains("l10n.approxWordsOfContext(pack.estimatedWords)"))
        XCTAssertTrue(shareSource.contains("Text(l10n[.largeContextWarning])"))

        // 8. UX-4 localization keys & helpers across EN / TR / DE (zero Git jargon, zero legacy nouns)
        let ux4Keys: [ClarityL10n.Key] = [
            .restoreThisVersion,
            .acceptAsSeparateNote,
            .showChanges,
            .notCreatedWithClarityPad,
            .suggestedWaiting,
            .youAuthorName,
            .hideChanges,
            .historyEdited,
            .copyPromptButton,
            .promptPasteHint,
            .promptConvertSourceDesc,
            .promptContributeDesc,
            .promptMergeIntoMainDesc,
            .promptLintSpaceDesc,
            .noteTypeLabel,
            .noteStatusLabel,
        ]
        let previousLang = ClarityL10n.shared.language
        defer { ClarityL10n.shared.language = previousLang }

        let forbiddenRegex = try NSRegularExpression(
            pattern: #"\b(git|commit|commits|push|pushes|pushed|pull|pulls|pulled|branch|branches|merge|merges|merged|pull\s+request|pull\s+requests|pr|prs|repository|repositories|fork|forks|forked|token|tokens|relay|sha|sha1|ortak\s+alan|geteilter\s+bereich|space|spaces)\b"#,
            options: [.caseInsensitive]
        )
        for lang in AppLanguage.allCases {
            ClarityL10n.shared.language = lang
            let l10n = ClarityL10n.shared
            var samples = ux4Keys.map { ClarityL10n.string(for: $0, language: lang) }
            samples.append(contentsOf: [
                l10n.sharedByMeta(owner: "akif", count: 4, updatedAgo: "5 min ago"),
                l10n.signInToOpenFolder("Anatomy"),
                l10n.sharedWithPeopleCount(1),
                l10n.sharedWithPeopleCount(3),
                l10n.suggestionsWaitingBanner(2),
                l10n.suggestionSentTo("Akif"),
                l10n.restoredVersionFrom("2 Dec"),
                l10n.suggestionFromAccepted("ali"),
                l10n.spacePromptDescription(fileName: "convert-source-to-md.md"),
                l10n.spacePromptDescription(fileName: "contribute.md"),
                l10n.spacePromptDescription(fileName: "merge-into-main.md"),
                l10n.spacePromptDescription(fileName: "lint-space.md"),
            ])

            for sample in samples {
                XCTAssertFalse(sample.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                let range = NSRange(sample.startIndex..<sample.endIndex, in: sample)
                if let match = forbiddenRegex.firstMatch(in: sample, options: [], range: range),
                   let swiftRange = Range(match.range, in: sample) {
                    XCTFail("Forbidden term '\(sample[swiftRange])' leaked into UX-4 \(lang.rawValue) string: \(sample)")
                }
            }
        }
    }

    // =========================================================================
    // MARK: - 11. UX-6 Tests (Coach Marks, Getting Started Guide, §8 Error Matrix, §5.9, §9 A11y)
    // =========================================================================

    @MainActor
    func testUX6CoreCoachMarksGuideAndPlainErrorMatrix() async throws {
        let suiteName = "ClarityPadTests.UX6.\(UUID().uuidString)"
        let isolatedDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }

        // 1. SpaceCoachMarkPlanner pure state table (§7.2)
        XCTAssertNil(SpaceCoachMarkPlanner.nextCoachMark(
            isFeatureEnabled: false,
            coachMarkShownThisSession: false,
            hasSeenShareCoachMark: false,
            hasSeenSharedFolderCoachMark: false,
            hasAtLeastOneVisibleNote: true,
            isActiveFolderShared: false
        ))
        XCTAssertNil(SpaceCoachMarkPlanner.nextCoachMark(
            isFeatureEnabled: true,
            coachMarkShownThisSession: true,
            hasSeenShareCoachMark: false,
            hasSeenSharedFolderCoachMark: false,
            hasAtLeastOneVisibleNote: true,
            isActiveFolderShared: false
        ))
        XCTAssertNil(SpaceCoachMarkPlanner.nextCoachMark(
            isFeatureEnabled: true,
            coachMarkShownThisSession: false,
            hasSeenShareCoachMark: false,
            hasSeenSharedFolderCoachMark: false,
            hasAtLeastOneVisibleNote: true,
            isActiveFolderShared: false,
            isBlockingOverlayPresented: true
        ))
        XCTAssertNil(SpaceCoachMarkPlanner.nextCoachMark(
            isFeatureEnabled: true,
            coachMarkShownThisSession: false,
            hasSeenShareCoachMark: false,
            hasSeenSharedFolderCoachMark: false,
            hasAtLeastOneVisibleNote: false,
            isActiveFolderShared: false
        ))
        XCTAssertEqual(SpaceCoachMarkPlanner.nextCoachMark(
            isFeatureEnabled: true,
            coachMarkShownThisSession: false,
            hasSeenShareCoachMark: false,
            hasSeenSharedFolderCoachMark: false,
            hasAtLeastOneVisibleNote: true,
            isActiveFolderShared: false
        ), .shareButton)
        XCTAssertEqual(SpaceCoachMarkPlanner.nextCoachMark(
            isFeatureEnabled: true,
            coachMarkShownThisSession: false,
            hasSeenShareCoachMark: true,
            hasSeenSharedFolderCoachMark: false,
            hasAtLeastOneVisibleNote: false,
            isActiveFolderShared: true
        ), .sharedFolderModeAndStatus)

        let (initialStore, engine, sessionID, rootURL) = try makeMockStore(
            subDirectory: "ux6-core",
            defaults: isolatedDefaults
        ) { req in
            switch (req.method, req.url.path) {
            case ("PUT", "/repos/Akifulutas/neuro/collaborators/nobody-exists"):
                return mockJSONResponse(url: req.url, status: 404, json: ["message": "Not Found"])
            case ("GET", "/users/nobody-exists"):
                return mockJSONResponse(url: req.url, status: 404, json: ["message": "Not Found"])
            default:
                return mockEmptyResponse(url: req.url, status: 404)
            }
        }
        defer { MockSharedSpacesURLProtocol.unregister(sessionID) }

        // 2. Store coach mark persistence + max-1-per-session + no auto-seeded Getting Started guide
        XCTAssertFalse(initialStore.index.notes.contains(where: { $0.title == "Getting started with shared folders" }),
                       "Boot must NEVER auto-seed Getting started note (§7.4)")
        let localFolder = initialStore.createFolder(name: "Personal")
        _ = initialStore.createNote(in: localFolder.id, title: "Draft 1", content: "# Draft\n\nBody.", select: true)
        XCTAssertEqual(initialStore.activeCoachMark, .shareButton)
        XCTAssertTrue(initialStore.coachMarkShownThisSession)

        initialStore.dismissActiveCoachMark(markAsSeen: true)
        XCTAssertNil(initialStore.activeCoachMark)
        XCTAssertTrue(initialStore.hasSeenShareCoachMark)

        var store = initialStore
        let sharedFolder = store.createFolder(name: "Neuro Shared")
        let sharedNote = store.createNote(in: sharedFolder.id, title: "Synapses", content: "# Synapses\n\nContent.", kind: .markdownFile, titleManual: true, select: false)
        store = try attachSharedSpaceMetadata(
            store: store,
            folderId: sharedFolder.id,
            config: SharedSpaceConfig(
                owner: "Akifulutas",
                repo: "neuro",
                role: .editor,
                visibility: .private,
                lastSyncedCommitSha: "head_1",
                status: .synced
            ),
            noteId: sharedNote.id,
            remote: SharedNoteRemote(path: "synapses.md", baseBlobSha: GitBlobHash.sha1Hex(of: "# Synapses\n\nContent."))
        )
        // Reloaded store has coachMarkShownThisSession == false + hasSeenShareCoachMark == true
        XCTAssertTrue(store.hasSeenShareCoachMark)
        XCTAssertFalse(store.hasSeenSharedFolderCoachMark)
        store.selectFolder(sharedFolder.id)
        XCTAssertEqual(store.activeCoachMark, .sharedFolderModeAndStatus)
        store.dismissActiveCoachMark(markAsSeen: true)
        XCTAssertTrue(store.hasSeenSharedFolderCoachMark)

        let thirdLaunch = LibraryStore(rootURL: rootURL, preloadActiveNote: true, spaceSyncEngine: engine)
        XCTAssertNil(thirdLaunch.evaluateCoachMarkIfNeeded(), "Once both coach marks are dismissed, none reappear")

        // 3. Getting Started Guide EN/TR/DE 6 sections + ASCII screenshots + Reader mode on demand (§7.4)
        for lang in AppLanguage.allCases {
            let guide = SpaceTemplates.gettingStartedGuideMarkdown(language: lang)
            for sectionNum in 1...6 {
                XCTAssertTrue(guide.content.contains("## \(sectionNum)."), "Guide missing section \(sectionNum) in \(lang)")
            }
            XCTAssertTrue(guide.content.contains("```text"), "Guide should include clean ASCII UI preview in \(lang)")
        }
        thirdLaunch.setEditorLayout(.split)
        let openedGuide = thirdLaunch.openGettingStartedGuide(language: .english)
        XCTAssertEqual(openedGuide.title, "Getting started with shared folders")
        XCTAssertEqual(thirdLaunch.index.ui.editorLayout, .readerOnly, "Guide opens in Reader mode")
        XCTAssertNil(thirdLaunch.sharedSpace(forFolderId: openedGuide.folderId), "Guide lives in a local folder")
        let reopenedGuide = thirdLaunch.openGettingStartedGuide(language: .english)
        XCTAssertEqual(reopenedGuide.id, openedGuide.id, "Re-opening guide reuses existing note without duplicates")

        // 4. Plain-language Error Matrix (§8) + actions across EN / TR / DE
        let invLimit = SpaceErrorMapper.presentation(
            for: SharedSpaceError.invitationLimitReached,
            folderId: sharedFolder.id,
            folderName: "Neuro Shared",
            isSignedIn: true,
            shareURLString: "https://akifulutas.github.io/claritypad/#space=gh:Akifulutas/neuro",
            language: .english
        )
        XCTAssertEqual(invLimit.primaryAction, .copyLink)
        XCTAssertEqual(invLimit.primaryActionTitle, "Copy link")
        XCTAssertTrue(invLimit.message.contains("50"))
        XCTAssertNil(invLimit.technicalDetails)

        // Unknown collaborator returns userNotFound(username:)
        do {
            try await thirdLaunch.inviteCollaborator(folderId: sharedFolder.id, username: "nobody-exists")
            XCTFail("Expected userNotFound")
        } catch let err as SharedSpaceError {
            XCTAssertEqual(err, .userNotFound(username: "nobody-exists"))
            XCTAssertTrue(err.localizedDescription(for: .english).contains("No GitHub user called \"nobody-exists\""))
            XCTAssertTrue(err.localizedDescription(for: .turkish).contains("nobody-exists"))
            XCTAssertTrue(err.localizedDescription(for: .german).contains("nobody-exists"))
        }

        // Offline copy
        XCTAssertEqual(
            SharedSpaceError.offline.localizedDescription(for: .english),
            "You're offline. Your changes are saved on this device and will sync later."
        )

        // Rate limited while signed out vs signed in
        let rateSignedOut = SpaceErrorMapper.presentation(
            for: SharedSpaceError.rateLimited(resetAt: nil),
            isSignedIn: false,
            language: .english
        )
        XCTAssertEqual(rateSignedOut.primaryAction, .continueWithGitHub)
        XCTAssertEqual(rateSignedOut.primaryActionTitle, "Continue with GitHub")
        let rateSignedIn = SpaceErrorMapper.presentation(
            for: SharedSpaceError.rateLimited(resetAt: nil),
            isSignedIn: true,
            language: .english
        )
        XCTAssertNil(rateSignedIn.primaryAction)

        // Lost access -> Keep as my folder converts shared folder locally without data loss
        thirdLaunch.presentSpaceError(SharedSpaceError.forbidden("Forbidden"), forFolderId: sharedFolder.id)
        let lostPres = try XCTUnwrap(thirdLaunch.errorPresentation(forFolderId: sharedFolder.id))
        XCTAssertEqual(lostPres.primaryAction, .keepAsMyFolder)
        XCTAssertEqual(lostPres.primaryActionTitle, "Keep as my folder")
        XCTAssertTrue(lostPres.message.contains("You no longer have access to \"Neuro Shared\""))

        await thirdLaunch.performSpaceErrorAction(lostPres)
        XCTAssertNil(thirdLaunch.sharedSpace(forFolderId: sharedFolder.id), "Keep as my folder must convert to local folder")
        XCTAssertNil(thirdLaunch.errorPresentation(forFolderId: sharedFolder.id))
        let preservedNote = try XCTUnwrap(thirdLaunch.index.notes.first(where: { $0.id == sharedNote.id }))
        XCTAssertNil(preservedNote.remote, "Local conversion strips remote metadata while preserving note")
        XCTAssertEqual(thirdLaunch.contentForNote(id: preservedNote.id), "# Synapses\n\nContent.")

        // Deleted public folder on GitHub -> Keep as my folder with owner-removed wording
        let deletedPres = SpaceErrorMapper.presentation(
            for: SharedSpaceError.notFound("Not Found"),
            folderId: "f_pub",
            folderName: "Physics",
            folderVisibility: .public,
            isSignedIn: true,
            language: .english
        )
        XCTAssertEqual(deletedPres.primaryAction, .keepAsMyFolder)
        XCTAssertTrue(deletedPres.message.contains("\"Physics\" was removed by its owner"))

        // Missing/stale Mac storage bookmark -> Choose folder…
        let staleDir = tempRoot.appendingPathComponent("missing-storage-parent", isDirectory: true)
        try FileManager.default.createDirectory(at: staleDir, withIntermediateDirectories: true)
        engine.diskManager.registerSpacesParentDirectory(staleDir)
        XCTAssertFalse(engine.diskManager.isParentDirectoryBookmarkStaleOrMissing)
        try FileManager.default.removeItem(at: staleDir)
        XCTAssertTrue(engine.diskManager.isParentDirectoryBookmarkStaleOrMissing)
        XCTAssertTrue(thirdLaunch.checkStorageBookmarkStatusAndPromptIfNeeded(forFolderId: localFolder.id))
        XCTAssertEqual(thirdLaunch.activeSpaceErrorPresentation?.primaryAction, .chooseStorageFolder)
        XCTAssertEqual(thirdLaunch.activeSpaceErrorPresentation?.primaryActionTitle, "Choose folder…")

        // Push failed 3x -> Try again + Show details
        let pushFailPres = SpaceErrorMapper.presentation(
            for: SharedSpaceError.nonFastForward,
            folderId: "f2",
            folderName: "Chem",
            activeNoteTitle: "Acid-Base",
            isSignedIn: true,
            language: .english
        )
        XCTAssertEqual(pushFailPres.primaryAction, .tryAgain)
        XCTAssertEqual(pushFailPres.primaryActionTitle, "Try again")
        XCTAssertTrue(pushFailPres.message.contains("Couldn't sync \"Acid-Base\". Your text is safe on this device."))
        XCTAssertNotNil(pushFailPres.technicalDetails)

        // 5. §5.9 helper URLs
        XCTAssertNil(thirdLaunch.sharedFolderGitHubURL(forFolderId: sharedFolder.id))
        let ghFolder = thirdLaunch.createFolder(name: "Bio")
        let sBio = try attachSharedSpaceMetadata(
            store: thirdLaunch,
            folderId: ghFolder.id,
            config: SharedSpaceConfig(owner: "Akifulutas", repo: "bio-2026", role: .owner, visibility: .private)
        )
        XCTAssertEqual(
            sBio.sharedFolderGitHubURL(forFolderId: ghFolder.id)?.absoluteString,
            "https://github.com/Akifulutas/bio-2026"
        )
    }

    @MainActor
    func testUX6CoachMarksEmptyCardErrorBannerAccessibilityAndLocalization() throws {
        let clarityPadDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("ClarityPad")
        let viewsDir = clarityPadDir.appendingPathComponent("Views")

        let workspaceSource = try String(contentsOf: viewsDir.appendingPathComponent("LibraryWorkspaceView.swift"), encoding: .utf8)
        let stageSource = try String(contentsOf: viewsDir.appendingPathComponent("LibraryEditorStageView.swift"), encoding: .utf8)
        let shareSource = try String(contentsOf: viewsDir.appendingPathComponent("ShareSpaceSheet.swift"), encoding: .utf8)
        let joinSource = try String(contentsOf: viewsDir.appendingPathComponent("JoinSpaceView.swift"), encoding: .utf8)
        let suggestionSource = try String(contentsOf: viewsDir.appendingPathComponent("SuggestionReviewView.swift"), encoding: .utf8)
        let foldersSource = try String(contentsOf: viewsDir.appendingPathComponent("LibraryFoldersColumnView.swift"), encoding: .utf8)
        let notesSource = try String(contentsOf: viewsDir.appendingPathComponent("LibraryNotesColumnView.swift"), encoding: .utf8)
        let commandPaletteSource = try String(contentsOf: viewsDir.appendingPathComponent("CommandPaletteView.swift"), encoding: .utf8)
        let appSource = try String(contentsOf: clarityPadDir.appendingPathComponent("ClarityPadApp.swift"), encoding: .utf8)

        // 1. §7.2 Non-blocking anchored coach marks + one-click dismiss
        XCTAssertTrue(workspaceSource.contains("coachMarkPopover(message: l10n[.coachMarkShareButton], identifier: \"coach-mark-share-button\")"))
        XCTAssertTrue(workspaceSource.contains("coachMarkPopover(message: l10n[.coachMarkSharedFolderStatus], identifier: \"coach-mark-shared-folder\")"))
        XCTAssertTrue(workspaceSource.contains("store.evaluateCoachMarkIfNeeded()"))
        XCTAssertTrue(workspaceSource.contains("store.dismissActiveCoachMark()"))
        XCTAssertTrue(workspaceSource.contains(".keyboardShortcut(.cancelAction)"))

        // 2. §7.3 Empty shared folder card (3 prominent CTAs + Invite + Exam prompt)
        XCTAssertTrue(stageSource.contains("struct EmptySharedFolderCardView: View"))
        XCTAssertTrue(stageSource.contains(".accessibilityIdentifier(\"empty-shared-folder-card\")"))
        XCTAssertTrue(stageSource.contains("l10n[.emptySharedFolderTitle]"))
        XCTAssertTrue(stageSource.contains("l10n[.emptySharedFolderWriteNote]"))
        XCTAssertTrue(stageSource.contains("l10n[.emptySharedFolderImportFiles]"))
        XCTAssertTrue(stageSource.contains("l10n[.emptySharedFolderPasteAI]"))
        XCTAssertTrue(stageSource.contains("l10n[.emptySharedFolderInvitePeople]"))
        XCTAssertTrue(stageSource.contains("l10n[.emptySharedFolderExamPromptLink]"))
        XCTAssertTrue(stageSource.contains("EmptySharedFolderCardView("))
        XCTAssertTrue(workspaceSource.contains("convert-source-to-md"))

        // 3. §7.4 Getting started guide wired in Help menu & Cmd+K palette
        XCTAssertTrue(workspaceSource.contains("id: \"cmd-space-getting-started\""))
        XCTAssertTrue(workspaceSource.contains("openGettingStartedGuide(language: l10n.language)"))
        XCTAssertTrue(appSource.contains("openGettingStartedGuideAction"))
        XCTAssertTrue(appSource.contains("openGettingStartedGuide()"))

        // 4. §8 Actionable plain-language error banner & modal error mappers
        XCTAssertTrue(workspaceSource.contains("private struct SpaceErrorPresentationBanner: View"))
        XCTAssertTrue(workspaceSource.contains("store.activeSpaceErrorPresentation"))
        XCTAssertTrue(workspaceSource.contains("store.performSpaceErrorAction("))
        XCTAssertTrue(workspaceSource.contains("store.checkStorageBookmarkStatusAndPromptIfNeeded("))
        XCTAssertTrue(workspaceSource.contains(".accessibilityIdentifier(\"space-error-primary-action\")"))
        XCTAssertTrue(workspaceSource.contains(".accessibilityIdentifier(\"space-error-toggle-details\")"))
        XCTAssertTrue(workspaceSource.contains(".accessibilityIdentifier(\"space-error-dismiss\")"))
        XCTAssertTrue(workspaceSource.contains("l10n[.errorActionShowDetails]"))
        XCTAssertTrue(workspaceSource.contains("l10n[.errorActionHideDetails]"))
        XCTAssertTrue(shareSource.contains("l10n[.errorActionShowDetails]"))
        XCTAssertTrue(joinSource.contains("l10n[.errorActionShowDetails]"))

        // 5. §9 Accessibility labels, keyboard nav, contrast tokens & Reduce Motion
        for (name, src) in [
            ("LibraryWorkspaceView", workspaceSource),
            ("LibraryEditorStageView", stageSource),
            ("LibraryNotesColumnView", notesSource),
            ("CommandPaletteView", commandPaletteSource),
        ] {
            XCTAssertTrue(
                src.contains("accessibilityReduceMotion") || src.contains("accessibilityDisplayShouldReduceMotion"),
                "\(name) must respect Reduce Motion accessibility preference (§9)"
            )
        }
        XCTAssertTrue(suggestionSource.contains(".keyboardShortcut(.upArrow, modifiers: [])"))
        XCTAssertTrue(suggestionSource.contains(".keyboardShortcut(.downArrow, modifiers: [])"))
        XCTAssertTrue(stageSource.contains("accessibleProminentFill"))
        XCTAssertTrue(workspaceSource.contains("accessibleProminentFill"))
        XCTAssertTrue(foldersSource.contains("l10n.notesChangedSinceLastVisit(unreadCount)"))

        // 6. UX-6 localization keys & error actions audited across EN / TR / DE (0 Git jargon, 0 legacy nouns)
        let ux6Keys: [ClarityL10n.Key] = [
            .coachMarkShareButton,
            .coachMarkSharedFolderStatus,
            .emptySharedFolderTitle,
            .emptySharedFolderWriteNote,
            .emptySharedFolderImportFiles,
            .emptySharedFolderPasteAI,
            .emptySharedFolderInvitePeople,
            .emptySharedFolderExamPromptLink,
            .errorActionKeepAsMyFolder,
            .errorActionChooseFolder,
            .errorActionTryAgain,
            .errorActionShowDetails,
            .errorActionHideDetails,
            .errorGotIt,
        ]
        let forbiddenRegex = try NSRegularExpression(
            pattern: #"\b(git|commit|commits|push|pushes|pushed|pull|pulls|pulled|branch|branches|merge|merges|merged|pull\s+request|pull\s+requests|pr|prs|repository|repositories|fork|forks|forked|token|tokens|relay|sha|sha1|ortak\s+alan|geteilter\s+bereich|space|spaces)\b"#,
            options: [.caseInsensitive]
        )
        for lang in AppLanguage.allCases {
            var samples = ux6Keys.map { ClarityL10n.string(for: $0, language: lang) }
            for action in [
                SpaceErrorActionKind.copyLink,
                .continueWithGitHub,
                .keepAsMyFolder,
                .chooseStorageFolder,
                .tryAgain,
            ] {
                samples.append(SpaceErrorMapper.actionTitle(for: action, language: lang))
            }
            samples.append(contentsOf: [
                SharedSpaceError.userNotFound(username: "ali").localizedDescription(for: lang),
                SharedSpaceError.lostAccess(folderName: "Anatomy").localizedDescription(for: lang),
                SharedSpaceError.folderDeletedRemotely(folderName: "Anatomy").localizedDescription(for: lang),
                SharedSpaceError.pushFailedAfterRetries(noteTitle: "Synapses", technicalDetails: "409").localizedDescription(for: lang),
                SharedSpaceError.invitationLimitReached.localizedDescription(for: lang),
                SharedSpaceError.noMaterializedParentDirectory.localizedDescription(for: lang),
                SharedSpaceError.offline.localizedDescription(for: lang),
            ])
            let guide = SpaceTemplates.gettingStartedGuideMarkdown(language: lang)
            samples.append(guide.title)
            samples.append(guide.content)

            for sample in samples {
                XCTAssertFalse(sample.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                let range = NSRange(sample.startIndex..<sample.endIndex, in: sample)
                if let match = forbiddenRegex.firstMatch(in: sample, options: [], range: range),
                   let swiftRange = Range(match.range, in: sample) {
                    XCTFail("Forbidden term '\(sample[swiftRange])' leaked into UX-6 \(lang.rawValue) text: \(sample)")
                }
            }
        }
    }

    // =========================================================================
    // MARK: - 14. NEXT-3: Image Paste (<= 5 MB), claritypad://open Deep Link & TR/DE Search
    // =========================================================================

    @MainActor
    func testNEXT3InNoteImagePasteValidationStorageAndEditorPaste() throws {
        // 1. LibraryNote.isSafeAssetPath validation
        XCTAssertTrue(LibraryNote.isSafeAssetPath("assets/note-1a2b3c4d.png"))
        XCTAssertTrue(LibraryNote.isSafeAssetPath("assets/IMG_2026.jpeg"))
        XCTAssertTrue(LibraryNote.isSafeAssetPath("assets/diagram-1.webp"))
        XCTAssertTrue(LibraryNote.isSafeAssetPath("assets/anim.gif"))
        XCTAssertFalse(LibraryNote.isSafeAssetPath(""))
        XCTAssertFalse(LibraryNote.isSafeAssetPath("/assets/note.png"))
        XCTAssertFalse(LibraryNote.isSafeAssetPath("assets/../secret.png"))
        XCTAssertFalse(LibraryNote.isSafeAssetPath("../assets/secret.png"))
        XCTAssertFalse(LibraryNote.isSafeAssetPath("https://example.com/image.png"))
        XCTAssertFalse(LibraryNote.isSafeAssetPath("data:image/png;base64,AAAA"))
        XCTAssertFalse(LibraryNote.isSafeAssetPath("assets\\note.png"))
        XCTAssertFalse(LibraryNote.isSafeAssetPath("assets/note.md"))

        // 2. LibraryStore.savePastedImageData (<= 5 MB save vs empty / > 5 MB reject)
        let (store, _, sessionID, _) = try makeMockStore(subDirectory: "next3-image-paste") { req in
            mockEmptyResponse(url: req.url, status: 404)
        }
        defer { MockSharedSpacesURLProtocol.unregister(sessionID) }

        let folder = store.createFolder(name: "Physiology")
        let note = store.createNote(in: folder.id, title: "Cardiac Cycle", content: "# Cardiac Cycle\n\n")
        let samplePNG = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x01, 0x02, 0x03])

        let savedRel = try XCTUnwrap(store.savePastedImageData(samplePNG, fileExtension: "png", for: note))
        XCTAssertTrue(LibraryNote.isSafeAssetPath(savedRel))
        XCTAssertTrue(savedRel.hasPrefix("assets/cardiac-cycle-"))
        XCTAssertTrue(savedRel.hasSuffix(".png"))

        let noteParent = store.noteFileURL(for: note).deletingLastPathComponent()
        let savedFileURL = noteParent.appendingPathComponent(savedRel)
        XCTAssertTrue(FileManager.default.fileExists(atPath: savedFileURL.path))
        XCTAssertEqual(try Data(contentsOf: savedFileURL), samplePNG)

        XCTAssertNil(store.savePastedImageData(Data(), fileExtension: "png", for: note), "Empty data must be rejected")
        let oversizedData = Data(repeating: 0xAB, count: LibraryStore.maxPastedImageBytes + 1)
        XCTAssertNil(store.savePastedImageData(oversizedData, fileExtension: "png", for: note), ">5 MB image must be rejected")

        // 3. SourceEditorController + SourceTextView.paste(_:) with PNG, TIFF, >5 MB & plain-string fallback
        let controller = SourceEditorController()
        controller.load("Before\n")
        controller.placeCaret(atLine: 2)
        var didTriggerChange = false
        controller.onChange = { didTriggerChange = true }
        controller.onPasteImage = { data, ext in
            store.savePastedImageData(data, fileExtension: ext, for: note)
        }

        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(samplePNG, forType: .png)
        controller.textView.paste(nil)

        XCTAssertTrue(controller.text.contains("![image](\(savedRel))"))
        XCTAssertTrue(didTriggerChange)

        // TIFF clipboard data converts cleanly to PNG
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 2,
            pixelsHigh: 2,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )
        let tiffData = try XCTUnwrap(rep?.tiffRepresentation)
        pb.clearContents()
        pb.setData(tiffData, forType: .tiff)
        controller.textView.paste(nil)
        XCTAssertTrue(controller.text.contains("![image](assets/cardiac-cycle-"))

        // Plain string on pasteboard must use standard text paste and NOT invoke onPasteImage
        var invokedForStringPaste = false
        controller.onPasteImage = { _, _ in
            invokedForStringPaste = true
            return "assets/should-not-run.png"
        }
        pb.clearContents()
        pb.setString("plain-pasted-text", forType: .string)
        pb.setData(samplePNG, forType: .png)
        controller.textView.paste(nil)
        XCTAssertFalse(invokedForStringPaste)
        XCTAssertTrue(controller.text.contains("plain-pasted-text"))

        // >5 MB PNG on pasteboard must not invoke onPasteImage
        var invokedForOversized = false
        controller.onPasteImage = { _, _ in
            invokedForOversized = true
            return "assets/too-big.png"
        }
        pb.clearContents()
        pb.setData(oversizedData, forType: .png)
        controller.textView.paste(nil)
        XCTAssertFalse(invokedForOversized)
        pb.clearContents()
    }

    @MainActor
    func testNEXT3DeepLinkClarityPadOpenAndHandleIncomingURL() throws {
        let openTarget = try XCTUnwrap(SpaceJoinTarget.parse("claritypad://open?space=gh:owner/repo"))
        XCTAssertEqual(openTarget.provider, "github")
        XCTAssertEqual(openTarget.owner, "owner")
        XCTAssertEqual(openTarget.repo, "repo")
        XCTAssertNil(openTarget.notePath)

        let legacySchemeOpen = try XCTUnwrap(SpaceJoinTarget.parse("claritypad://open?space=gh:alice/notes&note=docs/intro.md&request=@bob"))
        XCTAssertEqual(legacySchemeOpen.owner, "alice")
        XCTAssertEqual(legacySchemeOpen.repo, "notes")
        XCTAssertEqual(legacySchemeOpen.notePath, "docs/intro.md")
        XCTAssertEqual(legacySchemeOpen.requesterLogin, "bob")

        let pathStyle = try XCTUnwrap(SpaceJoinTarget.parse("claritypad://space/gh/owner/repo"))
        XCTAssertEqual(pathStyle.owner, "owner")
        XCTAssertEqual(pathStyle.repo, "repo")

        XCTAssertNil(SpaceJoinTarget.parse("claritypad://open?space=gh:bad..owner/repo"))

        let (store, _, sessionID, _) = try makeMockStore(subDirectory: "next3-deeplink") { req in
            mockEmptyResponse(url: req.url, status: 404)
        }
        defer { MockSharedSpacesURLProtocol.unregister(sessionID) }

        let url = try XCTUnwrap(URL(string: "claritypad://open?space=gh:owner/repo"))
        XCTAssertTrue(store.handleIncomingURL(url))
        XCTAssertEqual(store.pendingSpaceJoinTarget?.owner, "owner")
        XCTAssertEqual(store.pendingSpaceJoinTarget?.repo, "repo")
        XCTAssertEqual(store.pendingSpaceJoinTarget?.provider, "github")
    }

    @MainActor
    func testNEXT3TurkishAndGermanDiacriticInsensitiveSearch() throws {
        XCTAssertEqual(NoteTextUtilities.foldSearchText("Sınav"), "sinav")
        XCTAssertEqual(NoteTextUtilities.foldSearchText("İstanbul İŞĞÜÖÇ"), "istanbul isguoc")
        XCTAssertEqual(NoteTextUtilities.foldSearchText("Übung"), "ubung")
        XCTAssertEqual(NoteTextUtilities.foldSearchText("Große Straße"), "grosse strasse")
        XCTAssertEqual(NoteTextUtilities.foldSearchText("Äpfel Öl"), "apfel ol")

        let (store, _, sessionID, _) = try makeMockStore(subDirectory: "next3-search") { req in
            mockEmptyResponse(url: req.url, status: 404)
        }
        defer { MockSharedSpacesURLProtocol.unregister(sessionID) }

        let folder = store.createFolder(name: "Çalışmalar")
        let trNote = store.createNote(in: folder.id, title: "Biyoloji Sınavı", content: "# Biyoloji Sınavı\nİstanbul dersi özeti")
        let deNote = store.createNote(in: folder.id, title: "Übungsblatt", content: "# Übungsblatt\nGroße Straße Notizen")

        store.selectAllNotes()

        store.searchQuery = "sinav"
        XCTAssertEqual(store.displayedSections.flatMap(\.notes).map(\.id), [trNote.id])

        store.searchQuery = "istanbul"
        XCTAssertEqual(store.displayedSections.flatMap(\.notes).map(\.id), [trNote.id])

        store.searchQuery = "ubung"
        XCTAssertEqual(store.displayedSections.flatMap(\.notes).map(\.id), [deNote.id])

        store.searchQuery = "strasse"
        XCTAssertEqual(store.displayedSections.flatMap(\.notes).map(\.id), [deNote.id])

        store.searchQuery = "calisma"
        XCTAssertEqual(Set(store.displayedSections.flatMap(\.notes).map(\.id)), Set([trNote.id, deNote.id]))
    }

    @MainActor
    func testFetchBranchHeadSha304NotModifiedWithPersistedETagDoesNotThrowDecodeError() async throws {
        let (_, engine, sessionID, _) = try makeMockStore(
            subDirectory: "etag-304-empty-body",
            token: "gho_test_token"
        ) { req in
            XCTAssertEqual(req.method, "GET")
            XCTAssertEqual(req.url.path, "/repos/alice/bio/git/ref/heads/main")
            return mockEmptyResponse(
                url: req.url,
                status: 304,
                headers: ["ETag": "\"persisted_etag_v1\""]
            )
        }
        defer { MockSharedSpacesURLProtocol.unregister(sessionID) }

        let head = try await engine.client.fetchBranchHeadSha(
            owner: "alice",
            repo: "bio",
            branch: "main",
            knownETag: "\"persisted_etag_v1\""
        )
        XCTAssertTrue(head.notModified)
        XCTAssertEqual(head.etag, "\"persisted_etag_v1\"")

        let cfg = SharedSpaceConfig(
            owner: "alice",
            repo: "bio",
            branch: "main",
            role: .owner,
            visibility: .private,
            lastSyncedCommitSha: "commit_123",
            etag: "\"persisted_etag_v1\"",
            status: .synced
        )
        let outcome = try await engine.pullSpace(
            config: cfg,
            localNotes: [],
            readLocalContent: { _ in "" }
        )
        switch outcome {
        case .upToDate(let etag):
            XCTAssertEqual(etag, "\"persisted_etag_v1\"")
        default:
            XCTFail("Expected .upToDate on 304 Not Modified, got \(outcome)")
        }
    }

    // MARK: - Sign-In Before Opening Share Sheet + Reliable Post-Dismiss Auto-Open

    @MainActor
    func testShareTriggersRequireSignInFirstAndAutoResumeShareDialogAfterSignIn() async throws {
        let (store, _, sessionID, _) = try makeMockStore(
            subDirectory: "share-requires-signin",
            token: nil,
            account: nil
        ) { req in
            switch (req.method, req.url.path) {
            case ("GET", "/user"):
                return mockJSONResponse(url: req.url, json: [
                    "login": "akif",
                    "name": "Akif",
                ])
            default:
                return mockEmptyResponse(url: req.url, status: 404)
            }
        }
        defer { MockSharedSpacesURLProtocol.unregister(sessionID) }

        let folder = store.createFolder(name: "Biochemistry")
        var openedShareTargets: [PendingAuthAction] = []
        store.pendingAuthActionHandler = { action in
            openedShareTargets.append(action)
        }

        // 1. Signed out -> requesting Share queues `.share(folderId:)` and presents sign-in sheet ONLY.
        XCTAssertFalse(store.isSignedInToGitHub)
        store.requestSignIn(for: .share(folderId: folder.id))
        XCTAssertTrue(store.isSignInSheetPresented)
        XCTAssertEqual(store.pendingAuthAction, .share(folderId: folder.id))
        XCTAssertTrue(openedShareTargets.isEmpty, "Share sheet must NOT open before sign-in completes")

        // 2. Completing sign-in dismisses sign-in sheet and resumes `.share(folderId:)` to auto-open Share.
        _ = try await store.signInWithPersonalAccessToken("ghp_share_gate_test", autoResumePendingAction: true)
        XCTAssertTrue(store.isSignedInToGitHub)
        XCTAssertFalse(store.isSignInSheetPresented)
        XCTAssertNil(store.pendingAuthAction)
        XCTAssertEqual(openedShareTargets, [.share(folderId: folder.id)])

        // 3. Verify LibraryWorkspaceView gates ALL Share/Invite triggers on sign-in and defers sheet across onDismiss.
        let workspaceURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("ClarityPad/Views/LibraryWorkspaceView.swift")
        let workspaceSource = try String(contentsOf: workspaceURL, encoding: .utf8)

        let openShareRange = try XCTUnwrap(workspaceSource.range(of: "private func openShareDialog(for folderId: String)"))
        let openInviteRange = try XCTUnwrap(workspaceSource.range(of: "private func openInviteDialog(for folderId: String)", range: openShareRange.upperBound..<workspaceSource.endIndex))
        let openShareBlock = String(workspaceSource[openShareRange.lowerBound..<openInviteRange.lowerBound])
        XCTAssertTrue(openShareBlock.contains("guard store.isSignedInToGitHub else"))
        XCTAssertTrue(openShareBlock.contains("store.requestSignIn(for: .share(folderId: folderId))"))

        let toolbarRange = try XCTUnwrap(workspaceSource.range(of: "private func shareToolbarButton(for note: LibraryNote)"))
        let toolbarEndRange = try XCTUnwrap(workspaceSource.range(of: "private var notesToolbarTitle", range: toolbarRange.upperBound..<workspaceSource.endIndex))
        let toolbarBlock = String(workspaceSource[toolbarRange.lowerBound..<toolbarEndRange.lowerBound])
        XCTAssertTrue(toolbarBlock.contains("openShareDialog(for: note.folderId)"))
        XCTAssertFalse(toolbarBlock.contains("activeSpaceSheet = .shareSpace("), "Unshared top-right Share button must route through openShareDialog sign-in gate")

        XCTAssertTrue(workspaceSource.contains("openInviteDialog(for: fid)"))
        XCTAssertTrue(workspaceSource.contains(".sheet(isPresented: $store.isSignInSheetPresented, onDismiss:"))
        XCTAssertTrue(workspaceSource.contains("handleSignInSheetDismissed()"))
        XCTAssertTrue(workspaceSource.contains("pendingSpaceSheetAfterSignInDismiss"))
    }

    // MARK: - Test Setup Helper (Persists Shared Space Metadata Cleanly Through Store Reload)

    @MainActor
    private func attachSharedSpaceMetadata(
        store: LibraryStore,
        folderId: String,
        config: SharedSpaceConfig,
        noteId: String? = nil,
        remote: SharedNoteRemote? = nil,
        noteRemotes: [String: SharedNoteRemote] = [:]
    ) throws -> LibraryStore {
        store.flushPendingSaves()
        let indexURL = store.indexURL
        let rawData = try Data(contentsOf: indexURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        var decoded = try decoder.decode(LibraryWorkspaceIndex.self, from: rawData)

        guard let folderIdx = decoded.folders.firstIndex(where: { $0.id == folderId }) else {
            XCTFail("Folder \(folderId) missing in workspace.json")
            return store
        }
        decoded.folders[folderIdx].sharedSpace = config

        var combinedRemotes = noteRemotes
        if let noteId, let remote {
            combinedRemotes[noteId] = remote
        }
        for (nid, rem) in combinedRemotes {
            if let nIdx = decoded.notes.firstIndex(where: { $0.id == nid }) {
                decoded.notes[nIdx].remote = rem
            }
        }

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        let updatedData = try encoder.encode(decoded)
        try updatedData.write(to: indexURL, options: .atomic)

        // Instantiate a fresh LibraryStore against the same rootURL & spaceSyncEngine
        // so workspace.json (including sharedSpace & remote fields) is decoded cleanly from disk.
        return LibraryStore(
            rootURL: store.rootURL,
            preloadActiveNote: true,
            spaceSyncEngine: store.spaceSyncEngine
        )
    }
}
