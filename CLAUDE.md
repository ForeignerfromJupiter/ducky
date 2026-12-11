# Ducky

Native macOS menu bar app that routes audio to the right device, gives each app its own volume,
and lowers music automatically when a call starts (see `docs/PRD.md`, written when the app was
called "Audio Router").

**Naming:** the app was renamed from Audio Router to Ducky on Nov 8, 2026, and the package
from AudioRouterKit to DuckyKit on Nov 9. Kept on purpose: bundle ID `com.ashik.audiorouter`
(macOS ties Accessibility, System Audio Recording, launch at login and the settings file to it),
`~/Library/Application Support/AudioRouter/settings.json`, and the `com.ashik.audiorouter` log
subsystem. Don't rename those without a migration plan.
**Status (Dec 11, 2026):** shipped 0.2.4 publicly (0.2.1 crash reports; 0.2.2 DDC re-lookup, 17 ms taps; 0.2.3 self-update, mic follows the sound; 0.2.4 can't-play warning, dictation apps aren't calls). Done: switching,
auto-switch, lock, apps per device, browser tab names, monitor volume over DDC, per-app volume
(process taps), lowering other apps during calls, suggesting to move calls off speakers, update
checks with self-install, crash reports, mic follows the sound. Next: Brave extension for per-tab volume; BenQ brightness/contrast (DDC).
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
- The locally installed app (`scripts/install.sh`) stays Apple Development–signed: switching it
  to Developer ID would change its code identity and make macOS ask for Accessibility and System
  Audio Recording again.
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
  AudioRouterApp.swift      MenuBarExtra + Settings scenes
  AppModel.swift            @MainActor @Observable glue: monitor + store + switcher; monitor updates, lock
  AppModel+Calls.swift      call switching, per-app volume and ducking (applyVolumes)
  UpdateModel.swift         daily update check, download/verify/install, relaunch
  Menu/                     popover: MenuContentView (layout), DeviceCards, AppRows, Banners, Controls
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
    CallDetector.swift      pure: call state from mic use, grace period
    DictationApps.swift     pure: dictation apps (Hex, Superwhisper…) that don't count as calls by default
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
  deviceUID:stream: 0)` with `.mutedWhenTapped`, private aggregate on the same device, IO block
  copies tap → output × gain (slewed ~350 ms, no locks/allocations); the aggregate asks for a 256-frame
  buffer (17 ms extra delay instead of 28 ms at the default 512). Apps at 100% and unmuted get
  no tap. Taps are created ONLY when System Audio Recording is confirmed authorized — a tap
  without permission mutes the app and delivers silence. Ducky's own process and private
  aggregates (`AppVolumePlan.aggregateUIDPrefix`) are filtered out of every list.
- **Calls on speakers (CallSwitching.swift):** `OutputKind` classifies outputs by icon (user's or
  automatic; Bluetooth with speaker-ish names → speaker): headphones / built-in speakers / speakers /
  other. If a call plays through `.speakers`, `CallSwitchPlan` targets the Mac's built-in speakers;
  headphones and input are never touched. `CallSwitchMode` off/suggest (default)/automatic.
  `CallSwitchCoordinator` (pure): call start, mid-call output change (re-offer / withdraw), Switch /
  Not now (not re-offered on the same output), restore after the call only if still Ducky's.
  Suggestions: popover call banner + `CallNotifier` (notification with Switch/Not now). Menu bar
  shows a dot during calls (MenuBarIconCall asset).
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
  version compare via `AppVersion`; popover banner + Settings › General. Self-update needs the
  release assets `Ducky-<v>.zip` + `.zip.sha256` on github.com: `UpdateInstaller` downloads into
  a staging folder on the app's volume, checks the SHA-256, unzips with `ditto`, and requires a
  Developer ID signature from the *running copy's own team* + same bundle ID + expected version,
  then swaps the bundle (`replaceItemAt`) and a `/bin/sh` helper reopens it after a clean quit
  (`updatedFromVersion` default → "Ducky updated to X" banner). Automatic installs
  (`installUpdatesAutomatically`, default on) wait until no call, no call suggestion and popover
  closed. Only Developer ID copies update in place: ad-hoc builds can't verify, and replacing the
  maintainer's Apple Development install would cost its TCC permissions, so those open the page.
  Test from Debug: `--debug-update-from <old version>` (copy the app somewhere writable, quit the
  installed Ducky first); `ducky update <old version>` downloads + verifies without installing.
- **Calls and ducking:** `CallDetector` (pure): any non-background app using the mic = call,
  minus dictation tools (`DictationApps`: known bundle IDs, or "whisper"/"dictat…" in the name) and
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

- Opening Settings from the popover calls `NSApp.activate()` first (accessory apps otherwise open
  it behind other windows).
- Launch at login registers whichever app copy is running — test it from `/Applications`
  (`scripts/install.sh`), not from DerivedData.
- The BenQ's UID is EDID-based (`09D18880-…`), so it should be stable across USB-C ports; USB audio
  devices may include the port location in their UID.
- `xcodebuild` prints an `appintentsmetadataprocessor` "warning" — tool noise, not a code warning;
  `scripts/build.sh` ignores it.
