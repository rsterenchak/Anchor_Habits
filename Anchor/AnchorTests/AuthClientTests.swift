//
//  AuthClientTests.swift
//  AnchorTests
//

import Foundation
import os
import Testing
@testable import Anchor

/// Answers requests from a list instead of the network, and records them.
private actor StubTransport: AuthTransport {
    enum Answer {
        case status(Int, String = "{}")
        case failure(URLError.Code)
    }

    private var answers: [Answer]
    private(set) var requests: [URLRequest] = []
    /// While set, a request waits here until `release()`.
    private var isHolding: Bool
    private var held: [CheckedContinuation<Void, Never>] = []
    private var arrivals: [CheckedContinuation<Void, Never>] = []

    init(_ answers: [Answer] = [], isHolding: Bool = false) {
        self.answers = answers
        self.isHolding = isHolding
    }

    func send(_ request: URLRequest) async throws -> (body: Data, status: Int) {
        requests.append(request)
        let answer = answers.isEmpty ? .status(500) : answers.removeFirst()
        arrivals.forEach { $0.resume() }
        arrivals = []
        if isHolding {
            await withCheckedContinuation { held.append($0) }
        }
        switch answer {
        case let .status(status, body): return (Data(body.utf8), status)
        case let .failure(code): throw URLError(code)
        }
    }

    func waitForFirstRequest() async {
        guard requests.isEmpty else { return }
        await withCheckedContinuation { arrivals.append($0) }
    }

    func release() {
        isHolding = false
        held.forEach { $0.resume() }
        held = []
    }
}

/// A store whose saves fail until told otherwise.
private final class FailingStore: SessionStore {
    struct Failure: Error {}

    let kept: InMemorySessionStore
    let fails = OSAllocatedUnfairLock(initialState: true)

    init(_ account: StoredAccount?) { kept = InMemorySessionStore(account) }

    func load() throws -> StoredAccount? { kept.load() }
    func save(_ account: StoredAccount) throws {
        if fails.withLock({ $0 }) { throw Failure() }
        kept.save(account)
    }
    func delete() throws {
        if fails.withLock({ $0 }) { throw Failure() }
        kept.delete()
    }
}

private let config = SupabaseConfig(url: "https://auth.test", publishableKey: "test-key")
private let start = Date(timeIntervalSince1970: 1_800_000_000)
private let userID = UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000001")!

private func session(expiresIn seconds: TimeInterval = 3600) -> AuthSession {
    AuthSession(
        accessToken: "access-1", refreshToken: "refresh-1", expiresAt: start.addingTimeInterval(seconds),
        userID: userID, email: "robert@example.com"
    )
}

private func client(
    _ transport: StubTransport,
    store: any SessionStore = InMemorySessionStore(),
    config: SupabaseConfig = config,
    endsSessions: Bool = true
) -> AuthClient {
    AuthClient(config: config, transport: transport, store: store, endsSessions: endsSessions, now: { start })
}

private let verifyAnswer = """
    {"access_token":"access-1","token_type":"bearer","expires_in":3600,"refresh_token":"refresh-1",
     "user":{"id":"aaaaaaaa-0000-0000-0000-000000000001","email":"robert@example.com","role":"authenticated"}}
    """
private let verifyAnswerWithoutUser = #"{"access_token":"access-1","expires_in":3600,"refresh_token":"refresh-1"}"#
private let userAnswer = #"{"id":"aaaaaaaa-0000-0000-0000-000000000001","email":"robert@example.com"}"#
private let refreshAnswer = #"{"access_token":"access-2","expires_in":3600,"refresh_token":"refresh-2"}"#

