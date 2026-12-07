# TODO LIST

- [x] **[LOW]** Remove the empty template unit test — Completed: 2026-12-07
  - Type: feature
  - Description: Anchor/AnchorTests/AnchorTests.swift holds only Xcode's empty example() test, which checks nothing. Delete the file. The real tests are in AnchorStoreTests.swift and must still pass.
  - File: `Anchor/AnchorTests/AnchorTests.swift`
  <!-- id: 3350f130-c731-41c8-b5a7-7b4b3fbbafd7 -->

- [x] **[MEDIUM]** Add the rules for which habits are due on a given day — Completed: 2026-12-07
  - Type: feature
  - Description: Add a function in Anchor/Shared that takes the habits, a date, that date's day type and the week's completions, and returns the habits due that day in anchor order. Every-day habits are always due, certain-days habits are due on their weekdays, and times-per-week habits are due until the week's target is met. A habit with skipOnFreeDays is not due on a free day. Cover each rule with tests and make no UI changes.
  - File: `Anchor/Shared/DaySchedule.swift`, `Anchor/AnchorTests/DayScheduleTests.swift`
  <!-- id: 6511c106-6ee3-4955-a4fd-9be3d26d4174 -->
