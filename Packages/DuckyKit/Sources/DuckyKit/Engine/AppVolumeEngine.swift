import Foundation
import os

/// Runs the process taps that make per-app volume work. `apply` takes the full set of taps that
/// should exist (from AppVolumePlan) and diffs: unchanged taps just get the new gain (fades in the
/// IO block), changed ones are rebuilt, unneeded ones are destroyed (which un-mutes the app).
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
    private var statsTimer: DispatchSourceTimer?   // queue only

    private init() {}

    /// Makes the running taps match `specs`. Calls `completion` on the main actor with any
    /// failures, keyed by app.
    public func apply(_ specs: [TapSpec], completion: (@MainActor @Sendable ([String: String]) -> Void)? = nil) {
        queue.async {
            var failures: [String: String] = [:]
            let wanted = Dictionary(specs.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
            for (key, tap) in self.taps where wanted[key] == nil {
                tap.destroy()
                self.taps[key] = nil
                Self.log.info("stopped tap \(key, privacy: .public)")
            }
            for (key, spec) in wanted {
                if let tap = self.taps[key], tap.spec.processObjectIDs == spec.processObjectIDs, tap.spec.deviceUID == spec.deviceUID {
                    tap.gain.set(spec.gain)
                    continue
                }
                self.taps[key]?.destroy()
                self.taps[key] = nil
                do {
                    let tap = try ProcessTap(spec: spec)
                    self.taps[key] = tap
                    Self.log.info("started tap \(key, privacy: .public) gain \(spec.gain) processes \(spec.processObjectIDs, privacy: .public) buffer \(tap.bufferFrames)")
                } catch {
                    failures[spec.appKey] = String(describing: error)
                    Self.log.error("tap \(key, privacy: .public) failed: \(String(describing: error), privacy: .public)")
                }
            }
            self.updateStatsTimer()
            if let completion {
                Task { @MainActor in completion(failures) }
            }
        }
    }

    public func stopAll() {
        queue.sync {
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
