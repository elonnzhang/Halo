# Halo storage reference

Where Halo writes on disk and how to wipe it. All paths assume the current user.

## User defaults

`~/Library/Preferences/com.halo.launcher.plist`, written via `UserDefaults`.

| Key | Type | What it holds |
|---|---|---|
| `halo.prefs.slotCount` | Int | Active profile's slot count (4 / 6 / 8 / 10 / 12); mirrored from the active profile for backwards compatibility (source of truth is always `halo.prefs.profiles.v1`) |
| `halo.prefs.frequencyProfile` | String | Active profile's ranking strategy (`mfuOnly` / `balanced` / `mruOnly`); mirrored from the active profile for backwards compatibility (source of truth is always `halo.prefs.profiles.v1`) |
| `halo.prefs.summonPosition` | String | `mouse` or `center` |
| `halo.prefs.hotkey.keyCode` | Int | Primary hotkey key code (default `49` = Space) |
| `halo.prefs.hotkey.mods` | Int | Primary hotkey modifier bitmask (default `⌘⌥`) |
| `halo.prefs.cmdDoubleTapGap` | Double | Double-tap window, seconds (`0.15–0.50`, default `0.30`) |
| `halo.prefs.cmdHoldDuration` | Double | **Legacy (migration only):** old long-press duration (`0.5–3.0`, default `1.5`), no longer surfaced in UI |
| `halo.prefs.autostart` | Bool | Launch Halo at login (`SMAppService.mainApp` Login Item) |
| `halo.prefs.languageOverride` | String? | `nil` = follow system, or `"en"` / `"zh-Hans"` |
| `AppleLanguages` | [String] | Mirrored from `languageOverride` so Foundation picks up the override on next launch |
| `halo.prefs.appearanceMode` | String | App-wide theme override (`system` / `light` / `dark`, default `system`) |
| `halo.prefs.soundEffectsEnabled` | Bool | Master switch for summon / slide / commit system sound effects (default `true`) |
| `halo.prefs.hapticFeedbackEnabled` | Bool | Master switch for Force Touch trackpad haptics (slot ticks, Action Arc toggle, commit, ALL boundary bumps; default `true`) |
| `halo.prefs.directionalBeamEnabled` | Bool | Project a soft identity-colour light beam from the hub toward the hovered slot (default `true`) |
| `halo.prefs.alwaysShowSlotLabels` | Bool | Keep compact app name labels visible around the wheel without hovering (default `false`) |
| `halo.prefs.largeSlotNumbers` | Bool | Enlarge `1–9` shortcut numbers on the outer rim for faster scanning (default `false`) |
| `halo.prefs.highContrastWheel` | Bool | Higher-contrast disc backing, crisp borders, and stronger typography (default `false`; also follows macOS Increase Contrast) |
| `halo.prefs.presenterModeEnabled` | Bool | Temporary Presenter Mode boost for screen recordings/demos; elevates `effectiveAlwaysShowSlotLabels`, `effectiveLargeSlotNumbers`, and `effectiveDirectionalBeamEnabled` without overwriting stored preferences (default `false`) |
| `halo.prefs.doubleTapTrigger` | String | Auxiliary double-tap key (`leftOption` / `rightOption` / `command` / `control` / `middleMouse`, default `command`) |
| `halo.prefs.scrollToSwitch` | Bool | Scroll-wheel cycles highlighted slot (default `true`) |
| `halo.prefs.numberKeyCommit` | Bool | Digit keys `1–9 0 - =` commit a slot directly (default `true`) |
| `halo.prefs.highlightFrontmostOnSummon` | Bool | First scroll-tick lands on the previous frontmost app's slot (default `true`) |
| `halo.prefs.showAllProfile` | Bool | Show the built-in ALL pill that opens the honeycomb grid (default `false`) |
| `halo.prefs.layout.hudDiameter` | Double | Halo outer diameter, 280–440 pt (default `380`; key retains legacy `hudDiameter` suffix) |
| `halo.prefs.layout.iconSize` | Double | Slot icon size, 36–64 pt (default `48`) |
| `halo.prefs.layout.iconRadius` | Double | Icon-to-center distance (clamped to `iconRadiusBounds`) |
| `halo.prefs.layout.panelScale` | Double | Renderer-time uniform scale, 0.80–1.50× (default `1.0`) |
| `halo.prefs.allNew.tilt` | Double | ALL grid lens edge tilt in degrees (`0–60`, default `27`) |
| `halo.prefs.allNew.ellipseAuto` | Bool | Match ALL grid lens ellipse ratio to screen aspect ratio (default `true`) |
| `halo.prefs.allNew.ellipseRatio` | Double | Manual ALL grid lens long:short axis ratio (`1.00–2.20`, default `1.60`) |
| `halo.prefs.allNew.rimFade` | Double | ALL grid lens edge fade depth (`0.0–0.8`, default `0.36`) |
| `halo.prefs.backdropOpacity` | Double | Theme & ALL backdrop opacity (`0.20–1.00`, default `0.78`) |
| `halo.prefs.profiles.v1` | Data (JSON) | `[BindingProfile]` — named profiles owning per-profile pins, overflow pins, identity overrides, slot count, `slotSource` (`usageAndPins` / `runningDockApps`), ambient tint, frequency ranking, auto-switch trigger bundle IDs, `displayTrigger` (`any` / `builtInOnly` / `externalDisplay`, defaults to `any` on decode), and `spatialMemoryMode` (`Bool`, defaults to `false` on decode; keeps unpinned slots empty instead of auto-filling by usage) |
| `halo.prefs.activeProfileID` | String (UUID) | Currently active `BindingProfile.id` |
| `halo.prefs.autoSwitchProfile` | Bool | Master toggle for automatic profile switching when a trigger app becomes frontmost (default `true`) |
| `halo.prefs.profilesFrequencyMigrated.v1` | Bool | **Migration sentinel:** records that legacy global `halo.prefs.frequencyProfile` was backfilled once into existing profiles |
| `halo.prefs.dockDefaultPresetSeeded.v1` | Bool | **Migration sentinel:** one-time sentinel recording that the initial Dock preset was seeded on first launch without clobbering existing user pins |
| `halo.prefs.pinnedSlots.v1` | Data (JSON) | **Legacy (migration only):** `[String?]` — v1.0 pinned slots, read exclusively by `migrateLegacyKeysIntoDefaultProfile()` |
| `halo.prefs.overflowPins.v1` | Data (JSON) | **Legacy (migration only):** `[String]` — v1.0 overflow pins, read exclusively by `migrateLegacyKeysIntoDefaultProfile()` |
| `halo.prefs.identityOverride.v1` | Data (JSON) | **Legacy (migration only):** `{ entries: { bundleID → OKLCH } }` — v1.0 identity colour overrides, read exclusively by `migrateLegacyKeysIntoDefaultProfile()` |
| `halo.prefs.whitelist.v1` | Data (JSON) | `[String]` — bundle IDs where Halo's triggers are suppressed |
| `halo.prefs.actionBindings.v1` | Data (JSON) | `{ bundleID → [HaloAction] }` — per-app Action Arc custom actions |
| `halo.usage.v1` | Data (JSON) | Rolling 7-day activation log encoded deterministically with sorted keys/entries, pruned on every write (`UsageStore`) |
| `halo.practice.stats.v1` | Data (JSON) | Per-mode on-device Practice Arena personal bests (`bestMedianReactionMs`, `bestSingleReactionMs`, `bestAccuracy`, `bestStreak`, `completedRuns`, `lastPlayedAt`) and a 12-run FIFO ring buffer of positive median reaction times (`recentMedianMs`) for the summary sparkline (`PracticeStatsStore`) |
| `halo.welcome.shown` | Bool | First-launch welcome overlay seen (`WelcomeWindowController`) |
| `halo.onboarding.shown` | Bool | First-summon Halo tip seen (`OnboardingOverlay`) |

