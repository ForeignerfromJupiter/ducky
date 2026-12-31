import CoreAudio
import Testing
@testable import DuckyKit

/// Runs the tap's IO block on plain buffers (no hardware, no permission).
@Suite("Tap rendering")
struct ProcessTapRenderTests {
    /// Plays `frames` stereo frames of full-scale input and returns the output samples.
    private func render(_ gain: TapGain, frames: Int) -> [Float] {
        var source = [Float](repeating: 1, count: frames * 2)
        var destination = [Float](repeating: 9, count: frames * 2)
        let bytes = UInt32(frames * 2 * MemoryLayout<Float>.size)
        source.withUnsafeMutableBytes { sourceBytes in
            destination.withUnsafeMutableBytes { destinationBytes in
                var input = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: bytes, mData: sourceBytes.baseAddress))
                var output = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: bytes, mData: destinationBytes.baseAddress))
                ProcessTap.render(input: &input, output: &output, tapIndex: 0, channels: 2, gain: gain)
            }
        }
        return destination
    }

    @Test func aTapStartingAtItsOwnVolumeIsNeverLouder() {
        let gain = TapGain(initial: 0.1)
        gain.set(0.1)
        #expect(render(gain, frames: 256).allSatisfy { $0 == 0.1 })
        let muted = TapGain(initial: 0)
        muted.set(0)
        #expect(render(muted, frames: 256).allSatisfy { $0 == 0 })
    }

    @Test func aFadeGoesDownSmoothlyAndReportsItsLevel() {
        let gain = TapGain(initial: 1)
        gain.set(0.1)
        let out = render(gain, frames: 256)
        #expect(zip(out, out.dropFirst()).allSatisfy { $0 >= $1 })
        #expect(out[0] > 0.99)
        // A replacement tap would carry on from exactly here.
        #expect(Float(bitPattern: gain.level.load(ordering: .relaxed)) == out.last)
        _ = render(gain, frames: 48_000)
        #expect(Float(bitPattern: gain.level.load(ordering: .relaxed)) == 0.1)
    }
}
