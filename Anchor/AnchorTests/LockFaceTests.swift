//
//  LockFaceTests.swift
//  AnchorTests
//

import Foundation
import Testing
@testable import Anchor

struct LockFaceTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    /// Friday, December 11, 2026.
    let friday = "2026-12-11"

    func habit(_ name: String, done: Bool = false) -> TodayHabit {
        TodayHabit(
            id: UUID(), name: name, anchorName: nil, isDone: done,
            week: nil, streak: 0, thirtyDayPercentage: nil
        )
    }

    func status(_ dayType: DayType, _ habits: [TodayHabit], pause: TodayPause? = nil) -> TodayStatus {
        TodayStatus(dayType: dayType, habits: habits, undoName: habits.last { $0.isDone }?.name, pause: pause)
    }

    func face(_ status: TodayStatus?) -> LockFace {
        LockFace(status: status, today: friday, calendar: calendar)
    }

    /// Five habits, the first two done.
    var twoOfFive: [TodayHabit] {
        [
            habit("Fiber", done: true), habit("Vitamins", done: true),
            habit("External Rotations"), habit("LeetCode"), habit("Workout"),
        ]
    }

    /// A pause whose habits come back on Monday.
    let pause = TodayPause(habitCount: 5, coversAllHabits: true, reason: .sick, lastDay: "2026-12-13")

    // MARK: Habits still open

    @Test func routineDayInProgressCountsTheDone() {
        let habits = twoOfFive
        let face = face(status(.routine, habits))
        #expect(face.wide == .next(habitID: habits[2].id, name: "External Rotations", detail: "2 of 5 done"))
        #expect(face.dial == .progress(done: 2, total: 5))
        #expect(face.dial.ringShare == 0.4)
        #expect(face.dialLabel == "2 of 5 habits done")
        #expect(face.line == "2 of 5 · External Rotations")
    }

    @Test func freeDayInProgressCountsWhatIsLeftOnTheWideFaceOnly() {
        let habits = twoOfFive
        let face = face(status(.free, habits))
        #expect(face.wide == .next(habitID: habits[2].id, name: "External Rotations", detail: "3 left today"))
        #expect(face.dial == .progress(done: 2, total: 5))
        #expect(face.line == "2 of 5 · External Rotations")
    }

    @Test(arguments: [DayType.routine, .free])
    func nothingDoneYetStartsAtTheFirstHabitWithAnEmptyRing(dayType: DayType) {
        let habits = [habit("Fiber"), habit("Vitamins")]
        let face = face(status(dayType, habits))
        #expect(face.wide == .next(
            habitID: habits[0].id, name: "Fiber",
            detail: dayType == .routine ? "0 of 2 done" : "2 left today"
        ))
        #expect(face.dial == .progress(done: 0, total: 2))
        #expect(face.dial.ringShare == 0)
        #expect(face.line == "0 of 2 · Fiber")
    }

    @Test(arguments: [DayType.routine, .free])
    func theNextOpenHabitTakesThePlaceOfADoneOne(dayType: DayType) {
        // Done out of order: the first open habit in routine order is next.
        let habits = [habit("Fiber", done: true), habit("Vitamins"), habit("Workout", done: true), habit("LeetCode")]
        let face = face(status(dayType, habits))
        #expect(face.wide == .next(
            habitID: habits[1].id, name: "Vitamins",
            detail: dayType == .routine ? "2 of 4 done" : "2 left today"
        ))
        #expect(face.dial.ringShare == 0.5)
        #expect(face.line == "2 of 4 · Vitamins")
    }

    // MARK: Everything done

    @Test(arguments: [DayType.routine, .free])
    func everythingDone(dayType: DayType) {
        let face = face(status(dayType, twoOfFive.map { habit($0.name, done: true) }))
        #expect(face.wide == .message(mark: .check, title: "All done", detail: "5 of 5 today"))
        #expect(face.dial == .mark(.check))
        #expect(face.dial.ringShare == 1)
        #expect(face.dialLabel == "5 of 5 habits done")
        #expect(face.line == "All 5 done today")
    }

    // MARK: Skipped habits

    func skipped(_ name: String) -> TodayHabit {
        var habit = habit(name)
        habit.isSkipped = true
        return habit
    }

    @Test func aSkippedHabitIsPassedOver() {
        let habits = [habit("Fiber", done: true), skipped("Vitamins"), habit("LeetCode"), habit("Workout")]
        let face = face(status(.routine, habits))
        #expect(face.wide == .next(habitID: habits[2].id, name: "LeetCode", detail: "1 of 4 done"))
        #expect(face.dial == .progress(done: 1, total: 4))
        #expect(face.line == "1 of 4 · LeetCode")
    }

    @Test func nothingLeftWithASkipKeepsTheCount() {
        let habits = [habit("Fiber", done: true), skipped("Vitamins"), habit("LeetCode", done: true), habit("Workout", done: true)]
        let face = face(status(.routine, habits))
        #expect(face.wide == .message(mark: .dash, title: "Nothing left today", detail: "3 of 4 done"))
        #expect(face.dial == .progress(done: 3, total: 4))
        #expect(face.dial.ringShare == 0.75)
        #expect(face.dialLabel == "3 of 4 habits done")
        #expect(face.line == "3 of 4 done today")
    }

    // MARK: One habit due

    @Test func oneHabitDueAndOpen() {
        let only = habit("Fiber")
        let routine = face(status(.routine, [only]))
        #expect(routine.wide == .next(habitID: only.id, name: "Fiber", detail: "0 of 1 done"))
        #expect(routine.dial == .progress(done: 0, total: 1))
        #expect(routine.dialLabel == "0 of 1 habit done")
        #expect(routine.line == "0 of 1 · Fiber")

        let free = face(status(.free, [only]))
        #expect(free.wide == .next(habitID: only.id, name: "Fiber", detail: "1 left today"))
    }

    @Test(arguments: [DayType.routine, .free])
    func oneHabitDueAndDone(dayType: DayType) {
        let face = face(status(dayType, [habit("Fiber", done: true)]))
        #expect(face.wide == .message(mark: .check, title: "All done", detail: "1 of 1 today"))
        #expect(face.dial == .mark(.check))
        #expect(face.line == "Done for today")
    }

    // MARK: Nothing due, paused, unreadable

    @Test(arguments: [DayType.routine, .free])
    func nothingDue(dayType: DayType) {
        let face = face(status(dayType, []))
        #expect(face.wide == .message(mark: .dash, title: "Nothing due today", detail: nil))
        #expect(face.dial == .mark(.dash))
        #expect(face.dial.ringShare == nil)
        #expect(face.dialLabel == "Nothing due today")
        #expect(face.line == "Nothing due today")
    }

    @Test(arguments: [DayType.routine, .free])
    func pausedNamesTheDayTheHabitsComeBackAndNotTheReason(dayType: DayType) {
        let face = face(status(dayType, [], pause: pause))
        #expect(face.wide == .message(mark: .pause, title: "Paused", detail: "Back Monday"))
        #expect(face.dial == .mark(.pause))
        #expect(face.dial.ringShare == nil)
        #expect(face.dialLabel == "Paused · Back Monday")
        #expect(face.line == "Paused · Back Monday")
    }

    @Test func aPauseThatLeavesAHabitDueDoesNotShowThePausedFace() {
        let only = habit("Fiber")
        let face = face(status(.routine, [only], pause: pause))
        #expect(face.wide == .next(habitID: only.id, name: "Fiber", detail: "0 of 1 done"))
        #expect(face.line == "0 of 1 · Fiber")
    }

    @Test func anUnreadableStoreSaysSo() {
        let face = face(nil)
        #expect(face.wide == .message(mark: .warning, title: "Could not read habits", detail: nil))
        #expect(face.dial == .mark(.warning))
        #expect(face.dial.ringShare == nil)
        #expect(face.dialLabel == "Could not read habits")
        #expect(face.line == "Could not read habits")
    }
}
