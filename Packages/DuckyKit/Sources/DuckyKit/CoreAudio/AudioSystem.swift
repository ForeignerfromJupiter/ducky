import CoreAudio

/// Safe, named Core Audio operations on the system object and on devices.
/// This is the API the rest of the package uses; it never exposes pointers.
public enum AudioSystem {
    static func selector(for role: DefaultDeviceRole) -> AudioObjectPropertySelector {
        switch role {
        case .output: kAudioHardwarePropertyDefaultOutputDevice
        case .input: kAudioHardwarePropertyDefaultInputDevice
        case .alertOutput: kAudioHardwarePropertyDefaultSystemOutputDevice
        }
    }

    /// All device object IDs currently known to the HAL.
    static func deviceIDs() throws(CoreAudioError) -> [AudioObjectID] {
        try AudioObject.system.getArray(PropertyAddress(kAudioHardwarePropertyDevices))
    }

    /// The current default device for `role`, or nil if there is none.
    static func defaultDeviceID(for role: DefaultDeviceRole) throws(CoreAudioError) -> AudioObjectID? {
        let id: AudioObjectID = try AudioObject.system.get(PropertyAddress(selector(for: role)))
        return id == kAudioObjectUnknown ? nil : id
    }

    static func setDefaultDevice(_ id: AudioObjectID, for role: DefaultDeviceRole) throws(CoreAudioError) {
        try AudioObject.system.set(PropertyAddress(selector(for: role)), to: id)
    }

    static func uid(of id: AudioObjectID) throws(CoreAudioError) -> String {
        try AudioObject(id: id).getString(PropertyAddress(kAudioDevicePropertyDeviceUID))
    }

