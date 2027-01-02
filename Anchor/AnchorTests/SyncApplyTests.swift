//
//  SyncApplyTests.swift
//  AnchorTests
//
//  Whole syncs, with two in-memory stores as two phones of one account, and
//  the function that puts a download into the store.
//

import Foundation
import SwiftData
import Testing
@testable import Anchor

private let config = SupabaseConfig(url: "https://sync.test", publishableKey: "test-key")
private let userID = UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000001")!
private let recordTables = ["anchors", "habits", "completions", "day_overrides", "pauses", "skips"]

private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()

/// A time on a day of December 2026, in UTC.
private func date(_ day: Int, hour: Int = 12, minute: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
}

/// The time of the syncs, one second later at each look.
private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var time = date(24, hour: 8)

    func now() -> Date {
        lock.withLock {
            time += 1
            return time
        }
    }

    func advance(minutes: Double) {
        lock.withLock { time += minutes * 60 }
    }
}

// MARK: Server

/// Stands in for the sync server. It keeps the newest `updated_at` of each
/// row, stamps `synced_at`, and answers reads by their order, filter, limit
/// and offset.
private actor AccountServer: AuthTransport {
    /// Each table's rows by key, with values as the server writes them.
    private var tables: [String: [String: [String: Any]]] = [:]
    private let clock: TestClock
    private(set) var requests: [URLRequest] = []
    /// The status of every read, or of every upload, when it is not 200.
    private var readStatus = 200
    private var uploadStatus = 200
    /// The table whose reads get no answer until the caller is cancelled.
    private var hangsAt: String?
    /// Uploads this row again just before the read of the table's second page.
    private var movesBetweenPages: (table: String, key: String)?

    init(_ clock: TestClock) {
        self.clock = clock
    }

    func setReadStatus(_ status: Int) { readStatus = status }
    func setUploadStatus(_ status: Int) { uploadStatus = status }
    func setHangs(at table: String?) { hangsAt = table }
    func moveBetweenPages(_ id: UUID, in table: String) { movesBetweenPages = (table, id.uuidString.lowercased()) }

    /// The requests since the last call.
    func takeRequests() -> [URLRequest] {
        defer { requests = [] }
        return requests
    }

    /// Saves rows stamped with `syncedAt`, as an upload that began then does.
    func save<Row: SyncRow>(_ rows: [Row], syncedAt: Date) throws {
        save(try Row.requestBody(for: rows), in: Row.table, syncedAt: syncedAt)
    }

    /// The value of one column for every row of a table, by the row's id.
    func column(_ name: String, of table: String) -> [String: String] {
        (tables[table] ?? [:]).mapValues { "\($0[name] ?? "")" }
    }

    func send(_ request: URLRequest) async throws -> (body: Data, status: Int) {
        requests.append(request)
        let table = request.url?.lastPathComponent ?? ""
        guard request.httpMethod == "GET" else {
            guard uploadStatus == 200 else { return (Data(), uploadStatus) }
            save(request.httpBody ?? Data(), in: table, syncedAt: clock.now())
            return (Data(), 201)
        }
        if table == hangsAt {
            try await Task.sleep(for: .seconds(60))
            throw URLError(.timedOut)
        }
        guard readStatus == 200 else { return (Data("{}".utf8), readStatus) }
        return (try read(table, request), 200)
    }

    private func save(_ body: Data, in table: String, syncedAt: Date) {
        let objects = (try? JSONSerialization.jsonObject(with: body)) as? [[String: Any]] ?? []
        for object in objects {
            var row = object.mapValues { serverValue($0) }
            guard let key = (row["id"] ?? row["owner_id"]) as? String else { continue }
            if let held = tables[table]?[key], time(held, "updated_at") > time(row, "updated_at") { continue }
            row["synced_at"] = Self.text(syncedAt)
            tables[table, default: [:]][key] = row
        }
    }

    private func read(_ table: String, _ request: URLRequest) throws -> Data {
        let items = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems ?? []
        let query = Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
        let offset = Int(query["offset"] ?? "") ?? 0
        if offset > 0, let move = movesBetweenPages, move.table == table {
            movesBetweenPages = nil
            tables[table]?[move.key]?["synced_at"] = Self.text(clock.now())
        }
        let key = table == "settings" ? "owner_id" : "id"
        guard query["order"] == "synced_at.desc,\(key).desc" else { throw URLError(.badURL) }
        var rows = Array((tables[table] ?? [:]).values)
        if let filter = query["synced_at"] {
            let start = try #require(SyncDownload.date(from: String(filter.dropFirst("gte.".count))))
            rows = rows.filter { time($0, "synced_at") >= start }
        }
        rows.sort {
            (time($0, "synced_at"), $0[key] as? String ?? "") > (time($1, "synced_at"), $1[key] as? String ?? "")
        }
        let page = rows.dropFirst(offset).prefix(Int(query["limit"] ?? "") ?? 0)
        return try JSONSerialization.data(withJSONObject: Array(page))
    }

    private func time(_ row: [String: Any], _ column: String) -> Date {
        (row[column] as? String).flatMap { SyncDownload.date(from: $0) } ?? .distantPast
    }

    /// A time with six digits of its fraction, as the server stamps it.
    private static func text(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        return formatter.string(from: date).replacingOccurrences(of: "Z", with: ".268546+00:00")
    }
}

