import Foundation

/// Pure bookkeeping for "this output can't play": which devices to probe with `OutputProbe`,
/// how often, and which are currently silent.
///
/// Only devices that apps are playing on are probed, each at most every `recheckWorking` seconds,
/// or `recheckSilent` while it's silent, so the warning clears soon after it works again. Never
/// when nothing plays there: probing a stuck device makes coreaudiod hold a sleep-preventing power
/// assertion for ~10 s, which would otherwise keep the Mac awake indefinitely. Disconnected devices
/// are forgotten (replugging resets the check).
public struct OutputHealth: Sendable {
    public static let recheckWorking: TimeInterval = 30
    public static let recheckSilent: TimeInterval = 10

    /// Output devices macOS refuses to run, by UID.
    public private(set) var silent: Set<String> = []
    private var lastProbe: [String: Date] = [:]

    public init() {}

    /// Output devices that apps (other than Ducky's own taps) are playing on.
    public static func playingOutputs(_ snapshot: AudioSnapshot) -> Set<String> {
        let outputs = Set(snapshot.devices.filter { $0.outputChannels > 0 }.map(\.uid))
        var playing = Set<String>()
        for client in snapshot.clients where client.isPlaying {
            for uid in client.outputDeviceUIDs where outputs.contains(uid) && !uid.hasPrefix(AppVolumePlan.aggregateUIDPrefix) {
                playing.insert(uid)
            }
        }
        return playing
    }

    /// The devices to probe now, marked as probed. Call `record` with each result.
    public mutating func devicesToProbe(snapshot: AudioSnapshot, now: Date) -> [String] {
        let connected = Set(snapshot.devices.map(\.uid))
        silent.formIntersection(connected)
        lastProbe = lastProbe.filter { connected.contains($0.key) }
        let candidates = Self.playingOutputs(snapshot)
        let due = candidates.filter { uid in
            guard let last = lastProbe[uid] else { return true }
            let interval = silent.contains(uid) ? Self.recheckSilent : Self.recheckWorking
            return now.timeIntervalSince(last) >= interval
        }
        for uid in due { lastProbe[uid] = now }
        return due.sorted()
    }

    /// A probe's result. `nil` (unknown) changes nothing.
    public mutating func record(uid: String, canPlay: Bool?) {
        switch canPlay {
        case true?: silent.remove(uid)
        case false?: silent.insert(uid)
        case nil: break
        }
    }

    /// Where to send the sound instead: the best connected output by priority that isn't silent.
    public static func fallback(excluding silent: Set<String>, snapshot: AudioSnapshot, settings: AppSettings) -> AudioDevice? {
        var usable = snapshot
        usable.devices = snapshot.devices.filter { !silent.contains($0.uid) }
        return DevicePriority.preferredDevice(for: .output, snapshot: usable, settings: settings)
    }
}
