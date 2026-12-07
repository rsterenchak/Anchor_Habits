//
//  AnchorStoreTests.swift
//  AnchorTests
//

import Foundation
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

    @Test func progressCountsTodaysLiveCheckOffs() throws {
        let store = try makeStore()
        #expect(try store.progress(on: "2026-12-07") == DayProgress(done: 0, total: 0))

        let vitamins = try store.createHabit(name: "Vitamins")
        let fiber = try store.createHabit(name: "Fiber")
        try store.createHabit(name: "Workout")
        #expect(try store.progress(on: "2026-12-07") == DayProgress(done: 0, total: 3))

        let first = try store.recordCompletion(of: vitamins, slot: .primary, at: date(7, 8))
        try store.recordCompletion(of: fiber, slot: .primary, at: date(7, 9))
        try store.recordCompletion(of: fiber, slot: .primary, at: date(6, 9))
        #expect(try store.progress(on: "2026-12-07") == DayProgress(done: 2, total: 3))
        #expect(try store.progress(on: "2026-12-06") == DayProgress(done: 1, total: 3))

        try store.undo(first)
        #expect(try store.progress(on: "2026-12-07") == DayProgress(done: 1, total: 3))
    }

    @Test func statusWalksThroughHabitsInListOrder() throws {
        let store = try makeStore()
        #expect(try store.status(on: "2026-12-07") == DayStatus(
            progress: DayProgress(done: 0, total: 0), nextHabit: nil, canUndo: false
        ))

        try store.addSampleHabits(now: date(7, 6))
        let habits = try store.habits()
        let names = habits.map(\.name)

        // Each Done checks off the habit shown, and the next one in list order comes up.
        for (index, habit) in habits.enumerated() {
            let status = try store.status(on: "2026-12-07")
            #expect(status.progress == DayProgress(done: index, total: 5))
            #expect(status.nextHabit == HabitSummary(id: habit.id, name: names[index]))
            #expect(status.canUndo == (index > 0))
            try store.checkOff(habitID: habit.id, at: date(7, 8, index))
        }

        #expect(try store.status(on: "2026-12-07") == DayStatus(
            progress: DayProgress(done: 5, total: 5), nextHabit: nil, canUndo: true
        ))
    }

    @Test func statusSkipsHabitsCheckedOffOutOfOrder() throws {
        let store = try makeStore()
        try store.addSampleHabits(now: date(7, 6))
        let habits = try store.habits()

        // Checked off in the app's list, not from the top.
        try store.checkOff(habitID: habits[0].id, at: date(7, 8))
        try store.checkOff(habitID: habits[2].id, at: date(7, 9))

        let status = try store.status(on: "2026-12-07")
        #expect(status.progress == DayProgress(done: 2, total: 5))
        #expect(status.nextHabit?.name == "Fiber")
    }

    @Test func twoDonesThenOneUndoLeavesTheFirstCheckedOff() throws {
        let store = try makeStore()
        try store.addSampleHabits(now: date(7, 6))
        let habits = try store.habits()

        try store.checkOff(habitID: habits[0].id, at: date(7, 8))
        try store.checkOff(habitID: habits[1].id, at: date(7, 8, 1))
        try store.undoMostRecent(on: "2026-12-07", now: date(7, 8, 2))

        let status = try store.status(on: "2026-12-07")
        #expect(status.progress == DayProgress(done: 1, total: 5))
        #expect(status.nextHabit?.name == "Fiber")
        #expect(status.canUndo == true)
        #expect(try store.completions(on: "2026-12-07").map { $0.habit?.name } == ["External rotations"])

        // A second undo steps back again, and then there is nothing left to undo.
        try store.undoMostRecent(on: "2026-12-07", now: date(7, 8, 3))
        let empty = try store.status(on: "2026-12-07")
        #expect(empty.progress == DayProgress(done: 0, total: 5))
        #expect(empty.nextHabit?.name == "External rotations")
        #expect(empty.canUndo == false)
    }

    @Test func checkOffByIDUsesTheLocalDayAndIgnoresUnknownHabits() throws {
        let store = try makeStore()
        let habit = try store.createHabit(name: "Vitamins")
        let at = date(7, 23, 30)

        let completion = try #require(try store.checkOff(habitID: habit.id, at: at))
        #expect(completion.habit?.id == habit.id)
        #expect(completion.day == "2026-12-07")
        #expect(completion.completedAt == at)
        #expect(completion.createdAt == at)
        #expect(completion.slot == .primary)

        // A second tap on the same habit returns the same record.
        #expect(try store.checkOff(habitID: habit.id, at: date(7, 23, 31))?.id == completion.id)

        #expect(try store.checkOff(habitID: UUID(), at: at) == nil)
        #expect(try store.completions(on: "2026-12-07").count == 1)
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

    @Test func dayKeyUsesTheCalendarsTimeZone() {
        // 03:30 UTC on Dec 8 is still Dec 7 in New York.
        let utc = Date(timeIntervalSince1970: 1_796_700_600)
        #expect(DayKey.string(for: utc, calendar: calendar) == "2026-12-07")
    }
}
