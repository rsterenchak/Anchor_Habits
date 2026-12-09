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

    func request(_ id: String, title: String = "Fiber", subtitle: String = "", body: String = "Time for it", hour: Int = 7) -> ReminderRequest {
        ReminderRequest(
            identifier: id,
            title: title,
            subtitle: subtitle,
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

    @Test func aHabitWithNoReasonHasNoSubtitle() {
        let kinds: [PlannedReminder.Kind] = [.nudge, .followUp, .lastCall, .secondChance]
        for kind in kinds {
            #expect(ReminderText.content(for: kind, habitName: "Fiber", anchorName: "With coffee").subtitle == "")
            #expect(ReminderText.content(for: kind, habitName: "Fiber", anchorName: "With coffee", reason: nil).subtitle == "")
        }
    }

    @Test func aReasonBecomesTheBodyAndTheKindMovesToTheSubtitle() {
        let reason = "So my shoulder stays fixed"
        let nudge = ReminderText.content(for: .nudge, habitName: "Rotations", anchorName: "Before shower", reason: reason)
        #expect(nudge.title == "Rotations")
        #expect(nudge.subtitle == "Before shower")
        #expect(nudge.body == reason)

        let followUp = ReminderText.content(for: .followUp, habitName: "Rotations", anchorName: "With coffee", reason: reason)
        #expect(followUp.title == "Rotations")
        #expect(followUp.subtitle == "Still open · With coffee")
        #expect(followUp.body == reason)

        let lastCall = ReminderText.content(for: .lastCall, habitName: "Rotations", anchorName: "With coffee", reason: reason)
        #expect(lastCall.subtitle == "Last call · With coffee")
        #expect(lastCall.body == reason)

        let secondChance = ReminderText.content(for: .secondChance, habitName: "Rotations", anchorName: "After dinner", reason: reason)
        #expect(secondChance.subtitle == "Second chance · After dinner")
        #expect(secondChance.body == reason)
    }

    @Test func aReasonWithNoAnchorLeavesTheNudgeWithoutASubtitle() {
        let reason = "So my shoulder stays fixed"
        let kinds: [PlannedReminder.Kind] = [.nudge, .followUp, .lastCall, .secondChance]
        let texts = kinds.map { ReminderText.content(for: $0, habitName: "Rotations", anchorName: nil, reason: reason) }
        #expect(texts.map(\.subtitle) == ["", "Still open", "Last call", "Second chance"])
        #expect(texts.allSatisfy { $0.body == reason && $0.title == "Rotations" })
    }

    @Test func freeDayRemindersIgnoreAReason() {
        for kind in [PlannedReminder.Kind.freeDayNudge, .freeDaySweep] {
            let plain = ReminderText.content(for: kind, habitName: nil, anchorName: nil)
            let withReason = ReminderText.content(for: kind, habitName: nil, anchorName: nil, reason: "So my shoulder stays fixed")
            #expect(withReason == plain)
            #expect(withReason.subtitle == "")
        }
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

    @Test func aPendingRequestWithANewSubtitleIsAddedAgainNotRemoved() {
        let changes = ReminderScheduler.changes(
            planned: [request("a", subtitle: "Before shower", body: "So I can lift my kid")],
            pending: [request("a", subtitle: "Before shower", body: "So my shoulder stays fixed"), request("b", subtitle: "Still open")]
        )
        #expect(changes.remove == ["b"])
        #expect(changes.add == [request("a", subtitle: "Before shower", body: "So I can lift my kid")])

        let subtitleOnly = ReminderScheduler.changes(
            planned: [request("a", subtitle: "With coffee")],
            pending: [request("a", subtitle: "Before shower")]
        )
        #expect(subtitleOnly.remove.isEmpty)
        #expect(subtitleOnly.add == [request("a", subtitle: "With coffee")])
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

    @Test func editingAReasonReplacesTheHabitsPendingRequests() throws {
        let store = try makeStore()
        let shower = try store.createAnchor(name: "Before shower", sortOrder: 0)
        let habit = try store.createHabit(
            name: "Rotations", why: "So my shoulder stays fixed", anchor: shower,
            reminderMinutes: 7 * 60, now: date(1)
        )
        let nudgeID = "\(habit.id.uuidString).2026-12-14.nudge"

        let before = try ReminderScheduler.requests(store: store, now: date(10, 6), workDays: workDays)
        let nudge = try #require(before.first { $0.identifier == nudgeID })
        #expect(nudge.title == "Rotations")
        #expect(nudge.subtitle == "Before shower")
        #expect(nudge.body == "So my shoulder stays fixed")
        #expect(ReminderScheduler.changes(planned: before, pending: before).add.isEmpty)

        try store.updateHabit(
            habit, name: "Rotations", why: nil, schedule: .daily, skipOnFreeDays: false,
            anchor: shower, reminderMinutes: 7 * 60, secondChanceAnchor: nil,
            secondChanceMinutes: nil, windowEndMinutes: nil, reminderLevel: .gentle
        )
        let after = try ReminderScheduler.requests(store: store, now: date(10, 6), workDays: workDays)
        let cleared = try #require(after.first { $0.identifier == nudgeID })
        #expect(cleared.subtitle == "")
        #expect(cleared.body == "Time for it · Before shower")

        let changes = ReminderScheduler.changes(planned: after, pending: before)
        #expect(changes.remove.isEmpty)
        #expect(Set(changes.add.map(\.identifier)) == Set(before.filter { $0.identifier.hasPrefix(habit.id.uuidString) }.map(\.identifier)))
        #expect(changes.add.contains(cleared))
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
