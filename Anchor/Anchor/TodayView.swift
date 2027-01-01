//
//  TodayView.swift
//  Anchor
//
//  The Today tab from docs/mockups/today-screen.html: the date and the day
//  menu, the pause banner, the yesterday card, the score card, then today's
//  due habits in one list, in routine order.
//

import SwiftUI
import WidgetKit

/// The app's colours, from project.md's "Look and feel".
enum AppColor {
    static let background = Color(red: 0x0f / 255, green: 0x12 / 255, blue: 0x15 / 255)
    static let card = Color(red: 0x15 / 255, green: 0x18 / 255, blue: 0x1c / 255)
    static let text = Color(red: 0xf2 / 255, green: 0xf4 / 255, blue: 0xf5 / 255)
    static let secondary = Color(red: 0xa3 / 255, green: 0xab / 255, blue: 0xb3 / 255)
    static let accent = Color(red: 0x4a / 255, green: 0xde / 255, blue: 0x80 / 255)
    static let border = Color(red: 0x4a / 255, green: 0x52 / 255, blue: 0x5b / 255)
    static let divider = Color(red: 0x25 / 255, green: 0x2b / 255, blue: 0x31 / 255)
}

struct TodayView: View {
    let store: AnchorStore
    /// Today's `DayKey`, so the screen reads again when the day changes.
    let day: String

