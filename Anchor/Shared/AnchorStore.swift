//
//  AnchorStore.swift
//  Shared (Anchor app and AnchorWidgetExtension)
//

import Foundation
import SwiftData

/// Creates the SwiftData container both processes open.
nonisolated enum AnchorPersistence {
    static let schema = Schema([Habit.self, HabitAnchor.self, Completion.self, DayOverride.self])

    /// The on-disk store lives in the App Group container, so the app and the
    /// widget read and write the same data. Pass `inMemory: true` in tests.
    static func makeContainer(inMemory: Bool = false) throws -> ModelContainer {
        let configuration = ModelConfiguration(
            "Anchor",
            schema: schema,
            isStoredInMemoryOnly: inMemory,
            groupContainer: inMemory ? .none : .identifier(OwnerID.appGroup)
        )
        return try ModelContainer(for: schema, configurations: [configuration])
    }
}

/// Reads and writes Anchor's records. Every write stamps `ownerID` and
/// `updatedAt`, and every read leaves out soft-deleted records.
@MainActor
final class AnchorStore {
    /// Held so the container outlives its main context.
    let container: ModelContainer
    let context: ModelContext
    let ownerID: UUID
    let calendar: Calendar

    init(container: ModelContainer, ownerID: UUID = OwnerID.current(), calendar: Calendar = .current) {
        self.container = container
        self.context = container.mainContext
        self.ownerID = ownerID
        self.calendar = calendar
    }

    // MARK: Anchors

    @discardableResult
    func createAnchor(name: String, sortOrder: Int, now: Date = .now) throws -> HabitAnchor {
        let anchor = HabitAnchor(name: name, sortOrder: sortOrder, ownerID: ownerID, now: now)
        context.insert(anchor)
        try context.save()
        return anchor
    }

    func anchors() throws -> [HabitAnchor] {
        let descriptor = FetchDescriptor<HabitAnchor>(
            predicate: #Predicate { $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.sortOrder)]
        )
        return try context.fetch(descriptor)
    }

    // MARK: Habits

    @discardableResult
    func createHabit(
        name: String,
        schedule: HabitSchedule = .daily,
        skipOnFreeDays: Bool = false,
        anchor: HabitAnchor? = nil,
        reminderMinutes: Int? = nil,
        secondChanceAnchor: HabitAnchor? = nil,
        secondChanceMinutes: Int? = nil,
        windowEndMinutes: Int? = nil,
        reminderLevel: ReminderLevel = .gentle,
        now: Date = .now
    ) throws -> Habit {
        let habit = Habit(
            name: name,
            schedule: schedule,
            skipOnFreeDays: skipOnFreeDays,
            anchor: anchor,
            reminderMinutes: reminderMinutes,
            secondChanceAnchor: secondChanceAnchor,
            secondChanceMinutes: secondChanceMinutes,
            windowEndMinutes: windowEndMinutes,
            reminderLevel: reminderLevel,
            ownerID: ownerID,
            now: now
        )
        context.insert(habit)
        try context.save()
        return habit
    }

    func habits() throws -> [Habit] {
        let descriptor = FetchDescriptor<Habit>(
            predicate: #Predicate { $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.createdAt)]
        )
        return try context.fetch(descriptor)
    }

    // MARK: Completions

    /// Records a check-off and returns it.
    ///
    /// A habit has at most one live completion per day. If `habit` is already
    /// checked off on that day, the existing completion is returned unchanged
    /// and nothing is written.
    ///
    /// `completedAt` is when the habit was done, and `day` is the day it
    /// counts for, which defaults to the local day of `completedAt`. A
    /// past-day correction passes both in the past. `now` is when the record
    /// is written, and is what `createdAt` and `updatedAt` are stamped with.
    @discardableResult
    func recordCompletion(
        of habit: Habit,
        slot: CompletionSlot,
        at completedAt: Date = .now,
        day: String? = nil,
        now: Date = .now
    ) throws -> Completion {
        let day = day ?? DayKey.string(for: completedAt, calendar: calendar)
        if let existing = try liveCompletion(of: habit, on: day) {
            return existing
        }
        let completion = Completion(
            habit: habit,
            completedAt: completedAt,
            day: day,
            slot: slot,
            ownerID: ownerID,
            now: now
        )
        context.insert(completion)
        try context.save()
        return completion
    }

