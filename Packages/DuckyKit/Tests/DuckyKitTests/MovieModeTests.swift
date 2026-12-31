import Foundation
import Testing
@testable import DuckyKit

@Suite("Movie mode")
struct MovieModeTests {
    private func db(_ value: Float) -> Float { 20 * log10(max(value, 1e-9)) }

    /// Runs `seconds` of a sine at `level` dB (peak) and returns the output, interleaved stereo.
    private func run(_ movie: MovieMode, level: Float, frequency: Float = 500, seconds: Double = 3, on: Bool = true, side: Bool = false) -> [Float] {
        let amplitude = pow(10, level / 20)
        var out: [Float] = []
        for i in 0..<Int(seconds * 48_000) {
            let value = amplitude * sin(2 * .pi * frequency * Float(i % 48_000) / 48_000)
            var frame = [value, side ? -value : value]
            frame.withUnsafeMutableBufferPointer { movie.process($0.baseAddress!, channels: 2, on: on) }
            out += frame
        }
        return out
    }

    private func settledPeak(_ out: [Float]) -> Float { db(out.suffix(9_600).map(abs).max() ?? 0) }

    private func change(_ level: Float, frequency: Float = 500, side: Bool = false) -> Float {
        settledPeak(run(MovieMode(sampleRate: 48_000, mix: 1), level: level, frequency: frequency, side: side)) - level
    }

    @Test func quietComesUpAndLoudGoesDown() {
        #expect(change(-35) > 5)
        #expect(change(-3) < -3)
        // Closer together, but still in order.
        let levels: [Float] = [-60, -45, -35, -25, -15, -5, 0]
        let after = levels.map { $0 + change($0) }
        #expect(zip(after, after.dropFirst()).allSatisfy { $0 < $1 })
        #expect(after.last! - after[2] < 25)
    }

    @Test func nearSilenceIsNotRaised() {
        #expect(change(-80) < 1.5)
        #expect(run(MovieMode(sampleRate: 48_000, mix: 1), level: -300, seconds: 1).allSatisfy { abs($0) < 1e-6 })
    }

    @Test func speechIsLiftedOverRumbleAndOnlyInTheCentre() {
        #expect(change(-30, frequency: 2_200) - change(-30, frequency: 60) > 4)
        #expect(change(-30, frequency: 2_200) - change(-30, frequency: 2_200, side: true) > 1)
    }

    @Test func aSuddenLoudMomentNeverClips() {
        let movie = MovieMode(sampleRate: 48_000, mix: 1)
        _ = run(movie, level: -40)
        #expect(run(movie, level: 0, seconds: 0.5).allSatisfy { abs($0) <= MovieMode.ceiling })
    }

    @Test func turningItOffFadesBackToTheOriginalSound() {
        let movie = MovieMode(sampleRate: 48_000, mix: 1)
        _ = run(movie, level: -30, seconds: 1)
        let fading = run(movie, level: -30, seconds: 1, on: false)
        #expect(!movie.isNeeded(on: false))
        #expect(abs(settledPeak(fading) + 30) < 0.1)
        // No click: a −30 dB 500 Hz sine never moves faster than this per sample, even fully lifted.
        let left = stride(from: 0, to: fading.count, by: 2).map { fading[$0] }
        #expect(zip(left, left.dropFirst()).allSatisfy { abs($0 - $1) < 0.01 })
    }

    @Test func aBrokenSampleDoesNotBreakTheRest() {
        let movie = MovieMode(sampleRate: 48_000, mix: 1)
        var bad: [Float] = [.nan, .infinity]
        bad.withUnsafeMutableBufferPointer { movie.process($0.baseAddress!, channels: 2, on: true) }
        let out = run(movie, level: -20, seconds: 1)
        #expect(out.suffix(48_000).allSatisfy { $0.isFinite })
        #expect(settledPeak(out) > -25)
    }

    @Test func monoAndSurroundWork() {
        for channels in [1, 6, 12] {
            let movie = MovieMode(sampleRate: 44_100, mix: 1)
            var frame = [Float](repeating: 0.1, count: channels)
            frame.withUnsafeMutableBufferPointer { movie.process($0.baseAddress!, channels: channels, on: true) }
            #expect(frame.allSatisfy { $0.isFinite && $0 > 0 })
        }
    }

    @Test func aMovieAppGetsATapEvenAtFullVolumeButNotInACall() {
        let app = "com.example.player"
        let client = AudioClient(objectID: 7, pid: 70, appBundleID: app, appName: "Player", isPlaying: true, outputDeviceUIDs: [Fixtures.benq.uid])
        var snapshot = Fixtures.snapshot()
        snapshot.clients = [client]
        #expect(AppVolumePlan.specs(snapshot: snapshot, settings: AppSettings()).isEmpty)
        let settings = AppSettings(movieModeApps: [app])
        let specs = AppVolumePlan.specs(snapshot: snapshot, settings: settings)
        #expect(specs.map(\.movieMode) == [true])
        #expect(specs.map(\.gain) == [1])
    }
}
