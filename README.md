# Sidekick

A lightweight, fully local macOS menu-bar assistant for your calendars.

Sidekick mirrors availability between **Google (Gmail) and Outlook (Microsoft 365)**
calendars, runs scheduled meeting walkthroughs powered by a local LLM, and captures
chat/meeting notifications into local notes and checklists. Nothing leaves your Mac.

- Native Swift/SwiftUI menu-bar app (~50–80 MB RAM)
- Two-way calendar mirror: meetings you accept on one side appear as
  `[sidekick-sync]` blockers on the other, and stale blockers are cleaned up automatically
- Morning (10:00) and evening (18:00) briefings summarising today / tomorrow
- Menu-bar popover: day plan (next events with Join / copy actions), captured notes
  with checklists, timezone switcher (system / UTC / India / Germany / Portugal)
- Notification capture from Teams and browser chat PWAs into SQLite notes

## Requirements

- **macOS 26 or newer** (built against the macOS 26.5 SDK)
- **Xcode Command Line Tools** with a Swift 6 toolchain (to build from source)
- Calendars already signed in on the Mac:
  - Google account via System Settings → Internet Accounts (or Calendar app)
  - Microsoft 365 / Exchange account likewise
- Optional: a local OpenAI-compatible LLM server (e.g. `llama-server`, LM Studio)
  on `http://127.0.0.1:8000` for briefings and note summarisation
- Optional: **Full Disk Access** for Sidekick if you want chat-notification capture

## Install

### From source

```sh
git clone <this repo>
cd Sidekick
./build.sh
```

`build.sh` compiles in release mode and bundles + ad-hoc signs `build/Sidekick.app`.

Run it:

```sh
open build/Sidekick.app
```

Or drag `build/Sidekick.app` into `/Applications` if you prefer.

> **Note:** every rebuild produces a new ad-hoc code signature, which makes macOS
> reset the calendar permission. If the app hangs on launch after a rebuild with no
> calendar data, run:
>
> ```sh
> tccutil reset Calendar local.sidekick.app
> ```
>
> then relaunch and click **Allow** on the calendar access prompt.

### First-run setup

1. Launch Sidekick. It opens the main window and asks for Calendar access — click **Allow**.
2. In **Setup**, map which local calendars are your Google side and your Outlook side.
3. Optionally point it at your local LLM in **Settings** (default `http://127.0.0.1:8000`).
4. Optionally grant **Full Disk Access** (System Settings → Privacy & Security → Full
   Disk Access → `+` → pick `Sidekick.app`) to enable Teams/chat notification capture.

## Use

### Menu-bar popover

Click the Sidekick icon in the menu bar:

- **Plan** tab — today's remaining meetings (or any day via ‹ ›, plus a **Today**
  button). Each row shows time, title, your response status, source badges (G/O),
  a **Join** button when there's a meeting link, and a ⋯ menu (copy title / link / times).
- **Notes** tab — notes captured from chat notifications, with AI summaries and
  tickable checklists. Right-click a note to delete. Use the **Add a note…** field to
  jot something down manually (the local model summarises it).
- **Globe button** — switch all displayed times between System / UTC / India / Germany / Portugal.
- **Footer ⋯ menu** — sync calendars now, run morning/evening briefings, open the main window.

### Main window

- **Timeline** — full day view with all meetings from both calendars.
- **Sync** — mirror status, calendar mapping, and the sync log.
- **Notes** — full notes & checklists manager.
- **Settings** — email(s), walkthrough times, LLM URL, capture app list, timezone.

### Automatic behaviour

- **Mirror sync** runs periodically: meetings you're on for on one calendar get a
  `[sidekick-sync]` blocker on the other calendar so availability matches.
  Declines and cancellations are detected and stale blockers are removed.
- **Walkthroughs** run at 10:00 (summarises today) and 18:00 (summarises tomorrow)
  and post a notification; clicking it opens the matching day.
- **Notification capture** polls the Notification Center database for Teams
  (`com.microsoft.teams2`) and browser chat PWAs (Edge by default), classifies each
  message with the local LLM, and stores useful ones as notes with checklists.

## Privacy

Everything is local: calendars via EventKit, notes in
`~/Library/Application Support/Sidekick/sidekick.db`, logs in
`~/Library/Logs/Sidekick/sidekick.log`, and (optionally) a local LLM on your machine.
No analytics, no network calls except to your own LLM server.

## Troubleshooting

| Symptom | Fix |
|---|---|
| App hangs on launch, no calendars | `tccutil reset Calendar local.sidekick.app`, relaunch, click Allow |
| "Capture paused" / notes never appear | Grant Full Disk Access, restart the app |
| Briefings say model offline | Start your LLM server on `127.0.0.1:8000` or fix the URL in Settings |
| Blockers not appearing | Check the calendar mapping in Setup/Sync — both sides must be assigned |

## Development

See [SKILL.md](SKILL.md) for the architecture map, build/test loop, known EventKit
quirks, and the contribution workflow (issue → change → build → test → commit → push).

## Version

0.2.0