/// Checks one request against what the server expects.
private func expect(
    _ request: URLRequest,
    _ method: String,
    _ path: String,
    body: NSDictionary?,
    token: String? = nil,
    sourceLocation: SourceLocation = #_sourceLocation
) throws {
    #expect(request.httpMethod == method, sourceLocation: sourceLocation)
    #expect(request.url?.absoluteString == "https://auth.test" + path, sourceLocation: sourceLocation)
    #expect(request.value(forHTTPHeaderField: "apikey") == "test-key", sourceLocation: sourceLocation)
    #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json", sourceLocation: sourceLocation)
    #expect(
        request.value(forHTTPHeaderField: "Authorization") == token.map { "Bearer \($0)" },
        sourceLocation: sourceLocation
    )
    let sent = try request.httpBody.flatMap { try JSONSerialization.jsonObject(with: $0) as? NSDictionary }
    #expect(sent == body, sourceLocation: sourceLocation)
}

struct AuthClientTests {
    // MARK: Signing in

    @Test func sendCodeAsksForACodeWithoutCreatingAnAccount() async throws {
        let transport = StubTransport([.status(200)])
        try await client(transport).sendCode(to: "robert@example.com")
        let requests = await transport.requests
        try #require(requests.count == 1)
        try expect(requests[0], "POST", "/auth/v1/otp", body: ["email": "robert@example.com", "create_user": false])
    }

    @Test func verifyKeepsTheSessionFromTheAnswer() async throws {
        let transport = StubTransport([.status(200, verifyAnswer)])
        let store = InMemorySessionStore()
        let client = client(transport, store: store)
        try await client.signIn(email: "robert@example.com", code: "123456")

        let requests = await transport.requests
        try #require(requests.count == 1)
        try expect(
            requests[0], "POST", "/auth/v1/verify",
            body: ["type": "email", "email": "robert@example.com", "token": "123456"]
        )
        #expect(store.load() == StoredAccount(session: session()))
        #expect(await client.status() == .signedIn(email: "robert@example.com"))
    }

    @Test func verifyReadsTheUserWhenTheAnswerHasNone() async throws {
        let transport = StubTransport([.status(200, verifyAnswerWithoutUser), .status(200, userAnswer)])
        let store = InMemorySessionStore()
        try await client(transport, store: store).signIn(email: "robert@example.com", code: "123456")

        let requests = await transport.requests
        try #require(requests.count == 2)
        try expect(requests[1], "GET", "/auth/v1/user", body: nil, token: "access-1")
        #expect(store.load() == StoredAccount(session: session()))
    }

