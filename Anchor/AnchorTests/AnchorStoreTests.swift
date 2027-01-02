//
//  AnchorStoreTests.swift
//  AnchorTests
//

import Foundation
import SwiftData
import Testing
@testable import Anchor

@MainActor
struct AnchorStoreTests {
    let owner = UUID()
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    func makeStore() throws -> AnchorStore {
        AnchorStore(
            container: try AnchorPersistence.makeContainer(inMemory: true),
            ownerID: owner,
            calendar: calendar
        )
    }

    func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    @Test func createHabit() throws {
        let store = try makeStore()
        let now = date(7, 8)
        let anchor = try store.createAnchor(name: "Before work", sortOrder: 0, now: now)
        let sleep = try store.createAnchor(name: "Before sleep", sortOrder: 1, now: now)

        let habit = try store.createHabit(
            name: "Vitamins",
            schedule: .weekdays([2, 4, 6]),
            anchor: anchor,
            reminderMinutes: 8 * 60 + 30,
            secondChanceAnchor: sleep,
            secondChanceMinutes: 22 * 60,
            reminderLevel: .persistent,
            now: now
        )

        let fetched = try store.habits()
        #expect(fetched.count == 1)
        let stored = try #require(fetched.first)
        #expect(stored.id == habit.id)
        #expect(stored.name == "Vitamins")
        #expect(stored.schedule == .weekdays([2, 4, 6]))
        #expect(stored.weekdays == [2, 4, 6])
        #expect(stored.timesPerWeek == nil)
        #expect(stored.skipOnFreeDays == false)
        #expect(stored.anchor?.id == anchor.id)
        #expect(stored.reminderMinutes == 510)
        #expect(stored.secondChanceAnchor?.id == sleep.id)
        #expect(stored.secondChanceMinutes == 1320)
        #expect(stored.windowEndMinutes == nil)
        #expect(stored.reminderLevel == .persistent)
        #expect(stored.ownerID == owner)
        #expect(stored.createdAt == now)
        #expect(stored.updatedAt == now)
        #expect(stored.deletedAt == nil)
        #expect(anchor.habits.map(\.id) == [habit.id])
        #expect(sleep.secondChanceHabits.map(\.id) == [habit.id])
    }

    @Test func scheduleRoundTripsThroughFlatFields() throws {
        let store = try makeStore()
        let habit = try store.createHabit(name: "LeetCode", schedule: .timesPerWeek(3))
        #expect(habit.scheduleKindRaw == ScheduleKind.timesPerWeek.rawValue)
        #expect(habit.timesPerWeek == 3)
        #expect(habit.weekdays.isEmpty)

        habit.schedule = .daily
        #expect(habit.schedule == .daily)
        #expect(habit.timesPerWeek == nil)
    }

    @Test func recordCompletion() throws {
        let store = try makeStore()
        let habit = try store.createHabit(name: "Vitamins")
        let at = date(7, 8, 30)
        let written = date(7, 8, 31)

        let completion = try store.recordCompletion(of: habit, slot: .primary, at: at, now: written)

        #expect(completion.habit?.id == habit.id)
        #expect(completion.completedAt == at)
        #expect(completion.day == "2026-12-07")
        #expect(completion.slot == .primary)
        #expect(completion.ownerID == owner)
        #expect(completion.createdAt == written)
        #expect(completion.updatedAt == written)
        #expect(completion.deletedAt == nil)
        #expect(habit.completions.map(\.id) == [completion.id])
    }

    @Test func fetchCompletionsForADay() throws {
        let store = try makeStore()
        let vitamins = try store.createHabit(name: "Vitamins")
        let fiber = try store.createHabit(name: "Fiber")

        let late = try store.recordCompletion(of: fiber, slot: .secondChance, at: date(7, 23, 30))
        let early = try store.recordCompletion(of: vitamins, slot: .primary, at: date(7, 8))
        try store.recordCompletion(of: vitamins, slot: .primary, at: date(8, 8))

        let monday = try store.completions(on: "2026-12-07")
        #expect(monday.map(\.id) == [early.id, late.id])

        let tuesday = try store.completions(on: date(8, 12))
        #expect(tuesday.count == 1)
        #expect(tuesday.first?.habit?.id == vitamins.id)

        #expect(try store.completions(on: "2026-12-09").isEmpty)
    }

    @Test func pastDayCorrectionUsesTheGivenDay() throws {
        let store = try makeStore()
        let habit = try store.createHabit(name: "Vitamins")
        try store.recordCompletion(of: habit, slot: .primary, at: date(8, 9), day: "2026-12-06")

        #expect(try store.completions(on: "2026-12-06").count == 1)
        #expect(try store.completions(on: "2026-12-08").isEmpty)
    }

    @Test func secondCheckOffOnTheSameDayReturnsTheExistingCompletion() throws {
        let store = try makeStore()
        let habit = try store.createHabit(name: "Vitamins")
        let first = try store.recordCompletion(of: habit, slot: .primary, at: date(7, 8), now: date(7, 8))

        let again = try store.recordCompletion(of: habit, slot: .secondChance, at: date(7, 22), now: date(7, 22))

        #expect(again.id == first.id)
        // The existing record is returned as it was, not rewritten.
        #expect(again.slot == .primary)
        #expect(again.completedAt == date(7, 8))
        #expect(again.updatedAt == date(7, 8))
        #expect(try store.completions(on: "2026-12-07").count == 1)
        #expect(habit.completions.count == 1)
    }

