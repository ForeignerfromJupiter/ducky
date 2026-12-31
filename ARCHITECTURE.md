# Architecture

Ducky is a SwiftUI menu bar app on top of a local Swift package, **DuckyKit**, which holds all
the logic. The app target is UI only; the `ducky` command-line tool uses the same package for
debugging. Read this first, then `CONTRIBUTING.md` for how to build and change things.

```
App/ (SwiftUI, UI only)            CLI/main.swift (ducky debug tool)
        │                                   │
        └──────────────┬────────────────────┘
                       ▼
Packages/DuckyKit  ─  pure logic (unit tested)   +   hardware edges (verified by hand)
                      DeviceCatalog, DevicePriority,  CoreAudio/  Engine/  Display/
                      AutoSwitchEngine, CallDetector,  (the only folders with unsafe
                      CallSwitching, AppVolumePlan…    or private-API code)
```

## How a change flows through the app

1. **Core Audio notifies.** `HardwareObserver` holds property listeners on the system, on every
   device and on every audio process. Each listener reports *what* changed (`SnapshotChanges`:
   the device list, one device, the defaults, the volume, the process list, one process).
2. **The monitor re-reads only that part.** `DeviceMonitor` merges notifications for 40 ms, then
   `AudioSystem.refresh(base, changes:)` re-reads just those parts off the main thread and
   publishes a new immutable `AudioSnapshot` (devices, defaults, volume, apps playing/recording).
   A typical change costs well under a millisecond, whatever the number of devices or apps.
3. **AppModel decides.** `AppModel.handleUpdate(old:new:)` hands the old and new snapshot plus
   the settings to pure decision types, then carries out their answers:
   - `AutoSwitchEngine`: which device to switch to after a connect/disconnect;
   - `DeviceLock`: which devices to put back while locked;
   - `CallDetector`: is a call on (any app using the mic), with a grace period;
   - `CallSwitchCoordinator`: whether to offer moving a call off speakers, and restoring after;
   - `HeadphonesGuard`: when to lower the next output because headphones disconnected while playing;
   - `AppVolumePlan`: which apps need a volume tap and at what gain (own volume × call ducking).
4. **Side effects happen at the edges.** `DeviceSwitcher` and `VolumeControl` set defaults and
   volume by device UID; `AppVolumeEngine` creates or updates process taps; `DisplayAudio` talks
   to monitors over DDC/CI.
5. **SwiftUI redraws.** `AppModel` and `DeviceMonitor` are `@Observable`; views read them and
   call `AppModel` methods. Views never touch Core Audio.

## Key decisions

- **Devices are identified by UID, never by `AudioObjectID`.** Object IDs are reassigned when a
  device reconnects; UIDs are stable. Settings, priority lists and switching all use UIDs.
- **Pure decisions, thin side effects.** Every "what should happen" question is answered by a
  value type that takes a snapshot and settings and returns a decision. That keeps the hardware
  code small and lets the behaviour be unit tested with fixtures (`Tests/DuckyKitTests`).
- **Unsafe code is fenced in.** Pointer code and private APIs (Core Audio C calls, IOAVService
  for DDC, the TCC permission check) live only in `CoreAudio/`, `Engine/` and `Display/`.
- **Per-app volume uses process taps** (`CATapDescription`, macOS 14.2+): an app's sound is
  muted at the source, copied into a private aggregate device on the same output, and played
  back × gain, plus Movie mode's processing if it's on. Apps at 100% without Movie mode get no tap. An app sent to
  another output is tapped the same way and played there instead (`AppRoutes`). Taps are only created once the System Audio Recording
  permission is confirmed, because a tap without it delivers silence.
- **Auto-switch only acts right after a connect or disconnect** (a 3-second window). Outside it,
  whatever the user picked stays, so the app never fights the user. One exception, on by
  default: when the output changes, or a call starts or ends, the mic follows (a Bluetooth
  headset's own mic only during calls on that headset, since using it drops the headset to call
  quality; otherwise the top non-headset mic in the Input list).
- **Settings are one JSON file** (`~/Library/Application Support/AudioRouter/settings.json`)
  shared by app and CLI, written atomically, decoded tolerantly so older and newer versions can
  read each other's files.

## Where things live

| Area | Files |
| --- | --- |
| Popover UI | `App/Menu/` (MenuContentView, OutputHeader, MainVolume, VolumeBars, AppRows, MicrophoneRow, DevicePicker, SceneBar, Banners, MenuStyle, Controls) |
| Settings window | `App/Settings/` |
| App state and actions | `App/AppModel.swift` (devices, monitor updates), `App/AppModel+Calls.swift` (calls, per-app volume) |
| Crash reports, update checks | `App/CrashReporter.swift`, `App/CrashRelauncher.swift`, `App/UpdateModel.swift`, `DuckyKit/Crash`, `DuckyKit/Updates` |
| Core Audio access | `DuckyKit/CoreAudio/` (`AudioSystem` is the safe public API) |
| Per-app volume engine | `DuckyKit/Engine/` |
| Monitor volume over DDC | `DuckyKit/Display/DisplayAudio.swift` |
| Volume keys for monitors | `DuckyKit/Display/VolumeKeyTap.swift`, `App/AppModel+VolumeKeys.swift`, `App/VolumeHUD.swift` |
| Scenes (saved setups) | `DuckyKit/Model/AudioScene.swift`, `App/AppModel+Scenes.swift`, `App/Menu/SceneBar.swift`, `App/SceneIntents.swift` (Shortcuts) |
| Browser tab names | `DuckyKit/Browser/` (Accessibility, read-only) |
| Pure rules | `DeviceCatalog`, `DevicePriority`, `AutoSwitchEngine`, `CallDetector`, `CallSwitching`, `Model/AppVolumePlan` |

## Things that surprise people

- Browsers play every tab through one helper process, so Core Audio can't tell tabs apart; tab
  names come from the browser's tab strip through Accessibility.
- Bluetooth headsets show up as two devices on recent macOS (`<address>:output` and
  `<address>:input`), each with its own settings.
- The bundle ID, settings folder and log subsystem still say "audiorouter" (the app's first
  name). macOS ties permissions and launch at login to the bundle ID, so renaming them would
  make every user grant permissions again.
