//
//  PauseSheet.swift
//  Anchor
//
//  The pause sheet from docs/mockups/pause-sheet.html, opened from the Today
//  screen's day menu or its pause banner: which habits, starting when, for
//  how long and why. Saving sets the live pause and reloads the widget and
//  the reminders.
//

import SwiftUI
import WidgetKit

struct PauseSheet: View {
    let store: AnchorStore
    /// Every live habit, in the order the sheet lists them.
    let habits: [Habit]
    /// The live pause being edited, or nil to start a new one.
    let editing: HabitPause?
    /// Called after a save, before the sheet closes.
    var onSave: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @State private var checked: Set<UUID>
    @State private var startsYesterday = false
    /// A preset length in days, or nil when "Pick a date" is chosen.
    @State private var length: Int?
    /// The last paused day "Pick a date" chose.
    @State private var pickedLastDay: Date
    @State private var reason: PauseReason?
    @State private var errorMessage: String?

    init(store: AnchorStore, habits: [Habit], editing: HabitPause?, onSave: @escaping () -> Void = {}) {
        self.store = store
        self.habits = habits
        self.editing = editing
        self.onSave = onSave
        let calendar = store.calendar
        if let editing {
            let ids = Set(habits.map(\.id))
            _checked = State(initialValue: editing.coversAllHabits ? ids : ids.intersection(editing.habitIDs))
            let days = (PauseSummary.days(from: editing.firstDay, to: editing.lastDay, calendar: calendar) ?? 0) + 1
            _length = State(initialValue: PauseSummary.presetLengths.contains(days) ? days : nil)
            _pickedLastDay = State(initialValue: ReminderActions.date(ofDay: editing.lastDay, calendar: calendar) ?? .now)
            _reason = State(initialValue: editing.reason)
        } else {
            _checked = State(initialValue: Set(habits.map(\.id)))
            _length = State(initialValue: 3)
            _pickedLastDay = State(initialValue: calendar.startOfDay(for: .now))
            _reason = State(initialValue: nil)
        }
    }

    private var calendar: Calendar { store.calendar }
    private var today: String { DayKey.string(for: .now, calendar: calendar) }
    private var allChecked: Bool { !habits.isEmpty && checked.count == habits.count }

    /// The first paused day: an edited pause keeps its own.
    private var firstDay: String {
        if let editing { return editing.firstDay }
        return startsYesterday ? DayKey.string(for: store.yesterday(of: .now), calendar: calendar) : today
    }

    /// The last paused day the chosen length gives.
    private var lastDay: String {
        if let length {
            return PauseSummary.lastDay(from: firstDay, days: length, calendar: calendar) ?? firstDay
        }
        let picked = DayKey.string(for: pickedLastDay, calendar: calendar)
        let days = (PauseSummary.days(from: firstDay, to: picked, calendar: calendar) ?? 0) + 1
        return PauseSummary.lastDay(from: firstDay, days: days, calendar: calendar) ?? firstDay
    }

