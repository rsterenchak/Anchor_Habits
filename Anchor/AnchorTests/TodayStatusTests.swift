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

        #expect(try store.todayStatus(at: date(10)).habits.map(\.name) == ["Fiber", "Vitamins"])
        #expect(try store.todayStatus(at: date(7)).habits.map(\.name) == ["Fiber", "Vitamins", "Workout"])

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
}
