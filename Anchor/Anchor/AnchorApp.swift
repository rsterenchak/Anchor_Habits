//
//  AnchorApp.swift
//  Anchor
//
//  Created by Robert Sterenchak on 12/6/26.
//

import SwiftUI
import SwiftData
import UserNotifications
import WidgetKit

@main
struct AnchorApp: App {
    /// The on-disk store in the App Group, opened once at launch.
    private let store: AnchorStore?
    private let storeError: String?
    /// Held here because the notification center keeps only a weak reference.
    private let notifications = NotificationDelegate()

    init() {
        let center = UNUserNotificationCenter.current()
        center.delegate = notifications
        center.setNotificationCategories(ReminderActions.categories)
        do {
            store = AnchorStore(container: try AnchorPersistence.makeContainer())
            storeError = nil
        } catch {
            store = nil
            storeError = error.localizedDescription
        }
    }

    var body: some Scene {
        WindowGroup {
            if let store {
                ContentView(store: store)
            } else {
                Text("Could not open the habit store. \(storeError ?? "")")
                    .padding()
            }
        }
    }
}

/// Shows reminders as banners while the app is open too, since by default
/// the system shows nothing for an app in the foreground, and answers a
/// reminder's buttons and taps.
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    /// The system suspends the app once the handler is called, so it is called
    /// only after the action and what follows it have finished: the reminder
    /// refresh, the day's backup and the sync.
    ///
    /// Do not turn this into the `async` form. Swift then calls the handler
    /// itself, from a background thread, and with the app in the background
    /// UIKit takes its screenshot in the handler and crashes off the main
    /// thread.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let actionIdentifier = response.actionIdentifier
        var userInfo: [String: String] = [:]
        for (key, value) in response.notification.request.content.userInfo {
            if let key = key as? String, let value = value as? String {
                userInfo[key] = value
            }
        }
        Self.carryOut({ [userInfo] in
            await ReminderResponder.handle(
                ReminderActions.response(actionIdentifier: actionIdentifier, userInfo: userInfo, now: .now, clock: .current())
            )
        }, then: completionHandler)
    }

    /// Does the work, then calls the handler once, on the main thread.
    nonisolated static func carryOut(
        _ work: @escaping @MainActor @Sendable () async -> Void,
        then completionHandler: @escaping () -> Void
    ) {
        Task { @MainActor in
            await work()
            completionHandler()
        }
    }
}

/// Carries out a reminder's buttons and taps in the app's process.
@MainActor
enum ReminderResponder {
    /// Set by a tap that arrives before the tabs are on screen, as on a cold
    /// launch, so `ContentView` opens on Today when it appears.
    static var wantsToday = false

    static func handle(_ response: ReminderResponse) async {
        switch response {
        case .ignore:
            return
        case .openToday:
            wantsToday = true
            NotificationCenter.default.post(name: ReminderActions.openToday, object: nil)
        case let .done(habitID, day, checkOff):
            // A new container, so the write lands on what is on disk now,
            // including the widget's check-offs.
            guard let store = try? AnchorStore(container: AnchorPersistence.makeContainer()) else { return }
            if checkOff {
                _ = try? store.checkOff(habitID: habitID)
            }
            await ReminderScheduler.clearDelivered(habitID: habitID, day: day)
            WidgetCenter.shared.reloadAllTimelines()
            NotificationCenter.default.post(name: ReminderActions.storeDidChange, object: nil)
            await ReminderScheduler.refreshAndWait(store: store)
            await BackupFolder.backUpIfDue(store: store)
            await SyncUploader.shared.sync(from: store, within: SyncUploader.reminderLimit)
        case let .snooze(habitID, day, kind, date):
            guard let store = try? AnchorStore(container: AnchorPersistence.makeContainer()) else { return }
            if let date, let habit = try? store.habits().first(where: { $0.id == habitID }) {
                await ReminderScheduler.add(
                    ReminderActions.snoozeRequest(habit: habit, day: day, snoozedKind: kind, at: date, calendar: store.calendar)
                )
            }
            await ReminderScheduler.refreshAndWait(store: store)
            await BackupFolder.backUpIfDue(store: store)
            await SyncUploader.shared.sync(from: store, within: SyncUploader.reminderLimit)
        case let .addPauseDay(lastDay):
            guard let store = try? AnchorStore(container: AnchorPersistence.makeContainer()),
                  (try? ReminderActions.addPauseDay(store: store, lastDay: lastDay)) == true else { return }
            WidgetCenter.shared.reloadAllTimelines()
            NotificationCenter.default.post(name: ReminderActions.storeDidChange, object: nil)
            await ReminderScheduler.refreshAndWait(store: store)
            await BackupFolder.backUpIfDue(store: store)
            await SyncUploader.shared.sync(from: store, within: SyncUploader.reminderLimit)
        }
    }
}
