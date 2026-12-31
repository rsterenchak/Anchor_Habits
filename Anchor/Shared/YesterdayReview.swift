//
//  YesterdayReview.swift
//  Shared (Anchor app and AnchorWidgetExtension)
//
//  What the Today screen's yesterday card from docs/mockups/yesterday-card.html
//  lists: the habits yesterday left open, and those logged later from the card.
//

import Foundation

/// One habit on the yesterday card.
nonisolated struct YesterdayRow: Equatable, Sendable {
    /// The habit's ID.
    let id: UUID
    let name: String
    /// True once the habit was logged later from the card, which shows
    /// "Logged later" and Undo. False while the row is still open, which
    /// shows "I did it".
    let isLoggedLater: Bool
}

/// The yesterday card: the habits that were due yesterday and not checked
/// off at the time.
nonisolated struct YesterdayReview: Equatable, Sendable {
    /// Yesterday's `DayKey`.
    let day: String
    /// The rows in the order `DaySchedule.dueHabits` returns.
    let rows: [YesterdayRow]

    /// The rows not logged later yet.
    var openCount: Int { rows.filter { !$0.isLoggedLater }.count }

    /// The card's heading, such as "Yesterday · 2 left open".
    var title: String {
        openCount == 0 ? "Yesterday · none left open" : "Yesterday · \(openCount) left open"
    }

    /// The link at the bottom of the open card, which hides the card for the
    /// day and changes no check-off: "I missed these. Hide until tomorrow"
    /// while a row is open, otherwise "Hide until tomorrow".
    var hideTitle: String { openCount == 0 ? "Hide until tomorrow" : "I missed these. Hide until tomorrow" }

    /// Whether the card has anything to show: something left open or
    /// something logged later.
    var hasRows: Bool { !rows.isEmpty }

    /// The habits the card lists for the day `day` falls in, which is
    /// yesterday.
    ///
    /// A habit is listed when it was due that day, by `dayType` and
    /// `DaySchedule.dueHabits`, and either has no live check-off that day or
    /// has one in the `loggedLater` slot. A habit checked off at the time is
    /// left out, and so is a habit that was times-per-week that day, which no
    /// day is owed by.
    /// Deleted habits and habits created after `day` are left out, and so is
    /// a habit paused that day with no check-off.
    ///
    /// `completions` may hold any days; only live ones on `day` count.
    static func rows(
        habits: [Habit],
        completions: [Completion],
        pauses: [HabitPause],
        on day: Date,
        dayType: DayType,
        clock: DayClock
    ) -> [YesterdayRow] {
        let key = clock.dayKey(for: day)
        let start = clock.startOfDay(for: day)
        let dayCompletions = completions.filter { $0.deletedAt == nil && $0.day == key }
        var slots: [UUID: CompletionSlot] = [:]
        for completion in dayCompletions.sorted(by: { $0.completedAt < $1.completedAt }) {
            guard let id = completion.habit?.id, slots[id] == nil else { continue }
            slots[id] = completion.slot
        }

        let candidates = habits.filter { habit in
            if habit.deletedAt != nil { return false }
            if habit.rule(on: key).isTimesPerWeek { return false }
            return clock.startOfDay(for: habit.createdAt) <= start
        }
        let due = DaySchedule.dueHabits(
            candidates,
            on: day,
            dayType: dayType,
            weekCompletions: dayCompletions,
            pauses: pauses,
            clock: clock
        )
        return due.compactMap { habit -> YesterdayRow? in
            switch slots[habit.id] {
            case nil: YesterdayRow(id: habit.id, name: habit.name, isLoggedLater: false)
            case .loggedLater: YesterdayRow(id: habit.id, name: habit.name, isLoggedLater: true)
            default: nil
            }
        }
    }

    /// `rows(habits:completions:pauses:on:dayType:clock:)` with days
    /// starting at midnight.
    static func rows(
        habits: [Habit],
        completions: [Completion],
        pauses: [HabitPause],
        on day: Date,
        dayType: DayType,
        calendar: Calendar = .current
    ) -> [YesterdayRow] {
        rows(
            habits: habits,
            completions: completions,
            pauses: pauses,
            on: day,
            dayType: dayType,
            clock: DayClock(calendar: calendar)
        )
    }

    // MARK: Hiding

    private static let hiddenDayKey = "yesterdayCardHiddenDay"

    /// Whether the card was hidden for `day`, kept in the App Group's
    /// UserDefaults as that day's `DayKey`.
    static func isHidden(
        _ day: String,
        defaults: UserDefaults? = UserDefaults(suiteName: OwnerID.appGroup)
    ) -> Bool {
        (defaults ?? .standard).string(forKey: hiddenDayKey) == day
    }

    /// Hides the card for `day`. The next day's card shows again.
    static func hide(
        _ day: String,
        defaults: UserDefaults? = UserDefaults(suiteName: OwnerID.appGroup)
    ) {
        (defaults ?? .standard).set(day, forKey: hiddenDayKey)
    }
}

extension AnchorStore {
    /// The yesterday card for the day before the one `date` falls in, with
    /// that day's type from `dayType(on:workDays:)`.
    func yesterdayReview(at date: Date = .now, workDays: Set<Int> = WorkDays.current()) throws -> YesterdayReview {
        let yesterday = yesterday(of: date)
        let day = dayClock.dayKey(for: yesterday)
        return YesterdayReview(
            day: day,
            rows: YesterdayReview.rows(
                habits: try habits(),
                completions: try completions(on: day),
                pauses: try pauses(),
                on: yesterday,
                dayType: try dayType(on: yesterday, workDays: workDays),
                clock: dayClock
            )
        )
    }
}
