import CoreAudio
import Foundation

/// Checks whether macOS can actually play through an output device.
///
/// A device can be listed, chosen as the default, and even report apps "playing" on it while its
/// audio engine refuses to start (seen with a DisplayPort monitor after sleep: every start returns
/// `kAudioHardwareNotRunningError` and coreaudiod logs "Initialize failed"). The device's own
/// running flags don't show it, so the only reliable test is to start a silent IO proc and stop it
/// at once. Probes run one at a time on a private queue, never on the main thread.
public enum OutputProbe {
    private static let queue = DispatchQueue(label: "com.ashik.audiorouter.output-probe", qos: .utility)

    /// true: the device starts; false: macOS refuses to run it; nil: unknown device or another error.
    public static func canPlay(uid: String) async -> Bool? {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: probe(uid: uid)) }
        }
    }

    private static func probe(uid: String) -> Bool? {
        guard let deviceID = try? AudioSystem.deviceID(forUID: uid) else { return nil }
        var proc: AudioDeviceIOProcID?
        let created = AudioDeviceCreateIOProcIDWithBlock(&proc, deviceID, nil) { _, _, _, output, _ in
            // Silence, in case a cycle runs before the stop.
            for buffer in UnsafeMutableAudioBufferListPointer(output) {
                if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
            }
        }
        guard created == noErr, let proc else { return nil }
        let status = AudioDeviceStart(deviceID, proc)
        // Stop even after a failed start: otherwise the HAL can keep counting Ducky as playing
        // on the device (seen as "Ducky playing on BenQ" with nothing running).
        _ = AudioDeviceStop(deviceID, proc)
        _ = AudioDeviceDestroyIOProcID(deviceID, proc)
        switch status {
        case noErr:
            return true
        case kAudioHardwareNotRunningError:
            return false
        default:
            return nil
        }
    }
}
