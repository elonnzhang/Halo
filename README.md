# Halo

A radial app launcher for macOS, inspired by the colour-wheel mechanic of the puzzle game *Hue*. Switch between your most-used apps with a single gesture: press the hotkey, point a direction, release.

Single, self-contained macOS app. **No Accessibility permission** required for the core switching loop.

[中文 README](README_zh.md) · [CHANGELOG](CHANGELOG.md)

![Halo](./attachment/halo.png)
![Halo](./attachment/launcher.png)
## Status

**v1.4.0** (2027-01-01) — Reliability, visual polish, and international-input hardening across the entire launcher (3,069 automated tests): end-to-end case-insensitive Bundle ID parity across Wheel, ALL Launchpad, Action Arc, Practice Arena, Halo Studio, Settings, Config Doctor, and `.haloprofile` import/export; hold-to-summon `⇧` stripping on ALL scroll/zoom and full international keyboard support (JIS, Swiss, German QWERTZ, French AZERTY, Czech, Dvorak, Numpad, ISO `§`); title-tracked & proximity-matched Action Arc window switching with commit guards; WCAG AA/AAA Share Card & Reduce Transparency material upgrades; perceptual OKLCH Studio Theme Forge gamut mapping, net-diff layer reporting, and glitch-free Undo/Redo; plus watchOS Launchpad ALL grid, Halo Studio, auto-switch profiles, Practice Arena, Config Doctor, [PermissionFlow](https://github.com/jaywcjlove/PermissionFlow) Accessibility guide, macOS 13+ floor, and full Liquid Glass on macOS 26.

## Install

Requires **macOS 13 (Ventura) or later**. Universal binary (Apple Silicon + Intel). Liquid Glass surfaces light up on macOS 26 (Tahoe); older macOS falls back to `NSVisualEffectView` with the same recipe.

### Homebrew

```sh
brew install --cask elonnzhang/tap/halo
```

*(Ad-hoc signed build: if macOS Gatekeeper blocks first launch, pass `--no-quarantine` or run `xattr -dr com.apple.quarantine /Applications/Halo.app`.)*

### Build from source

```sh
make install           # release build + ad-hoc sign + copy into /Applications
open /Applications/Halo.app
```

Or build a redistributable zip:

```sh
make dist              # produces dist/Halo-vX.Y.Z.zip (version from Info.plist)
```

## Use

### Wheel (layer 1)

1. Press **`⌘ ⌥ Space`** (or double-tap your configured trigger — ⌥L / ⌥R / ⌘ / ⌃ / Mouse 3).
2. Move the cursor — or press an arrow / digit key — to highlight a slot.
3. Release the hotkey — or click / press `Return` — to switch. `ESC` cancels.

A fresh install starts on the live **Running Dock Apps** default profile, mirroring your open Dock apps and automatically expanding into 2–3 concentric rings (up to 36 slots) whenever more than 12 apps are open. Background icon warmup pre-populates the shared icon cache to keep summons snappy, and ambient mist rendering (`SoftMistHaloView`) pauses automatically when Halo is hidden, in ALL, or inactive. Press `⌘P` on a highlighted slot for true in-place pinning without dismissing the wheel; cold-launched apps hold a brief `.committing` dwell lock for crisp feedback, and re-summoning (including race-free ALL → Wheel re-summons) preserves your prior frontmost-app context. Clicking Halo's own secondary windows or opening Settings, Halo Studio, Practice Arena, Welcome, or Launch Scene cleanly dismisses an active Wheel or ALL without stealing focus; Wheel and ALL safely pass through system shortcuts (`⌃Space` for IME switching, `⌘Space`, `⌥Space`, modified `Return`/`Enter`, and `⌃←`/`⌃→` for Spaces); and failed commits, cold launches, Action Arc actions, or window raises restore the prior frontmost app instead of stranding Halo frontmost. Multi-display summons use inclusive screen-edge routing (centering within the cursor screen's `visibleFrame`), and screen lock, display sleep, or Fast User Switching automatically dismisses Halo and resets trigger hold state. Wheel slots and Action Arc chips expose full VoiceOver activation and selection actions, and High Contrast strengthens empty-slot outlines, app monograms, and `+` marks. Switch to or create a frequency-sorted profile to fill the top **N** slots (4 / 6 / 8 / 10 / 12, directly selectable via `1`–`9`, `0`, `-`, `=`) from your 7-day activation frequency (MFU / Balanced / MRU) plus pinned slots. Pin apps to slots, change slot sources, or override identity colours under Settings → Apps & Profiles.

