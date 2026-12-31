//
//  SyncRows.swift
//  Shared (Anchor app and AnchorWidgetExtension)
//
//  The values sent to the sync server and read back: one row type
//  per server table, each built from a record of a `DataExport`, and the
//  request body for a batch of them. Nothing here talks to a network.
//
//  The keys must match the server's columns exactly. The tables are created
//  by SQL run by hand, so a key changed here needs the column changed there
//  first; see "Sync" in CLAUDE.md.
//

import Foundation

/// One row of a server table. Every row of one type encodes the same keys,
/// whatever its values, because the server refuses a batch whose objects
/// differ in their keys.
///
/// The synthesized `Encodable` leaves the key of a nil optional out, so a row
/// with an optional property writes `encode(to:)` by hand, with `encode` for
/// every key and never `encodeIfPresent`: `encode` writes nil as JSON null.
///
/// Decoding ignores the columns the server adds, such as `synced_at`.
nonisolated protocol SyncRow: Codable, Equatable, Sendable {
    /// The server table the row belongs to.
    static var table: String { get }
    /// The account the row belongs to.
    var ownerID: UUID { get }
}

nonisolated extension SyncRow {
    /// The request body for a batch of rows: a JSON array with ISO 8601 dates
    /// in UTC with milliseconds, the format `DataExport.encoded()` writes.
    static func requestBody(for rows: [Self]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            var container = encoder.singleValueContainer()
            try container.encode(formatter.string(from: date))
        }
        return try encoder.encode(rows)
    }
}

// MARK: Rows

/// A row of `anchors`, from a `HabitAnchor`.
nonisolated struct SyncAnchorRow: SyncRow {
    static let table = "anchors"

    var id: UUID
    /// The signed-in account.
    var ownerID: UUID
    /// The record's own `ownerID`, made on the device before any account.
    var localOwnerID: UUID
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    var name: String
    var sortOrder: Int

    enum CodingKeys: String, CodingKey {
        case id
        case ownerID = "owner_id"
        case localOwnerID = "local_owner_id"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case name
        case sortOrder = "sort_order"
    }

    init(_ record: DataExport.AnchorRecord, accountID: UUID) {
        id = record.id
        ownerID = accountID
        localOwnerID = record.ownerID
        createdAt = record.createdAt
        updatedAt = record.updatedAt
        deletedAt = record.deletedAt
        name = record.name
        sortOrder = record.sortOrder
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(ownerID, forKey: .ownerID)
        try container.encode(localOwnerID, forKey: .localOwnerID)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encode(deletedAt, forKey: .deletedAt)
        try container.encode(name, forKey: .name)
        try container.encode(sortOrder, forKey: .sortOrder)
    }
}

