# Changelog

All notable changes to Halo.

## [Unreleased]

### Settings

- **ALL 120 Hz zero-allocation lens, non-blocking badge, Liquid Glass & VoiceOver polish**: Isolated `HoneycombLensCanvas` from 120 Hz `lens.inputRevision` updates and replaced per-frame `filteredApps.map(\.bundleID)` diffing with a monotonic `GridState.filteredAppsRevision` counter; eliminated synchronous main-thread LaunchServices/disk icon I/O from ALL's `selectionBadge`; eliminated Onboarding card glass-on-glass nesting on macOS 26+ (using a non-glass `.withinWindow` translucent plate behind child glass controls and embedded `RadialView`) and wrapped adjacent glass controls in `GlassEffectContainer` across Onboarding, Radial Presenter/Always-Show labels, Action Arc window capsules, and ALL overlays; added VoiceOver labels/values/AX-permission hints to Action Arc chips and ALL Honeycomb `Canvas`, hid redundant decorative hints (`KeyHint`/`compactSlotLabel`), enabled both `Return` and `Esc` dismissal on `KeyboardShortcutsSheet` and `StudioToolSettings`, and fixed live Reduce Motion skeleton pulse teardown in `AppListPicker`.
- **Window restore, Liquid Glass & accessibility polish**: Preserved miniaturized windows in place when reopening Halo Studio, Practice Arena, and the Welcome flow (`deminiaturize(nil)` without resetting Studio's active scene); updated `SettingsToastOverlay`, `KeyCapChip`, and `OnboardingCardBackground` to apply card-level `.glassEffect` directly on macOS 26+ (retaining macOS 13–25 material fallbacks); offloaded diagnostic log exports off `@MainActor`; bound `Esc` to dismiss `ConfigDoctorSheet`; added VoiceOver labels for Onboarding Aim progress stars, Insights refresh, and log search clear controls; guarded Practice scroll accumulation against non-finite deltas; and respected Reduce Motion in Action Editor test status transitions.
- **Settings window position restore & AccessibilityGuide debounce**: Preserved the Settings window's position when reopening an already-visible or miniaturized window (deminiaturizing in place without jumping back to screen centre, centering on the cursor's screen only when opening from a closed state), cleared active toasts on close, and debounced/cancelled overlapping `AccessibilityGuide.present()` tasks.
- **Hotkey capture, key labels & wheel editor accessibility**: Expanded `KeyboardShortcut.displayKeyName` and `displaySymbols` to cover ANSI punctuation, navigation keys, and `F1–F20`; added VoiceOver hotkey readout and safe focus-loss capture cancellation without button toggle bounce; localized default names when creating or duplicating profiles; and upgraded `BindingWheelView` with localized 1-based VoiceOver slot labels/hints and a live extracted identity-colour swatch that displays the real colour without writing spurious overrides.
- **Actions tab sidebar ergonomics & conflict-safe Undo**: Upgraded **Settings → Actions** with per-app sidebar action count badges, aligned `app.dashed` fallback icons for uninstalled apps, sidebar row context menus (**Add custom action…**, **Reveal in Finder**, **Copy Bundle ID**, and **Remove all custom actions for this app**), `⌫` keyboard deletion, and 5-second **Undo** toasts that merge restored actions cleanly without overwriting edits or additions made during the toast window.
- **Focus-aware exclusion diagnostics ("Why didn't Halo appear?") & Excluded Apps ergonomics**: Added session-scoped on-device suppression tracking (`SuppressionTracker` / `SuppressionMonitor`) across both Carbon hotkey and double-tap paths. **Settings → Excluded Apps** now surfaces a calm banner for the app that most recently blocked Halo (count + trigger source + one-click **Resume Halo**) alongside per-row suppression count badges, a non-destructive **Add missing** merge choice alongside **Replace** when applying recommended apps (`WhitelistSuggestions.merging(_:into:)`), row context menus (**Reveal in Finder**, **Copy Bundle ID**, **Remove**), and `⌫` keyboard deletion.
- **Spatial Memory Mode, Wheel Pin Rotation & accessible per-slot/profile reorder**: Added a per-profile **Spatial memory mode** toggle under Settings → Apps & Profiles (and `.haloprofile` export/import). When enabled, unpinned slots remain open instead of auto-filling or reshuffling by usage, and resting always-on slot labels yield to pure directional + colour muscle memory (Presenter Mode still overrides labels when active). Added one-click counter-clockwise (`↺`) and clockwise (`↻`) pin-rotation controls in the Apps & Profiles wheel stage header (`BindingProfile.rotatingPins(by:)` and `swappingSlots(_:_:)`), keyboard and VoiceOver-accessible per-slot **Position** reorder controls inside `BindingWheelView`'s slot popover and VoiceOver rotor actions (`SlotCycle.adjacentSlot`), plus **Move Left** / **Move Right** profile reordering and mode/trigger tooltips in `ProfileBar`. Importing a `.haloprofile` now previews each profile's Spatial Memory Mode and Display Trigger badges (flagging conflicting display triggers that will be skipped) plus an exact breakdown of custom actions that will be added vs. skipped to preserve existing local actions.
- **Exclusive Display Trigger ownership & shortcut conflict advisories**: Assigning a **Built-in display only** or **External display connected** trigger in Settings → Apps & Profiles now cleanly moves ownership from any previous profile with a calm toast notice (matching app-focus trigger reassignment so rules never silently shadow each other). Rebinding the summon hotkey to a common macOS system chord (`⌘Space`, `⌃Space`, `⌘Tab`, `⌘Q`/`⌘W`/`⌘C`, etc.) now surfaces a non-blocking inline conflict advisory, and Action Editor warns when two keyboard-shortcut custom actions for the same app normalize to the same key combo (e.g. `cmd+shift+n` vs `⇧⌘N`).
- **App Constellation, live multi-ring Profile Cards & Practice personal bests + trend sparkline**: Added a collapsible 7-day **App Constellation** star map to Diagnostics & Insights (inner ring for active wheel apps, outer ring for runner-ups, tinted by OKLCH identity colours with hover telemetry, click-to-pin star inspection, and VoiceOver selection, plus unified pure `UsageInsights` support for Spatial Memory Mode and Open Dock Apps with dedicated `Open` badges), upgraded shareable Retina **Profile Cards** to render live wheel snapshots including auto-filled and concentric multi-ring Open Dock Apps wheels with accurate **Open apps** and **Spatial memory mode** badges (privacy-sanitized) plus a `⌘C` Copy Image shortcut (with tooltip) for instant clipboard export, and added on-device **Personal best** tracking (best median reaction time with `%d ms faster` improvement badge, best accuracy, longest streak, run counts, multi-ring fit, **New Personal Best** summary badges, a 12-run reaction-time trend sparkline, weakest-direction coaching hint, privacy-safe **Copy result** summary, `⌘1`–`⌘3` mode switching, and `⌘R` / `⌘C` keyboard shortcuts) with per-mode/all reset to Practice Arena.
- **Presenter mode (Settings & menu bar), menu bar quick-launch, anonymized debug snapshots, Diagnostics error triage & Config Doctor 2.2**: Added a non-destructive **Presenter mode** toggle under Settings → Appearance and directly in the menu bar (temporarily boosts app labels, large slot numbers, and directional beam for demos/screen recordings without overwriting saved settings, and updates the menu bar icon tooltip while active), one-click **Halo Studio…** and **Practice Mode…** quick-launch entries in the menu bar, an **Export Debug Snapshot…** button, one-click **Clear 7-day usage…** history reset (with confirmation), clickable error-count triage pill and direct `halo.log` **Reveal in Finder** link in Diagnostics & Insights, and **Config Doctor** checks for missing `Open Folder` directories, invalid `Open URL` payloads, uninstalled auto-switch trigger apps, and conflicting (shadowed) app-focus or display auto-switch rules across profiles.
- **Golden Gate native design system, `⌘1`–`⌘7` Settings navigation & Keyboard Shortcuts reference**: Unified Settings, sheets, Halo Studio, Onboarding, and Practice Arena around one shared token and surface layer (`HaloFont`, `SettingsRadius`, `SettingsLayout`, `SettingsGroupedCard`, `HaloSheetHeader`/`HaloSheetFooter`). Replaced rainbow sidebar tiles with monochrome SF Symbols, added native `⌘1`–`⌘7` sidebar quick-jump shortcuts (passing chords cleanly through during hotkey capture), added a built-in **Keyboard Shortcuts** quick-reference sheet under Settings → About (displaying the live configured summon chord alongside Wheel, Action Arc, ALL Launchpad, Settings, and Practice shortcuts), paired the Apps & Profiles wheel editor with a dark smoked preview stage and grouped settings card, and added a **Backdrop opacity** slider (`20%–100%`, default `78%`) under Appearance and Halo Studio.
- **Page header stays readable while you scroll**: Each page's title, description and actions are pinned at the top without a border or background. Content scrolling beneath them blurs and fades, and the header's controls stay clickable. On macOS 13–25 the header sits above the content.
- **Builds record the SDK version**: `make build` and `make app` now tell the linker which SDK was used. SwiftPM's default build engine left the deployment target in its place, which made macOS 26 and later keep Halo in the pre-Liquid-Glass look.

### Wheel, Action Arc & ALL Launchpad

