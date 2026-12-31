//
//  DataExport.swift
//  Shared (Anchor app and AnchorWidgetExtension)
//
//  The Habits screen's "Export data": one JSON file holding every record in
//  the store, so the data on the phone can be saved somewhere else.
//

import Foundation
import SwiftData

/// Everything in the store, as the export file holds it: the work days and
/// every record of every model in `AnchorPersistence.schema`, soft-deleted
/// ones included. Relationships are written as the related record's id.
///
/// Each record type mirrors its model's stored properties under the same
/// names, so a later import can rebuild the models from it.
nonisolated struct DataExport: Codable, Equatable, Sendable {
    /// The format this code writes. A later change to the file's shape
    /// raises it, so an import can tell old files from new.
    static let currentFormatVersion = 1

    var formatVersion: Int
    var exportedAt: Date
    /// `Calendar` weekday numbers (1 = Sunday ... 7 = Saturday), ascending.
    var workDays: [Int]
    /// When a day starts, as minutes after midnight. Files written before
    /// the day start was exported have no value here.
    var dayStartMinutes: Int? = nil
    var habits: [HabitRecord]
    var anchors: [AnchorRecord]
    var completions: [CompletionRecord]
    var dayOverrides: [DayOverrideRecord]
    var pauses: [PauseRecord]
    /// Files written before the skip button existed have no value here.
    var skips: [SkipRecord]? = nil

    struct HabitRecord: Codable, Equatable, Sendable {
        var id: UUID
        var ownerID: UUID
        var createdAt: Date
        var updatedAt: Date
        var deletedAt: Date?
        var name: String
        var why: String?
        var scheduleKindRaw: String
        var weekdays: [Int]
        var timesPerWeek: Int?
        var skipOnFreeDays: Bool
        var anchorID: UUID?
        var reminderMinutes: Int?
        var secondChanceAnchorID: UUID?
        var secondChanceMinutes: Int?
        var windowEndMinutes: Int?
        var reminderLevelRaw: String
        /// Optional so a file written before the routine order existed still
        /// decodes; such a file has no value here.
        var routineOrder: Int? = nil
        /// `Habit.pastRules` as it is stored. Files written before a changed
        /// schedule was kept have no value here.
        var pastRules: String? = nil
    }

    struct AnchorRecord: Codable, Equatable, Sendable {
        var id: UUID
        var ownerID: UUID
        var createdAt: Date
        var updatedAt: Date
        var deletedAt: Date?
        var name: String
        var sortOrder: Int
    }

    struct CompletionRecord: Codable, Equatable, Sendable {
        var id: UUID
        var ownerID: UUID
        var createdAt: Date
        var updatedAt: Date
        var deletedAt: Date?
        var habitID: UUID?
        var completedAt: Date
        var day: String
        var slotRaw: String
    }

    struct DayOverrideRecord: Codable, Equatable, Sendable {
        var id: UUID
        var ownerID: UUID
        var createdAt: Date
        var updatedAt: Date
        var deletedAt: Date?
        var day: String
        var dayTypeRaw: String
    }

    struct PauseRecord: Codable, Equatable, Sendable {
        var id: UUID
        var ownerID: UUID
        var createdAt: Date
        var updatedAt: Date
        var deletedAt: Date?
        var firstDay: String
        var lastDay: String
        var reasonRaw: String?
        var coversAllHabits: Bool
        var habitIDs: [UUID]
    }

    struct SkipRecord: Codable, Equatable, Sendable {
        var id: UUID
        var ownerID: UUID
        var createdAt: Date
        var updatedAt: Date
        var deletedAt: Date?
        var habitID: UUID
        var day: String
        var skippedAt: Date
    }

    // MARK: Encoding

    /// The file's bytes: pretty-printed JSON with sorted keys and ISO 8601
    /// dates with milliseconds.
    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(Self.dateFormatter(fractionalSeconds: true).string(from: date))
        }
        return try encoder.encode(self)
    }

    /// Reads a file `encoded()` wrote. Dates with or without fractional
    /// seconds are accepted.
    static func decoded(from data: Data) throws -> DataExport {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            if let date = dateFormatter(fractionalSeconds: true).date(from: text)
                ?? dateFormatter(fractionalSeconds: false).date(from: text) {
                return date
            }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not an ISO 8601 date: \(text)")
        }
        return try decoder.decode(DataExport.self, from: data)
    }

    private static func dateFormatter(fractionalSeconds: Bool) -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = fractionalSeconds
            ? [.withInternetDateTime, .withFractionalSeconds]
            : [.withInternetDateTime]
        return formatter
    }

    // MARK: File name

    /// "Anchor export 2026-12-12.json", with the local day of `date`.
    static func fileName(for date: Date, calendar: Calendar = .current) -> String {
        "Anchor export \(DayKey.string(for: date, calendar: calendar)).json"
    }

    // MARK: Last export

    private static let lastExportKey = "lastDataExport"

    /// When the data was last exported, kept in the App Group's UserDefaults,
    /// or nil if it never was.
    static func lastExportDate(defaults: UserDefaults? = UserDefaults(suiteName: OwnerID.appGroup)) -> Date? {
        (defaults ?? .standard).object(forKey: lastExportKey) as? Date
    }

    static func recordExport(at date: Date, defaults: UserDefaults? = UserDefaults(suiteName: OwnerID.appGroup)) {
        (defaults ?? .standard).set(date, forKey: lastExportKey)
    }

    /// The "Export data" row's value text: the date of the last export, such
    /// as "Dec 12, 2026", or "Never".
    static func lastExportLabel(_ date: Date?, calendar: Calendar = .current, locale: Locale = .current) -> String {
        guard let date else { return "Never" }
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, calendar: calendar)
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }
}

