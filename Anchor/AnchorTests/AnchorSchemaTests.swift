//
//  AnchorSchemaTests.swift
//  AnchorTests
//

import Foundation
import SwiftData
import Testing
@testable import Anchor

/// Opens stores on disk, in a temporary folder, the way the app's own store
/// is opened: with `AnchorSchemaV1` and `AnchorMigrationPlan`.
@MainActor
struct AnchorSchemaTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    let ownerID = UUID()

    /// Runs `body` with the URL of a store file in a new temporary folder,
    /// and removes the folder afterwards.
    func withStoreURL(_ body: (URL) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("AnchorSchemaTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await body(folder.appendingPathComponent("Anchor.store"))
    }

    /// Runs `body` with a container, then waits until the container is gone,
    /// so the next open reads the file and not objects still in memory. The
    /// main run loop can hold a container for a moment after a save.
    func withContainer<Result>(
        _ makeContainer: () throws -> ModelContainer,
        _ body: (ModelContainer) throws -> Result
    ) async throws -> Result {
        weak var released: ModelContainer?
        let result = try autoreleasepool {
            let container = try makeContainer()
            released = container
            return try body(container)
        }
        for _ in 0..<500 where released != nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        let isReleased = released == nil
        #expect(isReleased)
        return result
    }

    /// `withContainer`, with an `AnchorStore` over the container.
    func withStore<Result>(
        _ makeContainer: () throws -> ModelContainer,
        _ body: (AnchorStore) throws -> Result
    ) async throws -> Result {
        try await withContainer(makeContainer) { container in
            try body(AnchorStore(container: container, ownerID: ownerID, calendar: calendar, dayStartMinutes: 0))
        }
    }

    /// The container as `makeContainer` built it before the schema had a
    /// version: a plain list of types and no migration plan.
    func unversionedContainer(at url: URL) throws -> ModelContainer {
        let schema = Schema([Habit.self, HabitAnchor.self, Completion.self, DayOverride.self, HabitPause.self])
        let configuration = ModelConfiguration("Anchor", schema: schema, url: url)
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    /// A time on a day of December 2026.
    func date(_ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    func export(_ store: AnchorStore) throws -> DataExport {
        try store.dataExport(at: date(20), workDays: [2, 3, 4])
    }

    /// Every field of every record of the five models the schema had before
    /// `HabitSkip`, as text. `dataExport` cannot read a container without
    /// `HabitSkip`.
    func fiveModelRecords(_ store: AnchorStore) throws -> [String: [[String]]] {
        func row(_ values: Any?...) -> [String] { values.map { String(describing: $0) } }
        return [
            "habits": try store.allRecords(Habit.self).map {
                row($0.id, $0.ownerID, $0.createdAt, $0.updatedAt, $0.deletedAt)
                    + row($0.name, $0.why, $0.scheduleKindRaw, $0.weekdays, $0.timesPerWeek, $0.skipOnFreeDays)
                    + row($0.anchor?.id, $0.reminderMinutes, $0.secondChanceAnchor?.id, $0.secondChanceMinutes)
                    + row($0.windowEndMinutes, $0.reminderLevelRaw, $0.routineOrder, $0.pastRules)
            },
            "anchors": try store.allRecords(HabitAnchor.self).map {
                row($0.id, $0.ownerID, $0.createdAt, $0.updatedAt, $0.deletedAt, $0.name, $0.sortOrder)
            },
            "completions": try store.allRecords(Completion.self).map {
                row($0.id, $0.ownerID, $0.createdAt, $0.updatedAt, $0.deletedAt)
                    + row($0.habit?.id, $0.completedAt, $0.day, $0.slotRaw)
            },
            "dayOverrides": try store.allRecords(DayOverride.self).map {
                row($0.id, $0.ownerID, $0.createdAt, $0.updatedAt, $0.deletedAt, $0.day, $0.dayTypeRaw)
            },
            "pauses": try store.allRecords(HabitPause.self).map {
                row($0.id, $0.ownerID, $0.createdAt, $0.updatedAt, $0.deletedAt)
                    + row($0.firstDay, $0.lastDay, $0.reasonRaw, $0.coversAllHabits, $0.habitIDs)
            },
        ]
    }

    /// Writes records of every model: two anchors, a habit with every field
    /// set and both anchors, a soft-deleted habit, a live completion and an
    /// undone one, a day override and a pause.
    func fill(_ store: AnchorStore) throws {
        let shower = try store.createAnchor(name: "Before shower", sortOrder: 0, now: date(1, hour: 8))
        let coffee = try store.createAnchor(name: "With coffee", sortOrder: 1, now: date(1, hour: 9))
        let read = try store.createHabit(name: "Read", schedule: .timesPerWeek(3), now: date(1, hour: 10))
        let stretch = try store.createHabit(
            name: "Stretch",
            why: "Back pain",
            schedule: .weekdays([2, 4, 6]),
            skipOnFreeDays: true,
            anchor: shower,
            reminderMinutes: 7 * 60,
            secondChanceAnchor: coffee,
            secondChanceMinutes: 9 * 60,
            windowEndMinutes: 21 * 60,
            reminderLevel: .persistent,
            now: date(1, hour: 11)
        )
        try store.recordCompletion(of: stretch, slot: .secondChance, at: date(2, hour: 9), now: date(2, hour: 9))
        let undone = try store.recordCompletion(of: read, slot: .window, at: date(2, hour: 10), now: date(2, hour: 10))
        try store.undo(undone, now: date(2, hour: 11))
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
    }

    /// Checks the relationships of what `fill` wrote from both ends. An
    /// export holds only the habit's and the completion's end.
    func expectFilledRelationships(in store: AnchorStore) throws {
        let habits = try store.context.fetch(FetchDescriptor<Habit>())
        let stretch = try #require(habits.first { $0.name == "Stretch" })
        let read = try #require(habits.first { $0.name == "Read" })
        let anchors = try store.anchors()
        let shower = try #require(anchors.first { $0.name == "Before shower" })
        let coffee = try #require(anchors.first { $0.name == "With coffee" })

        #expect(stretch.anchor === shower)
        #expect(stretch.secondChanceAnchor === coffee)
        #expect(shower.habits.map(\.id) == [stretch.id])
        #expect(shower.secondChanceHabits.isEmpty)
        #expect(coffee.habits.isEmpty)
        #expect(coffee.secondChanceHabits.map(\.id) == [stretch.id])
        #expect(stretch.completions.contains { $0.day == "2026-12-02" && $0.habit === stretch })
        #expect(read.anchor == nil)
        #expect(read.completions.map(\.day) == ["2026-12-02"])
    }

    // MARK: The schema

    @Test func theContainerUsesVersionOneAndThePlan() throws {
        #expect(AnchorSchemaV1.versionIdentifier == Schema.Version(1, 0, 0))
        #expect(AnchorPersistence.schema.version == Schema.Version(1, 0, 0))
        #expect(
            Set(AnchorPersistence.schema.entities.map(\.name))
                == ["Habit", "HabitAnchor", "Completion", "DayOverride", "HabitPause", "HabitSkip"]
        )
        #expect(AnchorMigrationPlan.schemas.count == 1)
        #expect(AnchorMigrationPlan.stages.isEmpty)
        let container = try AnchorPersistence.makeContainer(inMemory: true)
        #expect(container.migrationPlan == AnchorMigrationPlan.self)
    }

    // MARK: Stores already on disk

    @Test func aStoreWrittenWithoutAVersionOpensUnchangedAndTakesWrites() async throws {
        try await withStoreURL { url in
            let original = try await withStore({ try unversionedContainer(at: url) }) { store in
                try fill(store)
                return try fiveModelRecords(store)
            }
            #expect(original.mapValues(\.count) == [
                "habits": 2, "anchors": 2, "completions": 2, "dayOverrides": 1, "pauses": 1,
            ])

            // Everything is there under version 1. Then write to every model.
            let changed = try await withStore({ try AnchorPersistence.makeContainer(storeURL: url) }) { store in
                #expect(try fiveModelRecords(store) == original)
                try expectFilledRelationships(in: store)

                let stretch = try #require(try store.habits().first)
                let bed = try store.appendAnchor(name: "In bed", now: date(14, hour: 8))
                let journal = try store.createHabit(name: "Journal", anchor: bed, now: date(14, hour: 9))
                try store.recordCompletion(of: stretch, slot: .primary, at: date(14, hour: 10), now: date(14, hour: 10))
                try store.recordCompletion(of: journal, slot: .primary, at: date(14, hour: 11), now: date(14, hour: 11))
                try store.setDayType(.routine, for: "2026-12-19", now: date(14, hour: 12))
                try store.setPause(
                    firstDay: "2026-12-16",
                    lastDay: "2026-12-18",
                    reason: .travelling,
                    coversAllHabits: true,
                    habitIDs: [],
                    now: date(14, hour: 13)
                )
                return try export(store)
            }
            #expect(changed.habits.count == 3)
            #expect(changed.anchors.count == 3)
            #expect(changed.completions.count == 4)
            #expect(changed.dayOverrides.count == 2)
            #expect(changed.pauses.count == 2)

            try await withStore({ try AnchorPersistence.makeContainer(storeURL: url) }) { store in
                #expect(try export(store) == changed)
                try expectFilledRelationships(in: store)
                let journal = try #require(try store.habits().first { $0.name == "Journal" })
                #expect(journal.anchor?.name == "In bed")
                #expect(journal.anchor?.habits.map(\.id) == [journal.id])
                #expect(journal.completions.map(\.day) == ["2026-12-14"])
            }
        }
    }

    /// Additions still need no new version: a store written before
    /// `Habit.routineOrder`, `Habit.pastRules` and `HabitPause` were added
    /// opens under version 1 with its records in place and the new properties
    /// at their defaults, and keeps what is then written to them. That
    /// holds for a store written with a version and a plan as well as for one
    /// written without.
    @Test(arguments: [false, true])
    func aStoreWrittenBeforeAnAdditionStillOpens(writtenWithPlan: Bool) async throws {
        try await withStoreURL { url in
            let habitID = UUID()
            try await withContainer({
                let schema = writtenWithPlan
                    ? Schema(versionedSchema: BeforeAdditions.self)
                    : Schema(BeforeAdditions.models)
                return try ModelContainer(
                    for: schema,
                    migrationPlan: writtenWithPlan ? BeforeAdditionsPlan.self : nil,
                    configurations: [ModelConfiguration("Anchor", schema: schema, url: url)]
                )
            }) { container in
                let context = container.mainContext
                let anchor = BeforeAdditions.HabitAnchor(name: "Before shower", ownerID: ownerID, now: date(1))
                context.insert(anchor)
                let habit = BeforeAdditions.Habit(id: habitID, name: "Stretch", ownerID: ownerID, now: date(1))
                context.insert(habit)
                habit.anchor = anchor
                let completion = BeforeAdditions.Completion(day: "2026-12-02", ownerID: ownerID, now: date(2))
                context.insert(completion)
                completion.habit = habit
                context.insert(DayOverride(day: "2026-12-05", dayType: .free, ownerID: ownerID, now: date(3)))
                try context.save()
            }

            try await withStore({ try AnchorPersistence.makeContainer(storeURL: url) }) { store in
                let habit = try #require(try store.habits().first)
                #expect(habit.id == habitID)
                #expect(habit.name == "Stretch")
                #expect(habit.weekdays == [2, 4])
                #expect(habit.routineOrder == 0)
                #expect(habit.pastRules == "")
                #expect(habit.rule(on: "2026-12-02") == HabitRule(schedule: .weekdays([2, 4]), skipOnFreeDays: false))
                try store.updateHabit(
                    habit, name: habit.name, why: nil, schedule: .daily, skipOnFreeDays: false, anchor: habit.anchor,
                    reminderMinutes: nil, secondChanceAnchor: nil, secondChanceMinutes: nil, windowEndMinutes: nil,
                    reminderLevel: .gentle, now: date(4)
                )
                #expect(habit.anchor?.name == "Before shower")
                #expect(habit.completions.map(\.day) == ["2026-12-02"])
                #expect(try store.dayOverride(for: "2026-12-05")?.dayType == .free)
                #expect(try store.context.fetchCount(FetchDescriptor<HabitPause>()) == 0)
                try store.setPause(
                    firstDay: "2026-12-10",
                    lastDay: "2026-12-12",
                    reason: nil,
                    coversAllHabits: true,
                    habitIDs: [],
                    now: date(4)
                )
            }
            try await withStore({ try AnchorPersistence.makeContainer(storeURL: url) }) { store throws in
                #expect(try store.habits().map(\.id) == [habitID])
                let habit = try #require(try store.habits().first)
                #expect(habit.schedule == .daily)
                #expect(habit.rule(on: "2026-12-03").schedule == .weekdays([2, 4]))
                #expect(try store.context.fetchCount(FetchDescriptor<HabitPause>()) == 1)
            }
        }
    }

    /// The store on the phone before the skip button: the five models as they
    /// are now, written under version 1.0.0 with a plan, or without either.
    /// It opens with every record in place and takes a skip.
    @Test(arguments: [false, true])
    func aStoreWrittenBeforeSkipsOpensUnchangedAndTakesASkip(writtenWithPlan: Bool) async throws {
        try await withStoreURL { url in
            let original = try await withStore({
                let schema = writtenWithPlan ? Schema(versionedSchema: BeforeSkips.self) : Schema(BeforeSkips.models)
                return try ModelContainer(
                    for: schema,
                    migrationPlan: writtenWithPlan ? BeforeSkipsPlan.self : nil,
                    configurations: [ModelConfiguration("Anchor", schema: schema, url: url)]
                )
            }) { store in
                try fill(store)
                return try fiveModelRecords(store)
            }
            #expect(original.mapValues(\.count) == [
                "habits": 2, "anchors": 2, "completions": 2, "dayOverrides": 1, "pauses": 1,
            ])

            let skipID = try await withStore({ try AnchorPersistence.makeContainer(storeURL: url) }) { store in
                #expect(try fiveModelRecords(store) == original)
                try expectFilledRelationships(in: store)
                #expect(try store.allRecords(HabitSkip.self).isEmpty)
                let stretch = try #require(try store.habits().first)
                return try #require(try store.skip(habitID: stretch.id, at: date(14))).id
            }
            try await withStore({ try AnchorPersistence.makeContainer(storeURL: url) }) { store in
                #expect(try fiveModelRecords(store) == original)
                try expectFilledRelationships(in: store)
                let skip = try #require(try store.skips(on: "2026-12-14").first)
                #expect(skip.id == skipID)
                #expect(skip.skippedAt == date(14))
                #expect(try store.habits().map(\.id) == [skip.habitID])
            }
        }
    }
}

