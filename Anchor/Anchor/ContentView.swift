//
//  ContentView.swift
//  Anchor
//
//  Created by Robert Sterenchak on 12/6/26.
//
//  The app's three tabs: Today, Stats and Habits. Stats and Habits are
//  placeholders until their own screens from docs/mockups/ are built.
//

import SwiftUI
import SwiftData
import WidgetKit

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
                HabitList(store: store)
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

/// What the habit editor sheet is open on.
private enum EditorTarget: Identifiable {
    case new
    case habit(UUID)

    var id: String {
        switch self {
        case .new: "new"
        case .habit(let id): id.uuidString
        }
    }

    var habitID: UUID? {
        switch self {
        case .new: nil
        case .habit(let id): id
        }
    }
}

/// One habit in the "All habits" section, copied out of the store.
private struct HabitRow {
    let id: UUID
    let name: String
}

/// The Habits tab until its own screen is built: every habit, so any one
/// can be opened in the editor, and "New habit".
private struct HabitList: View {
    let store: AnchorStore

    @State private var allHabits: [HabitRow] = []
    @State private var errorMessage: String?
    @State private var editing: EditorTarget?

    var body: some View {
        List {
            Section("All habits") {
                ForEach(allHabits, id: \.id) { habit in
                    Button(habit.name) { editing = .habit(habit.id) }
                        .foregroundStyle(.primary)
                }
                Button("New habit") { editing = .new }
                if allHabits.isEmpty {
                    Button("Add sample habits") {
                        write { try store.addSampleHabits() }
                    }
                }
            }
            if let errorMessage {
                Text(errorMessage)
            }
        }
        .scrollContentBackground(.hidden)
        .background(AppColor.background)
        .task { load() }
        .sheet(item: $editing) { target in
            HabitEditorView(store: store, habitID: target.habitID, onChange: load)
        }
    }

    private func load() {
        do {
            allHabits = try store.habits().map { HabitRow(id: $0.id, name: $0.name) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Runs a store write, reads the list again, then reloads the widget so
    /// it follows.
    private func write(_ change: () throws -> Void) {
        do {
            try change()
            errorMessage = nil
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            errorMessage = error.localizedDescription
        }
        load()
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
