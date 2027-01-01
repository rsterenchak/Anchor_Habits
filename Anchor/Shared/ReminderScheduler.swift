//
//  ReminderScheduler.swift
//  Shared (Anchor app and AnchorWidgetExtension)
//

import Foundation
import UserNotifications

/// One local notification as the scheduler hands it to the system, or reads
/// it back from the pending requests.
nonisolated struct ReminderRequest: Equatable, Sendable {
    let identifier: String
    let title: String
    /// Empty when the notification has no subtitle.
    let subtitle: String
    let body: String
    /// Year, month, day, hour and minute in local time.
    let fireAt: DateComponents
    /// `ReminderActions.categoryIdentifier` for a per-habit reminder, which
    /// gives it the Done and Snooze buttons,
    /// `ReminderActions.pauseEndingCategoryIdentifier` for a pause ending,
    /// which gives it "Add a day", or empty for none.
    let categoryIdentifier: String
    /// The habit reminded about, carried in the notification's userInfo.
    let habitID: UUID?
    /// The `DayKey` string of the reminder's day, carried in the
    /// notification's userInfo: the pause's last day for a pause ending.
    /// Empty for a free-day reminder.
    let day: String
    /// The kind of reminder, carried in the notification's userInfo. For a
    /// snooze it is the kind of the reminder that was snoozed, whose anchor
    /// the snooze names.
    let kind: PlannedReminder.Kind?
    /// Whether the notification goes out as Time Sensitive. Stored rather
    /// than read from `kind`, which is nil for a free-day reminder and the
    /// snoozed reminder's kind for a snooze.
    let isTimeSensitive: Bool

    init(
        identifier: String,
        title: String,
        subtitle: String = "",
        body: String,
        fireAt: DateComponents,
        categoryIdentifier: String = "",
        habitID: UUID? = nil,
        day: String = "",
        kind: PlannedReminder.Kind? = nil,
        isTimeSensitive: Bool = false
    ) {
        self.identifier = identifier
        self.title = title
        self.subtitle = subtitle
        self.body = body
        self.fireAt = fireAt
        self.categoryIdentifier = categoryIdentifier
        self.habitID = habitID
        self.day = day
        self.kind = kind
        self.isTimeSensitive = isTimeSensitive
    }

    /// The userInfo keys.
    static let habitIDKey = "habitID"
    static let dayKey = "day"
    static let kindKey = "kind"

    /// What goes in the notification's userInfo.
    var userInfo: [String: String] {
        var info: [String: String] = [:]
        if let habitID { info[Self.habitIDKey] = habitID.uuidString }
        if !day.isEmpty { info[Self.dayKey] = day }
        if let kind { info[Self.kindKey] = kind.rawValue }
        return info
    }

    /// Reads a request back from a notification's content.
    init(
        identifier: String,
        title: String,
        subtitle: String,
        body: String,
        fireAt: DateComponents,
        categoryIdentifier: String,
        userInfo: [AnyHashable: Any],
        isTimeSensitive: Bool = false
    ) {
        self.init(
            identifier: identifier,
            title: title,
            subtitle: subtitle,
            body: body,
            fireAt: fireAt,
            categoryIdentifier: categoryIdentifier,
            habitID: (userInfo[Self.habitIDKey] as? String).flatMap(UUID.init(uuidString:)),
            day: userInfo[Self.dayKey] as? String ?? "",
            kind: (userInfo[Self.kindKey] as? String).flatMap(PlannedReminder.Kind.init(rawValue:)),
            isTimeSensitive: isTimeSensitive
        )
    }

    /// Reads a request back from a pending notification.
    init(_ request: UNNotificationRequest) {
        self.init(
            identifier: request.identifier,
            title: request.content.title,
            subtitle: request.content.subtitle,
            body: request.content.body,
            fireAt: (request.trigger as? UNCalendarNotificationTrigger)?.dateComponents ?? DateComponents(),
            categoryIdentifier: request.content.categoryIdentifier,
            userInfo: request.content.userInfo,
            isTimeSensitive: request.content.interruptionLevel == .timeSensitive
        )
    }

    /// The notification to schedule for this request.
    var notificationRequest: UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = title
        content.subtitle = subtitle
        content.body = body
        content.sound = .default
        content.categoryIdentifier = categoryIdentifier
        content.userInfo = userInfo
        content.interruptionLevel = isTimeSensitive ? .timeSensitive : .active
        let trigger = UNCalendarNotificationTrigger(dateMatching: fireAt, repeats: false)
        return UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
    }
}