    @Test func aRefusedUserReadIsNotAWrongCode() async {
        let transport = StubTransport([.status(200, verifyAnswerWithoutUser), .status(401)])
        let store = InMemorySessionStore()
        await #expect(throws: AuthError.unreachable) {
            try await client(transport, store: store).signIn(email: "robert@example.com", code: "123456")
        }
        #expect(store.load() == nil)
    }

    @Test func aRefusedCodeKeepsNoSession() async {
        let transport = StubTransport([.status(403)])
        let store = InMemorySessionStore()
        let client = client(transport, store: store)
        await #expect(throws: AuthError.refused(status: 403)) {
            try await client.signIn(email: "robert@example.com", code: "123456")
        }
        #expect(store.load() == nil)
        #expect(await client.status() == .signedOut)
    }

    // MARK: Access token

    @Test func aFreshTokenIsReturnedWithoutARequest() async throws {
        let transport = StubTransport()
        let store = InMemorySessionStore(StoredAccount(session: session(expiresIn: 61)))
        #expect(try await client(transport, store: store).accessToken() == "access-1")
        #expect(await transport.requests.isEmpty)
    }

    @Test(arguments: [60.0, 1, -3600])
    func aTokenInItsLastMinuteIsRefreshed(expiresIn: TimeInterval) async throws {
        let transport = StubTransport([.status(200, refreshAnswer)])
        let store = InMemorySessionStore(StoredAccount(session: session(expiresIn: expiresIn)))
        let client = client(transport, store: store)
        #expect(try await client.accessToken() == "access-2")

        let requests = await transport.requests
        try #require(requests.count == 1)
        try expect(
            requests[0], "POST", "/auth/v1/token?grant_type=refresh_token", body: ["refresh_token": "refresh-1"]
        )
        var refreshed = session()
        refreshed.accessToken = "access-2"
        refreshed.refreshToken = "refresh-2"
        #expect(store.load() == StoredAccount(session: refreshed))
        // The next caller gets the new token with no other request.
        #expect(try await client.accessToken() == "access-2")
        #expect(await transport.requests.count == 1)
    }

    @Test func twoCallersAtOnceCauseOneRefresh() async throws {
        let transport = StubTransport([.status(200, refreshAnswer), .status(400)], isHolding: true)
        let store = InMemorySessionStore(StoredAccount(session: session(expiresIn: 0)))
        let client = client(transport, store: store)
        let first = Task { try await client.accessToken() }
        await transport.waitForFirstRequest()
        let second = Task { try await client.accessToken() }
        // Long enough for the second caller to reach the client.
        try await Task.sleep(for: .milliseconds(200))
        await transport.release()

        #expect(try await first.value == "access-2")
        #expect(try await second.value == "access-2")
        #expect(await transport.requests.count == 1)
    }

    @Test(arguments: [400, 401, 403])
    func aRefusedRefreshForgetsTheSession(status: Int) async throws {
        let transport = StubTransport([.status(status)])
        let store = InMemorySessionStore(StoredAccount(session: session(expiresIn: 0)))
        let client = client(transport, store: store)
        await #expect(throws: AuthError.signedOut) { try await client.accessToken() }
        #expect(await client.status() == .needsSignIn)
        #expect(store.load() == StoredAccount(session: nil, needsSignIn: true))
        // Asking again makes no request, and a relaunch still knows.
        await #expect(throws: AuthError.signedOut) { try await client.accessToken() }
        #expect(await transport.requests.count == 1)
        #expect(await self.relaunched(store).status() == .needsSignIn)
    }

    func relaunched(_ store: any SessionStore) -> AuthClient {
        client(StubTransport(), store: store)
    }

    @Test func aRefreshThatFailsAnotherWayKeepsTheSession() async throws {
        let transport = StubTransport([
            .failure(.notConnectedToInternet), .failure(.timedOut), .status(500), .status(429), .status(200, "not JSON"),
            .status(200, refreshAnswer),
        ])
        let kept = StoredAccount(session: session(expiresIn: 0))
        let store = InMemorySessionStore(kept)
        let client = client(transport, store: store)
        let failures: [AuthError] = [
            .offline, .unreachable, .refused(status: 500), .refused(status: 429), .unreachable,
        ]
        for failure in failures {
            await #expect(throws: failure) { try await client.accessToken() }
            #expect(store.load() == kept)
            #expect(await client.status() == .signedIn(email: "robert@example.com"))
        }
        #expect(try await client.accessToken() == "access-2")
    }

    @Test func aNewRefreshTokenThatCouldNotBeSavedIsSavedBeforeTheNextUse() async throws {
        let transport = StubTransport([.status(200, refreshAnswer)])
        let store = FailingStore(StoredAccount(session: session(expiresIn: 0)))
        let client = client(transport, store: store)
        await #expect(throws: FailingStore.Failure.self) { try await client.accessToken() }

        store.fails.withLock { $0 = false }
        #expect(try await client.accessToken() == "access-2")
        #expect(store.kept.load()?.session?.refreshToken == "refresh-2")
        #expect(await transport.requests.count == 1)
    }

    @Test func noSessionGivesNoToken() async {
        let transport = StubTransport()
        await #expect(throws: AuthError.signedOut) { try await client(transport).accessToken() }
        #expect(await transport.requests.isEmpty)
    }

    // MARK: User id and early renewal

    @Test func theUserIDIsReadWithoutARequest() async {
        let transport = StubTransport()
        let expired = StoredAccount(session: session(expiresIn: 0))
        #expect(await client(transport, store: InMemorySessionStore(expired)).userID() == userID)
        #expect(await client(transport).userID() == nil)
        let ended = StoredAccount(session: nil, needsSignIn: true)
        #expect(await client(transport, store: InMemorySessionStore(ended)).userID() == nil)
        let noServer = SupabaseConfig(url: "", publishableKey: "")
        #expect(await client(transport, store: InMemorySessionStore(expired), config: noServer).userID() == nil)
        #expect(await transport.requests.isEmpty)
    }

    @Test func aRefusedTokenIsRenewedBeforeItRunsOut() async throws {
        let transport = StubTransport([.status(200, refreshAnswer)])
        let client = client(transport, store: InMemorySessionStore(StoredAccount(session: session())))
        #expect(try await client.accessToken(replacing: "access-1") == "access-2")
        // A caller refused with the same old token gets the new one.
        #expect(try await client.accessToken(replacing: "access-1") == "access-2")

        let requests = await transport.requests
        try #require(requests.count == 1)
        try expect(
            requests[0], "POST", "/auth/v1/token?grant_type=refresh_token", body: ["refresh_token": "refresh-1"]
        )
    }

    @Test func anEarlyRenewalSharesTheRefreshInFlight() async throws {
        let transport = StubTransport([.status(200, refreshAnswer), .status(400)], isHolding: true)
        let client = client(transport, store: InMemorySessionStore(StoredAccount(session: session(expiresIn: 0))))
        let first = Task { try await client.accessToken() }
        await transport.waitForFirstRequest()
        let second = Task { try await client.accessToken(replacing: "access-1") }
        // Long enough for the second caller to reach the client.
        try await Task.sleep(for: .milliseconds(200))
        await transport.release()

        #expect(try await first.value == "access-2")
        #expect(try await second.value == "access-2")
        #expect(await transport.requests.count == 1)
    }

    @Test func aRefusedEarlyRenewalEndsTheSession() async {
        let client = client(
            StubTransport([.status(400)]), store: InMemorySessionStore(StoredAccount(session: session()))
        )
        await #expect(throws: AuthError.signedOut) { try await client.accessToken(replacing: "access-1") }
        #expect(await client.status() == .needsSignIn)
    }

    // MARK: Two clients on one stored session, as in the app and the widget

    /// The session the other client has put in place of `session()`.
    var newerSession: AuthSession {
        var newer = session()
        newer.accessToken = "access-2"
        newer.refreshToken = "refresh-2"
        return newer
    }

    @Test func aTokenOneClientRenewedIsTheOneTheOtherReturns() async throws {
        let store = InMemorySessionStore(StoredAccount(session: session(expiresIn: 0)))
        let app = client(StubTransport([.status(200, refreshAnswer)]), store: store)
        let widgetTransport = StubTransport()
        let widget = client(widgetTransport, store: store, endsSessions: false)
        // Both have read the old session.
        #expect(await app.userID() == userID)
        #expect(await widget.userID() == userID)

        #expect(try await app.accessToken() == "access-2")
        #expect(try await widget.accessToken() == "access-2")
        #expect(try await widget.accessToken(replacing: "access-1") == "access-2")
        #expect(await widgetTransport.requests.isEmpty)
    }

    @Test func aSignOutThroughOneClientSignsTheOtherOut() async {
        let store = InMemorySessionStore(StoredAccount(session: session()))
        let app = client(StubTransport([.status(204, "")]), store: store)
        let widget = client(StubTransport(), store: store, endsSessions: false)
        #expect(await widget.status() == .signedIn(email: "robert@example.com"))

        await app.signOut()
        #expect(await widget.status() == .signedOut)
        #expect(await widget.userID() == nil)
        await #expect(throws: AuthError.signedOut) { try await widget.accessToken() }
    }

    @Test(arguments: [true, false])
    func aRefusalUsesTheSessionTheOtherClientStored(endsSessions: Bool) async throws {
        let transport = StubTransport([.status(400)], isHolding: true)
        let store = InMemorySessionStore(StoredAccount(session: session(expiresIn: 0)))
        let client = client(transport, store: store, endsSessions: endsSessions)
        let token = Task { try await client.accessToken() }
        await transport.waitForFirstRequest()
        store.save(StoredAccount(session: newerSession))
        await transport.release()

        #expect(try await token.value == "access-2")
        #expect(store.load() == StoredAccount(session: newerSession))
        #expect(await client.status() == .signedIn(email: "robert@example.com"))
        #expect(await transport.requests.count == 1)
    }

    @Test func aRefusalInTheWidgetLeavesTheSessionForTheAppToEnd() async {
        let kept = StoredAccount(session: session(expiresIn: 0))
        let store = InMemorySessionStore(kept)
        let widget = client(StubTransport([.status(400)]), store: store, endsSessions: false)
        await #expect(throws: AuthError.signedOut) { try await widget.accessToken() }
        #expect(store.load() == kept)
        #expect(await widget.status() == .signedIn(email: "robert@example.com"))

        let app = client(StubTransport([.status(400)]), store: store)
        await #expect(throws: AuthError.signedOut) { try await app.accessToken() }
        #expect(store.load() == StoredAccount(session: nil, needsSignIn: true))
        #expect(await widget.status() == .needsSignIn)
    }

    @Test func aRefreshAnsweredAfterTheOtherClientSignedOutIsNotSaved() async throws {
        let transport = StubTransport([.status(200, refreshAnswer)], isHolding: true)
        let store = InMemorySessionStore(StoredAccount(session: session()))
        let widget = client(transport, store: store, endsSessions: false)
        let token = Task { try await widget.accessToken(replacing: "access-1") }
        await transport.waitForFirstRequest()
        await client(StubTransport([.status(204, "")]), store: store).signOut()
        await transport.release()

        await #expect(throws: AuthError.signedOut) { try await token.value }
        #expect(store.load() == nil)
        #expect(await widget.status() == .signedOut)
    }

    @Test func aRefreshTheStoreRefusedIsDroppedOnceTheOtherClientSignedOut() async {
        let store = FailingStore(StoredAccount(session: session(expiresIn: 0)))
        let widget = client(StubTransport([.status(200, refreshAnswer)]), store: store, endsSessions: false)
        await #expect(throws: FailingStore.Failure.self) { try await widget.accessToken() }

        store.kept.delete()
        store.fails.withLock { $0 = false }
        await #expect(throws: AuthError.signedOut) { try await widget.accessToken() }
        #expect(store.kept.load() == nil)
    }

    @Test func aSignOutTheStoreRefusedIsNotUndoneByARefresh() async throws {
        let transport = StubTransport([.status(200, refreshAnswer), .status(204, "")], isHolding: true)
        let store = FailingStore(StoredAccount(session: session()))
        let client = client(transport, store: store)
        let token = Task { try await client.accessToken(replacing: "access-1") }
        await transport.waitForFirstRequest()
        let signOut = Task { await client.signOut() }
        // Long enough for the sign-out to reach the server call.
        try await Task.sleep(for: .milliseconds(200))
        await transport.release()
        await signOut.value
        _ = try? await token.value

        store.fails.withLock { $0 = false }
        await #expect(throws: AuthError.signedOut) { try await client.accessToken() }
        #expect(store.kept.load() == nil)
    }

    @Test func signingOutThroughTheWidgetsClientDoesNothing() async {
        let kept = StoredAccount(session: session())
        let store = InMemorySessionStore(kept)
        let transport = StubTransport()
        await client(transport, store: store, endsSessions: false).signOut()
        #expect(store.load() == kept)
        #expect(await transport.requests.isEmpty)
    }

    // MARK: Signing out

    @Test func signOutEndsOnlyThisPhonesSession() async throws {
        let transport = StubTransport([.status(204, "")])
        let store = InMemorySessionStore(StoredAccount(session: session()))
        let client = client(transport, store: store)
        await client.signOut()

        let requests = await transport.requests
        try #require(requests.count == 1)
        try expect(requests[0], "POST", "/auth/v1/logout?scope=local", body: nil, token: "access-1")
        #expect(store.load() == nil)
        #expect(await client.status() == .signedOut)
    }

    @Test func signOutForgetsTheSessionWhenTheCallFails() async {
        for answer in [StubTransport.Answer.status(500), .status(401), .failure(.notConnectedToInternet)] {
            let store = InMemorySessionStore(StoredAccount(session: session()))
            let client = client(StubTransport([answer]), store: store)
            await client.signOut()
            #expect(store.load() == nil)
            #expect(await client.status() == .signedOut)
        }
    }

    @Test func signOutRenewsAnExpiredTokenFirst() async throws {
        let transport = StubTransport([.status(200, refreshAnswer), .status(204, "")])
        let store = InMemorySessionStore(StoredAccount(session: session(expiresIn: -1)))
        await client(transport, store: store).signOut()

        let requests = await transport.requests
        try #require(requests.count == 2)
        try expect(requests[1], "POST", "/auth/v1/logout?scope=local", body: nil, token: "access-2")
        #expect(store.load() == nil)
    }

    @Test func signOutForgetsTheSessionWhenItCannotBeRenewed() async {
        for answer in [StubTransport.Answer.status(400), .failure(.notConnectedToInternet)] {
            let store = InMemorySessionStore(StoredAccount(session: session(expiresIn: -1)))
            let client = client(StubTransport([answer]), store: store)
            await client.signOut()
            #expect(store.load() == nil)
            #expect(await client.status() == .signedOut)
        }
    }

    // MARK: Config, text and secrets

    @Test(arguments: [
        SupabaseConfig(url: "", publishableKey: "test-key"),
        SupabaseConfig(url: "https://auth.test", publishableKey: ""),
    ])
    func anEmptyConfigRequestsNothing(config: SupabaseConfig) async {
        let transport = StubTransport()
        let store = InMemorySessionStore(StoredAccount(session: session(expiresIn: 0)))
        let client = client(transport, store: store, config: config)
        await #expect(throws: AuthError.notConfigured) { try await client.sendCode(to: "robert@example.com") }
        await #expect(throws: AuthError.notConfigured) {
            try await client.signIn(email: "robert@example.com", code: "123456")
        }
        await #expect(throws: AuthError.notConfigured) { try await client.accessToken() }
        await client.signOut()
        #expect(await client.status() == .signedOut)
        #expect(await transport.requests.isEmpty)
    }

    @Test func failureText() {
        let wrongCode = "That code is wrong or has expired."
        let noAccount = "No account for that email."
        let tooMany = "Too many tries. Wait a minute and try again."
        let offline = "No connection. Try again when you are online."
        let unreachable = "Could not reach the account server."

        for status in [400, 401, 403, 422] {
            #expect(AuthError.refused(status: status).text(after: .verify) == wrongCode)
        }
        for status in [400, 422] {
            #expect(AuthError.refused(status: status).text(after: .sendCode) == noAccount)
        }
        for status in [401, 403, 500] {
            #expect(AuthError.refused(status: status).text(after: .sendCode) == unreachable)
        }
        for step in [AuthError.Step.sendCode, .verify] {
            #expect(AuthError.refused(status: 429).text(after: step) == tooMany)
            #expect(AuthError.offline.text(after: step) == offline)
            #expect(AuthError.unreachable.text(after: step) == unreachable)
            #expect(AuthError.refused(status: 503).text(after: step) == unreachable)
        }
    }

    @Test func aPrintedSessionHasNoToken() {
        #expect("\(session())" == "AuthSession")
        #expect(String(reflecting: session()) == "AuthSession")
        #expect(!"\(StoredAccount(session: session()))".contains("access-1"))
    }
}

