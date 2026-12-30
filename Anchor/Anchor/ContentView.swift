//
//  ContentView.swift
//  Anchor
//
//  Created by Robert Sterenchak on 12/6/26.
//
//  The app's three tabs: Today, Stats and Habits. The app opens on Stats.
//

import SwiftUI
import SwiftData
import UIKit

/// The app's tabs.
private enum AppTab: Hashable {
    case today
    case stats
    case habits
}

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab: AppTab = .stats
    @State private var store: AnchorStore
    @State private var today = DayClock.current().dayKey(for: .now)
    @State private var hasLeftForeground = false
    @State private var reloadError: String?
    /// Held here, with its sheet, because the tabs are rebuilt each time the
    /// app returns to the foreground, as it does from reading the code in Mail.
    @State private var account: AccountModel
    /// What the habit editor is open on, held here for the same reason, so
    /// that what is typed in it stays while the tabs behind it are rebuilt.
    @State private var editing: EditorTarget?
    /// How many times the habit editor has saved or deleted.
    @State private var editorChanges = 0

    init(store: AnchorStore, account: AccountModel? = nil) {
        _store = State(initialValue: store)
        _account = State(initialValue: account ?? AccountModel(client: .shared))
    }

    var body: some View {
        VStack(spacing: 0) {
            if let reloadError {
                Text(reloadError)
                    .font(.system(size: 13))
                    .foregroundStyle(AppColor.secondary)
                    .padding()
            }
            TabView(selection: $tab) {
                // A new store means a new context, so each tab is rebuilt and
                // reads again.
                TodayView(store: store, day: today)
                    .id(ObjectIdentifier(store))
                    .tabItem { Label("Today", systemImage: "checkmark.circle") }
                    .tag(AppTab.today)
                    .toolbarBackground(AppColor.background, for: .tabBar)
                    .toolbarBackground(.visible, for: .tabBar)
                StatsView(store: store, day: today)
                    .id(ObjectIdentifier(store))
                    .tabItem { Label("Stats", systemImage: "chart.bar") }
                    .tag(AppTab.stats)
                    .toolbarBackground(AppColor.background, for: .tabBar)
                    .toolbarBackground(.visible, for: .tabBar)
                HabitsView(
                    store: store,
                    day: today,
                    account: account,
                    reloadStore: { reloadFromDisk() },
                    openEditor: { editing = $0 },
                    editorChanges: editorChanges
                )
                    .id(ObjectIdentifier(store))
                    .tabItem { Label("Habits", systemImage: "list.bullet") }
                    .tag(AppTab.habits)
                    .toolbarBackground(AppColor.background, for: .tabBar)
                    .toolbarBackground(.visible, for: .tabBar)
            }
            .tint(AppColor.accent)
        }
        .background(AppColor.background)
        // The app is dark graphite whatever the system setting.
        .preferredColorScheme(.dark)
        .sheet(isPresented: $account.isSheetShown) {
            AccountSheet(account: account) { await SyncUploader.shared.syncNow(from: store) }
        }
        .sheet(item: $editing) { target in
            HabitEditorView(store: store, habitID: target.habitID) { editorChanges += 1 }
        }
        .task {
            ReminderScheduler.refresh(store: store)
            await BackupFolder.backUpIfDue(store: store)
            await SyncUploader.shared.sync(from: store)
        }
        .onChange(of: account.signIns) {
            Task { await SyncUploader.shared.sync(from: store) }
        }
        // The Account row and its sheet both show the model.
        .onReceive(NotificationCenter.default.publisher(for: SyncState.didChange)) { _ in
            Task { await account.refresh() }
        }
        .onAppear {
            AutoSync.shared.store = store
            if ReminderResponder.wantsToday {
                ReminderResponder.wantsToday = false
                tab = .today
            }
        }
        // A tapped reminder opens on Today.
        .onReceive(NotificationCenter.default.publisher(for: ReminderActions.openToday)) { _ in
            ReminderResponder.wantsToday = false
            tab = .today
        }
        // A reminder's Done button wrote to the store from a container of its own.
        .onReceive(NotificationCenter.default.publisher(for: ReminderActions.storeDidChange)) { _ in
            reloadFromDisk()
        }
        // A sync took changes from the account, and uploads after them itself.
        .onReceive(NotificationCenter.default.publisher(for: SyncUploader.storeDidChange)) { _ in
            reloadFromDisk(syncs: false)
        }
        .onChange(of: scenePhase) { old, new in
            if old == .active {
                hasLeftForeground = true
            }
            if new == .active, hasLeftForeground {
                hasLeftForeground = false
                reloadFromDisk()
            }
            if new == .background {
                syncOnLeaving()
            }
        }
    }

    /// Syncs what was changed just before the app was left. The system
    /// suspends the app within seconds unless a background task is open.
    private func syncOnLeaving() {
        let background = BackgroundTask(name: "Sync on leaving")
        Task {
            await AutoSync.shared.appLeft()
            background.end()
        }
    }

    /// Runs each time the app returns to the foreground, after the day-start
    /// time is saved, so the new store's clock uses it, and after a download
    /// changed the store, which must not start another sync.
    ///
    /// The widget writes to the store from its own process, and this
    /// process's context is not told. Opening a new container, as the widget
    /// does for each read, shows what is on disk now. The app can also sit in
    /// memory past midnight, so the day is read again too. The reminders
    /// follow, since the widget's check-offs never reach them on their own,
    /// the day's backup is written if it is due, and the store is synced if an
    /// account is signed in.
    private func reloadFromDisk(syncs: Bool = true) {
        today = DayClock.current().dayKey(for: .now)
        do {
            store = AnchorStore(container: try AnchorPersistence.makeContainer())
            reloadError = nil
            ReminderScheduler.refresh(store: store)
            // Only a store that opened is backed up or synced.
            let store = store
            AutoSync.shared.store = store
            Task {
                await BackupFolder.backUpIfDue(store: store)
                if syncs { await SyncUploader.shared.sync(from: store) }
            }
        } catch {
            reloadError = "Could not reload habits. \(error.localizedDescription)"
        }
    }
}

/// Time the system gives the app after it is left. One object per leaving, so
/// that leaving again before the first has ended ends both.
@MainActor
private final class BackgroundTask {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(name: String) {
        // The system stops an app whose task is still open when the time
        // runs out.
        id = UIApplication.shared.beginBackgroundTask(withName: name) { self.end() }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

#Preview {
    let store = AnchorStore(container: try! AnchorPersistence.makeContainer(inMemory: true))
    ContentView(store: store, account: .preview())
}
