//
//  WidgetDownloadTests.swift
//  AnchorTests
//
//  The widget's own download, with two in-memory stores as two phones of one
//  account, and when its timeline asks for the next reload.
//

import Foundation
import SwiftData
import Testing
@testable import Anchor

private let config = SupabaseConfig(url: "https://sync.test", publishableKey: "test-key")
private let userID = UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000001")!
private let otherUserID = UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000002")!
private let readOrder = ["completions", "skips", "habits", "anchors", "day_overrides", "pauses", "settings"]

private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()

/// A time on a day of December 2026, in UTC.
private func date(_ day: Int, hour: Int = 12, minute: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
}

/// The time on both phones and on the server, which only the test moves.
private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var time = date(24, hour: 8)

    func now() -> Date { lock.withLock { time } }
    func advance(minutes: Double) { lock.withLock { time += minutes * 60 } }
}

// MARK: Server

/// Stands in for the sync server. It keeps the newest `updated_at` of each
/// row, stamps `synced_at`, answers reads by their filter, and refuses a token
/// it does not take.
private actor AccountServer: AuthTransport {
    /// Each table's rows by key.
    private var tables: [String: [String: [String: Any]]] = [:]
    private let clock: TestClock
    private var requests: [URLRequest] = []
    private var validToken = "access-1"
    /// The status of every read when it is not 200.
    private var readStatus = 200
    /// The table whose reads get no answer until the caller is cancelled.
    private var hangsAt: String?
    /// Runs when this table is read.
    private var onRead: (table: String, action: @Sendable () -> Void)?

    init(_ clock: TestClock) {
        self.clock = clock
    }

    func setValidToken(_ token: String) { validToken = token }
    func setReadStatus(_ status: Int) { readStatus = status }
    func setHangs(at table: String?) { hangsAt = table }
    func onRead(of table: String, _ action: @escaping @Sendable () -> Void) { onRead = (table, action) }

    /// Gives every row of a table this value in one column.
    func spoil(_ column: String, of table: String, with value: String) {
        for key in (tables[table] ?? [:]).keys { tables[table]?[key]?[column] = value }
    }

    func values(_ column: String, of table: String) -> [String: String] {
        (tables[table] ?? [:]).mapValues { "\($0[column] ?? "")" }
    }

    /// The requests since the last call.
    func takeRequests() -> [URLRequest] {
        defer { requests = [] }
        return requests
    }

    func send(_ request: URLRequest) async throws -> (body: Data, status: Int) {
        requests.append(request)
        let table = request.url?.lastPathComponent ?? ""
        if table == "token" {
            validToken = "access-2"
            return (Data(#"{"access_token":"access-2","expires_in":3600,"refresh_token":"refresh-2"}"#.utf8), 200)
        }
        guard request.value(forHTTPHeaderField: "Authorization") == "Bearer \(validToken)",
              request.value(forHTTPHeaderField: "apikey") == config.publishableKey
        else { return (Data(), 401) }
        guard request.httpMethod == "GET" else {
            save(request.httpBody ?? Data(), in: table)
            return (Data(), 201)
        }
        if table == hangsAt {
            try await Task.sleep(for: .seconds(60))
            throw URLError(.timedOut)
        }
        if table == onRead?.table { onRead?.action() }
        guard readStatus == 200 else { return (Data("{}".utf8), readStatus) }
        return (try read(table, request), 200)
    }

    private func save(_ body: Data, in table: String) {
        let objects = (try? JSONSerialization.jsonObject(with: body)) as? [[String: Any]] ?? []
        for var row in objects {
            guard let key = (row["id"] ?? row["owner_id"]) as? String else { continue }
            if let held = tables[table]?[key], time(held, "updated_at") > time(row, "updated_at") { continue }
            row["synced_at"] = ISO8601DateFormatter().string(from: clock.now())
                .replacingOccurrences(of: "Z", with: ".268546+00:00")
            tables[table, default: [:]][key] = row
        }
    }

    private func read(_ table: String, _ request: URLRequest) throws -> Data {
        var rows = Array((tables[table] ?? [:]).values)
        if let filter = request.syncedAtFilter {
            let start = try #require(SyncDownload.date(from: String(filter.dropFirst("gte.".count))))
            rows = rows.filter { time($0, "synced_at") >= start }
        }
        rows.sort { time($0, "synced_at") > time($1, "synced_at") }
        return try JSONSerialization.data(withJSONObject: rows)
    }

    private func time(_ row: [String: Any], _ column: String) -> Date {
        (row[column] as? String).flatMap { SyncDownload.date(from: $0) } ?? .distantPast
    }
}

private extension URLRequest {
    /// The table, or the last part of an auth path.
    var table: String { url?.lastPathComponent ?? "" }

    var syncedAtFilter: String? {
        url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems?
            .first { $0.name == "synced_at" }?.value
    }
}

// MARK: Phone

/// One phone of the account: its store, its app's sync, and its widget.
@MainActor
private final class Phone {
    let store: AnchorStore
    let state: SyncState
    let app: SyncUploader
    let download: WidgetDownload
    let upload: WidgetUpload
    let sessions: InMemorySessionStore
    let defaults: UserDefaults
    let ledgerFile: URL
    private let server: AccountServer
    private let suiteName: String

    init(
        _ server: AccountServer,
        _ clock: TestClock,
        container: ModelContainer? = nil,
        isSignedIn: Bool = true,
        config: SupabaseConfig = config,
        limit: Duration = .seconds(5)
    ) throws {
        suiteName = "WidgetDownloadTests-\(UUID().uuidString)"
        ledgerFile = FileManager.default.temporaryDirectory.appending(path: "\(suiteName).json")
        defaults = try #require(UserDefaults(suiteName: suiteName))
        store = AnchorStore(
            container: try container ?? AnchorPersistence.makeContainer(inMemory: true),
            ownerID: UUID(), calendar: calendar, dayStartMinutes: 0
        )
        self.server = server
        sessions = InMemorySessionStore(isSignedIn ? Self.account(userID) : nil)
        let widgetClient = AuthClient(
            config: config, transport: server, store: sessions, endsSessions: false, now: { date(24) }
        )
        download = WidgetDownload(
            client: widgetClient, config: config, transport: server, defaults: defaults, limit: limit,
            now: { clock.now() }
        )
        upload = WidgetUpload(client: widgetClient, config: config, transport: server, defaults: defaults)
        state = SyncState(ledgerFile: ledgerFile, defaults: defaults)
        app = SyncUploader(
            client: AuthClient(config: config, transport: server, store: sessions, now: { date(24) }),
            config: config, transport: server, state: state, settings: defaults,
            didApply: { _ in }, now: { clock.now() }
        )
    }

    deinit {
        try? FileManager.default.removeItem(at: ledgerFile)
        defaults.removePersistentDomain(forName: suiteName)
    }

    nonisolated static func account(_ user: UUID) -> StoredAccount {
        StoredAccount(session: AuthSession(
            accessToken: "access-1", refreshToken: "refresh-1", expiresAt: date(31), userID: user,
            email: "robert@example.com"
        ))
    }

    var notBefore: Date? { defaults.object(forKey: "widgetDownloadNotBefore") as? Date }
    var storedCursors: [String: Any]? { defaults.dictionary(forKey: "widgetDownloadCursors") }
    var cursors: [String: String]? { storedCursors?["cursors"] as? [String: String] }

    /// Everything in the store.
    func export() throws -> DataExport { try store.syncExport(at: date(5), settings: defaults) }

    /// Runs the widget's download, checks that it leaves nothing unsaved, and
    /// returns what it said and the requests it made.
    func run() async -> (changed: Bool, requests: [URLRequest]) {
        _ = await server.takeRequests()
        let changed = await download.run(in: store)
        #expect(!store.context.hasChanges)
        return (changed, await server.takeRequests())
    }
}

// MARK: Tests

@MainActor
struct WidgetDownloadTests {
    fileprivate let clock: TestClock
    fileprivate let server: AccountServer
    fileprivate let one: Phone
    fileprivate let two: Phone

    init() throws {
        clock = TestClock()
        server = AccountServer(clock)
        one = try Phone(server, clock)
        two = try Phone(server, clock)
    }

    /// Fills phone one's store, and has its app upload it.
    func fillAccount() async throws {
        let shower = try one.store.createAnchor(name: "Before shower", sortOrder: 0, now: date(1))
        try one.store.createHabit(name: "Stretch", anchor: shower, now: date(1))
        try one.store.createHabit(name: "Read", now: date(1, hour: 13))
        await one.app.sync(from: one.store)
    }

    /// Six minutes later, uploads what changed on phone one and runs phone
    /// two's widget.
    func passOn() async -> Bool {
        clock.advance(minutes: 6)
        await one.app.sync(from: one.store)
        return await two.run().changed
    }

    fileprivate func checkOff(_ phone: Phone, at time: Date) throws -> UUID {
        let habit = try #require(try phone.store.habits().first)
        return try phone.store.recordCompletion(of: habit, slot: .primary, at: time, now: time).id
    }

    // MARK: What is taken

    @Test func aCheckOffOnOnePhoneReachesTheOthersWidget() async throws {
        try await fillAccount()
        let done = try checkOff(one, at: date(24, hour: 7))
        await one.app.sync(from: one.store)

        let first = await two.run()
        #expect(first.changed)
        #expect(first.requests.map(\.table) == readOrder)
        #expect(first.requests.allSatisfy { $0.httpMethod == "GET" && $0.syncedAtFilter == nil })
        #expect(try two.store.completions(on: "2026-12-24").map(\.id) == [done])
        #expect(try two.store.habits().map(\.name) == ["Stretch", "Read"])
        #expect(try two.store.habits().first?.anchor?.name == "Before shower")

        let before = try two.export()
        clock.advance(minutes: 6)
        let second = await two.run()
        #expect(!second.changed)
        #expect(try two.export() == before)
        // Everything was uploaded at 8:00:00.268546. Three tables are empty.
        let filter = "gte.2026-12-24T07:59:00.269Z"
        #expect(second.requests.map(\.syncedAtFilter) == [filter, nil, filter, filter, nil, nil, filter])
    }

    @Test func anUndoARenameAndAPauseArrive() async throws {
        try await fillAccount()
        let habit = try #require(try one.store.habits().first)
        let done = try one.store.recordCompletion(of: habit, slot: .primary, at: date(24, hour: 7), now: date(24, hour: 7))
        #expect(await passOn())
        #expect(try two.store.completions(on: "2026-12-24").count == 1)

        try one.store.undo(done, now: date(24, hour: 8))
        #expect(await passOn())
        #expect(try two.store.completions(on: "2026-12-24").isEmpty)

        habit.name = "Stretch more"
        habit.updatedAt = date(24, hour: 8, minute: 10)
        try one.store.context.save()
        #expect(await passOn())
        #expect(try two.store.habits().map(\.name) == ["Stretch more", "Read"])

        try one.store.setPause(firstDay: "2026-12-24", lastDay: "2026-12-26", coversAllHabits: true, now: date(24, hour: 8))
        #expect(await passOn())
        #expect(try two.store.pauses().map(\.lastDay) == ["2026-12-26"])
    }

    @Test func aSkipAndItsUnskipArrive() async throws {
        try await fillAccount()
        #expect(await passOn())
        let habit = try #require(try one.store.habits().first)
        let skip = try #require(try one.store.skip(habitID: habit.id, at: date(24, hour: 7)))
        #expect(await passOn())
        #expect(try two.store.skips(on: "2026-12-24").map(\.id) == [skip.id])
        #expect(two.cursors?["skips"] != nil)

        try one.store.unskip(skip, now: date(24, hour: 8))
        #expect(await passOn())
        #expect(try two.store.skips(on: "2026-12-24").isEmpty)
    }

    @Test func oneHabitCheckedOffOnBothPhonesLeavesOneCheckOff() async throws {
        try await fillAccount()
        #expect(await passOn())
        let late = try checkOff(one, at: date(24, hour: 7, minute: 30))
        let early = try checkOff(two, at: date(24, hour: 7))
        clock.advance(minutes: 6)
        await one.app.sync(from: one.store)

        let start = clock.now()
        #expect(await two.run().changed)
        #expect(try two.store.completions(on: "2026-12-24").map(\.id) == [early])
        let retired = try two.export().completions.first { $0.id == late }
        #expect(retired?.deletedAt == start)

        // What the timeline sends next tells the account.
        await two.upload.send(from: two.store, changedSince: start)
        let sent = await server.takeRequests()
        #expect(sent.map(\.table) == ["completions"])
        #expect(await server.values("deleted_at", of: "completions")[late.uuidString] == "2026-12-24T08:12:00.000Z")
    }

    @Test func theAccountsWorkDaysAndDayStartAreNotTaken() async throws {
        WorkDays.save([1, 7], defaults: one.defaults)
        DayClock.saveDayStart(240, defaults: one.defaults)
        try await fillAccount()
        #expect(await two.run().changed)
        #expect(two.defaults.object(forKey: "workDays") == nil)
        #expect(two.defaults.object(forKey: "dayStartMinutes") == nil)

        // With nothing but settings on the account, no record changed.
        let empty = try Phone(server, clock)
        await server.spoil("owner_id", of: "habits", with: otherUserID.uuidString)
        await server.spoil("owner_id", of: "anchors", with: otherUserID.uuidString)
        #expect(await !empty.run().changed)

        // The app still takes them.
        await two.app.sync(from: two.store)
        #expect(WorkDays.current(defaults: two.defaults) == [1, 7])
        #expect(DayClock.storedDayStart(defaults: two.defaults) == 240)
    }

    @Test func cursorsOfAnotherUserAreIgnored() async throws {
        try await fillAccount()
        let cursors = Dictionary(uniqueKeysWithValues: readOrder.map { ($0, "2026-12-30T00:00:00+00:00") })
        WidgetDownload.continueFrom(cursors, of: otherUserID, at: date(23), in: two.defaults)
        let first = await two.run()
        #expect(first.changed)
        #expect(first.requests.allSatisfy { $0.syncedAtFilter == nil })
        #expect(two.storedCursors?["userID"] as? String == userID.uuidString)
        #expect(two.cursors?["habits"] == "2026-12-24T08:00:00.268546+00:00")
        #expect(two.cursors?["completions"] == nil)
    }

    @Test func theWidgetGoesOnFromWhatTheAppRead() async throws {
        try await fillAccount()
        await two.app.sync(from: two.store)
        clock.advance(minutes: 4)
        #expect(await two.run().requests.isEmpty)
        clock.advance(minutes: 2)
        let run = await two.run()
        #expect(!run.changed)
        #expect(run.requests.filter { $0.syncedAtFilter == nil }.map(\.table)
            == ["completions", "skips", "day_overrides", "pauses"])
    }

    // MARK: When it reads

    @Test func beforeTheTimeItMakesNoRequest() async throws {
        try await fillAccount()
        two.defaults.set(clock.now().addingTimeInterval(1), forKey: "widgetDownloadNotBefore")
        #expect(two.download.isHeldOff)
        let early = await two.run()
        #expect(!early.changed && early.requests.isEmpty)
        #expect(two.cursors == nil)

        clock.advance(minutes: 1.0 / 60)
        #expect(!two.download.isHeldOff)
        #expect(await two.run().changed)
    }

    @Test func aRunHoldsOffTheNextForFiveMinutesAlsoWhenItFails() async throws {
        try await fillAccount()
        await server.setReadStatus(503)
        let failed = await two.run()
        #expect(!failed.changed)
        #expect(failed.requests.map(\.table) == ["completions"])
        #expect(two.notBefore == date(24, hour: 8, minute: 5))
        #expect(two.cursors == nil)

        await server.setReadStatus(200)
        #expect(await two.run().requests.isEmpty)
        clock.advance(minutes: 5)
        #expect(await two.run().changed)
        #expect(two.notBefore == date(24, hour: 8, minute: 10))
    }

    @Test func facesThatReloadTogetherReadOnce() async throws {
        try await fillAccount()
        _ = await server.takeRequests()
        async let first = two.download.run(in: two.store)
        async let second = two.download.run(in: two.store)
        let changed = await [first, second]
        #expect(changed.filter { $0 }.count == 1)
        #expect(await server.takeRequests().map(\.table) == readOrder)
    }

    @Test func aTapHoldsOffForThirtySecondsAndNeverBack() {
        two.download.holdOffForTap()
        #expect(two.notBefore == clock.now().addingTimeInterval(30))
        clock.advance(minutes: 0.25)
        two.download.holdOffForTap()
        #expect(two.notBefore == clock.now().addingTimeInterval(30))

        let later = clock.now().addingTimeInterval(200)
        two.defaults.set(later, forKey: "widgetDownloadNotBefore")
        two.download.holdOffForTap()
        #expect(two.notBefore == later)
    }

    @Test func signedOutOrWithNoServerItMakesNoRequest() async throws {
        let phones = [
            try Phone(server, clock, isSignedIn: false),
            try Phone(server, clock, config: SupabaseConfig(url: "", publishableKey: "test-key")),
            try Phone(server, clock, config: SupabaseConfig(url: "https://sync.test", publishableKey: "")),
        ]
        for phone in phones {
            let run = await phone.run()
            #expect(!run.changed && run.requests.isEmpty)
            #expect(phone.notBefore == nil && phone.cursors == nil)
            #expect(await !phone.download.isSignedIn())
        }
        #expect(await two.download.isSignedIn())
    }

    @Test func aRefusedTokenIsRenewedOnce() async throws {
        try await fillAccount()
        await server.setValidToken("access-2")
        let run = await two.run()
        #expect(run.changed)
        #expect(run.requests.map(\.table) == ["completions", "token"] + readOrder)
        #expect(two.sessions.load()?.session?.accessToken == "access-2")

        // Refused with the new token too, it is given up.
        await server.setReadStatus(401)
        clock.advance(minutes: 6)
        let refused = await two.run()
        #expect(!refused.changed)
        #expect(refused.requests.map(\.table) == ["completions", "token", "completions"])
        #expect(two.sessions.load()?.session != nil)
    }

    // MARK: Nothing half-done

    @Test func aRowThatDoesNotDecodeAppliesNothing() async throws {
        try await fillAccount()
        await server.spoil("updated_at", of: "anchors", with: "yesterday")
        let before = try two.export()
        let run = await two.run()
        #expect(!run.changed)
        #expect(run.requests.map(\.table) == ["completions", "skips", "habits", "anchors"])
        #expect(try two.export() == before)
        #expect(two.cursors == nil)
    }

    @Test func anApplyThatThrowsRollsBackAndMovesNoCursor() async throws {
        try await fillAccount()
        let url = FileManager.default.temporaryDirectory.appending(path: "WidgetDownloadTests-\(UUID().uuidString).store")
        defer { for end in ["", "-shm", "-wal"] { try? FileManager.default.removeItem(atPath: url.path + end) } }
        try AnchorStore(container: try AnchorPersistence.makeContainer(storeURL: url), ownerID: UUID(), dayStartMinutes: 0)
            .createHabit(name: "Mine", now: date(20))
        let readOnly = try ModelContainer(
            for: AnchorPersistence.schema,
            configurations: [ModelConfiguration("Anchor", schema: AnchorPersistence.schema, url: url, allowsSave: false)]
        )
        let phone = try Phone(server, clock, container: readOnly)
        let before = try phone.export()
        let run = await phone.run()
        #expect(!run.changed)
        #expect(run.requests.map(\.table) == readOrder)
        #expect(try phone.export() == before)
        #expect(phone.cursors == nil)
    }

    @Test(.timeLimit(.minutes(1)))
    func theLimitStopsAReadThatHangs() async throws {
        try await fillAccount()
        let phone = try Phone(server, clock, limit: .milliseconds(500))
        // Every table but the last is read.
        await server.setHangs(at: "settings")
        let started = ContinuousClock.now
        #expect(await !phone.run().changed)
        #expect(ContinuousClock.now - started < .seconds(30))
        // Long enough for an apply that was not stopped.
        try await Task.sleep(for: .milliseconds(200))
        #expect(try phone.export().habits.isEmpty)
        #expect(phone.cursors == nil)
        #expect(phone.notBefore == date(24, hour: 8, minute: 5))
    }

    @Test(arguments: [nil, otherUserID])
    func anAccountLeftDuringTheReadIsNotApplied(next: UUID?) async throws {
        try await fillAccount()
        let sessions = two.sessions
        await server.onRead(of: "settings") {
            if let next { sessions.save(Phone.account(next)) } else { sessions.delete() }
        }
        let run = await two.run()
        #expect(!run.changed)
        #expect(run.requests.map(\.table) == readOrder)
        #expect(try two.export().habits.isEmpty)
        #expect(two.cursors == nil)
    }

    // MARK: The app's sync

    @Test func theLedgerAndTheSyncStatusAreLeftAlone() async throws {
        try await fillAccount()
        #expect(await two.run().changed)
        #expect(!FileManager.default.fileExists(atPath: two.ledgerFile.path))
        #expect(two.state.status == SyncStatus())

        await two.app.sync(from: two.store)
        let ledger = try Data(contentsOf: two.ledgerFile)
        let status = two.state.status
        _ = try checkOff(one, at: date(24, hour: 7))
        #expect(await passOn())
        #expect(try Data(contentsOf: two.ledgerFile) == ledger)
        #expect(two.state.status == status)

        // The app reads the same rows, finds them held and sends none back.
        let before = try two.export()
        _ = await server.takeRequests()
        await two.app.sync(from: two.store)
        #expect(await server.takeRequests().allSatisfy { $0.httpMethod == "GET" })
        #expect(try two.export() == before)
    }

    // MARK: The next reload

    @Test func signedInItReloadsAfterTwentyMinutesAndCarriesTheDayEnd() {
        let reload = WidgetReload(after: date(24, hour: 8), dayEnd: date(25, hour: 0), isSignedIn: true)
        #expect(reload.date == date(24, hour: 8, minute: 20))
        #expect(reload.nextDayEntryDate == date(25, hour: 0))
    }

    @Test(arguments: [40, 59])
    func signedInItReloadsAtANearerDayEnd(minute: Int) {
        let reload = WidgetReload(after: date(24, hour: 23, minute: minute), dayEnd: date(25, hour: 0), isSignedIn: true)
        #expect(reload.date == date(25, hour: 0))
        #expect(reload.nextDayEntryDate == date(25, hour: 0))
    }

    @Test func signedOutItReloadsAtTheDayEnd() {
        let reload = WidgetReload(after: date(24, hour: 8), dayEnd: date(25, hour: 0), isSignedIn: false)
        #expect(reload.date == date(25, hour: 0))
        #expect(reload.nextDayEntryDate == date(25, hour: 0))
    }

    @Test(arguments: [true, false])
    func aDayEndThatIsNotAheadReloadsInAnHour(isSignedIn: Bool) {
        for dayEnd in [date(24, hour: 8), date(24, hour: 7)] {
            let reload = WidgetReload(after: date(24, hour: 8), dayEnd: dayEnd, isSignedIn: isSignedIn)
            #expect(reload.date == date(24, hour: 9))
            #expect(reload.nextDayEntryDate == nil)
        }
    }

    /// What the timeline's second entry shows.
    @Test func theStatusAtTheDayEndIsTheNewDays() throws {
        try one.store.createHabit(name: "Stretch", now: date(20))
        _ = try checkOff(one, at: date(24, hour: 9))
        #expect(try one.store.todayStatus(at: date(24, hour: 23), workDays: []).doneCount == 1)
        let dayEnd = one.store.dayClock.endOfDay(for: date(24, hour: 23))
        let status = try one.store.todayStatus(at: dayEnd, workDays: [])
        #expect(status.habits.count == 1 && status.doneCount == 0)
        #expect(status.habits.first?.streak == 1)
        #expect(status.undoName == nil)
    }
}
