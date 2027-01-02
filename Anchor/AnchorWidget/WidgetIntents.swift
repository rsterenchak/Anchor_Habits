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
//  Before anything else, each intent has the reloads leave the account unread
//  for a moment, so the one that shows the tap does not wait on the network.
//
//  Then each intent that writes asks the lock (`WidgetLock`). While the
//  buttons are locked the tap only unlocks them: nothing is written, no
//  reminder is touched and nothing is sent. The Lock Screen's check does not
//  ask, because iOS already holds it until the phone is unlocked.
//
//  After its write, each intent brings the pending reminders in line with what
//  it wrote, through the same store, before it returns. It never asks for
//  notification permission, so the widget never shows the prompt, and the
//  refresh does nothing when notifications are not authorized.
//
//  Last, each intent sends what it changed to the account, if the phone is
//  signed in to one. It comes last because it waits on the network.
//

import AppIntents
import Foundation
import WidgetKit

extension AuthClient {
    /// The widget's one client. Make no other in the widget: its callers share
    /// one refresh. The app ends sessions; this client never does.
    static let widget = AuthClient(
        config: .live,
        transport: URLSessionTransport(),
        store: KeychainSessionStore(),
        endsSessions: false
    )
}

extension WidgetUpload {
    /// The widget's one upload.
    static let shared = WidgetUpload(
        client: .widget,
        config: .live,
        transport: URLSessionTransport(),
        defaults: UserDefaults(suiteName: OwnerID.appGroup) ?? .standard
    )
}

extension WidgetDownload {
    /// The widget's one download.
    static let shared = WidgetDownload(
        client: .widget,
        config: .live,
        transport: URLSessionTransport(),
        defaults: UserDefaults(suiteName: OwnerID.appGroup) ?? .standard
    )
}

extension WidgetLock {
    /// Whether a tap now may do what its button says. When it may not, the
    /// tap has unlocked the buttons, and every face is redrawn to show it.
    static func letsTapThrough() -> Bool {
        if passes(at: .now) { return true }
        WidgetCenter.shared.reloadAllTimelines()
        return false
    }
}

/// Every button of a locked face: unlocks the buttons for one minute and
/// writes no habit.
struct UnlockWidgetIntent: AppIntent {
    static var title: LocalizedStringResource { "Unlock Widget Buttons" }
    static var isDiscoverable: Bool { false }

    @MainActor
    func perform() async throws -> some IntentResult {
        WidgetDownload.shared.holdOffForTap()
        WidgetLock.unlock(at: .now)
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

/// The Done button: checks off one habit for today.
struct CheckOffIntent: AppIntent {
    static var title: LocalizedStringResource { "Mark Habit Done" }
    static var isDiscoverable: Bool { false }

    /// The habit the widget was showing when the button was tapped.
    @Parameter(title: "Habit ID")
    var habitID: String

    /// True on the Lock Screen's wide face, whose button is never locked.
    @Parameter(title: "Skips Widget Lock", default: false)
    var skipsLock: Bool

    init() {}

    init(habitID: UUID, skipsLock: Bool = false) {
        self.habitID = habitID.uuidString
        self.skipsLock = skipsLock
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        WidgetDownload.shared.holdOffForTap()
        guard skipsLock || WidgetLock.letsTapThrough() else { return .result() }
        guard let id = UUID(uuidString: habitID) else { return .result() }
        let store = AnchorStore(container: try AnchorPersistence.makeContainer())
        let now = Date.now
        try store.checkOff(habitID: id, at: now)
        WidgetCenter.shared.reloadAllTimelines()
        await ReminderScheduler.clearDelivered(habitID: id, day: store.dayKey(for: now))
        await ReminderScheduler.refreshAndWait(store: store, askPermission: false)
        await WidgetUpload.shared.send(from: store, changedSince: now)
        return .result()
    }
}

/// The routine face's skip button: moves the widget on to the next habit for
/// the rest of the day. The habit is not checked off. It takes the habit on
/// screen, so a second tap before the widget has redrawn skips nothing more.
struct SkipHabitIntent: AppIntent {
    static var title: LocalizedStringResource { "Skip Habit Today" }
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
        WidgetDownload.shared.holdOffForTap()
        guard WidgetLock.letsTapThrough() else { return .result() }
        guard let id = UUID(uuidString: habitID) else { return .result() }
        let store = AnchorStore(container: try AnchorPersistence.makeContainer())
        let now = Date.now
        try store.skip(habitID: id, at: now)
        WidgetCenter.shared.reloadAllTimelines()
        await ReminderScheduler.clearDelivered(habitID: id, day: store.dayKey(for: now))
        await ReminderScheduler.refreshAndWait(store: store, askPermission: false)
        // Sends the skip, and what an earlier tap could not send.
        await WidgetUpload.shared.send(from: store, changedSince: now)
        return .result()
    }
}

/// The Undo button: takes back today's most recent check-off, or on a routine
/// day the most recent skip when that is later. It takes back only the one its
/// chip named, so a second tap before the widget has redrawn takes back
/// nothing more.
struct UndoCheckOffIntent: AppIntent {
    static var title: LocalizedStringResource { "Undo Last Check-Off" }
    static var isDiscoverable: Bool { false }

