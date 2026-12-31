import CoreAudio
import Foundation
import Synchronization

/// Gain shared between the engine (any thread) and the real-time IO block. The IO block never
/// locks or allocates: it reads the target atomically and slews towards it.
final class TapGain: @unchecked Sendable {
    let target = Atomic<UInt32>(Float(1).bitPattern)
    /// Movie mode: whether it's wanted, and its processing (set before the IO block starts, then
    /// IO-thread only; it does nothing while off).
    let movieOn = Atomic<Bool>(false)
    var movie: MovieMode?
    /// `movie.mix` after the last IO cycle: a replacement tap carries on from here.
    let movieLevel = Atomic<UInt32>(Float(0).bitPattern)
    /// IO-thread only.
    var current: Float = 1
    /// `current` after the last IO cycle, for the engine: a replacement tap carries on from here.
    let level = Atomic<UInt32>(Float(1).bitPattern)
    /// Max gain change per frame, so volume changes fade instead of jumping (set from the sample rate).
    var maxStepPerFrame: Float = Float(1.0 / (48_000 * fadeSeconds))
    /// How long a full-scale volume change takes.
    static let fadeSeconds = 0.35
    /// Holds the stereo result while it's spread over an output with another channel layout. IO-thread only.
    let scratch: UnsafeMutablePointer<Float>
    static let scratchFrames = 8192
    // Stats for verification (written by the IO thread, read by the engine).
    let frames = Atomic<UInt64>(0)
    /// IO cycles run, and the input buffer count seen in the last one (tap missing if ≤ tap index).
    let cycles = Atomic<UInt64>(0)
    let inputBuffers = Atomic<UInt32>(0)
    let inputPeak = Atomic<UInt32>(0)
    let outputPeak = Atomic<UInt32>(0)

    init(initial: Float) {
        target.store(initial.bitPattern, ordering: .relaxed)
        level.store(initial.bitPattern, ordering: .relaxed)
        current = initial
        scratch = .allocate(capacity: Self.scratchFrames * 2)
        scratch.initialize(repeating: 0, count: Self.scratchFrames * 2)
    }

    deinit { scratch.deallocate() }

    func set(_ gain: Float) {
        target.store(gain.bitPattern, ordering: .relaxed)
    }
}

/// One app's audio on one output device, played back at a chosen gain:
/// process tap (original muted) → private aggregate device on the same output → IO
/// block copies tap → output × gain. Destroying it (or Ducky quitting/crashing) un-mutes
/// the original, because the tap is private to Ducky's process.
///
/// For an app with an output of its own (`TapSpec.isMoved`) the tap takes the app's whole sound, wherever it
/// plays, as stereo; the aggregate then plays it on that output, and macOS converts between their sample rates.
final class ProcessTap {
    let spec: TapSpec
    let gain: TapGain
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    /// IO buffer size requested for the tap's aggregate device, in frames.
    static let bufferFrames: UInt32 = 256
    /// The aggregate's actual IO buffer size, for the debug log.
    private(set) var bufferFrames: UInt32 = 0

    private let startMovieMix: Float
    /// Only silences the app and plays nothing (`init(holding:)`).
    private let isHolding: Bool

    /// `startGain`: the level of the first samples; the tap fades from there to `spec.gain`
    /// (`AppVolumePlan.startGain`). `startMovieMix`: the same for Movie mode, 0 (off) to 1.
    init(spec: TapSpec, startGain: Float, startMovieMix: Float) throws(CoreAudioError) {
        self.spec = spec
        self.gain = TapGain(initial: startGain)
        self.startMovieMix = startMovieMix
        isHolding = false
        gain.movieOn.store(spec.movieMode, ordering: .relaxed)
        do {
            try start()
        } catch {
            destroy()
            throw error
        }
        gain.set(spec.gain)
    }

    /// Keeps a paused app with an output of its own silent where it would play by itself, so nothing is heard
    /// there when it starts again. No audio runs, so the output and the Mac can sleep. (A muting tap that's in
    /// no aggregate device does nothing; in one that isn't running it does, measured.)
    init(holding spec: TapSpec) throws(CoreAudioError) {
        self.spec = spec
        gain = TapGain(initial: 0)
        startMovieMix = 0
        isHolding = true
        do {
            try start()
        } catch {
            destroy()
            throw error
        }
    }

    deinit {
        destroy()
    }

