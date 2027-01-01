# Anchor

"Anchor" is the working name. The App Store name is undecided.

## Overview

Anchor is a personal habit tracker for iPhone, built for one person. Every tracker Robert used before failed the same way: he stopped opening it, it faded from focus, and other things took priority. Some habits survived anyway and some died with the app.

The habit that lasted longest, external rotations before showering, was tied to something that already happens every day and had a payoff he could feel. The habits he wants to stick (vitamins, fiber, a daily LeetCode or debugging drill) have neither. Working out is tracked too, but doing it and logging it are not a problem.

Two ideas follow from that. First, the app is not the main surface: the home-screen widget and the notifications are where habits get checked off, and the app is where habits are set up and progress is reviewed. Second, a habit attaches to an **anchor**, a moment that already happens ("before shower", "with coffee", "before work"), instead of only a clock time.

A day is either a **routine day** or a **free day**. On a routine day the anchors exist and habits come in order. On a free day (weekend, PTO, a day that does not revolve around work and sleep) there is no "before work", so the widget and the reminders behave differently.

This brief covers the first phase only: the iOS app, its widget and its notifications, with data stored on the device. Supabase sync and a web app follow in later phases and are listed under Out of scope so they are not proposed now.

## Goals

- A habit can be checked off without opening the app, from the home-screen widget and from a notification, and a wrong check-off can be undone from the widget, stepping back through as many of today's check-offs as needed.
- The widget and the reminders keep working when the app itself has not been opened for two weeks.
- Each habit's schedule matches how it really happens: every day, certain weekdays, or a number of times per week, with a per-habit choice to skip free days.
- Reminders follow anchors. A habit can have a second-chance slot that re-prompts if it is still open, or a time window that stays open until it closes, and each habit has its own reminder level: log only, gentle, or persistent.
- The day type changes the experience. A routine day shows one habit at a time in the routine order, set by dragging habits into place, with anchor-based reminders. Until the order is first set, habits come in anchor order. A free day shows every habit at once in any order, with one midday nudge and one last check at 5:00 PM. The default comes from the weekday and one tap overrides it for today.
- A missed day costs something but not everything: a streak that earned freezes can protect, next to a 30-day percentage that never drops to zero. A times-per-week habit counts its streak in weeks.
- A habit can be paused for a stretch of days (illness, injury, travel) without breaking its streak, and it comes back on its own on a day chosen when the pause starts.
- Opening the app shows progress first: streak and 30-day percentage per habit, a calendar heatmap, the weekly trend, the day-of-week pattern, how often the primary slot was hit versus the second chance, and a daily score.

## Surfaces

- **Home-screen widget**, medium and small, with a routine-day face ("next up") and a free-day face (checklist). The routine-day face has a skip button beside the check that moves on to the next habit for the rest of the day. Its buttons are locked by default: the main button shows a padlock and the first tap on any button only unlocks them for one minute. A "Widget lock" switch on the Habits screen turns the lock off. As in `docs/mockups/widget.html`.
- **Notifications.** A reminder can be marked done or snoozed from the notification itself. No mockup; uses the system notification layout.
- **Stats screen.** The tab the app opens on: today's check-off strip, this week's daily scores, 30-day percentage and streak per habit. As in `docs/mockups/stats-screen.html`. The mockup does not yet draw the day-of-week pattern, the slot hit rate or the daily score history.
- **Today screen.** Every habit due today in one list, in the routine order, each row with its anchor. As in `docs/mockups/today-screen.html`.
- **Habits screen.** One card per habit with its schedule, streak and a four-week heatmap. As in `docs/mockups/habits-screen.html`. Rows below the cards set the work days and the day start, export the data, pick a backup folder, restore from a backup file, which shows what it would add and asks before writing anything, and open the account sheet.
- **Account.** Opened from the "Account" row on the Habits screen. A sheet signs in with a code sent by email, and signs out. Signed in, it says when the phone last synced, or why the last sync failed, and "Sync now" syncs at once, then says how many habits and check-offs are on the account and what the download changed on this phone. Signing out changes no habit. As in `docs/mockups/account-sheet.html`.
- **Habit editor.** One scrolling form: name, how often, skip on free days, anchor picked from a reusable list, second chance, reminder level. As in `docs/mockups/habit-editor.html`. The mockup draws only the "Every day" state; "Certain days" and "Times a week" are described in its header comment.
- **Day-type settings.** Where the work days that make a weekday a routine day are set. No mockup exists yet.
- **Yesterday card.** The only past-day correction: a closed row at the top of the Today screen that opens to list what yesterday left open, with an "I did it" button for each. Only yesterday can be corrected, in the app and not the widget. As in `docs/mockups/yesterday-card.html`.
- **Pause.** Started from the day menu that opens from the pill on the Today screen. A sheet chooses which habits, starting today or yesterday, for how long, and optionally why. As in `docs/mockups/pause-sheet.html`.
- **Pause banner.** While a pause is live, a banner at the top of the Today screen names what is paused and when it returns, with buttons to add a day or end it. As in `docs/mockups/pause-banner.html`.
- **Lock Screen widget.** The same widget in the three Lock Screen sizes. The wide one shows the next open habit with a check button that marks it done without opening the app; the circle shows how many are done; the line above the clock names the count and the next habit. As in `docs/mockups/widget-lock-screen.html`.
- **Widget, paused face.** When nothing is due today because of a pause, the widget shows the day the habits come back and a button to end the pause. As in `docs/mockups/widget-paused.html`.

