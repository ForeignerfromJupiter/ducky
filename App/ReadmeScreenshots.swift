#if DEBUG
import AppKit
import DuckyKit
import SwiftUI

/// Debug-only: `Ducky --export-readme-screenshots <dir>` draws the popover with sample data into
/// PNGs (2×, light and dark) for the README, then quits. Uses a throwaway settings file and never
/// touches audio hardware, so nothing personal (device names, tab titles) ends up in the images.
@MainActor
enum ReadmeScreenshots {
    static var requestedDirectory: URL? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--export-readme-screenshots"), i + 1 < args.count else { return nil }
        return URL(fileURLWithPath: args[i + 1], isDirectory: true)
    }

    // Sample devices: a typical desk with a monitor, the Mac's own speakers and AirPods.
    static let speakers = AudioDevice(uid: "SAMPLE-SPEAKERS", objectID: 1, name: "MacBook Pro Speakers", transport: .builtIn, outputChannels: 2)
    static let monitor = AudioDevice(uid: "SAMPLE-MONITOR", objectID: 2, name: "BenQ PD2706QN", transport: .displayPort, outputChannels: 2)
    static let airpods = AudioDevice(uid: "SAMPLE-AIRPODS:output", objectID: 3, name: "AirPods Pro", transport: .bluetooth, outputChannels: 2)
    static let airpodsMic = AudioDevice(uid: "SAMPLE-AIRPODS:input", objectID: 4, name: "AirPods Pro", transport: .bluetooth, inputChannels: 1)
    static let mic = AudioDevice(uid: "SAMPLE-MIC", objectID: 5, name: "MacBook Pro Microphone", transport: .builtIn, inputChannels: 1)
    static let devices = [speakers, monitor, airpods, airpodsMic, mic]

    static func music(playing: Bool = true) -> AudioClient {
        AudioClient(objectID: 50, pid: 500, appBundleID: "com.apple.Music", appName: "Music",
                    appPath: "/System/Applications/Music.app", isPlaying: playing, outputDeviceUIDs: [monitor.uid])
    }
    static let brave = AudioClient(objectID: 51, pid: 501, appBundleID: "com.brave.Browser", appName: "Brave Browser",
                                   appPath: "/Applications/Brave Browser.app", isPlaying: true, outputDeviceUIDs: [monitor.uid])
    static let whatsapp = AudioClient(objectID: 52, pid: 502, appBundleID: "net.whatsapp.WhatsApp", appName: "WhatsApp",
                                      appPath: "/Applications/WhatsApp.app", isPlaying: true, isRecording: true,
                                      outputDeviceUIDs: [monitor.uid], inputDeviceUIDs: [mic.uid])

    static func export() {
        guard let dir = requestedDirectory else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for dark in [false, true] {
            let suffix = dark ? "dark" : "light"
            render(everyday(), dark: dark, to: dir.appending(path: "popover-everyday-\(suffix).png"))
            render(onACall(), dark: dark, to: dir.appending(path: "popover-call-\(suffix).png"))
            guard CommandLine.arguments.contains("--all-states") else { continue }
            for name in ["routed", "moved", "many", "quiet", "notices"] {
                render(sample(name), dark: dark, to: dir.appending(path: "state-\(name)-\(suffix).png"))
            }
        }
    }

    /// `Ducky --sample-menu everyday|call|many [--sample-do <steps>]`: the real menu bar menu with
    /// sample data, next to the installed Ducky, to try clicks and measure CPU. Never touches real devices.
    static var sampleMenu: String? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--sample-menu"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    static func sample(_ name: String) -> AppModel {
        switch name {
        case "call": onACall()
        case "moved": moved()
        case "routed": routed()
        case "four": four()
        case "many": many()
        case "quiet": quiet()
        case "notices": notices()
        default: everyday()
        }
    }

    /// Runs `--sample-do "icon@2;click:40,300@4;drag:180,130,250,130@5;key:right@6;shot:/tmp/a.png@7"` against the
    /// sample menu: events go straight to its own window (points from the top left), never through the real mouse.
    static func runSampleSteps(on model: AppModel) {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--sample-do"), i + 1 < args.count else { return }
        setvbuf(stdout, nil, _IONBF, 0)
        for step in args[i + 1].split(separator: ";") {
            let parts = step.split(separator: "@"), command = parts[0].split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2, let time = Double(parts[1]) else { continue }
            DispatchQueue.main.asyncAfter(deadline: .now() + time) { run(command[0], command.count > 1 ? command[1] : "", on: model) }
        }
    }

    private static var panel: NSWindow?

    /// The menu in a panel of its own: macOS takes no simulated clicks on a menu bar icon. It never becomes
    /// the real key window, so it doesn't take the keyboard from what the user is doing.
    private static func togglePanel(_ model: AppModel) {
        if let panel {
            panel.isVisible ? panel.orderOut(nil) : panel.orderFrontRegardless()
            print("panel visible \(panel.isVisible)")
            return
        }
        let host = NSHostingView(rootView: MenuContentView(model: model).environment(\.controlActiveState, .key))
        let window = KeyableWindow(contentRect: CGRect(origin: CGPoint(x: 60, y: 120), size: host.fittingSize),
                                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.level = .floating
        window.contentView = host
        window.orderFrontRegardless()
        panel = window
    }

    private static func run(_ command: String, _ argument: String, on model: AppModel) {
        if command == "icon" {
            togglePanel(model)
            return
        }
        if command == "state" {
            let snapshot = model.monitor.snapshot
            print("\(argument): open \(model.popoverIsOpen), output \(snapshot.defaultOutputUID ?? "-"), level \(model.outputVolume?.percent ?? -1), "
                  + "muted \(model.outputVolume?.isMuted == true), offer \(model.callSuggestion != nil), moved \(model.callWasMoved), "
                  + "own \(model.store.settings.appVolumes), outputs \(model.store.settings.appOutputs), input \(snapshot.defaultInputUID ?? "-"), call \(model.callLevels), mutedApps \(model.playingApps.filter { model.isAppMuted($0.app.key) }.map(\.app.name))")
            return
        }
        guard let window = panel, window.isVisible else {
            print("\(command): the menu isn't open")
            return
        }
        let numbers = argument.split(separator: ",").compactMap { Double($0) }
        func mouse(_ type: NSEvent.EventType, _ x: Double, _ y: Double) {
            let place = NSPoint(x: x, y: window.frame.height - y)
            guard let event = NSEvent.mouseEvent(with: type, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
            NSApp.postEvent(event, atStart: false)
        }
        switch command {
        case "click":
            mouse(.leftMouseDown, numbers[0], numbers[1])
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { mouse(.leftMouseUp, numbers[0], numbers[1]) }
        case "drag":
            mouse(.leftMouseDown, numbers[0], numbers[1])
            for i in 1...11 {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.016) {
                    let part = min(Double(i) / 10, 1), last = i == 11
                    mouse(last ? .leftMouseUp : .leftMouseDragged,
                          numbers[0] + (numbers[2] - numbers[0]) * part, numbers[1] + (numbers[3] - numbers[1]) * part)
                }
            }
        case "key":
            let codes: [String: (UInt16, Int)] = ["left": (123, 0xF702), "right": (124, 0xF703), "return": (36, 13), "tab": (48, 9), "m": (46, 109)]
            guard let (code, scalar) = codes[argument], let character = UnicodeScalar(scalar).map(String.init) else { return }
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: window.windowNumber, context: nil, characters: character,
                                                   charactersIgnoringModifiers: character, isARepeat: false, keyCode: code) else { continue }
                window.sendEvent(event)
            }
        case "shot":
            guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: argument))
            print("shot \(argument) window \(window.windowNumber) \(window.frame.size) key \(window.isKeyWindow)")
        default: break
        }
    }

    static func makeModel() -> AppModel {
        AppModel(previewSettingsURL: FileManager.default.temporaryDirectory.appending(path: "ducky-readme-\(UUID().uuidString).json"))
    }

    /// Music and YouTube Music in Brave sharing the monitor, each with its own volume.
    static func everyday() -> AppModel {
        let model = makeModel()
        model.store.setAppVolume(0.45, appKey: "com.brave.Browser")
        model.store.setAppVolume(0.85, appKey: "com.apple.Music")
        model.showPreview(
            snapshot: AudioSnapshot(devices: devices, defaultOutputUID: monitor.uid, defaultInputUID: mic.uid,
                                    defaultAlertOutputUID: monitor.uid, clients: [music(), brave]),
            displayVolumes: [monitor.uid: OutputVolume(level: 0.55, canMute: true)],
            tabs: ["com.brave.Browser": [BrowserTab(title: "YouTube Music", isPlaying: true)]]
        )
        for name in ["Film", "Night", "Work"] { model.saveScene(named: name) }
        return model
    }

    /// A WhatsApp call on the monitor's speakers: Music lowered, the Mac's speakers offered.
    static func onACall() -> AppModel {
        let model = makeModel()
        model.store.setAppVolume(0.85, appKey: "com.apple.Music")
        model.store.update { $0.duckLevel = 0.353 }
        model.showPreview(
            snapshot: AudioSnapshot(devices: devices, defaultOutputUID: monitor.uid, defaultInputUID: mic.uid,
                                    defaultAlertOutputUID: monitor.uid, clients: [music(), whatsapp]),
            call: CallState(callApps: ["net.whatsapp.WhatsApp": "WhatsApp"]),
            suggestion: CallSwitchTarget(outputUID: speakers.uid),
            displayVolumes: [monitor.uid: OutputVolume(level: 0.55, canMute: true), speakers.uid: OutputVolume(level: 0.40, canMute: true)]
        )
        for name in ["Film", "Night", "Work"] { model.saveScene(named: name) }
        return model
    }

    /// The same call after "Move to MacBook".
    static func moved() -> AppModel {
        let model = onACall()
        model.acceptCallSwitch()
        return model
    }

    /// Brave on the AirPods while Music stays on the monitor.
    static func routed() -> AppModel {
        let model = everyday()
        model.setAppOutput(airpods.uid, appKey: "com.brave.Browser")
        return model
    }

    /// The everyday desk with a fourth output.
    static func four() -> AppModel {
        let model = everyday(), headphones = [AudioDevice(uid: "SAMPLE-XM6:output", objectID: 8, name: "WH-1000XM6", transport: .bluetooth, outputChannels: 2),
                                              AudioDevice(uid: "SAMPLE-XM6:input", objectID: 9, name: "WH-1000XM6", transport: .bluetooth, inputChannels: 1)]
        model.showPreview(
            snapshot: AudioSnapshot(devices: devices + headphones, defaultOutputUID: monitor.uid, defaultInputUID: mic.uid,
                                    defaultAlertOutputUID: monitor.uid, clients: [music(), brave]),
            displayVolumes: [monitor.uid: OutputVolume(level: 0.55, canMute: true)],
            tabs: ["com.brave.Browser": [BrowserTab(title: "YouTube Music", isPlaying: true)]]
        )
        return model
    }

    /// Six apps, five outputs, long names: nothing may overflow.
    static func many() -> AppModel {
        let model = makeModel()
        let more = [AudioDevice(uid: "SAMPLE-DOCK", objectID: 6, name: "CalDigit Thunderbolt 4 Dock Audio", transport: .usb, outputChannels: 2),
                    AudioDevice(uid: "SAMPLE-TV", objectID: 7, name: "Living Room", transport: .airPlay, outputChannels: 2)]
        func app(_ id: UInt32, _ key: String, _ name: String, _ path: String, on device: AudioDevice) -> AudioClient {
            AudioClient(objectID: id, pid: Int32(id), appBundleID: key, appName: name, appPath: path, isPlaying: true, outputDeviceUIDs: [device.uid])
        }
        let dock = more[0]
        let clients = [app(60, "com.apple.Music", "Music", "/System/Applications/Music.app", on: dock),
                       app(61, "com.brave.Browser", "Brave Browser", "/Applications/Brave Browser.app", on: dock),
                       app(62, "com.apple.QuickTimePlayerX", "QuickTime Player", "/System/Applications/QuickTime Player.app", on: dock),
                       app(63, "com.apple.podcasts", "Podcasts", "/System/Applications/Podcasts.app", on: dock),
                       app(64, "com.apple.TV", "TV", "/System/Applications/TV.app", on: monitor),
                       app(65, "com.example.long", "An App With a Very Long Name", "/System/Applications/Chess.app", on: dock)]
        model.store.setAppVolume(0.45, appKey: "com.brave.Browser")
        model.store.setAppVolume(0.6, appKey: "com.apple.podcasts")
        model.store.setAppMuted(true, appKey: "com.apple.QuickTimePlayerX")
        model.showPreview(
            snapshot: AudioSnapshot(devices: devices + more, defaultOutputUID: dock.uid, defaultInputUID: mic.uid,
                                    defaultAlertOutputUID: dock.uid, clients: clients),
            displayVolumes: [dock.uid: OutputVolume(level: 0.8, canMute: true)],
            tabs: ["com.brave.Browser": [BrowserTab(title: "Holiday video from last summer, the final cut", isPlaying: true)]]
        )
        for name in ["Film", "Night", "Work", "Podcast recording", "Late evening"] { model.saveScene(named: name) }
        return model
    }

    /// Nothing playing, no scenes, an output macOS can't set the volume of.
    static func quiet() -> AppModel {
        let model = makeModel()
        model.showPreview(snapshot: AudioSnapshot(devices: devices, defaultOutputUID: airpods.uid, defaultInputUID: mic.uid,
                                                  defaultAlertOutputUID: airpods.uid))
        return model
    }

    /// An output that can't play, with its notice.
    static func notices() -> AppModel {
        let model = makeModel()
        model.showPreview(snapshot: AudioSnapshot(devices: devices, defaultOutputUID: monitor.uid, defaultInputUID: mic.uid,
                                                  defaultAlertOutputUID: monitor.uid, clients: [music()]),
                          displayVolumes: [monitor.uid: OutputVolume(level: 0.55, isMuted: true, canMute: true)], silent: [monitor.uid])
        model.crashReporter.showPreview()
        model.updates.showPreview(version: "0.2.5")
        return model
    }

    static func render(_ model: AppModel, dark: Bool, to url: URL) {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let host = NSHostingView(rootView: MenuContentView(model: model)
            .environment(\.colorScheme, dark ? .dark : .light)
            .environment(\.controlActiveState, .key)
            .environment(\.isReadmeRender, true))
        host.appearance = appearance
        let size = host.fittingSize
        // An active, key window far off-screen: controls draw in their active colours (blue
        // switches and sliders), exactly like the real, open popover.
        let window = KeyableWindow(contentRect: CGRect(origin: CGPoint(x: -20_000, y: -20_000), size: size),
                                   styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = appearance
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = host
        host.frame = CGRect(origin: .zero, size: size)
        NSApp.setActivationPolicy(.accessory)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        host.layoutSubtreeIfNeeded()
        // Let SwiftUI settle (images, symbol effects) before drawing.
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        window.orderOut(nil)
        print("wrote \(url.path) \(rep.pixelsWide)x\(rep.pixelsHigh)")
    }
}
/// Borderless windows can't become key by default; the renders need a key window.
private final class KeyableWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    // Controls pick their active (accent) colours from these; the app can't always become
    // active when launched from Terminal, so the render window reports itself as key.
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}
#endif
