//
//  DayClock.swift
//  Shared (Anchor app and AnchorWidgetExtension)
//

import Foundation

/// Turns a moment into the app's day.
///
/// A day runs from the day-start time to the same clock time on the next
/// calendar day, and is named for the calendar date its midpoint falls on.
/// With a 7:30 PM start, the day from Wednesday 7:30 PM to Thursday 7:30 PM
/// is Thursday; with a 3:00 AM start, the day from Thursday 3:00 AM to
/// Friday 3:00 AM is Thursday. With the default start of midnight a day is
/// the calendar day.
///
/// Days are named with `DayKey` strings. Clock times, such as a habit's
/// reminder time, are minutes after midnight on the clock; within a day
/// they are ordered by `minutesSinceStart(ofClockTime:)`.
nonisolated struct DayClock: Sendable {
    static let minutesPerDay = 24 * 60

    let calendar: Calendar
    /// When a day starts, as minutes after midnight on the clock, from 0 to
    /// 1439.
    let dayStartMinutes: Int

    init(calendar: Calendar = .current, dayStartMinutes: Int = 0) {
        self.calendar = calendar
        self.dayStartMinutes = ((dayStartMinutes % Self.minutesPerDay) + Self.minutesPerDay) % Self.minutesPerDay
    }

    // MARK: Stored day-start time

    private static let dayStartKey = "dayStartMinutes"

    /// The day-start time kept in the App Group's UserDefaults, so the app
    /// and the widget read the same setting. Midnight until one is saved,
    /// or when the stored value is not a time of day.
    static func storedDayStart(defaults: UserDefaults? = UserDefaults(suiteName: OwnerID.appGroup)) -> Int {
        let defaults = defaults ?? .standard
        guard let stored = defaults.object(forKey: dayStartKey) as? Int,
              (0..<minutesPerDay).contains(stored) else { return 0 }
        return stored
    }

    static func saveDayStart(_ minutes: Int, defaults: UserDefaults? = UserDefaults(suiteName: OwnerID.appGroup)) {
        let defaults = defaults ?? .standard
        defaults.set(((minutes % minutesPerDay) + minutesPerDay) % minutesPerDay, forKey: dayStartKey)
    }

    /// The clock with the stored day-start time.
    static func current(
        calendar: Calendar = .current,
        defaults: UserDefaults? = UserDefaults(suiteName: OwnerID.appGroup)
    ) -> DayClock {
        DayClock(calendar: calendar, dayStartMinutes: storedDayStart(defaults: defaults))
    }

    // MARK: Naming a day

    /// The `DayKey` of the day `moment` falls in.
    func dayKey(for moment: Date) -> String {
        DayKey.string(for: namedDate(for: moment), calendar: calendar)
    }

    /// The calendar date the day `moment` falls in is named for, as that
    /// date's midnight. Use it to show the day's date or weekday.
    func namedDate(for moment: Date) -> Date {
        let midnight = calendar.startOfDay(for: moment)
        guard dayStartMinutes != 0 else { return midnight }
        let parts = calendar.dateComponents([.hour, .minute], from: moment)
        let minutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        var shift = 0
        if startsBeforeNoon {
            if minutes < dayStartMinutes { shift = -1 }
        } else if minutes >= dayStartMinutes {
            shift = 1
        }
        var named = adding(shift, to: midnight)
        // A clock time can repeat or be skipped on the days the clocks
        // change, so check against the day's real start and end.
        if moment < start(ofNamed: named) {
            named = adding(-1, to: named)
        } else if moment >= start(ofNamed: adding(1, to: named)) {
            named = adding(1, to: named)
        }
        return named
    }

    /// The `Calendar` weekday number (1 = Sunday ... 7 = Saturday) of the
    /// day `moment` falls in.
    func weekday(of moment: Date) -> Int {
        calendar.component(.weekday, from: namedDate(for: moment))
    }

    // MARK: Start and end

    /// The moment the day `moment` falls in starts.
    func startOfDay(for moment: Date) -> Date {
        guard dayStartMinutes != 0 else { return calendar.startOfDay(for: moment) }
        return start(ofNamed: namedDate(for: moment))
    }

    /// The moment the day `moment` falls in ends, which is when the next
    /// day starts.
    func endOfDay(for moment: Date) -> Date {
        start(ofNamed: adding(1, to: namedDate(for: moment)))
    }

    /// The moment the day a `DayKey` names starts, or nil if `day` is not a
    /// valid `DayKey`.
    func start(ofDay day: String) -> Date? {
        guard let named = Self.namedDate(ofDay: day, calendar: calendar) else { return nil }
        return dayStartMinutes == 0 ? named : start(ofNamed: named)
    }

    /// The moment the day a `DayKey` names ends, or nil if `day` is not a
    /// valid `DayKey`.
    func end(ofDay day: String) -> Date? {
        guard let named = Self.namedDate(ofDay: day, calendar: calendar) else { return nil }
        return start(ofNamed: adding(1, to: named))
    }

    // MARK: Days before and after

    /// The start of the day `days` days after the one `moment` falls in;
    /// negative `days` go back.
    func startOfDay(_ moment: Date, plus days: Int) -> Date {
        start(ofNamed: adding(days, to: namedDate(for: moment)))
    }

    /// The `DayKey` `days` days after `day`, or nil if `day` is not a valid
    /// `DayKey`.
    func day(_ day: String, plus days: Int) -> String? {
        guard let named = Self.namedDate(ofDay: day, calendar: calendar) else { return nil }
        return DayKey.string(for: adding(days, to: named), calendar: calendar)
    }

    /// The `DayKey` of the day before the one `moment` falls in.
    func dayKey(before moment: Date) -> String {
        DayKey.string(for: adding(-1, to: namedDate(for: moment)), calendar: calendar)
    }

    /// The start of each of the seven days in the calendar week the day
    /// `moment` falls in is named in, first day first.
    func weekDays(of moment: Date) -> [Date] {
        weekNamedDates(of: moment).map(start(ofNamed:))
    }

    /// The `DayKey` of each of the seven days in the calendar week the day
    /// `moment` falls in is named in, first day first.
    func weekDayKeys(of moment: Date) -> [String] {
        weekNamedDates(of: moment).map { DayKey.string(for: $0, calendar: calendar) }
    }

    // MARK: Clock times

    /// How many minutes after the day's start the clock time `minutes`
    /// (minutes after midnight) comes, from 0 to 1439. Clock times within a
    /// day are ordered and compared by this.
    func minutesSinceStart(ofClockTime minutes: Int) -> Int {
        ((minutes - dayStartMinutes) % Self.minutesPerDay + Self.minutesPerDay) % Self.minutesPerDay
    }

    /// How many minutes after the start of its day `moment` comes on the
    /// clock, seconds included.
    func minutesSinceStart(of moment: Date) -> Double {
        let parts = calendar.dateComponents([.hour, .minute, .second], from: moment)
        let clock = Double((parts.hour ?? 0) * 60 + (parts.minute ?? 0)) + Double(parts.second ?? 0) / 60
        let minutes = clock - Double(dayStartMinutes)
        return minutes < 0 ? minutes + Double(Self.minutesPerDay) : minutes
    }

    /// The real date of the clock time `minutes` (minutes after midnight)
    /// within the day `moment` falls in. With a 7:30 PM start, 9:00 PM on
    /// Thursday's day is Wednesday evening and 7:00 AM is Thursday morning.
    func date(ofClockTime minutes: Int, inDayOf moment: Date) -> Date? {
        guard minutes >= 0 else { return nil }
        return date(minutesAfterStart: minutesSinceStart(ofClockTime: minutes), inDayOf: moment)
    }

    /// The real date `minutes` after the start of the day `moment` falls
    /// in, counted on the clock rather than by adding minutes, so 8:00 AM
    /// stays 8:00 AM on a day the clocks change. Minutes past 24 hours fall
    /// on the following days. A time inside the hour skipped in spring moves
    /// to the next valid time; a time in the hour repeated in autumn is its
    /// first occurrence. Nil for negative minutes.
    func date(minutesAfterStart minutes: Int, inDayOf moment: Date) -> Date? {
        guard minutes >= 0 else { return nil }
        return Self.clockTime(dayStartMinutes + minutes, on: firstCalendarDate(ofNamed: namedDate(for: moment)), calendar: calendar)
    }

    /// The clock time `minutes` after midnight on the calendar date starting
    /// at `midnight`. Minutes past 24 hours fall on the following dates.
    static func clockTime(_ minutes: Int, on midnight: Date, calendar: Calendar) -> Date? {
        guard minutes >= 0 else { return nil }
        let dayOffset = minutes / minutesPerDay
        let clock = minutes % minutesPerDay
        guard let date = calendar.date(byAdding: .day, value: dayOffset, to: midnight) else { return nil }
        return calendar.date(
            bySettingHour: clock / 60,
            minute: clock % 60,
            second: 0,
            of: date,
            matchingPolicy: .nextTime,
            repeatedTimePolicy: .first,
            direction: .forward
        )
    }

    /// A clock time, minutes after midnight, as the app writes it: "7:30 PM",
    /// "12:00 AM". The app is written in English, so this is too.
    static func clockText(_ minutes: Int) -> String {
        let clock = ((minutes % minutesPerDay) + minutesPerDay) % minutesPerDay
        let hour = clock / 60
        let twelveHour = hour % 12 == 0 ? 12 : hour % 12
        let minute = clock % 60
        return "\(twelveHour):\(minute < 10 ? "0" : "")\(minute) \(hour < 12 ? "AM" : "PM")"
    }

    // MARK: Helpers

    /// The midnight of the calendar date a `DayKey` names.
    static func namedDate(ofDay day: String, calendar: Calendar) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// Whether a day starts on the calendar date it is named for. A day that
    /// starts at noon or later starts the evening before.
    private var startsBeforeNoon: Bool { dayStartMinutes < Self.minutesPerDay / 2 }

    /// The calendar date, as its midnight, on which the day named for
    /// `named` starts.
    private func firstCalendarDate(ofNamed named: Date) -> Date {
        startsBeforeNoon ? named : adding(-1, to: named)
    }

    /// The moment the day named for the calendar date at `named` starts.
    private func start(ofNamed named: Date) -> Date {
        guard dayStartMinutes != 0 else { return named }
        return Self.clockTime(dayStartMinutes, on: firstCalendarDate(ofNamed: named), calendar: calendar) ?? named
    }

    /// The midnight `days` calendar days after the midnight `midnight`.
    ///
    /// A "midnight" is the real start of its date: 1:00 AM where the clocks
    /// go forward at midnight. Counting on from that date keeps 1:00 AM, so
    /// the result is moved to its own date's start.
    private func adding(_ days: Int, to midnight: Date) -> Date {
        guard days != 0 else { return midnight }
        guard let date = calendar.date(byAdding: .day, value: days, to: midnight) else { return midnight }
        return calendar.startOfDay(for: date)
    }

    /// The midnight of each of the seven calendar dates in the calendar week
    /// the day `moment` falls in is named in.
    private func weekNamedDates(of moment: Date) -> [Date] {
        let named = namedDate(for: moment)
        guard let week = calendar.dateInterval(of: .weekOfYear, for: named) else { return [named] }
        return (0..<7).map { adding($0, to: week.start) }
    }
}
