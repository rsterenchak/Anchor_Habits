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

/// Today's due habits, from `AnchorStore.todayStatus`, in the order the
/// widget shows them, then every habit so one not due today can be edited.
private struct HabitList: View {
    let store: AnchorStore
    let day: String

    @State private var status: TodayStatus?
    @State private var allHabits: [HabitRow] = []
    @State private var errorMessage: String?
    @State private var editing: EditorTarget?

    var body: some View {
        List {
            Section("Today") {
                if allHabits.isEmpty {
                    Button("Add sample habits") {
                        write { try store.addSampleHabits() }
                    }
                }
                ForEach(status?.habits ?? [], id: \.id) { habit in
                    HStack {
                        Button(habit.name) { editing = .habit(habit.id) }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.primary)
                        Spacer()
                        Toggle(habit.name, isOn: Binding(
                            get: { habit.isDone },
                            set: { isDone in setDone(isDone, habit.id) }
                        ))
                        .labelsHidden()
                    }
                }
                Button("New habit") { editing = .new }
            }
            Section("All habits") {
                ForEach(allHabits, id: \.id) { habit in
                    Button(habit.name) { editing = .habit(habit.id) }
                        .foregroundStyle(.primary)
                }
            }
            if let errorMessage {
                Text(errorMessage)
            }
        }
        // Read again when the day changes, as well as on first appearance.
        .task(id: day) { load() }
        .sheet(item: $editing) { target in
            HabitEditorView(store: store, habitID: target.habitID, onChange: load)
        }
    }

    private func load() {
        do {
            status = try store.todayStatus()
            allHabits = try store.habits().map { HabitRow(id: $0.id, name: $0.name) }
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
