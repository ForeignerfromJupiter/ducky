import Foundation

/// Decides when to lower an output because headphones disconnected while playing, so the music doesn't
/// carry on loudly from the speakers. Pure: AppModel feeds it snapshots and changes the volume.
public struct HeadphonesGuard: Sendable {
    /// How long after the disconnect an output the sound lands on is still lowered: macOS picks one, and
    /// auto-switch may move on to another. Also how recently the headphones must have been playing, since
    /// macOS may change the output, or the app may pause, just before the device goes away.
    public static let window: TimeInterval = 3

    private var lastPlayed: (uid: String, date: Date)?
    private var openUntil: Date?
    private var ignoreUntil: Date?
    private var lowered: Set<String> = []

    public init() {}

    /// Call on every snapshot change, before `shouldLower`, with the snapshots as heard (`AppRoutes.heard`).
    public mutating func observe(old: AudioSnapshot, new: AudioSnapshot, settings: AppSettings, now: Date) {
        guard settings.lowerWhenHeadphonesDisconnect else { return self = HeadphonesGuard() }
        if let ignoreUntil {
            if now < ignoreUntil { return }
            self.ignoreUntil = nil
        }
        // `old` was still true until just now, however long ago it was read.
        for snapshot in [old, new] {
            let playing = OutputHealth.playingOutputs(snapshot)
            guard let main = snapshot.defaultOutputUID else { continue }
            // Or an app was sent to headphones while the main output was quiet. With something playing there
            // already, its level is one the user is listening to, so it stays.
            let candidates = playing.contains(main) ? [main] : playing.sorted()
            if let uid = candidates.first(where: { Self.isHeadphones($0, in: snapshot, settings: settings) }) {
                lastPlayed = (uid, now)
            }
        }
        if let uid = new.defaultOutputUID, Self.isHeadphones(uid, in: new, settings: settings) { openUntil = nil }
        if let played = lastPlayed, new.device(uid: played.uid)?.hasOutput != true {
            if now.timeIntervalSince(played.date) <= Self.window {
                openUntil = now.addingTimeInterval(Self.window)
                lowered = []
            }
            lastPlayed = nil
        }
    }

    /// The user picked an output themselves: leave its volume alone, even if they then turn the
    /// headphones off.
    public mutating func userDidSelect(now: Date) {
        self = HeadphonesGuard()
        ignoreUntil = now.addingTimeInterval(Self.window)
    }

    /// Whether to lower output `uid`, which the sound is on or about to move to. True once per output.
    public mutating func shouldLower(_ uid: String?, snapshot: AudioSnapshot, settings: AppSettings, now: Date) -> Bool {
        guard let uid, let openUntil, now <= openUntil, snapshot.device(uid: uid)?.hasOutput == true,
              !Self.isHeadphones(uid, in: snapshot, settings: settings) else { return false }
        return lowered.insert(uid).inserted
    }

    private static func isHeadphones(_ uid: String, in snapshot: AudioSnapshot, settings: AppSettings) -> Bool {
        guard let device = snapshot.device(uid: uid) else { return false }
        return OutputKind.of(device, settings: settings) == .headphones
    }
}