private extension [URLRequest] {
    /// The tables read, in order.
    var reads: [String] { filter { $0.httpMethod == "GET" }.compactMap { $0.url?.lastPathComponent } }
    /// The tables uploaded to, in order.
    var uploads: [String] { filter { $0.httpMethod == "POST" }.compactMap { $0.url?.lastPathComponent } }

    /// The `synced_at` filter of each read, or "" for one without.
    var filters: [String] {
        filter { $0.httpMethod == "GET" }.map { request in
            URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?
                .first { $0.name == "synced_at" }?.value ?? ""
        }
    }
}

// MARK: Phone

/// One phone of the account: a store, a ledger file, and settings of its own.
@MainActor
private final class Phone {
    let store: AnchorStore
    let server: AccountServer
    let state: SyncState
    let uploader: SyncUploader
    let defaults: UserDefaults
    let ledgerFile: URL
    /// How many syncs reported that they changed something.
    var timesShown: Int { shown.count }
    private let shown: Shown
    private let suiteName: String

    private final class Shown {
        var count = 0
    }

    init(_ server: AccountServer, _ clock: TestClock, container: ModelContainer? = nil) throws {
        suiteName = "SyncApplyTests-\(UUID().uuidString)"
        ledgerFile = FileManager.default.temporaryDirectory.appending(path: "\(suiteName).json")
        defaults = try #require(UserDefaults(suiteName: suiteName))
        store = AnchorStore(
            container: try container ?? AnchorPersistence.makeContainer(inMemory: true),
            ownerID: UUID(), calendar: calendar, dayStartMinutes: 0
        )
        self.server = server
        state = SyncState(ledgerFile: ledgerFile, defaults: defaults)
        let session = AuthSession(
            accessToken: "access-1", refreshToken: "refresh-1", expiresAt: date(31), userID: userID,
            email: "robert@example.com"
        )
        let client = AuthClient(
            config: config, transport: server, store: InMemorySessionStore(StoredAccount(session: session)),
            now: { date(24) }
        )
        let shown = Shown()
        self.shown = shown
        uploader = SyncUploader(
            client: client, config: config, transport: server, state: state, settings: defaults,
            didApply: { _ in shown.count += 1 }, now: { clock.now() }
        )
    }

    deinit {
        try? FileManager.default.removeItem(at: ledgerFile)
        defaults.removePersistentDomain(forName: suiteName)
    }

    var ledger: SyncLedger { state.begin(for: userID).ledger }
    var settings: SyncLedger.Settings {
        SyncLedger.Settings(
            workDays: WorkDays.current(defaults: defaults).sorted(),
            dayStartMinutes: DayClock.storedDayStart(defaults: defaults)
        )
    }

    /// Everything on the phone, with times in the precision that is sent.
    func export() throws -> DataExport {
        func sent(_ date: Date) -> Date {
            Date(timeIntervalSince1970: Double(SyncLedger.milliseconds(date)) / 1000)
        }
        var export = try store.syncExport(at: date(5), settings: defaults)
        for index in export.anchors.indices {
            export.anchors[index].createdAt = sent(export.anchors[index].createdAt)
            export.anchors[index].updatedAt = sent(export.anchors[index].updatedAt)
            export.anchors[index].deletedAt = export.anchors[index].deletedAt.map(sent)
        }
        for index in export.habits.indices {
            export.habits[index].createdAt = sent(export.habits[index].createdAt)
            export.habits[index].updatedAt = sent(export.habits[index].updatedAt)
            export.habits[index].deletedAt = export.habits[index].deletedAt.map(sent)
        }
        for index in export.completions.indices {
            export.completions[index].createdAt = sent(export.completions[index].createdAt)
            export.completions[index].updatedAt = sent(export.completions[index].updatedAt)
            export.completions[index].deletedAt = export.completions[index].deletedAt.map(sent)
            export.completions[index].completedAt = sent(export.completions[index].completedAt)
        }
        for index in export.dayOverrides.indices {
            export.dayOverrides[index].createdAt = sent(export.dayOverrides[index].createdAt)
            export.dayOverrides[index].updatedAt = sent(export.dayOverrides[index].updatedAt)
            export.dayOverrides[index].deletedAt = export.dayOverrides[index].deletedAt.map(sent)
        }
        for index in export.pauses.indices {
            export.pauses[index].createdAt = sent(export.pauses[index].createdAt)
            export.pauses[index].updatedAt = sent(export.pauses[index].updatedAt)
            export.pauses[index].deletedAt = export.pauses[index].deletedAt.map(sent)
        }
        export.skips = export.skips?.map { skip in
            var skip = skip
            skip.createdAt = sent(skip.createdAt)
            skip.updatedAt = sent(skip.updatedAt)
            skip.deletedAt = skip.deletedAt.map(sent)
            skip.skippedAt = sent(skip.skippedAt)
            return skip
        }
        return export
    }

    /// Syncs, checks that every record the phone held is still held, and
    /// returns the requests it made.
    @discardableResult
    func sync() async throws -> [URLRequest] {
        try await keepingEveryRecord { await uploader.sync(from: store) }
    }

    func syncNow() async throws -> SyncDownload.Outcome? {
        var outcome: SyncDownload.Outcome?
        _ = try await keepingEveryRecord { outcome = await uploader.syncNow(from: store) }
        return outcome
    }