    /// Finds the current object ID for a persistent device UID in one HAL call
    /// (kAudioHardwarePropertyTranslateUIDToDevice), however many devices are connected.
    static func deviceID(forUID uid: String) throws(CoreAudioError) -> AudioObjectID? {
        var addr = PropertyAddress(kAudioHardwarePropertyTranslateUIDToDevice).raw
        var qualifier = uid as CFString
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = withUnsafeMutablePointer(to: &qualifier) { qualifierPointer in
            AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject), &addr,
                UInt32(MemoryLayout<CFString>.size), qualifierPointer, &size, &id
            )
        }
        try check(status, "TranslateUIDToDevice \(uid)")
        return id == kAudioObjectUnknown ? nil : id
    }

    /// Reads every property we care about for one device.
    static func readDevice(_ id: AudioObjectID) throws(CoreAudioError) -> AudioDevice {
        let object = AudioObject(id: id)
        let uid = try object.getString(PropertyAddress(kAudioDevicePropertyDeviceUID))
        let name = (try? object.getString(PropertyAddress(kAudioObjectPropertyName))) ?? uid
        let modelUID = optionalString(object, kAudioDevicePropertyModelUID)
        let manufacturer = optionalString(object, kAudioObjectPropertyManufacturer)
        let transportRaw: UInt32 = (try? object.get(PropertyAddress(kAudioDevicePropertyTransportType))) ?? 0
        let inputs = (try? object.channelCount(scope: kAudioObjectPropertyScopeInput)) ?? 0
        let outputs = (try? object.channelCount(scope: kAudioObjectPropertyScopeOutput)) ?? 0

        func flag(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> Bool? {
            let address = PropertyAddress(selector, scope: scope)
            guard object.has(address) else { return nil }
            return (try? object.get(address, as: UInt32.self)).map { $0 != 0 }
        }

        return AudioDevice(
            uid: uid,
            objectID: id,
            name: name,
            modelUID: modelUID,
            manufacturer: manufacturer,
            transport: TransportType(rawValue: transportRaw),
            inputChannels: inputs,
            outputChannels: outputs,
            canBeDefaultInput: flag(kAudioDevicePropertyDeviceCanBeDefaultDevice, kAudioObjectPropertyScopeInput),
            canBeDefaultOutput: flag(kAudioDevicePropertyDeviceCanBeDefaultDevice, kAudioObjectPropertyScopeOutput),
            canBeDefaultAlertOutput: flag(kAudioDevicePropertyDeviceCanBeDefaultSystemDevice, kAudioObjectPropertyScopeOutput)
        )
    }

    private static func optionalString(_ object: AudioObject, _ selector: AudioObjectPropertySelector) -> String? {
        let address = PropertyAddress(selector)
        guard object.has(address), let value = try? object.getString(address), !value.isEmpty else { return nil }
        return value
    }

    // MARK: Snapshot reading, incremental

    /// Every device. Devices that vanish mid-read are skipped. Any thread.
    public static func readDevices() -> [AudioDevice] {
        ((try? deviceIDs()) ?? []).compactMap(readVisibleDevice)
    }

    /// Reads a device, leaving out Ducky's own private per-app-volume aggregates
    /// (private aggregates are visible to the process that created them).
    static func readVisibleDevice(_ id: AudioObjectID) -> AudioDevice? {
        guard let device = try? readDevice(id), !device.uid.hasPrefix(AppVolumePlan.aggregateUIDPrefix) else { return nil }
        return device
    }

    /// The three defaults as UIDs, resolved against `devices` (falls back to a HAL read).
    static func readDefaults(devices: [AudioDevice]) -> (output: String?, input: String?, alert: String?) {
        let uidByID = Dictionary(devices.map { ($0.objectID, $0.uid) }, uniquingKeysWith: { first, _ in first })
        func defaultUID(_ role: DefaultDeviceRole) -> String? {
            guard let id = try? defaultDeviceID(for: role) else { return nil }
            return uidByID[id] ?? (try? uid(of: id))
        }
        return (defaultUID(.output), defaultUID(.input), defaultUID(.alertOutput))
    }

    static func readOutputVolume(uid: String?, devices: [AudioDevice]) -> OutputVolume? {
        guard let uid, let id = devices.first(where: { $0.uid == uid })?.objectID ?? (try? deviceID(forUID: uid)) else { return nil }
        return outputVolume(of: id)
    }

    /// Reads everything. Any thread.
    public static func snapshot() -> AudioSnapshot {
        refresh(AudioSnapshot(), changes: .full)
    }

    /// Returns `base` with only what `changes` says changed re-read, so the cost tracks the size
    /// of the change, not the number of devices or audio apps. Any thread.
    public static func refresh(_ base: AudioSnapshot, changes: SnapshotChanges) -> AudioSnapshot {
        var snapshot = base
        var devicesChanged = false

        // Devices: full list, list diff, or individual devices.
        if changes.full {
            snapshot.devices = readDevices()
            devicesChanged = true
        } else if changes.parts.contains(.deviceList) || !changes.devices.isEmpty {
            let ids = changes.parts.contains(.deviceList) ? ((try? deviceIDs()) ?? []) : base.devices.map(\.objectID)
            let existing = Dictionary(base.devices.map { ($0.objectID, $0) }, uniquingKeysWith: { first, _ in first })
            snapshot.devices = ids.compactMap { id in
                if let device = existing[id], !changes.devices.contains(id) { return device }
                return readVisibleDevice(id)
            }
            devicesChanged = snapshot.devices != base.devices
        }

        if changes.full || devicesChanged || changes.parts.contains(.defaults) {
            let defaults = readDefaults(devices: snapshot.devices)
            snapshot.defaultOutputUID = defaults.output
            snapshot.defaultInputUID = defaults.input
            snapshot.defaultAlertOutputUID = defaults.alert
        }
        if changes.full || devicesChanged || changes.parts.contains(.defaults) || changes.parts.contains(.volume) {
            snapshot.defaultOutputVolume = readOutputVolume(uid: snapshot.defaultOutputUID, devices: snapshot.devices)
        }

        // Apps: full scan when devices changed (their device UIDs may resolve differently),
        // otherwise only new/changed process objects.
        let uidByID = Dictionary(snapshot.devices.map { ($0.objectID, $0.uid) }, uniquingKeysWith: { first, _ in first })
        if changes.full || devicesChanged {
            let ids = processObjectIDs()
            snapshot.processObjectIDs = ids
            snapshot.clients = activeClients(processIDs: ids, uidByID: uidByID)
        } else if changes.parts.contains(.processList) || !changes.processes.isEmpty {
            let ids = changes.parts.contains(.processList) ? processObjectIDs() : base.processObjectIDs
            let known = Set(base.processObjectIDs)
            let reread = Set(ids.filter { !known.contains($0) }).union(changes.processes)
            let alive = Set(ids)
            var clients = base.clients.filter { alive.contains($0.objectID) && !reread.contains($0.objectID) }
            clients += activeClients(processIDs: ids.filter(reread.contains), uidByID: uidByID)
            snapshot.processObjectIDs = ids
            snapshot.clients = clients.sorted { $0.objectID < $1.objectID }
        }
        return snapshot
    }

    /// Times reading each part (used by `ducky bench`), and checks that incremental
    /// reads give the same result as a full read.
    public static func benchmark(iterations: Int) -> (timings: [(part: String, perRun: Duration)], incrementalMatchesFull: Bool) {
        let base = snapshot()
        func measure(_ body: () -> Void) -> Duration {
            body()
            let start = ContinuousClock.now
            for _ in 0..<iterations { body() }
            return (ContinuousClock.now - start) / iterations
        }
        let oneDevice = SnapshotChanges(devices: Set(base.devices.prefix(1).map(\.objectID)))
        let oneProcess = SnapshotChanges(processes: Set(base.clients.prefix(1).map(\.objectID)))
        let timings: [(String, Duration)] = [
            ("full read", measure { _ = refresh(base, changes: .full) }),
            ("device list changed", measure { _ = refresh(base, changes: SnapshotChanges(parts: .deviceList)) }),
            ("one device changed", measure { _ = refresh(base, changes: oneDevice) }),
            ("default changed", measure { _ = refresh(base, changes: SnapshotChanges(parts: .defaults)) }),
            ("volume changed", measure { _ = refresh(base, changes: SnapshotChanges(parts: .volume)) }),
            ("app list changed", measure { _ = refresh(base, changes: SnapshotChanges(parts: .processList)) }),
            ("one app changed", measure { _ = refresh(base, changes: oneProcess) }),
            ("UID → device lookup", measure { _ = try? deviceID(forUID: base.defaultOutputUID ?? "") }),
        ]
        let everything = SnapshotChanges(parts: [.deviceList, .defaults, .volume, .processList],
                                         devices: Set(base.devices.map(\.objectID)), processes: Set(base.processObjectIDs))
        let matches = refresh(base, changes: everything) == snapshot()
        return (timings, matches)
    }
}

