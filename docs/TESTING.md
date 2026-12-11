# Manual test checklist

## Phase 1: device switcher

PRD exit criteria: the menu bar lists the BenQ, MacBook speakers and mic; plugging in aux or
connecting the Sony XM updates the list within 1 s; switching works in one click.

**Setup**

- [ ] `scripts/install.sh` → `/Applications/Ducky.app` launches; a speaker icon appears in
      the menu bar and there is **no Dock icon**.
- [ ] In a Terminal tab, run `build/DerivedData/Build/Products/Release/ducky watch` and
      keep it visible. It timestamps every change (to the millisecond).

**1. Lists (R1, R3)**

- [ ] Popover › Output shows **BenQ PD2706QN** and **MacBook Pro Speakers**; the current output is checked.
- [ ] Popover › Input shows **MacBook Pro Microphone**, checked.
- [ ] **Microsoft Teams Audio** and **iPhone Microphone** are **not** listed.
- [ ] Order: built-in devices first, then the BenQ, then Bluetooth.

**2. One-click switching (R2)**

- [ ] Click **MacBook Pro Speakers** → the check moves at once, sound plays from the laptop, and
      `watch` prints `* default output: BenQ … → MacBook Pro Speakers`.
- [ ] System Settings › Sound › Output shows the same device.
- [ ] Click **BenQ PD2706QN** → audio goes back to the monitor.
- [ ] With "Alert sounds follow output" on (default), `ducky defaults` shows
      `alertOutput` = the chosen output. Turn it off in Settings › General, switch, and confirm
      `alertOutput` stays where it was.
- [ ] Change the output in Control Center → the popover's check follows within 1 s.

**3. Aux plug-in (R1)**

- [ ] Plug headphones into the 3.5 mm jack → `watch` prints `+ connected External Headphones`
      within 1 s of plugging in; it appears under Output with a headphones icon.
- [ ] macOS usually switches to it automatically; the check follows.
- [ ] Unplug → `- disconnected External Headphones`; it leaves the list and the check moves to
      whatever macOS picked. (Fallback by priority list is phase 2.)

**4. Sony XM connect (R1)**

- [ ] Connect the Sony XM → two `+ connected Sony WH-1000XM5` lines (output half, then mic half)
      within 1 s of macOS reporting it connected. It appears under **Output** and **Input**
      (Bluetooth group, after the BenQ). Expect macOS to move the default **input** to the XM mic
      on its own; switching back is phase 2.
- [ ] Click it under Output → music plays on the headset. Input should stay on the MacBook mic
      unless you pick the headset there.
- [ ] Pick the MacBook mic under Input while music plays on the XM → playback quality stays high.
      Pick the XM mic → quality drops (call mode); switch back to the MacBook mic.
- [ ] Disconnect → it leaves both lists within 1 s.
- [ ] Settings › Devices shows two "Sony WH-1000XM5" rows (Output and Input). Untick the Input
      row → the XM mic leaves the Input list while the XM output stays.

**5. Settings › Devices (R3)**

- [ ] Teams Audio and the iPhone mic show "Show in Menu" unchecked, labelled `default`.
- [ ] Rename the BenQ to "Desk monitor" and press Return → the popover shows "Desk monitor";
      `ducky list` shows it too. Clear the field → the system name comes back.
- [ ] Untick MacBook Pro Speakers → it disappears from the popover's Output list. Make it the
      output from Control Center → it reappears **checked** with a "Hidden" label. Click Reset ↺ →
      it's visible again.
- [ ] Tick Teams Audio → it appears in both lists. Reset it.
- [ ] A disconnected device (e.g. Sony after disconnecting) stays in the table as "Not connected",
      with a Forget button.
- [ ] Quit and relaunch → the renames and hidden choices are kept.

**6. Launch at login (R12)** — use the `/Applications` copy

- [ ] Settings › General › Launch at login on → status says it opens at login (or asks for
      approval; "Open Login Items Settings…" takes you there).
- [ ] Log out and back in → the menu bar icon appears, no Dock icon, no window.
- [ ] Turn it off → System Settings › General › Login Items no longer lists Ducky.

**7. Robustness**

- [ ] Settings… opens the Settings window **in front** of other apps; ⌘, and ⌘Q work while the
      popover is open.
- [ ] Sleep/wake with the BenQ connected → the list is still correct after wake.
- [ ] Unplug and replug the BenQ's USB-C cable (try a different port) → the BenQ keeps its custom
      name (confirms the UID is stable across ports).

## Phase 1.5: redesign, volume, icons, auto-switch

**Popover**

