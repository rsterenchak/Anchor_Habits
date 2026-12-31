//
//  YesterdayReviewTests.swift
//  AnchorTests
//

import Foundation
import Testing
@testable import Anchor

@MainActor
struct YesterdayReviewTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        calendar.firstWeekday = 1
        return calendar
    }()

    /// Every day a work day, so every day is a routine day.
    let everyDay: Set<Int> = [1, 2, 3, 4, 5, 6, 7]

    func makeStore() throws -> AnchorStore {
        AnchorStore(
            container: try AnchorPersistence.makeContainer(inMemory: true),
            ownerID: UUID(),
            calendar: calendar
        )
    }

    /// UserDefaults of its own, so a test never touches the App Group's setting.
    func makeDefaults() -> UserDefaults {
        let name = "YesterdayReviewTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    /// A time on a day of December 2026. Dec 9 is a Wednesday and Dec 10 a
    /// Thursday, the "today" of most tests.
    func date(_ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    func rows(_ store: AnchorStore, on day: Date, dayType: DayType = .routine) throws -> [YesterdayRow] {
        YesterdayReview.rows(
            habits: try store.habits(),
            completions: try store.liveCompletions(),
            pauses: try store.pauses(),
            on: day,
            dayType: dayType,
            calendar: calendar
        )
    }

    // MARK: Which habits are listed

    @Test func listsTheHabitsDueYesterdayThatWereLeftOpen() throws {
        let store = try makeStore()
        let vitamins = try store.createHabit(name: "Vitamins", now: date(1))
        let drill = try store.createHabit(name: "Drill", schedule: .weekdays([4]), now: date(1))
        let done = try store.createHabit(name: "Done", now: date(1))
        try store.createHabit(name: "Not Wednesday", schedule: .weekdays([2]), now: date(1))
        try store.createHabit(name: "Gym", schedule: .timesPerWeek(3), now: date(1))
        try store.createHabit(name: "New today", now: date(10, 8))
        let deleted = try store.createHabit(name: "Deleted", now: date(1))
        try store.deleteHabit(deleted, now: date(10, 8))
        try store.recordCompletion(of: done, slot: .primary, at: date(9, 9))
        // A check-off today does not close yesterday.
        try store.recordCompletion(of: vitamins, slot: .primary, at: date(10, 9))

        #expect(try rows(store, on: date(9)) == [
            YesterdayRow(id: vitamins.id, name: "Vitamins", isLoggedLater: false),
            YesterdayRow(id: drill.id, name: "Drill", isLoggedLater: false),
        ])
    }

    @Test func followsYesterdaysDayTypeAndAnchorOrder() throws {
        let store = try makeStore()
        let late = try store.createAnchor(name: "Evening", sortOrder: 1)
        let early = try store.createAnchor(name: "Morning", sortOrder: 0)
        let fiber = try store.createHabit(name: "Fiber", anchor: late, now: date(1))
        let walk = try store.createHabit(name: "Walk", anchor: early, now: date(1))
        try store.createHabit(name: "Work prep", skipOnFreeDays: true, now: date(1))
        // As habits stored before the routine order could be set, which all tie.
        for habit in try store.habits() { habit.routineOrder = 0 }

        #expect(try rows(store, on: date(9), dayType: .free).map(\.id) == [walk.id, fiber.id])
    }

    @Test func followsTheRulesHabitsHadYesterday() throws {
        let store = try makeStore()
        func habit(
            _ name: String, _ old: HabitSchedule, skipped: Bool = false, to new: HabitSchedule, skips: Bool = false
        ) throws -> Habit {
            let habit = try store.createHabit(name: name, schedule: old, skipOnFreeDays: skipped, now: date(1))
            try store.updateHabit(
                habit, name: name, why: nil, schedule: new, skipOnFreeDays: skips, anchor: nil, reminderMinutes: nil,
                secondChanceAnchor: nil, secondChanceMinutes: nil, windowEndMinutes: nil, reminderLevel: .gentle,
                now: date(10, 8)
            )
            return habit
        }
        // Yesterday, Dec 9, is a Wednesday. All were changed this morning.
        let daily = try habit("Was daily", .daily, to: .weekdays([2]))
        let counted = try habit("Is weekly now", .daily, to: .timesPerWeek(3))
        _ = try habit("Was Mondays", .weekdays([2]), to: .daily)
        _ = try habit("Was weekly", .timesPerWeek(3), to: .daily)
        let skips = try habit("Skips free days now", .daily, to: .daily, skips: true)
        _ = try habit("Skipped free days", .daily, skipped: true, to: .daily)

        #expect(try rows(store, on: date(9), dayType: .free).map(\.name) == [daily.name, counted.name, skips.name])
    }

    @Test func aHabitCreatedYesterdayIsListed() throws {
        let store = try makeStore()
        let late = try store.createHabit(name: "Late", now: date(9, 23))

        #expect(try rows(store, on: date(9)).map(\.id) == [late.id])
    }

    @Test func readsYesterdaysDayTypeFromTheStore() throws {
        let store = try makeStore()
        try store.createHabit(name: "Work prep", skipOnFreeDays: true, now: date(1))
        try store.setDayType(.free, for: "2026-12-09")

        let review = try store.yesterdayReview(at: date(10), workDays: everyDay)
        #expect(review.day == "2026-12-09")
        #expect(review.rows.isEmpty)
        #expect(!review.hasRows)
    }

    @Test func nothingToShowWhenNothingWasLeftOpen() throws {
        let store = try makeStore()
        let vitamins = try store.createHabit(name: "Vitamins", now: date(1))
        try store.recordCompletion(of: vitamins, slot: .primary, at: date(9, 9))

        #expect(!(try store.yesterdayReview(at: date(10), workDays: everyDay).hasRows))
    }

    // MARK: Logged later

    @Test func iDidItRecordsALoggedLaterCompletionForYesterday() throws {
        let store = try makeStore()
        let vitamins = try store.createHabit(name: "Vitamins", now: date(1))
        let drill = try store.createHabit(name: "Drill", now: date(1))

        let completion = try #require(try store.logLater(habitID: vitamins.id, at: date(10, 7, 30)))
        #expect(completion.day == "2026-12-09")
        #expect(completion.completedAt == date(10, 7, 30))
        #expect(completion.createdAt == date(10, 7, 30))
        #expect(completion.slot == .loggedLater)
        #expect(completion.ownerID == store.ownerID)
        // It is yesterday's, not today's.
        #expect(try store.completions(on: "2026-12-10").isEmpty)

        let review = try store.yesterdayReview(at: date(10, 8), workDays: everyDay)
        #expect(review.rows == [
            YesterdayRow(id: vitamins.id, name: "Vitamins", isLoggedLater: true),
            YesterdayRow(id: drill.id, name: "Drill", isLoggedLater: false),
        ])
        #expect(review.openCount == 1)
        #expect(review.title == "Yesterday · 1 left open")
        #expect(review.hideTitle == "I missed these. Hide until tomorrow")

        try store.logLater(habitID: drill.id, at: date(10, 8))
        let allLogged = try store.yesterdayReview(at: date(10, 9), workDays: everyDay)
        #expect(allLogged.hasRows)
        #expect(allLogged.openCount == 0)
        #expect(allLogged.hideTitle == "Hide until tomorrow")
    }

    @Test func iDidItWritesNothingForAnUnknownHabit() throws {
        let store = try makeStore()
        #expect(try store.logLater(habitID: UUID(), at: date(10)) == nil)
        #expect(try store.liveCompletions().isEmpty)
    }

    @Test func aLoggedLaterDayKeepsTheStreakAliveAndCountsInFull() throws {
        let store = try makeStore()
        let vitamins = try store.createHabit(name: "Vitamins", now: date(3, 8))
        for day in 3...8 {
            try store.recordCompletion(of: vitamins, slot: .primary, at: date(day, 9))
        }

        // Dec 9 left open, with no freeze banked: the streak is broken.
        let before = try store.habitStats(at: date(10), workDays: everyDay)
        #expect(before.streak(for: vitamins) == 0)
        #expect(before.bankedFreezes == 0)
        #expect(before.thirtyDayPercentage(for: vitamins) == 6.0 / 7.0)

        try store.logLater(habitID: vitamins.id, at: date(10, 7))

        // Logged later, Dec 9 is the seventh day in a row and earns a freeze.
        let after = try store.habitStats(at: date(10), workDays: everyDay)
        #expect(after.streak(for: vitamins) == 7)
        #expect(after.bankedFreezes == 1)
        #expect(after.thirtyDayPercentage(for: vitamins) == 1)
        #expect(after.dailyScore(on: date(9)) == DailyScore(done: 1, due: 1))
    }

    @Test func undoSoftDeletesTheLoggedLaterCompletionAndReopensTheRow() throws {
        let store = try makeStore()
        let vitamins = try store.createHabit(name: "Vitamins", now: date(1))
        let completion = try #require(try store.logLater(habitID: vitamins.id, at: date(10, 7)))

        let undone = try store.undoLogLater(habitID: vitamins.id, at: date(10, 8))
        #expect(undone?.id == completion.id)
        #expect(completion.deletedAt == date(10, 8))
        #expect(completion.updatedAt == date(10, 8))
        #expect(try store.completions(on: "2026-12-09").isEmpty)
        #expect(try store.yesterdayReview(at: date(10, 9), workDays: everyDay).rows == [
            YesterdayRow(id: vitamins.id, name: "Vitamins", isLoggedLater: false),
        ])
        #expect(try store.habitStats(at: date(10), workDays: everyDay).streak(for: vitamins) == 0)
        // Nothing left to undo.
        #expect(try store.undoLogLater(habitID: vitamins.id, at: date(10, 9)) == nil)
    }

    @Test func undoLeavesACheckOffMadeYesterdayAlone() throws {
        let store = try makeStore()
        let vitamins = try store.createHabit(name: "Vitamins", now: date(1))
        let onTime = try store.recordCompletion(of: vitamins, slot: .primary, at: date(9, 9))

        #expect(try store.undoLogLater(habitID: vitamins.id, at: date(10)) == nil)
        #expect(onTime.deletedAt == nil)
        // And "I did it" keeps the check-off that is already there.
        #expect(try store.logLater(habitID: vitamins.id, at: date(10))?.id == onTime.id)
        #expect(onTime.slot == .primary)
    }

    // MARK: On time or rescued

    @Test func onTimeOrRescuedLeavesALoggedLaterDayOut() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", reminderMinutes: 8 * 60, secondChanceMinutes: 20 * 60, now: date(7, 8))
        try store.recordCompletion(of: fiber, slot: .primary, at: date(7, 9))
        try store.recordCompletion(of: fiber, slot: .secondChance, at: date(8, 21))

        // Dec 9 left open counts as missed.
        #expect(try store.habitStats(at: date(10), workDays: everyDay).onTimeOrRescued(for: fiber)
            == SlotSplit(onTime: 1, rescued: 1, missed: 1))

        // Logged later, it is in none of the three.
        try store.logLater(habitID: fiber.id, at: date(10, 7))
        let stats = try store.habitStats(at: date(10), workDays: everyDay)
        #expect(stats.onTimeOrRescued(for: fiber) == SlotSplit(onTime: 1, rescued: 1, missed: 0))
        #expect(stats.streak(for: fiber) == 3)
    }

    @Test func onTimeOrRescuedIsNilWhenTheOnlyDueDayWasLoggedLater() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", reminderMinutes: 8 * 60, secondChanceMinutes: 20 * 60, now: date(9, 8))
        try store.logLater(habitID: fiber.id, at: date(10, 7))

        #expect(try store.habitStats(at: date(10), workDays: everyDay).onTimeOrRescued(for: fiber) == nil)
    }

    // MARK: Hiding

    @Test func hidingKeepsYesterdaysDayKeyAndOnlyHidesThatDay() {
        let defaults = makeDefaults()
        #expect(!YesterdayReview.isHidden("2026-12-09", defaults: defaults))

        YesterdayReview.hide("2026-12-09", defaults: defaults)
        #expect(defaults.string(forKey: "yesterdayCardHiddenDay") == "2026-12-09")
        #expect(YesterdayReview.isHidden("2026-12-09", defaults: defaults))
        #expect(!YesterdayReview.isHidden("2026-12-10", defaults: defaults))
    }

    @Test func hidingChangesNoCheckOff() throws {
        let store = try makeStore()
        let vitamins = try store.createHabit(name: "Vitamins", now: date(1))
        try store.logLater(habitID: vitamins.id, at: date(10, 7))

        YesterdayReview.hide("2026-12-09", defaults: makeDefaults())
        #expect(try store.completions(on: "2026-12-09").map(\.slot) == [.loggedLater])
    }
}