- **Complete Reduce Motion coverage across Radial & Ripple views**: Extended Reduce Motion support across `RadialView` (flat `1.0` summon/dismiss opacity fade), `RadialSectorViews` (flat hover/commit/KeyHint/Color Memory scales, opacity label transition, and live-toggleable `EmptySlotMark`/`PracticeGuidedPulse`), `RadialChrome` (`centerHubIcon` opacity transition), and `RippleView` (flat `1.0` tint fade with cancellable `.task` sleep).
- **Aligned Reduce Motion fades across Wheel, ALL, Onboarding & Practice Arena**: Unified Reduce Motion transitions to crisp 0.05 s fades (skipping scale zooms, commit ripples, miss-shake bursts, and motion springs) across `HaloWindow`, `HaloGridWindow`, `OnboardingView`, and `PracticeWindow` so every launcher and training surface honours macOS Reduce Motion consistently.
- **Live curation & running filter on Wheel & ALL (`⌘P`, `⌘L`, `⌘R`, `⌘Q`, right-click & live search count)**: Press `⌘P` while hovering an app on the Wheel or selecting an app in ALL to pin or unpin it in the active profile without leaving the launcher. In ALL, press `⌘L` (or click the **Running** glass pill beside search) to filter the honeycomb to currently running apps only (zero-AX), press `⌘R` to reveal the selected app in Finder (cleanly dismissing ALL first), press `⌘Q` to quit a running selected app while keeping ALL open, see live `matched / total` counts in the search pill, or right-click (or `⌃`-click) any app for a native context menu (**Pin / Unpin**, **Reveal in Finder**, **Suppress / Resume Halo**, and **Quit** — all zero-AX).
- **Optional AX same-app window switcher in Action Arc (mouse & keyboard)**: Core switching stays 100% Accessibility-free. When Accessibility is already granted and the target app has 2 or more standard windows, opening Action Arc asynchronously fans up to 5 compact glass window capsules beside the arc (with a 150 ms hard timeout so slow apps never stall the arc, and window titles kept strictly transient in memory — never logged or persisted). Navigate capsules with `↑`/`↓` and press `Return`/`Space` (or release the summon trigger) to raise the focused window directly, or click any capsule.
- **Action Arc 2.0 (zero-AX local actions, reordering, duplication, in-editor Test, transfer & up to 3 custom chips)**: Added Accessibility-free **Open Folder** (with `~` expansion and native directory picker) and **Open URL** (web & deep links such as `vscode://` / `obsidian://`) actions alongside Shortcuts, AppleScript, and Keyboard Shortcuts. Action Arc now fans up to 3 custom chips per app (4–6 total chips with label-safe non-overlapping arc spacing that preserves the classic `48°` 4-chip arc on default 380pt wheels while maintaining vertical clearance across 4–6 chip compact wheels, plus decoupled hover disc lift so hovered pill labels and digit badges never overlap) and supports instant `1–6` digit commit while open, paired with an upgraded multi-action list with Move Up/Down reordering (`4`/`5`/`6` key mapping), one-click **Duplicate** (`doc.on.doc` row button & context menu), quick templates (including **Documents**), an inline **Test** button with live status feedback inside the action editor, and privacy-safe `.haloprofile` custom-action transfer (collapses `~` home prefixes, strips `/Users/` paths, never exports or imports AppleScript, and never overwrites existing local actions).
- **Tactile haptic detents & Hue directional light beam**: Added zero-permission Force Touch trackpad haptics (25 ms debounced slot/chip ticks, Action Arc toggle, commit, and ALL overscroll boundary bumps) plus a soft blur-free identity-colour light beam from the centre hub toward the hovered slot (respects Reduce Motion, with independent toggles in Settings → Appearance).
- **Display-aware scene switching, Scene Portal & profile-pill right-click menu**: Profiles now support optional **Display trigger** rules (**Any display**, **Built-in display only**, **External display connected**) with debounced topology deduplication and `.haloprofile` export/import compatibility, plus one-click **Launch Scene** in Settings → Apps & Profiles, the menu bar, and directly by right-clicking any named profile pill in the summoned Wheel's `ProfileTabBar` (offering **Launch “<Profile>”**, live **Spatial memory mode** toggle, and **Edit in Settings…**).
- **Motionless profile strip & screen-safe multi-ring sizing**: Switching between single-ring profiles and multi-ring open-Dock-app wheels now holds one fixed panel envelope so the profile tab bar never jumps or shifts horizontally. Rings up to 20 apps keep the exact configured `iconSize` (default `48 pt`), while 21–36 app wheels cap the outer diameter to stay inside compact laptop displays (1280×800 / 1440×900) so the wheel and profile strip never clip off-screen.
- **Full-screen ALL coverage, accurate zoom anchor, deterministic icon cache & fuzzy Pin Picker**: ALL Launchpad now covers the full screen including the macOS menu bar while offsetting top chrome and pointer-anchored wheel/pinch zoom cleanly below the menu-bar/notch band. Theme and ALL backdrops default to `78%` opacity and follow the new **Backdrop opacity** setting, sync geometry smoothly when multi-ring envelopes resize mid-session, offload cold icon decoding (backed by a deterministic `OSAllocatedUnfairLock` LRU cache in `AppIconResolver.BoundedCache` that prevents `NSCache` thrash under macOS VM memory pressure) and dominant-colour extraction off the main actor, and upgrade the quick empty-slot **Pin Picker** with fuzzy/acronym ranking (`Return` picks top match, `Esc` clears/dismisses) and clean window-close activation-policy cleanup.
- **Crisp Action Arc chips, Dark-mode wheel typography & pill-backed labels**: Separated Action Arc glyphs and labels from `GlassEffectContainer` so Liquid Glass no longer frosts icons, anchored `WheelChrome` foreground ink explicitly to `isDark` (fixing dark-mode slot labels and rim digits under light system appearances and off-screen renders), strengthened chip backing contrast with semantic icon colours, and gave every chip label a legible adaptive pill plate over busy Docks and desktops.

### Halo Studio

- **Studio widgets Liquid Glass tinting & VoiceOver**: Upgraded `StudioWidgets` to native macOS 26 Liquid Glass tinting without opaque underlays and combined VoiceOver label/value readouts.
- **VoiceOver controls, per-slider undo coalescing & close/reopen lifecycle**: Added VoiceOver adjustable contour handles and slider percentage readouts, scoped petal slider undo coalescing per app and property, and hardened Studio close/reopen lifecycle recovery for CLI tool probes and artwork hydration.
- **Offline OKLCH Theme Forge & automatic Studio asset cleanup**: Added five curated one-click OKLCH presets (**Vaporwave**, **Solarized Dusk**, **Terminal Green**, **Glass Candy**, **Warm Amber**), a 3-mood selector (**Vibrant**, **Calm**, **Midnight**) that live re-harmonizes the current wheel colour's hue, a golden-angle **Forge random hue** generator directly in the Studio inspector (all undoable with `⌘Z`, zero external models required), and fail-closed garbage collection for orphaned Studio background/texture PNGs that preserves live drafts and undo/redo history.
- The app you are editing stays outlined as you adjust its petal. Use ⌘[ and ⌘] to move between apps, or Esc to return to the wheel. Trying another app in full-screen preview preserves your selection.
- Preview Pond, Spring and Starry sky as thumbnails, change the background independently, and drag contour handles in the inspector while the entire wheel stays visible. The controls below the canvas now include 18- and 36-slot previews and a collapsible agent editor.

### Onboarding

- **First-summon tip 4-edge clamping & lifecycle hardening**: Hardened `OnboardingOverlay` with 4-edge `8pt` screen clamping (centring on ultra-compact displays) and race-free generation/dismiss lifecycle cleanup.
- **Multi-step first-launch onboarding**: The welcome card is now a full-screen guided flow on an aurora backdrop tinted by your own wheel colours. Your real app icons swirl in and assemble into the ring. Next you pick a double-tap trigger, and the flow detects the summon gesture (or the hotkey chord) live, with a bloom and ripple. You then hit three targets on a real interactive wheel, watch animated demos of Tab → ALL and ⇧ → Action Arc, and can optionally grant Accessibility (the step is skipped when it is already granted). The flow ends with a recap. Esc skips it from any step, ←/→/Return navigate, and clicking the scrim no longer dismisses it. Reduce Motion collapses every animation.

### Reliability & Hardening

