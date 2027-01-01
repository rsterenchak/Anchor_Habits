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

    @Test func aReasonBecomesTheBodyAfterTheNudgeAndTheKindMovesToTheSubtitle() {
        let reason = "So my shoulder stays fixed"
        let nudge = ReminderText.content(for: .nudge, habitName: "Rotations", anchorName: "Before shower", reason: reason)
        #expect(nudge.title == "Rotations")
        #expect(nudge.subtitle == "")
        #expect(nudge.body == "Time for it · Before shower")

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

        let snooze = ReminderText.content(for: .snooze, habitName: "Rotations", anchorName: "Before shower", reason: reason)
        #expect(snooze.subtitle == "Snoozed · Before shower")
        #expect(snooze.body == reason)
    }

    @Test func aReasonWithNoAnchorLeavesTheNudgeWithoutASubtitle() {
        let reason = "So my shoulder stays fixed"
        let kinds: [PlannedReminder.Kind] = [.nudge, .followUp, .lastCall, .secondChance, .snooze]
        let texts = kinds.map { ReminderText.content(for: $0, habitName: "Rotations", anchorName: nil, reason: reason) }
        #expect(texts.map(\.subtitle) == ["", "Still open", "Last call", "Second chance", "Snoozed"])
        #expect(texts.map(\.body) == ["Time for it", reason, reason, reason, reason])
        #expect(texts.allSatisfy { $0.title == "Rotations" })
    }

    @Test func theNudgeLooksTheSameWithOrWithoutAReason() {
        let plain = ReminderText.content(for: .nudge, habitName: "Rotations", anchorName: "Before shower")
        let reasoned = ReminderText.content(for: .nudge, habitName: "Rotations", anchorName: "Before shower", reason: "So my shoulder stays fixed")
        #expect(reasoned == plain)
        #expect(reasoned == ("Rotations", "", "Time for it · Before shower"))
    }

    // MARK: Stake line

    @Test func aLastCallNamesAStreakOfTwoOrMore() {
        let reason = "So my shoulder stays fixed"

        let one = ReminderText.content(for: .lastCall, habitName: "Rotations", anchorName: "Before shower", streak: 1)
        #expect(one == ("Rotations", "", "Last call · Before shower"))
        let oneReasoned = ReminderText.content(for: .lastCall, habitName: "Rotations", anchorName: "Before shower", reason: reason, streak: 1)
        #expect(oneReasoned == ("Rotations", "Last call · Before shower", reason))

        let two = ReminderText.content(for: .lastCall, habitName: "Rotations", anchorName: "Before shower", streak: 2)
        #expect(two == ("Rotations", "Last call · Before shower", "2 days in a row."))
        let twoReasoned = ReminderText.content(for: .lastCall, habitName: "Rotations", anchorName: "Before shower", reason: reason, streak: 2)
        #expect(twoReasoned == ("Rotations", "Last call · Before shower", "\(reason)\n2 days in a row."))

        let long = ReminderText.content(for: .lastCall, habitName: "Rotations", anchorName: "Before shower", streak: 143)
        #expect(long == ("Rotations", "Last call · Before shower", "143 days in a row."))
        let longReasoned = ReminderText.content(for: .lastCall, habitName: "Rotations", anchorName: nil, reason: reason, streak: 143)
        #expect(longReasoned == ("Rotations", "Last call", "\(reason)\n143 days in a row."))
    }

    @Test func onlyALastCallNamesTheStreak() {
        for kind in [PlannedReminder.Kind.nudge, .followUp, .secondChance, .snooze] {
            let text = ReminderText.content(for: kind, habitName: "Rotations", anchorName: "Before shower", streak: 143)
            #expect(text == ReminderText.content(for: kind, habitName: "Rotations", anchorName: "Before shower"))
        }
    }

    /// A persistent daily habit with a 7:00 AM reminder, checked off on
    /// each of `doneDays` in December 2026.
    func persistentHabit(
        in store: AnchorStore,
        schedule: HabitSchedule = .daily,
        doneDays: [Int],
        why: String? = nil,
        created: Date? = nil
    ) throws -> Habit {
        let shower = try store.createAnchor(name: "Before shower", sortOrder: 0)
        let habit = try store.createHabit(
            name: "Rotations", why: why, schedule: schedule, anchor: shower,
            reminderMinutes: 7 * 60, reminderLevel: .persistent, now: created ?? date(1)
        )
        for day in doneDays {
            try store.recordCompletion(of: habit, slot: .primary, at: date(day, 8))
        }
        return habit
    }

    func lastCall(_ habit: Habit, on day: String, in requests: [ReminderRequest]) throws -> ReminderRequest {
        try #require(requests.first { $0.identifier == "\(habit.id.uuidString).\(day).lastCall" })
    }

    @Test func todaysLastCallNamesTheStreakGoingIntoToday() throws {
        let store = try makeStore()
        let habit = try persistentHabit(in: store, doneDays: [7, 8, 9], why: "So my shoulder stays fixed")
        let requests = try ReminderScheduler.requests(store: store, now: date(10, 6), workDays: Set(1...7))

        let today = try lastCall(habit, on: "2026-12-10", in: requests)
        #expect(today.subtitle == "Last call · Before shower")
        #expect(today.body == "So my shoulder stays fixed\n3 days in a row.")

        let nudge = try #require(requests.first { $0.identifier == "\(habit.id.uuidString).2026-12-10.nudge" })
        #expect(nudge.subtitle == "")
        #expect(nudge.body == "Time for it · Before shower")
    }

    @Test func aStreakOfOneGetsNoStakeLine() throws {
        let store = try makeStore()
        let habit = try persistentHabit(in: store, doneDays: [9])
        let requests = try ReminderScheduler.requests(store: store, now: date(10, 6), workDays: Set(1...7))
        let today = try lastCall(habit, on: "2026-12-10", in: requests)
        #expect(today.subtitle == "")
        #expect(today.body == "Last call · Before shower")
    }

    @Test func tomorrowsLastCallNamesTheStreakOnlyOnceTodayIsDone() throws {
        let store = try makeStore()
        let habit = try persistentHabit(in: store, doneDays: [7, 8, 9])

        let open = try ReminderScheduler.requests(store: store, now: date(10, 6), workDays: Set(1...7))
        let tomorrowOpen = try lastCall(habit, on: "2026-12-11", in: open)
        #expect(tomorrowOpen.subtitle == "")
        #expect(tomorrowOpen.body == "Last call · Before shower")

        try store.recordCompletion(of: habit, slot: .primary, at: date(10, 6, 30))
        let done = try ReminderScheduler.requests(store: store, now: date(10, 7), workDays: Set(1...7))
        let tomorrowDone = try lastCall(habit, on: "2026-12-11", in: done)
        #expect(tomorrowDone.subtitle == "Last call · Before shower")
        #expect(tomorrowDone.body == "4 days in a row.")
    }

    @Test func aLastCallBeyondTomorrowGetsNoStakeLine() throws {
        let store = try makeStore()
        let habit = try persistentHabit(in: store, doneDays: [7, 8, 9, 10])
        let requests = try ReminderScheduler.requests(store: store, now: date(10, 12), workDays: Set(1...7))
        #expect(try lastCall(habit, on: "2026-12-11", in: requests).body == "4 days in a row.")
        for day in 12...16 {
            let later = try lastCall(habit, on: "2026-12-\(day)", in: requests)
            #expect(later.subtitle == "")
            #expect(later.body == "Last call · Before shower")
        }
    }

    @Test func aTimesPerWeekHabitsLastCallGetsNoStakeLine() throws {
        let store = try makeStore()
        let created = calendar.date(from: DateComponents(year: 2026, month: 11, day: 20))!
        let habit = try persistentHabit(in: store, schedule: .timesPerWeek(2), doneDays: [], created: created)
        for day in [23, 24, 30] {
            let at = calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: 8))!
            try store.recordCompletion(of: habit, slot: .primary, at: at)
        }
        try store.recordCompletion(of: habit, slot: .primary, at: date(1, 8))
        #expect(try store.habitStats(at: date(10, 6), workDays: Set(1...7)).streak(for: habit) >= 2)

        let requests = try ReminderScheduler.requests(store: store, now: date(10, 6), workDays: Set(1...7))
        let today = try lastCall(habit, on: "2026-12-10", in: requests)
        #expect(today.subtitle == "")
        #expect(today.body == "Last call · Before shower")
    }

    @Test func checkingTodayOffReplacesTomorrowsPendingLastCall() throws {
        let store = try makeStore()
        let habit = try persistentHabit(in: store, doneDays: [8, 9])
        let tomorrowID = "\(habit.id.uuidString).2026-12-11.lastCall"

        let before = try ReminderScheduler.requests(store: store, now: date(10, 6), workDays: Set(1...7))
        #expect(try lastCall(habit, on: "2026-12-11", in: before).body == "Last call · Before shower")

        _ = try store.checkOff(habitID: habit.id, at: date(10, 6, 30), workDays: Set(1...7))
        let after = try ReminderScheduler.requests(store: store, now: date(10, 6, 30), workDays: Set(1...7))
        let tomorrow = try lastCall(habit, on: "2026-12-11", in: after)
        #expect(tomorrow.body == "3 days in a row.")

        let changes = ReminderScheduler.changes(planned: after, pending: before)
        #expect(changes.add.contains(tomorrow))
        #expect(!changes.remove.contains(tomorrowID))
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

    // MARK: Time Sensitive

    @Test func onlyTheEscalationsAreTimeSensitive() {
        let expected: [PlannedReminder.Kind: Bool] = [
            .nudge: false,
            .followUp: true,
            .lastCall: true,
            .secondChance: false,
            .snooze: true,
            .freeDayNudge: false,
            .freeDaySweep: true,
            .pauseEnding: false,
        ]
        for kind in PlannedReminder.Kind.allCases {
            #expect(kind.isTimeSensitive == expected[kind], "\(kind)")
        }
    }

    /// The Time Sensitive mark of each request for `owner` on a day, by the
    /// kind at the end of its identifier.
    func timeSensitivity(_ owner: String, on day: String, in requests: [ReminderRequest]) -> [String: Bool] {
        let prefix = "\(owner).\(day)."
        return Dictionary(uniqueKeysWithValues: requests
            .filter { $0.identifier.hasPrefix(prefix) }
            .map { (String($0.identifier.dropFirst(prefix.count)), $0.isTimeSensitive) })
    }

    @Test func aPersistentHabitsFollowUpAndLastCallAreTimeSensitive() throws {
        let store = try makeStore()
        let habit = try persistentHabit(in: store, doneDays: [])
        let requests = try ReminderScheduler.requests(store: store, now: date(10, 6), workDays: workDays)
        #expect(timeSensitivity(habit.id.uuidString, on: "2026-12-10", in: requests)
            == ["nudge": false, "followUp": true, "lastCall": true])
    }

    @Test func aGentleHabitsNudgeIsNotTimeSensitive() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", reminderMinutes: 7 * 60, reminderLevel: .gentle, now: date(1))
        let requests = try ReminderScheduler.requests(store: store, now: date(10, 6), workDays: workDays)
        #expect(timeSensitivity(fiber.id.uuidString, on: "2026-12-10", in: requests) == ["nudge": false])
    }

    @Test func onlyTheFreeDaysLastCheckIsTimeSensitive() throws {
        let store = try makeStore()
        _ = try store.createHabit(name: "Fiber", now: date(1))
        let requests = try ReminderScheduler.requests(store: store, now: date(10, 6), workDays: workDays)
        #expect(timeSensitivity("free", on: "2026-12-12", in: requests)
            == ["freeDayNudge": false, "freeDaySweep": true])
    }

    @Test func aSnoozeIsTimeSensitiveWhateverWasSnoozed() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", reminderMinutes: 7 * 60, now: date(1))
        for kind in [PlannedReminder.Kind.nudge, .secondChance, .followUp, nil] {
            let snooze = ReminderActions.snoozeRequest(habit: fiber, day: "2026-12-10", snoozedKind: kind, at: date(10, 7, 30), calendar: calendar)
            #expect(snooze.isTimeSensitive)
            #expect(snooze.kind == kind)
        }
    }

    @Test func theInterruptionLevelFollowsTheRequestAndIsReadBack() throws {
        let store = try makeStore()
        _ = try persistentHabit(in: store, doneDays: [])
        let planned = try ReminderScheduler.requests(store: store, now: date(10, 6), workDays: workDays)
        #expect(Set(planned.map(\.isTimeSensitive)) == [true, false])
        for request in planned {
            #expect(request.notificationRequest.content.interruptionLevel == (request.isTimeSensitive ? .timeSensitive : .active))
        }

        let pending = planned.map { ReminderRequest($0.notificationRequest) }
        #expect(pending == planned)
        #expect(ReminderScheduler.changes(planned: planned, pending: pending) == ReminderChanges(remove: [], add: []))
    }

    @Test func aPendingRequestAtTheOldLevelIsReplacedOnce() throws {
        let store = try makeStore()
        _ = try persistentHabit(in: store, doneDays: [])
        let planned = try ReminderScheduler.requests(store: store, now: date(10, 6), workDays: workDays)

        // What an earlier build left pending: the same requests, with the
        // interruption level never set.
        let old = try planned.map { request in
            let scheduled = request.notificationRequest
            let content = try #require(scheduled.content.mutableCopy() as? UNMutableNotificationContent)
            content.interruptionLevel = UNMutableNotificationContent().interruptionLevel
            return ReminderRequest(UNNotificationRequest(identifier: scheduled.identifier, content: content, trigger: scheduled.trigger))
        }
        let changes = ReminderScheduler.changes(planned: planned, pending: old)
        #expect(changes.remove.isEmpty)
        #expect(changes.add == planned.filter(\.isTimeSensitive))

        let replaced = old.filter { !$0.identifier.hasSuffix(".followUp") && !$0.identifier.hasSuffix(".lastCall") && !$0.identifier.hasSuffix(".freeDaySweep") }
            + changes.add.map { ReminderRequest($0.notificationRequest) }
        #expect(ReminderScheduler.changes(planned: planned, pending: replaced) == ReminderChanges(remove: [], add: []))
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

    @Test func aRefreshThatMayNotAskNeverAsksForPermission() throws {
        let store = try makeStore()
        let gentle = try store.createHabit(name: "Fiber", reminderMinutes: 7 * 60, reminderLevel: .gentle)
        #expect(ReminderScheduler.shouldAskPermission(.notDetermined, habits: [gentle], mayAsk: true))
        #expect(!ReminderScheduler.shouldAskPermission(.notDetermined, habits: [gentle], mayAsk: false))
        #expect(!ReminderScheduler.shouldAskPermission(.denied, habits: [gentle], mayAsk: false))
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
        #expect(sweep.fireAt == DateComponents(year: 2026, month: 12, day: 12, hour: 17, minute: 0))
    }

    @Test func editingAReasonReplacesTheHabitsPendingRequests() throws {
        let store = try makeStore()
        let shower = try store.createAnchor(name: "Before shower", sortOrder: 0)
        let habit = try store.createHabit(
            name: "Rotations", why: "So my shoulder stays fixed", anchor: shower,
            reminderMinutes: 7 * 60, reminderLevel: .persistent, now: date(1)
        )
        let followUpID = "\(habit.id.uuidString).2026-12-14.followUp"

        let before = try ReminderScheduler.requests(store: store, now: date(10, 6), workDays: workDays)
        let followUp = try #require(before.first { $0.identifier == followUpID })
        #expect(followUp.title == "Rotations")
        #expect(followUp.subtitle == "Still open · Before shower")
        #expect(followUp.body == "So my shoulder stays fixed")
        #expect(ReminderScheduler.changes(planned: before, pending: before).add.isEmpty)

        try store.updateHabit(
            habit, name: "Rotations", why: nil, schedule: .daily, skipOnFreeDays: false,
            anchor: shower, reminderMinutes: 7 * 60, secondChanceAnchor: nil,
            secondChanceMinutes: nil, windowEndMinutes: nil, reminderLevel: .persistent
        )
        let after = try ReminderScheduler.requests(store: store, now: date(10, 6), workDays: workDays)
        let cleared = try #require(after.first { $0.identifier == followUpID })
        #expect(cleared.subtitle == "")
        #expect(cleared.body == "Still open · Before shower")

        // The nudge never showed the reason, so only the later ones change.
        let changes = ReminderScheduler.changes(planned: after, pending: before)
        #expect(changes.remove.isEmpty)
        #expect(Set(changes.add.map(\.identifier)) == Set(before.filter {
            $0.identifier.hasPrefix(habit.id.uuidString) && !$0.identifier.hasSuffix(".nudge")
        }.map(\.identifier)))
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

    // MARK: Buttons

    @Test func aHabitsRequestsCarryTheButtonsAndTheHabitAndDay() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", reminderMinutes: 7 * 60, now: date(1))
        let requests = try ReminderScheduler.requests(store: store, now: date(10, 6), workDays: workDays)

        let nudge = try #require(requests.first { $0.identifier == "\(fiber.id.uuidString).2026-12-10.nudge" })
        #expect(nudge.categoryIdentifier == ReminderActions.categoryIdentifier)
        #expect(nudge.habitID == fiber.id)
        #expect(nudge.day == "2026-12-10")
        #expect(nudge.userInfo == ["habitID": fiber.id.uuidString, "day": "2026-12-10", "kind": "nudge"])

        let sweep = try #require(requests.first { $0.identifier == "free.2026-12-12.freeDaySweep" })
        #expect(sweep.categoryIdentifier == "")
        #expect(sweep.habitID == nil)
        #expect(sweep.userInfo.isEmpty)
    }

    @Test func aRequestReadBackFromItsUserInfoMatchesTheOneScheduled() {
        let id = UUID()
        let scheduled = ReminderRequest(
            identifier: "\(id.uuidString).2026-12-10.nudge", title: "Fiber", body: "Time for it",
            fireAt: DateComponents(year: 2026, month: 12, day: 10, hour: 7, minute: 0),
            categoryIdentifier: ReminderActions.categoryIdentifier, habitID: id, day: "2026-12-10", kind: .nudge
        )
        let readBack = ReminderRequest(
            identifier: scheduled.identifier, title: "Fiber", subtitle: "", body: "Time for it",
            fireAt: scheduled.fireAt, categoryIdentifier: scheduled.categoryIdentifier,
            userInfo: scheduled.userInfo as [AnyHashable: Any]
        )
        #expect(readBack == scheduled)
    }

    @Test func aPendingReminderWithoutButtonsIsReplaced() {
        let id = UUID()
        let withButtons = ReminderRequest(
            identifier: "a", title: "Fiber", body: "Time for it",
            fireAt: DateComponents(year: 2026, month: 12, day: 10, hour: 7, minute: 0),
            categoryIdentifier: ReminderActions.categoryIdentifier, habitID: id, day: "2026-12-10", kind: .nudge
        )
        let changes = ReminderScheduler.changes(planned: [withButtons], pending: [request("a")])
        #expect(changes.remove.isEmpty)
        #expect(changes.add == [withButtons])
    }

    @Test func theButtonsDoNotOpenTheApp() throws {
        let category = try #require(ReminderActions.categories.first { $0.identifier == ReminderActions.categoryIdentifier })
        #expect(category.actions.map(\.title) == ["Done", "Snooze"])
        #expect(category.actions.allSatisfy { !$0.options.contains(.foreground) })
    }

    @Test func tappingAReminderOpensToday() {
        let response = ReminderActions.response(
            actionIdentifier: UNNotificationDefaultActionIdentifier, userInfo: [:], now: date(10, 7), calendar: calendar
        )
        #expect(response == .openToday)
        #expect(ReminderActions.response(
            actionIdentifier: UNNotificationDismissActionIdentifier, userInfo: [:], now: date(10, 7), calendar: calendar
        ) == .ignore)
    }

    @Test func doneChecksOffOnlyOnTheReminderDay() {
        let id = UUID()
        let today = ReminderActions.response(
            actionIdentifier: ReminderActions.doneIdentifier,
            userInfo: ["habitID": id.uuidString, "day": "2026-12-10", "kind": "nudge"],
            now: date(10, 7, 5), calendar: calendar
        )
        #expect(today == .done(habitID: id, day: "2026-12-10", checkOff: true))

        let earlier = ReminderActions.response(
            actionIdentifier: ReminderActions.doneIdentifier,
            userInfo: ["habitID": id.uuidString, "day": "2026-12-09", "kind": "nudge"],
            now: date(10, 7, 5), calendar: calendar
        )
        #expect(earlier == .done(habitID: id, day: "2026-12-09", checkOff: false))
    }

    @Test func aButtonWithoutAHabitAndDayDoesNothing() {
        for action in [ReminderActions.doneIdentifier, ReminderActions.snoozeIdentifier] {
            #expect(ReminderActions.response(actionIdentifier: action, userInfo: [:], now: date(10, 7), calendar: calendar) == .ignore)
            #expect(ReminderActions.response(
                actionIdentifier: action, userInfo: ["habitID": UUID().uuidString], now: date(10, 7), calendar: calendar
            ) == .ignore)
        }
    }

    @Test func snoozeRemindsThirtyOrElseTenMinutesLaterOnTheSameDayOnly() {
        let id = UUID()
        let info = ["habitID": id.uuidString, "day": "2026-12-10", "kind": "secondChance"]
        let snooze = ReminderActions.response(
            actionIdentifier: ReminderActions.snoozeIdentifier, userInfo: info, now: date(10, 19, 10), calendar: calendar
        )
        #expect(snooze == .snooze(habitID: id, day: "2026-12-10", kind: .secondChance, at: date(10, 19, 40)))

        #expect(ReminderActions.snoozeTime(day: "2026-12-10", now: date(10, 23, 29), calendar: calendar) == date(10, 23, 59))
        #expect(ReminderActions.snoozeTime(day: "2026-12-10", now: date(10, 23, 30), calendar: calendar) == date(10, 23, 40))
        let late = ReminderActions.response(
            actionIdentifier: ReminderActions.snoozeIdentifier, userInfo: info, now: date(10, 23, 45), calendar: calendar
        )
        #expect(late == .snooze(habitID: id, day: "2026-12-10", kind: .secondChance, at: date(10, 23, 55)))
        #expect(ReminderActions.snoozeTime(day: "2026-12-10", now: date(10, 23, 51), calendar: calendar) == nil)
        // An old reminder snoozed the next morning schedules nothing either.
        #expect(ReminderActions.snoozeTime(day: "2026-12-09", now: date(10, 8), calendar: calendar) == nil)
    }

    @Test func aSnoozeIsWordedLikeTheOthersWithItsButtons() throws {
        let store = try makeStore()
        let shower = try store.createAnchor(name: "Before shower", sortOrder: 0)
        let dinner = try store.createAnchor(name: "After dinner", sortOrder: 1)
        let fiber = try store.createHabit(
            name: "Fiber", anchor: shower, reminderMinutes: 7 * 60,
            secondChanceAnchor: dinner, secondChanceMinutes: 19 * 60
        )
        let snooze = ReminderActions.snoozeRequest(habit: fiber, day: "2026-12-10", snoozedKind: .nudge, at: date(10, 7, 30), calendar: calendar)
        #expect(snooze.identifier == "\(fiber.id.uuidString).2026-12-10.snooze")
        #expect(snooze.title == "Fiber")
        #expect(snooze.subtitle == "")
        #expect(snooze.body == "Snoozed · Before shower")
        #expect(snooze.categoryIdentifier == ReminderActions.categoryIdentifier)
        #expect(snooze.habitID == fiber.id)
        #expect(snooze.day == "2026-12-10")
        #expect(snooze.fireAt == DateComponents(year: 2026, month: 12, day: 10, hour: 7, minute: 30))

        let secondChance = ReminderActions.snoozeRequest(habit: fiber, day: "2026-12-10", snoozedKind: .secondChance, at: date(10, 19, 30), calendar: calendar)
        #expect(secondChance.body == "Snoozed · After dinner")

        let rotations = try store.createHabit(name: "Rotations", why: "So my shoulder stays fixed", anchor: shower, reminderMinutes: 7 * 60)
        let reasoned = ReminderActions.snoozeRequest(habit: rotations, day: "2026-12-10", snoozedKind: .nudge, at: date(10, 7, 30), calendar: calendar)
        #expect(reasoned.subtitle == "Snoozed · Before shower")
        #expect(reasoned.body == "So my shoulder stays fixed")
    }

    @Test func aPendingSnoozeIsKeptWhileItsHabitIsOpenThatDay() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", reminderMinutes: 7 * 60, now: date(1))
        let snooze = ReminderActions.snoozeRequest(habit: fiber, day: "2026-12-10", snoozedKind: .nudge, at: date(10, 7, 30), calendar: calendar)
        func keeps() throws -> Bool {
            ReminderActions.keepsSnooze(
                snooze, habits: try store.habits(), completions: try store.liveCompletions(), pauses: [],
                dayType: try store.dayTypeLookup(workDays: workDays), calendar: calendar
            )
        }
        #expect(try keeps())

        let planned = try ReminderScheduler.requests(store: store, now: date(10, 7, 5), workDays: workDays)
        let kept = ReminderScheduler.changes(planned: planned, pending: planned + [snooze]) { _ in try! keeps() }
        #expect(!kept.remove.contains(snooze.identifier))
        #expect(!kept.add.contains(snooze))

        let completion = try store.recordCompletion(of: fiber, slot: .primary, at: date(10, 7, 10))
        #expect(!(try keeps()))
        let removed = ReminderScheduler.changes(planned: planned, pending: planned + [snooze]) { _ in try! keeps() }
        #expect(removed.remove.contains(snooze.identifier))

        try store.undo(completion)
        #expect(try keeps())
        try store.deleteHabit(fiber)
        #expect(!(try keeps()))
    }

    @Test func aSnoozeForAHabitNotDueThatDayIsRemoved() throws {
        let store = try makeStore()
        // Due on Mondays only; Dec 10 is a Thursday.
        let stretch = try store.createHabit(name: "Stretch", schedule: .weekdays([2]), reminderMinutes: 7 * 60, now: date(1))
        let snooze = ReminderActions.snoozeRequest(habit: stretch, day: "2026-12-10", snoozedKind: .nudge, at: date(10, 7, 30), calendar: calendar)
        #expect(!ReminderActions.keepsSnooze(
            snooze, habits: try store.habits(), completions: try store.liveCompletions(), pauses: [],
            dayType: try store.dayTypeLookup(workDays: workDays), calendar: calendar
        ))
    }

    @Test func skippingAHabitDropsItsRemindersAndItsSnooze() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", reminderMinutes: 9 * 60, now: date(1, 1))
        let vitamins = try store.createHabit(name: "Vitamins", reminderMinutes: 10 * 60, now: date(1, 2))
        let snooze = ReminderActions.snoozeRequest(habit: fiber, day: "2026-12-10", snoozedKind: .nudge, at: date(10, 9, 30), calendar: calendar)
        func keeps() throws -> Bool {
            ReminderActions.keepsSnooze(
                snooze, habits: try store.habits(), completions: try store.liveCompletions(), pauses: [],
                skips: try store.liveSkips(), dayType: try store.dayTypeLookup(workDays: workDays), calendar: calendar
            )
        }
        func remindedToday() throws -> [UUID?] {
            try ReminderScheduler.requests(store: store, now: date(10, 8), workDays: workDays)
                .filter { $0.day == "2026-12-10" }
                .map(\.habitID)
        }
        #expect(try keeps())
        #expect(try remindedToday() == [fiber.id, vitamins.id])

        let skip = try #require(try store.skip(habitID: fiber.id, at: date(10, 8)))
        #expect(!(try keeps()))
        #expect(try remindedToday() == [vitamins.id])

        // A free day ignores the skip.
        try store.setDayType(.free, for: "2026-12-10")
        #expect(try keeps())
        try store.setDayType(.routine, for: "2026-12-10")
        #expect(!(try keeps()))

        try store.unskip(skip)
        #expect(try keeps())
        #expect(try remindedToday() == [fiber.id, vitamins.id])
    }

    @Test func aSkipOnAnotherDayKeepsTheSnooze() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", reminderMinutes: 7 * 60, now: date(1))
        try store.skip(habitID: fiber.id, at: date(9, 8))
        let snooze = ReminderActions.snoozeRequest(habit: fiber, day: "2026-12-10", snoozedKind: .nudge, at: date(10, 7, 30), calendar: calendar)
        #expect(ReminderActions.keepsSnooze(
            snooze, habits: try store.habits(), completions: [], pauses: [], skips: try store.liveSkips(),
            dayType: try store.dayTypeLookup(workDays: workDays), calendar: calendar
        ))
    }

    @Test func onlyASnoozeIsKeptOutsideThePlan() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", reminderMinutes: 7 * 60, now: date(1))
        let nudge = ReminderRequest(
            identifier: "\(fiber.id.uuidString).2026-12-10.nudge", title: "Fiber", body: "Time for it",
            fireAt: DateComponents(year: 2026, month: 12, day: 10, hour: 7, minute: 0),
            categoryIdentifier: ReminderActions.categoryIdentifier, habitID: fiber.id, day: "2026-12-10", kind: .nudge
        )
        #expect(!ReminderActions.keepsSnooze(
            nudge, habits: try store.habits(), completions: [], pauses: [],
            dayType: try store.dayTypeLookup(workDays: workDays), calendar: calendar
        ))
    }

    @Test func doneClearsOnlyThatHabitsDeliveredRemindersForTheDay() {
        let id = UUID()
        let other = UUID()
        let delivered = [
            "\(id.uuidString).2026-12-10.nudge",
            "\(id.uuidString).2026-12-10.snooze",
            "\(id.uuidString).2026-12-09.nudge",
            "\(other.uuidString).2026-12-10.nudge",
            "free.2026-12-10.freeDayNudge",
        ]
        #expect(ReminderActions.deliveredToClear(delivered, habitID: id, day: "2026-12-10") == [
            "\(id.uuidString).2026-12-10.nudge",
            "\(id.uuidString).2026-12-10.snooze",
        ])
    }

    // MARK: Pause ending

    /// The `DayKey` of a day of December 2026.
    func key(_ day: Int) -> String {
        DayKey.string(for: date(day), calendar: calendar)
    }

    @Test func aPauseEndingSaysHowManyHabitsComeBack() {
        let all = ReminderText.pauseEnding(habitCount: 5, coversAllHabits: true)
        #expect(all.title == "Habits resume tomorrow")
        #expect(all.subtitle == "")
        #expect(all.body == "All 5 habits come back tomorrow.")
        #expect(ReminderText.pauseEnding(habitCount: 2, coversAllHabits: false).body == "2 habits come back tomorrow.")
        #expect(ReminderText.pauseEnding(habitCount: 1, coversAllHabits: false).body == "1 habit comes back tomorrow.")
    }

    @Test func aPauseEndingRequestCarriesAddADayAndNeverTheReason() throws {
        let store = try makeStore()
        _ = try store.createHabit(name: "Fiber", now: date(1))
        _ = try store.createHabit(name: "Workout", now: date(1))
        let pause = try store.setPause(
            firstDay: key(10), lastDay: key(12), reason: .sick, coversAllHabits: true, now: date(10, 8)
        )
        let requests = try ReminderScheduler.requests(store: store, now: date(10, 9), workDays: Set(1...7))

        let ending = try #require(requests.first { $0.identifier == "pause.\(pause.id.uuidString).2026-12-12.pauseEnding" })
        #expect(ending.title == "Habits resume tomorrow")
        #expect(ending.body == "All 2 habits come back tomorrow.")
        #expect(ending.subtitle == "")
        #expect(!"\(ending.title) \(ending.subtitle) \(ending.body)".contains("Sick"))
        #expect(ending.fireAt == DateComponents(year: 2026, month: 12, day: 12, hour: 13, minute: 0))
        #expect(ending.categoryIdentifier == ReminderActions.pauseEndingCategoryIdentifier)
        #expect(ending.habitID == nil)
        #expect(ending.userInfo == ["day": "2026-12-12", "kind": "pauseEnding"])
    }

    @Test func aPauseEndingHasOneButtonThatDoesNotOpenTheApp() throws {
        let category = try #require(ReminderActions.categories.first { $0.identifier == ReminderActions.pauseEndingCategoryIdentifier })
        #expect(category.actions.map(\.title) == ["Add a day"])
        #expect(category.actions.map(\.identifier) == [ReminderActions.addDayIdentifier])
        #expect(category.actions.allSatisfy { !$0.options.contains(.foreground) })
    }

    @Test func addADayAnswersWithThePausesLastDay() {
        let info = ["day": "2026-12-12", "kind": "pauseEnding"]
        #expect(ReminderActions.response(
            actionIdentifier: ReminderActions.addDayIdentifier, userInfo: info, now: date(12, 20, 5), calendar: calendar
        ) == .addPauseDay(lastDay: "2026-12-12"))
        #expect(ReminderActions.response(
            actionIdentifier: ReminderActions.addDayIdentifier, userInfo: [:], now: date(12, 20, 5), calendar: calendar
        ) == .ignore)
        // Tapping the reminder itself opens Today.
        #expect(ReminderActions.response(
            actionIdentifier: UNNotificationDefaultActionIdentifier, userInfo: info, now: date(12, 20, 5), calendar: calendar
        ) == .openToday)
    }

    @Test func addADayMovesTheLastDayOneLater() throws {
        let store = try makeStore()
        _ = try store.createHabit(name: "Fiber", now: date(1))
        try store.setPause(firstDay: key(10), lastDay: key(12), coversAllHabits: true, now: date(10, 8))

        #expect(try ReminderActions.addPauseDay(store: store, lastDay: key(12), now: date(12, 20, 5)))
        #expect(try store.livePause(at: date(12, 20, 5))?.lastDay == key(13))

        // The same reminder tapped again names a last day that has moved.
        #expect(try !ReminderActions.addPauseDay(store: store, lastDay: key(12), now: date(12, 20, 6)))
        #expect(try store.livePause(at: date(12, 20, 6))?.lastDay == key(13))

        // The new ending replaces the old one.
        let identifiers = try ReminderScheduler.requests(store: store, now: date(12, 20, 6), workDays: Set(1...7)).map(\.identifier)
        #expect(identifiers.filter { $0.hasSuffix(".pauseEnding") }.count == 1)
        #expect(identifiers.contains { $0.hasSuffix(".2026-12-13.pauseEnding") })
    }

    @Test func addADayDoesNothingAtTheLimit() throws {
        let store = try makeStore()
        _ = try store.createHabit(name: "Fiber", now: date(1))
        // Dec 1 to Dec 31 is 30 days after the first day, the limit.
        try store.setPause(firstDay: key(1), lastDay: key(31), coversAllHabits: true, now: date(1, 8))

        #expect(try !ReminderActions.addPauseDay(store: store, lastDay: key(31), now: date(31, 20, 5)))
        #expect(try store.livePause(at: date(31, 20, 5))?.lastDay == key(31))
    }

    @Test func addADayDoesNothingOnceThePauseHasEnded() throws {
        let store = try makeStore()
        _ = try store.createHabit(name: "Fiber", now: date(1))
        try store.setPause(firstDay: key(10), lastDay: key(12), coversAllHabits: true, now: date(10, 8))
        try store.endPause(now: date(11, 9))

        #expect(try !ReminderActions.addPauseDay(store: store, lastDay: key(12), now: date(11, 20)))
        #expect(try store.livePause(at: date(11, 20)) == nil)
        #expect(try store.pauses().map(\.lastDay) == [key(10)])
    }

    // MARK: How far the plan reaches

    /// Every day is a routine day, so nothing but the habits is planned.
    let everyDay = Set(1...7)

    func makeStore(dayStartMinutes: Int) throws -> AnchorStore {
        AnchorStore(
            container: try AnchorPersistence.makeContainer(inMemory: true),
            ownerID: UUID(),
            calendar: calendar,
            dayStartMinutes: dayStartMinutes
        )
    }

    /// The days of a habit's planned reminders, in time order.
    func plannedDays(_ habit: Habit, in store: AnchorStore, now: Date) throws -> [String] {
        try ReminderScheduler.plan(store: store, now: now, workDays: everyDay)
            .filter { $0.habitID == habit.id }
            .map(\.day)
    }

    @Test(arguments: [1, 7, 14, 30], [0, 19 * 60 + 30])
    func thePlanReachesSevenDaysPastAPause(length: Int, dayStart: Int) throws {
        let store = try makeStore(dayStartMinutes: dayStart)
        let fiber = try store.createHabit(name: "Fiber", reminderMinutes: 7 * 60, now: date(1))
        // Both are in Dec 10, which a 7:30 PM start begins on Dec 9.
        let now = dayStart == 0 ? date(10, 6) : date(9, 20)
        let last = 10 + length - 1
        try store.setPause(firstDay: key(10), lastDay: key(last), coversAllHabits: true, now: now)

        let plan = try ReminderScheduler.plan(store: store, now: now, workDays: everyDay)
        #expect(plan.filter { $0.kind == .pauseEnding }.map(\.day) == [key(last)])
        let back = plan.filter { $0.kind != .pauseEnding }
        #expect(back.first?.day == key(last + 1))
        #expect(back.first?.date == date(last + 1, 7))
        #expect(back.map(\.day) == (1...7).map { key(last + $0) })
        #expect(back.allSatisfy { $0.habitID == fiber.id })
    }

    @Test func aPauseStillToComeIsPlannedPastToo() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", reminderMinutes: 7 * 60, now: date(1))
        try store.setPause(firstDay: key(13), lastDay: key(19), coversAllHabits: true, now: date(10, 6))
        #expect(try plannedDays(fiber, in: store, now: date(10, 6)) == (Array(10...12) + Array(20...26)).map(key))
    }

    @Test(arguments: [1, 7, 14, 30])
    func aPauseOfSomeHabitsLeavesTheOthersReminders(length: Int) throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", reminderMinutes: 7 * 60, now: date(1))
        let workout = try store.createHabit(name: "Workout", reminderMinutes: 18 * 60, now: date(1))
        let now = date(10, 6)
        let before = try ReminderScheduler.requests(store: store, now: now, workDays: everyDay)
            .filter { $0.habitID == fiber.id }
        #expect(before.count == 7)

        let last = 10 + length - 1
        try store.setPause(
            firstDay: key(10), lastDay: key(last), coversAllHabits: false, habitIDs: [workout.id], now: now
        )
        let after = try ReminderScheduler.requests(store: store, now: now, workDays: everyDay)
        #expect(Array(after.filter { $0.habitID == fiber.id }.prefix(7)) == before)
        #expect(try plannedDays(fiber, in: store, now: now) == (10...(last + 7)).map(key))
        #expect(try plannedDays(workout, in: store, now: now) == (1...7).map { key(last + $0) })
    }

    @Test(arguments: [0, 19 * 60 + 30])
    func withoutAPauseThePlanIsSevenDays(dayStart: Int) throws {
        let store = try makeStore(dayStartMinutes: dayStart)
        let fiber = try store.createHabit(name: "Fiber", reminderMinutes: 7 * 60, now: date(1))
        let now = dayStart == 0 ? date(10, 6) : date(9, 20)
        let sevenDays = (10...16).map(key)
        #expect(try plannedDays(fiber, in: store, now: now) == sevenDays)

        // A pause that ended yesterday is none.
        try store.setPause(firstDay: key(5), lastDay: key(9), coversAllHabits: true, now: date(5, 6))
        #expect(try plannedDays(fiber, in: store, now: now) == sevenDays)
    }

    @Test func aPauseWhoseHabitsWereDeletedDoesNotLengthenThePlan() throws {
        let store = try makeStore()
        let fiber = try store.createHabit(name: "Fiber", reminderMinutes: 7 * 60, now: date(1))
        let workout = try store.createHabit(name: "Workout", reminderMinutes: 18 * 60, now: date(1))
        try store.setPause(
            firstDay: key(10), lastDay: key(23), coversAllHabits: false, habitIDs: [workout.id], now: date(10, 6)
        )
        try store.deleteHabit(workout)
        #expect(try plannedDays(fiber, in: store, now: date(10, 6)) == (10...16).map(key))
    }

    @Test func theLongerPlanNeverCrowdsOutThePausesEnding() throws {
        let store = try makeStore()
        // Three reminders a day each, so the limit is reached on the tenth day.
        for name in ["Fiber", "Vitamins"] {
            _ = try store.createHabit(name: name, reminderMinutes: 7 * 60, reminderLevel: .persistent, now: date(1))
        }
        let workout = try store.createHabit(name: "Workout", reminderMinutes: 18 * 60, now: date(1))
        try store.setPause(
            firstDay: key(10), lastDay: key(30), coversAllHabits: false, habitIDs: [workout.id], now: date(10, 6)
        )

        let plan = try ReminderScheduler.plan(store: store, now: date(10, 6), workDays: everyDay)
        #expect(plan.count == ReminderPlan.maxReminders)
        #expect(plan.last?.kind == .pauseEnding)
        #expect(plan.last?.date == date(30, 13))
        // The rest are the earliest: nine whole days of 6, then 5 of the 6.
        #expect(plan.dropLast().filter { $0.day <= key(18) }.count == 54)
        #expect(plan.dropLast().filter { $0.day == key(19) }.count == 5)
    }
}
