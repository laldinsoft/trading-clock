# Changelog

## 0.8.0 — 2026-12-27

### New

- **A timeframe for the open.** Settings ▸ Candles ▸ Timeframe at the open lets you pick another timeframe (1, 2, 3, 5,
  10 or 15 minutes) for 09:30 to 09:45 on trading days, early closes included. A candle still running at 09:45 finishes
  first: after 2-minute candles, the 09:44 one closes at 09:46, and a 5-minute timeframe takes over partway through its
  09:45–09:50 candle. The candle timer and the optional tick follow it. To see the time left at the open, turn on the
  candle timer and make the window large enough to show the time beside it. The separate countdown below the clock
  still starts at 10:00. Off by default: your usual timeframe applies all day.

### Changes

- **The candle timer marks the close.** In a candle's last 10 seconds (5 on a 1-minute candle), the candle turns
  yellow and blinks once a second, in step with the clock. The time left turns yellow too but doesn't blink. When the
  next candle takes over, the outline and the time stay yellow for 5 seconds (3 after a 1-minute candle), then fade
  back. It's the same yellow in every session. With Reduce Motion on, the candle stays lit instead of blinking. On a
  small window, where the time left is on the line under the clock, that line turns yellow with it.
- **No flash at a new candle.** The old flash at a new candle is gone; the yellow outline takes its place.

## 0.7.0 — 2026-12-24

### Changes

These change how 0.7.0 installs the updates after it. 0.7.0 itself goes in the old way.

- **Updates you choose wait for the bells too.** If a bell is within ten minutes, or a simulation or the day tour is
  running, the update goes in as soon as it can and the clock reopens by itself, even with automatic installs off. It
  still installs during regular hours; only automatic updates wait for them to end.
- **The old copy goes to the Trash.** An update no longer deletes the version it replaces. If the Trash refuses it,
  Settings ▸ Updates says where it is.
- **Only the copy you opened is updated.** If the app was moved or replaced after the clock started, the update stops
  and changes nothing.
- **Not Now lasts a day.** Not Now holds back automatic installs of that version for a day, even after a restart.
  Choosing Install ends it.
- **The menu installs the version it shows.** If a newer one has come out since, the clock asks about that one first.
- **Waiting updates stay current.** A newer release replaces one that is waiting, and a withdrawn one isn't installed.
  After a failed check, nothing installs by itself until a check succeeds. Install on an offer over ten minutes old
  checks again first.
- **If the clock can't reopen by itself** after an update, a window says so: quit it and open it again.

### Fixes

- **Update windows no longer stop the clock.** While one was open, the clock didn't tick and a bell could be late or
  missed. Now the clock keeps time with any of them open.
- **Release Notes leaves the offer open,** so you can still choose Install or Not Now after reading.
- **A failed check says it was the check**, not a failed download.

## 0.6.0 — 2026-12-23

### New

- **Candle timer.** A small candle beside the clock fills as the current candle runs, with its timeframe and the
  time left ("5 MIN" over "2:13"). Its time left replaces the session line's candle countdown; on a small clock it
  goes on the line itself ("5m closes in 2:13"). Candles keep to the clock, so a 5-minute candle closes at :05, :10,
  :15 and so on. The timer tracks time, not prices, and needs no connection; like the bells, it follows the Mac's
  clock. Off until you turn it on: Settings ▸ Candles ▸ Show a candle timer beside the clock.
- **Stock hours, futures hours or all hours.** Settings ▸ Candles ▸ Runs during. US stock hours: overnight,
  pre-market, regular and after-hours. US stock and futures hours, the default, adds CME's equity index futures,
  Sunday 18:00 to Friday 17:00 New York time with a daily pause 17:00–18:00, so a normal week runs unbroken from
  Sunday 18:00 to Friday 20:00. All hours: it never rests. Futures holiday hours are built in where this version
  knows them; other days get the usual hours. More can be added in the overrides file, under "futures".
- **2- and 10-minute candles.** Settings ▸ Candles now offers 1, 2, 3, 5, 10, 15 and 30 minutes and an hour. One
  choice sets the timer, the tick and the countdown. Your saved timeframe is kept.

### Changes

- **Hourly candles now start on the hour,** as on charts with extended hours and on futures charts: 09:00, 10:00
  and so on. **If you use the hourly tick or countdown, they move too:** the tick sounds at 11:00, 12:00 … 15:00
  instead of 10:30, 11:30 … 15:30, and the countdown counts to the next hour. To keep them from 09:30, as on charts
  of regular hours only, choose Settings ▸ Candles ▸ Hourly candles start ▸ At 09:30. Shorter timeframes don't
  change.

## 0.5.0 — 2026-12-08

