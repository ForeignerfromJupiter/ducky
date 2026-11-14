# Notes for later phases

## Revised plan (Nov 8, 2026, after Phase 1 review)

- **1.5 (done):** popover redesign, hardware volume slider + mute, device icons, auto-switch with
  Output/Input priority lists (default: XM/headset first, then BenQ, then MacBook speakers; input:
  headset mic, then MacBook mic).
- **2, call mode:** mic-activity detection (works without permission — verified the process
  object list is readable on this Mac), menu bar badge when an app is using the mic, popover
  banner "Google Chrome is using the mic — switch to MacBook speakers and MacBook mic?" with
  Switch / Not now, an option to do it automatically, restore after the call, excluded apps.
  Output-only playback must never trigger it. No focus-stealing UI; at most a notification with
  action buttons.
- **3, process-tap engine:** "Playing now" list with a volume slider per app (e.g. call at 100%,
  YouTube at 25% on the same headset) plus software volume for the BenQ and volume keys. Same
  mechanism for both. Tap only apps the user turned down, never the call app, so its echo
  cancellation isn't disturbed. Browsers render all tabs in one audio process (Chrome's audio
  service, Safari's GPU process), so Meet and YouTube in the *same* browser can't be split.
- **4:** BenQ brightness/contrast over DDC.

## Browser tabs (YouTube Music vs. Meet in the same Brave)

Core Audio sees one process per browser for all tabs (`com.brave.Browser.helper`, pid shared by
every tab), so "Brave is playing" / "Brave is using the mic" is the most it can say. Two ways to
go further:

- **Accessibility — BUILT (Nov 8, 2026), labels not yet verified on Brave.** Debug logs:
  `log show --last 5m --debug --predicate 'subsystem == "com.ashik.audiorouter"'` prints the tab
  labels seen when none matched. Original idea:
- **Accessibility (read-only, small):** Chromium labels tabs in its tab strip with "Audio playing"
  and "… recording" in their accessibility names. Reading Brave's tab strip gives "YouTube Music
  (playing)", "Meet (using mic)". Needs Accessibility permission for Ducky (also needed in
  phase 3 for volume keys). Works for Brave, Chrome, Edge, Arc. Not verified yet: the dev terminal
  isn't Accessibility-trusted, so test once Ducky has the permission. No volume control.
- **Companion extension (bigger):** an unpacked Brave/Chrome extension + native-messaging host.
  Exact audible/mic tabs, per-tab mute (`chrome.tabs.update({muted})`), and per-tab volume for
  media elements (YouTube, YouTube Music) via a content script. Meet's WebRTC audio volume is
  fragile; mute is reliable. Fits phase 3 (per-app volume).

## BenQ audio jack (investigated Nov 8, 2026)

The BenQ's audio device exposes no jack-connected property, no data sources, no volume, and
terminal type 0; the EDID advertises audio regardless. macOS cannot tell whether speakers are
plugged into the monitor's audio out. Workaround shipped in 1.5: custom name + icon per device
(e.g. "Desk speakers" with the Speakers icon). DDC/CI has no standard jack-detect code either.

Things noticed while building Phase 1 that belong to later phases. Not commitments; review when
planning each phase.

## Observed on the target Mac (Nov 8, 2026)

`ducky list` with the desk setup:

| Device | Transport | In/Out | UID |
| --- | --- | --- | --- |
| BenQ PD2706QN | DisplayPort (`dprt`) | 0/2 | `09D18880-…` (EDID-based) |
| MacBook Pro Speakers | Built-in | 0/2 | `BuiltInSpeakerDevice` |
| MacBook Pro Microphone | Built-in | 1/0 | `BuiltInMicrophoneDevice` |
| (Name)'s iPhone Microphone | Continuity Capture wired (`ccwd`) — even when wireless | 1/0 | `B4BDF35A-…` |
| Microsoft Teams Audio | Virtual | 1/1 | `MSLoopbackDriverDevice_UID` |
| Sony WH-1000XM5 (output half) | Bluetooth (`blue`) | 0/2 | `<MAC>:output` |
| Sony WH-1000XM5 (mic half) | Bluetooth (`blue`) | 1/0 | `<MAC>:input` |

