# SKILL.md — Sidekick development guide

Instructions for AI agents (and humans) working on this codebase. Read this before
making any change.

## Project workflow (MANDATORY)

Every change follows this loop — no direct edits without an issue:

1. **Issue first.** For each new request/bug, create a GitHub issue describing it
   (title + what/why). Reference the issue number in the commit message.
2. **Implement** the change in `Sources/Sidekick/` following the architecture below.
3. **Build:** `./build.sh` — always run it in the background; it exceeds normal
   foreground timeouts. Check for `error:` lines in the build log.
4. **Test locally:**
   - Restart the app: `pkill -f "Sidekick.app/Contents/MacOS/Sidekick"` then
     `open build/Sidekick.app`.
   - **After every rebuild** run the TCC dance (see Pitfalls) or calendar access
     will hang silently.
   - Verify via `~/Library/Logs/Sidekick/sidekick.log` (look for
     `Bootstrap complete`) and `~/Library/Application Support/Sidekick/sidekick.db`
     (`sync_log` table for sync evidence).
   - UI changes: ask the user to open the menu-bar popover / main window and confirm.
5. **Branch + PR.** `main` is protected by a ruleset (PR required, no force-push,
   no branch deletion — even for the owner). Create a topic branch
   (`feature/…`, `fix/…`, `docs/…`), commit with a message referencing the issue,
   e.g. `Fix month grid alignment (#12)`, push the branch and open a PR to `main`.
6. **Merge** the PR once steps 3–4 pass. Head branches are deleted on merge.

## Build & run

```sh
./build.sh              # release build -> build/Sidekick.app (bundled + ad-hoc signed)
open build/Sidekick.app # run
```

- Swift Package: `Package.swift`, single target `Sidekick`, sources in
  `Sources/Sidekick/`, entry point `main.swift` (supports `--selftest`).
- Built against the macOS 26.5 SDK; deployment targets recent macOS only.
- Version lives in two places — bump both on release: `CFBundleShortVersionString`
  in `build.sh` and the footer text in `MenuView.swift`.

## Architecture map

| File | Responsibility |
|---|---|
| `App.swift` | `@main` scenes: MenuBarExtra (.window) + main Window, AppDelegate, notification routing |
| `AppState.swift` | Orchestrator: loops (sync, meetings, LLM health, watcher), menu popover state, walkthroughs, note extraction |
| `Calendars.swift` | EventKit engine: mirror sync, event matching, `[sidekick-sync]` blockers, `meetings()` lists, `MyStatus` |
| `Briefing.swift` | Briefing prompts + notification-capture prompts |
| `LLM.swift` | OpenAI-compatible client for the local model (`http://127.0.0.1:8000`) |
| `Settings.swift` | `AppSettings` + `SettingsStore` (persisted JSON) |
| `Store.swift` | SQLite wrapper: notes, checklist, notifications, sync_log, kv |
| `Watcher.swift` | Notification Center DB poller (Teams / chat PWAs) — needs Full Disk Access |
| `MenuView.swift` | Menu-bar popover: header, Plan/Notes tabs, footer |
| `MainView.swift` | Main window tab container + timeline |
| `SyncView.swift` / `NotesView.swift` / `SettingsView.swift` / `SetupView.swift` | Main-window tabs |
| `TimeFormat.swift` | `DisplayTZ` enum + `DayFmt` (timezone-aware formatting / day math) |
| `Log.swift` | File logger → `~/Library/Logs/Sidekick/sidekick.log` |
| `Selftest.swift` | Headless diagnostics (`--selftest`) |

Key data flow: `AppState` owns loops; `CalendarEngine.meetings(dayStart:dayEnd:settings:)`
is **synchronous** and safe on the main actor; it sorts all-day-first then by start.
The popover reads `menuDayRows` (selected day) refreshed by `loadMenuDayRows()` and
by the 60 s meetings loop while the popover is open.

