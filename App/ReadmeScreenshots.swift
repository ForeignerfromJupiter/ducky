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
    static let speakers = AudioDevice(uid: "BuiltInSpeakerDevice", objectID: 1, name: "MacBook Pro Speakers", transport: .builtIn, outputChannels: 2)
    static let monitor = AudioDevice(uid: "SAMPLE-MONITOR", objectID: 2, name: "BenQ PD2706QN", transport: .displayPort, outputChannels: 2)
    static let airpods = AudioDevice(uid: "SAMPLE-AIRPODS:output", objectID: 3, name: "AirPods Pro", transport: .bluetooth, outputChannels: 2)
    static let airpodsMic = AudioDevice(uid: "SAMPLE-AIRPODS:input", objectID: 4, name: "AirPods Pro", transport: .bluetooth, inputChannels: 1)
    static let mic = AudioDevice(uid: "BuiltInMicrophoneDevice", objectID: 5, name: "MacBook Pro Microphone", transport: .builtIn, inputChannels: 1)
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
        }
    }

    static func makeModel() -> AppModel {
        AppModel(previewSettingsURL: FileManager.default.temporaryDirectory.appending(path: "ducky-readme-\(UUID().uuidString).json"))
    }

    /// Music and YouTube Music in Brave sharing the monitor, each with its own volume.
    static func everyday() -> AppModel {
        let model = makeModel()
        model.store.setAppVolume(0.45, appKey: "com.brave.Browser")
        model.showPreview(
            snapshot: AudioSnapshot(devices: devices, defaultOutputUID: monitor.uid, defaultInputUID: mic.uid,
                                    defaultAlertOutputUID: monitor.uid, clients: [music(), brave]),
            displayVolumes: [monitor.uid: OutputVolume(level: 0.55, canMute: true)],
            tabs: ["com.brave.Browser": [BrowserTab(title: "YouTube Music", isPlaying: true)]]
        )
        return model
    }

    /// A WhatsApp call on the monitor's speakers: Music lowered, the Mac's speakers offered.
    static func onACall() -> AppModel {
        let model = makeModel()
        model.showPreview(
            snapshot: AudioSnapshot(devices: devices, defaultOutputUID: monitor.uid, defaultInputUID: mic.uid,
                                    defaultAlertOutputUID: monitor.uid, clients: [music(), whatsapp]),
            call: CallState(callApps: ["net.whatsapp.WhatsApp": "WhatsApp"]),
            suggestion: CallSwitchTarget(outputUID: speakers.uid),
            displayVolumes: [monitor.uid: OutputVolume(level: 0.55, canMute: true)]
        )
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
private final class KeyableWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    // Controls pick their active (accent) colours from these; the app can't always become
    // active when launched from Terminal, so the render window reports itself as key.
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}
#endif
