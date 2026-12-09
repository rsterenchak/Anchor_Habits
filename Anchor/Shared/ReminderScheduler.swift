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

    init(identifier: String, title: String, subtitle: String = "", body: String, fireAt: DateComponents) {
        self.identifier = identifier
        self.title = title
        self.subtitle = subtitle
        self.body = body
        self.fireAt = fireAt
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

    /// A per-habit reminder's title is the habit's name. Its body says which
    /// reminder it is, followed by the anchor name where there is one, and it
    /// has no subtitle.
    ///
    /// When the habit has a reason, the reason becomes the body and the
    /// subtitle carries what the body would have, except that the first
    /// nudge's subtitle is only the anchor name, or empty with no anchor.
    ///
    /// The free-day ones say habits are still open and give no count, because
    /// a count goes stale between scheduling and delivery.
    static func content(
        for kind: PlannedReminder.Kind,
        habitName: String?,
        anchorName: String?,
        reason: String? = nil
    ) -> (title: String, subtitle: String, body: String) {
        let label: String
        switch kind {
        case .nudge: label = "Time for it"
        case .followUp: label = "Still open"
        case .lastCall: label = "Last call"
        case .secondChance: label = "Second chance"
        case .freeDayNudge: return (freeDayTitle, "", "Some habits are still open today.")
        case .freeDaySweep: return (freeDayTitle, "", "Evening check: some habits are still open.")
        }
        let title = habitName ?? "Anchor"
        let kindLine = anchorName.map { "\(label) · \($0)" } ?? label
        guard let reason, !reason.isEmpty else { return (title, "", kindLine) }
        let subtitle = kind == .nudge ? (anchorName ?? "") : kindLine
        return (title, subtitle, reason)
    }

    /// The anchor named in a habit's reminder: the second-chance anchor for
    /// a second chance, the habit's anchor for the rest.
    static func anchorName(for kind: PlannedReminder.Kind, habit: Habit) -> String? {
        switch kind {
        case .secondChance: habit.secondChanceAnchor?.name
        case .nudge, .followUp, .lastCall: habit.anchor?.name
        case .freeDayNudge, .freeDaySweep: nil
        }
    }
}

/// Keeps the pending local notifications matching `ReminderPlan` for the
/// next `days` days.
///
/// Only the app calls it, after launch, on each return to the foreground and
/// after each write. The widget's check-offs reach the notifications the next
/// time the app refreshes.
@MainActor
enum ReminderScheduler {
    static let days = 7

    /// Posted on the main actor once the notification permission prompt has
    /// been answered, so a screen showing the permission can read it again.
    static let authorizationDidChange = Notification.Name("ReminderScheduler.authorizationDidChange")

    private static let fireAtComponents: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute]

    // MARK: Pure decisions

    /// Whether the permission allows scheduling.
    nonisolated static func canSchedule(_ status: UNAuthorizationStatus) -> Bool {
        switch status {
        case .authorized, .provisional, .ephemeral: true
        case .notDetermined, .denied: false
        @unknown default: false
        }
    }

    /// Ask for permission only while it has never been asked, and only once
    /// there is a habit that would be reminded about.
    nonisolated static func shouldAskPermission(_ status: UNAuthorizationStatus, habits: [Habit]) -> Bool {
        status == .notDetermined && habits.contains { $0.deletedAt == nil && $0.reminderLevel != .logOnly }
    }

    /// Removes the pending identifiers the plan no longer contains and adds
    /// every planned request not already pending with the same time and text,
    /// counting the title, subtitle and body as text.
    nonisolated static func changes(planned: [ReminderRequest], pending: [ReminderRequest]) -> ReminderChanges {
        let plannedIDs = Set(planned.map(\.identifier))
        var seen: Set<String> = []
        let remove = pending.map(\.identifier).filter { !plannedIDs.contains($0) && seen.insert($0).inserted }
        let add = planned.filter { !pending.contains($0) }
        return ReminderChanges(remove: remove, add: add)
    }

    // MARK: From the store

    /// The plan for the next `days` days starting with `now`'s day, from the
    /// live habits and completions and each day's type.
    static func plan(store: AnchorStore, now: Date = .now, workDays: Set<Int> = WorkDays.current()) throws -> [PlannedReminder] {
        ReminderPlan.reminders(
            habits: try store.habits(),
            completions: try store.liveCompletions(),
            dayType: try store.dayTypeLookup(workDays: workDays),
            now: now,
            days: days,
            calendar: store.calendar
        )
    }

    /// The plan as notification requests, with their words.
    static func requests(store: AnchorStore, now: Date = .now, workDays: Set<Int> = WorkDays.current()) throws -> [ReminderRequest] {
        let habits = Dictionary(try store.habits().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return try plan(store: store, now: now, workDays: workDays).map { reminder in
            let habit = reminder.habitID.flatMap { habits[$0] }
            let text = ReminderText.content(
                for: reminder.kind,
                habitName: habit?.name,
                anchorName: habit.flatMap { ReminderText.anchorName(for: reminder.kind, habit: $0) },
                reason: habit?.why
            )
            return ReminderRequest(
                identifier: reminder.identifier,
                title: text.title,
                subtitle: text.subtitle,
                body: text.body,
                fireAt: store.calendar.dateComponents(fireAtComponents, from: reminder.date)
            )
        }
    }

    // MARK: Notification center

    /// The refresh in flight, so refreshes run one after another and a later
    /// one always finishes last.
    private static var latest: Task<Void, Never>?

    /// Brings the pending notifications in line with the store. Asks for
    /// permission first when `shouldAskPermission` says so, and does nothing
    /// more when notifications are not authorized.
    static func refresh(store: AnchorStore) {
        let previous = latest
        latest = Task {
            await previous?.value
            await update(store: store)
        }
    }

    private static func update(store: AnchorStore) async {
        let center = UNUserNotificationCenter.current()
        var status = await center.notificationSettings().authorizationStatus
        if shouldAskPermission(status, habits: (try? store.habits()) ?? []) {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
            status = await center.notificationSettings().authorizationStatus
            NotificationCenter.default.post(name: authorizationDidChange, object: nil)
        }
        guard canSchedule(status) else { return }

        guard let planned = try? requests(store: store) else { return }
        let pending = await center.pendingNotificationRequests().map { request in
            ReminderRequest(
                identifier: request.identifier,
                title: request.content.title,
                subtitle: request.content.subtitle,
                body: request.content.body,
                fireAt: (request.trigger as? UNCalendarNotificationTrigger)?.dateComponents ?? DateComponents()
            )
        }
        let changes = changes(planned: planned, pending: pending)

        if !changes.remove.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: changes.remove)
        }
        for request in changes.add {
            let content = UNMutableNotificationContent()
            content.title = request.title
            content.subtitle = request.subtitle
            content.body = request.body
            content.sound = .default
            let trigger = UNCalendarNotificationTrigger(dateMatching: request.fireAt, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: request.identifier, content: content, trigger: trigger))
        }
    }

    /// Whether the user has turned notifications off for the app.
    static func isDenied() async -> Bool {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }
}
