# Routine — project-specific operations

This file documents the project-specific commands, conventions, and quirks for **Anchor_Habits**. It supplements `routine-base.md` (which has the universal discipline) with project-specific details Claude runs need to know.

If `routine-base.md` is "how Claude runs work in general," this file is "how Claude runs work for *this* repo specifically."

---

## Project identity

**Name:** Anchor_Habits

**Description:** (fill in a one-line description)

**Stack:** Swift, SwiftUI, WidgetKit and SwiftData, built with Xcode on macOS

---

## Working directories

- **Source code:** `Anchor/`
- **Tests:** `Anchor/AnchorTests/`
- **Build output:** `n/a` (typically `dist/` or `build/`)

When the user references a file by bare name (e.g. `AnchorStore.swift`), it lives under `Anchor/`, in the folder for its target; `CLAUDE.md` lists the folders. When they reference a test file (e.g. `AnchorStoreTests.swift`), it lives in `Anchor/AnchorTests/`.

---

## Commands the routine runs

**Install dependencies (if needed before tests/build):**
```
none
```

**Run tests:**
```
./scripts/xcode-test.sh
```
Builds both schemes and runs the `Anchor` test plan on an iPhone simulator it picks at run time. Needs macOS with Xcode. Exits non-zero on any failure.

**Build:**
```
xcodebuild build -project Anchor/Anchor.xcodeproj -scheme Anchor -destination "generic/platform=iOS Simulator" CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM= && xcodebuild build -project Anchor/Anchor.xcodeproj -scheme AnchorWidgetExtension -destination "generic/platform=iOS Simulator" CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM=
```
This is the build `scripts/xcode-test.sh` wraps, with a generic simulator destination in place of the simulator the script picks. The test command already runs it, so a run does not need both.

**Deploy target:** none (backlog/storage repo)

The `deploy.yml` workflow handles deployment automatically on merges to `main`. Claude runs do not need to invoke deploy directly.

**Preview (visual verification):** the command that serves this project locally for `routine-base.md`'s `<visual_verification>` step, and the URL it answers on. `none` means this project has nothing to render and the step is skipped.
```
none
```
Preview URL: `none`

---

## Project-specific conventions

`CLAUDE.md` at the repository root is authoritative for this project's conventions. Read it before changing code. In particular:

- **iOS 17 floor.** The app and the widget both target iOS 17.0. See "Platform limits" in `CLAUDE.md`.
- **App Group.** The app and the widget are separate processes and share data only through the App Group `group.com.rsterenchak.anchor`. See "Platform limits" in `CLAUDE.md`.
- **Shared folder.** Code both targets need lives in `Anchor/Shared/`, with isolation marked explicitly. See "Project layout" in `CLAUDE.md`.

---

## Known fragile areas

> Document any code paths that have caused regressions before, or that require specific care. Examples:
>
> - "/main.js evaluates module-level code twice due to webpack entry-bundle structure. Use one-shot guards for listener registration."
> - "Index-based deletion is unreliable due to array-index drift; use title-based or id-based deletion."
> - "INSERT must complete before UPDATE for entity X — async ordering matters."
>
> If no known fragile areas, write "No known fragile areas. This section grows as the project ships entries and learns from regressions."

---

## Manifest generator

This project publishes `src-manifest.json` to its deployed site so the in-app Claude assistant's file picker can discover its source files. The generator runs as part of `deploy.yml`.

**Variant:** (none — repo-only) (either `gen-src-manifest.js` for CommonJS projects or `gen-src-manifest.cjs` for ESM projects with `"type": "module"` in package.json)

The manifest publishes bare filenames; the worker's `resolveAttachPath` prepends the configured `srcPrefix` to construct full repo-relative paths at fetch time.

---

## Notes for the in-app Claude assistant (Sonnet)

When Sonnet is conversationally reasoning about this repo, the key things to keep in mind:

> Document the architectural shape Sonnet should know. Examples:
>
> - "Anchor_Habits is a single-page app; routing is hash-based via {{ROUTER_FILE}}."
> - "The main state container is {{STATE_FILE}} — global state mutations flow through there."
> - "UI components live in /components/; pages in /pages/."
>
> The goal is that Sonnet, when asked about this project, has enough architectural context to engage substantively without needing to read every file.

---

## Notes for Opus (Claude Code in CI)

When Opus is implementing an entry, the key things to know:

> Document the implementation-level shape Opus needs. Examples:
>
> - "Run `none` before opening the PR — CI will catch failures but the agent should not rely on CI to find them."
> - "Don't modify the build pipeline ({{BUILD_FILE}}) without an explicit entry asking for it."
> - "When the entry says 'add a test in X.test.js,' the test must actually fail against a broken implementation."
>
> The goal is that Opus, when shipping a PR, has enough context to ship correctly the first time.

---

## Deployment quirks (if any)

> Document anything weird about how this project deploys. Examples:
>
> - "First-time deploys to GitHub Pages require manually enabling Pages in repo settings."
> - "Cloudflare Pages requires a `wrangler.toml` at the repo root."
> - "Vercel deploy preview URLs are non-deterministic; reference the production URL only."
>
> If deployment is fully automated and unsurprising, write "No deployment quirks. `deploy.yml` handles everything."
