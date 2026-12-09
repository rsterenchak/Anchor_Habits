//
//  ReminderSchedulerTests.swift
//  AnchorTests
//

import Foundation
import Testing
import UserNotifications
@testable import Anchor

@MainActor
struct ReminderSchedulerTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        calendar.firstWeekday = 1
        return calendar
    }()

    /// Monday through Friday, so Dec 12 and 13, 2026 are a free weekend.
    let workDays: Set<Int> = [2, 3, 4, 5, 6]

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

    func request(_ id: String, title: String = "Fiber", body: String = "Time for it", hour: Int = 7) -> ReminderRequest {
        ReminderRequest(
            identifier: id,
            title: title,
            body: body,
            fireAt: DateComponents(year: 2026, month: 12, day: 10, hour: hour, minute: 0)
        )
    }

    // MARK: Text

    @Test func aHabitReminderIsTitledWithTheHabitAndNamesItsKindAndAnchor() {
        let nudge = ReminderText.content(for: .nudge, habitName: "Fiber", anchorName: "Before shower")
        #expect(nudge.title == "Fiber")
        #expect(nudge.body == "Time for it · Before shower")

        #expect(ReminderText.content(for: .followUp, habitName: "Fiber", anchorName: "With coffee").body == "Still open · With coffee")
        #expect(ReminderText.content(for: .lastCall, habitName: "Fiber", anchorName: "With coffee").body == "Last call · With coffee")
        #expect(ReminderText.content(for: .secondChance, habitName: "Fiber", anchorName: "After dinner").body == "Second chance · After dinner")
    }

    @Test func aHabitWithNoAnchorGetsTheKindAlone() {
        let kinds: [PlannedReminder.Kind] = [.nudge, .followUp, .lastCall, .secondChance]
        let bodies = kinds.map { ReminderText.content(for: $0, habitName: "Fiber", anchorName: nil).body }
        #expect(bodies == ["Time for it", "Still open", "Last call", "Second chance"])
    }

    @Test func freeDayRemindersSayHabitsAreOpenWithoutACount() {
        for kind in [PlannedReminder.Kind.freeDayNudge, .freeDaySweep] {
            let text = ReminderText.content(for: kind, habitName: nil, anchorName: nil)
            #expect(text.title == "Free day")
            #expect(text.body.contains("still open"))
            #expect(!text.body.contains { $0.isNumber })
        }
    }

    @Test func aSecondChanceNamesItsOwnAnchor() throws {
        let store = try makeStore()
        let shower = try store.createAnchor(name: "Before shower", sortOrder: 0)
        let dinner = try store.createAnchor(name: "After dinner", sortOrder: 1)
        let habit = try store.createHabit(
            name: "Fiber", anchor: shower, reminderMinutes: 7 * 60,
            secondChanceAnchor: dinner, secondChanceMinutes: 19 * 60
        )
        #expect(ReminderText.anchorName(for: .nudge, habit: habit) == "Before shower")
        #expect(ReminderText.anchorName(for: .lastCall, habit: habit) == "Before shower")
        #expect(ReminderText.anchorName(for: .secondChance, habit: habit) == "After dinner")
    }

    // MARK: Remove and add

    @Test func pendingRequestsThePlanNoLongerHasAreRemoved() {
        let changes = ReminderScheduler.changes(
            planned: [request("a")],
            pending: [request("a"), request("b"), request("c")]
        )
        #expect(changes.remove == ["b", "c"])
        #expect(changes.add.isEmpty)
    }

    @Test func plannedRequestsNotPendingAreAdded() {
        let changes = ReminderScheduler.changes(planned: [request("a"), request("b")], pending: [request("a")])
        #expect(changes.remove.isEmpty)
        #expect(changes.add == [request("b")])
    }

    @Test func aPendingRequestWithANewTimeOrTextIsAddedAgainNotRemoved() {
        let changes = ReminderScheduler.changes(
            planned: [request("a", hour: 8), request("b", title: "Psyllium")],
            pending: [request("a", hour: 7), request("b", title: "Fiber")]
        )
        #expect(changes.remove.isEmpty)
        #expect(changes.add == [request("a", hour: 8), request("b", title: "Psyllium")])
    }

    @Test func anEmptyPlanRemovesEverythingPending() {
        let changes = ReminderScheduler.changes(planned: [], pending: [request("a"), request("b")])
        #expect(changes.remove == ["a", "b"])
        #expect(changes.add.isEmpty)
    }

    // MARK: Permission

    @Test func onlyAnAuthorizedStatusSchedules() {
        #expect(ReminderScheduler.canSchedule(.authorized))
        #expect(ReminderScheduler.canSchedule(.provisional))
        #expect(!ReminderScheduler.canSchedule(.denied))
        #expect(!ReminderScheduler.canSchedule(.notDetermined))
    }

    @Test func permissionIsAskedOnceThereIsAHabitToRemindAbout() throws {
        let store = try makeStore()
        let logged = try store.createHabit(name: "Water", reminderLevel: .logOnly)
        #expect(!ReminderScheduler.shouldAskPermission(.notDetermined, habits: []))
        #expect(!ReminderScheduler.shouldAskPermission(.notDetermined, habits: [logged]))

        let gentle = try store.createHabit(name: "Fiber", reminderMinutes: 7 * 60, reminderLevel: .gentle)
        #expect(ReminderScheduler.shouldAskPermission(.notDetermined, habits: [logged, gentle]))
        #expect(!ReminderScheduler.shouldAskPermission(.denied, habits: [gentle]))
        #expect(!ReminderScheduler.shouldAskPermission(.authorized, habits: [gentle]))

        try store.deleteHabit(gentle)
        #expect(!ReminderScheduler.shouldAskPermission(.notDetermined, habits: [logged, gentle]))
    }

    // MARK: From the store

    @Test func theRequestsCoverSevenDaysWithEachDaysType() throws {
        let store = try makeStore()
        let shower = try store.createAnchor(name: "Before shower", sortOrder: 0)
        let fiber = try store.createHabit(name: "Fiber", anchor: shower, reminderMinutes: 7 * 60, reminderLevel: .gentle, now: date(1))
        // Friday Dec 11 is taken off, and Sunday Dec 13 is worked.
        try store.setDayType(.free, for: "2026-12-11")
        try store.setDayType(.routine, for: "2026-12-13")
        // Done today, so today has nothing left.
        try store.recordCompletion(of: fiber, slot: .primary, at: date(10, 6))

        let requests = try ReminderScheduler.requests(store: store, now: date(10, 6, 30), workDays: workDays)
        let free = ["2026-12-11", "2026-12-12"].flatMap { ["free.\($0).freeDayNudge", "free.\($0).freeDaySweep"] }
        let routine = ["2026-12-13", "2026-12-14", "2026-12-15", "2026-12-16"].map { "\(fiber.id.uuidString).\($0).nudge" }
        #expect(Set(requests.map(\.identifier)) == Set(free + routine))
        #expect(requests.count == 8)

        let nudge = try #require(requests.first { $0.identifier == "\(fiber.id.uuidString).2026-12-13.nudge" })
        #expect(nudge.title == "Fiber")
        #expect(nudge.body == "Time for it · Before shower")
        #expect(nudge.fireAt == DateComponents(year: 2026, month: 12, day: 13, hour: 7, minute: 0))

        let sweep = try #require(requests.first { $0.identifier == "free.2026-12-12.freeDaySweep" })
        #expect(sweep.title == "Free day")
        #expect(sweep.fireAt == DateComponents(year: 2026, month: 12, day: 12, hour: 20, minute: 0))
    }

    @Test func anUndoneCheckOffBringsTodaysReminderBack() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", reminderMinutes: 9 * 60, now: date(1))
        let completion = try store.recordCompletion(of: fiber, slot: .primary, at: date(10, 6))
        let todayID = "\(fiber.id.uuidString).2026-12-10.nudge"

        #expect(!(try ReminderScheduler.requests(store: store, now: date(10, 7), workDays: workDays)).map(\.identifier).contains(todayID))
        try store.undo(completion)
        #expect(try ReminderScheduler.requests(store: store, now: date(10, 7), workDays: workDays).map(\.identifier).contains(todayID))
    }

    @Test func aDeletedHabitHasNoRequests() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", reminderMinutes: 9 * 60, now: date(1))
        try store.deleteHabit(fiber)
        // Every day is a work day, so there are no free-day reminders either.
        #expect(try ReminderScheduler.requests(store: store, now: date(10, 7), workDays: Set(1...7)).isEmpty)
    }
}
