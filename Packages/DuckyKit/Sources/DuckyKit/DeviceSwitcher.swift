/// Sets the system default output, input and alert output, addressed by device UID.
public struct DeviceSwitcher: Sendable {
    public enum SwitchError: Error, CustomStringConvertible, Equatable {
        case deviceNotFound(uid: String)
        case cannotBeDefault(name: String, role: DefaultDeviceRole)
        case noVolumeControl(name: String)
        case coreAudio(CoreAudioError)

        public var description: String {
            switch self {
            case .noVolumeControl(let name): "\(name) has no volume control macOS can change."
            case .deviceNotFound(let uid): "Device \(uid) is not connected."
            case .cannotBeDefault(let name, let role): "\(name) can't be used as the \(role.displayName)."
            case .coreAudio(let error): error.description
            }
        }
    }

    public init() {}

    /// Makes the device with `uid` the default for `role`. The UID is resolved to a fresh
    /// object ID at call time, so a stale snapshot can't switch to the wrong device.
    public func setDefault(_ role: DefaultDeviceRole, uid: String) throws(SwitchError) {
        let id: UInt32
        let device: AudioDevice
        do {
            guard let found = try AudioSystem.deviceID(forUID: uid) else { throw SwitchError.deviceNotFound(uid: uid) }
            id = found
            device = try AudioSystem.readDevice(found)
        } catch let error as SwitchError {
            throw error
        } catch let error as CoreAudioError {
            throw .coreAudio(error)
        } catch {
            throw .deviceNotFound(uid: uid)
        }
        guard device.canBeDefault(for: role) else {
            throw .cannotBeDefault(name: device.name, role: role)
        }
        if (try? AudioSystem.defaultDeviceID(for: role)) == id { return }
        do {
            try AudioSystem.setDefaultDevice(id, for: role)
        } catch {
            throw .coreAudio(error)
        }
    }

    /// Sets the output and, when `alsoAlerts` is true and the device supports it, the alert output.
    public func setOutput(uid: String, alsoAlerts: Bool) throws(SwitchError) {
        try setDefault(.output, uid: uid)
        guard alsoAlerts else { return }
        // Some outputs (e.g. certain AirPlay targets) can't carry alerts; that's not a failure.
        do {
            try setDefault(.alertOutput, uid: uid)
        } catch .cannotBeDefault {
            return
        }
    }
}

extension DefaultDeviceRole {
    public var displayName: String {
        switch self {
        case .output: "output"
        case .input: "input"
        case .alertOutput: "alert sound output"
        }
    }
}