    @Test func checkOffGuardIsPerHabitPerDayAndIgnoresUndoneCompletions() throws {
        let store = try makeStore()
        let vitamins = try store.createHabit(name: "Vitamins")
        let fiber = try store.createHabit(name: "Fiber")
        let first = try store.recordCompletion(of: vitamins, slot: .primary, at: date(7, 8))

        // Another habit on the same day, and the same habit on another day, are new records.
        let otherHabit = try store.recordCompletion(of: fiber, slot: .primary, at: date(7, 9))
        let otherDay = try store.recordCompletion(of: vitamins, slot: .primary, at: date(8, 8))
        #expect(Set([first.id, otherHabit.id, otherDay.id]).count == 3)

        // A past-day correction for a day that is already checked off returns that day's record.
        let correction = try store.recordCompletion(of: vitamins, slot: .primary, at: date(8, 12), day: "2026-12-07")
        #expect(correction.id == first.id)

        // After an undo the habit can be checked off again, as a new record.
        try store.undo(first)
        let redone = try store.recordCompletion(of: vitamins, slot: .secondChance, at: date(7, 22))
        #expect(redone.id != first.id)
        #expect(redone.slot == .secondChance)
        #expect(try store.completions(on: "2026-12-07").map(\.id) == [otherHabit.id, redone.id])
        #expect(vitamins.completions.count == 3)
    }

    @Test func pastDayCorrectionIsStampedWithTheTimeItIsWritten() throws {
        let store = try makeStore()
        let habit = try store.createHabit(name: "Vitamins")
        let done = date(5, 8, 30)
        let written = date(7, 21)

        let completion = try store.recordCompletion(
            of: habit, slot: .primary, at: done, day: "2026-12-05", now: written
        )

        #expect(completion.completedAt == done)
        #expect(completion.day == "2026-12-05")
        #expect(completion.createdAt == written)
        #expect(completion.updatedAt == written)
    }

    @Test func completionIsStampedWithTheRealClockByDefault() throws {
        let store = try makeStore()
        let habit = try store.createHabit(name: "Vitamins")
        let done = Date(timeIntervalSince1970: 1_600_000_000) // September 2020

        let before = Date()
        let completion = try store.recordCompletion(of: habit, slot: .primary, at: done)
        let after = Date()

        #expect(completion.completedAt == done)
        #expect(completion.createdAt >= before)
        #expect(completion.createdAt <= after)
        #expect(completion.updatedAt == completion.createdAt)
    }

    @Test func undoOneCompletion() throws {
        let store = try makeStore()
        let vitamins = try store.createHabit(name: "Vitamins")
        let fiber = try store.createHabit(name: "Fiber")
        let first = try store.recordCompletion(of: vitamins, slot: .primary, at: date(7, 8))
        let second = try store.recordCompletion(of: fiber, slot: .secondChance, at: date(7, 22))
        let undoTime = date(7, 22, 5)

        let undone = try store.undoMostRecent(on: "2026-12-07", now: undoTime)

        #expect(undone?.id == second.id)
        #expect(try store.completions(on: "2026-12-07").map(\.id) == [first.id])
        // Soft-deleted, not removed, so a later sync can send the removal.
        #expect(second.deletedAt == undoTime)
        #expect(second.updatedAt == undoTime)
        #expect(fiber.completions.map(\.id) == [second.id])
    }

    @Test func undoStepsBackThroughTheDay() throws {
        let store = try makeStore()
        let vitamins = try store.createHabit(name: "Vitamins")
        let fiber = try store.createHabit(name: "Fiber")
        let first = try store.recordCompletion(of: vitamins, slot: .primary, at: date(7, 8))
        let second = try store.recordCompletion(of: fiber, slot: .primary, at: date(7, 9))
        let otherDay = try store.recordCompletion(of: vitamins, slot: .primary, at: date(6, 9))

        #expect(try store.undoMostRecent(on: "2026-12-07")?.id == second.id)
        #expect(try store.undoMostRecent(on: "2026-12-07")?.id == first.id)
        #expect(try store.undoMostRecent(on: "2026-12-07") == nil)
        #expect(try store.completions(on: "2026-12-06").map(\.id) == [otherDay.id])
    }

    @Test func undoASpecificCompletion() throws {
        let store = try makeStore()
        let vitamins = try store.createHabit(name: "Vitamins")
        let fiber = try store.createHabit(name: "Fiber")
        let first = try store.recordCompletion(of: vitamins, slot: .primary, at: date(7, 8))
        let second = try store.recordCompletion(of: fiber, slot: .primary, at: date(7, 9))

        try store.undo(first)

        #expect(try store.completions(on: "2026-12-07").map(\.id) == [second.id])
    }

    @Test func todayStatusWalksThroughHabitsInListOrder() throws {
        let store = try makeStore()
        let empty = try store.todayStatus(at: date(7, 7), workDays: WorkDays.standard)
        #expect(empty.habits.isEmpty)
        #expect(empty.undoName == nil)

        try store.addSampleHabits(now: date(7, 6))
        let habits = try store.habits()

        // Each Done checks off the habit shown, and the next one in list order comes up.
        for (index, habit) in habits.enumerated() {
            let status = try store.todayStatus(at: date(7, 8, index), workDays: WorkDays.standard)
            #expect(status.doneCount == index)
            #expect(status.habits.count == 5)
            #expect(status.next?.id == habit.id)
            #expect((status.undoName != nil) == (index > 0))
            try store.checkOff(habitID: habit.id, at: date(7, 8, index), workDays: WorkDays.standard)
        }

        let done = try store.todayStatus(at: date(7, 9), workDays: WorkDays.standard)
        #expect(done.doneCount == 5)
        #expect(done.next == nil)
        #expect(done.undoName == "Workout")
    }

    @Test func todayStatusSkipsHabitsCheckedOffOutOfOrder() throws {
        let store = try makeStore()
        try store.addSampleHabits(now: date(7, 6))
        let habits = try store.habits()

        // Checked off in the app's list, not from the top.
        try store.checkOff(habitID: habits[0].id, at: date(7, 8), workDays: WorkDays.standard)
        try store.checkOff(habitID: habits[2].id, at: date(7, 9), workDays: WorkDays.standard)

        let status = try store.todayStatus(at: date(7, 10), workDays: WorkDays.standard)
        #expect(status.doneCount == 2)
        #expect(status.next?.name == "Fiber")
    }