/// What it takes to make the pending notifications match the plan.
nonisolated struct ReminderChanges: Equatable, Sendable {
    /// Pending identifiers the plan no longer contains.
    let remove: [String]
    /// Planned requests that are not already pending exactly as planned.
    /// Adding one under an identifier that is pending replaces it.
    let add: [ReminderRequest]
}

/// The words of each reminder. Pure, so it can be tested.
nonisolated enum ReminderText {
    /// The title of a free-day reminder.
    static let freeDayTitle = "Free day"
    /// The title of the reminder on a pause's last day when days start at
    /// midnight.
    static let pauseEndingTitle = "Habits resume tomorrow"

    /// A per-habit reminder's title is the habit's name. Its label line says
    /// which reminder it is, followed by the anchor name where there is one.
    ///
    /// The wording escalates. The first nudge never shows the reason: its
    /// body is the label line and it has no subtitle. The follow-up, last
    /// call, second chance and snooze show the reason as the body with the
    /// label line as the subtitle, or the label line as the body with no
    /// subtitle when there is no reason.
    ///
    /// A last call also says what is at stake when `streak` is 2 or more:
    /// "143 days in a row." on a new line after the reason, or as the body
    /// under the label line when there is no reason. Pass the streak only
    /// where `ReminderScheduler.lastCallStreak` gives one.
    ///
    /// The free-day ones say habits are still open and give no count, because
    /// a count goes stale between scheduling and delivery.
    ///
    /// A pause ending needs the pause, so it is worded by
    /// `pauseEnding(habitCount:coversAllHabits:dayStartMinutes:)`; here it
    /// gets only its title.
    static func content(
        for kind: PlannedReminder.Kind,
        habitName: String?,
        anchorName: String?,
        reason: String? = nil,
        streak: Int? = nil
    ) -> (title: String, subtitle: String, body: String) {
        let label: String
        switch kind {
        case .nudge: label = "Time for it"
        case .followUp: label = "Still open"
        case .lastCall: label = "Last call"
        case .secondChance: label = "Second chance"
        case .snooze: label = "Snoozed"
        case .freeDayNudge: return (freeDayTitle, "", "Some habits are still open today.")
        case .freeDaySweep: return (freeDayTitle, "", "Last check: some habits are still open.")
        case .pauseEnding: return (pauseEndingTitle, "", "")
        }
        let title = habitName ?? "Anchor"
        let kindLine = anchorName.map { "\(label) · \($0)" } ?? label
        if kind == .nudge { return (title, "", kindLine) }
        let reason = reason.flatMap { $0.isEmpty ? nil : $0 }
        let stake = kind == .lastCall ? streak.flatMap { stakeLine(streak: $0) } : nil
        let body = [reason, stake].compactMap { $0 }.joined(separator: "\n")
        return body.isEmpty ? (title, "", kindLine) : (title, kindLine, body)
    }

    /// What a last call says is at stake: "143 days in a row.", or nil for
    /// a streak under 2.
    static func stakeLine(streak: Int) -> String? {
        streak >= 2 ? "\(streak) days in a row." : nil
    }

    /// The anchor named in a habit's reminder: the second-chance anchor for
    /// a second chance, the habit's anchor for the rest. A snooze names the
    /// anchor of the reminder it snoozed, so pass that reminder's kind.
    static func anchorName(for kind: PlannedReminder.Kind, habit: Habit) -> String? {
        switch kind {
        case .secondChance: habit.secondChanceAnchor?.name
        case .nudge, .followUp, .lastCall, .snooze: habit.anchor?.name
        case .freeDayNudge, .freeDaySweep, .pauseEnding: nil
        }
    }

    /// The reminder on a pause's last day: "Habits resume tomorrow", then
    /// how many come back. When days start at another time than midnight,
    /// the habits come back when the next day starts, so it reads "Habits
    /// resume at 7:30 PM" and "All 5 habits come back then." It never names
    /// the reason.
    static func pauseEnding(
        habitCount: Int,
        coversAllHabits: Bool,
        dayStartMinutes: Int = 0
    ) -> (title: String, subtitle: String, body: String) {
        guard dayStartMinutes != 0 else {
            return (pauseEndingTitle, "", PauseSummary.comeBackTomorrow(habitCount: habitCount, coversAllHabits: coversAllHabits))
        }
        return (
            "Habits resume at \(DayClock.clockText(dayStartMinutes))",
            "",
            PauseSummary.comeBackThen(habitCount: habitCount, coversAllHabits: coversAllHabits)
        )
    }
}

