//
//  Habit.swift
//  Shared (Anchor app and AnchorWidgetExtension)
//

import Foundation
import SwiftData

/// Something to do, attached to an anchor, done or not done.
///
/// Streaks, percentages and other stats are derived from `completions`; none
/// are stored here.
@Model
nonisolated final class Habit: SyncedRecord {
    @Attribute(.unique) var id: UUID
    var ownerID: UUID
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?

    var name: String
    /// Why the habit matters, in the user's words. Nil means no reason.
    var why: String?

    // Schedule, stored flat. Use `schedule` to read or write it as one value.
    var scheduleKindRaw: String
    /// `Calendar` weekday numbers (1 = Sunday ... 7 = Saturday) for "Certain days".
    var weekdays: [Int]
    /// Weekly target for "Times a week".
    var timesPerWeek: Int?

    /// When on, a free day neither shows the habit nor counts against it.
    var skipOnFreeDays: Bool

    /// The moment this habit attaches to.
    var anchor: HabitAnchor?
    /// "Remind at", as minutes after local midnight.
    var reminderMinutes: Int?

    /// The second-chance slot's anchor.
    var secondChanceAnchor: HabitAnchor?
    /// The second-chance slot's time, as minutes after local midnight. Nil means no second chance.
    var secondChanceMinutes: Int?

    /// When the habit's time window closes, as minutes after local midnight. Nil means no window.
    var windowEndMinutes: Int?

    var reminderLevelRaw: String

    /// Where the habit comes in the routine, lowest first. Every habit stored
    /// before the order could be set has 0, so those tie and fall back to
    /// anchor order; see `inRoutineOrder(_:)`.
    var routineOrder: Int = 0

    /// The rules this habit was lived under before its schedule or "Skip on
    /// free days" changed, as the JSON of a list of `PastRule`, oldest first.
    /// Empty when neither ever changed. Read it through `rule(on:)`.
    var pastRules: String = ""

    /// `pastRules` as it was last read, with the text it was read from, so
    /// the stats do not parse it again for every day. Not stored.
    @Transient
    private var readPastRules: (text: String, rules: [PastRule]?)? = nil

    @Relationship(deleteRule: .cascade, inverse: \Completion.habit)
    var completions: [Completion] = []

    init(
        name: String,
        why: String? = nil,
        schedule: HabitSchedule = .daily,
        skipOnFreeDays: Bool = false,
        anchor: HabitAnchor? = nil,
        reminderMinutes: Int? = nil,
        secondChanceAnchor: HabitAnchor? = nil,
        secondChanceMinutes: Int? = nil,
        windowEndMinutes: Int? = nil,
        reminderLevel: ReminderLevel = .gentle,
        ownerID: UUID,
        id: UUID = UUID(),
        now: Date = .now
    ) {
        self.id = id
        self.ownerID = ownerID
        self.createdAt = now
        self.updatedAt = now
        self.deletedAt = nil
        self.name = name
        self.why = Habit.normalizedWhy(why)
        self.scheduleKindRaw = ScheduleKind.daily.rawValue
        self.weekdays = []
        self.timesPerWeek = nil
        self.skipOnFreeDays = skipOnFreeDays
        self.anchor = anchor
        self.reminderMinutes = reminderMinutes
        self.secondChanceAnchor = secondChanceAnchor
        self.secondChanceMinutes = secondChanceMinutes
        self.windowEndMinutes = windowEndMinutes
        self.reminderLevelRaw = reminderLevel.rawValue
        self.schedule = schedule
    }

    var schedule: HabitSchedule {
        get { HabitSchedule(kindRaw: scheduleKindRaw, weekdays: weekdays, timesPerWeek: timesPerWeek) }
        set {
            switch newValue {
            case .daily:
                scheduleKindRaw = ScheduleKind.daily.rawValue
                weekdays = []
                timesPerWeek = nil
            case .weekdays(let days):
                scheduleKindRaw = ScheduleKind.weekdays.rawValue
                weekdays = days.sorted()
                timesPerWeek = nil
            case .timesPerWeek(let count):
                scheduleKindRaw = ScheduleKind.timesPerWeek.rawValue
                weekdays = []
                timesPerWeek = count
            }
        }
    }

    // MARK: Rules

    /// The rule this habit follows on the day with this `DayKey` string: of
    /// the kept rules that hold for the day, the one that ended first,
    /// otherwise the present schedule and "Skip on free days".
    func rule(on day: String) -> HabitRule {
        // `DayKey` strings sort in date order.
        let kept = keptRules?.filter { $0.before > day }.min { $0.before < $1.before }
        return kept?.rule ?? HabitRule(schedule: schedule, skipOnFreeDays: skipOnFreeDays)
    }

    /// Keeps the rule the days before `today`, a `DayKey` string, were lived
    /// under, so a change to `new` counts from `today` on. Call it before the
    /// new values are set.
    ///
    /// Several changes in one day keep only the rule from before the first,
    /// and changing back the same day keeps nothing. A `pastRules` that
    /// cannot be read is left as it is.
    func keepRule(before today: String, changingTo new: HabitRule) throws {
        guard new != HabitRule(schedule: schedule, skipOnFreeDays: skipOnFreeDays), var kept = keptRules else { return }
        // Yesterday's rule. One that ends after today can only come from a
        // clock or a day start that has moved back since.
        var past = kept.filter { $0.before >= today }.min { $0.before < $1.before } ?? PastRule(
            before: today,
            kind: scheduleKindRaw,
            weekdays: weekdays,
            timesPerWeek: timesPerWeek,
            skipOnFreeDays: skipOnFreeDays
        )
        past.before = today
        kept.removeAll { $0.before >= today }
        if past.rule != new { kept.append(past) }
        pastRules = try PastRule.text(for: kept)
    }

    /// The rules in `pastRules`, or nil when it cannot be read.
    private var keptRules: [PastRule]? {
        let text = pastRules
        if text.isEmpty { return [] }
        if let read = readPastRules, read.text == text { return read.rules }
        let rules = PastRule.list(from: text)
        readPastRules = (text, rules)
        return rules
    }

    // MARK: Values

    /// The longest reason a habit keeps.
    static let whyLimit = 120

    /// A reason as it is stored: trimmed, cut to `whyLimit` characters, and
    /// nil when nothing is left.
    static func normalizedWhy(_ why: String?) -> String? {
        let trimmed = String((why ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(whyLimit))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// `habits` in routine order, the one order the app, the widget and the
    /// reminders use: by `routineOrder`, then by the anchor's `sortOrder` with
    /// habits that have no anchor after those that do, then by `createdAt`.
    /// Habits that tie on all three keep the order they were given in.
    static func inRoutineOrder(_ habits: [Habit]) -> [Habit] {
        habits.enumerated()
            .sorted { lhs, rhs in
                let left = lhs.element
                let right = rhs.element
                return (left.routineOrder, left.anchor?.sortOrder ?? Int.max, left.createdAt, lhs.offset)
                    < (right.routineOrder, right.anchor?.sortOrder ?? Int.max, right.createdAt, rhs.offset)
            }
            .map(\.element)
    }

    var reminderLevel: ReminderLevel {
        get { ReminderLevel(rawValue: reminderLevelRaw) ?? .gentle }
        set { reminderLevelRaw = newValue.rawValue }
    }
}

/// What decides the days a habit is due on.
nonisolated struct HabitRule: Equatable, Sendable {
    let schedule: HabitSchedule
    let skipOnFreeDays: Bool

    /// Whether the habit has a weekly target instead of days it is owed on.
    var isTimesPerWeek: Bool {
        if case .timesPerWeek = schedule { return true }
        return false
    }
}

/// A rule a habit no longer follows, as `Habit.pastRules` keeps it. The
/// property names are the keys of the stored JSON.
nonisolated struct PastRule: Codable, Equatable, Sendable {
    /// The `DayKey` of the day the next rule began. This one holds for the
    /// days before it, back to the `before` of the rule kept ahead of it.
    var before: String
    /// The raw value of a `ScheduleKind`, as `Habit.scheduleKindRaw` had it.
    var kind: String
    var weekdays: [Int]
    var timesPerWeek: Int?
    var skipOnFreeDays: Bool

    var rule: HabitRule {
        HabitRule(
            schedule: HabitSchedule(kindRaw: kind, weekdays: weekdays, timesPerWeek: timesPerWeek),
            skipOnFreeDays: skipOnFreeDays
        )
    }

    /// `rules` as `Habit.pastRules` stores them: empty for none.
    static func text(for rules: [PastRule]) throws -> String {
        guard !rules.isEmpty else { return "" }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return String(decoding: try encoder.encode(rules), as: UTF8.self)
    }

    /// The rules `text(for:)` wrote, or nil when `text` is not such a list.
    static func list(from text: String) -> [PastRule]? {
        try? JSONDecoder().decode([PastRule].self, from: Data(text.utf8))
    }
}

private nonisolated extension HabitSchedule {
    /// The schedule in the flat fields `Habit` and `PastRule` store. A kind
    /// this build does not know reads as every day.
    init(kindRaw: String, weekdays: [Int], timesPerWeek: Int?) {
        switch ScheduleKind(rawValue: kindRaw) ?? .daily {
        case .daily: self = .daily
        case .weekdays: self = .weekdays(Set(weekdays))
        case .timesPerWeek: self = .timesPerWeek(timesPerWeek ?? 1)
        }
    }
}
