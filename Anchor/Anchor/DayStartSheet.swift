//
//  DayStartSheet.swift
//  Anchor
//
//  The sheet behind the Habits screen's "Day starts at" row, laid out like
//  WorkDaysSheet: a time picker and two lines on what the time means, the
//  second with an example built from the picked time. Saving writes the time
//  with `DayClock.saveDayStart`, reloads the widget, and hands over to
//  `onSave`, which reopens the store the way a return to the foreground does
//  and refreshes the reminders. No stored record changes.
//

import SwiftUI
import WidgetKit

struct DayStartSheet: View {
    let store: AnchorStore
    /// Called after a save, once the sheet is closing. Reopens the store so
    /// every screen, and the reminders, read days with the new start.
    var onSave: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @State private var time: Date

    init(store: AnchorStore, onSave: @escaping () -> Void = {}) {
        self.store = store
        self.onSave = onSave
        let minutes = store.dayClock.dayStartMinutes
        _time = State(initialValue: store.calendar.date(
            bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now
        ) ?? .now)
    }

    private var minutes: Int {
        let parts = store.calendar.dateComponents([.hour, .minute], from: time)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            DatePicker("Day starts at", selection: $time, displayedComponents: .hourAndMinute)
                .datePickerStyle(.wheel)
                .labelsHidden()
                .frame(maxWidth: .infinity)
            Text("A day runs from this time to the same time the next day.")
                .font(.system(size: 13))
                .foregroundStyle(AppColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("A day that starts at noon or later is named for the next date. \(Self.example(dayStartMinutes: minutes))")
                .font(.system(size: 13))
                .foregroundStyle(AppColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .background(AppColor.background.ignoresSafeArea())
        .foregroundStyle(AppColor.text)
        .preferredColorScheme(.dark)
        .presentationDetents([.medium, .large])
    }

    private var header: some View {
        HStack {
            Button("Cancel") { dismiss() }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(AppColor.secondary)
            Spacer()
            Text("Day starts at")
                .font(.system(size: 16, weight: .bold))
            Spacer()
            Button("Save", action: save)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(AppColor.accent)
        }
        .frame(minHeight: 44)
        .padding(.top, 16)
    }

    /// Which calendar date Thursday's day starts on with this start time:
    /// "With 7:30 PM, Thursday starts on Wednesday at 7:30 PM." or "With
    /// 3:00 AM, Thursday starts on Thursday at 3:00 AM."
    static func example(dayStartMinutes: Int) -> String {
        let time = DayClock.clockText(dayStartMinutes)
        let startDay = DayClock(dayStartMinutes: dayStartMinutes).dayStartMinutes >= DayClock.minutesPerDay / 2
            ? "Wednesday" : "Thursday"
        return "With \(time), Thursday starts on \(startDay) at \(time)."
    }

    /// The widget shows today, which may now be another day, so it reloads.
    /// `onSave` reopens the store with the new start and refreshes the
    /// reminders from it.
    private func save() {
        DayClock.saveDayStart(minutes)
        WidgetCenter.shared.reloadAllTimelines()
        AutoSync.shared.changed()
        dismiss()
        onSave()
    }
}

#Preview {
    let store = AnchorStore(container: try! AnchorPersistence.makeContainer(inMemory: true))
    return Text("Habits")
        .sheet(isPresented: .constant(true)) { DayStartSheet(store: store) }
}