/// A row of `habits`, from a `Habit`.
nonisolated struct SyncHabitRow: SyncRow {
    static let table = "habits"

    var id: UUID
    /// The signed-in account.
    var ownerID: UUID
    /// The record's own `ownerID`, made on the device before any account.
    var localOwnerID: UUID
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    var name: String
    var why: String?
    var scheduleKind: String
    var weekdays: [Int]
    var timesPerWeek: Int?
    var skipOnFreeDays: Bool
    var anchorID: UUID?
    var reminderMinutes: Int?
    var secondChanceAnchorID: UUID?
    var secondChanceMinutes: Int?
    var windowEndMinutes: Int?
    var reminderLevel: String
    /// 0 when the record has none, as in a file from before the routine order.
    var routineOrder: Int
    /// `Habit.pastRules` as it is stored: empty, never null, when the record
    /// has none, as in a file from before a changed schedule was kept.
    var pastRules: String

    enum CodingKeys: String, CodingKey {
        case id
        case ownerID = "owner_id"
        case localOwnerID = "local_owner_id"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case name
        case why
        case scheduleKind = "schedule_kind"
        case weekdays
        case timesPerWeek = "times_per_week"
        case skipOnFreeDays = "skip_on_free_days"
        case anchorID = "anchor_id"
        case reminderMinutes = "reminder_minutes"
        case secondChanceAnchorID = "second_chance_anchor_id"
        case secondChanceMinutes = "second_chance_minutes"
        case windowEndMinutes = "window_end_minutes"
        case reminderLevel = "reminder_level"
        case routineOrder = "routine_order"
        case pastRules = "past_rules"
    }

    init(_ record: DataExport.HabitRecord, accountID: UUID) {
        id = record.id
        ownerID = accountID
        localOwnerID = record.ownerID
        createdAt = record.createdAt
        updatedAt = record.updatedAt
        deletedAt = record.deletedAt
        name = record.name
        why = record.why
        scheduleKind = record.scheduleKindRaw
        weekdays = record.weekdays
        timesPerWeek = record.timesPerWeek
        skipOnFreeDays = record.skipOnFreeDays
        anchorID = record.anchorID
        reminderMinutes = record.reminderMinutes
        secondChanceAnchorID = record.secondChanceAnchorID
        secondChanceMinutes = record.secondChanceMinutes
        windowEndMinutes = record.windowEndMinutes
        reminderLevel = record.reminderLevelRaw
        routineOrder = record.routineOrder ?? 0
        pastRules = record.pastRules ?? ""
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(ownerID, forKey: .ownerID)
        try container.encode(localOwnerID, forKey: .localOwnerID)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encode(deletedAt, forKey: .deletedAt)
        try container.encode(name, forKey: .name)
        try container.encode(why, forKey: .why)
        try container.encode(scheduleKind, forKey: .scheduleKind)
        try container.encode(weekdays, forKey: .weekdays)
        try container.encode(timesPerWeek, forKey: .timesPerWeek)
        try container.encode(skipOnFreeDays, forKey: .skipOnFreeDays)
        try container.encode(anchorID, forKey: .anchorID)
        try container.encode(reminderMinutes, forKey: .reminderMinutes)
        try container.encode(secondChanceAnchorID, forKey: .secondChanceAnchorID)
        try container.encode(secondChanceMinutes, forKey: .secondChanceMinutes)
        try container.encode(windowEndMinutes, forKey: .windowEndMinutes)
        try container.encode(reminderLevel, forKey: .reminderLevel)
        try container.encode(routineOrder, forKey: .routineOrder)
        try container.encode(pastRules, forKey: .pastRules)
    }
}

/// A row of `completions`, from a `Completion`.
nonisolated struct SyncCompletionRow: SyncRow {
    static let table = "completions"

    var id: UUID
    /// The signed-in account.
    var ownerID: UUID
    /// The record's own `ownerID`, made on the device before any account.
    var localOwnerID: UUID
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    var habitID: UUID?
    var completedAt: Date
    /// A `DayKey` string.
    var day: String
    var slot: String

    enum CodingKeys: String, CodingKey {
        case id
        case ownerID = "owner_id"
        case localOwnerID = "local_owner_id"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case habitID = "habit_id"
        case completedAt = "completed_at"
        case day
        case slot
    }

    init(_ record: DataExport.CompletionRecord, accountID: UUID) {
        id = record.id
        ownerID = accountID
        localOwnerID = record.ownerID
        createdAt = record.createdAt
        updatedAt = record.updatedAt
        deletedAt = record.deletedAt
        habitID = record.habitID
        completedAt = record.completedAt
        day = record.day
        slot = record.slotRaw
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(ownerID, forKey: .ownerID)
        try container.encode(localOwnerID, forKey: .localOwnerID)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encode(deletedAt, forKey: .deletedAt)
        try container.encode(habitID, forKey: .habitID)
        try container.encode(completedAt, forKey: .completedAt)
        try container.encode(day, forKey: .day)
        try container.encode(slot, forKey: .slot)
    }
}

/// A row of `day_overrides`, from a `DayOverride`.
nonisolated struct SyncDayOverrideRow: SyncRow {
    static let table = "day_overrides"

    var id: UUID
    /// The signed-in account.
    var ownerID: UUID
    /// The record's own `ownerID`, made on the device before any account.
    var localOwnerID: UUID
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    /// A `DayKey` string.
    var day: String
    var dayType: String

    enum CodingKeys: String, CodingKey {
        case id
        case ownerID = "owner_id"
        case localOwnerID = "local_owner_id"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case day
        case dayType = "day_type"
    }

    init(_ record: DataExport.DayOverrideRecord, accountID: UUID) {
        id = record.id
        ownerID = accountID
        localOwnerID = record.ownerID
        createdAt = record.createdAt
        updatedAt = record.updatedAt
        deletedAt = record.deletedAt
        day = record.day
        dayType = record.dayTypeRaw
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(ownerID, forKey: .ownerID)
        try container.encode(localOwnerID, forKey: .localOwnerID)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encode(deletedAt, forKey: .deletedAt)
        try container.encode(day, forKey: .day)
        try container.encode(dayType, forKey: .dayType)
    }
}