/// Keeps the pending local notifications matching `ReminderPlan` for the
/// next `days` days, or longer during a pause (`planDays`).
///
/// The app calls it after launch, on each return to the foreground and after
/// each write. The widget calls it after each of its buttons' writes and on
/// each ordinary reload, with `askPermission` false so it never shows the
/// permission prompt.
@MainActor
enum ReminderScheduler {
    /// How many days are planned, `now`'s day included, without a pause.
    nonisolated static let days = 7

    /// Posted on the main actor once the notification permission prompt has
    /// been answered, so a screen showing the permission can read it again.
    static let authorizationDidChange = Notification.Name("ReminderScheduler.authorizationDidChange")

    nonisolated static let fireAtComponents: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute]

    // MARK: Pure decisions

    /// Whether the permission allows scheduling.
    nonisolated static func canSchedule(_ status: UNAuthorizationStatus) -> Bool {
        switch status {
        case .authorized, .provisional, .ephemeral: true
        case .notDetermined, .denied: false
        @unknown default: false
        }
    }

    /// Ask for permission only when the caller may ask, only while it has
    /// never been asked, and only once there is a habit that would be
    /// reminded about.
    nonisolated static func shouldAskPermission(
        _ status: UNAuthorizationStatus,
        habits: [Habit],
        mayAsk: Bool = true
    ) -> Bool {
        mayAsk && status == .notDetermined && habits.contains { $0.deletedAt == nil && $0.reminderLevel != .logOnly }
    }

    /// Removes the pending identifiers the plan no longer contains and adds
    /// every planned request not already pending with the same time, text,
    /// category, userInfo and Time Sensitive mark, counting the title,
    /// subtitle and body as text.
    ///
    /// A pending request the plan does not contain stays when `keep` says so,
    /// which is how a pending snooze outlives the refreshes after it.
    nonisolated static func changes(
        planned: [ReminderRequest],
        pending: [ReminderRequest],
        keep: (ReminderRequest) -> Bool = { _ in false }
    ) -> ReminderChanges {
        let plannedIDs = Set(planned.map(\.identifier))
        var seen: Set<String> = []
        let remove = pending
            .filter { !plannedIDs.contains($0.identifier) && !keep($0) }
            .map(\.identifier)
            .filter { seen.insert($0).inserted }
        let add = planned.filter { !pending.contains($0) }
        return ReminderChanges(remove: remove, add: add)
    }

    /// The streak a last call names: the one the habit holds going into the
    /// reminder's day, worked out from `stats` as of `now`.
    ///
    /// Only for a last call of a daily or certain-days habit, on `now`'s day
    /// or on the next day once the habit is checked off on `now`'s day. Nil
    /// for anything else, including a last call further ahead and a
    /// times-per-week habit. The streak may be under 2;
    /// `ReminderText.stakeLine(streak:)` leaves those out.
    nonisolated static func lastCallStreak(
        for reminder: PlannedReminder,
        habit: Habit,
        stats: HabitStats,
        now: Date
    ) -> Int? {
        guard reminder.kind == .lastCall else { return nil }
        if case .timesPerWeek = habit.schedule { return nil }
        let clock = stats.clock
        let today = clock.dayKey(for: now)
        if reminder.day == today {
            // A last call is planned only while today is open, so the streak
            // as of now is the one going into today.
        } else if reminder.day == clock.dayKey(for: clock.startOfDay(now, plus: 1)) {
            guard stats.isDone(habit, onDay: today) else { return nil }
        } else {
            return nil
        }
        return stats.streak(for: habit)
    }

    /// How many days to plan, `now`'s day included: `days`, or up to `days`
    /// days after the live pause's last day, so the habits it covers have
    /// reminders once they are back even if the app is not opened meanwhile.
    /// A pause still to come counts; one that covers none of `habits` does
    /// not.
    nonisolated static func planDays(habits: [Habit], pauses: [HabitPause], now: Date, clock: DayClock) -> Int {
        let today = clock.dayKey(for: now)
        guard let pause = pauses.first(where: { $0.deletedAt == nil && $0.lastDay >= today }),
              pause.coversAny(of: habits),
              let untilLastDay = PauseSummary.days(from: today, to: pause.lastDay, calendar: clock.calendar)
        else { return days }
        return untilLastDay + 1 + days
    }

    // MARK: From the store

    /// The plan for the next `planDays` days starting with `now`'s day, from
    /// the live habits, completions, pauses and skips and each day's type.
    static func plan(store: AnchorStore, now: Date = .now, workDays: Set<Int> = WorkDays.current()) throws -> [PlannedReminder] {
        let habits = try store.habits()
        let pauses = try store.pauses()
        return ReminderPlan.reminders(
            habits: habits,
            completions: try store.liveCompletions(),
            pauses: pauses,
            skips: try store.liveSkips(),
            dayType: try store.dayTypeLookup(workDays: workDays),
            now: now,
            days: planDays(habits: habits, pauses: pauses, now: now, clock: store.dayClock),
            clock: store.dayClock
        )
    }

    /// The plan as notification requests, with their words. A last call's
    /// stake comes from the streaks as of `now`.
    static func requests(store: AnchorStore, now: Date = .now, workDays: Set<Int> = WorkDays.current()) throws -> [ReminderRequest] {
        let habits = Dictionary(try store.habits().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let planned = try plan(store: store, now: now, workDays: workDays)
        let stats = try planned.contains { $0.kind == .lastCall }
            ? store.habitStats(at: now, workDays: workDays)
            : nil
        return planned.map { reminder in
            let fireAt = store.calendar.dateComponents(fireAtComponents, from: reminder.date)
            if reminder.kind == .pauseEnding {
                let text = ReminderText.pauseEnding(
                    habitCount: reminder.pausedHabitCount,
                    coversAllHabits: reminder.coversAllHabits,
                    dayStartMinutes: store.dayClock.dayStartMinutes
                )
                return ReminderRequest(
                    identifier: reminder.identifier,
                    title: text.title,
                    subtitle: text.subtitle,
                    body: text.body,
                    fireAt: fireAt,
                    categoryIdentifier: ReminderActions.pauseEndingCategoryIdentifier,
                    day: reminder.day,
                    kind: .pauseEnding,
                    isTimeSensitive: reminder.kind.isTimeSensitive
                )
            }
            let habit = reminder.habitID.flatMap { habits[$0] }
            let text = ReminderText.content(
                for: reminder.kind,
                habitName: habit?.name,
                anchorName: habit.flatMap { ReminderText.anchorName(for: reminder.kind, habit: $0) },
                reason: habit?.why,
                streak: habit.flatMap { habit in
                    stats.flatMap { lastCallStreak(for: reminder, habit: habit, stats: $0, now: now) }
                }
            )
            return ReminderRequest(
                identifier: reminder.identifier,
                title: text.title,
                subtitle: text.subtitle,
                body: text.body,
                fireAt: fireAt,
                categoryIdentifier: reminder.habitID == nil ? "" : ReminderActions.categoryIdentifier,
                habitID: reminder.habitID,
                day: reminder.habitID == nil ? "" : reminder.day,
                kind: reminder.habitID == nil ? nil : reminder.kind,
                isTimeSensitive: reminder.kind.isTimeSensitive
            )
        }
    }

    // MARK: Notification center

    /// The refresh in flight, so refreshes run one after another and a later
    /// one always finishes last.
    private static var latest: Task<Void, Never>?

    /// Brings the pending notifications in line with the store. Asks for
    /// permission first when `shouldAskPermission` says so, never when
    /// `askPermission` is false, and does nothing more when notifications are
    /// not authorized.
    static func refresh(store: AnchorStore, askPermission: Bool = true) {
        let previous = latest
        latest = Task {
            await previous?.value
            await update(store: store, askPermission: askPermission)
        }
    }

    /// `refresh(store:askPermission:)`, returning once it has finished. A
    /// notification action and a widget button await this, because the
    /// system suspends the process as soon as they return.
    static func refreshAndWait(store: AnchorStore, askPermission: Bool = true) async {
        refresh(store: store, askPermission: askPermission)
        await latest?.value
    }

    /// Removes a habit's delivered reminders for a day from Notification
    /// Center, as Done on a reminder does.
    static func clearDelivered(habitID: UUID, day: String) async {
        let center = UNUserNotificationCenter.current()
        let delivered = await center.deliveredNotifications().map(\.request.identifier)
        let identifiers = ReminderActions.deliveredToClear(delivered, habitID: habitID, day: day)
        if !identifiers.isEmpty {
            center.removeDeliveredNotifications(withIdentifiers: identifiers)
        }
    }

    private static func update(store: AnchorStore, askPermission: Bool) async {
        let center = UNUserNotificationCenter.current()
        var status = await center.notificationSettings().authorizationStatus
        if shouldAskPermission(status, habits: (try? store.habits()) ?? [], mayAsk: askPermission) {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
            status = await center.notificationSettings().authorizationStatus
            NotificationCenter.default.post(name: authorizationDidChange, object: nil)
        }
        guard canSchedule(status) else { return }

        guard let planned = try? requests(store: store),
              let habits = try? store.habits(),
              let completions = try? store.liveCompletions(),
              let pauses = try? store.pauses(),
              let skips = try? store.liveSkips(),
              let dayType = try? store.dayTypeLookup(workDays: WorkDays.current()) else { return }
        let pending = await center.pendingNotificationRequests().map { ReminderRequest($0) }
        let clock = store.dayClock
        let changes = changes(planned: planned, pending: pending) { request in
            ReminderActions.keepsSnooze(
                request, habits: habits, completions: completions, pauses: pauses, skips: skips,
                dayType: dayType, clock: clock
            )
        }

        if !changes.remove.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: changes.remove)
        }
        for request in changes.add {
            await add(request)
        }
    }

    /// Schedules one request, replacing any pending under its identifier.
    static func add(_ request: ReminderRequest) async {
        try? await UNUserNotificationCenter.current().add(request.notificationRequest)
    }

    /// Whether the user has turned notifications off for the app.
    static func isDenied() async -> Bool {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }
}

