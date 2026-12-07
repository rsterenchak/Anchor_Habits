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

        let completion = try store.recordCompletion(of: habit, slot: .primary, at: at)

        #expect(completion.habit?.id == habit.id)
        #expect(completion.completedAt == at)
        #expect(completion.day == "2026-12-07")
        #expect(completion.slot == .primary)
        #expect(completion.ownerID == owner)
        #expect(completion.createdAt == at)
        #expect(completion.updatedAt == at)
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

    @Test func undoOneCompletion() throws {
        let store = try makeStore()
        let habit = try store.createHabit(name: "Vitamins")
        let first = try store.recordCompletion(of: habit, slot: .primary, at: date(7, 8))
        let second = try store.recordCompletion(of: habit, slot: .secondChance, at: date(7, 22))
        let undoTime = date(7, 22, 5)

        let undone = try store.undoMostRecent(on: "2026-12-07", now: undoTime)

        #expect(undone?.id == second.id)
        #expect(try store.completions(on: "2026-12-07").map(\.id) == [first.id])
        // Soft-deleted, not removed, so a later sync can send the removal.
        #expect(second.deletedAt == undoTime)
        #expect(second.updatedAt == undoTime)
        #expect(habit.completions.count == 2)
    }

    @Test func undoStepsBackThroughTheDay() throws {
        let store = try makeStore()
        let habit = try store.createHabit(name: "Vitamins")
        let first = try store.recordCompletion(of: habit, slot: .primary, at: date(7, 8))
        let second = try store.recordCompletion(of: habit, slot: .primary, at: date(7, 9))
        let otherDay = try store.recordCompletion(of: habit, slot: .primary, at: date(6, 9))

        #expect(try store.undoMostRecent(on: "2026-12-07")?.id == second.id)
        #expect(try store.undoMostRecent(on: "2026-12-07")?.id == first.id)
        #expect(try store.undoMostRecent(on: "2026-12-07") == nil)
        #expect(try store.completions(on: "2026-12-06").map(\.id) == [otherDay.id])
    }

    @Test func undoASpecificCompletion() throws {
        let store = try makeStore()
        let habit = try store.createHabit(name: "Vitamins")
        let first = try store.recordCompletion(of: habit, slot: .primary, at: date(7, 8))
        let second = try store.recordCompletion(of: habit, slot: .primary, at: date(7, 9))

        try store.undo(first)

        #expect(try store.completions(on: "2026-12-07").map(\.id) == [second.id])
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
