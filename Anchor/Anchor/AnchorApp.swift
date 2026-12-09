//
//  AnchorApp.swift
//  Anchor
//
//  Created by Robert Sterenchak on 12/6/26.
//

import SwiftUI
import SwiftData
import UserNotifications

@main
struct AnchorApp: App {
    /// The on-disk store in the App Group, opened once at launch.
    private let store: AnchorStore?
    private let storeError: String?
    /// Held here because the notification center keeps only a weak reference.
    private let banners = ForegroundBanners()

    init() {
        UNUserNotificationCenter.current().delegate = banners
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

/// Shows reminders as banners while the app is open too; by default the
/// system shows nothing for an app in the foreground.
final class ForegroundBanners: NSObject, UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}
