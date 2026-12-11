# Contributing to Sidekick

Thanks for your interest in improving Sidekick!

## Ground rules

- **Privacy first.** Sidekick is a local-only app. Never commit real
  screenshots, calendars, notes, or anything from `~/Library/Application
  Support/Sidekick/` — docs use mocked data only.
- **Keep it low-footprint.** The app targets ~50–80 MB RAM. Prefer native
  APIs over new dependencies.
- **One change per PR.** Small, focused pull requests are reviewed and merged
  fastest.

## Ways to contribute

- Report bugs and request features via [issues](https://github.com/rajeshwrn/sidekick/issues)
  (use the templates).
- Improve docs, mock screenshots, or translations.
- Pick up an issue and open a pull request. For larger changes, open an issue
  first so we can agree on the approach before you invest time.

## Development setup

Requirements: macOS 26+, Xcode Command Line Tools (Swift 6).

```sh
git clone https://github.com/rajeshwrn/sidekick.git
cd sidekick
./build.sh                 # builds build/Sidekick.app and runs the selftest
open build/Sidekick.app
```

Notes for contributors:

- `build.sh` generates `Info.plist` (version and bundle id live here — this is
  the source of truth for `package.sh`).
- Run `./build.sh` before every PR; it must finish green (build + selftest).
- After a rebuild, macOS may reset calendar permission:
  `tccutil reset Calendar local.sidekick.app`, relaunch, click **Allow**.
- Architecture map, EventKit quirks, and dev workflow details: [SKILL.md](../SKILL.md).

## Pull request workflow

1. Open an issue describing the change (unless trivial).
2. Branch from `main` (e.g. `feature/…`, `fix/…`, `docs/…`).
3. Keep the change set minimal and consistent with surrounding code style.
4. Open a PR against `main` with `Closes #<issue>` in the body.
5. `main` is protected — PRs are squash-merged by a maintainer.

Docs-only changes follow the same issue → branch → PR flow.

## Code of conduct

Participation in this project is governed by the
[Code of Conduct](CODE_OF_CONDUCT.md).
