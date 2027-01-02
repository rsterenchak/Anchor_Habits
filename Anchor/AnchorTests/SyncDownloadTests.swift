//
//  SyncDownloadTests.swift
//  AnchorTests
//

import Foundation
import SwiftData
import Testing
@testable import Anchor

private let config = SupabaseConfig(url: "https://sync.test", publishableKey: "test-key")
private let userID = UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000001")!
private let otherUserID = UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000002")!
private let readTables = ["completions", "skips", "habits", "anchors", "day_overrides", "pauses", "settings"]

private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()

/// A time on a day of December 2026, in UTC.
private func date(_ day: Int, hour: Int = 12) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
}

private func id(_ number: Int) -> UUID {
    UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", number))!
}

/// When every sync of these tests runs.
private let syncTime = date(24, hour: 8)

// MARK: Server

/// The rows of an upload as the server writes them back: ids in lowercase, a
/// time without trailing zeros in its fraction and with an offset, and a
/// `synced_at` of its own.
private func serverRows<Row: SyncRow>(_ rows: [Row]) throws -> [String] {
    let objects = try #require(
        try JSONSerialization.jsonObject(with: try Row.requestBody(for: rows)) as? [[String: Any]]
    )
    return try objects.map { object in
        var row = object.mapValues { serverValue($0) }
        row["synced_at"] = "2026-12-25T09:34:30.268546+00:00"
        return String(decoding: try JSONSerialization.data(withJSONObject: row), as: UTF8.self)
    }
}

