# Resource Monitor

A native macOS menu bar app and desktop widget for system stats. It's written in SwiftUI with no dependencies and builds with just the Xcode Command Line Tools.

<p>
  <img src="docs/widget.png" width="300" alt="Desktop widget">
  <img src="docs/panel.png" width="300" alt="Menu bar panel">
</p>

## What it shows

| Area | Details |
|---|---|
| **CPU** | Total, user and system load, load averages, per-core bars split into E-cores and P-cores, history graph |
| **GPU** | Utilization and history |
| **Memory** | App, wired, compressed and cached breakdown, memory pressure, swap, history |
| **Battery** (AlDente-style) | Charge, state, time remaining, power flow (adapter → system ↔ battery, in watts), health, cycle count, temperature, voltage, amperage, design/max/full/current capacity in mAh, per-cell voltages, adapter wattage, voltage and current, serial |
| **Network / Wi-Fi** | Download and upload speed graph, totals, SSID, RSSI, noise, SNR, Tx rate, channel, band, PHY mode, IP |
| **Disk** | Used and free space, read and write throughput graph |
| **Claude Code usage** | Tokens today and this week, a 7-day chart, an hourly chart, the current 5-hour session window and the top models (read from `~/.claude/projects`) |
| **ChatGPT / Codex usage** | Tokens today and this week, charts, and **plan rate limits** (5-hour and weekly %, reset times) as Codex last reported them (read from `~/.codex/sessions`) |

All of this is read locally from IOKit, Mach, sysctl, CoreWLAN and your own log files. Nothing is sent over the network.

## Two places to view it

- **Menu bar:** a compact readout (pick which stats in ⚙︎ settings). Click it for the full panel with graphs.
- **Desktop widget:** a translucent panel that sits on the desktop under your windows. Drag it to move it. Right-click it to lock, keep it on top, switch between Compact and Detailed, toggle AI usage, or hide it.

## Build & run

```bash
./build.sh            # → build/ResourceMonitor.app
./build.sh install    # copies to /Applications and launches
```

Requires macOS 14+ and the Xcode Command Line Tools (`xcode-select --install`).

## Notes

- **Wi-Fi name:** macOS hides the SSID from apps that don't have Location access. Everything else about Wi-Fi works without it.
- **Claude plan limit %:** this isn't stored locally, so the app shows token usage and the 5-hour session window instead. Codex logs *do* include the ChatGPT plan's rate-limit percentages. Those update whenever Codex runs.
- **Native WidgetKit widget:** a real Notification Center/desktop widget needs a full Xcode project with an app extension. The floating desktop panel gives the same effect without one.
