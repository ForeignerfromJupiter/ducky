import Foundation

/// Whether a call is going on, and which apps are in it. Any app using a microphone counts —
/// WhatsApp, Slack, Zoom, Teams, Meet in a browser, Granola, apps installed later — except
/// background processes, dictation tools and AI assistants (`DictationApps`) and apps the user excluded.
public struct CallState: Equatable, Sendable {
    /// App key (bundle ID) → display name of each app using the mic.
    public var callApps: [String: String]

    public init(callApps: [String: String] = [:]) {
        self.callApps = callApps
    }

    public static let none = CallState()
    public var isActive: Bool { !callApps.isEmpty }

    /// "WhatsApp", "WhatsApp and Brave Browser", "Zoom, Slack and Brave Browser".
    public var summary: String {
        let names = callApps.values.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        case 2: return "\(names[0]) and \(names[1])"
        default: return names.dropLast().joined(separator: ", ") + " and " + names.last!
        }
    }
}

/// Pure state machine: feed it each snapshot; it holds the call open for a grace period after
/// the mic goes quiet, so a short mute or a mic restart doesn't bounce the volumes.
public struct CallDetector: Sendable {
    private var lastCallApps: [String: String] = [:]
    private var lastMicAt: Date?

    public init() {}

    /// The call state now, and when to evaluate again if nothing else changes (end of grace).
    public mutating func evaluate(snapshot: AudioSnapshot, settings: AppSettings, now: Date) -> (state: CallState, recheckAt: Date?) {
        var micApps: [String: String] = [:]
        for client in snapshot.clients where client.isRecording && !client.isBackground {
            let key = client.appBundleID ?? client.appName
            guard settings.triggersCall(appKey: key, name: client.appName) else { continue }
            micApps[key] = client.appName
        }
        if !micApps.isEmpty {
            lastCallApps = micApps
            lastMicAt = now
            return (CallState(callApps: micApps), nil)
        }
        if let lastMicAt {
            let end = lastMicAt.addingTimeInterval(settings.callEndGraceSeconds)
            if now < end { return (CallState(callApps: lastCallApps), end) }
        }
        lastCallApps = [:]
        lastMicAt = nil
        return (.none, nil)
    }
}
