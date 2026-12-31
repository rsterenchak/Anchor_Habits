//
//  DayScheduleTests.swift
//  AnchorTests
//

import Foundation
import Testing
@testable import Anchor

@MainActor
struct DayScheduleTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        // Weeks run Sunday to Saturday: Dec 6 to Dec 12, 2026.
        calendar.firstWeekday = 1
        return calendar
    }()

    func makeStore() throws -> AnchorStore {
        AnchorStore(
            container: try AnchorPersistence.makeContainer(inMemory: true),
            ownerID: UUID(),
            calendar: calendar
        )
    }

    /// A time on a day of December 2026. Dec 7 is a Monday.
    func date(_ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    func due(
        _ store: AnchorStore,
        on date: Date,
        _ dayType: DayType = .routine
    ) throws -> [String] {
        DaySchedule.dueHabits(
            try store.habits(),
            on: date,
            dayType: dayType,
            weekCompletions: try weekCompletions(store),
            pauses: try store.pauses(),
            calendar: calendar
        ).map(\.name)
    }

    /// Every live completion from Dec 1 to Dec 15, wider than one week, so the
    /// tests also show that completions outside the week are ignored.
    func weekCompletions(_ store: AnchorStore) throws -> [Completion] {
        try (1...15).flatMap { try store.completions(on: String(format: "2026-12-%02d", $0)) }
    }

    @Test func everyDayHabitIsAlwaysDue() throws {
        let store = try makeStore()
        try store.createHabit(name: "Vitamins")

        for day in 6...12 {
            #expect(try due(store, on: date(day)) == ["Vitamins"])
            #expect(try due(store, on: date(day), .free) == ["Vitamins"])
        }
    }

    @Test func certainDaysHabitIsDueOnlyOnItsWeekdays() throws {
        let store = try makeStore()
        // Monday, Wednesday, Friday.
        try store.createHabit(name: "Workout", schedule: .weekdays([2, 4, 6]))

        #expect(try due(store, on: date(6)) == [])
        #expect(try due(store, on: date(7)) == ["Workout"])
        #expect(try due(store, on: date(8)) == [])
        #expect(try due(store, on: date(9)) == ["Workout"])
        #expect(try due(store, on: date(10)) == [])
        #expect(try due(store, on: date(11)) == ["Workout"])
        #expect(try due(store, on: date(12)) == [])
        // Its weekdays apply on a free day too.
        #expect(try due(store, on: date(9), .free) == ["Workout"])
        #expect(try due(store, on: date(10), .free) == [])
    }

    @Test func timesPerWeekHabitIsDueUntilTheTargetIsMet() throws {
        let store = try makeStore()
        let leetCode = try store.createHabit(name: "LeetCode", schedule: .timesPerWeek(2))

        #expect(try due(store, on: date(7)) == ["LeetCode"])

        try store.recordCompletion(of: leetCode, slot: .primary, at: date(7))
        #expect(try due(store, on: date(8)) == ["LeetCode"])

        try store.recordCompletion(of: leetCode, slot: .primary, at: date(8))
        // Met on Tuesday, so not due for the rest of the week.
        #expect(try due(store, on: date(9)) == [])
        #expect(try due(store, on: date(12)) == [])
        // Due again the next week.
        #expect(try due(store, on: date(13)) == ["LeetCode"])
    }

    @Test func timesPerWeekHabitStaysDueOnTheDayItMeetsTheTarget() throws {
        let store = try makeStore()
        let leetCode = try store.createHabit(name: "LeetCode", schedule: .timesPerWeek(1))

        try store.recordCompletion(of: leetCode, slot: .primary, at: date(7))

        #expect(try due(store, on: date(7)) == ["LeetCode"])
        #expect(try due(store, on: date(8)) == [])
    }

    @Test func timesPerWeekIgnoresUndoneCompletionsAndOtherWeeksAndOtherHabits() throws {
        let store = try makeStore()
        let leetCode = try store.createHabit(name: "LeetCode", schedule: .timesPerWeek(1))
        let fiber = try store.createHabit(name: "Fiber", schedule: .timesPerWeek(1))

        // The Saturday before the week, an undone check-off this week, and another habit's check-off.
        try store.recordCompletion(of: leetCode, slot: .primary, at: date(5))
        let undone = try store.recordCompletion(of: leetCode, slot: .primary, at: date(6))
        try store.undo(undone)
        try store.recordCompletion(of: fiber, slot: .primary, at: date(7))

        #expect(try due(store, on: date(8)) == ["LeetCode"])
    }

    @Test func timesPerWeekCountsDaysNotRecords() throws {
        let store = try makeStore()
        let leetCode = try store.createHabit(name: "LeetCode", schedule: .timesPerWeek(2))

        // Checked off, undone and checked off again on Monday: one day done.
        let first = try store.recordCompletion(of: leetCode, slot: .primary, at: date(7, 8))
        try store.undo(first)
        try store.recordCompletion(of: leetCode, slot: .primary, at: date(7, 20))
        let completions = try weekCompletions(store) + [first]

        let due = DaySchedule.dueHabits(
            try store.habits(), on: date(8), dayType: .routine,
            weekCompletions: completions + completions, pauses: [], calendar: calendar
        )
        #expect(due.map(\.name) == ["LeetCode"])
    }

    @Test func aDayFollowsTheRuleTheHabitHadOnIt() throws {
        let store = try makeStore()
        let workout = try store.createHabit(name: "Workout", schedule: .weekdays([2]), skipOnFreeDays: true, now: date(1))
        try store.updateHabit(
            workout, name: "Workout", why: nil, schedule: .daily, skipOnFreeDays: false, anchor: nil,
            reminderMinutes: nil, secondChanceAnchor: nil, secondChanceMinutes: nil, windowEndMinutes: nil,
            reminderLevel: .gentle, now: date(9)
        )

        // Mondays and no free days until Dec 8, every day from Dec 9.
        #expect(try due(store, on: date(7)) == ["Workout"])
        #expect(try due(store, on: date(7), .free).isEmpty)
        #expect(try due(store, on: date(8)).isEmpty)
        #expect(try due(store, on: date(9), .free) == ["Workout"])
        #expect(try due(store, on: date(10)) == ["Workout"])
    }

    @Test func skipOnFreeDaysHidesTheHabitOnAFreeDayOnly() throws {
        let store = try makeStore()
        try store.createHabit(name: "Vitamins", skipOnFreeDays: true)
        try store.createHabit(name: "Workout", schedule: .weekdays([2]), skipOnFreeDays: true)
        try store.createHabit(name: "LeetCode", schedule: .timesPerWeek(3), skipOnFreeDays: true)
        try store.createHabit(name: "Fiber")

        #expect(try due(store, on: date(7)) == ["Vitamins", "Workout", "LeetCode", "Fiber"])
        #expect(try due(store, on: date(7), .free) == ["Fiber"])
    }

    @Test func dueHabitsComeInAnchorOrder() throws {
        let store = try makeStore()
        let sleep = try store.createAnchor(name: "Before sleep", sortOrder: 2)
        let coffee = try store.createAnchor(name: "With coffee", sortOrder: 0)
        let work = try store.createAnchor(name: "Before work", sortOrder: 1)

        try store.createHabit(name: "Unanchored", now: date(7, 1))
        try store.createHabit(name: "Rotations", anchor: sleep, now: date(7, 2))
        try store.createHabit(name: "Vitamins", anchor: coffee, now: date(7, 3))
        try store.createHabit(name: "LeetCode", anchor: work, now: date(7, 4))
        try store.createHabit(name: "Fiber", anchor: coffee, now: date(7, 5))
        try store.createHabit(name: "Off today", schedule: .weekdays([3]), anchor: coffee, now: date(7, 6))
        // As habits stored before the routine order could be set, which all tie.
        for habit in try store.habits() { habit.routineOrder = 0 }

        // Habits sharing an anchor keep their given order; unanchored habits come last.
        #expect(try due(store, on: date(7)) == ["Vitamins", "Fiber", "LeetCode", "Rotations", "Unanchored"])
    }
}
