<img src="Icon/AppIcon-1024.png" width="128" align="right" alt="App icon">

# Resource Monitor

A native macOS app for your Mac's vitals. It has a full window, a menu bar readout and real macOS widgets for your desktop and Notification Center. It's written in SwiftUI with no dependencies.

<p>
  <img src="docs/panel.png" width="300" alt="Menu bar panel">
</p>

## Install

With [Homebrew](https://brew.sh):

```bash
brew tap voraxi/tap
brew trust voraxi/tap
brew install --cask resource-monitor
```

Or download **Resource-Monitor-macOS.zip** from the [latest release](https://github.com/Voraxi/mac-resource-monitor/releases/latest), unzip it and drag the app into Applications.

The app isn't notarized by Apple, so if macOS blocks it the first time, right-click it › **Open**, or run `xattr -dr com.apple.quarantine "/Applications/Resource Monitor.app"`. Requires macOS 14+ on Apple silicon. Prebuilt copies are signed with the author's development certificate, so widgets may only load if you build it yourself (below).

## What it shows

| Area | Details |
|---|---|
| **CPU** | Total, user and system load, load averages, per-core bars split into E-cores and P-cores, history graph |
| **GPU** | Utilization and history |
| **Memory** | **AI apps shown as their own slice of RAM** (pink, in every memory bar and ring), other apps, wired, compressed and cached breakdown, memory pressure, swap, history, and an **AI apps** section showing the RAM used by Claude, Claude Code, ChatGPT, Codex, Gemini, Ollama and LM Studio (all helper processes summed) |
| **Battery** (AlDente-style) | Charge, state, time remaining, power flow (adapter → system ↔ battery, in watts), health, cycle count, temperature, voltage, amperage, design/max/full/current capacity in mAh, per-cell voltages, adapter wattage, voltage and current, serial |
| **Network / Wi-Fi** | Download and upload speed graph, totals, SSID, RSSI, noise, SNR, Tx rate, channel, band, PHY mode, IP |
| **Disk** | Used and free space, read and write throughput graph |
| **AI usage left** | Claude and ChatGPT 5-hour and 7-day limits as **% left**, with reset countdowns |
| **Claude Code usage** | Tokens today and this week, a 7-day chart, an hourly chart, the current 5-hour session window and the top models (read from `~/.claude/projects`) |
| **ChatGPT / Codex usage** | Tokens today and this week, charts, and **plan rate limits** (5-hour and weekly %, reset times) as Codex last reported them (read from `~/.codex/sessions`) |

All of this is read locally from IOKit, Mach, sysctl, CoreWLAN and your own log files. Nothing is sent over the network.

## Where to see it

- **App window** (open it from Launchpad, Spotlight or the Dock, or press ⌘0): a sidebar with a page per area and full charts with axes. Settings are under ⌘,.

- **Menu bar:** a compact readout (pick which stats in ⚙︎ settings). Click it for the full panel with graphs.
- **Widgets:** System, Memory & AI apps, Battery and AI usage, added through Edit Widgets (see below).

## Exam countdown

A live countdown (days, hours, minutes, seconds) to your next exam, shown in the menu bar panel, the app window (Exams page), a desktop widget, and as a short form in the menu bar (a graduation cap and the days left, e.g. "33d"; hours and minutes on the last day; turn it off in Settings › Menu Bar). Below the countdown is every exam with the days left; once an exam starts the countdown moves on to the next one, and finished exams show **Done**. Colour: normal over 7 days, amber within 7 days, red within 24 hours, always with a text label too.

**Edit the exam list:** click **Edit exams…** (panel, Exams page or Settings), or open
`~/Library/Application Support/Resource Monitor/exams.json`. The app reloads it as soon as you save.

```json
[
  {"code":"MATH11121","title":"Mathematical Foundations & Analysis","start":"2027-01-14T14:00:00+00:00","durationMin":180,"venue":"Armitage Centre (Main Hall) or Simon_3.44A"}
]
```

`start` is ISO 8601 **with an offset** (`+00:00` in winter, `+01:00` during British Summer Time); times are shown in Europe/London.

**Test the countdown maths:** `./run-tests.sh`. To try the app at a different moment, launch it with a fake clock:
`RM_FAKE_NOW=2027-01-14T13:59:50+00:00 "/Applications/Resource Monitor.app/Contents/MacOS/ResourceMonitor"`

## Build & run

**With Xcode (app + desktop/Notification Center widgets):** install Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen), sign in under Xcode › Settings › Accounts, and put your team ID in `project.yml`. Then:

```bash
./build-xcode.sh install
```

It adds five widgets you can pick under **Edit Widgets**: System, Memory & AI apps, Battery, **AI usage** and **Exam countdown**. The AI usage widget shows the model, effort, speed, where it's running, tokens and 5-hour / 7-day limits left. Right-click it › Edit to show Claude only, ChatGPT only, or both. They refresh about every 5 minutes, which is as often as macOS allows; the app has to be running to feed them.

**Without Xcode (app only, no gallery widgets):**

```bash
./build.sh            # → build/ResourceMonitor.app
./build.sh install    # copies to /Applications and launches
```

The icon is generated from code in `Icon/make-icon.swift`: a monotone gauge, one white arc and a needle on graphite.

Requires macOS 14+ and the Xcode Command Line Tools (`xcode-select --install`).

## Notes

- **Wi-Fi name:** macOS hides the SSID from apps that don't have Location access. Everything else about Wi-Fi works without it.
- **Claude limits:** read from the Claude Code CLI's own `/usage` command (local, no tokens, no Keychain prompts). Needs the CLI installed and signed in.
- **Claude limits fallback (opt-in):** these need a Claude Code **CLI** sign-in. If you only use Claude Code inside the Claude desktop app, install the CLI, run `claude` once and sign in. click **Connect…** (or turn it on in Settings › AI). The app then reads Claude Code's sign-in from your Keychain, and macOS asks you to allow that. It fetches your 5-hour and 7-day usage from Anthropic, the same data Claude Code's `/usage` shows. The sign-in is never refreshed, changed or sent anywhere else. If it has expired, open Claude Code once.
- **ChatGPT limits** are checked every 5 minutes (or with ↻) through Codex's own app server, `account/rateLimits/read`, using the Codex copy bundled in the ChatGPT app. It's read-only, calls no model, and uses Codex's own sign-in. Without the ChatGPT app or the Codex CLI, they come from Codex's logs and update whenever Codex runs.
- **Widgets need the Xcode build:** they're a WidgetKit extension, so the command-line build (`build.sh`) makes the app without them.

## Releasing

1. Bump `MARKETING_VERSION` (and `CURRENT_PROJECT_VERSION`) in `project.yml`, run `./build-xcode.sh`, then zip the app: `ditto -c -k --sequesterRsrc --keepParent "build/dd/Build/Products/Release/Resource Monitor.app" Resource-Monitor-macOS.zip`.
2. `gh release create vX.Y Resource-Monitor-macOS.zip --title "Resource Monitor X.Y" --notes-file notes.md`
3. In [Voraxi/homebrew-tap](https://github.com/Voraxi/homebrew-tap), set `version` and `sha256` (`shasum -a 256 Resource-Monitor-macOS.zip`) in `Casks/resource-monitor.rb` and push.
