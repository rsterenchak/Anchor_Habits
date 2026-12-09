//
//  StatsView.swift
//  Anchor
//
//  The Stats tab from docs/mockups/stats-screen.html, the tab the app opens
//  on: the anchor mark and date with the day-type button, a strip of today's
//  due habits to check off, this week's daily scores, and each habit's
//  30-day percentage and streak.
//

import SwiftUI
import WidgetKit

/// One bar of the "This week" card.
struct WeekBar: Equatable {
    /// The day's initial, such as "M".
    let label: String
    /// Done over due, from 0 to 1. Nil for a day not yet come or with
    /// nothing due, which draws as a stub.
    let fraction: Double?
    let isToday: Bool
}

/// One row of the "Last 30 days" card, copied out of the store.
struct ThirtyDayRow: Equatable {
    let id: UUID
    let name: String
    /// From 0 to 1, or nil when the habit has no history yet.
    let percentage: Double?
    /// "142d", or "3 wk" for a times-per-week habit.
    let streak: String

    /// The streak as the row shows it: days, or weeks for a times-per-week
    /// habit.
    static func streakText(for habit: Habit, stats: HabitStats) -> String {
        let streak = stats.streak(for: habit)
        if case .timesPerWeek = habit.schedule { return "\(streak) wk" }
        return "\(streak)d"
    }
}

/// A fraction as a whole percentage, such as "72%".
private func percentText(_ fraction: Double) -> String {
    "\(Int((fraction * 100).rounded()))%"
}

struct StatsView: View {
    let store: AnchorStore
    /// Today's `DayKey`, so the screen reads again when the day changes.
    let day: String

    @State private var status: TodayStatus?
    @State private var bars: [WeekBar] = []
    @State private var thisWeek: Double?
    @State private var lastWeek: Double?
    @State private var rows: [ThirtyDayRow] = []
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                VStack(alignment: .leading, spacing: 14) {
                    if let status {
                        CheckOffStrip(habits: status.habits, toggle: toggle)
                    }
                    WeekCard(bars: bars, summary: weekSummary)
                    ThirtyDayCard(rows: rows)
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
        .task(id: day) { load() }
        // The other tabs and the widget can change habits; read again on return.
        .onAppear { load() }
    }