> Note: `AppPreferences+Layout` caches the four `halo.prefs.layout.*` keys (`hudDiameter`, `iconSize`, `iconRadius`, `panelScale`) in memory with write-through persistence to `UserDefaults` (and automatic invalidation on external `UserDefaults.didChangeNotification` updates) to avoid repeated defaults lookups on render/hit-test hot paths; the on-disk storage schema is unchanged.

## Halo Studio

Applied themes live in `~/Library/Application Support/com.halo.launcher/Studio/themes/` under the profile UUID. Sanitized images live in the sibling `assets/` directory, and both deleted-profile `<UUID>.json` files and orphaned PNGs not referenced by any live saved profile theme or active Studio draft/undo history are pruned automatically after saving or deleting a profile via `StudioAssetCleaner` (fail-closed if any live theme file cannot be read). Theme JSON and sanitized PNG writes go through `StudioAssetCleaner.writePrivateAtomic`, which enforces `0700` directory permissions on an `O_NOFOLLOW` descriptor, writes a `0600` sibling temporary file (`O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC`), rejects symlink or non-regular destinations, and publishes atomically via `renameat`. `StudioAssetCleaner` opens `themes/` and `assets/` with `O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK`, enumerates directory entries directly from the open descriptor (without skipping hidden files, so `UF_HIDDEN`-flagged live themes are preserved together with their referenced PNGs), and performs descriptor-bound bounded `openat`, `fstatat(..., AT_SYMLINK_NOFOLLOW)`, and `unlinkat` reads and removals to eliminate path-swap TOCTOU hazards. Stored theme and image disk reads open atomically with `O_RDONLY | O_NOFOLLOW | O_NONBLOCK` + `fstat(S_IFREG)` and bounded byte caps, re-verifying decoded pixel dimensions (`<= 64` million pixels) before rasterization and promoting hits in the bounded LRU image cache. PNG, JPEG and WebP imports are limited to 20 MiB and 64 million pixels, with the stored image scaled to at most 2048 px on its longest side. A shared `.halotheme` uses slot references and only includes embedded images when explicitly selected.

