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

- [x] **[MEDIUM]** Derive each habit's streak, 30-day percentage and the daily score from completion records — Completed: 2026-12-08
  - Type: feature
  - Description: Add a nonisolated `HabitStats` in Anchor/Shared/HabitStats.swift that takes habits, completions, a date, a calendar and a closure giving each day's `DayType`, and computes nothing stored. Streak counts consecutive due days checked off back from the date (today still open does not break it; days a habit is not scheduled, and free days for skip-on-free-days habits, are skipped rather than counted as misses); a times-per-week habit's streak counts consecutive weeks that met the target, with the current week counting only once met. The 30-day percentage is due days done over due days in the last 30 days, and never drops to zero because one day was missed; the daily score is done over due for one day. Undone (soft-deleted) completions are ignored. Cover each rule with Swift Testing tests.
  - Implementation notes: Freezes are not part of this item; they wait on the open question about how freezes are banked and spent. For a times-per-week habit the 30-day percentage is an assumption to confirm in review: check-offs in the window over the target times 30/7, capped at 100%.
  - File: `Anchor/Shared/HabitStats.swift`, `Anchor/AnchorTests/HabitStatsTests.swift`
  <!-- id: 04231180-cad4-489c-94af-8603df813ebf -->

- [x] **[MEDIUM]** Show each habit's streak and 30-day percentage on the widget — Completed: 2026-12-08
  - Type: feature
  - Description: The widget faces left out the streak line because there was no data source, and HabitStats now provides one. Add each due habit's streak and 30-day percentage to AnchorStore.todayStatus, and show them as in docs/mockups/widget.html: on the routine medium face, a line under the habit name reading like "3-day streak · 60% of last 30 days", and on the free-day medium face, the short streak such as "3d" at the right of each row. For a times-per-week habit use weeks ("3-week streak") and keep the existing "2/4 wk" count. When the streak is zero show "No streak yet", and omit the percentage when there is no history. Cover the new status fields with tests.
  - File: `Anchor/Shared/TodayStatus.swift`, `Anchor/AnchorWidget/AnchorWidget.swift`, `Anchor/AnchorTests/TodayStatusTests.swift`, `docs/mockups/widget.html`
  <!-- id: 0c95f69e-f815-4400-b803-1cd2bb3ffc4c -->

- [x] **[MEDIUM]** Add streak freezes, derived from completion records — Completed: 2026-12-08
  - Type: feature
  - Description: Extend HabitStats so streaks account for freezes, computed by replaying completion history day by day with nothing stored. There is one shared pool: it gains a freeze each time any every-day or certain-days habit's streak reaches a multiple of 7, and holds at most 3. When a day ends with such a habit due and not done, one banked freeze is spent on it, in the same habit order as DaySchedule.dueHabits; a frozen day keeps the streak unbroken without adding to it, and still counts as missed in the 30-day percentage. Times-per-week habits neither earn nor use freezes. Expose the current banked count, cover earning, the cap, spending order, a miss with an empty pool and weekly habits with tests, update the freeze line in project.md to state these rules, and make no UI changes.
  - File: `Anchor/Shared/HabitStats.swift`, `Anchor/AnchorTests/HabitStatsTests.swift`, `project.md`
  <!-- id: b2b7057b-63f1-4591-9c02-b444364ad8da -->

- [x] **[MEDIUM]** Add the habit editor so real habits can be created and edited — Completed: 2026-12-08
  - Type: feature
  - Description: The only way to get habits today is the "Add sample habits" button. Build the one-form editor in docs/mockups/habit-editor.html, in its colours and layout: name, how often (every day, certain days with weekday chips, times a week with a stepper), skip on free days, anchor chosen from the reusable list with "New anchor", reminder time, second chance, reminder level and delete. Add an optional "Open until" time under the reminder time for window habits, which the mockup does not draw. Open the editor from ContentView with a "New habit" button and by tapping a habit, and list all habits in a plain second section there so one that is not due today can still be opened; the tab bar and Habits screen come later. Add AnchorStore methods to update and soft-delete a habit, with tests, and reload the widget after every save or delete.
  - File: `Anchor/Anchor/HabitEditorView.swift`, `Anchor/Anchor/ContentView.swift`, `Anchor/Shared/AnchorStore.swift`, `Anchor/AnchorTests/AnchorStoreTests.swift`, `docs/mockups/habit-editor.html`
  <!-- id: d6eb3803-885a-4374-a5a3-cfeac6806046 -->

