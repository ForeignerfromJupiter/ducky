# Ducky

Native macOS menu bar app that routes audio to the right device, gives each app its own volume,
and lowers music automatically when a call starts (see `docs/PRD.md`, written when the app was
called "Audio Router").

**Naming:** the app was renamed from Audio Router to Ducky on Nov 8, 2026, and the package
from AudioRouterKit to DuckyKit on Nov 9. Kept on purpose: bundle ID `com.ashik.audiorouter`
(macOS ties Accessibility, System Audio Recording, launch at login and the settings file to it),
`~/Library/Application Support/AudioRouter/settings.json`, and the `com.ashik.audiorouter` log
subsystem. Don't rename those without a migration plan.
**Status (Dec 31, 2026):** shipped 0.2.5 publicly (0.2.1 crash reports; 0.2.2 DDC re-lookup, 17 ms taps; 0.2.3 self-update,
mic follows the sound; 0.2.4 can't-play warning, dictation apps aren't calls; 0.2.5 new "Big number" menu, one app on another
output, scenes, Movie mode, volume keys for DDC monitors, headset mic only for calls, lower the next output when headphones
disconnect, typed volumes, taps fade out when removed). Next: Brave extension for per-tab volume; BenQ brightness/contrast (DDC).
Human-facing docs: `ARCHITECTURE.md`, `CONTRIBUTING.md`. Keep them in step with this file.
Ideas for later phases go in `docs/NOTES.md`, not in code.

