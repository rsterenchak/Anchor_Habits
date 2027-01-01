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
        /// A persistent habit, one hour after its nudge, when that is
        /// before its last call.
        case followUp
        /// A persistent habit, 30 minutes before its window closes, or with
        /// no window three hours after its nudge and at the latest 30
        /// minutes before the day ends.
        case lastCall
        /// A habit's second-chance time on a routine day.
        case secondChance
        /// 30 minutes after a habit's reminder was snoozed, or 10 when 30
        /// would pass the end of its day. Never planned; only the Snooze
        /// button schedules one.
        case snooze
        /// 12:00 on a free day.
        case freeDayNudge
        /// 5:00 PM on a free day.
        case freeDaySweep
        /// 1:00 PM on the live pause's last day, before its habits come
        /// back.
        case pauseEnding

        /// Whether the reminder is marked Time Sensitive, so it breaks
        /// through a Focus. The escalations are; the first prompts, the
        /// second chance and a pause ending are not.
        var isTimeSensitive: Bool {
            switch self {
            case .followUp, .lastCall, .snooze, .freeDaySweep: true
            case .nudge, .secondChance, .freeDayNudge, .pauseEnding: false
            }
        }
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
    static let freeDaySweepMinutes = 17 * 60
    /// Minutes after midnight of the reminder on a pause's last day.
    static let pauseEndingMinutes = 13 * 60

    /// The reminders for `days` days starting with the day `now` falls in,
    /// in time order, at most `maxReminders`. Reminders at or before `now`
    /// are left out.
    ///
    /// Each time is a clock time within its day, from `clock`. Within a
    /// day, times are compared by how long after the day's start they come.
    /// No follow-up or last call is planned past the day's end, when Done no
    /// longer checks the habit off. A window whose end is the clock time the
    /// day starts at lasts until the day ends.
    ///
    /// On a routine day, for each habit due and not done:
    /// - a gentle or persistent habit with a reminder time gets a nudge then;
    /// - a persistent one also gets a follow-up an hour later and a last
    ///   call: 30 minutes before its window closes when it has one, and
    ///   otherwise three hours after the nudge or 30 minutes before the day
    ///   ends, whichever is earlier;
    /// - a last call not after the nudge is left out, as is a follow-up not
    ///   before the last call and, with a window, a nudge at or after the
    ///   window's end;
    /// - a gentle or persistent habit with a second-chance time gets a
    ///   nudge then.
    /// Log-only habits get none, and neither does a habit with a live skip
    /// in `skips` for that day. A free day ignores skips.
    ///
    /// On a free day there are no per-habit reminders, only a nudge at 12:00
    /// and a sweep at 5:00 PM, each only when a due habit is still open.
    ///
    /// Due comes from `DaySchedule.dueHabits`, so a habit paused on a day
    /// gets nothing that day; done means a live completion on that day.
    ///
    /// The live pause, the one whose last day is `now`'s day or later, gets
    /// a reminder at 1:00 PM on its last day when it covers a live habit.
    /// It is planned even when the last day is beyond `days` days, because
    /// the app may not be opened while the habits are paused. For the same
    /// reason it takes the last place when earlier reminders fill
    /// `maxReminders`.
    static func reminders(
        habits: [Habit],
        completions: [Completion],
        pauses: [HabitPause],
        skips: [HabitSkip] = [],
        dayType: (Date) -> DayType,
        now: Date,
        days: Int,
        clock: DayClock
    ) -> [PlannedReminder] {
        let live = completions.filter { $0.deletedAt == nil }
        let liveHabits = habits.filter { $0.deletedAt == nil }
        var doneOn: [String: Set<UUID>] = [:]
        for completion in live {
            guard let id = completion.habit?.id else { continue }
            doneOn[completion.day, default: []].insert(id)
        }
        var skippedOn: [String: Set<UUID>] = [:]
        for skip in skips where skip.deletedAt == nil {
            skippedOn[skip.day, default: []].insert(skip.habitID)
        }

        var plan: [PlannedReminder] = []

        for offset in 0..<max(days, 0) {
            let dayStart = clock.startOfDay(now, plus: offset)
            let day = clock.dayKey(for: dayStart)
            let type = dayType(dayStart)
            let done = doneOn[day, default: []]
            let open = DaySchedule.dueHabits(
                liveHabits,
                on: dayStart,
                dayType: type,
                weekCompletions: live,
                pauses: pauses,
                clock: clock
            )
            .filter { !done.contains($0.id) }

            /// The real date of a time `minutes` after the day's start.
            func at(_ minutes: Int) -> Date? {
                clock.date(minutesAfterStart: minutes, inDayOf: dayStart)
            }

            /// A clock time as minutes after the day's start.
            func sinceStart(_ minutes: Int) -> Int {
                clock.minutesSinceStart(ofClockTime: minutes)
            }

            /// A window's end as minutes after the day's start. The clock
            /// time the day starts at is also when it ends, so there it is
            /// the day's end.
            func windowEndSinceStart(_ minutes: Int) -> Int {
                let end = sinceStart(minutes)
                return end == 0 ? DayClock.minutesPerDay : end
            }

            switch type {
            case .free:
                guard !open.isEmpty else { continue }
                for (kind, minutes) in [(PlannedReminder.Kind.freeDayNudge, freeDayNudgeMinutes),
                                        (.freeDaySweep, freeDaySweepMinutes)] {
                    if let date = at(sinceStart(minutes)) {
                        plan.append(PlannedReminder(
                            identifier: "free.\(day).\(kind.rawValue)",
                            kind: kind, habitID: nil, day: day, date: date
                        ))
                    }
                }
            case .routine:
                let skipped = skippedOn[day, default: []]
                for habit in open where habit.reminderLevel != .logOnly && !skipped.contains(habit.id) {
                    var times: [(PlannedReminder.Kind, Int)] = []
                    if let reminder = habit.reminderMinutes.map(sinceStart) {
                        let windowEnd = habit.windowEndMinutes.map(windowEndSinceStart)
                        if windowEnd.map({ reminder < $0 }) ?? true {
                            times.append((.nudge, reminder))
                        }
                        if habit.reminderLevel == .persistent {
                            let followUp = reminder + 60
                            let lastCall = windowEnd.map { $0 - 30 }
                                ?? min(reminder + 180, DayClock.minutesPerDay - 30)
                            // Before the last call is also before the end of
                            // the window or the day.
                            if followUp < lastCall {
                                times.append((.followUp, followUp))
                            }
                            if lastCall > reminder {
                                times.append((.lastCall, lastCall))
                            }
                        }
                    }
                    if let secondChance = habit.secondChanceMinutes.map(sinceStart) {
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

        let today = clock.dayKey(for: now)
        if let pause = pauses.first(where: { $0.deletedAt == nil && $0.lastDay >= today }) {
            let count = liveHabits.filter { pause.covers($0.id, on: pause.lastDay) }.count
            if count > 0,
               let lastDayStart = clock.start(ofDay: pause.lastDay),
               let date = clock.date(ofClockTime: pauseEndingMinutes, inDayOf: lastDayStart) {
                plan.append(PlannedReminder(
                    identifier: "pause.\(pause.id.uuidString).\(pause.lastDay).\(PlannedReminder.Kind.pauseEnding.rawValue)",
                    kind: .pauseEnding, habitID: nil, day: pause.lastDay, date: date,
                    pausedHabitCount: count, coversAllHabits: pause.coversAllHabits
                ))
            }
        }

        let ordered = plan
            .filter { $0.date > now }
            .sorted { $0.date != $1.date ? $0.date < $1.date : $0.identifier < $1.identifier }
        if let ending = ordered.dropFirst(maxReminders).first(where: { $0.kind == .pauseEnding }) {
            return ordered.prefix(maxReminders - 1) + [ending]
        }
        return Array(ordered.prefix(maxReminders))
    }

    /// `reminders(habits:completions:pauses:skips:dayType:now:days:clock:)`
    /// with days starting at midnight.
    static func reminders(
        habits: [Habit],
        completions: [Completion],
        pauses: [HabitPause],
        skips: [HabitSkip] = [],
        dayType: (Date) -> DayType,
        now: Date,
        days: Int,
        calendar: Calendar = .current
    ) -> [PlannedReminder] {
        reminders(
            habits: habits,
            completions: completions,
            pauses: pauses,
            skips: skips,
            dayType: dayType,
            now: now,
            days: days,
            clock: DayClock(calendar: calendar)
        )
    }
}