## Database

`~/Library/Application Support/Sidekick/sidekick.db` (SQLite):

- `notes` — captured/manual notes (AI summary, source, meeting link)
- `checklist` — check items per note
- `notifications` — raw captured notifications (dedupe by uuid)
- `sync_log` — one row per mirror sync (`kind`, `detail`) — **use this to verify sync behaviour**
- `kv` — misc state (blocker markers etc.)

## Pitfalls (learned the hard way — do not rediscover)

1. **TCC reset after every rebuild.** Ad-hoc signing changes the cdhash → macOS
   silently resets the calendar grant → `requestAccess()` hangs on an invisible
   dialog and the app appears dead. Recovery:
   ```sh
   tccutil reset Calendar local.sidekick.app
   # relaunch, click Allow
   ```
   Confirm with `Bootstrap complete` in the log.
2. **`--selftest` never gets calendar access** — TCC ties grants to GUI launches.
3. **Exchange/Outlook quirks (proven in the field):**
   - Declining an invite in Outlook removes the instance from EventKit entirely.
   - Recurring events expose the **series master** `eventIdentifier`, so marker-only
     blocker cleanup keeps declined instances forever. Rule: keep a blocker only if
     its marker source exists **and** a live opposite-side event matches the
     blocker's own time+title.
   - Attendee responses never show "declined".
4. **All-day tolerance:** CalDAV round-trips flip `isAllDay` flags, causing
   create→delete oscillation. `eventsMatch` uses `timesCompatible`: when `isAllDay`
   differs, accept same-calendar-day matches.
5. **MenuBarExtra .window sizing:** the popover window sizes to content and does
   not reliably resize afterwards. `MenuView` therefore uses one **fixed frame**
   (380×520) with inner scroll areas — do not make the root content unbounded, or
   you get a full-screen transparent panel.
6. **Popover background:** the MenuBarExtra window is transparent by default;
   `MenuView` paints `Color(nsColor: .windowBackgroundColor)` — keep it.
7. **Local LLM:** model `unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M` served at
   `http://127.0.0.1:8000` (configurable in Settings). Briefings/note extraction
   degrade gracefully to raw lists when it's offline.
8. **No Xcode** on the dev machine — CLT only. Use `./build.sh`, not xcodebuild.
9. **Keep diagnostic noise in mind:** `diag` log lines are intentionally verbose
   during mirror debugging; strip/quiet them before tagging a release.

## Conventions

- Single Swift module; no external package dependencies.
- User-visible strings live in views; keep prompts in `Briefing.swift`.
- Settings additions go to `AppSettings` with a safe default (existing installs
  decode missing keys).
- Timezone-aware UI code must go through `DayFmt`/`DisplayTZ`, never raw
  `DateFormatter` with system zone.
- Verify mirror behaviour with `sync_log`, not just the UI:
  ```sh
  sqlite3 ~/Library/Application\ Support/Sidekick/sidekick.db \
    "SELECT datetime(ts,'unixepoch','localtime'), detail FROM sync_log ORDER BY id DESC LIMIT 5;"
  ```

## Version history

- **0.3.0-alpha** — user-managed timezones (default system only), model dropdown
  from `/v1/models` + editable base URL, notes delete + hidden done items +
  completed notes hidden (with reveal toggle), local-data auto-cleanup (default
  30-day retention), sidekick-pair app & menu-bar icons, OG meta + favicon for
  link previews, Settings restyled to match the mock, Dock icon (no LSUIElement),
  schedule time pickers, watched-apps dropdown from installed apps, design polish
  (app icon in popover header & About, author/GitHub/MIT footer credits).
- **0.2.0-alpha** — popover redesign (fixed-size panel, Plan/Notes tabs, timezone
  switcher, next-events plan), display-timezone support, briefing ordering fix.
- **0.1.0** — first release: mirror sync, walkthroughs, notification capture.