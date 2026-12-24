# Changelog

All notable changes to this project will be documented in this file.
The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Fixed
- A Codex, OpenCode, GLM or Grok Bot window that reset after its last reading shows "—" (out of date) until it is read again, instead of the finished cycle's percent and forecast.
- The hub keeps at most 32 connections open that haven't presented the pairing token, checks the token before taking a request body, and never drops a paired device to make room.
- iOS asks before a pairing link connects the app to a hub or replaces the current one.
- Claude 20x tier (`default_claude_max_20x`) is labelled "Ultra".
- A Mac whose fetch fails no longer replaces another Mac's newer good reading in iCloud.
- A gateway reading reused across polls is sampled once, at the time it was taken, so burn rates and confidence are no longer built from copies.
- The hub drops a connection that is still open after 30 seconds, so stalled clients no longer pile up.
- The hub ignores a malformed `Content-Length` instead of crashing the app.
- Codex Pro Lite (`plan_type: prolite`) has no 5-hour window: the row is hidden instead of a "known bug" placeholder (also for stale reader snapshots), and the plan badge reads "Pro Lite".

## [0.5.5] - 2026-11-27

### Changed
- Reverts 0.5.4's battery-style fill: bars, rings and gauges fill to what is **used** again, with the 0.5.3 percent text, forecast wording and threshold notifications.

## [0.5.4] - 2026-11-27

### Changed
- Every bar, ring and gauge reads like a battery, filled to what is **left** (menu bar, dropdown, overview cards, widgets, Watch and complications); the numbers beside them say "62% left" and gauges run red at the empty end.
- A used-up window in the menu bar is an empty bar with a red stub; a sliver left still shows the provider's colour.
- Forecasts say what will be left at the reset ("At this pace: 28% left at reset") and "runs out at 14:29" instead of "hit 100%"; threshold notifications say "80% used".
- The Forecast table in History still lists used percent and burn rate, matching its usage charts.

## [0.5.3] - 2026-11-27

### Changed
- Menu-bar bars fill to what is **used**, the same direction as the dropdown's usage bars, on a plain grey track with a colour stub at 0 %, so a full bar is a used-up window; the red dots and dashed outlines are gone (out-of-date bars are faded instead).
- Grok Bot's colour is violet instead of grey, which read as disabled next to the other bars.

## [0.5.2] - 2026-11-27

### Changed
- The menu-bar item is a row of narrow bars, one per provider in the provider's own colour, filled to how much is **left** in that provider's tightest window; it carries no text (the old ring read "100%" for a used-up window, which looked like plenty), a red dot under a bar means running low or used up, a dashed hollow bar is out of date or has no data, and the tooltip lists every provider's window, percent left and reset.
- A provider that publishes no colour gets a stable one derived from its id instead of grey.

### Removed
- The "Show" (ring / percent) menu-bar setting; the bars have no text, and the legacy `menuBarStyle` key stays in the synced settings only so older apps keep decoding them.

## [0.5.1] - 2026-11-27

### Changed
- Tag only, never published (superseded by the next release).

## [0.5.0] - 2026-11-26

### Fixed
- Claude 20x tier (`default_claude_max_20x`) is labelled "Ultra".
- Chinese UI no longer mixes in English: `gen-strings.py` stores interpolated strings under their runtime keys (`Resets in %@`), so "Resets in", "pts ahead of budget", "Updated … ago", the forecast sentences and the balance lines are translated on every device.
- Window titles (5-hour, Weekly, Monthly) and provider subtitles are translated.
- Forecast times read as one phrase ("tomorrow at 15:44", "on Tue at 02:13"; zh "明天 15:44", "周二 02:13") instead of "at tomorrow 15:44" or English with a Chinese weekday.
- An exhausted window says "Limit reached · Resets in 1h 27m" instead of forecasting a run-out that already happened, and drops its pace note; widgets and alerts say "Limit reached" too.
- The overview lays cards out in independent columns (masonry), so a short card no longer leaves a row-high gap beside a tall one.
- Balance sparklines scale to their own range, so a steady balance draws a line instead of a solid block.
- Burn rates under 1 %/h show two decimals (0.55 %/h), so used + rate × hours left matches the projection; whole percents under 10 drop the ".0".

