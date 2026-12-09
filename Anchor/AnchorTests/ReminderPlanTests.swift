//
//  ReminderPlanTests.swift
//  AnchorTests
//

import Foundation
import Testing
@testable import Anchor

@MainActor
struct ReminderPlanTests {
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

    /// A time on a day of December 2026. Dec 10 is a Thursday.
    func date(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    func plan(
        _ store: AnchorStore,
        now: Date,
        days: Int = 1,
        dayType: (Date) -> DayType = { _ in .routine }
    ) throws -> [PlannedReminder] {
        let completions = try (1...31).flatMap { try store.completions(on: date($0)) }
        return ReminderPlan.reminders(
            habits: try store.habits(),
            completions: completions,
            dayType: dayType,
            now: now,
            days: days,
            calendar: calendar
        )
    }

    // MARK: Routine days

    @Test func aGentleHabitGetsOneNudgeAtItsReminderTime() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", reminderMinutes: 7 * 60, reminderLevel: .gentle, now: date(1))

        let reminders = try plan(store, now: date(10))
        #expect(reminders.map(\.kind) == [.nudge])
        #expect(reminders.first?.date == date(10, 7))
        #expect(reminders.first?.habitID == fiber.id)
        #expect(reminders.first?.day == "2026-12-10")
    }

    @Test func aPersistentHabitAddsAFollowUpAndALastCall() throws {
        let store = try makeStore()
        _ = try store.createHabit(name: "Vitamins", reminderMinutes: 8 * 60, reminderLevel: .persistent, now: date(1))

        let reminders = try plan(store, now: date(10))
        #expect(reminders.map(\.kind) == [.nudge, .followUp, .lastCall])
        #expect(reminders.map(\.date) == [date(10, 8), date(10, 9), date(10, 11)])
    }

    @Test func aPersistentHabitWithAWindowGetsItsLastCall30MinutesBeforeItCloses() throws {
        let store = try makeStore()
        _ = try store.createHabit(
            name: "LeetCode", reminderMinutes: 18 * 60, windowEndMinutes: 23 * 60,
            reminderLevel: .persistent, now: date(1)
        )

        let reminders = try plan(store, now: date(10))
        #expect(reminders.map(\.kind) == [.nudge, .followUp, .lastCall])
        #expect(reminders.map(\.date) == [date(10, 18), date(10, 19), date(10, 22, 30)])
    }

    @Test func aFollowUpThatIsNotBeforeTheLastCallIsDropped() throws {
        let store = try makeStore()
        // Last call 9:15, follow-up would be 10:00, after the window closes.
        _ = try store.createHabit(
            name: "Vitamins", reminderMinutes: 9 * 60, windowEndMinutes: 9 * 60 + 45,
            reminderLevel: .persistent, now: date(1)
        )

        let reminders = try plan(store, now: date(10))
        #expect(reminders.map(\.kind) == [.nudge, .lastCall])
        #expect(reminders.map(\.date) == [date(10, 9), date(10, 9, 15)])
    }

    @Test func aFollowUpAtTheLastCallIsDropped() throws {
        let store = try makeStore()
        // Last call 10:00, the same minute as the follow-up.
        _ = try store.createHabit(
            name: "Vitamins", reminderMinutes: 9 * 60, windowEndMinutes: 10 * 60 + 30,
            reminderLevel: .persistent, now: date(1)
        )

        let reminders = try plan(store, now: date(10))
        #expect(reminders.map(\.kind) == [.nudge, .lastCall])
        #expect(reminders.map(\.date) == [date(10, 9), date(10, 10)])
    }

    @Test func aLastCallThatIsNotAfterTheNudgeIsDropped() throws {
        let store = try makeStore()
        // Last call would be 8:50, before the 9:00 nudge.
        _ = try store.createHabit(
            name: "Vitamins", reminderMinutes: 9 * 60, windowEndMinutes: 9 * 60 + 20,
            reminderLevel: .persistent, now: date(1)
        )

        let reminders = try plan(store, now: date(10))
        #expect(reminders.map(\.kind) == [.nudge])
        #expect(reminders.map(\.date) == [date(10, 9)])
    }