    /// The moment the screen was last read, which the date it shows comes
    /// from, so the date turns with the habits even when they look the same.
    @State private var now = Date.now
    @State private var status: TodayStatus?
    /// The yesterday card, or nil when it is hidden or has nothing to show.
    @State private var yesterday: YesterdayReview?
    /// Whether the yesterday card is open. Not saved: the card is closed
    /// each time the screen appears and when the day turns.
    @State private var isYesterdayOpen = false
    /// Every live habit, which the pause sheet and banner list.
    @State private var habits: [Habit] = []
    /// The live pause, whose last day is today or later, or nil when there is
    /// none or every habit it covers was deleted.
    @State private var pause: HabitPause?
    @State private var isPauseSheetShown = false
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                VStack(alignment: .leading, spacing: 14) {
                    if let pause, pause.firstDay <= today {
                        pauseBanner(pause)
                    }
                    if let yesterday {
                        YesterdayCard(
                            review: yesterday,
                            isOpen: $isYesterdayOpen,
                            logLater: { row in logLater(row) },
                            undo: { row in write { try store.undoLogLater(habitID: row.id) } },
                            hide: { hideYesterday(yesterday.day) }
                        )
                    }
                    if let status {
                        ScoreCard(status: status)
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(status.habits, id: \.id) { habit in
                                TodayRow(habit: habit) { toggle(habit) }
                            }
                        }
                        if status.habits.isEmpty {
                            Text("Nothing due today.")
                                .font(.system(size: 15))
                                .foregroundStyle(AppColor.secondary)
                        }
                    }
                    if let errorMessage {
                        Text(errorMessage)
                            .font(.system(size: 13))
                            .foregroundStyle(AppColor.secondary)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }
        }
        .background(AppColor.background)
        .foregroundStyle(AppColor.text)
        .task(id: day) { await loadEachDay() }
        // The Habits tab can add, edit or delete habits; read again on return.
        .onAppear {
            isYesterdayOpen = false
            load()
        }
        .sheet(isPresented: $isPauseSheetShown) {
            PauseSheet(store: store, habits: habits, editing: pause, onSave: load)
        }
    }

    /// The `DayKey` of the day on screen, from the store's day clock.
    private var today: String { store.dayKey(for: now) }

    private func pauseBanner(_ pause: HabitPause) -> some View {
        let calendar = store.calendar
        let names = habits.filter { pause.coversAllHabits || pause.habitIDs.contains($0.id) }.map(\.name)
        return PauseBanner(
            title: PauseSummary.bannerTitle(
                habitCount: names.count,
                coversAllHabits: pause.coversAllHabits,
                reason: pause.reason
            ),
            detail: PauseSummary.bannerDetail(
                names: names,
                coversAllHabits: pause.coversAllHabits,
                lastDay: pause.lastDay,
                today: today,
                calendar: calendar
            ),
            canExtend: PauseSummary.canExtend(firstDay: pause.firstDay, lastDay: pause.lastDay, calendar: calendar),
            edit: { isPauseSheetShown = true },
            addDay: { write { try store.extendPause() } },
            end: { write { try store.endPause() } }
        )
    }

    private var header: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                Text(store.dayClock.namedDate(for: now).formatted(.dateTime.weekday(.wide)))
                    .font(.system(size: 28, weight: .bold))
                Text(store.dayClock.namedDate(for: now).formatted(.dateTime.month(.wide).day()))
                    .font(.system(size: 13))
                    .foregroundStyle(AppColor.secondary)
            }
            Spacer()
            if let status {
                dayMenu(status.dayType)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 14)
    }

    /// The pill opens a menu: the two day types, the current one checked,
    /// then "Pause habits…", or "Edit pause…" while a pause is live.
    private func dayMenu(_ dayType: DayType) -> some View {
        Menu {
            dayTypeItem("Routine day", .routine, current: dayType)
            dayTypeItem("Free day", .free, current: dayType)
            Divider()
            Button {
                isPauseSheetShown = true
            } label: {
                Label(pause == nil ? "Pause habits…" : "Edit pause…", systemImage: "pause")
            }
            .disabled(habits.isEmpty)
        } label: {
            Text(dayType == .routine ? "Routine day" : "Free day")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppColor.text)
                .padding(.horizontal, 14)
                .frame(height: 44)
                .overlay(Capsule().stroke(AppColor.border, lineWidth: 1))
        }
        .accessibilityHint("Sets today's day type or pauses habits")
    }

    @ViewBuilder
    private func dayTypeItem(_ title: String, _ dayType: DayType, current: DayType) -> some View {
        Button {
            setDayType(dayType, from: current)
        } label: {
            if dayType == current {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }

    /// Closes the yesterday card and reads the screen, now and a second
    /// after each day starts, until the view goes away.
    private func loadEachDay() async {
        repeat {
            // Taken before the read, so a day that turns during it is not
            // missed.
            let nextLoad = store.dayClock.endOfDay(for: .now).addingTimeInterval(1)
            isYesterdayOpen = false
            load()
            try? await Task.sleep(for: .seconds(nextLoad.timeIntervalSinceNow))
        } while !Task.isCancelled
    }

    private func load() {
        now = .now
        do {
            habits = try store.habits()
            pause = try store.livePause().flatMap { $0.coversAny(of: habits) ? $0 : nil }
            status = try store.todayStatus()
            let review = try store.yesterdayReview()
            yesterday = review.hasRows && !YesterdayReview.isHidden(review.day) ? review : nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Hides the yesterday card until the next day. No check-off changes.
    private func hideYesterday(_ day: String) {
        YesterdayReview.hide(day)
        load()
    }

    /// Makes today `dayType`. Only today changes; the weekday default stays
    /// as it is. Choosing the current day type changes nothing.
    private func setDayType(_ dayType: DayType, from current: DayType) {
        guard dayType != current else { return }
        write { try store.setDayType(dayType, for: store.dayKey(for: .now)) }
    }

    /// Checks the habit off for yesterday, as "I did it" does.
    private func logLater(_ row: YesterdayRow) {
        write {
            if let completion = try store.logLater(habitID: row.id) {
                clearDelivered(habitID: row.id, day: completion.day)
            }
        }
    }

    /// Checks the habit off, or unchecks it if it is already done.
    private func toggle(_ habit: TodayHabit) {
        write {
            let now = Date.now
            if !habit.isDone {
                if let completion = try store.checkOff(habitID: habit.id, at: now) {
                    clearDelivered(habitID: habit.id, day: completion.day)
                }
            } else if let stored = try store.habits().first(where: { $0.id == habit.id }),
                      let completion = try store.liveCompletion(of: stored, on: store.dayKey(for: now)) {
                try store.undo(completion, now: now)
            }
        }
    }

    /// Removes the reminders a check-off answers from Notification Center:
    /// those already delivered for its habit and its day.
    private func clearDelivered(habitID: UUID, day: String) {
        Task { await ReminderScheduler.clearDelivered(habitID: habitID, day: day) }
    }

    /// Runs a store write, reads today again, then reloads the widget and
    /// the reminders so they follow.
    private func write(_ change: () throws -> Void) {
        do {
            try change()
            errorMessage = nil
            WidgetCenter.shared.reloadAllTimelines()
            ReminderScheduler.refresh(store: store)
            AutoSync.shared.changed()
        } catch {
            errorMessage = error.localizedDescription
        }
        load()
    }
}

/// "N of M done today", the banked freezes and one segment per due habit, a
/// skipped one drawn as an empty dashed outline.
private struct ScoreCard: View {
    let status: TodayStatus

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(status.doneCount)")
                        .font(.system(size: 32, weight: .bold))
                        .foregroundStyle(AppColor.accent)
                    Text("of \(status.habits.count) done today")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(AppColor.secondary)
                }
                Spacer()
                Text(status.freezeLine)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppColor.secondary)
            }
            HStack(spacing: 4) {
                ForEach(Array(status.progressBars.enumerated()), id: \.offset) { _, bar in
                    segment(bar)
                        .frame(height: 6)
                }
            }
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(AppColor.card, in: RoundedRectangle(cornerRadius: 18))
    }

    @ViewBuilder
    private func segment(_ bar: ProgressBar) -> some View {
        switch bar {
        case .done: Capsule().fill(AppColor.accent)
        case .skipped: Capsule().strokeBorder(AppColor.secondary, style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
        case .open: Capsule().fill(AppColor.border)
        }
    }
}

/// One due habit: check-off circle, name, anchor line and streak. Tapping
/// the row checks it off or unchecks it.
private struct TodayRow: View {
    let habit: TodayHabit
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .strokeBorder(habit.isDone ? AppColor.accent : AppColor.secondary, lineWidth: 2)
                        .background(Circle().fill(habit.isDone ? AppColor.accent : .clear))
                    if habit.isDone {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .heavy))
                            .foregroundStyle(AppColor.card)
                    }
                }
                .frame(width: 24, height: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(habit.name)
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                    if let line = habit.anchorLine() {
                        Text(line)
                            .font(.system(size: 12))
                            .foregroundStyle(AppColor.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if let streak = habit.todayStreak {
                    Text(streak)
                        .font(.system(size: 13, weight: .bold))
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 56)
            .background(AppColor.card, in: RoundedRectangle(cornerRadius: 14))
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .foregroundStyle(AppColor.text)
        .accessibilityAddTraits(habit.isDone ? .isSelected : [])
    }
}

#Preview {
    let store = AnchorStore(container: try! AnchorPersistence.makeContainer(inMemory: true))
    try! store.addSampleHabits()
    return TodayView(store: store, day: store.dayKey(for: .now))
        .preferredColorScheme(.dark)
}
