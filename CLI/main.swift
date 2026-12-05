import DuckyKit
import Foundation

// ducky — debug tool for verifying Ducky's device layer from Terminal.

let usage = """
    usage: ducky <command> [args]

    commands:
      list                  Print every device: defaults (O=output I=input A=alert), display
                            name, transport, channels, menu visibility (from the app's
                            settings) and UID.
      defaults              Print the current default output, input and alert output.
      watch                 Print the device list, then one timestamped line per change
                            (connect, disconnect, default change) until Ctrl-C.
      set-output <device>   Make <device> the default output (alert output is left alone).
      set-input <device>    Make <device> the default input.
      set-alert <device>    Make <device> the alert/sound-effects output.
      apps                  Print apps playing or recording right now, and on which device.
      volume                Print the volume of every output device.
      volume <0-100|mute|unmute> [device]
                            Set the volume or mute of <device> (default: current output).
      ddc                   Read the current output monitor's volume over DDC.
      ddc <0-100|mute|unmute>  Set the current output monitor's volume over DDC.
      crash-report [file]   Summarise Ducky's latest crash report (or <file>) and print the
                            pre-filled GitHub issue link, exactly as Ducky would offer it.
      bench [runs]          Time each part of reading the audio state.
      check-outputs         Try to start every output device and say which ones macOS refuses
                            to run (the "can't play" warning in the popover).
      update [as-version]   Check GitHub as if Ducky <as-version> (default 0) were installed, then
                            download, checksum and signature-check the release in a temp folder
                            (nothing is installed).
      help                  Show this help.

    <device> is a UID, an exact name, or a unique part of a name (case-insensitive).
    """

func pad(_ string: String, _ width: Int) -> String {
    string.count >= width ? string : string + String(repeating: " ", count: width - string.count)
}

func printList(_ snapshot: AudioSnapshot, settings: AppSettings) {
    print("\(pad("DEF", 4)) \(pad("NAME", 34)) \(pad("TRANSPORT", 19)) \(pad("IN", 3)) \(pad("OUT", 3)) \(pad("MENU", 16)) UID")
    for device in snapshot.devices {
        var marks = ""
        marks += snapshot.defaultOutputUID == device.uid ? "O" : "-"
        marks += snapshot.defaultInputUID == device.uid ? "I" : "-"
        marks += snapshot.defaultAlertOutputUID == device.uid ? "A" : "-"
        let name = DeviceCatalog.displayName(uid: device.uid, systemName: device.name, settings: settings)
        let override = settings.devices[device.uid]?.hidden
        let menu = DeviceCatalog.isHidden(device, settings: settings)
            ? (override == nil ? "hidden (default)" : "hidden")
            : (override == nil ? "shown" : "shown (user)")
        print("\(pad(marks, 4)) \(pad(name, 34)) \(pad(device.transport.label, 19)) \(pad(String(device.inputChannels), 3)) \(pad(String(device.outputChannels), 3)) \(pad(menu, 16)) \(device.uid)")
    }
}

func printDefaults(_ snapshot: AudioSnapshot) {
    for role in DefaultDeviceRole.allCases {
        let uid = snapshot.defaultUID(for: role)
        let name = uid.flatMap { snapshot.device(uid: $0)?.name } ?? "—"
        print("\(pad(role.rawValue + ":", 13)) \(name)  [\(uid ?? "none")]")
    }
}

func timestamp() -> String {
    let formatter = DateFormatter()
    formatter.dateFormat = "HH:mm:ss.SSS"
    return formatter.string(from: Date())
}

@MainActor
func watch() -> Never {
    let monitor = DeviceMonitor()
    monitor.start()
    printList(monitor.snapshot, settings: SettingsStore().settings)
    // Attach after start() so the initial snapshot isn't printed as a burst of "connected" lines.
    monitor.onUpdate = { old, new in
        for line in SnapshotDiff(old: old, new: new).lines(old: old, new: new) {
            print("\(timestamp())  \(line)")
        }
    }
    print("\nwatching for changes (Ctrl-C to stop)…")
    setvbuf(stdout, nil, _IOLBF, 0)
    withExtendedLifetime(monitor) { dispatchMain() }
}

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

