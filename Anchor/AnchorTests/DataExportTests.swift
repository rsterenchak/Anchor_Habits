//
//  DataExportTests.swift
//  AnchorTests
//

import Foundation
import Testing
@testable import Anchor

@MainActor
struct DataExportTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    func makeStore() throws -> AnchorStore {
        AnchorStore(
            container: try AnchorPersistence.makeContainer(inMemory: true),
            ownerID: UUID(),
            calendar: calendar
        )
    }

    /// A time on a day of December 2026.
    func date(_ day: Int, hour: Int = 12, minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    /// A store holding one of everything: two anchors, a live habit and a
    /// deleted one, a live completion and an undone one, a day override
    /// and a pause.
    func filledStore() throws -> AnchorStore {
        let store = try makeStore()
        let shower = try store.createAnchor(name: "Before shower", sortOrder: 0, now: date(1, hour: 8))
        let coffee = try store.createAnchor(name: "With coffee", sortOrder: 1, now: date(1, hour: 9))
        let stretch = try store.createHabit(
            name: "Stretch",
            why: "Back pain",
            schedule: .weekdays([2, 4, 6]),
            skipOnFreeDays: true,
            anchor: shower,
            reminderMinutes: 7 * 60,
            secondChanceAnchor: coffee,
            secondChanceMinutes: 9 * 60,
            reminderLevel: .persistent,
            now: date(1, hour: 10)
        )
        let read = try store.createHabit(name: "Read", schedule: .timesPerWeek(3), now: date(1, hour: 11))
        try store.recordCompletion(of: stretch, slot: .primary, at: date(2, hour: 7), now: date(2, hour: 7))
        let undone = try store.recordCompletion(of: read, slot: .window, at: date(2, hour: 8), now: date(2, hour: 8))
        try store.undo(undone, now: date(2, hour: 9))
        try store.deleteHabit(read, now: date(3))
        try store.setDayType(.free, for: "2026-12-05", now: date(3, hour: 13))
        try store.setPause(
            firstDay: "2026-12-10",
            lastDay: "2026-12-12",
            reason: .sick,
            coversAllHabits: false,
            habitIDs: [stretch.id],
            now: date(4)
        )
        return store
    }

    @Test func fileDecodesBackToTheSameValues() throws {
        let store = try filledStore()
        let export = try store.dataExport(at: date(5, hour: 18, minute: 30), workDays: [6, 2, 3])
        let decoded = try DataExport.decoded(from: try export.encoded())
        #expect(decoded == export)
        #expect(decoded.formatVersion == 1)
        #expect(decoded.exportedAt == date(5, hour: 18, minute: 30))
        #expect(decoded.workDays == [2, 3, 6])
        #expect(decoded.habits.count == 2)
        #expect(decoded.anchors.map(\.name) == ["Before shower", "With coffee"])
        #expect(decoded.completions.count == 2)
    }

    @Test func fileKeepsSubsecondDates() throws {
        let store = try makeStore()
        let now = Date(timeIntervalSinceReferenceDate: 819_000_000.25)
        try store.createAnchor(name: "Bed", sortOrder: 0, now: now)
        let export = try store.dataExport(at: now, workDays: [])
        #expect(try DataExport.decoded(from: try export.encoded()) == export)
    }

    @Test func fileHasSortedKeysAndISODates() throws {
        let store = try makeStore()
        let text = String(decoding: try store.exportData(at: date(5), workDays: [2]), as: UTF8.self)
        let keys = ["anchors", "completions", "dayOverrides", "exportedAt", "formatVersion", "habits", "pauses", "workDays"]
        let positions = keys.map { text.range(of: "\"\($0)\"")!.lowerBound }
        #expect(positions == positions.sorted())
        #expect(text.contains("\"exportedAt\" : \"2026-12-05T17:00:00.000Z\""))
    }

    @Test func softDeletedRecordsAreIncluded() throws {
        let export = try filledStore().dataExport(at: date(5), workDays: [])
        let read = try #require(export.habits.first { $0.name == "Read" })
        #expect(read.deletedAt == date(3))
        #expect(read.scheduleKindRaw == "timesPerWeek")
        #expect(read.timesPerWeek == 3)
        let undone = try #require(export.completions.first { $0.habitID == read.id })
        #expect(undone.deletedAt == date(2, hour: 9))
        #expect(undone.slotRaw == "window")
    }

    @Test func relationshipsAreWrittenAsIDs() throws {
        let store = try filledStore()
        let export = try store.dataExport(at: date(5), workDays: [])
        let stretch = try #require(try store.habits().first { $0.name == "Stretch" })
        let record = try #require(export.habits.first { $0.id == stretch.id })
        let shower = try #require(export.anchors.first { $0.name == "Before shower" })
        let coffee = try #require(export.anchors.first { $0.name == "With coffee" })
        #expect(record.anchorID == shower.id)
        #expect(record.secondChanceAnchorID == coffee.id)
        #expect(record.why == "Back pain")
        #expect(record.weekdays == [2, 4, 6])
        #expect(record.skipOnFreeDays)
        #expect(record.reminderMinutes == 420)
        #expect(record.secondChanceMinutes == 540)
        #expect(record.reminderLevelRaw == "persistent")
        let completion = try #require(export.completions.first { $0.deletedAt == nil })
        #expect(completion.habitID == stretch.id)
        #expect(completion.day == "2026-12-02")
        #expect(completion.completedAt == date(2, hour: 7))
        #expect(completion.ownerID == store.ownerID)
    }

    @Test func pauseAndDayOverrideAreIncluded() throws {
        let store = try filledStore()
        let export = try store.dataExport(at: date(5), workDays: [])
        let stretch = try #require(try store.habits().first { $0.name == "Stretch" })
        let pause = try #require(export.pauses.first)
        #expect(export.pauses.count == 1)
        #expect(pause.firstDay == "2026-12-10")
        #expect(pause.lastDay == "2026-12-12")
        #expect(pause.reasonRaw == "sick")
        #expect(!pause.coversAllHabits)
        #expect(pause.habitIDs == [stretch.id])
        let override = try #require(export.dayOverrides.first)
        #expect(export.dayOverrides.count == 1)
        #expect(override.day == "2026-12-05")
        #expect(override.dayTypeRaw == "free")
    }

    @Test func exportingTwiceGivesTheSameRecords() throws {
        let store = try filledStore()
        let first = try store.dataExport(at: date(5), workDays: [2, 3])
        let second = try store.dataExport(at: date(6), workDays: [2, 3])
        #expect(first.habits == second.habits)
        #expect(first.anchors == second.anchors)
        #expect(first.completions == second.completions)
        #expect(first.dayOverrides == second.dayOverrides)
        #expect(first.pauses == second.pauses)
        // Exporting changes nothing in the store.
        #expect(try store.habits().map(\.updatedAt) == [date(1, hour: 10)])
    }

    @Test func dayStartIsWrittenAndOptional() throws {
        let store = AnchorStore(
            container: try AnchorPersistence.makeContainer(inMemory: true),
            ownerID: UUID(),
            calendar: calendar,
            dayStartMinutes: 4 * 60
        )
        let export = try store.dataExport(at: date(5), workDays: [])
        #expect(export.dayStartMinutes == 240)
        #expect(export.formatVersion == 1)
        let text = String(decoding: try export.encoded(), as: UTF8.self)
        #expect(text.contains("\"dayStartMinutes\" : 240"))
        let old = text.split(separator: "\n").filter { !$0.contains("dayStartMinutes") }.joined(separator: "\n")
        #expect(try DataExport.decoded(from: Data(old.utf8)).dayStartMinutes == nil)
    }

    @Test func pastRulesAreWrittenAsStoredAndOptional() throws {
        let store = try filledStore()
        let stretch = try #require(try store.habits().first)
        try store.updateHabit(
            stretch, name: "Stretch", why: nil, schedule: .daily, skipOnFreeDays: false, anchor: nil,
            reminderMinutes: nil, secondChanceAnchor: nil, secondChanceMinutes: nil, windowEndMinutes: nil,
            reminderLevel: .gentle, now: date(4)
        )

        let export = try store.dataExport(at: date(5), workDays: [])
        #expect(export.formatVersion == 1)
        #expect(stretch.pastRules.contains("2026-12-04"))
        #expect(export.habits.map(\.pastRules) == [stretch.pastRules, ""])
        #expect(try DataExport.decoded(from: try export.encoded()) == export)

        // A file written before past rules were kept has no such key.
        var json = try #require(try JSONSerialization.jsonObject(with: try export.encoded()) as? [String: Any])
        var habits = try #require(json["habits"] as? [[String: Any]])
        for index in habits.indices { #expect(habits[index].removeValue(forKey: "pastRules") != nil) }
        json["habits"] = habits
        let old = try DataExport.decoded(from: try JSONSerialization.data(withJSONObject: json))
        #expect(old.habits.map(\.pastRules) == [nil, nil])
        #expect(old.habits.map(\.id) == export.habits.map(\.id))
    }

    @Test func skipsAreWrittenAndOptional() throws {
        let store = try filledStore()
        let stretch = try #require(try store.habits().first)
        let undone = try #require(try store.skip(habitID: stretch.id, at: date(4, hour: 8)))
        try store.unskip(undone, now: date(4, hour: 9))
        let skip = try #require(try store.skip(habitID: stretch.id, at: date(4, hour: 10)))

        let export = try store.dataExport(at: date(5), workDays: [])
        #expect(export.formatVersion == 1)
        #expect(export.skips?.map(\.id) == [undone.id, skip.id])
        #expect(export.skips?.map(\.deletedAt) == [date(4, hour: 9), nil])
        let record = try #require(export.skips?.last)
        #expect(record.habitID == stretch.id)
        #expect(record.day == "2026-12-04")
        #expect(record.skippedAt == date(4, hour: 10))
        #expect(record.ownerID == store.ownerID)
        #expect(try DataExport.decoded(from: try export.encoded()) == export)

        // A file written before skips existed has no such key.
        var json = try #require(try JSONSerialization.jsonObject(with: try export.encoded()) as? [String: Any])
        #expect(json.removeValue(forKey: "skips") != nil)
        let old = try DataExport.decoded(from: try JSONSerialization.data(withJSONObject: json))
        #expect(old.skips == nil)
        #expect(old.habits == export.habits)
    }

    @Test func fileName() {
        #expect(DataExport.fileName(for: date(12, hour: 23), calendar: calendar) == "Anchor export 2026-12-12.json")
    }

    @Test func lastExportDateIsRemembered() throws {
        let defaults = try #require(UserDefaults(suiteName: "DataExportTests-\(UUID().uuidString)"))
        #expect(DataExport.lastExportDate(defaults: defaults) == nil)
        DataExport.recordExport(at: date(12), defaults: defaults)
        #expect(DataExport.lastExportDate(defaults: defaults) == date(12))
    }

    @Test func lastExportLabel() {
        let locale = Locale(identifier: "en_US")
        #expect(DataExport.lastExportLabel(nil, calendar: calendar, locale: locale) == "Never")
        #expect(DataExport.lastExportLabel(date(12, hour: 23), calendar: calendar, locale: locale) == "Dec 12, 2026")
    }
}
