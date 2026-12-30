//
//  StatsView.swift
//  Anchor
//
//  The Stats tab from docs/mockups/stats-screen.html, the tab the app opens
//  on: the anchor mark and date with the day-type button, a strip of today's
//  due habits to check off, this week's daily scores, each habit's 30-day
//  percentage and streak, its weekday pattern, and how often a habit with a
//  second chance was done on time or rescued.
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

    /// The width of the percentage column: "100%", the widest value, in the
    /// row's 12-point bold font, with a little to spare.
    static let percentageWidth: CGFloat = 37

    /// The streak as the row shows it: days, or weeks for a times-per-week
    /// habit.
    static func streakText(for habit: Habit, stats: HabitStats) -> String {
        let streak = stats.streak(for: habit)
        if case .timesPerWeek = habit.schedule { return "\(streak) wk" }
        return "\(streak)d"
    }
}

/// One row of the "Weekday pattern" card.
struct WeekdayPatternRow: Equatable {
    let id: UUID
    let name: String
    /// One cell per weekday in calendar order: the share done, from 0 to 1,
    /// or nil for a weekday the habit was never due on.
    let cells: [Double?]

    /// The opacity of the accent green a cell is filled with, in the four
    /// shades of the mockup.
    static func shade(for fraction: Double) -> Double {
        switch fraction {
        case 0.9...: 1
        case 0.7...: 0.7
        case 0.45...: 0.4
        default: 0.15
        }
    }
}