    private var header: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    AnchorMark()
                        .frame(width: 26, height: 26)
                        .accessibilityHidden(true)
                    Text("Anchor")
                        .font(.system(size: 28, weight: .bold))
                }
                Text(Date.now.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                    .font(.system(size: 13))
                    .foregroundStyle(AppColor.secondary)
            }
            Spacer()
            if let status {
                Button(status.dayType == .routine ? "Routine day" : "Free day") {
                    switchDayType(from: status.dayType)
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppColor.text)
                .padding(.horizontal, 14)
                .frame(height: 44)
                .overlay(Capsule().stroke(AppColor.border, lineWidth: 1))
                .accessibilityHint("Switches today between a routine day and a free day")
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 14)
    }

    /// "72% so far · last week 64%", leaving out a week with nothing due.
    private var weekSummary: String {
        var parts: [String] = []
        if let thisWeek { parts.append("\(percentText(thisWeek)) so far") }
        if let lastWeek { parts.append("last week \(percentText(lastWeek))") }
        return parts.joined(separator: " · ")
    }

    private func load() {
        do {
            let now = Date.now
            let calendar = store.calendar
            let stats = try store.habitStats(at: now)
            status = try store.todayStatus(at: now)

            let today = calendar.startOfDay(for: now)
            let weekStart = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? today
            let symbols = calendar.veryShortWeekdaySymbols
            bars = stats.weekDailyScores().enumerated().map { offset, score in
                let date = calendar.date(byAdding: .day, value: offset, to: weekStart) ?? today
                return WeekBar(
                    label: symbols[calendar.component(.weekday, from: date) - 1],
                    fraction: score?.fraction,
                    isToday: date == today
                )
            }
            thisWeek = stats.weekPercentage()
            lastWeek = calendar.date(byAdding: .day, value: -7, to: today).flatMap { stats.weekPercentage(inWeekOf: $0) }

            rows = try store.habits().map { habit in
                ThirtyDayRow(
                    id: habit.id,
                    name: habit.name,
                    percentage: stats.thirtyDayPercentage(for: habit),
                    streak: ThirtyDayRow.streakText(for: habit, stats: stats)
                )
            }
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Makes today the other day type. Only today changes; the weekday
    /// default stays as it is.
    private func switchDayType(from dayType: DayType) {
        write { try store.setDayType(dayType == .routine ? .free : .routine, for: DayKey.string(for: .now, calendar: store.calendar)) }
    }

    /// Checks the habit off, or unchecks it if it is already done.
    private func toggle(_ habit: TodayHabit) {
        write {
            let now = Date.now
            if !habit.isDone {
                try store.checkOff(habitID: habit.id, at: now)
            } else if let stored = try store.habits().first(where: { $0.id == habit.id }),
                      let completion = try store.liveCompletion(of: stored, on: DayKey.string(for: now, calendar: store.calendar)) {
                try store.undo(completion, now: now)
            }
        }
    }

    /// Runs a store write, reads the screen again, then reloads the widget
    /// so it follows.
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

/// The colour of an empty bar or track.
private let trackColor = Color(red: 0x2a / 255, green: 0x31 / 255, blue: 0x38 / 255)
/// The lighter green of today's bar, still filling.
private let todayBarColor = Color(red: 0x86 / 255, green: 0xef / 255, blue: 0xac / 255)

/// The anchor glyph beside the app name, drawn from the mockup's 24-point
/// SVG paths and scaled to the frame it is given.
struct AnchorMark: View {
    var body: some View {
        GeometryReader { proxy in
            let scale = min(proxy.size.width, proxy.size.height) / 24
            AnchorMarkShape()
                .stroke(AppColor.accent, style: StrokeStyle(lineWidth: 2 * scale, lineCap: .round, lineJoin: .round))
        }
    }
}

private struct AnchorMarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 24
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * scale, y: rect.minY + y * scale)
        }
        var path = Path()
        // The ring.
        path.addEllipse(in: CGRect(origin: point(9.5, 2.5), size: CGSize(width: 5 * scale, height: 5 * scale)))
        // The shank.
        path.move(to: point(12, 7.5))
        path.addLine(to: point(12, 21))
        // The stock.
        path.move(to: point(8, 11))
        path.addLine(to: point(16, 11))
        // The arms.
        path.move(to: point(4.5, 13.5))
        path.addCurve(to: point(12, 21), control1: point(4.5, 17.5), control2: point(7.9, 21))
        path.addCurve(to: point(19.5, 13.5), control1: point(16.1, 21), control2: point(19.5, 17.5))
        // The flukes.
        path.move(to: point(2.5, 15.5))
        path.addLine(to: point(4.5, 13))
        path.addLine(to: point(7, 15))
        path.move(to: point(21.5, 15.5))
        path.addLine(to: point(19.5, 13))
        path.addLine(to: point(17, 15))
        return path
    }
}

/// Today's due habits as check-off circles with their names. Up to five
/// share the card's width; more scroll sideways.
private struct CheckOffStrip: View {
    let habits: [TodayHabit]
    let toggle: (TodayHabit) -> Void