func switchDevice(_ role: DefaultDeviceRole, query: String?) {
    guard let query, !query.isEmpty else { fail("missing <device>\n\n\(usage)", code: 64) }
    let snapshot = AudioSystem.snapshot()
    switch DeviceQuery.resolve(query, in: snapshot.devices, for: role) {
    case .notFound:
        fail("no \(role.displayName) device matches '\(query)'")
    case .ambiguous(let devices):
        fail("'\(query)' matches several devices: " + devices.map { "\($0.name) [\($0.uid)]" }.joined(separator: ", "))
    case .found(let device):
        let start = ContinuousClock.now
        do {
            try DeviceSwitcher().setDefault(role, uid: device.uid)
        } catch {
            fail("error: \(error)")
        }
        let elapsed = ContinuousClock.now - start
        let now = AudioSystem.snapshot().defaultUID(for: role)
        guard now == device.uid else { fail("set \(role.displayName) to \(device.name), but the default is now \(now ?? "none")") }
        print("\(role.displayName) → \(device.name) [\(device.uid)] in \(elapsed.formatted(.units(allowed: [.milliseconds], width: .narrow)))")
    }
}

func volumeCommand(_ args: [String]) {
    let snapshot = AudioSystem.snapshot()
    let control = VolumeControl()
    guard let action = args.first else {
        for device in snapshot.devices where device.hasOutput {
            let marker = device.uid == snapshot.defaultOutputUID ? "*" : " "
            let description = control.volume(uid: device.uid).map(SnapshotDiff.describe) ?? "n/a"
            print("\(marker) \(pad(device.name, 34)) \(description)")
        }
        return
    }
    let target: AudioDevice
    if args.count > 1 {
        let query = args.dropFirst().joined(separator: " ")
        switch DeviceQuery.resolve(query, in: snapshot.devices, for: .output) {
        case .found(let device): target = device
        case .notFound: fail("no output device matches '\(query)'")
        case .ambiguous(let devices): fail("'\(query)' matches several devices: " + devices.map(\.name).joined(separator: ", "))
        }
    } else {
        guard let uid = snapshot.defaultOutputUID, let device = snapshot.device(uid: uid) else { fail("no default output") }
        target = device
    }
    do {
        switch action {
        case "mute": try control.setMuted(true, uid: target.uid)
        case "unmute": try control.setMuted(false, uid: target.uid)
        default:
            guard let percent = Int(action), (0...100).contains(percent) else { fail("volume must be 0-100, mute or unmute", code: 64) }
            try control.setLevel(Float(percent) / 100, uid: target.uid)
        }
    } catch {
        fail("error: \(error)")
    }
    print("\(target.name): \(control.volume(uid: target.uid).map(SnapshotDiff.describe) ?? "n/a")")
}

func printApps(_ snapshot: AudioSnapshot) {
    if snapshot.clients.isEmpty { print("no apps are playing or recording"); return }
    func names(_ uids: [String]) -> String {
        uids.isEmpty ? "default device" : uids.map { snapshot.device(uid: $0)?.name ?? $0 }.joined(separator: ", ")
    }
    for client in snapshot.clients {
        var what: [String] = []
        if client.isPlaying { what.append("playing on \(names(client.outputDeviceUIDs))") }
        if client.isRecording { what.append("recording from \(names(client.inputDeviceUIDs))") }
        let background = client.isBackground ? " (background, hidden in menu)" : ""
        print("\(pad(client.appName, 24)) \(what.joined(separator: "; "))  [pid \(client.pid), \(client.bundleID ?? "no bundle ID")]\(background)")
    }
}

func bench(iterations: Int) {
    let snapshot = AudioSystem.snapshot()
    print("\(snapshot.devices.count) devices, \(snapshot.processObjectIDs.count) audio processes, \(snapshot.clients.count) active; \(iterations) runs each")
    let result = AudioSystem.benchmark(iterations: iterations)
    for (part, perRun) in result.timings {
        print("\(pad(part, 22)) \(perRun.formatted(.units(allowed: [.milliseconds, .microseconds], width: .narrow, fractionalPart: .show(length: 2))))")
    }
    print("incremental read matches full read: \(result.incrementalMatchesFull ? "yes" : "NO")")
}

func ddcCommand(_ args: [String]) async {
    let snapshot = AudioSystem.snapshot()
    guard let uid = snapshot.defaultOutputUID, let device = snapshot.device(uid: uid) else { fail("no default output") }
    guard DisplayAudio.canTry(device.transport) else { fail("\(device.name) isn't a display (\(device.transport.label))") }
    let audio = DisplayAudio.shared
    if let action = args.first {
        switch action {
        case "mute": audio.setMuted(true, forAudioUID: uid)
        case "unmute": audio.setMuted(false, forAudioUID: uid)
        default:
            guard let percent = Int(action), (0...100).contains(percent) else { fail("expected 0-100, mute or unmute", code: 64) }
            audio.setVolume(Float(percent) / 100, forAudioUID: uid)
        }
    }
    guard let volume = await audio.volume(forAudioUID: uid) else { fail("\(device.name) didn't answer over DDC") }
    print("\(device.name) (DDC): \(SnapshotDiff.describe(volume))")
}

