//
//  TodayStatusTests.swift
//  AnchorTests
//

import Foundation
import Testing
@testable import Anchor

@MainActor
struct TodayStatusTests {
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
    func date(_ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    func habit(_ status: TodayStatus, _ name: String) throws -> TodayHabit {
        try #require(status.habits.first { $0.name == name })
    }

    @Test func aWorkDayWithNoOverrideIsARoutineDay() throws {
        let store = try makeStore()
        #expect(try store.todayStatus(at: date(10)).dayType == .routine)

        try store.setDayType(.free, for: "2026-12-10")
        #expect(try store.todayStatus(at: date(10)).dayType == .free)
        // The override covers that day only.
        #expect(try store.todayStatus(at: date(11)).dayType == .routine)

        try store.clearDayOverride(for: "2026-12-10")
        #expect(try store.todayStatus(at: date(10)).dayType == .routine)
    }

    @Test func emptyStoreHasNothingDueAndNothingToUndo() throws {
        let store = try makeStore()
        let status = try store.todayStatus(at: date(10))
        #expect(status.habits.isEmpty)
        #expect(status.next == nil)
        #expect(status.doneCount == 0)
        #expect(status.undoName == nil)
    }

    @Test func sampleHabitsMatchTheMockupsThursday() throws {
        let store = try makeStore()
        try store.addSampleHabits(now: date(6, 6))
        let habits = try store.habits()

        // Workout done twice earlier this week; Rotations and Fiber done today.
        let workout = try #require(habits.first { $0.name == "Workout" })
        try store.recordCompletion(of: workout, slot: .freeDay, at: date(7, 18))
        try store.recordCompletion(of: workout, slot: .freeDay, at: date(8, 18))
        try store.checkOff(habitID: habits[0].id, at: date(10, 7))
        try store.checkOff(habitID: habits[1].id, at: date(10, 7, 30))

        let status = try store.todayStatus(at: date(10, 8))
        #expect(status.habits.map(\.name) == ["External rotations", "Fiber", "Vitamins", "LeetCode", "Workout"])
        #expect(status.habits.map(\.isDone) == [true, true, false, false, false])
        #expect(status.doneCount == 2)
        #expect(status.next?.name == "Vitamins")
        #expect(status.next?.anchorName == "Before work")
        #expect(status.undoName == "Fiber")
        #expect(try habit(status, "Workout").anchorName == nil)
        #expect(try habit(status, "Workout").week == WeekCount(done: 2, target: 4))
        #expect(try habit(status, "Vitamins").week == nil)
    }

    @Test func dueHabitsFollowTheDayTypeAndSchedule() throws {
        let store = try makeStore()
        let work = try store.createAnchor(name: "Before work", sortOrder: 1)
        let coffee = try store.createAnchor(name: "With coffee", sortOrder: 0)
        try store.createHabit(name: "Vitamins", skipOnFreeDays: true, anchor: work, now: date(6, 1))
        try store.createHabit(name: "Fiber", anchor: coffee, now: date(6, 2))
        // Mondays only.
        try store.createHabit(name: "Workout", schedule: .weekdays([2]), now: date(6, 3))

        // In routine order, which is creation order until it is set.
        #expect(try store.todayStatus(at: date(10)).habits.map(\.name) == ["Vitamins", "Fiber"])
        #expect(try store.todayStatus(at: date(7)).habits.map(\.name) == ["Vitamins", "Fiber", "Workout"])

        try store.setDayType(.free, for: "2026-12-10")
        #expect(try store.todayStatus(at: date(10)).habits.map(\.name) == ["Fiber"])
    }

    @Test func weekCountIncludesTodayAndIgnoresOtherWeeksAndUndos() throws {
        let store = try makeStore()
        let workout = try store.createHabit(name: "Workout", schedule: .timesPerWeek(3))

        // Last Saturday, an undone Monday, and Tuesday twice.
        try store.recordCompletion(of: workout, slot: .primary, at: date(5))
        let undone = try store.recordCompletion(of: workout, slot: .primary, at: date(7))
        try store.undo(undone)
        try store.recordCompletion(of: workout, slot: .primary, at: date(8, 8))
        try store.recordCompletion(of: workout, slot: .primary, at: date(8, 20))

        #expect(try habit(store.todayStatus(at: date(10)), "Workout").week == WeekCount(done: 1, target: 3))

        try store.checkOff(habitID: workout.id, at: date(10, 9))
        let status = try store.todayStatus(at: date(10, 10))
        #expect(try habit(status, "Workout").week == WeekCount(done: 2, target: 3))
        #expect(try habit(status, "Workout").isDone)
    }

    @Test func undoNameStepsBackThroughTodaysCheckOffs() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(6, 1))
        let vitamins = try store.createHabit(name: "Vitamins", now: date(6, 2))
        // Yesterday's check-off is not today's to undo.
        try store.checkOff(habitID: fiber.id, at: date(9, 9))
        #expect(try store.todayStatus(at: date(10)).undoName == nil)