func serverValue(_ value: Any) -> Any {
    if let texts = value as? [String] { return texts.map { serverValue($0) } }
    guard let text = value as? String else { return value }
    if UUID(uuidString: text) != nil { return text.lowercased() }
    guard let time = text.wholeMatch(of: #/(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)\.(\d{3})Z/#) else { return text }
    var fraction = String(time.2)
    while fraction.hasSuffix("0") { fraction.removeLast() }
    return time.1 + (fraction.isEmpty ? "" : ".\(fraction)") + "+00:00"
}

/// Stands in for the sync server: accepts every upload without keeping it,
/// and answers reads from `tables`, a page at a time.
private actor StubServer: AuthTransport {
    /// Each table's rows, as JSON objects.
    private let tables: [String: [String]]
    /// The status of each read in turn; past the end they succeed.
    private var readStatuses: [Int]
    private let isOffline: Bool
    private(set) var requests: [URLRequest] = []
    /// While set, a read of this table, or of any when it is empty, waits
    /// here until `release()`.
    private var holdsAt: String?
    private var held: [CheckedContinuation<Void, Never>] = []
    private var arrivals: [CheckedContinuation<Void, Never>] = []
    private var isWaiting = false

    init(_ tables: [String: [String]] = [:], readStatuses: [Int] = [], isOffline: Bool = false, isHolding: Bool = false,
         holdsAt: String? = nil) {
        self.tables = tables
        self.readStatuses = readStatuses
        self.isOffline = isOffline
        self.holdsAt = isHolding ? "" : holdsAt
    }

    /// The reads so far, without the uploads and the token renewals.
    var reads: [URLRequest] { requests.filter { $0.httpMethod == "GET" } }

    func send(_ request: URLRequest) async throws -> (body: Data, status: Int) {
        requests.append(request)
        if isOffline { throw URLError(.notConnectedToInternet) }
        if request.table == "token" {
            return (Data(#"{"access_token":"access-2","expires_in":3600,"refresh_token":"refresh-2"}"#.utf8), 200)
        }
        guard request.httpMethod == "GET" else { return (Data(), 201) }
        if let holdsAt, holdsAt.isEmpty || holdsAt == request.table {
            isWaiting = true
            arrivals.forEach { $0.resume() }
            arrivals = []
            await withCheckedContinuation { held.append($0) }
        }
        let status = readStatuses.isEmpty ? 200 : readStatuses.removeFirst()
        guard status == 200 else { return (Data("{}".utf8), status) }
        let page = (tables[request.table] ?? []).dropFirst(request.number("offset")).prefix(request.number("limit"))
        return (Data("[\(page.joined(separator: ","))]".utf8), 200)
    }

    /// Returns once a read waits.
    func waitForFirstRead() async {
        guard !isWaiting else { return }
        await withCheckedContinuation { arrivals.append($0) }
    }

    func release() {
        holdsAt = nil
        held.forEach { $0.resume() }
        held = []
    }
}

private extension URLRequest {
    var table: String { url?.lastPathComponent ?? "" }

    func number(_ name: String) -> Int {
        let items = url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems
        return items?.first { $0.name == name }?.value.flatMap { Int($0) } ?? 0
    }
}

private extension StubServer {
    /// A server that has everything in `export`.
    init(holding export: DataExport, holdsAt: String? = nil) throws {
        self.init([
            "anchors": try serverRows(export.anchors.map { SyncAnchorRow($0, accountID: userID) }),
            "habits": try serverRows(export.habits.map { SyncHabitRow($0, accountID: userID) }),
            "completions": try serverRows(export.completions.map { SyncCompletionRow($0, accountID: userID) }),
            "day_overrides": try serverRows(export.dayOverrides.map { SyncDayOverrideRow($0, accountID: userID) }),
            "pauses": try serverRows(export.pauses.map { SyncPauseRow($0, accountID: userID) }),
            "skips": try serverRows((export.skips ?? []).map { SyncSkipRow($0, accountID: userID) }),
            "settings": try serverRows([SyncSettingsRow(export, accountID: userID, updatedAt: syncTime)]),
        ], holdsAt: holdsAt)
    }
}

/// One phone: an account, a ledger file and a status of its own.
private final class Phone {
    let client: AuthClient
    let state: SyncState
    let uploader: SyncUploader
    let ledgerFile: URL
    let defaults: UserDefaults
    private let suiteName: String

    init(_ server: StubServer, signedInAs user: UUID? = userID, config: SupabaseConfig = config) throws {
        suiteName = "SyncDownloadTests-\(UUID().uuidString)"
        ledgerFile = FileManager.default.temporaryDirectory.appending(path: "\(suiteName).json")
        defaults = try #require(UserDefaults(suiteName: suiteName))
        let state = SyncState(ledgerFile: ledgerFile, defaults: defaults)
        self.state = state
        let session = user.map {
            AuthSession(
                accessToken: "access-1", refreshToken: "refresh-1", expiresAt: syncTime.addingTimeInterval(3600),
                userID: $0, email: "robert@example.com"
            )
        }
        client = AuthClient(
            config: config, transport: server, store: InMemorySessionStore(session.map { StoredAccount(session: $0) }),
            now: { syncTime }, onSignOut: { state.clear() }
        )
        uploader = SyncUploader(
            client: client, config: config, transport: server, state: state, settings: defaults,
            didApply: { _ in }, now: { syncTime }
        )
    }

    deinit {
        try? FileManager.default.removeItem(at: ledgerFile)
        defaults.removePersistentDomain(forName: suiteName)
    }
}

// MARK: Records

private func habit(_ number: Int, updated: Date = date(1), deleted: Date? = nil) -> DataExport.HabitRecord {
    DataExport.HabitRecord(
        id: id(number), ownerID: otherUserID, createdAt: date(1), updatedAt: updated, deletedAt: deleted,
        name: "Stretch", why: nil, scheduleKindRaw: "daily", weekdays: [], timesPerWeek: nil, skipOnFreeDays: false,
        anchorID: nil, reminderMinutes: nil, secondChanceAnchorID: nil, secondChanceMinutes: nil,
        windowEndMinutes: nil, reminderLevelRaw: "gentle", routineOrder: 0
    )
}

private func anchor(_ number: Int, updated: Date = date(1)) -> DataExport.AnchorRecord {
    DataExport.AnchorRecord(
        id: id(number), ownerID: otherUserID, createdAt: date(1), updatedAt: updated, deletedAt: nil,
        name: "Before shower", sortOrder: 0
    )
}

private func checkOff(
    _ number: Int, of habit: Int?, day: String = "2026-12-02", at completed: Date = date(2),
    updated: Date = date(2), deleted: Date? = nil
) -> DataExport.CompletionRecord {
    DataExport.CompletionRecord(
        id: id(number), ownerID: otherUserID, createdAt: date(2), updatedAt: updated, deletedAt: deleted,
        habitID: habit.map { id($0) }, completedAt: completed, day: day, slotRaw: "primary"
    )
}

private func dayOverride(
    _ number: Int, day: String = "2026-12-05", updated: Date = date(3), deleted: Date? = nil
) -> DataExport.DayOverrideRecord {
    DataExport.DayOverrideRecord(
        id: id(number), ownerID: otherUserID, createdAt: date(3), updatedAt: updated, deletedAt: deleted,
        day: day, dayTypeRaw: "free"
    )
}

private func pause(
    _ number: Int, _ first: String, _ last: String, updated: Date = date(4), deleted: Date? = nil
) -> DataExport.PauseRecord {
    DataExport.PauseRecord(
        id: id(number), ownerID: otherUserID, createdAt: date(4), updatedAt: updated, deletedAt: deleted,
        firstDay: first, lastDay: last, reasonRaw: nil, coversAllHabits: true, habitIDs: []
    )
}

private func skip(
    _ number: Int, of habit: Int, day: String = "2026-12-02", at skipped: Date = date(2),
    updated: Date = date(2), deleted: Date? = nil
) -> DataExport.SkipRecord {
    DataExport.SkipRecord(
        id: id(number), ownerID: otherUserID, createdAt: date(2), updatedAt: updated, deletedAt: deleted,
        habitID: id(habit), day: day, skippedAt: skipped
    )
}

private func export(
    habits: [DataExport.HabitRecord] = [], anchors: [DataExport.AnchorRecord] = [],
    completions: [DataExport.CompletionRecord] = [], dayOverrides: [DataExport.DayOverrideRecord] = [],
    pauses: [DataExport.PauseRecord] = [], skips: [DataExport.SkipRecord]? = nil, workDays: [Int] = [2, 3, 4, 5, 6], dayStart: Int = 0
) -> DataExport {
    DataExport(
        formatVersion: 1, exportedAt: date(5), workDays: workDays, dayStartMinutes: dayStart, habits: habits,
        anchors: anchors, completions: completions, dayOverrides: dayOverrides, pauses: pauses, skips: skips
    )
}

/// The server's rows for the records of `export`, with no settings.
private func rows(_ export: DataExport) -> SyncDownload.Rows {
    SyncDownload.Rows(
        anchors: export.anchors.map { SyncAnchorRow($0, accountID: userID) },
        habits: export.habits.map { SyncHabitRow($0, accountID: userID) },
        completions: export.completions.map { SyncCompletionRow($0, accountID: userID) },
        dayOverrides: export.dayOverrides.map { SyncDayOverrideRow($0, accountID: userID) },
        pauses: export.pauses.map { SyncPauseRow($0, accountID: userID) },
        skips: (export.skips ?? []).map { SyncSkipRow($0, accountID: userID) }
    )
}

/// The plan for a server holding `server` and a phone holding `phone`.
private func plan(_ server: DataExport, into phone: DataExport) -> SyncDownload.Plan {
    SyncDownload.plan(rows(server), into: phone, lastSent: nil, calendar: calendar)
}

@MainActor
struct SyncDownloadTests {
    func makeStore() throws -> AnchorStore {
        AnchorStore(
            container: try AnchorPersistence.makeContainer(inMemory: true),
            ownerID: UUID(), calendar: calendar, dayStartMinutes: 0
        )
    }

    /// A store with records in every table, some soft-deleted, and times
    /// finer than a millisecond.
    func filledStore() throws -> AnchorStore {
        let store = try makeStore()
        func fine(_ day: Int, _ fraction: Double) -> Date { date(day).addingTimeInterval(fraction) }
        let shower = try store.createAnchor(name: "Before shower", sortOrder: 0, now: fine(1, 0.0001234))
        let stretch = try store.createHabit(name: "Stretch", anchor: shower, now: fine(1, 0.1234567))
        let read = try store.createHabit(name: "Read", now: fine(1, 0.4995))
        try store.recordCompletion(of: stretch, slot: .primary, at: fine(2, 0.9999999), now: fine(2, 0.9999999))
        let undone = try store.recordCompletion(of: read, slot: .primary, at: fine(2, 0.0005), now: fine(2, 0.0005))
        try store.undo(undone, now: fine(3, 0.0015))
        try store.recordCompletion(of: read, slot: .primary, at: fine(2, 0.25), now: fine(3, 0.7777777))
        try store.setDayType(.free, for: "2026-12-05", now: fine(3, 0.1))
        try store.clearDayOverride(for: "2026-12-05", now: fine(3, 0.20049))
        try store.setDayType(.free, for: "2026-12-05", now: fine(3, 0.3))
        try store.setPause(firstDay: "2026-12-10", lastDay: "2026-12-12", coversAllHabits: true, now: fine(4, 0.6))
        return store
    }

    // MARK: Times

    @Test func serverTimesAreRead() throws {
        func milliseconds(_ text: String) throws -> Double {
            (try #require(SyncDownload.date(from: text), "\(text)").timeIntervalSince(date(25, hour: 9)) * 1000).rounded()
        }
        #expect(try milliseconds("2026-12-25T09:00:12+00:00") == 12000)
        #expect(try milliseconds("2026-12-25T09:00:12.5+00:00") == 12500)
        #expect(try milliseconds("2026-12-25T09:00:12.05+00:00") == 12050)
        #expect(try milliseconds("2026-12-25T09:00:12.123+00:00") == 12123)
        #expect(try milliseconds("2026-12-25T09:00:12.268546+00:00") == 12269)
        #expect(try milliseconds("2026-12-25T09:00:12.123456789+00:00") == 12123)
        #expect(try milliseconds("2026-12-25T09:00:12Z") == 12000)
        #expect(try milliseconds("2026-12-25T09:00:12.123Z") == 12123)
        #expect(try milliseconds("2026-12-25T04:00:12-05:00") == 12000)
        #expect(try milliseconds("2026-12-25T14:30:12.5+05:30") == 12500)
        // A leap day.
        #expect(SyncDownload.date(from: "2028-02-29T00:00:00+00:00")?.timeIntervalSince1970 == 1_835_395_200)
    }

    @Test(arguments: [
        "", "infinity", "2026-12-25", "2026-12-25T09:00:12", "2026-12-25 09:00:12+00:00", "2026-12-25T09:00+00:00",
        "2026-12-25T09:00:12.+00:00", "2026-12-25T09:00:12.1234567890+00:00", "2026-12-25T09:00:12+00:00 ",
        "2026-13-25T09:00:12+00:00", "2026-02-30T09:00:12+00:00", "2026-12-25T24:00:12+00:00",
        "2026-12-25T09:60:12+00:00", "2026-12-25T09:00:12+0a:00", "2026-12-25T09:00:12 00:00", "٢٠٢٦-12-25T09:00:12Z",
    ])
    func otherTextIsNoTime(_ text: String) {
        #expect(SyncDownload.date(from: text) == nil)
    }

    // MARK: Reading

    @Test func everyTableIsReadChildrenFirst() async throws {
        let store = try filledStore()
        let server = try StubServer(holding: try store.dataExport(at: syncTime))
        _ = await (try Phone(server)).uploader.syncNow(from: store)

        // Nothing read is sent back.
        #expect(await server.requests.map(\.table) == readTables)
        let reads = await server.reads
        #expect(reads.map { $0.url?.absoluteString } == readTables.map {
            // The settings table has no id column.
            let key = $0 == "settings" ? "owner_id" : "id"
            return "https://sync.test/rest/v1/\($0)?select=*&order=synced_at.desc,\(key).desc&limit=500&offset=0"
        })
        for request in reads {
            #expect(request.timeoutInterval == 15)
            #expect(request.httpBody == nil)
            #expect(request.value(forHTTPHeaderField: "apikey") == "test-key")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer access-1")
            #expect(request.value(forHTTPHeaderField: "Accept") == "application/json")
        }
    }

    /// Reads the server's rows alone, with no upload and no store.
    private func read(_ server: StubServer) async throws -> SyncDownload.Rows {
        try await SyncDownload.Reader(config: config, userID: userID) { try await server.send($0).body }.read().rows
    }

    @Test func manyRowsAreReadFiveHundredAtATime() async throws {
        let many = export(completions: (0..<1120).map { checkOff($0, of: 1) })
        let server = try StubServer(holding: many)
        let found = try await read(server)
        #expect(await server.reads.filter { $0.table == "completions" }.map { $0.number("offset") } == [0, 500, 1000])
        #expect(found.completions == rows(many).completions)
    }

    @Test func aFullLastPageIsFollowedByAnEmptyOne() async throws {
        let server = try StubServer(holding: export(completions: (0..<500).map { checkOff($0, of: 1) }))
        #expect(try await read(server).completions.count == 500)
        #expect(await server.reads.filter { $0.table == "completions" }.map { $0.number("offset") } == [0, 500])
    }

    @Test func aRowOfAnotherAccountIsDropped() async throws {
        let mine = SyncHabitRow(habit(1), accountID: userID)
        let server = StubServer([
            "habits": try serverRows([SyncHabitRow(habit(2), accountID: otherUserID), mine]),
            "settings": try serverRows([SyncSettingsRow(export(), accountID: otherUserID, updatedAt: syncTime)]),
        ])
        let found = try await read(server)
        #expect(found.habits == [mine])
        #expect(found.settings == nil)
    }

    @Test func aRowReadTwiceCountsOnceWithItsLaterVersion() async throws {
        let server = StubServer(["habits": try serverRows([
            SyncHabitRow(habit(1, updated: date(1)), accountID: userID), SyncHabitRow(habit(2), accountID: userID),
            SyncHabitRow(habit(1, updated: date(9)), accountID: userID),
        ])])
        let found = try await read(server)
        #expect(found.habits.map(\.id) == [id(1), id(2)])
        #expect(found.habits.first?.updatedAt == date(9))
    }

    // MARK: Failures

    @Test func aRefusedTokenIsRenewedOnceAndTheReadRetried() async throws {
        let store = try makeStore()
        let server = StubServer(readStatuses: [401])
        let outcome = await (try Phone(server)).uploader.syncNow(from: store)
        #expect(await server.requests.map(\.table) == ["completions", "token"] + readTables + ["settings"])
        #expect(await server.reads[1].value(forHTTPHeaderField: "Authorization") == "Bearer access-2")
        #expect(outcome == .applied(habits: 0, checkOffs: 0, plan: SyncDownload.Plan()))
    }

    @Test func aSecondRefusalEndsTheRead() async throws {
        let store = try makeStore()
        let server = StubServer(readStatuses: [401, 401])
        let phone = try Phone(server)
        #expect(await phone.uploader.syncNow(from: store) == .failed(reason: "Sign in again"))
        #expect(await server.requests.map(\.table) == ["completions", "token", "completions"])
        #expect(phone.state.status == SyncStatus(lastFinished: nil, failure: "Sign in again"))
    }

    @Test func aFailedReadSaysWhy() async throws {
        let store = try makeStore()
        let refused = try Phone(StubServer(readStatuses: [200, 503]))
        #expect(await refused.uploader.syncNow(from: store) == .failed(reason: "Server error 503"))
        let offline = try Phone(StubServer(isOffline: true))
        #expect(await offline.uploader.syncNow(from: store) == .failed(reason: "No connection"))
        #expect(offline.state.status.failure == "No connection")
        let unstamped = try serverRows([SyncHabitRow(habit(1), accountID: userID)]).map {
            $0.replacingOccurrences(of: "synced_at", with: "other")
        }
        for broken in [#"{"id":"no"}"#, "not json"] + unstamped {
            let phone = try Phone(StubServer(["habits": [broken]]))
            #expect(await phone.uploader.syncNow(from: store) == .failed(reason: "Could not read the server's rows"))
            #expect(phone.state.status.failure == "Could not read the server's rows")
        }
    }

    @Test func oneUnreadableRowFailsTheRead() async throws {
        let good = try serverRows([SyncHabitRow(habit(1), accountID: userID)])
        let badTime = good.map { $0.replacingOccurrences(of: "2026-12-01T12:00:00+00:00", with: "yesterday") }
        await #expect(throws: SyncDownload.UnreadableRows()) {
            _ = try await read(StubServer(["habits": good + badTime]))
        }
    }

    @Test func nothingIsReadWhenSignedOutOrWithNoServer() async throws {
        let store = try filledStore()
        let server = StubServer()
        #expect(await (try Phone(server, signedInAs: nil)).uploader.syncNow(from: store) == nil)
        for empty in [
            SupabaseConfig(url: "", publishableKey: "test-key"),
            SupabaseConfig(url: "https://sync.test", publishableKey: ""),
        ] {
            #expect(await (try Phone(server, config: empty)).uploader.syncNow(from: store) == nil)
        }
        #expect(await server.requests.isEmpty)
    }

    // MARK: Nothing to do

    @Test func rowsThisPhoneUploadedChangeNothing() async throws {
        let store = try filledStore()
        let server = try StubServer(holding: try store.dataExport(at: syncTime))
        let outcome = try #require(await (try Phone(server)).uploader.syncNow(from: store))
        guard case let .applied(habits, checkOffs, plan) = outcome else {
            Issue.record("\(outcome)")
            return
        }
        #expect(habits == 2)
        #expect(checkOffs == 2)
        #expect(plan == SyncDownload.Plan(
            anchors: .init(held: 1), habits: .init(held: 2), completions: .init(held: 3),
            dayOverrides: .init(held: 2), pauses: .init(held: 1)
        ))
        #expect(outcome.lines == [
            "On your account: 2 habits and 2 check-offs.", "The download changed nothing on this phone.",
        ])
    }

    // MARK: One at a time

    @Test func aSyncDuringSyncNowStartsNothing() async throws {
        let store = try makeStore()
        let server = StubServer(isHolding: true)
        let phone = try Phone(server)
        let first = Task { await phone.uploader.syncNow(from: store) }
        await server.waitForFirstRead()
        let second = Task { await phone.uploader.sync(from: store) }
        // Long enough for the second call to reach the uploader.
        try await Task.sleep(for: .milliseconds(200))
        await server.release()
        #expect(await first.value != nil)
        await second.value
        #expect(await server.requests.map(\.table) == readTables + ["settings"])
    }

    @Test func syncNowDuringASyncWaitsAndThenReadsEverything() async throws {
        let store = try makeStore()
        let server = StubServer(isHolding: true)
        let phone = try Phone(server)
        let first = Task { await phone.uploader.sync(from: store) }
        await server.waitForFirstRead()
        let second = Task { await phone.uploader.syncNow(from: store) }
        try await Task.sleep(for: .milliseconds(200))
        #expect(await server.requests.map(\.table) == ["completions"])
        await server.release()
        await first.value
        #expect(await second.value != nil)
        #expect(await server.requests.map(\.table) == readTables + ["settings"] + readTables)
    }

    @Test func signingOutDuringADownloadAppliesNothing() async throws {
        let store = try makeStore()
        // Held at the last table, so everything else was read.
        let server = try StubServer(holding: export(habits: [habit(1)], workDays: [1]), holdsAt: "settings")
        let phone = try Phone(server)
        let sync = Task { await phone.uploader.syncNow(from: store) }
        await server.waitForFirstRead()
        await phone.client.signOut()
        await server.release()
        #expect(await sync.value == nil)
        #expect(await server.reads.count == readTables.count)
        #expect(try store.habits().isEmpty)
        #expect(WorkDays.current(defaults: phone.defaults) == WorkDays.standard)
        #expect(!FileManager.default.fileExists(atPath: phone.ledgerFile.path))
        #expect(phone.state.status == SyncStatus())
    }

    @Test func theModelKeepsTheResultUntilSignOut() async throws {
        let phone = try Phone(StubServer())
        let model = AccountModel(client: phone.client, syncState: phone.state, now: { syncTime })
        await model.refresh()
        #expect(model.download == nil)
        let store = try makeStore()
        await model.syncNow { await phone.uploader.syncNow(from: store) }
        #expect(model.download == .applied(habits: 0, checkOffs: 0, plan: SyncDownload.Plan()))
        await model.refresh()
        #expect(model.download != nil)
        await model.signOut()
        #expect(model.download == nil)
    }

    // MARK: Adding, changing and holding

    @Test func unknownRowsAreAddedDeletedOrNot() {
        let server = export(
            habits: [habit(1), habit(2, deleted: date(2))], anchors: [anchor(3)],
            completions: [checkOff(4, of: 1), checkOff(5, of: 2, deleted: date(3))],
            dayOverrides: [dayOverride(6), dayOverride(7, deleted: date(3))],
            pauses: [pause(8, "2026-12-10", "2026-12-12"), pause(9, "2026-12-10", "2026-12-12", deleted: date(5))]
        )
        #expect(plan(server, into: export()) == SyncDownload.Plan(
            anchors: .init(added: [id(3)]), habits: .init(added: [id(1), id(2)]),
            completions: .init(added: [id(4), id(5)]), dayOverrides: .init(added: [id(6), id(7)]),
            pauses: .init(added: [id(8), id(9)])
        ))
    }

    @Test func onlyALaterRowChangesARecord() {
        let phone = export(habits: [1, 2, 3, 4, 5].map { habit($0, updated: date(10)) })
        let server = export(habits: [
            habit(1, updated: date(11)), habit(2, updated: date(10)), habit(3, updated: date(9)),
            // Later by less than the precision that is sent.
            habit(4, updated: date(10).addingTimeInterval(0.0004)), habit(5, updated: date(10).addingTimeInterval(0.001)),
        ])
        #expect(plan(server, into: phone).habits == .init(changed: [id(1), id(5)], held: 3))
    }

    @Test func aSoftDeletedRecordIsHeld() {
        let phone = export(habits: [habit(1, updated: date(10), deleted: date(10))])
        #expect(plan(export(habits: [habit(1)]), into: phone).habits == .init(held: 1))
    }

    @Test func aCheckOffWithNoKnownHabitIsSkipped() {
        let phone = export(habits: [habit(1)], completions: [checkOff(9, of: nil)])
        let server = export(
            habits: [habit(2)],
            completions: [
                checkOff(3, of: 1), checkOff(4, of: 2), checkOff(5, of: 6), checkOff(7, of: nil),
                // The store holds this one already.
                checkOff(9, of: nil),
            ]
        )
        #expect(plan(server, into: phone).completions == .init(added: [id(3), id(4)], held: 1, skipped: 2))
    }

    @Test func skipsAreAddedAndChangedByTheirUpdateTime() {
        let phone = export(
            habits: [habit(1)],
            skips: [skip(10, of: 1, updated: date(5)), skip(11, of: 1, day: "2026-12-03", updated: date(5))]
        )
        let server = export(skips: [
            // Taken back on the other phone, and an older version.
            skip(10, of: 1, updated: date(6), deleted: date(6)), skip(11, of: 1, day: "2026-12-03", updated: date(4)),
            skip(12, of: 1, day: "2026-12-04"), skip(13, of: 1, day: "2026-12-04", deleted: date(3)),
        ])
        let found = plan(server, into: phone)
        #expect(found == SyncDownload.Plan(skips: .init(added: [id(12), id(13)], changed: [id(10)], held: 1)))
        #expect(found.changesRecords && found.totalAdded == 2 && found.totalChanged == 1)
    }

    @Test func aSkipWithNoKnownHabitIsSkippedOver() {
        let server = export(habits: [habit(2)], skips: [skip(3, of: 1), skip(4, of: 2), skip(5, of: 6)])
        let found = plan(server, into: export(habits: [habit(1)]))
        #expect(found.skips == .init(added: [id(3), id(4)], skipped: 1))
        #expect(found.totalSkipped == 1)
    }

    // MARK: Duplicates

    @Test func theEarliestSkipOfADayStays() {
        let phone = export(habits: [habit(1), habit(2)], skips: [skip(10, of: 1, at: date(2, hour: 9))])
        let server = export(skips: [
            skip(11, of: 1, at: date(2, hour: 8)),
            // Another habit, another day and one taken back do not count.
            skip(12, of: 2, at: date(2, hour: 7)), skip(13, of: 1, day: "2026-12-03", at: date(2, hour: 7)),
            skip(14, of: 1, at: date(2, hour: 6), deleted: date(3)),
        ])
        #expect(plan(server, into: phone).skips
            == .init(added: [id(11), id(12), id(13), id(14)], retired: [id(10)]))
    }

    @Test func bothPhonesKeepTheSameSkipOnATie() {
        let mine = skip(10, of: 1)
        let theirs = skip(11, of: 1)
        let here = plan(export(skips: [theirs]), into: export(habits: [habit(1)], skips: [mine]))
        let there = plan(export(skips: [mine]), into: export(habits: [habit(1)], skips: [theirs]))
        #expect(here.skips == .init(added: [id(11)], retired: [id(11)]))
        #expect(there.skips == .init(added: [id(10)], retired: [id(11)]))
    }

    @Test func aSkipBesideACheckOffIsNoDuplicate() {
        let phone = export(habits: [habit(1)], completions: [checkOff(10, of: 1)])
        #expect(plan(export(skips: [skip(11, of: 1)]), into: phone) == SyncDownload.Plan(skips: .init(added: [id(11)])))
        let skipped = export(habits: [habit(1)], skips: [skip(11, of: 1)])
        #expect(plan(export(completions: [checkOff(10, of: 1)]), into: skipped)
            == SyncDownload.Plan(completions: .init(added: [id(10)])))
    }

    @Test func theEarliestCheckOffOfADayStays() {
        // Known to the phone, and later than the one that is added.
        let phone = export(habits: [habit(1), habit(2)], completions: [checkOff(10, of: 1, at: date(2, hour: 9))])
        let server = export(completions: [
            checkOff(11, of: 1, at: date(2, hour: 8)),
            // Another habit, another day and an undone one do not count.
            checkOff(12, of: 2, at: date(2, hour: 7)), checkOff(13, of: 1, day: "2026-12-03", at: date(2, hour: 7)),
            checkOff(14, of: 1, at: date(2, hour: 6), deleted: date(3)),
        ])
        let first = plan(server, into: phone).completions
        #expect(first == .init(added: [id(11), id(12), id(13), id(14)], retired: [id(10)]))
    }

    @Test func aCheckOffCanBeAddedAndRetired() {
        let phone = export(habits: [habit(1)], completions: [checkOff(10, of: 1, at: date(2, hour: 9))])
        let server = export(completions: [checkOff(11, of: 1, at: date(2, hour: 10))])
        #expect(plan(server, into: phone).completions == .init(added: [id(11)], retired: [id(11)]))
    }

    @Test func bothPhonesKeepTheSameCheckOffOnATie() {
        // Each phone has its own time finer than the server does.
        let mine = checkOff(10, of: 1, at: date(2).addingTimeInterval(0.0004))
        let theirs = checkOff(11, of: 1, at: date(2).addingTimeInterval(0.0001))
        func sent(_ record: DataExport.CompletionRecord) -> DataExport.CompletionRecord {
            var record = record
            record.completedAt = date(2)
            return record
        }
        let here = plan(export(completions: [sent(theirs)]), into: export(habits: [habit(1)], completions: [mine]))
        let there = plan(export(completions: [sent(mine)]), into: export(habits: [habit(1)], completions: [theirs]))
        #expect(here.completions.retired == [id(11)])
        #expect(there.completions.retired == [id(11)])
    }

    @Test func aRecordARowDeletesIsNoDuplicate() {
        let phone = export(habits: [habit(1)], completions: [checkOff(10, of: 1, at: date(2, hour: 7))])
        let server = export(completions: [
            checkOff(10, of: 1, at: date(2, hour: 7), updated: date(3), deleted: date(3)), checkOff(11, of: 1),
        ])
        #expect(plan(server, into: phone).completions == .init(added: [id(11)], changed: [id(10)]))
    }

    @Test func theDayOverrideUpdatedLastStays() {
        let phone = export(dayOverrides: [dayOverride(10, updated: date(3)), dayOverride(20, day: "2026-12-06")])
        let server = export(dayOverrides: [
            dayOverride(11, updated: date(4)), dayOverride(12, updated: date(5), deleted: date(5)),
        ])
        #expect(plan(server, into: phone).dayOverrides == .init(added: [id(11), id(12)], retired: [id(10)]))
        // On a tie the lower id stays, whichever side it is on.
        let tie = export(dayOverrides: [dayOverride(9, updated: date(3)), dayOverride(11, updated: date(3))])
        #expect(plan(tie, into: phone).dayOverrides == .init(added: [id(9), id(11)], retired: [id(10), id(11)]))
    }

    @Test func thePauseUpdatedLastStaysAndWhatOverlapsItIsShortened() {
        let phone = export(pauses: [pause(10, "2026-12-10", "2026-12-14", updated: date(5))])
        let server = export(pauses: [
            // Shares its first day with the end of 10, so 10 ends a day earlier.
            pause(11, "2026-12-14", "2026-12-16", updated: date(6)),
            // Overlaps only 10, on a day it keeps.
            pause(12, "2026-12-08", "2026-12-10", updated: date(4)),
            pause(13, "2026-12-17", "2026-12-18", updated: date(3)),
            pause(14, "2026-12-01", "2026-12-31", updated: date(7), deleted: date(7)),
        ])
        #expect(plan(server, into: phone).pauses == .init(
            added: [id(11), id(12), id(13), id(14)], shortened: [id(10): "2026-12-13", id(12): "2026-12-09"]
        ))
        let tie = export(pauses: [pause(9, "2026-12-12", "2026-12-20", updated: date(5))])
        #expect(plan(tie, into: phone).pauses == .init(added: [id(9)], shortened: [id(10): "2026-12-11"]))
    }

    // The phone's export is made on 2026-12-05.

    @Test func aPauseThatEndedIsNoDuplicateOfTheNextOne() {
        let ended = pause(10, "2026-12-01", "2026-12-04", updated: date(4))
        let next = pause(11, "2026-12-04", "2026-12-10", updated: date(5))
        #expect(plan(export(), into: export(pauses: [ended, next])).pauses == .init())
        #expect(plan(export(pauses: [next]), into: export(pauses: [ended])).pauses == .init(added: [id(11)]))
        // Nor does it make the other one go when it is the one updated last.
        let endedLater = pause(10, "2026-12-01", "2026-12-04", updated: date(6))
        #expect(plan(export(), into: export(pauses: [endedLater, next])).pauses == .init())
    }

    @Test func overlappingPausesThatHaveNotEndedLeaveNoDayInBoth() {
        let newer = pause(11, "2026-12-04", "2026-12-10", updated: date(5))
        for lastDay in ["2026-12-05", "2026-12-06"] {
            let older = pause(10, "2026-12-01", lastDay, updated: date(4))
            #expect(
                plan(export(), into: export(pauses: [older, newer])).pauses == .init(shortened: [id(10): "2026-12-03"]),
                "\(lastDay)"
            )
        }
    }

    // Monday is the 7th and Thursday the 10th.

    @Test func theDaysBeforeThePauseUpdatedLastStayWhicheverPhoneHasIt() {
        let monday = pause(10, "2026-12-07", "2026-12-13", updated: date(7))
        let thursday = pause(11, "2026-12-10", "2026-12-12", updated: date(10))
        func on(_ day: Int, _ record: DataExport.PauseRecord) -> DataExport {
            var phone = export(pauses: [record])
            phone.exportedAt = date(day)
            return phone
        }
        let onMondaysPhone = plan(export(pauses: [thursday]), into: on(10, monday))
        #expect(onMondaysPhone.pauses == .init(added: [id(11)], shortened: [id(10): "2026-12-09"]))
        #expect(onMondaysPhone.totalAdded == 1 && onMondaysPhone.totalChanged == 1 && onMondaysPhone.totalRetired == 0)
        let onThursdaysPhone = plan(export(pauses: [monday]), into: on(10, thursday))
        #expect(onThursdaysPhone.pauses == .init(added: [id(10)], shortened: [id(10): "2026-12-09"]))
        // One record, counted once.
        #expect(onThursdaysPhone.totalAdded == 1 && onThursdaysPhone.totalChanged == 0)
    }

    @Test func aPauseInsideAnotherIsRetiredOnlyWhenItIsTheOlderOne() {
        let outer = pause(10, "2026-12-07", "2026-12-13", updated: date(4))
        func found(_ first: String, _ last: String, updated: Date) -> SyncDownload.TablePlan {
            plan(export(), into: export(pauses: [outer, pause(11, first, last, updated: updated)])).pauses
        }
        #expect(found("2026-12-09", "2026-12-10", updated: date(3)) == .init(retired: [id(11)]))
        // The days after the inner pause are dropped.
        #expect(found("2026-12-09", "2026-12-10", updated: date(5)) == .init(shortened: [id(10): "2026-12-08"]))
        // From the first day on, none of the outer one's days lie before.
        #expect(found("2026-12-07", "2026-12-10", updated: date(5)) == .init(retired: [id(10)]))
        #expect(found("2026-12-08", "2026-12-10", updated: date(5)) == .init(shortened: [id(10): "2026-12-07"]))
    }

    @Test func aShortenedPauseCanEndInTheMonthBefore() {
        let older = pause(10, "2026-11-28", "2026-12-06", updated: date(1))
        let newer = pause(11, "2026-12-01", "2026-12-06", updated: date(2))
        #expect(plan(export(), into: export(pauses: [older, newer])).pauses == .init(shortened: [id(10): "2026-11-30"]))
    }

    @Test func ofThreePausesThatOverlapEachKeepsTheDaysBeforeTheLaterOnes() {
        let last = pause(10, "2026-12-10", "2026-12-13", updated: date(5))
        let middle = pause(11, "2026-12-08", "2026-12-12", updated: date(4))
        func found(_ first: String, _ end: String) -> SyncDownload.TablePlan {
            plan(export(), into: export(pauses: [pause(12, first, end, updated: date(3)), middle, last])).pauses
        }
        // The oldest ends before both others, not only before the last one.
        #expect(found("2026-12-07", "2026-12-14") == .init(shortened: [id(11): "2026-12-09", id(12): "2026-12-07"]))
        #expect(found("2026-12-08", "2026-12-14") == .init(retired: [id(12)], shortened: [id(11): "2026-12-09"]))
    }

    @Test func whetherAPauseHasEndedFollowsTheDayStart() {
        let older = pause(10, "2026-12-01", "2026-12-04", updated: date(3))
        let newer = pause(11, "2026-12-04", "2026-12-10", updated: date(4))
        // At 2 AM on the 5th it is still the 4th until 4 AM.
        var phone = export(pauses: [older, newer], dayStart: 240)
        phone.exportedAt = date(5, hour: 2)
        #expect(plan(export(), into: phone).pauses == .init(shortened: [id(10): "2026-12-03"]))
        phone.exportedAt = date(5, hour: 4)
        #expect(plan(export(), into: phone).pauses == .init())
    }

    // MARK: Settings

    @Test func theFourSettingsCases() {
        let phone = SyncLedger.Settings(workDays: [2, 3], dayStartMinutes: 0)
        let account = SyncLedger.Settings(workDays: [2, 3], dayStartMinutes: 240)
        func taken(_ server: SyncLedger.Settings?, lastSent: SyncLedger.Settings?) -> SyncLedger.Settings? {
            var found = SyncDownload.Rows()
            found.settings = server.map {
                SyncSettingsRow(
                    export(workDays: $0.workDays, dayStart: $0.dayStartMinutes), accountID: userID, updatedAt: syncTime
                )
            }
            let store = export(workDays: phone.workDays, dayStart: phone.dayStartMinutes)
            return SyncDownload.plan(found, into: store, lastSent: lastSent).settings
        }
        // Nothing sent from this phone yet.
        #expect(taken(account, lastSent: nil) == account)
        #expect(taken(nil, lastSent: nil) == nil)
        #expect(taken(phone, lastSent: nil) == nil)
        // Changed on the other phone only.
        #expect(taken(account, lastSent: phone) == account)
        // Changed on neither.
        #expect(taken(phone, lastSent: phone) == nil)
        // Changed here since they were sent.
        #expect(taken(account, lastSent: SyncLedger.Settings(workDays: [1], dayStartMinutes: 0)) == nil)
        #expect(taken(account, lastSent: account) == nil)
        // Changed the same way on both.
        #expect(taken(phone, lastSent: account) == nil)
    }

    // MARK: Wording

    @Test func theAccountLineCountsLiveRows() {
        func line(_ server: DataExport, uploaded: DataExport? = nil) -> String? {
            SyncDownload.Outcome(rows: rows(server), plan: SyncDownload.Plan(), uploaded: uploaded).lines.first
        }
        #expect(line(export()) == "On your account: 0 habits and 0 check-offs.")
        #expect(line(export(
            habits: [habit(1), habit(2, deleted: date(2))], completions: [checkOff(3, of: 1), checkOff(4, of: 1, deleted: date(3))]
        )) == "On your account: 1 habit and 1 check-off.")
        #expect(line(export(
            habits: (0..<5).map { habit($0) }, completions: (0..<212).map { checkOff($0, of: 1) }
        )) == "On your account: 5 habits and 212 check-offs.")
        // One record is new on this phone, one was undone there and one is not
        // on it.
        #expect(line(
            export(habits: [habit(1)], completions: [checkOff(3, of: 1), checkOff(4, of: nil)]),
            uploaded: export(habits: [habit(1), habit(2)], completions: [checkOff(3, of: 1, deleted: date(3))])
        ) == "On your account: 2 habits and 1 check-off.")
    }

    /// The line for these counts, spread over two tables.
    func line(add: Int = 0, change: Int = 0, remove: Int = 0, skip: Int = 0, settings: Bool = false) -> String {
        var plan = SyncDownload.Plan()
        if add > 0 {
            plan.habits.added = [id(0)]
            plan.completions.added = Set((1..<add).map { id($0) })
        }
        plan.anchors.changed = Set((0..<change).map { id($0) })
        plan.pauses.retired = Set((0..<remove).map { id($0) })
        plan.completions.skipped = skip
        plan.settings = settings ? .init(workDays: [2], dayStartMinutes: 0) : nil
        return SyncDownload.planLine(plan)
    }

    @Test func thePlanLine() {
        #expect(line() == "The download changed nothing on this phone.")
        #expect(line(add: 14, change: 2, remove: 1)
            == "The download added 14 records, changed 2 and removed 1 duplicate on this phone.")
        #expect(line(add: 1) == "The download added 1 record on this phone.")
        #expect(line(add: 3, change: 1) == "The download added 3 records and changed 1 on this phone.")
        #expect(line(add: 3, remove: 2) == "The download added 3 records and removed 2 duplicates on this phone.")
        #expect(line(change: 1) == "The download changed 1 record on this phone.")
        #expect(line(change: 2, remove: 1) == "The download changed 2 records and removed 1 duplicate on this phone.")
        #expect(line(remove: 1) == "The download removed 1 duplicate on this phone.")
        #expect(line(add: 2, skip: 3, settings: true) == "The download added 2 records on this phone. "
            + "It also took your account's work days and day start. 3 rows could not be added.")
        #expect(line(skip: 1) == "The download changed nothing on this phone. 1 row could not be added.")
        #expect(line(settings: true) == "The download took your account's work days and day start.")
    }

    @Test func aFailedDownloadIsOneLine() {
        func lines(_ error: Error) -> [String] { SyncDownload.Outcome(error: error).lines }
        #expect(lines(AuthError.offline) == ["Could not download: No connection"])
        #expect(lines(AuthError.signedOut) == ["Could not download: Sign in again"])
        #expect(lines(AuthError.refused(status: 503)) == ["Could not download: Server error 503"])
        #expect(lines(SyncDownload.UnreadableRows())
            == ["Could not download: Could not read the server's rows"])
    }
}
