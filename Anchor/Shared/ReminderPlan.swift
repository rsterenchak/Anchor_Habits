//
//  ReminderPlan.swift
//  Shared (Anchor app and AnchorWidgetExtension)
//

import Foundation

/// One notification the reminder plan wants scheduled.
nonisolated struct PlannedReminder: Equatable, Sendable {
    nonisolated enum Kind: String, CaseIterable, Sendable {
        /// A habit's reminder time on a routine day.
        case nudge
        /// A persistent habit, one hour after its nudge.
        case followUp
        /// A persistent habit, three hours after its nudge, or 30 minutes
        /// before its window closes when it has one.
        case lastCall
        /// A habit's second-chance time on a routine day.
        case secondChance
        /// 30 minutes after a habit's reminder was snoozed. Never planned;
        /// only the Snooze button schedules one.
        case snooze
        /// 12:00 on a free day.
        case freeDayNudge
        /// 8:00 PM on a free day.
        case freeDaySweep
        /// 8:00 PM on the live pause's last day, the evening before its
        /// habits come back.
        case pauseEnding
    }

    /// Stable across plans: `<habit id>.<day>.<kind>`, with `free` in place
    /// of the habit id for the free-day reminders and `pause.<pause id>` for
    /// a pause ending, whose day is the pause's last day. Rescheduling with
    /// the same identifier replaces the pending notification.
    let identifier: String
    let kind: Kind
    /// The habit reminded about, or nil for a free-day reminder.
    let habitID: UUID?
    /// The `DayKey` string of the day the reminder belongs to.
    let day: String
    let date: Date
    /// For a pause ending, how many live habits the pause covers.
    var pausedHabitCount: Int = 0
    /// For a pause ending, whether the pause covers every habit.
    var coversAllHabits: Bool = false
}