### New

- **The US overnight session.** Since 6 December 2026, NYSE Arca and Nasdaq trade 23 hours a day, five days a
  week, and the clock no longer says "Closed" all night. From 21:00 to 04:00 New York time (NYSE Arca's hours)
  it shows "Overnight" in a colour of its own (dusk mauve). The NYSE listing market itself keeps its usual hours.
- **"Closed" now means closed.** It shows in the hour's pause between the after-hours close and the overnight
  open, which counts down ("Overnight in 42:10"), over the weekend from Friday 20:00 to Sunday 21:00
  ("Closed · Weekend", now from Friday evening), and on holidays. The overnight session starts at 21:00 on the
  evening before each trading day, so there is none on the evening before a market holiday: after a Friday
  holiday it resumes Sunday at 21:00, after a Monday holiday on Monday at 21:00.
- **An overnight-open event at 21:00.** It appears in the countdown, Simulate, Test Sounds and the day tour. Its
  chime (the pre-market bell for now), its spoken phrase and a heads-up before it are all off until you turn
  them on: Settings ▸ Events, and Settings ▸ Sound ▸ Heads-up before the overnight open too. The other bells keep
  their settings.

## 0.4.0 — 2026-12-02

**Coming from 0.3.0 or earlier?** Those versions have no updater, so download this one by hand, once:
[Download Trading Clock for Mac](https://github.com/laldinsoft/trading-clock/releases/latest/download/TradingClock.dmg),
then replace the app in Applications. From 0.4.0 on, Trading Clock updates itself.

### Updates

- **Trading Clock now updates itself.** It checks this repository's GitHub releases at launch and once a day.
  A new version is downloaded and checked before anything changes: its SHA-256 checksum, Laldinsoft's Developer
  ID signature, Apple's notarization and Gatekeeper. It then replaces the app in one step, wherever the app is
  kept, and the clock reopens.
- **Never during the session.** Automatic installs wait until outside regular hours and at least ten minutes from
  any bell, before or after, your heads-ups and alerts included, and never run during a simulation or a tour.
- **Check for Updates…** in the menu checks at once and offers to install. Settings ▸ Updates turns automatic
  checking or automatic installing off.
- **Nothing is half done.** If the app's folder can't be written to, or its disk can't swap the app in one step,
  nothing is changed and the reason shows under Settings ▸ Updates (or straight away after Check for Updates…).
  In the second case, download the new version by hand.

### New

- **Heads-up before the bells.** A soft double tick before the open, the close and the after-hours close, and a
  countdown on the session line ("Open in 4:59"). On by default, five minutes before; Settings ▸ Sound ▸ Heads-up
  sets 1, 5 or 10 minutes, or off.
- **Your own alerts.** Settings ▸ Your alerts holds up to 20, each a New York time and a label, on chosen weekdays
  or on one date. Each can chime (the pre-market bell), speak its label in the Mac's voice, or both. Repeating
  alerts skip market holidays unless you untick that; an alert set for one date rings even when the market is
  closed. The session line counts down from five minutes before ("CPI in 3:00") and shows "CPI now" for a minute.
- **Candle countdown and more timeframes.** Settings ▸ Candles: 1, 3, 5, 15 or 30 minutes, or an hour (before,
  only 5 and 15). From 10:00, once the opening range is done, the session line counts to the next candle close
  ("5m closes in 2:13") in place of "Open". Candles count from 09:30, and the last one ends at the close. The
  countdown is on by default. The tick at each close is optional, and your 0.3.0 tick setting carries over.
- **Unusual days, ahead of time.** An early close now shows from the evening before ("Closed · Tomorrow early
  close 13:00"), overnight ("Closed · Early close 13:00 today") and through pre-market ("Pre-market · Early close
  13:00"). Before, it appeared only at 09:30. A holiday shows the evening before too ("Closed · Tomorrow
  Thanksgiving Day"). With the countdown setting on, the note follows the countdown.

### Changes and fixes

- **The line under the clock stays readable at any size.** It no longer shrinks its text to fit. Below about 300
  points wide, the digits give up a little height so the line keeps at least 10 points and the chips 9. When
  space runs out, the line steps down in order: the holiday takes its short name ("Tomorrow MLK Day", then "Tmrw
  MLK Day"); the London and Tokyo chips drop their countdowns, then show only their dot and code, then step aside;
  and only then does "Closed" give way to the note. An alert's label is cut last, never its "in 3:00".
- **Clearer colours on that line.** The note is grey, so it stands apart from the session word. "Closed",
  "Pre-market" and "After-hours" are brighter, and a closed market's chip is less faded. At the smallest sizes the
  "LOCAL" label is left out; the small time beside the clock is still local time. Washington's Birthday now shows
  as Presidents' Day.
- **Size and place are remembered.** The clock reopens at the size and place you left it; before, the size went
  back to the default. Your 0.3.0 size and place carry over. If that place is no longer on a screen (a display
  unplugged, a lower resolution), the clock moves wholly onto the nearest screen, shrinking only if it must, and
  goes back when the display returns.
- **Resize arrows while your chart is in front.** They now show on every side and corner while another app is
  active; before, only while Trading Clock itself was. Corners are easier to grab: each reaches 24 points along
  both sides. At the minimum size the arrow points outward only. On macOS 14 the corners show a crosshair, as
  before.
- **Simulations end by themselves.** A simulation from the menu returns to real time 30 seconds after the
  simulated event. While it runs, the clock has a red frame and a "SIM 0:25" badge counting down at the start of
  the line under the clock (before the opening-range bar when that is showing). Before, one click could leave the
  clock on the wrong time with the real bells silent.
- **Late bells still ring.** A bell up to a minute late while the Mac is awake (the Mac busy, or the clock hidden)
  still rings; before, a short delay could drop it. Nothing rings for time the Mac spent asleep: after waking, the
  first bell is the next one due. The app also asks macOS to keep App Nap off while it runs.
- **The overrides file.** Dates typed without leading zeros (`2026-12-3`) now count; before, they were accepted
  and quietly never matched. Impossible dates such as `2026-02-30` are ignored. Under **Reload**, Settings shows
  what loaded ("Loaded 3 NYSE, 1 London and 0 Tokyo dates"), which entries were ignored, or why the file couldn't
  be read.
- **Opening Trading Clock again** while it runs shows the clock and Settings, so click-through can't lock you out
  when the menu bar icon is hidden.
- **Copy and paste in Settings.** ⌘C, ⌘V, ⌘X, ⌘A and ⌘Z now work in Settings' text fields, such as the Polygon.io
  key and alert labels. Before, they did nothing.
- **The Polygon.io key is in your Keychain.** It moves there from the preferences file once, at first launch. It
  is sent in a request header rather than in the web address, which is used only if the service refuses the
  header. Clearing the key also drops the closures it found, even if a check was under way. If the Keychain can't
  save or clear the key, Settings says so and keeps the last saved key.
- **Checks count sleep.** The Polygon.io and holiday-list checks count time the Mac was asleep and run on waking
  when one is due, so "every six hours" and "daily" hold.
- **Less work each second.** Holiday tables are built once a year, and the London and Tokyo chips update once a
  minute. On a test Mac the clock's per-second calendar work fell from about 1.7 ms to 0.02 ms.

## 0.3.0 — 2026-10-08

- London and Tokyo chips beside the session line: open, lunch or closed, and
  the next change in New York time with a countdown. LSE bank holidays and
  half days, Japanese holidays (equinoxes, substitute and citizens' holidays)
  and the TSE year-end closure are computed from the rules. Each chip can be
  turned off under Settings ▸ World markets. In a narrow window the countdowns
  drop first; during the opening range the bar keeps the whole row.
- London and Tokyo overrides: `"london"` and `"tokyo"` objects in
  `calendar-overrides.json` take `closed`, `earlyClose` and `open` lists, like
  NYSE. Every list in the file is now optional.
- Optional daily check of the official GOV.UK bank holidays and Japanese Cabinet
  Office holiday lists, which brings in one-off closures the rules can't
  predict. Off by default; no key needed.

## 0.2.0 — 2026-10-03

- App icon: a 24-hour dial whose rim is coloured by the New York sessions,
  with its hand on 09:30, the open. It is drawn in code by
  `icon/make-icon.swift`, and `make icon` regenerates `Resources/AppIcon.icns`
  and `docs/icon.png`.

## 0.1.0 — 2026-09-23

First release.

- Floating New York clock that stays above every window and Space, including
  full-screen apps, never takes focus, and resizes from any edge or corner.
- Session colours: slate blue pre-market, warm white regular hours, amber
  after-hours, dim grey closed. A session line underneath names the phase and
  flags holidays and 13:00 early closes.
- Four soft bells at 04:00, 09:30, the close and 20:00, each a different contour.
- Opening-range bar from 09:30 through 5, 10, 15 and 30 minutes, each stage its
  own colour with a countdown, a tick and a short spoken phrase.
- NYSE holidays and early closes computed from the exchange rules; optional
  Polygon.io check for unscheduled closures; manual overrides file.
- Menu bar menu with mute, click-through, per-event chime and speech settings,
  test sounds, simulation of any event, a two-minute tour of the day, and
  Launch at Login.