### Action Arc (layer 2)

While the wheel is summoned, tap **⇧** or right-click to fan out chips around the slot under the cursor: **Quit · Fullscreen · Hide** plus up to **3 custom actions** per app. Hover a chip and release the trigger — or press **`1`–`6`** — to run it (stepping slots via keyboard or scroll wheel clears any stale hovered chip); click anywhere else to dismiss. Custom actions support Accessibility-free **Open Folder** (sharing absolute/`~`/`~/` path-syntax validation without ASCII control characters or `~otheruser` across the Action Editor, runtime, Config Doctor, and `.haloprofile` transfers, with identical on-disk plain-directory verification at runtime and in Config Doctor blocking files, scripts, `.app`/package bundles, and dangling symlinks) and **Open URL** (web links & app deep links, blocking control characters and dangerous schemes `file:`, `javascript:`, `data:`, `vbscript:`, `blob:`, `about:` across the Action Editor, runtime execution, Config Doctor, and `.haloprofile` export/import), **Run Shortcut**, **AppleScript**, and **Keyboard Shortcut**, edited under Settings → Actions.

Fullscreen / keyboard-shortcut chips require Accessibility; the chip dims with a yellow indicator until granted. When Accessibility is already granted and the target app has multiple windows, Action Arc also shows compact glass window capsules beside the arc — click one or step with **`↑`/`↓`** and press **`Return`** (or release the trigger) to raise a specific window directly (titles stay transient in memory and are never logged). The rest of Halo stays AX-free.

### ALL grid (layer 0)

A full-screen watchOS-style honeycomb of every installed app, for when the wheel's top-N isn't enough.

- **Enter** — Tab to the ALL profile while the wheel is up, or click the honeycomb pill at the top of the wheel.
- **Search** — start typing. Fuzzy and acronym matching across app name and bundle ID (`⌘⌫` clears the query); matched apps reflow into a compact cluster on the central plateau.
- **Navigate** — hover selects an app in place; arrow keys step through neighbouring cells and pan the selection into view.
- **Launch** — `Return` / `Space` / click. Releasing the summon trigger keeps ALL open.
- **Curate & manage in place** — press `⌘P` on the wheel or in ALL to pin/unpin the highlighted app in the active profile in place, `⌘L` (or the **Running** pill) in ALL to filter to currently running apps only, `⌘R` in ALL to reveal it in Finder, `⌘Q` in ALL to quit a running app while staying in ALL, or right-click any app in ALL to pin/unpin, reveal in Finder, suppress/resume Halo, or quit. The shrink-to-fit head-truncated search pill shows a live `matched / total` counter as you type or filter while keeping the **Running** filter pill visible.
- **Pan & zoom** — two-finger trackpad scroll or drag for free inertial panning with rubber-band edge bounce; pinch on the trackpad, scroll a mouse wheel, or press layout-aware `⌘+` / `⌘-` / `⌘0` (supporting international layouts including AZERTY, QWERTZ, Dvorak, JIS, Numpad, Cyrillic, and Pinyin IME) for continuous Digital Crown zoom anchored at the cursor. Micro-labels truncate cleanly to fit, High Contrast strengthens micro-label, capsule, and empty-state legibility, and VoiceOver announces combined `"Running, Pinned"` status alongside all ALL entry, filter, and search transitions.
- **Cancel** — two-stage `ESC` (first `ESC` clears an active search query; second `ESC` dismisses ALL).