/// Decides which notifications are due and when. Schedules nothing itself.
nonisolated enum ReminderPlan {
    /// iOS keeps at most 64 pending local notifications per app.
    static let maxReminders = 60

    /// Minutes after midnight of the free-day reminders.
    static let freeDayNudgeMinutes = 12 * 60
    static let freeDaySweepMinutes = 20 * 60
    /// Minutes after midnight of the reminder on a pause's last day.
    static let pauseEndingMinutes = 20 * 60

    /// The reminders for `days` days starting with the day `now` falls on,
    /// in time order, at most `maxReminders`. Reminders at or before `now`
    /// are left out.
    ///
    /// On a routine day, for each habit due and not done:
    /// - a gentle or persistent habit with a reminder time gets a nudge then;
    /// - a persistent one also gets a follow-up an hour later and a last
    ///   call three hours after the nudge, or 30 minutes before its window
    ///   closes when it has one;
    /// - with a window, a nudge or follow-up at or after the window's end
    ///   is left out, as is a last call not after the nudge and a follow-up
    ///   not before the last call;
    /// - a gentle or persistent habit with a second-chance time gets a
    ///   nudge then.
    /// Log-only habits get none.
    ///
    /// On a free day there are no per-habit reminders, only a nudge at 12:00
    /// and a sweep at 8:00 PM, each only when a due habit is still open.
    ///
    /// Due comes from `DaySchedule.dueHabits`, so a habit paused on a day
    /// gets nothing that day; done means a live completion on that day.
    ///
    /// The live pause, the one whose last day is `now`'s day or later, gets
    /// a reminder at 8:00 PM on its last day when it covers a live habit.
    /// It is planned even when the last day is beyond `days` days, because
    /// the app may not be opened while the habits are paused.
    static func reminders(
        habits: [Habit],
        completions: [Completion],
        pauses: [HabitPause],
        dayType: (Date) -> DayType,
        now: Date,
        days: Int,
        calendar: Calendar = .current
    ) -> [PlannedReminder] {
        let live = completions.filter { $0.deletedAt == nil }
        let liveHabits = habits.filter { $0.deletedAt == nil }
        var doneOn: [String: Set<UUID>] = [:]
        for completion in live {
            guard let id = completion.habit?.id else { continue }
            doneOn[completion.day, default: []].insert(id)
        }

        let start = calendar.startOfDay(for: now)
        var plan: [PlannedReminder] = []

        for offset in 0..<max(days, 0) {
            guard let dayStart = calendar.date(byAdding: .day, value: offset, to: start) else { continue }
            let day = DayKey.string(for: dayStart, calendar: calendar)
            let type = dayType(dayStart)
            let done = doneOn[day, default: []]
            let open = DaySchedule.dueHabits(
                liveHabits,
                on: dayStart,
                dayType: type,
                weekCompletions: live,
                pauses: pauses,
                calendar: calendar
            )
            .filter { !done.contains($0.id) }

            func at(_ minutes: Int) -> Date? {
                clockTime(minutes, on: dayStart, calendar: calendar)
            }

            switch type {
            case .free:
                guard !open.isEmpty else { continue }
                for (kind, minutes) in [(PlannedReminder.Kind.freeDayNudge, freeDayNudgeMinutes),
                                        (.freeDaySweep, freeDaySweepMinutes)] {
                    if let date = at(minutes) {
                        plan.append(PlannedReminder(
                            identifier: "free.\(day).\(kind.rawValue)",
                            kind: kind, habitID: nil, day: day, date: date
                        ))
                    }
                }
            case .routine:
                for habit in open where habit.reminderLevel != .logOnly {
                    var times: [(PlannedReminder.Kind, Int)] = []
                    if let reminder = habit.reminderMinutes {
                        let windowEnd = habit.windowEndMinutes
                        if windowEnd.map({ reminder < $0 }) ?? true {
                            times.append((.nudge, reminder))
                        }
                        if habit.reminderLevel == .persistent {
                            let followUp = reminder + 60
                            if let windowEnd {
                                let lastCall = windowEnd - 30
                                // Before the last call is also before the window's end.
                                if followUp < lastCall {
                                    times.append((.followUp, followUp))
                                }
                                if lastCall > reminder {
                                    times.append((.lastCall, lastCall))
                                }
                            } else {
                                times.append((.followUp, followUp))
                                times.append((.lastCall, reminder + 180))
                            }
                        }
                    }
                    if let secondChance = habit.secondChanceMinutes {
                        times.append((.secondChance, secondChance))
                    }
                    for (kind, minutes) in times {
                        guard let date = at(minutes) else { continue }
                        plan.append(PlannedReminder(
                            identifier: "\(habit.id.uuidString).\(day).\(kind.rawValue)",
                            kind: kind, habitID: habit.id, day: day, date: date
                        ))
                    }
                }
            }
        }

        let today = DayKey.string(for: now, calendar: calendar)
        if let pause = pauses.first(where: { $0.deletedAt == nil && $0.lastDay >= today }) {
            let count = liveHabits.filter { pause.covers($0.id, on: pause.lastDay) }.count
            if count > 0,
               let lastDayStart = ReminderActions.date(ofDay: pause.lastDay, calendar: calendar),
               let date = clockTime(pauseEndingMinutes, on: lastDayStart, calendar: calendar) {
                plan.append(PlannedReminder(
                    identifier: "pause.\(pause.id.uuidString).\(pause.lastDay).\(PlannedReminder.Kind.pauseEnding.rawValue)",
                    kind: .pauseEnding, habitID: nil, day: pause.lastDay, date: date,
                    pausedHabitCount: count, coversAllHabits: pause.coversAllHabits
                ))
            }
        }

        return plan
            .filter { $0.date > now }
            .sorted { $0.date != $1.date ? $0.date < $1.date : $0.identifier < $1.identifier }
            .prefix(maxReminders)
            .map { $0 }
    }

    /// The clock time `minutes` after midnight on the day starting at
    /// `dayStart`, built from the hour and minute rather than by adding
    /// minutes, so 8:00 AM stays 8:00 AM on a day the clocks change.
    /// Minutes past 24 hours fall on the following days. A time inside
    /// the hour skipped in spring moves to the next valid time; a time in
    /// the hour repeated in autumn is its first occurrence.
    static func clockTime(_ minutes: Int, on dayStart: Date, calendar: Calendar) -> Date? {
        guard minutes >= 0 else { return nil }
        let minutesPerDay = 24 * 60
        let dayOffset = minutes / minutesPerDay
        let clock = minutes % minutesPerDay
        guard let day = calendar.date(byAdding: .day, value: dayOffset, to: dayStart) else { return nil }
        return calendar.date(
            bySettingHour: clock / 60,
            minute: clock % 60,
            second: 0,
            of: day,
            matchingPolicy: .nextTime,
            repeatedTimePolicy: .first,
            direction: .forward
        )
    }
}
