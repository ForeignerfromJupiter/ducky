import Foundation
import os

/// Runs the process taps that make per-app volume work. `apply` takes the full set of taps that
/// should exist (from AppVolumePlan) and diffs: unchanged taps just get the new gain (fades in the
/// IO block), changed ones are rebuilt, unneeded ones fade back to full and are then destroyed (which
/// un-mutes the app).
/// All HAL work happens on one serial queue, off the main thread.
public final class AppVolumeEngine: @unchecked Sendable {
    public static let shared = AppVolumeEngine()

    public struct TapStats: Sendable, Equatable {
        public let key: String
        public let frames: UInt64
        public let inputPeak: Float
        public let outputPeak: Float
        public let gain: Float
    }

    private static let log = Logger(subsystem: "com.ashik.audiorouter", category: "app-volume")
    private let queue = DispatchQueue(label: "com.ashik.audiorouter.app-volume", qos: .userInitiated)
    private var taps: [String: ProcessTap] = [:] // queue only
    /// Taps no longer needed whose app still plays: fading back to full before they're removed. Queue only.
    private var releasing: [String: UUID] = [:]
    /// Paused apps with an output of their own, kept silent where they'd play by themselves, by app key. Queue only.
    private var holds: [String: ProcessTap] = [:]
    private var statsTimer: DispatchSourceTimer?   // queue only

    private init() {}