    private func start() throws(CoreAudioError) {
        guard let deviceID = try AudioSystem.deviceID(forUID: spec.deviceUID) else {
            throw CoreAudioError(status: kAudioHardwareBadDeviceError, operation: "Find output \(spec.deviceUID)")
        }

        // Tap the app's processes on this device's first output stream: the tap's format then
        // matches the output stream, so the IO block is a straight copy × gain.
        let description = spec.isMoved
            ? CATapDescription(stereoMixdownOfProcesses: spec.processObjectIDs)
            : CATapDescription(processes: spec.processObjectIDs, deviceUID: spec.deviceUID, stream: 0)
        description.uuid = UUID()
        description.name = "Ducky · \(spec.appKey)"
        description.isPrivate = true
        // Silent from the moment the tap is in place. `.mutedWhenTapped` waits for the first IO cycle: the app was
        // heard at full volume for a few ms each time a tap was replaced (measured).
        description.muteBehavior = .muted
        var tap = AudioObjectID(kAudioObjectUnknown)
        try check(AudioHardwareCreateProcessTap(description, &tap), "CreateProcessTap for \(spec.appKey)")
        tapID = tap

        let format: AudioStreamBasicDescription = try AudioObject(id: tap).get(PropertyAddress(kAudioTapPropertyFormat))
        guard format.mFormatID == kAudioFormatLinearPCM,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mBitsPerChannel == 32 else {
            throw CoreAudioError(status: kAudioDeviceUnsupportedFormatError, operation: "Tap format for \(spec.appKey)")
        }
        let channels = max(Int(format.mChannelsPerFrame), 1)
        if format.mSampleRate > 0 {
            gain.maxStepPerFrame = Float(1.0 / (format.mSampleRate * TapGain.fadeSeconds))
        }

        gain.movie = MovieMode(sampleRate: format.mSampleRate, mix: startMovieMix)
        gain.movieLevel.store(startMovieMix.bitPattern, ordering: .relaxed)

        // In the aggregate's input buffer list the output device's own input streams (if any,
        // e.g. a USB headset) come first, then the tap.
        let deviceInputStreams = ((try? AudioObject(id: deviceID).getArray(
            PropertyAddress(kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput), of: AudioObjectID.self
        )) ?? []).count

        let aggregateUID = AppVolumePlan.aggregateUIDPrefix + UUID().uuidString
        let composition: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Ducky",
            kAudioAggregateDeviceUIDKey: aggregateUID,
            kAudioAggregateDeviceMainSubDeviceKey: spec.deviceUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: spec.deviceUID]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapDriftCompensationKey: true,
                kAudioSubTapUIDKey: description.uuid.uuidString,
            ]],
        ]
        var aggregate = AudioObjectID(kAudioObjectUnknown)
        try check(AudioHardwareCreateAggregateDevice(composition as CFDictionary, &aggregate), "CreateAggregateDevice for \(spec.appKey)")
        aggregateID = aggregate

        guard !isHolding else { return }

        // A smaller IO buffer than the device default (usually 512 frames) shortens the extra
        // delay of the tap path: measured 28 ms at 512, 17 ms at 256, with the work per cycle
        // still far under 1% of its time budget (docs/NOTES.md, "System-wide equalizer"). Not
        // fatal if the device refuses: the tap then runs at the device's own size.
        let aggregateObject = AudioObject(id: aggregate)
        try? aggregateObject.set(PropertyAddress(kAudioDevicePropertyBufferFrameSize), to: Self.bufferFrames)
        bufferFrames = (try? aggregateObject.get(PropertyAddress(kAudioDevicePropertyBufferFrameSize))) ?? 0

        let gain = self.gain
        var proc: AudioDeviceIOProcID?
        try check(AudioDeviceCreateIOProcIDWithBlock(&proc, aggregate, nil) { _, input, _, output, _ in
            ProcessTap.render(input: input, output: output, tapIndex: deviceInputStreams, channels: channels, gain: gain)
        }, "CreateIOProc for \(spec.appKey)")
        procID = proc
        try check(AudioDeviceStart(aggregate, proc), "Start tap for \(spec.appKey)")
    }

    func destroy() {
        if aggregateID != kAudioObjectUnknown {
            if let procID {
                _ = AudioDeviceStop(aggregateID, procID)
                _ = AudioDeviceDestroyIOProcID(aggregateID, procID)
            }
            _ = AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != kAudioObjectUnknown {
            _ = AudioHardwareDestroyProcessTap(tapID)
        }
        procID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
    }

    /// Real-time: no allocation, no locks, no logging.
    static func render(
        input: UnsafePointer<AudioBufferList>,
        output: UnsafeMutablePointer<AudioBufferList>,
        tapIndex: Int,
        channels: Int,
        gain: TapGain
    ) {
        let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let outputs = UnsafeMutableAudioBufferListPointer(output)
        gain.cycles.add(1, ordering: .relaxed)
        gain.inputBuffers.store(UInt32(inputs.count), ordering: .relaxed)
        let target = Float(bitPattern: gain.target.load(ordering: .relaxed))
        var current = gain.current
        let step = gain.maxStepPerFrame
        let movieOn = gain.movieOn.load(ordering: .relaxed)
        let movie = gain.movie.flatMap { $0.isNeeded(on: movieOn) ? $0 : nil }
        var inPeak: Float = 0
        var outPeak: Float = 0
        var framesDone = 0
        var spreadFrames = 0

        for index in 0..<outputs.count {
            guard let out = outputs[index].mData?.assumingMemoryBound(to: Float.self) else { continue }
            // A moved app's stereo may not fit the output's own layout (a mono headset, a stream per channel).
            let spreads = channels == 2 && outputs[index].mNumberChannels != 2
            let destination = index == 0 && spreads ? gain.scratch : out
            let outSamples = index == 0 && spreads
                ? min(Int(outputs[index].mDataByteSize) / MemoryLayout<Float>.size / max(Int(outputs[index].mNumberChannels), 1), TapGain.scratchFrames) * 2
                : Int(outputs[index].mDataByteSize) / MemoryLayout<Float>.size
            guard index == 0, tapIndex < inputs.count,
                  let source = inputs[tapIndex].mData?.assumingMemoryBound(to: Float.self) else {
                out.update(repeating: 0, count: Int(outputs[index].mDataByteSize) / MemoryLayout<Float>.size)
                continue
            }
            let samples = min(outSamples, Int(inputs[tapIndex].mDataByteSize) / MemoryLayout<Float>.size)
            let frames = samples / channels
            var sample = 0
            for _ in 0..<frames {
                // Slew towards the target once per frame (all channels share the gain).
                if current < target { current = min(current + step, target) } else if current > target { current = max(current - step, target) }
                for channel in 0..<channels {
                    let value = source[sample + channel]
                    destination[sample + channel] = value
                    inPeak = max(inPeak, abs(value))
                }
                movie?.process(destination + sample, channels: channels, on: movieOn)
                for _ in 0..<channels {
                    let value = destination[sample] * current
                    destination[sample] = value
                    outPeak = max(outPeak, abs(value))
                    sample += 1
                }
            }
            if sample < outSamples {
                (destination + sample).update(repeating: 0, count: outSamples - sample)
            }
            framesDone += frames
            if spreads { spreadFrames = outSamples / 2 }
        }
        if spreadFrames > 0 { spread(gain.scratch, frames: spreadFrames, over: outputs) }
        gain.current = current
        gain.level.store(current.bitPattern, ordering: .relaxed)
        if let movie { gain.movieLevel.store(movie.mix.bitPattern, ordering: .relaxed) }
        gain.frames.add(UInt64(framesDone), ordering: .relaxed)
        gain.inputPeak.store(inPeak.bitPattern, ordering: .relaxed)
        gain.outputPeak.store(outPeak.bitPattern, ordering: .relaxed)
    }

    /// Real-time: puts interleaved stereo on an output with another layout. One channel gets both halves mixed,
    /// more get left and right on the first two, also when each channel has a stream of its own.
    static func spread(_ stereo: UnsafePointer<Float>, frames: Int, over outputs: UnsafeMutableAudioBufferListPointer) {
        var total = 0
        for index in 0..<outputs.count { total += Int(outputs[index].mNumberChannels) }
        var first = 0
        for index in 0..<outputs.count {
            let channels = Int(outputs[index].mNumberChannels)
            defer { first += channels }
            guard channels > 0, let out = outputs[index].mData?.assumingMemoryBound(to: Float.self) else { continue }
            let count = min(frames, Int(outputs[index].mDataByteSize) / MemoryLayout<Float>.size / channels)
            for frame in 0..<count {
                let left = stereo[2 * frame]
                let right = stereo[2 * frame + 1]
                for channel in 0..<channels {
                    out[frame * channels + channel] = total == 1 ? (left + right) / 2 : first + channel == 0 ? left : first + channel == 1 ? right : 0
                }
            }
        }
    }
}