Apps are ranked by usage (most-used near the centre) and rendered through a curved-bezel watchOS plateau lens (adapted from [onevra](https://github.com/oneo-me/onevra)'s `honeycomb.go`, MIT): icons across the central plateau stay full-sized and crisp, while those entering the curved bezel scale smoothly down, tuck inward, and fade toward the viewport edge. Tune the bezel curvature, viewport bounds, and edge fade under Settings → Appearance → ALL grid; toggle the ALL pill under Settings → Apps & Profiles → Show ALL.

### Menu bar

Click the menu-bar item for keyboard-less **Summon Halo (`<shortcut>`)** showing your live summon chord, active-profile switching (`Profile · <Name>`), one-click **Launch Scene**, quick **Presenter mode** toggle, focus-aware app exclusion, quick-launch **Halo Studio…** and **Practice Mode…**, or Settings.

## Settings (menu bar → Settings…)

The sidebar opens seven pages directly (also reachable via layout-aware `⌘1`–`⌘7` across international keyboards, plus global `⌘/` to open the Keyboard Shortcuts reference sheet). Settings, Halo Studio, Practice Arena, and Pin Picker automatically fit and clamp to the cursor display's `visibleFrame` across multi-display and compact screens—and live re-clamp on display topology or resolution changes while preserving edge-snapped/tiled placement and restoring each window's default minimum size on larger displays (Settings starts at 960 × 760 and resizes down to 900 × 640)—while the borderless Welcome overlay routes to the cursor display via `SecondaryWindowPlacement` (full `screen.frame`).

- **Controls** — set the summon hotkey (recording pauses both the global Carbon hotkey and double-tap monitor and resumes on completion, cancel, window deactivation, or close; shows non-blocking system shortcut conflict advisories plus an inline registration-failure warning with Reset retry), position and double-tap timing, choose how to navigate the wheel, or open the active profile. Escape cancels hotkey recording.
- **Appearance** — adjust the theme, backdrop opacity, sound & haptic feedback, directional light beam, readability options (including **Presenter mode** for demos/screen recordings without overwriting saved settings, with inline override cues on affected beam/readability toggles), wheel size and ALL grid lens.
- **Apps & Profiles** — pin apps to slots via a binding wheel (with non-blocking async icon and metadata loading across Settings, Auto-Switch rules, and Profile Cards; empty-slot **Pin Picker** loads app catalogs and icons asynchronously without blocking the UI and supports fuzzy & acronym search ranking, highlighting the top match with accent styling and a VoiceOver hint, with `Return` picking the top match and `Esc` clearing search before dismissing) with clockwise/counter-clockwise pin rotation, drag-to-swap, and accessible single-step slot reordering; per-slot popover for identity-colour override and direct Action Arc configuration. A row of profile chips at the top (it wraps, so every profile stays visible) switches between named **profiles** (with drag or accessible **Move Left / Move Right** reordering); each keeps its own pins, slot count, tint, ranking (MFU / Balanced / MRU), optional **Spatial memory mode** (never auto-fill or reshuffle unpinned slots), optional frontmost-app and display-setup auto-switch rules, and one-click **Launch Scene**. Export/import `.haloprofile` backups off the main thread with calm confirmation toasts (plus non-blocking async icon/preview loading and privacy-safe custom actions) or share a live Retina PNG profile card (supporting multi-ring wheels) from the `⋯` or right-click menu. The **Show ALL** switch next to the chips adds the built-in ALL profile.
- **Actions** — up to 3 per-app custom chips for the Action Arc (Open Folder / Open URL / Keyboard Shortcut / Run Shortcut / AppleScript) with sidebar action count badges, row context menus (**Add custom action…**, **Reveal in Finder**, **Copy Bundle ID**, **Remove all**), `⌫` keyboard delete with 5-second conflict-safe **Undo** toasts, one-click **Duplicate**, Move Up/Down reordering (`4`–`6` key order), duplicate shortcut conflict advisories, quick templates, and an Action Editor with auto-focused **Label**, live SF Symbol validation (falling back to the default icon on invalid names), and 8 one-click common SF Symbol quick-pick chips.
- **Excluded Apps** — bundle IDs where Halo's triggers are suppressed (IDEs, design tools, remote desktop, games), with a row context menu, `⌫` keyboard delete, and toast feedback when picking an app that is already excluded. "Apply recommended" seeds from installed apps in a curated list (with non-destructive **Add missing** merge when you already have entries), and session suppression diagnostics highlight the most recently blocked app with one-click **Resume Halo**.
- **System** — manage login startup (synced live with `SMAppService.mainApp.status`, rolling back with a toast if registration or unregistration fails and showing an inline **Open Login Items…** button when `.requiresApproval` is reported), language, onboarding (with non-blocking off-main wheel icon warmup, WCAG-adaptive Increase Contrast styling, a 0.42 s post-hit settling guard on the aim step that absorbs extra clicks, keyboard input, and VoiceOver activations during the commit animation, plus a live disabled state and confirmation toast on **Reset** for the first-summon hint), interactive Practice Arena (with Full Keyboard Access + VoiceOver target/result announcements and Color Memory selection actions, WCAG-AA adaptive hit/miss/record/speed-gain colours across Light/Dark/High Contrast, non-blocking async icon warmup, an in-window profile switcher menu and `⌘[` / `⌘]` profile cycling to practice any profile with its Studio artwork and per-profile compact-label isolation without changing the active profile, `⌘1`–`⌘3` mode switching, `⌘R` restart / `⌘C` copy-result shortcuts, per-mode **Practice personal bests**, a 12-run reaction-time sparkline, and streak tracking), **Config Doctor 2.2** (matching runtime validation to flag non-plain-directory or invalid `Open Folder` targets—including files, scripts, `.app`/package bundles, control characters, and `~otheruser`—and invalid or dangerous-scheme `Open URL` links alongside uninstalled auto-switch trigger apps, conflicting/shadowed app-focus or display auto-switch rules across profiles, and stale pins/exclusions/actions), and diagnostic log export.
- **About** — version, GitHub / License links, runtime metadata, built-in **Keyboard Shortcuts** reference sheet (**View shortcuts…** or global `⌘/`, with High Contrast keycap alignment), Diagnostics & Insights viewer (with non-blocking async icon loading across slot/runner-up lists and **App Constellation**, IME-safe two-stage `Esc` clearing active log search or pinned constellation selection before dismissing, activity log with `⌘F` filter focus—switching from Insights if needed—clickable error-count triage badge for one-click Errors-only filtering and direct `halo.log` Reveal-in-Finder link, 7-day ranking insights, 7-day **App Constellation** with one-click **Pin / Unpin** (`⌘P`) synced to active and overflow pins, one-click **Clear 7-day usage…** history reset, and off-main local **Export Debug Snapshot…** anonymized JSON export), and diagnostic log export.

Spec docs: [产品设计](docs/PRODUCT.md) · [交互规格](docs/INTERACTION.md) · [视觉规格](docs/VISUAL.md) · [设置规格](docs/SETTING.md). Working language is Chinese.

## Halo Studio

Open **Settings → Appearance → Open Halo Studio…**. Choose a built-in style, click one of the 5 offline OKLCH **Theme Forge** presets, switch the 3-mood selector (**Vibrant** / **Calm** / **Midnight**) to live re-harmonize the current hue (or **Forge random hue** to step by the golden angle, undoable with `⌘Z`), or use **Background** to change just the backdrop. Edit the contour under **Wheel**, import a texture, click an app to customize its petal, or drag the clock and task status into obstruction-safe positions clear of the wheel (**Reset positions** disables automatically at defaults). Under **Preview slots**, choose 18 or 36 to try a two- or three-ring wheel with your existing bindings. Use **Apply to profile** to save. The file menu imports a `.halotheme` into preview and exports styles with optional images.

In **Petal**, the outline marks the app you’re editing. Use the arrows beside the app menu or press `⌘[` and `⌘]` to cycle through apps. Press `Esc` to return to **Wheel**.

For optional generation, expand **Design with an agent** below the canvas, choose Codex CLI (discovered automatically across standard paths and semver-sorted NVM installations), enter an installed Ollama model with the local service running and use **Test generation**. Lock layers before describing a change. Images use a separate local stable-diffusion.cpp `sd-cli` and model file. Studio can detect Claude Code and agy, with generation gated on verified offline inference support. Saved themes work without a running model.

## Develop

```sh
make build             # debug build
make test              # unit tests across HaloCoreTests + HaloUITests
make check             # 13 automated repo invariants (l10n parity/orphans/Check #12 missing NSLocalizedString keys, HaloCore/AX/privacy/onChange guards, all 4,565+ post-macOS 13.0 SF Symbols, deployment & version parity, Markdown links, git diff --check, and Check #13 script syntax + parse_perf_log.py --self-test)
make app               # produce dist/Halo.app (release, ad-hoc signed)
make smoke             # golden-path UI smoke test on a throwaway copy of dist/Halo.app
make bench             # HALO_PERF_LOG=1 golden-path benchmark table (p50/p95/max ms)
make clean             # remove .build and dist
```

## Project layout

```
Sources/HaloCore        UI-free core: engine, usage store, OKLCH, prefs, profiles, actions, perf signpost
Sources/HaloUI          SwiftUI views + Carbon hotkey + DoubleTapMonitor + grid + arc + NSPanel
Sources/HaloApp         AppDelegate, Settings window, tabs, Pin picker, Login Item (SMAppService)
Tests/Halo{Core,UI}Tests  Pure logic + view-layer geometry / state tests
Resources/              Info.plist, *.lproj/Localizable.strings (en + zh-Hans), Halo.icns
scripts/                build-app.sh, smoke.sh, bench-perf.sh, check-invariants.sh, notarize.sh, render-icon.swift
docs/                   Product / interaction / visual / settings specs (Chinese)
```

## Permissions

Halo's core switching needs **no Accessibility permission**. Both trigger paths are passive state queries: Carbon `RegisterEventHotKey` for the primary chord; `CGEventSource.flagsState` and `NSEvent.pressedMouseButtons` polling for the double-tap auxiliary. Activation tracking uses `NSWorkspace` notifications. No event taps, accessibility-tree reads, or input monitoring.

Accessibility is requested only when you commit an Action Arc chip that needs it (Fullscreen toggle, custom keyboard shortcut). The chip is dimmed with a yellow indicator until permission is granted. Committing a dimmed chip opens System Settings → Privacy & Security → Accessibility with a floating panel that follows the window — drag Halo from the panel into the list to grant access. The guidance is powered by [PermissionFlow](https://github.com/jaywcjlove/PermissionFlow). When Accessibility is already granted and the target app has multiple windows, Action Arc also shows optional same-app window capsules beside the arc (never prompted during core switching; window titles remain transient in memory and are never logged or written to disk).

## Data & privacy

Halo runs on-device. Studio passes a creative request to the selected tool when you generate. Codex uses a loopback connection to local Ollama. Tool detection and image generation run with network access denied. Theme files, diagnostic logs, and anonymized Debug Snapshots are exported locally for you to share manually.

What's stored: user defaults under `com.halo.launcher` (slot config, hotkey, pins, overrides, profiles, custom actions, 7-day usage log), a text activity log under `~/Library/Logs/Halo/`, and a macOS Login Item registration via `SMAppService.mainApp` when autostart is on. The activity log includes bundle identifiers of apps you switch to — no app contents, no keystrokes, no window titles, no screenshots (even when Accessibility is granted for optional Action Arc window capsules, window titles stay strictly in memory and are never logged or persisted).

Full storage breakdown, reset and uninstall recipes, perf instrumentation env var: [docs/STORAGE.md](docs/STORAGE.md).

## License

MIT — see [LICENSE](LICENSE).

Halo bundles [PermissionFlow](https://github.com/jaywcjlove/PermissionFlow) (MIT, © 小弟调调); its license ships inside the app at `Contents/Resources/PermissionFlow-LICENSE.txt`.