## `.haloprofile` transfers

Exporting a profile writes a local, versioned JSON file containing profile pins, overflow pins, slot count, `slotSource`, ambient tint, frequency profile, identity overrides, trigger bundle IDs, `displayTrigger`, `spatialMemoryMode`, and privacy-sanitized `customActions` (collapses `~` home prefixes, drops raw `/Users/` paths, shares `.openFolder` path-syntax validation—requiring absolute `/` or `~`/`~/` paths without ASCII control characters and rejecting relative paths or `~otheruser`, while on-disk plain-directory checks blocking files, scripts, `.app`/package bundles, and dangling symlinks are enforced identically at runtime and by `ConfigDoctor`—and shares `.openURL` control-character and dangerous-scheme blocking for `file:`, `javascript:`, `data:`, `vbscript:`, `blob:`, `about:`, and `applescript:` across the Action Editor, runtime execution, `ConfigDoctor`, and `.haloprofile` export/import; never exports or imports AppleScript payloads, and merges non-destructively on import without overwriting existing local actions). Usage history and local paths are never included. Importing a `.haloprofile` reads regular files non-blockingly with a 5 MiB size limit before decoding.

The `halo.studio.` defaults keys hold the chosen tool, executable paths and local model selections. Prompts, raw model output and undo history stay out of Halo preferences and logs. Codex uses local Ollama over loopback. Tool detection and image generation run without network access. Older sd-cli builds may receive the image prompt in their process arguments.

## Diagnostic log

`~/Library/Logs/Halo/`:

| File | Contents |
|---|---|
| `halo.log` | Plain-text activity log. ISO-8601 timestamp + category + message — hotkey registrations, summon / commit / cancel, switcher results, identity-colour extraction, settings mutations. Includes bundle identifiers of the apps you switch to. No app contents, keystrokes, window titles, or screenshots. |
| `halo.log.1` | Rotated previous file (rolls over at 5 MB). |

`HALO_LOG_DIR=<dir>` in the launch environment writes both files to `<dir>` instead; `make smoke` uses this so test runs stay out of your log. Live log appends (`HaloLog`/`LogFile`) open `halo.log` atomically with `O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC` (`0600`, tightening pre-existing regular log files via `fchmod`), rotate atomically via POSIX `rename` (`S_IFREG`-verified), and collapse ASCII/Unicode line breaks (`\r`/`\n`/VT/FF/NEL/LS/PS) to spaces so every entry stays single-line. Both log export (`DiagnosticLog.export`, capped at 6 MiB per log file, run off the main actor, and written atomically via an `O_CREAT | O_EXCL | O_NOFOLLOW` `0600` temp file published without overwriting existing files—appending `-2.log`, `-3.log`, … on same-second collisions) and in-app tail reading (`DiagnosticLogParser.readTail`) open files atomically with `O_NOFOLLOW | O_NONBLOCK` + `fstat(S_IFREG)` so symlinks and non-regular files fail closed. When reading from a non-zero offset, `DiagnosticLogParser.readTail` aligns the tail window at the byte level (advancing past the first `0x0A` newline or skipping leading UTF-8 continuation bytes `0x80–0xBF`) before decoding UTF-8 so multi-byte characters are never split across chunk boundaries.

### Anonymous debug snapshot (`DebugSessionSnapshot`)

From the diagnostic viewer (**Export Debug Snapshot…**), Halo can export a local JSON file (`halo-debug-snapshot.json`, `schemaVersion = 1`) via `NSSavePanel` to help reproduce layout, ranking, or profile-switching issues without sharing private data:

- **Anonymized by default (`anonymized: true`)**: every real bundle ID is stably mapped in first-seen order to an opaque token (`app-01`, `app-02`, …) shared consistently across profiles and the 7-day usage summary; profile names are replaced by generic labels (`Profile 1`, …).
- **Safe structural metadata only**: records Halo/macOS version, profile topology (`slotCount`, `slotSource`, `frequencyProfile`, `displayTrigger`, tokenized `pinnedSlots`, and counts of overflow pins / trigger apps / custom actions), top-30 7-day usage entries with coarse recency buckets (`<1h`, `<24h`, `<7d`, `>=7d`), and sanitized non-sensitive settings encoded deterministically with sorted keys.
- **Zero sensitive leakage**: never includes real bundle IDs, app or profile names, folder paths, URLs, AppleScript/shortcut payloads, window titles, or exact activation timestamps. Written strictly to the user-selected local path and never transmitted over the network.