    /// The habit's live completion on a day, or nil if it is not checked off.
    func liveCompletion(of habit: Habit, on day: String) throws -> Completion? {
        let habitID = habit.id
        return try completions(on: day).first { $0.habit?.id == habitID }
    }

    /// The live completions for a day, oldest first.
    func completions(on day: String) throws -> [Completion] {
        let descriptor = FetchDescriptor<Completion>(
            predicate: #Predicate { $0.day == day && $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.completedAt), SortDescriptor(\.createdAt)]
        )
        return try context.fetch(descriptor)
    }

    func completions(on date: Date) throws -> [Completion] {
        try completions(on: DayKey.string(for: date, calendar: calendar))
    }

    /// Undoes one check-off by soft-deleting it.
    func undo(_ completion: Completion, now: Date = .now) throws {
        guard completion.deletedAt == nil else { return }
        completion.deletedAt = now
        completion.updatedAt = now
        try context.save()
    }

    /// Undoes the most recent live check-off on a day and returns it, or nil
    /// if there is nothing left to undo. Calling it repeatedly steps back
    /// through the day, as the widget's undo chip does.
    @discardableResult
    func undoMostRecent(on day: String, now: Date = .now) throws -> Completion? {
        guard let latest = try completions(on: day).last else { return nil }
        try undo(latest, now: now)
        return latest
    }

    /// Checks off the live habit with this ID, for the local day of `now`.
    /// Returns nil, writing nothing, if there is no such habit.
    ///
    /// This is what the widget's Done button calls. The slot is `primary`
    /// unless given: picking the real slot needs day types and reminder times.
    @discardableResult
    func checkOff(habitID: UUID, slot: CompletionSlot = .primary, at now: Date = .now) throws -> Completion? {
        guard let habit = try habits().first(where: { $0.id == habitID }) else { return nil }
        return try recordCompletion(of: habit, slot: slot, at: now, now: now)
    }

    /// The count, the next habit to do and whether undo is possible, for a day.
    ///
    /// Habits are in the order `habits()` returns, which is the order the
    /// app's list uses. Every habit counts on every day: schedules,
    /// skip-on-free-days and day types are not applied yet.
    func status(on day: String) throws -> DayStatus {
        let habits = try habits()
        let completions = try completions(on: day)
        let doneIDs = Set(completions.compactMap { $0.habit?.id })
        let next = habits.first { !doneIDs.contains($0.id) }
        return DayStatus(
            progress: DayProgress(
                done: habits.filter { doneIDs.contains($0.id) }.count,
                total: habits.count
            ),
            nextHabit: next.map { HabitSummary(id: $0.id, name: $0.name) },
            canUndo: !completions.isEmpty
        )
    }

    /// How many live habits are checked off on a day, out of all live habits.
    func progress(on day: String) throws -> DayProgress {
        try status(on: day).progress
    }

    // MARK: Day overrides

    func dayOverride(for day: String) throws -> DayOverride? {
        var descriptor = FetchDescriptor<DayOverride>(
            predicate: #Predicate { $0.day == day && $0.deletedAt == nil }
        )
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    /// Sets a day's type, updating that day's existing override if there is one.
    @discardableResult
    func setDayType(_ dayType: DayType, for day: String, now: Date = .now) throws -> DayOverride {
        if let existing = try dayOverride(for: day) {
            existing.dayType = dayType
            existing.updatedAt = now
            try context.save()
            return existing
        }
        let override = DayOverride(day: day, dayType: dayType, ownerID: ownerID, now: now)
        context.insert(override)
        try context.save()
        return override
    }

    /// Removes a day's override, so the weekday default applies again.
    func clearDayOverride(for day: String, now: Date = .now) throws {
        guard let existing = try dayOverride(for: day) else { return }
        existing.deletedAt = now
        existing.updatedAt = now
        try context.save()
    }
}