- **Live pin indicator, two-stage ALL `Esc`, `SlotEditPopover` Action Arc link, Settings `⌘/` & expanded invariant guards**: Added live `pin.fill` visual indicators and VoiceOver states on hovered Wheel `labelChip`s and ALL `selectionBadge`s for `.usageAndPins` profiles while extending international keyboard-layout resolution (`characters` / `charactersIgnoringModifiers` with non-ASCII fallback) to Wheel `⌘P`; upgraded ALL Launchpad `Esc` to two-stage behavior (clearing active search with haptic feedback before dismissing on the second `Esc`); added a direct `Action Arc` count & `Configure…` jump row inside `SlotEditorPopover` in Settings → Apps & Profiles; added global `⌘/` (ISO-layout safe without hijacking US `⌘?`) in Settings to open the Keyboard Shortcuts reference sheet and documented ALL `⌘P`, two-stage `Esc`, Diagnostics `⌘F`, Studio `⌘[`/`⌘]`, and Settings `⌘/`; expanded `scripts/check-invariants.sh` (`make check`) with 5 automated Swift/architecture guards (bare `.onChange(of:`, on-device/privacy boundary, `PermissionFlow` + 3-file AX/ApplicationServices allowlist, macOS 13.0 deployment-target & `Info.plist`/`CHANGELOG.md` version parity, and `#available(macOS 14+)` SF Symbol scope); and synced `Makefile`, `README.md`, `README_zh.md`, `docs/SETTING.md`, `docs/INTERACTION.md`, and `docs/STORAGE.md`.
- **Wave-16 HaloApp ergonomics, international ALL shortcuts, sheet perf & UX polish**: Reset stale `.launching`/`.failed` slot states across cancels and re-summons in `AppDelegate` so retries never get stuck; switched ALL Launchpad `⌘L`/`⌘P`/`⌘R`/`⌘Q` shortcuts in `GridModeController` to active keyboard-layout resolution (`characters` / `charactersIgnoringModifiers` with non-ASCII fallback) so AZERTY `⌘A` never quits the selected app and Dvorak/Colemak/QWERTZ follow real Command-layer keys; normalized per-profile `triggerBundleIDs` on load in `AppPreferences+Profiles` while preserving cross-profile duplicates for Config Doctor; added reliable `Esc` `.cancelAction` dismissal across `KeyboardShortcutsSheet`, `ConfigDoctorSheet`, and `StudioToolSettings` (with `.disabled(model.generating)` & `.interactiveDismissDisabled`); grouped 7 sibling Liquid Glass button rows in `GlassEffectContainer`; clamped `PracticeWindow` height to `visibleFrame` on 1280×800 displays with compact/scrollable layout (and disabled `scrollToSwitch` while vertical scroll is active) and set `isRestorable = false` on `WelcomeOverlayPanel`; offloaded `ConfigDoctorSheet.rescan()` off the main actor, negatively cached uninstalled app names in `DiagnosticViewerSheet`, and cached display names across `ActionsSettingsTab` and `ProfileImportPreviewSheet`; and added native appearance-matched `ProfileCardSheet` defaults, `⌘F` Activity Log search focus in `DiagnosticViewerSheet`, and auto-focus + live SF Symbol validation & 8 one-click quick-pick symbols in `ActionEditorSheet`.
- **Wave-15 UI/App polish, AX raise recovery & `HoneycombLensGeometry` hardening**: Fixed Action Arc window raising so pre-activation `AXRaise` failures or timeouts on hidden/minimized windows still activate the app and retry post-activation with the exact resolved handle; added `presentationGeneration`-guarded dismiss fallback timeouts and `deinit` cleanup to `OnboardingOverlay`; moved High Contrast wheel rims outside the soft-edge radial mask so they remain crisp; hid `profileTabStrip` from VoiceOver while Action Arc is open; grouped sibling Liquid Glass controls in `GlassEffectContainer` across `SettingsPageHeader`, `StudioInspector`, and `GeneralSettingsTab`; fixed cancelled/self-dropped pin drags in `BindingWheelView` and eliminated redundant per-render `wheelSnapshot()` / main-thread color extraction calls; offloaded `.halotheme` writes to `actor StudioStorage`; isolated `AppPreferences` observation in `StudioBackground` and `StudioInspector`; auto-focused the New Profile sheet field; added `deinit` cleanup (`InputMonitorCoordinator`, `SettingsWindowController`, `StudioModel`), live Reduce Motion response in `OnboardingEffects`, minute-ticking `StudioWidgets` clock, and `PinPickerWindow.isRestorable = false`; and hardened `HoneycombLensGeometry`, `StudioArtwork`, `StudioBotanicalWheel`, and `AppIconResolver.BoundedCache` against non-finite, extreme, and blank inputs.
- **Wave-15 HaloCore TOCTOU/input hardening & docs sync**: Rebuilt `StudioAssetCleaner` around `O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC` directory descriptors with descriptor-bound bounded `openat`/`fstatat`/`unlinkat` reads and removals, removing `.skipsHiddenFiles` so `UF_HIDDEN`-flagged live themes are never skipped while their PNG assets are pruned; guarded `IdentityConflictResolver.resolve` against `n == 0`, out-of-bounds, and duplicate `usageOrder` indices and hardened `sRGBToLinear`, `IdentityColor`, and `ProfileCardModel` against non-finite inputs and slash-only display names; standardized bundle-ID trimming and blank rejection across `ConfigDoctor`, `ProfileTransfer`, `StudioTheme`, `StudioThemePackage`, `Switcher`, `ActionExecutor`, `ArcExecutor`, and `WhitelistSuggestions`; normalized `StudioRequest.applying(_:)` parse/decode failures to `StudioError.invalidResponse`; and synced `docs/VISUAL.md`, `docs/PRODUCT.md`, and `README.md` with v1.3.0 behavior (`AppearanceMode`, `1–9 / 0 / - / =`, `⌀380pt`, `+18°` push, `SMAppService.mainApp`, AX scope, and live Running Dock Apps multi-ring default).
- **HaloCore overflow/NaN/determinism, `0600` log permissions, serial AppleScript & window teardown**: Hardened `HaloLog` with atomic `0600` `O_APPEND | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC` writes (tightening legacy `halo.log` and exported diagnostic files to `0600`), atomic POSIX `rename` rotation, and ASCII/Unicode line-break sanitization; serialized `NSWorkspaceActionRuntime` AppleScript compilation/execution on a dedicated queue and preferred live `haloLiveInstance` bundle URLs for keystrokes; added deterministic `.sortedKeys` JSON persistence across `UsageStore`, `AppPreferences+Profiles`, and `AppPreferences+Actions`, blank-bundleID trimming, and serial-queue thread safety + non-finite `Date` guards in `PracticeStatsStore`/`UsageStore`; eliminated integer overflow and non-finite `Date`/float traps across `HaloEngine`, `UsageInsights`, `SlotCycle`, `BindingProfile`, `AppPreferences.cycleActiveProfile`, `WheelSlotSnapshot`, `PracticeSession`, `DebugSessionSnapshot`, `GridState` (linear-time KMP fuzzy search & Tier 5 `< 520` score cap), `OnboardingGeometry`, `SoftMistGlow`, `HapticFeedback`, `StudioCLI`, and `SuppressionTracker`; and added safe main-thread `deinit` timer/probe cleanup to `HaloWindow`, `HaloGridWindow`, `StudioTools`, and `AppCatalogLoader` alongside macOS 13 cancel-only hidden-window restore parity.
- **Atomic bounded POSIX file reads, launch-commit safety & geometry hardening**: Upgraded `StudioStorage`, `StudioStorage.readImport`, `DiagnosticLog`, `DiagnosticLogParser.readTail`, and `ProfileTransferUI.chooseImportFile` to atomic bounded POSIX reads (`O_NONBLOCK` / `O_NOFOLLOW` + `fstat(S_IFREG)` + byte caps + pixel-dimension validation and LRU cache promotion), eliminating symlink, FIFO, and oversized-file hazards while scrubbing custom export filenames from activity logs; hardened `AppDelegate` `.launchable` slot commits and failure-shake dismissal with a structured cancellable `launchCommitTask`, origin restoration, and Reduce Motion skip; hardened `WelcomeWindowController` dismiss generations and `OnboardingModel` teardown; added `UInt32(exactly:)` / finite-bounds guards across `AppPreferences`, `DominantColorExtractor`, `HaloState`, `SettingsToastCenter`, `PointerReclaimGate`, `RadialGeometry`, `StudioGeometry`, `StudioBladeGeometry`, `HoneycombGeometry`, `FlowGeometry`, `PracticeSparklineGeometry` (overflow-safe `Double` span), and `ConstellationGeometry` (normalized arc-length table).
- **HaloCore persistence, privacy & determinism hardening**: Extracted shared deterministic `HaloEngine.canonicalise` (reused in `UsageInsights`), hardened `StudioRequest` app aliasing with single-pass word-boundary matching, synced cold-launch `slotCount`/`frequencyProfile` with the active profile, sanitized `IdentityColor` finite/bounds values and clamped `PracticeModeRecord` bounds, redacted `ActionExecutor` activity logs (zero shortcut names or keystroke combos), made `ProfileTransfer` thread-safe and deterministic, deduplicated duplicate profile UUIDs and `BindingProfile.resizing` slots, and switched whitelist matching to an O(1) cached lookup.
- **Menu bar VoiceOver sync, ProfileTabBar contrast, zero-alloc arc hit-test & AX/CLI hardening**: Synced `MenuBarController`'s VoiceOver `accessibilityLabel` with its live tooltip state across normal, suppressed, and Presenter Mode states; added WCAG 2.1 luminance-aware active pill ink contrast in `ProfileTabBar` for custom profile tints; switched `ActionArcGeometry` 60 Hz hit-testing to zero-allocation angle traversal; added immediate Swift `Task` cancellation and safety guards to `FullScreenToggler` and `AXWindowRuntime`; and fixed a Darwin `kqueue NOTE_EXIT` vs. `waitpid` exit-reap race in `StudioCLI`.
- **Double-tap, Carbon hotkey, lens physics & action runtime hardening**: Switched `DoubleTapMonitor` tap-window timing to monotonic `ProcessInfo.processInfo.systemUptime`, rejected opposite-Option modifier chords (`Left ⌥` + `Right ⌥`) as accidental double-taps, and reset transient trigger state across macOS sleep/wake transitions; hardened `HoneycombLensModel` to honour Reduce Motion and guard pan/zoom/projection math against non-finite (`NaN`/`inf`) inputs; guarded `NSWorkspaceActionRuntime` keyboard-shortcut custom actions from posting keystrokes when target app activation fails and redacted AppleScript error logs to numeric error codes only; and added `'HALO'` Carbon event signature verification to `HaloHotkey` dispatch.

## [1.3.0] — 2026-12-24

### watchOS Launchpad ALL grid

