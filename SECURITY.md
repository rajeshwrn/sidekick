# Security Policy

Sidekick is a local-only macOS app: calendars stay in EventKit, notes in a
local SQLite database, and the only network calls go to your own LLM server.
There is no telemetry, no accounts, and no cloud component.

## Supported versions

| Version | Supported |
|---|---|
| 0.3.x (alpha) | ✅ |
| < 0.3.0 | ❌ |

## Reporting a vulnerability

Please **do not** open a public issue for security vulnerabilities.

Use GitHub's private vulnerability reporting instead: open the
[Security tab](https://github.com/rajeshwrn/sidekick/security/advisories/new)
and click **Report a vulnerability**. I aim to acknowledge reports within a
few days and to ship fixes for confirmed issues in the next alpha.

Things especially worth reporting:

- Any code path that sends calendar, note, or notification content off the Mac
- Permission handling bugs that could expose other apps' data
- Injection or path-traversal issues in the local database or file handling
