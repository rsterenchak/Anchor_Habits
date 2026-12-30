//
//  StatsViewTests.swift
//  AnchorTests
//

import Testing
import UIKit
@testable import Anchor

@MainActor
struct StatsViewTests {
    /// The widest percentage, "100%", fits its column in the "Last 30 days"
    /// card, and the column stays no wider than the streak's.
    @Test func thePercentageColumnFitsAHundredPercent() {
        let font = UIFont.systemFont(ofSize: 12, weight: .bold)
        let widest = ("100%" as NSString).size(withAttributes: [.font: font]).width

        #expect(ThirtyDayRow.percentageWidth >= widest)
        #expect(ThirtyDayRow.percentageWidth <= 44)
    }
}
