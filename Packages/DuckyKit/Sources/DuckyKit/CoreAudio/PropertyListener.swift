import CoreAudio
import Dispatch

/// A registered Core Audio property listener. The listener is removed when this object is
/// cancelled or deinitialised, so keep a strong reference for as long as you want callbacks.
///
/// The handler runs on `queue`. Core Audio may still deliver one in-flight callback after
/// removal, so handlers should capture their owner weakly.
final class PropertyListener {
    private let object: AudioObject
    private let address: PropertyAddress
    private let queue: DispatchQueue
    // Stored as the block type so the exact same block object is passed to Add and Remove;
    // re-bridging a Swift closure would create a new block and removal would fail.
    private let block: AudioObjectPropertyListenerBlock
    private var isActive = false

    init(
        object: AudioObject,
        address: PropertyAddress,
        queue: DispatchQueue,
        handler: @escaping @Sendable () -> Void
    ) throws(CoreAudioError) {
        self.object = object
        self.address = address
        self.queue = queue
        self.block = { _, _ in handler() }
        var addr = address.raw
        try check(
            AudioObjectAddPropertyListenerBlock(object.id, &addr, queue, block),
            "AddPropertyListenerBlock \(address) on \(object.id)"
        )
        isActive = true
    }

    func cancel() {
        guard isActive else { return }
        isActive = false
        var addr = address.raw
        // Fails harmlessly with kAudioHardwareBadObjectError if the device is already gone.
        _ = AudioObjectRemovePropertyListenerBlock(object.id, &addr, queue, block)
    }

    deinit {
        cancel()
    }
}

/// Properties the device monitor watches, and what each one means for the snapshot.
enum WatchedProperties {
    /// On the system object.
    static let system: [(PropertyAddress, SnapshotChanges)] = [
        (PropertyAddress(kAudioHardwarePropertyDevices), SnapshotChanges(parts: .deviceList)),
        (PropertyAddress(kAudioHardwarePropertyDefaultOutputDevice), SnapshotChanges(parts: .defaults)),
        (PropertyAddress(kAudioHardwarePropertyDefaultInputDevice), SnapshotChanges(parts: .defaults)),
        (PropertyAddress(kAudioHardwarePropertyDefaultSystemOutputDevice), SnapshotChanges(parts: .defaults)),
        (PropertyAddress(kAudioHardwarePropertyProcessObjectList), SnapshotChanges(parts: .processList)),
    ]

    /// On each device: name and stream layout (Bluetooth devices often appear before their
    /// streams are configured, and headsets change input streams when switching profiles).
    static let deviceShape: [PropertyAddress] = [
        PropertyAddress(kAudioObjectPropertyName),
        PropertyAddress(kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeWildcard),
        PropertyAddress(kAudioDevicePropertyStreamConfiguration, scope: kAudioObjectPropertyScopeWildcard),
        PropertyAddress(kAudioDevicePropertyDeviceIsAlive),
    ]

    /// On each device: volume and mute on any output channel, so the slider follows volume keys.
    static let deviceVolume: [PropertyAddress] = [
        PropertyAddress(kAudioDevicePropertyVolumeScalar, scope: kAudioObjectPropertyScopeOutput, element: kAudioObjectPropertyElementWildcard),
        PropertyAddress(kAudioDevicePropertyMute, scope: kAudioObjectPropertyScopeOutput, element: kAudioObjectPropertyElementWildcard),
    ]

    /// On each audio process: whether it's playing/recording and on which devices.
    static let process: [PropertyAddress] = [
        PropertyAddress(kAudioProcessPropertyIsRunningOutput),
        PropertyAddress(kAudioProcessPropertyIsRunningInput),
        PropertyAddress(kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeWildcard),
    ]
}
