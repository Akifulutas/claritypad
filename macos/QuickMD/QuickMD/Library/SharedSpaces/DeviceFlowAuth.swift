import Foundation
import Security

// MARK: - Token Persistence Abstraction (Keychain + Test In-Memory Store)

protocol SharedSpaceTokenStore: Sendable {
    func saveToken(_ token: String) throws
    func loadToken() -> String?
    func deleteToken()
    func saveSession(_ session: GitHubAccountSession) throws
    func loadSession() -> GitHubAccountSession?
    func deleteSession()
}

/// macOS Keychain storage under `pl.falami.studio.ClarityPad2.github-oauth`.
/// Never logs tokens or exports them into workspace files, URLs, or backups.
final class KeychainSpaceTokenStore: SharedSpaceTokenStore, @unchecked Sendable {
    let service: String
    private let tokenAccount = "github-access-token"
    private let sessionAccount = "github-account-session"

    init(service: String = SharedSpacesConstants.keychainService) {
        self.service = service
    }

    func saveToken(_ token: String) throws {
        guard let data = token.data(using: .utf8) else { return }
        try upsert(data: data, account: tokenAccount)
    }

    func loadToken() -> String? {
        guard let data = read(account: tokenAccount),
              let token = String(data: data, encoding: .utf8),
              !token.isEmpty else {
            return nil
        }
        return token
    }

    func deleteToken() {
        delete(account: tokenAccount)
    }

    func saveSession(_ session: GitHubAccountSession) throws {
        let data = try JSONEncoder().encode(session)
        try upsert(data: data, account: sessionAccount)
    }

    func loadSession() -> GitHubAccountSession? {
        guard let data = read(account: sessionAccount) else { return nil }
        return try? JSONDecoder().decode(GitHubAccountSession.self, from: data)
    }

    func deleteSession() {
        delete(account: sessionAccount)
    }

    private func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    private func upsert(data: Data, account: String) throws {
        let query = baseQuery(account: account)
        let update: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            if addStatus != errSecSuccess {
                throw SharedSpaceError.networkError("Could not store credentials securely (status \(addStatus)).")
            }
        } else if status != errSecSuccess {
            throw SharedSpaceError.networkError("Could not update stored credentials (status \(status)).")
        }
    }

    private func read(account: String) -> Data? {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return nil
        }
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return data
    }

    private func delete(account: String) {
        let query = baseQuery(account: account)
        SecItemDelete(query as CFDictionary)
    }
}

/// Deterministic in-memory token store for unit tests (avoids Keychain prompts in CI/XCTest).
final class InMemorySpaceTokenStore: SharedSpaceTokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var token: String?
    private var session: GitHubAccountSession?

    init(token: String? = nil, session: GitHubAccountSession? = nil) {
        self.token = token
        self.session = session
    }

    func saveToken(_ token: String) throws {
        lock.lock()
        defer { lock.unlock() }
        self.token = token
    }

    func loadToken() -> String? {
        lock.lock()
        defer { lock.unlock() }
        return token
    }

    func deleteToken() {
        lock.lock()
        defer { lock.unlock() }
        token = nil
    }

    func saveSession(_ session: GitHubAccountSession) throws {
        lock.lock()
        defer { lock.unlock() }
        self.session = session
    }

    func loadSession() -> GitHubAccountSession? {
        lock.lock()
        defer { lock.unlock() }
        return session
    }

    func deleteSession() {
        lock.lock()
        defer { lock.unlock() }
        session = nil
    }
}

// MARK: - Device Flow Poll Result

enum DeviceFlowPollStep: Equatable, Sendable {
    case pending
    case slowDown(newInterval: Int)
    case authorized(accessToken: String, scopes: [String])
}

// MARK: - GitHub OAuth Device Flow Auth Client (Direct URLSession, No Client Secret)

/// Handles GitHub OAuth App Device Flow directly via `URLSession` (macOS needs no CORS relay).
/// Uses ONLY the public `client_id` — never embeds or transmits a client secret.
final class DeviceFlowAuth: @unchecked Sendable {

    static let deviceCodeEndpoint = URL(string: "https://github.com/login/device/code")!
    static let accessTokenEndpoint = URL(string: "https://github.com/login/oauth/access_token")!
    static let revokeApplicationsURL = URL(string: "https://github.com/settings/applications")!
    static let defaultVerificationURI = "https://github.com/login/device"

