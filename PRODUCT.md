# Gili

A living notch for my MacBook Air. *Gili* is the Sasak word for a small island, so the name means a small island at the top of the screen.

Gili turns the black notch into a small island. While it's closed, it shows what's happening right now (a song, a prayer countdown, a download). When I hover over it, it opens into pages: music, files, AI usage, markets, notes and tools.

## Why this exists

I used Oyenza Studio. It's good, but the features I want are behind a paywall, and I can't add the ideas I find while scrolling X. Gili is mine:

- **Built from source, for one person.** No store, no sales, no accounts. Anyone else who wants it can build it from the repo.
- **Easy to extend.** Every feature is one self-contained widget. Adding an idea means adding one folder and registering it once.
- **Built from scratch.** It doesn't fork or wrap another notch app (Oyenza Studio, boring.notch, NotchDrop, DynamicNotchKit). It may use them as references, but not as code.

## Scope

### Target
- **Machine:** one MacBook Air M4, using the built-in display with the notch.
- **System:** macOS 15.7 now; it should keep working on macOS 26.
- **Tools:** Xcode 26, Swift 6.

### Non-goals (don't spend time here)
- Macs without a notch, external or multiple displays.
- Full-screen apps, switching Spaces, Stage Manager.
- Windows, Linux, iPhone.
- Code signing for others, notarization, auto-update, an installer for others, the App Store. `make install` copies my own build to `/Applications`, and that's all.
- Accounts, sync, telemetry (usage stats stay on the Mac), ads, paywalls.
- Localization. The UI is in English only, and prayer data is Indonesian.

Build only the simple, normal path. If an edge case shows up, note it in the backlog. Don't fix it unless it gets in my way.

## How it should feel

- **Closed:** the island is the size of the notch and looks like hardware.
- **Peek (live activity):** the island grows a little to the left and right of the notch to show one live thing. For example: album art on the left and audio bars on the right, or "Asr 12m" on the left.
- **Open:** hovering over the notch, or pressing the island shortcut, expands it into a panel. The row beside the notch shows the page title on the left, and the date and a Settings button on the right. The page fills the middle, and the tabs sit in a dock along the bottom, with a dot under the selected one. Moving the mouse away closes it. Clicking anywhere outside also closes it.
- **Keyboard first:** everything on the island also works from the keyboard. The island shortcut (default ⌥⌘G, set in Settings › Behavior) opens it from any app with the keyboard, and closes it again. Opened that way, it stays open when the mouse moves; Esc, the shortcut or a click outside closes it. A click on the island also gives it the keyboard. While it has the keyboard: ⌘1–⌘9 pick a tab (⌘9 is the last), ← → and ⌃Tab move between tabs, ⌘, opens Settings, `?` lists the keys, and Esc closes. Each page adds its own keys (`keyCommands`), like Space to play or pause. The app in front stays in front, and gets the keyboard back when the island closes.
- **Motion:** spring animations, fast (about 0.3–0.4 s), never blocking. A little bounce when it grows, none when it shrinks back into the notch. Content keeps its size while the island grows or shrinks around it. Black background, white text, the SF fonts.
- **Pop:** short messages (water reminder, download finished, prayer time) pop out of the notch for a few seconds, then go back to peek or closed.

### Who gets the peek slot (highest first)
1. A pop that is showing right now
2. A running task: a download, a conversion, the focus timer
3. An agent that needs me (waiting for approval or an answer)
4. A meeting that starts within 10 minutes
5. A prayer countdown, within 15 minutes of the next prayer
6. Now Playing
7. A pinned AI limit that is Running out (M11)
8. Pinned market symbols, only when that peek is turned on
9. Nothing: the island stays closed, or shows the idle look (M8)

## Architecture

### The window
- **Panel:** a borderless, non-activating `NSPanel` with a clear background. It sits above the menu bar (`.statusBar` level or higher), joins all Spaces, and is pinned to the top centre of the built-in screen.
- **Notch size:** read it from `NSScreen.safeAreaInsets.top` together with `auxiliaryTopLeftArea` / `auxiliaryTopRightArea`. Never hard-code it.
- **Clicks:** when closed, the panel is resized to cover only the notch, so clicks outside it reach the menu bar. When open, it is resized to the panel size.
- **Hover:** an `NSTrackingArea` on the island opens it once the mouse rests on it for 250 ms, so a mouse passing by on its way across the menu bar doesn't open it. Leaving closes it after 400 ms, and only once the mouse is past a small margin around the island. A menu, a file picker, a held button or unsaved typed text keeps it open.
- **No Dock icon:** set `LSUIElement` to true. A small menu bar item gives Settings, Reload widgets and Quit. On a full menu bar the notch can hide it, so the island also has a Settings button.
- **Launch at login:** with `SMAppService.mainApp`.

### Widgets (the core idea)
Each feature is a widget in `Gili/Widgets/<Name>/`. A widget has:

```swift
@MainActor
protocol GiliWidget: AnyObject, Identifiable {
    var id: String { get }              // "nowplaying", "shelf", ...
    var title: String { get }           // tab label
    var symbol: String { get }          // SF Symbol for the tab
    var isEnabled: Bool { get set }     // toggled in Settings

    func start() async                  // begin polling or listening
    func stop()

    var peek: PeekContent? { get }      // nil = nothing to show while closed
    var peekPriority: Int { get }
    var keyCommands: [KeyCommand] { get }     // the page's own keys, like Space to play
    @ViewBuilder func page() -> some View     // the open-tab content
    @ViewBuilder func settings() -> some View // its section in Settings
}
```