    /// Makes the running taps match `specs`. `alreadyPlaying`: keys of apps that were playing before
    /// this change, so their volume fades instead of jumping; others start at their own volume.
    /// `playing`: keys of apps playing now; their tap fades back up before it's removed.
    /// `routes`: the output of each app that has its own (`AppRoutes.active`), also while the app is paused.
    /// Calls `completion` on the main actor with any failures, keyed by app.
    public func apply(_ specs: [TapSpec], alreadyPlaying: Set<String>, playing: Set<String>, routes: [String: String] = [:],
                      completion: (@MainActor @Sendable ([String: String]) -> Void)? = nil) {
        queue.async {
            var failures: [String: String] = [:]
            let wanted = Dictionary(specs.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
            let playingApps = Self.apps(playing)
            let movingApps = Set(specs.filter(\.isMoved).map(\.appKey))
            for (key, tap) in self.taps where wanted[key] == nil {
                let appKey = tap.spec.appKey
                if tap.spec.isMoved || movingApps.contains(appKey) {
                    if playingApps.contains(appKey), (try? AudioSystem.deviceID(forUID: tap.spec.deviceUID)) ?? nil != nil {
                        // The app's sound goes on elsewhere: fade it out here.
                        self.release(tap, key: key, to: 0)
                    } else {
                        if tap.spec.isMoved, routes[appKey] == tap.spec.deviceUID, !playingApps.contains(appKey) { self.hold(tap.spec) }
                        self.stop(tap, key: key)
                    }
                } else if playing.contains(key) {
                    self.release(tap, key: key, to: 1)
                } else {
                    self.stop(tap, key: key)
                }
            }
            for (key, spec) in wanted {
                self.releasing[key] = nil
                if let tap = self.taps[key], tap.spec.processObjectIDs == spec.processObjectIDs, tap.spec.isMoved == spec.isMoved {
                    tap.gain.set(spec.gain)
                    tap.gain.movieOn.store(spec.movieMode, ordering: .relaxed)
                    continue
                }
                // Start the replacement before stopping the old tap: with neither running, the app
                // would play at full volume in between.
                let old = self.taps.removeValue(forKey: key)
                defer { old?.destroy() }
                let isMoving = spec.isMoved ? Self.apps(alreadyPlaying).contains(spec.appKey)
                    : self.taps.values.contains { $0.spec.appKey == spec.appKey && $0.spec.isMoved }
                let startGain = AppVolumePlan.startGain(
                    target: spec.gain,
                    replacing: old.map { Float(bitPattern: $0.gain.level.load(ordering: .relaxed)) },
                    wasPlaying: alreadyPlaying.contains(key),
                    isMoving: isMoving
                )
                // Movie mode fades in the same way.
                let startMovieMix = old.map { Float(bitPattern: $0.gain.movieLevel.load(ordering: .relaxed)) }
                    ?? (spec.movieMode && !alreadyPlaying.contains(key) ? 1 : 0)
                do {
                    let tap = try ProcessTap(spec: spec, startGain: startGain, startMovieMix: startMovieMix)
                    self.taps[key] = tap
                    Self.log.info("started tap \(key, privacy: .public) gain \(startGain) → \(spec.gain) movie \(spec.movieMode) moved \(spec.isMoved) processes \(spec.processObjectIDs, privacy: .public) buffer \(tap.bufferFrames)")
                } catch {
                    failures[spec.appKey] = String(describing: error)
                    Self.log.error("tap \(key, privacy: .public) failed: \(String(describing: error), privacy: .public)")
                }
            }
            self.dropHolds(playingApps: playingApps, routes: routes)
            self.updateStatsTimer()
            if let completion {
                Task { @MainActor in completion(failures) }
            }
        }
    }

    /// The apps in a set of `TapSpec.key`s.
    private static func apps(_ keys: Set<String>) -> Set<String> {
        Set(keys.map { String($0.prefix { $0 != "|" }) })
    }

    /// Keeps a paused app silent until it plays again; see `ProcessTap.init(holding:)`.
    private func hold(_ spec: TapSpec) {
        do {
            holds[spec.appKey] = try ProcessTap(holding: spec)
            Self.log.info("holding \(spec.key, privacy: .public) while it's paused")
        } catch {
            Self.log.error("couldn't hold \(spec.key, privacy: .public): \(String(describing: error), privacy: .public)")
        }
    }

    /// Lets go of apps that play again (their tap has taken over by now), no longer have that output, or quit.
    private func dropHolds(playingApps: Set<String>, routes: [String: String]) {
        guard !holds.isEmpty else { return }
        let running = Set(AudioSystem.processObjectIDs())
        for (appKey, tap) in holds
        where playingApps.contains(appKey) || routes[appKey] != tap.spec.deviceUID || running.isDisjoint(with: tap.spec.processObjectIDs) {
            tap.destroy()
            holds[appKey] = nil
        }
    }

    /// Fades the tap to full volume (the app then carries on by itself) or to silence (it moved to another
    /// output), then removes it unless it was wanted again meanwhile.
    private func release(_ tap: ProcessTap, key: String, to level: Float) {
        tap.gain.set(level)
        if level > 0 { tap.gain.movieOn.store(false, ordering: .relaxed) }
        guard releasing[key] == nil else { return }
        let token = UUID()
        releasing[key] = token
        queue.asyncAfter(deadline: .now() + TapGain.fadeSeconds + 0.1) { [weak self] in
            guard let self, self.releasing[key] == token, let tap = self.taps[key] else { return }
            self.stop(tap, key: key)
            self.updateStatsTimer()
        }
    }

    private func stop(_ tap: ProcessTap, key: String) {
        tap.destroy()
        taps[key] = nil
        releasing[key] = nil
        Self.log.info("stopped tap \(key, privacy: .public) at gain \(Float(bitPattern: tap.gain.level.load(ordering: .relaxed)))")
    }

    public func stopAll() {
        queue.sync {
            releasing = [:]
            holds.values.forEach { $0.destroy() }
            holds = [:]
            taps.values.forEach { $0.destroy() }
            taps = [:]
            updateStatsTimer()
        }
    }

    public func stats() -> [TapStats] {
        queue.sync {
            taps.map { key, tap in
                TapStats(
                    key: key,
                    frames: tap.gain.frames.load(ordering: .relaxed),
                    inputPeak: Float(bitPattern: tap.gain.inputPeak.load(ordering: .relaxed)),
                    outputPeak: Float(bitPattern: tap.gain.outputPeak.load(ordering: .relaxed)),
                    gain: Float(bitPattern: tap.gain.target.load(ordering: .relaxed))
                )
            }.sorted { $0.key < $1.key }
        }
    }

    /// While taps run, log their stats every 3 s at debug level (to verify audio flows and the
    /// gain is applied: output peak ≈ input peak × gain).
    private func updateStatsTimer() {
        if taps.isEmpty {
            statsTimer?.cancel()
            statsTimer = nil
            return
        }
        guard statsTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 3, repeating: 3)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            for (key, tap) in self.taps {
                let inPeak = Float(bitPattern: tap.gain.inputPeak.load(ordering: .relaxed))
                let outPeak = Float(bitPattern: tap.gain.outputPeak.load(ordering: .relaxed))
                Self.log.debug("tap \(key, privacy: .public): cycles \(tap.gain.cycles.load(ordering: .relaxed)) inputs \(tap.gain.inputBuffers.load(ordering: .relaxed)) frames \(tap.gain.frames.load(ordering: .relaxed)) in \(inPeak) out \(outPeak) gain \(Float(bitPattern: tap.gain.target.load(ordering: .relaxed)))")
            }
        }
        timer.resume()
        statsTimer = timer
    }
}
