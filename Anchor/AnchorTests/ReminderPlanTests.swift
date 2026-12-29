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
            pauses: try store.pauses(),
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

    @Test func aWindowThatClosesAtMidnightLastsUntilTheDayEnds() throws {
        let store = try makeStore()
        _ = try store.createHabit(
            name: "Vitamins", reminderMinutes: 8 * 60, windowEndMinutes: 0,
            reminderLevel: .persistent, now: date(1)
        )

        let reminders = try plan(store, now: date(10))
        #expect(reminders.map(\.kind) == [.nudge, .followUp, .lastCall])
        #expect(reminders.map(\.date) == [date(10, 8), date(10, 9), date(10, 23, 30)])
    }

    @Test func aLastCallComesNoLaterThan30MinutesBeforeTheDayEnds() throws {
        let store = try makeStore()
        // Three hours after the nudge would be 1:00 AM.
        _ = try store.createHabit(name: "Vitamins", reminderMinutes: 22 * 60, reminderLevel: .persistent, now: date(1))

        let reminders = try plan(store, now: date(10))
        #expect(reminders.map(\.kind) == [.nudge, .followUp, .lastCall])
        #expect(reminders.map(\.date) == [date(10, 22), date(10, 23), date(10, 23, 30)])
    }

    @Test func aPersistentHabitInTheDaysLastHalfHourGetsOnlyItsNudge() throws {
        let store = try makeStore()
        // The last call would be 11:30 PM, the same minute as the nudge.
        _ = try store.createHabit(name: "Vitamins", reminderMinutes: 23 * 60 + 30, reminderLevel: .persistent, now: date(1))

        let reminders = try plan(store, now: date(10))
        #expect(reminders.map(\.kind) == [.nudge])
        #expect(reminders.map(\.date) == [date(10, 23, 30)])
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
        #expect(reminders.map(\.date) == [date(12, 12), date(12, 17)])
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

    // MARK: Daylight-saving days

    /// A clock time in New York on any day, for the changeover days
    /// outside December 2026.
    func clock(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    func utc(_ iso: String) -> Date {
        ISO8601DateFormatter().date(from: iso)!
    }

    @Test func anOrdinaryDayKeepsItsClockTimes() throws {
        let store = try makeStore()
        _ = try store.createHabit(
            name: "Vitamins", reminderMinutes: 8 * 60, secondChanceMinutes: 21 * 60,
            reminderLevel: .persistent, now: date(1)
        )

        let reminders = try plan(store, now: date(10))
        // EST is UTC-5.
        #expect(reminders.map(\.date) == [
            utc("2026-12-10T13:00:00Z"), utc("2026-12-10T14:00:00Z"),
            utc("2026-12-10T16:00:00Z"), utc("2026-12-11T02:00:00Z"),
        ])
    }

    @Test func theSpringChangeoverKeepsClockTimes() throws {
        let store = try makeStore()
        _ = try store.createHabit(
            name: "Vitamins", reminderMinutes: 8 * 60, secondChanceMinutes: 21 * 60,
            reminderLevel: .persistent, now: clock(2027, 3, 1)
        )

        // Clocks go from 2:00 EST to 3:00 EDT on March 14, 2027.
        let reminders = try plan(store, now: clock(2027, 3, 14))
        #expect(reminders.map(\.kind) == [.nudge, .followUp, .lastCall, .secondChance])
        // EDT is UTC-4.
        #expect(reminders.map(\.date) == [
            utc("2027-03-14T12:00:00Z"), utc("2027-03-14T13:00:00Z"),
            utc("2027-03-14T15:00:00Z"), utc("2027-03-15T01:00:00Z"),
        ])
    }

    @Test func aTimeInTheSkippedHourMovesToTheNextValidTime() throws {
        let store = try makeStore()
        _ = try store.createHabit(name: "Fiber", reminderMinutes: 2 * 60 + 30, now: clock(2027, 3, 1))

        let reminders = try plan(store, now: clock(2027, 3, 14))
        // 2:30 does not exist; 3:00 EDT is the next valid time.
        #expect(reminders.map(\.date) == [utc("2027-03-14T07:00:00Z")])
    }

    @Test func theAutumnChangeoverKeepsClockTimes() throws {
        let store = try makeStore()
        _ = try store.createHabit(
            name: "Vitamins", reminderMinutes: 8 * 60, secondChanceMinutes: 21 * 60,
            reminderLevel: .persistent, now: clock(2026, 10, 1)
        )

        // Clocks go from 2:00 EDT back to 1:00 EST on November 1, 2026.
        let reminders = try plan(store, now: clock(2026, 11, 1))
        #expect(reminders.map(\.kind) == [.nudge, .followUp, .lastCall, .secondChance])
        // EST is UTC-5.
        #expect(reminders.map(\.date) == [
            utc("2026-11-01T13:00:00Z"), utc("2026-11-01T14:00:00Z"),
            utc("2026-11-01T16:00:00Z"), utc("2026-11-02T02:00:00Z"),
        ])
    }

    @Test func aTimeInTheRepeatedHourIsItsFirstOccurrence() throws {
        let store = try makeStore()
        _ = try store.createHabit(name: "Fiber", reminderMinutes: 1 * 60 + 30, now: clock(2026, 10, 1))

        let reminders = try plan(store, now: clock(2026, 11, 1))
        // 1:30 EDT, before the clocks go back.
        #expect(reminders.map(\.date) == [utc("2026-11-01T05:30:00Z")])
    }

    @Test func aLateLastCallComes30MinutesBeforeTheSpringChangeoverDay() throws {
        let store = try makeStore()
        _ = try store.createHabit(name: "Vitamins", reminderMinutes: 23 * 60, reminderLevel: .persistent, now: clock(2027, 3, 1))

        // March 13 at 11:00 and 11:30 PM EST. Three hours after the nudge
        // would be in the skipped hour on the 14th.
        let reminders = try plan(store, now: clock(2027, 3, 13))
        #expect(reminders.map(\.kind) == [.nudge, .lastCall])
        #expect(reminders.map(\.date) == [utc("2027-03-14T04:00:00Z"), utc("2027-03-14T04:30:00Z")])
    }

    // MARK: Pause ending

    /// The `DayKey` of a day of December 2026.
    func key(_ day: Int) -> String {
        DayKey.string(for: date(day), calendar: calendar)
    }

    func pauseEndings(_ store: AnchorStore, now: Date, days: Int = 7) throws -> [PlannedReminder] {
        try plan(store, now: now, days: days).filter { $0.kind == .pauseEnding }
    }

    @Test func aPauseEndingIsPlannedAt1PMOnTheLastDayOnly() throws {
        let store = try makeStore()
        _ = try store.createHabit(name: "Fiber", now: date(1))
        _ = try store.createHabit(name: "Workout", now: date(1))
        let pause = try store.setPause(firstDay: key(10), lastDay: key(12), coversAllHabits: true, now: date(10, 8))

        let endings = try pauseEndings(store, now: date(10, 9))
        #expect(endings.count == 1)
        let ending = try #require(endings.first)
        #expect(ending.identifier == "pause.\(pause.id.uuidString).2026-12-12.pauseEnding")
        #expect(ending.date == date(12, 13))
        #expect(ending.day == "2026-12-12")
        #expect(ending.habitID == nil)
        #expect(ending.pausedHabitCount == 2)
        #expect(ending.coversAllHabits)
    }

    @Test func aPauseEndingIsNotPlannedOnce1PMHasPassed() throws {
        let store = try makeStore()
        _ = try store.createHabit(name: "Fiber", now: date(1))
        try store.setPause(firstDay: key(10), lastDay: key(12), coversAllHabits: true, now: date(10, 8))

        #expect(try pauseEndings(store, now: date(12, 12, 59)).map(\.date) == [date(12, 13)])
        #expect(try pauseEndings(store, now: date(12, 13)).isEmpty)
        #expect(try pauseEndings(store, now: date(12, 22)).isEmpty)
    }

    @Test func extendingAPauseReplacesItsEnding() throws {
        let store = try makeStore()
        _ = try store.createHabit(name: "Fiber", now: date(1))
        let pause = try store.setPause(firstDay: key(10), lastDay: key(12), coversAllHabits: true, now: date(10, 8))
        let before = try pauseEndings(store, now: date(10, 9)).map(\.identifier)

        try store.extendPause(now: date(10, 9))
        let after = try pauseEndings(store, now: date(10, 9))
        #expect(after.map(\.identifier) == ["pause.\(pause.id.uuidString).2026-12-13.pauseEnding"])
        #expect(after.map(\.date) == [date(13, 13)])
        #expect(Set(before).isDisjoint(with: Set(after.map(\.identifier))))
    }

    @Test func anEndedOrRemovedPauseHasNoEnding() throws {
        let store = try makeStore()
        _ = try store.createHabit(name: "Fiber", now: date(1))
        try store.setPause(firstDay: key(10), lastDay: key(14), coversAllHabits: true, now: date(10, 8))
        #expect(try pauseEndings(store, now: date(11, 9)).count == 1)

        // Ended on Dec 11, the last day becomes Dec 10, which is over.
        try store.endPause(now: date(11, 9))
        #expect(try pauseEndings(store, now: date(11, 9)).isEmpty)

        // Ended on its own first day, the pause is removed.
        try store.setPause(firstDay: key(11), lastDay: key(13), coversAllHabits: true, now: date(11, 10))
        #expect(try pauseEndings(store, now: date(11, 10)).count == 1)
        try store.endPause(now: date(11, 10))
        #expect(try pauseEndings(store, now: date(11, 10)).isEmpty)
    }

    @Test func aPauseEndingIsPlannedBeyondTheSevenDays() throws {
        let store = try makeStore()
        _ = try store.createHabit(name: "Fiber", now: date(1))
        try store.setPause(firstDay: key(10), lastDay: key(24), coversAllHabits: true, now: date(10, 8))

        #expect(try pauseEndings(store, now: date(10, 9)).map(\.date) == [date(24, 13)])
    }

    @Test func aPauseEndingCountsOnlyTheLiveHabitsItCovers() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(1))
        let workout = try store.createHabit(name: "Workout", now: date(1))
        _ = try store.createHabit(name: "Water", now: date(1))
        try store.setPause(
            firstDay: key(10), lastDay: key(12), coversAllHabits: false,
            habitIDs: [fiber.id, workout.id], now: date(10, 8)
        )

        let ending = try #require(try pauseEndings(store, now: date(10, 9)).first)
        #expect(ending.pausedHabitCount == 2)
        #expect(!ending.coversAllHabits)

        try store.deleteHabit(workout)
        #expect(try pauseEndings(store, now: date(10, 9)).map(\.pausedHabitCount) == [1])

        // A pause left covering no live habit has nothing to announce.
        try store.deleteHabit(fiber)
        #expect(try pauseEndings(store, now: date(10, 9)).isEmpty)
    }

    @Test func aPauseEndingCountsTowardTheLimitOfSixty() throws {
        let store = try makeStore()
        var habits: [Habit] = []
        for hour in 6..<10 {
            habits.append(try store.createHabit(
                name: "Habit \(hour)", reminderMinutes: hour * 60, reminderLevel: .persistent, now: date(1)
            ))
        }
        try store.setPause(
            firstDay: key(6), lastDay: key(7), coversAllHabits: false, habitIDs: [habits[3].id], now: date(6)
        )

        // Dec 6 and 7: 3 habits × 3 plus the ending on Dec 7 = 19. Dec 8 to
        // 10: 36 more. So the 60th is the fifth reminder on Dec 11.
        let reminders = try plan(store, now: date(6), days: 7)
        #expect(reminders.count == ReminderPlan.maxReminders)
        #expect(reminders.filter { $0.kind == .pauseEnding }.map(\.date) == [date(7, 13)])
        #expect(reminders.last?.day == "2026-12-11")
        #expect(reminders.filter { $0.day == "2026-12-11" }.count == 5)
    }

    // MARK: Skips

    /// The plan with the store's skips, which `plan` leaves out.
    func planWithSkips(
        _ store: AnchorStore,
        now: Date,
        days: Int = 1,
        dayType: (Date) -> DayType = { _ in .routine }
    ) throws -> [PlannedReminder] {
        ReminderPlan.reminders(
            habits: try store.habits(),
            completions: try store.liveCompletions(),
            pauses: try store.pauses(),
            skips: try store.liveSkips(),
            dayType: dayType,
            now: now,
            days: days,
            calendar: calendar
        )
    }

    @Test func aSkippedHabitGetsNoMoreRemindersThatDayOnly() throws {
        let store = try makeStore()
        let vitamins = try store.createHabit(
            name: "Vitamins", reminderMinutes: 8 * 60, secondChanceMinutes: 19 * 60, reminderLevel: .persistent, now: date(1, 1)
        )
        let fiber = try store.createHabit(name: "Fiber", reminderMinutes: 9 * 60, now: date(1, 2))
        let before = try planWithSkips(store, now: date(10, 7), days: 2)

        let skip = try #require(try store.skip(habitID: vitamins.id, at: date(10, 7)))
        let after = try planWithSkips(store, now: date(10, 7), days: 2)
        #expect(after.filter { $0.day == "2026-12-10" }.map(\.habitID) == [fiber.id])
        // The next day's do not change.
        #expect(after.filter { $0.day == "2026-12-11" } == before.filter { $0.day == "2026-12-11" })
        #expect(after.contains { $0.day == "2026-12-11" && $0.habitID == vitamins.id })

        // Unskipped at 8:30, only the ones still ahead come back.
        try store.unskip(skip, now: date(10, 8, 30))
        let unskipped = try planWithSkips(store, now: date(10, 8, 30)).filter { $0.habitID == vitamins.id }
        #expect(unskipped.map(\.kind) == [.followUp, .lastCall, .secondChance])
    }

    @Test func freeDayRemindersIgnoreASkip() throws {
        let store = try makeStore()
        let vitamins = try store.createHabit(name: "Vitamins", now: date(1))
        try store.skip(habitID: vitamins.id, at: date(10, 7))

        let reminders = try planWithSkips(store, now: date(10, 8)) { _ in .free }
        #expect(reminders.map(\.kind) == [.freeDayNudge, .freeDaySweep])
    }
}
