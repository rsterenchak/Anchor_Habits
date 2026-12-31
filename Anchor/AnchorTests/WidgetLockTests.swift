//
//  WidgetLockTests.swift
//  AnchorTests
//
//  The lock on the Home Screen widget's buttons: when a tap may act, when it
//  only unlocks, and when the unlocked minute ends.
//

import Foundation
import Testing
@testable import Anchor

/// Each test gets a UserDefaults suite of its own.
final class WidgetLockTests {
    private let suiteName = "WidgetLockTests-\(UUID().uuidString)"
    private let defaults: UserDefaults
    private let start = Date(timeIntervalSinceReferenceDate: 820_000_000.25)

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suiteName))
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
    }

    /// The time `seconds` after the first tap.
    private func after(_ seconds: TimeInterval) -> Date {
        start.addingTimeInterval(seconds)
    }

    private var storedEnd: Date? {
        defaults.object(forKey: "widgetUnlockedUntil") as? Date
    }

    @Test func nothingStoredIsLocked() {
        #expect(WidgetLock.isOn(defaults: defaults))
        #expect(WidgetLock.isLocked(at: start, defaults: defaults))
        #expect(WidgetLock.relockDate(at: start, defaults: defaults) == nil)
    }

    @Test func firstTapOnlyUnlocksAndTheNextOnePasses() {
        #expect(!WidgetLock.passes(at: start, defaults: defaults))
        #expect(!WidgetLock.isLocked(at: start, defaults: defaults))
        #expect(WidgetLock.passes(at: after(1), defaults: defaults))
        #expect(WidgetLock.passes(at: after(59.9), defaults: defaults))
    }

    @Test func locksAgainAtSixtySeconds() {
        #expect(!WidgetLock.passes(at: start, defaults: defaults))
        #expect(!WidgetLock.isLocked(at: after(59.9), defaults: defaults))
        #expect(WidgetLock.isLocked(at: after(60), defaults: defaults))
        #expect(!WidgetLock.passes(at: after(60), defaults: defaults))
        // That tap began a minute of its own.
        #expect(WidgetLock.passes(at: after(119), defaults: defaults))
    }

    @Test func aTapInsideTheMinuteDoesNotMakeItLonger() {
        #expect(!WidgetLock.passes(at: start, defaults: defaults))
        #expect(WidgetLock.passes(at: after(30), defaults: defaults))
        #expect(storedEnd == after(60))
        #expect(WidgetLock.isLocked(at: after(60), defaults: defaults))
    }

    @Test func anEndMoreThanAMinuteAheadIsLocked() {
        defaults.set(after(61), forKey: "widgetUnlockedUntil")
        #expect(WidgetLock.isLocked(at: start, defaults: defaults))
        #expect(WidgetLock.relockDate(at: start, defaults: defaults) == nil)
        #expect(!WidgetLock.passes(at: start, defaults: defaults))
        #expect(storedEnd == after(60))
    }

    @Test func switchedOffEveryTapPassesAndStoresNothing() {
        WidgetLock.setOn(false, defaults: defaults)
        #expect(!WidgetLock.isOn(defaults: defaults))
        #expect(!WidgetLock.isLocked(at: start, defaults: defaults))
        #expect(WidgetLock.passes(at: start, defaults: defaults))
        #expect(WidgetLock.passes(at: after(3600), defaults: defaults))
        #expect(storedEnd == nil)
    }

    @Test func switchedOnAgainIsLockedEvenInsideTheMinute() {
        #expect(!WidgetLock.passes(at: start, defaults: defaults))
        WidgetLock.setOn(false, defaults: defaults)
        WidgetLock.setOn(true, defaults: defaults)
        #expect(WidgetLock.isOn(defaults: defaults))
        #expect(defaults.object(forKey: "widgetLockOff") == nil)
        #expect(WidgetLock.isLocked(at: after(1), defaults: defaults))
    }

    @Test func relockDateIsTheMinutesEndOnlyWhileUnlocked() {
        WidgetLock.unlock(at: start, defaults: defaults)
        #expect(WidgetLock.relockDate(at: after(10), defaults: defaults) == after(60))
        #expect(WidgetLock.relockDate(at: after(60), defaults: defaults) == nil)

        WidgetLock.setOn(false, defaults: defaults)
        WidgetLock.unlock(at: start, defaults: defaults)
        #expect(WidgetLock.relockDate(at: after(10), defaults: defaults) == nil)
    }
}