    /// The check-off or skip the chip named when it was tapped. Empty on a
    /// chip drawn before the intent carried it, which takes back the latest.
    @Parameter(title: "Act ID", default: "")
    var actID: String

    init() {}

    init(actID: UUID?) {
        self.actID = actID?.uuidString ?? ""
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        WidgetDownload.shared.holdOffForTap()
        guard WidgetLock.letsTapThrough() else { return .result() }
        let store = AnchorStore(container: try AnchorPersistence.makeContainer())
        let now = Date.now
        let undone = try store.undoLatestAct(UUID(uuidString: actID), at: now)
        WidgetCenter.shared.reloadAllTimelines()
        guard undone != nil else { return .result() }
        await ReminderScheduler.refreshAndWait(store: store, askPermission: false)
        await WidgetUpload.shared.send(from: store, changedSince: now)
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
        WidgetDownload.shared.holdOffForTap()
        guard WidgetLock.letsTapThrough() else { return .result() }
        guard let id = UUID(uuidString: habitID) else { return .result() }
        let store = AnchorStore(container: try AnchorPersistence.makeContainer())
        let now = Date.now
        if let habit = try store.habits().first(where: { $0.id == id }),
           let done = try store.liveCompletion(of: habit, on: store.dayKey(for: now)) {
            try store.undo(done, now: now)
        } else {
            try store.checkOff(habitID: id, at: now)
            await ReminderScheduler.clearDelivered(habitID: id, day: store.dayKey(for: now))
        }
        WidgetCenter.shared.reloadAllTimelines()
        await ReminderScheduler.refreshAndWait(store: store, askPermission: false)
        await WidgetUpload.shared.send(from: store, changedSince: now)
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
        WidgetDownload.shared.holdOffForTap()
        guard WidgetLock.letsTapThrough() else { return .result() }
        guard let dayType = DayType(rawValue: dayType) else { return .result() }
        let store = AnchorStore(container: try AnchorPersistence.makeContainer())
        let now = Date.now
        try store.setDayType(dayType, for: store.dayKey(for: now), now: now)
        WidgetCenter.shared.reloadAllTimelines()
        await ReminderScheduler.refreshAndWait(store: store, askPermission: false)
        await WidgetUpload.shared.send(from: store, changedSince: now)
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
        WidgetDownload.shared.holdOffForTap()
        guard WidgetLock.letsTapThrough() else { return .result() }
        let store = AnchorStore(container: try AnchorPersistence.makeContainer())
        let now = Date.now
        try store.endPause(now: now)
        WidgetCenter.shared.reloadAllTimelines()
        await ReminderScheduler.refreshAndWait(store: store, askPermission: false)
        await WidgetUpload.shared.send(from: store, changedSince: now)
        return .result()
    }
}