Still to record: External Headphones (aux), and the other Bluetooth headsets.

**Bluetooth headsets are two devices on macOS 27.** The XM shows up as `<MAC>:output` and
`<MAC>:input`, with the same name and modelUID (`f8a 54c`), connecting and disconnecting together
(second removal ~140 ms after the first). Phase 1 handles this already: each half appears only in its
own list, and hiding/renaming is per half, so the XM mic can be hidden while keeping its output.

**macOS switches the default input to a Bluetooth mic on connect.** Connecting the XM moved the
default input from the MacBook mic to the XM mic immediately; the output stayed on the BenQ. This
is exactly PRD risk 2 (low-quality call audio). Phase 2 must react to this: in Media mode, a
default-input change that we didn't make, to a device below the MacBook mic in the input priority
list, should be reverted.

## Phase 2: call mode

- **Device re-matching.** If a stored UID isn't connected but a connected device has the same
  `modelUID` + name, treat it as the same device for priority lists. `DeviceRecord.modelUID` is
  already recorded for this.
- **Hidden device became the default.** 1.5's auto-switch undoes this when it happens right after a
  connect (settle window). A switch to a hidden device at any other time is still only shown
  (flagged "Hidden"); consider reverting that too.
- **Self-change suppression.** `DeviceSwitcher` should report when it changed a default, so the
  rules engine can ignore the resulting monitor update and mic events for ~500 ms (PRD).
- **Treat the two halves of a headset as one device in Profiles.** Priority lists should let the
  user pick "Sony WH-1000XM5" once; match halves by the shared `<MAC>` prefix of the UID (and
  modelUID), and use the `:output` half for output lists and `:input` for input lists.
- **Bluetooth profile flapping.** On headsets that report both directions on one device, the input channel count can change when another app
  opens its mic (A2DP → HFP). `SnapshotDiff` already reports this as `~ changed … in 0 → 1`; the
  rules engine shouldn't treat that as a connect/disconnect.
- **Alert output during calls** (PRD open question): `DeviceSwitcher.setOutput(uid:alsoAlerts:)`
  already supports either behaviour; the "Alert sounds follow output" setting exists in General.
- **Mic activity** via `kAudioHardwarePropertyProcessObjectList` / `kAudioProcessPropertyIsRunningInput`
  should get its own listener type in `CoreAudio/` (same `PropertyListener` pattern).
- **Popover:** the auto-switch toggle and volume row exist; call mode adds a mode row/banner and
  the lock toggle (R15).
- **Call mode vs. auto-switch:** in a call, the Call lists win; `AutoSwitchEngine` should take the
  active profile's lists rather than always the media lists.

## Per-app volume and music leaking into calls (Nov 8, 2026)

- Ducky never touches the microphone path: taps capture app *output* only, its aggregate
  devices are private (invisible to Meet/Zoom as mics), and the tapped original is muted while
  tapped, so nothing plays twice. It cannot inject music into a call.
- Acoustic pickup is separate: music on speakers reaches the MacBook mic through the air. Meet's
  echo cancellation only reliably removes the call's own audio; other music is left to its noise
  suppression. Lowering other apps during calls (default 30%; 0% = silent) reduces it; headphones
  remove it.
- Same browser, different devices (verified Nov 8, 2026): with Meet's output set to the MacBook
  speakers and YouTube on the system output (BenQ), Brave's single process plays on both. Taps are
  per device, so `AppVolumePlan.callDevices` treats the non-default device as the call and lowers
  Brave on the default device only (live: BenQ gain 0.067 = (0.86 × 0.3)², speakers untouched by
  the call). Each card's slider controls the app on that device (`appDeviceVolumes`).
