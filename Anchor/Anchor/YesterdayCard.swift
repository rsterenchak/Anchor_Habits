//
//  YesterdayCard.swift
//  Anchor
//
//  The yesterday card from docs/mockups/yesterday-card.html, at the top of
//  the Today screen: what yesterday left open, with "I did it" on each row.
//  It starts closed as one quiet row and opens when that row is tapped.
//

import SwiftUI

struct YesterdayCard: View {
    let review: YesterdayReview
    /// Whether the card is open. The Today screen owns it and closes the
    /// card each time it appears; it is not saved.
    @Binding var isOpen: Bool
    /// "I did it" on an open row.
    let logLater: (YesterdayRow) -> Void
    /// Undo on a row logged later.
    let undo: (YesterdayRow) -> Void
    /// The link at the bottom, which hides the card for the day.
    let hide: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.25)) { isOpen.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Text(review.title)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 13, weight: .bold))
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                        .accessibilityHidden(true)
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppColor.secondary)
                .padding(.horizontal, 16)
                .frame(height: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
            .accessibilityHint(isOpen ? "Closes yesterday's habits" : "Shows yesterday's habits")

            if isOpen {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Did one of these yesterday and forget to check it off? Mark it here and it counts toward your streak. Only yesterday can be corrected.")
                        .font(.system(size: 13))
                        .lineSpacing(2)
                        .foregroundStyle(AppColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(review.rows, id: \.id) { row in
                        YesterdayRowView(row: row, logLater: { logLater(row) }, undo: { undo(row) })
                    }
                    Button(review.hideTitle, action: hide)
                        .buttonStyle(.plain)
                        .font(.system(size: 13, weight: .semibold))
                        .underline()
                        .foregroundStyle(AppColor.secondary)
                        .frame(height: 44)
                        .contentShape(Rectangle())
                        .accessibilityHint("Hides this card until tomorrow without changing any check-off")
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(AppColor.card, in: RoundedRectangle(cornerRadius: 14))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

/// One habit on the card: an outlined "I did it" while open, since filled
/// green is kept for things that are done, then a filled check,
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
                    .foregroundStyle(AppColor.accent)
                    .padding(.horizontal, 16)
                    .frame(height: 44)
                    .overlay(Capsule().strokeBorder(AppColor.accent, lineWidth: 1))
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
        isOpen: .constant(true),
        logLater: { _ in },
        undo: { _ in },
        hide: {}
    )
    .padding(20)
    .background(AppColor.background)
    .foregroundStyle(AppColor.text)
    .preferredColorScheme(.dark)
}
