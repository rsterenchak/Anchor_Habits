//
//  ContentView.swift
//  Anchor
//
//  Created by Robert Sterenchak on 12/6/26.
//
//  The app's three tabs: Today, Stats and Habits. Stats is a placeholder
//  until its screen from docs/mockups/ is built.
//

import SwiftUI
import SwiftData

/// The app's tabs.
private enum AppTab: Hashable {
    case today
    case stats
    case habits
}

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab: AppTab = .today
    @State private var store: AnchorStore
    @State private var today = DayKey.string(for: .now)
    @State private var hasLeftForeground = false
    @State private var reloadError: String?

    init(store: AnchorStore) {
        _store = State(initialValue: store)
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
                StatsPlaceholder()
                    .tabItem { Label("Stats", systemImage: "chart.bar") }
                    .tag(AppTab.stats)
                    .toolbarBackground(AppColor.background, for: .tabBar)
                    .toolbarBackground(.visible, for: .tabBar)
                HabitsView(store: store, day: today)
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
        .onChange(of: scenePhase) { old, new in
            if old == .active {
                hasLeftForeground = true
            }
            if new == .active, hasLeftForeground {
                hasLeftForeground = false
                reloadFromDisk()
            }
        }
    }

    /// Runs each time the app returns to the foreground.
    ///
    /// The widget writes to the store from its own process, and this
    /// process's context is not told. Opening a new container, as the widget
    /// does for each read, shows what is on disk now. The app can also sit in
    /// memory past midnight, so the day is read again too.
    private func reloadFromDisk() {
        today = DayKey.string(for: .now)
        do {
            store = AnchorStore(container: try AnchorPersistence.makeContainer())
            reloadError = nil
        } catch {
            reloadError = "Could not reload habits. \(error.localizedDescription)"
        }
    }
}

/// The Stats tab until its screen is built.
private struct StatsPlaceholder: View {
    var body: some View {
        Text("Stats are coming soon.")
            .font(.system(size: 15))
            .foregroundStyle(AppColor.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppColor.background)
    }
}

#Preview {
    let store = AnchorStore(container: try! AnchorPersistence.makeContainer(inMemory: true))
    ContentView(store: store)
}