## Login Item (`SMAppService`)

**Launch Halo at login** uses Apple's macOS 13+ `SMAppService.mainApp` API (via `LoginItemManager.apply(enabled:)`), registering Halo as a native macOS Login Item rather than writing a plist to `~/Library/LaunchAgents/`.

- **Live status sync & recovery:** **Settings → System** syncs the toggle against `SMAppService.mainApp.status` whenever the tab opens or the window regains key focus (reflecting external changes made in macOS System Settings). If registration or unregistration fails, the toggle rolls back to the real system state and displays a warning toast; if macOS reports `.requiresApproval`, an inline warning with an **Open Login Items…** button opens System Settings → General → Login Items directly.
- **Disable:** toggle **Launch Halo at login** off in **Settings → System**, or disable Halo in macOS **System Settings → General → Login Items & Extensions**.
- **Legacy v1.0–v1.2 cleanup:** earlier releases wrote a LaunchAgent plist at `~/Library/LaunchAgents/com.halo.launcher.plist`. If you upgraded from v1.0–v1.2 with autostart enabled, remove any leftover plist with `rm -f ~/Library/LaunchAgents/com.halo.launcher.plist`.

## What is NOT recorded

- Keystrokes outside Halo's own hotkey monitor
- Window titles or document names
- Screen contents, screenshots, accessibility-tree data
- Network traffic or CLI session history
- Timing or duration in an app — only the moment of activation

## Reset to first-launch state

Leaves slot count / hotkey / language / autostart untouched; wipes onboarding flags, usage log, pins, overrides, diagnostic log.

```sh
killall Halo
defaults delete com.halo.launcher halo.welcome.shown
defaults delete com.halo.launcher halo.onboarding.shown
defaults delete com.halo.launcher halo.usage.v1
defaults delete com.halo.launcher halo.prefs.profiles.v1
defaults delete com.halo.launcher halo.prefs.activeProfileID
defaults delete com.halo.launcher halo.prefs.pinnedSlots.v1
defaults delete com.halo.launcher halo.prefs.overflowPins.v1
defaults delete com.halo.launcher halo.prefs.identityOverride.v1
rm -f ~/Library/Logs/Halo/halo.log ~/Library/Logs/Halo/halo.log.1
open /Applications/Halo.app
```

## Full uninstall

First turn off **Launch Halo at login** in Settings (or remove Halo in macOS **System Settings → General → Login Items & Extensions**), then run:

```sh
killall Halo
rm -rf /Applications/Halo.app
defaults delete com.halo.launcher
rm -rf ~/Library/Application\ Support/com.halo.launcher
rm -rf ~/Library/Logs/Halo
rm -f  ~/Library/LaunchAgents/com.halo.launcher.plist  # legacy v1.0–v1.2 cleanup, if present
```

## Live log inspection

```sh
tail -F ~/Library/Logs/Halo/halo.log
log stream --predicate 'subsystem == "com.halo.launcher"' --level debug
```

**Settings → System → Diagnostics → Export…** bundles `halo.log` + `halo.log.1` plus a header (Halo version, macOS version, hardware model, and log path) into a `0600` file at `~/Downloads/Halo-diagnostic-<timestamp>.log` (atomically incrementing to `-2.log`, `-3.log`, … on collision so existing exports are never overwritten) for sharing on a bug report. The exported header redacts the local home directory prefix to `~` via `DiagnosticLog.redactedPath` so `/Users/<username>/…` is never exposed, and Halo records only the exported filename in its own activity log rather than the full destination path.

## Perf instrumentation

Halo ships with an `OSSignposter`-based perf layer (`HaloCore/PerfSignpost.swift`) under the `com.halo.launcher / perf` category. Always emits signposts (zero-cost when nobody is recording). Set `HALO_PERF_LOG=1` in the launch environment to also write ms-precision timings to `halo.log`:

```sh
HALO_PERF_LOG=1 /Applications/Halo.app/Contents/MacOS/Halo
```

Measured sites:
- Events (`PerfSignpost.event`): `process.start` (`main.swift`).
- Intervals (`PerfSignpost.measure`): `applicationDidFinishLaunching`, `activation`, `applyPreferences`, `refreshSlots`, `enterGridMode`, `grid.running` (`AppDelegate.swift`); `grid.order`, `grid.panel` (`GridModeController.swift`); `studio.backdrop` (`HaloWindow.swift`); `Studio.botanicalWheel` (`StudioBotanicalWheel.swift`); `DCE.extract` (`DominantColorExtractor.swift`); `GridState.scanInstalledApps`, `GridState.decodeIconBatch` (`GridState.swift`); `lensSync`, `lensProject` (`HoneycombLensView.swift`); `constellation.layout` (`AppConstellationView.swift`).
