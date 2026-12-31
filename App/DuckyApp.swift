import AppKit
import DuckyKit
import SwiftUI

@main
struct DuckyApp: App {
    @State private var model = DuckyApp.makeModel()

    /// Two copies would fight over default devices and audio taps: a second copy hands over to
    /// the running one and quits.
    static func ensureSingleInstance() {
        guard let id = Bundle.main.bundleIdentifier else { return }
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: id).filter { $0.processIdentifier != getpid() }
        guard let running = others.first else { return }
        running.activate()
        exit(0)
    }

    /// A screenshot run (debug builds only) must not start a second, real audio engine next to
    /// the installed Ducky, so it gets a sample-data model.
    /// Runs before anything else (SwiftUI creates @State before init), so a second copy quits
    /// before its model can touch audio.
    static func makeModel() -> AppModel {
        #if DEBUG
        if ReadmeScreenshots.requestedDirectory != nil { return ReadmeScreenshots.makeModel() }
        if let name = ReadmeScreenshots.sampleMenu {
            let model = ReadmeScreenshots.sample(name)
            ReadmeScreenshots.runSampleSteps(on: model)
            return model
        }
        #endif
        ensureSingleInstance()
        return AppModel()
    }

    init() {
        #if DEBUG
        let isScreenshotRun = ReadmeScreenshots.requestedDirectory != nil || ReadmeScreenshots.sampleMenu != nil
        #else
        let isScreenshotRun = false
        #endif
        if !isScreenshotRun {
            CrashRelauncher.start()
        }
        #if DEBUG
        // Crash on purpose to test crash reporting end to end: --debug-crash-after <seconds>.
        if let i = CommandLine.arguments.firstIndex(of: "--debug-crash-after"), i + 1 < CommandLine.arguments.count,
           let seconds = Double(CommandLine.arguments[i + 1]) {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { fatalError("Debug crash test") }
        }
        if ReadmeScreenshots.requestedDirectory != nil {
            DispatchQueue.main.async {
                ReadmeScreenshots.export()
                exit(0)
            }
        }
        #endif
    }

    var body: some Scene {
        MenuBarExtra {
            MenuContentView(model: model)
        } label: {
            MenuBarIcon(isMuted: model.outputVolume?.isMuted == true, isOnCall: model.call.isActive)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(model: model)
        }
    }
}
