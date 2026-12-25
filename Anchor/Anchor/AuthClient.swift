//
//  AuthClient.swift
//  Anchor
//
//  Sign-in with a code Supabase emails: the calls to its auth server, the
//  session they give, and where the session is kept. The screens are in
//  AccountSheet.swift.
//
//  Never print or log a token, a code or the key, and put none in an error.
//

import Foundation
import os
import Security

// MARK: Session

/// One signed-in session. Its description leaves the tokens out.
nonisolated struct AuthSession: Codable, Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    var accessToken: String
    /// Works once: each refresh answers with the next one.
    var refreshToken: String
    var expiresAt: Date
    var userID: UUID
    var email: String

    var description: String { "AuthSession" }
    var debugDescription: String { description }
}

/// What is kept between launches: the session, or that the server ended it.
nonisolated struct StoredAccount: Codable, Equatable, Sendable {
    var session: AuthSession?
    /// The server refused to renew the session, so only a new sign-in helps.
    var needsSignIn = false
}

/// What the Account row and sheet show.
nonisolated enum AccountStatus: Equatable, Sendable {
    case signedOut
    case needsSignIn
    case signedIn(email: String)
}

// MARK: Errors

/// Why a call failed. Carries a status code at most, never what was sent.
nonisolated enum AuthError: Error, Equatable {
    /// The config has no URL or no key, so nothing was sent.
    case notConfigured
    /// There is no session, or the server just ended it.
    case signedOut
    /// The phone has no connection.
    case offline
    /// The server answered with a status outside 200–299.
    case refused(status: Int)
    /// No answer, or one that could not be read.
    case unreachable

    /// The failure of a request that got no answer. Leaves the transport's
    /// own error out, which can quote the request.
    init(transportError error: Error) {
        if let error = error as? URLError, Self.offlineCodes.contains(error.code) {
            self = .offline
        } else {
            self = .unreachable
        }
    }

    private static let offlineCodes: Set<URLError.Code> = [
        .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff,
    ]

    /// What the user was doing, which decides what a refusal means.
    enum Step {
        case sendCode
        case verify
    }

    /// The failure in plain words, for under the field.
    func text(after step: Step) -> String {
        switch (self, step) {
        case (.offline, _):
            "No connection. Try again when you are online."
        case (.refused(429), _):
            "Too many tries. Wait a minute and try again."
        case (.refused(400), .sendCode), (.refused(422), .sendCode):
            "No account for that email."
        case (.refused(400), .verify), (.refused(401), .verify), (.refused(403), .verify), (.refused(422), .verify):
            "That code is wrong or has expired."
        default:
            "Could not reach the account server."
        }
    }
}

// MARK: Transport

/// Sends one request. Tests stand in for it, so they never use the network.
nonisolated protocol AuthTransport: Sendable {
    /// The answer's body and HTTP status.
    func send(_ request: URLRequest) async throws -> (body: Data, status: Int)
}

