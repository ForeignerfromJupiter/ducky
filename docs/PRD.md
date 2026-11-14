# Audio Router: PRD

> **Historical document.** This is the original plan, written before the app was renamed Ducky.
> Some of it changed while building: call switching now only *suggests* moving a call off
> speakers (headphones and the mic are left alone), and per-app volume and automatic lowering
> during calls were added. See `ARCHITECTURE.md` and the README for what the app does today.

Nov 8, 2026 · @Ashik

A macOS menu bar app that sends each kind of audio to the right device automatically: media to aux or Bluetooth, calls to Bluetooth or the MacBook's own speaker and mic, and real volume control for the BenQ monitor.

## Problem and goals

macOS has one output and one input for the whole system. Every app follows it, so a call and a song can't go to different places, and switching by hand before every call is easy to forget.

Today's pain points:

- Joining a WhatsApp or Meet call while music plays through aux or the BenQ means fumbling in Control Center mid-call.
- A Bluetooth headset's mic drops all audio on that headset to low-quality call mode.
- Volume keys do nothing while the BenQ (DisplayPort audio) is the output.

**Goals for v1**

1. Call mode: when any app starts using a mic, switch output and input to the chosen call devices within 1 second, then restore the media setup when the call ends.
2. One-click device switching from the menu bar, including devices that appear and disappear (Bluetooth, aux).
3. Working volume control for outputs macOS can't control, starting with the BenQ.

**Goals for v2**

4. Per-app output rules (for example, Spotify to aux, everything else to Bluetooth).
5. BenQ brightness and contrast from the menu bar over DDC/CI.

**Non-goals**

