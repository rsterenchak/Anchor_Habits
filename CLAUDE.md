# Anchor

Personal habit tracker for iPhone: a SwiftUI app plus a WidgetKit home-screen widget. What it is and why is in `project.md`. Approved designs are in `docs/mockups/`.

## Building and verifying

- This project builds only in Xcode on a Mac. Automated runs and cloud sessions on Linux cannot compile it, run it, or run its tests.
- A macOS CI runner with Xcode counts as building in Xcode. `scripts/xcode-test.sh` builds the `Anchor` and `AnchorWidgetExtension` schemes and runs the `Anchor` test plan with `xcodebuild` on an iPhone simulator. It skips the `AnchorUITests` target while no file in `Anchor/AnchorUITests/` declares a test (`func test` or `@Test`); the first UI test added there turns it back on. `.github/workflows/test.yml` runs it on every push to `main` and every pull request that changes more than documentation or the Claude pipeline's own files (`.claude/`, `.github/scripts/` and `.github/workflows/claude-*.yml`), once a day on `main`, and by hand. It skips the pull request of a Claude run's own `claude/` branch, because the run already ran the script there. The run on `main` after a merge is the independent check; it gates nothing.
- The script signs ad hoc and needs no certificate. Do not turn signing off with `CODE_SIGNING_ALLOWED=NO`: that drops the App Group entitlement, and the app then crashes at launch.
- Never describe a change as built, run, tested or verified unless that actually happened in Xcode. A PR written without a build must say "Not built" in its description.
- An agent on the Mac that can build through Xcode merges its own PR once both schemes build and every test passes, and the PR description says so. It then switches to `main` and pulls.
- A Claude run (`.github/workflows/claude-run.yml`) merges its PR only after `scripts/xcode-test.sh` passes on the branch.
- Leave the PR open instead if the task says "hold for review", if anything failed, or if you could not build. A PR that was not built is never merged by the agent that wrote it.

## Platform limits

- The app and the widget both target iOS 17.0. Do not use an API newer than iOS 17 without an availability check. A template Control Center widget (iOS 18 only) already broke the build once.
- The widget is a separate process from the app. Anything both need to read or write goes through the shared App Group `group.com.rsterenchak.anchor`.
- The widget only re-reads the store when its timeline reloads. After the app writes anything the widget shows, call `WidgetCenter.shared.reloadAllTimelines()`. The widget opens a new `ModelContainer` for each read so it never answers from objects cached in an earlier read.
- The widget's buttons are App Intents in `Anchor/AnchorWidget/WidgetIntents.swift`. They belong to the widget target only, so they run in the widget's process and never launch the app. Do not move them to `Shared/` or the app target. Each intent calls `WidgetCenter.shared.reloadAllTimelines()` after it writes, because the system reloads only the widget that was tapped.
- The widget's Lock Screen faces (the accessory families) are drawn in one color by the system: use the primary and secondary styles and `AccessoryWidgetBackground` there, never `Palette`. What they say comes from `LockFace` in `Anchor/Shared/LockFace.swift`, not from the views.
- The app does not see the widget's writes through a container it already has open. `ContentView` opens a new `ModelContainer` each time the app returns to the foreground.

## Reminders

- Reminders are local notifications. `ReminderPlan` decides which ones are due and schedules nothing; `ReminderScheduler` makes the pending notifications match the plan for the next 7 days.
- Anything that writes a habit, a completion, a day override or the work days refreshes the reminders afterwards, the same places that call `WidgetCenter.shared.reloadAllTimelines()`. Without the refresh a habit that is done keeps its follow-ups.
- iOS keeps only 64 pending local notifications per app. The plan stops at 60; do not raise it.
- The widget's process can read and change the app's pending notifications. Robert checked this on the simulator on 2026-12-09: a check-off on the widget with the app stopped cancelled that habit's reminder. It has not been checked on a real iPhone.
- Each widget intent awaits `ReminderScheduler.refreshAndWait(store:askPermission:)` with `askPermission: false` after it writes, before it returns. The widget never shows the permission prompt; only the app asks.
- The follow-up, last call, snooze and free-day last check are marked Time Sensitive so they break through a Focus; the nudge, second chance, free-day nudge and pause ending are not. `PlannedReminder.Kind.isTimeSensitive` decides it. It depends on the app's Time Sensitive Notifications capability: without it iOS delivers them at the normal level. It has not been seen on a phone.
- A notification's Done and Snooze buttons run in the app, launched in the background. Their handler awaits the refresh before it returns, because the system suspends the app once it does.