@MainActor
struct AccountModelTests {
    /// A clock a test can move.
    final class Clock {
        var now = start
    }

    let clock = Clock()

    private func model(
        _ transport: StubTransport,
        store: any SessionStore = InMemorySessionStore(),
        config: SupabaseConfig = config
    ) -> AccountModel {
        AccountModel(client: client(transport, store: store, config: config), now: { clock.now })
    }

    @Test func theStatusIsReadWithoutARequest() async {
        let transport = StubTransport()
        let signedIn = model(transport, store: InMemorySessionStore(StoredAccount(session: session(expiresIn: 0))))
        await signedIn.refresh()
        #expect(signedIn.status == .signedIn(email: "robert@example.com"))
        #expect(signedIn.screen == .signedIn(email: "robert@example.com"))

        let ended = model(transport, store: InMemorySessionStore(StoredAccount(session: nil, needsSignIn: true)))
        await ended.refresh()
        #expect(ended.status == .needsSignIn)
        #expect(ended.screen == .signedOut)
        #expect(await transport.requests.isEmpty)
    }

    @Test func theRowIsAbsentWithAnEmptyConfig() async {
        let transport = StubTransport()
        let model = model(transport, config: SupabaseConfig(url: "", publishableKey: ""))
        #expect(!model.isAvailable)
        await model.refresh()
        #expect(await transport.requests.isEmpty)
        #expect(self.model(transport).isAvailable)
    }

