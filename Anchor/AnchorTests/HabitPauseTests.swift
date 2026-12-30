//
//  HabitPauseTests.swift
//  AnchorTests
//

import Foundation
import Testing
@testable import Anchor

@MainActor
struct HabitPauseTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        // Weeks run Sunday to Saturday: Dec 6 to Dec 12, 2026.
        calendar.firstWeekday = 1
        return calendar
    }()

    /// Every day a routine day.
    let everyDay: Set<Int> = Set(1...7)

    func makeStore() throws -> AnchorStore {
        AnchorStore(
            container: try AnchorPersistence.makeContainer(inMemory: true),
            ownerID: UUID(),
            calendar: calendar
        )
    }

    /// A time on a day of 2026. Dec 10 is a Thursday.
    func date(_ day: Int, month: Int = 12, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    /// The `DayKey` of a day of 2026.
    func key(_ day: Int, month: Int = 12) -> String {
        String(format: "2026-%02d-%02d", month, day)
    }

    /// Checks `habit` off at 9 AM on each day of `days` in `month`.
    func checkOff(_ store: AnchorStore, _ habit: Habit, _ days: some Sequence<Int>, month: Int = 12) throws {
        for day in days {
            try store.recordCompletion(of: habit, slot: .primary, at: date(day, month: month, hour: 9))
        }
    }

    /// The names of the habits due on a routine day, as the Today screen
    /// would list them.
    func due(_ store: AnchorStore, on date: Date) throws -> [String] {
        DaySchedule.dueHabits(
            try store.habits(),
            on: date,
            dayType: .routine,
            weekCompletions: try store.liveCompletions(),
            pauses: try store.pauses(),
            calendar: calendar
        ).map(\.name)
    }

    // MARK: Due

    @Test func aPausedHabitIsNotDueAndIsDueAgainTheDayAfter() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(1))
        try store.createHabit(name: "Vitamins", now: date(2))
        try store.setPause(
            firstDay: key(8), lastDay: key(9), coversAllHabits: false, habitIDs: [fiber.id], now: date(8)
        )

        #expect(try due(store, on: date(7)) == ["Fiber", "Vitamins"])
        #expect(try due(store, on: date(8)) == ["Vitamins"])
        #expect(try due(store, on: date(9)) == ["Vitamins"])
        #expect(try due(store, on: date(10)) == ["Fiber", "Vitamins"])
    }

    @Test func aPauseOfAllHabitsCoversEveryHabit() throws {
        let store = try makeStore()
        try store.createHabit(name: "Fiber", now: date(1))
        try store.createHabit(name: "Drill", schedule: .weekdays([5]), now: date(1))
        try store.setPause(firstDay: key(10), lastDay: key(10), coversAllHabits: true, now: date(10))

        #expect(try due(store, on: date(10)).isEmpty)
        #expect(try due(store, on: date(11)) == ["Fiber"])
    }

    @Test func aCheckOffOnAPausedDayStillCountsAsDone() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(1))
        try store.createHabit(name: "Vitamins", now: date(1))
        try store.setPause(firstDay: key(10), lastDay: key(12), coversAllHabits: true, now: date(10))
        try store.recordCompletion(of: fiber, slot: .primary, at: date(10, hour: 9))

        let status = try store.todayStatus(at: date(10), workDays: everyDay)
        #expect(status.habits.map(\.name) == ["Fiber"])
        #expect(status.habits.first?.isDone == true)
        #expect(status.habits.first?.streak == 1)
    }

    @Test func aHabitPausedYesterdayIsNotOnTheYesterdayCard() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(1))
        try store.createHabit(name: "Vitamins", now: date(1))
        try store.setPause(
            firstDay: key(9), lastDay: key(11), coversAllHabits: false, habitIDs: [fiber.id], now: date(9)
        )

        let review = try store.yesterdayReview(at: date(10), workDays: everyDay)
        #expect(review.rows.map(\.name) == ["Vitamins"])
    }

    // MARK: Streaks and percentages

    @Test func aDailyStreakHoldsAcrossAPauseWithNoFreezeSpent() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(24, month: 11))
        // Seven days in a row bank one freeze.
        try checkOff(store, fiber, 24...30, month: 11)
        try checkOff(store, fiber, 4...5)

        // Without a pause, Dec 1 spends the freeze and Dec 2 breaks the streak.
        let unpaused = try store.habitStats(at: date(5), workDays: everyDay)
        #expect(unpaused.streak(for: fiber) == 2)
        #expect(unpaused.bankedFreezes == 0)

        try store.setPause(firstDay: key(1), lastDay: key(3), coversAllHabits: true, now: date(1))
        let paused = try store.habitStats(at: date(5), workDays: everyDay)
        #expect(paused.streak(for: fiber) == 9)
        #expect(paused.bankedFreezes == 1)
    }

    @Test func pausedDaysAreLeftOutOfTheThirtyDayPercentage() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(1))
        // Dec 3 missed, Dec 4 to 6 paused with a check-off on Dec 5, Dec 10 open.
        try checkOff(store, fiber, [1, 2, 5, 7, 8, 9])
        try store.setPause(firstDay: key(4), lastDay: key(6), coversAllHabits: true, now: date(4))

        let stats = try store.habitStats(at: date(10), workDays: everyDay)
        // Due: Dec 1, 2, 3, 5, 7, 8, 9. Done: all but Dec 3.
        #expect(stats.thirtyDayPercentage(for: fiber) == 6.0 / 7.0)
        // Dec 3 to Dec 10.
        let marks = stats.lastFourWeeks(for: fiber).suffix(8)
        #expect(Array(marks) == [.missed, .notDue, .done, .notDue, .done, .done, .done, .notDue])
    }

    @Test func aPausedWeekThatMissesItsTargetNeitherCountsNorBreaksTheWeekStreak() throws {
        let store = try makeStore()
        // Weeks: Nov 15–21, Nov 22–28, Nov 29–Dec 5, and the current Dec 6–12.
        let gym = try store.createHabit(name: "Gym", schedule: .timesPerWeek(2), now: date(15, month: 11))
        try checkOff(store, gym, [16, 17], month: 11)
        try checkOff(store, gym, [23, 30], month: 11)
        try checkOff(store, gym, [1])

        #expect(try store.habitStats(at: date(10), workDays: everyDay).streak(for: gym) == 1)

        try store.setPause(firstDay: key(25, month: 11), lastDay: key(27, month: 11), coversAllHabits: true, now: date(25, month: 11))
        #expect(try store.habitStats(at: date(10), workDays: everyDay).streak(for: gym) == 2)
    }

    @Test func aPausedWeekThatMeetsItsTargetStillCounts() throws {
        let store = try makeStore()
        let gym = try store.createHabit(name: "Gym", schedule: .timesPerWeek(2), now: date(29, month: 11))
        try checkOff(store, gym, [30], month: 11)
        try checkOff(store, gym, [1])
        try store.setPause(firstDay: key(3), lastDay: key(4), coversAllHabits: true, now: date(3))

        #expect(try store.habitStats(at: date(10), workDays: everyDay).streak(for: gym) == 1)
    }

    @Test func pausedDaysAreLeftOutOfATimesPerWeekSpan() throws {
        let store = try makeStore()
        let gym = try store.createHabit(name: "Gym", schedule: .timesPerWeek(3), now: date(1))
        try checkOff(store, gym, [5])

        // Dec 1 to 6, with an open today left out: 3 × 6 / 7 expected, 1 done.
        let unpaused = try #require(try store.habitStats(at: date(7), workDays: everyDay).thirtyDayPercentage(for: gym))
        #expect(abs(unpaused - 7.0 / 18.0) < 1e-9)

        // With Dec 1 to 3 paused the span is 3 days, so 3 × 3 / 7 are expected.
        try store.setPause(firstDay: key(1), lastDay: key(3), coversAllHabits: true, now: date(1))
        let percentage = try #require(try store.habitStats(at: date(7), workDays: everyDay).thirtyDayPercentage(for: gym))
        #expect(abs(percentage - 7.0 / 9.0) < 1e-9)
    }

    // MARK: Reminders

    @Test func aPausedHabitGetsNoReminders() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", reminderMinutes: 7 * 60, now: date(1))
        let vitamins = try store.createHabit(name: "Vitamins", reminderMinutes: 8 * 60, now: date(1))
        try store.setPause(
            firstDay: key(10), lastDay: key(11), coversAllHabits: false, habitIDs: [fiber.id], now: date(10)
        )

        let plan = ReminderPlan.reminders(
            habits: try store.habits(),
            completions: try store.liveCompletions(),
            pauses: try store.pauses(),
            dayType: { _ in .routine },
            now: date(10, hour: 0),
            days: 3,
            calendar: calendar
        )
        #expect(plan.filter { $0.habitID == fiber.id }.map(\.day) == [key(12)])
        #expect(plan.filter { $0.habitID == vitamins.id }.map(\.day) == [key(10), key(11), key(12)])
    }

    // MARK: Store

    @Test func setPauseAddsAPauseAndUpdatesTheLiveOne() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(1))
        #expect(try store.livePause(at: date(10)) == nil)

        let pause = try store.setPause(
            firstDay: key(10), lastDay: key(12), reason: .sick,
            coversAllHabits: false, habitIDs: [fiber.id], now: date(10)
        )
        #expect(pause.firstDay == key(10))
        #expect(pause.lastDay == key(12))
        #expect(pause.reason == .sick)
        #expect(pause.reasonRaw == "sick")
        #expect(!pause.coversAllHabits)
        #expect(pause.habitIDs == [fiber.id])
        #expect(try store.livePause(at: date(10))?.id == pause.id)

        let edited = try store.setPause(
            firstDay: key(9), lastDay: key(15), reason: nil, coversAllHabits: true,
            habitIDs: [fiber.id], now: date(11)
        )
        #expect(edited.id == pause.id)
        #expect(try store.pauses().count == 1)
        #expect(edited.firstDay == key(9))
        #expect(edited.lastDay == key(15))
        #expect(edited.reason == nil)
        #expect(edited.coversAllHabits)
        #expect(edited.habitIDs.isEmpty)
        #expect(edited.updatedAt == date(11))
    }

    @Test func aPauseThatHasEndedIsNotLiveAndANewOneIsAdded() throws {
        let store = try makeStore()
        let old = try store.setPause(firstDay: key(1), lastDay: key(3), coversAllHabits: true, now: date(1))
        #expect(try store.livePause(at: date(3))?.id == old.id)
        #expect(try store.livePause(at: date(4)) == nil)

        let new = try store.setPause(firstDay: key(10), lastDay: key(10), coversAllHabits: true, now: date(10))
        #expect(new.id != old.id)
        #expect(try store.pauses().map(\.firstDay) == [key(1), key(10)])
        #expect(old.lastDay == key(3))
    }

    @Test func setPauseKeepsTheLastDayWithinThirtyDaysOfTheFirst() throws {
        let store = try makeStore()
        let pause = try store.setPause(firstDay: key(10), lastDay: "2027-01-20", coversAllHabits: true, now: date(10))
        #expect(pause.lastDay == "2027-01-09")

        try store.setPause(firstDay: key(10), lastDay: key(8), coversAllHabits: true, now: date(10))
        #expect(pause.lastDay == key(10))
    }

    @Test func extendPauseMovesTheLastDayOneDayUpToTheLimit() throws {
        let store = try makeStore()
        #expect(try store.extendPause(now: date(10)) == nil)

        let pause = try store.setPause(firstDay: key(1), lastDay: key(10), coversAllHabits: true, now: date(1))
        try store.extendPause(now: date(10, hour: 18))
        #expect(pause.lastDay == key(11))
        #expect(pause.updatedAt == date(10, hour: 18))

        try store.setPause(firstDay: key(1), lastDay: key(30), coversAllHabits: true, now: date(10))
        try store.extendPause(now: date(10))
        #expect(pause.lastDay == key(31))
        // Dec 31 is 30 days after Dec 1, the limit.
        let unchanged = try store.extendPause(now: date(10))
        #expect(unchanged?.id == pause.id)
        #expect(pause.lastDay == key(31))
    }

    @Test func endPauseMakesTodayTheFirstDayBack() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(1))
        let pause = try store.setPause(firstDay: key(8), lastDay: key(14), coversAllHabits: true, now: date(8))
        #expect(try due(store, on: date(10)).isEmpty)

        try store.endPause(now: date(10, hour: 7))
        #expect(pause.lastDay == key(9))
        #expect(pause.deletedAt == nil)
        #expect(try store.livePause(at: date(10)) == nil)
        #expect(try store.pauses().count == 1)
        #expect(try due(store, on: date(9)).isEmpty)
        #expect(try due(store, on: date(10)) == [fiber.name])
    }

    @Test func endPauseOnItsFirstDayRemovesIt() throws {
        let store = try makeStore()
        try store.createHabit(name: "Fiber", now: date(1))
        let pause = try store.setPause(firstDay: key(10), lastDay: key(12), coversAllHabits: true, now: date(10))

        try store.endPause(now: date(10, hour: 15))
        #expect(pause.deletedAt == date(10, hour: 15))
        #expect(try store.pauses().isEmpty)
        #expect(try due(store, on: date(10)) == ["Fiber"])
        // A removed pause covers nothing even when passed in.
        #expect(!pause.covers(UUID(), on: key(11)))
    }

    @Test func endPauseDoesNothingWithoutALivePause() throws {
        let store = try makeStore()
        let pause = try store.setPause(firstDay: key(1), lastDay: key(3), coversAllHabits: true, now: date(1))
        try store.endPause(now: date(10))
        #expect(pause.lastDay == key(3))
        #expect(pause.deletedAt == nil)
    }

    // MARK: Editing a running pause

    /// Fiber and Vitamins, both done every day from Dec 1 to 17.
    func makeStreaks(_ store: AnchorStore) throws -> (fiber: Habit, vitamins: Habit) {
        let fiber = try store.createHabit(name: "Fiber", now: date(1))
        let vitamins = try store.createHabit(name: "Vitamins", now: date(1))
        try checkOff(store, fiber, 1...17)
        try checkOff(store, vitamins, 1...17)
        return (fiber, vitamins)
    }

    /// Saves an edit of `pause` the way the pause sheet does.
    func saveEdit(
        _ store: AnchorStore,
        of pause: HabitPause,
        lastDay: String,
        reason: PauseReason? = nil,
        checked: [Habit],
        now: Date
    ) throws {
        try PauseEdit.save(
            editing: pause,
            firstDay: pause.firstDay,
            lastDay: lastDay,
            reason: reason,
            checked: Set(checked.map(\.id)),
            habits: try store.habits(),
            store: store,
            now: now
        )
    }

    @Test func uncheckingAHabitInARunningPauseKeepsItsPastDaysPaused() throws {
        let store = try makeStore()
        let (fiber, vitamins) = try makeStreaks(store)
        let old = try store.setPause(
            firstDay: key(18), lastDay: key(24), reason: .sick, coversAllHabits: true, now: date(18)
        )

        try saveEdit(store, of: old, lastDay: key(24), reason: .travelling, checked: [fiber], now: date(23))

        let stats = try store.habitStats(at: date(23), workDays: everyDay)
        #expect(stats.streak(for: fiber) == 17)
        #expect(stats.streak(for: vitamins) == 17)
        #expect(stats.bankedFreezes == 3)
        #expect(try due(store, on: date(22)).isEmpty)
        #expect(try due(store, on: date(23)) == ["Vitamins"])

        let pauses = try store.pauses()
        #expect(pauses.map(\.firstDay) == [key(18), key(23)])
        #expect(pauses.map(\.lastDay) == [key(22), key(24)])
        #expect(pauses.map(\.coversAllHabits) == [true, false])
        #expect(pauses.map(\.reason) == [.sick, .travelling])
        #expect(pauses.last?.habitIDs == [fiber.id])
        #expect(pauses.first?.id == old.id)
    }

    @Test func aHabitAddedToARunningPauseIsPausedFromToday() throws {
        let store = try makeStore()
        let (fiber, vitamins) = try makeStreaks(store)
        try checkOff(store, vitamins, 18...21)
        let old = try store.setPause(
            firstDay: key(18), lastDay: key(24), coversAllHabits: false, habitIDs: [fiber.id], now: date(18)
        )

        try saveEdit(store, of: old, lastDay: key(25), checked: [fiber, vitamins], now: date(23))

        // Dec 22 was due and missed for Vitamins, and stays so.
        #expect(try due(store, on: date(22)) == ["Vitamins"])
        #expect(try due(store, on: date(23)).isEmpty)
        #expect(try due(store, on: date(25)).isEmpty)
        #expect(try due(store, on: date(26)) == ["Fiber", "Vitamins"])
        let pauses = try store.pauses()
        #expect(pauses.map(\.lastDay) == [key(22), key(25)])
        #expect(pauses.map(\.coversAllHabits) == [false, true])
        #expect(try store.habitStats(at: date(23), workDays: everyDay).streak(for: fiber) == 17)
    }

    @Test func changingOnlyTheLengthOrReasonUpdatesTheOnePause() throws {
        let store = try makeStore()
        let (fiber, _) = try makeStreaks(store)
        let pause = try store.setPause(
            firstDay: key(18), lastDay: key(24), coversAllHabits: false, habitIDs: [fiber.id], now: date(18)
        )

        try saveEdit(store, of: pause, lastDay: key(27), reason: .injured, checked: [fiber], now: date(23))

        #expect(try store.pauses().map(\.id) == [pause.id])
        #expect(pause.firstDay == key(18))
        #expect(pause.lastDay == key(27))
        #expect(pause.reason == .injured)
        #expect(pause.habitIDs == [fiber.id])
    }

    @Test func anEditCannotEndARunningPauseInThePast() throws {
        let store = try makeStore()
        let (fiber, vitamins) = try makeStreaks(store)
        let pause = try store.setPause(firstDay: key(18), lastDay: key(24), coversAllHabits: true, now: date(18))

        // "3 days" chosen while it was still Dec 20.
        try saveEdit(store, of: pause, lastDay: key(20), checked: [fiber, vitamins], now: date(23))

        #expect(try store.pauses().map(\.id) == [pause.id])
        #expect(pause.lastDay == key(23))
    }

    @Test func aPauseThatStartsTodayIsUpdatedWhenItsHabitsChange() throws {
        let store = try makeStore()
        let (fiber, _) = try makeStreaks(store)
        let pause = try store.setPause(firstDay: key(18), lastDay: key(24), coversAllHabits: true, now: date(18))

        try saveEdit(store, of: pause, lastDay: key(20), checked: [fiber], now: date(18, hour: 15))

        #expect(try store.pauses().map(\.id) == [pause.id])
        #expect(pause.firstDay == key(18))
        #expect(pause.lastDay == key(20))
        #expect(!pause.coversAllHabits)
        #expect(pause.habitIDs == [fiber.id])
    }

    @Test func aRunningPauseIsSplitAtTheDayStart() throws {
        let store = AnchorStore(
            container: try AnchorPersistence.makeContainer(inMemory: true),
            ownerID: UUID(),
            calendar: calendar,
            dayStartMinutes: 19 * 60 + 30
        )
        let (fiber, vitamins) = try makeStreaks(store)
        let old = try store.setPause(firstDay: key(18), lastDay: key(24), coversAllHabits: true, now: date(18))

        // 8 PM on Dec 22 is already the day named Dec 23.
        let now = date(22, hour: 20)
        try saveEdit(store, of: old, lastDay: key(24), checked: [fiber], now: now)

        let pauses = try store.pauses()
        #expect(pauses.map(\.firstDay) == [key(18), key(23)])
        #expect(pauses.map(\.lastDay) == [key(22), key(24)])
        #expect(try store.todayStatus(at: now, workDays: everyDay).habits.map(\.name) == ["Vitamins"])
        let stats = try store.habitStats(at: now, workDays: everyDay)
        #expect(stats.streak(for: fiber) == 17)
        #expect(stats.streak(for: vitamins) == 17)
        #expect(stats.bankedFreezes == 3)
    }

    /// The state the store is in when the running pause was ended but the
    /// new one could not be saved. Checking the first habits again before
    /// the second try must not bring the old first day back.
    @Test(arguments: [false, true])
    func savingAgainAfterTheRunningPauseEndedAddsTheNewOneFromToday(allChecked: Bool) throws {
        let store = try makeStore()
        let (fiber, vitamins) = try makeStreaks(store)
        let old = try store.setPause(firstDay: key(18), lastDay: key(24), coversAllHabits: true, now: date(18))
        try store.endPause(now: date(23))

        try saveEdit(store, of: old, lastDay: key(24), checked: allChecked ? [fiber, vitamins] : [fiber], now: date(23))

        let pauses = try store.pauses()
        #expect(pauses.map(\.firstDay) == [key(18), key(23)])
        #expect(pauses.map(\.lastDay) == [key(22), key(24)])
        #expect(pauses.last?.coversAllHabits == allChecked)
    }
}