- [ ] The menu bar glyph is a speaker; with the XM as output it's headphones; muted shows a slashed speaker.
- [ ] Header shows "Ducky" and an Auto-switch switch. Devices show round icons, the active
      one tinted with a checkmark, and a subtitle (connection type; system name when renamed).
- [ ] Under the active output, a volume row: on the BenQ it says "Volume is set on the device
      itself"; switch to MacBook speakers and a slider appears. Dragging it changes the volume
      smoothly; the volume keys move the slider; clicking the speaker icon mutes/unmutes.
- [ ] Settings… and Quit in the footer; ⌘, and ⌘Q still work.

**Apps playing / using the mic**

- [ ] Play something in Brave → "Brave Browser" with its icon and an animated waveform appears
      under the device it plays on (BenQ) within ~1 s; it disappears ~1 s after you pause.
- [ ] `ducky apps` and `watch` agree ("▶ playing Brave Browser on BenQ PD2706QN").
- [ ] Join a Meet in Brave → "Brave Browser · Using mic" under the MacBook microphone.
- [ ] Switch the output while playing → the app moves under the new device.

**Icons**

- [ ] Settings › Devices › Icon column: set the BenQ to Speakers and rename it "Desk speakers" →
      the popover shows the speaker icon and "Desk speakers · BenQ PD2706QN · DisplayPort".
- [ ] Reset ↺ also clears the icon.

**Auto-switch** (Settings › Auto-switch)

- [ ] Output list: Sony WH-1000XM5, BenQ, MacBook Pro Speakers (Teams hidden). Input list:
      Sony WH-1000XM5, MacBook Pro Microphone. Disconnected devices say "Not connected".
- [ ] Drag to reorder works in both lists and survives a relaunch.
- [ ] Connect the XM → output and input both move to the XM within ~1 s; the popover shows
      "Switched output to Sony WH-1000XM5" for a minute.
- [ ] Mic follows the sound (on): with the XM connected, pick the BenQ or MacBook speakers as
      output → input moves to the MacBook mic within ~1 s; pick the XM output → input moves to the XM mic.
- [ ] Pick the XM mic by hand while sound is on the BenQ → it stays until the output changes.
- [ ] Turn off Mic follows the sound, drag MacBook Pro Microphone above the XM in Input,
      disconnect and reconnect the XM → output goes to the XM, input stays on (or returns to)
      the MacBook mic even though macOS tries to switch it.
- [ ] Disconnect the XM while it's the output → output goes to the BenQ (next in the list), not the MacBook speakers.
- [ ] Pick a device by hand in the popover or Control Center → it stays; nothing switches back
      until the next connect/disconnect.