- **Curved-bezel watchOS Launchpad projection**: Replaced the single-point exponential lens with a rounded-rectangle plateau + smooth C¹ curved bezel horizon. Icons across the central plateau render crisp and undistorted (`squash = 1`), while outer icons scale down smoothly, tuck monotonically inward along the bezel normal without overlapping, and dissolve cleanly at the edge. Appearance settings (`Edge curve`, `Match screen proportions` / `Ellipse ratio`, `Edge fade`) tune the bezel curvature from flat (`0°`) to circular watch face (`1 : 1`).
- **Free inertial pan, two-finger trackpad movement & Digital Crown zoom**: Dragging and two-finger trackpad panning now glide freely with 1:1 tracking, native momentum, and soft 35% rubber-band overscroll that springs back into bounds (never force-snapping onto a single cell inside bounds, and always panning even while holding summon modifiers like `⌥`/`⌘`). Trackpad pinch, classic mouse wheel, and `⌘+`/`⌘-`/`⌘0` drive continuous pointer-anchored zoom (`0.45×–1.65×`) with critically-damped spring physics.
- **120 Hz Metal Canvas renderer & pre-decoded icon pipeline**: Rebuilt the ALL renderer as a single Metal-backed SwiftUI `Canvas` driven by a VSync-locked `TimelineView(.animation)` (pauses at 0% CPU when idle), paired with pre-rasterized `160×160` BGRA `CGImage` icon caching, budgeted cold-frame decoding, asynchronous `DominantColorExtractor` identity halos, running-app green status dots, hover neighbor repulsion, radial bloom entry, zoom-to-launch scatter, and isolated top/bottom Liquid Glass chrome with zero slot jumping.
- **Fuzzy & acronym search**: Typing in ALL now ranks exact, prefix, word/CamelCase initial acronyms (e.g. `vsc`, `am`), contiguous substrings, and fuzzy subsequences (e.g. `fdr`), smoothly gliding matching apps into the center with `⌘⌫` and a clear button.

### Onboarding, readability & UX clarity

- **Double-tap hold onboarding**: Welcome card and first-summon tip now dynamically show the exact four-step gesture for the active trigger (e.g. `Double-tap Left Option → hold → select → release`), clarify center-release / `ESC` cancellation, and surface a prominent button to rehearse in Practice Arena.
- **Pinned vs. Auto-filled slot preview**: Settings → Apps & Profiles now mirrors the live wheel snapshot, clearly distinguishing **Pinned** (locked with pin badge) from **Auto-filled** (dashed ring + `Auto` tag) slots, updating the profile summary to show both counts, and allowing one-click **Pin to this slot** on any auto-filled app.
- **Wheel readability & accessibility**: Added opt-in **Always show app names**, **Large slot numbers**, and **High contrast mode** toggles under Settings → Appearance (also follows macOS Increase Contrast automatically). Status indicators are now shape-coded (filled dot = running, hollow ring = not running, rotated red diamond = failed) with concise text cues in hover labels and VoiceOver announcements.
- **Consistent profile switching**: Switching profiles while summoned now preserves the original summon anchor without edge drift, avoids flashing a blank backdrop while loading the next profile's theme, and posts a VoiceOver announcement.
- **Excluded Apps naming**: Renamed user-facing "Whitelist" labels to **Excluded Apps** (`排除应用`) across Settings, Config Doctor, and docs while keeping the existing `UserDefaults` key for seamless upgrades.

### Halo Studio

- Open Studio in Settings → Appearance to design a wheel and background for each profile. Adjust individual petals, import local images, place a clock and task status, preview full screen, and exchange .halotheme files.
- Generate draft changes with Codex CLI and a local Ollama model, or create images with a local stable-diffusion.cpp executable and weights. Layer locks, cancellation, preview and undo protect edits before applying.

### Auto-switch scenes, shareable cards & Practice Arena