    let clientID: String
    let session: URLSession
    let tokenStore: SharedSpaceTokenStore
    private let isFeatureActive: @Sendable () -> Bool
    private let sleepHandler: @Sendable (UInt64) async throws -> Void

    init(
        clientID: String = SharedSpacesFeatureGate.githubClientID,
        session: URLSession = .shared,
        tokenStore: SharedSpaceTokenStore = KeychainSpaceTokenStore(),
        isFeatureActive: @escaping @Sendable () -> Bool = { SharedSpacesFeatureGate.isActive },
        sleepHandler: @escaping @Sendable (UInt64) async throws -> Void = { try await Task.sleep(nanoseconds: $0) }
    ) {
        self.clientID = clientID
        self.session = session
        self.tokenStore = tokenStore
        self.isFeatureActive = isFeatureActive
        self.sleepHandler = sleepHandler
    }

    // MARK: - Local Credential Access

    var usesPersistentKeychain: Bool {
        tokenStore is KeychainSpaceTokenStore
    }

    func currentToken() -> String? {
        tokenStore.loadToken()
    }

    var isSignedIn: Bool {
        currentToken() != nil
    }

    func currentSession() -> GitHubAccountSession? {
        guard currentToken() != nil else { return nil }
        return tokenStore.loadSession()
    }

