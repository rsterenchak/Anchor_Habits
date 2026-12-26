//
//  AuthClient.swift
//  Shared (Anchor app and AnchorWidgetExtension)
//
//  Sign-in with a code Supabase emails: the calls to its auth server, the
//  session they give, and where the session is kept. The screens are in
//  AccountSheet.swift.
//
//  The app and the widget each hold a client on the same stored session, and
//  a refresh token works once. So a client reads the session again before
//  each use, and never writes over a change the other process made.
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
/// the app, so that this holds for all of it. The widget has one client of its
/// own.
actor AuthClient {
    /// A change to the account that the store has not taken yet.
    private enum Unsaved {
        case signOut
        /// Saved only while the store still holds this session.
        case replacing(AuthSession)
    }

    /// A token with this many seconds left, or fewer, is refreshed before use.
    private static let refreshMargin: TimeInterval = 60

    nonisolated let config: SupabaseConfig
    private let transport: any AuthTransport
    private let store: any SessionStore
    /// False for the widget's client, which leaves a session the server
    /// refused for the app to end.
    private let endsSessions: Bool
    private let now: @Sendable () -> Date
    /// Forgets what the sync kept for the account.
    private let onSignOut: @Sendable () -> Void

    /// As last read from the store, or with the change in `unsaved`.
    private var account = StoredAccount()
    private var unsaved: Unsaved?
    /// The refresh in flight, which every caller that needs one waits on.
    private var refreshTask: Task<String, Error>?

    init(
        config: SupabaseConfig,
        transport: any AuthTransport,
        store: any SessionStore,
        endsSessions: Bool = true,
        now: @escaping @Sendable () -> Date = { Date() },
        onSignOut: @escaping @Sendable () -> Void = {}
    ) {
        self.config = config
        self.transport = transport
        self.store = store
        self.endsSessions = endsSessions
        self.now = now
        self.onSignOut = onSignOut
    }

    /// Reads as signed out until the store could be read once. Makes no
    /// request.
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
        unsaved = nil
    }

    /// An access token that is good for at least another minute, refreshed
    /// first when it has to be.
    ///
    /// Throws `signedOut` when there is no session or the server refused to
    /// renew it, which also marks the account as needing sign-in again, unless
    /// this is the widget's client. Any other failure keeps the session.
    func accessToken() async throws -> String {
        let session = try currentSession()
        return isGood(session) ? session.accessToken : try await renew(session)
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
        try saveChange()
        guard let session = account.session else { throw AuthError.signedOut }
        return session
    }

    private func isGood(_ session: AuthSession) -> Bool {
        session.expiresAt.timeIntervalSince(now()) > Self.refreshMargin
    }

    /// Joins the refresh in flight, or starts one.
    private func renew(_ session: AuthSession) async throws -> String {
        if let refreshTask { return try await refreshTask.value }
        // A task of its own, so a caller that is cancelled does not lose the
        // new refresh token for the others.
        let task = Task {
            defer { refreshTask = nil }
            return try await refresh(session)
        }
        refreshTask = task
        return try await task.value
    }

    /// Ends this phone's session on the server and forgets it, whether or not
    /// the server could be told. Another phone stays signed in. What the sync
    /// kept for the account goes with it. Does nothing in the widget's client.
    func signOut() async {
        guard endsSessions else { return }
        // The server ignores a sign-out with an expired token, so this
        // renews one that has run out.
        if let token = try? await accessToken() {
            _ = try? await send("POST", "/auth/v1/logout?scope=local", token: token)
        }
        account = StoredAccount()
        unsaved = .signOut
        try? saveChange()
        onSignOut()
    }

    private func refresh(_ session: AuthSession) async throws -> String {
        // The other process may have renewed it since it was read.
        try load()
        let stored = try currentSession(ofUserOf: session)
        if stored != session, isGood(stored) { return stored.accessToken }

        let answer: TokenAnswer
        do {
            answer = try decode(
                try await send(
                    "POST",
                    "/auth/v1/token?grant_type=refresh_token",
                    body: ["refresh_token": stored.refreshToken]
                )
            )
        } catch AuthError.refused(let status) where [400, 401, 403].contains(status) {
            return try tokenAfterRefusal(of: stored)
        }
        // A sign-out during the request that the store has not taken yet.
        guard unsaved == nil else { throw AuthError.signedOut }
        var renewed = stored
        renewed.accessToken = answer.accessToken
        renewed.refreshToken = answer.refreshToken
        renewed.expiresAt = now().addingTimeInterval(answer.expiresIn)
        // The old refresh token is spent. If the save fails the new one stays
        // in memory, and the next caller saves it before getting a token.
        account = StoredAccount(session: renewed)
        unsaved = .replacing(stored)
        try saveChange()
        return try currentSession(ofUserOf: stored).accessToken
    }

    /// The token to use once the server refused to renew `refused`: that of
    /// the session the other process has put in its place, if it has. If not,
    /// the session is over.
    private func tokenAfterRefusal(of refused: AuthSession) throws -> String {
        try load()
        guard account.session == refused else { return try currentSession(ofUserOf: refused).accessToken }
        if endsSessions {
            account = StoredAccount(session: nil, needsSignIn: true)
            unsaved = .replacing(refused)
            try? saveChange()
        }
        throw AuthError.signedOut
    }

    /// The session as last read. Throws `signedOut` when there is none, or
    /// when another user has signed in since `session` was read.
    private func currentSession(ofUserOf session: AuthSession) throws -> AuthSession {
        guard let current = account.session, current.userID == session.userID else { throw AuthError.signedOut }
        return current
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

    /// Reads the account again, for what the other process changed, unless a
    /// change of this client's own is still to be saved.
    private func load() throws {
        guard unsaved == nil else { return }
        account = try store.load() ?? StoredAccount()
    }

    /// Saves the change the store has not taken yet, if there is one. A change
    /// to a session the store no longer holds is dropped for what it holds.
    private func saveChange() throws {
        guard let change = unsaved else { return }
        if case .replacing(let replaced) = change {
            let stored = try store.load()
            guard stored?.session == replaced else {
                account = stored ?? StoredAccount()
                unsaved = nil
                return
            }
        }
        if account == StoredAccount() {
            try store.delete()
        } else {
            try store.save(account)
        }
        unsaved = nil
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

/// One Keychain item in the App Group's access group, which the app and the
/// widget both read. An App Group's name is an access group without any
/// further entitlement. Has no automated test.
///
/// Builds from before the widget could sign in kept the item in the app's own
/// access group. The first load in the app moves it; the widget cannot see it.
nonisolated struct KeychainSessionStore: SessionStore {
    struct KeychainError: Error {
        let status: OSStatus
    }

    /// The item in whichever access group it is.
    private static let anyItem: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: "com.rsterenchak.Anchor.account",
        kSecAttrAccount: "session",
    ]

    private static func item(in group: String) -> [CFString: Any] {
        anyItem.merging([kSecAttrAccessGroup: group]) { $1 }
    }

    private var item: [CFString: Any] { Self.item(in: OwnerID.appGroup) }

    func load() throws -> StoredAccount? {
        // An item this build cannot read reads as signed out; the next
        // sign-in replaces it.
        if let kept = try read(item) { return Self.account(in: kept.data) }
        guard let old = try oldItem(), let account = Self.account(in: old.data) else { return nil }
        // If the save fails the old item stays, and is used. If only the
        // deletion fails, the old item is not read again while there is a new
        // one, and `delete()` removes it too.
        if (try? save(account)) != nil { try? delete(Self.item(in: old.group)) }
        return account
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

    /// An old item that could not be moved goes too, or the next load would
    /// sign the phone in again.
    func delete() throws {
        try delete(item)
        if let old = try oldItem() { try delete(Self.item(in: old.group)) }
    }

    /// The item an earlier build kept. Call it only when there is none in the
    /// App Group's access group, since the query names no group.
    private func oldItem() throws -> (data: Data, group: String)? {
        guard let old = try read(Self.anyItem), old.group != OwnerID.appGroup else { return nil }
        return old
    }

    /// The item the query matches, with the access group it is in.
    private func read(_ query: [CFString: Any]) throws -> (data: Data, group: String)? {
        var query = query
        query[kSecReturnData] = true
        query[kSecReturnAttributes] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess,
              let found = result as? [CFString: Any],
              let data = found[kSecValueData] as? Data,
              let group = found[kSecAttrAccessGroup] as? String
        else { throw KeychainError(status: status) }
        return (data, group)
    }

    private func delete(_ query: [CFString: Any]) throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }

    private static func account(in data: Data) -> StoredAccount? {
        try? JSONDecoder().decode(StoredAccount.self, from: data)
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
