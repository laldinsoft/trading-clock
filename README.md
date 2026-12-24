# Trading Clock

[![CI](https://github.com/laldinsoft/trading-clock/actions/workflows/ci.yml/badge.svg)](https://github.com/laldinsoft/trading-clock/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
![Platform](https://img.shields.io/badge/platform-macOS%2014%2B%20Apple%20Silicon%20%26%20Intel-lightgrey)

<img src="docs/icon.png" width="128" align="right" alt="Trading Clock icon">

A small, native macOS clock for New York session traders. It floats above every
window, including full-screen charts, resizes to whatever corner you give it, and
knows the NYSE day: it changes colour with the session, rings a soft bell at each
boundary, walks the opening range with a stage bar and a calm voice, and keeps
an eye on London and Tokyo beside the session line.

![Trading Clock during the opening range](docs/range.png)

- **Always New York time**, DST handled, with your local time tiny beside it.
- **Session colours.** Dusk mauve in the overnight session (21:00), slate blue in
  pre-market (04:00), warm white during regular hours (09:30), amber after-hours (16:00),
  dim grey when closed (20:00).
- **The US overnight session.** Since 6 December 2026, NYSE Arca and Nasdaq trade 23
  hours a day, five days a week. From 21:00 to 04:00 (NYSE Arca's hours) the clock
  says "Overnight", and the hour's pause before it counts down: "Overnight in 42:10".
  The week opens Sunday at 21:00 and ends Friday at 20:00. The overnight session
  starts at 21:00 on the evening before each trading day, so there is none on the
  evening before a market holiday: after a Friday holiday it resumes Sunday at 21:00,
  after a Monday holiday on Monday at 21:00. The NYSE listing market itself keeps its
  usual hours.
- **Four bells**, each a different contour so you know which one rang: pre-market
  open, the open, the close, the after-hours close. A fifth marks the overnight open
  at 21:00; it is silent until you turn it on in Settings.
- **Opening range bar.** From 09:30 a bar under the clock fills through 5, 10, 15
  and 30 minutes, each stage its own colour, with a countdown to the next one. A
  soft tick and a short phrase mark each stage ("Fifteen minute range set").
- **Session line** the rest of the day: "Overnight", "Pre-market", "Open", "After-hours",
  "Closed", with a note when the day is unusual, given ahead of time: the evening before
  ("Closed · Tomorrow Thanksgiving Day", "Closed · Tomorrow early close 13:00") and
  through pre-market ("Pre-market · Early close 13:00"). On a small clock the note
  shortens ("Tmrw MLK Day") instead of the text shrinking. A countdown to the next
  boundary can replace the session name in Settings.
- **Candle timer.** A small candle beside the clock fills as the current candle runs,
  with its timeframe and the time left: "5 MIN" over "2:13". Candles of 1, 2, 3, 5,
  10, 15 or 30 minutes keep to the clock, so a 5-minute candle closes at :05, :10,
  :15 and so on. Hourly candles start on the hour, as on charts with extended hours
  and on futures charts, or at 09:30 for charts of regular hours only. By default it
  runs in US stock hours and CME equity index futures hours, and rests outside them;
  it can follow stock hours alone, or run at all hours. It tracks time, not prices,
  and needs no connection. Off until you turn it on in Settings ▸ Candles.
- **Candle countdown.** From 10:00, once the opening range is done, the line counts
  to the next candle close: "5m closes in 2:13". A soft tick at each close is
  optional. Both are for regular hours, on the same candles as the timer. With the
  timer on, its time left shows beside the candle instead, or on the line when the
  clock is small.
- **Heads-up.** Five minutes before the open, the close and the after-hours close,
  a soft double tick, and the line counts down: "Open in 4:59". Settings changes it
  to 1 or 10 minutes, or off, and can add one before the overnight open.
- **Your own alerts.** Up to 20, each a New York time and a label, on chosen weekdays
  or one date. Each chimes, speaks its label, or both, and the line counts down from
  five minutes before: "CPI in 3:00".
- **London and Tokyo at a glance.** Two small chips beside the session line say
  whether each market is open and when that changes, in New York time:
  "LDN closes 11:30 · 3h 15m", "TYO lunch 22:30". Exchange hours, holidays, Tokyo's
  lunch break and the weeks when UK and US clocks disagree are all handled. Either
  chip can be switched off in Settings; both step aside for the opening-range bar.
- **Calendar built in.** NYSE holidays and 13:00 early closes are computed from the
  exchange rules, so nothing needs updating each year. Unscheduled closures can be
  pulled from Polygon.io with a free key, or added by hand.
  The candle timer also knows CME's futures holiday hours for the holidays listed in
  this version; other days get the usual futures hours. More can be added by hand.
- **Stays out of the way.** Never takes focus from the chart, optional click-through,
  adjustable opacity, on every Space. No Dock icon; a menu bar clock holds the menu.
- **Private.** No account, no telemetry. The app goes online for three things only:
  the update check, which reads this repository's GitHub releases at launch and once
  a day and downloads a new version when there is one; the Polygon.io check, if you
  paste a key; and the official UK and Japanese holiday lists, if you turn them on.
  Settings ▸ Updates turns the update check off.

![London and Tokyo chips beside the session line in pre-market](docs/markets.png)

## Download

**[Download Trading Clock for Mac](https://github.com/laldinsoft/trading-clock/releases/latest/download/TradingClock.dmg)** (macOS 14 or later, Apple Silicon or Intel)

1. Open the downloaded `TradingClock.dmg`.
2. Drag **Trading Clock** onto the **Applications** folder in that window.
3. Open Trading Clock from Applications. The clock appears top-right and a clock icon appears in the menu bar.

The download is signed by Laldinsoft Ltd and notarized by Apple, so it opens normally. To uninstall, quit it from its menu and move it to the Trash.

### Updates

From 0.4.0, Trading Clock updates itself. It checks this repository's latest release about 30 seconds after it starts and then about once a day while it runs (a Mac that is asleep, or a copy with checking off, doesn't check), and downloads a new version when there is one. The new version goes in only if its checksum matches, it is signed by Laldinsoft and notarized by Apple, and it is newer than the copy that is running. It then takes that copy's place in one step, the old copy goes to the Trash (never deleted), and the clock reopens. If the Trash refuses it, the update line in Settings ▸ Updates says where it was left. If the copy was moved or replaced since the clock started, if its folder can't be changed, or if its disk can't swap two folders in one step, nothing is replaced: quit and reopen Trading Clock, or download the new version and replace the app by hand.

**What waits.** An update never installs or reopens the clock during a simulation or the day tour, or within ten minutes of any bell (heads-ups and your own alerts included). Checking, downloading and verifying can still happen then.
- An automatic install also waits until outside regular hours, and until the latest check has succeeded and still offers that version.
- An install you choose goes in as soon as it is downloaded and verified, during regular hours too. If a bell is near or a simulation or the tour is running, it waits until they are over, even with automatic installs off.
- **Not Now** cancels an install you chose earlier, and holds back automatic installs of that version for a day, also after the clock restarts. Choosing Install for that version ends it.

**Check for Updates…** in the menu checks at once. Settings ▸ Updates turns off automatic checking, or only automatic installing; with installing off, a new version waits in the menu as **Install X.Y.Z and Relaunch**, which installs exactly the version it names (if a newer one has appeared since, it asks about that one first).

Version 0.3.0 and earlier have no updater: download the new version once, by hand, and replace the app in Applications.

## Build from source

Requirements: macOS 14 or later, Xcode or the Command Line Tools.

```bash
git clone https://github.com/laldinsoft/trading-clock.git
cd trading-clock
make install        # builds dist/Trading Clock.app and copies it to /Applications
```

`make build ARCH=host` is quicker while developing; `make run` builds and launches.
See [RELEASING.md](RELEASING.md) for the signed, notarized release process.

## Using it

From the menu bar icon (or a right-click on the clock) you can mute, toggle
click-through, open Settings, test every sound, simulate any event ten seconds
before it happens (the clock returns to real time 30 seconds after it), tour the
whole day in two minutes, check for updates, and turn on Launch at Login.

| Action | How |
|---|---|
| Move | drag anywhere on the clock |
| Resize | drag a side or a corner |
| Menu | right-click the clock, or the menu bar icon |
| Mute / click-through | ⌘M / ⌘T from the menu |
| Preview a transition | Simulate ▸ 10 s before … |
| Check for updates | **Check for Updates…** from the menu |

Settings let you choose, per event, whether it chimes and whether it speaks. By
default every event chimes except the overnight open, and only the open and the four
range stages speak.

### Calendar overrides

Optional layers sit on top of the rule-based calendars:

1. **Online check.** Paste a free [Polygon.io](https://polygon.io) key in Settings.
   The app keeps it in your Keychain, fetches upcoming closures and early closes
   at launch and every six hours, and keeps the last result on disk for offline
   launches. Clearing the key drops that result.
2. **Manual file.** `~/Library/Application Support/TradingClock/calendar-overrides.json`:

   ```json
   { "closed": ["2026-10-05"], "earlyClose": ["2026-10-09"], "open": [] }
   ```

   `open` forces a day open when a rule or the feed says otherwise.

   London and Tokyo take the same three lists inside their own objects. `earlyClose`
   means a 12:30 close in London and the morning session only in Tokyo:

   ```json
   { "closed": [], "london": { "closed": ["2027-06-04"] }, "tokyo": { "earlyClose": ["2027-12-30"] } }
   ```

   CME equity index futures, for the candle timer, take them inside `"futures"`:
   `closed` is a day with no trading (and no evening session before it),
   `earlyClose` a halt at 13:00 New York time until 18:00, and `open` a normal day.
   A date in the file replaces whatever the app has built in for that date. A date
   in more than one list is read as the NYSE lists are: `open` beats `closed`, and
   `earlyClose` applies to a day left open. Settings counts each date once.

   ```json
   { "closed": [], "futures": { "closed": ["2028-04-14"], "earlyClose": ["2028-01-17"] } }
   ```

3. **Official UK and Japanese lists.** Settings ▸ World markets ▸ *Check official
   holiday lists daily* reads [GOV.UK's bank holidays](https://www.gov.uk/bank-holidays.json)
   and the [Japanese Cabinet Office's holiday list](https://www8.cao.go.jp/chosei/shukujitsu/syukujitsu.csv).
   No key is needed. For every year a list covers it replaces the rules, which is
   how one-off days such as a coronation or a moved bank holiday get in. Manual
   entries still win. Polygon.io (now Massive) only lists US exchanges, so it
   can't do this.

## Layout

| Path | What |
|---|---|
| `Sources/TradingClockCore` | Pure logic: NYSE calendar rules, session phases, events, range stages, London and Tokyo hours and holidays, Polygon parser. Unit-tested. |
| `Sources/TradingClock` | The app: floating panel, SwiftUI clock view, sounds, settings, menu, calendar sync. |
| `Tests` | `swift test` |
| `Resources/Sounds` | The chimes, 44.1 kHz mono WAV, peaks at -14 dBFS. |
| `Resources/Speech` | The spoken phrases, peaks at -16 dBFS. |
| `sounds/` | How the audio is made: SuperCollider pieces and `render.sh` for the chimes, `speak.sh` for the phrases. |
| `icon/` | `make-icon.swift` draws the icon in code; `build-icns.sh` (`make icon`) packs `Resources/AppIcon.icns`. |
| `scripts/` | `build.sh` assembles and signs the app; `screenshot.sh` captures the live window. |

### Sounds

The chimes are synthesised, not sampled: one soft bell and one wooden tick, rendered
headlessly by SuperCollider (`sounds/render.sh`, needs SuperCollider.app and ffmpeg).
The four session bells share a timbre and differ by contour: one mid note, two rising,
two falling, one low and long. The range stages go tick, tick-tick, tick + bell,
tick + lower bell.

The phrases were rendered once with Gemini TTS through the Laldinsoft studio tooling
(`sounds/speak.sh`) and are committed, so building the app needs no cloud access. If
a speech file is missing the app falls back to the system voice.

### Debug flags

```bash
"dist/Trading Clock.app/Contents/MacOS/TradingClock" --simulate range_15 30       # start 30 s before the 15-minute mark
"dist/Trading Clock.app/Contents/MacOS/TradingClock" --snapshot out.png 700 220  # render the view to a PNG and quit
```

Event keys: `premarket_open`, `market_open`, `range_5`, `range_10`, `range_15`,
`range_30`, `market_close`, `day_close`, `overnight_open`.

## License

MIT, see [LICENSE](LICENSE).
