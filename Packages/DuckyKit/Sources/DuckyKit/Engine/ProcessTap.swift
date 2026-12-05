import CoreAudio
import Foundation
import Synchronization

/// Gain shared between the engine (any thread) and the real-time IO block. The IO block never
/// locks or allocates: it reads the target atomically and slews towards it.
final class TapGain: @unchecked Sendable {
    let target = Atomic<UInt32>(Float(1).bitPattern)
    /// IO-thread only.
    var current: Float = 1
    /// Max gain change per frame, so volume changes fade instead of jumping (set from the sample rate).
    var maxStepPerFrame: Float = 1.0 / (48_000 * 0.35)
    // Stats for verification (written by the IO thread, read by the engine).
    let frames = Atomic<UInt64>(0)
    /// IO cycles run, and the input buffer count seen in the last one (tap missing if ≤ tap index).
    let cycles = Atomic<UInt64>(0)
    let inputBuffers = Atomic<UInt32>(0)
    let inputPeak = Atomic<UInt32>(0)
    let outputPeak = Atomic<UInt32>(0)

    init(initial: Float) {
        target.store(initial.bitPattern, ordering: .relaxed)
        current = initial
    }

    func set(_ gain: Float) {
        target.store(gain.bitPattern, ordering: .relaxed)
    }
}

/// One app's audio on one output device, played back at a chosen gain:
/// process tap (original muted while tapped) → private aggregate device on the same output → IO
/// block copies tap → output × gain. Destroying it (or Ducky quitting/crashing) un-mutes
/// the original, because the tap uses `.mutedWhenTapped`.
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

    init(spec: TapSpec) throws(CoreAudioError) {
        self.spec = spec
        self.gain = TapGain(initial: 1) // start at unity and fade down: no jump when the tap starts
        do {
            try start()
        } catch {
            destroy()
            throw error
        }
        gain.set(spec.gain)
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
        let description = CATapDescription(processes: spec.processObjectIDs, deviceUID: spec.deviceUID, stream: 0)
        description.uuid = UUID()
        description.name = "Ducky · \(spec.appKey)"
        description.isPrivate = true
        description.muteBehavior = .mutedWhenTapped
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
            // ~350 ms for a full-scale change.
            gain.maxStepPerFrame = Float(1.0 / (format.mSampleRate * 0.35))
        }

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
    private static func render(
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
        var inPeak: Float = 0
        var outPeak: Float = 0
        var framesDone = 0

        for index in 0..<outputs.count {
            guard let destination = outputs[index].mData?.assumingMemoryBound(to: Float.self) else { continue }
            let outSamples = Int(outputs[index].mDataByteSize) / MemoryLayout<Float>.size
            guard index == 0, tapIndex < inputs.count,
                  let source = inputs[tapIndex].mData?.assumingMemoryBound(to: Float.self) else {
                destination.update(repeating: 0, count: outSamples)
                continue
            }
            let samples = min(outSamples, Int(inputs[tapIndex].mDataByteSize) / MemoryLayout<Float>.size)
            let frames = samples / channels
            var sample = 0
            for _ in 0..<frames {
                // Slew towards the target once per frame (all channels share the gain).
                if current < target { current = min(current + step, target) } else if current > target { current = max(current - step, target) }
                for _ in 0..<channels {
                    let value = source[sample]
                    let out = value * current
                    destination[sample] = out
                    inPeak = max(inPeak, abs(value))
                    outPeak = max(outPeak, abs(out))
                    sample += 1
                }
            }
            if sample < outSamples {
                (destination + sample).update(repeating: 0, count: outSamples - sample)
            }
            framesDone += frames
        }
        gain.current = current
        gain.frames.add(UInt64(framesDone), ordering: .relaxed)
        gain.inputPeak.store(inPeak.bitPattern, ordering: .relaxed)
        gain.outputPeak.store(outPeak.bitPattern, ordering: .relaxed)
    }
}
