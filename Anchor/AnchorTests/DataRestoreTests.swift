//
//  DataRestoreTests.swift
//  AnchorTests
//

import Foundation
import Testing
@testable import Anchor

@MainActor
struct DataRestoreTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    func makeStore(dayStartMinutes: Int = 0) throws -> AnchorStore {
        AnchorStore(
            container: try AnchorPersistence.makeContainer(inMemory: true),
            ownerID: UUID(),
            calendar: calendar,
            dayStartMinutes: dayStartMinutes
        )
    }

    func makeDefaults() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: "DataRestoreTests-\(UUID().uuidString)"))
    }

    /// A time on a day of December 2026.
    func date(_ day: Int, hour: Int = 12, minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    /// A store holding one of everything: two anchors, a live habit and a
    /// deleted one, a live completion and an undone one, a day override, a
    /// cleared day override and a pause.
    func filledStore(dayStartMinutes: Int = 0) throws -> AnchorStore {
        let store = try makeStore(dayStartMinutes: dayStartMinutes)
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
        try store.setDayType(.routine, for: "2026-12-06", now: date(3, hour: 14))
        try store.clearDayOverride(for: "2026-12-06", now: date(3, hour: 15))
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

    /// The file `store` exports, read back from its bytes.
    func file(of store: AnchorStore, workDays: Set<Int> = [2, 3, 4]) throws -> DataExport {
        try DataExport.decoded(from: try store.exportData(at: date(5), workDays: workDays))
    }

    /// `export` with every record's owner set to `ownerID`, so exports of
    /// two stores can be compared.
    func owned(by ownerID: UUID, _ export: DataExport) -> DataExport {
        var export = export
        export.exportedAt = .distantPast
        for index in export.habits.indices { export.habits[index].ownerID = ownerID }
        for index in export.anchors.indices { export.anchors[index].ownerID = ownerID }
        for index in export.completions.indices { export.completions[index].ownerID = ownerID }
        for index in export.dayOverrides.indices { export.dayOverrides[index].ownerID = ownerID }
        for index in export.pauses.indices { export.pauses[index].ownerID = ownerID }
        return export
    }

    // MARK: Round trip

    @Test func restoringIntoAnEmptyStoreGivesTheSameRecords() throws {
        let source = try filledStore()
        let original = try file(of: source)
        let target = try makeStore()
        let summary = try target.restore(original, settings: try makeDefaults())
        #expect(summary.anchors == DataRestore.Counts(added: 2))
        #expect(summary.habits == DataRestore.Counts(added: 2))
        #expect(summary.completions == DataRestore.Counts(added: 2))
        #expect(summary.dayOverrides == DataRestore.Counts(added: 2))
        #expect(summary.pauses == DataRestore.Counts(added: 1))
        #expect(summary.totalAdded == 9)

        let restored = try file(of: target)
        #expect(restored.completions.allSatisfy { $0.ownerID == target.ownerID })
        #expect(owned(by: source.ownerID, restored) == owned(by: source.ownerID, original))
        // Reads see the restored records as the source store's reads do.
        #expect(try target.habits().map(\.name) == ["Stretch"])
        #expect(try target.habits().first?.anchor?.name == "Before shower")
        #expect(try target.habits().first?.secondChanceAnchor?.name == "With coffee")
        #expect(try target.completions(on: "2026-12-02").count == 1)
        #expect(try target.dayOverride(for: "2026-12-05")?.dayType == .free)
        #expect(try target.dayOverride(for: "2026-12-06") == nil)
    }

    @Test func restoringTheSameFileTwiceAddsNothingTheSecondTime() throws {
        let original = try file(of: try filledStore())
        let target = try makeStore()
        try target.restore(original, settings: try makeDefaults())
        let first = try file(of: target)
        let summary = try target.restore(original, settings: try makeDefaults())
        #expect(summary.totalAdded == 0)
        #expect(summary.anchors == DataRestore.Counts(held: 2))
        #expect(summary.habits == DataRestore.Counts(held: 2))
        #expect(summary.completions == DataRestore.Counts(held: 2))
        #expect(summary.dayOverrides == DataRestore.Counts(held: 2))
        #expect(summary.pauses == DataRestore.Counts(held: 1))
        #expect(!summary.takesSettings)
        #expect(try file(of: target) == first)
    }

    @Test func pastRulesRestoreAsTheyAreInTheFile() throws {
        let source = try filledStore()
        let stretch = try #require(try source.habits().first)
        try source.updateHabit(
            stretch, name: "Stretch", why: nil, schedule: .daily, skipOnFreeDays: false, anchor: nil,
            reminderMinutes: nil, secondChanceAnchor: nil, secondChanceMinutes: nil, windowEndMinutes: nil,
            reminderLevel: .gentle, now: date(4)
        )
        var original = try file(of: source)
        // One this build cannot read, on the deleted habit.
        original.habits[1].pastRules = "of a later build"

        let target = try makeStore()
        try target.restore(original, settings: try makeDefaults())
        #expect(try target.allRecords(Habit.self).map(\.pastRules) == [stretch.pastRules, "of a later build"])
        let restored = try #require(try target.habits().first)
        #expect(restored.schedule == .daily)
        #expect(restored.rule(on: "2026-12-03") == HabitRule(schedule: .weekdays([2, 4, 6]), skipOnFreeDays: true))
    }

    @Test func aFileWithoutDayStartOrRoutineOrderRestores() throws {
        let source = try filledStore()
        let text = String(decoding: try source.exportData(at: date(5), workDays: [2]), as: UTF8.self)
            .split(separator: "\n")
            .filter { line in !["routineOrder", "dayStartMinutes", "pastRules"].contains { line.contains("\"\($0)\"") } }
            .joined(separator: "\n")
        let old = try DataExport.decoded(from: Data(text.utf8))
        #expect(old.dayStartMinutes == nil)
        #expect(old.habits.allSatisfy { $0.routineOrder == nil && $0.pastRules == nil })

        let target = try makeStore()
        let defaults = try makeDefaults()
        let summary = try target.restore(old, settings: defaults)
        #expect(summary.habits.added == 2)
        #expect(try target.allRecords(Habit.self).allSatisfy { $0.routineOrder == 0 && $0.pastRules == "" })
        #expect(defaults.object(forKey: "dayStartMinutes") == nil)
        #expect(WorkDays.current(defaults: defaults) == [2])
    }

    // MARK: Held records

    @Test func aHeldRecordIsLeftAsItIsWhateverTheFileSays() throws {
        let store = try filledStore()
        var changed = try file(of: store)
        changed.habits[0].name = "Changed"
        changed.habits[0].deletedAt = date(4)
        changed.anchors[0].sortOrder = 9
        changed.completions[0].day = "2026-12-20"
        changed.dayOverrides[0].dayTypeRaw = "routine"
        changed.pauses[0].lastDay = "2026-12-30"
        let before = try file(of: store)
        let summary = try store.restore(changed, settings: try makeDefaults())
        #expect(summary.totalAdded == 0)
        #expect(try file(of: store) == before)
        #expect(try store.habits().map(\.name) == ["Stretch"])
    }

    @Test func aSoftDeletedHeldRecordStaysDeleted() throws {
        let store = try filledStore()
        var revived = try file(of: store)
        for index in revived.habits.indices { revived.habits[index].deletedAt = nil }
        for index in revived.completions.indices { revived.completions[index].deletedAt = nil }
        let summary = try store.restore(revived, settings: try makeDefaults())
        #expect(summary.habits == DataRestore.Counts(held: 2))
        #expect(summary.completions == DataRestore.Counts(held: 2))
        let read = try #require(try store.allRecords(Habit.self).first { $0.name == "Read" })
        #expect(read.deletedAt == date(3))
        #expect(try store.allRecords(Completion.self).filter { $0.deletedAt != nil }.count == 1)
    }

    // MARK: Skip rules

    @Test func aCompletionWhoseHabitIsNowhereIsSkipped() throws {
        let source = try filledStore()
        var orphaned = try file(of: source)
        let lostHabit = UUID()
        orphaned.completions[0].id = UUID()
        orphaned.completions[0].habitID = lostHabit
        orphaned.completions[1].id = UUID()
        orphaned.completions[1].habitID = nil
        let target = try makeStore()
        let summary = try target.restore(orphaned, settings: try makeDefaults())
        #expect(summary.completions == DataRestore.Counts(skipped: 2))
        #expect(try target.allRecords(Completion.self).isEmpty)
    }

    @Test func aCompletionJoinsAHabitAlreadyInTheStore() throws {
        let store = try filledStore()
        let stretch = try #require(try store.habits().first)
        var file = try file(of: store)
        file.completions = [DataExport.CompletionRecord(
            id: UUID(), ownerID: UUID(), createdAt: date(8), updatedAt: date(8), deletedAt: nil,
            habitID: stretch.id, completedAt: date(8), day: "2026-12-08", slotRaw: "secondChance"
        )]
        let summary = try store.restore(file, settings: try makeDefaults())
        #expect(summary.completions == DataRestore.Counts(added: 1))
        let added = try #require(try store.liveCompletion(of: stretch, on: "2026-12-08"))
        #expect(added.slot == .secondChance)
        #expect(added.ownerID == store.ownerID)
    }

    @Test func aLiveCompletionForAHabitAndDayWithALiveOneIsSkipped() throws {
        let store = try filledStore()
        let stretch = try #require(try store.habits().first)
        var file = try file(of: store)
        let duplicate = DataExport.CompletionRecord(
            id: UUID(), ownerID: UUID(), createdAt: date(2), updatedAt: date(2), deletedAt: nil,
            habitID: stretch.id, completedAt: date(2, hour: 20), day: "2026-12-02", slotRaw: "primary"
        )
        var undoneDuplicate = duplicate
        undoneDuplicate.id = UUID()
        undoneDuplicate.deletedAt = date(2, hour: 21)
        file.completions = [duplicate, undoneDuplicate]
        let summary = try store.restore(file, settings: try makeDefaults())
        #expect(summary.completions == DataRestore.Counts(added: 1, skipped: 1))
        #expect(try store.completions(on: "2026-12-02").count == 1)
        #expect(try store.allRecords(Completion.self).contains { $0.id == undoneDuplicate.id })
    }

    @Test func aLiveDayOverrideForADayWithALiveOneIsSkipped() throws {
        let store = try filledStore()
        var file = try file(of: store)
        file.dayOverrides = [
            // 2026-12-05 has a live override; 2026-12-06 only a cleared one.
            DataExport.DayOverrideRecord(id: UUID(), ownerID: UUID(), createdAt: date(5), updatedAt: date(5), deletedAt: nil, day: "2026-12-05", dayTypeRaw: "routine"),
            DataExport.DayOverrideRecord(id: UUID(), ownerID: UUID(), createdAt: date(5), updatedAt: date(5), deletedAt: nil, day: "2026-12-06", dayTypeRaw: "free"),
        ]
        let summary = try store.restore(file, settings: try makeDefaults())
        #expect(summary.dayOverrides == DataRestore.Counts(added: 1, skipped: 1))
        #expect(try store.dayOverride(for: "2026-12-05")?.dayType == .free)
        #expect(try store.dayOverride(for: "2026-12-06")?.dayType == .free)
    }

    @Test func aLivePauseOverlappingALivePauseIsSkipped() throws {
        let store = try filledStore()
        var file = try file(of: store)
        func pause(_ first: String, _ last: String, deleted: Bool = false) -> DataExport.PauseRecord {
            DataExport.PauseRecord(
                id: UUID(), ownerID: UUID(), createdAt: date(6), updatedAt: date(6), deletedAt: deleted ? date(7) : nil,
                firstDay: first, lastDay: last, reasonRaw: nil, coversAllHabits: true, habitIDs: []
            )
        }
        // The store's live pause runs from 2026-12-10 to 2026-12-12.
        file.pauses = [
            pause("2026-12-12", "2026-12-14"),
            pause("2026-12-08", "2026-12-10"),
            pause("2026-12-01", "2026-12-20", deleted: true),
            pause("2026-12-13", "2026-12-15"),
            pause("2026-12-01", "2026-12-09"),
        ]
        let summary = try store.restore(file, settings: try makeDefaults())
        #expect(summary.pauses == DataRestore.Counts(added: 3, skipped: 2))
        #expect(try store.pauses().map(\.firstDay) == ["2026-12-01", "2026-12-10", "2026-12-13"])
    }

    // MARK: Skips

    func skipRecord(_ habitID: UUID, _ day: String, deleted: Bool = false) -> DataExport.SkipRecord {
        DataExport.SkipRecord(
            id: UUID(), ownerID: UUID(), createdAt: date(8, hour: 8), updatedAt: date(8, hour: 9),
            deletedAt: deleted ? date(8, hour: 9) : nil, habitID: habitID, day: day, skippedAt: date(8, hour: 7)
        )
    }

    @Test func skipsRestoreIntoAnEmptyStoreAndOnlyOnce() throws {
        let source = try filledStore()
        let stretch = try #require(try source.habits().first)
        try source.skip(habitID: stretch.id, at: date(4, hour: 8))
        let original = try file(of: source)
        let record = try #require(original.skips?.first)

        let target = try makeStore()
        let summary = try target.restore(original, settings: try makeDefaults())
        #expect(summary.skips == DataRestore.Counts(added: 1))
        #expect(summary.totalAdded == 10)
        #expect(summary.takesSettings)
        let restored = try #require(try target.skips(on: "2026-12-04").first)
        #expect(restored.id == record.id)
        #expect(restored.habitID == stretch.id)
        #expect(restored.skippedAt == record.skippedAt)
        #expect(restored.createdAt == record.createdAt)
        #expect(restored.updatedAt == record.updatedAt)
        #expect(restored.ownerID == target.ownerID)

        let again = try target.restore(original, settings: try makeDefaults())
        #expect(again.skips == DataRestore.Counts(held: 1))
        #expect(again.totalAdded == 0)
    }

    @Test func aSkipIsAddedOnlyForAKnownHabitWithNoLiveSkipThatDay() throws {
        let store = try filledStore()
        let stretch = try #require(try store.habits().first)
        let held = try #require(try store.skip(habitID: stretch.id, at: date(4, hour: 8)))
        var file = try file(of: store)
        let duplicate = skipRecord(stretch.id, "2026-12-04")
        let undoneDuplicate = skipRecord(stretch.id, "2026-12-04", deleted: true)
        let otherDay = skipRecord(stretch.id, "2026-12-08")
        let orphan = skipRecord(UUID(), "2026-12-08")
        file.skips = [duplicate, undoneDuplicate, otherDay, orphan]

        let summary = try store.restore(file, settings: try makeDefaults())
        #expect(summary.skips == DataRestore.Counts(added: 2, skipped: 2))
        #expect(try store.skips(on: "2026-12-04").map(\.id) == [held.id])
        #expect(try store.skips(on: "2026-12-08").map(\.id) == [otherDay.id])
        #expect(Set(try store.allRecords(HabitSkip.self).map(\.id)) == [held.id, undoneDuplicate.id, otherDay.id])
    }

    @Test func aFileWithNoSkipsRestoresAndLeavesTheStoresSkips() throws {
        let store = try filledStore()
        let stretch = try #require(try store.habits().first)
        try store.skip(habitID: stretch.id, at: date(4, hour: 8))
        var old = try file(of: store)
        old.skips = nil
        let summary = try store.restore(old, settings: try makeDefaults())
        #expect(summary.skips == DataRestore.Counts())
        #expect(summary.totalAdded == 0)
        #expect(try store.skips(on: "2026-12-04").count == 1)
    }

    // MARK: Failure

    struct Boom: Error {}

    @Test func aThrownErrorLeavesTheStoreAsItWas() throws {
        let original = try file(of: try filledStore())
        let target = try filledStore()
        let before = try file(of: target)
        let defaults = try makeDefaults()
        #expect(throws: Boom.self) {
            try target.restore(original, settings: defaults, beforeSave: { throw Boom() })
        }
        #expect(try file(of: target) == before)

        let empty = try makeStore()
        #expect(throws: Boom.self) {
            try empty.restore(original, settings: defaults, beforeSave: { throw Boom() })
        }
        #expect(try empty.allRecords(Habit.self).isEmpty)
        #expect(try empty.allRecords(HabitAnchor.self).isEmpty)
        #expect(try empty.allRecords(Completion.self).isEmpty)
        #expect(try empty.allRecords(DayOverride.self).isEmpty)
        #expect(try empty.allRecords(HabitPause.self).isEmpty)
        #expect(defaults.object(forKey: "workDays") == nil)
        // The rolled-back store takes the same file afterwards.
        #expect(try empty.restore(original, settings: defaults).totalAdded == 9)
    }

    @Test func aNewerFormatIsRefused() throws {
        var newer = try file(of: try filledStore())
        newer.formatVersion = DataExport.currentFormatVersion + 1
        let target = try makeStore()
        let defaults = try makeDefaults()
        let expected = DataRestore.RestoreError.newerFormat(found: DataExport.currentFormatVersion + 1, supported: DataExport.currentFormatVersion)
        #expect(throws: expected) { try target.restorePreview(of: newer) }
        #expect(throws: expected) { try target.restore(newer, settings: defaults) }
        #expect(try target.allRecords(Habit.self).isEmpty)
        #expect(defaults.object(forKey: "workDays") == nil)
    }

    // MARK: Settings

    @Test func onlyAnEmptyStoreTakesTheSettings() throws {
        let original = try file(of: try filledStore(dayStartMinutes: 4 * 60), workDays: [1, 7])
        #expect(original.dayStartMinutes == 240)

        let empty = try makeStore()
        let emptyDefaults = try makeDefaults()
        #expect(try empty.restore(original, settings: emptyDefaults).takesSettings)
        #expect(WorkDays.current(defaults: emptyDefaults) == [1, 7])
        #expect(DayClock.storedDayStart(defaults: emptyDefaults) == 240)

        let used = try makeStore()
        try used.createAnchor(name: "Bed", sortOrder: 0, now: date(1))
        let usedDefaults = try makeDefaults()
        WorkDays.save([2, 3], defaults: usedDefaults)
        DayClock.saveDayStart(60, defaults: usedDefaults)
        let summary = try used.restore(original, settings: usedDefaults)
        #expect(!summary.takesSettings)
        #expect(summary.habits.added == 2)
        #expect(WorkDays.current(defaults: usedDefaults) == [2, 3])
        #expect(DayClock.storedDayStart(defaults: usedDefaults) == 60)
    }

    @Test func aStoreWithOnlyDeletedRecordsIsNotEmpty() throws {
        let store = try makeStore()
        let habit = try store.createHabit(name: "Gone", now: date(1))
        try store.deleteHabit(habit, now: date(2))
        let preview = try store.restorePreview(of: try file(of: try filledStore()))
        #expect(!preview.takesSettings)
    }

    // MARK: Preview

    @Test func thePreviewMatchesWhatTheRestoreDoes() throws {
        let store = try filledStore()
        var file = try file(of: try filledStore())
        // Mix in held records, a skipped completion and a skipped override.
        let held = try self.file(of: store)
        file.anchors += held.anchors
        file.habits += held.habits
        file.completions.append(DataExport.CompletionRecord(
            id: UUID(), ownerID: UUID(), createdAt: date(2), updatedAt: date(2), deletedAt: nil,
            habitID: held.habits[0].id, completedAt: date(2), day: "2026-12-02", slotRaw: "primary"
        ))
        file.dayOverrides.append(DataExport.DayOverrideRecord(
            id: UUID(), ownerID: UUID(), createdAt: date(5), updatedAt: date(5), deletedAt: nil, day: "2026-12-05", dayTypeRaw: "routine"
        ))
        let before = try self.file(of: store)
        let preview = try store.restorePreview(of: file)
        #expect(try self.file(of: store) == before)
        let summary = try store.restore(file, settings: try makeDefaults())
        #expect(summary == preview)
        #expect(preview.anchors == DataRestore.Counts(added: 2, held: 2))
        #expect(preview.habits == DataRestore.Counts(added: 2, held: 2))
        #expect(preview.completions == DataRestore.Counts(added: 2, skipped: 1))
        // The file's own 2026-12-05 override overlaps the store's too.
        #expect(preview.dayOverrides == DataRestore.Counts(added: 1, skipped: 2))
        #expect(preview.pauses == DataRestore.Counts(skipped: 1))
        #expect(try store.allRecords(Habit.self).count == 4)
    }

    // MARK: Live counts

    @Test func theSummaryCountsOnlyLiveHabitsAndCheckOffs() throws {
        let summary = try makeStore().restorePreview(of: try file(of: try filledStore()))
        // The file holds a deleted habit and an undone check-off.
        #expect(summary.habits.added == 2)
        #expect(summary.liveHabitsAdded == 1)
        #expect(summary.completions.added == 2)
        #expect(summary.liveCompletionsAdded == 1)
    }

    // MARK: Wording

    @Test func theConfirmationNamesLiveHabitsAndCheckOffs() {
        var summary = DataRestore.Summary()
        summary.habits = DataRestore.Counts(added: 6)
        summary.completions = DataRestore.Counts(added: 215)
        summary.anchors = DataRestore.Counts(added: 2)
        summary.liveHabitsAdded = 5
        summary.liveCompletionsAdded = 212
        #expect(DataRestore.confirmationMessage(for: summary) == "Adds 5 habits and 212 check-offs.")
    }

    @Test func theConfirmationUsesSingularsAndOnlyNonZeroCounts() {
        var summary = DataRestore.Summary()
        summary.habits = DataRestore.Counts(added: 1)
        summary.completions = DataRestore.Counts(added: 1)
        summary.liveHabitsAdded = 1
        summary.liveCompletionsAdded = 1
        #expect(DataRestore.confirmationMessage(for: summary) == "Adds 1 habit and 1 check-off.")

        summary.liveHabitsAdded = 0
        #expect(DataRestore.confirmationMessage(for: summary) == "Adds 1 check-off.")

        summary.liveHabitsAdded = 1
        summary.liveCompletionsAdded = 0
        #expect(DataRestore.confirmationMessage(for: summary) == "Adds 1 habit.")
    }

    @Test func aRestoreOfOnlyDeletedOrOtherRecordsCountsRecords() {
        var summary = DataRestore.Summary()
        summary.habits = DataRestore.Counts(added: 1)
        summary.completions = DataRestore.Counts(added: 1)
        summary.pauses = DataRestore.Counts(added: 1)
        #expect(DataRestore.confirmationMessage(for: summary) == "Adds 3 records.")

        summary = DataRestore.Summary()
        summary.anchors = DataRestore.Counts(added: 1)
        #expect(DataRestore.confirmationMessage(for: summary) == "Adds 1 record.")
    }

    @Test func theConfirmationAddsHeldSkippedAndSettingsWhenTheyApply() {
        var summary = DataRestore.Summary()
        summary.habits = DataRestore.Counts(added: 5, held: 4)
        summary.completions = DataRestore.Counts(added: 212, held: 10, skipped: 1)
        summary.dayOverrides = DataRestore.Counts(skipped: 1)
        summary.liveHabitsAdded = 5
        summary.liveCompletionsAdded = 212
        summary.takesSettings = true
        #expect(DataRestore.confirmationMessage(for: summary) == "Adds 5 habits and 212 check-offs."
            + " 14 records already on this phone stay as they are."
            + " 2 records could not be added."
            + " Also restores your work days and day start.")

        summary.habits = DataRestore.Counts(added: 5, held: 1)
        summary.completions = DataRestore.Counts(added: 212, skipped: 1)
        summary.dayOverrides = DataRestore.Counts()
        summary.takesSettings = false
        #expect(DataRestore.confirmationMessage(for: summary) == "Adds 5 habits and 212 check-offs."
            + " 1 record already on this phone stays as it is."
            + " 1 record could not be added.")
    }

    @Test func aRestoreThatAddsNothingSaysSo() {
        var summary = DataRestore.Summary()
        summary.habits = DataRestore.Counts(held: 3, skipped: 1)
        #expect(DataRestore.confirmationMessage(for: summary) == "Everything in this backup is already on this phone.")
    }

    @Test func theCompletedMessageIsInThePastTense() {
        var summary = DataRestore.Summary()
        summary.habits = DataRestore.Counts(added: 5, held: 4)
        summary.completions = DataRestore.Counts(added: 212, held: 10, skipped: 2)
        summary.liveHabitsAdded = 5
        summary.liveCompletionsAdded = 212
        summary.takesSettings = true
        #expect(DataRestore.completedMessage(for: summary) == "Added 5 habits and 212 check-offs."
            + " 14 records already on this phone stayed as they were."
            + " 2 records could not be added."
            + " Also restored your work days and day start.")

        summary = DataRestore.Summary()
        summary.habits = DataRestore.Counts(added: 1, held: 1)
        summary.liveHabitsAdded = 1
        #expect(DataRestore.completedMessage(for: summary) == "Added 1 habit. 1 record already on this phone stayed as it was.")

        summary = DataRestore.Summary()
        summary.pauses = DataRestore.Counts(added: 2)
        #expect(DataRestore.completedMessage(for: summary) == "Added 2 records.")
    }

    @Test func theTitleNamesTheBackupsDay() {
        let title = DataRestore.backupTitle(exportedAt: date(20, hour: 23), calendar: calendar, locale: Locale(identifier: "en_US"))
        #expect(title == "Backup from Dec 20, 2026")
    }

    @Test func eachErrorHasItsText() {
        #expect(DataRestore.RestoreError.notABackup.localizedDescription == "This file is not an Anchor backup.")
        #expect(DataRestore.RestoreError.newerFormat(found: 2, supported: 1).localizedDescription
            == "This backup is from a newer version of Anchor. Update the app and try again.")
    }

    // MARK: Reading a file

    func temporaryFile(_ data: Data) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DataRestoreTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("Anchor backup 2026-12-05.json")
        try data.write(to: url)
        return url
    }

    @Test func aBackupFileIsReadAndDecoded() throws {
        let store = try filledStore()
        let url = try temporaryFile(try store.exportData(at: date(5), workDays: [2, 3, 4]))
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        #expect(try BackupReader.read(url) == file(of: store))
    }

    @Test func aFileThatDoesNotDecodeIsNotABackup() throws {
        let url = try temporaryFile(Data(#"{"name": "shopping list"}"#.utf8))
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        #expect(throws: DataRestore.RestoreError.notABackup) { try BackupReader.read(url) }
        #expect(throws: DataRestore.RestoreError.notABackup) { try DataRestore.decodeBackup(Data("not json".utf8)) }
    }

    @Test func aNewerFileThatDoesNotDecodeIsANewerFormat() throws {
        let data = Data(#"{"formatVersion": \#(DataExport.currentFormatVersion + 1), "records": []}"#.utf8)
        let expected = DataRestore.RestoreError.newerFormat(found: DataExport.currentFormatVersion + 1, supported: DataExport.currentFormatVersion)
        #expect(throws: expected) { try DataRestore.decodeBackup(data) }
    }

    @Test func aNewerFileThatDecodesIsRefusedByThePreview() throws {
        var newer = try file(of: try filledStore())
        newer.formatVersion = DataExport.currentFormatVersion + 1
        let url = try temporaryFile(try newer.encoded())
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let read = try BackupReader.read(url)
        #expect(throws: DataRestore.RestoreError.self) { try makeStore().restorePreview(of: read) }
    }
}