- **Auto-switch profile on app focus**: Bind apps to any profile under Settings → Apps & Profiles so Halo automatically switches to that scene when you activate one of those apps (AX-free, powered by `NSWorkspace`). A manual profile switch (`Tab`, pill click, or menu bar) stays sticky while you remain in the current app and resets as soon as you switch to another app. Trigger rules are included in `.haloprofile` exports/imports.
- **Shareable Halo Profile Card**: Export any profile as a Retina `@2x` (1200×760) dark or light glass visual card via Settings → Apps & Profiles (`⋯` or chip right-click → **Share Profile Card…**) — copy directly to the clipboard or save as PNG. Privacy-safe by design: shows only the profile name, wheel icons, OKLCH identity colours, and app display names (never bundle IDs, local paths, or usage counts).
- **Interactive Practice Arena**: Open from Settings → System → Getting Started (**Open Practice…**) or the Welcome card (**Try Practice…**) to build directional and colour-memory muscle memory without switching apps. Includes **Guided** (4-step tutorial), **Speed Drill** (8-round reaction-time & accuracy drill on your active profile's real wheel), and **Color Memory** (blind icon mode — navigate purely by *Hue*-style identity colour and direction). Practice Arena now renders the real `RadialView` (identical Liquid Glass disc, specular arc, feathered edge, identity glow, recessed hub preview, floating glass label chip, running dots, and commit ripple) backed by the live wheel's exact slot layout and frequency-ranked OKLCH palette, supports hover-click, drag-from-center release, scroll-wheel cycling, arrow keys, and digit keys, stays stable within a run, refreshes on reopen / mode switch / Play Again, and never quizzes empty slots as apps.

### Settings

- Controls, Appearance, and System now open directly from the sidebar. Controls links to the active profile in Apps & Profiles. Press Escape to cancel hotkey recording.
- Actions and Whitelist use native selectable lists with an Add app button at the top. The action editor shows the target app, loads its existing action when reselected, previews the symbol, and checks keyboard shortcuts before saving.

### Profile sharing & Config Doctor

- **Profile export & import (`.haloprofile`)**: Export the active profile (or all profiles) from Settings → Apps (profile `⋯` menu or chip right-click menu) as a privacy-safe, versioned `.haloprofile` JSON file (pins, overflow pins, slot count, ambient tint, ranking, and identity-colour overrides — no usage history or local paths). Importing shows a preview of installed vs. missing apps on this Mac, avoids name collisions automatically, and optionally skips missing apps.
- **Config Doctor**: Settings → General → System → Diagnostics now includes a one-click offline health check that finds uninstalled/missing pinned apps, duplicate pins, stale overflow pins, orphaned custom actions, and missing whitelist entries, with per-category or one-click cleanup.

### Diagnostics & ranking insights

- **In-app Diagnostic Viewer & 7-Day Ranking Insights**: Settings → About now opens a live viewer with two tabs — **Ranking Insights** explains how every slot in the active profile was chosen (Pinned / MFU / MRU), its 7-day activation count, and runner-up apps; **Activity Log** tails `halo.log` with category/level filters, search, copy, and export.
- Fixed Settings → About displaying `app.halo` instead of `com.halo.launcher` as the unified-log subsystem.

### Focus-aware menu bar & localization

- **Menu bar quick whitelist**: Clicking the menu-bar icon now offers a one-click **Suppress Halo in `<App>` / Resume Halo in `<App>`** toggle for the current frontmost app (AX-free, using `NSWorkspace`). When Halo is suppressed in the frontmost app, the menu-bar icon dims to 45% opacity with an explanatory tooltip.
- Completed English / `zh-Hans` localization parity across the menu bar, Action Arc chips, Actions settings tab, Whitelist counter, ALL grid loading state, and all new v1.3 surfaces; synced `README.md`, `README_zh.md`, `docs/STORAGE.md`, and `docs/SETTING.md` to the current macOS 13+ / `SMAppService` implementation.

### Wheel selection

- Switching slots with the scroll wheel or the arrow keys no longer fights the hover highlight. The 60 Hz cursor poll re-read a parked cursor every frame, so a slot chosen with the wheel was cleared back to idle when the pointer sat in the hub, or snapped back to the slot under a resting pointer. The wheel and keys now own the highlight until the pointer genuinely moves (4 pt from where the latest wheel or arrow step left it); then hover takes over again. Each step measures afresh, so slow jitter across many notches never adds up to a takeover, and a notch right after the pointer took over is not undone by the parked cursor. Clicks and drags still follow the pointer, and hiding the wheel or switching profile ends the takeover.
- Tabbing from ALL back to a wheel profile and straight on again no longer leaves an empty screen: a fade-out that finished after the next summon used to order out the panel that had just come back. The wheel, the ALL grid and the wheel's own dismiss now ignore a fade that a newer summon superseded.

### Accessibility authorization

- Granting Accessibility now goes through [PermissionFlow](https://github.com/jaywcjlove/PermissionFlow) (MIT, pinned at 2.11.3) instead of the bare system trust dialog. Committing the dimmed Fullscreen chip opens System Settings → Privacy & Security → Accessibility with a floating panel that follows the window; drag Halo from the panel into the list. The panel follows Halo's language setting, and its close button hands focus back to the app you came from.
- Minimum macOS is now **13 (Ventura)**, the floor PermissionFlow requires (`Package.swift`, `LSMinimumSystemVersion`). `make app` bundles PermissionFlow's strings and license into `Halo.app/Contents/Resources`.

### Profile strip

- Fixed the wheel's profile strip ignoring clicks on its outer pills. The wheel's hit area was a circle inscribed in the panel, so on a wide strip (ALL plus several profiles) the pills beyond that circle — ALL and the last profiles — never received taps. The whole panel now takes part in hit-testing; a regression test clicks every pill's centre.

### ALL grid interaction

- The ALL pill uses a honeycomb symbol (`circle.hexagongrid.fill`) instead of the 3×3 grid.
- ALL now renders as a **lens honeycomb** adapted from onevra's `honeycomb.go` (MIT). Icons shrink smoothly away from the middle over an elliptical lens matching the screen's aspect ratio, tilt gently (27° at the edge by default) as on a ball, and fade toward the rim and screen edge. Drag and scroll pan with a rubber-band edge, then settle with the nearest app centred and selected; ALL no longer zooms. Hovering an app selects it in place; clicking opens it; arrow keys pan the selection to the middle. Apps that would rest under the profile strip move to the nearest free slot once the honeycomb comes to rest, so the strip never hides an app, and the lens middle shifts clear of the strip when the wheel was summoned near the screen centre. Settings → General → Appearance → ALL grid tunes the edge tilt (0–60°), ellipse ratio (match the screen, or 1.00–2.20 : 1) and edge fade (0–80%, default 36%).
- The ALL grid separates pointer devices: two-finger **trackpad** scroll pans the cluster, while a **mouse wheel** zooms (detected via scroll `phase`/`momentumPhase` rather than `hasPreciseScrollingDeltas`). A fixed honeycomb layout and continuous focus projection keep icons in their slots during pan/zoom and eliminate the projection change at pinch release. Icons crossing the profile strip fade instead of moving into another slot; once pan/zoom settles, the reserved strip area follows the strip's current position, so the area it vacated refills. Shadow blur is suppressed during motion.
- ALL opens with a restrained centre-out bloom on every entry. Mouse background drags coast briefly on release; wheel-zoom bursts preserve their current value and velocity when retargeted. New gestures interrupt motion immediately, and leaving ALL cancels pending motion. Reduce Motion uses a short entry fade and disables inertia and zoom springs.
- Icon names appear on hover or during search. Pointer hit-testing uses the rendered icon centres and sizes, ignores transparent strip cells, and pauses during motion. A stationary cursor no longer overwrites keyboard/search selection.
- The bottom app-name badge is fixed at the bottom-centre and its icon + name follow the hovered app. Enabled `acceptsMouseMovedEvents` on the grid's borderless panel so SwiftUI `.onHover` fires on cursor movement (previously it only updated on click).
- A classic mouse wheel now steps ALL one neighbour per notch (up / down by row, horizontal by column) and centres it. A notch used to pan a few points and the settle snapped straight back, so the wheel appeared to do nothing; trackpad and Magic Mouse scrolling still pan freely.
- An arrow key pressed while a scroll was settling now keeps its target; the pending settle used to snap back to the app that had been in the middle. A cursor leaving the panel while the lens glides to a keyboard or search pick no longer replaces that pick.
- Leaving ALL keeps its icons on screen while the panel fades out; they used to vanish at the first frame. Each entry still starts centred with an empty search. A launch keeps its highlight through the fade, and a second Return during the press burst no longer launches twice.
- Opening an app from ALL no longer waits 180 ms for the press burst before switching. The app comes forward as soon as you press Return or click, as it does from the wheel, and the burst plays while the grid fades out.
- ESC in ALL hands focus back to the app Halo was summoned from, as ESC on the wheel does.
- On macOS 13, launching from ALL no longer brings the faded wheel (or a dismissed onboarding hint) back on screen. The windows Halo hides around activation on macOS 13 are now only regular windows such as Settings.
- Space types into the ALL search once a query is under way (app names have spaces); with an empty search it still opens the selected app.
- VoiceOver can open an ALL icon with its press action.

### Settings layout

- General groups use native segmented tabs with a pinned header.
- **Apps profiles are now a wrapping row of chips instead of a horizontally scrolling segmented control.** The old 360 pt strip showed four profiles and hid the rest behind a scroll with no indicator, so with five or more the active profile could be out of view, and a new profile was added off-screen without being selected. Every profile is now visible at once (extra rows as needed, reflowing with the window width). Each chip shows its colour dot and name; the active one is washed in the profile's tint to match the card below. Chips are buttons, so with keyboard navigation turned on they can be focused with Tab and pressed with Space. Click switches immediately; double-click renames in place (Return commits, Esc cancels, clicking another chip or leaving the page keeps the typed name). As in Finder, the first click of a double-click on another chip already switches to it; the right-click menu and the accessibility action rename without switching. Drag reorders with an insertion marker. The right-click menu offers switch (on inactive chips), rename, duplicate and delete; the ⋯ menu manages the active profile (rename, duplicate, delete). **＋ New** follows the last chip, and a new or duplicated profile becomes the active one. The count moved to the left of the header row, with the Show ALL switch and the manage menu on the right.
- The Apps slot-count and ranking pickers announce their names to VoiceOver, and the card again notes that each profile keeps its own slot count, tint and ranking, switched with Tab / ⇧Tab while Halo is up.
- Settings no longer draws a separate title strip: the sidebar and detail extend to the top edge, with native traffic lights and window dragging retained. The logical page title remains available to accessibility and window menus.
- Settings uses native source-list navigation with legible selected rows and page-specific window titles. General is split into Controls, Appearance, and System so everyday settings fit shorter forms; its selected group survives page switches, and switching away cancels hotkey capture.
- Apps keeps its tinted wheel preview, with Clear all beside the profile heading and named, larger tint targets. Related English/Chinese helper copy and slider accessibility labels are complete. Reopening the running app shows Settings; closing and reopening the window preserves its dimensions for the current session and removes its close observer cleanly.
- Reorganized Settings → General into a clearer top-down flow: **Summon & triggers → Navigation → Appearance & wheel layout → Sound → Startup → Diagnostics → Language**. The previously separate "Summon" and "Trigger" sections merged into one "Summon & triggers" group (summon position, hotkey, and double-tap trigger all answer "how do I bring Halo up?"), and the old "Startup & diagnostics" section split into **Startup** (login item only) and **Diagnostics** (replay welcome, reset onboarding, export log) so everyday toggles no longer sit next to troubleshooting entries.
- Moved the **Show ALL profile** toggle out of General → Navigation and into Settings → Apps, directly under the profile bar. It is a profile-scoped switch, so it now lives beside the other profile controls instead of among the wheel-navigation options.

### Profile deepening

- Profiles now own **slot count**, **ambient tint**, and **frequency ranking** (MFU / Balanced / MRU) per scene. Switching profile re-sizes the wheel, re-tints the idle glow, and re-ranks Top-N immediately. Reverses the v1.2 split (where ranking was global) — see `docs/superpowers/specs/2026-05-14-multi-profile-design.md` §3.
- Settings → Apps gains an in-place editor for the active profile's slot count, tint (8-swatch OKLCH palette + "no tint"), and ranking. Settings → General no longer carries any of those three controls; instead it shows a single-line pointer label that switches Settings to the Apps tab on click.
- Profile pills in the Apps tab carry a **color dot** derived from the profile's tint (or an auto-assigned hue from a 6-tone fallback palette when no tint is set), so the active scene reads at a glance.
- Profile pills are **drag-to-reorder** via SwiftUI `.onDrag` / `.onDrop`. Order persists across launches.
- The Halo wheel preview in Settings → Apps now supports **drag-to-swap**: drag any pinned slot onto another slot to swap the two pins (or drop onto an empty slot to move the pin there). Source slot dims to 40 % during the drag; the drop target gets a 2pt accent border. Empty slots can't be drag sources — only drop targets — so an accidental drag from an empty area doesn't quietly unpin its neighbour.
- One-time migration (`halo.prefs.profilesFrequencyMigrated.v1` sentinel) backfills every existing profile's ranking from the previous global value; users keep their MFU / MRU choice across the upgrade and the sentinel prevents the backfill from clobbering per-profile choices on subsequent launches.
- Blank profile creation now inherits the active profile's frequency (mirroring the existing slot-count inheritance), so new scenes start from a sensible baseline.

### App picker

- The empty-slot app picker — both the Settings → Apps sheet and the live empty-slot window — is now a single shared **Finder-style** component: single-line rows of icon + name (the technical bundleID no longer clutters every row), alphabetical. Opening it no longer hitches: scanning runs on a detached task and icons load through the shared `AppIconResolver` cache (top-80 prefetched), instead of the previous synchronous main-thread scan + per-row `NSWorkspace.icon`. App coverage now matches the ALL grid — `/Applications`, `/System/Applications`, and `~/Applications` with depth-2 recursion so Utilities surface — by reusing `GridState.scanInstalledApps()`. Collapses two near-identical pickers (and a third copy of app-scanning) into one.

### Performance

- ALL caches its canonical layout and bounds per hosting view, in addition to the existing spiral-coordinate memoization. Pan/zoom now only recomputes the smooth focus projection and the matching hit-test footprints. In a local 224-app / 240-frame geometry benchmark with `HALO_PERF_LOG=1`, moving keep-out + projection took 41.65 ms and cached layout + projection took 3.70 ms; these are CPU geometry timings, not rendered-frame-rate measurements.
- Action Arc bindings are now decoded once per `AppPreferences` instance and served from an in-memory cache, avoiding repeated JSON work while Settings rows and arc content are recomputed.
- Frequency ties now use bundle ID as a deterministic final key, preventing equal-score apps from changing slots across cold launches.
- ALL grid search results are cached until the app catalogue or query changes, removing repeated full-catalogue filtering during per-cell projection and gesture-driven redraws.
- Startup no longer runs the initial slot refresh twice; `applyPreferences()` already performs the refresh, removing duplicate usage decoding and identity-colour resolution during launch.
- `UsageStore` now memoizes its decoded rolling log while preserving serialized UserDefaults writes, avoiding repeated JSON decoding during bursty activation refreshes.
- Committing a slot reuses one identity-colour ripple panel instead of building a new panel and hosting view on every launch. In a local release benchmark that step dropped from 1.61 ms to 0.05 ms, and it sits between releasing the trigger and the switch.
- Log lines are written to `~/Library/Logs/Halo/halo.log` on a background queue. Each line used to stat, open, append and close the file on the calling thread, usually the main thread during summon and commit (36–41 µs per line locally, more under disk load); callers now only enqueue (1.3 µs). Writes still reopen and append, so several Halo processes can share the file; diagnostic export and quit flush pending lines first.
- The cursor and double-tap poll timers run their tick synchronously on the main run loop instead of allocating a `Task` per tick, and the always-on double-tap timer allows 10% tolerance so the system can coalesce its wake-ups. Idle CPU was already low and shows no measurable change.

### App center and pinning

- The Pin to Slot picker now promotes currently running apps into a dedicated section, keeps Return aligned with the first visible row, and shows a compact running indicator on each matching row.
- Empty search results now have a clear Finder-style state instead of leaving a blank list.
- Pin to Slot is now presented as a spacious adaptive app grid with icon-first tiles, two-line names, and a larger browsing window; the layout surfaces more candidates per viewport while retaining alphabetical grouping and keyboard-first picking.
- The ALL honeycomb now identifies itself as App Center, shows the catalogue size, and surfaces the selected app with a lightweight bottom action hint. Search selection starts at the first match so Return opens the visible result.
- Search attraction is gentler so matched icons keep watchOS-like focus without collapsing into an overlapping centre cluster.

### Fixes

- ALL grid no longer dismisses when the user releases the summon trigger. Pre-fix, `commitFromHold` called `cancel()` in grid mode — turning ALL into a hold-only affordance and dismissing the page the moment the user's finger lifted off Option. Releasing the trigger in grid mode is now a no-op; ESC, clicking outside, Return, or tapping a cell remain the dismiss paths. The wheel still commits on release.
- Wheel summon now keeps the wheel centre much closer to the cursor near screen edges. `RadialPanelFrame.frame` previously clamped the entire panel (incl. 140pt × panelScale of transparent breathing room) inside `visibleFrame`, which pushed the visible disc inward by the full panel padding when the cursor was near an edge — and the subsequent `warpCursorToPanelCentre` had to drag the system cursor a long way to follow. The clamp now constrains only the visible disc, so the panel can poke past the visible edge while the disc stays fully on-screen. Cursor warp distance drops to at most half the disc.
- Profile tab strip drops its drop shadow. The capsule's glass + 0.6pt strokeBorder are enough to separate it from the wheel halo / grid backdrop; the prior `.shadow(.black, radius: 16, y: 6)` produced a visible dark halo around the pill that read as a hard edge on translucent surfaces.

### Internal

- Removes the macOS 12 fallbacks left after the macOS 13 floor: the duplicate legacy General settings form, the hand-written LaunchAgent plist path, the unused `NavigationSplitView` settings layout, and the `CompatGroupedFormStyle` / `CompatNavigationContainer` shims. About now reads macOS 13+.
- `make app` works with Swift Build, the default build system of the current toolchain (Swift 6.4): it builds the universal binary in one pass and asks SwiftPM for the output directory instead of assuming per-architecture `.build` paths.
- `swift test` no longer appends to the user's `~/Library/Logs/Halo/halo.log`; test runs log to a temp directory.
- `swift test` no longer leaves a `halo.prefs.<UUID>.plist` / `halo.tests.<UUID>.plist` in `~/Library/Preferences` for every test that touches preferences; test suites now live in a temp directory and are removed when each test ends.
- `make smoke` drives the golden path on a throwaway copy of `dist/Halo.app` with its own bundle id, preferences, and log directory, and needs no Accessibility or Input Monitoring grant. It covers the hotkey hold-point-release, the Action Arc, ALL grid browse and search, digit-key commit, and hover-plus-Return, and reports summon and switch latency. Double-tap triggers are not covered (they read hardware modifier state).
- `HALO_LOG_DIR` in the launch environment redirects `halo.log` to another directory.
- Drops the read paths for the three legacy v1.0 binding keys (`halo.prefs.pinnedSlots.v1`, `halo.prefs.overflowPins.v1`, `halo.prefs.identityOverride.v1`) — they're now exclusively touched by `migrateLegacyKeysIntoDefaultProfile()`, which still handles direct v1.0 → v1.3.0 jumps.
- New `AppPreferences.reorderProfile(_:to:)` / `setFrequencyProfile(_:for:)` APIs for the Apps tab's per-profile editing surface.
- 17 new unit tests across `BindingProfileFrequencyTests` and `AppPreferencesProfileTests` covering the frequency field, migration sentinel, blank/clone inheritance, and reorder semantics.
- `HaloEngine.top(n:from:)` drops its unused `now` parameter. The 7-day recency window is applied upstream in `UsageStore.allRecords()`, so the engine ranks purely by absolute activation count / last-used — `now` never affected the result and only added a misleading API surface plus a redundant `Date()` allocation on every `refreshSlots`. No behaviour change.

## [1.2.1] — 2026-05-19

### Fix

- `HoneycombGeometry.resolvedCenter` now pushes the resolved cell centre 0.5pt past the inflated avoid rect rather than landing exactly on its edge. `CGRect.intersects` counts edge-touch as intersecting, so the previous implementation could leave a cell visually flush with the keep-out boundary after `resolvedProjectedCenter`'s fisheye iteration loop converged. The 0.5pt epsilon also absorbs the 0.25pt convergence threshold so post-resolution sub-pixel drift can't pull the rendered cell back onto the boundary. Visually invisible (sub-pixel); fixes 5 `HoneycombGeometryTests` failures that had been blocking the Release CI workflow since v1.2.0.

## [1.2.0] — 2026-05-18

### ALL grid (layer 0 — watchOS-style full-screen launcher)

- New built-in **ALL profile** that opens a full-screen, watchOS-inspired honeycomb of every installed app. Enter by Tab from the wheel's top pill bar (or by clicking the 9-dots pill that prepends the bar when Settings → General → Show ALL profile is on).
- Apps are gathered from `/Applications`, `/System/Applications`, and `~/Applications` (depth-2 recursion), deduped by bundle ID. Scan runs once on first entry inside a `Task.detached`, then publishes on the main actor; subsequent entries reuse the cached catalogue.
- **Usage-ranked sort**: apps are scored by recency × frequency × running-bonus (running apps get a small boost) and rendered in spiral order from the centre out. A stronger-than-desktop fisheye lifts the focal core and compresses the rim — large catalogues read as a single focal constellation, not a uniform sheet.
- **Search**: just start typing. Substring match against name + bundle ID; matched icons pull toward the centre via a search-focused projection. Backspace trims, ESC clears.
- **Keyboard navigation**: arrow keys step the selection through neighbouring hex cells using a spatial nearest-in-direction heuristic, not row-major order — keyboard motion lines up with what the user sees after the fisheye projection. Return / Space / Click launches.
- **Pinch + pan**: trackpad pinch zooms 0.5×–2.5× around the cluster centre; two-finger drag or scroll-wheel pans, with bounds clamped so the last icon's visible edge can't disappear past the viewport.
- **Drop-target visual** during a drag (folders / order tweaks land in a follow-up).
- **Drop-shadow gating during pan/pinch**: per-cell shadows render at radius 0 while a gesture is in flight (auto-clears 120 ms after the last gesture event), so SwiftUI skips the offscreen blur pass on ~60 visible cells at high zoom. Restores full polish within one frame of release.
- ProfileTabBar above the cluster locks to the wheel's pre-grid screen position so toggling between wheel and grid leaves the strip visually still.
- Spec: `docs/superpowers/specs/2026-05-18-halo-launch-and-grid-perf-design.md`.

### Perf instrumentation

- New `HaloCore/PerfSignpost.swift` — thin `OSSignposter` wrapper. Always emits signposts under `com.halo.launcher / perf` (zero cost when nothing is recording in Instruments). Set `HALO_PERF_LOG=1` in the launch env to also write ms-precision lines to `~/Library/Logs/Halo/halo.log` for triage without Xcode.
- Measured sites: `applicationDidFinishLaunching`, `applyPreferences`, `refreshSlots`, `DCE.extract` (per icon), `enterGridMode`, `GridState.scanInstalledApps`, `adaptiveSpiralLayout` (per render).
- On-device baseline (Apple Silicon, fresh launch + first ALL entry): cold launch 116–211 ms total; `refreshSlots` first call 13–72 ms then 2 ms on subsequent calls; `DCE.extract` ≈ 1 ms/icon (not the ~100 ms older code comments assumed); `GridState.scanInstalledApps` ≈ 89 ms off-main; `adaptiveSpiralLayout` median 0.09 ms during a 5-second pan (p99 0.11 ms).

### Render-path tightening

- `AppIconResolver` now caches `NSImage` references in a 256-entry process-lifetime `NSCache` keyed by bundle ID. Repeat lookups across the ~15 call sites (wheel, grid, settings, picker, arc) collapse to a dict hit and reuse the already-decoded bitmap rep.
- `GridState.loadApps` warms the icon cache for the top 80 ordered apps on the same detached task after the scan + sort step, so the first ALL render's `IconCell.task` finds icons already memory-resident.
- `cellFrames = nextFrames` is no longer re-published on `panOffset` or `zoomLevel` changes. The dict is only read by hover-repel (selected bundle's centre) and drag drop-target lookup, both of which read RELATIVE offsets that translate / scale together — a one-frame stale dict is invariant under pure pan or pure zoom. Updating per gesture frame was doubling grid()'s body work via @State invalidation. Refresh now happens only on bundle-list change and onAppear.

### Fixes

- `panelScale` now applies to the ALL grid: icon size, hex spacing, and the ProfileTabBar all scale with the user's Settings → Appearance → Panel size slider. Previously only the wheel honoured it, so flipping to ALL at 1.3× snapped everything back to 1.0×.
- Removed the free-floating `SpecularArc` from the ALL grid's atmosphere layer. The wheel pairs it with a halo rim where it reads as glass reflecting off a known edge; on a full-screen panel with no rim it floated as a stray curve in mid-air. Soft centre `RadialGradient` is retained for focus.
- Honeycomb grid pan constraints + icon spacing pass (watchOS feel): cluster centred without the legacy halo cleanup hack, pan limits derived from the layout bounds rather than a fixed margin.
- Summon-to-slot hover jump fix: synchronous seed of `scrollAnchor` from `lastFrontmostBundleID` no longer writes to `state.phase`, eliminating a 1/60s flash through an unrelated slot before settling on the frontmost app's pinned slot.
- macOS 12 / 13 Settings window close no longer crashes — the legacy `SettingsWindowController` teardown path now matches the macOS 14+ flow.

### Docs

- READMEs (English + Chinese) refreshed and slimmed (197 → 113 lines each). New layered Use section: **Wheel · Action Arc · ALL grid**. v1.1.2 + post-v1.1.2 status callout.
- New `docs/STORAGE.md` consolidating the UserDefaults reference table, diagnostic log layout, reset / uninstall recipes, and the `HALO_PERF_LOG` env var. READMEs link out instead of inlining 90 lines of storage detail.
- New `docs/superpowers/specs/2026-05-18-halo-launch-and-grid-perf-design.md` recording the perf instrumentation + Caches plan and D-list of measurement-driven follow-ups.

## [1.1.2] — 2026-05-15

### Action Arc (二段手势, layer 2)

- Tap **⇧** or right-click (also two-finger tap on trackpad when "Secondary click" is enabled) to open an **Action Arc** — a small fan of 4 chips that pops out from a single app's slot. Layer 1 (the wheel) stays visible underneath. Tap the same trigger again to dismiss; tap on a different slot to re-anchor in one press.
- Fixed chip layout: **Quit · Fullscreen-toggle · Hide · Custom**. Position and colour are stable across every app (red / yellow / blue / green) so the muscle memory carries between contexts.
- Fullscreen reads / writes the focused window's `AXFullScreen` attribute (same path Magnet / Rectangle / Raycast use). Requires Accessibility; the chip dims with a yellow indicator until permission is granted, and the first commit triggers the system trust prompt. The rest of Halo's core path stays AX-free.
- Custom chip is one user-defined action per app. Three kinds:
  - **Keyboard shortcut** — Halo activates the bound app then posts a `CGEvent` for the parsed combo (`cmd+shift+n` / `⌃⌥F` / `F12` etc.). Needs Accessibility.
  - **Run Shortcut** — `shortcuts://run-shortcut?name=…`, no extra permission.
  - **AppleScript** — `NSAppleScript` dispatched off the main thread, so long scripts don't freeze Halo.
- Commit semantics: chip hovered → run chip; otherwise the cursor's slot wins (layer-1 commit dismisses the arc and switches to that app). Empty custom chip → opens Settings → Actions pre-targeted to the bundleID.
- Cursor always lands at Halo's geometric centre on summon, even when the panel is clamped by a screen edge (cursor warp via `CGWarpMouseCursorPosition`).
- New Settings → **Actions** tab: left column lists configured apps, right column shows the chip preview + single-action editor.
- Arc geometry scales with the user's wheel layout (`arcRadius = visibleOuterRadius + 110`). Chip pop-in animation replays on re-anchor.
- Spec: `docs/superpowers/specs/2026-05-14-action-ring-design.md`. Mockup: `mockups/halo-action-arc.html`.

### Animation + Liquid Glass polish

- New **`Sources/HaloUI/Animation+Halo.swift`** centralises every wheel-side ease and spring (`snap` / `echo` / `surface` / `chipPop` / `confirmBounce` + `arcChipStagger`) with a single `reduceMotion` branch. Adjusting the wheel's "feel" is now a one-file change instead of scattered `easeOut(duration:)` calls across `RadialView` / `ActionArcView`.
- **Animation timings tightened**: hover-tracking reactions (sector reveal, slot icon scale, halo glow, key-hint scale) standardised at 100ms (down from 120-140ms). Action Arc chip pop-in spring is now `response 0.30 / damping 0.72` with 22ms stagger (was 0.36 / 0.78 / 30ms) so four chips read as a quick fan-in. Hub icon crossfade uses a single `echo` (140ms easeOut) instead of the default transition.
- **Empty-slot breathing is now lazy**: the dashed `+` placeholder only animates while the cursor is on the wheel; idle Halo no longer drives a `repeatForever` per empty slot. Reduce Motion path stays fully static.
- **Soft-edge anti-aliasing**: introduced `HaloUI.Geometry.softEdgeStart = 0.80` (independent from `visibleOuterFactor = 0.84` which still anchors icons / digit-key hints / Arc geometry) plus a `LegacyAntialiased` modifier wrapping `drawingGroup()` on macOS < 26 (Liquid Glass on 26+ already composites at high quality and the offscreen pass would forfeit content-aware refraction). Combined with merging the wheel disc's double-shadow stack into one (`radius 28 / y 14 / 0.34`), this kills the visible "tire tread" rim stair-stepping in both light and dark mode.
- **`WheelChrome` token tweaks**: `hub-fill` 48 → 32 % (dark) / 16 → 10 % (light); `hub-inner-shadow` 55 → 40 % (dark) / 30 → 22 % (light) so the hub reads as a depression rather than a punched hole. `halo-specular-peak` 78 → 88 % (dark) so the 12-o'clock highlight survives the weight-shadow on OLED backdrops. `slot-idle-stroke` removed entirely; the `slot active` 1.4pt accent stroke removed too — the inner glow blur (4 → 8 pt) carries the "lit from within" reading.
- **Action Arc chip light-mode**: new `ArcChipChrome` mirrors `WheelChrome`'s split. Light mode goes translucent-white glass + neutral grey idle glyphs (so the yellow Fullscreen icon stays legible on a near-white wheel); dark mode keeps the original black glass + accent-tinted glyph reading. Hovered chip still tints the glyph to its accent in both modes.
- **Anchored slot label suppression** (correctness fix): the `labelOverlay` guard was three branches under `@ViewBuilder` + `GlassEffectContainer`'s `glassEffectID` morph, which leaked the anchored slot's label on top of arc chips on macOS 26+ even after its content was gone. Flattened to a single boolean expression. Suppression is now scoped to *only* the anchored slot — hovering a different sector while the arc is up still shows that sector's app name (the user is now reading "what's this neighbour?", and the arc's chips are far enough off-axis to not collide).

### 多 Profile / 场景环 (Apps tab)

- New: **Binding profiles** — named bundles of pinned apps and their identity-colour overrides, switchable from a pill bar at the top of Settings → Apps. Click a pill to switch; click `+` to create (Blank or Clone of active); right-click / long-press for rename / duplicate / delete. Active pill is materialized and accent-bordered.
- Scope is intentionally minimal: a profile owns *pins + overflow + identity overrides only*. **Slot count, frequency profile, whitelist, hotkey, layout, language, sound** — all stay user-global and apply across every profile. The General / Whitelist / About tabs, the sidebar, and the menu bar are unchanged.
- Migration is automatic: existing v1.1.x users see their prior pins / overrides under a single `Default` profile on first launch. Legacy `UserDefaults` keys (`pinnedSlots.v1` / `overflowPins.v1` / `identityOverride.v1`) are kept as a rollback safety net through the next minor and removed afterwards.
- The global `slotCount` setter resizes the active profile's pin array in-line so overflow behaviour is identical to v1.1. Inactive profiles keep their previous pin-array length and lazily realign on next mutation.
- 19 new tests (`BindingProfileTests` + `AppPreferencesProfileTests`). Existing `AppPreferencesTests` (12/12) and `AppPreferencesBoundsTests` pass unchanged. Total suite 115/115.

### Wheel UX

- Hover hit-test reach extended to 1.5× the wheel diameter. The cursor now counts as hovering a sector anywhere within `reachDiameter` (= `haloDiameter × 1.5`) of the wheel centre — about a quarter wheel-radius of invisible cushion outside the visible disc. Pointing at the rim is no longer finicky; pulling the cursor far past the cushion still cancels on trigger release. Lives behind a single `HaloUI.Geometry.reachDiameter` constant so the factor can be retuned (or surfaced to Settings) without touching the geometry layer.
- 6 new tests (`RadialReachHitTestTests`) cover hits outside the wheel but inside reach, misses past the reach radius, deadzone misses, the cardinal-direction sweep, and the boundary case.

## [1.1.1] — 2026-05-14

### Build consistency

- Removed the `#if compiler(>=6.3)` guards around every Liquid Glass call site (`RadialView`, `OnboardingOverlay`, `WelcomeWindow`, `GeneralSettingsTab`). The `glassEffect()` API ships with the macOS 26 SDK in any Xcode 26.x, so the compile-time gate was excluding Xcode 26.0–26.3 builds (including the GitHub `macos-26` runner's default Xcode 26.2 / Swift 6.2.3) and shipping a v1.1.0 release binary with **zero** Liquid Glass symbols — the wheel silently fell back to a flat `NSVisualEffectView(.hudWindow)`. Liquid Glass now reaches macOS 26 users regardless of which Xcode 26.x compiled the binary.
- CI (ci.yml + release.yml) now explicitly `xcode-select`s the newest `Xcode_26.*.app` on the runner before showing the toolchain, so future GitHub runner image changes can't silently downgrade the SDK.

### Visual

- macOS 12–15 hover tint on the wheel boosted from 6 % → 14 % (only on the legacy `NSVisualEffectView` path; macOS 26 stays at 6 % because Liquid Glass already produces content-aware refraction). Compensates for the inert legacy material so the hovered identity colour still reads on the disc.

## [1.1.0] — 2026-05-14

### Settings panel

- Rebuilt around a sidebar (General / Apps / Whitelist / About). On macOS 13+ uses native `NavigationSplitView` + `Form(.grouped)` — translucent sidebar, accent-tinted selection pill, Liquid Glass on macOS 26. macOS 12 falls back to a custom HStack. Default frame 880×720, min 760×600, resizable.
- General → Navigation: scroll-to-switch-slots / digit-key commit (now via keyCode table covering `1–9 0 - =`) / highlight-frontmost-on-summon (refactored to a non-rendering `scrollAnchor` after a hover-flash regression — see hit-test fix below).
- General → Appearance: `Panel size` slider applies a renderer-time scale (0.80–1.50x) to the whole wheel; live hit-test now divides gesture coords by the scale (regression fix; pre-fix a 1.3x panel caused the next slot to flash and silently commit the wrong app).
- General → Trigger: double-tap picker now offers five keys (⌥ Left, ⌥ Right, ⌘, ⌃, Mouse 3 Middle). State machine moved into `DoubleTapMonitor`; keyboard path uses `flagsChanged` with keyCode discrimination (kVK 58/61/54/55/59/62) since `NSEvent.ModifierFlags` doesn't expose a stable left/right bit. `CommandLongPressMonitor` removed.
- Arrow-key navigation now shares the same `SlotCycle` anchor logic as the scroll wheel.
- Display language picker localises in-app — restart required to apply.

### Whitelist (new)

- New `Whitelist` tab + preference key `halo.prefs.whitelist.v1` (`[String]` of bundle IDs). When the frontmost app is whitelisted, both `HaloHotkey` and `DoubleTapMonitor` short-circuit before firing — Halo is silent in that app. Carbon registration stays installed so the chord never escapes to other apps mid-session.
- `WhitelistSuggestions.installedSubset()` seeds Xcode / VS Code family / JetBrains / Figma / Sketch / Adobe / Blender / Unity / Roblox Studio / Parallels / VMware / Microsoft RDC — only apps actually installed get included via `NSWorkspace.urlForApplication`. No auto-seed on first launch; user-driven "Apply recommended" only.

### Runtime safety

- DoubleTapMonitor + AppDelegate global `NSEvent` monitors now extract sendable primitives in the closure and hop to MainActor via `Task { @MainActor in }` instead of `MainActor.assumeIsolated`. Fixes Swift 6 strict-concurrency drift and silent main-thread requirements.
- `Switcher.switchToAsync` awaits `NSWorkspace.openApplication`'s real completion handler — corrupt / moved / quarantined bundles now drop into shake-and-dismiss instead of optimistic ripple-and-vanish.
- `UsageStore` prunes the 7-day window on every write (was read-only filtered, JSON grew unbounded).
- `AppPreferences` whitelist is cached as a `Set<String>` inside AppDelegate; hot-path gate no longer decodes JSON per keypress. `registerHotkey()` now only fires when the chord actually changed (was running ~10×/sec while dragging Panel Size slider).
- `DoubleTapMonitor` switched back to passive state polling (25 Hz Timer reading `CGEventSource.keyState` for keyboard, `NSEvent.pressedMouseButtons` for middle mouse) instead of `NSEvent.addGlobalMonitorForEvents`. **Halo no longer requires Accessibility permission for any trigger path** — the global-monitor approach was an interim v1.1 implementation choice; `CGEventSource.keyState` is keyCode-aware so left/right Option/Control distinctions are preserved. Drops the launch-time AX alert and `AXIsProcessTrusted()` probe.

### Localization

- en + zh-Hans translations added for every new section (sidebar, navigation toggles, trigger picker, panel size, whitelist UI, DoubleTapTrigger labels).
- zh-Hans Frequency profile uses Chinese short labels (`最常用 / 平衡 / 最近用`).

### Tests

- 57+ tests across `HaloCoreTests` + new `HaloUITests` target. Regression coverage for `SlotCycle` anchor priority, `RadialGeometry.sectorIndex(forGestureLocation:…)` panelScale hit-test, and `HaloState.scrollAnchor` lifecycle. v1.0 had 27 tests.

## [1.0.0] — 2026-05-13

First public release.

### Halo

- Radial Halo wheel with 4 / 6 / 8 / 10 / 12 configurable slots; slot 0 is always at 12 o'clock, the rest sweep clockwise.
- **Liquid Glass** disc + label chip on macOS 26 (Tahoe): native `glassEffect` surfaces, `GlassEffectContainer` so the label morphs between slots via `glassEffectID`. macOS 14 / 15 fall back to a hand-composed `NSVisualEffectView` (`.hudWindow` / `.behindWindow`) with the same visual recipe.
- Feathered radial-alpha disc edge: no hard rim stroke; the wheel dissolves into the desktop.
- Pie-slice `SectorShape` with 1° angular gaps between slots — no overlapping strokes. Full-colour app icons at 48 pt; running-state dots; empty-slot dashed marks with a breathing pulse.
- Identity-colour-driven hover treatment: per-slot accent stroke + inner glow + radial halo glow + 5 % whole-disc tint, all `plusLighter` blended so the brand colour lights the glass rather than painting on top.
- Centre hub previews the hovered app's icon; falls back to the system frontmost app when nothing is hovered.
- 60 fps cursor timer in the host `NSPanel` drives hover updates — `.onContinuousHover` doesn't fire reliably for non-activating panels.
- Arrow-key cycling, digit-key direct selection, click to commit, `ESC` to cancel, drag-out to dead-zone to cancel.
- Vignette ripple on commit in the slot's identity colour.

### Triggers

- Primary global hotkey via Carbon `RegisterEventHotKey`. Default `⌘⌥Space`. Press to summon, release to commit the highlighted slot.
- **Double-tap ⌘** as a single-handed alternative: tap ⌘ alone (≤ 200 ms), release, tap again within the configurable window (default 300 ms, range 0.15–0.50 s). Hold the second press to navigate, release to commit. State-machine implementation that's robust against ⌘+key chords held a little long.
- Menu-bar icon for keyboard-less summon and quick access to Settings.

### Identity colour

- Chroma-weighted hue histogram extractor (24 bins) replaces the earlier CIKMeans pipeline. K-means at k=3 collapsed small brand glyphs into white-background clusters; the histogram preserves every chromatic pixel and lets the dominant hue win on its own merit. Handles premultiplied alpha; ignores near-greyscale and near-extreme-lightness pixels.
- OKLCH-space conflict resolver: lower-frequency slots whose extracted hue lands within `360°/N × 0.6` of a previously locked neighbour are pushed by `360°/N × 0.4`, **at most once per resolve pass** so the cascade can't turn a green icon into pink.
- Locked Hue-8 palette is available as a fallback when N=8.
- Per-pinned-app override via a native `ColorPicker` in Settings → Colors.

### Settings

- `NSWindow` + `NSHostingController` Settings panel with five tabs: Behavior / Hotkey / Pins / Colors / About.
- Form-grouped controls (Picker, Toggle, Slider, ColorPicker) per macOS HIG.
- Hotkey tab uses a `KeyCaptureView` to rebind the primary chord live; the displayed key cap is a Liquid Glass surface that tints accent during capture.
- Pins app picker uses `NavigationStack` + `.searchable` in the toolbar, with `Cancel` as a `ToolbarItem(.cancellationAction)` — no hand-rolled search bar.
- Slot pins survive slot-count changes; overflow is preserved and surfaced in a "Hidden pins" section.

### Activation tracking

- 7-day rolling activation log per app, stored in `UserDefaults`.
- Three frequency profiles: MFU-only (count), Balanced (count × recency), MRU-only (timestamp).
- System processes (`loginwindow`, `WindowManager`, `Dock`, `controlcenter`, `systemuiserver`, `notificationcenterui`, `SecurityAgent`, `coreservices.uiagent`, `Spotlight`, `PowerChime`) are filtered out twice: at write time via `NSRunningApplication.activationPolicy == .regular`, and at read time via an explicit blocklist so stale records can't haunt the Top-N.

### Build / distribute

- Pure Swift Package, single `Package.swift`. Deployment target **macOS 12**.
- Ships as a **universal binary** (`arm64` + `x86_64`) via `lipo` inside `scripts/build-app.sh`.
- Settings UI uses macOS-13-and-up APIs (`formStyle(.grouped)`, `NavigationStack`, two-arg `onChange`) where available, with compat shims in `Sources/HaloUI/PlatformCompat.swift` for macOS 12.
- `make app` produces an ad-hoc-signed `dist/Halo.app`.
- `make dist` packages a redistributable zip.
- `make install` copies into `/Applications`.
- Launch-at-login via a generated LaunchAgent `.plist`.

### Permissions

None. No Accessibility, no Input Monitoring, no Full Disk Access. The whole switching loop runs on `NSWorkspace` notifications, Carbon hotkeys, and synchronous `NSEvent.modifierFlags` polling.

### Tests

- 27 unit tests covering: usage store TTL & rollup, switcher launch / activate paths, OKLCH round-trip, identity conflict resolution (single-push cap regression), preference clamping.