        try store.checkOff(habitID: vitamins.id, at: date(10, 8))
        try store.checkOff(habitID: fiber.id, at: date(10, 9))
        #expect(try store.todayStatus(at: date(10, 10)).undoName == "Fiber")

        try store.undoMostRecent(on: "2026-12-10")
        let status = try store.todayStatus(at: date(10, 10))
        #expect(status.undoName == "Vitamins")
        #expect(status.next?.name == "Fiber")
    }

    @Test func undoIDIsTheActThatUndoNameNames() throws {
        let everyDay: Set<Int> = [1, 2, 3, 4, 5, 6, 7]
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(6, 1))
        let vitamins = try store.createHabit(name: "Vitamins", now: date(6, 2))
        #expect(try store.todayStatus(at: date(10), workDays: everyDay).undoID == nil)

        let checkOff = try #require(try store.checkOff(habitID: fiber.id, at: date(10, 8), workDays: everyDay))
        let done = try store.todayStatus(at: date(10, 9), workDays: everyDay)
        #expect(done.undoName == "Fiber")
        #expect(done.undoID == checkOff.id)

        let skip = try #require(try store.skip(habitID: vitamins.id, at: date(10, 10)))
        let skipped = try store.todayStatus(at: date(10, 11), workDays: everyDay)
        #expect(skipped.undoName == "Vitamins")
        #expect(skipped.undoID == skip.id)

        try store.undoLatestAct(at: date(10, 12), workDays: everyDay)
        try store.undoLatestAct(at: date(10, 12), workDays: everyDay)
        #expect(try store.todayStatus(at: date(10, 13), workDays: everyDay).undoID == nil)
    }

    // MARK: Streak and 30-day percentage

    @Test func eachHabitCarriesItsStreakAndThirtyDayPercentage() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(6, 1))
        // Dec 6 missed, Dec 7 to 9 done, today still open.
        for day in [7, 8, 9] {
            try store.recordCompletion(of: fiber, slot: .primary, at: date(day, 9))
        }

        let open = try habit(store.todayStatus(at: date(10), workDays: WorkDays.standard), "Fiber")
        #expect(open.streak == 3)
        #expect(open.thirtyDayPercentage == 0.75)
        #expect(open.streakLine == "3-day streak · 75%")
        #expect(open.spokenStreakLine == "3-day streak · 75% of last 30 days")
        #expect(open.shortStreak == "3d")

        try store.checkOff(habitID: fiber.id, at: date(10, 9), workDays: WorkDays.standard)
        let done = try habit(store.todayStatus(at: date(10, 10), workDays: WorkDays.standard), "Fiber")
        #expect(done.streak == 4)
        #expect(done.thirtyDayPercentage == 0.8)
        #expect(done.streakLine == "4-day streak · 80%")
        #expect(done.shortStreak == "4d")
    }

    @Test func aHabitWithNoHistoryHasNoStreakAndNoPercentage() throws {
        let store = try makeStore()
        try store.createHabit(name: "Vitamins", now: date(10, 1))

        let vitamins = try habit(store.todayStatus(at: date(10), workDays: WorkDays.standard), "Vitamins")
        #expect(vitamins.streak == 0)
        #expect(vitamins.thirtyDayPercentage == nil)
        #expect(vitamins.streakLine == "No streak yet")
        #expect(vitamins.spokenStreakLine == "No streak yet")
        #expect(vitamins.shortStreak == nil)
    }

    @Test func aMissedDayEndsTheStreakButKeepsThePercentage() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(8, 1))
        // Dec 8 done, Dec 9 missed.
        try store.recordCompletion(of: fiber, slot: .primary, at: date(8, 9))

        let status = try habit(store.todayStatus(at: date(10), workDays: WorkDays.standard), "Fiber")
        #expect(status.streak == 0)
        #expect(status.thirtyDayPercentage == 0.5)
        #expect(status.streakLine == "No streak yet · 50%")
        #expect(status.shortStreak == nil)
    }

    @Test func aTimesPerWeekHabitCountsItsStreakInWeeks() throws {
        let store = try makeStore()
        let workout = try store.createHabit(name: "Workout", schedule: .timesPerWeek(2), now: date(1, 1))
        // Last week (Nov 29 to Dec 5) met the target; this week has one so far.
        for day in [1, 3, 7] {
            try store.recordCompletion(of: workout, slot: .primary, at: date(day, 18))
        }

        let status = try habit(store.todayStatus(at: date(10), workDays: WorkDays.standard), "Workout")
        #expect(status.streak == 1)
        #expect(status.week == WeekCount(done: 1, target: 2))
        #expect(status.thirtyDayPercentage == 1)
        #expect(status.streakLine == "1-week streak · 100%")
        // The free-day row keeps the week count rather than the streak.
        #expect(status.shortStreak == "1/2 wk")
    }

    @Test func aDayOverriddenToFreeDoesNotBreakAHabitThatSkipsFreeDays() throws {
        let store = try makeStore()
        let vitamins = try store.createHabit(name: "Vitamins", skipOnFreeDays: true, now: date(7, 1))
        // Dec 7 and 8 done; Dec 9 was switched to a free day and skipped.
        try store.recordCompletion(of: vitamins, slot: .primary, at: date(7, 9))
        try store.recordCompletion(of: vitamins, slot: .primary, at: date(8, 9))
        try store.setDayType(.free, for: "2026-12-09")

        let status = try habit(store.todayStatus(at: date(10), workDays: WorkDays.standard), "Vitamins")
        #expect(status.streak == 2)
        #expect(status.thirtyDayPercentage == 1)
    }

    // MARK: Today screen

    @Test func anchorLineAddsTheSecondChanceAnchorAndTheWindowEnd() throws {
        let store = try makeStore()
        try store.addSampleHabits(now: date(6, 6))
        let status = try store.todayStatus(at: date(10, 8), workDays: WorkDays.standard)
        func line(_ name: String) throws -> String? {
            try habit(status, name).anchorLine { minutes in "\(minutes / 60):\(String(format: "%02d", minutes % 60))" }
        }

        #expect(try line("External rotations") == "Before shower")
        #expect(try line("Fiber") == "With coffee · again before sleep")
        #expect(try line("LeetCode") == "During work hours · Open until 17:00")
        #expect(try line("Workout") == nil)
    }

    @Test func aSkippedRowSaysSoFirstAndKeepsItsPlace() throws {
        let store = try makeStore()
        try store.addSampleHabits(now: date(6, 6))
        let before = try store.todayStatus(at: date(10, 8), workDays: WorkDays.standard)
        let rotations = try habit(before, "External rotations")
        let workout = try habit(before, "Workout")
        try store.skip(habitID: rotations.id, at: date(10, 8))
        try store.skip(habitID: workout.id, at: date(10, 8, 1))

        let status = try store.todayStatus(at: date(10, 9), workDays: WorkDays.standard)
        #expect(status.habits.map(\.id) == before.habits.map(\.id))
        #expect(try habit(status, "External rotations").anchorLine() == "Skipped · Before shower")
        #expect(try !habit(status, "External rotations").isDone)
        // A habit with no anchor has only the word.
        #expect(try habit(status, "Workout").anchorLine() == "Skipped")

        // Tapping the row checks it off, and the word goes.
        try store.checkOff(habitID: rotations.id, at: date(10, 10), workDays: WorkDays.standard)
        let done = try store.todayStatus(at: date(10, 11), workDays: WorkDays.standard)
        #expect(try habit(done, "External rotations").isDone)
        #expect(try habit(done, "External rotations").anchorLine() == "Before shower")
    }

    @Test func todayStreakShowsDaysOrTheWeekCount() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(6, 1))
        let workout = try store.createHabit(name: "Workout", schedule: .timesPerWeek(4), now: date(6, 2))
        try store.createHabit(name: "Vitamins", now: date(10, 1))
        for day in [7, 8, 9] {
            try store.recordCompletion(of: fiber, slot: .primary, at: date(day, 9))
        }
        try store.recordCompletion(of: workout, slot: .primary, at: date(8, 18))
        try store.recordCompletion(of: workout, slot: .primary, at: date(9, 18))

        let status = try store.todayStatus(at: date(10), workDays: WorkDays.standard)
        #expect(try habit(status, "Fiber").todayStreak == "3d")
        #expect(try habit(status, "Workout").todayStreak == "2 of 4 wk")
        #expect(try habit(status, "Vitamins").todayStreak == nil)
    }

    @Test func statusCarriesTheBankedFreezes() throws {
        let store = try makeStore()
        #expect(try store.todayStatus(at: date(10)).bankedFreezes == 0)
        #expect(try store.todayStatus(at: date(10)).freezeLine == "0 freezes banked")

        // Seven days in a row, Dec 3 to 9, earn one freeze.
        let fiber = try store.createHabit(name: "Fiber", now: date(3, 1))
        for day in 3...9 {
            try store.recordCompletion(of: fiber, slot: .primary, at: date(day, 9))
        }
        let status = try store.todayStatus(at: date(10), workDays: WorkDays.standard)
        #expect(status.bankedFreezes == 1)
        #expect(status.freezeLine == "1 freeze banked")
    }

    // MARK: Pause

    @Test func aDayWithNoPauseHasNoPause() throws {
        let store = try makeStore()
        try store.createHabit(name: "Fiber", now: date(6))
        // A pause that ended yesterday does not cover today.
        try store.setPause(firstDay: "2026-12-08", lastDay: "2026-12-09", coversAllHabits: true, now: date(8))
        let status = try store.todayStatus(at: date(10))
        #expect(status.pause == nil)
        #expect(!status.showsPausedFace)
        #expect(status.habits.map(\.name) == ["Fiber"])
    }

    @Test func aPauseOfEveryHabitShowsThePausedFace() throws {
        let store = try makeStore()
        try store.createHabit(name: "Fiber", now: date(6, 1))
        try store.createHabit(name: "Vitamins", now: date(6, 2))
        try store.setPause(firstDay: "2026-12-10", lastDay: "2026-12-13", reason: .sick, coversAllHabits: true, now: date(10))

        let status = try store.todayStatus(at: date(10))
        #expect(status.habits.isEmpty)
        #expect(status.pause == TodayPause(habitCount: 2, coversAllHabits: true, reason: .sick, lastDay: "2026-12-13"))
        #expect(status.showsPausedFace)
    }

    @Test func aPauseOfSomeHabitsLeavesTheOthersDue() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", now: date(6, 1))
        try store.createHabit(name: "Vitamins", now: date(6, 2))
        try store.setPause(firstDay: "2026-12-10", lastDay: "2026-12-10", coversAllHabits: false, habitIDs: [fiber.id], now: date(10))

        let status = try store.todayStatus(at: date(10))
        #expect(status.habits.map(\.name) == ["Vitamins"])
        #expect(status.pause == TodayPause(habitCount: 1, coversAllHabits: false, reason: nil, lastDay: "2026-12-10"))
        // A habit is still due, so the widget keeps its usual face.
        #expect(!status.showsPausedFace)
    }

    @Test func aPauseOfOnlyHabitsNotDueTodayStillCoversToday() throws {
        let store = try makeStore()
        // Mondays only; Dec 10 is a Thursday.
        let workout = try store.createHabit(name: "Workout", schedule: .weekdays([2]), now: date(6, 1))
        try store.createHabit(name: "Fiber", now: date(6, 2))
        try store.setPause(firstDay: "2026-12-10", lastDay: "2026-12-12", coversAllHabits: false, habitIDs: [workout.id], now: date(10))

        let status = try store.todayStatus(at: date(10))
        #expect(status.habits.map(\.name) == ["Fiber"])
        #expect(status.pause == TodayPause(habitCount: 1, coversAllHabits: false, reason: nil, lastDay: "2026-12-12"))
        #expect(!status.showsPausedFace)
    }

    @Test func nothingDueAndAPauseShowsThePausedFace() throws {
        let store = try makeStore()
        // Mondays only, and Fiber is paused; nothing is due on Thursday.
        try store.createHabit(name: "Workout", schedule: .weekdays([2]), now: date(6, 1))
        let fiber = try store.createHabit(name: "Fiber", now: date(6, 2))
        try store.setPause(firstDay: "2026-12-10", lastDay: "2026-12-10", coversAllHabits: false, habitIDs: [fiber.id], now: date(10))

        let status = try store.todayStatus(at: date(10))
        #expect(status.habits.isEmpty)
        #expect(status.pause?.habitCount == 1)
        #expect(status.pause?.coversAllHabits == false)
        #expect(status.showsPausedFace)
    }

    @Test func aPauseStartingTomorrowDoesNotCoverToday() throws {
        let store = try makeStore()
        try store.createHabit(name: "Fiber", now: date(6))
        try store.setPause(firstDay: "2026-12-11", lastDay: "2026-12-12", coversAllHabits: true, now: date(10))
        let status = try store.todayStatus(at: date(10))
        #expect(status.pause == nil)
        #expect(status.habits.map(\.name) == ["Fiber"])
    }

    @Test func aPauseOfOnlyADeletedHabitIsNotShown() throws {
        let store = try makeStore()
        let workout = try store.createHabit(name: "Workout", now: date(6, 1))
        // Mondays only, so nothing is due on Thursday.
        let fiber = try store.createHabit(name: "Fiber", schedule: .weekdays([2]), now: date(6, 2))
        let leftover = try store.setPause(firstDay: "2026-12-10", lastDay: "2026-12-12", coversAllHabits: false, habitIDs: [workout.id], now: date(10, 8))
        try store.deleteHabit(workout, now: date(10, 9))

        let status = try store.todayStatus(at: date(10))
        #expect(status.habits.isEmpty)
        #expect(status.pause == nil)
        #expect(!status.showsPausedFace)

        // The leftover stays in the store, and the next pause takes it over.
        #expect(try store.livePause(at: date(10))?.id == leftover.id)
        let next = try store.setPause(firstDay: "2026-12-10", lastDay: "2026-12-11", coversAllHabits: false, habitIDs: [fiber.id], now: date(10, 13))
        #expect(next.id == leftover.id)
        #expect(try store.todayStatus(at: date(10, 14)).pause
            == TodayPause(habitCount: 1, coversAllHabits: false, reason: nil, lastDay: "2026-12-11"))
    }

    @Test func aPauseOfTwoHabitsWithOneDeletedCountsOne() throws {
        let store = try makeStore()
        let workout = try store.createHabit(name: "Workout", now: date(6, 1))
        let fiber = try store.createHabit(name: "Fiber", now: date(6, 2))
        try store.setPause(firstDay: "2026-12-10", lastDay: "2026-12-12", coversAllHabits: false, habitIDs: [workout.id, fiber.id], now: date(10, 8))
        try store.deleteHabit(workout, now: date(10, 9))

        let status = try store.todayStatus(at: date(10))
        #expect(status.pause == TodayPause(habitCount: 1, coversAllHabits: false, reason: nil, lastDay: "2026-12-12"))
        #expect(status.showsPausedFace)
    }

    @Test func aPauseOfEveryHabitIsNotShownWhileThereIsNoHabit() throws {
        let store = try makeStore()
        let workout = try store.createHabit(name: "Workout", now: date(6, 1))
        try store.setPause(firstDay: "2026-12-10", lastDay: "2026-12-12", coversAllHabits: true, now: date(10, 8))
        try store.deleteHabit(workout, now: date(10, 9))
        let empty = try store.todayStatus(at: date(10))
        #expect(empty.pause == nil)
        #expect(!empty.showsPausedFace)

        // It covers a habit added while it runs, so it shows again.
        try store.createHabit(name: "Fiber", now: date(10, 13))
        let status = try store.todayStatus(at: date(10, 14))
        #expect(status.pause == TodayPause(habitCount: 1, coversAllHabits: true, reason: nil, lastDay: "2026-12-12"))
        #expect(status.showsPausedFace)
    }

    // MARK: Progress bars and the empty face

    /// A routine day with these habits, `done` and `skipped` by position.
    func routineDay(count: Int, done: Set<Int> = [], skipped: Set<Int> = []) -> TodayStatus {
        let habits = (0..<count).map { index in
            TodayHabit(
                id: UUID(), name: "Habit \(index)", anchorName: nil, isDone: done.contains(index), week: nil,
                streak: 0, thirtyDayPercentage: nil, isSkipped: skipped.contains(index)
            )
        }
        return TodayStatus(dayType: .routine, habits: habits, undoName: nil)
    }

    @Test func progressBarsShowTheDoneThenTheSkippedThenTheOpen() {
        let status = routineDay(count: 4, done: [2], skipped: [0])
        #expect(status.progressBars == [.done, .skipped, .open, .open])
        #expect(status.doneCount == 1)
        #expect(status.next?.name == "Habit 1")
        #expect(routineDay(count: 2).progressBars == [.open, .open])
        #expect(routineDay(count: 0).progressBars.isEmpty)
    }

    @Test func theEmptyFaceSaysWhetherAnythingWasSkipped() {
        #expect(routineDay(count: 0).nothingNextTitle == "Nothing due today")
        #expect(routineDay(count: 4, done: [0, 1, 2, 3]).nothingNextTitle == "All done")
        let skippedLast = routineDay(count: 4, done: [0, 1, 2], skipped: [3])
        #expect(skippedLast.next == nil)
        #expect(skippedLast.nothingNextTitle == "Nothing left today")
        #expect(skippedLast.progressBars == [.done, .done, .done, .skipped])
    }

    @Test func theUndoChipNamesWhatItTakesBack() {
        #expect(TodayStatus(dayType: .routine, habits: [], undoName: nil).undoLabel == nil)
        #expect(TodayStatus(dayType: .routine, habits: [], undoName: "Fiber").undoLabel == "Undo Fiber")
        #expect(TodayStatus(dayType: .routine, habits: [], undoName: "Vitamins", undoesSkip: true).undoLabel == "Unskip Vitamins")
    }

    // MARK: Free-day grid

    func freeDay(open: Int, done: Int, undoName: String?) -> (TodayStatus, [TodayHabit]) {
        func habit(_ name: String, isDone: Bool) -> TodayHabit {
            TodayHabit(id: UUID(), name: name, anchorName: nil, isDone: isDone, week: nil, streak: 0, thirtyDayPercentage: nil)
        }
        let doneHabits = (0..<done).map { habit("Done \($0)", isDone: true) }
        let openHabits = (0..<open).map { habit("Open \($0)", isDone: false) }
        // Done habits first, as in a day checked off in routine order.
        let status = TodayStatus(dayType: .free, habits: doneHabits + openHabits, undoName: undoName)
        return (status, openHabits)
    }

    @Test func freeDayGridWithNothingDoneShowsFiveOpenHabitsAndTheSwitch() {
        let (status, open) = freeDay(open: 6, done: 0, undoName: nil)
        let grid = FreeDayGrid(status: status)
        #expect(grid.message == nil)
        #expect(grid.cells == open.prefix(5).map { .habit($0) } + [.daySwitch])
    }

    @Test func freeDayGridWithOneDoneShowsFourOpenHabitsUndoAndTheSwitch() {
        let (status, open) = freeDay(open: 5, done: 1, undoName: "Done 0")
        let grid = FreeDayGrid(status: status)
        #expect(grid.message == nil)
        #expect(grid.cells == open.prefix(4).map { .habit($0) } + [.undo("Done 0"), .daySwitch])
    }

    @Test func freeDayGridWithTwoOpenLeavesTheMiddleRowEmpty() {
        let (status, open) = freeDay(open: 2, done: 3, undoName: "Done 2")
        let grid = FreeDayGrid(status: status)
        #expect(grid.message == nil)
        #expect(grid.cells == [.habit(open[0]), .habit(open[1]), .empty, .empty, .undo("Done 2"), .daySwitch])
    }

    @Test func freeDayGridWithEverythingDoneSaysAllDoneAndKeepsUndo() {
        let (status, _) = freeDay(open: 0, done: 4, undoName: "Done 3")
        let grid = FreeDayGrid(status: status)
        #expect(grid.message == "All done today")
        #expect(grid.cells == [.empty, .empty, .empty, .empty, .undo("Done 3"), .daySwitch])
        // The header still counts every due habit.
        #expect(status.doneCount == 4)
        #expect(status.habits.count == 4)
    }

    @Test func freeDayGridWithNothingDueSaysSoAndShowsOnlyTheSwitch() {
        let (status, _) = freeDay(open: 0, done: 0, undoName: nil)
        let grid = FreeDayGrid(status: status)
        #expect(grid.message == "Nothing due today")
        #expect(grid.cells == [.empty, .empty, .empty, .empty, .empty, .daySwitch])
    }

    @Test func freeDayGridFollowsTheStoresRoutineOrderAndDropsADoneHabit() throws {
        let store = try makeStore()
        try store.setDayType(.free, for: "2026-12-10")
        let first = try store.createHabit(name: "First", now: date(6, 1))
        let second = try store.createHabit(name: "Second", now: date(6, 2))
        let third = try store.createHabit(name: "Third", now: date(6, 3))
        try store.setRoutineOrder([third.id, first.id, second.id])
        try store.checkOff(habitID: first.id, at: date(10), workDays: [])

        let grid = FreeDayGrid(status: try store.todayStatus(at: date(10), workDays: []))
        let names = grid.cells.compactMap { cell -> String? in
            if case .habit(let habit) = cell { return habit.name }
            return nil
        }
        #expect(names == ["Third", "Second"])
        #expect(grid.cells[4] == .undo("First"))
        #expect(grid.cells[5] == .daySwitch)
    }
}
