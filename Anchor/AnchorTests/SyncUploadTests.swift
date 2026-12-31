//
//  SyncUploadTests.swift
//  AnchorTests
//

import Foundation
import SwiftData
import Testing
@testable import Anchor

/// Answers requests from a list instead of the network, and records them.
/// Past the list's end it accepts everything. The reads of the download before
/// each upload find an empty account, unless the test stores a table's rows,
/// and are not recorded.
private actor StubTransport: AuthTransport {
    enum Answer {
        case status(Int, String = "")
        case failure(URLError.Code)
        /// No answer until the caller is cancelled.
        case hang
    }

    private var answers: [Answer]
    private(set) var requests: [URLRequest] = []
    /// While set, a request waits here until `release()`.
    private var isHolding: Bool
    private var held: [CheckedContinuation<Void, Never>] = []
    private var arrivals: [CheckedContinuation<Void, Never>] = []
    /// What every read of a table finds, by the table, and their status.
    private var stored: [String: Data] = [:]
    private var readStatus = 200
    /// A table the server does not have: 404 for its reads and its uploads.
    private var missing: String?

    func setStored(_ body: Data, in table: String) { stored[table] = body }
    func setMissing(_ table: String?) { missing = table }
    func setReadStatus(_ status: Int) { readStatus = status }

    init(_ answers: [Answer] = [], isHolding: Bool = false) {
        self.answers = answers
        self.isHolding = isHolding
    }

    func send(_ request: URLRequest) async throws -> (body: Data, status: Int) {
        if request.httpMethod == "GET" {
            if request.table == missing { return (Data("{}".utf8), 404) }
            return (stored[request.table] ?? Data("[]".utf8), readStatus)
        }
        requests.append(request)
        if request.table == missing { return (Data(), 404) }
        let answer = answers.isEmpty ? .status(201) : answers.removeFirst()
        arrivals.forEach { $0.resume() }
        arrivals = []
        if isHolding {
            await withCheckedContinuation { held.append($0) }
        }
        switch answer {
        case let .status(status, body): return (Data(body.utf8), status)
        case let .failure(code): throw URLError(code)
        case .hang:
            try await Task.sleep(for: .seconds(60))
            throw URLError(.timedOut)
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

    /// The requests since the last call.
    func takeRequests() -> [URLRequest] {
        defer { requests = [] }
        return requests
    }
}

private extension URLRequest {
    /// The table of an upload, or the last part of an auth path.
    var table: String { url?.lastPathComponent ?? "" }

    var rows: [[String: Any]] {
        get throws {
            let body = try #require(httpBody)
            return try #require(try JSONSerialization.jsonObject(with: body) as? [[String: Any]])
        }
    }

    /// The ids of the rows sent, in order.
    var ids: [String] {
        get throws { try rows.map { try #require($0["id"] as? String) } }
    }
}

private let config = SupabaseConfig(url: "https://sync.test", publishableKey: "test-key")
private let userID = UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000001")!
private let otherUserID = UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000002")!
private let tables = ["anchors", "habits", "completions", "day_overrides", "pauses", "settings"]
private let refreshAnswer = #"{"access_token":"access-2","expires_in":3600,"refresh_token":"refresh-2"}"#

private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/New_York")!
    return calendar
}()

/// A time on a day of December 2026.
private func date(_ day: Int, hour: Int = 12, minute: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
}

/// When every upload of these tests runs.
private let uploadTime = date(24, hour: 8, minute: 14)

/// One phone: an account, a ledger file and a status of its own.
private final class Phone {
    let transport: StubTransport
    let sessions: InMemorySessionStore
    let client: AuthClient
    let state: SyncState
    let uploader: SyncUploader
    let folder: URL
    let defaults: UserDefaults
    private let suiteName: String

    var ledgerFile: URL { folder.appending(path: "Support/SyncLedger.json") }
    var hasLedger: Bool { FileManager.default.fileExists(atPath: ledgerFile.path) }

    init(
        _ answers: [StubTransport.Answer] = [],
        isHolding: Bool = false,
        signedInAs user: UUID? = userID,
        config: SupabaseConfig = config
    ) throws {
        suiteName = "SyncUploadTests-\(UUID().uuidString)"
        folder = FileManager.default.temporaryDirectory.appending(path: suiteName)
        defaults = try #require(UserDefaults(suiteName: suiteName))
        transport = StubTransport(answers, isHolding: isHolding)
        sessions = InMemorySessionStore(user.map { StoredAccount(session: Self.session(for: $0)) })
        // Not in a folder that exists, as at a first launch.
        let state = SyncState(ledgerFile: folder.appending(path: "Support/SyncLedger.json"), defaults: defaults)
        self.state = state
        client = AuthClient(
            config: config, transport: transport, store: sessions, now: { uploadTime }, onSignOut: { state.clear() }
        )
        uploader = SyncUploader(
            client: client, config: config, transport: transport, state: state, settings: defaults,
            didApply: { _ in }, now: { uploadTime }
        )
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
        defaults.removePersistentDomain(forName: suiteName)
    }

    static func session(for user: UUID) -> AuthSession {
        AuthSession(
            accessToken: "access-1", refreshToken: "refresh-1", expiresAt: uploadTime.addingTimeInterval(3600),
            userID: user, email: "robert@example.com"
        )
    }

    /// Syncs, and returns the requests its upload made.
    func upload(_ store: AnchorStore) async -> [URLRequest] {
        await uploader.sync(from: store)
        return await transport.takeRequests()
    }
}

@MainActor
struct SyncUploadTests {
    func makeStore() throws -> AnchorStore {
        AnchorStore(
            container: try AnchorPersistence.makeContainer(inMemory: true),
            ownerID: UUID(), calendar: calendar, dayStartMinutes: 0
        )
    }

    /// A store with records in every table but `skips`, one soft-deleted in
    /// each but `anchors` and `pauses`.
    func filledStore() throws -> AnchorStore {
        let store = try makeStore()
        let shower = try store.createAnchor(name: "Before shower", sortOrder: 0, now: date(1, hour: 8))
        let stretch = try store.createHabit(name: "Stretch", anchor: shower, now: date(1, hour: 10))
        let read = try store.createHabit(name: "Read", now: date(1, hour: 11))
        try store.recordCompletion(of: stretch, slot: .primary, at: date(2, hour: 7), now: date(2, hour: 7))
        let undone = try store.recordCompletion(of: read, slot: .primary, at: date(2, hour: 8), now: date(2, hour: 8))
        try store.undo(undone, now: date(2, hour: 9))
        try store.deleteHabit(read, now: date(3))
        try store.setDayType(.free, for: "2026-12-05", now: date(3, hour: 13))
        try store.setDayType(.routine, for: "2026-12-06", now: date(3, hour: 14))
        try store.clearDayOverride(for: "2026-12-06", now: date(3, hour: 15))
        try store.setPause(firstDay: "2026-12-10", lastDay: "2026-12-12", coversAllHabits: true, now: date(4))
        return store
    }

    // MARK: What is sent

    @Test func aFirstUploadSendsEveryRecordInTableOrder() async throws {
        let store = try filledStore()
        let export = try store.dataExport(at: uploadTime)
        let phone = try Phone()
        let requests = await phone.upload(store)

        #expect(requests.map { $0.url?.absoluteString } == tables.map { "https://sync.test/rest/v1/\($0)" })
        for request in requests {
            #expect(request.httpMethod == "POST")
            #expect(request.timeoutInterval == 15)
            #expect(request.value(forHTTPHeaderField: "apikey") == "test-key")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer access-1")
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            #expect(request.value(forHTTPHeaderField: "Prefer") == "resolution=merge-duplicates,return=minimal")
        }
        try #require(requests.count == 6)
        // Soft-deleted records are in the export, so in these bodies too.
        #expect(export.habits.count == 2 && export.completions.count == 2 && export.dayOverrides.count == 2)
        let bodies = [
            try SyncAnchorRow.requestBody(for: export.anchors.map { SyncAnchorRow($0, accountID: userID) }),
            try SyncHabitRow.requestBody(for: export.habits.map { SyncHabitRow($0, accountID: userID) }),
            try SyncCompletionRow.requestBody(for: export.completions.map { SyncCompletionRow($0, accountID: userID) }),
            try SyncDayOverrideRow.requestBody(for: export.dayOverrides.map { SyncDayOverrideRow($0, accountID: userID) }),
            try SyncPauseRow.requestBody(for: export.pauses.map { SyncPauseRow($0, accountID: userID) }),
            try SyncSettingsRow.requestBody(for: [SyncSettingsRow(export, accountID: userID, updatedAt: uploadTime)]),
        ]
        #expect(requests.map(\.httpBody) == bodies)
        #expect(phone.state.status == SyncStatus(lastFinished: uploadTime, failure: nil))
    }

    @Test func aSecondUploadWithNothingChangedMakesNoRequest() async throws {
        let store = try filledStore()
        let phone = try Phone()
        _ = await phone.upload(store)
        #expect(await phone.upload(store).isEmpty)
        #expect(phone.state.status.lastFinished == uploadTime)
    }

    @Test func eachChangeSendsJustItsRow() async throws {
        let store = try filledStore()
        let phone = try Phone()
        _ = await phone.upload(store)

        let habit = try #require(try store.habits().first)
        habit.name = "Stretch more"
        habit.updatedAt = date(20)
        try store.context.save()
        var requests = await phone.upload(store)
        #expect(requests.map(\.table) == ["habits"])
        #expect(try requests.first?.ids == [habit.id.uuidString])
        #expect(try requests.first?.rows.first?["name"] as? String == "Stretch more")

        let completion = try store.recordCompletion(of: habit, slot: .primary, at: date(21), now: date(21))
        requests = await phone.upload(store)
        #expect(requests.map(\.table) == ["completions"])
        #expect(try requests.first?.ids == [completion.id.uuidString])

        try store.undo(completion, now: date(21, hour: 13))
        requests = await phone.upload(store)
        #expect(requests.map(\.table) == ["completions"])
        #expect(try requests.first?.ids == [completion.id.uuidString])
        #expect(try requests.first?.rows.first?["deleted_at"] as? String == "2026-12-21T18:00:00.000Z")
    }

    @Test func recordsARestoreAddedAreSentDespiteTheirOldDates() async throws {
        let backup = try filledStore().dataExport(at: date(5))
        let store = try makeStore()
        try store.createHabit(name: "Walk", now: date(20))
        let phone = try Phone()
        _ = await phone.upload(store)

        let settings = try #require(UserDefaults(suiteName: "SyncUploadTests-restore-\(UUID().uuidString)"))
        try store.restore(backup, settings: settings)
        let requests = await phone.upload(store)
        #expect(requests.map(\.table) == ["anchors", "habits", "completions", "day_overrides", "pauses"])
        #expect(try requests.first { $0.table == "habits" }?.ids == backup.habits.map(\.id.uuidString))
        #expect(try requests.first { $0.table == "completions" }?.ids == backup.completions.map(\.id.uuidString))
    }

    @Test func manyCheckOffsGoFiveHundredAtATime() async throws {
        let store = try makeStore()
        let habit = try store.createHabit(name: "Stretch", now: date(1))
        for number in 0..<1201 {
            store.context.insert(Completion(
                habit: habit, completedAt: date(2), day: "2026-12-02", slot: .primary, ownerID: store.ownerID,
                now: date(2).addingTimeInterval(Double(number))
            ))
        }
        try store.context.save()
        let requests = await (try Phone()).upload(store).filter { $0.table == "completions" }
        #expect(try requests.map { try $0.rows.count } == [500, 500, 201])
        #expect(try Set(requests.flatMap { try $0.ids }).count == 1201)
    }

    @Test func theSettingsAreSentOnceAndAgainAfterAChange() async throws {
        let store = try makeStore()
        let phone = try Phone()
        let first = await phone.upload(store)
        #expect(first.map(\.table) == ["settings"])
        #expect(await phone.upload(store).isEmpty)

        // The store still has the day start it was opened with.
        DayClock.saveDayStart(240, defaults: phone.defaults)
        let requests = await phone.upload(store)
        #expect(requests.map(\.table) == ["settings"])
        #expect(try requests.first?.rows.first?["day_start_minutes"] as? Int == 240)
        #expect(try requests.first?.rows.first?["updated_at"] as? String == "2026-12-24T13:14:00.000Z")
        #expect(await phone.upload(store).isEmpty)
    }

    @Test func aDateFinerThanAMillisecondIsNotSentAgain() async throws {
        let store = try makeStore()
        for fraction in [0.0001234, 0.1234567, 0.4995, 0.9999999] {
            try store.createAnchor(name: "Anchor", sortOrder: 0, now: date(2).addingTimeInterval(fraction))
        }
        let phone = try Phone()
        #expect(await phone.upload(store).map(\.table) == ["anchors", "settings"])
        // Each upload reads the ledger from its file.
        #expect(phone.hasLedger)
        #expect(await phone.upload(store).isEmpty)
    }

    @Test func anUploadChangesNothingInTheStore() async throws {
        let store = try filledStore()
        var before = try store.dataExport(at: date(5))
        _ = await (try Phone()).upload(store)
        #expect(!store.context.hasChanges)
        let after = try AnchorStore(
            container: store.container, ownerID: store.ownerID, calendar: calendar, dayStartMinutes: 0
        ).dataExport(at: date(6))
        before.exportedAt = after.exportedAt
        #expect(after == before)
    }

    // MARK: Failures

    @Test func aFailurePartWayResendsOnlyTheRest() async throws {
        let store = try filledStore()
        let phone = try Phone([.status(201), .status(503)])
        #expect(await phone.upload(store).map(\.table) == ["anchors", "habits"])
        #expect(phone.state.status == SyncStatus(lastFinished: nil, failure: "Server error 503"))

        #expect(await phone.upload(store).map(\.table) == Array(tables.dropFirst()))
        #expect(phone.state.status == SyncStatus(lastFinished: uploadTime, failure: nil))
    }

    @Test func aFailureKeepsTheTimeOfTheLastFinishedUpload() async throws {
        let store = try makeStore()
        let phone = try Phone([.status(201), .failure(.notConnectedToInternet)])
        _ = await phone.upload(store)
        try store.createAnchor(name: "With coffee", sortOrder: 0, now: date(20))
        _ = await phone.upload(store)
        #expect(phone.state.status == SyncStatus(lastFinished: uploadTime, failure: "No connection"))
    }

    @Test func aRefusedTokenIsRenewedOnceAndTheRequestRetried() async throws {
        let store = try makeStore()
        let phone = try Phone([.status(401), .status(200, refreshAnswer)])
        let requests = await phone.upload(store)
        #expect(requests.map(\.table) == ["settings", "token", "settings"])
        #expect(requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer access-2")
        #expect(requests.last?.httpBody == requests.first?.httpBody)
        #expect(phone.state.status.failure == nil)
    }

    @Test func aSecondRefusalStopsTheUpload() async throws {
        let store = try filledStore()
        let phone = try Phone([.status(401), .status(200, refreshAnswer), .status(401)])
        #expect(await phone.upload(store).map(\.table) == ["anchors", "token", "anchors"])
        #expect(phone.state.status.failure == "Sign in again")
        #expect(!phone.hasLedger)
    }

    @Test func aSessionTheServerEndedStopsTheUpload() async throws {
        let store = try filledStore()
        let phone = try Phone([.status(401), .status(400)])
        #expect(await phone.upload(store).map(\.table) == ["anchors", "token"])
        #expect(phone.state.status.failure == "Sign in again")
        #expect(await phone.client.status() == .needsSignIn)
        #expect(await phone.upload(store).isEmpty)
    }

    @Test func theFailureText() {
        #expect(SyncStatus.failureText(for: AuthError.offline) == "No connection")
        #expect(SyncStatus.failureText(for: AuthError.signedOut) == "Sign in again")
        #expect(SyncStatus.failureText(for: AuthError.refused(status: 409)) == "Server error 409")
        #expect(SyncStatus.failureText(for: AuthError.unreachable) == "No answer from the server")
        #expect(SyncStatus.failureText(for: SyncDownload.UnreadableRows()) == "Could not read the server's rows")
        #expect(SyncStatus.failureText(for: SyncDownload.NotSaved()) == "Could not save the download on this phone")
        #expect(SyncStatus.failureText(for: CocoaError(.fileReadUnknown)) == "Could not read the data on this phone")
    }

    // MARK: Accounts

    @Test func nothingIsSentWhenSignedOutOrWithNoServer() async throws {
        let store = try filledStore()
        let signedOut = try Phone(signedInAs: nil)
        #expect(await signedOut.upload(store).isEmpty)
        #expect(signedOut.state.status == SyncStatus())
        for empty in [
            SupabaseConfig(url: "", publishableKey: "test-key"),
            SupabaseConfig(url: "https://sync.test", publishableKey: ""),
        ] {
            let phone = try Phone(config: empty)
            #expect(await phone.upload(store).isEmpty)
            #expect(phone.state.status == SyncStatus())
        }
    }

    @Test func anotherUsersLedgerIsIgnored() async throws {
        let store = try filledStore()
        let phone = try Phone([.status(201), .status(201), .status(201), .status(201), .status(201), .status(201), .status(500)])
        _ = await phone.upload(store)
        // The server ended the first session and another account signed in.
        let sessions = InMemorySessionStore(StoredAccount(session: Phone.session(for: otherUserID)))
        let client = AuthClient(config: config, transport: phone.transport, store: sessions, now: { uploadTime })
        let uploader = SyncUploader(
            client: client, config: config, transport: phone.transport, state: phone.state, settings: phone.defaults,
            didApply: { _ in }, now: { uploadTime }
        )
        await uploader.sync(from: store)
        // The first account's time is not shown for the second.
        #expect(phone.state.status == SyncStatus(lastFinished: nil, failure: "Server error 500"))
        _ = await phone.transport.takeRequests()

        await uploader.sync(from: store)
        let requests = await phone.transport.takeRequests()
        #expect(requests.map(\.table) == tables)
        #expect(try requests.first?.rows.first?["owner_id"] as? String == otherUserID.uuidString)
    }

    @Test func anUnreadableLedgerSendsEverythingAgain() async throws {
        let store = try filledStore()
        let phone = try Phone()
        _ = await phone.upload(store)
        try Data("not a ledger".utf8).write(to: phone.ledgerFile)
        #expect(await phone.upload(store).map(\.table) == tables)
    }

    @Test func signingOutDeletesTheLedgerAndTheStatus() async throws {
        let phone = try Phone()
        _ = await phone.upload(try filledStore())
        #expect(phone.hasLedger)
        await phone.client.signOut()
        #expect(!phone.hasLedger)
        #expect(phone.state.status == SyncStatus())
    }

    @Test func signingOutDuringAnUploadLeavesNothingBehind() async throws {
        let store = try filledStore()
        let phone = try Phone(isHolding: true)
        let upload = Task { await phone.uploader.sync(from: store) }
        await phone.transport.waitForFirstRequest()
        phone.state.clear()
        await phone.transport.release()
        await upload.value
        #expect(await phone.transport.requests.map(\.table) == ["anchors"])
        #expect(!phone.hasLedger)
        #expect(phone.state.status == SyncStatus())
    }

    // MARK: One at a time, and the limit

    @Test func aCallDuringAnUploadSendsNothing() async throws {
        let store = try filledStore()
        let phone = try Phone(isHolding: true)
        let first = Task { await phone.uploader.sync(from: store) }
        await phone.transport.waitForFirstRequest()
        let second = Task { await phone.uploader.sync(from: store) }
        // Long enough for the second call to reach the uploader.
        try await Task.sleep(for: .milliseconds(200))
        await phone.transport.release()
        await first.value
        await second.value
        #expect(await phone.transport.requests.map(\.table) == tables)
    }

    @Test(.timeLimit(.minutes(1)))
    func theLimitStopsAnUploadWhereItIs() async throws {
        let store = try filledStore()
        let phone = try Phone([.status(201), .hang])
        let started = ContinuousClock.now
        await phone.uploader.sync(from: store, within: .seconds(1))
        #expect(ContinuousClock.now - started < .seconds(20))
        #expect(await phone.transport.takeRequests().map(\.table) == ["anchors", "habits"])
        #expect(phone.state.status == SyncStatus())

        // The first call may only join the stopped upload.
        await phone.uploader.sync(from: store)
        await phone.uploader.sync(from: store)
        #expect(await phone.transport.takeRequests().map(\.table) == Array(tables.dropFirst()))
        #expect(phone.state.status == SyncStatus(lastFinished: uploadTime, failure: nil))
    }

    @Test func anUploadWithinTheLimitFinishes() async throws {
        let phone = try Phone()
        await phone.uploader.sync(from: try filledStore(), within: SyncUploader.reminderLimit)
        #expect(await phone.transport.requests.map(\.table) == tables)
        #expect(phone.state.status.lastFinished == uploadTime)
        #expect(SyncUploader.reminderLimit == .seconds(10))
    }

    // MARK: After a change

    @Test func aChangeDuringAnUploadIsSentAfterIt() async throws {
        let store = try filledStore()
        let phone = try Phone(isHolding: true)
        let first = Task { await phone.uploader.sync(from: store) }
        await phone.transport.waitForFirstRequest()
        // The upload has taken its export already.
        let added = try store.createHabit(name: "Walk", now: date(20))
        let second = Task { await phone.uploader.syncAfterChange(from: store) }
        // Long enough for the second call to reach the uploader.
        try await Task.sleep(for: .milliseconds(200))
        #expect(await phone.transport.requests.map(\.table) == ["anchors"])
        await phone.transport.release()
        await first.value
        await second.value

        let requests = await phone.transport.requests
        #expect(requests.map(\.table) == tables + ["habits"])
        #expect(try requests.last?.ids == [added.id.uuidString])
        #expect(try requests.first { $0.table == "habits" }?.ids.contains(added.id.uuidString) == false)
    }

    @Test func aSyncAfterAChangeSendsNoRowWhenNothingChanged() async throws {
        let store = try filledStore()
        let phone = try Phone()
        _ = await phone.upload(store)
        await phone.uploader.syncAfterChange(from: store)
        await phone.uploader.syncAfterChange(from: store, within: SyncUploader.backgroundLimit)
        #expect(await phone.transport.requests.isEmpty)
        #expect(phone.state.status == SyncStatus(lastFinished: uploadTime, failure: nil))
        #expect(SyncUploader.backgroundLimit == .seconds(10))
    }

    @Test(.timeLimit(.minutes(1)))
    func theLimitStopsASyncAfterAChange() async throws {
        let store = try filledStore()
        let phone = try Phone([.status(201), .hang])
        let started = ContinuousClock.now
        await phone.uploader.syncAfterChange(from: store, within: .seconds(1))
        #expect(ContinuousClock.now - started < .seconds(20))
        #expect(await phone.transport.takeRequests().map(\.table) == ["anchors", "habits"])
        #expect(phone.state.status == SyncStatus())

        await phone.uploader.syncAfterChange(from: store)
        #expect(await phone.transport.takeRequests().map(\.table) == Array(tables.dropFirst()))
        #expect(phone.state.status == SyncStatus(lastFinished: uploadTime, failure: nil))
    }

    /// The limit covers the wait for the sync in flight, and the sync that
    /// waited is not started later.
    @Test(.timeLimit(.minutes(1)))
    func theLimitStopsTheSyncAChangeWaitsFor() async throws {
        let store = try filledStore()
        let phone = try Phone([.hang])
        let first = Task { await phone.uploader.sync(from: store) }
        await phone.transport.waitForFirstRequest()
        let started = ContinuousClock.now
        await phone.uploader.syncAfterChange(from: store, within: .seconds(1))
        await first.value
        #expect(ContinuousClock.now - started < .seconds(20))
        // Long enough for a sync to start.
        try await Task.sleep(for: .milliseconds(200))
        #expect(await phone.transport.requests.map(\.table) == ["anchors"])
        #expect(phone.state.status == SyncStatus())
    }

    @Test func aChangeSendsNothingWhenSignedOut() async throws {
        let store = try filledStore()
        let phone = try Phone(signedInAs: nil)
        await phone.uploader.syncAfterChange(from: store)
        await phone.uploader.syncAfterChange(from: store, within: SyncUploader.backgroundLimit)
        #expect(await phone.transport.requests.isEmpty)
        #expect(phone.state.status == SyncStatus())
    }

    // MARK: Skips

    /// Uploads phone one's changes, has phone two's server hold just those
    /// rows, and syncs phone two. Returns what each phone sent.
    private func passOn(
        from one: Phone, _ store: AnchorStore, to two: Phone, _ other: AnchorStore
    ) async throws -> (one: [URLRequest], two: [URLRequest]) {
        let sent = await one.upload(store)
        for request in sent {
            let rows = try request.rows.map { row in
                row.merging(["synced_at": "2026-12-24T13:14:00.268546+00:00"]) { $1 }
            }
            await two.transport.setStored(try JSONSerialization.data(withJSONObject: rows), in: request.table)
        }
        return (sent, await two.upload(other))
    }

    @Test func aSkipAndItsUnskipReachTheOtherPhone() async throws {
        let store = try filledStore()
        let other = try makeStore()
        let (one, two) = (try Phone(), try Phone())
        let habit = try #require(try store.habits().first)
        _ = try await passOn(from: one, store, to: two, other)
        #expect(try other.habits().map(\.id) == [habit.id])

        let skip = try #require(try store.skip(habitID: habit.id, at: date(20)))
        var sent = try await passOn(from: one, store, to: two, other)
        #expect(sent.one.map(\.table) == ["skips"])
        // What phone two took is not sent back.
        #expect(sent.two.isEmpty)
        let taken = try #require(try other.skips(on: "2026-12-20").first)
        #expect(taken.id == skip.id && taken.habitID == habit.id && taken.skippedAt == date(20))
        #expect(taken.ownerID == store.ownerID)

        try store.unskip(skip, now: date(20, hour: 13))
        sent = try await passOn(from: one, store, to: two, other)
        #expect(sent.one.map(\.table) == ["skips"])
        #expect(try sent.one.first?.rows.first?["deleted_at"] as? String == "2026-12-20T18:00:00.000Z")
        #expect(sent.two.isEmpty)
        #expect(try other.skips(on: "2026-12-20").isEmpty)
        #expect(try other.dataExport().skips?.map(\.id) == [skip.id])
    }

    @Test func aSkipFromBeforeTheFirstSyncIsSentAfterThePauses() async throws {
        let store = try filledStore()
        let habit = try #require(try store.habits().first)
        let skip = try #require(try store.skip(habitID: habit.id, at: date(4)))
        let phone = try Phone()
        let requests = await phone.upload(store)
        #expect(requests.map(\.table) == ["anchors", "habits", "completions", "day_overrides", "pauses", "skips", "settings"])
        #expect(try requests.first { $0.table == "skips" }?.ids == [skip.id.uuidString])
        #expect(await phone.upload(store).isEmpty)
    }

    @Test func withNoSkipsTableTheSyncFailsAndTheOtherRowsStillGo() async throws {
        let store = try filledStore()
        let habit = try #require(try store.habits().first)
        try store.skip(habitID: habit.id, at: date(4))
        let phone = try Phone()
        await phone.transport.setMissing("skips")
        let row = SyncAnchorRow(
            DataExport.AnchorRecord(
                id: UUID(), ownerID: UUID(), createdAt: date(1), updatedAt: date(1), deletedAt: nil,
                name: "With coffee", sortOrder: 1
            ),
            accountID: userID
        )
        let body = String(decoding: try SyncAnchorRow.requestBody(for: [row]), as: UTF8.self)
            .replacingOccurrences(of: "}]", with: #","synced_at":"2026-12-20T09:26:12.5+00:00"}]"#)
        await phone.transport.setStored(Data(body.utf8), in: "anchors")

        #expect(await phone.upload(store).map(\.table)
            == ["anchors", "habits", "completions", "day_overrides", "pauses", "skips"])
        #expect(phone.state.status == SyncStatus(lastFinished: nil, failure: "Server error 404"))
        #expect(try store.anchors().map(\.name) == ["Before shower"])
        #expect(phone.state.begin(for: userID).ledger.cursors == nil)

        // With the table there, only what is left goes.
        await phone.transport.setMissing(nil)
        #expect(await phone.upload(store).map(\.table) == ["skips", "settings"])
        #expect(try store.anchors().map(\.name) == ["Before shower", "With coffee"])
        #expect(phone.state.status == SyncStatus(lastFinished: uploadTime, failure: nil))
    }

    // MARK: The widget

    @Test func anAppliedDownloadLeavesItsCursorsForTheWidget() async throws {
        let store = try makeStore()
        let phone = try Phone()
        let row = SyncAnchorRow(
            DataExport.AnchorRecord(
                id: UUID(), ownerID: UUID(), createdAt: date(1), updatedAt: date(1), deletedAt: nil,
                name: "Before shower", sortOrder: 0
            ),
            accountID: userID
        )
        let syncedAt = "2026-12-20T09:26:12.5+00:00"
        var body = String(decoding: try SyncAnchorRow.requestBody(for: [row]), as: UTF8.self)
        body = body.replacingOccurrences(of: "}]", with: #","synced_at":"\#(syncedAt)"}]"#)
        await phone.transport.setStored(Data(body.utf8), in: "anchors")

        await phone.transport.setReadStatus(503)
        _ = await phone.upload(store)
        #expect(phone.state.status.failure == "Server error 503")
        #expect(phone.defaults.object(forKey: "widgetDownloadCursors") == nil)
        #expect(phone.defaults.object(forKey: "widgetDownloadNotBefore") == nil)

        await phone.transport.setReadStatus(200)
        _ = await phone.upload(store)
        #expect(try store.anchors().map(\.name) == ["Before shower"])
        let kept = phone.defaults.dictionary(forKey: "widgetDownloadCursors")
        #expect(kept?["userID"] as? String == userID.uuidString)
        #expect(kept?["cursors"] as? [String: String] == ["anchors": syncedAt])
        #expect(phone.defaults.object(forKey: "widgetDownloadNotBefore") as? Date == uploadTime.addingTimeInterval(300))
    }

    // MARK: Wording

    func line(_ last: Date?, failure: String? = nil, now: Date) -> String {
        SyncStatus(lastFinished: last, failure: failure)
            .line(now: now, calendar: calendar, locale: Locale(identifier: "en_US"))
    }

    @Test func theStatusLine() {
        #expect(line(nil, now: date(24)) == "Not synced yet")
        #expect(line(date(24, hour: 8, minute: 14), now: date(24, hour: 22)) == "Synced today at 8:14 AM")
        #expect(line(date(23, hour: 23, minute: 59), now: date(24, hour: 0, minute: 1)) == "Synced yesterday")
        #expect(line(date(20), now: date(24)) == "Synced Dec 20")
        #expect(line(date(24), failure: "No connection", now: date(24)) == "Sync failed")
        // The clock was moved back since the last upload.
        #expect(line(date(25, hour: 9), now: date(24)) == "Synced today at 9:00 AM")
    }

    @Test func theRowsValue() {
        func row(_ account: AccountStatus, _ last: Date? = nil, failure: String? = nil) -> String {
            SyncStatus.rowText(
                account: account, sync: SyncStatus(lastFinished: last, failure: failure), now: date(24), calendar: calendar
            )
        }
        let signedIn = AccountStatus.signedIn(email: "robert@example.com")
        #expect(row(.signedOut) == "Off")
        #expect(row(.signedOut, date(24), failure: "No connection") == "Off")
        #expect(row(.needsSignIn, date(24), failure: "Sign in again") == "Sign in again")
        #expect(row(signedIn) == "On · not synced yet")
        #expect(row(signedIn, date(24, hour: 1)) == "On · today")
        #expect(row(signedIn, date(23, hour: 23)) == "On · yesterday")
        #expect(row(signedIn, date(20)) == "On · 4 days ago")
        #expect(row(signedIn, date(24), failure: "No connection") == "On · sync failed")
    }

    @Test func theModelShowsTheSyncStatus() async throws {
        let phone = try Phone()
        let model = AccountModel(client: phone.client, syncState: phone.state, now: { uploadTime })
        await model.refresh()
        #expect(model.rowText == "On · not synced yet")
        let store = try filledStore()
        await model.syncNow {
            #expect(model.isSyncing)
            await phone.uploader.sync(from: store)
            return nil
        }
        #expect(!model.isSyncing)
        #expect(model.rowText == "On · today")
        await model.signOut()
        #expect(model.rowText == "Off")
        #expect(model.sync == SyncStatus())
    }
}
