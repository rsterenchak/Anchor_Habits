//
//  YesterdayCard.swift
//  Anchor
//
//  The yesterday card from docs/mockups/yesterday-card.html, at the top of
//  the Today screen: what yesterday left open, with "I did it" on each row.
//

import SwiftUI

struct YesterdayCard: View {
    let review: YesterdayReview
    /// "I did it" on an open row.
    let logLater: (YesterdayRow) -> Void
    /// Undo on a row logged later.
    let undo: (YesterdayRow) -> Void
    /// The header button, which hides the card for the day.
    let hide: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(review.title)
                    .font(.system(size: 14, weight: .bold))
                Spacer()
                Button(review.hideTitle, action: hide)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppColor.secondary)
                    .padding(.horizontal, 6)
                    .frame(height: 44)
                    .accessibilityHint("Hides this card until tomorrow without changing any check-off")
            }
            ForEach(review.rows, id: \.id) { row in
                YesterdayRowView(row: row, logLater: { logLater(row) }, undo: { undo(row) })
            }
            Text("Only yesterday can be corrected. This card is gone tomorrow.")
                .font(.system(size: 12))
                .foregroundStyle(AppColor.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(AppColor.border, lineWidth: 1))
    }
}

/// One habit on the card: "I did it" while open, then a filled check,
/// "Logged later" and Undo.
private struct YesterdayRowView: View {
    let row: YesterdayRow
    let logLater: () -> Void
    let undo: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            if row.isLoggedLater {
                ZStack {
                    Circle().fill(AppColor.accent)
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .heavy))
                        .foregroundStyle(AppColor.card)
                }
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.name)
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                    Text("Logged later")
                        .font(.system(size: 12))
                        .foregroundStyle(AppColor.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button("Undo", action: undo)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppColor.text)
                    .padding(.horizontal, 16)
                    .frame(height: 44)
                    .overlay(Capsule().strokeBorder(AppColor.border, lineWidth: 1))
                    .accessibilityLabel("Undo \(row.name)")
            } else {
                Text(row.name)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("I did it", action: logLater)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(AppColor.background)
                    .padding(.horizontal, 16)
                    .frame(height: 44)
                    .background(AppColor.accent, in: Capsule())
                    .accessibilityLabel("I did \(row.name) yesterday")
            }
        }
    }
}

#Preview {
    YesterdayCard(
        review: YesterdayReview(day: "2026-12-08", rows: [
            YesterdayRow(id: UUID(), name: "Vitamins", isLoggedLater: true),
            YesterdayRow(id: UUID(), name: "LeetCode or debugging drill", isLoggedLater: false),
        ]),
        logLater: { _ in },
        undo: { _ in },
        hide: {}
    )
    .padding(20)
    .background(AppColor.background)
    .foregroundStyle(AppColor.text)
    .preferredColorScheme(.dark)
}