## Stored data

- Robert's real habits and history have been on his iPhone since 2026-12-11, in the SwiftData store in the App Group. The Habits screen's "Export data" row writes every record to a JSON file (`Anchor/Shared/DataExport.swift`) when Robert taps it. Once a folder is picked in its "Backup folder" row, the app writes the same file there once a day when it becomes active or handles a reminder's button, and keeps the newest seven (`Anchor/Anchor/BackupFolder.swift`); nothing is backed up until a folder is picked. Robert picked an iCloud Drive folder on his iPhone on 2026-12-16 and the first backup was written with the app open; a backup written from a reminder's button, with the app in the background, has not been confirmed. The stored data must survive every build.
- A restore (`Anchor/Shared/DataRestore.swift`) reads an export file back and only adds: it inserts the records whose id the store does not hold, soft-deleted ones counting as held, and never changes or removes a record already in the store. Keep it add-only. The Habits screen's "Restore from backup" row (`Anchor/Anchor/RestoreRow.swift`) picks a file, shows what a restore would add, and writes nothing until Robert taps Restore; it then reloads the widget and refreshes the reminders.
- A download, unlike a restore, changes records already in the store and soft-deletes duplicates; see "Sync".
- The schema is `AnchorPersistence.schema` in `Anchor/Shared/AnchorStore.swift`. It is built from version 1.0.0, `AnchorSchemaV1` in `Anchor/Shared/AnchorSchema.swift`, whose models are the live types. `AnchorMigrationPlan`, in the same file, lists that one version and has no stages, so additions still rely on SwiftData's automatic migration and need no new version. A change that is not an addition needs a version 2 with a migration stage, and version 1 then needs frozen copies of the models as they were at 1.0.0. Such a task is still held for review.
- A task may add to a `@Model` type: a new optional property, a new property with a default value in its declaration, or a new model type added to the schema. Adding a case to an enum that is stored by raw value is also safe.
- A task must not rename or remove a stored property, change its type, make an optional property required, rename a model, or change a raw value that is already stored (`scheduleKindRaw`, `reminderLevelRaw`, `slotRaw`, `dayTypeRaw`). If a task seems to need one of these, leave the PR open with "hold for review" and say why: it needs a versioned schema and a migration Robert has approved.
- The same holds for the App Group's UserDefaults keys (the work days, the day-start time, the owner id, the yesterday card's hidden day, the last export date, the backup folder's bookmark, name, last backup date and last error, and `widgetUploadSince`, the time from which the widget's changes are still to be sent): do not rename a key or change what is stored under it.
- Never delete or recreate the store to recover from an error, in the app or in the widget. A store that fails to open stays on disk for a later build to read.

## Sync

