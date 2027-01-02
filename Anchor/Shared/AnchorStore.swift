//
//  AnchorStore.swift
//  Shared (Anchor app and AnchorWidgetExtension)
//

import Foundation
import SwiftData

/// Creates the SwiftData container both processes open.
nonisolated enum AnchorPersistence {
    static let schema = Schema(versionedSchema: AnchorSchemaV1.self)

    /// The on-disk store lives in the App Group container, so the app and the
    /// widget read and write the same data. Pass `inMemory: true` in tests.
    static func makeContainer(inMemory: Bool = false) throws -> ModelContainer {
        let configuration = ModelConfiguration(
            "Anchor",
            schema: schema,
            isStoredInMemoryOnly: inMemory,
            groupContainer: inMemory ? .none : .identifier(OwnerID.appGroup)
        )
        return try makeContainer(configuration: configuration)
    }

    /// Opens the store file at `url` instead of the one in the App Group, so
    /// a test can check a store on disk. The app and the widget never call it.
    static func makeContainer(storeURL url: URL) throws -> ModelContainer {
        try makeContainer(configuration: ModelConfiguration("Anchor", schema: schema, url: url))
    }

    private static func makeContainer(configuration: ModelConfiguration) throws -> ModelContainer {
        try ModelContainer(for: schema, migrationPlan: AnchorMigrationPlan.self, configurations: [configuration])
    }
}

/// Something done today that the widget's Undo chip can take back.
nonisolated enum TodayAct {
    case checkOff(Completion)
    case skip(HabitSkip, habitName: String)

    /// The id of the check-off or the skip.
    var id: UUID {
        switch self {
        case .checkOff(let completion): completion.id
        case .skip(let skip, _): skip.id
        }
    }
}

/// Reads and writes Anchor's records. Every write stamps `ownerID` and
/// `updatedAt`, and every read leaves out soft-deleted records, but for
/// `deletedHabits()` and `allRecords(_:)`.
@MainActor
final class AnchorStore {
    /// Held so the container outlives its main context.
    let container: ModelContainer
    let context: ModelContext
    let ownerID: UUID
    let calendar: Calendar
    /// Turns moments into the app's days, with the day-start time.
    let dayClock: DayClock

    /// The most days after its first day a pause's last day may be.
    nonisolated static let maxPauseDays = 30

    /// `dayStartMinutes` is when a day starts, as minutes after midnight;
    /// by default the day-start time stored in the App Group.
    init(
        container: ModelContainer,
        ownerID: UUID = OwnerID.current(),
        calendar: Calendar = .current,
        dayStartMinutes: Int = DayClock.storedDayStart()
    ) {
        self.container = container
        self.context = container.mainContext
        self.ownerID = ownerID
        self.calendar = calendar
        self.dayClock = DayClock(calendar: calendar, dayStartMinutes: dayStartMinutes)
    }

    /// The `DayKey` of the day `date` falls in.
    func dayKey(for date: Date = .now) -> String {
        dayClock.dayKey(for: date)
    }

    // MARK: Anchors

    @discardableResult
    func createAnchor(name: String, sortOrder: Int, now: Date = .now) throws -> HabitAnchor {
        let anchor = HabitAnchor(name: name, sortOrder: sortOrder, ownerID: ownerID, now: now)
        context.insert(anchor)
        try context.save()
        return anchor
    }

    /// Adds an anchor after every existing one, as the editor's "New anchor" does.
    @discardableResult
    func appendAnchor(name: String, now: Date = .now) throws -> HabitAnchor {
        let next = (try anchors().map(\.sortOrder).max() ?? -1) + 1
        return try createAnchor(name: name, sortOrder: next, now: now)
    }

    func anchors() throws -> [HabitAnchor] {
        let descriptor = FetchDescriptor<HabitAnchor>(
            predicate: #Predicate { $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.sortOrder)]
        )
        return try context.fetch(descriptor)
    }

    // MARK: Habits

    /// Adds a habit last in the routine order: its `routineOrder` is one
    /// above the highest of the live habits.
    @discardableResult
    func createHabit(
        name: String,
        why: String? = nil,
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
            why: why,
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
        habit.routineOrder = (try habits().map(\.routineOrder).max() ?? -1) + 1
        context.insert(habit)
        try context.save()
        return habit
    }