    @Test func sendCodeNeedsAnEmail() async {
        for text in ["a@b", " robert@example.com "] {
            #expect(AccountModel.isEmail(text))
        }
        for text in ["", "robert", "@", "robert@", "@example.com", "robert@ ", " @example.com"] {
            #expect(!AccountModel.isEmail(text))
        }
        let transport = StubTransport()
        let model = model(transport)
        model.email = "robert@"
        #expect(!model.canSendCode)
        await model.sendCode()
        #expect(await transport.requests.isEmpty)
    }

    @Test func signInNeedsSixDigits() {
        let model = model(StubTransport())
        for code in ["", "12345", "12345a", "abcdef"] {
            model.code = code
            #expect(!model.canSignIn)
        }
        for code in ["123456", "123 456", "12345678"] {
            model.code = code
            #expect(model.canSignIn)
        }
        #expect(AccountModel.digits(in: " 123 456\n") == "123456")
    }

    @Test func signingInGoesThroughTheThreeStates() async throws {
        let transport = StubTransport([.status(200), .status(403), .status(200, verifyAnswer), .status(204, "")])
        let model = model(transport)
        #expect(model.screen == .signedOut)
        model.email = " robert@example.com "
        await model.sendCode()
        #expect(model.screen == .codeSent(email: "robert@example.com"))

        model.code = "000000"
        await model.signIn()
        #expect(model.screen == .codeSent(email: "robert@example.com"))
        #expect(model.signIns == 0)
        #expect(model.failure == "That code is wrong or has expired.")

        model.code = "123 456"
        await model.signIn()
        #expect(model.failure == nil)
        #expect(model.signIns == 1)
        #expect(model.code.isEmpty)
        #expect(model.screen == .signedIn(email: "robert@example.com"))
        try expect(
            try #require(await transport.requests.last), "POST", "/auth/v1/verify",
            body: ["type": "email", "email": "robert@example.com", "token": "123456"]
        )

        await model.signOut()
        #expect(model.screen == .signedOut)
        #expect(model.status == .signedOut)
    }