- Sign-in with a code Supabase emails exists: `Anchor/Shared/AuthClient.swift` makes the calls and `Anchor/Anchor/AccountSheet.swift` holds the Habits screen's "Account" row and its sheet. `Anchor/Shared/SyncRows.swift` holds the rows the sync sends and reads back, one type per server table, built from a `DataExport`; `Anchor/Anchor/SyncDownload.swift` reads them and plans a download, `Anchor/Anchor/SyncApply.swift` applies it, and `Anchor/Anchor/SyncUpload.swift` runs the sync and sends the rows.
- A sync is a download and then an upload, in one run of `SyncUploader`, so a phone that has just signed in takes what the account holds before it sends anything. It has not yet been tried against the real Supabase project or with two phones.
- `AnchorStore.applyDownload` in `SyncApply.swift` is the only sync code that writes to the store. It exports, plans and saves in one go on the main actor, with nothing awaited in between, and rolls back if anything throws. The newest `updatedAt` wins for a whole record, which keeps its own `ownerID` and `createdAt`. A new record gets the row's `localOwnerID` as its `ownerID`. Nothing is hard-deleted, no record the plan does not name is touched, and an id the store holds is never inserted again, because SwiftData would overwrite that record.
- Each table is read newest first, ordered by `synced_at` and then `id`, both descending (`owner_id` for `settings`, which has no `id`), so a row uploaded again while the pages are read never pushes another past the reader. The tables are read in the order `completions`, `habits`, `anchors`, `day_overrides`, `pauses`, `settings`, children first, so a parent is on the server before its table is read. Pages are 500 rows; a shorter page is the last, so the project's "Max rows" API setting must stay at 500 or more.
- The ledger keeps a cursor per table, the newest `synced_at` read, as the server's own text. A sync asks for rows from one minute before it, because the server stamps `synced_at` with the time an upload began, not the time it was saved. A cursor moves only after the rows read were applied and saved. "Sync now" ignores the cursors and reads every row.
- Rows a download read are recorded in the ledger as sent, so they are not sent back; a record the download retired is not, so its soft delete goes up.
- A failed download does not stop the upload, but the sync ends as failed. The upload then sends no `settings` row unless the ledger holds last-sent settings, so a phone that has not read the account never puts its own work days and day start over the account's.
- The sync reads the work days and the day start through `AnchorStore.syncExport`, from UserDefaults, not from the store's `dayClock`: a store opened before a download changed the day start would send the old one back.
- After a download that changed anything, `SyncUploader` reloads the widget, has `ContentView` open the store again without starting another sync, and refreshes the reminders, before it uploads.
- The server writes times with zero to six fraction digits and a `+00:00` offset. Read them with `SyncDownload.date(from:)`, not `ISO8601DateFormatter`.
- `SyncDownload.plan` adds a row whose id the store lacks, soft-deleted ones counting as held; changes a record whose row has a later `updatedAt`, compared with `SyncLedger.milliseconds`; and skips a check-off with no known habit. Over the result it retires duplicates: the earliest `completedAt` stays per habit and day, the latest `updatedAt` per overridden day and among overlapping pauses, and a tie goes to the lower id, so two phones choose the same record. It takes the server's settings, when they differ from the phone's, if this phone never sent any or has not changed its own since it last did.
- What is sent comes from a ledger, a file in the app's Application Support folder that holds, for one user id, each uploaded record's id and the `updatedAt` it was sent with. A record is sent when the ledger lacks it or holds another `updatedAt`, so a change that does not stamp `updatedAt` is never uploaded. Do not replace it with a last-synced time: a restore adds records with old `updatedAt` values. A missing or unreadable ledger only means everything is sent again. `AuthClient.signOut()` deletes it and clears the sync status.
- `SyncUploader.shared.sync(from:)` is called everywhere `BackupFolder.backUpIfDue` is, after it (`ContentView`'s `.task` and `reloadFromDisk`, and each `ReminderResponder` case, where it gets at most 10 seconds), and after a sign-in; "Sync now" calls `syncNow(from:)`. The app also syncs 3 seconds after a change made on its screens and when it goes to the background, both through `AutoSync` (`Anchor/Anchor/AutoSync.swift`). Every place on the app's screens that reloads the widget after the user's write also calls `AutoSync.shared.changed()`; code that applies or shows a download, or reopens the store, never calls it. The widget sends the records its taps changed (`WidgetUpload`) and takes nothing: it shows the other phone's changes only after the app's next sync. Make no second uploader in the app, since only one sync may run at a time.
- The project URL and the publishable key are in `Anchor/Shared/SupabaseConfig.swift`. The publishable key is meant to ship inside the app; no other key goes in the repo.
- The session is one Keychain item in the App Group's access group, which the app and the widget both read. Each process has one `AuthClient`, which reads the item again before each use, because a refresh token works once and the other process may have renewed it or signed out. The widget's client never ends a session (`endsSessions: false`). In the app, get a token from `AuthClient.shared.accessToken()` (`Anchor/Anchor/AuthClient+App.swift`), which refreshes it when needed, and make no second client there.
- `KeychainSessionStore` moves the item that earlier builds kept in the app's own access group, the first time the app loads it. The widget cannot see that item, so it sends nothing until the app has been opened once. Do not remove the move while a phone may still hold the old item.
- `WidgetUpload` (`Anchor/Shared/WidgetUpload.swift`) is each widget intent's last step. It sends the records changed since just before the tap, or since `widgetUploadSince` when an earlier tap could not send, and stops after 5 seconds. It never touches the ledger or the sync status, so the app's next sync sends those rows again, which changes nothing on the server. It has not been tried on a phone.
- Never print or log a token, a code or the key, and put none in an error message.
- The server's tables are created by SQL that Robert runs by hand in Supabase. A run never runs SQL and holds no server credentials.
- The overlapping-pause rule in `SyncDownload.plan` looks only at pauses whose last day is today or later, the ones the store keeps one of. One phone can start a pause on the last day of a pause that has ended, so that pair is no duplicate, and retiring the ended one would turn its other days into missed ones.
- The keys in `SyncRows.swift` must match the server's columns exactly. A task that adds, renames or removes a row key leaves its PR open with "hold for review" and gives in it the SQL Robert must run before the build that sends the key.
- Every row of one type encodes the same keys, a nil value as JSON null, because the server refuses a batch whose objects differ in their keys. The synthesized `Encodable` drops nil optionals, so a row with one writes `encode(to:)` by hand.
- The sign-in client, the config and the rows are in `Anchor/Shared/`, with `WidgetUpload`. The uploader, the download, the apply and the ledger stay in the app target.
- No package is added for Supabase, because the project file is not hand-edited. Requests use `URLSession`.

## TestFlight

- `.github/workflows/testflight.yml` uploads a build to TestFlight after the Test workflow passes on a push to `main`, on the first of each month, and by hand. A TestFlight build stops opening 90 days after upload, which is what the monthly run is for.
- `scripts/testflight-upload.sh` does the work in three steps: it archives unsigned, signs the widget and the app ad hoc with their entitlements, then exports with the App Store Connect API key, which signs with Apple's cloud-managed distribution certificate. The key is the repo secrets `ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_KEY_P8`.
- Do not give the archive step the API key or `-allowProvisioningUpdates`. Automatic signing at archive time makes Xcode create a new development certificate on every run, until the account's limit is reached.
- A new target that has an entitlements file must be added to the script's signing step and to its check, or it ships without its entitlements. The script stops before uploading if the app or the widget lacks a distribution signature, the App Group, or any entitlement its entitlements file lists, so a new entitlement in one of those files is checked without changing the script.
- The build number is the workflow's run number, passed as `CURRENT_PROJECT_VERSION`. Do not set a build number anywhere else. Re-running a run keeps its number, and Apple refuses a build number it has already seen, so a re-run uploads as the run number plus its attempt (run 10 re-run is build 10.2).
- The first upload succeeded on 2026-12-16 (build 1). The same day Robert installed build 3 from TestFlight over the build Xcode had put on his iPhone: TestFlight offered to replace the app in place, and his habits and history were all still there afterwards. His phone now takes its builds from TestFlight.

## Project layout

- `Anchor/Anchor.xcodeproj` is the Xcode project. Do not hand-edit `project.xcproj`; change targets and build settings in Xcode.
- The project lists source folders with their target, so a file added to one of these folders belongs to that target without touching the project file:
  - `Anchor/Anchor/` is the app target, `Anchor`
  - `Anchor/AnchorWidget/` is the widget target, `AnchorWidgetExtension`
  - `Anchor/AnchorTests/` is the unit tests (Swift Testing)
  - `Anchor/AnchorUITests/` is the UI tests
  - `Anchor/Shared/` belongs to both `Anchor` and `AnchorWidgetExtension`
- A file in `Anchor/Anchor/` is not visible to the widget, and the reverse. Code both targets need goes in `Anchor/Shared/`: the SwiftData models and `AnchorStore` live there. Tests reach it through `@testable import Anchor`; do not add `Shared/` to `AnchorTests`, or every type is defined twice.
- `Shared/` compiles under two default isolations: the app target defaults to `MainActor`, the widget to `nonisolated`. Mark isolation explicitly on shared types (`nonisolated` on models, enums and protocols; `@MainActor` on `AnchorStore`) so they mean the same thing in both targets.
- The habit-anchor model is `HabitAnchor`, not `Anchor`, because `Anchor` is the app's module name and a SwiftUI type.

## Mockups

- `docs/mockups/` holds one standalone HTML file per approved surface, referenced by path from `project.md`.
- A run never deletes a mockup, even after its surface ships. Only Robert deletes one, after confirming the surface on screen.