- Still a limitation: Meet and YouTube in the same browser on the SAME device are inseparable;
  that needs the Brave extension (per-tab volume).

## BenQ over DDC (verified Nov 8, 2026)

The BenQ PD2706QN answers DDC/CI: VCP 0x10 brightness (100/100), 0x62 volume (6/100), 0x8D mute
(2 = off; 1 = on, and volume reads 0 while muted). Volume set/mute work from
`ducky ddc`. The popover slider uses this, so the PRD's tap-based BenQ volume isn't
needed. Brightness/contrast (phase 4) is now a small addition on `DisplayAudio`.
Still open: volume keys while the BenQ is the output (needs an event tap + Accessibility).

## System-wide equalizer: cost measured (Nov 12, 2026)

Question: can Ducky run ALL sound through itself (needed for an EQ, volume boost, limiter) without
hurting delay or battery? Measured on this Mac (BenQ over DisplayPort, 48 kHz, on AC power) with a
throwaway debug probe: one `CATapDescription(excludingProcesses: [Ducky], deviceUID:, stream: 0)`
tap, muted while tapped, into a private aggregate on the output, IO block doing the work. EQ
bands at 0 dB (sound unchanged, arithmetic real), optimized build (`-O`; a `-Onone` Debug build is
10–50× slower in the IO loop and gives meaningless numbers). 10–20 s per phase, no dropped cycles.

| Aggregate buffer | Extra delay | Ducky CPU: pass-through / 10-band EQ / 20 bands + limiter |
| --- | --- | --- |
| 512 frames (default, = per-app volume today) | 28 ms | 0.2% / 0.6% / 1.2% |
| 256 frames | 17 ms | 0.1% / 0.3% / 0.5% |
| 128 frames | 12 ms | 0.3% / 0.5% / 0.7% |

- Work per IO cycle stayed under 2% of the cycle's time budget in every case.
- coreaudiod's CPU didn't measurably change (3–5% throughout, the same as with no tap).
- **A tap aggregate only runs while a tapped app is actually playing.** With nothing playing it
  doesn't start at all, so a system-wide EQ costs nothing on a silent Mac. (This also means a
  probe needs something playing; `afplay` of a silent WAV works.)
- Verdict: CPU and battery are a non-issue; delay is the only real cost. 12–17 ms with a 128–256
  buffer is below what people notice for video (lip-sync problems start around 45 ms of audio
  lag); keep an off switch for musicians and gamers. Bluetooth headphones already add far more.
- Per-app volume taps now ask for a 256-frame buffer on their aggregate (`ProcessTap.bufferFrames`,
  Nov 13, 2026): 17 ms extra instead of 28 ms. The buffer size is per process, so another process
  reading the device still sees its own 512; check the "started tap … buffer N" log line instead.
- Command-line players (`afplay`) count as background audio and never get a per-app tap, so test
  per-app volume with a real app.
- Not covered yet: Bluetooth/AirPods and the built-in speakers, battery power, devices at other
  sample rates, long runs, and a real (loopback) delay measurement; the delay above is the
  aggregate's output time − input time.

## Phase 3: BenQ volume

- Test DDC volume (VCP 0x62) on the BenQ before building tap-based volume (PRD risk table).
- `OutputVolume.canSetLevel == false` is already how the popover knows to show "Volume is set on
  the device itself"; phase 3 replaces that row with the software slider.

## Distribution

- Only an Apple Development certificate is in the keychain. A Developer ID Application certificate
  plus notarization (`notarytool`) are needed before giving the app to anyone else.
- The app has no icon yet (`ASSETCATALOG_COMPILER_APPICON_NAME` is empty). Login Items and the
  Settings window show a generic icon.

## Naming

- PRD open question: keep "Ducky"? The bundle ID `com.ashik.audiorouter` and the settings
  folder `AudioRouter` would both need migrating if the name changes after release; cheaper before.