/// What a reminder's Done and Snooze buttons, and a tap on a reminder, do.
nonisolated enum ReminderResponse: Equatable, Sendable {
    /// The notification itself was tapped: open the app on the Today tab.
    case openToday
    /// Done: check the habit off when `checkOff`, which is only when the
    /// reminder's day is today, then clear the habit's delivered reminders
    /// for `day`.
    case done(habitID: UUID, day: String, checkOff: Bool)
    /// Snooze: remind again at `at`, or schedule nothing when that is nil
    /// because even 10 minutes later falls on another day. `kind` is the
    /// kind of the reminder snoozed.
    case snooze(habitID: UUID, day: String, kind: PlannedReminder.Kind?, at: Date?)
    /// "Add a day" on a pause ending: extend the live pause by a day when its
    /// last day is still `lastDay`, the one the reminder was about.
    case addPauseDay(lastDay: String)
    /// Dismissed, or a reminder without the habit and day it is about.
    case ignore
}

/// The Done and Snooze buttons on a per-habit reminder, the "Add a day"
/// button on a pause ending, and the pure decisions behind them. The app
/// carries them out.
nonisolated enum ReminderActions {
    static let categoryIdentifier = "habitReminder"
    static let doneIdentifier = "done"
    static let snoozeIdentifier = "snooze"
    static let snoozeMinutes = 30
    /// How long a snooze lasts when `snoozeMinutes` would pass the end of the
    /// reminder's day, as it does for a last call 30 minutes before it.
    static let lateSnoozeMinutes = 10
    static let pauseEndingCategoryIdentifier = "pauseEnding"
    static let addDayIdentifier = "addDay"

    /// None of the buttons opens the app.
    static var categories: Set<UNNotificationCategory> {
        [
            UNNotificationCategory(
                identifier: categoryIdentifier,
                actions: [
                    UNNotificationAction(identifier: doneIdentifier, title: "Done", options: []),
                    UNNotificationAction(identifier: snoozeIdentifier, title: "Snooze", options: []),
                ],
                intentIdentifiers: [],
                options: []
            ),
            UNNotificationCategory(
                identifier: pauseEndingCategoryIdentifier,
                actions: [
                    UNNotificationAction(identifier: addDayIdentifier, title: "Add a day", options: []),
                ],
                intentIdentifiers: [],
                options: []
            ),
        ]
    }

    /// Posted on the main actor after a button has written to the store, so
    /// an open app reloads it as it does on a return to the foreground.
    static let storeDidChange = Notification.Name("ReminderActions.storeDidChange")
    /// Posted on the main actor when a reminder is tapped.
    static let openToday = Notification.Name("ReminderActions.openToday")

    /// What to do for `actionIdentifier` on a notification with `userInfo`,
    /// answered at `now`, with days starting at midnight.
    static func response(
        actionIdentifier: String,
        userInfo: [String: String],
        now: Date,
        calendar: Calendar = .current
    ) -> ReminderResponse {
        response(actionIdentifier: actionIdentifier, userInfo: userInfo, now: now, clock: DayClock(calendar: calendar))
    }

    /// What to do for `actionIdentifier` on a notification with `userInfo`,
    /// answered at `now`. Done checks the habit off only when `now` is still
    /// in the reminder's day.
    static func response(
        actionIdentifier: String,
        userInfo: [String: String],
        now: Date,
        clock: DayClock
    ) -> ReminderResponse {
        if actionIdentifier == UNNotificationDefaultActionIdentifier { return .openToday }
        if actionIdentifier == addDayIdentifier {
            guard let day = userInfo[ReminderRequest.dayKey], !day.isEmpty else { return .ignore }
            return .addPauseDay(lastDay: day)
        }
        guard let habitID = userInfo[ReminderRequest.habitIDKey].flatMap(UUID.init(uuidString:)),
              let day = userInfo[ReminderRequest.dayKey], !day.isEmpty else { return .ignore }
        switch actionIdentifier {
        case doneIdentifier:
            return .done(habitID: habitID, day: day, checkOff: day == clock.dayKey(for: now))
        case snoozeIdentifier:
            return .snooze(
                habitID: habitID,
                day: day,
                kind: userInfo[ReminderRequest.kindKey].flatMap(PlannedReminder.Kind.init(rawValue:)),
                at: snoozeTime(day: day, now: now, clock: clock)
            )
        default:
            return .ignore
        }
    }

    /// 30 minutes after `now`, or 10 when 30 is not in the reminder's day, or
    /// nil when neither is.
    static func snoozeTime(day: String, now: Date, clock: DayClock) -> Date? {
        for minutes in [snoozeMinutes, lateSnoozeMinutes] {
            if let date = clock.calendar.date(byAdding: .minute, value: minutes, to: now),
               clock.dayKey(for: date) == day {
                return date
            }
        }
        return nil
    }

    /// `snoozeTime(day:now:clock:)` with days starting at midnight.
    static func snoozeTime(day: String, now: Date, calendar: Calendar = .current) -> Date? {
        snoozeTime(day: day, now: now, clock: DayClock(calendar: calendar))
    }

    /// The identifier of a habit's snooze on a day.
    static func snoozeIdentifier(habitID: UUID, day: String) -> String {
        "\(habitID.uuidString).\(day).\(PlannedReminder.Kind.snooze.rawValue)"
    }

    /// The snooze notification: worded like the other reminders with the
    /// label "Snoozed", naming the anchor of the reminder snoozed, and with
    /// the same buttons. Time Sensitive whatever kind was snoozed.
    static func snoozeRequest(
        habit: Habit,
        day: String,
        snoozedKind: PlannedReminder.Kind?,
        at date: Date,
        calendar: Calendar = .current
    ) -> ReminderRequest {
        let text = ReminderText.content(
            for: .snooze,
            habitName: habit.name,
            anchorName: ReminderText.anchorName(for: snoozedKind ?? .snooze, habit: habit),
            reason: habit.why
        )
        return ReminderRequest(
            identifier: snoozeIdentifier(habitID: habit.id, day: day),
            title: text.title,
            subtitle: text.subtitle,
            body: text.body,
            fireAt: calendar.dateComponents(ReminderScheduler.fireAtComponents, from: date),
            categoryIdentifier: categoryIdentifier,
            habitID: habit.id,
            day: day,
            kind: snoozedKind,
            isTimeSensitive: PlannedReminder.Kind.snooze.isTimeSensitive
        )
    }

    /// Whether a refresh keeps a pending request the plan does not contain:
    /// only a snooze whose habit is live, due on the snooze's day and not
    /// done that day. A habit paused that day is not due. On a routine day a
    /// habit with a live skip that day does not keep its snooze either; a
    /// free day ignores skips.
    static func keepsSnooze(
        _ request: ReminderRequest,
        habits: [Habit],
        completions: [Completion],
        pauses: [HabitPause],
        skips: [HabitSkip] = [],
        dayType: (Date) -> DayType,
        clock: DayClock
    ) -> Bool {
        guard request.identifier.hasSuffix(".\(PlannedReminder.Kind.snooze.rawValue)"),
              let habitID = request.habitID,
              let date = clock.start(ofDay: request.day) else { return false }
        let live = completions.filter { $0.deletedAt == nil }
        if live.contains(where: { $0.day == request.day && $0.habit?.id == habitID }) { return false }
        let type = dayType(date)
        if type == .routine,
           skips.contains(where: { $0.deletedAt == nil && $0.day == request.day && $0.habitID == habitID }) {
            return false
        }
        let due = DaySchedule.dueHabits(
            habits.filter { $0.deletedAt == nil },
            on: date,
            dayType: type,
            weekCompletions: live,
            pauses: pauses,
            clock: clock
        )
        return due.contains { $0.id == habitID }
    }

    /// `keepsSnooze(_:habits:completions:pauses:skips:dayType:clock:)` with
    /// days starting at midnight.
    static func keepsSnooze(
        _ request: ReminderRequest,
        habits: [Habit],
        completions: [Completion],
        pauses: [HabitPause],
        skips: [HabitSkip] = [],
        dayType: (Date) -> DayType,
        calendar: Calendar = .current
    ) -> Bool {
        keepsSnooze(
            request, habits: habits, completions: completions, pauses: pauses, skips: skips,
            dayType: dayType, clock: DayClock(calendar: calendar)
        )
    }

    /// Of the delivered notification identifiers, the ones for this habit on
    /// this day, which Done clears from Notification Center.
    static func deliveredToClear(_ identifiers: [String], habitID: UUID, day: String) -> [String] {
        let prefix = "\(habitID.uuidString).\(day)."
        return identifiers.filter { $0.hasPrefix(prefix) }
    }

    /// "Add a day" on the pause ending that was about `lastDay`: moves the
    /// live pause's last day one day later when it is still `lastDay`.
    /// Returns whether it did. It does nothing when there is no live pause,
    /// when the last day has moved since the reminder, and at the
    /// `AnchorStore.maxPauseDays` limit.
    @MainActor
    static func addPauseDay(store: AnchorStore, lastDay: String, now: Date = .now) throws -> Bool {
        guard let pause = try store.livePause(at: now), pause.lastDay == lastDay else { return false }
        return try store.extendPause(now: now)?.lastDay != lastDay
    }

    /// The midnight of the calendar date a `DayKey` string names. For the
    /// moment the day starts, use `DayClock.start(ofDay:)`.
    static func date(ofDay day: String, calendar: Calendar = .current) -> Date? {
        DayClock.namedDate(ofDay: day, calendar: calendar)
    }
}