    /// Every live habit, in routine order (`Habit.inRoutineOrder(_:)`).
    func habits() throws -> [Habit] {
        let descriptor = FetchDescriptor<Habit>(
            predicate: #Predicate { $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.createdAt)]
        )
        return Habit.inRoutineOrder(try context.fetch(descriptor))
    }

    /// The soft-deleted habits, which count toward the shared freezes up to
    /// the day they were deleted and show nowhere.
    func deletedHabits() throws -> [Habit] {
        try context.fetch(FetchDescriptor<Habit>(
            predicate: #Predicate { $0.deletedAt != nil },
            sortBy: [SortDescriptor(\.createdAt)]
        ))
    }

    /// Sets the routine order to `habitIDs`, as the reorder sheet's Done
    /// does: the habit with the first id gets `routineOrder` 0, the next 1,
    /// and so on. Ids of no live habit are skipped. A habit whose order
    /// changes is stamped with `updatedAt`.
    func setRoutineOrder(_ habitIDs: [UUID], now: Date = .now) throws {
        let byID = Dictionary(try habits().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for (index, id) in habitIDs.enumerated() {
            guard let habit = byID[id], habit.routineOrder != index else { continue }
            habit.routineOrder = index
            habit.updatedAt = now
        }
        try context.save()
    }

    /// Replaces every setting of `habit` with the given values, as the habit
    /// editor's Save does, and stamps `updatedAt`. Its completions and
    /// `createdAt` are kept.
    ///
    /// Another schedule or "Skip on free days" counts from the day `now`
    /// falls in; the days before it keep the rule they had, in `pastRules`.
    func updateHabit(
        _ habit: Habit,
        name: String,
        why: String?,
        schedule: HabitSchedule,
        skipOnFreeDays: Bool,
        anchor: HabitAnchor?,
        reminderMinutes: Int?,
        secondChanceAnchor: HabitAnchor?,
        secondChanceMinutes: Int?,
        windowEndMinutes: Int?,
        reminderLevel: ReminderLevel,
        now: Date = .now
    ) throws {
        try habit.keepRule(
            before: dayClock.dayKey(for: now),
            changingTo: HabitRule(schedule: schedule, skipOnFreeDays: skipOnFreeDays)
        )
        habit.name = name
        habit.why = Habit.normalizedWhy(why)
        habit.schedule = schedule
        habit.skipOnFreeDays = skipOnFreeDays
        habit.anchor = anchor
        habit.reminderMinutes = reminderMinutes
        habit.secondChanceAnchor = secondChanceAnchor
        habit.secondChanceMinutes = secondChanceMinutes
        habit.windowEndMinutes = windowEndMinutes
        habit.reminderLevel = reminderLevel
        habit.updatedAt = now
        try context.save()
    }

    /// Deletes a habit by setting `deletedAt`, so a later sync can propagate
    /// the removal. Its completions stay on disk for the freezes of the days
    /// before, which `HabitStats` works out, and drop out of everything
    /// shown, including today's undo history.
    func deleteHabit(_ habit: Habit, now: Date = .now) throws {
        guard habit.deletedAt == nil else { return }
        habit.deletedAt = now
        habit.updatedAt = now
        try context.save()
    }

    // MARK: Completions

    /// Records a check-off and returns it.
    ///
    /// A habit has at most one live completion per day. If `habit` is already
    /// checked off on that day, the existing completion is returned unchanged
    /// and nothing is written.
    ///
    /// `completedAt` is when the habit was done, and `day` is the day it
    /// counts for, which defaults to the day `completedAt` falls in. A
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
        let day = day ?? dayClock.dayKey(for: completedAt)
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

    /// The live completions for a day, oldest first. Completions of a deleted
    /// habit are left out, so undo never steps back into one.
    func completions(on day: String) throws -> [Completion] {
        let descriptor = FetchDescriptor<Completion>(
            predicate: #Predicate { $0.day == day && $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.completedAt), SortDescriptor(\.createdAt)]
        )
        return try context.fetch(descriptor).filter { $0.habit?.deletedAt == nil }
    }

    func completions(on date: Date) throws -> [Completion] {
        try completions(on: dayClock.dayKey(for: date))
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

    /// Checks off the live habit with this ID, for the day `now` falls in.
    /// Returns nil, writing nothing, if there is no such habit.
    ///
    /// This is what the app's list and the widget's buttons call. The slot
    /// comes from `slot(for:at:dayType:)`, with the day type of `now`.
    @discardableResult
    func checkOff(habitID: UUID, at now: Date = .now, workDays: Set<Int> = WorkDays.current()) throws -> Completion? {
        guard let habit = try habits().first(where: { $0.id == habitID }) else { return nil }
        let dayType = try dayType(on: now, workDays: workDays)
        let slot = slot(for: habit, at: now, dayType: dayType)
        return try recordCompletion(of: habit, slot: slot, at: now, now: now)
    }

    /// The start of the day before the one `date` falls in, the only past
    /// day the app corrects.
    func yesterday(of date: Date) -> Date {
        dayClock.startOfDay(date, plus: -1)
    }

    /// Checks off the live habit with this ID for yesterday, as the
    /// yesterday card's "I did it" does: the completion's day is the day
    /// before `now`, its `completedAt` is `now` and its slot is
    /// `loggedLater`. Returns nil, writing nothing, if there is no such
    /// habit. A habit already checked off yesterday keeps that completion.
    @discardableResult
    func logLater(habitID: UUID, at now: Date = .now) throws -> Completion? {
        guard let habit = try habits().first(where: { $0.id == habitID }) else { return nil }
        let day = dayClock.dayKey(before: now)
        return try recordCompletion(of: habit, slot: .loggedLater, at: now, day: day, now: now)
    }

    /// Undoes the yesterday card's "I did it" for the habit with this ID by
    /// soft-deleting its `loggedLater` completion for the day before `now`.
    /// A check-off made yesterday itself is left alone. Returns the undone
    /// completion, or nil if there was none.
    @discardableResult
    func undoLogLater(habitID: UUID, at now: Date = .now) throws -> Completion? {
        let day = dayClock.dayKey(before: now)
        guard let completion = try completions(on: day).first(where: {
            $0.habit?.id == habitID && $0.slot == .loggedLater
        }) else { return nil }
        try undo(completion, now: now)
        return completion
    }

    /// The slot a check-off of `habit` at `date` lands in.
    ///
    /// - On a free day, `freeDay`.
    /// - For a habit with a window end, `window`.
    /// - For a habit with a reminder time and a second-chance time, when the
    ///   check-off is later than halfway between the two, `secondChance`.
    ///   Times are compared by how long after the day's start they come.
    /// - Otherwise `primary`.
    func slot(for habit: Habit, at date: Date, dayType: DayType) -> CompletionSlot {
        if dayType == .free { return .freeDay }
        if habit.windowEndMinutes != nil { return .window }
        if let reminder = habit.reminderMinutes, let secondChance = habit.secondChanceMinutes {
            let minutes = dayClock.minutesSinceStart(of: date)
            let halfway = Double(dayClock.minutesSinceStart(ofClockTime: reminder)
                + dayClock.minutesSinceStart(ofClockTime: secondChance)) / 2
            if minutes > halfway { return .secondChance }
        }
        return .primary
    }

    // MARK: Skips

    /// Skips the live habit with this ID for the day `now` falls in, as the
    /// widget's skip button does, and returns the new skip. Returns nil,
    /// writing nothing, if there is no such habit, if it is done that day or
    /// if it is already skipped that day.
    @discardableResult
    func skip(habitID: UUID, at now: Date = .now) throws -> HabitSkip? {
        let day = dayClock.dayKey(for: now)
        guard let habit = try habits().first(where: { $0.id == habitID }),
              try liveCompletion(of: habit, on: day) == nil,
              try !skips(on: day).contains(where: { $0.habitID == habitID }) else { return nil }
        let skip = HabitSkip(habitID: habitID, day: day, skippedAt: now, ownerID: ownerID, now: now)
        context.insert(skip)
        try context.save()
        return skip
    }

    /// Takes one skip back by soft-deleting it.
    func unskip(_ skip: HabitSkip, now: Date = .now) throws {
        guard skip.deletedAt == nil else { return }
        skip.deletedAt = now
        skip.updatedAt = now
        try context.save()
    }

    /// The live skips for a day, oldest first, whether or not the habit was
    /// checked off afterwards. Skips of a deleted habit are left out.
    func skips(on day: String) throws -> [HabitSkip] {
        let descriptor = FetchDescriptor<HabitSkip>(
            predicate: #Predicate { $0.day == day && $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.skippedAt), SortDescriptor(\.createdAt)]
        )
        let skips = try context.fetch(descriptor)
        guard !skips.isEmpty else { return [] }
        let live = Set(try habits().map(\.id))
        return skips.filter { live.contains($0.habitID) }
    }

    /// Every live skip, for the reminders.
    func liveSkips() throws -> [HabitSkip] {
        try context.fetch(FetchDescriptor<HabitSkip>(predicate: #Predicate { $0.deletedAt == nil }))
    }

    /// What the widget's Undo chip takes back, for the day `date` falls in,
    /// or nil when there is nothing. `todayStatus` words the chip from it
    /// and `undoLatestAct` carries it out, so the tap does what the chip
    /// says.
    ///
    /// On a routine day it is the later of the last check-off and the last
    /// skip, the check-off when they are equally late. The skip of a habit
    /// that is done is left out. On a free day it is the last check-off.
    func latestAct(at date: Date = .now, workDays: Set<Int> = WorkDays.current()) throws -> TodayAct? {
        let day = dayClock.dayKey(for: date)
        let completions = try completions(on: day)
        let checkOff = completions.last.map { TodayAct.checkOff($0) }
        guard try dayType(on: date, workDays: workDays) == .routine else { return checkOff }

        let done = Set(completions.compactMap { $0.habit?.id })
        guard let skip = try skips(on: day).last(where: { !done.contains($0.habitID) }),
              let habit = try habits().first(where: { $0.id == skip.habitID }) else { return checkOff }
        if let last = completions.last, last.completedAt >= skip.skippedAt { return checkOff }
        return .skip(skip, habitName: habit.name)
    }

    /// Takes back the latest act of the day `now` falls in, from
    /// `latestAct(at:workDays:)`, and returns it, or nil if there was none.
    /// Calling it repeatedly steps back through the day.
    ///
    /// With an `actID`, the one the tapped chip named, it takes back that act
    /// only: when another is the latest by now, it writes nothing and returns
    /// nil.
    @discardableResult
    func undoLatestAct(
        _ actID: UUID? = nil,
        at now: Date = .now,
        workDays: Set<Int> = WorkDays.current()
    ) throws -> TodayAct? {
        let act = try latestAct(at: now, workDays: workDays)
        if let actID, act?.id != actID { return nil }
        switch act {
        case .checkOff(let completion): try undo(completion, now: now)
        case .skip(let skip, _): try unskip(skip, now: now)
        case nil: break
        }
        return act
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

    /// Keeps every past day the type it has when the work days change from
    /// `old` to `new`, so the change counts from the day `now` falls in.
    /// Call it before the new work days are saved.
    ///
    /// Each day up to yesterday that `countedDays()` covers, that has no live
    /// override, and whose type the change would turn, gets an override with
    /// the type it had. A day that has an override keeps it.
    ///
    /// Everything is saved at once; if anything throws, the context is rolled
    /// back and nothing is written. `beforeSave` runs after the overrides are
    /// added and before the save; tests throw from it to check the rollback.
    func keepPastDayTypes(
        changingWorkDaysFrom old: Set<Int>,
        to new: Set<Int>,
        now: Date = .now,
        beforeSave: () throws -> Void = {}
    ) throws {
        guard old != new else { return }
        let counted = try countedDays()
        guard let first = counted.map(\.lowerBound).min() else { return }
        let live = try context.fetch(FetchDescriptor<DayOverride>(predicate: #Predicate { $0.deletedAt == nil }))
        let overridden = Set(live.map(\.day))
        func dayType(_ day: Date, _ workDays: Set<Int>) -> DayType {
            DayTypeResolver.dayType(on: day, override: nil, workDays: workDays, clock: dayClock)
        }

        let today = dayClock.startOfDay(for: now)
        var day = first
        do {
            while day < today {
                let key = dayClock.dayKey(for: day)
                let kept = dayType(day, old)
                if kept != dayType(day, new), !overridden.contains(key), counted.contains(where: { $0.contains(day) }) {
                    context.insert(DayOverride(day: key, dayType: kept, ownerID: ownerID, now: now))
                }
                let next = dayClock.startOfDay(day, plus: 1)
                guard next > day else { break }
                day = next
            }
            try beforeSave()
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    /// The days `HabitStats` counts each habit on, by the moments they start:
    /// from the day it was created or first checked off, with no end for a
    /// live habit, and up to the day it was deleted for a deleted one.
    private func countedDays() throws -> [ClosedRange<Date>] {
        var firstDone: [UUID: Date] = [:]
        for completion in try liveCompletions() {
            guard let id = completion.habit?.id else { continue }
            firstDone[id] = min(firstDone[id] ?? completion.completedAt, completion.completedAt)
        }
        return try (habits() + deletedHabits()).map { habit in
            let first = dayClock.startOfDay(for: min(habit.createdAt, firstDone[habit.id] ?? habit.createdAt))
            let last = habit.deletedAt.map { dayClock.startOfDay(for: $0) } ?? .distantFuture
            return first...max(first, last)
        }
    }

    // MARK: Pauses

    /// Every live pause, past ones included, earliest first.
    func pauses() throws -> [HabitPause] {
        let descriptor = FetchDescriptor<HabitPause>(
            predicate: #Predicate { $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.firstDay), SortDescriptor(\.createdAt)]
        )
        return try context.fetch(descriptor)
    }

    /// The live pause, whose last day is the day `now` falls in or later, or
    /// nil if there is none.
    func livePause(at now: Date = .now) throws -> HabitPause? {
        let today = dayClock.dayKey(for: now)
        return try pauses().first { $0.lastDay >= today }
    }

    /// Sets the live pause to these values, updating the live pause if there
    /// is one, otherwise adding a new pause. `firstDay` and `lastDay` are
    /// `DayKey` strings. A last day before the first day is moved to the
    /// first day, and one more than `maxPauseDays` after it is moved back to
    /// that limit. `habitIDs` is stored only when `coversAllHabits` is false,
    /// with the deleted habits the updated pause names, so their days before
    /// they were deleted stay paused.
    @discardableResult
    func setPause(
        firstDay: String,
        lastDay: String,
        reason: PauseReason? = nil,
        coversAllHabits: Bool,
        habitIDs: [UUID] = [],
        now: Date = .now
    ) throws -> HabitPause {
        var last = max(firstDay, lastDay)
        if let limit = dayKey(firstDay, plus: Self.maxPauseDays), last > limit {
            last = limit
        }
        var covered = coversAllHabits ? [] : habitIDs
        if let existing = try livePause(at: now) {
            if !coversAllHabits {
                let deleted = Set(try deletedHabits().map(\.id)).subtracting(habitIDs)
                covered += existing.habitIDs.filter(deleted.contains)
            }
            existing.firstDay = firstDay
            existing.lastDay = last
            existing.reason = reason
            existing.coversAllHabits = coversAllHabits
            existing.habitIDs = covered
            existing.updatedAt = now
            try context.save()
            return existing
        }
        let pause = HabitPause(
            firstDay: firstDay,
            lastDay: last,
            reason: reason,
            coversAllHabits: coversAllHabits,
            habitIDs: covered,
            ownerID: ownerID,
            now: now
        )
        context.insert(pause)
        try context.save()
        return pause
    }

    /// Moves the live pause's last day one day later, unless that would put
    /// it more than `maxPauseDays` after its first day. Returns the live
    /// pause, changed or not, or nil if there is none.
    @discardableResult
    func extendPause(now: Date = .now) throws -> HabitPause? {
        guard let pause = try livePause(at: now) else { return nil }
        guard let next = dayKey(pause.lastDay, plus: 1),
              let limit = dayKey(pause.firstDay, plus: Self.maxPauseDays),
              next <= limit else { return pause }
        pause.lastDay = next
        pause.updatedAt = now
        try context.save()
        return pause
    }

    /// Ends the live pause so the day `now` falls in is the first day back:
    /// its last day becomes yesterday. A pause that would then end before
    /// its first day, such as one ended on its own first day, is removed.
    /// Does nothing when there is no live pause.
    func endPause(now: Date = .now) throws {
        guard let pause = try livePause(at: now) else { return }
        let dayBefore = dayClock.dayKey(before: now)
        if dayBefore < pause.firstDay {
            pause.deletedAt = now
        } else {
            pause.lastDay = dayBefore
        }
        pause.updatedAt = now
        try context.save()
    }

    // MARK: Every record

    /// Every record of one model, soft-deleted ones included, oldest first
    /// with ties broken by id. Only the data export reads deleted records.
    func allRecords<Model: PersistentModel & SyncedRecord>(_ type: Model.Type) throws -> [Model] {
        try context.fetch(FetchDescriptor<Model>()).sorted {
            ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString)
        }
    }

    /// The `DayKey` string `days` days after the day `day` names, or nil if
    /// `day` is not a valid `DayKey`.
    private func dayKey(_ day: String, plus days: Int) -> String? {
        dayClock.day(day, plus: days)
    }
}