## Look and feel

- Dark graphite with a single green accent. Background `#0f1215`, cards `#15181c`, rows and chips `#1f2429`, text `#f2f4f5`, secondary text `#a3abb3`, accent `#4ade80`.
- Green means done or selected. Nothing else uses colour to carry meaning; there are no per-habit colours.
- System font (SF). Numbers that matter (streak, count done) are large and bold; labels are small uppercase.
- Calm and utilitarian, at the density the mockups show.
- An anchor glyph sits beside the app name on the home (Stats) heading only. The tab bar has a small icon above each label.
- A light theme has not been decided.

## Constraints

- Native iOS app in Swift and SwiftUI with a WidgetKit widget extension, built in Xcode. The home-screen widget requirement rules out a PWA.
- The widget must be interactive (check off, undo, switch day type without launching the app), which requires iOS 17 or later.
- A check-off must register and update the widget with no network connection. On-device storage is the source of truth in this phase.
- The data model must be ready to sync later without restructuring: every record has a stable unique ID, an owner user ID, and created and updated timestamps.
- Each check-off is stored as its own record with a timestamp and the slot it landed in (primary, second chance, window, or free day). Streaks, percentages and every other stat are derived from those records, not kept as stored counters.
- Every habit is done or not done. There are no quantities.
- The widget's undo history covers today only and resets when the day starts: midnight, or the time set in "Day starts at".
- A skip on the widget is not a check-off: the habit still counts as missed, so its streak breaks or a banked freeze covers it. It lasts for the day it was made on, stops that habit's reminders for that day, and the widget's undo takes it back. A skipped habit can still be checked off, and a check-off always wins over the skip. A free day ignores skips. A skip syncs like the other records.
- The widget's lock guards against stray taps and is not a security lock: anyone holding the unlocked phone can unlock the widget with one tap. While locked, a tap on any button of the Home Screen widget writes nothing and unlocks the buttons for one minute, which taps inside it do not make longer. The minute is held by the tap and not by a redraw: iOS may redraw the widget late, and a tap on a face that still looks unlocked after its minute only unlocks again. The Lock Screen's check button is not locked, because iOS already holds it until the phone is unlocked. The lock is a setting of each phone, not sent to the account and not in the export file.
- The small widget has no undo or day-type switch; it follows the day type set by the medium widget or the app.
- Every pause has a last day; there is no open-ended pause. A paused day neither adds to a streak nor breaks it, is left out of the 30-day percentage, and neither earns nor spends a freeze. A pause can start today or yesterday, never earlier. The reason for a pause is shown in the app only, never in a notification.
- Skip on free days is off by default. When on, a free day neither counts against that habit's streak nor shows the habit.
- The numbers in the mockups (streaks, percentages, reminder times, freeze counts) are sample values, not requirements. Freezes come from one pool shared by every every-day and certain-days habit, holding at most 3. The pool gains a freeze each time one of those habits' streaks reaches a multiple of 7. When a day ends with such a habit due and not done, a banked freeze is spent on it if its streak is above 0, the longest streak first and, in a tie, the habit made first; the frozen day keeps the streak unbroken without adding to it, and still counts as missed in the 30-day percentage. With the pool empty the streak breaks. Times-per-week habits neither earn nor use freezes. Freezes are derived by replaying the completion records, never stored. The rate is expected to be tuned after real use.

## Out of scope

Ruled out:

- **Social features**: friends, sharing, leaderboards. Ruled out by Robert.
- **Apple Health integration**, including marking a workout done from Health data. Ruled out by Robert.
- **Mood or energy tracking.** Ruled out by Robert.
- **A timed "undo" toast on the widget.** Widgets are not reliable at short timed states, which is why undo is a persistent chip instead.

Later phases, not now. These are decided and wanted, but must not be proposed from this brief; they enter the backlog as task rows once the iOS app works:

- **Supabase sync.** The phone stays local-first and syncs in the background. Phase two. Phones signed in to the same account now both send and take changes, the newest change to a record winning, whenever the app is opened or a reminder's button is used. A phone also sends its changes a few seconds after they are made in the app and when the app is left. A tap on the widget is sent from the widget, without opening the app. A phone's widget takes the other phone's changes by itself when iOS reloads it, usually within the hour, and its reminders follow.
- **Web app with full parity**: check-off, stats, and creating and editing habits, schedules and reminders. Phase three. It comes last because the widget is what fixes "stopped opening it", and a web page alone would repeat that failure.

Possibly later, undecided:

- **App Store release**, with other users, onboarding and sign-up. Records carry a user ID now so nothing has to be rebuilt if this happens.
- **Quantity tracking** ("read 20 pages"). Every current habit is done or not done.
- **Notes or journaling** on a check-off.
- **XP, levels and badges.** Streaks, freezes and the 30-day percentage ship first, to see whether they hold attention on their own.
- **Apple Watch app.** It would be a fourth client before the first one exists.
