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

- [x] **[MEDIUM]** Build the real widget faces from the mockup — Completed: 2026-12-07
  - Type: feature
  - Description: Replace the plain plumbing widget with the four faces in docs/mockups/widget.html: the routine-day "next up" face and the free-day checklist, each in medium and small, with the named undo chip and the day-type switch on medium. Take the day type from today's DayOverride and treat a day with no override as routine, and take the habits and their order from DaySchedule.dueHabits. Leave out the streak and 30-day percentage line, which has no data source yet. Give the five sample habits anchors, reminder times and schedules matching the mockup so the faces have real content.
  - File: `Anchor/AnchorWidget/AnchorWidget.swift`, `Anchor/AnchorWidget/WidgetIntents.swift`, `Anchor/Anchor/SampleHabits.swift`, `docs/mockups/widget.html`
  <!-- id: 56ddc8df-e5b3-4043-9e8c-94be3538ef41 -->

- [x] **[MEDIUM]** Remove the template UI tests that slow and break CI — Completed: 2026-12-07
  - Type: bug
  - Description: Anchor/AnchorUITests/AnchorUITests.swift holds only Xcode's template tests, testExample and testLaunchPerformance, which launch the app and assert nothing. They take about six minutes per test pass on the CI runner, and testExample has failed there with "does not have a process ID". Delete both test methods so the UI test target has no tests, and confirm ./scripts/xcode-test.sh still passes and reports its time.
  - File: `Anchor/AnchorUITests/AnchorUITests.swift`
  <!-- id: ee54e6ea-14ce-4519-8b45-1c22765859f3 -->

- [x] **[MEDIUM]** Restore the widget mockup and stop runs deleting mockups — Completed: 2026-12-07
  - Type: bug
  - Description: PR #9 deleted docs/mockups/widget.html and removed the sentence in project.md that referenced it, before the widget had been checked on screen and before its streak line was built. Restore both from the commit before 24f8249. In CLAUDE.md, change the mockups rule so that a run never deletes a mockup; only Robert deletes one, after confirming the surface on screen.
  - File: `docs/mockups/widget.html`, `project.md`, `CLAUDE.md`
  <!-- id: 88c97b65-49db-4d1b-a78e-efb22b7cb3e4 -->

- [x] **[MEDIUM]** Add work-day settings and resolve each day's type — Completed: 2026-12-08
  - Type: feature
  - Description: Store which weekdays are work days in the App Group, defaulting to Monday through Friday, readable by both the app and the widget. Add a function in Anchor/Shared that resolves any date to routine or free: that day's DayOverride wins, otherwise a work day is routine and any other day is free. Make AnchorStore.todayStatus use it in place of treating a day with no override as routine. Cover the default, an override in each direction and a changed work-day set with tests, and add no settings screen.
  - File: `Anchor/Shared/DayTypeResolver.swift`, `Anchor/Shared/TodayStatus.swift`, `Anchor/AnchorTests/DayTypeResolverTests.swift`
  <!-- id: 0bea5fee-b6b9-431f-bd4e-838747b328b2 -->

- [x] **[MEDIUM]** Show only due habits in the app list and stamp the real slot on check-offs — Completed: 2026-12-08
  - Type: feature
  - Description: The app's list in Anchor/Anchor/ContentView.swift still shows every habit every day and records every check-off as slot primary, while the widget already uses AnchorStore.todayStatus. Build the app list from todayStatus so it shows today's due habits in the same order as the widget. Move the slot choice into AnchorStore.checkOff so callers stop passing one: freeDay on a free day, window for a habit with a window end, secondChance when the habit has a second-chance time and the check-off is later than halfway between its reminder time and that time, otherwise primary. Cover each slot rule with tests, remove AnchorStore.status(on:), DayStatus and DayProgress if nothing else uses them, and rename the stale test aDayWithNoOverrideIsARoutineDay.
  - File: `Anchor/Anchor/ContentView.swift`, `Anchor/Shared/AnchorStore.swift`, `Anchor/Shared/TodayStatus.swift`, `Anchor/AnchorWidget/WidgetIntents.swift`, `Anchor/AnchorTests/AnchorStoreTests.swift`, `Anchor/AnchorTests/TodayStatusTests.swift`
  <!-- id: ad033895-5a59-4222-9876-10184ff71094 -->