    @Test func twoDonesThenOneUndoLeavesTheFirstCheckedOff() throws {
        let store = try makeStore()
        try store.addSampleHabits(now: date(7, 6))
        let habits = try store.habits()

        try store.checkOff(habitID: habits[0].id, at: date(7, 8), workDays: WorkDays.standard)
        try store.checkOff(habitID: habits[1].id, at: date(7, 8, 1), workDays: WorkDays.standard)
        try store.undoMostRecent(on: "2026-12-07", now: date(7, 8, 2))

        let status = try store.todayStatus(at: date(7, 8, 2), workDays: WorkDays.standard)
        #expect(status.doneCount == 1)
        #expect(status.next?.name == "Fiber")
        #expect(status.undoName == "External rotations")
        #expect(try store.completions(on: "2026-12-07").map { $0.habit?.name } == ["External rotations"])

        // A second undo steps back again, and then there is nothing left to undo.
        try store.undoMostRecent(on: "2026-12-07", now: date(7, 8, 3))
        let empty = try store.todayStatus(at: date(7, 8, 3), workDays: WorkDays.standard)
        #expect(empty.doneCount == 0)
        #expect(empty.next?.name == "External rotations")
        #expect(empty.undoName == nil)
    }

    @Test func checkOffByIDUsesTheLocalDayAndIgnoresUnknownHabits() throws {
        let store = try makeStore()
        let habit = try store.createHabit(name: "Vitamins")
        let at = date(7, 23, 30)

        let completion = try #require(try store.checkOff(habitID: habit.id, at: at, workDays: WorkDays.standard))
        #expect(completion.habit?.id == habit.id)
        #expect(completion.day == "2026-12-07")
        #expect(completion.completedAt == at)
        #expect(completion.createdAt == at)
        #expect(completion.slot == .primary)

        // A second tap on the same habit returns the same record.
        #expect(try store.checkOff(habitID: habit.id, at: date(7, 23, 31), workDays: WorkDays.standard)?.id == completion.id)

        #expect(try store.checkOff(habitID: UUID(), at: at, workDays: WorkDays.standard) == nil)
        #expect(try store.completions(on: "2026-12-07").count == 1)
    }

    // MARK: Check-off slots. Dec 7, 2026 is a Monday and Dec 12 a Saturday.

    func slot(_ habit: Habit, at date: Date, in store: AnchorStore) throws -> CompletionSlot? {
        try store.checkOff(habitID: habit.id, at: date, workDays: WorkDays.standard)?.slot
    }

    @Test func checkOffOnAFreeDayIsFreeDay() throws {
        let store = try makeStore()
        // A window and a second chance do not matter on a free day.
        let windowed = try store.createHabit(name: "LeetCode", reminderMinutes: 9 * 60, windowEndMinutes: 17 * 60)
        let late = try store.createHabit(name: "Fiber", reminderMinutes: 7 * 60, secondChanceMinutes: 22 * 60)
        let plain = try store.createHabit(name: "Workout")

        #expect(try slot(windowed, at: date(12, 10), in: store) == .freeDay)
        #expect(try slot(late, at: date(12, 21), in: store) == .freeDay)
        #expect(try slot(plain, at: date(12, 10), in: store) == .freeDay)

        // A Monday marked free is a free day too.
        try store.setDayType(.free, for: "2026-12-07")
        #expect(try slot(plain, at: date(7, 10), in: store) == .freeDay)
    }

    @Test func checkOffOfAHabitWithAWindowIsWindow() throws {
        let store = try makeStore()
        let habit = try store.createHabit(
            name: "LeetCode",
            reminderMinutes: 9 * 60,
            secondChanceMinutes: 22 * 60,
            windowEndMinutes: 17 * 60
        )

        // The window wins over the second chance, even late in the day.
        #expect(try slot(habit, at: date(7, 21), in: store) == .window)
    }

    @Test func checkOffAfterHalfwayToTheSecondChanceIsSecondChance() throws {
        let store = try makeStore()
        // Reminder 7:00, second chance 22:00: halfway is 14:30.
        let monday = try store.createHabit(name: "Fiber", reminderMinutes: 7 * 60, secondChanceMinutes: 22 * 60)
        let tuesday = try store.createHabit(name: "Vitamins", reminderMinutes: 7 * 60, secondChanceMinutes: 22 * 60)
        let wednesday = try store.createHabit(name: "Floss", reminderMinutes: 7 * 60, secondChanceMinutes: 22 * 60)

        #expect(try slot(monday, at: date(7, 14, 30), in: store) == .primary)
        #expect(try slot(tuesday, at: date(8, 14, 31), in: store) == .secondChance)
        #expect(try slot(wednesday, at: date(9, 23), in: store) == .secondChance)
    }

    @Test func otherCheckOffsArePrimary() throws {
        let store = try makeStore()
        let early = try store.createHabit(name: "Fiber", reminderMinutes: 7 * 60, secondChanceMinutes: 22 * 60)
        let noSecondChance = try store.createHabit(name: "Rotations", reminderMinutes: 7 * 60)
        let noReminder = try store.createHabit(name: "Vitamins", secondChanceMinutes: 22 * 60)
        let plain = try store.createHabit(name: "Workout")

        #expect(try slot(early, at: date(7, 8), in: store) == .primary)
        #expect(try slot(noSecondChance, at: date(7, 23), in: store) == .primary)
        #expect(try slot(noReminder, at: date(7, 23), in: store) == .primary)
        #expect(try slot(plain, at: date(7, 23), in: store) == .primary)

        // A Saturday marked routine uses the routine rules.
        try store.setDayType(.routine, for: "2026-12-12")
        #expect(try slot(plain, at: date(12, 10), in: store) == .primary)
    }