    var body: some View {
        Group {
            if habits.isEmpty {
                Text("Nothing due today.")
                    .font(.system(size: 15))
                    .foregroundStyle(AppColor.secondary)
                    .frame(maxWidth: .infinity, minHeight: 66)
            } else if habits.count <= 5 {
                HStack(spacing: 0) {
                    ForEach(habits, id: \.id) { habit in
                        item(habit).frame(maxWidth: .infinity)
                    }
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(habits, id: \.id) { habit in item(habit) }
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 14)
        .background(AppColor.card, in: RoundedRectangle(cornerRadius: 18))
    }

    private func item(_ habit: TodayHabit) -> some View {
        VStack(spacing: 6) {
            Button { toggle(habit) } label: {
                ZStack {
                    Circle()
                        .strokeBorder(habit.isDone ? AppColor.accent : AppColor.secondary, lineWidth: 2)
                        .background(Circle().fill(habit.isDone ? AppColor.accent : .clear))
                    if habit.isDone {
                        Image(systemName: "checkmark")
                            .font(.system(size: 20, weight: .heavy))
                            .foregroundStyle(AppColor.card)
                    }
                }
                .frame(width: 48, height: 48)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(habit.name)
            .accessibilityAddTraits(habit.isDone ? .isSelected : [])
            Text(habit.name)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
                .accessibilityHidden(true)
        }
        .frame(width: 60)
    }
}

/// "This week": one bar per day of the calendar week for its daily score,
/// today in a lighter green and days not yet come as stubs.
private struct WeekCard: View {
    let bars: [WeekBar]
    let summary: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("This week")
                    .font(.system(size: 14, weight: .bold))
                Spacer()
                Text(summary)
                    .font(.system(size: 12))
                    .foregroundStyle(AppColor.secondary)
            }
            HStack(alignment: .bottom) {
                ForEach(Array(bars.enumerated()), id: \.offset) { index, bar in
                    if index > 0 { Spacer(minLength: 0) }
                    VStack(spacing: 6) {
                        barShape(bar)
                            .frame(width: 32, height: 80, alignment: .bottom)
                        Text(bar.label)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(bar.isToday ? AppColor.text : AppColor.secondary)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(bar.label)
                    .accessibilityValue(bar.fraction.map(percentText) ?? "No score")
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(AppColor.card, in: RoundedRectangle(cornerRadius: 18))
    }

    @ViewBuilder
    private func barShape(_ bar: WeekBar) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6)
        if let fraction = bar.fraction, fraction > 0 {
            shape
                .fill(bar.isToday ? todayBarColor : AppColor.accent)
                .frame(height: max(4, 80 * fraction))
        } else {
            shape.fill(trackColor).frame(height: 4)
        }
    }
}

/// "Last 30 days": one row per habit with its percentage bar, percentage
/// and streak.
private struct ThirtyDayCard: View {
    let rows: [ThirtyDayRow]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Last 30 days")
                    .font(.system(size: 14, weight: .bold))
                Spacer()
                Text("streak")
                    .font(.system(size: 12))
                    .foregroundStyle(AppColor.secondary)
            }
            if rows.isEmpty {
                Text("No habits yet.")
                    .font(.system(size: 13))
                    .foregroundStyle(AppColor.secondary)
            }
            ForEach(rows, id: \.id) { row in
                HStack(spacing: 10) {
                    Text(row.name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .frame(width: 74, alignment: .leading)
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(trackColor)
                            Capsule()
                                .fill(AppColor.accent)
                                .frame(width: proxy.size.width * (row.percentage ?? 0))
                        }
                    }
                    .frame(height: 8)
                    Text(row.percentage.map(percentText) ?? "–")
                        .font(.system(size: 12, weight: .bold))
                        .frame(width: 34, alignment: .trailing)
                    Text(row.streak)
                        .font(.system(size: 12))
                        .foregroundStyle(AppColor.secondary)
                        .lineLimit(1)
                        .frame(width: 44, alignment: .trailing)
                }
                .frame(height: 28)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(row.name)
                .accessibilityValue("\(row.percentage.map(percentText) ?? "No history") of last 30 days, streak \(row.streak)")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(AppColor.card, in: RoundedRectangle(cornerRadius: 18))
    }
}

#Preview {
    let store = AnchorStore(container: try! AnchorPersistence.makeContainer(inMemory: true))
    try! store.addSampleHabits()
    return StatsView(store: store, day: DayKey.string(for: .now))
        .preferredColorScheme(.dark)
}