### Changed
- Percent, bar and ring colours show a window's health instead of the brand colour: red when exhausted, orange when the forecast runs out before the reset, amber when ahead of budget, green otherwise. The brand colour stays on the glyph, border and sparkline.

### Added
- `gen-strings.py --verify <dirs>` checks catalog keys against the compiler's `.stringsdata`; `WidgetRender` also draws `overview.png`, from a real `snapshot.json` when `QP_SNAPSHOT` is set.

## [0.4.6] - 2026-11-24

### Changed
- Balance forecasts carry `schemaVersion: 2` (both unit pairs present), so the hub and other readers no longer infer the shape from which fields exist.

## [0.4.5] - 2026-11-24

### Fixed
- Claude 20x tier (`default_claude_max_20x`) is labelled "Ultra".
- Balance forecasts keep the per-day `rate` and `daysRemaining` and add `ratePerHour` and `hoursRemaining` beside them; 0.4.4 renamed them, so apps that had not updated lost the balance forecast and read the new `rate` as per day. Every shape of record reads in hours.

## [0.4.4] - 2026-11-24

### Changed
- Balance forecasts are in hours: `rate` is the burn per hour and `hoursRemaining` replaces `daysRemaining` in the hub snapshot, the History tab, the menu-bar panel and the widgets, which show hours below 72 h left and days beyond. Records from before the change are converted on read.
- The menu-bar panel has an opaque background, a higher-contrast bar track and stronger label text, so the bars read at a glance.

### Fixed
- Claude 20x tier (`default_claude_max_20x`) is labelled "Ultra".
- `scripts/install.sh` stops the running app by PID instead of `pkill`, so an install never leaves the old build running.

## [0.4.3] - 2026-11-20

### Changed
- The menu-bar panel shows a usage bar instead of the percent for each window; the exact value is in the tooltip.

## [0.4.2] - 2026-11-16

### Changed
- A release is a pushed `v<x.y.z>` tag; pushes to `main` no longer release. `scripts/release.sh auto` bumps the version, rolls the changelog, commits, tags and pushes `main` with the tag, and prints the tag's workflow run.
- The tag's workflow runs `scripts/publish.sh`. It checks that the tag is `HEAD`, matches `project.yml`, is on `main` and unpublished, and has a build number above the feed's. Then it builds, signs, notarizes and publishes. *Run workflow* is a dry run.
- Release notes include every tagged version since the one the feed serves, so a version whose run failed still shows up in the next release.

## [0.4.1] - 2026-11-16

### Changed
- The update log no longer records "you're up to date" as an error.
- GitHub Actions publishes the release on every push to `main` that has an `[Unreleased]` line. It runs the tests, signs with Developer ID from repository secrets, notarizes with an App Store Connect API key, launch-checks the app, then publishes the EdDSA-signed zip and appcast.
- `scripts/release.sh auto` picks minor when `[Unreleased]` has `### Added` and patch otherwise. Every release verifies the zip's EdDSA signature against `SUPublicEDKey` and checks the CloudKit Production entitlement and the embedded profile.

## [0.4.0] - 2026-11-16