**Revised phase order** (agreed with Ashik on Nov 8, 2026; supersedes the PRD's milestones):
1.5 redesign + auto-switch ✅ → 2 call mode (mic detection, menu bar badge, "switch for this
call?" suggestion with optional automatic mode, excluded apps) → 3 process-tap engine: per-app
volume ("Playing now" sliders) + BenQ software volume + volume keys → 4 BenQ brightness/contrast (DDC).

## Build, test, run

```bash
xcodegen generate                                   # after any change to project.yml or adding/removing App/ or CLI/ files
scripts/build.sh                                    # xcodegen + Debug build of app + CLI; fails on any compiler warning
swift test --package-path Packages/DuckyKit         # unit tests (fast, no signing)
xcodebuild -project Ducky.xcodeproj -scheme Ducky -destination 'platform=macOS' -derivedDataPath build/DerivedData test
scripts/install.sh                                  # Release build → /Applications/Ducky.app, relaunch
scripts/release.sh                                  # archive → Developer ID → notarized + stapled → build/release/Ducky-<version>.zip
scripts/readme-screenshots.sh                       # Debug app renders the popover with sample data → framed PNGs in docs/images/screenshots
build/DerivedData/Build/Products/Debug/ducky list|defaults|watch|apps|volume|ddc|crash-report|update|check-outputs|bench|set-output|set-input|set-alert
```

- `Ducky.xcodeproj` is generated and git-ignored; `project.yml` is the source of truth.
- Icon preview: `"/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool" App/AppIcon.icon --export-image --output-file /tmp/icon.png --platform macOS --rendition Default --width 512 --height 512 --scale 1`
- README screenshots are rendered, not screen-grabbed: `Ducky --export-readme-screenshots <dir>`
  (Debug builds only, App/ReadmeScreenshots.swift) draws MenuContentView with a sample-data
  AppModel (`AppModel(previewSettingsURL:)`, no hardware/network) in an off-screen window that
  reports itself key; `isReadmeRender` swaps the mini switches for a same-size replica (macOS greys
  switches in an inactive app). `scripts/frame_screenshots.py` (Pillow) adds corners, edge, shadow,
  gradient; README.md uses them from docs/images/screenshots.
- GitHub: open source (MIT) at `ForeignerfromJupiter/ducky` (code, issues, Releases). The
  private `ForeignerfromJupiter/ducky-dev` keeps the history from before it went public; never
  push that history to the public repo. To ship: bump MARKETING_VERSION and
  CURRENT_PROJECT_VERSION, `scripts/release.sh`, commit + tag `vX.Y.Z`, push, then
  `gh release create vX.Y.Z build/release/Ducky-X.Y.Z.zip build/release/Ducky-X.Y.Z.zip.sha256
  -R ForeignerfromJupiter/ducky --latest` (/releases/latest skips pre-releases).
- Build output goes to `build/DerivedData` (git-ignored).
- Every step must build with **zero warnings** (Swift 6 language mode, strict concurrency complete).
- Manual hardware checklist: `docs/TESTING.md`.

## Setup facts

- Swift 6, SwiftUI `MenuBarExtra(.window)`, `LSUIElement`, macOS 15+, no third-party dependencies.
- Not sandboxed, hardened runtime on, automatic signing. Bundle IDs: app `com.ashik.audiorouter`,
  CLI `com.ashik.audiorouter.cli` (`DUCKY_BUNDLE_ID`).
- Signing lives in `Config/Signing.xcconfig`: ad-hoc ("Sign to Run Locally") by default so anyone
  can build; the maintainer's git-ignored `Config/Signing.local.xcconfig` sets team `HVFYWZDVQH`
  (Individual) and Apple Development. Don't put a team back into project.yml.
- Releases are Developer ID–signed and notarized (since Nov 8, 2026). `scripts/release.sh` uses
  Xcode's account session: Developer ID comes from Apple's cloud-managed certificate (no private
  key in the keychain, so `security find-identity` still shows only Apple Development), and
  notarization is an `-exportArchive` with destination "upload" + `-exportNotarizedApp`. No
  passwords or API keys. Export options live in scripts/export/. Needs the Apple Developer
  Program License Agreement accepted (Apple returns "PLA Update available" otherwise).
- /Applications on the maintainer's Mac holds the *released* (Developer ID) app since 0.2.5 (agreed Dec 25, 2026), so it updates
  itself like everyone else's. Don't run `scripts/install.sh` there without asking: it installs an Apple Development build, which
  changes the code identity and makes macOS ask for Accessibility and System Audio Recording again.
- Settings: `~/Library/Application Support/AudioRouter/settings.json` (shared by app and CLI).

## Layout

```
Config/Signing.xcconfig     signing defaults (ad-hoc); optional git-ignored Signing.local.xcconfig
project.yml                 XcodeGen spec: Ducky (app), ducky-cli (tool target, binary `ducky`), test scheme
                            (targets differ by more than case: macOS paths are case-insensitive)
App/AppIcon.icon            Icon Composer icon: one white line (a sound wave rising into a ring,
                            drawn from scratch) on near-black; SVG in Assets/.
                            Resources file in project.yml; preview with ictool (see Build)
App/                        SwiftUI app target — UI only, no Core Audio
  DuckyApp.swift            MenuBarExtra + Settings scenes
  AppModel.swift            @MainActor @Observable glue: monitor + store + switcher; monitor updates, lock
  AppModel+Calls.swift      call switching, per-app volume and ducking (applyVolumes)
  AppModel+VolumeKeys.swift volume keys → monitor volume; VolumeHUD.swift is the on-screen display
  AppModel+Scenes.swift     save/use scenes; SceneIntents.swift is the Shortcuts action
  UpdateModel.swift         daily update check, download/verify/install, relaunch
  Menu/                     popover (see Conventions): MenuContentView (layout), OutputHeader (output buttons, call offer),
                            MainVolume (big number), VolumeBars (bars + mouse/keys), AppRows, MicrophoneRow, DevicePicker
                            (choice panel), SceneBar (bottom row), Banners (notices), MenuStyle (colours), Controls
  DeviceSymbol.swift        DeviceIcon → SF Symbol; MenuBarIcon (template asset, speaker.slash when muted)
  Assets.xcassets           MenuBarIcon: SVG template (20×16 pt, 1.35 pt stroke) matching the app icon
  Settings/                 Devices (icon/rename/hide), Auto-switch (priority lists), General
  LaunchAtLogin.swift       SMAppService.mainApp; UI shows live status, never a stored flag
CLI/main.swift              ducky debug tool
Packages/DuckyKit/          local Swift package with all logic, shared by app, CLI and tests
  Sources/DuckyKit/
    CoreAudio/              THE ONLY PLACE WITH UNSAFE POINTER CODE
      AudioObject.swift       typed get/getArray/getString/set/channelCount on PropertyAddress
      PropertyListener.swift  AudioObjectAddPropertyListenerBlock; removed on cancel/deinit
      HardwareObserver.swift  owns system + per-device listeners
      AudioSystem.swift       public safe API: snapshot(), defaults get/set, readDevice
      AudioVolume.swift       output volume/mute (main element, else preferred stereo channels)
      AudioProcesses.swift    apps playing/recording (process object list) + helper → app lookup
                              (parent PID via sysctl, bundle-ID prefix, WebKit → Safari)
    Display/DisplayAudio.swift  monitor volume/mute over DDC/CI (private IOAVService I2C), matched to
                            the audio device by EDID UUID (= DisplayPort audio UID); serial queue,
                            coalesced writes
    Engine/                 ProcessTap, AppVolumeEngine (serial queue, diffed apply, debug stats
                            every 3 s), AudioCapturePermission (TCC preflight/request via dlsym)
    Engine/MovieMode.swift  Movie mode's sound processing (runs in a tap's IO block)
    Display/VolumeKeyTap.swift  event tap for media keys; Display/MacLid.swift lid state
    AppRoutes.swift         pure: single apps on an output of their own
    AppTint.swift           pure: an app's bar colour from its icon, readable on light and dark
    MenuOutputs.swift       pure: which outputs get a round button, short names
    HeadphonesGuard.swift   pure: when to lower the output after headphones disconnect
    VolumeText.swift        pure: a typed percentage → level
    VolumeKeys.swift        pure: decode volume keys, 16/64 steps
    CallDetector.swift      pure: call state from mic use, grace period
    DictationApps.swift     pure: dictation apps and AI assistants (Hex, Claude, ChatGPT…) that don't count as calls by default
    Browser/                tab labels (BrowserTabParser), Accessibility reader, BrowserTabMonitor
    Model/                  AudioDevice, AudioSnapshot, OutputVolume, AudioClient/AppActivity,
                            TransportType, DeviceIcon,
                            SnapshotDiff, DeviceQuery
    Settings/               AppSettings / DeviceRecord (Codable), SettingsStore (JSON, atomic)
    DeviceMonitor.swift     @MainActor @Observable live snapshot
    DeviceSwitcher.swift    set default output / input / alert output by UID
    VolumeControl.swift     set volume / mute by UID
    DeviceCatalog.swift     pure rules: hidden-by-default, display names, icons, menu lists, sort order
    DevicePriority.swift    pure rules: priority-list seeding/insertion, preferred device, reorder
    AutoSwitchEngine.swift  pure state machine: which switches to make after a snapshot change
  Tests/DuckyKitTests       Swift Testing; Fixtures.swift models the PRD's target desk setup
```

## Conventions

- **Apps playing/recording** come from `kAudioHardwarePropertyProcessObjectList` (no permission);
  they're in `AudioSnapshot.clients`, merged per app by `AppActivityList`. Browsers play every tab
  through ONE helper process, so tabs can't be told apart at the Core Audio level.
- **Unsafe and private-API code stays in `CoreAudio/`, `Display/` and `Engine/`.** Everything
  else uses `AudioSystem` / `AudioObject` / `DisplayAudio` / `AppVolumeEngine` APIs.
- **Per-app volume (Engine/):** one `ProcessTap` per (app, output device): `CATapDescription(processes:
  deviceUID:stream: 0)` with `.muted`, private aggregate on the same device, IO block
  copies tap → output × gain (slewed ~350 ms, no locks/allocations; `AppVolumePlan.startGain`: an app that
  just started playing starts at its own volume, one already playing fades, a replaced tap carries on
  from the old one, which stops only after the new one runs); the aggregate asks for a 256-frame
  buffer (17 ms extra delay instead of 28 ms at the default 512). Apps at 100% and unmuted get
  no tap. Taps are created ONLY when System Audio Recording is confirmed authorized — a tap
  without permission mutes the app and delivers silence. Ducky's own process and private
  aggregates (`AppVolumePlan.aggregateUIDPrefix`) are filtered out of every list.
  A tap that's no longer needed fades to full over 350 ms before it's destroyed (`release`), unless its
  app stopped playing; being wanted again mid-fade keeps it.
- **Movie mode (Engine/MovieMode.swift, `movieModeApps`):** per app, from the film icon in AppRow; gives
  the app a tap even at 100%, never while that app is in a call. Speech band lifted in the centre
  (mid), rumble lowered, a volume rider (`curve`: quiet scenes up to +8 dB, loud ones down to −10 dB,
  near-silence untouched), then a −1 dB limiter; no look-ahead. On/off fades via `mix`. Costs ~0.05% of
  a core. Real-time code: no allocation or locks in `process`.
- **Scenes (Model/AudioScene.swift, `scenes`, `lastSceneID`):** a saved setup: output + level, every known
  app's volume/mute/Movie mode, and the mic only if it isn't the one the rules would pick
  (`AutoSwitchEngine.holdMic` keeps it through the output change). Using one sets the output's volume
  *before* switching to it, counts as a manual pick (moves the lock), leaves apps met since saving alone,
  and names devices that aren't connected. "In use" ignores the output level. New `AudioScene` properties
  must be optional. `UseSceneIntent` reaches the app through `AppModel.shared`.
- **Calls on speakers (CallSwitching.swift):** `OutputKind` classifies outputs by icon (user's or
  automatic; Bluetooth with speaker-ish names → speaker): headphones / built-in speakers / speakers /
  other. If a call plays through `.speakers`, `CallSwitchPlan` targets the Mac's built-in speakers;
  headphones and input are never touched. `CallSwitchMode` off/suggest (default)/automatic.
  `CallSwitchCoordinator` (pure): call start, mid-call output change (re-offer / withdraw), Switch /
  Not now (not re-offered on the same output), restore after the call only if still Ducky's.
  Suggestions: the target's button in the menu becomes "Move call" + `CallNotifier` (notification with Switch/Not now). Menu bar
  shows a dot during calls (MenuBarIconCall asset).
  After a move the menu offers "Move back" (`moveBack`: not offered again on that output).
- **The menu ("Big number", picked by Ashik on Dec 31, 2026, after rejecting the wavy "Woven" one):** one big number and bar for
  everything on the output in use, then a row per app: its own bar (icon's colour), and a round button for where that app plays.
  Rules from Ashik: no wavy or decorative lines, no modes (nothing on screen may change meaning when something else is
  clicked), output buttons stay round and at the top, no call banner (the target's button becomes a small "Move call").
  `OpenPicker` = the one open choice (`DevicePicker` panel, closes after a pick). Rows keep their order when an app moves.
  Bars take the mouse in an AppKit view (`BarMouse`). A lowered app's bar shows its call level and a mark where it goes back
  to; dragging it then counts for this call only (`callLevels`). Clicking an app's icon mutes it. "All apps" reads "Apps on
  BenQ" while an app plays elsewhere.
  Try it safely with `Ducky --sample-menu everyday|four|routed|call|many|quiet|notices --sample-do "icon@1;drag:178,145,250,145@2;shot:/tmp/a.png@3"`
  (Debug; sample devices, sound untouched, scenes do nothing); `--export-readme-screenshots <dir> --all-states` draws every state.
- **One app on another output (AppRoutes.swift, pure; `appOutputs`: app key → output UID):** a `TapSpec` with `isMoved`: a stereo
  mixdown tap (`stereoMixdownOfProcesses`, follows the app on any device) played on the chosen output by a private aggregate; macOS
  resamples. `AppRoutes.heard` is the snapshot as it's heard (moved apps on their chosen output): use it for the menu, volumes,
  calls and output health, but the raw snapshot for `specs`, `active` and default-device logic. Paused apps are *held*: a
  `.muted` tap in an aggregate that isn't running, so they don't blip on the old output and nothing keeps the Mac or a Bluetooth
  device awake (a muted tap without an aggregate silences nothing). A disconnected choice is kept but unused; picking an output
  for everything clears the choices equal to it. The microphone can't be chosen per app: macOS doesn't allow it.
- **Taps mute with `.muted`, not `.mutedWhenTapped`:** the latter waits for the first IO cycle, and the app was heard at full
  volume for a few ms each time a tap was replaced (measured).
- **Headphones disconnect while playing (HeadphonesGuard.swift, pure; `lowerWhenHeadphonesDisconnect`, on by
  default):** lowers (never raises) the output the sound lands on to `headphonesDisconnectLevel` (25%), before
  auto-switch or the lock moves the sound there. Only if the headphones were the default output and playing
  within 3 s; once per output, 3 s window; not after a manual pick. Shows the volume HUD.
- **No boost past 100%** (decided with Ashik, Dec 31, 2026): risk to ears and speakers, and distortion.
- **Lock (`DeviceLock`):** puts the locked output/input back whenever connected; pauses
  auto-switch and call switching; picking a device in Ducky moves the lock.
- **Crashes (App/CrashReporter.swift, App/CrashRelauncher.swift, Crash/CrashReport.swift):** on launch
  (and after a crash-reopen, again at +5/15/45 s, and on popover open) Ducky scans
  `~/Library/Logs/DiagnosticReports/Ducky-*.ips` newer than the last check (first run only records
  "now"); MetricKit crash diagnostics are a second source (ignored within 48 h of an .ips prompt).
  The popover offers Send report → pre-filled GitHub issue form (`crash_report.yml` in the public
  repo; only versions, exception and top frames, never paths/keys/IDs; "+" encoded) / Show file /
  dismiss. Nothing is sent automatically. A `/bin/sh` watcher reopens Ducky if it ends without a
  clean-exit marker (written on willTerminate, SIGTERM, SIGINT); 3 crash-reopens in 10 min stop it.
  Only one Ducky runs: a second copy activates the first and exits before creating its model.
  Debug-only `--debug-crash-after <s>` crashes on purpose; `ducky crash-report [file]` shows what
  would be sent.
- **Updates (Updates/, App/UpdateModel.swift):** daily GET of the public repo's latest release,
  retried after 5 min, 15 min, then hourly when it fails (`UpdateSchedule`); version compare via `AppVersion`; popover banner + Settings › General. Self-update needs the
  release assets `Ducky-<v>.zip` + `.zip.sha256` on github.com: `UpdateInstaller` downloads into
  a staging folder on the app's volume, checks the SHA-256, unzips with `ditto`, and requires a
  Developer ID signature from the *running copy's own team* + same bundle ID + expected version,
  then swaps the bundle (`replaceItemAt`) and a `/bin/sh` helper reopens it after a clean quit
  (`updatedFromVersion` default → "Ducky updated to X" banner). Automatic installs
  (`installUpdatesAutomatically`, default on) wait until no call, no call suggestion and popover
  closed; the "Install and Relaunch" button does it right away. Only Developer ID copies update in place: ad-hoc builds can't verify, and replacing the
  maintainer's Apple Development install would cost its TCC permissions, so those open the page.
  Test from Debug: `--debug-update-from <old version>` (copy the app somewhere writable, quit the
  installed Ducky first); `ducky update <old version>` downloads + verifies without installing.
- **Calls and ducking:** `CallDetector` (pure): any non-background app using the mic = call,
  minus dictation tools and AI assistants (`DictationApps`: known bundle IDs, or "whisper"/"dictat…" in the name) and
  the user's "Starts a call" choices (`callTriggerExclusions`/`callTriggerInclusions`, which win;
  `AppSettings.triggersCall`), held for `callEndGraceSeconds`. `AppVolumePlan.specs` lowers
  every other playing app to own volume × `duckLevel` unless in `neverLowerApps`. A call app on
  several devices is split: call on the non-default device(s), its media on the default output
  gets lowered (`callDevices`). Per-device app volume (`appDeviceVolumes`) when an app plays on
  several devices; app-wide otherwise. AppModel
  re-evaluates on every snapshot and when the grace period ends.
  Never import CoreAudio C calls into App/ or CLI/.
- **Devices are keyed by UID** (`kAudioDevicePropertyDeviceUID`). `AudioObjectID` (`objectID`) is
  transient — never persist it, never switch by it; `DeviceSwitcher` resolves UID → ID at call time.
  `modelUID` is recorded too, for re-matching devices whose UID changes (phase 2+).
- **Monitoring is incremental (built to scale):** every listener reports *what* changed
  (`SnapshotChanges`: device list, specific device IDs, defaults, volume, process list, specific
  process IDs). `DeviceMonitor` merges them for 40 ms, then `AudioSystem.refresh(base, changes:)`
  re-reads only those parts, off the main thread, one read at a time. Measured on this Mac
  (`ducky bench`): full read ~9–14 ms; typical change 0.2–0.6 ms, independent of device
  and app count. `bench` also checks incremental == full. Keep new listeners tagged precisely.
- UID → device lookups use `kAudioHardwarePropertyTranslateUIDToDevice` (O(1)); app-name lookups
  are cached per pid.
- Browser tab reading (Accessibility) polls only while the popover is visible and a browser is
  playing/recording. Brave appends "- Memory usage - N MB" after the state; states are matched
  as exact " - "-separated segments.
- **Outputs that can't play (OutputHealth, CoreAudio/OutputProbe.swift):** a device can be listed,
  default, and show apps "playing" on it while macOS refuses to start its engine (seen on the BenQ
  over DisplayPort: `AudioDeviceStart` → `kAudioHardwareNotRunningError` 'stop', coreaudiod
  "Initialize failed"; `IsRunningSomewhere` still says 1, so it's useless as a signal, and
  `killall coreaudiod` didn't fix it). `OutputProbe` starts a silent IO proc and stops it; it runs
  only for outputs apps play on, every 30 s per device (10 s while silent), off main. Never while
  nothing plays there: each probe of a stuck device makes coreaudiod hold a PreventUserIdleSystemSleep
  assertion for ~10 s (and lists Ducky as "playing" on it), so constant rechecks would keep the Mac awake. Silent default output → popover banner (with "Use <next by priority>") + one notification.
  `ducky check-outputs` probes every output.
- **Volume keys (`volumeKeysControlDisplay`, on by default):** `VolumeKeyTap` (needs Accessibility) runs only
  while the output is a DDC monitor (`outputVolumeIsDisplay`) and swallows volume/mute keys, passing
  everything else on. The first press after 5 s re-reads the monitor (its own buttons don't notify).
  Levels are whole percents on the monitor, so stepping has a tolerance (`VolumeKeyPress.level`).
- **Monitor volume:** when the active output has no macOS volume and is a display, the slider
  uses DDC (`AppModel.outputVolumeIsDisplay`); re-read on popover open (monitor buttons don't notify).
- **Listener blocks** must be stored as `AudioObjectPropertyListenerBlock` so the same block object
  is passed to Add and Remove (see `PropertyListener`).
- **Pure logic goes in `DeviceCatalog` or other non-Core-Audio types and gets unit tests.** Anything
  touching hardware is verified with `ducky` and `docs/TESTING.md`.
- **Hidden devices:** `DeviceRecord.hidden == nil` means "follow the default rule" (virtual
  transport, Continuity Capture, or input-only with "iPhone" in the name). An explicit user choice
  always wins. The active device is always shown in the menu, flagged hidden if it is.
- **Settings decoding tolerates missing/unknown keys** (`decodeIfPresent` with defaults). Bump
  `AppSettings.currentVersion` only for breaking changes, and add a migration + test.
- **Auto-switch** (`AutoSwitchEngine`): acts only inside a 3 s *settle window* opened by a
  connect in that direction or the current default disappearing; inside it, it keeps forcing the
  preferred device (this undoes macOS's own switch to a Bluetooth mic). Never acts on launch,
  on volume-only changes, or outside the window, so manual picks stick. Picking in the menu
  closes the window (`userDidSelect`). Keep it pure; AppModel applies its decisions.
  **Mic follows the sound** (`micFollowsOutput`, on by default): the input is decided after the
  output, on every output change (and in the input settle window) by `DevicePriority.micForOutput`:
  sound on a headset → that headset's mic (same device, or the `:input` half of a `:output` UID);
  anywhere else → the top non-Bluetooth mic in the Input list. A manual mic pick stays until the
  output changes. Off → the input follows only its own priority list, as before.
  **Headset mic only for calls** (`headsetMicOnlyForCalls`, on by default): a *Bluetooth* headset's mic is
  chosen only while a call is on (`MicContext.isOnCall`; dictation/AI apps aren't calls) or when no other
  mic works (lid closed → the built-in mic hears nothing, `MacLid`). `AutoSwitchEngine.micAfterChange`
  moves the mic at call start/end, only if the current mic is the one the rules had picked.
- **Priority lists** (`AppSettings.outputPriority/inputPriority`) hold every known device UID
  including hidden and disconnected ones; `DevicePriority.normalize` inserts new devices by
  `defaultRank` without reordering existing ones. Settings shows the list without hidden
  devices and maps drags back with `DevicePriority.move`.
- Bluetooth headsets are **two devices** on macOS 27 (`<MAC>:output`, `<MAC>:input`); treat each
  half independently (separate lists, hide/rename per half).
- Sort order (menu lists): built-in → wired (USB/DisplayPort/HDMI…) → Bluetooth → AirPlay → other → virtual/Continuity;
  Finder-style name order within a group.
- Errors: Core Audio failures become `CoreAudioError` (four-char status + operation); UI shows them
  inline in the popover, never as focus-stealing alerts.
- Tests use Swift Testing (`import Testing`, `@Test`, `#expect`), not XCTest.

## Gotchas

- **`onDisappear` isn't reliable for the menu**: macOS often only hides the window. `WindowVisibility` (MenuContentView) tells the
  model instead; anything that depends on the menu being closed goes through `popoverIsOpen`.
- **No repeating animations in the popover** (`symbolEffect(… .repeating)`, `repeatForever`): the closed popover's
  window is only hidden, so they keep redrawing. A "playing" badge measured ~9% CPU while hidden.
- Opening Settings from the popover calls `NSApp.activate()` first (accessory apps otherwise open
  it behind other windows).
- Launch at login registers whichever app copy is running — test it from `/Applications`
  (`scripts/install.sh`), not from DerivedData.
- The BenQ's UID is EDID-based (`09D18880-…`), so it should be stable across USB-C ports; USB audio
  devices may include the port location in their UID.
- `xcodebuild` prints an `appintentsmetadataprocessor` "warning" — tool noise, not a code warning;
  `scripts/build.sh` ignores it.
