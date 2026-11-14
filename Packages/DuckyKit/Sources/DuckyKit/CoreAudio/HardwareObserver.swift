import CoreAudio
import Dispatch

/// Owns every Core Audio property listener the app needs: device list, defaults and process list
/// on the system object, plus per-device and per-process listeners. Calls `onChange` (on
/// `queue`) with *what* changed, so the monitor can re-read only that; it reads no state itself.
///
/// Not thread-safe: create, start, update and stop it from one actor (DeviceMonitor uses MainActor).
final class HardwareObserver {
    private let queue: DispatchQueue
    private let onChange: @Sendable (SnapshotChanges) -> Void
    private var systemListeners: [PropertyListener] = []
    private var deviceListeners: [AudioObjectID: [PropertyListener]] = [:]
    private var processListeners: [AudioObjectID: [PropertyListener]] = [:]

    init(queue: DispatchQueue, onChange: @escaping @Sendable (SnapshotChanges) -> Void) {
        self.queue = queue
        self.onChange = onChange
    }

    func start() throws(CoreAudioError) {
        guard systemListeners.isEmpty else { return }
        let onChange = onChange
        for (address, change) in WatchedProperties.system {
            systemListeners.append(
                try PropertyListener(object: .system, address: address, queue: queue) { onChange(change) }
            )
        }
    }

    /// Adds listeners for new devices and drops listeners for devices that are gone.
    func watchDevices(_ ids: Set<UInt32>) {
        for (id, listeners) in deviceListeners where !ids.contains(id) {
            listeners.forEach { $0.cancel() }
            deviceListeners[id] = nil
        }
        for id in ids where deviceListeners[id] == nil {
            let object = AudioObject(id: id)
            let onChange = onChange
            let shapeChange = SnapshotChanges(devices: [id])
            let volumeChange = SnapshotChanges(parts: .volume)
            let shape = WatchedProperties.deviceShape.compactMap { address -> PropertyListener? in
                guard object.has(address) else { return nil }
                return try? PropertyListener(object: object, address: address, queue: queue) { onChange(shapeChange) }
            }
            // HasProperty can't answer for wildcard elements; just try to listen.
            let volume = WatchedProperties.deviceVolume.compactMap { address in
                try? PropertyListener(object: object, address: address, queue: queue) { onChange(volumeChange) }
            }
            deviceListeners[id] = shape + volume
        }
    }

    /// Same as `watchDevices`, for audio process objects (play/record start and stop).
    func watchProcesses(_ ids: Set<UInt32>) {
        for (id, listeners) in processListeners where !ids.contains(id) {
            listeners.forEach { $0.cancel() }
            processListeners[id] = nil
        }
        for id in ids where processListeners[id] == nil {
            let object = AudioObject(id: id)
            let onChange = onChange
            let change = SnapshotChanges(processes: [id])
            processListeners[id] = WatchedProperties.process.compactMap { address in
                try? PropertyListener(object: object, address: address, queue: queue) { onChange(change) }
            }
        }
    }

    func stop() {
        systemListeners.forEach { $0.cancel() }
        systemListeners = []
        deviceListeners.values.joined().forEach { $0.cancel() }
        deviceListeners = [:]
        processListeners.values.joined().forEach { $0.cancel() }
        processListeners = [:]
    }

    deinit {
        stop()
    }
}
