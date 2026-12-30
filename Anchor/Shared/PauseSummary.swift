//
//  PauseSummary.swift
//  Shared (Anchor app and AnchorWidgetExtension)
//
//  The wording and day arithmetic of docs/mockups/pause-sheet.html and
//  docs/mockups/pause-banner.html, as pure functions so the widget can reuse
//  them. Days are `DayKey` strings.
//

import Foundation

extension PauseReason {
    /// The reason as the sheet's chip and the banner's title show it.
    nonisolated var title: String {
        switch self {
        case .sick: "Sick"
        case .injured: "Injured"
        case .travelling: "Travelling"
        case .other: "Other"
        }
    }
}

nonisolated enum PauseSummary {
    /// The lengths the sheet offers as chips, in days: 1 day, 3 days, 1 week.
    static let presetLengths = [1, 3, 7]

    /// The chip title of a preset length: "1 day", "3 days", "1 week".
    static func lengthTitle(_ days: Int) -> String {
        switch days {
        case 1: "1 day"
        case 7: "1 week"
        default: "\(days) days"
        }
    }

    /// The `DayKey` `days` days after `day`, or nil if `day` is not a valid
    /// `DayKey`.
    static func day(_ day: String, plus days: Int, calendar: Calendar = .current) -> String? {
        DayClock(calendar: calendar).day(day, plus: days)
    }

    /// How many days `to` is after `from`, negative when it is before, or
    /// nil if either is not a valid `DayKey`.
    static func days(from: String, to: String, calendar: Calendar = .current) -> Int? {
        guard let start = ReminderActions.date(ofDay: from, calendar: calendar),
              let end = ReminderActions.date(ofDay: to, calendar: calendar) else { return nil }
        return calendar.dateComponents([.day], from: start, to: end).day
    }

    /// The last paused day of a pause `days` long that starts on `firstDay`.
    /// The length counts the first day, so 3 days starting Friday ends on
    /// Sunday. It is kept between 1 day and `AnchorStore.maxPauseDays` days
    /// after the first day.
    static func lastDay(from firstDay: String, days: Int, calendar: Calendar = .current) -> String? {
        let length = min(max(days, 1), AnchorStore.maxPauseDays + 1)
        return day(firstDay, plus: length - 1, calendar: calendar)
    }

    /// Whether an edit of a pause that starts on `firstDay` can make it `days`
    /// long: its last day must be `today` or later.
    static func canChoose(days: Int, from firstDay: String, today: String, calendar: Calendar = .current) -> Bool {
        guard let last = lastDay(from: firstDay, days: days, calendar: calendar) else { return false }
        return last >= today
    }

    /// The day the habits come back: the day after the last paused day.
    static func returnDay(lastDay: String, calendar: Calendar = .current) -> String? {
        day(lastDay, plus: 1, calendar: calendar)
    }

    /// Whether "Add a day" can move the last day one day later without
    /// putting it more than `AnchorStore.maxPauseDays` after the first day.
    static func canExtend(firstDay: String, lastDay: String, calendar: Calendar = .current) -> Bool {
        guard let length = days(from: firstDay, to: lastDay, calendar: calendar) else { return false }
        return length < AnchorStore.maxPauseDays
    }

    /// The day the habits come back, as seen from `today`: "today",
    /// "tomorrow", a weekday name ("Monday") within six days, or a short
    /// date ("Dec 21") beyond that.
    static func returnPhrase(lastDay: String, today: String, calendar: Calendar = .current) -> String {
        guard let back = returnDay(lastDay: lastDay, calendar: calendar),
              let date = ReminderActions.date(ofDay: back, calendar: calendar),
              let away = days(from: today, to: back, calendar: calendar) else { return lastDay }
        switch away {
        case ...0: return "today"
        case 1: return "tomorrow"
        case 2...6: return format(date, "EEEE", calendar: calendar)
        default: return format(date, "MMM d", calendar: calendar)
        }
    }

    /// The sheet's button: "Pause all habits until Monday", or
    /// "Pause 2 habits until Monday" when not every habit is checked.
    static func buttonTitle(
        habitCount: Int,
        coversAllHabits: Bool,
        lastDay: String,
        today: String,
        calendar: Calendar = .current
    ) -> String {
        let which = coversAllHabits ? "all habits" : habits(habitCount)
        return "Pause \(which) until \(returnPhrase(lastDay: lastDay, today: today, calendar: calendar))"
    }

    /// The note above the sheet's button: "They come back on their own on
    /// Monday. Paused days do not count for or against a streak."
    static func note(lastDay: String, today: String, calendar: Calendar = .current) -> String {
        "They come back on their own \(on(lastDay: lastDay, today: today, calendar: calendar)). "
            + "Paused days do not count for or against a streak."
    }

    /// The banner's first line: how many habits are paused, then the reason
    /// if there is one: "2 habits paused · Sick", "All habits paused".
    static func bannerTitle(habitCount: Int, coversAllHabits: Bool, reason: PauseReason?) -> String {
        let count = coversAllHabits ? "All habits" : habits(habitCount)
        guard let reason else { return "\(count) paused" }
        return "\(count) paused · \(reason.title)"
    }

    /// The banner's second line: the paused habits' names, then the day they
    /// come back: "Workout, Fiber. Back Monday." With more than three habits
    /// it reads "All 5 habits." or "4 habits." in place of the names.
    static func bannerDetail(
        names: [String],
        coversAllHabits: Bool,
        lastDay: String,
        today: String,
        calendar: Calendar = .current
    ) -> String {
        let back = "Back \(returnPhrase(lastDay: lastDay, today: today, calendar: calendar))."
        let which: String
        switch names.count {
        case 0: return back
        case 1...3: which = names.joined(separator: ", ")
        default: which = coversAllHabits ? "All \(names.count) habits" : habits(names.count)
        }
        return "\(which). \(back)"
    }

    /// The third line of the widget's medium paused face: "All 5 habits
    /// paused. Streaks are held." or "2 habits paused. Streaks are held."
    static func widgetDetail(habitCount: Int, coversAllHabits: Bool) -> String {
        let which = coversAllHabits ? "All \(habits(habitCount))" : habits(habitCount)
        return "\(which) paused. Streaks are held."
    }

    /// The widget's paused-face headline: "Back Monday", "Back tomorrow",
    /// "Back Dec 21".
    static func widgetHeadline(lastDay: String, today: String, calendar: Calendar = .current) -> String {
        "Back \(returnPhrase(lastDay: lastDay, today: today, calendar: calendar))"
    }

    /// The widget's paused-face label: "Paused", or "Paused · Sick" when
    /// `reason` is given.
    static func widgetLabel(reason: PauseReason?) -> String {
        guard let reason else { return "Paused" }
        return "Paused · \(reason.title)"
    }

    /// The body of the reminder on a pause's last day when days start at
    /// midnight: "All 5 habits come back tomorrow.", "2 habits come back
    /// tomorrow." or "1 habit comes back tomorrow."
    static func comeBackTomorrow(habitCount: Int, coversAllHabits: Bool) -> String {
        comeBack(habitCount: habitCount, coversAllHabits: coversAllHabits, when: "tomorrow")
    }

    /// The body of the reminder on a pause's last day when days start at
    /// another time, which the title names: "All 5 habits come back then."
    static func comeBackThen(habitCount: Int, coversAllHabits: Bool) -> String {
        comeBack(habitCount: habitCount, coversAllHabits: coversAllHabits, when: "then")
    }

    private static func comeBack(habitCount: Int, coversAllHabits: Bool, when: String) -> String {
        let which = coversAllHabits ? "All \(habits(habitCount))" : habits(habitCount)
        let verb = habitCount == 1 ? "comes" : "come"
        return "\(which) \(verb) back \(when)."
    }

    /// "1 habit", "2 habits".
    private static func habits(_ count: Int) -> String {
        count == 1 ? "1 habit" : "\(count) habits"
    }

    /// The return day after "come back on their own": "today", "tomorrow",
    /// "on Monday" or "on Dec 21".
    private static func on(lastDay: String, today: String, calendar: Calendar) -> String {
        let phrase = returnPhrase(lastDay: lastDay, today: today, calendar: calendar)
        return phrase == "today" || phrase == "tomorrow" ? phrase : "on \(phrase)"
    }

    /// The app is written in English, so names of days and months are too.
    private static func format(_ date: Date, _ pattern: String, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}