/// One bar of the "On time or rescued" card.
struct RescueRow: Equatable {
    let id: UUID
    let name: String
    /// Nil when no routine day was due in the last 30 days.
    let split: SlotSplit?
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
    @State private var weekdayLabels: [String] = []
    @State private var patternRows: [WeekdayPatternRow] = []
    @State private var rescueRows: [RescueRow] = []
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
                    if !patternRows.isEmpty {
                        WeekdayPatternCard(labels: weekdayLabels, rows: patternRows)
                    }
                    if !rescueRows.isEmpty {
                        RescueCard(rows: rescueRows)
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
                Text(store.dayClock.namedDate(for: .now).formatted(.dateTime.weekday(.wide).month(.wide).day()))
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

    /// Reads the screen, now and a second after each day starts, until the
    /// view goes away.
    private func loadEachDay() async {
        repeat {
            // Taken before the read, so a day that turns during it is not
            // missed.
            let nextLoad = store.dayClock.endOfDay(for: .now).addingTimeInterval(1)
            load()
            try? await Task.sleep(for: .seconds(nextLoad.timeIntervalSinceNow))
        } while !Task.isCancelled
    }

    private func load() {
        do {
            let now = Date.now
            let clock = store.dayClock
            let stats = try store.habitStats(at: now)
            status = try store.todayStatus(at: now)

            let today = clock.startOfDay(for: now)
            let weekDays = clock.weekDays(of: now)
            let symbols = clock.calendar.veryShortWeekdaySymbols
            bars = stats.weekDailyScores().enumerated().map { offset, score in
                let date = offset < weekDays.count ? weekDays[offset] : today
                return WeekBar(
                    label: symbols[clock.weekday(of: date) - 1],
                    fraction: score?.fraction,
                    isToday: date == today
                )
            }
            thisWeek = stats.weekPercentage()
            lastWeek = stats.weekPercentage(inWeekOf: clock.startOfDay(now, plus: -7))

            let habits = try store.habits()
            rows = habits.map { habit in
                ThirtyDayRow(
                    id: habit.id,
                    name: habit.name,
                    percentage: stats.thirtyDayPercentage(for: habit),
                    streak: ThirtyDayRow.streakText(for: habit, stats: stats)
                )
            }
            weekdayLabels = stats.weekdayOrder.map { symbols[$0 - 1] }
            patternRows = habits.map { habit in
                WeekdayPatternRow(id: habit.id, name: habit.name, cells: stats.weekdayPattern(for: habit))
            }
            rescueRows = habits
                .filter { $0.secondChanceMinutes != nil }
                .map { RescueRow(id: $0.id, name: $0.name, split: stats.onTimeOrRescued(for: $0)) }
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Makes today the other day type. Only today changes; the weekday
    /// default stays as it is.
    private func switchDayType(from dayType: DayType) {
        write { try store.setDayType(dayType == .routine ? .free : .routine, for: store.dayKey(for: .now)) }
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

    /// Runs a store write, reads the screen again, then reloads the widget
    /// and the reminders so they follow.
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
                .contentShape(Circle())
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
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(width: ThirtyDayRow.percentageWidth, alignment: .trailing)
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

/// The border of a weekday the habit was never due on.
private let notDueBorder = Color(red: 0x4a / 255, green: 0x52 / 255, blue: 0x5b / 255)

/// "Weekday pattern": a row per habit and a column per weekday, each cell
/// shaded by how often the habit was done on that weekday over the last 8
/// weeks, or outlined when it was never due on it.
private struct WeekdayPatternCard: View {
    let labels: [String]
    let rows: [WeekdayPatternRow]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Weekday pattern")
                    .font(.system(size: 14, weight: .bold))
                Spacer()
                Text("last 8 weeks")
                    .font(.system(size: 12))
                    .foregroundStyle(AppColor.secondary)
            }
            HStack(spacing: 6) {
                Color.clear.frame(width: 74, height: 1)
                ForEach(Array(labels.enumerated()), id: \.offset) { _, label in
                    Text(label)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AppColor.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
            ForEach(rows, id: \.id) { row in
                HStack(spacing: 6) {
                    Text(row.name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .frame(width: 74, alignment: .leading)
                    ForEach(Array(row.cells.enumerated()), id: \.offset) { _, cell in
                        cellShape(cell)
                            .frame(maxWidth: .infinity)
                            .frame(height: 22)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(row.name)
                .accessibilityValue(accessibilityValue(row))
            }
            legend
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(AppColor.card, in: RoundedRectangle(cornerRadius: 18))
    }

    @ViewBuilder
    private func cellShape(_ cell: Double?, cornerRadius: CGFloat = 5) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius)
        if let cell {
            shape.fill(AppColor.accent.opacity(WeekdayPatternRow.shade(for: cell)))
        } else {
            shape.strokeBorder(notDueBorder, lineWidth: 1)
        }
    }

    private var legend: some View {
        HStack(spacing: 6) {
            Text("Rarely done")
            ForEach([0.0, 0.45, 0.7, 0.9], id: \.self) { fraction in
                cellShape(fraction, cornerRadius: 3).frame(width: 14, height: 10)
            }
            Text("Always done")
            Spacer(minLength: 0)
            cellShape(nil, cornerRadius: 3).frame(width: 14, height: 10)
            Text("Not due")
        }
        .font(.system(size: 11))
        .foregroundStyle(AppColor.secondary)
        .accessibilityHidden(true)
    }

    private func accessibilityValue(_ row: WeekdayPatternRow) -> String {
        zip(labels, row.cells)
            .map { label, cell in "\(label) \(cell.map(percentText) ?? "not due")" }
            .joined(separator: ", ")
    }
}

/// "On time or rescued": a bar per habit with a second-chance time, split
/// into on-time check-offs, second-chance check-offs and missed days over
/// the last 30 routine days.
private struct RescueCard: View {
    let rows: [RescueRow]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("On time or rescued")
                    .font(.system(size: 14, weight: .bold))
                Spacer()
                Text("last 30 days")
                    .font(.system(size: 12))
                    .foregroundStyle(AppColor.secondary)
            }
            ForEach(rows, id: \.id) { row in
                VStack(alignment: .leading, spacing: 6) {
                    Text(row.name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    bar(row.split)
                    Text(summary(row.split))
                        .font(.system(size: 12))
                        .foregroundStyle(AppColor.secondary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(row.name)
                .accessibilityValue(summary(row.split))
            }
            HStack(spacing: 14) {
                legendItem("On time") { RoundedRectangle(cornerRadius: 3).fill(AppColor.accent) }
                legendItem("Second chance") { RoundedRectangle(cornerRadius: 3).strokeBorder(AppColor.accent, lineWidth: 2) }
                legendItem("Missed") { RoundedRectangle(cornerRadius: 3).fill(trackColor) }
            }
            .font(.system(size: 11))
            .foregroundStyle(AppColor.secondary)
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(AppColor.card, in: RoundedRectangle(cornerRadius: 18))
    }

    /// The three segments side by side, each as wide as its share, leaving
    /// out any that is empty.
    private func bar(_ split: SlotSplit?) -> some View {
        let gap: CGFloat = 3
        let parts: [Double] = split.map { [$0.onTimeFraction, $0.rescuedFraction, $0.missedFraction] } ?? [0, 0, 1]
        let shown: [Int] = parts.indices.filter { parts[$0] > 0 }
        return GeometryReader { proxy in
            let width = max(0, proxy.size.width - gap * CGFloat(max(0, shown.count - 1)))
            HStack(spacing: gap) {
                ForEach(shown, id: \.self) { index in
                    segment(index).frame(width: width * parts[index])
                }
            }
        }
        .frame(height: 12)
    }

    @ViewBuilder
    private func segment(_ index: Int) -> some View {
        let shape = RoundedRectangle(cornerRadius: 4)
        switch index {
        case 0: shape.fill(AppColor.accent)
        case 1: shape.strokeBorder(AppColor.accent, lineWidth: 2)
        default: shape.fill(trackColor)
        }
    }

    private func summary(_ split: SlotSplit?) -> String {
        guard let split else { return "No routine days due yet" }
        return "On time \(percentText(split.onTimeFraction)) · Rescued \(percentText(split.rescuedFraction)) · Missed \(percentText(split.missedFraction))"
    }

    private func legendItem<Swatch: View>(_ title: String, @ViewBuilder swatch: () -> Swatch) -> some View {
        HStack(spacing: 5) {
            swatch().frame(width: 12, height: 10)
            Text(title)
        }
    }
}

#Preview {
    let store = AnchorStore(container: try! AnchorPersistence.makeContainer(inMemory: true))
    try! store.addSampleHabits()
    return StatsView(store: store, day: store.dayKey(for: .now))
        .preferredColorScheme(.dark)
}