    @Test func addSampleHabitsAddsFiveOnlyWhenNoneExist() throws {
        let store = try makeStore()

        #expect(try store.addSampleHabits(now: date(7, 8)) == true)
        #expect(try store.habits().map(\.name) == ["External rotations", "Fiber", "Vitamins", "LeetCode", "Workout"])
        #expect(try store.habits().allSatisfy { $0.ownerID == owner })
        #expect(try store.habits().map(\.schedule) == [.daily, .daily, .daily, .daily, .timesPerWeek(4)])
        #expect(try store.habits().map { $0.anchor?.name } == [
            "Before shower", "With coffee", "Before work", "During work hours", nil,
        ])
        #expect(try store.habits().map(\.reminderMinutes) == [420, 450, 510, 540, nil])
        #expect(try store.anchors().map(\.name) == AnchorStore.sampleAnchorNames)

        #expect(try store.addSampleHabits(now: date(7, 9)) == false)
        #expect(try store.habits().count == 5)
        #expect(try store.anchors().count == 5)
    }

    @Test func updateHabitReplacesEverySettingAndKeepsHistory() throws {
        let store = try makeStore()
        let coffee = try store.createAnchor(name: "With coffee", sortOrder: 0, now: date(7, 7))
        let sleep = try store.createAnchor(name: "Before sleep", sortOrder: 1, now: date(7, 7))
        let habit = try store.createHabit(
            name: "Fiber",
            anchor: coffee,
            reminderMinutes: 450,
            secondChanceAnchor: sleep,
            secondChanceMinutes: 1320,
            now: date(7, 7)
        )
        try store.recordCompletion(of: habit, slot: .primary, at: date(7, 8), now: date(7, 8))

        try store.updateHabit(
            habit,
            name: "LeetCode",
            why: nil,
            schedule: .weekdays([2, 4]),
            skipOnFreeDays: true,
            anchor: sleep,
            reminderMinutes: 540,
            secondChanceAnchor: nil,
            secondChanceMinutes: nil,
            windowEndMinutes: 1020,
            reminderLevel: .persistent,
            now: date(7, 12)
        )

        let fresh = AnchorStore(container: store.container, ownerID: owner, calendar: calendar)
        let stored = try #require(try fresh.habits().first)
        #expect(try fresh.habits().count == 1)
        #expect(stored.id == habit.id)
        #expect(stored.name == "LeetCode")
        #expect(stored.schedule == .weekdays([2, 4]))
        #expect(stored.skipOnFreeDays == true)
        #expect(stored.anchor?.id == sleep.id)
        #expect(stored.reminderMinutes == 540)
        #expect(stored.secondChanceAnchor == nil)
        #expect(stored.secondChanceMinutes == nil)
        #expect(stored.windowEndMinutes == 1020)
        #expect(stored.reminderLevel == .persistent)
        #expect(stored.createdAt == date(7, 7))
        #expect(stored.updatedAt == date(7, 12))
        #expect(coffee.habits.isEmpty)
        #expect(sleep.habits.map(\.id) == [habit.id])
        #expect(sleep.secondChanceHabits.isEmpty)
        #expect(try fresh.completions(on: "2026-12-07").count == 1)
    }

    @Test func aHabitCreatedWithoutAReasonHasNone() throws {
        let store = try makeStore()
        try store.createHabit(name: "Fiber")
        let fresh = AnchorStore(container: store.container, ownerID: owner, calendar: calendar)
        #expect(try #require(try fresh.habits().first).why == nil)
    }

    @Test func createHabitSavesATrimmedReason() throws {
        let store = try makeStore()
        try store.createHabit(name: "Rotations", why: "  So my shoulder stays fixed \n")
        let fresh = AnchorStore(container: store.container, ownerID: owner, calendar: calendar)
        #expect(try #require(try fresh.habits().first).why == "So my shoulder stays fixed")
    }

    @Test func aReasonIsCutTo120CharactersAndABlankOneIsNone() throws {
        let store = try makeStore()
        let long = try store.createHabit(name: "Fiber", why: String(repeating: "a", count: 130))
        let blank = try store.createHabit(name: "Vitamins", why: "   ")
        #expect(long.why == String(repeating: "a", count: 120))
        #expect(blank.why == nil)
    }

    @Test func updateHabitEditsAndClearsTheReason() throws {
        let store = try makeStore()
        let habit = try store.createHabit(name: "Rotations", why: "So my shoulder stays fixed")

        func update(why: String?) throws {
            try store.updateHabit(
                habit, name: habit.name, why: why, schedule: .daily, skipOnFreeDays: false,
                anchor: nil, reminderMinutes: nil, secondChanceAnchor: nil,
                secondChanceMinutes: nil, windowEndMinutes: nil, reminderLevel: .gentle
            )
        }

        try update(why: " So I can lift my kid ")
        let fresh = AnchorStore(container: store.container, ownerID: owner, calendar: calendar)
        #expect(try #require(try fresh.habits().first).why == "So I can lift my kid")
        try update(why: "")
        #expect(habit.why == nil)
        try update(why: "Back again")
        try update(why: nil)
        #expect(habit.why == nil)
    }

    @Test func updateHabitCanSwitchBetweenScheduleShapes() throws {
        let store = try makeStore()
        let habit = try store.createHabit(name: "Workout", schedule: .weekdays([2, 6]))

        func update(_ schedule: HabitSchedule) throws {
            try store.updateHabit(
                habit, name: habit.name, why: nil, schedule: schedule, skipOnFreeDays: false,
                anchor: nil, reminderMinutes: nil, secondChanceAnchor: nil,
                secondChanceMinutes: nil, windowEndMinutes: nil, reminderLevel: .logOnly
            )
        }

        try update(.timesPerWeek(4))
        #expect(habit.schedule == .timesPerWeek(4))
        #expect(habit.weekdays.isEmpty)
        try update(.daily)
        #expect(habit.schedule == .daily)
        #expect(habit.timesPerWeek == nil)
    }

    // MARK: Changed schedules

    /// Saves `habit` with other values, as the habit editor does.
    func change(
        _ store: AnchorStore, _ habit: Habit, name: String? = nil, to schedule: HabitSchedule? = nil,
        skipOnFreeDays: Bool? = nil, at now: Date
    ) throws {
        try store.updateHabit(
            habit, name: name ?? habit.name, why: habit.why, schedule: schedule ?? habit.schedule,
            skipOnFreeDays: skipOnFreeDays ?? habit.skipOnFreeDays, anchor: habit.anchor,
            reminderMinutes: habit.reminderMinutes, secondChanceAnchor: habit.secondChanceAnchor,
            secondChanceMinutes: habit.secondChanceMinutes, windowEndMinutes: habit.windowEndMinutes,
            reminderLevel: habit.reminderLevel, now: now
        )
    }

    /// The schedules `habit` has on the December days with these numbers.
    func schedules(_ habit: Habit, _ days: Int...) -> [HabitSchedule] {
        days.map { habit.rule(on: key($0)).schedule }
    }

    @Test(arguments: dayStarts)
    func aChangedScheduleKeepsTheOldRuleForTheDaysBeforeToday(dayStart: Int) throws {
        let store = try makeStore(dayStartMinutes: dayStart)
        let habit = try store.createHabit(name: "Workout", schedule: .weekdays([6, 2, 4]), now: moment(1, in: store))
        #expect(habit.pastRules == "")

        try change(store, habit, to: .timesPerWeek(3), at: moment(10, in: store))

        let fresh = AnchorStore(container: store.container, ownerID: owner, calendar: calendar)
        let stored = try #require(try fresh.habits().first)
        // The stored form, which files and the server hold too.
        #expect(stored.pastRules
            == #"[{"before":"2026-12-10","kind":"weekdays","skipOnFreeDays":false,"weekdays":[2,4,6]}]"#)
        #expect(stored.schedule == .timesPerWeek(3))
        #expect(schedules(stored, 1, 9, 10, 11)
            == [.weekdays([2, 4, 6]), .weekdays([2, 4, 6]), .timesPerWeek(3), .timesPerWeek(3)])

        // Later changes are kept after it, oldest first.
        try change(store, habit, skipOnFreeDays: true, at: moment(12, in: store))
        try change(store, habit, to: .daily, at: moment(15, in: store))
        #expect(PastRule.list(from: habit.pastRules) == [
            PastRule(before: key(10), kind: "weekdays", weekdays: [2, 4, 6], timesPerWeek: nil, skipOnFreeDays: false),
            PastRule(before: key(12), kind: "timesPerWeek", weekdays: [], timesPerWeek: 3, skipOnFreeDays: false),
            PastRule(before: key(15), kind: "timesPerWeek", weekdays: [], timesPerWeek: 3, skipOnFreeDays: true),
        ])
        #expect([9, 11, 12, 14, 15].map { habit.rule(on: key($0)) } == [
            HabitRule(schedule: .weekdays([2, 4, 6]), skipOnFreeDays: false),
            HabitRule(schedule: .timesPerWeek(3), skipOnFreeDays: false),
            HabitRule(schedule: .timesPerWeek(3), skipOnFreeDays: true),
            HabitRule(schedule: .timesPerWeek(3), skipOnFreeDays: true),
            HabitRule(schedule: .daily, skipOnFreeDays: true),
        ])
    }

    @Test(arguments: dayStarts)
    func severalScheduleChangesInOneDayKeepOnlyTheFirstRule(dayStart: Int) throws {
        let store = try makeStore(dayStartMinutes: dayStart)
        let habit = try store.createHabit(name: "Workout", schedule: .weekdays([2, 4]), now: moment(1, in: store))
        try change(store, habit, to: .weekdays([2, 4, 6]), at: moment(5, in: store))
        let before = habit.pastRules

        let now = try moment(10, in: store)
        try change(store, habit, to: .daily, at: now)
        let once = habit.pastRules
        try change(store, habit, to: .timesPerWeek(2), at: now.addingTimeInterval(60))
        try change(store, habit, skipOnFreeDays: true, at: now.addingTimeInterval(120))
        #expect(habit.pastRules == once)
        #expect(schedules(habit, 4, 5, 9, 10)
            == [.weekdays([2, 4]), .weekdays([2, 4, 6]), .weekdays([2, 4, 6]), .timesPerWeek(2)])

        // Back to what the day began with: only the earlier change is left.
        try change(store, habit, to: .weekdays([2, 4, 6]), skipOnFreeDays: false, at: now.addingTimeInterval(180))
        #expect(habit.pastRules == before)
        // Back once more, on the next day, is a change like any other.
        try change(store, habit, to: .weekdays([2, 4]), at: moment(11, in: store))
        #expect(schedules(habit, 4, 5, 10, 11)
            == [.weekdays([2, 4]), .weekdays([2, 4, 6]), .weekdays([2, 4, 6]), .weekdays([2, 4])])
    }

    @Test func changingBackTheSameDayLeavesNothingKept() throws {
        let store = try makeStore(dayStartMinutes: 0)
        let habit = try store.createHabit(name: "Workout", schedule: .weekdays([2, 4]), now: date(1, 8))
        try change(store, habit, to: .daily, at: date(10, 8))
        #expect(habit.pastRules != "")
        try change(store, habit, to: .weekdays([2, 4]), at: date(10, 9))
        #expect(habit.pastRules == "")
    }

    @Test func changingAnythingElseKeepsNoRule() throws {
        let store = try makeStore(dayStartMinutes: 0)
        let habit = try store.createHabit(name: "Workout", schedule: .weekdays([2, 4]), now: date(1, 8))
        try store.updateHabit(
            habit, name: "Gym", why: "Strength", schedule: .weekdays([4, 2]), skipOnFreeDays: false,
            anchor: try store.createAnchor(name: "With coffee", sortOrder: 0), reminderMinutes: 480,
            secondChanceAnchor: nil, secondChanceMinutes: 1200, windowEndMinutes: 1260,
            reminderLevel: .persistent, now: date(10, 8)
        )
        #expect(habit.name == "Gym")
        #expect(habit.pastRules == "")
    }

    @Test(arguments: ["not a list", #"[{"until":"2026-12-05"}]"#])
    func pastRulesThatCannotBeReadCountAsNoneAndAreLeftAlone(text: String) throws {
        let store = try makeStore(dayStartMinutes: 0)
        let habit = try store.createHabit(name: "Workout", schedule: .weekdays([2, 4]), now: date(1, 8))
        habit.pastRules = text
        #expect(schedules(habit, 1, 10) == [.weekdays([2, 4]), .weekdays([2, 4])])

        try change(store, habit, to: .daily, at: date(10, 8))
        #expect(habit.pastRules == text)
        #expect(schedules(habit, 1, 10) == [.daily, .daily])
    }

    @Test func aRuleKeptUnderALaterDayGivesWayToAChangeToday() throws {
        let store = try makeStore(dayStartMinutes: 0)
        let habit = try store.createHabit(name: "Workout", schedule: .weekdays([2, 4]), now: date(1, 8))
        // Changed on Dec 11, then again after the clock went back to Dec 10.
        try change(store, habit, to: .daily, at: date(11, 0))
        try change(store, habit, to: .timesPerWeek(3), at: date(10, 23))

        #expect(PastRule.list(from: habit.pastRules)?.map(\.before) == [key(10)])
        #expect(schedules(habit, 9, 10, 11) == [.weekdays([2, 4]), .timesPerWeek(3), .timesPerWeek(3)])
    }

    @Test func deleteHabitSoftDeletesAndDropsItFromReads() throws {
        let store = try makeStore()
        let vitamins = try store.createHabit(name: "Vitamins", now: date(7, 7))
        let fiber = try store.createHabit(name: "Fiber", now: date(7, 7).addingTimeInterval(1))
        try store.recordCompletion(of: fiber, slot: .primary, at: date(7, 8), now: date(7, 8))
        try store.recordCompletion(of: vitamins, slot: .primary, at: date(7, 9), now: date(7, 9))

        try store.deleteHabit(vitamins, now: date(7, 10))

        #expect(vitamins.deletedAt == date(7, 10))
        #expect(vitamins.updatedAt == date(7, 10))
        #expect(try store.habits().map(\.name) == ["Fiber"])
        // The completion stays on disk, but today's reads and undo skip it.
        #expect(vitamins.completions.count == 1)
        #expect(try store.completions(on: "2026-12-07").map { $0.habit?.name } == ["Fiber"])
        let status = try store.todayStatus(at: date(7, 11), workDays: [2, 3, 4, 5, 6])
        #expect(status.habits.map(\.name) == ["Fiber"])
        #expect(status.undoName == "Fiber")
        #expect(try store.undoMostRecent(on: "2026-12-07", now: date(7, 11))?.habit?.id == fiber.id)
        #expect(try store.checkOff(habitID: vitamins.id, at: date(7, 12)) == nil)

        // Deleting twice keeps the first deletion time.
        try store.deleteHabit(vitamins, now: date(7, 13))
        #expect(vitamins.deletedAt == date(7, 10))
    }

    /// A store where Walk banked the freeze that covered Fiber's miss on
    /// Dec 8, and was then deleted on Dec 10. Fiber's streak is 5 and no
    /// freeze is banked.
    func storeWithADeletedHabit() throws -> AnchorStore {
        let store = try makeStore()
        let walk = try store.createHabit(name: "Walk", now: date(1, 8))
        let fiber = try store.createHabit(name: "Fiber", now: date(5, 8))
        for day in 1...10 { try store.recordCompletion(of: walk, slot: .primary, at: date(day, 9)) }
        for day in [5, 6, 7, 9, 10] { try store.recordCompletion(of: fiber, slot: .primary, at: date(day, 9)) }
        try store.deleteHabit(walk, now: date(10, 12))
        return store
    }

    /// Settings of their own, so nothing is written to the App Group.
    func makeDefaults() throws -> UserDefaults {
        let name = "AnchorStoreTests"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    func expectFiberKeepsItsStreak(
        _ store: AnchorStore, sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let fiber = try #require(try store.habits().first, sourceLocation: sourceLocation)
        let stats = try store.habitStats(at: date(10, 20), workDays: Set(1...7))
        #expect(stats.habits.map(\.name) == ["Fiber"], sourceLocation: sourceLocation)
        #expect(stats.streak(for: fiber) == 5, sourceLocation: sourceLocation)
        #expect(stats.bankedFreezes == 0, sourceLocation: sourceLocation)
    }

    @Test func aRestoreGivesTheStreaksOfTheStoreAHabitWasDeletedFrom() throws {
        let store = try storeWithADeletedHabit()
        try expectFiberKeepsItsStreak(store)

        let file = try DataExport.decoded(from: try store.dataExport(at: date(10, 13), workDays: Set(1...7)).encoded())
        let restored = try makeStore()
        try restored.restore(file, settings: try makeDefaults())

        try expectFiberKeepsItsStreak(restored)
    }

    @Test func aDownloadGivesTheStreaksOfThePhoneAHabitWasDeletedOn() throws {
        let store = try storeWithADeletedHabit()
        let export = try store.dataExport(at: date(10, 13), workDays: Set(1...7))
        let account = UUID()
        let rows = SyncDownload.Rows(
            habits: export.habits.map { SyncHabitRow($0, accountID: account) },
            completions: export.completions.map { SyncCompletionRow($0, accountID: account) }
        )
        let other = try makeStore()
        try other.applyDownload(rows, lastSent: nil, now: date(10, 14), settings: try makeDefaults())

        try expectFiberKeepsItsStreak(other)
    }

    /// Walk's pause from Dec 7 to 9 is what keeps those days from spending
    /// Fiber's freeze.
    @Test func changingAPauseKeepsTheDeletedHabitsItCovered() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(1, 8))
        let walk = try store.createHabit(name: "Walk", now: date(5, 8))
        let read = try store.createHabit(name: "Read", now: date(10, 8))
        for day in 1...10 { try store.recordCompletion(of: fiber, slot: .primary, at: date(day, 9)) }
        for day in 5...6 { try store.recordCompletion(of: walk, slot: .primary, at: date(day, 9)) }
        func pause(until last: Int) throws -> HabitPause {
            try store.setPause(
                firstDay: key(7), lastDay: key(last), coversAllHabits: false,
                habitIDs: try store.habits().map(\.id).filter { $0 != fiber.id }, now: date(10, 10)
            )
        }
        func banked() throws -> Int {
            try store.habitStats(at: date(10, 20), workDays: Set(1...7)).bankedFreezes
        }
        _ = try pause(until: 12)
        #expect(try banked() == 1)
        try store.deleteHabit(walk, now: date(10, 11))
        #expect(try banked() == 1)

        let changed = try pause(until: 14)
        #expect(Set(changed.habitIDs) == [read.id, walk.id])
        #expect(try banked() == 1)
    }

    @Test func appendAnchorGoesAfterEveryExistingAnchor() throws {
        let store = try makeStore()
        let first = try store.appendAnchor(name: "Before shower")
        #expect(first.sortOrder == 0)
        try store.createAnchor(name: "Before sleep", sortOrder: 5)
        let added = try store.appendAnchor(name: "After lunch")
        #expect(added.sortOrder == 6)
        #expect(added.ownerID == owner)
        #expect(try store.anchors().map(\.name) == ["Before shower", "Before sleep", "After lunch"])
    }

    @Test func dayOverrideKeepsOneRecordPerDay() throws {
        let store = try makeStore()
        let first = try store.setDayType(.free, for: "2026-12-07", now: date(7, 7))
        let second = try store.setDayType(.routine, for: "2026-12-07", now: date(7, 10))

        #expect(first.id == second.id)
        let stored = try #require(try store.dayOverride(for: "2026-12-07"))
        #expect(stored.dayType == .routine)
        #expect(stored.createdAt == date(7, 7))
        #expect(stored.updatedAt == date(7, 10))

        try store.clearDayOverride(for: "2026-12-07")
        #expect(try store.dayOverride(for: "2026-12-07") == nil)
    }

    // MARK: Changed work days. Dec 5 and 12, 2026 are Saturdays.

    /// Days that start at midnight and at 7:30 PM.
    nonisolated static let dayStarts = [0, 19 * 60 + 30]

    static let withSaturday = WorkDays.standard.union([7])
    static let withoutFriday = WorkDays.standard.subtracting([6])

    func makeStore(dayStartMinutes: Int) throws -> AnchorStore {
        AnchorStore(
            container: try AnchorPersistence.makeContainer(inMemory: true),
            ownerID: owner,
            calendar: calendar,
            dayStartMinutes: dayStartMinutes
        )
    }

    /// Half an hour into the December day with this number. With days that
    /// start at 7:30 PM that is 8 PM the evening before.
    func moment(_ day: Int, in store: AnchorStore) throws -> Date {
        try #require(store.dayClock.start(ofDay: key(day))).addingTimeInterval(30 * 60)
    }

    func key(_ day: Int) -> String {
        "2026-12-\(day < 10 ? "0" : "")\(day)"
    }

    /// The live overrides by day.
    func overrides(_ store: AnchorStore) throws -> [String: DayType] {
        let live = try store.allRecords(DayOverride.self).filter { $0.deletedAt == nil }
        return try Dictionary(live.map { ($0.day, $0.dayType) }, uniquingKeysWith: { first, _ in
            Issue.record("A day has two overrides")
            return first
        })
    }

    /// The types of the December days with these numbers.
    func dayTypes(_ days: ClosedRange<Int>, workDays: Set<Int>, in store: AnchorStore) throws -> [DayType] {
        try days.map { try store.dayType(on: moment($0, in: store), workDays: workDays) }
    }

    @Test(arguments: dayStarts)
    func anAddedWorkDayCountsFromTodayOn(dayStart: Int) throws {
        let store = try makeStore(dayStartMinutes: dayStart)
        try store.createHabit(name: "Vitamins", now: moment(3, in: store))
        let now = try moment(12, in: store)
        let before = try dayTypes(3...11, workDays: WorkDays.standard, in: store)

        try store.keepPastDayTypes(changingWorkDaysFrom: WorkDays.standard, to: Self.withSaturday, now: now)

        // Only the past Saturday since the habit began; not today, itself a
        // Saturday, and not the Saturday before the habit.
        #expect(try overrides(store) == [key(5): .free])
        #expect(try dayTypes(3...11, workDays: Self.withSaturday, in: store) == before)
        #expect(try store.dayType(on: now, workDays: Self.withSaturday) == .routine)
        #expect(try store.dayType(on: moment(19, in: store), workDays: Self.withSaturday) == .routine)
        let written = try #require(try store.dayOverride(for: key(5)))
        #expect(written.ownerID == owner)
        #expect(written.createdAt == now)
        #expect(written.updatedAt == now)
    }

    @Test(arguments: dayStarts)
    func aRemovedWorkDayCountsFromTodayOn(dayStart: Int) throws {
        let store = try makeStore(dayStartMinutes: dayStart)
        try store.createHabit(name: "Vitamins", now: moment(1, in: store))
        let now = try moment(18, in: store)

        try store.keepPastDayTypes(changingWorkDaysFrom: WorkDays.standard, to: Self.withoutFriday, now: now)

        #expect(try overrides(store) == [key(4): .routine, key(11): .routine])
        #expect(try store.dayType(on: now, workDays: Self.withoutFriday) == .free)
    }

    @Test(arguments: dayStarts)
    func aChangeOfWorkDaysKeepsAnExistingOverride(dayStart: Int) throws {
        let store = try makeStore(dayStartMinutes: dayStart)
        try store.createHabit(name: "Vitamins", now: moment(1, in: store))
        // One Saturday was worked. The other was marked free and then cleared.
        let worked = try store.setDayType(.routine, for: key(5), now: moment(5, in: store))
        try store.setDayType(.free, for: key(12), now: moment(12, in: store))
        try store.clearDayOverride(for: key(12), now: moment(12, in: store))

        try store.keepPastDayTypes(
            changingWorkDaysFrom: WorkDays.standard, to: Self.withSaturday, now: moment(15, in: store)
        )

        #expect(try overrides(store) == [key(5): .routine, key(12): .free])
        #expect(try store.dayOverride(for: key(5))?.id == worked.id)
        #expect(try worked.updatedAt == moment(5, in: store))
    }

    @Test(arguments: dayStarts)
    func severalChangesInOneDayLeaveThePastAlone(dayStart: Int) throws {
        let store = try makeStore(dayStartMinutes: dayStart)
        try store.createHabit(name: "Vitamins", now: moment(1, in: store))
        try store.setDayType(.free, for: key(8), now: moment(8, in: store))
        let now = try moment(16, in: store)
        let before = try dayTypes(1...15, workDays: WorkDays.standard, in: store)

        // Saturday added, then Friday taken out and Sunday added, then back.
        let steps = [WorkDays.standard, Self.withSaturday, [1, 2, 3, 4, 5, 7], WorkDays.standard]
        for (old, new) in zip(steps, steps.dropFirst()) {
            try store.keepPastDayTypes(changingWorkDaysFrom: old, to: new, now: now)
            #expect(try dayTypes(1...15, workDays: new, in: store) == before)
        }
    }

    @Test(arguments: dayStarts)
    func savingTheSameWorkDaysWritesNothing(dayStart: Int) throws {
        let store = try makeStore(dayStartMinutes: dayStart)
        try store.createHabit(name: "Vitamins", now: moment(1, in: store))

        try store.keepPastDayTypes(
            changingWorkDaysFrom: Self.withSaturday, to: Self.withSaturday, now: moment(15, in: store)
        )

        #expect(try store.allRecords(DayOverride.self).isEmpty)
    }

    @Test func thePastStartsWithTheFirstDayOfALiveHabit() throws {
        let store = try makeStore(dayStartMinutes: 0)
        func change() throws {
            try store.keepPastDayTypes(
                changingWorkDaysFrom: WorkDays.standard, to: Self.withSaturday, now: moment(15, in: store)
            )
        }
        // No habit at all, then only a deleted one with a check-off.
        try change()
        let old = try store.createHabit(name: "Old", now: moment(1, in: store))
        try store.recordCompletion(of: old, slot: .primary, at: moment(1, in: store))
        try store.deleteHabit(old, now: moment(2, in: store))
        try change()
        #expect(try store.allRecords(DayOverride.self).isEmpty)

        // Created on Dec 14, with a first check-off on Dec 10.
        let fiber = try store.createHabit(name: "Fiber", now: moment(14, in: store))
        try store.recordCompletion(of: fiber, slot: .primary, at: moment(10, in: store))
        try change()
        #expect(try overrides(store) == [key(12): .free])
    }

    /// A deleted habit still counts toward the freezes up to the day it was
    /// deleted, so those days keep their type, and the days between it and
    /// the first live habit do not need to.
    @Test(arguments: dayStarts)
    func aChangeOfWorkDaysKeepsTheDaysOfADeletedHabit(dayStart: Int) throws {
        let store = try makeStore(dayStartMinutes: dayStart)
        let old = try store.createHabit(name: "Old", now: moment(3, in: store))
        try store.deleteHabit(old, now: moment(7, in: store))
        try store.createHabit(name: "Fiber", now: moment(17, in: store))

        try store.keepPastDayTypes(
            changingWorkDaysFrom: WorkDays.standard, to: Self.withSaturday, now: moment(21, in: store)
        )

        #expect(try overrides(store) == [key(5): .free, key(19): .free])
    }

    @Test func pastDaysThatCannotBeWrittenLeaveNothingBehind() throws {
        struct Failure: Error {}
        let store = try makeStore(dayStartMinutes: 0)
        try store.createHabit(name: "Vitamins", now: moment(1, in: store))

        #expect(throws: Failure.self) {
            try store.keepPastDayTypes(
                changingWorkDaysFrom: WorkDays.standard, to: Self.withSaturday, now: moment(15, in: store)
            ) { throw Failure() }
        }

        try store.context.save()
        #expect(try store.allRecords(DayOverride.self).isEmpty)
        #expect(try store.habits().count == 1)
    }

    @Test func dayKeyUsesTheCalendarsTimeZone() {
        // 03:30 UTC on Dec 8 is still Dec 7 in New York.
        let utc = Date(timeIntervalSince1970: 1_796_700_600)
        #expect(DayKey.string(for: utc, calendar: calendar) == "2026-12-07")
    }
}