    @Test func aLastCallAtTheNudgeIsDropped() throws {
        let store = try makeStore()
        _ = try store.createHabit(
            name: "Vitamins", reminderMinutes: 9 * 60, windowEndMinutes: 9 * 60 + 30,
            reminderLevel: .persistent, now: date(1)
        )

        #expect(try plan(store, now: date(10)).map(\.kind) == [.nudge])
    }

    @Test func aNudgeAtOrAfterTheWindowsEndIsDropped() throws {
        let store = try makeStore()
        _ = try store.createHabit(
            name: "Fiber", reminderMinutes: 10 * 60, windowEndMinutes: 10 * 60, now: date(1)
        )
        _ = try store.createHabit(
            name: "Rotations", reminderMinutes: 11 * 60, windowEndMinutes: 10 * 60, now: date(1)
        )
        // Persistent: the last call (9:30) is before the nudge, so it goes too.
        _ = try store.createHabit(
            name: "Vitamins", reminderMinutes: 10 * 60, windowEndMinutes: 10 * 60,
            reminderLevel: .persistent, now: date(1)
        )

        #expect(try plan(store, now: date(10)).isEmpty)
    }

    @Test func aWindowedSecondChanceIsKept() throws {
        let store = try makeStore()
        // The second chance is after the window closes and stays.
        _ = try store.createHabit(
            name: "Fiber", reminderMinutes: 11 * 60, secondChanceMinutes: 21 * 60,
            windowEndMinutes: 10 * 60, now: date(1)
        )

        let reminders = try plan(store, now: date(10))
        #expect(reminders.map(\.kind) == [.secondChance])
        #expect(reminders.map(\.date) == [date(10, 21)])
    }

    @Test func aSecondChanceGetsANudgeAtThatTime() throws {
        let store = try makeStore()
        _ = try store.createHabit(
            name: "Rotations", reminderMinutes: 7 * 60, secondChanceMinutes: 21 * 60,
            reminderLevel: .gentle, now: date(1)
        )

        let reminders = try plan(store, now: date(10))
        #expect(reminders.map(\.kind) == [.nudge, .secondChance])
        #expect(reminders.map(\.date) == [date(10, 7), date(10, 21)])
    }

    @Test func logOnlyDoneAndNotDueHabitsGetNoReminders() throws {
        let store = try makeStore()
        _ = try store.createHabit(
            name: "Journal", reminderMinutes: 7 * 60, secondChanceMinutes: 21 * 60,
            reminderLevel: .logOnly, now: date(1)
        )
        let fiber = try store.createHabit(name: "Fiber", reminderMinutes: 7 * 60, reminderLevel: .persistent, now: date(1))
        try store.recordCompletion(of: fiber, slot: .primary, at: date(10, 6))
        // Mondays only; Dec 10 is a Thursday.
        _ = try store.createHabit(
            name: "Workout", schedule: .weekdays([2]), reminderMinutes: 7 * 60, now: date(1)
        )
        // Target already met this week.
        let walk = try store.createHabit(
            name: "Walk", schedule: .timesPerWeek(1), reminderMinutes: 7 * 60, now: date(1)
        )
        try store.recordCompletion(of: walk, slot: .primary, at: date(8, 9))

        #expect(try plan(store, now: date(10)).isEmpty)
    }

    @Test func aHabitWithNoReminderTimeGetsNoPrimaryReminders() throws {
        let store = try makeStore()
        _ = try store.createHabit(name: "Fiber", reminderLevel: .persistent, now: date(1))
        #expect(try plan(store, now: date(10)).isEmpty)
    }

    // MARK: Free days

    @Test func aFreeDayHasOnlyTheMiddayNudgeAndEveningSweep() throws {
        let store = try makeStore()
        _ = try store.createHabit(
            name: "Vitamins", reminderMinutes: 8 * 60, secondChanceMinutes: 21 * 60,
            reminderLevel: .persistent, now: date(1)
        )
        _ = try store.createHabit(name: "Fiber", reminderMinutes: 7 * 60, now: date(1))

        let reminders = try plan(store, now: date(12), dayType: { _ in .free })
        #expect(reminders.map(\.kind) == [.freeDayNudge, .freeDaySweep])
        #expect(reminders.map(\.date) == [date(12, 12), date(12, 20)])
        #expect(reminders.allSatisfy { $0.habitID == nil })
    }

