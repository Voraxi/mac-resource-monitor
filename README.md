<img src="Icon/AppIcon-1024.png" width="128" align="right" alt="App icon">

# Resource Monitor

A native macOS app for your Mac's vitals. It has a full window, a menu bar readout and a desktop widget. It's written in SwiftUI with no dependencies and builds with just the Xcode Command Line Tools.

<p>
  <img src="docs/widget.png" width="300" alt="Desktop widget">
  <img src="docs/panel.png" width="300" alt="Menu bar panel">
</p>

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

## Three places to view it

- **App window** (open it from Launchpad, Spotlight or the Dock, or press ⌘0): a sidebar with a page per area and full charts with axes. Settings are under ⌘,.

- **Menu bar:** a compact readout (pick which stats in ⚙︎ settings). Click it for the full panel with graphs.
- **Desktop widget (removed):** replaced by real macOS widgets, see below.
- **Old desktop widget:** a translucent panel that sits on the desktop under your windows. Drag it to move it. Right-click it to lock, keep it on top, switch between Compact and Detailed, toggle AI usage, or hide it.

## Build & run

**With Xcode (app + desktop/Notification Center widgets):** install Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen), sign in under Xcode › Settings › Accounts, and put your team ID in `project.yml`. Then:

```bash
./build-xcode.sh install
```

It adds four widgets you can pick under **Edit Widgets**: System, Memory & AI apps, Battery and **AI usage**. The AI usage widget shows the model, effort, speed, where it's running, tokens and 5-hour / 7-day limits left. Right-click it › Edit to show Claude only, ChatGPT only, or both. They refresh about every 5 minutes, which is as often as macOS allows; the app has to be running to feed them.

**Without Xcode (app only, no gallery widgets):**

```bash
./build.sh            # → build/ResourceMonitor.app
./build.sh install    # copies to /Applications and launches
```

The icon is generated from code in `Icon/make-icon.swift`: a monotone gauge, one white arc and a needle on graphite.

Requires macOS 14+ and the Xcode Command Line Tools (`xcode-select --install`).

## Notes

- **Wi-Fi name:** macOS hides the SSID from apps that don't have Location access. Everything else about Wi-Fi works without it.
- **Claude limits (opt-in):** these need a Claude Code **CLI** sign-in. If you only use Claude Code inside the Claude desktop app, install the CLI, run `claude` once and sign in. click **Connect…** (or turn it on in Settings › AI). The app then reads Claude Code's sign-in from your Keychain, and macOS asks you to allow that. It fetches your 5-hour and 7-day usage from Anthropic, the same data Claude Code's `/usage` shows. The sign-in is never refreshed, changed or sent anywhere else. If it has expired, open Claude Code once.
- **ChatGPT limits** come from Codex's local logs, so they update whenever Codex runs.
- **Native WidgetKit widget:** a real Notification Center/desktop widget needs a full Xcode project with an app extension. The floating desktop panel gives the same effect without one.