Rules:
- **Data stays out of views.** A widget owns its own service (an `@Observable` model). Views only read that model.
- **One way to show pops.** Widgets publish them through a shared `Island` object (`island.pop(...)`) and never touch the window.
- **Registration.** All widgets are listed in one `WidgetRegistry.swift` file. Adding a widget means adding a folder plus one line there.
- **Per-widget settings and data.** Each widget stores settings under its own key. Its files live in `~/Library/Application Support/Gili/<widget-id>/`.
- **Secrets.** API keys go in the Keychain (service `Gili`), never in files.
- **One look for buttons.** Buttons on a page get the island's capsule style. A page's main action uses `.islandProminent`, which fills with the tint.
- **Fail quietly.** A widget whose source is down shows "unavailable" on its page, never a pop, and never crashes the app.

### External tools
The app may call outside tools with `Process`. These are resolved by absolute path, because GUI apps don't inherit the shell's PATH:

| Tool | Used by | Install |
|---|---|---|
| `yt-dlp` | Media downloader | `brew install yt-dlp` (not installed yet) |
| `ffmpeg` | Downloader, video/WebP convert | Already at `/run/current-system/sw/bin/ffmpeg` (Nix); also check `/opt/homebrew/bin` |

Settings shows each tool's path and whether it was found. A widget whose tool is missing explains how to install it.

## Features

Priority: **P0** = the shell, **P1** = the first usable version, **P2** = next, **P3** = after that. Each feature lists when it is done.

### P0: Shell
- Notch window with closed, peek, open and pop states, as described above.
- Tab bar, widget registry, Settings window, menu bar item, launch at login.
- **Settings:** a sidebar with General, Tabs, then a page per widget. A gear beside the notch, on the right, opens it on the current tab's page, because the menu bar item can hide behind the notch.
- **Appearance and behavior:** Settings has pages for both. Appearance: tab bar style (icons, selected title, or all titles; icons by default), panel size, peek width, surface (black, black with an edge, graphite), accent color and motion speed. Behavior: open on hover or click, hover and close delays, close on mouse leave or only on a click outside, which tab opens first (last used, first, or the one in peek), a trackpad tap on open, the island shortcut, pop length, and peeks on or off, overall or per widget. The defaults match this document.
- **Tabs:** I choose the order and which tabs show. Drag a tab in the island or a row in Settings to move it, or right-click a tab. Each widget has two switches: **On** runs it, and **Tab** shows its tab. A widget without a tab still runs, so its peeks and pops still show.
- One placeholder "Clock" widget to prove the pipeline works.
- **Done when:** hover opens and closes the island smoothly, a test pop works, and adding a widget takes one folder plus one line.

### P1: Now Playing
- **Spotify first.** Since macOS 15.4, apps can't read the system Now Playing directly, so Gili talks to Spotify itself.
- **Source:** Spotify's `com.spotify.client.PlaybackStateChanged` distributed notification tells Gili when the track or state changes. AppleScript reads the position and the artwork URL, and sends previous / play-pause / next / seek. This needs the Automation (Apple Events) permission for Spotify.
- **Peek:** album art (left), animated audio bars (right), only while playing. When LRCLIB has synced lyrics, the line being sung shows under the notch, with no hover or open needed (as in Oyenza Studio). Music settings turn the lyric line off, hide lyrics on the page, or keep the peek while paused (with a pause sign).
- **Page:** artwork, title, artist, a scrubbable progress bar, previous / play-pause / next.
- **Later:** Apple Music, browsers and other apps. See the backlog.
- **Risk:** Spotify may change its AppleScript support. Then the widget shows "unavailable".
- **Done when:** playing a song in Spotify shows it in peek within about 1 s, and the controls work.

### P1: File shelf
- **Shelf:** drag files onto the island, even while closed. It opens and accepts the drop. Files are listed on the Shelf page with thumbnails (QuickLook).
- **Drag out:** dragging a file out of the shelf into any app or Finder gives the original file. The shelf stores references, not copies.
- **Actions:** each file has Open, Reveal in Finder, Remove and AirDrop (via `NSSharingService`). "Clear all" is also available.
- **Persistence:** the shelf survives a restart and is stored as bookmarks.
- **Done when:** I can park 3 files, restart the app, and drag them into a Slack message.

### P1: AI usage
One page with a card per source. Each card shows a "last updated" time. All of these are read-only.

1. **T3 Code (main source).** T3 already scans and prices my agent usage.
   - **Read:** `~/.t3/userdata/usage-summary-cache-v1.json` → `entries[].summary.buckets[]`. Each bucket has `day`, `provider`, `model`, `totals` (input / cached / cache-write / output / reasoning tokens) and `costUsd`. Time zone `Asia/Jakarta`, about the last 30 days.
   - **Show:** cost today, this week and this month; tokens; a breakdown by provider and model; a 30-day sparkline.
   - **Caution:** this is an internal T3 cache with versioned file names (`-v1`, and the scan cache is `-v18`). Never write to it. Check `contractVersion`, and if the format changes, show "T3 format changed" instead of wrong numbers.
   - **Optional later:** `t3 thread list --json` (the CLI is at `~/.t3/bin/t3`) to show agents that are running or finished. See the backlog.
