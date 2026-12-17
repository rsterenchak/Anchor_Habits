//
//  RoutineOrderTests.swift
//  AnchorTests
//

import Foundation
import Testing
@testable import Anchor

@MainActor
struct RoutineOrderTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        // Weeks run Sunday to Saturday: Dec 6 to Dec 12, 2026.
        calendar.firstWeekday = 1
        return calendar
    }()

    /// Every day a work day, so no test reads the stored work days.
    let everyDay: Set<Int> = Set(1...7)

    func makeStore() throws -> AnchorStore {
        AnchorStore(
            container: try AnchorPersistence.makeContainer(inMemory: true),
            ownerID: UUID(),
            calendar: calendar,
            dayStartMinutes: 0
        )
    }

    /// A time on a day of December 2026. Dec 10 is a Thursday.
    func date(_ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    /// The names of the habits due on Thursday Dec 10, given to
    /// `DaySchedule.dueHabits` in reverse so the order is its own.
    func due(_ store: AnchorStore) throws -> [String] {
        DaySchedule.dueHabits(
            Array(try store.habits().reversed()),
            on: date(10),
            dayType: .routine,
            weekCompletions: [],
            pauses: [],
            clock: store.dayClock
        ).map(\.name)
    }

    func today(_ store: AnchorStore) throws -> [String] {
        try store.todayStatus(at: date(10), workDays: everyDay).habits.map(\.name)
    }

    /// Three anchors created out of order and habits on them, created in an
    /// order that is neither the anchors' nor their reminder times'.
    func anchoredStore() throws -> (AnchorStore, [String: Habit]) {
        let store = try makeStore()
        let sleep = try store.createAnchor(name: "Before sleep", sortOrder: 2, now: date(1))
        let coffee = try store.createAnchor(name: "With coffee", sortOrder: 0, now: date(1))
        let work = try store.createAnchor(name: "Before work", sortOrder: 1, now: date(1))
        var habits: [String: Habit] = [:]
        habits["Unanchored"] = try store.createHabit(name: "Unanchored", now: date(1, 1))
        habits["Rotations"] = try store.createHabit(name: "Rotations", anchor: sleep, reminderMinutes: 22 * 60, now: date(1, 2))
        habits["Vitamins"] = try store.createHabit(name: "Vitamins", anchor: coffee, reminderMinutes: 7 * 60, now: date(1, 3))
        habits["LeetCode"] = try store.createHabit(name: "LeetCode", anchor: work, reminderMinutes: 9 * 60, now: date(1, 4))
        habits["Fiber"] = try store.createHabit(name: "Fiber", anchor: coffee, reminderMinutes: 7 * 60 + 30, now: date(1, 5))
        return (store, habits)
    }

    // MARK: Before any reorder

    @Test func beforeAnyReorderTheOrderIsTheAnchorOrder() throws {
        let (store, _) = try anchoredStore()
        // As habits stored before the routine order could be set, which all tie.
        for habit in try store.habits() { habit.routineOrder = 0 }

        // Anchor order, habits sharing an anchor by creation, no anchor last.
        let anchorOrder = ["Vitamins", "Fiber", "LeetCode", "Rotations", "Unanchored"]
        #expect(try store.habits().map(\.name) == anchorOrder)
        #expect(try due(store) == anchorOrder)
        #expect(try today(store) == anchorOrder)
    }

    @Test func habitsCreatedOneByOneComeInCreationOrder() throws {
        let (store, habits) = try anchoredStore()
        #expect(try store.habits().map(\.routineOrder) == [0, 1, 2, 3, 4])
        #expect(try store.habits().map(\.name) == ["Unanchored", "Rotations", "Vitamins", "LeetCode", "Fiber"])
        #expect(habits["Fiber"]?.routineOrder == 4)
    }

    // MARK: A set order

    @Test func aSetOrderWinsOverAnchorsAndReminderTimes() throws {
        let (store, habits) = try anchoredStore()
        let order = ["Rotations", "LeetCode", "Fiber", "Vitamins", "Unanchored"]
        try store.setRoutineOrder(order.map { habits[$0]!.id })

        #expect(try store.habits().map(\.name) == order)
        #expect(try store.habits().map(\.routineOrder) == [0, 1, 2, 3, 4])
        #expect(try due(store) == order)
        #expect(try today(store) == order)
        #expect(try store.todayStatus(at: date(10), workDays: everyDay).next?.name == "Rotations")
    }

    @Test func aHabitWithNoAnchorCanComeFirst() throws {
        let (store, habits) = try anchoredStore()
        let order = ["Unanchored", "Vitamins", "Fiber", "LeetCode", "Rotations"]
        try store.setRoutineOrder(order.map { habits[$0]!.id })

        #expect(try due(store).first == "Unanchored")
        #expect(try today(store) == order)
        // The row keeps no anchor line; the others keep theirs.
        let status = try store.todayStatus(at: date(10), workDays: everyDay)
        #expect(status.habits.first?.anchorLine() == nil)
        #expect(status.habits[1].anchorLine() == "With coffee")
    }

    @Test func aNewHabitLandsLast() throws {
        let (store, habits) = try anchoredStore()
        try store.setRoutineOrder(["Fiber", "Vitamins", "Unanchored", "LeetCode", "Rotations"].map { habits[$0]!.id })
        let coffee = try #require(try store.anchors().first)

        // Its anchor comes first, but it still goes after every other habit.
        let added = try store.createHabit(name: "Water", anchor: coffee, reminderMinutes: 6 * 60, now: date(2))
        #expect(added.routineOrder == 5)
        #expect(try store.habits().last?.name == "Water")
        #expect(try due(store).last == "Water")
        #expect(try today(store).last == "Water")
    }

    @Test func settingTheOrderStampsOnlyTheHabitsThatMove() throws {
        let (store, habits) = try anchoredStore()
        let unanchored = try #require(habits["Unanchored"])
        let rotations = try #require(habits["Rotations"])
        let stamped = unanchored.updatedAt

        try store.setRoutineOrder(
            ["Unanchored", "Vitamins", "Rotations", "LeetCode", "Fiber"].map { habits[$0]!.id },
            now: date(9)
        )
        #expect(unanchored.updatedAt == stamped)
        #expect(rotations.updatedAt == date(9))
        #expect(rotations.routineOrder == 2)
    }

    @Test func theOrderIsKeptOnDisk() throws {
        let (store, habits) = try anchoredStore()
        let order = ["LeetCode", "Unanchored", "Fiber", "Rotations", "Vitamins"]
        try store.setRoutineOrder(order.map { habits[$0]!.id })

        // Another store on the same container reads it back.
        let fresh = AnchorStore(container: store.container, ownerID: store.ownerID, calendar: calendar, dayStartMinutes: 0)
        #expect(try fresh.habits().map(\.name) == order)
    }

    // MARK: Export

    @Test func theExportHoldsTheRoutineOrder() throws {
        let (store, habits) = try anchoredStore()
        try store.setRoutineOrder(["Fiber", "Vitamins", "Unanchored", "LeetCode", "Rotations"].map { habits[$0]!.id }, now: date(9))
        let export = try store.dataExport(at: date(10), workDays: everyDay)
        let fiber = try #require(export.habits.first { $0.name == "Fiber" })
        #expect(fiber.routineOrder == 0)
        #expect(try DataExport.decoded(from: try export.encoded()).habits == export.habits)
    }

    @Test func anExportFromBeforeTheRoutineOrderStillDecodes() throws {
        let (store, _) = try anchoredStore()
        let export = try store.dataExport(at: date(10), workDays: everyDay)

        // The same file as it was written before the field existed.
        var json = try #require(try JSONSerialization.jsonObject(with: try export.encoded()) as? [String: Any])
        let habitsJSON = try #require(json["habits"] as? [[String: Any]])
        #expect(habitsJSON.allSatisfy { $0["routineOrder"] != nil })
        json["habits"] = habitsJSON.map { habit in
            var habit = habit
            habit.removeValue(forKey: "routineOrder")
            return habit
        }
        let old = try JSONSerialization.data(withJSONObject: json)

        let decoded = try DataExport.decoded(from: old)
        #expect(decoded.habits.count == 5)
        #expect(decoded.habits.allSatisfy { $0.routineOrder == nil })
        #expect(decoded.habits.map(\.name) == export.habits.map(\.name))
    }
}
