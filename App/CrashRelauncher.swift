import AppKit
import Foundation
import os

/// Reopens Ducky if it disappears without quitting normally (a crash), so the menu bar icon
/// doesn't just vanish. A tiny shell helper waits for Ducky's process to end; a clean exit (Quit,
/// logout, `kill`/`pkill`) leaves a marker file first, and then the helper does nothing. After
/// three crash-reopens within ten minutes it stops reopening, so a crash loop can't run forever.
@MainActor
enum CrashRelauncher {
    static let relaunchArgument = "--relaunched-after-crash"
    private static let log = Logger(subsystem: "com.ashik.audiorouter", category: "crashes")
    private static let recentKey = "crashRelaunchDates"
    private static var signalSources: [DispatchSourceSignal] = []
    private static var marker: URL?

    static var sessionDirectory: URL {
        URL.applicationSupportDirectory.appending(path: "AudioRouter/session", directoryHint: .isDirectory)
    }

    static func start() {
        let fm = FileManager.default
        try? fm.createDirectory(at: sessionDirectory, withIntermediateDirectories: true)
        // Old markers from earlier sessions are no longer needed.
        for file in (try? fm.contentsOfDirectory(at: sessionDirectory, includingPropertiesForKeys: nil)) ?? [] {
            try? fm.removeItem(at: file)
        }

        if CommandLine.arguments.contains(relaunchArgument) {
            var recent = (UserDefaults.standard.array(forKey: recentKey) as? [Date] ?? []).filter { Date().timeIntervalSince($0) < 600 }
            recent.append(Date())
            UserDefaults.standard.set(recent, forKey: recentKey)
            if recent.count >= 3 {
                log.error("crashed \(recent.count) times in 10 minutes; not reopening after the next crash")
                installCleanExitHandlers(marker: nil)
                return
            }
        }

        let marker = sessionDirectory.appending(path: "clean-exit-\(getpid())")
        self.marker = marker
        installCleanExitHandlers(marker: marker)
        spawnWatcher(marker: marker)
    }

    /// Normal quit and polite kills (SIGTERM from logout/`pkill`, SIGINT from Ctrl-C) are clean.
    private static func installCleanExitHandlers(marker: URL?) {
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { markCleanExit() }
        }
        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler {
                MainActor.assumeIsolated { markCleanExit() }
                exit(0)
            }
            source.resume()
            signalSources.append(source)
        }
    }

    static func markCleanExit() {
        guard let marker else { return }
        FileManager.default.createFile(atPath: marker.path(percentEncoded: false), contents: nil)
    }

    private static func spawnWatcher(marker: URL) {
        let script = """
        pid="$1"; marker="$2"; app="$3"
        while kill -0 "$pid" 2>/dev/null; do sleep 2; done
        if [ -e "$marker" ]; then rm -f "$marker"; exit 0; fi
        sleep 2
        /usr/bin/open "$app" --args \(relaunchArgument)
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script, "sh", String(getpid()), marker.path(percentEncoded: false), Bundle.main.bundlePath]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            log.info("crash watcher started (pid \(process.processIdentifier))")
        } catch {
            log.error("couldn't start crash watcher: \(error.localizedDescription, privacy: .public)")
        }
    }
}