/// The schema as it was before `HabitSkip` was added, with the live types of
/// the five models. `Habit` has gained `pastRules` since; `BeforeAdditions`
/// covers a store without it.
nonisolated enum BeforeSkips: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [Habit.self, HabitAnchor.self, Completion.self, DayOverride.self, HabitPause.self]
    }
}

nonisolated enum BeforeSkipsPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [BeforeSkips.self] }
    static var stages: [MigrationStage] { [] }
}

/// The stored properties of the habit models as they were on 2026-12-11,
/// before `Habit.routineOrder` and `HabitPause` were added. The nested types
/// have the same entity names as the live ones.
nonisolated enum BeforeAdditions: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [Habit.self, HabitAnchor.self, Completion.self, DayOverride.self]
    }

    @Model
    nonisolated final class Habit {
        @Attribute(.unique) var id: UUID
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
        var anchor: HabitAnchor?
        var reminderMinutes: Int?
        var secondChanceAnchor: HabitAnchor?
        var secondChanceMinutes: Int?
        var windowEndMinutes: Int?
        var reminderLevelRaw: String

        @Relationship(deleteRule: .cascade, inverse: \Completion.habit)
        var completions: [Completion] = []

        init(id: UUID, name: String, ownerID: UUID, now: Date) {
            self.id = id
            self.ownerID = ownerID
            self.createdAt = now
            self.updatedAt = now
            self.name = name
            self.scheduleKindRaw = "weekdays"
            self.weekdays = [2, 4]
            self.skipOnFreeDays = false
            self.reminderLevelRaw = "gentle"
        }
    }

    @Model
    nonisolated final class HabitAnchor {
        @Attribute(.unique) var id: UUID
        var ownerID: UUID
        var createdAt: Date
        var updatedAt: Date
        var deletedAt: Date?
        var name: String
        var sortOrder: Int

        @Relationship(deleteRule: .nullify, inverse: \Habit.anchor)
        var habits: [Habit] = []

        @Relationship(deleteRule: .nullify, inverse: \Habit.secondChanceAnchor)
        var secondChanceHabits: [Habit] = []

        init(name: String, ownerID: UUID, now: Date) {
            self.id = UUID()
            self.ownerID = ownerID
            self.createdAt = now
            self.updatedAt = now
            self.name = name
            self.sortOrder = 0
        }
    }

    @Model
    nonisolated final class Completion {
        @Attribute(.unique) var id: UUID
        var ownerID: UUID
        var createdAt: Date
        var updatedAt: Date
        var deletedAt: Date?
        var habit: Habit?
        var completedAt: Date
        var day: String
        var slotRaw: String

        init(day: String, ownerID: UUID, now: Date) {
            self.id = UUID()
            self.ownerID = ownerID
            self.createdAt = now
            self.updatedAt = now
            self.completedAt = now
            self.day = day
            self.slotRaw = "primary"
        }
    }
}

nonisolated enum BeforeAdditionsPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [BeforeAdditions.self] }
    static var stages: [MigrationStage] { [] }
}
