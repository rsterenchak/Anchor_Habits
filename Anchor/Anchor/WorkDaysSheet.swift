//
//  WorkDaysSheet.swift
//  Anchor
//
//  The sheet behind the Habits screen's "Work days" row: seven weekday chips
//  in the calendar's week order, styled like the habit editor's "Certain
//  days" chips. Saving keeps the type of every past day, writes `WorkDays` and
//  reloads the widget and the reminders.
//

import SwiftUI
import WidgetKit

/// The fill of a selected chip, as in the habit editor.
private let selectedChip = Color(red: 0x1f / 255, green: 0x24 / 255, blue: 0x29 / 255)

struct WorkDaysSheet: View {
    let store: AnchorStore
    /// Called after a save, before the sheet closes.
    var onSave: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @State private var workDays = WorkDays.current()
    @State private var errorMessage: String?

    private var calendar: Calendar { store.calendar }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            HStack(spacing: 6) {
                ForEach(WorkDays.weekOrder(calendar: calendar), id: \.self) { day in
                    chip(day)
                }
            }
            Text("Work days are routine days. Other days default to free days.")
                .font(.system(size: 13))
                .foregroundStyle(AppColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let errorMessage {
                Text(errorMessage)
                    .font(.system(size: 13))
                    .foregroundStyle(AppColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .background(AppColor.background.ignoresSafeArea())
        .foregroundStyle(AppColor.text)
        .preferredColorScheme(.dark)
        .presentationDetents([.medium])
    }

    private var header: some View {
        HStack {
            Button("Cancel") { dismiss() }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(AppColor.secondary)
            Spacer()
            Text("Work days")
                .font(.system(size: 16, weight: .bold))
            Spacer()
            Button("Save", action: save)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(AppColor.accent)
        }
        .frame(minHeight: 44)
        .padding(.top, 16)
    }

    private func chip(_ day: Int) -> some View {
        let isSelected = workDays.contains(day)
        return Button {
            if isSelected {
                workDays.remove(day)
            } else {
                workDays.insert(day)
            }
        } label: {
            Text(calendar.veryShortWeekdaySymbols[day - 1])
                .font(.system(size: 14, weight: .semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(isSelected ? selectedChip : .clear, in: Circle())
                .overlay(Circle().stroke(isSelected ? AppColor.accent : AppColor.border, lineWidth: isSelected ? 2 : 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(calendar.weekdaySymbols[day - 1])
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// New work days count from today on, so past days get their type written
    /// down first. If that fails, the work days stay as they were and the
    /// sheet stays open with the reason.
    ///
    /// The widget shows today's day type and due habits, and the reminders
    /// follow the day types, so both reload too.
    private func save() {
        do {
            // Read now, not when the sheet opened: a sync may have changed them.
            try store.keepPastDayTypes(changingWorkDaysFrom: WorkDays.current(), to: workDays)
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        WorkDays.save(workDays)
        WidgetCenter.shared.reloadAllTimelines()
        ReminderScheduler.refresh(store: store)
        AutoSync.shared.changed()
        onSave()
        dismiss()
    }
}

#Preview {
    let store = AnchorStore(container: try! AnchorPersistence.makeContainer(inMemory: true))
    return Text("Habits")
        .sheet(isPresented: .constant(true)) { WorkDaysSheet(store: store) }
}