extension AnchorStore {
    /// Every record in the store, soft-deleted ones included, with the work
    /// days and the store's day start. Records are in creation order, ties broken by id, so exporting
    /// an unchanged store twice gives the same records. Changes nothing in
    /// the store.
    func dataExport(at now: Date = .now, workDays: Set<Int> = WorkDays.current()) throws -> DataExport {
        DataExport(
            formatVersion: DataExport.currentFormatVersion,
            exportedAt: now,
            workDays: workDays.sorted(),
            dayStartMinutes: dayClock.dayStartMinutes,
            habits: try allRecords(Habit.self).map {
                DataExport.HabitRecord(
                    id: $0.id,
                    ownerID: $0.ownerID,
                    createdAt: $0.createdAt,
                    updatedAt: $0.updatedAt,
                    deletedAt: $0.deletedAt,
                    name: $0.name,
                    why: $0.why,
                    scheduleKindRaw: $0.scheduleKindRaw,
                    weekdays: $0.weekdays,
                    timesPerWeek: $0.timesPerWeek,
                    skipOnFreeDays: $0.skipOnFreeDays,
                    anchorID: $0.anchor?.id,
                    reminderMinutes: $0.reminderMinutes,
                    secondChanceAnchorID: $0.secondChanceAnchor?.id,
                    secondChanceMinutes: $0.secondChanceMinutes,
                    windowEndMinutes: $0.windowEndMinutes,
                    reminderLevelRaw: $0.reminderLevelRaw,
                    routineOrder: $0.routineOrder,
                    pastRules: $0.pastRules
                )
            },
            anchors: try allRecords(HabitAnchor.self).map {
                DataExport.AnchorRecord(
                    id: $0.id,
                    ownerID: $0.ownerID,
                    createdAt: $0.createdAt,
                    updatedAt: $0.updatedAt,
                    deletedAt: $0.deletedAt,
                    name: $0.name,
                    sortOrder: $0.sortOrder
                )
            },
            completions: try allRecords(Completion.self).map {
                DataExport.CompletionRecord(
                    id: $0.id,
                    ownerID: $0.ownerID,
                    createdAt: $0.createdAt,
                    updatedAt: $0.updatedAt,
                    deletedAt: $0.deletedAt,
                    habitID: $0.habit?.id,
                    completedAt: $0.completedAt,
                    day: $0.day,
                    slotRaw: $0.slotRaw
                )
            },
            dayOverrides: try allRecords(DayOverride.self).map {
                DataExport.DayOverrideRecord(
                    id: $0.id,
                    ownerID: $0.ownerID,
                    createdAt: $0.createdAt,
                    updatedAt: $0.updatedAt,
                    deletedAt: $0.deletedAt,
                    day: $0.day,
                    dayTypeRaw: $0.dayTypeRaw
                )
            },
            pauses: try allRecords(HabitPause.self).map {
                DataExport.PauseRecord(
                    id: $0.id,
                    ownerID: $0.ownerID,
                    createdAt: $0.createdAt,
                    updatedAt: $0.updatedAt,
                    deletedAt: $0.deletedAt,
                    firstDay: $0.firstDay,
                    lastDay: $0.lastDay,
                    reasonRaw: $0.reasonRaw,
                    coversAllHabits: $0.coversAllHabits,
                    habitIDs: $0.habitIDs
                )
            },
            skips: try allRecords(HabitSkip.self).map {
                DataExport.SkipRecord(
                    id: $0.id,
                    ownerID: $0.ownerID,
                    createdAt: $0.createdAt,
                    updatedAt: $0.updatedAt,
                    deletedAt: $0.deletedAt,
                    habitID: $0.habitID,
                    day: $0.day,
                    skippedAt: $0.skippedAt
                )
            }
        )
    }

    /// The export file's bytes, from `dataExport(at:workDays:)`.
    func exportData(at now: Date = .now, workDays: Set<Int> = WorkDays.current()) throws -> Data {
        try dataExport(at: now, workDays: workDays).encoded()
    }
}