- [x] **[MEDIUM]** Add the tab bar and build the Today screen from the mockup — Completed: 2026-12-08
  - Type: feature
  - Description: Replace the plain list in ContentView with a three-tab app: Today, Stats and Habits, with the icons and graphite colours in docs/mockups/today-screen.html, dark regardless of the system setting. Build the Today tab from that mockup: weekday and date header with a day-type button that switches today between routine and free, a score card with "N of M done today", the segment bar and the banked freeze count, then today's due habits as rows with a check-off circle, name, anchor line and streak. Group rows by reminder time into Morning, Afternoon and Evening, with "Any time" for habits that have none, and show "again <second-chance anchor>" or "Open until <time>" on the anchor line where they apply. Until their own screens exist, put the current plain "All habits" list and "New habit" button on the Habits tab and a one-line placeholder on the Stats tab, and open the app on Today.
  - File: `Anchor/Anchor/ContentView.swift`, `Anchor/Anchor/TodayView.swift`, `Anchor/Shared/TodayStatus.swift`, `Anchor/AnchorTests/TodayStatusTests.swift`, `docs/mockups/today-screen.html`
  <!-- id: e0fe2b3f-0c7a-4166-8d5a-617afd9f4494 -->

- [x] **[LOW]** Stop long habit names being cut off on the free-day widget — Completed: 2026-12-08
  - Type: bug
  - Description: On the medium free-day face, "External rotations" is truncated to "External rotati…" because the short streak shares the row. Let the name shrink to 85% of its size before truncating, and hide the row's short streak when the full name still does not fit. Keep the times-per-week count visible, since that is the only place it shows.
  - File: `Anchor/AnchorWidget/AnchorWidget.swift`
  <!-- id: ade6dde9-1b40-4094-b97e-7346ba9e9583 -->

- [x] **[MEDIUM]** Build the Habits screen from the mockup — Completed: 2026-12-08
  - Type: feature
  - Description: Replace the plain list on the Habits tab with the screen in docs/mockups/habits-screen.html: a "Habits" header with the active count, the banked freezes and a "New habit" button, then one card per habit, including habits not due today. Each card shows the name, a schedule and anchor line, the streak and 30-day percentage, a four-week heatmap with the oldest day first, and a check-off circle for today that is disabled when the habit is not due. Tapping a card opens the existing editor. Add a HabitStats function that returns done, missed or not due for each of a habit's last 28 days, with tests.
  - File: `Anchor/Anchor/HabitsView.swift`, `Anchor/Anchor/ContentView.swift`, `Anchor/Shared/HabitStats.swift`, `Anchor/AnchorTests/HabitStatsTests.swift`, `docs/mockups/habits-screen.html`
  <!-- id: b4ea4267-670d-482a-a398-d2753d11a284 -->

- [x] **[MEDIUM]** Build the Stats screen from the mockup and make it the home tab — Completed: 2026-12-09
  - Type: feature
  - Description: Replace the placeholder on the Stats tab with the screen in docs/mockups/stats-screen.html and open the app on it. Build the header with the anchor mark drawn from the mockup's SVG paths, the name "Anchor", the date and the day-type button; a strip of today's due habits as check-off circles with names, scrolling sideways past five; a "This week" card with one bar per day of the calendar week for the daily score, today highlighted and future days as stubs, plus the line "N% so far · last week M%"; and a "Last 30 days" card with one row per habit showing its percentage bar, percentage and streak. Add HabitStats functions for a week's daily scores and a week's overall percentage, with tests.
  - File: `Anchor/Anchor/StatsView.swift`, `Anchor/Anchor/ContentView.swift`, `Anchor/Shared/HabitStats.swift`, `Anchor/AnchorTests/HabitStatsTests.swift`, `docs/mockups/stats-screen.html`
  <!-- id: 7820aa65-54e0-4098-a95d-c3cd0d339fca -->

