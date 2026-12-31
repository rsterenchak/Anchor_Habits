//
//  SyncRowsTests.swift
//  AnchorTests
//

import Foundation
import Testing
@testable import Anchor

@MainActor
struct SyncRowsTests {
    let accountID = UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000000")!
    let localOwnerID = UUID(uuidString: "BBBBBBBB-0000-0000-0000-000000000000")!

    func id(_ number: Int) -> UUID {
        UUID(uuidString: "00000000-0000-0000-0000-00000000000\(number)")!
    }

    /// An hour of December 1, 2026 in UTC.
    func hour(_ hour: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: hour))!
    }

    // MARK: Records

    func anchorRecord(deletedAt: Date? = nil) -> DataExport.AnchorRecord {
        DataExport.AnchorRecord(
            id: id(1), ownerID: localOwnerID, createdAt: hour(1), updatedAt: hour(2), deletedAt: deletedAt,
            name: "Before shower", sortOrder: 4
        )
    }

    /// `Habit.pastRules` with one rule, and that text inside a JSON string.
    let pastRules = #"[{"before":"2026-12-05","kind":"daily","skipOnFreeDays":false,"weekdays":[]}]"#
    var escapedPastRules: String { pastRules.replacingOccurrences(of: "\"", with: "\\\"") }

    func fullHabitRecord() -> DataExport.HabitRecord {
        DataExport.HabitRecord(
            id: id(1), ownerID: localOwnerID, createdAt: hour(1), updatedAt: hour(2), deletedAt: hour(3),
            name: "Stretch", why: "Back pain", scheduleKindRaw: "weekdays", weekdays: [2, 4, 6], timesPerWeek: 3,
            skipOnFreeDays: true, anchorID: id(2), reminderMinutes: 420, secondChanceAnchorID: id(3),
            secondChanceMinutes: 540, windowEndMinutes: 1260, reminderLevelRaw: "persistent", routineOrder: 7,
            pastRules: pastRules
        )
    }

    func emptyHabitRecord() -> DataExport.HabitRecord {
        DataExport.HabitRecord(
            id: id(1), ownerID: localOwnerID, createdAt: hour(1), updatedAt: hour(2), deletedAt: nil,
            name: "Read", why: nil, scheduleKindRaw: "daily", weekdays: [], timesPerWeek: nil,
            skipOnFreeDays: false, anchorID: nil, reminderMinutes: nil, secondChanceAnchorID: nil,
            secondChanceMinutes: nil, windowEndMinutes: nil, reminderLevelRaw: "logOnly", routineOrder: nil,
            pastRules: nil
        )
    }

    func completionRecord(deletedAt: Date? = nil, habitID: UUID? = nil) -> DataExport.CompletionRecord {
        DataExport.CompletionRecord(
            id: id(1), ownerID: localOwnerID, createdAt: hour(1), updatedAt: hour(2), deletedAt: deletedAt,
            habitID: habitID, completedAt: hour(4), day: "2026-11-30", slotRaw: "secondChance"
        )
    }

    func dayOverrideRecord(deletedAt: Date? = nil) -> DataExport.DayOverrideRecord {
        DataExport.DayOverrideRecord(
            id: id(1), ownerID: localOwnerID, createdAt: hour(1), updatedAt: hour(2), deletedAt: deletedAt,
            day: "2026-12-05", dayTypeRaw: "free"
        )
    }

    func pauseRecord(
        deletedAt: Date? = nil, reasonRaw: String? = nil, coversAllHabits: Bool = true, habitIDs: [UUID] = []
    ) -> DataExport.PauseRecord {
        DataExport.PauseRecord(
            id: id(1), ownerID: localOwnerID, createdAt: hour(1), updatedAt: hour(2), deletedAt: deletedAt,
            firstDay: "2026-12-10", lastDay: "2026-12-12", reasonRaw: reasonRaw,
            coversAllHabits: coversAllHabits, habitIDs: habitIDs
        )
    }

    func skipRecord(deletedAt: Date? = nil) -> DataExport.SkipRecord {
        DataExport.SkipRecord(
            id: id(1), ownerID: localOwnerID, createdAt: hour(1), updatedAt: hour(2), deletedAt: deletedAt,
            habitID: id(2), day: "2026-11-30", skippedAt: hour(4)
        )
    }

    func export(workDays: [Int], dayStartMinutes: Int?) -> DataExport {
        DataExport(
            formatVersion: 1, exportedAt: hour(5), workDays: workDays, dayStartMinutes: dayStartMinutes,
            habits: [], anchors: [], completions: [], dayOverrides: [], pauses: []
        )
    }

    // MARK: Reading a body

    /// JSON with its keys sorted and its spacing removed, so two texts are
    /// equal only when every key, value and value type is.
    func normalized(_ json: Data) throws -> String {
        let object = try JSONSerialization.jsonObject(with: json)
        return String(
            decoding: try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]),
            as: UTF8.self
        )
    }

    func body<Row: SyncRow>(_ rows: Row...) throws -> String {
        try normalized(try Row.requestBody(for: rows))
    }

    func expected(_ json: String) throws -> String {
        try normalized(Data(json.utf8))
    }

    func objects<Row: SyncRow>(_ rows: [Row]) throws -> [[String: Any]] {
        try #require(try JSONSerialization.jsonObject(with: try Row.requestBody(for: rows)) as? [[String: Any]])
    }

    // MARK: Keys and values

    @Test func anchorRow() throws {
        #expect(try body(SyncAnchorRow(anchorRecord(deletedAt: hour(3)), accountID: accountID)) == expected("""
        [{
            "id": "00000000-0000-0000-0000-000000000001",
            "owner_id": "AAAAAAAA-0000-0000-0000-000000000000",
            "local_owner_id": "BBBBBBBB-0000-0000-0000-000000000000",
            "created_at": "2026-12-01T01:00:00.000Z",
            "updated_at": "2026-12-01T02:00:00.000Z",
            "deleted_at": "2026-12-01T03:00:00.000Z",
            "name": "Before shower",
            "sort_order": 4
        }]
        """))
        #expect(try body(SyncAnchorRow(anchorRecord(), accountID: accountID)) == expected("""
        [{
            "id": "00000000-0000-0000-0000-000000000001",
            "owner_id": "AAAAAAAA-0000-0000-0000-000000000000",
            "local_owner_id": "BBBBBBBB-0000-0000-0000-000000000000",
            "created_at": "2026-12-01T01:00:00.000Z",
            "updated_at": "2026-12-01T02:00:00.000Z",
            "deleted_at": null,
            "name": "Before shower",
            "sort_order": 4
        }]
        """))
    }

    @Test func habitRowWithEveryOptionalSet() throws {
        #expect(try body(SyncHabitRow(fullHabitRecord(), accountID: accountID)) == expected("""
        [{
            "id": "00000000-0000-0000-0000-000000000001",
            "owner_id": "AAAAAAAA-0000-0000-0000-000000000000",
            "local_owner_id": "BBBBBBBB-0000-0000-0000-000000000000",
            "created_at": "2026-12-01T01:00:00.000Z",
            "updated_at": "2026-12-01T02:00:00.000Z",
            "deleted_at": "2026-12-01T03:00:00.000Z",
            "name": "Stretch",
            "why": "Back pain",
            "schedule_kind": "weekdays",
            "weekdays": [2, 4, 6],
            "times_per_week": 3,
            "skip_on_free_days": true,
            "anchor_id": "00000000-0000-0000-0000-000000000002",
            "reminder_minutes": 420,
            "second_chance_anchor_id": "00000000-0000-0000-0000-000000000003",
            "second_chance_minutes": 540,
            "window_end_minutes": 1260,
            "reminder_level": "persistent",
            "routine_order": 7,
            "past_rules": "\(escapedPastRules)"
        }]
        """))
    }

    @Test func habitRowWithEveryOptionalNil() throws {
        #expect(try body(SyncHabitRow(emptyHabitRecord(), accountID: accountID)) == expected("""
        [{
            "id": "00000000-0000-0000-0000-000000000001",
            "owner_id": "AAAAAAAA-0000-0000-0000-000000000000",
            "local_owner_id": "BBBBBBBB-0000-0000-0000-000000000000",
            "created_at": "2026-12-01T01:00:00.000Z",
            "updated_at": "2026-12-01T02:00:00.000Z",
            "deleted_at": null,
            "name": "Read",
            "why": null,
            "schedule_kind": "daily",
            "weekdays": [],
            "times_per_week": null,
            "skip_on_free_days": false,
            "anchor_id": null,
            "reminder_minutes": null,
            "second_chance_anchor_id": null,
            "second_chance_minutes": null,
            "window_end_minutes": null,
            "reminder_level": "logOnly",
            "routine_order": 0,
            "past_rules": ""
        }]
        """))
    }

    @Test func completionRow() throws {
        let full = completionRecord(deletedAt: hour(3), habitID: id(2))
        #expect(try body(SyncCompletionRow(full, accountID: accountID)) == expected("""
        [{
            "id": "00000000-0000-0000-0000-000000000001",
            "owner_id": "AAAAAAAA-0000-0000-0000-000000000000",
            "local_owner_id": "BBBBBBBB-0000-0000-0000-000000000000",
            "created_at": "2026-12-01T01:00:00.000Z",
            "updated_at": "2026-12-01T02:00:00.000Z",
            "deleted_at": "2026-12-01T03:00:00.000Z",
            "habit_id": "00000000-0000-0000-0000-000000000002",
            "completed_at": "2026-12-01T04:00:00.000Z",
            "day": "2026-11-30",
            "slot": "secondChance"
        }]
        """))
        #expect(try body(SyncCompletionRow(completionRecord(), accountID: accountID)) == expected("""
        [{
            "id": "00000000-0000-0000-0000-000000000001",
            "owner_id": "AAAAAAAA-0000-0000-0000-000000000000",
            "local_owner_id": "BBBBBBBB-0000-0000-0000-000000000000",
            "created_at": "2026-12-01T01:00:00.000Z",
            "updated_at": "2026-12-01T02:00:00.000Z",
            "deleted_at": null,
            "habit_id": null,
            "completed_at": "2026-12-01T04:00:00.000Z",
            "day": "2026-11-30",
            "slot": "secondChance"
        }]
        """))
    }

    @Test func dayOverrideRow() throws {
        #expect(try body(SyncDayOverrideRow(dayOverrideRecord(deletedAt: hour(3)), accountID: accountID)) == expected("""
        [{
            "id": "00000000-0000-0000-0000-000000000001",
            "owner_id": "AAAAAAAA-0000-0000-0000-000000000000",
            "local_owner_id": "BBBBBBBB-0000-0000-0000-000000000000",
            "created_at": "2026-12-01T01:00:00.000Z",
            "updated_at": "2026-12-01T02:00:00.000Z",
            "deleted_at": "2026-12-01T03:00:00.000Z",
            "day": "2026-12-05",
            "day_type": "free"
        }]
        """))
        #expect(try body(SyncDayOverrideRow(dayOverrideRecord(), accountID: accountID)) == expected("""
        [{
            "id": "00000000-0000-0000-0000-000000000001",
            "owner_id": "AAAAAAAA-0000-0000-0000-000000000000",
            "local_owner_id": "BBBBBBBB-0000-0000-0000-000000000000",
            "created_at": "2026-12-01T01:00:00.000Z",
            "updated_at": "2026-12-01T02:00:00.000Z",
            "deleted_at": null,
            "day": "2026-12-05",
            "day_type": "free"
        }]
        """))
    }

    @Test func pauseRow() throws {
        let full = pauseRecord(deletedAt: hour(3), reasonRaw: "sick", coversAllHabits: false, habitIDs: [id(2), id(3)])
        #expect(try body(SyncPauseRow(full, accountID: accountID)) == expected("""
        [{
            "id": "00000000-0000-0000-0000-000000000001",
            "owner_id": "AAAAAAAA-0000-0000-0000-000000000000",
            "local_owner_id": "BBBBBBBB-0000-0000-0000-000000000000",
            "created_at": "2026-12-01T01:00:00.000Z",
            "updated_at": "2026-12-01T02:00:00.000Z",
            "deleted_at": "2026-12-01T03:00:00.000Z",
            "first_day": "2026-12-10",
            "last_day": "2026-12-12",
            "reason": "sick",
            "covers_all_habits": false,
            "habit_ids": ["00000000-0000-0000-0000-000000000002", "00000000-0000-0000-0000-000000000003"]
        }]
        """))
        #expect(try body(SyncPauseRow(pauseRecord(), accountID: accountID)) == expected("""
        [{
            "id": "00000000-0000-0000-0000-000000000001",
            "owner_id": "AAAAAAAA-0000-0000-0000-000000000000",
            "local_owner_id": "BBBBBBBB-0000-0000-0000-000000000000",
            "created_at": "2026-12-01T01:00:00.000Z",
            "updated_at": "2026-12-01T02:00:00.000Z",
            "deleted_at": null,
            "first_day": "2026-12-10",
            "last_day": "2026-12-12",
            "reason": null,
            "covers_all_habits": true,
            "habit_ids": []
        }]
        """))
    }

    @Test func skipRow() throws {
        #expect(try body(SyncSkipRow(skipRecord(deletedAt: hour(3)), accountID: accountID)) == expected("""
        [{
            "id": "00000000-0000-0000-0000-000000000001",
            "owner_id": "AAAAAAAA-0000-0000-0000-000000000000",
            "local_owner_id": "BBBBBBBB-0000-0000-0000-000000000000",
            "created_at": "2026-12-01T01:00:00.000Z",
            "updated_at": "2026-12-01T02:00:00.000Z",
            "deleted_at": "2026-12-01T03:00:00.000Z",
            "habit_id": "00000000-0000-0000-0000-000000000002",
            "day": "2026-11-30",
            "skipped_at": "2026-12-01T04:00:00.000Z"
        }]
        """))
        #expect(try body(SyncSkipRow(skipRecord(), accountID: accountID)) == expected("""
        [{
            "id": "00000000-0000-0000-0000-000000000001",
            "owner_id": "AAAAAAAA-0000-0000-0000-000000000000",
            "local_owner_id": "BBBBBBBB-0000-0000-0000-000000000000",
            "created_at": "2026-12-01T01:00:00.000Z",
            "updated_at": "2026-12-01T02:00:00.000Z",
            "deleted_at": null,
            "habit_id": "00000000-0000-0000-0000-000000000002",
            "day": "2026-11-30",
            "skipped_at": "2026-12-01T04:00:00.000Z"
        }]
        """))
    }

    @Test func settingsRow() throws {
        let withDayStart = export(workDays: [2, 3, 6], dayStartMinutes: 240)
        #expect(try body(SyncSettingsRow(withDayStart, accountID: accountID, updatedAt: hour(6))) == expected("""
        [{
            "owner_id": "AAAAAAAA-0000-0000-0000-000000000000",
            "updated_at": "2026-12-01T06:00:00.000Z",
            "work_days": [2, 3, 6],
            "day_start_minutes": 240
        }]
        """))
        let withoutDayStart = export(workDays: [], dayStartMinutes: nil)
        #expect(try body(SyncSettingsRow(withoutDayStart, accountID: accountID, updatedAt: hour(6))) == expected("""
        [{
            "owner_id": "AAAAAAAA-0000-0000-0000-000000000000",
            "updated_at": "2026-12-01T06:00:00.000Z",
            "work_days": [],
            "day_start_minutes": 0
        }]
        """))
    }

    @Test func tableNames() {
        #expect(SyncAnchorRow.table == "anchors")
        #expect(SyncHabitRow.table == "habits")
        #expect(SyncCompletionRow.table == "completions")
        #expect(SyncDayOverrideRow.table == "day_overrides")
        #expect(SyncPauseRow.table == "pauses")
        #expect(SyncSkipRow.table == "skips")
        #expect(SyncSettingsRow.table == "settings")
    }

    // MARK: Batches

    @Test func rowsWithDifferentNilFieldsHaveTheSameKeys() throws {
        var onlyWhy = emptyHabitRecord()
        onlyWhy.why = "Calm"
        var onlyAnchor = emptyHabitRecord()
        onlyAnchor.anchorID = id(2)
        let habits = try objects([onlyWhy, onlyAnchor].map { SyncHabitRow($0, accountID: accountID) })
        #expect(habits.count == 2)
        #expect(Set(habits[0].keys) == Set(habits[1].keys))
        #expect(habits[0]["why"] as? String == "Calm")
        #expect(habits[0]["anchor_id"] is NSNull)
        #expect(habits[1]["why"] is NSNull)
        #expect(habits[1]["anchor_id"] as? String == id(2).uuidString)

        let completions = try objects([
            SyncCompletionRow(completionRecord(deletedAt: hour(3)), accountID: accountID),
            SyncCompletionRow(completionRecord(habitID: id(2)), accountID: accountID)
        ])
        #expect(Set(completions[0].keys) == Set(completions[1].keys))
    }

    @Test func noRowsGiveAnEmptyArray() throws {
        #expect(String(decoding: try SyncHabitRow.requestBody(for: []), as: UTF8.self) == "[]")
    }

    @Test func datesAreUTCToTheMillisecond() throws {
        var record = anchorRecord(deletedAt: hour(3).addingTimeInterval(0.7502))
        record.createdAt = hour(1).addingTimeInterval(0.1234)
        let object = try #require(try objects([SyncAnchorRow(record, accountID: accountID)]).first)
        #expect(object["created_at"] as? String == "2026-12-01T01:00:00.123Z")
        // An optional date is written the same way.
        #expect(object["deleted_at"] as? String == "2026-12-01T03:00:00.750Z")

        // The export file writes the same text for the same date.
        var file = export(workDays: [], dayStartMinutes: nil)
        file.exportedAt = record.createdAt
        #expect(String(decoding: try file.encoded(), as: UTF8.self).contains("\"2026-12-01T01:00:00.123Z\""))
    }

    // MARK: Reading the server's rows

    /// A server row with every key shared by the record tables, `deleted_at`
    /// as given, and `rest` after them.
    func serverRow(deletedAt: String, _ rest: String) -> Data {
        Data("""
        [{
            "id": "00000000-0000-0000-0000-000000000001",
            "owner_id": "aaaaaaaa-0000-0000-0000-000000000000",
            "local_owner_id": "bbbbbbbb-0000-0000-0000-000000000000",
            "created_at": "2026-12-01T01:00:00+00:00",
            "updated_at": "2026-12-01T02:00:00+00:00",
            "deleted_at": \(deletedAt),
            "synced_at": "2026-12-25T09:34:30.268546+00:00",
            \(rest)
        }]
        """.utf8)
    }

    let deleted = "\"2026-12-01T03:00:00+00:00\""

    @Test func anchorRowsFromTheServer() throws {
        let rest = #""name": "Before shower", "sort_order": 4"#
        #expect(try SyncDownload.decode(serverRow(deletedAt: deleted, rest))
            == [SyncAnchorRow(anchorRecord(deletedAt: hour(3)), accountID: accountID)])
        #expect(try SyncDownload.decode(serverRow(deletedAt: "null", rest))
            == [SyncAnchorRow(anchorRecord(), accountID: accountID)])
    }

    @Test func habitRowsFromTheServer() throws {
        #expect(try SyncDownload.decode(serverRow(deletedAt: deleted, """
            "name": "Stretch", "why": "Back pain", "schedule_kind": "weekdays", "weekdays": [2, 4, 6],
            "times_per_week": 3, "skip_on_free_days": true, "anchor_id": "00000000-0000-0000-0000-000000000002",
            "reminder_minutes": 420, "second_chance_anchor_id": "00000000-0000-0000-0000-000000000003",
            "second_chance_minutes": 540, "window_end_minutes": 1260, "reminder_level": "persistent",
            "routine_order": 7, "past_rules": "\(escapedPastRules)"
            """)) == [SyncHabitRow(fullHabitRecord(), accountID: accountID)])
        #expect(try SyncDownload.decode(serverRow(deletedAt: "null", """
            "name": "Read", "why": null, "schedule_kind": "daily", "weekdays": [], "times_per_week": null,
            "skip_on_free_days": false, "anchor_id": null, "reminder_minutes": null,
            "second_chance_anchor_id": null, "second_chance_minutes": null, "window_end_minutes": null,
            "reminder_level": "logOnly", "routine_order": 0, "past_rules": ""
            """)) == [SyncHabitRow(emptyHabitRecord(), accountID: accountID)])
    }

    @Test func completionRowsFromTheServer() throws {
        let rest = #""completed_at": "2026-12-01T04:00:00+00:00", "day": "2026-11-30", "slot": "secondChance""#
        #expect(try SyncDownload.decode(
            serverRow(deletedAt: deleted, #""habit_id": "00000000-0000-0000-0000-000000000002", "# + rest)
        ) == [SyncCompletionRow(completionRecord(deletedAt: hour(3), habitID: id(2)), accountID: accountID)])
        #expect(try SyncDownload.decode(serverRow(deletedAt: "null", #""habit_id": null, "# + rest))
            == [SyncCompletionRow(completionRecord(), accountID: accountID)])
    }

    @Test func dayOverrideRowsFromTheServer() throws {
        let rest = #""day": "2026-12-05", "day_type": "free""#
        #expect(try SyncDownload.decode(serverRow(deletedAt: deleted, rest))
            == [SyncDayOverrideRow(dayOverrideRecord(deletedAt: hour(3)), accountID: accountID)])
        #expect(try SyncDownload.decode(serverRow(deletedAt: "null", rest))
            == [SyncDayOverrideRow(dayOverrideRecord(), accountID: accountID)])
    }

    @Test func pauseRowsFromTheServer() throws {
        let days = #""first_day": "2026-12-10", "last_day": "2026-12-12", "#
        #expect(try SyncDownload.decode(serverRow(deletedAt: deleted, days + """
            "reason": "sick", "covers_all_habits": false,
            "habit_ids": ["00000000-0000-0000-0000-000000000002", "00000000-0000-0000-0000-000000000003"]
            """)) == [SyncPauseRow(
                pauseRecord(deletedAt: hour(3), reasonRaw: "sick", coversAllHabits: false, habitIDs: [id(2), id(3)]),
                accountID: accountID
            )])
        #expect(try SyncDownload.decode(
            serverRow(deletedAt: "null", days + #""reason": null, "covers_all_habits": true, "habit_ids": []"#)
        ) == [SyncPauseRow(pauseRecord(), accountID: accountID)])
    }

    @Test func skipRowsFromTheServer() throws {
        let rest = #""habit_id": "00000000-0000-0000-0000-000000000002", "day": "2026-11-30", "#
            + #""skipped_at": "2026-12-01T04:00:00+00:00""#
        #expect(try SyncDownload.decode(serverRow(deletedAt: deleted, rest))
            == [SyncSkipRow(skipRecord(deletedAt: hour(3)), accountID: accountID)])
        #expect(try SyncDownload.decode(serverRow(deletedAt: "null", rest))
            == [SyncSkipRow(skipRecord(), accountID: accountID)])
    }

    @Test func settingsRowsFromTheServer() throws {
        for (json, workDays) in [("[2, 3, 6]", [2, 3, 6]), ("[]", [])] {
            #expect(try SyncDownload.decode(Data("""
            [{
                "owner_id": "aaaaaaaa-0000-0000-0000-000000000000",
                "updated_at": "2026-12-01T06:00:00+00:00",
                "work_days": \(json),
                "day_start_minutes": 240,
                "synced_at": "2026-12-25T09:34:30.268546+00:00"
            }]
            """.utf8)) == [SyncSettingsRow(
                export(workDays: workDays, dayStartMinutes: 240), accountID: accountID, updatedAt: hour(6)
            )])
        }
    }

    // MARK: From a store

    @Test func rowsFromAStoreKeepRelationshipsAndSoftDeletes() throws {
        let store = AnchorStore(
            container: try AnchorPersistence.makeContainer(inMemory: true),
            ownerID: localOwnerID,
            dayStartMinutes: 180
        )
        let shower = try store.createAnchor(name: "Before shower", sortOrder: 0, now: hour(1))
        let coffee = try store.createAnchor(name: "With coffee", sortOrder: 1, now: hour(2))
        let habit = try store.createHabit(
            name: "Stretch", schedule: .daily, anchor: shower, secondChanceAnchor: coffee, now: hour(3)
        )
        let completion = try store.recordCompletion(of: habit, slot: .primary, at: hour(4), now: hour(4))
        try store.undo(completion, now: hour(5))
        try store.deleteHabit(habit, now: hour(6))
        let export = try store.dataExport(at: hour(7), workDays: [3, 2])

        let habitRow = try #require(try objects(export.habits.map { SyncHabitRow($0, accountID: accountID) }).first)
        #expect(habitRow["anchor_id"] as? String == shower.id.uuidString)
        #expect(habitRow["second_chance_anchor_id"] as? String == coffee.id.uuidString)
        #expect(habitRow["owner_id"] as? String == accountID.uuidString)
        #expect(habitRow["local_owner_id"] as? String == localOwnerID.uuidString)
        #expect(habitRow["deleted_at"] as? String == "2026-12-01T06:00:00.000Z")

        let completionRow = try #require(
            try objects(export.completions.map { SyncCompletionRow($0, accountID: accountID) }).first
        )
        #expect(completionRow["habit_id"] as? String == habit.id.uuidString)
        #expect(completionRow["deleted_at"] as? String == "2026-12-01T05:00:00.000Z")

        let settings = SyncSettingsRow(export, accountID: accountID, updatedAt: hour(8))
        #expect(settings.workDays == [2, 3])
        #expect(settings.dayStartMinutes == 180)
    }
}
