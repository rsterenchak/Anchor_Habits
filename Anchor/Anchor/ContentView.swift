//
//  ContentView.swift
//  Anchor
//
//  Created by Robert Sterenchak on 12/6/26.
//
//  Plumbing only: a plain list that proves the shared store works. Not the
//  Today screen.
//

import SwiftUI
import SwiftData
import WidgetKit

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var store: AnchorStore
    @State private var today = DayKey.string(for: .now)
    @State private var hasLeftForeground = false
    @State private var reloadError: String?

    init(store: AnchorStore) {
        _store = State(initialValue: store)
    }

    var body: some View {
        VStack {
            if let reloadError {
                Text(reloadError)
            }
            HabitList(store: store, day: today)
                // A new store means a new context, so rebuild the list and read again.
                .id(ObjectIdentifier(store))
        }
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

/// Today's due habits, from `AnchorStore.todayStatus`, in the order the
/// widget shows them.
private struct HabitList: View {
    let store: AnchorStore
    let day: String

    @State private var status: TodayStatus?
    @State private var hasHabits = true
    @State private var errorMessage: String?

    var body: some View {
        List {
            if !hasHabits {
                Button("Add sample habits") {
                    write { try store.addSampleHabits() }
                }
            }
            ForEach(status?.habits ?? [], id: \.id) { habit in
                Toggle(habit.name, isOn: Binding(
                    get: { habit.isDone },
                    set: { isDone in setDone(isDone, habit.id) }
                ))
            }
            if let errorMessage {
                Text(errorMessage)
            }
        }
        // Read again when the day changes, as well as on first appearance.
        .task(id: day) { load() }
    }

    private func load() {
        do {
            status = try store.todayStatus()
            hasHabits = try !store.habits().isEmpty
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func setDone(_ isDone: Bool, _ habitID: UUID) {
        write {
            let now = Date.now
            if isDone {
                try store.checkOff(habitID: habitID, at: now)
            } else if let habit = try store.habits().first(where: { $0.id == habitID }),
                      let completion = try store.liveCompletion(of: habit, on: DayKey.string(for: now)) {
                try store.undo(completion, now: now)
            }
        }
    }

    /// Runs a store write, reads today's list again, then reloads the
    /// widget so it follows.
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

#Preview {
    let store = AnchorStore(container: try! AnchorPersistence.makeContainer(inMemory: true))
    ContentView(store: store)
}