- [x] **[MEDIUM]** Add the weekday pattern and on-time-or-rescued cards to the Stats screen — Completed: 2026-12-09
  - Type: feature
  - Description: Add the two cards drawn at the bottom of docs/mockups/stats-screen.html, below "Last 30 days". "Weekday pattern" is a grid with a row per habit and a column per weekday in calendar order; each cell shows how often the habit was done on that weekday over the last 8 weeks, using the four shades and thresholds in the mockup's header comment, and is outlined when the habit was never due on that weekday. "On time or rescued" has a bar per habit that has a second-chance time, split into primary-slot check-offs, second-chance check-offs and missed days over the last 30 days, counting routine days only, with the percentages written beneath. Add HabitStats functions for both, with tests, and hide the second card when no habit has a second chance.
  - File: `Anchor/Anchor/StatsView.swift`, `Anchor/Shared/HabitStats.swift`, `Anchor/AnchorTests/HabitStatsTests.swift`, `docs/mockups/stats-screen.html`
  <!-- id: 0f9f97ca-1e89-4eda-bd94-a3ceecbf499d -->

- [x] **[MEDIUM]** Add a work-days setting to the Habits screen — Completed: 2026-12-09
  - Type: feature
  - Description: The weekday default for a day's type reads WorkDays, which cannot be changed anywhere in the app. Add a "Work days" row at the bottom of the Habits screen showing the current days in short form, such as "Mon–Fri". It opens a sheet with seven weekday chips in calendar order, styled like the "Certain days" chips in HabitEditorView, and one line explaining that other days default to free days. Save through WorkDays.save, reload the widget timelines after saving, and refresh the day-type button and due lists when the sheet closes. Cover the short-form label with tests, including non-adjacent days and no days.
  - File: `Anchor/Anchor/HabitsView.swift`, `Anchor/Anchor/WorkDaysSheet.swift`, `Anchor/Shared/DayTypeResolver.swift`, `Anchor/AnchorTests/DayTypeResolverTests.swift`
  <!-- id: bc9160a5-895d-4812-b8cb-75c092f55aa5 -->

- [x] **[MEDIUM]** Add the reminder plan: which notifications are due and when — Completed: 2026-12-09
  - Type: feature
  - Description: Add a pure function in Anchor/Shared that returns the notifications to schedule for a span of days, given the habits, completions, each day's type and the current time, and schedules nothing itself. On a routine day a gentle habit gets one nudge at its reminder time; a persistent habit also gets a follow-up one hour later and a last call three hours after the nudge, or 30 minutes before its window closes when it has one; any habit with a second chance gets a nudge at that time; log-only habits and habits that are done or not due get none. On a free day there are no per-habit reminders, only a nudge at 12:00 and a sweep at 8:00 PM, each only when something due is still open. Give every planned notification a stable identifier built from habit, day and kind, drop any whose time has passed, return at most 60 in time order, and cover each rule with tests.
  - File: `Anchor/Shared/ReminderPlan.swift`, `Anchor/AnchorTests/ReminderPlanTests.swift`
  <!-- id: 23958efa-af6f-466c-afde-5792d58d7f72 -->

