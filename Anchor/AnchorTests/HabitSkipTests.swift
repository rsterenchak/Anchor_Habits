//
//  HabitSkipTests.swift
//  AnchorTests
//

import Foundation
import Testing
@testable import Anchor

@MainActor
struct HabitSkipTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        calendar.firstWeekday = 1
        return calendar
    }()

    /// Every day is a routine day unless an override says otherwise.
    let everyDay: Set<Int> = [1, 2, 3, 4, 5, 6, 7]

    func makeStore(dayStart: Int = 0) throws -> AnchorStore {
        AnchorStore(
            container: try AnchorPersistence.makeContainer(inMemory: true),
            ownerID: UUID(),
            calendar: calendar,
            dayStartMinutes: dayStart
        )
    }

    /// A time on a day of December 2026. Dec 10 is a Thursday.
    func date(_ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    func status(_ store: AnchorStore, _ date: Date) throws -> TodayStatus {
        try store.todayStatus(at: date, workDays: everyDay)
    }

    /// Fiber, Vitamins and LeetCode, in that order.
    func addHabits(to store: AnchorStore) throws -> (fiber: Habit, vitamins: Habit, leetCode: Habit) {
        (
            try store.createHabit(name: "Fiber", now: date(1, 1)),
            try store.createHabit(name: "Vitamins", now: date(1, 2)),
            try store.createHabit(name: "LeetCode", now: date(1, 3))
        )
    }

    // MARK: Skipping

    @Test func aSkipMovesNextOnAndIsNotCountedAsDone() throws {
        let store = try makeStore()
        let habits = try addHabits(to: store)
        try store.checkOff(habitID: habits.fiber.id, at: date(10, 7), workDays: everyDay)
        #expect(try status(store, date(10, 8)).next?.name == "Vitamins")

        let skip = try #require(try store.skip(habitID: habits.vitamins.id, at: date(10, 8)))
        #expect(skip.habitID == habits.vitamins.id)
        #expect(skip.day == "2026-12-10")
        #expect(skip.skippedAt == date(10, 8))
        #expect(skip.ownerID == store.ownerID)
        #expect(skip.createdAt == date(10, 8))
        #expect(skip.updatedAt == date(10, 8))

        let after = try status(store, date(10, 9))
        #expect(after.next?.name == "LeetCode")
        #expect(after.doneCount == 1)
        #expect(after.skippedCount == 1)
        #expect(after.habits.map(\.isDone) == [true, false, false])
        #expect(after.habits.map(\.isSkipped) == [false, true, false])
        #expect(try store.liveCompletions().count == 1)
    }

    @Test func aSkipIsWrittenOnlyForAnOpenLiveHabitNotSkippedYet() throws {
        let store = try makeStore()
        let habits = try addHabits(to: store)
        #expect(try store.skip(habitID: habits.vitamins.id, at: date(10, 8)) != nil)
        // The second tap before the widget has redrawn.
        #expect(try store.skip(habitID: habits.vitamins.id, at: date(10, 8, 1)) == nil)

        try store.checkOff(habitID: habits.fiber.id, at: date(10, 9), workDays: everyDay)
        #expect(try store.skip(habitID: habits.fiber.id, at: date(10, 10)) == nil)

        #expect(try store.skip(habitID: UUID(), at: date(10, 10)) == nil)
        try store.deleteHabit(habits.leetCode, now: date(10, 11))
        #expect(try store.skip(habitID: habits.leetCode.id, at: date(10, 12)) == nil)

        #expect(try store.allRecords(HabitSkip.self).count == 1)
    }

    @Test func anUnskipKeepsTheRecordAndTheHabitCanBeSkippedAgain() throws {
        let store = try makeStore()
        let habits = try addHabits(to: store)
        let skip = try #require(try store.skip(habitID: habits.fiber.id, at: date(10, 8)))
        try store.unskip(skip, now: date(10, 9))
        #expect(skip.deletedAt == date(10, 9))
        #expect(skip.updatedAt == date(10, 9))
        #expect(try status(store, date(10, 10)).next?.name == "Fiber")

        #expect(try store.skip(habitID: habits.fiber.id, at: date(10, 11)) != nil)
        #expect(try store.allRecords(HabitSkip.self).count == 2)
        #expect(try store.skips(on: "2026-12-10").count == 1)
    }

    @Test func aCheckOffWinsAndUndoingItBringsTheSkipBack() throws {
        let store = try makeStore()
        let habits = try addHabits(to: store)
        try store.skip(habitID: habits.fiber.id, at: date(10, 8))
        let completion = try #require(try store.checkOff(habitID: habits.fiber.id, at: date(10, 9), workDays: everyDay))
        let done = try status(store, date(10, 10))
        #expect(done.habits.first?.isDone == true)
        #expect(done.habits.first?.isSkipped == false)
        #expect(try store.skips(on: "2026-12-10").count == 1)

        try store.undo(completion, now: date(10, 11))
        let undone = try status(store, date(10, 12))
        #expect(undone.habits.first?.isSkipped == true)
        #expect(undone.next?.name == "Vitamins")
    }

    // MARK: Undo

    @Test func undoStepsBackThroughSkipsAndCheckOffs() throws {
        let store = try makeStore()
        let habits = try addHabits(to: store)
        try store.skip(habitID: habits.vitamins.id, at: date(10, 8))
        try store.checkOff(habitID: habits.fiber.id, at: date(10, 9), workDays: everyDay)
        try store.checkOff(habitID: habits.vitamins.id, at: date(10, 10), workDays: everyDay)

        #expect(try status(store, date(10, 11)).undoLabel == "Undo Vitamins")
        guard case .checkOff(let first) = try store.undoLatestAct(at: date(10, 11), workDays: everyDay) else {
            Issue.record("Expected the check-off of Vitamins")
            return
        }
        #expect(first.habit?.id == habits.vitamins.id)

        // Fiber's check-off is later than the skip of Vitamins.
        #expect(try status(store, date(10, 11)).undoLabel == "Undo Fiber")
        guard case .checkOff(let second) = try store.undoLatestAct(at: date(10, 11), workDays: everyDay) else {
            Issue.record("Expected the check-off of Fiber")
            return
        }
        #expect(second.habit?.id == habits.fiber.id)

        #expect(try status(store, date(10, 11)).undoLabel == "Unskip Vitamins")
        guard case .skip(let third, let name) = try store.undoLatestAct(at: date(10, 11), workDays: everyDay) else {
            Issue.record("Expected the skip of Vitamins")
            return
        }
        #expect(third.habitID == habits.vitamins.id)
        #expect(name == "Vitamins")

        #expect(try status(store, date(10, 11)).undoLabel == nil)
        #expect(try store.undoLatestAct(at: date(10, 11), workDays: everyDay) == nil)
        #expect(try status(store, date(10, 11)).habits.allSatisfy { !$0.isDone && !$0.isSkipped })
    }

    @Test func aSecondTapOnTheSameUndoChipTakesNothingMoreBack() throws {
        let store = try makeStore()
        let habits = try addHabits(to: store)
        try store.checkOff(habitID: habits.fiber.id, at: date(10, 8), workDays: everyDay)
        let vitamins = try #require(
            try store.checkOff(habitID: habits.vitamins.id, at: date(10, 9), workDays: everyDay)
        )

        #expect(try store.undoLatestAct(vitamins.id, at: date(10, 10), workDays: everyDay)?.id == vitamins.id)
        #expect(try store.undoLatestAct(vitamins.id, at: date(10, 10, 1), workDays: everyDay) == nil)
        #expect(vitamins.deletedAt == date(10, 10))
        #expect(try status(store, date(10, 11)).habits.map(\.isDone) == [true, false, false])

        // The chip drawn afterwards names Fiber and takes it back.
        let redrawn = try status(store, date(10, 11))
        #expect(redrawn.undoLabel == "Undo Fiber")
        #expect(try store.undoLatestAct(redrawn.undoID, at: date(10, 11), workDays: everyDay) != nil)
        #expect(try status(store, date(10, 12)).doneCount == 0)
    }

    @Test func aSecondTapOnTheSameUnskipChipTakesNothingMoreBack() throws {
        let store = try makeStore()
        let habits = try addHabits(to: store)
        try store.checkOff(habitID: habits.fiber.id, at: date(10, 8), workDays: everyDay)
        let skip = try #require(try store.skip(habitID: habits.vitamins.id, at: date(10, 9)))

        #expect(try store.undoLatestAct(skip.id, at: date(10, 10), workDays: everyDay)?.id == skip.id)
        #expect(try store.undoLatestAct(skip.id, at: date(10, 10, 1), workDays: everyDay) == nil)
        let after = try status(store, date(10, 11))
        #expect(after.habits.map(\.isDone) == [true, false, false])
        #expect(after.skippedCount == 0)
        #expect(after.undoLabel == "Undo Fiber")
    }

    @Test func anUndoChipOlderThanTheLatestActTakesNothingBack() throws {
        let store = try makeStore()
        let habits = try addHabits(to: store)
        let fiber = try #require(
            try store.checkOff(habitID: habits.fiber.id, at: date(10, 8), workDays: everyDay)
        )
        try store.checkOff(habitID: habits.vitamins.id, at: date(10, 9), workDays: everyDay)

        #expect(try store.undoLatestAct(fiber.id, at: date(10, 10), workDays: everyDay) == nil)
        #expect(try status(store, date(10, 11)).doneCount == 2)
    }

    @Test func aSecondTapOnAFreeDaysUndoChipTakesNothingMoreBack() throws {
        let store = try makeStore()
        let habits = try addHabits(to: store)
        try store.setDayType(.free, for: "2026-12-10")
        try store.checkOff(habitID: habits.fiber.id, at: date(10, 8), workDays: everyDay)
        let vitamins = try #require(
            try store.checkOff(habitID: habits.vitamins.id, at: date(10, 9), workDays: everyDay)
        )
        #expect(try status(store, date(10, 10)).undoID == vitamins.id)

        #expect(try store.undoLatestAct(vitamins.id, at: date(10, 10), workDays: everyDay) != nil)
        #expect(try store.undoLatestAct(vitamins.id, at: date(10, 10, 1), workDays: everyDay) == nil)
        #expect(try status(store, date(10, 11)).undoLabel == "Undo Fiber")
    }

    @Test func undoWithoutAnIDStepsBackOnEveryTap() throws {
        let store = try makeStore()
        let habits = try addHabits(to: store)
        try store.checkOff(habitID: habits.fiber.id, at: date(10, 8), workDays: everyDay)
        try store.checkOff(habitID: habits.vitamins.id, at: date(10, 9), workDays: everyDay)

        #expect(try store.undoLatestAct(at: date(10, 10), workDays: everyDay) != nil)
        #expect(try store.undoLatestAct(at: date(10, 10, 1), workDays: everyDay) != nil)
        #expect(try status(store, date(10, 11)).doneCount == 0)
    }

    @Test func aTieGoesToTheCheckOff() throws {
        let store = try makeStore()
        let habits = try addHabits(to: store)
        try store.skip(habitID: habits.vitamins.id, at: date(10, 8))
        try store.checkOff(habitID: habits.fiber.id, at: date(10, 8), workDays: everyDay)
        #expect(try status(store, date(10, 9)).undoLabel == "Undo Fiber")
    }

    @Test func theSkipOfADeletedHabitIsNotUndone() throws {
        let store = try makeStore()
        let habits = try addHabits(to: store)
        try store.skip(habitID: habits.vitamins.id, at: date(10, 8))
        try store.deleteHabit(habits.vitamins, now: date(10, 9))
        #expect(try status(store, date(10, 10)).undoLabel == nil)
        #expect(try store.undoLatestAct(at: date(10, 10), workDays: everyDay) == nil)
    }

    // MARK: Days

    @Test func aFreeDayIgnoresASkipAndARoutineDayBringsItBack() throws {
        let store = try makeStore()
        let habits = try addHabits(to: store)
        try store.checkOff(habitID: habits.leetCode.id, at: date(10, 7), workDays: everyDay)
        try store.skip(habitID: habits.fiber.id, at: date(10, 8))

        try store.setDayType(.free, for: "2026-12-10")
        let free = try status(store, date(10, 9))
        #expect(free.next?.name == "Fiber")
        #expect(free.skippedCount == 0)
        #expect(free.undoLabel == "Undo LeetCode")
        let cells = FreeDayGrid(status: free).cells
        #expect(cells.prefix(2) == [.habit(free.habits[0]), .habit(free.habits[1])])
        #expect(cells.contains(.undo("LeetCode")))

        try store.setDayType(.routine, for: "2026-12-10")
        let routine = try status(store, date(10, 9))
        #expect(routine.next?.name == "Vitamins")
        #expect(routine.skippedCount == 1)
        #expect(routine.undoLabel == "Unskip Fiber")
    }

    @Test func theNextDayStartsWithNoSkips() throws {
        let store = try makeStore()
        let habits = try addHabits(to: store)
        try store.skip(habitID: habits.fiber.id, at: date(10, 23, 59))
        let next = try status(store, date(11, 0))
        #expect(next.next?.name == "Fiber")
        #expect(next.skippedCount == 0)
        #expect(next.undoLabel == nil)
    }

    @Test func aSkipBelongsToTheDayThatStartsInTheEvening() throws {
        // Days start at 7:30 PM, so Wednesday at 9:00 PM is Thursday's day.
        let store = try makeStore(dayStart: 19 * 60 + 30)
        let habits = try addHabits(to: store)
        let skip = try #require(try store.skip(habitID: habits.fiber.id, at: date(9, 21)))
        #expect(skip.day == "2026-12-10")
        #expect(try status(store, date(9, 19)).skippedCount == 0)
        #expect(try status(store, date(10, 19)).next?.name == "Vitamins")
        #expect(try status(store, date(10, 20)).next?.name == "Fiber")
    }

    // MARK: Stats

    /// A skipped habit counts as missed, exactly as one that was only left
    /// open: a banked freeze covers the first miss, and the streak of a habit
    /// with no freeze left breaks.
    @Test func streaksPercentagesAndFreezesAreTheSameWithAndWithoutTheSkip() throws {
        func filled(skipping: Bool) throws -> AnchorStore {
            let store = try makeStore()
            // Dec 3 to 9 done: seven in a row bank one freeze.
            let fiber = try store.createHabit(name: "Fiber", now: date(3, 1))
            for day in 3...9 {
                try store.recordCompletion(of: fiber, slot: .primary, at: date(day, 9))
            }
            // Dec 8 and 9 done.
            let vitamins = try store.createHabit(name: "Vitamins", now: date(8, 1))
            for day in 8...9 {
                try store.recordCompletion(of: vitamins, slot: .primary, at: date(day, 10))
            }
            if skipping {
                #expect(try store.skip(habitID: fiber.id, at: date(10, 8)) != nil)
                #expect(try store.skip(habitID: vitamins.id, at: date(10, 9)) != nil)
            }
            return store
        }
        func numbers(_ store: AnchorStore, _ date: Date) throws -> [String] {
            let status = try status(store, date)
            return ["\(status.bankedFreezes)"]
                + status.habits.map { "\($0.name) \($0.streak) \(String(describing: $0.thirtyDayPercentage))" }
        }

        let plain = try filled(skipping: false)
        let skipped = try filled(skipping: true)
        #expect(try numbers(skipped, date(10, 12)) == numbers(plain, date(10, 12)))
        #expect(try numbers(skipped, date(11, 12)) == numbers(plain, date(11, 12)))

        let on = try status(skipped, date(10, 12))
        #expect(on.bankedFreezes == 1)
        #expect(on.habits.map(\.streak) == [7, 2])
        let after = try status(skipped, date(11, 12))
        #expect(after.bankedFreezes == 0)
        #expect(after.habits.map(\.streak) == [7, 0])
    }
}
