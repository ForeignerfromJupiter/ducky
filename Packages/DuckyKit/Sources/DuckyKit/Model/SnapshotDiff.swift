/// Human-readable differences between two snapshots (used by `ducky watch`
/// and for logging).
public struct SnapshotDiff: Equatable, Sendable {
    public enum Change: Equatable, Sendable {
        case added(AudioDevice)
        case removed(AudioDevice)
        case changed(old: AudioDevice, new: AudioDevice)
        case defaultChanged(role: DefaultDeviceRole, oldUID: String?, newUID: String?)
        case volumeChanged(old: OutputVolume?, new: OutputVolume?)
        case appStarted(name: String, direction: DeviceDirection, deviceUIDs: [String])
        case appStopped(name: String, direction: DeviceDirection)
    }

    public let changes: [Change]

    public init(old: AudioSnapshot, new: AudioSnapshot) {
        var changes: [Change] = []
        let oldByUID = Dictionary(old.devices.map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
        let newByUID = Dictionary(new.devices.map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })

        for device in new.devices {
            if let previous = oldByUID[device.uid] {
                if previous.comparableIgnoringObjectID != device.comparableIgnoringObjectID {
                    changes.append(.changed(old: previous, new: device))
                }
            } else {
                changes.append(.added(device))
            }
        }
        for device in old.devices where newByUID[device.uid] == nil {
            changes.append(.removed(device))
        }
        for role in DefaultDeviceRole.allCases where old.defaultUID(for: role) != new.defaultUID(for: role) {
            changes.append(.defaultChanged(role: role, oldUID: old.defaultUID(for: role), newUID: new.defaultUID(for: role)))
        }
        // Volume of the default output; skip when the output itself changed (that line says enough).
        if old.defaultOutputUID == new.defaultOutputUID, old.defaultOutputVolume != new.defaultOutputVolume {
            changes.append(.volumeChanged(old: old.defaultOutputVolume, new: new.defaultOutputVolume))
        }
        // Apps starting/stopping playback or recording (merged per app, e.g. browser helpers).
        for direction in DeviceDirection.allCases {
            func activity(_ snapshot: AudioSnapshot) -> [String: (name: String, devices: [String])] {
                var result: [String: (name: String, devices: [String])] = [:]
                for client in snapshot.clients where direction == .output ? client.isPlaying : client.isRecording {
                    let key = client.appBundleID ?? client.appName
                    let devices = direction == .output ? client.outputDeviceUIDs : client.inputDeviceUIDs
                    result[key, default: (client.appName, [])].devices += devices
                }
                return result
            }
            let before = activity(old), after = activity(new)
            for key in after.keys.sorted() where before[key] == nil {
                changes.append(.appStarted(name: after[key]!.name, direction: direction, deviceUIDs: after[key]!.devices))
            }
            for key in before.keys.sorted() where after[key] == nil {
                changes.append(.appStopped(name: before[key]!.name, direction: direction))
            }
        }
        self.changes = changes
    }

    public var isEmpty: Bool { changes.isEmpty }

    /// One line per change, resolving UIDs to names via the snapshots.
    public func lines(old: AudioSnapshot, new: AudioSnapshot) -> [String] {
        func name(_ uid: String?) -> String {
            guard let uid else { return "none" }
            return new.device(uid: uid)?.name ?? old.device(uid: uid)?.name ?? uid
        }
        return changes.map { change -> String in
            switch change {
            case .added(let device):
                return "+ connected    \(device.name) [\(device.transport.label), in \(device.inputChannels), out \(device.outputChannels)]"
            case .removed(let device):
                return "- disconnected \(device.name)"
            case .changed(let old, let new):
                return "~ changed      \(new.name): " + Self.describeChange(old, new)
            case .defaultChanged(let role, let oldUID, let newUID):
                return "* default \(role.rawValue): \(name(oldUID)) → \(name(newUID))"
            case .appStarted(let app, let direction, let uids):
                let on = uids.isEmpty ? "" : " on " + Set(uids).sorted().map { name($0) }.joined(separator: ", ")
                return direction == .output ? "▶ playing      \(app)\(on)" : "● recording    \(app)\(on)"
            case .appStopped(let app, let direction):
                return direction == .output ? "■ stopped      \(app)" : "○ mic off      \(app)"
            case .volumeChanged(let oldVolume, let newVolume):
                return "♪ volume       \(name(new.defaultOutputUID)): \(Self.describe(oldVolume)) → \(Self.describe(newVolume))"
            }
        }
    }

    public static func describe(_ volume: OutputVolume?) -> String {
        guard let volume else { return "n/a" }
        let level = volume.percent.map { "\($0)%" } ?? "no volume control"
        return volume.isMuted ? "\(level) (muted)" : level
    }

    private static func describeChange(_ old: AudioDevice, _ new: AudioDevice) -> String {
        var parts: [String] = []
        if old.name != new.name { parts.append("name '\(old.name)' → '\(new.name)'") }
        if old.inputChannels != new.inputChannels { parts.append("in \(old.inputChannels) → \(new.inputChannels)") }
        if old.outputChannels != new.outputChannels { parts.append("out \(old.outputChannels) → \(new.outputChannels)") }
        if old.transport != new.transport { parts.append("transport \(old.transport.label) → \(new.transport.label)") }
        return parts.isEmpty ? "properties updated" : parts.joined(separator: ", ")
    }
}

extension AudioDevice {
    /// The device with objectID zeroed, so a reconnect that only changes the object ID
    /// isn't reported as a change.
    var comparableIgnoringObjectID: AudioDevice {
        AudioDevice(
            uid: uid, objectID: 0, name: name, modelUID: modelUID, manufacturer: manufacturer,
            transport: transport, inputChannels: inputChannels, outputChannels: outputChannels,
            canBeDefaultInput: canBeDefaultInput, canBeDefaultOutput: canBeDefaultOutput,
            canBeDefaultAlertOutput: canBeDefaultAlertOutput
        )
    }
}
