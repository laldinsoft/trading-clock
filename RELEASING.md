# Releasing Trading Clock

A release is a notarized `TradingClock.dmg` attached to a GitHub Release. The
README's download link points at `releases/latest/download/TradingClock.dmg`,
so publishing a release is all it takes for new downloads to get it.

Signing uses the **Laldinsoft Ltd** team (`A8F2K75G7M`) and its
**Developer ID Application** certificate, the same one DayScribe uses.

## Publishing a release

1. Bump `CFBundleShortVersionString` and `CFBundleVersion` in
   `Resources/Info.plist`.
2. In `CHANGELOG.md`, rename `## Unreleased` to `## X.Y.Z — YYYY-MM-DD`. That
   section becomes the release notes.
3. Commit, then tag and push:

   ```sh
   git tag vX.Y.Z
   git push origin main vX.Y.Z
   ```

The **Release** workflow checks the tag matches `Info.plist`, runs
`scripts/release.sh`, and publishes the release. Notarization uploads the app
twice (the app, then the disk image), so expect 10–20 minutes.

## What the in-app updater relies on

From 0.4.0, the app updates itself from
`api.github.com/repos/laldinsoft/trading-clock/releases/latest`.

**How to publish (the rule for us).** Tag `vX.Y.Z`, equal to
`CFBundleShortVersionString` (the Release workflow checks this), and attach
`TradingClock.dmg` and `TradingClock.dmg.sha256` as `scripts/release.sh` makes
them: `Trading Clock.app` in the image, signed with the Developer ID of team
`A8F2K75G7M`, bundle id `com.laldinsoft.trading-clock`, notarized and stapled,
the image signed and notarized. A pre-release is the way to publish a build the
updater must not offer.

**Keep what older copies rely on.** Copies from 0.4.0 to 0.6.0 run an earlier
updater, which checks the same names, bundle id and team, and does not look at
`LSMinimumSystemVersion`. A release must keep all of these, and must not raise
the minimum system (macOS 14) without a decision: an older copy on macOS 14
would install an app that can't open. That earlier updater also has fewer
protections than the list below: it doesn't check that the running copy is still
the one at its path, it installs a clicked update at once whatever the time,
and it deletes the copy it replaces. The release after 0.6.0 is installed that
way; what follows holds for the copies from that release on.

**What installed copies check, from the release after 0.6.0 (the code).** It reads `releases/latest`
(GitHub leaves out drafts and pre-releases, and the app refuses them too) and
acts only if:

- the tag is `v` and one to four numbers (`v1.2` is read as 1.2.0; anything
  with a suffix is refused), and newer than the running copy;
- the assets are named exactly `TradingClock.dmg` and `TradingClock.dmg.sha256`,
  over `https`, within the size caps in `UpdateLimits`;
- the image matches the published SHA-256 and is signed by the team;
- the app inside meets the Developer ID requirement for this bundle id and
  team and is notarized (the code requirement's `notarized`; the app doesn't
  separately check that the ticket is stapled), Gatekeeper accepts it, and its
  version equals the tag;
- the copy that is running is still at its path (same folder entry, bundle id
  and version as at launch; its contents aren't fingerprinted), its folder is
  writable, and its disk can swap two folders in one step.

A release that misses any of these is refused, and nothing is replaced. After a
swap the old copy goes to the Trash; nothing is ever deleted.

**When it reaches users.** A running copy with both switches on reads the feed
about 30 seconds after it starts and then about once a day. It downloads the
release then, and installs it outside regular hours, at least ten minutes from
any bell (eleven before one, so the reopen is clear too), and not during a
simulation or the tour. Copies that aren't running,
are asleep or have checking off get it later or not at all.

A debug build (`swift build`, not `make build`) takes `--update-feed <file>`, a
local JSON file in the shape of GitHub's `releases/latest` whose asset links
may be `file:` URLs, for trying the updater against a local image.

## Releasing from a Mac instead

With the Developer ID certificate in your keychain and notary credentials
stored once:

```sh
xcrun notarytool store-credentials laldinsoft-notary \
  --key AuthKey_XXXXXXXXXX.p8 --key-id XXXXXXXXXX --issuer <issuer id>
make release
gh release create vX.Y.Z dist/TradingClock.dmg dist/TradingClock.dmg.sha256 \
  --title "Trading Clock X.Y.Z" --notes-file <(awk '/^## /{n++} n==1' CHANGELOG.md | tail -n +2)
```

`TRADING_CLOCK_NOTARY_PROFILE` selects a different profile name.

## Repository secrets

The same five secrets as DayScribe, on this repository or the organisation.
`scripts/set-release-secrets.sh` sets all five from the `.p12` and `.p8` in
`~/keys`, asking only for the `.p12` password and the Issuer ID:

| Secret | Value |
| --- | --- |
| `DEVELOPER_ID_P12_BASE64` | The Developer ID certificate and key exported from Keychain Access as `.p12`, base64-encoded |
| `DEVELOPER_ID_P12_PASSWORD` | The password chosen when exporting the `.p12` |
| `NOTARY_KEY_P8` | The full text of the App Store Connect API key, `AuthKey_XXXXXXXXXX.p8` |
| `NOTARY_KEY_ID` | That key's Key ID |
| `NOTARY_ISSUER_ID` | The Issuer ID shown above the keys list in App Store Connect |
