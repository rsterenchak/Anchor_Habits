//
//  DayKey.swift
//  Shared (Anchor app and AnchorWidgetExtension)
//

import Foundation

/// A local calendar day as a `"yyyy-MM-dd"` string.
///
/// Completions and day overrides store the day they belong to explicitly, so
/// fetching "a day" does not depend on time zone math over timestamps, and a
/// past-day correction can name its day directly. The format maps to a
/// Postgres `date` when sync arrives.
///
/// `string(for:)` names a plain calendar date. The app's day a moment falls
/// in, which follows the day-start time, comes from `DayClock.dayKey(for:)`.
nonisolated enum DayKey {
    static func string(for date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}
