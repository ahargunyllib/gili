# Gili

A living notch for my MacBook Air, built from scratch in Swift. *Gili* is the Sasak word for a small island.

[![CI](https://github.com/ahargunyllib/gili/actions/workflows/ci.yml/badge.svg)](https://github.com/ahargunyllib/gili/actions/workflows/ci.yml) ![macOS 15+](https://img.shields.io/badge/macOS-15%2B-000000?logo=apple) ![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white) [![MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

<p align="center">
  <img src="docs/images/peek-prayer.png" alt="The closed island next to the notch, showing Isha in 4 minutes" width="295">
</p>

Gili turns the black notch into a small island. While it's closed, it shows one thing that's happening right now: a song, a prayer countdown, a download, an agent that needs you. Hover over it, or press ⌥⌘G from any app, and it opens into pages: music, files, AI usage, markets, notes, tools and more. Short messages, like a water reminder or a finished download, pop out of the notch for a few seconds.

> **Status:** a personal app for one MacBook Air, used every day. Milestones M0 to M6 are built. There's no download: you build it yourself. See [PRODUCT.md](PRODUCT.md) for the spec.

## Screenshots

**Music.** Spotify's track, a scrubbable progress bar, and the synced lyric line from LRCLIB. The line being sung also shows under the notch while the island is closed.

<img src="docs/images/page-nowplaying.png" alt="The Music page with album art, playback controls and the current lyric line" width="652">

**AI usage.** What T3 Code spent today, this week and this month, by model. Next to it, Claude's 5-hour and weekly limits, and OpenRouter and Anthropic cards. The spend here is blurred.

<img src="docs/images/page-aiusage.png" alt="The AI page with T3 Code cost, a 30-day chart, and Claude plan limits" width="652">

**Markets.** Indonesian stocks, US stocks and crypto, each with the day's change and an intraday sparkline.

<img src="docs/images/page-markets.png" alt="The Markets page with IDX, US and crypto groups" width="652">

**Tools.** Small Mac utilities that would otherwise need a website or a separate app.

<img src="docs/images/page-tools.png" alt="The Tools page with a grid of download, PDF, image, video and screen tools" width="652">

**Prayer times.** Calculated on the Mac with the Kemenag RI method, for any kab/kota in Indonesia.

<img src="docs/images/page-prayer.png" alt="The Prayer page with today's five prayer times and sunrise, Isha highlighted" width="652">

## What it does

Each feature is a widget with its own tab. You choose which tabs show and in what order. A widget can run without a tab, so its peeks and pops still show.

| Widget | In the peek or a pop | On its page |
| --- | --- | --- |
| Music | Album art, audio bars, the lyric line (the title and artist between lines) | Track, progress, controls, lyrics |
| Shelf | | Files you dropped on the island, ready to drag out again |
| Notes | | A one-line capture (⌥⌘N) that appends to a Markdown inbox. Removing a note, a shelf file or a copied text shows **Undo** for 5 seconds |
| Tasks | | A small to-do list: Enter adds a task, done ones sink below, **Clear done**, and the count done today |
| Clipboard | | The last 30 copied texts, in memory only |
| AI | Limit notices you turn on in Settings | T3 Code cost, Claude limits, OpenRouter balance, Anthropic spend, a card per coding tool (Codex, Antigravity), and cards from keys you type (Ollama, Vercel AI Gateway, Capy, Fireworks Nexus, Copilot org billing, Z.ai, MiniMax) |
| Agents | "Needs you" when a T3 Code agent waits on you | Running threads, then the ones that finished today |
| Markets | Pinned symbols (off by default), price alert pops | IDX, US and crypto prices; click one for its chart and numbers |
| Tools | Progress of a long job, a pop when it's done | Download media (two at a time, the rest wait), PDF tools, image and video convert, OCR, QR, color picker |
| Focus | The running timer | A Pomodoro timer |
| Calendar | "Standup · 8m", a Join pop at the start | A five-week grid from this Monday with a dot on each busy day, and the events from the day you click |
| Prayer | "Asr · 12m", a pop at the time | Today's five times and sunrise |
| Water | A reminder pop with a **+1 glass** button | Today's progress and the last 7 days |
| Battery | Low battery, charger, AirPods and volume pops | |
| System | | CPU per core, GPU, memory, disk, network, battery, the busiest apps and the last 60 seconds |

Only one thing shows in the peek at a time. A pop comes first, then a running task, an agent that needs you, a meeting, a prayer countdown, Now Playing, and pinned market symbols.

When nothing is live, the island is the plain notch. Settings › Appearance › When idle can show a look there instead: **Clock** (the time and a battery ring), **Eyes** (a pair of eyes that follows the pointer), or **Status** (the date and time, the volume and the battery).

### Keys

⌥⌘G opens the island from any app, with the keyboard. Press it again to close. After a click on the island, its keys work too.

| Key | What it does |
|---|---|
| ⌘1 – ⌘9 | Go to a tab (⌘9 is the last) |
| ← → or ⌃Tab | Previous or next tab |
| ⌘, | Settings for this tab |
| ? | Show or hide the keys for this page |
| Esc | Close |

Pages add their own keys: Space plays or pauses music, ↩ logs a glass of water, Space starts or pauses the focus timer, and ↑ ↓ ↩ copy a text back from the clipboard history. Change ⌥⌘G in Settings › Behavior.

## How it works

The island is a borderless `NSPanel` above the menu bar, pinned to the notch. It reads the notch size from the screen, so nothing is hard-coded. When it's closed, the panel covers only the notch, so clicks around it still reach the menu bar.

```mermaid
flowchart LR
    registry[WidgetRegistry] --> widgets

    subgraph widgets [Widgets]
        widget[A widget<br/>peek, page, settings]
        service[Its service<br/>@Observable]
        service --> widget
    end

    service -- "island.pop(...)" --> island[Island<br/>state + pop queue]
    widget -- "peek + priority" --> island
    island --> panel[IslandPanel<br/>NSPanel over the notch]
    service -. "read-only" .-> sources[Spotify, T3 cache,<br/>Keychain, Yahoo, EventKit…]
```

- **One widget, one folder.** A widget lives in `Gili/Widgets/<Name>/` and is listed once in [WidgetRegistry.swift](Gili/Widgets/WidgetRegistry.swift). The list order is the default tab order.
- **Data stays out of views.** Each widget owns an `@Observable` service. Its views only read it.
- **Pops go through `Island`.** A widget never touches the window.
- **Widgets fail quietly.** If a source is down, the page says "unavailable". It never pops an error or crashes the app.
- **No dependencies.** Swift 6 with strict concurrency, SwiftUI and AppKit. Media downloads use `yt-dlp` and `ffmpeg` if they're installed.

### Add a widget

1. Create `Gili/Widgets/<Name>/` with a class that conforms to `GiliWidget`. [ClockWidget.swift](Gili/Widgets/Clock/ClockWidget.swift) is the smallest one to copy.
2. Add one line for it in [WidgetRegistry.swift](Gili/Widgets/WidgetRegistry.swift).
3. Optional: list its keys in `keyCommands`, like Space to play.

Its tab, its Settings page, and its tab, peek and pop counts in the usage stats come with it.

## Data and privacy

- **Nothing leaves the Mac** except the calls a widget needs: Spotify album art, Yahoo Finance, Indodax, Anthropic, OpenRouter, each AI tool whose key you type, LRCLIB lyrics, link titles for notes, and whatever `yt-dlp` fetches. No accounts and no telemetry.
- **Usage stats stay local.** Gili counts which widgets you open and use, so you can turn off the ones that don't earn their place. Settings › Usage shows the counts. You can turn counting off or reset it.
- **Other apps' data is read, never written:** the T3 Code usage cache and Claude Code's Keychain token.
- **Privacy mode:** while the screen is shared or recorded, the AI page and its pops blur account names, emails and dollar amounts. It's on by default, in Settings › AI usage.
- **Copy as picture** leaves names out: right-click an AI card, or use the button on the priority column, and the PNG shows each card's own name and no account emails. Dollar amounts stay, blurred while privacy mode blurs them.
- **API keys** go in the Keychain. Everything else is in `~/Library/Application Support/Gili/`, except notes, which go to `~/Documents/Gili/inbox.md`.

macOS asks for a permission the first time a widget needs it: Automation for Spotify, Location for "Use my location", Screen Recording for the screen tools, Calendars, Bluetooth, and Keychain access for the AI page. The app isn't sandboxed.

## Build from source

Gili targets macOS 15+ on a notched Apple silicon MacBook, built with Xcode 26.

```sh
make run
```

This builds the Debug app into `build/`, quits the running copy and opens the new one. To keep a copy in `/Applications`, where Spotlight finds it, run `make install`. Gili has no Dock icon: look for it in the notch and in the menu bar.

To draw every island state with made-up data, run `make render`. It writes PNG files of the closed island, each peek, each idle look, a pop, each page and two copied AI pictures into `build/renders/`, then quits. It reads none of your own data. The app does the same with `Gili --render <folder>`.

Builds are signed with the owner's certificate, so macOS keeps its permissions across rebuilds. To build with your own team or without signing, see [CONTRIBUTING.md](CONTRIBUTING.md#signing).

## Docs

- [PRODUCT.md](PRODUCT.md): what Gili is, its scope and non-goals, every widget, and the milestones
- [CONTRIBUTING.md](CONTRIBUTING.md): commands, signing, how to add a widget, and releases