2. **Claude plan limits (Pro/Max).**
   - **Show:** the 5-hour session % and the weekly % with reset times. The limit notices (M7) pop when they are turned on.
   - **Source:** `GET https://api.anthropic.com/api/oauth/usage`, using Claude Code's OAuth token from the Keychain item `Claude Code-credentials`. It returns `five_hour` / `seven_day` (and per-model weekly) blocks with utilization and reset time.
   - **Caution:** this endpoint is undocumented and is known to return 429s. Poll every 5 minutes or more, back off on 429, and cache the last good value. Read the token only; never refresh or rewrite it.
   - **Plan label:** read from the same Keychain item (`subscriptionType`, plus `rateLimitTier` for 5× or 20×), so the card shows "Max 20×" or "Pro" without a setting.
3. **OpenRouter balance.**
   - **Source:** `GET https://openrouter.ai/api/v1/credits` returns `total_credits` and `total_usage`; balance is credits minus usage. The docs say it needs a **management key**, which goes in the Keychain.
4. **Anthropic API (Console) spend.**
   - **Status:** I haven't confirmed a public "credit balance" endpoint. Plan: use the Admin API cost report (needs an `sk-ant-admin…` key) to show month-to-date spend. **Check the current Anthropic docs before building this card.** If there is no balance endpoint, show spend only.
- **Done when:** the page shows today's T3 cost, the Claude 5-hour %, and the OpenRouter balance, and none of them breaks the app when offline.

### P1: Prayer times
- **Calculation:** done on the device. No network needed.
- **Method (Kemenag RI):** Fajr 20°, Isha 18°, Asr Shafi'i (shadow ×1), plus a few minutes of *ihtiyat* (a precautionary margin; Kemenag commonly uses +2 min). **Check against the official schedule** at bimasislam.kemenag.go.id for my city and tune the offsets until they match to the minute.
- **Place:** chosen in Settings. Gili ships a list of every kab/kota in Kemenag's schedule (name, latitude, longitude, time zone: WIB, WITA or WIT). The default is Malang.
  - **Search:** type a name to pick a kab/kota by hand.
  - **Use my location:** CoreLocation (When In Use) finds the nearest kab/kota. The location stays on this Mac. If Location Services is off or fails, Settings says so and asks you to pick by hand.
