# Changelog

## Unreleased

- The clock reopens at the size and place you left it. Before, only the place
  came back and the size went back to the default. Your last size and place
  from 0.3.0 carry over. If that place is no longer on a screen (a display
  unplugged, a lower resolution), the clock moves wholly onto the nearest
  screen, shrinking only if it must, and goes back once the display returns.
- Resize arrows now show on every side and corner while another app, such as
  your chart, is in front. Before, they showed only while Trading Clock itself
  was active. Corners are easier to grab: each reaches 24 points along both
  sides. At the minimum size the arrow points outward only.
- Updates: **Check for Updates…** in the menu, and an automatic check at
  launch and once a day against this repository's GitHub releases. A newer
  version downloads, is checked (SHA-256, Laldinsoft's Developer ID signature,
  Apple's notarization, Gatekeeper), replaces the running copy wherever it
  lives in one step, and the clock reopens. If the disk can't swap the app in
  one step, nothing is changed and you're asked to download by hand. Automatic
  installs download when found but go in only outside regular hours and at
  least ten minutes from any bell, before or after. Settings ▸
  Updates turns automatic checking or installing off. If the app's folder
  can't be written to, nothing is changed and the reason shows under
  Settings ▸ Updates (or straight away after Check for Updates…).
  **This starts with this release:** 0.3.0 and earlier have no updater, so
  download this version once by hand.
- A simulation from the menu now returns to real time by itself 30 seconds
  after the simulated event. While it runs the clock has a red frame and a
  "SIM 0:25" badge counting down. Before, one click could leave the clock on
  the wrong time with the real bells silent.
- A bell that comes late while the Mac is awake (the Mac busy, or the clock
  hidden) still rings, up to a minute late. Nothing rings for time the Mac
  spent asleep, as before: after waking, the first bell is the next one due.
  The app also asks macOS not to put it to sleep (App Nap) while it runs.
- The overrides file: dates typed without leading zeros (`2026-12-3`) now count,
  where before they were accepted and quietly never matched. Settings shows
  what loaded under **Reload** ("Loaded 3 NYSE, 1 London and 0 Tokyo dates"),
  which entries were ignored, or why the file couldn't be read.
- Opening Trading Clock again while it runs shows the clock and Settings, so
  click-through can't lock you out when the menu bar icon is hidden.
- ⌘C, ⌘V, ⌘X, ⌘A and ⌘Z now work in Settings' text fields, such as the
  Polygon.io key. Before, they did nothing.
- The Polygon.io key moves from the preferences file to your Keychain (once,
  at first launch), and is sent in a request header instead of the web
  address. Clearing the key now also drops the closures it had found, even if
  a check was still under way. If the Keychain can't save or clear the key,
  Settings says so and keeps the last saved key.
- The Polygon.io and holiday-list checks count time the Mac was asleep, and
  check on wake when one is due, so "every six hours" and "daily" hold.
- **Heads-up before the bells.** Settings ▸ Sound ▸ Heads-up: off, or 1, 5 or
  10 minutes before the open, the close and the after-hours close. A soft double
  tick, and the session line counts down ("Open in 4:59"). On by default, 5
  minutes before; a choice you've already saved is kept.
- **Your own alerts.** Settings ▸ Your alerts: up to 20, each a New York time
  and a label, on chosen weekdays (skipping market holidays unless you untick
  that) or on one date, with the pre-market bell and/or the label spoken by the
  Mac's voice. The session line counts down from five minutes before ("CPI in
  3:00") and shows "CPI now" for a minute.
- **Candle countdown and more timeframes.** Settings ▸ Candles: 1, 3, 5, 15, 30
  or 60 minutes (before, only 5 and 15), a tick at each close, and the time to
  the next close on the session line once the opening range is done ("5m closes
  in 2:13"). The countdown is on by default; your 0.3.0 tick setting carries
  over.
- **Unusual days ahead of time.** An early close shows from pre-market
  ("Pre-market · Early close 13:00") and overnight before it; from 16:00 on a
  closed evening, tomorrow's holiday or early close shows ("Closed · Tomorrow
  Thanksgiving Day"). With the countdown setting on, the note follows the
  countdown. Before, an early close appeared only at 09:30.
- **The line under the clock stays readable at any size.** It no longer shrinks
  to fit: below about 300 points wide the digits give up a little height so the
  line keeps at least 10 points and the chips 9. When there isn't room, the
  line steps down instead: the holiday gets its short name ("Tomorrow MLK Day",
  then "Tmrw MLK Day"), the London and Tokyo chips drop their countdowns, then
  show just their dot and code, then step aside, and only then does the notice
  give up the word "Closed". An alert's own label is cut last, never its "in
  3:00". The note is drawn in grey so it stands out from the session word,
  "Closed" and the pre-market and after-hours words are brighter than before,
  and a closed market's chip is less faded. At the smallest sizes the "LOCAL"
  label is left out; the small time beside the clock is still local time.
- A simulation's "SIM 0:25" badge now sits at the start of the line under the
  clock (before the opening-range bar when that is showing), with the red frame
  round the clock as before.
- Less work each second: holiday tables are built once a year and the London
  and Tokyo chips update once a minute. On a test Mac this cut the clock's
  per-second calendar work from about 1.7 ms to 0.02 ms.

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
