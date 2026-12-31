//
//  WidgetLock.swift
//  Shared (Anchor app and AnchorWidgetExtension)
//
//  The lock on the Home Screen widget's buttons. While it is locked, a tap
//  only unlocks the buttons for one minute, so a stray tap changes nothing.
//  It is not a security lock: anyone holding the unlocked phone can unlock it.
//
//  The minute is held by the tap, not by a redraw: iOS can redraw the widget
//  late, so each button's intent asks `passes(at:)` before it writes.
//
//  The lock is this phone's own setting. It is not in the export file and is
//  not sent to the account.
//

import Foundation

nonisolated enum WidgetLock {
    /// How long one tap unlocks the buttons for.
    static let unlockedTime: TimeInterval = 60

    /// True only when the lock was switched off, so a phone with nothing
    /// stored is locked.
    private static let offKey = "widgetLockOff"
    /// When the unlocked minute ends.
    private static let unlockedUntilKey = "widgetUnlockedUntil"

    // MARK: The setting

    static func isOn(defaults: UserDefaults? = UserDefaults(suiteName: OwnerID.appGroup)) -> Bool {
        !(defaults ?? .standard).bool(forKey: offKey)
    }

    /// Also ends an unlocked minute, so switching the lock on locks at once.
    static func setOn(_ isOn: Bool, defaults: UserDefaults? = UserDefaults(suiteName: OwnerID.appGroup)) {
        let defaults = defaults ?? .standard
        if isOn {
            defaults.removeObject(forKey: offKey)
        } else {
            defaults.set(true, forKey: offKey)
        }
        defaults.removeObject(forKey: unlockedUntilKey)
    }

    // MARK: The unlocked minute

    /// Whether a tap at `date` would only unlock.
    static func isLocked(
        at date: Date,
        defaults: UserDefaults? = UserDefaults(suiteName: OwnerID.appGroup)
    ) -> Bool {
        isOn(defaults: defaults) && unlockedEnd(at: date, defaults: defaults) == nil
    }

    /// When buttons that are unlocked at `date` lock again. Nil when they are
    /// locked already or the lock is off.
    static func relockDate(
        at date: Date,
        defaults: UserDefaults? = UserDefaults(suiteName: OwnerID.appGroup)
    ) -> Date? {
        isOn(defaults: defaults) ? unlockedEnd(at: date, defaults: defaults) : nil
    }

    /// Unlocks the buttons for one minute from `date`.
    static func unlock(at date: Date, defaults: UserDefaults? = UserDefaults(suiteName: OwnerID.appGroup)) {
        (defaults ?? .standard).set(date.addingTimeInterval(unlockedTime), forKey: unlockedUntilKey)
    }

    /// Whether a tap at `date` may do what its button says. When it may not,
    /// the tap unlocks the buttons instead. A tap that may does not make the
    /// minute longer.
    static func passes(
        at date: Date,
        defaults: UserDefaults? = UserDefaults(suiteName: OwnerID.appGroup)
    ) -> Bool {
        guard isLocked(at: date, defaults: defaults) else { return true }
        unlock(at: date, defaults: defaults)
        return false
    }

    /// The stored end of the minute when `date` falls inside that minute. An
    /// end further ahead than one minute was stored before the clock was set
    /// back, and counts as locked.
    private static func unlockedEnd(at date: Date, defaults: UserDefaults?) -> Date? {
        guard let end = (defaults ?? .standard).object(forKey: unlockedUntilKey) as? Date,
              end > date, end <= date.addingTimeInterval(unlockedTime) else { return nil }
        return end
    }
}
