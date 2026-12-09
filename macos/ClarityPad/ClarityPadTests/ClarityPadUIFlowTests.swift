import AppKit
import XCTest

// MARK: - N5.2 Core End-to-End UI Flow Tests (Add Content -> Share -> Leave -> Keep as My Folder)

final class ClarityPadUIFlowTests: XCTestCase {

    private var tempRoot: URL!
    private var isolatedDefaultsSuites: [String] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClarityPadUIFlowTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        for suite in isolatedDefaultsSuites {
            UserDefaults.standard.removePersistentDomain(forName: suite)
        }
        isolatedDefaultsSuites.removeAll()
        if let tempRoot, FileManager.default.fileExists(atPath: tempRoot.path) {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    // MARK: - 1. Add Content (Empty Workspace -> New Note -> Live Editor -> Disk Persistence)

    @MainActor
    func testFlow1AddContentThroughEmptyWorkspaceAndSourceEditor() throws {
        let (store, _, sessionID, _) = try makeMockStore(subDirectory: "flow1-add-content") { req in
            UIFlowMockURLProtocol.emptyResponse(url: req.url, status: 404)
        }
        defer { UIFlowMockURLProtocol.unregister(sessionID) }

        XCTAssertTrue(store.isEmptyWorkspace, "Fresh workspace must start with 0 notes & folders")

        // Verify WorkspaceEmptyStateView & LibraryWorkspaceView wire Add content cleanly
        let viewsDir = Self.viewsDirectoryURL()
        let emptyViewSrc = try String(contentsOf: viewsDir.appendingPathComponent("WorkspaceEmptyStateView.swift"), encoding: .utf8)
        let workspaceViewSrc = try String(contentsOf: viewsDir.appendingPathComponent("LibraryWorkspaceView.swift"), encoding: .utf8)
        XCTAssertTrue(emptyViewSrc.contains("onAddContent"))
        XCTAssertTrue(workspaceViewSrc.contains("createNewNote"))

        // Execute the Add content action sequence wired into WorkspaceEmptyStateView / LibraryWorkspaceView
        _ = store.createNote(content: "", promptForSaveOnLeave: true)
        store.setEditorLayout(.split)
        XCTAssertEqual(store.index.ui.editorLayout, .split)
        let activeNote = try XCTUnwrap(store.activeNote)

        // Drive live SourceEditorController edit callback into store
        let controller = SourceEditorController()
        controller.onChange = { [weak controller] in
            guard let controller else { return }
            store.updateActiveNoteContent(controller.text)
        }
        let body = "# Anatomy Notes\n\nBrachial plexus roots C5–T1.\n"
        controller.replaceAll(with: body)

        store.flushPendingSaves()
        XCTAssertEqual(store.contentForNote(id: activeNote.id), body)
        XCTAssertFalse(store.isEmptyWorkspace)
        XCTAssertEqual(store.activeNote?.title, "Anatomy Notes")
    }

    // MARK: - 2. Share (Local Folder -> Share Folder -> Coach Mark Dismissed & Owner Config)

    @MainActor
    func testFlow2ShareLocalFolderAndVerifyShareSheetEmptyCardWiring() async throws {
        let requests = UIFlowLockedBox<[(method: String, path: String)]>([])
        let (store, _, sessionID, _) = try makeMockStore(
            subDirectory: "flow2-share",
            token: "gho_flow_test_token",
            account: GitHubAccountSession(
                login: "akifulutas",
                name: "Akif",
                avatarURL: "https://avatars.githubusercontent.com/u/1",
                scopes: ["repo"],
                isPublicOnly: false
            )
        ) { req in
            requests.withLock { $0.append((req.method, req.url.path)) }
            switch (req.method, req.url.path) {
            case ("POST", "/user/repos"):
                return UIFlowMockURLProtocol.jsonResponse(url: req.url, status: 201, json: [
                    "id": 8801,
                    "name": "neuro-notes",
                    "full_name": "akifulutas/neuro-notes",
                    "owner": ["login": "akifulutas", "avatar_url": "https://avatars.githubusercontent.com/u/1"],
                    "private": true,
                    "default_branch": "main",
                    "permissions": ["admin": true, "maintain": true, "push": true, "pull": true],
                ])
            case ("PUT", "/repos/akifulutas/neuro-notes/topics"):
                return UIFlowMockURLProtocol.jsonResponse(url: req.url, json: ["names": ["claritypad-space"]])
            case ("GET", "/repos/akifulutas/neuro-notes/git/ref/heads/main"):
                return UIFlowMockURLProtocol.jsonResponse(url: req.url, json: ["object": ["sha": "base_commit_1"]])
            case ("GET", "/repos/akifulutas/neuro-notes/git/commits/base_commit_1"):
                return UIFlowMockURLProtocol.jsonResponse(url: req.url, json: [
                    "sha": "base_commit_1",
                    "message": "Initial commit",
                    "tree": ["sha": "base_tree_1"],
                ])
            case ("POST", "/repos/akifulutas/neuro-notes/git/trees"):
                return UIFlowMockURLProtocol.jsonResponse(url: req.url, status: 201, json: ["sha": "new_tree_1"])
            case ("POST", "/repos/akifulutas/neuro-notes/git/commits"):
                return UIFlowMockURLProtocol.jsonResponse(url: req.url, status: 201, json: ["sha": "new_commit_1"])
            case ("PATCH", "/repos/akifulutas/neuro-notes/git/refs/heads/main"):
                return UIFlowMockURLProtocol.jsonResponse(url: req.url, json: ["object": ["sha": "new_commit_1"]])
            default:
                return UIFlowMockURLProtocol.emptyResponse(url: req.url, status: 404)
            }
        }
        defer { UIFlowMockURLProtocol.unregister(sessionID) }

        let viewsDir = Self.viewsDirectoryURL()
        let shareSrc = try String(contentsOf: viewsDir.appendingPathComponent("ShareSpaceSheet.swift"), encoding: .utf8)
        let stageSrc = try String(contentsOf: viewsDir.appendingPathComponent("LibraryEditorStageView.swift"), encoding: .utf8)
        XCTAssertTrue(shareSrc.contains("shareFolderAsSpace"))
        XCTAssertTrue(stageSrc.contains("EmptySharedFolderCardView"))

        let folder = store.createFolder(name: "Neuro Notes")
        let note = store.createNote(in: folder.id, title: "Synapse", content: "# Synapse\n\nGABA is inhibitory.\n", kind: .markdownFile, titleManual: true)
        XCTAssertEqual(store.activeCoachMark, .shareButton)

        let sharedFolder = try await store.shareFolderAsSpace(folderId: folder.id, visibility: .private, language: .english)
        XCTAssertTrue(sharedFolder.isSharedSpace)
        XCTAssertEqual(sharedFolder.sharedSpace?.visibility, .private)
        XCTAssertEqual(sharedFolder.sharedSpace?.role, .owner)
        XCTAssertTrue(store.hasSeenShareCoachMark)
        XCTAssertNil(store.activeCoachMark)
        XCTAssertNotNil(store.index.notes.first(where: { $0.id == note.id })?.remote?.baseBlobSha)
        XCTAssertEqual(
            store.sharedFolderGitHubURL(forFolderId: folder.id)?.absoluteString,
            "https://github.com/akifulutas/neuro-notes"
        )
        XCTAssertTrue(requests.current.contains(where: { $0.method == "POST" && $0.path == "/user/repos" }))
    }

    // MARK: - 3. Leave Folder (Member Detaches Safely Without Deleting Remote Repository)

    @MainActor
    func testFlow3LeaveSharedFolderDetachesLocallyAndNeverDeletesRepository() async throws {
        let requests = UIFlowLockedBox<[(method: String, path: String)]>([])
        let (initialStore, _, sessionID, _) = try makeMockStore(
            subDirectory: "flow3-leave",
            token: "gho_member_token",
            account: GitHubAccountSession(
                login: "selin",
                name: "Selin",
                avatarURL: nil,
                scopes: ["repo"],
                isPublicOnly: false
            )
        ) { req in
            requests.withLock { $0.append((req.method, req.url.path)) }
            switch (req.method, req.url.path) {
            case ("DELETE", "/repos/akifulutas/bio/collaborators/selin"):
                return UIFlowMockURLProtocol.emptyResponse(url: req.url, status: 204)
            default:
                return UIFlowMockURLProtocol.emptyResponse(url: req.url, status: 404)
            }
        }
        defer { UIFlowMockURLProtocol.unregister(sessionID) }

        let viewsDir = Self.viewsDirectoryURL()
        let foldersSrc = try String(contentsOf: viewsDir.appendingPathComponent("LibraryFoldersColumnView.swift"), encoding: .utf8)
        let workspaceSrc = try String(contentsOf: viewsDir.appendingPathComponent("LibraryWorkspaceView.swift"), encoding: .utf8)
        XCTAssertTrue(foldersSrc.contains("onLeaveSharedFolder"))
        XCTAssertTrue(workspaceSrc.contains("leaveSharedFolder"))

        var store = initialStore
        _ = store.createFolder(name: LibraryStore.defaultProtectedFolderName)
        let shared = store.createFolder(name: "Bio")
        let note = store.createNote(in: shared.id, title: "Cells", content: "# Cells\n\nATP.\n", kind: .markdownFile, titleManual: true)
        store = try attachSharedSpaceMetadata(
            store: store,
            folderId: shared.id,
            config: SharedSpaceConfig(
                owner: "akifulutas",
                repo: "bio",
                role: .editor,
                visibility: .private,
                lastSyncedCommitSha: "c_head_1",
                status: .synced
            ),
            noteRemotes: [note.id: SharedNoteRemote(path: "cells.md", baseBlobSha: "blob_1")]
        )

        XCTAssertTrue(ClarityL10n.shared.leaveFolderConfirmMessage("Bio").contains("Others keep everything"))

        let didLeave = try await store.leaveSharedFolder(folderId: shared.id, removeSelfFromCollaborators: true)
        XCTAssertTrue(didLeave)
        XCTAssertFalse(store.index.folders.contains(where: { $0.id == shared.id }))
        XCTAssertFalse(store.index.notes.contains(where: { $0.folderId == shared.id }))
        XCTAssertFalse(store.index.folders.isEmpty, "At least one local folder must remain after leaving")
        XCTAssertTrue(requests.current.contains(where: { $0.method == "DELETE" && $0.path == "/repos/akifulutas/bio/collaborators/selin" }))
        XCTAssertFalse(requests.current.contains(where: { $0.method == "DELETE" && $0.path == "/repos/akifulutas/bio" }))
    }

    // MARK: - 4. Keep as My Folder (Lost Access Error Action Converts Cleanly With Zero Data Loss)

    @MainActor
    func testFlow4KeepAsMyFolderConvertsRevokedSharedFolderIntoLocalFolderWithoutDataLoss() async throws {
        let requests = UIFlowLockedBox<[(method: String, path: String)]>([])
        let (initialStore, _, sessionID, _) = try makeMockStore(
            subDirectory: "flow4-keep-local",
            token: "gho_member_token",
            account: GitHubAccountSession(
                login: "selin",
                name: "Selin",
                avatarURL: nil,
                scopes: ["repo"],
                isPublicOnly: false
            )
        ) { req in
            requests.withLock { $0.append((req.method, req.url.path)) }
            if req.method == "GET", req.url.path == "/repos/akifulutas/chemistry/git/ref/heads/main" {
                return UIFlowMockURLProtocol.jsonResponse(url: req.url, status: 403, json: ["message": "Forbidden"])
            }
            return UIFlowMockURLProtocol.emptyResponse(url: req.url, status: 404)
        }
        defer { UIFlowMockURLProtocol.unregister(sessionID) }

        let viewsDir = Self.viewsDirectoryURL()
        let workspaceSrc = try String(contentsOf: viewsDir.appendingPathComponent("LibraryWorkspaceView.swift"), encoding: .utf8)
        XCTAssertTrue(workspaceSrc.contains("performSpaceErrorAction"))

        var store = initialStore
        let shared = store.createFolder(name: "Chemistry")
        let n1 = store.createNote(in: shared.id, title: "Acids", content: "# Acids\n\npH < 7\n", kind: .markdownFile, titleManual: true)
        let n2 = store.createNote(in: shared.id, title: "Bases", content: "# Bases\n\npH > 7\n", kind: .markdownFile, titleManual: true)
        store = try attachSharedSpaceMetadata(
            store: store,
            folderId: shared.id,
            config: SharedSpaceConfig(
                owner: "akifulutas",
                repo: "chemistry",
                role: .editor,
                visibility: .private,
                lastSyncedCommitSha: "chem_1",
                status: .synced
            ),
            noteRemotes: [
                n1.id: SharedNoteRemote(path: "acids.md", baseBlobSha: "s1"),
                n2.id: SharedNoteRemote(path: "bases.md", baseBlobSha: "s2"),
            ]
        )

        do {
            try await store.pullSpace(folderId: shared.id)
            XCTFail("Expected forbidden error when access was revoked")
        } catch let err as SharedSpaceError {
            if case .forbidden = err { } else {
                XCTFail("Expected .forbidden, got \(err)")
            }
        }

        let presentation = try XCTUnwrap(store.errorPresentation(forFolderId: shared.id))
        XCTAssertEqual(presentation.primaryAction, .keepAsMyFolder)
        XCTAssertTrue(presentation.message.contains("You no longer have access to \"Chemistry\""))

        let reqCountBeforeKeep = requests.current.count
        await store.performSpaceErrorAction(presentation)
        XCTAssertEqual(requests.current.count, reqCountBeforeKeep, "Keep as my folder must perform zero network calls")

        let convertedFolder = try XCTUnwrap(store.index.folders.first(where: { $0.id == shared.id }))
        XCTAssertFalse(convertedFolder.isSharedSpace, "Folder must convert to a regular local folder")
        XCTAssertNil(store.index.notes.first(where: { $0.id == n1.id })?.remote)
        XCTAssertNil(store.index.notes.first(where: { $0.id == n2.id })?.remote)
        XCTAssertEqual(store.contentForNote(id: n1.id), "# Acids\n\npH < 7\n")
        XCTAssertEqual(store.contentForNote(id: n2.id), "# Bases\n\npH > 7\n")
        XCTAssertNil(store.errorPresentation(forFolderId: shared.id))
        XCTAssertNil(store.activeSpaceErrorPresentation)
    }

    // MARK: - Self-Contained Helpers

    private static func viewsDirectoryURL() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("ClarityPad/Views")
    }

