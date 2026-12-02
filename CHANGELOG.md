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
