//
//  WidgetIntents.swift
//  AnchorWidget
//
//  The widget's buttons. These intents belong to the widget target only, so
//  the system runs them in the widget's process and never launches the app.
//
//  After a button's intent finishes, the system reloads the widget that was
//  tapped, but not other Anchor widgets on the home screen. Each intent
//  therefore reloads all timelines itself.
//
//  Each intent then brings the pending reminders in line with what it wrote,
//  through the same store, before it returns. It never asks for notification
//  permission, so the widget never shows the prompt, and the refresh does
//  nothing when notifications are not authorized.
//

import AppIntents
import Foundation
import WidgetKit

/// The Done button: checks off one habit for today.
struct CheckOffIntent: AppIntent {
    static var title: LocalizedStringResource { "Mark Habit Done" }
    static var isDiscoverable: Bool { false }

    /// The habit the widget was showing when the button was tapped.
    @Parameter(title: "Habit ID")
    var habitID: String

    init() {}

    init(habitID: UUID) {
        self.habitID = habitID.uuidString
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let id = UUID(uuidString: habitID) else { return .result() }
        let store = AnchorStore(container: try AnchorPersistence.makeContainer())
        let now = Date.now
        try store.checkOff(habitID: id, at: now)
        WidgetCenter.shared.reloadAllTimelines()
        await ReminderScheduler.clearDelivered(habitID: id, day: DayKey.string(for: now, calendar: store.calendar))
        await ReminderScheduler.refreshAndWait(store: store, askPermission: false)
        return .result()
    }
}

/// The Undo button: undoes today's most recent check-off.
struct UndoCheckOffIntent: AppIntent {
    static var title: LocalizedStringResource { "Undo Last Check-Off" }
    static var isDiscoverable: Bool { false }

    @MainActor
    func perform() async throws -> some IntentResult {
        let store = AnchorStore(container: try AnchorPersistence.makeContainer())
        try store.undoMostRecent(on: DayKey.string(for: .now))
        WidgetCenter.shared.reloadAllTimelines()
        await ReminderScheduler.refreshAndWait(store: store, askPermission: false)
        return .result()
    }
}

/// A free-day checklist row: checks the habit off for today, or unchecks it
/// if it is already checked off.
struct ToggleCheckOffIntent: AppIntent {
    static var title: LocalizedStringResource { "Toggle Habit Done" }
    static var isDiscoverable: Bool { false }

    @Parameter(title: "Habit ID")
    var habitID: String

    init() {}

    init(habitID: UUID) {
        self.habitID = habitID.uuidString
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let id = UUID(uuidString: habitID) else { return .result() }
        let store = AnchorStore(container: try AnchorPersistence.makeContainer())
        let now = Date.now
        if let habit = try store.habits().first(where: { $0.id == id }),
           let done = try store.liveCompletion(of: habit, on: DayKey.string(for: now)) {
            try store.undo(done, now: now)
        } else {
            try store.checkOff(habitID: id, at: now)
            await ReminderScheduler.clearDelivered(habitID: id, day: DayKey.string(for: now, calendar: store.calendar))
        }
        WidgetCenter.shared.reloadAllTimelines()
        await ReminderScheduler.refreshAndWait(store: store, askPermission: false)
        return .result()
    }
}

/// The medium widget's switch: makes today a routine day or a free day.
/// Only today changes; the weekday default stays as it is.
struct SetDayTypeIntent: AppIntent {
    static var title: LocalizedStringResource { "Set Today's Day Type" }
    static var isDiscoverable: Bool { false }

    /// A `DayType` raw value.
    @Parameter(title: "Day Type")
    var dayType: String

    init() {}

    init(_ dayType: DayType) {
        self.dayType = dayType.rawValue
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let dayType = DayType(rawValue: dayType) else { return .result() }
        let store = AnchorStore(container: try AnchorPersistence.makeContainer())
        try store.setDayType(dayType, for: DayKey.string(for: .now))
        WidgetCenter.shared.reloadAllTimelines()
        await ReminderScheduler.refreshAndWait(store: store, askPermission: false)
        return .result()
    }
}

/// The paused face's "End pause now" button: ends the live pause so today is
/// the first day back.
struct EndPauseIntent: AppIntent {
    static var title: LocalizedStringResource { "End Pause Now" }
    static var isDiscoverable: Bool { false }

    @MainActor
    func perform() async throws -> some IntentResult {
        let store = AnchorStore(container: try AnchorPersistence.makeContainer())
        try store.endPause(now: .now)
        WidgetCenter.shared.reloadAllTimelines()
        await ReminderScheduler.refreshAndWait(store: store, askPermission: false)
        return .result()
    }
}
