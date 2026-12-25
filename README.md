# CaffeinateMenubar

A small, native macOS menubar app that wraps the system `caffeinate` command
with a configurable flag picker, timed sessions, and the option to keep your
Mac awake only while a specific app is running.

Built with Swift + SwiftUI (`MenuBarExtra`). Requires **macOS 13 (Ventura)** or
later. v0.1.0 releases ship **Apple Silicon only**; Intel Macs can build from
source via `swift build`. A universal binary is planned for a follow-up.

[![Latest release](https://img.shields.io/github/v/release/slastrina/caffeinate-menubar?label=download)](https://github.com/slastrina/caffeinate-menubar/releases/latest)
[![Build](https://github.com/slastrina/caffeinate-menubar/actions/workflows/release.yml/badge.svg)](https://github.com/slastrina/caffeinate-menubar/actions/workflows/release.yml)

<p align="center">
  <img src="docs/menubar-dropdown.png" alt="CaffeinateMenubar dropdown showing flag toggles, duration picker, app-tied session controls, and the Keep status active toggle" width="360">
</p>

---

## Install

### Homebrew (recommended)

```bash
brew tap slastrina/tap
brew trust slastrina/tap
brew install --cask caffeinatemenubar
```

### Manual

1. Grab the latest `CaffeinateMenubar.zip` from
   [**Releases**](https://github.com/slastrina/caffeinate-menubar/releases/latest).
2. Unzip it. You'll get `CaffeinateMenubar.app`.
3. Drag it into `/Applications`. (Required if you want "Launch at login" to
   work reliably.)
4. Double-click to launch. The cup-and-saucer icon appears in your menubar.

Releases are signed with a Developer ID certificate and notarized by Apple,
so Gatekeeper opens them with no warnings.

## Features

- **Pick exactly which caffeinate flags to apply** before starting a session:
  - `-i` — prevent idle sleep
  - `-d` — prevent display sleep
  - `-m` — prevent disk idle sleep
  - `-s` — prevent system sleep *(only takes effect on AC power)*
- **Timed sessions:** Indefinite / 30 min / 1 hour / 2 hours / Until a time
  (e.g. 5:30 PM) / Custom (any positive number of minutes, no upper bound).
  Sessions end on time even if the Mac slept partway through
- **Extend a running session** with +15m / +30m / +1h, or from the
  notification shown 5 minutes before it ends
- **Battery cutoff** — ends the session at 10 / 20 / 30 / 50% battery, or when
  you unplug. Set to 20% by default; choose "Never" to turn it off
- **Tie a session to a running app** — pick any user-visible app and the
  session ends automatically when that app quits
- **Visual state indicator:** the menubar icon swaps between
  `cup.and.saucer` (idle) and `cup.and.saucer.fill` (active), with a live
  countdown next to the icon while a timed session runs — tinted red in the
  final 5 minutes
- **Notification when a session ends** on its own, saying why
- **Keep status active** *(opt-in)* — stops Teams, Slack and other
  presence-tracking apps from flipping you to "Away":
  - Only runs **during a caffeinate session**, so it honors the session's
    timer and "while app runs" target
  - Waits until you've had **30 s with no keyboard or mouse input**, then
    moves the cursor along a randomized, curved path every 10–35 s
  - **Any real input hands control straight back** (even mid-movement), and
    the cursor always returns to exactly where you left it
  - Paused while the screen is locked
  - Needs **Accessibility** permission (System Settings → Privacy & Security →
    Accessibility) — the dropdown prompts and links there
- **Launch at login** (via `SMAppService`)
- **Last-used flags + duration are remembered** across launches

## Usage

Click the menubar icon to open the dropdown:

- **Idle state** — flag toggles, duration picker, and an optional
  "Stay awake while app runs" picker. The **Start** button is disabled until
  you pick at least one flag.
- **Keep status active** — tick it in either state; it kicks in with the next
  (or current) session and shows its status underneath (e.g. "starts after
  12s idle", "Keeping you active").
- **Running state** — the dropdown shows the active arguments, a countdown
  (if a duration was set), and a **Stop** button. Quitting the app also stops
  any active session — no orphaned caffeinate processes.

Both a duration *and* an app target can be set at once — whichever condition
fires first ends the session.

## Development

The project is a Swift Package with no third-party runtime dependencies.

```bash
# Build + run (debug)
swift run

# Build a release binary
swift build -c release
# → .build/release/CaffeinateMenubar

# Package as CaffeinateMenubar.app for distribution
./scripts/make-app.sh
# → build/CaffeinateMenubar.app

# Run tests
swift test                # works if full Xcode is installed
./scripts/test.sh         # works with Command Line Tools alone
```

### Project layout

```
Package.swift                       SPM manifest (macOS 13+)
Sources/CaffeinateMenubar/
  CaffeinateMenubarApp.swift        @main App + AppDelegate
  Models/                           CaffeinateFlags, SessionConfig, SessionState,
                                    JigglePath, UserIdleTracker, BatteryCutoff
  Services/                         Controller, RunningApps, LaunchAtLogin,
                                    Notifications, UpdateChecker, ActivitySimulator,
                                    SessionMonitor, PowerService
  Views/                            FlagPicker, DurationPicker, AppPicker,
                                    ActivitySimulatorSection, root
Tests/CaffeinateMenubarTests/       59 swift-testing tests
scripts/
  make-app.sh                       Wraps binary into a .app bundle
  test.sh                           CLT-compatible test wrapper
.github/workflows/release.yml       CI release on v* tag push
SPEC.md                             Specification (read this for design intent)
```

### Tests

The unit tests use Swift's modern `Testing` framework and cover:

- Flag → argv mapping across every combination
- `SessionConfig` validation (empty flags, zero/negative duration, etc.)
- `CaffeinateController` state transitions, including auto-return-to-idle
  when the underlying process exits on its own
- "Keep status active": randomized paths stay on-screen and return home,
  synthetic moves aren't mistaken for the user, any real input yields control,
  and it only runs while a session is active (fake environment — tests never
  move the real cursor)
- The `CaffeinateProcess` protocol seam means tests don't actually spawn
  `/usr/bin/caffeinate` — see `Tests/CaffeinateMenubarTests/CaffeinateControllerTests.swift`