    @Test func aFreeDayWithNothingOpenHasNoReminders() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(1))
        _ = try store.createHabit(name: "Commute", skipOnFreeDays: true, reminderMinutes: 8 * 60, now: date(1))
        try store.recordCompletion(of: fiber, slot: .freeDay, at: date(12, 9))

        #expect(try plan(store, now: date(12), dayType: { _ in .free }).isEmpty)
    }

    @Test func aFreeDayStillNudgesForALogOnlyHabitThatIsOpen() throws {
        let store = try makeStore()
        _ = try store.createHabit(name: "Journal", reminderLevel: .logOnly, now: date(1))
        #expect(try plan(store, now: date(12), dayType: { _ in .free }).map(\.kind) == [.freeDayNudge, .freeDaySweep])
    }

    // MARK: Span, identifiers, order and cap

    @Test func remindersThatHavePassedAreDropped() throws {
        let store = try makeStore()
        _ = try store.createHabit(name: "Vitamins", reminderMinutes: 8 * 60, reminderLevel: .persistent, now: date(1))

        // 9:00 itself has passed too.
        #expect(try plan(store, now: date(10, 9)).map(\.kind) == [.lastCall])
        #expect(try plan(store, now: date(12, 13), dayType: { _ in .free }).map(\.kind) == [.freeDaySweep])
    }

    @Test func aSpanMixesDayTypesInTimeOrder() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(
            name: "Fiber", reminderMinutes: 7 * 60, secondChanceMinutes: 21 * 60, now: date(1)
        )
        let vitamins = try store.createHabit(name: "Vitamins", reminderMinutes: 6 * 60, now: date(1))
        try store.recordCompletion(of: vitamins, slot: .primary, at: date(11, 5))

        // Thursday 10 to Saturday 12; Saturday free.
        let weekendsFree: (Date) -> DayType = { [calendar] in
            [1, 7].contains(calendar.component(.weekday, from: $0)) ? .free : .routine
        }
        let reminders = try plan(store, now: date(10, 6, 30), days: 3, dayType: weekendsFree)
        #expect(reminders.map(\.identifier) == [
            "\(fiber.id.uuidString).2026-12-10.nudge",
            "\(fiber.id.uuidString).2026-12-10.secondChance",
            "\(fiber.id.uuidString).2026-12-11.nudge",
            "\(fiber.id.uuidString).2026-12-11.secondChance",
            "free.2026-12-12.freeDayNudge",
            "free.2026-12-12.freeDaySweep",
        ])
        #expect(reminders.map(\.date) == reminders.map(\.date).sorted())
    }

    @Test func identifiersAreStableBetweenPlans() throws {
        let store = try makeStore()
        _ = try store.createHabit(name: "Vitamins", reminderMinutes: 8 * 60, reminderLevel: .persistent, now: date(1))

        let early = try plan(store, now: date(10, 1), days: 2)
        let later = try plan(store, now: date(10, 8, 30), days: 2)
        #expect(Set(later.map(\.identifier)).isSubset(of: Set(early.map(\.identifier))))
        #expect(Set(early.map(\.identifier)).count == early.count)
    }

    @Test func thePlanStopsAtSixtyEarliestFirst() throws {
        let store = try makeStore()
        for hour in 6..<10 {
            _ = try store.createHabit(name: "Habit \(hour)", reminderMinutes: hour * 60, reminderLevel: .persistent, now: date(1))
        }
        // 4 habits × 3 reminders × 7 days = 84.
        let reminders = try plan(store, now: date(6), days: 7)
        #expect(reminders.count == ReminderPlan.maxReminders)
        #expect(reminders.map(\.date) == reminders.map(\.date).sorted())
        #expect(reminders.first?.date == date(6, 6))
        // 60 is five whole days of 12.
        #expect(reminders.last?.day == "2026-12-10")
    }
}