### Changed
- The Mac app updates itself from GitHub Releases (Sparkle 2.10.1): it checks the feed every hour, downloads in the background, installs as soon as QuotaPulse is in the background and reopens by itself.
- General → Updates: automatic checks and installs on/off, last check, *Check for Updates…* (also in the app menu); with automatic installs off, the menu-bar panel shows *Update available* instead of opening a window.
- `scripts/release.sh <x.y.z|patch|minor|major> [--dry-run]`: version bump, changelog section, archive, Developer ID export, notarization through the Xcode account, staple, EdDSA-signed zip, appcast, tag and GitHub release.
- New providers need no update on the iPhone, Watch, widgets or other Macs: each snapshot carries the provider's name, subtitle, colour, symbol and dashboard link (`ProviderSnapshot.info`), and a provider without it draws in a neutral style.
- iCloud keeps a `providers` index record that the publishing Macs only add to; readers fetch it with the original five providers and fetch any others in a second request.
- The hub's `/v1/snapshot` sends only the original five providers unless the client asks with `?providers=all`, so iPhones on older builds keep decoding it; this build's clients ask for all.
- `open -n QuotaPulse.app --args -QPCloudProbe YES` logs what an iPhone would read from iCloud, and how long it took.
- Grok Bot: the weekly usage percent and reset time of the Grok Bot desktop app, read from its signed-in session on the Mac that has it (`GetSandUsageStatus` on api2.cursor.sh); on by default and shown as not installed on a Mac without the app.
- Gateway hub: with `gateway.json` in the group container (`{baseURL, token}`, 0600), the Mac reads OpenCode and DeepSeek from `https://llm.lishuyu.app/llm/hub/v1/snapshot` (one request per refresh) instead of using their upstream keys, and reports Claude, Codex, GLM readings plus OpenCode and DeepSeek forecasts to `POST /v1/report`.
- With a gateway link, DeepSeek and OpenCode are switched on once (later toggles are kept) and Settings says "Provided by your gateway" instead of asking for a key; report failures only log and cool down for 5 minutes.
- iPhone pairing defaults to the gateway (`https://llm.lishuyu.app/llm/hub`, name `llmgateway`).
- With a gateway link, Claude, Codex and GLM use the gateway's reading while it is good and under 30 minutes old (phm reads Claude and Codex with logins of its own, the Worker reads GLM), and read locally otherwise. So the Mac's credentials are the automatic fallback, and these readings no longer need the Mac.
- GLM is switched on once when the gateway starts reading it (later toggles are kept); Settings says the gateway's reading comes first.
- Settings sync through iCloud: one settings record, and the copy changed most recently wins on every Mac.
- Raw samples sync through iCloud: each Mac sends its 90 days of samples in pieces that fit the record limit, and takes back the points the other Macs sampled, so both Macs chart the same history.
- API keys, the hub token and the gateway link sync through iCloud Keychain, so a second Mac needs no re-entry.

### Changed
- Every app and widget uses CloudKit's Production environment, the only one Developer ID builds may use, so release builds, source builds, the iPhone and the Watch share one database; the Macs fill it again on their next refreshes.
- The Mac app and its widget are built with the hardened runtime (required for notarization).
- General → About shows the build number next to the version.
- `scripts/install.sh` installs to `$QUOTAPULSE_INSTALL_DIR` (default `~/Applications`), finds xcodegen in `/opt/homebrew/bin` when it is not on PATH, stops when it has neither xcodegen nor a generated project, and logs which commit it builds.
- `ProviderID` is a string struct instead of an enum; JSON is unchanged, including the array form of `[ProviderID: …]` in settings, and ids from outside are checked with `ProviderID(validating:)`.
- A provider is one `UsageProvider` with a `ProviderDescriptor` (id, info, default on/off, API key or not) plus a line in `ProviderRegistry`; Grok Bot's look lives only in `GrokBotProvider.swift`.
- Settings store only the providers someone toggled; the rest follow their descriptor's default, and keys for providers this Mac can't read are kept.
- One unreadable provider record in iCloud no longer hides the others.
- A Mac with nothing to read for a provider (Grok Bot not installed, no key) no longer writes that provider to iCloud, so it can't overwrite the other Mac's reading.
- `HubClient` keeps the path of the hub URL (`…/llm/hub` + `/v1/snapshot`), so a hub behind a path prefix works; plain `http://host:48422` is unchanged.
- Device log upload is skipped for a hub behind a path prefix (the gateway has no telemetry route) instead of failing on every refresh.
- Removing `gateway.json` restores the old behaviour: upstream keys, `opencode/auth.json`, nothing reported.
- Reports to the gateway say `source: "mac"`, and a reading the gateway gave this Mac goes back as forecasts alone.
- `gateway.json` on the Mac is a 0600 copy of the keychain gateway link; a file with no keychain copy is imported on first run.
- iCloud records are per provider (schema 2). iPhone, Watch and widgets built before this change read the old `snapshot` record, which is no longer written, so update them together with the Mac app.

