<img src="docs/images/icon.png" width="128" alt="Ducky app icon">

# Ducky: audio router and per-app volume control for Mac

**Ducky is a free macOS menu bar app that switches your audio output and microphone in one click, gives every app its own volume, and lowers music automatically when a call starts.**

Use it to move sound between your Mac's speakers, AirPods and other Bluetooth headphones, USB and aux devices, and external monitors; to turn one app down without touching the others; and to stop macOS jumping to the wrong microphone.

**[Download Ducky for Mac](https://github.com/ForeignerfromJupiter/ducky/releases/latest)** · free and open source (MIT) · macOS 15 or later · Apple Silicon and Intel

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/screenshots/popover-everyday-dark.png">
    <img src="docs/images/screenshots/popover-everyday-light.png" width="400" alt="Ducky's menu bar menu: Brave (YouTube Music) and Music share a BenQ monitor, one big number for the main volume, and a bar and an output button for each app">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/screenshots/popover-call-dark.png">
    <img src="docs/images/screenshots/popover-call-light.png" width="400" alt="Ducky during a WhatsApp call: Music is lowered automatically and the MacBook button offers to move the call there">
  </picture>
</p>

## Features

- **Switch audio output and input from the menu bar.** One click to move sound to your speakers, headphones, AirPods or monitor. The list updates as Bluetooth, USB and aux devices connect and disconnect.
- **Switch audio devices automatically.** Put your outputs and inputs in order once; when a device connects, or the one in use disconnects, Ducky picks the best one available, and undoes macOS jumping to a Bluetooth headset's microphone. Bluetooth headphones keep their full sound quality: Ducky uses your Mac's mic for dictation and AI apps, and the headset's mic only while you're on a call.
- **Per-app volume control.** Every app that plays gets its own volume bar in its icon's colour, like a volume mixer for Mac. Works with any app, including ones you install later. Click the percentage to type an exact volume.
- **Play one app on another device.** Keep a film on your headphones while music stays on the speakers: click the round button next to an app and pick where it plays. Ducky remembers it.
- **No loud surprises when headphones disconnect.** If they run out of battery or get unplugged while something is playing, Ducky turns the speakers down before your music carries on out loud. You choose how low.
- **Lower music during calls automatically (audio ducking).** As soon as any app uses the microphone (Zoom, Google Meet, Microsoft Teams, Slack, WhatsApp, FaceTime, Granola…), other apps fade to a level you choose, and come back when the call ends. Dictation apps like Hex, Superwhisper and Wispr Flow, and talking to Claude or ChatGPT, don't count as calls.
- **Move calls off your speakers.** If a call starts on a monitor or speaker, Ducky offers to move it to your Mac's own speakers, and switches back afterwards. Headphones are left alone.
- **See which app is playing where.** Each device lists the apps using it, and for Brave, Chrome, Edge and Arc, the browser tab that's playing or using the mic.
- **Movie mode.** Turn it on in an app's "…" menu: it makes voices clearer and brings loud and quiet scenes closer together. Off by default, and never used on an app that's in a call.
- **Scenes.** Save the output, its volume, and every app's volume and Movie mode under a name like Work or Film, then bring it all back with one click. Scenes also work in Apple's Shortcuts app, so a keyboard shortcut or an automation can switch them.
- **Control your monitor's volume.** For displays macOS can't control over DisplayPort or HDMI, Ducky sets the monitor's own volume over the display cable (DDC/CI), from the menu or with your keyboard's volume and mute keys.
- **Stay on these devices.** Lock your output and microphone; Ducky puts them back whenever macOS switches elsewhere.
- **Updates itself.** New versions install automatically when you're not on a call, after Ducky checks they're signed by its developer. You can turn this off in Settings › General.

## Install

1. Download `Ducky-<version>.zip` from [Releases](https://github.com/ForeignerfromJupiter/ducky/releases/latest) and unzip it.
2. Drag **Ducky** to your **Applications** folder and open it.

Ducky is signed with Developer ID and notarized by Apple, so it opens like any other app. It lives in the menu bar (no Dock icon) and tells you when a new version is out.

## Questions

**How do I change the volume of one app on a Mac?**
macOS only has one volume for everything. With Ducky, every app that plays gets its own volume in the menu bar, so you can keep a call at full volume and turn YouTube or Spotify down.

**How do I switch audio output on a Mac quickly?**
Click Ducky in the menu bar and pick a device. You can also set a preferred order so Ducky switches by itself when headphones or a speaker connect.

**How do I stop my Mac switching to the AirPods (or Bluetooth headset) microphone?**
Ducky does this by default: it uses a Bluetooth headset's mic only while you're on a call with the sound on that headset, and your Mac's mic the rest of the time. To keep the Mac's mic during calls too, turn off "Mic follows the sound" in Settings › Auto-switch and put your Mac's microphone first, or lock your devices with the padlock. A Bluetooth headset's microphone forces the headset into a low-quality call mode, so keeping the Mac's mic also keeps your music sounding right.

**Can music get quieter automatically when I'm on a Zoom, Meet or Teams call?**
Yes. Ducky detects any app using the microphone, so it works with every calling app, including browser calls, and lowers the others to a level you choose.

**Why can't I change my monitor's volume on a Mac?**
Monitors connected over DisplayPort or HDMI usually have no volume control in macOS. Ducky adjusts the monitor's own volume over the display cable (DDC/CI) instead, so the slider works.

**Why is there no sound from my monitor or speaker even though it's selected?**
Sometimes macOS keeps a device in the list but can't start its audio, often a monitor after it wakes from sleep. Ducky checks for this and says "No sound from …" in its menu, with a button to move the sound elsewhere. Unplugging and replugging the cable, or turning the monitor off and on, usually brings it back.

**Can I send different apps to different speakers?**
Not yet. Ducky shows which app is playing on which device and gives each its own volume; apps still play on the output macOS (or the app itself) chooses.

**Is Ducky free? Does it work on Apple Silicon and Intel?**
Yes, it's free and open source, and it runs on both, on macOS 15 or later.

## Permissions

Ducky asks only when you use a feature that needs it:

| Permission | When | Why |
| --- | --- | --- |
| System Audio Recording | You first change an app's volume, play it on another device, turn on Movie mode, or calls lower other apps | To pass that app's sound through Ducky at your level. Nothing is recorded or saved. |
| Accessibility | You click "Show which tab…", or allow it for the volume keys in Settings › Volume | To read the browser's tab names (read-only), and to see the volume keys while a monitor is your output. Ducky never sees what you type. |
| Notifications | The first time Ducky offers to move a call | To ask without taking over your screen. |

If Ducky quits, every app plays at full volume again immediately.

## Privacy

Everything happens on your Mac. Ducky has no account and no analytics. Its only network request is a daily check for a new version on GitHub, which sends nothing about you or your Mac and can be turned off in Settings › General.

## Known limits

- Two tabs in the same browser playing on the same device share one volume.
- macOS can't tell what's plugged into a monitor's headphone jack; name the monitor and pick an icon for it in Settings › Devices.
- Early release: expect rough edges. Feedback is welcome in [Issues](https://github.com/ForeignerfromJupiter/ducky/issues).

## Build it yourself

You need macOS 15 or later, Xcode 27 and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`). No Apple account is needed.

```bash
git clone https://github.com/ForeignerfromJupiter/ducky.git
cd ducky
scripts/build.sh                                   # generates the Xcode project; Debug build of the app and the `ducky` tool
swift test --package-path Packages/DuckyKit        # unit tests
scripts/install.sh                                 # Release build → /Applications/Ducky.app
```

Your build is signed ad-hoc, so macOS asks for System Audio Recording and Accessibility again after each rebuild. To sign with your own Apple team instead, see the top of `Config/Signing.xcconfig`.

The `ducky` command-line tool (`build/DerivedData/Build/Products/Debug/ducky`) shows what the app sees:

```bash
ducky list                    # devices, defaults, visibility
ducky watch                   # live, timestamped changes
ducky apps                    # apps playing / using the mic, and where
ducky set-output "MacBook"    # switch by name, part of a name, or UID
ducky volume 40 speakers      # hardware volume
ducky ddc 30                  # monitor volume over DDC
ducky bench                   # timings; checks incremental reads match full reads
```

## Contributing

Bug reports, fixes and support for devices you own are welcome. Start with:

- [`ARCHITECTURE.md`](ARCHITECTURE.md): how the app fits together.
- [`CONTRIBUTING.md`](CONTRIBUTING.md): building, testing and the rules of the codebase.
- [`CLAUDE.md`](CLAUDE.md): detailed conventions, written for AI coding assistants and useful for people too.
- [`docs/TESTING.md`](docs/TESTING.md): manual hardware checklists; [`docs/NOTES.md`](docs/NOTES.md): findings and ideas for later; [`docs/PRD.md`](docs/PRD.md): the original requirements (from when Ducky was called "Audio Router").

## License

[MIT](LICENSE). Use it, change it, ship it.