    func storeCredentials(token: String, session: GitHubAccountSession) throws {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw SharedSpaceError.unauthorized }
        try tokenStore.saveToken(trimmed)
        try tokenStore.saveSession(session)
    }

    func signInWithPersonalAccessToken(_ rawToken: String, publicOnly: Bool = false) throws {
        let trimmed = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw SharedSpaceError.unauthorized }
        try tokenStore.saveToken(trimmed)
    }

    func signOut() {
        tokenStore.deleteToken()
        tokenStore.deleteSession()
    }

    // MARK: - Step 1: Request Device & User Code

    /// Requests a GitHub device flow code.
    /// - Parameter publicOnly: When `false` (default), requests `repo`; when `true`, requests `public_repo`.
    func requestDeviceCode(publicOnly: Bool = false) async throws -> DeviceCodeChallenge {
        guard isFeatureActive() else { throw SharedSpaceError.featureDisabled }
        guard !clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SharedSpaceError.notConfigured
        }

        let scope = publicOnly ? "public_repo" : "repo"
        var request = URLRequest(url: Self.deviceCodeEndpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue("ClarityPad2-macOS", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20
        request.httpBody = formEncodedBody([
            ("client_id", clientID),
            ("scope", scope),
        ])

        let (data, response) = try await perform(request)
        guard let http = response as? HTTPURLResponse else {
            throw SharedSpaceError.networkError("Invalid response from GitHub.")
        }
        guard (200...299).contains(http.statusCode) else {
            let msg = parseOAuthErrorDescription(from: data) ?? "Could not start sign-in."
            throw SharedSpaceError.unexpectedResponse(http.statusCode, msg)
        }

        struct RawDeviceResponse: Decodable {
            let device_code: String
            let user_code: String
            let verification_uri: String?
            let expires_in: Int?
            let interval: Int?
        }

        let decoded = try JSONDecoder().decode(RawDeviceResponse.self, from: data)
        return DeviceCodeChallenge(
            deviceCode: decoded.device_code,
            userCode: decoded.user_code,
            verificationURI: decoded.verification_uri ?? Self.defaultVerificationURI,
            expiresIn: max(60, decoded.expires_in ?? 900),
            interval: max(1, decoded.interval ?? 5)
        )
    }

    // MARK: - Step 2: Single Access Token Poll

    func pollAccessTokenOnce(deviceCode: String, currentInterval: Int = 5) async throws -> DeviceFlowPollStep {
        guard isFeatureActive() else { throw SharedSpaceError.featureDisabled }
        guard !clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SharedSpaceError.notConfigured
        }

        var request = URLRequest(url: Self.accessTokenEndpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue("ClarityPad2-macOS", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20
        request.httpBody = formEncodedBody([
            ("client_id", clientID),
            ("device_code", deviceCode),
            ("grant_type", "urn:ietf:params:oauth:grant-type:device_code"),
        ])

        let (data, response) = try await perform(request)
        guard let http = response as? HTTPURLResponse else {
            throw SharedSpaceError.networkError("Invalid response from GitHub.")
        }

        struct RawTokenResponse: Decodable {
            let access_token: String?
            let scope: String?
            let error: String?
            let error_description: String?
            let interval: Int?
        }

        if !(200...299).contains(http.statusCode) {
            if let decodedError = try? JSONDecoder().decode(RawTokenResponse.self, from: data),
               let oauthError = decodedError.error {
                switch oauthError {
                case "authorization_pending":
                    return .pending
                case "slow_down":
                    let nextInterval = max(currentInterval + 5, decodedError.interval ?? (currentInterval + 5))
                    return .slowDown(newInterval: nextInterval)
                case "expired_token":
                    throw SharedSpaceError.deviceFlowExpired
                case "access_denied":
                    throw SharedSpaceError.deviceFlowDenied
                default:
                    break
                }
            }
            let msg = parseOAuthErrorDescription(from: data) ?? "Sign-in polling failed."
            throw SharedSpaceError.unexpectedResponse(http.statusCode, msg)
        }

        let decoded = try JSONDecoder().decode(RawTokenResponse.self, from: data)
        if let token = decoded.access_token, !token.isEmpty {
            let scopes = (decoded.scope ?? "")
                .split(whereSeparator: { $0 == "," || $0 == " " })
                .map(String.init)
                .filter { !$0.isEmpty }
            return .authorized(accessToken: token, scopes: scopes)
        }

        switch decoded.error {
        case "authorization_pending":
            return .pending
        case "slow_down":
            let nextInterval = max(currentInterval + 5, decoded.interval ?? (currentInterval + 5))
            return .slowDown(newInterval: nextInterval)
        case "expired_token":
            throw SharedSpaceError.deviceFlowExpired
        case "access_denied":
            throw SharedSpaceError.deviceFlowDenied
        default:
            throw SharedSpaceError.networkError(decoded.error_description ?? decoded.error ?? "Sign-in failed.")
        }
    }

    // MARK: - Step 3: Poll Until Authorized (Cancellable)

    func pollUntilAuthorized(
        challenge: DeviceCodeChallenge,
        maxAttempts: Int = 200
    ) async throws -> (accessToken: String, scopes: [String]) {
        guard isFeatureActive() else { throw SharedSpaceError.featureDisabled }

        let deadline = Date().addingTimeInterval(TimeInterval(challenge.expiresIn))
        var interval = max(1, challenge.interval)
        var attempt = 0

        while Date() < deadline && attempt < maxAttempts {
            try Task.checkCancellation()
            try await sleepHandler(UInt64(interval) * 1_000_000_000)
            try Task.checkCancellation()
            attempt += 1

            let step = try await pollAccessTokenOnce(deviceCode: challenge.deviceCode, currentInterval: interval)
            switch step {
            case .pending:
                continue
            case .slowDown(let newInterval):
                interval = newInterval
            case .authorized(let token, let scopes):
                return (token, scopes)
            }
        }

        throw SharedSpaceError.deviceFlowExpired
    }

    /// Polls until authorized and persists the obtained token in `tokenStore`.
    func pollForAccessToken(
        challenge: DeviceCodeChallenge,
        publicOnly: Bool = false
    ) async throws -> (token: String, scopes: [String]) {
        let result = try await pollUntilAuthorized(challenge: challenge)
        let resolvedScopes = result.scopes.isEmpty ? (publicOnly ? ["public_repo"] : ["repo"]) : result.scopes
        try tokenStore.saveToken(result.accessToken)
        return (result.accessToken, resolvedScopes)
    }

    // MARK: - Helpers

    private func perform(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch is CancellationError {
            throw SharedSpaceError.cancelled
        } catch let urlError as URLError {
            if urlError.code == .cancelled {
                throw SharedSpaceError.cancelled
            }
            if urlError.code == .notConnectedToInternet || urlError.code == .networkConnectionLost || urlError.code == .dataNotAllowed {
                throw SharedSpaceError.offline
            }
            throw SharedSpaceError.networkError(urlError.localizedDescription)
        } catch {
            throw SharedSpaceError.networkError(error.localizedDescription)
        }
    }

    private func formEncodedBody(_ params: [(String, String)]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let encoded = params.map { key, value in
            let k = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let v = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(k)=\(v)"
        }.joined(separator: "&")
        return Data(encoded.utf8)
    }

    private func parseOAuthErrorDescription(from data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return (obj["error_description"] as? String) ?? (obj["error"] as? String) ?? (obj["message"] as? String)
    }
}
