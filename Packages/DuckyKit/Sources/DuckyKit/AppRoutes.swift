import Foundation

/// Pure rules for playing single apps on an output of their own ("Brave on the headphones, the rest on the
/// monitor"). Apps always play where macOS or they themselves decide; Ducky then taps an app's sound,
/// silences it there and plays it on the chosen output instead (`ProcessTap`).
public enum AppRoutes {
    /// The chosen output of every app whose choice can be used now, by app key. A disconnected output's apps
    /// play where the rest does, and move back when it returns.
    public static func active(settings: AppSettings, snapshot: AudioSnapshot) -> [String: String] {
        settings.appOutputs.filter { snapshot.device(uid: $0.value)?.hasOutput == true }
    }

    /// The snapshot as it's heard: apps with an output of their own play there. Everything about where sound
    /// comes out (the menu, volumes, calls, checks for silent outputs) uses this one.
    public static func heard(_ snapshot: AudioSnapshot, settings: AppSettings) -> AudioSnapshot {
        let routes = active(settings: settings, snapshot: snapshot)
        guard !routes.isEmpty else { return snapshot }
        var heard = snapshot
        heard.clients = snapshot.clients.map { client in
            guard client.isPlaying, !client.isBackground, let uid = routes[client.appKey] else { return client }
            return client.playing(on: uid)
        }
        return heard
    }

    /// What to remember when the user picks `uid` for an app: nothing (nil) if it plays there by itself anyway.
    public static func choice(_ uid: String, appKey: String, snapshot: AudioSnapshot) -> String? {
        let playing = snapshot.clients.filter { $0.isPlaying && $0.appKey == appKey }
        if playing.isEmpty { return uid == snapshot.defaultOutputUID ? nil : uid }
        return playing.contains { needsMoving($0, to: uid, defaultOutputUID: snapshot.defaultOutputUID) } ? uid : nil
    }

    /// Whether Ducky has to move the app: it plays somewhere other than its chosen output.
    static func needsMoving(_ client: AudioClient, to uid: String, defaultOutputUID: String?) -> Bool {
        let devices = client.outputDeviceUIDs.isEmpty ? [defaultOutputUID].compactMap { $0 } : client.outputDeviceUIDs
        return devices.contains { $0 != uid }
    }
}