    private func keepingEveryRecord(_ sync: () async -> Void) async throws -> [URLRequest] {
        _ = await server.takeRequests()
        let before = try ids()
        await sync()
        for (table, (old, new)) in zip(recordTables, zip(before, try ids())) {
            #expect(new.count >= old.count, "\(table)")
            #expect(Set(old).isSubset(of: new), "\(table)")
            #expect(Set(new).count == new.count, "\(table)")
        }
        #expect(!store.context.hasChanges)
        return await server.takeRequests()
    }

    /// The ids of every record, a list for each of `recordTables`.
    private func ids() throws -> [[UUID]] {
        let export = try store.dataExport(at: date(5))
        return [
            export.anchors.map(\.id), export.habits.map(\.id), export.completions.map(\.id),
            export.dayOverrides.map(\.id), export.pauses.map(\.id), (export.skips ?? []).map(\.id),
        ]
    }
}

/// Counts the saves of a store's context.
@MainActor
private final class SaveCounter {
    private(set) nonisolated(unsafe) var count = 0
    private nonisolated(unsafe) var observer: (any NSObjectProtocol)?

    init(_ store: AnchorStore) {
        observer = NotificationCenter.default.addObserver(
            forName: ModelContext.didSave, object: store.context, queue: nil
        ) { [weak self] _ in self?.count += 1 }
    }

    deinit {
        observer.map(NotificationCenter.default.removeObserver)
    }
}

// MARK: Tests

@MainActor
struct SyncApplyTests {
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

    /// Records in every table but `skips`, some soft-deleted, and times finer than a
    /// millisecond.
    func fill(_ store: AnchorStore) throws {
        func fine(_ day: Int, _ fraction: Double) -> Date { date(day).addingTimeInterval(fraction) }
        let shower = try store.createAnchor(name: "Before shower", sortOrder: 0, now: fine(1, 0.0001234))
        let coffee = try store.createAnchor(name: "With coffee", sortOrder: 1, now: fine(1, 0.9996))
        let stretch = try store.createHabit(
            name: "Stretch", why: "Back pain", schedule: .weekdays([2, 4, 6]), skipOnFreeDays: true, anchor: shower,
            reminderMinutes: 420, secondChanceAnchor: coffee, secondChanceMinutes: 540, windowEndMinutes: 600,
            reminderLevel: .persistent, now: fine(1, 0.1234567)
        )
        let read = try store.createHabit(name: "Read", schedule: .timesPerWeek(3), now: fine(1, 0.4995))
        try store.recordCompletion(of: stretch, slot: .window, at: fine(2, 0.9999999), now: fine(2, 0.9999999))
        let undone = try store.recordCompletion(of: read, slot: .primary, at: fine(2, 0.0005), now: fine(2, 0.0005))
        try store.undo(undone, now: fine(3, 0.0015))
        try store.deleteHabit(try store.createHabit(name: "Walk", now: fine(3, 0.3)), now: fine(3, 0.7))
        try store.setDayType(.free, for: "2026-12-05", now: fine(3, 0.1))
        try store.clearDayOverride(for: "2026-12-05", now: fine(3, 0.20049))
        try store.setDayType(.free, for: "2026-12-06", now: fine(3, 0.3))
        try store.setPause(
            firstDay: "2026-12-10", lastDay: "2026-12-12", reason: .sick, coversAllHabits: false,
            habitIDs: [stretch.id], now: fine(4, 0.6)
        )
    }

    /// Syncs phone one, then phone two, then checks that they hold the same.
    fileprivate func syncBoth(sourceLocation: SourceLocation = #_sourceLocation) async throws {
        clock.advance(minutes: 5)
        try await one.sync()
        try await two.sync()
        #expect(try two.export() == one.export(), sourceLocation: sourceLocation)
    }

    // MARK: Two phones

    @Test func aSecondPhoneGetsEverythingFromTheFirst() async throws {
        try fill(one.store)
        try await one.sync()
        let requests = try await two.sync()

        let found = try two.export()
        #expect(try found == one.export())
        #expect(found.habits.count == 3 && found.completions.count == 2 && found.dayOverrides.count == 2)
        #expect(found.completions.allSatisfy { $0.ownerID == one.store.ownerID })
        // Phone one's records are not sent back.
        #expect(requests.uploads.isEmpty)
        #expect(two.timesShown == 1)
        #expect(one.timesShown == 0)
        #expect(two.state.status.failure == nil && two.state.status.lastFinished != nil)
        // The reads of the app see them as phone one's do.
        #expect(try two.store.habits().map(\.name) == ["Stretch", "Read"])
        #expect(try two.store.habits().first?.anchor?.name == "Before shower")
        #expect(try two.store.habits().first?.secondChanceAnchor?.name == "With coffee")
        #expect(try two.store.completions(on: "2026-12-02").count == 1)
    }