- [ ] Turn Auto-switch off (popover header) → connecting the XM changes nothing except what macOS does itself.
- [ ] Plug in aux → output moves to External Headphones (it's added at the top of the list the first time).

## Cards, monitor volume, tabs, scale

- [ ] Popover: the output and input in use are each a card (icon, name, connection type,
      checkmark). Inside the output card: volume, then the apps playing (e.g. Brave Browser with a
      waveform) and, for Brave, the tab names. Inside the input card: apps using the mic with an
      orange "Live" badge. Devices not in use are slim rows; hovering shows "Switch".
- [ ] BenQ as output: a volume slider appears (it changes the monitor's own volume over the
      display cable). Dragging is smooth; the speaker icon mutes/unmutes the monitor. Change the
      volume with the monitor's buttons, reopen the popover → the slider shows the new level.
- [ ] With Accessibility allowed: Meet in Brave → "Meet - …" under Brave in the input card;
      YouTube/YouTube Music playing → its tab under Brave in the output card. A YouTube window on
      another desktop or in full screen is still found.
- [ ] `ducky bench` prints "incremental read matches full read: yes".
- [ ] With many devices (or a long list), the popover scrolls instead of growing off-screen.

## Phase 3: per-app volume and lowering during calls

- [ ] One app playing on a device → no app slider (the device slider is enough). Play a second
      app on the same device → each gets its own slider. An app alone on its device that was left
      lower or muted shows "Set to 86% · Reset" instead.
- [ ] Play the Music app with another app on the same device. Its row has a slider at 100%. Drag to 30% → a
      "System Audio Recording" prompt appears once; allow it → Music fades to ~30% within half a
      second. No gap, click or doubled sound. Back to 100% → normal, untouched.
- [ ] Mute button on the Music row → silent; again → back. Survives quitting and reopening Audio
      Router; quitting Ducky itself → Music plays at full volume immediately.
- [ ] Switch the output while Music is at 30% → still 30% on the new device after a moment.
- [ ] Start a WhatsApp/FaceTime/Slack call (or Meet in Brave) with Music playing → green "On a
      call · WhatsApp" banner; Music shows "Lowered for call" and drops to 30% of its level;
      the call's volume is unchanged. Hang up → Music comes back after ~5 s.
- [ ] Banner switch off → Music back to its own level during the call.
- [ ] Meet in Brave with Meet's output set to the MacBook speakers, YouTube in Brave on the BenQ:
      during the call YouTube (BenQ card) shows "Lowered for call" and drops; Meet (MacBook card)
      stays. Each card's Brave slider changes only that device.
- [ ] Settings › Volume: change "Lower them to" (0% = silent during calls) and "Bring volumes
      back"; a dictation app (Hex, Superwhisper…) using the mic doesn't lower others and shows
      "Starts a call" unticked; ticking it makes it count; unticking another app does the opposite;
      untick "Lowered in calls" for an app → it stays loud.
- [ ] While a tap runs, `ducky list` (a different process) does NOT show any
      "Ducky" device — the aggregates are private, so no app can pick them as a mic.
- [ ] Logs: `log stream --debug --predicate 'subsystem == "com.ashik.audiorouter" AND category == "app-volume"'`
      shows "started tap …" and every 3 s "frames … in X out Y gain G" with Y ≈ X × G.

## 0.2.0: calls on speakers, lock, updates

Tip: any app using the mic counts as a call, e.g. recording in Voice Memos.

- [ ] Output = BenQ (a speaker), start a call → menu bar dot; notification "Switch to MacBook
      Pro Speakers for this call?" with Switch / Not now (allow notifications the first time);
      the popover's call banner offers the same.
- [ ] Switch → output moves to the MacBook speakers ("Using … for this call"). End the call →
      after the grace period, back to the BenQ.
- [ ] Not now → nothing changes, and it isn't offered again on the BenQ during that call.
- [ ] Headphones (XM) as output, start a call → no suggestion at all.
- [ ] Call on the BenQ with the offer showing, then connect the XM → the offer disappears.
- [ ] Settings › Devices: set "External Headphones" icon to Speakers → a call on it is offered
      the switch; set back to Headphones → not offered.
- [ ] "Switch to the Mac's speakers" mode → switches without asking, back after.
- [ ] Lock (padlock) → "Staying on …"; Auto-switch greys out; connect the XM → macOS switches the
      input, Ducky puts the locked mic back. Unlock → normal.
- [ ] Settings › General › Updates: "Check Now" says up to date (or offers the new version).

## Outputs that can't play

- [ ] `ducky check-outputs` → every connected output "plays".
- [ ] When the monitor's DisplayPort audio is stuck (after sleep; `ducky check-outputs` says
      CAN'T PLAY): play a video on it → within ~1 s the popover shows "No sound from BenQ …" with
      "Use MacBook Pro Speakers", and one notification appears. The button moves the sound.
- [ ] Replug the monitor → the banner disappears within ~10 s.

## Self-update

- [ ] `ducky update 0.2.1` → finds the latest release, "verified: Ducky.app … (checksum, Developer ID
      signature …)". Nothing installed.
- [ ] Quit the installed Ducky. `ditto build/DerivedData/Build/Products/Debug/Ducky.app <scratch>/Ducky.app`,
      `open <scratch>/Ducky.app --args --debug-update-from 0.2.1`, leave the popover closed → within
      ~10 s Ducky quits and reopens; `<scratch>/Ducky.app` is now the latest release (Info.plist
      version), and its popover says "Ducky updated to …" once. Quit it, reopen /Applications/Ducky.app.
- [ ] Same, with the popover open or during a call → it waits ("ready to install") and installs
      within 30 s of both ending.
- [ ] The installed (Apple Development) Ducky: Settings › General shows "can't update itself", the
      banner offers Download, not Update.

## 0.2.1: crash reports and reopen

- [ ] Quit the installed Ducky. `open build/DerivedData/Build/Products/Debug/Ducky.app --args --debug-crash-after 6`
      → it crashes, and within a few seconds a new Ducky appears in the menu bar.
- [ ] Popover: "Ducky quit unexpectedly" → Send report opens a pre-filled GitHub issue (title with
      the crashing function, versions, crash details; nothing personal). Don't submit test issues.
      Show file reveals the .ips in Finder. ✕ dismisses.
- [ ] Quit normally (menu Quit, or `pkill -x Ducky`) → Ducky does not reopen.
- [ ] Open Ducky twice (double-click the app while it runs) → still one menu bar icon.
- [ ] `ducky crash-report` prints the summary and link for the latest report.