    @MainActor
    private func makeMockStore(
        subDirectory: String,
        token: String? = nil,
        account: GitHubAccountSession? = nil,
        handler: @escaping UIFlowMockURLProtocol.Handler
    ) throws -> (store: LibraryStore, engine: SpaceSyncEngine, sessionID: String, rootURL: URL) {
        let root = tempRoot.appendingPathComponent(subDirectory, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let (urlSession, sessionID) = UIFlowMockURLProtocol.makeSession(handler: handler)
        let tokenStore = UIFlowInMemoryTokenStore(token: token, session: account)
        let sleepClosure: @Sendable (UInt64) async throws -> Void = { _ in }
        let auth = DeviceFlowAuth(
            clientID: SharedSpacesFeatureGate.githubClientID,
            session: urlSession,
            tokenStore: tokenStore,
            isFeatureActive: { true },
            sleepHandler: sleepClosure
        )
        let client = GitHubClient(
            session: urlSession,
            tokenProvider: { tokenStore.loadToken() },
            featureGateCheck: { true },
            sleep: sleepClosure
        )
        let suiteName = "ClarityPadUIFlowTests.\(UUID().uuidString)"
        isolatedDefaultsSuites.append(suiteName)
        let isolatedDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let baseCache = SharedBaseCache(directoryURL: root.appendingPathComponent(".claritypad/shared-base", isDirectory: true))
        let diskManager = SpaceDiskManager(defaults: isolatedDefaults)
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

    @MainActor
    private func attachSharedSpaceMetadata(
        store: LibraryStore,
        folderId: String,
        config: SharedSpaceConfig,
        noteRemotes: [String: SharedNoteRemote]
    ) throws -> LibraryStore {
        store.flushPendingSaves()
        let rawData = try Data(contentsOf: store.indexURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        var decoded = try decoder.decode(LibraryWorkspaceIndex.self, from: rawData)
        guard let folderIdx = decoded.folders.firstIndex(where: { $0.id == folderId }) else {
            XCTFail("Missing folder \(folderId)")
            return store
        }
        decoded.folders[folderIdx].sharedSpace = config
        for (nid, rem) in noteRemotes {
            if let nIdx = decoded.notes.firstIndex(where: { $0.id == nid }) {
                decoded.notes[nIdx].remote = rem
            }
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(decoded).write(to: store.indexURL, options: .atomic)
        return LibraryStore(rootURL: store.rootURL, preloadActiveNote: true, spaceSyncEngine: store.spaceSyncEngine)
    }
}

private final class UIFlowLockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) {
        self.value = value
    }

    var current: Value {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func withLock<T>(_ body: (inout Value) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
}

private final class UIFlowInMemoryTokenStore: SharedSpaceTokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var token: String?
    private var session: GitHubAccountSession?

    init(token: String? = nil, session: GitHubAccountSession? = nil) {
        self.token = token
        self.session = session
    }

    func saveToken(_ token: String) throws { lock.lock(); defer { lock.unlock() }; self.token = token }
    func loadToken() -> String? { lock.lock(); defer { lock.unlock() }; return token }
    func deleteToken() { lock.lock(); defer { lock.unlock() }; token = nil }
    func saveSession(_ session: GitHubAccountSession) throws { lock.lock(); defer { lock.unlock() }; self.session = session }
    func loadSession() -> GitHubAccountSession? { lock.lock(); defer { lock.unlock() }; return session }
    func deleteSession() { lock.lock(); defer { lock.unlock() }; session = nil }
}

private final class UIFlowMockURLProtocol: URLProtocol {
    typealias Handler = @Sendable (MockHTTPRequest) throws -> (HTTPURLResponse, Data)

    struct MockHTTPRequest: Sendable {
        let url: URL
        let method: String
        let bodyData: Data?
    }

    private static let lock = NSLock()
    private nonisolated(unsafe) static var handlers: [String: Handler] = [:]
    private static let headerKey = "X-UIFlowMockSession"

    static func makeSession(handler: @escaping Handler) -> (URLSession, String) {
        let id = UUID().uuidString
        lock.lock()
        handlers[id] = handler
        lock.unlock()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [UIFlowMockURLProtocol.self]
        config.httpAdditionalHeaders = [headerKey: id]
        return (URLSession(configuration: config), id)
    }

    static func unregister(_ id: String) {
        lock.lock()
        handlers.removeValue(forKey: id)
        lock.unlock()
    }

    static func jsonResponse(url: URL, status: Int = 200, json: Any) -> (HTTPURLResponse, Data) {
        let data = (try? JSONSerialization.data(withJSONObject: json)) ?? Data("{}".utf8)
        let resp = HTTPURLResponse(
            url: url,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        return (resp, data)
    }

    static func emptyResponse(url: URL, status: Int) -> (HTTPURLResponse, Data) {
        let resp = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        return (resp, Data())
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let sid = request.value(forHTTPHeaderField: Self.headerKey) ?? ""
        Self.lock.lock()
        let handler = Self.handlers[sid]
        Self.lock.unlock()

        guard let handler, let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        var bodyData = request.httpBody
        if bodyData == nil, let stream = request.httpBodyStream {
            stream.open()
            var data = Data()
            var buf = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buf, maxLength: buf.count)
                if n > 0 { data.append(buf, count: n) } else { break }
            }
            stream.close()
            bodyData = data
        }
        do {
            let (resp, data) = try handler(MockHTTPRequest(url: url, method: request.httpMethod ?? "GET", bodyData: bodyData))
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