    @Test func eachChangeOnOnePhoneReachesTheOther() async throws {
        try fill(one.store)
        try await syncBoth()

        let walk = try one.store.createHabit(name: "Vitamins", now: date(20))
        try await syncBoth()
        #expect(try two.store.habits().map(\.name) == ["Stretch", "Read", "Vitamins"])

        let done = try one.store.recordCompletion(of: walk, slot: .primary, at: date(21), now: date(21))
        try await syncBoth()
        #expect(try two.store.completions(on: "2026-12-21").map(\.id) == [done.id])

        try one.store.undo(done, now: date(21, hour: 13))
        try await syncBoth()
        #expect(try two.store.completions(on: "2026-12-21").isEmpty)

        walk.name = "Vitamin D"
        walk.updatedAt = date(22)
        try one.store.context.save()
        try await syncBoth()
        #expect(try two.store.habits().last?.name == "Vitamin D")

        try one.store.setRoutineOrder(try one.store.habits().map(\.id).reversed(), now: date(22, hour: 13))
        try await syncBoth()
        #expect(try two.store.habits().map(\.name) == ["Vitamin D", "Read", "Stretch"])

        try one.store.setPause(firstDay: "2026-12-23", lastDay: "2026-12-26", coversAllHabits: true, now: date(23))
        try await syncBoth()
        #expect(try two.store.pauses().map(\.lastDay) == ["2026-12-12", "2026-12-26"])

        try one.store.setDayType(.free, for: "2026-12-23", now: date(23, hour: 13))
        try await syncBoth()
        #expect(try two.store.dayOverride(for: "2026-12-23")?.dayType == .free)

        try one.store.deleteHabit(walk, now: date(23, hour: 14))
        try await syncBoth()
        #expect(try two.store.habits().map(\.name) == ["Read", "Stretch"])

        // And back, on a record phone one made.
        let stretch = try #require(try two.store.habits().last)
        try two.store.recordCompletion(of: stretch, slot: .primary, at: date(23, hour: 15), now: date(23, hour: 15))
        clock.advance(minutes: 5)
        try await two.sync()
        try await one.sync()
        #expect(try one.store.completions(on: "2026-12-23").first?.ownerID == two.store.ownerID)
        #expect(try two.export() == one.export())
    }