    /// The days "Pick a date" can choose: the first day to 30 days after it.
    private var pickableDays: ClosedRange<Date> {
        let start = ReminderActions.date(ofDay: firstDay, calendar: calendar) ?? calendar.startOfDay(for: .now)
        let end = calendar.date(byAdding: .day, value: AnchorStore.maxPauseDays, to: start) ?? start
        return start...end
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                section("Which habits") { habitList }
                if editing == nil {
                    section("Starting") {
                        chips {
                            chip("Today", isOn: !startsYesterday) { startsYesterday = false }
                            chip("Yesterday", isOn: startsYesterday) { startsYesterday = true }
                        }
                    }
                }
                section("For how long") {
                    chips {
                        ForEach(PauseSummary.presetLengths, id: \.self) { days in
                            chip(PauseSummary.lengthTitle(days), isOn: length == days) { length = days }
                        }
                        chip("Pick a date", isOn: length == nil) {
                            pickedLastDay = ReminderActions.date(ofDay: lastDay, calendar: calendar) ?? pickedLastDay
                            length = nil
                        }
                    }
                    if length == nil {
                        DatePicker("Last paused day", selection: $pickedLastDay, in: pickableDays, displayedComponents: .date)
                            .font(.system(size: 15, weight: .semibold))
                            .tint(AppColor.accent)
                    }
                }
                section("Why") {
                    chips {
                        ForEach(PauseReason.allCases, id: \.self) { option in
                            chip(option.title, isOn: reason == option) {
                                reason = reason == option ? nil : option
                            }
                        }
                    }
                }
                Text(PauseSummary.note(lastDay: lastDay, today: today, calendar: calendar))
                    .font(.system(size: 12))
                    .lineSpacing(2)
                    .foregroundStyle(AppColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let errorMessage {
                    Text(errorMessage)
                        .font(.system(size: 13))
                        .foregroundStyle(AppColor.secondary)
                }
                Button(action: save) {
                    Text(PauseSummary.buttonTitle(
                        habitCount: checked.count,
                        coversAllHabits: allChecked,
                        lastDay: lastDay,
                        today: today,
                        calendar: calendar
                    ))
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(AppColor.background)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(AppColor.accent, in: RoundedRectangle(cornerRadius: 16))
                    .opacity(checked.isEmpty ? 0.4 : 1)
                }
                .buttonStyle(.plain)
                .disabled(checked.isEmpty)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .background(AppColor.background.ignoresSafeArea())
        .foregroundStyle(AppColor.text)
        .preferredColorScheme(.dark)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private var header: some View {
        HStack {
            Text("Pause habits")
                .font(.system(size: 22, weight: .bold))
            Spacer()
            Button("Cancel") { dismiss() }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(AppColor.secondary)
                .frame(minHeight: 44)
        }
        .padding(.top, 20)
    }

    private var habitList: some View {
        VStack(spacing: 0) {
            checkRow("All habits", isOn: allChecked) {
                checked = allChecked ? [] : Set(habits.map(\.id))
            }
            Rectangle().fill(AppColor.divider).frame(height: 1)
            ForEach(habits, id: \.id) { habit in
                checkRow(habit.name, isOn: checked.contains(habit.id)) {
                    if checked.contains(habit.id) {
                        checked.remove(habit.id)
                    } else {
                        checked.insert(habit.id)
                    }
                }
            }
        }
        .background(AppColor.card, in: RoundedRectangle(cornerRadius: 14))
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .bold))
                .tracking(0.66)
                .foregroundStyle(AppColor.secondary)
            content()
        }
    }

    /// Chips in one row. The longest row is four short titles, which fit
    /// without wrapping.
    private func chips(@ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 6) { content() }
    }

    private func chip(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: isOn ? .bold : .semibold))
                .lineLimit(1)
                .foregroundStyle(isOn ? AppColor.background : AppColor.text)
                .padding(.horizontal, 12)
                .frame(height: 44)
                .background(isOn ? AppColor.accent : .clear, in: Capsule())
                .overlay(Capsule().strokeBorder(isOn ? .clear : AppColor.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func checkRow(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(isOn ? AppColor.accent : .clear)
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(isOn ? .clear : AppColor.border, lineWidth: 1.5)
                    if isOn {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .heavy))
                            .foregroundStyle(AppColor.card)
                    }
                }
                .frame(width: 22, height: 22)
                .accessibilityHidden(true)
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// Sets the live pause, then reloads the widget and the reminders, which
    /// leave out paused habits.
    private func save() {
        do {
            try store.setPause(
                firstDay: firstDay,
                lastDay: lastDay,
                reason: reason,
                coversAllHabits: allChecked,
                habitIDs: habits.map(\.id).filter(checked.contains)
            )
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        WidgetCenter.shared.reloadAllTimelines()
        ReminderScheduler.refresh(store: store)
        onSave()
        dismiss()
    }
}

#Preview {
    let store = AnchorStore(container: try! AnchorPersistence.makeContainer(inMemory: true))
    try! store.addSampleHabits()
    return Text("Today")
        .sheet(isPresented: .constant(true)) { PauseSheet(store: store, habits: try! store.habits(), editing: nil) }
}