- **Implementation:** write the sun-position math myself (it's short and well documented). Port it carefully and test it against the Kemenag schedule for a full month.
- **Peek:** "Asr · 12m" countdown starting 15 minutes before each prayer.
- **Pop:** at the exact time, "Asr", shown for about 10 s. Adhan sound is off by default, with a setting to turn it on.
- **Page:** today's 5 times plus sunrise, with the next one highlighted.
- **Done when:** a whole month of Malang's times matches Kemenag to ±1 minute.

### P1: Water reminder
- **Settings:** daily goal (default 2,000 ml, 250 ml per glass), active hours (default 08:00–22:00), interval (default 60 min).
- **Pop:** "Drink water 💧 3/8" with a **+1 glass** button right in the pop. Clicking it logs a glass and resets the timer.
- **Pause:** while the screen is locked or the Mac is asleep. Missed reminders don't stack up.
- **Focus:** reminders ignore Focus and Do Not Disturb.
- **Page:** today's progress ring and the last 7 days as bars. Data is stored as a small JSON file per day.
- **Done when:** a reminder pops at the interval, +1 works from the pop, and the count survives a restart.

### P2: Notes / quick capture
For "I saw something good on X." Capture in 2 seconds and sort it out later.
- **Open:** a global hotkey (default ⌥⌘N) or the Notes tab opens a one-line input in the island. Enter saves it.
- **Links:** if the clipboard holds a URL, it's pre-filled. The page title is fetched in the background and saved next to the link.
- **Storage:** plain Markdown, appended to `~/Documents/Gili/inbox.md` (folder set in Settings), one `- [ ] text — link (date)` line per note. That makes it easy to read in any editor, or to give to an agent later.
- **Tag:** `#gili` marks ideas for this app. The page can filter to show only those. This is the backlog for future widgets.
- **Page:** the last 20 notes; tick to mark done, click to open the link.
- **Done when:** the hotkey, pasting a link and Enter add a line with the page title to `inbox.md`.

### P2: Market tracker
- **Watchlist:** set in Settings, in 3 groups:
  - **IDX:** Yahoo symbols with `.JK`, e.g. `BBCA.JK`, `BBRI.JK`, `^JKSE` (IHSG)
  - **US:** `AAPL`, `NVDA`, `^GSPC`
  - **Crypto:** `BTC-USD`, `ETH-USD`; IDR prices from Indodax
- **Sources:**
  - Yahoo Finance `https://query1.finance.yahoo.com/v8/finance/chart/<symbol>?range=1d&interval=5m`. Tested on 2026-12-11: it returns prices for `BBCA.JK` (IDR, JKT), `AAPL` (USD) and `BTC-USD`. It is **unofficial**: send a browser User-Agent, and handle errors and rate limits. `BTC-IDR` did *not* work on Yahoo.
  - Indodax public ticker `https://indodax.com/api/ticker/<pair>` (e.g. `btcidr`) for crypto in IDR. Tested working.
- **Polling:** every 60 s while that market is open (use the `marketState` / trading period from Yahoo's `meta`), and every 15 min when it's closed. Crypto refreshes every 60 s at all times.
- **Page:** grouped rows with price, % change for the day (green/red), and a small intraday sparkline.
- **Peek (optional, off by default):** rotate through 1–3 pinned symbols.
- **Later:** price alerts, e.g. "BBCA below 5,800" as a pop.
- **Done when:** all 3 groups show live prices, and a failed source shows "unavailable" without blanking the others.

### P3: Tools tab (Mac utilities)
A grid of drop targets and buttons. Long jobs show progress in peek and a pop when done. Output goes next to the input file, or to `~/Downloads` for downloads, and is never overwritten (a ` (1)` suffix is added).

- **Media downloader:** paste or drop a link (YouTube, X, Instagram, TikTok…) and choose Video (best MP4) or Audio (M4A/MP3). Runs `yt-dlp` with `--ffmpeg-location` pointing to ffmpeg, saves to `~/Downloads`, and shows progress parsed from yt-dlp output.
- **PDF tools:**
  - **Merge:** drop several PDFs, reorder, merge with PDFKit.
  - **Images → PDF:** PDFKit.
  - **Compress:** render pages again with JPEG images at a chosen quality using Core Graphics. Show the size before and after, and keep the original.
  - **Extract pages:** e.g. "3-5", "8".
- **Image convert and compress:** HEIC/PNG/JPG ↔ JPG/PNG with a quality slider and an optional max width, using ImageIO. **WebP output goes through ffmpeg**, because ImageIO can read WebP but not reliably write it.
- **Video convert and shrink:** MOV → MP4, or "make it smaller" (H.264/HEVC presets) with `AVAssetExportSession`. Use ffmpeg when a size target or preset is needed that AVFoundation lacks.
- **Screen helpers:**
  - **Copy text from screen (OCR):** run `screencapture -i` to select an area into a temp file, run Vision `VNRecognizeTextRequest` (accurate), and copy the text to the clipboard. Needs Screen Recording permission. On this Mac, Vision's language list has no Indonesian (it has en-US, ja, zh, ko, th, vi and others), but Indonesian is plain Latin script, so en-US reads it fine.
  - **Color picker:** `NSColorSampler` copies HEX, with a small swatch history.
  - **QR reader:** select an area, read the barcode with Vision, and open or copy the result.
- **Done when:** each tool works on one real file or link, and failures show a readable message, not a crash.

### P4: Workflow (M5)
- **Agent status:** T3 Code agents on one page, with a peek when one needs me.
  - **Source:** poll `~/.t3/bin/t3 thread list --json --project <folder>` every 15 s for each project folder listed in Settings. The CLI has no "all projects" list, so I pick the folders. For a running thread, `t3 thread show <id> --json` gives `pendingRequestCount`; more than 0 means it needs me.
  - **No Claude Code hooks.** Gili doesn't edit `~/.claude/settings.json`. Plain Claude Code sessions outside T3 don't show.
  - **Peek:** "Needs you" and the thread title while any agent waits on me.
  - **Pop:** once, when a running thread finishes ("Done: <title>").
  - **Page:** running threads first, then the ones that finished today. Click opens the thread in T3.
- **Focus timer:** a Pomodoro timer. Defaults: 25 min focus, 5 min break. It shows in peek as a running task, pops when a block ends, and has Start, Pause and Stop on its page.
- **Calendar:** the next meeting today, from EventKit (all calendars). Peek shows "Standup · 8m" from 10 minutes before it starts, and a pop with a Join button shows at the start. The page lists the rest of today, with a Join button when the event has a video link (Meet, Zoom, Teams). Needs Calendar access.

### P4: Extras (M6)
- **Clipboard history:** the last 30 copied texts, in memory only, never on disk. The page lists them; clicking one copies it back. Text from password managers (marked `org.nspasteboard.ConcealedType`) is skipped.
- **Market price alerts:** in Markets settings, a rule like "BBCA.JK below 5,800" pops once when the price crosses the line, then turns itself off.
- **Synced lyrics:** the current line from LRCLIB (`lrclib.net/api/get`), fetched once per track, on the Music page and under the notch in peek. Unavailable when LRCLIB has no synced lyrics.
- **Battery and AirPods:** pops when AirPods connect or disconnect (IOBluetooth), when the Mac battery falls to 20% and 10%, and when the charger is plugged in. AirPods battery has no public API, so it stays in the backlog.
- **Save to inbox:** a Services menu item, "Save to Gili inbox", for selected text or a link in any app. It appends a note like the hotkey does. It is not a Share-sheet extension.

## Ideas from Oyenza Studio (M7–M10)

On 2026-12-13 I compared Gili with Oyenza Studio 0.2.33 and picked these features. Each milestone is one priority: M7 first, M10 last. Gili builds its own version of each idea. Never copy Oyenza's code, art, logo, or its Oyen character: its license excludes the brand and the character.

Not picked: themes, Phone drop and paired phones, Now Playing from any app (it stays in the backlog), Apple Music lyrics, the add-on downloads, the screen recorder, anything that needs an Oyenza account (money, health, the IELTS coach), Windows-only features, auto-update, and a display or full-screen choice.

### M7: System and polish
- **System page.** A new widget.
  - **Shows:** CPU per core, GPU, memory, disk, network and battery, the 5 apps using the most CPU, and the last 60 seconds as a chart.
  - **Source:** macOS's own counters, with no helper and no admin rights.
  - **Reads:** once a second, only while its tab is open.
  - **Done when:** the numbers match Activity Monitor within a few percent, and nothing is read while the tab is closed.
- **More AI plans.** The AI page gets a card for each of these coding tools that is set up on this Mac: Codex, Cursor, Gemini CLI, GitHub Copilot, Antigravity, OpenCode Go, Kimi Code, Z.ai GLM and MiniMax.
  - **Reading:** each card reads its tool's own sign-in, read-only. Never refresh or rewrite another app's sign-in. A sign-in goes only to its own service. A tool with no sign-in on this Mac and no key gets no card. Typed keys go in the Keychain.
  - **Card:** the plan, each limit as a bar with its reset time, and credits or balance left. Its **Sign in** button runs the tool's own login in Terminal.
  - **Settings:** hide a card, or add one for a tool that needs a typed key.
  - **Notices** (all off by default): a limit is nearly used up (at a percentage I set, default 80%), a limit ran out, a limit is back after its reset, and a balance fell under $1. They replace the Claude card's fixed 80% and 95% pops.
  - **Polling:** only while the page is open, or every 10 minutes while notices are on. On a 429, wait as long as the service asks.
  - **Risk:** most of these endpoints are undocumented. A card that fails says "unavailable".
  - **Done when:** every tool set up on this Mac shows its limits, and none of them breaks the app when offline.
- **Stock detail.** Clicking a row on the Markets page opens its detail.
  - **Chart:** 1D, 1M, 6M and 1Y. Pointing at the chart reads the price at that moment.
  - **Numbers:** open, high, low, volume, and the 52-week high and low, from Yahoo's chart `meta`. Market cap and value traded show only if a source gives them without a sign-in.
  - **Edit:** each group's **+** searches symbols by code or name (Yahoo search) and adds one to that group. Its pencil removes symbols and changes their order.
  - **Change pill:** a click on one switches every pill between percent and points.
  - **Done when:** BBCA.JK, AAPL and BTC-USD each show a 1Y chart and their numbers.
- **Volume pop.** When the output volume changes or is muted, a short pop shows the level as a bar. It's a switch in the Battery widget's settings, on by default.
- **24-hour clock.** A choice in Settings › General that every time in Gili follows: Follow macOS (the default), 12-hour or 24-hour.
- **Sounds.** A switch in Settings › General for a short sound with pops, off by default. The prayer adhan keeps its own switch.
- **Rest while away.** While the screen is locked, the display sleeps or Low Power Mode is on, widgets that poll pause: markets, AI usage, agents and lyrics. When I'm back, each one reads once, then goes on as before. Timers (focus, prayer, water) keep their time.
  - **Done when:** the log shows no network calls while the Mac is locked for 5 minutes. Gili logs "Away" and "Back" under the `presence` category.
- **Render mode.** `Gili --render <folder>` draws each state with fake data into PNG files, then quits. The states are closed, each peek, each page and a pop. It is for README pictures and for checking a change without clicking around.
  - **Done when:** one command writes every state as a picture.

### M8: Idle and small comforts
- **Idle looks.** What the closed island shows when nothing is live. Settings › Appearance picks one; the default stays the plain notch.
  - **Clock:** the time, with a battery ring.
  - **Eyes:** a pair of eyes peeks out beside the camera on the pointer's side and follows the pointer. When the pointer crosses over, they duck behind the notch and come out on the other side.
  - **Status:** beside the notch, the date and time on the left, and the volume and battery on the right.
  - **AI limits** (M11): the AI limits I pinned, beside the notch. See AI usage depth.
- **Lyrics between lines.** During an intro or an instrumental break, the peek shows the title and artist instead of an empty line. The page shows "• • •", which folds away when the first line starts.
- **Undo.** Removing a shelf file, a clipboard item, a note or a task shows **Undo** for 5 seconds.

### M9: Pages
- **Five weeks on the Calendar page.** Beside the list: today's date and a five-week grid from this Monday, with a dot under each day that has an event (EventKit). Clicking a date starts the list there. The list runs to the end of the five weeks.
- **Tasks.** A new widget with a small to-do list.
  - **Adding:** the first row is the input. Enter adds a task and keeps focus there for the next one.
  - **List:** round checkboxes, with done tasks sinking below the open ones. Delete shows on hover, with Undo. **Clear done** removes the finished ones, and the footer shows "2/5 today".
  - **Storage:** a JSON file in the widget's folder.
- **Downloader queue.** Two downloads run at a time, and the rest wait their turn. Each row shows progress and **Stop** (**Cancel** while it waits), then **Open** and **Show in Finder** when it's done.

### M10: Someday
- **Meeting notes.** A new widget. One click records a meeting, and Gili writes it up.
  - **Recording:** the microphone and the Mac's own sound together, so a Meet, Zoom or Teams call is heard with no bot joining. The system sound comes from a Core Audio process tap.
  - **Peek:** a red dot and the time while it records, as a running task.
  - **Transcript:** made on the Mac with on-device speech recognition, in English or Indonesian.
  - **Notes:** a Markdown file in `~/Documents/Gili/Meetings/`, with a title, the date and the transcript. A summary with decisions and action items waits on an open question (see below).
  - **Privacy:** the sound never leaves the Mac. The recording is deleted once its notes are saved. Tell the people in the meeting that I'm taking notes.
  - **Done when:** a 10-minute call gives a Markdown file with a readable transcript of both sides.
- **Romanized lyrics.** A reading line under Japanese, Korean and Chinese lyrics, on the page and in the peek. Use macOS's own transcription (`CFStringTokenizer` with a Latin transcription), so nothing is downloaded.
- **Caffeine.** A new widget.
  - **Adding a drink:** by kind (espresso drinks by shots and bean, others by cup, can or sachet), or my own drink with its mg. Its time starts at now and can be changed.
  - **Page:** the caffeine still in me, hour by hour, and a warning past 400 mg in a day.
  - **Last call:** the latest time today for my usual drink so that at most 35 mg is left at bedtime. A pop 30 minutes before it.
  - **Settings:** bedtime and half-life. Drinks are kept for 14 days.
- **Script reader.** A teleprompter page right under the camera. Paste a script or drop a `.txt` file, then press **Read**. The current line is bright and the next ones are dim. It moves one line at a time at 60–300 words a minute. Space pauses, and the arrow keys step a line or change the speed.
- **Prayer extras.**
  - **More on the page:** Imsak, the qibla direction from the chosen place, and today's Hijri date.
  - **Method:** Muhammadiyah (KHGT) as a choice beside Kemenag.
  - **Places:** cities outside Indonesia, each with the method its country uses.
  - **Sound:** a tone, the adhan, or nothing. During the adhan, Spotify pauses, and a **Stop** button ends the adhan.
  - **Countdown:** a setting for how many minutes ahead it starts, and **OK** to put it away until the prayer.
  - **Location:** "Use my location" checks again every few hours, so a trip changes the place.
- **Focus extras.** A long break after every N sessions (default 4, 15 min), switches to auto-start breaks and focus, **Skip** and **Reset**, a phase picker while idle, today's sessions as dots, and the end time while it runs.
- **Shelf extras.** Files that were moved or deleted turn gray. Finished downloads also go on the Shelf.
- **Lyrics offset.** A Music setting that shifts the synced lyrics earlier or later, in milliseconds.
- **Scroll to change tab.** Scrolling over the open island's top row moves to the previous or next tab.

## AI usage depth (M11)

On 2026-12-31 I compared the AI page with OpenUsage 0.8.3 (robinebers/openusage) and picked everything that fits Gili. I asked for it before M10, which stays someday. Gili builds its own version; OpenUsage is a reference, never code to copy.

The P1 and M7 rules still hold. Every source is read-only: Gili reads each tool's own sign-in, or a key I type, and never refreshes or rewrites a sign-in. Gili has no sign-in flows of its own, and it never spends anything on a service.

Not picked: Gili's own OAuth or device-code sign-ins, the button that spends a banked reset, the command-line tool, the menu bar strip, the CLIProxyAPI hub, proxy settings, telemetry, auto-update and translations.

- **One limit model.** The Claude card and every tool card share one shape: limits (percent, money or count, each with a reset), balances and history rows. Everything below works the same on every card.
- **Display.**
  - **Used or left:** every amount shows what is used or what is left. Left is the default. Clicking any amount switches every card.
  - **Reset times:** a countdown (`45m`, `4h 12m`, `2d 5h`) or the exact time, following Gili's 12- or 24-hour setting. Clicking any reset switches every card.
  - **Stale:** a clock icon on a card whose last good read is older than two refreshes.
- **Refresh.** ⌘R on the page reads every card again now, skipping backoff but not a 429. A refresh missed while away runs when I'm back.
  - **Backoff:** an error waits 5 minutes, doubling up to 1 hour. Offline adds no wait, so the card simply tries at the next refresh.
  - **Claude 429:** the wait the service asks for is saved, so a relaunch doesn't ask again early.
- **Pace.** Each limit with a reset has a pace tick: where usage would be now if it were spread evenly over the window. Pointing at a bar shows the projection, like "At this pace: runs out in 1h 8m" or "Ends near 62%".
  - **Burning fast:** the projection says the limit runs out before its reset.
  - **No pace:** a limit gets no tick when its source doesn't give the window's length (like Antigravity), or once it's used up. The first 5% of a window is too early to project, so it is never burning fast.
- **Priority.** The first column of the page, before the cards, sorts every visible limit into one group. The island is short, so a column fits better than a strip on top. When a limit fits several groups, used up wins, then running out, then use it or lose it.
  - **Running out:** at or under the warning level, or burning fast with "Out in 1h 8m".
  - **Use it or lose it:** the reset is under 24 hours away, more than half is left, and the window is longer than a day. Dollar caps never count.
  - **Needs attention:** the card can't read, with a **Fix** button (sign in, or type the key again). Rate limited and offline pass on their own, so they don't count, and neither does a card with no key yet. A changed format needs a Gili update, so it has no Fix.
  - **Used up**, then **All clear**, folded.
  - **Each limit** shows as a small ring with its pace tick.
  - **Empty groups** don't show. When everything is all clear, the column is one short "All clear" line.
- **Notices.** All off by default. Each one pops once per reset window, and a single drop that crosses two levels pops only the lower one. These replace "nearly used up":
  - **Warning:** at a level I set, 20–70% left (default 30%).
  - **Critical:** at a level I set, 5–25% left (default 10%), at least 5 points under the warning.
  - **Burning fast:** pops again only after the pace falls back to 90%.
  - **Use it or lose it.**
  - **Kept as they are:** ran out, back after its reset, and balance under $1.
  - **Hidden limits** never pop.
- **Hide, reorder and rename.** Right-clicking a card gives Rename, Move Left, Move Right and Hide; right-clicking a limit gives Move Up, Move Down and Hide. Settings lists every card, and each card's limits, with a switch to hide or bring back each one; dragging a row there moves it. A card can be renamed there too. New ones go at the bottom; nothing is sorted on its own. The small Anthropic card shares a row under the limit card before it, Claude by default. OpenRouter is a full card in its own column. Hidden limits leave the page, the priority groups, the notices and the island, and a hidden tool card isn't read.
- **More from each source.** All of these use the same sign-in or key the card already reads.
  - **Claude:** Fable weekly, and Extra usage (spend against the monthly limit, in the account's currency; Spend on Enterprise). Ultra has no 5-hour row. Banked limit resets are left out: Anthropic lists them only to Claude Code itself, and Gili doesn't pose as Claude Code.
  - **Codex:** Spark 5-hour and weekly, credits, the credit limit, banked resets (a count, shown only), and tokens for today, yesterday and the last 30 days. ChatGPT counts tokens per UTC day, prices none of them, and breaks them down by model only as turns. The history is read at most hourly, and a failed read never touches the card. The reset expiry dates are left out: only the endpoint that poses as the Codex app lists them.
  - **OpenRouter:** spend today, yesterday, this week, this month and the 30 days before, plus the key's limit, the budget and free requests left today. Any OpenRouter key works.
    - **Standard key:** its own spend today, this week and this month, its limit, the budget and free requests. The balance shows when OpenRouter allows it. Yesterday and 30 days need a management key, so they're left out, and nothing needs attention.
    - **Management key:** the balance, the budget and free requests, then the whole account's spend: today, this week and this month added up over every key, and yesterday and the 30 days before from the activity, with each model's share. The spend is read at most hourly, and a failed read never touches the card.
    - **Days are UTC days**, weeks start on Monday, and free requests reset at 00:00 UTC.
  - **Details:** clicking a history row (today, yesterday, 30 days) shows its cost, tokens, and the top 5 models plus Other. It fills the page, inside the island, until **Back**. T3 Code's Today, This week and This month open it too.
- **More tools.** These cards come from typed keys, so they work without a tool installed: Ollama, Vercel AI Gateway, Capy, Fireworks Nexus and GitHub Copilot organization billing, beside Z.ai and MiniMax from M7. Grok, Amp, Devin and Muse Code join the M7 list of sign-in tools, each built once its tool is signed in on this Mac.
- **More than one account.** A provider can have several accounts.
  - **Claude:** each Claude Code config folder has its own Keychain item, and Gili finds them all by their names. The item's suffix starts the SHA-256 of the folder's path, so Gili finds the folder and names the account from its `.claude.json`.
  - **Codex:** I add another `CODEX_HOME` folder in Settings.
  - **Typed keys:** I add another key for a typed-key tool. OpenRouter and Anthropic keep one key.
  - **Each card** names its account: a second account's card is "Claude 2", with its email under the name. Claude and Codex have a **Merge** switch that turns their accounts into one card: percent limits average what's left, money and counts add up, the reset is the soonest one, and pointing at a row lists each account.
- **Privacy mode.** While the screen is shared or recorded, the AI page and the island blur account names, emails and dollar amounts. A switch in Settings, on by default.
- **Copy as picture.** A card or the priority view can be copied as a PNG, with names left out.
- **AI limits on the island.** A new idle look: up to two limits I pin (right-click → Show on Island), each a tool icon and its amount, beside the notch while nothing else is live. A pinned limit in Running out also peeks, at low priority.
  - **Pins:** right-clicking a limit on a card or in the priority groups gives **Show on Island** or **Remove from Island**. Pinning a third replaces the oldest, and the menu names the one it replaces. A hidden limit can't be pinned, and a pinned one leaves the island while it's hidden.
  - **Look:** the first pin sits left of the notch and the second right of it, each a plain SF Symbol for its tool and the amount as the page shows it, used or left ("18%"). A Running out amount is orange. With nothing pinned, the island stays the plain notch, and Settings › Appearance says how to pin.
  - **Peek:** while any pin is Running out, both pins peek, just below Now Playing. It can be turned off in Settings › Behavior like any peek.
  - **Reads:** a pinned tool card is read every 10 minutes while the island is closed, as the notices do, and not while I'm away. Claude, OpenRouter and Anthropic keep their own polls.
  - **Privacy mode:** a money pin blurs while the screen is shared; a percent stays.
- **Done when:** every card shows its limits as used or left with pace, the priority groups match the cards, a hidden limit never pops, and two Claude Code accounts show as two cards or one merged card.

## Data and privacy
- **No telemetry, no accounts.** Nothing about how I use Gili leaves the Mac.
- **Local usage stats:** Gili counts how I use it, so I can see which widgets earn their place and turn the rest off. It counts island opens and time open; per widget, tab opens, time on its tab, time in peek, pops, pop buttons pressed and named feature uses (play/pause, +1 glass, a tool run…). It's one JSON file in `~/Library/Application Support/Gili/usage/`, kept for 400 days. Settings › Usage shows it by range (today, 7 days, 30 days, all time), most used first. Once it has counted for 7 days, widgets I didn't open or use in the range get a Turn Off button. Each widget's page shows its own 30 days. Counting can be turned off, and Reset deletes it all.
- **Network:** Gili's only network calls are Spotify album art, Yahoo, Indodax, Anthropic, OpenRouter, each AI tool's own service (M7), LRCLIB lyrics, link titles for notes, and whatever yt-dlp fetches.
- **Storage:** everything is stored locally in `~/Library/Application Support/Gili/`, except notes in `~/Documents/Gili/`.
- **Secrets:** stored in the Keychain only.
- **Other apps' data** (T3 cache, Claude Code token, the AI tools' sign-ins) is read, never written.

## Permissions
| Permission | Why | When asked |
|---|---|---|
| Automation (Spotify) | Reading and controlling Spotify for Now Playing | First time Now Playing talks to Spotify |
| Location (When In Use) | "Use my location" for prayer times | When you choose "Use my location" |
| Screen Recording | OCR, QR, and color picker on some apps | First use of a screen helper |
| Calendars | The next meeting | When the Calendar widget starts |
| Bluetooth | AirPods connect pops | When the Battery widget starts |
| Microphone | Meeting notes (M10) | The first recording |
| System audio recording | The other side of a call in meeting notes (M10) | The first recording |
| Speech recognition | On-device transcripts for meeting notes (M10) | The first recording |
| Keychain access | My own keys. `Claude Code-credentials` is read through `/usr/bin/security`, which is on that item's access list, so it never asks | First time a key is saved, if at all |
| Files and folders | Not needed. The app is **not sandboxed** | — |

**Signing gotcha:** macOS remembers permissions by code signature. Ad-hoc signing (`codesign -s -`) changes the signature on every build, so Screen Recording and Keychain prompts come back after each rebuild. To avoid this, sign every build with one stable identity: my free Apple Development certificate in Xcode, or a self-signed "Gili Dev" code-signing certificate made in Keychain Access.

## Build setup (for the new repo)
- **Project:** Xcode project `Gili.xcodeproj`, app target `Gili`, Swift 6 strict concurrency, deployment target macOS 15.0, not sandboxed, `LSUIElement = YES`, bundle id `dev.ahargunyllib.gili`.
- **Layout:**
  ```
  Gili/
    App/        GiliApp.swift, AppDelegate, MenuBarItem
    Island/     IslandPanel, IslandView, Island (state + pop queue), NotchGeometry
    Widgets/    WidgetRegistry.swift
      NowPlaying/  Shelf/  AIUsage/  Prayer/  Water/  Notes/  Markets/  Tools/  System/
    Shared/     Keychain, ProcessRunner, ToolLocator, Storage, Poller
  ```
- **Dependencies:** none to start with. A Swift package is added only when writing the code myself would clearly cost more than it's worth. Never add a notch/island UI library.
- **Run:** `xcodebuild -scheme Gili -configuration Debug build`, then open the built `.app`. Add a `make run` that builds, kills the old copy and relaunches.

## Milestones
1. **M0 Shell:** P0. The island opens and closes, a test pop works, and the registry is in place.
2. **M1 Daily driver:** Now Playing, Shelf, Water, Prayer.
3. **M2 Dev:** AI usage (T3, Claude limits, OpenRouter; Anthropic spend after checking the docs).
4. **M3 Capture and money:** Notes, Markets.
5. **M4 Tools:** downloader first, then PDF, image/video, screen helpers.
6. **M5 Workflow:** agent status, focus timer, calendar.
7. **M6 Extras:** clipboard history, price alerts, synced lyrics, battery and AirPods, save to inbox.
8. **M7 System and polish:** System page, more AI plans, stock detail, volume pop, 24-hour clock, sounds, rest while away, render mode.
9. **M8 Idle and small comforts:** idle looks, lyrics between lines, undo.
10. **M9 Pages:** five weeks on Calendar, Tasks, downloader queue.
11. **M10 Someday:** meeting notes, romanized lyrics, Caffeine, script reader, prayer extras, focus extras, shelf extras, lyrics offset, scroll to change tab.
12. **M11 AI usage depth:** one limit model, display choices, refresh and backoff, pace, priority, new notices, hide and reorder, more from each source, typed-key tools, more than one account, privacy mode, copy as picture, AI limits on the island. Built before M10.

Use it for a few days after each milestone before starting the next.

## Backlog (ideas, not committed)
- **Agent status from Claude Code hooks:** for sessions outside T3. Needs a change to `~/.claude/settings.json`, so it waits.
- **Now Playing beyond Spotify:** Apple Music, browsers and other apps. One path is to build ungive/mediaremote-adapter (BSD-3) into Gili.app and run it through `/usr/bin/perl`, as Oyenza Studio does.
- **AirPods battery:** no public API.
- **Notes in the Share sheet:** a real Share extension, if the Services menu isn't enough.

## Open questions (answer in the new repo)
- **Meeting notes summary (M10):** what writes the summary, decisions and action items? Options: none (transcript only), Claude Code's own `claude -p` on my plan, or the Anthropic API with a key. Until this is answered, the notes hold only the transcript.