    @Test func aChangedScheduleReachesTheOtherPhoneWithTheRuleBeforeIt() async throws {
        try fill(one.store)
        try await syncBoth()
        #expect(try two.store.habits().map(\.pastRules) == ["", ""])
        func change(_ phone: Phone, to schedule: HabitSchedule, at now: Date) throws {
            let habit = try #require(try phone.store.habits().first)
            try phone.store.updateHabit(
                habit, name: habit.name, why: habit.why, schedule: schedule, skipOnFreeDays: false,
                anchor: habit.anchor, reminderMinutes: nil, secondChanceAnchor: nil, secondChanceMinutes: nil,
                windowEndMinutes: nil, reminderLevel: .gentle, now: now
            )
        }

        try change(one, to: .daily, at: date(20))
        try await syncBoth()
        let first = try #require(try two.store.habits().first)
        #expect(try first.pastRules == one.store.habits().first?.pastRules)
        #expect(first.rule(on: "2026-12-19") == HabitRule(schedule: .weekdays([2, 4, 6]), skipOnFreeDays: true))
        #expect(first.rule(on: "2026-12-20") == HabitRule(schedule: .daily, skipOnFreeDays: false))

        // A change on the other phone is kept after it, and goes back.
        try change(two, to: .timesPerWeek(3), at: date(22))
        clock.advance(minutes: 5)
        try await two.sync()
        try await one.sync()
        #expect(try two.export() == one.export())
        let back = try #require(try one.store.habits().first)
        #expect(["2026-12-19", "2026-12-21", "2026-12-22"].map { back.rule(on: $0).schedule }
            == [.weekdays([2, 4, 6]), .daily, .timesPerWeek(3)])
    }

    @Test func pastRulesOfALaterBuildAreTakenAndSentAsTheyAre() async throws {
        let habit = try one.store.createHabit(name: "Stretch", now: date(1))
        habit.pastRules = "of a later build"
        try one.store.context.save()
        try await syncBoth()
        #expect(try two.store.habits().map(\.pastRules) == ["of a later build"])
    }

    @Test func theLaterEditOfAHabitWinsOnBothPhones() async throws {
        try fill(one.store)
        try await syncBoth()
        for (phone, name, hour) in [(one, "Later", 14), (two, "Earlier", 13)] {
            let habit = try #require(try phone.store.habits().first)
            habit.name = name
            habit.updatedAt = date(20, hour: hour)
            try phone.store.context.save()
        }
        clock.advance(minutes: 5)
        try await two.sync()
        try await one.sync()
        try await two.sync()
        #expect(try one.store.habits().first?.name == "Later")
        #expect(try two.export() == one.export())
    }

    @Test func oneHabitCheckedOffOnBothPhonesLeavesOneCheckOff() async throws {
        try fill(one.store)
        try await syncBoth()
        func checkOff(_ phone: Phone, hour: Int) throws -> UUID {
            let habit = try #require(try phone.store.habits().first)
            let time = date(20, hour: hour)
            return try phone.store.recordCompletion(of: habit, slot: .primary, at: time, now: time).id
        }
        let late = try checkOff(one, hour: 9)
        let early = try checkOff(two, hour: 8)
        clock.advance(minutes: 5)
        try await one.sync()
        // Phone two retires phone one's check-off, and sends that.
        #expect(try await two.sync().uploads == ["completions"])
        try await one.sync()

        for phone in [one, two] {
            #expect(try phone.store.completions(on: "2026-12-20").map(\.id) == [early])
            let retired = try phone.export().completions.first { $0.id == late }
            #expect(retired != nil && retired?.deletedAt != nil)
        }
        #expect(try two.export() == one.export())
        clock.advance(minutes: 5)
        #expect(try await one.sync().uploads.isEmpty)
        #expect(try await two.sync().uploads.isEmpty)
    }

    @Test func oneHabitSkippedOnBothPhonesLeavesOneSkip() async throws {
        try fill(one.store)
        try await syncBoth()
        func skip(_ phone: Phone, hour: Int) throws -> UUID {
            let habit = try #require(try phone.store.habits().first)
            return try #require(try phone.store.skip(habitID: habit.id, at: date(20, hour: hour))).id
        }
        let late = try skip(one, hour: 9)
        let early = try skip(two, hour: 8)
        clock.advance(minutes: 5)
        try await one.sync()
        // Phone two retires phone one's skip, and sends that.
        #expect(try await two.sync().uploads == ["skips"])
        try await one.sync()
        for phone in [one, two] {
            #expect(try phone.store.skips(on: "2026-12-20").map(\.id) == [early])
            #expect(try phone.export().skips?.first { $0.id == late }?.deletedAt != nil)
        }
        #expect(try two.export() == one.export())
        #expect(try await one.sync().uploads.isEmpty)
        #expect(try await two.sync().uploads.isEmpty)
    }

    // Monday is the 21st, and the syncs are on Thursday the 24th.
    @Test(arguments: [true, false])
    func aPauseOnEachPhoneKeepsTheDaysBeforeTheLaterOne(mondaysPhoneSyncsFirst: Bool) async throws {
        let monday = try one.store.setPause(
            firstDay: "2026-12-21", lastDay: "2026-12-27", reason: .sick, coversAllHabits: true, now: date(21)
        ).id
        let thursday = try two.store.setPause(
            firstDay: "2026-12-24", lastDay: "2026-12-26", coversAllHabits: true, now: date(24, hour: 7)
        ).id
        let (first, second) = mondaysPhoneSyncsFirst ? (one, two) : (two, one)
        try await first.sync()
        clock.advance(minutes: 5)
        // The second phone shortens Monday's pause, and sends that.
        #expect(try await second.sync().uploads == ["pauses"])
        #expect(await server.column("last_day", of: "pauses")[monday.uuidString.lowercased()] == "2026-12-23")
        clock.advance(minutes: 5)
        #expect(try await first.sync().uploads.isEmpty)

        for phone in [one, two] {
            let pauses = try phone.store.pauses()
            #expect(pauses.map(\.id) == [monday, thursday])
            #expect(pauses.map(\.firstDay) == ["2026-12-21", "2026-12-24"])
            #expect(pauses.map(\.lastDay) == ["2026-12-23", "2026-12-26"])
            #expect(pauses.map(\.reason) == [.sick, nil])
            #expect(pauses.last?.updatedAt == date(24, hour: 7))
        }
        #expect(try two.export() == one.export())

        for phone in [one, two] {
            clock.advance(minutes: 5)
            let (before, shown) = (try phone.export(), phone.timesShown)
            #expect(try await phone.sync().uploads.isEmpty)
            #expect(try await phone.syncNow()?.lines.last == "The download changed nothing on this phone.")
            #expect(try phone.export() == before)
            #expect(phone.timesShown == shown)
        }
    }

    // MARK: Settings

    @Test func changedWorkDaysReachTheOtherPhone() async throws {
        try await syncBoth()
        WorkDays.save([1, 7], defaults: one.defaults)
        DayClock.saveDayStart(240, defaults: one.defaults)
        try await syncBoth()
        #expect(two.settings == .init(workDays: [1, 7], dayStartMinutes: 240))
        #expect(two.timesShown == 1)
        // Two's store was opened with the old day start, which must not go up.
        #expect(two.store.dayClock.dayStartMinutes == 0)
        #expect(try await two.sync().uploads.isEmpty)
        #expect(try await one.sync().uploads.isEmpty)
        #expect(one.settings == two.settings)
    }

    @Test func aNewPhoneTakesTheAccountsSettingsAndSendsNone() async throws {
        WorkDays.save([2, 3], defaults: one.defaults)
        try await one.sync()
        WorkDays.save([1], defaults: two.defaults)
        DayClock.saveDayStart(60, defaults: two.defaults)
        #expect(try await two.sync().uploads.isEmpty)
        #expect(two.settings == .init(workDays: [2, 3], dayStartMinutes: 0))
        #expect(two.ledger.settings == two.settings)
    }

    @Test func aNewPhoneWhoseFirstDownloadFailsSendsNoSettings() async throws {
        WorkDays.save([2, 3], defaults: one.defaults)
        try await one.sync()
        WorkDays.save([1], defaults: two.defaults)
        try two.store.createAnchor(name: "With coffee", sortOrder: 0, now: date(20))

        await server.setReadStatus(503)
        #expect(try await two.sync().uploads == ["anchors"])
        #expect(two.settings.workDays == [1])
        #expect(two.ledger.settings == nil)
        await server.setReadStatus(200)
        #expect(try await two.sync().uploads.isEmpty)
        #expect(two.settings.workDays == [2, 3])
    }

    @Test func aPhoneThatSentSettingsBeforeSendsThemWithoutADownload() async throws {
        try await one.sync()
        await server.setReadStatus(503)
        WorkDays.save([1], defaults: one.defaults)
        #expect(try await one.sync().uploads == ["settings"])
    }

    // MARK: Nothing to do

    @Test func aSecondSyncWithNothingChangedDoesNothing() async throws {
        try fill(one.store)
        try await one.sync()
        let saves = SaveCounter(two.store)
        try await two.sync()
        #expect(saves.count == 1)

        for phone in [one, two] {
            let before = try phone.export()
            let shown = phone.timesShown
            #expect(try await phone.sync().uploads.isEmpty)
            #expect(try phone.export() == before)
            #expect(phone.timesShown == shown)
        }
        #expect(saves.count == 1)
    }

    // MARK: Cursors

    @Test func aCursorReadsFromOneMinuteBeforeIt() async throws {
        try fill(one.store)
        // So that no table is empty.
        try one.store.skip(habitID: try #require(try one.store.habits().first).id, at: date(4))
        #expect(try await one.sync().filters.allSatisfy(\.isEmpty))
        // The first sync found an empty account.
        #expect(try await one.sync().filters.allSatisfy(\.isEmpty))
        #expect(await one.ledger.cursors == [
            "anchors": server.column("synced_at", of: "anchors").values.max(),
            "habits": server.column("synced_at", of: "habits").values.max(),
            "completions": server.column("synced_at", of: "completions").values.max(),
            "day_overrides": server.column("synced_at", of: "day_overrides").values.max(),
            "pauses": server.column("synced_at", of: "pauses").values.max(),
            "skips": server.column("synced_at", of: "skips").values.max(),
            "settings": server.column("synced_at", of: "settings").values.max(),
        ].compactMapValues { $0 })

        let habits = [SyncHabitRow(try #require(try one.store.dataExport().habits.first), accountID: userID)]
        try await server.save(habits, syncedAt: date(24, hour: 20))
        try await one.sync()
        #expect(one.ledger.cursors?["habits"] == "2026-12-24T20:00:00.268546+00:00")
        let requests = try await one.sync()
        #expect(requests.reads.count == 7)
        #expect(requests.filters.allSatisfy { !$0.isEmpty })
        #expect(requests.filters[2] == "gte.2026-12-24T19:59:00.269Z")
        #expect(requests.first { $0.url?.lastPathComponent == "habits" }?.url?.absoluteString
            == "https://sync.test/rest/v1/habits?select=*&synced_at=gte.2026-12-24T19:59:00.269Z"
            + "&order=synced_at.desc,id.desc&limit=500&offset=0")

        _ = await server.takeRequests()
        let outcome = await one.uploader.syncNow(from: one.store)
        #expect(await server.takeRequests().filters == ["", "", "", "", "", "", ""])
        #expect(outcome?.lines == [
            "On your account: 2 habits and 1 check-off.", "The download changed nothing on this phone.",
        ])
    }

    @Test func aCursorThatIsNoTimeReadsTheTableWhole() {
        #expect(SyncDownload.Reader.start(before: "2026-12-24T00:00:30+00:00") == "2026-12-23T23:59:30.000Z")
        #expect(SyncDownload.Reader.start(before: "yesterday") == nil)
    }

    @Test func aRowSavedAfterTheReadWithATimeBeforeTheCursorIsTaken() async throws {
        try one.store.createAnchor(name: "Before shower", sortOrder: 0, now: date(1))
        try await one.sync()
        try await two.sync()
        let cursor = try #require(two.ledger.cursors?["anchors"].flatMap { SyncDownload.date(from: $0) })

        let late = DataExport.AnchorRecord(
            id: UUID(), ownerID: one.store.ownerID, createdAt: date(2), updatedAt: date(2), deletedAt: nil,
            name: "With coffee", sortOrder: 1
        )
        try await server.save([SyncAnchorRow(late, accountID: userID)], syncedAt: cursor.addingTimeInterval(-10))
        try await two.sync()
        #expect(try two.store.anchors().map(\.name) == ["Before shower", "With coffee"])
    }

    @Test func aRowUploadedAgainBetweenTwoPagesPushesNoneOut() async throws {
        let habit = try one.store.createHabit(name: "Stretch", now: date(1))
        for number in 0..<1100 {
            one.store.context.insert(Completion(
                habit: habit, completedAt: date(2), day: "2026-12-\(number)", slot: .primary, ownerID: one.store.ownerID,
                now: date(2).addingTimeInterval(Double(number))
            ))
        }
        try one.store.context.save()
        try await one.sync()
        // The last row of all, so every other row moves one place back.
        let last = try #require(await server.column("synced_at", of: "completions").min { ($0.value, $0.key) < ($1.value, $1.key) })
        await server.moveBetweenPages(try #require(UUID(uuidString: last.key)), in: "completions")
        let requests = try await two.sync()
        #expect(requests.reads.filter { $0 == "completions" }.count == 3)
        // The moved row is left for the next sync, and no other is.
        #expect(try two.store.dataExport().completions.count == 1099)
        try await two.sync()
        #expect(try two.export() == one.export())
    }

    @Test func aLedgerFileFromBeforeDownloadsStillDecodes() throws {
        let id = UUID()
        let file = #"{"sent":{"habits":{"\#(id.uuidString)":1766577600000}},"#
            + #""settings":{"dayStartMinutes":60,"workDays":[2,3]},"userID":"\#(userID.uuidString)"}"#
        let ledger = try JSONDecoder().decode(SyncLedger.self, from: Data(file.utf8))
        #expect(ledger.cursors == nil)
        #expect(ledger.settings == .init(workDays: [2, 3], dayStartMinutes: 60))
        #expect(ledger.userID == userID)
    }

    // MARK: Failures

    @Test func aFailedDownloadStillUploadsAndTheSyncFails() async throws {
        try fill(one.store)
        await server.setReadStatus(503)
        let requests = try await one.sync()
        #expect(requests.reads == ["completions"])
        #expect(requests.uploads == recordTables.filter { $0 != "skips" })
        #expect(one.state.status == SyncStatus(lastFinished: nil, failure: "Server error 503"))
        #expect(one.ledger.cursors == nil)
        #expect(try await one.syncNow()?.lines == ["Could not download: Server error 503"])
    }

    @Test func aFailedUploadAfterADownloadFailsTheSync() async throws {
        try fill(one.store)
        try await one.sync()
        try two.store.createAnchor(name: "With coffee", sortOrder: 0, now: date(20))
        await server.setUploadStatus(500)
        let outcome = try await two.syncNow()
        #expect(outcome?.lines == [
            "On your account: 2 habits and 1 check-off.",
            "The download added 10 records on this phone.",
        ])
        #expect(two.state.status == SyncStatus(lastFinished: nil, failure: "Server error 500"))
    }

    @Test func aStoreThatCannotBeSavedTakesNothingAndMovesNoCursor() async throws {
        try fill(one.store)
        try await one.sync()

        let url = FileManager.default.temporaryDirectory.appending(path: "SyncApplyTests-\(UUID().uuidString).store")
        defer { for end in ["", "-shm", "-wal"] { try? FileManager.default.removeItem(atPath: url.path + end) } }
        try AnchorStore(container: try AnchorPersistence.makeContainer(storeURL: url), ownerID: UUID(), dayStartMinutes: 0)
            .createHabit(name: "Mine", now: date(20))
        let readOnly = try ModelContainer(
            for: AnchorPersistence.schema,
            configurations: [ModelConfiguration("Anchor", schema: AnchorPersistence.schema, url: url, allowsSave: false)]
        )
        let phone = try Phone(server, clock, container: readOnly)
        let before = try phone.export()

        #expect(try await phone.syncNow()?.lines == ["Could not download: Could not save the download on this phone"])
        #expect(phone.state.status.failure == "Could not save the download on this phone")
        #expect(try phone.export() == before)
        #expect(phone.ledger.cursors == nil)
        #expect(phone.timesShown == 0)
        // Its own habit still went up, and its settings did not.
        #expect(await server.column("name", of: "habits").values.contains("Mine"))
        #expect(phone.ledger.settings == nil)
    }

    @Test(.timeLimit(.minutes(1)))
    func theLimitStopsASyncWithoutHalfApplyingIt() async throws {
        try fill(one.store)
        try await one.sync()
        try two.store.createAnchor(name: "Mine", sortOrder: 5, now: date(20))
        let before = try two.export()
        // Every table but the last is read.
        await server.setHangs(at: "settings")
        await two.uploader.sync(from: two.store, within: .seconds(1))
        #expect(try two.export() == before)
        #expect(two.ledger == SyncLedger(userID: userID))
        #expect(two.state.status == SyncStatus())
        #expect(two.timesShown == 0)

        await server.setHangs(at: nil)
        // The first call may only join the stopped sync.
        try await two.sync()
        try await two.sync()
        try await one.sync()
        #expect(try two.export() == one.export())
        #expect(try two.store.anchors().map(\.name) == ["Before shower", "With coffee", "Mine"])
    }

    // MARK: Applying

    /// What phone one holds, as the server's rows.
    fileprivate func rows(of phone: Phone) throws -> SyncDownload.Rows {
        let export = try phone.store.syncExport(at: date(5), settings: phone.defaults)
        return SyncDownload.Rows(
            anchors: export.anchors.map { SyncAnchorRow($0, accountID: userID) },
            habits: export.habits.map { SyncHabitRow($0, accountID: userID) },
            completions: export.completions.map { SyncCompletionRow($0, accountID: userID) },
            dayOverrides: export.dayOverrides.map { SyncDayOverrideRow($0, accountID: userID) },
            pauses: export.pauses.map { SyncPauseRow($0, accountID: userID) },
            skips: (export.skips ?? []).map { SyncSkipRow($0, accountID: userID) },
            settings: SyncSettingsRow(export, accountID: userID, updatedAt: date(5))
        )
    }

    @Test func anApplyThatThrowsLeavesTheStoreAsItWas() throws {
        struct Stop: Error {}
        try fill(one.store)
        WorkDays.save([1], defaults: one.defaults)
        let rows = try rows(of: one)
        let mine = try two.store.createHabit(name: "Mine", now: date(1))
        let before = try two.export()
        #expect(throws: Stop.self) {
            try two.store.applyDownload(rows, lastSent: nil, now: date(24), settings: two.defaults) {
                #expect(two.store.context.hasChanges)
                throw Stop()
            }
        }
        #expect(!two.store.context.hasChanges)
        #expect(try two.export() == before)
        #expect(mine.name == "Mine")
        #expect(two.settings.workDays == WorkDays.standard.sorted())
    }

    @Test func aSkipIsAddedAndItsUnskipTaken() throws {
        try fill(one.store)
        try two.store.applyDownload(try rows(of: one), lastSent: nil, now: date(24), settings: two.defaults)
        let habit = try #require(try one.store.habits().first)
        let skip = try #require(try one.store.skip(habitID: habit.id, at: date(20)))
        let saves = SaveCounter(two.store)

        // Nothing but the skip.
        func download() throws -> SyncDownload.Plan {
            try two.store.applyDownload(
                SyncDownload.Rows(skips: try rows(of: one).skips), lastSent: nil, now: date(24), settings: two.defaults
            )
        }
        let added = try download()
        #expect(added == SyncDownload.Plan(skips: .init(added: [skip.id])))
        #expect(added.changesAnything)
        #expect(saves.count == 1 && !two.store.context.hasChanges)
        let taken = try #require(try two.store.skips(on: "2026-12-20").first)
        #expect(taken.id == skip.id && taken.habitID == habit.id && taken.skippedAt == date(20))
        #expect(taken.ownerID == one.store.ownerID && taken.createdAt == date(20))

        try one.store.unskip(skip, now: date(20, hour: 13))
        #expect(try download() == SyncDownload.Plan(skips: .init(changed: [skip.id])))
        #expect(saves.count == 2)
        #expect(try two.store.skips(on: "2026-12-20").isEmpty)
        #expect(try two.export() == one.export())
    }

    @Test func aSkipIsRolledBackWithTheRest() throws {
        struct Stop: Error {}
        try fill(one.store)
        try two.store.applyDownload(try rows(of: one), lastSent: nil, now: date(24), settings: two.defaults)
        let habits = try one.store.habits().map(\.id)
        let mine = try #require(try two.store.skip(habitID: habits[0], at: date(20, hour: 9)))
        try one.store.skip(habitID: habits[0], at: date(20, hour: 8))
        try one.store.skip(habitID: habits[1], at: date(20, hour: 8))
        let before = try two.export()
        // Adds two skips and retires the phone's own.
        #expect(throws: Stop.self) {
            try two.store.applyDownload(try rows(of: one), lastSent: nil, now: date(24), settings: two.defaults) {
                #expect(mine.deletedAt != nil)
                throw Stop()
            }
        }
        #expect(!two.store.context.hasChanges)
        #expect(try two.export() == before)
        #expect(try two.store.skips(on: "2026-12-20").map(\.id) == [mine.id])
    }

    @Test func aShortenedPauseIsStoredAndASecondDownloadChangesNothing() throws {
        let monday = try one.store.setPause(
            firstDay: "2026-12-21", lastDay: "2026-12-27", reason: .sick, coversAllHabits: true, now: date(21)
        )
        try two.store.setPause(firstDay: "2026-12-24", lastDay: "2026-12-26", coversAllHabits: true, now: date(24, hour: 7))
        let rows = try rows(of: one)
        let saves = SaveCounter(two.store)
        func download(at now: Date) throws -> SyncDownload.Plan {
            try two.store.applyDownload(rows, lastSent: nil, now: now, settings: two.defaults)
        }

        let plan = try download(at: date(24))
        #expect(plan.pauses == .init(added: [monday.id], shortened: [monday.id: "2026-12-23"]))
        let found = try #require(try two.store.pauses().first)
        #expect(found.id == monday.id && found.firstDay == "2026-12-21" && found.lastDay == "2026-12-23")
        #expect(found.updatedAt == date(24) && found.createdAt == date(21) && found.deletedAt == nil)
        #expect(found.reason == .sick && found.ownerID == one.store.ownerID)
        // The row is not taken as sent, even when its time is the same.
        var ledger = SyncLedger(userID: userID)
        var sameTime = rows
        sameTime.pauses[0].updatedAt = date(24)
        ledger.record(sameTime, heldIn: try two.store.dataExport(), plan: plan)
        #expect(!ledger.holds(sameTime.pauses[0]))

        // The server still has the pause as it was.
        #expect(try download(at: date(24, hour: 13)) == SyncDownload.Plan(pauses: .init(held: 1)))
        #expect(saves.count == 1)
        #expect(try two.store.pauses().map(\.lastDay) == ["2026-12-23", "2026-12-26"])
    }

    @Test func aChangedRecordKeepsItsOwnerAndItsCreationDate() throws {
        let habit = try two.store.createHabit(name: "Mine", now: date(1))
        var row = SyncHabitRow(try #require(try two.store.dataExport().habits.first), accountID: userID)
        row.localOwnerID = one.store.ownerID
        row.createdAt = date(9)
        row.updatedAt = date(10)
        row.deletedAt = date(10)
        row.name = "Theirs"
        // Values of a later build.
        row.scheduleKind = "monthly"
        row.reminderLevel = "loud"
        let plan = try two.store.applyDownload(
            SyncDownload.Rows(habits: [row]), lastSent: nil, now: date(24), settings: two.defaults
        )
        #expect(plan.habits == .init(changed: [habit.id]))
        let found = try #require(try two.store.dataExport().habits.first)
        #expect(found.ownerID == two.store.ownerID && found.createdAt == date(1))
        #expect(found.updatedAt == date(10) && found.deletedAt == date(10))
        #expect(found.name == "Theirs" && found.scheduleKindRaw == "monthly" && found.reminderLevelRaw == "loud")
    }

    @Test func whatIsAppliedIsOnDisk() throws {
        try fill(one.store)
        let url = FileManager.default.temporaryDirectory.appending(path: "SyncApplyTests-\(UUID().uuidString).store")
        defer { for end in ["", "-shm", "-wal"] { try? FileManager.default.removeItem(atPath: url.path + end) } }
        let phone = try Phone(server, clock, container: try AnchorPersistence.makeContainer(storeURL: url))
        try phone.store.applyDownload(try rows(of: one), lastSent: nil, now: date(24), settings: phone.defaults)
        let reopened = try Phone(server, clock, container: try AnchorPersistence.makeContainer(storeURL: url))
        #expect(try reopened.export() == one.export())
    }
}