### Fixed
- Claude 20x tier (`default_claude_max_20x`) is labelled "Ultra".
- The Mac app's own text (settings, menus, the menu-bar panel) appears in Chinese on a Chinese system: `L()` looks keys up in QuotaUI's catalog, which now also carries the app and widget keys.
- The macOS menu-bar dropdown showed only its header and footer (no provider numbers) because its scrolling card stack collapsed; it is now a plain compact column: one group per provider, one line per window with used percent and reset countdown, plus balance and extra usage. The header keeps "updated …" and refresh, and loading, empty and error states each read as one line instead of a blank menu.
- Two Macs on one iCloud account no longer erase each other's data: iCloud holds one record per provider (`provider.<id>`) and per-provider history (`history.<id>`), so a Mac without a gateway no longer wipes OpenCode and DeepSeek, and history from two Macs is merged.
- Deleting history cuts it off in iCloud with `clearedAt`, so another Mac's copy can't bring it back.
- Samples from two Macs are merged by provider, window and second, so a point both Macs took counts once, and a `balance` window of two providers stays separate.

## [0.3.1] - 2026-11-06

### Fixed
- Claude 20x tier (`default_claude_max_20x`) is labelled "Ultra".
- DeepSeek showed `$0.00` when the API listed an empty USD wallet ahead of the funded one: the balance now comes from the fullest wallet in `balance_infos`, and every wallet is logged.

## [0.3.0] - 2026-11-05

### Changed
- iCloud sync: the Mac publishes its snapshot and 7 days of history to a private CloudKit database, and iPhone, Apple Watch and their widgets read it from any network with nothing to pair.
- macOS: **Hub & Devices → iCloud** shows account, last publish and errors, turns sync off and deletes the stored data; the menu panel shows an iCloud status icon.
- iOS: silent push on every publish; the app opens straight to Home, with empty states for "Waiting for your Mac" and "Sign in to iCloud".
- iPhone and Watch show a banner when the newest snapshot is over 30 minutes old, since a Mac that stopped publishing produces no error, and retry every 30 seconds while open after an iCloud error.
- `iCloud account ID` (short hash) on Mac and iPhone to spot devices on different accounts.
- 54 unit tests for payloads, down-sampled history, publishing, source selection, widget refresh, settings migration and the entitlement check.

### Changed
- The hub is now optional for iPhone and Watch: QR pairing moved under Settings → Direct connection, and a paired hub is asked only when the iCloud copy is over 20 minutes old. Local scripts and device-log upload keep using it.
- macOS app uses Automatic signing because CloudKit needs a provisioning profile; `scripts/install.sh` passes `-allowProvisioningUpdates -allowProvisioningDeviceRegistration`. The hub token, API keys and data folder are unchanged.

### Fixed
- Claude 20x tier (`default_claude_max_20x`) is labelled "Ultra".
- Claude plan labels no longer depend on the `default_claude_` prefix, so renamed tiers such as `default_claude_ultra_10x` read "Ultra 10x".
- `gen-strings.py` failed on 4 missing translations left over from the `wholeDays` change.
- `ClaudeParsing.parsesKnownWindowsAndLimits` started failing on 2026-10-20: `ProviderSnapshot.primaryWindow` evaluated utilization at the real wall clock, so once the fixture's `seven_day` reset date passed both windows read 0 % and the first one won. Added `primaryWindow(now:)`; the tests pass their fixed clock.

## [0.2.1] - 2026-10-20

### Fixed
- Claude 20x tier (`default_claude_max_20x`) is labelled "Ultra".
- macOS app crashed (`EXC_BREAKPOINT`, "Double value cannot be converted to Int") when the History tab showed a balance that had stopped moving, e.g. Codex credits after a top-up. The least-squares slope of a flat series is rounding noise (~1e-26/s), which became a "days remaining" of ~1e25. A balance now counts as spending only when the fitted line falls by more than 0.01 over the observed span, and every days-left label goes through the clamped `QuotaFormat.wholeDays`.
- `scripts/install.sh` swallowed a failed `xcodebuild` (`| grep … || true`) and went on to delete the installed app and copy an incomplete bundle over it. It now stops on a failed build, leaves the installed app untouched, and points at `security unlock-keychain` when codesign fails with `errSecInternalComponent` (typical over SSH).

## [0.2.0] - 2026-10-16