/// A row of `pauses`, from a `HabitPause`.
nonisolated struct SyncPauseRow: SyncRow {
    static let table = "pauses"

    var id: UUID
    /// The signed-in account.
    var ownerID: UUID
    /// The record's own `ownerID`, made on the device before any account.
    var localOwnerID: UUID
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    /// `DayKey` strings.
    var firstDay: String
    var lastDay: String
    var reason: String?
    var coversAllHabits: Bool
    var habitIDs: [UUID]

    enum CodingKeys: String, CodingKey {
        case id
        case ownerID = "owner_id"
        case localOwnerID = "local_owner_id"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case firstDay = "first_day"
        case lastDay = "last_day"
        case reason
        case coversAllHabits = "covers_all_habits"
        case habitIDs = "habit_ids"
    }

    init(_ record: DataExport.PauseRecord, accountID: UUID) {
        id = record.id
        ownerID = accountID
        localOwnerID = record.ownerID
        createdAt = record.createdAt
        updatedAt = record.updatedAt
        deletedAt = record.deletedAt
        firstDay = record.firstDay
        lastDay = record.lastDay
        reason = record.reasonRaw
        coversAllHabits = record.coversAllHabits
        habitIDs = record.habitIDs
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(ownerID, forKey: .ownerID)
        try container.encode(localOwnerID, forKey: .localOwnerID)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encode(deletedAt, forKey: .deletedAt)
        try container.encode(firstDay, forKey: .firstDay)
        try container.encode(lastDay, forKey: .lastDay)
        try container.encode(reason, forKey: .reason)
        try container.encode(coversAllHabits, forKey: .coversAllHabits)
        try container.encode(habitIDs, forKey: .habitIDs)
    }
}

/// A row of `skips`, from a `HabitSkip`.
nonisolated struct SyncSkipRow: SyncRow {
    static let table = "skips"

    var id: UUID
    /// The signed-in account.
    var ownerID: UUID
    /// The record's own `ownerID`, made on the device before any account.
    var localOwnerID: UUID
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    var habitID: UUID
    /// A `DayKey` string.
    var day: String
    var skippedAt: Date

    enum CodingKeys: String, CodingKey {
        case id
        case ownerID = "owner_id"
        case localOwnerID = "local_owner_id"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case habitID = "habit_id"
        case day
        case skippedAt = "skipped_at"
    }

    init(_ record: DataExport.SkipRecord, accountID: UUID) {
        id = record.id
        ownerID = accountID
        localOwnerID = record.ownerID
        createdAt = record.createdAt
        updatedAt = record.updatedAt
        deletedAt = record.deletedAt
        habitID = record.habitID
        day = record.day
        skippedAt = record.skippedAt
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(ownerID, forKey: .ownerID)
        try container.encode(localOwnerID, forKey: .localOwnerID)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encode(deletedAt, forKey: .deletedAt)
        try container.encode(habitID, forKey: .habitID)
        try container.encode(day, forKey: .day)
        try container.encode(skippedAt, forKey: .skippedAt)
    }
}

/// The account's one row of `settings`: the work days and the day start,
/// which the app keeps in UserDefaults rather than in a record.
nonisolated struct SyncSettingsRow: SyncRow {
    static let table = "settings"

    /// The signed-in account.
    var ownerID: UUID
    var updatedAt: Date
    /// `Calendar` weekday numbers (1 = Sunday ... 7 = Saturday), ascending.
    var workDays: [Int]
    /// Minutes after midnight; 0 when the export has no day start.
    var dayStartMinutes: Int

    enum CodingKeys: String, CodingKey {
        case ownerID = "owner_id"
        case updatedAt = "updated_at"
        case workDays = "work_days"
        case dayStartMinutes = "day_start_minutes"
    }

    init(_ export: DataExport, accountID: UUID, updatedAt: Date) {
        ownerID = accountID
        self.updatedAt = updatedAt
        workDays = export.workDays
        dayStartMinutes = export.dayStartMinutes ?? 0
    }
}