- Per-app microphone routing (macOS doesn't expose it; apps follow the system input).
- Separating browser tabs (Meet in Chrome and YouTube in Chrome are one process).
- Mac App Store distribution, EQ, effects, or recording.
- Anything AI, voice-assistant, or call-handling related. This is an audio utility only.

## Target setup and scenarios

Built first for one machine: a MacBook Pro (M4 Pro, macOS 27.2) on a desk with a BenQ PD2706QN over USB-C.

| Device | How macOS sees it | Role |
| --- | --- | --- |
| BenQ PD2706QN | Output, DisplayPort, no volume control | Desk media output |
| MacBook Pro Speakers | Built-in output | Fallback output, call output |
| External Headphones (aux) | Separate output, only while plugged in | Media output |
| MacBook Pro Microphone | Built-in input | Default call mic |
| Bluetooth headsets (Sony XM, Airdopes, buds, GoSurround) | Output plus input, only while connected | Media or call output |
| iPhone Microphone | Continuity input | Ignore by default |
| Microsoft Teams Audio | Virtual device | Hide from all lists |

**Scenarios the app must handle**

1. Music on aux or the BenQ, a WhatsApp call comes in: output moves to the call device, mic stays on the MacBook mic, music ducks or pauses with the switch. When the call ends, everything goes back.
2. Joining Google Meet in Chrome: same as above, triggered by the mic going live, not by the app name.
3. Sony XM connects mid-session: if a rule says "prefer Bluetooth for media," output moves to it. If it disconnects, output falls back to the next device in the priority list.
4. Aux unplugged during playback: fall back without a blast from the MacBook speakers (switch first, then resume at the previous volume).
5. BenQ is the output: volume keys and the menu bar slider change its level.

## Requirements

P0 ships in v1, P1 is v1 if time allows, P2 is v2.

| ID | Requirement | Priority | Phase |
| --- | --- | --- | --- |
| R1 | List all input and output devices live, updating on connect, disconnect and default change | P0 | 1 |
| R2 | Switch system output and input from the menu bar in one click | P0 | 1 |
| R3 | Hide virtual and unwanted devices (Teams Audio, iPhone mic) via a hidden list | P0 | 1 |
| R4 | Detect when any process starts or stops using a mic, and which app it is | P0 | 2 |
| R5 | Call mode: on mic start, switch to call output and call input; on mic stop (after a 5 s grace period), restore the previous devices | P0 | 2 |
| R6 | Call profile setting: a priority list for call output (e.g. Bluetooth, then MacBook speakers) and for call input (default MacBook mic) | P0 | 2 |
| R7 | Media profile setting: a priority list for media output (e.g. aux, then Bluetooth, then BenQ, then MacBook speakers) | P0 | 2 |
| R8 | Auto-fallback when the active device disappears, following the active profile's priority list | P0 | 2 |
| R9 | Exclude apps from triggering call mode (e.g. dictation tools) | P1 | 2 |
| R10 | Optional: pause media playback when call mode starts | P1 | 2 |
| R11 | Software volume for outputs without hardware volume (BenQ), with volume keys working while it's active | P1 | 3 |
| R12 | Launch at login, menu bar only (no Dock icon) | P0 | 1 |
| R13 | Per-app output rules: route a chosen app's audio to a chosen device | P2 | 4 |
| R14 | BenQ brightness and contrast over DDC/CI | P2 | 5 |
| R15 | Manual override: a "stay on this device" lock that pauses automation until cleared | P1 | 2 |

## Experience

The app lives in the menu bar and stays out of the way. Automation should feel invisible until something changes, then say what it did in one glance.

**Menu bar icon**

- Default state: a simple speaker glyph.
- Call mode: the glyph changes (e.g. a phone badge) so it's clear routing switched.
- Override lock on: a small lock badge.

**Menu bar popover**

1. Mode row: "Media" or "On a call (WhatsApp)" with the app that triggered it.
2. Output list with the active device checked, plus a volume slider for the active output (works for the BenQ).
3. Input list with the active device checked.
4. Toggle: Automatic switching on or off.
5. Toggle: Lock to current devices.
6. Settings link, Quit.

**Settings window (SwiftUI)**

- Profiles tab: two drag-to-reorder priority lists, Media and Call, each for output and input. Devices that aren't connected stay in the list, greyed out.
- Apps tab: apps that should never trigger call mode; later, per-app output rules.
- Devices tab: rename devices, hide devices.
- General: launch at login, call-end grace period, pause media on call start.

**Feedback**

- Optional banner on switch: "Call mode: Sony XM + MacBook mic." Off by default after the first week of use.
- Never show an alert that steals focus during a call.

## Technical approach

Native Swift app built on public Core Audio APIs for phases 1 and 2, process taps for phases 3 and 4, and one private API (DDC) in phase 5.

**Stack:** Swift 6, SwiftUI `MenuBarExtra`, `LSUIElement` (no Dock icon), minimum macOS 15, hardened runtime, not sandboxed, signed with Developer ID and notarized. Launch at login via `SMAppService.mainApp`.

| Component | Job | Core API |
| --- | --- | --- |
| DeviceMonitor | Live list of devices, names, transport type, input/output streams, current defaults | `kAudioHardwarePropertyDevices`, `kAudioHardwarePropertyDefaultOutputDevice` / `DefaultInputDevice`, `AudioObjectAddPropertyListenerBlock` |
| DeviceSwitcher | Set system output, input and alert output | `AudioObjectSetPropertyData` on the default device properties |
| MicActivityMonitor | Know which apps are using a mic right now | `kAudioHardwarePropertyProcessObjectList`, then per process `kAudioProcessPropertyIsRunningInput` and `kAudioProcessPropertyBundleID`; fallback `kAudioDevicePropertyDeviceIsRunningSomewhere` on inputs |
| RulesEngine | Decide the target devices from mode (Media, Call, Locked) and the priority lists | Pure Swift, unit-tested, no Core Audio calls |
| Store | Save profiles and settings, keyed by device UID (stable across reconnects), never by AudioObjectID | `kAudioDevicePropertyDeviceUID`, Codable JSON in Application Support |
| VolumeEngine (phase 3) | Software gain for outputs with no hardware volume | Global process tap muted at source, aggregate device on the BenQ, IOProc applies gain; volume keys via a `CGEventTap` (needs Accessibility permission) |
| AppRouter (phase 4) | Send one app's audio to a different device | `CATapDescription` per process + `AudioHardwareCreateProcessTap` + `AudioHardwareCreateAggregateDevice` with the tap and the target output, IOProc copies tap to output |
| DisplayControl (phase 5) | BenQ brightness and contrast | DDC/CI over `IOAVService` (private, same approach as MonitorControl) |

**Call mode logic**

1. MicActivityMonitor reports a set of apps using a mic.
2. If the set goes from empty to non-empty and none are excluded, RulesEngine switches to Call: saves the current devices, picks the first connected device in each Call list, DeviceSwitcher applies them.
3. If the set stays empty for the grace period, RulesEngine restores the saved devices (or the Media list if the saved ones are gone).
4. Device connect or disconnect re-runs RulesEngine for the current mode.
5. Lock mode short-circuits all of the above.

RulesEngine must not react to its own changes: switching the default input can briefly restart mic streams, so ignore mic events for about 500 ms after a switch it made.

## Risks and constraints

| Risk | Impact | Response | Flag |
| --- | --- | --- | --- |
| Apps that pick their own devices (Zoom, Teams, some WhatsApp builds) ignore system default changes | Call mode looks broken for those apps | Document it; tell users to set those apps to "System default" once | Action: check WhatsApp and Teams on this Mac in phase 2 |
| Bluetooth headset mic forces low-quality call audio | Muffled calls and music | Default Call input to the MacBook mic, even when output is Bluetooth | Awareness |
| Browser calls share a process with browser media | Can't route Meet and YouTube separately | Call mode is mic-triggered, so it still works | Awareness |
| Dictation or voice tools trigger call mode | Unwanted switches | App exclusion list (R9) | Awareness |
| Switching the default input mid-call can cause a short audio drop | Brief glitch at call start | Switch once, right at mic start, and debounce | Awareness |
| Process taps need audio-capture permission and add latency | Permission prompt, roughly 10 to 20 ms added delay | Ask only when phase 3 or 4 features are turned on | Awareness |
| DDC uses a private API | Can break on a macOS update | Keep it isolated in DisplayControl, fail quietly | Awareness |
| Volume keys need Accessibility permission | Extra permission prompt | Only request when software volume is turned on | Awareness |
| Unknown whether BenQ exposes hardware volume over DDC | Phase 3 might be simpler than planned | Test DDC volume (VCP code 0x62) before building the tap-based volume | Action: test early in phase 3 |

## Milestones

Each phase ends with something usable on this Mac. Phases 1 and 2 are the v1 release.

1. **Phase 1: Device switcher.** R1, R2, R3, R12.
   - Exit: menu bar lists the BenQ, MacBook speakers and mic; plugging in aux or connecting the Sony XM updates the list within 1 s; switching works in one click.
2. **Phase 2: Call mode.** R4 to R10, R15.
   - Exit: a WhatsApp call and a Google Meet call in Chrome each switch to the Call profile within 1 s of the mic going live and restore after hang-up; excluded apps don't trigger it; disconnecting Bluetooth mid-call falls back cleanly.
3. **Phase 3: BenQ volume.** R11.
   - Exit: the slider and volume keys change BenQ loudness with no audible glitches.
4. **Phase 4: Per-app routing.** R13.
   - Exit: Spotify plays on aux while a YouTube video in Safari plays on the BenQ, and closing Spotify releases its tap.
5. **Phase 5: Display control.** R14.
   - Exit: brightness and contrast sliders control the BenQ.

**Open questions**

- Working name: keep "Audio Router" or pick a proper name before Phase 1 ships?
- Should call mode also move the macOS alert sound output, or leave alerts where they are?
- Pause media on call start: default on or off?

## Claude Code kickoff prompt

Before pasting: create an empty folder (e.g. `~/Dev/audio-router`), export this doc as Markdown, save it there as `docs/PRD.md`, then open Claude Code in that folder.

```text
You're building "Audio Router", a native macOS menu bar app. The full PRD is in docs/PRD.md. Read it completely before doing anything else.

Scope for this session: Phase 1 (device switcher) only. Stop after Phase 1 and wait for my review before starting Phase 2.

Setup
- Swift 6, SwiftUI MenuBarExtra, LSUIElement = YES, minimum macOS 15. My Mac runs macOS 27.2 on Apple Silicon.
- Generate the Xcode project with XcodeGen (project.yml in the repo) so the project is reproducible. Install XcodeGen with Homebrew if missing.
- Not sandboxed, hardened runtime on, automatic signing with my Apple Developer team. Bundle ID: com.ashik.audiorouter (ask me if you think it should differ).
- No third-party dependencies.
- Create a CLAUDE.md capturing the architecture, conventions and build/test commands as you set them up.

Architecture (from the PRD's Technical approach section)
- CoreAudio/: a thin Swift wrapper over the C APIs (property get/set, listeners via AudioObjectAddPropertyListenerBlock). All unsafe pointer code lives here and nowhere else.
- DeviceMonitor: publishes the live device list (UID, name, transport type, has input, has output) and current default input/output. Updates on connect, disconnect and default change.
- DeviceSwitcher: sets default output, input and system alert output.
- Store: Codable settings in Application Support, devices keyed by kAudioDevicePropertyDeviceUID, never AudioObjectID.
- Hidden-device list, pre-filled with any device whose transport type is virtual and with Continuity iPhone mics.
- Launch at login via SMAppService.mainApp.

Phase 1 UI
- Menu bar popover: output list (active checked), input list (active checked), Settings, Quit.
- Settings window: Devices tab to hide or rename devices; General tab with launch at login.

Also build a small debug command-line target, "audiorouter-cli", that prints the device list and defaults and can switch devices. I'll use it to verify behavior from Terminal.

Working style
1. First, give me a short plan: files you'll create, how the Core Audio wrapper is shaped, and anything in the PRD you think is wrong or risky. Wait for my OK.
2. Build in small steps. After each step, build with xcodebuild and fix all errors and warnings before moving on.
3. Unit-test anything that doesn't touch hardware (Store, device filtering and sorting).
4. When Phase 1 is done, give me a manual test checklist matching the Phase 1 exit criteria in the PRD (BenQ, MacBook speakers and mic, aux plug-in, Sony XM connect), and commit to git with a clear message.

Don't start call mode, process taps, volume control or DDC yet. Note ideas for later phases in docs/NOTES.md instead.
```

For Phase 2 onward, start a new Claude Code session with: "Read CLAUDE.md and docs/PRD.md. Phase 1 is done. Plan Phase 2 (call mode) the same way: plan first, wait for my OK, build in small steps, give me a test checklist against the Phase 2 exit criteria."
