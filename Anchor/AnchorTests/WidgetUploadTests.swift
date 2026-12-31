//
//  WidgetUploadTests.swift
//  AnchorTests
//

import Foundation
import SwiftData
import Testing
@testable import Anchor

/// Answers requests from a list instead of the network, and records them.
/// Past the list's end it accepts everything. The reads of the app's download
/// find an empty account and are not recorded.
private actor StubTransport: AuthTransport {
    enum Answer {
        case status(Int, String = "")
        case failure(URLError.Code)
        /// No answer until the caller is cancelled.
        case hang
    }

    private var answers: [Answer]
    private var requests: [URLRequest] = []

    init(_ answers: [Answer]) {
        self.answers = answers
    }

    func send(_ request: URLRequest) async throws -> (body: Data, status: Int) {
        if request.httpMethod == "GET" { return (Data("[]".utf8), 200) }
        requests.append(request)
        switch answers.isEmpty ? .status(201) : answers.removeFirst() {
        case let .status(status, body): return (Data(body.utf8), status)
        case let .failure(code): throw URLError(code)
        case .hang:
            try await Task.sleep(for: .seconds(60))
            throw URLError(.timedOut)
        }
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

private let clientTime = date(24)

/// One phone's widget, and its app's sync on the same session.
private final class Phone {
    let transport: StubTransport
    let sessions: InMemorySessionStore
    let widget: WidgetUpload
    let state: SyncState
    let app: SyncUploader
    let ledgerFile: URL
    let defaults: UserDefaults
    private let suiteName: String

    /// The time from which changes are still to be sent.
    var since: Date? { defaults.object(forKey: "widgetUploadSince") as? Date }

    init(
        _ answers: [StubTransport.Answer] = [],
        isSignedIn: Bool = true,
        config: SupabaseConfig = config,
        limit: Duration = .seconds(5)
    ) throws {
        suiteName = "WidgetUploadTests-\(UUID().uuidString)"
        ledgerFile = FileManager.default.temporaryDirectory.appending(path: "\(suiteName).json")
        defaults = try #require(UserDefaults(suiteName: suiteName))
        transport = StubTransport(answers)
        sessions = InMemorySessionStore(isSignedIn ? StoredAccount(session: AuthSession(
            accessToken: "access-1", refreshToken: "refresh-1", expiresAt: clientTime.addingTimeInterval(3600),
            userID: userID, email: "robert@example.com"
        )) : nil)
        widget = WidgetUpload(
            client: AuthClient(
                config: config, transport: transport, store: sessions, endsSessions: false, now: { clientTime }
            ),
            config: config, transport: transport, defaults: defaults, limit: limit
        )
        state = SyncState(ledgerFile: ledgerFile, defaults: defaults)
        app = SyncUploader(
            client: AuthClient(config: config, transport: transport, store: sessions, now: { clientTime }),
            config: config, transport: transport, state: state, settings: defaults,
            didApply: { _ in }, now: { clientTime }
        )
    }

    deinit {
        try? FileManager.default.removeItem(at: ledgerFile)
        defaults.removePersistentDomain(forName: suiteName)
    }

    /// Sends as a tap's intent does, and returns the requests made.
    func send(_ store: AnchorStore, since start: Date) async -> [URLRequest] {
        await widget.send(from: store, changedSince: start)
        return await transport.takeRequests()
    }

    func sync(_ store: AnchorStore) async -> [URLRequest] {
        await app.sync(from: store)
        return await transport.takeRequests()
    }
}

@MainActor
struct WidgetUploadTests {
    /// The moment before the tap in these tests.
    let tap = date(20, hour: 9)

    /// A store with records in every table but `skips`, all from before the tap.
    func filledStore() throws -> AnchorStore {
        let store = AnchorStore(
            container: try AnchorPersistence.makeContainer(inMemory: true),
            ownerID: UUID(), calendar: calendar, dayStartMinutes: 0
        )
        let shower = try store.createAnchor(name: "Before shower", sortOrder: 0, now: date(1, hour: 8))
        let stretch = try store.createHabit(name: "Stretch", anchor: shower, now: date(1, hour: 10))
        try store.createHabit(name: "Read", now: date(1, hour: 11))
        try store.recordCompletion(of: stretch, slot: .primary, at: date(2), now: date(2))
        try store.setDayType(.free, for: "2026-12-05", now: date(3))
        try store.setPause(firstDay: "2026-12-18", lastDay: "2026-12-22", coversAllHabits: true, now: date(18))
        return store
    }

    func habitIDs(_ store: AnchorStore) throws -> [UUID] { try store.habits().map(\.id) }

    // MARK: What is sent

    @Test func aCheckOffIsSentAsTheAppSendsIt() async throws {
        let store = try filledStore()
        let phone = try Phone()
        _ = await phone.sync(store)

        let completion = try #require(try store.checkOff(habitID: try habitIDs(store)[0], at: tap, workDays: []))
        let sent = await phone.send(store, since: tap)
        try #require(sent.count == 1)
        #expect(sent[0].table == "completions")
        #expect(try sent[0].ids == [completion.id.uuidString])
        #expect(phone.since == nil)

        let fromApp = await phone.sync(store)
        try #require(fromApp.count == 1)
        #expect(sent[0].httpMethod == fromApp[0].httpMethod)
        #expect(sent[0].url == fromApp[0].url)
        #expect(sent[0].allHTTPHeaderFields == fromApp[0].allHTTPHeaderFields)
        #expect(sent[0].httpBody == fromApp[0].httpBody)
    }

    @Test func anUndoSendsTheDeletedRow() async throws {
        let store = try filledStore()
        let completion = try #require(
            try store.checkOff(habitID: try habitIDs(store)[0], at: date(20, hour: 8), workDays: [])
        )
        try store.undoMostRecent(on: "2026-12-20", now: tap)
        let sent = await (try Phone()).send(store, since: tap)
        #expect(sent.map(\.table) == ["completions"])
        #expect(try sent.first?.ids == [completion.id.uuidString])
        #expect(try sent.first?.rows.first?["deleted_at"] as? String == "2026-12-20T14:00:00.000Z")
    }

    @Test func aDayTypeAndAnEndedPauseEachSendTheirRow() async throws {
        let store = try filledStore()
        let phone = try Phone()
        let dayOverride = try store.setDayType(.free, for: "2026-12-20", now: tap)
        var sent = await phone.send(store, since: tap)
        #expect(sent.map(\.table) == ["day_overrides"])
        #expect(try sent.first?.ids == [dayOverride.id.uuidString])

        try store.endPause(now: date(20, hour: 10))
        sent = await phone.send(store, since: date(20, hour: 10))
        #expect(sent.map(\.table) == ["pauses"])
        #expect(try sent.first?.rows.count == 1)
        #expect(try sent.first?.rows.first?["last_day"] as? String == "2026-12-19")
    }

    @Test func aSkipAndItsUnskipAreSentAsTheAppSendsThem() async throws {
        let store = try filledStore()
        let phone = try Phone()
        _ = await phone.sync(store)

        let skip = try #require(try store.skip(habitID: try habitIDs(store)[0], at: tap))
        var sent = await phone.send(store, since: tap)
        #expect(sent.map(\.table) == ["skips"])
        #expect(try sent.first?.ids == [skip.id.uuidString])
        #expect(phone.since == nil)
        let fromApp = await phone.sync(store)
        #expect(fromApp.map(\.url) == sent.map(\.url))
        #expect(fromApp.map(\.httpBody) == sent.map(\.httpBody))

        let later = date(20, hour: 10)
        try store.unskip(skip, now: later)
        sent = await phone.send(store, since: later)
        #expect(sent.map(\.table) == ["skips"])
        #expect(try sent.first?.rows.first?["deleted_at"] as? String == "2026-12-20T15:00:00.000Z")
    }

    @Test func aTapThatChangedNothingMakesNoRequest() async throws {
        let phone = try Phone()
        #expect(await phone.send(try filledStore(), since: tap).isEmpty)
        #expect(phone.since == nil)
    }

    @Test func manyRecordsGoInTableOrderFiveHundredAtATime() async throws {
        let store = try filledStore()
        let habit = try #require(try store.habits().first)
        for _ in 0..<500 {
            store.context.insert(Completion(
                habit: habit, completedAt: tap, day: "2026-12-20", slot: .primary, ownerID: store.ownerID, now: tap
            ))
        }
        try store.context.save()
        let sent = await (try Phone()).send(store, since: date(1, hour: 0))
        #expect(sent.map(\.table) == ["anchors", "habits", "completions", "completions", "day_overrides", "pauses"])
        #expect(try sent.map { try $0.rows.count } == [1, 2, 500, 1, 1, 1])
    }

    // MARK: Failures

    @Test(arguments: [URLError.Code.notConnectedToInternet, .timedOut])
    func afterAFailedConnectionTheNextTapSendsBoth(code: URLError.Code) async throws {
        let store = try filledStore()
        let habits = try habitIDs(store)
        let phone = try Phone([.failure(code)])
        let first = try #require(try store.checkOff(habitID: habits[0], at: tap, workDays: []))
        #expect(await phone.send(store, since: tap).count == 1)
        #expect(phone.since == tap)

        let later = date(20, hour: 11)
        let second = try #require(try store.checkOff(habitID: habits[1], at: later, workDays: []))
        let sent = await phone.send(store, since: later)
        #expect(sent.map(\.table) == ["completions"])
        #expect(try sent.first?.ids == [first.id.uuidString, second.id.uuidString])
        #expect(phone.since == nil)
    }

    @Test func aServerErrorKeepsTheTimeAndARefusalDoesNot() async throws {
        let store = try filledStore()
        try store.checkOff(habitID: try habitIDs(store)[0], at: tap, workDays: [])
        let phone = try Phone([.status(503), .status(409)])
        #expect(await phone.send(store, since: tap).count == 1)
        #expect(phone.since == tap)
        #expect(await phone.send(store, since: date(20, hour: 11)).count == 1)
        #expect(phone.since == nil)
    }

    @Test func aRefusedTokenIsRenewedAndTriedOnceMore() async throws {
        let store = try filledStore()
        try store.checkOff(habitID: try habitIDs(store)[0], at: tap, workDays: [])
        let phone = try Phone([.status(401), .status(200, refreshAnswer), .status(201)])
        let sent = await phone.send(store, since: tap)
        #expect(sent.map(\.table) == ["completions", "token", "completions"])
        try #require(sent.count == 3)
        #expect(sent[0].value(forHTTPHeaderField: "Authorization") == "Bearer access-1")
        #expect(sent[2].value(forHTTPHeaderField: "Authorization") == "Bearer access-2")
        #expect(sent[2].httpBody == sent[0].httpBody)
        #expect(phone.since == nil)
        #expect(phone.sessions.load()?.session?.refreshToken == "refresh-2")

        // Refused with the new token too, it is given up.
        let refused = try Phone([.status(401), .status(200, refreshAnswer), .status(401)])
        #expect(await refused.send(store, since: tap).count == 3)
        #expect(refused.since == nil)
    }

    @Test func aRefusedRenewalGivesUpAndLeavesTheSession() async throws {
        let store = try filledStore()
        try store.checkOff(habitID: try habitIDs(store)[0], at: tap, workDays: [])
        let phone = try Phone([.status(401), .status(400)])
        let kept = phone.sessions.load()
        #expect(await phone.send(store, since: tap).map(\.table) == ["completions", "token"])
        #expect(phone.since == nil)
        #expect(phone.sessions.load() == kept)
    }

    @Test func nothingIsSentWhenSignedOutOrWithNoServer() async throws {
        let store = try filledStore()
        try store.checkOff(habitID: try habitIDs(store)[0], at: tap, workDays: [])
        let phones = [
            try Phone(isSignedIn: false),
            try Phone(config: SupabaseConfig(url: "", publishableKey: "test-key")),
            try Phone(config: SupabaseConfig(url: "https://sync.test", publishableKey: "")),
        ]
        for phone in phones {
            phone.defaults.set(date(19), forKey: "widgetUploadSince")
            #expect(await phone.send(store, since: tap).isEmpty)
            #expect(phone.since == nil)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func theLimitStopsARequestThatHangs() async throws {
        let store = try filledStore()
        try store.checkOff(habitID: try habitIDs(store)[0], at: tap, workDays: [])
        let phone = try Phone([.hang], limit: .milliseconds(300))
        let started = ContinuousClock.now
        #expect(await phone.send(store, since: tap).count == 1)
        #expect(ContinuousClock.now - started < .seconds(30))
        #expect(phone.since == tap)
    }

    // MARK: The app's sync

    @Test func theLedgerAndTheSyncStatusAreLeftAlone() async throws {
        let store = try filledStore()
        let fresh = try Phone()
        _ = await fresh.send(store, since: date(1, hour: 0))
        #expect(!FileManager.default.fileExists(atPath: fresh.ledgerFile.path))
        #expect(fresh.state.status == SyncStatus())

        // The last answer goes to the widget's request.
        let phone = try Phone(Array(repeating: .status(201), count: 6) + [.status(500)])
        #expect(await phone.sync(store).count == 6)
        let ledger = try Data(contentsOf: phone.ledgerFile)
        let status = phone.state.status
        try store.checkOff(habitID: try habitIDs(store)[0], at: tap, workDays: [])
        #expect(await phone.send(store, since: tap).count == 1)
        #expect(try Data(contentsOf: phone.ledgerFile) == ledger)
        #expect(phone.state.status == status)
    }
}