/// What a batch of Core Audio notifications says changed. Merged while coalescing.
public struct SnapshotChanges: Equatable, Sendable {
    public struct Parts: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        /// Devices were added or removed.
        public static let deviceList = Parts(rawValue: 1 << 0)
        /// A default output/input/alert changed.
        public static let defaults = Parts(rawValue: 1 << 1)
        /// A device's volume or mute changed.
        public static let volume = Parts(rawValue: 1 << 2)
        /// Audio processes registered or went away.
        public static let processList = Parts(rawValue: 1 << 3)
    }

    /// Re-read everything (startup, explicit refresh).
    public var full: Bool
    public var parts: Parts
    /// Devices whose name/streams/aliveness changed.
    public var devices: Set<UInt32>
    /// Processes that started/stopped playing or recording, or changed devices.
    public var processes: Set<UInt32>

    public init(full: Bool = false, parts: Parts = [], devices: Set<UInt32> = [], processes: Set<UInt32> = []) {
        self.full = full
        self.parts = parts
        self.devices = devices
        self.processes = processes
    }

    public static let full = SnapshotChanges(full: true)

    public var isEmpty: Bool { !full && parts.isEmpty && devices.isEmpty && processes.isEmpty }

    public mutating func merge(_ other: SnapshotChanges) {
        full = full || other.full
        parts.formUnion(other.parts)
        devices.formUnion(other.devices)
        processes.formUnion(other.processes)
    }
}