- [x] **[MEDIUM]** Schedule the reminder plan as local notifications — Completed: 2026-12-09
  - Type: feature
  - Description: Add a ReminderScheduler in Anchor/Shared that builds the next 7 days of ReminderPlan from the store (habits, live completions, and each day's type from overrides and work days) and makes the pending local notifications match it: remove pending requests the plan no longer contains and add the rest under the plan's identifiers, doing nothing when notifications are not authorized. A per-habit notification's title is the habit's name and its body says in a few words which reminder it is, with the anchor name where the habit has one; the free-day ones say habits are still open and give no count, because a count goes stale. Keep the text and the remove/add decision as pure functions with tests. In the app, refresh at launch, on each return to the foreground, and everywhere the app already calls WidgetCenter.shared.reloadAllTimelines() after a write. Ask for notification permission the first time the app is open with at least one habit that is not log-only, show banners while the app is open, and when permission is denied show a "Reminders are off" row under Work days on the Habits screen that opens the app's notification settings. No notification action buttons in this task.
  - File: `Anchor/Shared/ReminderScheduler.swift`, `Anchor/AnchorTests/ReminderSchedulerTests.swift`, `Anchor/Anchor/AnchorApp.swift`, `Anchor/Anchor/ContentView.swift`, `Anchor/Anchor/TodayView.swift`, `Anchor/Anchor/StatsView.swift`, `Anchor/Anchor/HabitsView.swift`, `Anchor/Anchor/HabitEditorView.swift`, `Anchor/Anchor/WorkDaysSheet.swift`
  <!-- id: 58f0822b-b1e0-4994-9dbd-157f212c4006 -->

- [x] **[LOW]** Keep a windowed habit's reminders inside its window — Completed: 2026-12-09
  - Type: bug
  - Description: ReminderPlan places a persistent habit's last call 30 minutes before its window closes without comparing it to the other reminders. A habit reminded at 9:00 with a window that closes at 9:45 gets its last call at 9:15 and its follow-up at 10:00, after the window has closed; a window that closes at 9:20 puts the last call at 8:50, before the nudge. For a habit with a window, drop the last call when it is not after the nudge, drop the follow-up when it is not before the last call, and drop a nudge or follow-up at or after the window's end. Leave the second-chance nudge as it is. Add a test for each case.
  - File: `Anchor/Shared/ReminderPlan.swift`, `Anchor/AnchorTests/ReminderPlanTests.swift`
  <!-- id: 2349c640-a24b-4a38-975f-952c1d9ce1ed -->

- [x] **[MEDIUM]** Add an optional reason to each habit and show it in its reminders — Completed: 2026-12-09
  - Type: feature
  - Description: Add an optional `why` string to Habit, set through AnchorStore's createHabit and updateHabit, with an existing store opening unchanged and old habits having none. In the habit editor add a single-line "Why it matters" field directly under the habit name, optional, trimmed, limited to 120 characters, with a placeholder such as "So my shoulder stays fixed". In ReminderText, when a habit has a reason, a per-habit notification's body is the reason and its subtitle carries what the body carries today, except that the first nudge's subtitle is only the anchor name, or empty when there is no anchor; a habit with no reason keeps today's title and body exactly. ReminderRequest and the remove/add decision must treat a changed subtitle like a changed body, so editing a reason replaces the pending notifications. Free-day reminders do not change. Cover the text for each kind with and without a reason, and saving, editing and clearing a reason, with tests.
  - File: `Anchor/Shared/Habit.swift`, `Anchor/Shared/AnchorStore.swift`, `Anchor/Shared/ReminderScheduler.swift`, `Anchor/Anchor/HabitEditorView.swift`, `Anchor/AnchorTests/ReminderSchedulerTests.swift`, `Anchor/AnchorTests/AnchorStoreTests.swift`
  <!-- id: 4a9883d6-722d-4823-af27-f3e688c7e427 -->

- [x] **[MEDIUM]** Add Done and Snooze buttons to habit reminders — Completed: 2026-12-09
  - Type: feature
  - Description: Give every per-habit reminder a notification category with two actions, Done and Snooze, neither of which opens the app, and put the habit's id and day in the notification's userInfo. ReminderRequest must carry the category and count it toward equality, so reminders already pending without buttons are replaced on the next refresh; free-day reminders get no buttons. Done checks the habit off through a newly opened container when the reminder's day is today and does nothing to the store when it is an earlier day, then clears that habit's delivered reminders for the day, reloads the widget timelines, and tells an open app to reload its store the way a return to the foreground does. Snooze schedules one notification 30 minutes later under `<habit id>.<day>.snooze`, worded like the others with the label "Snoozed" and carrying the same buttons, and schedules nothing when that time falls on the next day. A refresh keeps a pending snooze while its habit is still open on that day and removes it once the habit is done, not due or deleted. Each action awaits a reminder refresh before its handler returns, because the system suspends the app once it does. Tapping the notification itself opens the app on the Today tab. Keep what an action does, the snooze time and the keep-or-remove rule as pure functions with tests.
  - File: `Anchor/Shared/ReminderScheduler.swift`, `Anchor/Anchor/AnchorApp.swift`, `Anchor/Anchor/ContentView.swift`, `Anchor/AnchorTests/ReminderSchedulerTests.swift`
  <!-- id: 3208513f-4551-4dd4-8073-eb343f7dd247 -->

- [x] **[LOW]** Fire reminders at the right clock time on daylight-saving days — Completed: 2026-12-09
  - Type: bug
  - Description: ReminderPlan turns a reminder's minutes after midnight into a date by adding minutes to the start of the day. On the two days a year the clocks change, the day is 23 or 25 hours long, so every reminder after the change fires an hour early or late. Build each time from the day's hour and minute in the calendar instead, so 8:00 AM means 8:00 AM on the clock; a time inside the skipped hour in spring moves to the next valid time. Add tests for the spring and autumn changeover days in a time zone that observes them, and for an ordinary day.
  - File: `Anchor/Shared/ReminderPlan.swift`, `Anchor/AnchorTests/ReminderPlanTests.swift`
  <!-- id: ca43325a-23c7-4f60-bec3-6b2ad33670aa -->

- [x] **[MEDIUM]** Refresh reminders from the widget's buttons — Completed: 2026-12-09
  - Type: feature
  - Description: A check-off, undo or day-type switch made on the widget leaves the pending notifications as they were until the app is next opened, so a habit checked off on the widget still gets its follow-up and last call. After each intent in WidgetIntents.swift writes, await a reminder refresh through the same newly opened store, before the intent returns. Give ReminderScheduler's refresh a way to never ask for notification permission and use it here: the widget must not show the permission prompt, and does nothing when notifications are not authorized. A check-off from the widget also clears that habit's delivered reminders for today, as Done on a notification does. Update the scheduler's comment that says only the app calls it. Whether a widget process is allowed to read and change the app's pending notifications is not confirmed; this task builds it and Robert checks the result on a simulator, so do not describe the behaviour as verified in the PR or in CLAUDE.md.
  - File: `Anchor/AnchorWidget/WidgetIntents.swift`, `Anchor/Shared/ReminderScheduler.swift`, `Anchor/AnchorTests/ReminderSchedulerTests.swift`
  <!-- id: 709ff87b-704e-417f-94fb-77ceed2f2989 -->

- [x] **[LOW]** Order the editor's weekday chips like the work-days sheet — Completed: 2026-12-09
  - Type: bug
  - Description: The habit editor's "Certain days" chips come from a fixed Monday-first list (`weekdayChips` in HabitEditorView), while the work-days sheet orders its chips with `WorkDays.weekOrder(calendar:)`, which follows the phone's calendar. On a US phone one starts on Monday and the other on Sunday. Build the editor's chips from `WorkDays.weekOrder` with the store's calendar so both screens start the week on the same day, and keep each chip's letter, accessibility name and weekday number unchanged.
  - File: `Anchor/Anchor/HabitEditorView.swift`
  <!-- id: c6b05332-8b00-4154-8d20-69e35ac83370 -->

- [x] **[LOW]** Clear two leftovers in the reminder code — Completed: 2026-12-09
  - Type: bug
  - Description: `ReminderActions.snoozeRequest` is nonisolated but reads `ReminderScheduler.fireAtComponents`, which is on the main actor; the compiler warns today and Swift 6 mode makes it an error. Make the constant reachable from nonisolated code without changing what it holds. Separately, the Done handler in AnchorApp.swift clears delivered reminders with its own inline copy of the logic that `ReminderScheduler.clearDelivered(habitID:day:)` now provides; call the helper instead so the app and the widget clear the same way. No behaviour changes, and the existing tests must pass unchanged.
  - File: `Anchor/Shared/ReminderScheduler.swift`, `Anchor/Anchor/AnchorApp.swift`
  <!-- id: d69e0263-7d93-4e67-b8ac-299d8478a85d -->

- [x] **[MEDIUM]** Add the yesterday card to the Today screen — Completed: 2026-12-09
  - Type: feature
  - Description: Build the card in docs/mockups/yesterday-card.html at the top of the Today screen, above the score card; the mockup's header comment holds the rules. It lists the habits that were due yesterday, by yesterday's day type, and have no live check-off, leaving out times-per-week habits. "I did it" records a completion whose day is yesterday and whose completedAt is now, with a new CompletionSlot case `loggedLater`; that row then shows "Logged later" with an Undo that soft-deletes it. The completion counts toward the streak, the freezes and the 30-day percentage like any other, and HabitStats.onTimeOrRescued leaves a `loggedLater` day out of all three counts. The header button hides the card for that day, kept in the App Group's UserDefaults as yesterday's day key, and reads "Hide" once no row is open. The card does not show when nothing was left open and nothing was logged later. After each write reload the widget timelines and refresh the reminders. Put the decision of which habits the card lists in Anchor/Shared as a pure function, and cover it, the logged-later completion, a streak kept alive by one, Undo, and the on-time exclusion with tests.
  - File: `Anchor/Shared/ModelTypes.swift`, `Anchor/Shared/YesterdayReview.swift`, `Anchor/Shared/AnchorStore.swift`, `Anchor/Shared/HabitStats.swift`, `Anchor/Anchor/YesterdayCard.swift`, `Anchor/Anchor/TodayView.swift`, `Anchor/AnchorTests/YesterdayReviewTests.swift`, `docs/mockups/yesterday-card.html`
  <!-- id: 3288d5cf-6501-42c1-b0b4-352df8a193c3 -->

- [x] **[MEDIUM]** Make the yesterday card a closed row that opens — Completed: 2026-12-10
  - Type: feature
  - Description: The yesterday card on the Today screen is always fully open, takes more room than today's own list, and its filled green "I did it" buttons compete with the check-offs. Rebuild YesterdayCard to match the redrawn docs/mockups/yesterday-card.html, whose header comment holds the rules: it starts closed as one quiet row with the title and a chevron, and tapping the row opens it with an animation to show one explaining sentence, the habit rows and a text link that hides the card. "I did it" becomes an outlined button, because filled green is kept for things that are done; the logged-later row and Undo stay as they are. Whether the card is open is not saved, so it is closed each time the Today screen appears. Replace the header's hide button with the link at the bottom, and change YesterdayReview.hideTitle to "I missed these. Hide until tomorrow" while a row is open and "Hide until tomorrow" when none is, updating its tests. The row's accessibility says whether it is expanded. What the card lists, what "I did it" records and when the card shows do not change.
  - File: `Anchor/Anchor/YesterdayCard.swift`, `Anchor/Anchor/TodayView.swift`, `Anchor/Shared/YesterdayReview.swift`, `Anchor/AnchorTests/YesterdayReviewTests.swift`, `docs/mockups/yesterday-card.html`
  <!-- id: 471dc708-5cb9-4233-a854-e7657cdca399 -->

- [x] **[MEDIUM]** Add the pause record and make a paused habit not due — Completed: 2026-12-12
  - Type: feature
  - Description: Add a HabitPause model in Anchor/Shared (a synced record like DayOverride, added to AnchorPersistence.schema) holding a first day and a last day as DayKey strings, an optional reason (sick, injured, travelling, other) stored by raw value, whether it covers all habits, and otherwise the ids of the habits it covers. Give AnchorStore methods to read the pauses, to set the one live pause (a pause whose last day is today or later; setting while one is live updates it), to move its last day one day later up to 30 days after its first day, and to end it now so today is the first day back, removing a pause ended on its own first day. Give DaySchedule.dueHabits a pauses parameter with no default value, so the compiler finds every caller, and pass the store's pauses from HabitStats, TodayStatus, ReminderPlan, ReminderScheduler and YesterdayReview. A habit is not due on a day inside a pause that covers it, unless it has a live check-off on that day, in which case the day counts as done as usual. For a times-per-week habit, a week with a paused day that misses its target neither counts toward nor breaks the weekly streak, and paused days are left out of the span its 30-day percentage is measured over. No screen changes in this task. Cover with tests: not due while paused, due again the day after, the check-off exception, a daily streak held across a pause with no freeze spent, the 30-day percentage, both times-per-week rules, no reminders planned for a paused habit, and each store method. docs/mockups/pause-sheet.html lists the rules in its header comment.
  - File: `Anchor/Shared/HabitPause.swift`, `Anchor/Shared/ModelTypes.swift`, `Anchor/Shared/AnchorStore.swift`, `Anchor/Shared/DaySchedule.swift`, `Anchor/Shared/HabitStats.swift`, `Anchor/Shared/TodayStatus.swift`, `Anchor/Shared/ReminderPlan.swift`, `Anchor/Shared/ReminderScheduler.swift`, `Anchor/Shared/YesterdayReview.swift`, `Anchor/AnchorTests/HabitPauseTests.swift`, `docs/mockups/pause-sheet.html`
  <!-- id: bf93042f-6dfc-4336-bb37-5195d070c9fd -->

- [x] **[MEDIUM]** Add pausing to the Today screen: day menu, pause sheet and banner — Completed: 2026-12-12
  - Type: feature
  - Description: Build docs/mockups/pause-sheet.html and docs/mockups/pause-banner.html on the Today screen, following the rules in their header comments, on top of the HabitPause store methods that already exist. The header pill stops flipping the day type and becomes a menu: Routine day, Free day (the current one checked), then "Pause habits…", which reads "Edit pause…" while a pause is live and is disabled when there are no habits. The sheet picks which habits (all checked to start), Starting today or yesterday, a length of 1 day, 3 days, 1 week or a picked last day up to 30 days after the first, and an optional reason, and its button and note name the day the habits come back. Editing a live pause opens the sheet filled in, keeps its first day and hides the Starting row. While a pause covers today, the banner sits at the top of Today above the yesterday card: "Add a day" calls extendPause and is disabled at the 30-day limit, "End pause now" calls endPause, and tapping the banner elsewhere opens the sheet. Put the wording and day arithmetic in Anchor/Shared as pure functions with tests, because the widget will reuse them: the last day from a start and a length, the return day written as "tomorrow", a weekday name within six days or a short date beyond that, the button title, and the banner's two lines. After each pause write, reload the widget timelines and refresh the reminders.
  - File: `Anchor/Anchor/TodayView.swift`, `Anchor/Anchor/PauseSheet.swift`, `Anchor/Anchor/PauseBanner.swift`, `Anchor/Shared/PauseSummary.swift`, `Anchor/AnchorTests/PauseSummaryTests.swift`, `docs/mockups/pause-sheet.html`, `docs/mockups/pause-banner.html`
  <!-- id: 28e2b667-440e-42d4-8aa9-a143600094cf -->

- [x] **[MEDIUM]** Add the paused face to the widget — Completed: 2026-12-12
  - Type: feature
  - Description: Build docs/mockups/widget-paused.html as a third widget face, following the rules in its header comment. Add to TodayStatus what the widget needs about a pause that covers today: how many habits it covers, whether it covers all of them, its reason and its last day, filled in by todayStatus(at:). When no habit is due today and a pause covers today, the medium and small widgets show the paused face instead of the routine or free face; when any habit is still due they show their usual face with the paused habits left out, as they do now. The headline is "Back" plus PauseSummary's return phrase ("Back Monday", "Back tomorrow", "Back Dec 21"), the grey label is "Paused" plus the reason on the medium face, and the medium third line reads "All 5 habits paused. Streaks are held." or "2 habits paused. Streaks are held."; add that wording to PauseSummary with tests. The medium face has one button, "End pause now", backed by a new EndPauseIntent in WidgetIntents.swift that calls endPause, reloads all timelines and awaits a reminder refresh with askPermission false, like the other intents. The small face has no button. Test the new TodayStatus fields, including a pause that covers only habits not due today and a day with no pause.
  - File: `Anchor/AnchorWidget/AnchorWidget.swift`, `Anchor/AnchorWidget/WidgetIntents.swift`, `Anchor/Shared/TodayStatus.swift`, `Anchor/Shared/PauseSummary.swift`, `Anchor/AnchorTests/TodayStatusTests.swift`, `Anchor/AnchorTests/PauseSummaryTests.swift`, `docs/mockups/widget-paused.html`
  <!-- id: 43425aaf-6b1e-4283-a736-9f8a69df457c -->

- [x] **[MEDIUM]** Remind the evening before paused habits come back — Completed: 2026-12-12
  - Type: feature
  - Description: A pause ends on its own, so the day before the habits return there should be one notification saying so, with a way to extend it. Add a PlannedReminder kind `pauseEnding`, planned at 8:00 PM on a pause's last day when that time is still ahead, with an identifier built from the pause's id and last day so that moving the last day replaces it. It is planned only for the live pause, counts toward the plan's limit of 60 like any other, and is dropped when the pause ends or is removed. Its title is "Habits resume tomorrow" and its body says how many come back, using PauseSummary ("All 5 habits come back tomorrow." or "2 habits come back tomorrow."); the reason for the pause never appears in it. Give it its own notification category with one action, "Add a day", which runs in the app in the background like Done and Snooze: it calls extendPause through a newly opened store, reloads the widget timelines, tells an open app to reload, and awaits a reminder refresh before returning. At the 30-day limit the action does nothing. Tapping the notification itself opens the app on the Today tab. Cover with tests: planned on the last day only, not planned once 8:00 PM has passed, replaced when the pause is extended, gone when the pause ends, the wording, and what the action does including at the limit.
  - File: `Anchor/Shared/ReminderPlan.swift`, `Anchor/Shared/ReminderScheduler.swift`, `Anchor/Shared/PauseSummary.swift`, `Anchor/Anchor/AnchorApp.swift`, `Anchor/AnchorTests/ReminderPlanTests.swift`, `Anchor/AnchorTests/ReminderSchedulerTests.swift`
  <!-- id: 69746bba-b177-40d4-8a3f-f66362701c68 -->

- [x] **[MEDIUM]** Back up automatically to a folder the user picks — Completed: 2026-12-16
  - Type: feature
  - Description: Add a "Backup folder" row to the Habits screen under "Export data". Tapping it when no folder is set opens the system folder picker; the app keeps a security-scoped bookmark to the chosen folder under a new UserDefaults key and writes a backup at once. A backup is the same file the export produces, named like "Anchor backup 2026-12-12.json", written through file coordination so an iCloud Drive folder works. After that the app writes one whenever it becomes active or handles a notification action and no backup has been written yet that day, then deletes its own backup files beyond the newest seven, matching them by that name pattern and touching no other file in the folder. Never write a backup when the store failed to open. The row's value text shows the folder's name and the last backup ("today", "yesterday", "4 days ago"), or that the folder can no longer be reached, in which case tapping it asks for the folder again. Tapping the row when a folder is set offers "Back up now", "Change folder" and "Turn off". A failed write is recorded and shown on the row, and never crashes or blocks the app. Keep as pure functions with tests: whether a backup is due, the file name, which files to delete, and the row's text. Writing to the folder from a background launch is not confirmed to work; do not describe it as verified.
  - File: `Anchor/Anchor/BackupFolder.swift`, `Anchor/Anchor/HabitsView.swift`, `Anchor/Anchor/AnchorApp.swift`, `Anchor/Anchor/ContentView.swift`, `Anchor/Shared/DataExport.swift`, `Anchor/AnchorTests/BackupFolderTests.swift`
  <!-- id: fea22839-2f5c-4022-ac40-e697d443ceb9 -->

- [x] **[MEDIUM]** Add an export of all data to a file — Completed: 2026-12-16
  - Type: feature
  - Description: The store on the phone has no backup. Add an "Export data" row to the Habits screen under the Work days row, in the same style, whose value text is the date of the last export or "Never". Tapping it writes one JSON file named like "Anchor export 2026-12-12.json" and opens the system share sheet with it, so it can be saved to Files or iCloud Drive. The file holds a format version of 1, the export time, the work days, and every record of every model in AnchorPersistence.schema (habits, anchors, completions, day overrides, pauses), soft-deleted ones included, with every stored property and with relationships written as ids. Build it in Anchor/Shared from Codable value types that mirror the models, with ISO 8601 dates and sorted keys, as a function that returns Data and changes nothing in the store. This task does not add an import. Remember the last export date under a new App Group UserDefaults key. Cover with tests: the file decodes back to the same values, a soft-deleted record is included, a completion and a habit point at the right ids, a pause and a day override are included, and exporting twice from an unchanged store gives the same records.
  - File: `Anchor/Shared/DataExport.swift`, `Anchor/Shared/AnchorStore.swift`, `Anchor/Anchor/HabitsView.swift`, `Anchor/AnchorTests/DataExportTests.swift`
  <!-- id: 9a1ccf2e-a491-45f6-ba60-fa8e157f0e92 -->