func crashReport(_ args: [String]) {
    let path: String
    if let given = args.first {
        path = given
    } else {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Logs/DiagnosticReports")
        let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("Ducky-") && $0.pathExtension == "ips" }
            .sorted { (a, b) in
                let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                return da > db
            }
        guard let latest = files.first else { fail("no Ducky crash reports found") }
        path = latest.path
    }
    guard let text = try? String(contentsOfFile: path, encoding: .utf8), let summary = CrashReportParser.parse(text) else {
        fail("couldn't read a crash report at \(path)")
    }
    print("report:      \(path)")
    print("title:       \(summary.title)")
    print("version:     \(summary.appVersion) (\(summary.buildVersion)), \(summary.osVersion)")
    print("termination: \(summary.termination)")
    for (i, frame) in summary.frames.enumerated() { print("  \(i)  \(frame)") }
    print("\nissue link (\(CrashIssue.url(for: summary).absoluteString.count) chars):\n\(CrashIssue.url(for: summary).absoluteString)")
}

func checkOutputs() async {
    let snapshot = AudioSystem.snapshot()
    let playing = OutputHealth.playingOutputs(snapshot)
    for device in snapshot.devices where device.outputChannels > 0 && !device.uid.hasPrefix(AppVolumePlan.aggregateUIDPrefix) {
        let result = await OutputProbe.canPlay(uid: device.uid)
        let verdict = switch result {
        case true?: "plays"
        case false?: "CAN'T PLAY (macOS won't start its audio)"
        case nil: "unknown"
        }
        print("\(pad(device.name, 34)) \(pad(verdict, 42)) \(playing.contains(device.uid) ? "apps playing" : "")")
    }
}

func updateCommand(_ args: [String]) async {
    let current = args.first ?? "0"
    let update: AvailableUpdate?
    do {
        update = try await UpdateChecker.check(current: current)
    } catch {
        fail("couldn't check: \(error.localizedDescription)")
    }
    guard let update else { print("no release newer than \(current)"); return }
    print("available:   \(update.version)  \(update.pageURL.absoluteString)")
    print("download:    \(update.downloadURL?.absoluteString ?? "none")")
    print("checksum:    \(update.checksumURL?.absoluteString ?? "none")")
    let identity = SigningIdentity.current()
    print("this binary: team \(identity.teamID ?? "none"), Developer ID \(identity.isDeveloperID)")
    guard let teamID = identity.teamID else { fail("unsigned/ad-hoc build: updates can't be verified") }
    // A stand-in for the installed app, so the staging folder lands on the same volume.
    let folder = FileManager.default.temporaryDirectory.appending(path: "ducky-update-\(UUID().uuidString)")
    let installed = folder.appending(path: "Ducky.app")
    try? FileManager.default.createDirectory(at: installed, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let started = Date()
    do {
        let prepared = try await UpdateInstaller.prepare(update, replacing: installed, bundleID: "com.ashik.audiorouter", teamID: teamID)
        print("verified:    \(prepared.app.lastPathComponent) \(prepared.version) (checksum, Developer ID signature from team \(teamID), bundle ID, version) in \(String(format: "%.1f", Date().timeIntervalSince(started))) s")
        UpdateInstaller.discard(prepared)
    } catch {
        fail(error.localizedDescription)
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "list":
    printList(AudioSystem.snapshot(), settings: SettingsStore().settings)
case "defaults":
    printDefaults(AudioSystem.snapshot())
case "set-output":
    switchDevice(.output, query: arguments.dropFirst().joined(separator: " "))
case "set-input":
    switchDevice(.input, query: arguments.dropFirst().joined(separator: " "))
case "set-alert":
    switchDevice(.alertOutput, query: arguments.dropFirst().joined(separator: " "))
case "ddc":
    await ddcCommand(Array(arguments.dropFirst()))
case "crash-report":
    crashReport(Array(arguments.dropFirst()))
case "check-outputs":
    await checkOutputs()
case "update":
    await updateCommand(Array(arguments.dropFirst()))
case "bench":
    bench(iterations: Int(arguments.dropFirst().first ?? "") ?? 50)
case "apps":
    printApps(AudioSystem.snapshot())
case "volume":
    volumeCommand(Array(arguments.dropFirst()))
case "watch":
    watch()
case nil, "help", "-h", "--help":
    print(usage)
default:
    FileHandle.standardError.write(Data("unknown command: \(arguments[0])\n\n\(usage)\n".utf8))
    exit(64)
}
