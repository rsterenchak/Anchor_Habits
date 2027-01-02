//
//  HabitStatsTests.swift
//  AnchorTests
//

import Foundation
import Testing
@testable import Anchor

@MainActor
struct HabitStatsTests {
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

    /// A time on a day of 2026. Dec 10 is a Thursday.
    func date(_ day: Int, month: Int = 12, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    /// Checks `habit` off on each day of `days` in `month`, and returns the completions.
    func checkOff(
        _ store: AnchorStore,
        _ habit: Habit,
        _ days: some Sequence<Int>,
        month: Int = 12
    ) throws -> [Completion] {
        try days.map { try store.recordCompletion(of: habit, slot: .primary, at: date($0, month: month, hour: 9)) }
    }

    /// Every day a routine day.
    func stats(
        _ store: AnchorStore,
        _ completions: [Completion],
        at date: Date,
        dayType: @escaping (Date) -> DayType = { _ in .routine }
    ) throws -> HabitStats {
        HabitStats(
            habits: try store.habits(),
            completions: completions,
            pauses: try store.pauses(),
            date: date,
            calendar: calendar,
            dayType: dayType
        )
    }

    /// Saturdays and Sundays free, other days routine.
    var weekendsFree: (Date) -> DayType {
        let calendar = calendar
        return { [1, 7].contains(calendar.component(.weekday, from: $0)) ? .free : .routine }
    }

    // MARK: Streak

    @Test func streakCountsDueDaysBackAndAnOpenTodayDoesNotBreakIt() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(1))
        // Dec 6 missed, Dec 7 to 9 done.
        var done = try checkOff(store, fiber, 1...5) + checkOff(store, fiber, 7...9)

        #expect(try stats(store, done, at: date(10)).streak(for: fiber) == 3)

        done += try checkOff(store, fiber, [10])
        #expect(try stats(store, done, at: date(10)).streak(for: fiber) == 4)