### Changed
- Reset semantics per provider (`UsageWindow.resetSemantics`): Claude windows roll from the first request and read "Fresh · next window starts on first request" once expired; Codex windows roll forward by their fixed cadence. Forecast, pace and countdowns follow the semantics (6 new tests).
- macOS: first launch opens the main window with a dismissible "QuotaPulse lives in the menu bar" tip; "Show in Dock" toggle (General); `quotapulse://open?section=…` deep links.
- Codex: credits balance shown as credits (not dollars). When `secondary_window` is null the missing 5-hour row is kept as a grey `.notReported` placeholder ("Not reported by Codex API (known bug)") on Plus/Team/Business and fills in automatically once the API returns it; on Pro, which has no 5-hour window, it is `.notApplicable` and hidden. Forecast and pace only run on reported windows. Claude `limits[]` kinds `session` / `weekly_all` / `weekly_scoped` parsed without duplicates.
- Simulator automation hooks (`QUOTAPULSE_PAIRING_URL`, `QUOTAPULSE_START_ROUTE=provider/<id>|settings`) and a `QuotaPulseUITests` target that adds the widget to the simulator home screen through the real gallery.
- Verified on iPhone 17 / iOS 27.0 and iPhone 15 Plus / iOS 26.5 + 27.0 (393 pt and 430 pt widths, Dynamic Type XXL, dark mode).

- Telemetry: `FileLogger` (JSON Lines, daily files, 10 MB cap, background queue, upload cursor) on iOS and watchOS records pairing, hub fetches (latency/status/sample counts), background refresh scheduling and runs, WatchConnectivity transfers, widget reloads and forecast summaries; MetricKit crash/hang payloads are stored under `Documents/Diagnostics`. Devices push pending lines to the hub (`POST /v1/telemetry`, bearer token) on every refresh; the Mac keeps them under `telemetry/<device>/YYYY-MM-DD.log` and lists devices (heartbeat, version, last error, Reveal in Finder) under Hub & Devices. iOS Settings → Diagnostics shows the state and exports a zip through the share sheet; `UIFileSharingEnabled` exposes the logs in Files.

### Fixed
- Claude 20x tier (`default_claude_max_20x`) is labelled "Ultra".
- macOS widget never appeared in the widget gallery: chronod refuses unsandboxed extensions ("Extension is not entitled to run in the App Sandbox"). The widget is now sandboxed and both app and widget share the team-prefixed App Group `88U7V98QAC.app.lishuyu.quotapulse`; data moved from Application Support to the group container (migrated automatically). `scripts/install.sh` registers the extension with `lsregister` / `pluginkit` and verifies it.

## [0.1.0] - 2026-10-16

### Changed
- `QuotaCore` Swift package: provider protocol with Claude (Claude Code OAuth, Keychain/file credentials), OpenAI Codex (auth.json + token refresh with write-back), DeepSeek balance, OpenCode Zen/Go usage and z.ai / BigModel coding-plan quota; lenient JSON parsing with fixtures.
- Burn-rate forecasting (`ForecastEngine`): per-window least-squares rate, projected usage at reset, exhaustion time, pace vs. linear budget; balance burn per day and days remaining; automatic cycle detection across resets and top-ups.
- Sample history store with retention, per-provider exponential backoff (429 / transient), settings persistence, and the `QuotaEngine` actor that orchestrates polling.
- Hub protocol: `GET /v1/health|snapshot|history` behind a bearer token, `quotapulse://pair` QR payload, `HubClient`, and a Network.framework `HubServer`.
- `QuotaUI` package: provider cards, animated rings/bars, sparklines, Swift Charts history, widget/complication views, en + zh-Hans string catalogs.
- macOS menu-bar app (ring + percent glyph, instant panel from cached snapshot), main window (Overview, History, Providers, Hub & Devices with QR pairing, Alerts, General), launch-at-login, threshold notifications (opt-in), desktop widgets (small/medium/large with provider picker).
- iOS app: QR/manual pairing, provider list and detail charts, background refresh, home/lock-screen widgets, WatchConnectivity push.
- watchOS app with list/detail and accessory complications (circular, corner, rectangular, inline); direct hub fetch with iPhone fallback.
- 35 unit tests (`swift test`), xcodegen project spec, icon generator, localization generator, install script.