    @Test func aRefusedEmailStaysOnTheEmailField() async {
        let model = model(StubTransport([.status(422)]))
        model.email = "nobody@example.com"
        await model.sendCode()
        #expect(model.screen == .signedOut)
        #expect(model.email == "nobody@example.com")
        #expect(model.failure == "No account for that email.")
    }

    @Test func aNewCodeWaitsSixtySeconds() async {
        let transport = StubTransport([.status(200), .status(200)])
        let model = model(transport)
        model.email = "robert@example.com"
        await model.sendCode()
        #expect(!model.canSendNewCode(at: start.addingTimeInterval(59)))
        #expect(model.canSendNewCode(at: start.addingTimeInterval(60)))

        clock.now = start.addingTimeInterval(59)
        await model.sendNewCode()
        #expect(await transport.requests.count == 1)

        clock.now = start.addingTimeInterval(60)
        await model.sendNewCode()
        #expect(await transport.requests.count == 2)
        #expect(!model.canSendNewCode(at: start.addingTimeInterval(119)))
    }

    @Test func aDifferentEmailGoesBackToTheEmailField() async {
        let model = model(StubTransport([.status(200)]))
        model.email = "robert@example.com"
        await model.sendCode()
        model.code = "123"
        model.useDifferentEmail()
        #expect(model.screen == .signedOut)
        #expect(model.code.isEmpty)
        #expect(model.email == "robert@example.com")
    }
}