        // Tomorrow, with nothing done yet, still counts through today.
        #expect(try stats(store, done, at: date(11)).streak(for: fiber) == 4)
        // The day after that, tomorrow was missed.
        #expect(try stats(store, done, at: date(12)).streak(for: fiber) == 0)
    }

    @Test func streakPassesOverDaysTheHabitIsNotScheduled() throws {
        let store = try makeStore()
        // Monday, Wednesday, Friday, from Monday Nov 30, which was missed.
        let workout = try store.createHabit(name: "Workout", schedule: .weekdays([2, 4, 6]), now: date(30, month: 11))
        let done = try checkOff(store, workout, [2, 4, 7, 9])

        #expect(try stats(store, done, at: date(10)).streak(for: workout) == 4)
    }

    @Test func streakPassesOverFreeDaysOnlyForHabitsThatSkipThem() throws {
        let store = try makeStore()
        let vitamins = try store.createHabit(name: "Vitamins", skipOnFreeDays: true, now: date(1))
        let fiber = try store.createHabit(name: "Fiber", now: date(1))
        // Thursday Dec 3 to Wednesday Dec 9, skipping the weekend of Dec 5 and 6.
        let days = [3, 4, 7, 8, 9]
        let done = try checkOff(store, vitamins, days) + checkOff(store, fiber, days)

        let stats = try stats(store, done, at: date(10), dayType: weekendsFree)
        #expect(stats.streak(for: vitamins) == 5)
        #expect(stats.streak(for: fiber) == 3)
    }

    @Test func undoneCompletionsDoNotCount() throws {
        let store = try makeStore()
        // Started Dec 4 so the streak stays short of earning a freeze.
        let fiber = try store.createHabit(name: "Fiber", now: date(4))
        let done = try checkOff(store, fiber, 4...9)
        try store.undo(try #require(done.last))

        let stats = try stats(store, done, at: date(10))
        #expect(stats.streak(for: fiber) == 0)
        #expect(stats.thirtyDayPercentage(for: fiber) == 5.0 / 6.0)
    }

    @Test func timesPerWeekStreakCountsWeeksThatMetTheTarget() throws {
        let store = try makeStore()
        let workout = try store.createHabit(name: "Workout", schedule: .timesPerWeek(2), now: date(15, month: 11))
        // Nov 15 to 21: once, short. Nov 22 to 28: twice. Nov 29 to Dec 5: three times.
        var done = try checkOff(store, workout, [16], month: 11)
            + checkOff(store, workout, [23, 26], month: 11)
            + checkOff(store, workout, [29, 30], month: 11)
            + checkOff(store, workout, [3])
            // This week, once so far.
            + checkOff(store, workout, [7])

        // The current week has not met its target, so it neither counts nor breaks.
        #expect(try stats(store, done, at: date(10)).streak(for: workout) == 2)

        done += try checkOff(store, workout, [9])
        #expect(try stats(store, done, at: date(10)).streak(for: workout) == 3)

        // A week that fell short ends the streak.
        #expect(try stats(store, done, at: date(17)).streak(for: workout) == 3)
        #expect(try stats(store, done, at: date(20)).streak(for: workout) == 0)
    }

    // MARK: Freezes

    @Test func aStreakEarnsAFreezeAtEachMultipleOfSeven() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(1))
        var done = try checkOff(store, fiber, 1...6)

        #expect(try stats(store, done, at: date(6)).bankedFreezes == 0)

        // Today's check-off earns its freeze before the day ends.
        done += try checkOff(store, fiber, [7])
        #expect(try stats(store, done, at: date(7)).bankedFreezes == 1)

        done += try checkOff(store, fiber, 8...14)
        let stats = try stats(store, done, at: date(15))
        #expect(stats.bankedFreezes == 2)
        #expect(stats.streak(for: fiber) == 14)
    }

    @Test func aFreezeCoversAMissWithoutAddingToTheStreak() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(1))
        // Seven days earn a freeze, Dec 8 is missed, Dec 9 and 10 done.
        let done = try checkOff(store, fiber, 1...7) + checkOff(store, fiber, 9...10)

        let stats = try stats(store, done, at: date(11))
        #expect(stats.streak(for: fiber) == 9)
        #expect(stats.bankedFreezes == 0)
        // The frozen day still counts as missed.
        #expect(stats.thirtyDayPercentage(for: fiber) == 9.0 / 10.0)
    }

    @Test func thePoolHoldsAtMostThree() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(1, month: 11))
        // 28 days in a row reach four multiples of seven.
        let done = try checkOff(store, fiber, 1...28, month: 11)

        let stats = try stats(store, done, at: date(29, month: 11))
        #expect(stats.streak(for: fiber) == 28)
        #expect(stats.bankedFreezes == HabitStats.maxFreezes)
        #expect(HabitStats.maxFreezes == 3)
    }

    @Test(arguments: [true, false])
    func freezesAreSharedAndTheLongestStreakSpendsFirst(shorterComesFirst: Bool) throws {
        let store = try makeStore()
        // Fiber earns the only freeze. Vitamins was made first, but its
        // streak is the shorter one on Dec 8.
        let vitamins = try store.createHabit(name: "Vitamins", now: date(1, hour: 8))
        let fiber = try store.createHabit(name: "Fiber", now: date(1))
        try store.setRoutineOrder(shorterComesFirst ? [vitamins.id, fiber.id] : [fiber.id, vitamins.id])
        let done = try checkOff(store, fiber, 1...7) + checkOff(store, vitamins, [7])
            // Both missed Dec 8, both done Dec 9.
            + checkOff(store, fiber, [9]) + checkOff(store, vitamins, [9])

        let stats = try stats(store, done, at: date(10))
        #expect(stats.streak(for: fiber) == 8)
        #expect(stats.streak(for: vitamins) == 1)
        #expect(stats.bankedFreezes == 0)
    }

    /// Made at the same moment, the habit with the lower id goes first.
    @Test(arguments: [true, false], [true, false])
    func equalStreaksGiveTheFreezeToTheHabitMadeFirst(firstMadeComesFirst: Bool, sameMoment: Bool) throws {
        let store = try makeStore()
        // Walk banks the only freeze on Dec 7 and is never missed.
        let walk = try store.createHabit(name: "Walk", now: date(1))
        var pair = [
            try store.createHabit(name: "Fiber", now: date(6, hour: 7)),
            try store.createHabit(name: "Vitamins", now: date(6, hour: sameMoment ? 7 : 8)),
        ]
        if sameMoment { pair.sort { $0.id.uuidString < $1.id.uuidString } }
        let (first, second) = (pair[0], pair[1])
        try store.setRoutineOrder([walk.id] + (firstMadeComesFirst ? [first.id, second.id] : [second.id, first.id]))
        // Both have a streak of 2 when they are missed on Dec 8.
        let done = try checkOff(store, walk, 1...8) + checkOff(store, first, 6...7) + checkOff(store, second, 6...7)

        let stats = try stats(store, done, at: date(9))
        #expect(stats.streak(for: first) == 2)
        #expect(stats.streak(for: second) == 0)
        #expect(stats.streak(for: walk) == 8)
        #expect(stats.bankedFreezes == 0)
    }

    @Test(arguments: [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]])
    func everyOrderOfTheHabitsGivesTheSameStreaksAndBank(order: [Int]) throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(1, month: 11))
        let vitamins = try store.createHabit(name: "Vitamins", now: date(4, month: 11))
        let reading = try store.createHabit(name: "Reading", now: date(6, month: 11))
        // The days left out are the misses. The pool is too small for those of
        // Nov 9, where only Fiber's streak of 8 holds, and of Nov 21, where
        // Vitamins' 11 goes before Reading's 10.
        let done = try checkOff(store, fiber, (1...30).filter { ![9, 18, 28].contains($0) }, month: 11)
            + checkOff(store, fiber, (1...9).filter { $0 != 6 })
            + checkOff(store, vitamins, (4...30).filter { ![9, 21, 28].contains($0) }, month: 11)
            + checkOff(store, vitamins, (1...9).filter { $0 != 3 })
            + checkOff(store, reading, (6...30).filter { ![9, 18, 21].contains($0) }, month: 11)
            + checkOff(store, reading, (1...9).filter { $0 != 6 })

        let habits = [fiber, vitamins, reading]
        try store.setRoutineOrder(order.map { habits[$0].id })

        let stats = try stats(store, done, at: date(10))
        #expect(habits.map { stats.streak(for: $0) } == [35, 27, 17])
        #expect(stats.bankedFreezes == 2)
        #expect(habits.map { stats.thirtyDayPercentage(for: $0) } == [26.0 / 29.0, 26.0 / 29.0, 26.0 / 29.0])
    }

    @Test func aMissWithAnEmptyPoolBreaksTheStreak() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(1))
        // Six days, one short of a freeze, then Dec 7 missed.
        let done = try checkOff(store, fiber, 1...6) + checkOff(store, fiber, [8])

        let stats = try stats(store, done, at: date(9))
        #expect(stats.streak(for: fiber) == 1)
        #expect(stats.bankedFreezes == 0)
    }

    /// Reading is due every day and never done; Fiber is done every day from
    /// Dec 1 and first missed on Dec 17.
    @Test(arguments: [true, false])
    func aHabitWithNoStreakSpendsNoFreeze(skippedComesFirst: Bool) throws {
        let store = try makeStore()
        let reading = try store.createHabit(name: "Reading", now: date(1))
        let fiber = try store.createHabit(name: "Fiber", now: date(1))
        try store.setRoutineOrder(skippedComesFirst ? [reading.id, fiber.id] : [fiber.id, reading.id])

        // The freeze Fiber's seventh check-off banks is still there the next morning.
        var done = try checkOff(store, fiber, 1...7)
        let eighth = try stats(store, done, at: date(8))
        #expect(eighth.bankedFreezes == 1)
        #expect(eighth.streak(for: fiber) == 7)
        #expect(eighth.streak(for: reading) == 0)

        done += try checkOff(store, fiber, 8...16)
        #expect(try stats(store, done, at: date(17)).bankedFreezes == 2)

        // Both missed Dec 17: only Fiber has a streak to hold.
        let afterMiss = try stats(store, done, at: date(18))
        #expect(afterMiss.streak(for: fiber) == 16)
        #expect(afterMiss.streak(for: reading) == 0)
        #expect(afterMiss.bankedFreezes == 1)
    }

    @Test func aStreakOfOneStillSpendsAFreeze() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(1))
        let reading = try store.createHabit(name: "Reading", now: date(7))
        // Fiber banks a freeze on Dec 7, Reading's first day. Reading is missed Dec 8.
        let done = try checkOff(store, fiber, 1...8) + checkOff(store, reading, [7])

        #expect(try stats(store, done, at: date(8)).bankedFreezes == 1)

        let stats = try stats(store, done, at: date(9))
        #expect(stats.streak(for: reading) == 1)
        #expect(stats.streak(for: fiber) == 8)
        #expect(stats.bankedFreezes == 0)
    }

    @Test func timesPerWeekHabitsNeitherEarnNorUseFreezes() throws {
        let store = try makeStore()
        // Every day for three weeks, Nov 15 to Dec 5.
        let walk = try store.createHabit(name: "Walk", schedule: .timesPerWeek(1), now: date(15, month: 11))
        // Done Nov 16, then the weeks of Nov 22 and Nov 29 missed.
        let workout = try store.createHabit(name: "Workout", schedule: .timesPerWeek(1), now: date(15, month: 11))
        let walks = try checkOff(store, walk, 15...30, month: 11) + checkOff(store, walk, 1...5)
        let workouts = try checkOff(store, workout, [16], month: 11)

        let alone = try stats(store, walks + workouts, at: date(10))
        #expect(alone.streak(for: walk) == 3)
        #expect(alone.bankedFreezes == 0)

        // Fiber banks two freezes from Nov 22 on; Workout's missed weeks spend none.
        let fiber = try store.createHabit(name: "Fiber", now: date(22, month: 11))
        let fibers = try checkOff(store, fiber, 22...30, month: 11) + checkOff(store, fiber, 1...9)
        let shared = try stats(store, walks + workouts + fibers, at: date(10))
        #expect(shared.streak(for: workout) == 0)
        #expect(shared.streak(for: fiber) == 18)
        #expect(shared.bankedFreezes == 2)
    }

    // MARK: Deleted habits

    /// The days from Nov 1, 2026 with these numbers, so 31 is Dec 1.
    func check(_ store: AnchorStore, _ habit: Habit, _ days: [Int]) throws {
        for day in days {
            try store.recordCompletion(of: habit, slot: .primary, at: date(day, month: 11, hour: 9))
        }
    }

    /// The store's own numbers, with every day a routine day.
    func storeStats(_ store: AnchorStore, on day: Int) throws -> HabitStats {
        try store.habitStats(at: date(day, month: 11, hour: 20), workDays: Set(1...7))
    }

    @Test func deletingAHabitLeavesTheStreakItsFreezeSaved() throws {
        let store = try makeStore()
        // Walk banks the only freeze on Nov 7. It covers Fiber's miss on Nov 8,
        // when Fiber's streak is 3 and Walk is done.
        let walk = try store.createHabit(name: "Walk", now: date(1, month: 11))
        let fiber = try store.createHabit(name: "Fiber", now: date(5, month: 11))
        try check(store, walk, Array(1...10))
        try check(store, fiber, [5, 6, 7, 9, 10])
        let before = try storeStats(store, on: 10)
        #expect(before.streak(for: fiber) == 5)
        #expect(before.bankedFreezes == 0)

        try store.deleteHabit(walk, now: date(10, month: 11))

        let after = try storeStats(store, on: 10)
        #expect(after.streak(for: fiber) == 5)
        #expect(after.bankedFreezes == 0)

        // A month on Fiber has banked at 7, 14, 21, 28 and 35, and the pool is full.
        try check(store, fiber, Array(11...40))
        let later = try storeStats(store, on: 40)
        #expect(later.streak(for: fiber) == 35)
        #expect(later.bankedFreezes == HabitStats.maxFreezes)
    }

    @Test func deletingAHabitHandsOutNoneOfTheFreezesItSpent() throws {
        let store = try makeStore()
        // Fiber banks a freeze on Nov 7 that Walk's miss spends on Nov 8, so
        // Fiber's own miss on Nov 9 breaks its streak.
        let fiber = try store.createHabit(name: "Fiber", now: date(1, month: 11))
        let walk = try store.createHabit(name: "Walk", now: date(5, month: 11))
        try check(store, fiber, [1, 2, 3, 4, 5, 6, 7, 8, 10, 11])
        try check(store, walk, [5, 6, 7, 9, 10, 11])
        #expect(try storeStats(store, on: 11).streak(for: fiber) == 2)

        try store.deleteHabit(walk, now: date(11, month: 11))

        let after = try storeStats(store, on: 11)
        #expect(after.streak(for: fiber) == 2)
        #expect(after.bankedFreezes == 0)

        // Its first freeze since then comes on Nov 16, and no miss of Walk's
        // after the delete takes it.
        try check(store, fiber, Array(12...17))
        #expect(try storeStats(store, on: 18).streak(for: fiber) == 8)
        #expect(try storeStats(store, on: 18).bankedFreezes == 1)
        try check(store, fiber, Array(18...41))
        let later = try storeStats(store, on: 41)
        #expect(later.streak(for: fiber) == 32)
        #expect(later.bankedFreezes == HabitStats.maxFreezes)
    }

    /// Deleted on Nov 7, done that day or not. A check-off of that day has
    /// already banked its freeze, and an open day is no miss.
    @Test(arguments: [true, false])
    func deletingAHabitKeepsWhatItDidThatDay(doneThatDay: Bool) throws {
        let store = try makeStore()
        let walk = try store.createHabit(name: "Walk", now: date(1, month: 11))
        let fiber = try store.createHabit(name: "Fiber", now: date(5, month: 11))
        try check(store, walk, Array(1...(doneThatDay ? 7 : 6)))
        try check(store, fiber, [5, 6, 7, 9])
        let banked = doneThatDay ? 1 : 0
        #expect(try storeStats(store, on: 7).bankedFreezes == banked)

        try store.deleteHabit(walk, now: date(7, month: 11))

        #expect(try storeStats(store, on: 7).bankedFreezes == banked)
        #expect(try storeStats(store, on: 8).bankedFreezes == banked)
        // The freeze covers Fiber's miss on Nov 8.
        #expect(try storeStats(store, on: 9).streak(for: fiber) == (doneThatDay ? 4 : 1))
    }

    /// Fiber banks a freeze the day before Walk, with a streak of its own, is
    /// deleted without being done that day.
    @Test func theDayAHabitIsDeletedIsNoMissOfIts() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(1, month: 11))
        let walk = try store.createHabit(name: "Walk", now: date(5, month: 11))
        try check(store, fiber, Array(1...9))
        try check(store, walk, [5, 6, 7])

        try store.deleteHabit(walk, now: date(8, month: 11))

        #expect(try storeStats(store, on: 8).bankedFreezes == 1)
        #expect(try storeStats(store, on: 9).bankedFreezes == 1)
        #expect(try storeStats(store, on: 10).bankedFreezes == 1)
    }

    @Test func aDeletedHabitIsInNoScoreAndHasNoStreak() throws {
        let store = try makeStore()
        let walk = try store.createHabit(name: "Walk", now: date(1, month: 11))
        let fiber = try store.createHabit(name: "Fiber", now: date(1, month: 11))
        try check(store, walk, Array(1...9))
        try check(store, fiber, [1, 2, 3, 4, 5, 6, 8, 9])
        try store.deleteHabit(walk, now: date(10, month: 11))

        let stats = try storeStats(store, on: 10)
        #expect(stats.habits.map(\.id) == [fiber.id])
        #expect(stats.streak(for: walk) == 0)
        // Sunday Nov 1 to Saturday Nov 7, and Nov 8 to today.
        #expect(stats.weekDailyScores(inWeekOf: date(1, month: 11)) == (1...7).map { DailyScore(done: $0 == 7 ? 0 : 1, due: 1) })
        #expect(stats.weekPercentage(inWeekOf: date(1, month: 11)) == 6.0 / 7.0)
        #expect(stats.dailyScore() == DailyScore(done: 0, due: 1))
        let status = try store.todayStatus(at: date(10, month: 11, hour: 20), workDays: Set(1...7))
        #expect(status.habits.map(\.id) == [fiber.id])
        #expect(status.bankedFreezes == stats.bankedFreezes)
    }

    // MARK: Changed work days

    /// Saturday added to Monday to Friday, and Friday taken out, each with
    /// days that start at midnight and at 7:30 PM.
    @Test(arguments: [0, 19 * 60 + 30], [Set([2, 3, 4, 5, 6, 7]), Set([2, 3, 4, 5])])
    func changedWorkDaysLeaveTheNumbersOfPastDaysAlone(dayStart: Int, newWorkDays: Set<Int>) throws {
        let store = AnchorStore(
            container: try AnchorPersistence.makeContainer(inMemory: true),
            ownerID: UUID(),
            calendar: calendar,
            dayStartMinutes: dayStart
        )
        // Half an hour into a day: 8 PM the evening before with a 7:30 PM start.
        func moment(_ day: Int, month: Int = 12) throws -> Date {
            let key = DayKey.string(for: date(day, month: month), calendar: calendar)
            return try #require(store.dayClock.start(ofDay: key)).addingTimeInterval(30 * 60)
        }
        func check(_ habit: Habit, _ days: [Int], month: Int = 12) throws {
            for day in days {
                try store.recordCompletion(of: habit, slot: .primary, at: moment(day, month: month))
            }
        }

        // Every weekday from Monday Nov 23 to Wednesday Dec 9. The seventh, on
        // Dec 1, earns the freeze that covers Fiber's miss that day.
        let vitamins = try store.createHabit(name: "Vitamins", skipOnFreeDays: true, now: moment(23, month: 11))
        try check(vitamins, [23, 24, 25, 26, 27, 30], month: 11)
        try check(vitamins, [1, 2, 3, 4, 7, 8, 9])
        // Every day from Saturday Nov 28 but Dec 1; its seventh, on Dec 5,
        // earns the freeze left over.
        let fiber = try store.createHabit(name: "Fiber", now: moment(28, month: 11))
        try check(fiber, [28, 29, 30], month: 11)
        try check(fiber, Array(2...9))

        let now = try moment(10)
        func expectSameNumbers(workDays: Set<Int>) throws {
            let stats = try store.habitStats(at: now, workDays: workDays)
            #expect(stats.streak(for: vitamins) == 13)
            #expect(stats.streak(for: fiber) == 11)
            #expect(stats.bankedFreezes == 1)
            #expect(stats.thirtyDayPercentage(for: vitamins) == 1)
            #expect(stats.thirtyDayPercentage(for: fiber) == 11.0 / 12.0)
        }
        try expectSameNumbers(workDays: WorkDays.standard)
        let marks = try store.habitStats(at: now, workDays: WorkDays.standard).lastFourWeeks(for: vitamins)

        try store.keepPastDayTypes(changingWorkDaysFrom: WorkDays.standard, to: newWorkDays, now: now)

        try expectSameNumbers(workDays: newWorkDays)
        #expect(try store.habitStats(at: now, workDays: newWorkDays).lastFourWeeks(for: vitamins) == marks)
    }

    // MARK: Changed schedules

    /// Saves `habit` with another schedule or "Skip on free days", as the
    /// habit editor does.
    func change(
        _ store: AnchorStore,
        _ habit: Habit,
        to schedule: HabitSchedule? = nil,
        skipOnFreeDays: Bool? = nil,
        at now: Date
    ) throws {
        try store.updateHabit(
            habit, name: habit.name, why: habit.why, schedule: schedule ?? habit.schedule,
            skipOnFreeDays: skipOnFreeDays ?? habit.skipOnFreeDays, anchor: habit.anchor,
            reminderMinutes: habit.reminderMinutes, secondChanceAnchor: habit.secondChanceAnchor,
            secondChanceMinutes: habit.secondChanceMinutes, windowEndMinutes: habit.windowEndMinutes,
            reminderLevel: habit.reminderLevel, now: now
        )
    }

    /// Everything the stats say about one habit.
    struct Numbers: Equatable {
        let streak: Int
        let percentage: Double?
        let marks: [DayMark]
        let pattern: [Double?]
        let split: SlotSplit?

        init(_ habit: Habit, _ stats: HabitStats) {
            streak = stats.streak(for: habit)
            percentage = stats.thirtyDayPercentage(for: habit)
            marks = stats.lastFourWeeks(for: habit)
            pattern = stats.weekdayPattern(for: habit)
            split = stats.onTimeOrRescued(for: habit)
        }
    }

    /// The scores of the 35 days before `stats.date`'s and of their weeks.
    func pastScores(_ stats: HabitStats) -> [Double?] {
        let days = (1...35).map { calendar.date(byAdding: .day, value: -$0, to: stats.date)! }
        return days.map { stats.dailyScore(on: $0).fraction } + days.map { stats.weekPercentage(inWeekOf: $0) }
    }

    @Test func changingCertainDaysToEveryDayLeavesEveryPastNumberAlone() throws {
        let store = try makeStore()
        // Every Monday, Wednesday and Friday from Nov 11 to Dec 9.
        let workout = try store.createHabit(
            name: "Workout", schedule: .weekdays([2, 4, 6]), reminderMinutes: 8 * 60, secondChanceMinutes: 20 * 60,
            now: date(10, month: 11)
        )
        // Every day from Nov 10, but missed on Dec 9, which a freeze covers.
        let fiber = try store.createHabit(name: "Fiber", now: date(10, month: 11))
        let done = try checkOff(store, workout, [11, 13, 16, 18, 20, 23, 25, 27, 30], month: 11)
            + checkOff(store, workout, [2, 4, 7, 9])
            + checkOff(store, fiber, 10...30, month: 11) + checkOff(store, fiber, 1...8)

        let before = try stats(store, done, at: date(10))
        let numbers = [workout, fiber].map { Numbers($0, before) }
        let scores = pastScores(before)
        #expect(before.streak(for: workout) == 13)
        #expect(before.streak(for: fiber) == 29)
        #expect(before.bankedFreezes == 2)
        #expect(before.thirtyDayPercentage(for: workout) == 1)
        #expect(before.onTimeOrRescued(for: workout) == SlotSplit(onTime: 13, rescued: 0, missed: 0))

        try change(store, workout, to: .daily, at: date(10))

        let after = try stats(store, done, at: date(10))
        #expect(after.streak(for: workout) == 13)
        #expect(after.streak(for: fiber) == 29)
        #expect(after.bankedFreezes == 2)
        #expect([workout, fiber].map { Numbers($0, after) } == numbers)
        #expect(pastScores(after) == scores)

        // The new schedule counts from today, a Thursday: both were missed.
        let tomorrow = try stats(store, done, at: date(11))
        #expect(tomorrow.dailyScore(on: date(10)) == DailyScore(done: 0, due: 2))
        #expect(tomorrow.dailyScore(on: date(8)) == DailyScore(done: 1, due: 1))
        #expect(tomorrow.bankedFreezes == 0)
        #expect(tomorrow.thirtyDayPercentage(for: workout) == 12.0 / 13.0)
    }

    @Test(arguments: [true, false])
    func switchingSkipOnFreeDaysLeavesEveryPastNumberAlone(skippedBefore: Bool) throws {
        let store = try makeStore()
        // From Monday Nov 23: every weekday when it skips the free weekends,
        // otherwise every day but Saturday Dec 5, which a freeze covers.
        let vitamins = try store.createHabit(name: "Vitamins", skipOnFreeDays: skippedBefore, now: date(23, month: 11))
        let done = skippedBefore
            ? try checkOff(store, vitamins, [23, 24, 25, 26, 27, 30], month: 11)
                + checkOff(store, vitamins, [1, 2, 3, 4, 7, 8, 9])
            : try checkOff(store, vitamins, 23...30, month: 11) + checkOff(store, vitamins, [1, 2, 3, 4, 6, 7, 8, 9])

        let before = try stats(store, done, at: date(10), dayType: weekendsFree)
        #expect(before.streak(for: vitamins) == (skippedBefore ? 13 : 16))
        #expect(before.bankedFreezes == 1)
        #expect(before.thirtyDayPercentage(for: vitamins) == (skippedBefore ? 1 : 16.0 / 17.0))
        let numbers = Numbers(vitamins, before)
        let scores = pastScores(before)

        try change(store, vitamins, skipOnFreeDays: !skippedBefore, at: date(10))

        let after = try stats(store, done, at: date(10), dayType: weekendsFree)
        #expect(Numbers(vitamins, after) == numbers)
        #expect(after.bankedFreezes == 1)
        #expect(pastScores(after) == scores)

        // The Saturday before the change and the one after it.
        let later = try stats(store, done, at: date(13), dayType: weekendsFree)
        #expect(later.dailyScore(on: date(5)).due == (skippedBefore ? 0 : 1))
        #expect(later.dailyScore(on: date(12)).due == (skippedBefore ? 1 : 0))
    }

    @Test func daysUnderTimesAWeekNeitherAddToADayStreakNorBreakIt() throws {
        let store = try makeStore()
        // Reading, every day from Nov 23 to Dec 2, banks a freeze on Nov 29.
        // It covers Fiber's miss on Nov 30.
        let reading = try store.createHabit(name: "Reading", now: date(23, month: 11))
        let fiber = try store.createHabit(name: "Fiber", now: date(25, month: 11))
        var done = try checkOff(store, reading, 23...30, month: 11) + checkOff(store, reading, 1...2)
            + checkOff(store, fiber, 25...29, month: 11) + checkOff(store, fiber, 1...2)
        let before = try stats(store, done, at: date(3))
        #expect(before.streak(for: reading) == 10)
        #expect(before.streak(for: fiber) == 7)
        #expect(before.bankedFreezes == 1)

        // Its days so far keep the freeze they earned, and Fiber its streak.
        try change(store, reading, to: .timesPerWeek(3), at: date(3))
        let weekly = try stats(store, done, at: date(3))
        #expect(weekly.streak(for: reading) == 2)
        #expect(weekly.streak(for: fiber) == 7)
        #expect(weekly.bankedFreezes == 1)
        #expect(Numbers(fiber, weekly) == Numbers(fiber, before))
        #expect(weekly.lastFourWeeks(for: reading) == before.lastFourWeeks(for: reading))

        // A week without Reading spends no freeze.
        done += try checkOff(store, fiber, 3...9)
        let weekLater = try stats(store, done, at: date(10))
        #expect(weekLater.streak(for: fiber) == 14)
        #expect(weekLater.bankedFreezes == 2)

        // Every day again: the ten days are still there, the week is left out.
        try change(store, reading, to: .daily, at: date(10))
        let daily = try stats(store, done, at: date(10))
        #expect(daily.streak(for: reading) == 10)
        #expect(daily.thirtyDayPercentage(for: reading) == 1)
        #expect(daily.streak(for: fiber) == 14)
        #expect(daily.bankedFreezes == 2)
        #expect(daily.lastFourWeeks(for: reading) == weekLater.lastFourWeeks(for: reading))

        done += try checkOff(store, reading, [10])
        #expect(try stats(store, done, at: date(10)).streak(for: reading) == 11)
        // The first ten days, Dec 10 and a missed Dec 11.
        #expect(try stats(store, done, at: date(12)).thirtyDayPercentage(for: reading) == 11.0 / 12.0)
    }

    @Test(arguments: [HabitSchedule.daily, .weekdays([2, 4, 6])])
    func aDayStreakStartsWhenATimesPerWeekHabitChanges(schedule: HabitSchedule) throws {
        let store = try makeStore()
        // Nine days in a row, which would earn a freeze under a daily schedule.
        let walk = try store.createHabit(name: "Walk", schedule: .timesPerWeek(2), now: date(22, month: 11))
        var done = try checkOff(store, walk, 22...30, month: 11)
        let before = try stats(store, done, at: date(10))
        #expect(before.streak(for: walk) == 2)

        try change(store, walk, to: schedule, at: date(10))

        let after = try stats(store, done, at: date(10))
        #expect(after.streak(for: walk) == 0)
        #expect(after.bankedFreezes == 0)
        #expect(after.thirtyDayPercentage(for: walk) == nil)
        #expect(after.lastFourWeeks(for: walk) == before.lastFourWeeks(for: walk))
        #expect(after.weekdayPattern(for: walk) == before.weekdayPattern(for: walk))
        #expect(pastScores(after) == pastScores(before))

        // Friday Dec 11 is done. Thursday was due only every day.
        done += try checkOff(store, walk, [11])
        let next = try stats(store, done, at: date(11))
        #expect(next.streak(for: walk) == 1)
        #expect(next.thirtyDayPercentage(for: walk) == (schedule == .daily ? 0.5 : 1))
    }

    @Test func aChangedWeeklyTargetCountsFromTheWeekOfTheChange() throws {
        let store = try makeStore()
        // Twice in each of the weeks of Nov 15, 22 and 29.
        let workout = try store.createHabit(name: "Workout", schedule: .timesPerWeek(2), now: date(15, month: 11))
        var done = try checkOff(store, workout, [16, 18, 23, 25, 30], month: 11) + checkOff(store, workout, [2])
        let before = try stats(store, done, at: date(8))
        #expect(before.streak(for: workout) == 3)

        try change(store, workout, to: .timesPerWeek(4), at: date(8))

        let after = try stats(store, done, at: date(8))
        #expect(Numbers(workout, after) == Numbers(workout, before))
        #expect(pastScores(after) == pastScores(before))

        // Three times in the week of the change is one short of the new target.
        done += try checkOff(store, workout, 8...10)
        let short = try stats(store, done, at: date(14))
        #expect(short.streak(for: workout) == 0)
        // 23 days at 2 a week and 6 at 4 a week make 10.
        #expect(short.thirtyDayPercentage(for: workout) == 0.9)

        done += try checkOff(store, workout, [11])
        #expect(try stats(store, done, at: date(14)).streak(for: workout) == 4)
    }

    @Test(arguments: [(3, 2, 1.0), (4, 0, 0.75)])
    func daysUnderAnotherKindFollowThePresentWeeklyTarget(target: Int, streak: Int, percentage: Double) throws {
        let store = try makeStore()
        // Three times in each of the weeks of Nov 22 and 29.
        let workout = try store.createHabit(name: "Workout", schedule: .weekdays([2, 4, 6]), now: date(22, month: 11))
        let done = try checkOff(store, workout, [23, 25, 27, 30], month: 11) + checkOff(store, workout, [2, 4])

        try change(store, workout, to: .timesPerWeek(target), at: date(6))

        let stats = try stats(store, done, at: date(6))
        #expect(stats.streak(for: workout) == streak)
        #expect(stats.thirtyDayPercentage(for: workout) == percentage)
    }

    @Test func eachDayFollowsTheScheduleItWasLivedUnder() throws {
        let store = try makeStore()
        // Monday, Wednesday and Friday; every day from Nov 30; Tuesday and
        // Thursday from Dec 7. Every due day was done.
        let run = try store.createHabit(name: "Run", schedule: .weekdays([2, 4, 6]), now: date(16, month: 11))
        try change(store, run, to: .daily, at: date(30, month: 11, hour: 8))
        try change(store, run, to: .weekdays([3, 5]), at: date(7, hour: 8))
        let done = try checkOff(store, run, [16, 18, 20, 23, 25, 27, 30], month: 11)
            + checkOff(store, run, [1, 2, 3, 4, 5, 6, 8])

        let stats = try stats(store, done, at: date(10))
        #expect(stats.streak(for: run) == 14)
        #expect(stats.bankedFreezes == 2)
        #expect(stats.thirtyDayPercentage(for: run) == 1)
        #expect(!stats.lastFourWeeks(for: run).contains(.missed))
        #expect(stats.dailyScore(on: date(24, month: 11)).due == 0)
        #expect(stats.dailyScore(on: date(1)).due == 1)
        #expect(stats.dailyScore(on: date(6)).due == 1)
        #expect(stats.dailyScore(on: date(7)).due == 0)
        #expect(stats.dailyScore(on: date(9)).due == 0)
        #expect(stats.dailyScore(on: date(10)).due == 1)
    }

    // MARK: 30-day percentage

    @Test func thirtyDayPercentageIsDueDaysDoneOverDueDays() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(1, month: 10))
        // The 30 days ending Dec 10 start Nov 11. Everything before Dec 9 is done.
        var done = try checkOff(store, fiber, 1...30, month: 11) + checkOff(store, fiber, 1...8)

        // One missed day does not sink it. An open today is left out.
        #expect(try stats(store, done, at: date(10)).thirtyDayPercentage(for: fiber) == 28.0 / 29.0)

        done += try checkOff(store, fiber, [10])
        #expect(try stats(store, done, at: date(10)).thirtyDayPercentage(for: fiber) == 29.0 / 30.0)
    }

    @Test func thirtyDayPercentageSkipsDaysNotDue() throws {
        let store = try makeStore()
        let vitamins = try store.createHabit(name: "Vitamins", skipOnFreeDays: true, now: date(1, month: 10))
        // Every weekday from Nov 11 to Dec 10, the weekend days missed.
        let weekdays = (11...30).map { date($0, month: 11) } + (1...10).map { date($0) }
        let done = try weekdays
            .filter { weekendsFree($0) != .free }
            .map { try store.recordCompletion(of: vitamins, slot: .primary, at: $0) }

        #expect(try stats(store, done, at: date(10), dayType: weekendsFree).thirtyDayPercentage(for: vitamins) == 1)
        #expect(try stats(store, done, at: date(10)).thirtyDayPercentage(for: vitamins) == 22.0 / 30.0)
    }

    @Test func thirtyDayPercentageStartsWhenTheHabitDoes() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(8))
        let done = try checkOff(store, fiber, [8])

        #expect(try stats(store, done, at: date(10)).thirtyDayPercentage(for: fiber) == 1.0 / 2.0)

        // Created today and not done yet: nothing has been due.
        let new = try store.createHabit(name: "New", now: date(10, hour: 8))
        #expect(try stats(store, done, at: date(10)).thirtyDayPercentage(for: new) == nil)
    }

    @Test func timesPerWeekPercentageIsDaysDoneOverTheSpreadTarget() throws {
        let store = try makeStore()
        let workout = try store.createHabit(name: "Workout", schedule: .timesPerWeek(3), now: date(1, month: 10))
        // Nine days in the 29 days from Nov 11 to Dec 9, against 3 × 29 / 7.
        // An open today, Dec 10, is left out.
        let some = try checkOff(store, workout, [12, 14, 17, 20, 24, 27], month: 11) + checkOff(store, workout, [2, 5, 9])
        let percentage = try #require(try stats(store, some, at: date(10)).thirtyDayPercentage(for: workout))
        #expect(abs(percentage - 21.0 / 29.0) < 1e-9)

        // Doing more than the target caps at 100%.
        let more = try some + checkOff(store, workout, [1, 3, 4, 6, 7, 8])
        #expect(try stats(store, more, at: date(10)).thirtyDayPercentage(for: workout) == 1)
    }

    @Test func anOpenTodayDoesNotPullATimesPerWeekPercentageDown() throws {
        let store = try makeStore()
        let workout = try store.createHabit(name: "Workout", schedule: .timesPerWeek(4), now: date(7))
        // Monday, Tuesday, Thursday and Friday of the first week, from Dec 7.
        var done = try checkOff(store, workout, [7, 8, 10, 11])

        // Monday Dec 14, before and after its check-off.
        #expect(try stats(store, done, at: date(14)).thirtyDayPercentage(for: workout) == 1)

        done += try checkOff(store, workout, [14])
        #expect(try stats(store, done, at: date(14)).thirtyDayPercentage(for: workout) == 1)
    }

    @Test func aTimesPerWeekHabitAddedTodayHasNoPercentageUntilItsFirstCheckOff() throws {
        let store = try makeStore()
        let workout = try store.createHabit(name: "Workout", schedule: .timesPerWeek(4), now: date(10, hour: 8))
        #expect(try stats(store, [], at: date(10)).thirtyDayPercentage(for: workout) == nil)

        let done = try checkOff(store, workout, [10])
        #expect(try stats(store, done, at: date(10)).thirtyDayPercentage(for: workout) == 1)
    }

    // MARK: Daily score

    @Test func dailyScoreIsDoneOverDueForOneDay() throws {
        let store = try makeStore()
        let vitamins = try store.createHabit(name: "Vitamins", skipOnFreeDays: true, now: date(1))
        let fiber = try store.createHabit(name: "Fiber", now: date(1))
        // Mondays only.
        let workout = try store.createHabit(name: "Workout", schedule: .weekdays([2]), now: date(1))
        let done = try checkOff(store, fiber, [10]) + checkOff(store, vitamins, [7]) + checkOff(store, workout, [7])

        let routine = try stats(store, done, at: date(10))
        #expect(routine.dailyScore() == DailyScore(done: 1, due: 2))
        #expect(routine.dailyScore().fraction == 0.5)
        #expect(routine.dailyScore(on: date(7)) == DailyScore(done: 2, due: 3))

        // On a free day Vitamins is not due.
        let free = try stats(store, done, at: date(10)) { _ in .free }
        #expect(free.dailyScore() == DailyScore(done: 1, due: 1))
    }

    @Test func dailyScoreWithNothingDueHasNoFraction() throws {
        let store = try makeStore()
        let score = try stats(store, [], at: date(10)).dailyScore()
        #expect(score == DailyScore(done: 0, due: 0))
        #expect(score.fraction == nil)
    }

    @Test func dailyScoreLeavesOutHabitsNotStartedYet() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(1))
        _ = try store.createHabit(name: "Vitamins", now: date(8))
        let done = try checkOff(store, fiber, [7, 8])

        let stats = try stats(store, done, at: date(10))
        #expect(stats.dailyScore(on: date(7)) == DailyScore(done: 1, due: 1))
        #expect(stats.dailyScore(on: date(8)) == DailyScore(done: 1, due: 2))
    }

    @Test func dailyScoreCountsOnlyEarlierDaysTowardAWeeklyTarget() throws {
        let store = try makeStore()
        let workout = try store.createHabit(name: "Workout", schedule: .timesPerWeek(2), now: date(1))
        // The week of Nov 29 to Dec 5: done Dec 3 and 4, so met by Dec 5.
        let done = try checkOff(store, workout, [3, 4])

        let stats = try stats(store, done, at: date(10))
        // Later check-offs that week do not make Dec 1 not due.
        #expect(stats.dailyScore(on: date(1)) == DailyScore(done: 0, due: 1))
        #expect(stats.dailyScore(on: date(4)) == DailyScore(done: 1, due: 1))
        #expect(stats.dailyScore(on: date(5)) == DailyScore(done: 0, due: 0))
    }

    // MARK: Week

    @Test func weekDailyScoresRunInWeekOrderWithFutureDaysNil() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(1))
        let vitamins = try store.createHabit(name: "Vitamins", now: date(8))
        // The week of Dec 6 to Dec 12. Fiber missed Dec 8, Vitamins Dec 9.
        let done = try checkOff(store, fiber, [6, 7, 9, 10]) + checkOff(store, vitamins, [8])

        let scores = try stats(store, done, at: date(10)).weekDailyScores()
        #expect(scores == [
            DailyScore(done: 1, due: 1),
            DailyScore(done: 1, due: 1),
            DailyScore(done: 1, due: 2),
            DailyScore(done: 1, due: 2),
            // Today, with Vitamins still open.
            DailyScore(done: 1, due: 2),
            nil,
            nil,
        ])
    }

    @Test func weekDailyScoresForAPastWeekHaveNoFutureDays() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(1))
        let done = try checkOff(store, fiber, [1, 2])

        let scores = try stats(store, done, at: date(10)).weekDailyScores(inWeekOf: date(3))
        // Nov 29 and 30 come before Fiber starts.
        #expect(scores == [
            DailyScore(done: 0, due: 0),
            DailyScore(done: 0, due: 0),
            DailyScore(done: 1, due: 1),
            DailyScore(done: 1, due: 1),
            DailyScore(done: 0, due: 1),
            DailyScore(done: 0, due: 1),
            DailyScore(done: 0, due: 1),
        ])
    }

    @Test func weekPercentageCountsTheWeekSoFarAndAnOpenTodayDoesNotPullItDown() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(1))
        let vitamins = try store.createHabit(name: "Vitamins", now: date(8))
        let done = try checkOff(store, fiber, [1, 2, 3, 6, 7, 9, 10]) + checkOff(store, vitamins, [8])

        let stats = try stats(store, done, at: date(10))
        // Dec 6 to 9: 4 of 6 done. Today: Fiber done, Vitamins open.
        #expect(stats.weekPercentage() == 5.0 / 7.0)
        // Last week, Dec 1 to 5: 3 of 5 done.
        #expect(stats.weekPercentage(inWeekOf: date(3)) == 0.6)
    }

    @Test func weekPercentageWithNothingDueIsNil() throws {
        let store = try makeStore()
        _ = try store.createHabit(name: "Fiber", now: date(10))

        let stats = try stats(store, [], at: date(10))
        // Fiber is open today and nothing came before it.
        #expect(stats.weekPercentage() == nil)
        #expect(stats.weekPercentage(inWeekOf: date(3)) == nil)
    }

    // MARK: Heatmap

    @Test func lastFourWeeksRunsOldestFirstAndEndsToday() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(1, month: 10))
        // The 28 days ending Dec 10 start Nov 13. Nov 13 done, Nov 14 missed.
        let done = try checkOff(store, fiber, [13], month: 11) + checkOff(store, fiber, 15...30, month: 11)
            + checkOff(store, fiber, 1...9)

        let marks = try stats(store, done, at: date(10)).lastFourWeeks(for: fiber)
        #expect(marks.count == 28)
        #expect(marks[0] == .done)
        #expect(marks[1] == .missed)
        #expect(marks[2...26].allSatisfy { $0 == .done })
        // Today is still open, so it is not a miss yet.
        #expect(marks[27] == .notDue)

        let doneToday = done + (try checkOff(store, fiber, [10]))
        #expect(try stats(store, doneToday, at: date(10)).lastFourWeeks(for: fiber)[27] == .done)
    }

    @Test func lastFourWeeksMarksDaysNotScheduledAndBeforeTheStartAsNotDue() throws {
        let store = try makeStore()
        // Mondays only, from Monday Nov 30. Dec 7 is a missed Monday.
        let workout = try store.createHabit(name: "Workout", schedule: .weekdays([2]), now: date(30, month: 11))
        let done = try checkOff(store, workout, [30], month: 11)

        let marks = try stats(store, done, at: date(10)).lastFourWeeks(for: workout)
        // Index 27 is Dec 10, so Dec 7 is 24 and Nov 30 is 17.
        #expect(marks[17] == .done)
        #expect(marks[24] == .missed)
        let others = marks.indices.filter { ![17, 24].contains($0) }
        #expect(others.allSatisfy { marks[$0] == .notDue })
    }

    @Test func lastFourWeeksSkipsFreeDaysOnlyForHabitsThatSkipThem() throws {
        let store = try makeStore()
        let vitamins = try store.createHabit(name: "Vitamins", skipOnFreeDays: true, now: date(5))
        let fiber = try store.createHabit(name: "Fiber", now: date(5))
        // Saturday Dec 5 and Sunday Dec 6 are free and nothing was done.
        let stats = try stats(store, [], at: date(10), dayType: weekendsFree)

        // Index 27 is Dec 10, so Dec 5 is 22 and Dec 6 is 23.
        #expect(stats.lastFourWeeks(for: fiber)[22...23].allSatisfy { $0 == .missed })
        #expect(stats.lastFourWeeks(for: vitamins)[22...23].allSatisfy { $0 == .notDue })
    }

    @Test func lastFourWeeksCountsAFrozenDayAsMissed() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(1))
        // Seven days earn a freeze, which covers Dec 8.
        let done = try checkOff(store, fiber, 1...7) + checkOff(store, fiber, 9...10)

        let stats = try stats(store, done, at: date(10))
        #expect(stats.streak(for: fiber) == 9)
        // Index 27 is Dec 10, so Dec 8 is 25.
        #expect(stats.lastFourWeeks(for: fiber)[25] == .missed)
    }

    @Test func lastFourWeeksTimesPerWeekIsDueUntilTheTargetIsMet() throws {
        let store = try makeStore()
        let workout = try store.createHabit(name: "Workout", schedule: .timesPerWeek(2), now: date(29, month: 11))
        // Week of Nov 29 to Dec 5: done Nov 30 and Dec 1, so the rest of the
        // week is not due. This week: done Dec 7, so Dec 6 is missed.
        let done = try checkOff(store, workout, [30], month: 11) + checkOff(store, workout, [1, 7])

        let stats = try stats(store, done, at: date(10))
        let marks = stats.lastFourWeeks(for: workout)
        // Index 27 is Dec 10, so Nov 29 is 16 and Dec 9 is 26.
        #expect(Array(marks[16...26]) == [
            .missed, .done, .done, .notDue, .notDue, .notDue, .notDue,
            .missed, .done, .missed, .missed,
        ])
        #expect(stats.daysDoneThisWeek(for: workout) == 1)
    }

    // MARK: Weekday pattern

    @Test func weekdayPatternIsTheShareOfEachWeekdaysDueDaysDone() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(1, month: 10))
        // The 8 weeks ending Thursday Dec 10 start Friday Oct 16. Every day
        // before today is done except Wednesdays and Mondays Nov 2 and 9.
        let skipped: Set<String> = ["2026-11-02", "2026-11-09"]
        let days = (1..<56).map { calendar.date(byAdding: .day, value: -$0, to: date(10, hour: 9))! }
        var done = try days
            .filter { calendar.component(.weekday, from: $0) != 4 }
            .filter { !skipped.contains(DayKey.string(for: $0, calendar: calendar)) }
            .map { try store.recordCompletion(of: fiber, slot: .primary, at: $0) }

        // Sunday first. An open today does not pull Thursday down.
        #expect(try stats(store, done, at: date(10)).weekdayPattern(for: fiber) == [1, 0.75, 1, 0, 1, 1, 1])

        done += try checkOff(store, fiber, [10])
        #expect(try stats(store, done, at: date(10)).weekdayPattern(for: fiber) == [1, 0.75, 1, 0, 1, 1, 1])
    }

    @Test func weekdayPatternLeavesWeekdaysNeverDueAsNil() throws {
        let store = try makeStore()
        // Monday, Wednesday, Friday, from Monday Nov 30.
        let workout = try store.createHabit(name: "Workout", schedule: .weekdays([2, 4, 6]), now: date(30, month: 11))
        // Dec 4 and Dec 9 missed. Tuesday Dec 8 was not due, so it is left out.
        let done = try checkOff(store, workout, [30], month: 11) + checkOff(store, workout, [2, 7, 8])

        #expect(try stats(store, done, at: date(10)).weekdayPattern(for: workout) == [nil, 1, nil, 0.5, nil, 0, nil])
    }

    @Test func weekdayPatternSkipsFreeDaysOnlyForHabitsThatSkipThem() throws {
        let store = try makeStore()
        let vitamins = try store.createHabit(name: "Vitamins", skipOnFreeDays: true, now: date(6))
        let fiber = try store.createHabit(name: "Fiber", now: date(6))

        let stats = try stats(store, [], at: date(10), dayType: weekendsFree)
        // Sunday Dec 6 was free and missed.
        #expect(stats.weekdayPattern(for: vitamins) == [nil, 0, 0, 0, nil, nil, nil])
        #expect(stats.weekdayPattern(for: fiber) == [0, 0, 0, 0, nil, nil, nil])
    }

    @Test func weekdayOrderFollowsTheCalendarsFirstWeekday() throws {
        let store = try makeStore()
        #expect(try stats(store, [], at: date(10)).weekdayOrder == [1, 2, 3, 4, 5, 6, 7])

        var mondayFirst = calendar
        mondayFirst.firstWeekday = 2
        let stats = HabitStats(habits: [], completions: [], pauses: [], date: date(10), calendar: mondayFirst) { _ in .routine }
        #expect(stats.weekdayOrder == [2, 3, 4, 5, 6, 7, 1])
    }

    @Test func weekdayShadeUsesTheMockupsFourThresholds() {
        #expect(WeekdayPatternRow.shade(for: 1) == 1)
        #expect(WeekdayPatternRow.shade(for: 0.9) == 1)
        #expect(WeekdayPatternRow.shade(for: 0.89) == 0.7)
        #expect(WeekdayPatternRow.shade(for: 0.7) == 0.7)
        #expect(WeekdayPatternRow.shade(for: 0.69) == 0.4)
        #expect(WeekdayPatternRow.shade(for: 0.45) == 0.4)
        #expect(WeekdayPatternRow.shade(for: 0.44) == 0.15)
        #expect(WeekdayPatternRow.shade(for: 0) == 0.15)
    }

    // MARK: Days judged by their own week

    /// Worked out by hand for a habit due twice a week. Its days start at 3 AM
    /// and it is checked off half an hour before they end, or at 8 PM and it is
    /// checked off half an hour in: both on another calendar date than the day's.
    @Test(arguments: [(180, 1410), (1200, 30)])
    func aTimesPerWeekDayCountsOnlyTheEarlierCheckOffsOfItsWeek(dayStart: Int, minutesIn: Int) throws {
        let store = AnchorStore(
            container: try AnchorPersistence.makeContainer(inMemory: true),
            ownerID: UUID(),
            calendar: calendar,
            dayStartMinutes: dayStart
        )
        func moment(_ day: Int, month: Int = 12) throws -> Date {
            let key = DayKey.string(for: date(day, month: month), calendar: calendar)
            return try #require(store.dayClock.start(ofDay: key)).addingTimeInterval(Double(minutesIn) * 60)
        }
        let workout = try store.createHabit(name: "Workout", schedule: .timesPerWeek(2), now: moment(15, month: 11))
        // Nov 15 to 21: met on Wednesday. Nov 22 to 28: met on Saturday.
        // Nov 29 to Dec 5: met on Monday, and done once more on Friday.
        // Dec 6 to 12: once so far.
        for day in [16, 18, 27, 28, 29, 30] {
            try store.recordCompletion(of: workout, slot: .primary, at: moment(day, month: 11))
        }
        for day in [4, 8] {
            try store.recordCompletion(of: workout, slot: .primary, at: moment(day))
        }

        let stats = try store.habitStats(at: moment(10), workDays: WorkDays.standard)
        // Sunday first: 1 of 4, 2 of 4, 1 of 3, 1 of 3, 0 of 1, 1 of 1, 1 of 1.
        #expect(stats.weekdayPattern(for: workout) == [0.25, 0.5, 1.0 / 3.0, 1.0 / 3.0, 0, 1, 1])

        let missed = DailyScore(done: 0, due: 1)
        let done = DailyScore(done: 1, due: 1)
        let notDue = DailyScore(done: 0, due: 0)
        #expect(try stats.weekDailyScores(inWeekOf: moment(18, month: 11))
            == [missed, done, missed, done, notDue, notDue, notDue])
        // Friday and Saturday met the target only after these days.
        #expect(try stats.weekDailyScores(inWeekOf: moment(25, month: 11))
            == [missed, missed, missed, missed, missed, done, done])
        #expect(try stats.weekDailyScores(inWeekOf: moment(2))
            == [done, done, notDue, notDue, notDue, notDue, notDue])
        #expect(try stats.weekDailyScores(inWeekOf: moment(10))
            == [missed, missed, done, missed, missed, nil, nil])
    }

    @Test func historyStartsOnTheEarliestLiveCheckOffBeforeTheHabitWasMade() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(8))
        // Recorded out of order; the one of Dec 3 is undone.
        let done = try checkOff(store, fiber, [9, 5, 7, 3])
        try store.undo(try #require(done.last))

        let stats = try stats(store, done, at: date(10))
        #expect(stats.dailyScore(on: date(3)) == DailyScore(done: 0, due: 0))
        #expect(stats.dailyScore(on: date(4)) == DailyScore(done: 0, due: 0))
        #expect(stats.dailyScore(on: date(5)) == DailyScore(done: 1, due: 1))
        #expect(stats.dailyScore(on: date(6)) == DailyScore(done: 0, due: 1))
        #expect(stats.thirtyDayPercentage(for: fiber) == 3.0 / 5.0)
    }

    // MARK: On time or rescued

    @Test func onTimeOrRescuedSplitsDueRoutineDaysBySlot() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", reminderMinutes: 8 * 60, secondChanceMinutes: 20 * 60, now: date(1))
        // Routine days Dec 1 to 4 and 7 to 9: three on time (one in the
        // window slot), two rescued, Dec 8 and 9 missed. The free weekend's
        // check-off is left out.
        var done = [
            try store.recordCompletion(of: fiber, slot: .primary, at: date(1)),
            try store.recordCompletion(of: fiber, slot: .secondChance, at: date(2)),
            try store.recordCompletion(of: fiber, slot: .primary, at: date(3)),
            try store.recordCompletion(of: fiber, slot: .window, at: date(4)),
            try store.recordCompletion(of: fiber, slot: .freeDay, at: date(5)),
            try store.recordCompletion(of: fiber, slot: .secondChance, at: date(7)),
        ]

        // An open today is left out.
        let split = try #require(try stats(store, done, at: date(10), dayType: weekendsFree).onTimeOrRescued(for: fiber))
        #expect(split == SlotSplit(onTime: 3, rescued: 2, missed: 2))
        #expect(split.onTimeFraction == 3.0 / 7.0)
        #expect(split.rescuedFraction == 2.0 / 7.0)
        #expect(split.missedFraction == 2.0 / 7.0)

        done.append(try store.recordCompletion(of: fiber, slot: .secondChance, at: date(10, hour: 21)))
        #expect(try stats(store, done, at: date(10), dayType: weekendsFree).onTimeOrRescued(for: fiber)
            == SlotSplit(onTime: 3, rescued: 3, missed: 2))
    }

    @Test func onTimeOrRescuedCoversOnlyTheLastThirtyDays() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", reminderMinutes: 8 * 60, secondChanceMinutes: 20 * 60, now: date(1, month: 10))
        // The 30 days ending Dec 10 start Nov 11. Nov 10 is outside them.
        let done = try checkOff(store, fiber, 10...30, month: 11) + checkOff(store, fiber, 1...9)

        #expect(try stats(store, done, at: date(10)).onTimeOrRescued(for: fiber) == SlotSplit(onTime: 29, rescued: 0, missed: 0))
    }

    @Test func onTimeOrRescuedIsNilWithoutASecondChanceOrAnythingDue() throws {
        let store = try makeStore()
        let vitamins = try store.createHabit(name: "Vitamins", reminderMinutes: 8 * 60, now: date(1))
        // Created today and not done yet: nothing has been due.
        let new = try store.createHabit(name: "New", reminderMinutes: 8 * 60, secondChanceMinutes: 20 * 60, now: date(10, hour: 8))
        let done = try checkOff(store, vitamins, 1...9)

        let stats = try stats(store, done, at: date(10))
        #expect(stats.onTimeOrRescued(for: vitamins) == nil)
        #expect(stats.onTimeOrRescued(for: new) == nil)
    }
}