nonisolated struct URLSessionTransport: AuthTransport {
    /// Ephemeral, so no answer, which can hold tokens, is cached on disk.
    private let session = URLSession(configuration: .ephemeral)

    func send(_ request: URLRequest) async throws -> (body: Data, status: Int) {
        let (body, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (body, response.statusCode)
    }
}

// MARK: Client

/// Holds the session and makes the calls.
///
/// An actor still lets a second caller in while the first one waits on the
/// network, so callers share the one refresh in `refreshTask`. Use `shared` in
/// the app: a second client on the same Keychain item could spend a refresh
/// token this one is about to use.
actor AuthClient {
    nonisolated static let shared = AuthClient(
        config: .live,
        transport: URLSessionTransport(),
        store: KeychainSessionStore(),
        onSignOut: { SyncState.shared.clear() }
    )

    /// A token with this many seconds left, or fewer, is refreshed before use.
    private static let refreshMargin: TimeInterval = 60

    nonisolated let config: SupabaseConfig
    private let transport: any AuthTransport
    private let store: any SessionStore
    private let now: @Sendable () -> Date
    /// Forgets what the sync kept for the account.
    private let onSignOut: @Sendable () -> Void

    private var account = StoredAccount()
    /// Whether `account` has been read from the store.
    private var isLoaded = false
    /// Whether `account` has a change the store refused, to be saved again.
    private var isUnsaved = false
    /// The refresh in flight, which every caller that needs one waits on.
    private var refreshTask: Task<String, Error>?

    init(
        config: SupabaseConfig,
        transport: any AuthTransport,
        store: any SessionStore,
        now: @escaping @Sendable () -> Date = { Date() },
        onSignOut: @escaping @Sendable () -> Void = {}
    ) {
        self.config = config
        self.transport = transport
        self.store = store
        self.now = now
        self.onSignOut = onSignOut
    }

    /// Reads as signed out while the store cannot be read. Makes no request.
    func status() -> AccountStatus {
        guard config.isConfigured else { return .signedOut }
        try? load()
        if let session = account.session { return .signedIn(email: session.email) }
        return account.needsSignIn ? .needsSignIn : .signedOut
    }

    /// The signed-in user's id, or nil whenever `status()` is not signed in.
    /// Makes no request.
    func userID() -> UUID? {
        guard config.isConfigured else { return nil }
        try? load()
        return account.session?.userID
    }

    /// Asks the server to email a code. An email with no account is refused.
    func sendCode(to email: String) async throws {
        _ = try await send("POST", "/auth/v1/otp", body: ["email": email, "create_user": false])
    }

    /// Trades the emailed code for a session and keeps it.
    func signIn(email: String, code: String) async throws {
        let answer: TokenAnswer = try decode(
            try await send("POST", "/auth/v1/verify", body: ["type": "email", "email": email, "token": code])
        )
        let user: UserAnswer
        if let answered = answer.user {
            user = answered
        } else {
            user = try await readUser(token: answer.accessToken)
        }
        let signedIn = StoredAccount(session: AuthSession(
            accessToken: answer.accessToken,
            refreshToken: answer.refreshToken,
            expiresAt: now().addingTimeInterval(answer.expiresIn),
            userID: user.id,
            email: user.email ?? email
        ))
        try store.save(signedIn)
        account = signedIn
        isLoaded = true
        isUnsaved = false
    }

    /// An access token that is good for at least another minute, refreshed
    /// first when it has to be.
    ///
    /// Throws `signedOut` when there is no session or the server refused to
    /// renew it, which also marks the account as needing sign-in again. Any
    /// other failure keeps the session.
    func accessToken() async throws -> String {
        let session = try currentSession()
        if session.expiresAt.timeIntervalSince(now()) > Self.refreshMargin {
            return session.accessToken
        }
        return try await renew(session)
    }

    /// An access token in place of `refused`, one the server answered with a
    /// 401 before it ran out. Renews it unless another caller already has.
    /// Throws as `accessToken()` does.
    func accessToken(replacing refused: String) async throws -> String {
        let session = try currentSession()
        guard session.accessToken == refused else { return try await accessToken() }
        return try await renew(session)
    }

    /// The session, once a change the store refused has been saved.
    private func currentSession() throws -> AuthSession {
        guard config.isConfigured else { throw AuthError.notConfigured }
        try load()
        if isUnsaved { try persist() }
        guard let session = account.session else { throw AuthError.signedOut }
        return session
    }

    /// Joins the refresh in flight, or starts one.
    private func renew(_ session: AuthSession) async throws -> String {
        if let refreshTask { return try await refreshTask.value }
        // A task of its own, so a caller that is cancelled does not lose the
        // new refresh token for the others.
        let task = Task { try await refresh(session) }
        refreshTask = task
        return try await task.value
    }

    /// Ends this phone's session on the server and forgets it, whether or not
    /// the server could be told. Another phone stays signed in. What the sync
    /// kept for the account goes with it.
    func signOut() async {
        // The server ignores a sign-out with an expired token, so this
        // renews one that has run out.
        if let token = try? await accessToken() {
            _ = try? await send("POST", "/auth/v1/logout?scope=local", token: token)
        }
        account = StoredAccount()
        isLoaded = true
        isUnsaved = true
        try? persist()
        onSignOut()
    }

    private func refresh(_ session: AuthSession) async throws -> String {
        defer { refreshTask = nil }
        let answer: TokenAnswer
        do {
            answer = try decode(
                try await send(
                    "POST",
                    "/auth/v1/token?grant_type=refresh_token",
                    body: ["refresh_token": session.refreshToken]
                )
            )
        } catch AuthError.refused(let status) where [400, 401, 403].contains(status) {
            if account.session == session {
                account = StoredAccount(session: nil, needsSignIn: true)
                isUnsaved = true
                try? persist()
            }
            throw AuthError.signedOut
        }
        // Signed out, or in again, while the request was in flight.
        guard account.session == session else { throw AuthError.signedOut }
        account.session?.accessToken = answer.accessToken
        account.session?.refreshToken = answer.refreshToken
        account.session?.expiresAt = now().addingTimeInterval(answer.expiresIn)
        // The old refresh token is spent. If the save fails the new one stays
        // in memory, and the next caller saves it before getting a token.
        isUnsaved = true
        try persist()
        return answer.accessToken
    }

    /// The user behind a token, for a verify answer that names none.
    private func readUser(token: String) async throws -> UserAnswer {
        do {
            return try decode(try await send("GET", "/auth/v1/user", token: token))
        } catch AuthError.refused(let status) where status != 429 {
            // The code was accepted, so this must not read as a wrong code.
            throw AuthError.unreachable
        }
    }

    // MARK: Store

    /// Reads the store once. A read that fails, as before the phone's first
    /// unlock, is tried again on the next call.
    private func load() throws {
        guard !isLoaded else { return }
        account = try store.load() ?? StoredAccount()
        isLoaded = true
    }

    private func persist() throws {
        if account == StoredAccount() {
            try store.delete()
        } else {
            try store.save(account)
        }
        isUnsaved = false
    }

    // MARK: Requests

    /// Sends one call and returns the body of a 200–299 answer.
    private func send(
        _ method: String,
        _ path: String,
        body: [String: Any]? = nil,
        token: String? = nil
    ) async throws -> Data {
        guard config.isConfigured, let url = URL(string: config.url + path) else { throw AuthError.notConfigured }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = method
        request.setValue(config.publishableKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let answer: (body: Data, status: Int)
        do {
            answer = try await transport.send(request)
        } catch {
            throw AuthError(transportError: error)
        }
        guard (200..<300).contains(answer.status) else { throw AuthError.refused(status: answer.status) }
        return answer.body
    }

    /// Replaces the decoder's own error, which can quote the answer.
    private func decode<Answer: Decodable>(_ body: Data) throws -> Answer {
        do {
            return try JSONDecoder().decode(Answer.self, from: body)
        } catch {
            throw AuthError.unreachable
        }
    }
}

/// The answer to a verify or a refresh.
nonisolated private struct TokenAnswer: Decodable {
    var accessToken: String
    var refreshToken: String
    /// Seconds from now.
    var expiresIn: TimeInterval
    var user: UserAnswer?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
        case user
    }
}

nonisolated private struct UserAnswer: Decodable {
    var id: UUID
    var email: String?
}

// MARK: Stores

/// Keeps the account between launches.
nonisolated protocol SessionStore: Sendable {
    /// Nil when nothing is kept.
    func load() throws -> StoredAccount?
    func save(_ account: StoredAccount) throws
    func delete() throws
}

/// One Keychain item of the app's own. It names no access group, so the
/// widget cannot read it. Has no automated test.
nonisolated struct KeychainSessionStore: SessionStore {
    struct KeychainError: Error {
        let status: OSStatus
    }

    private var item: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "com.rsterenchak.Anchor.account",
            kSecAttrAccount: "session",
        ]
    }

    func load() throws -> StoredAccount? {
        var query = item
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw KeychainError(status: status) }
        // An item this build cannot read reads as signed out; the next
        // sign-in replaces it.
        return try? JSONDecoder().decode(StoredAccount.self, from: data)
    }

    func save(_ account: StoredAccount) throws {
        let values: [CFString: Any] = [
            kSecValueData: try JSONEncoder().encode(account),
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlock,
        ]
        var status = SecItemUpdate(item as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(item.merging(values) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    func delete() throws {
        let status = SecItemDelete(item as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }
}

/// Keeps the account in memory, for tests and previews.
nonisolated final class InMemorySessionStore: SessionStore {
    private let account: OSAllocatedUnfairLock<StoredAccount?>

    init(_ account: StoredAccount? = nil) {
        self.account = OSAllocatedUnfairLock(initialState: account)
    }

    func load() -> StoredAccount? { account.withLock { $0 } }
    func save(_ account: StoredAccount) { self.account.withLock { $0 = account } }
    func delete() { account.withLock { $0 = nil } }
}
