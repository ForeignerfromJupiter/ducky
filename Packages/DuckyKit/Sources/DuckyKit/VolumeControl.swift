/// Reads and sets hardware output volume and mute, addressed by device UID.
public struct VolumeControl: Sendable {
    public init() {}

    /// The current volume of the device, or nil if it isn't connected.
    public func volume(uid: String) -> OutputVolume? {
        guard let id = try? AudioSystem.deviceID(forUID: uid) else { return nil }
        return AudioSystem.outputVolume(of: id)
    }

    /// Sets the volume (0…1). Fails for devices without hardware volume (e.g. DisplayPort monitors).
    public func setLevel(_ level: Float, uid: String) throws(DeviceSwitcher.SwitchError) {
        let id = try resolve(uid)
        guard AudioSystem.outputVolume(of: id).canSetLevel else {
            throw .noVolumeControl(name: (try? AudioSystem.readDevice(id).name) ?? uid)
        }
        do {
            try AudioSystem.setOutputVolume(level, of: id)
        } catch {
            throw .coreAudio(error)
        }
    }

    public func setMuted(_ muted: Bool, uid: String) throws(DeviceSwitcher.SwitchError) {
        let id = try resolve(uid)
        guard AudioSystem.outputVolume(of: id).canMute else {
            throw .noVolumeControl(name: (try? AudioSystem.readDevice(id).name) ?? uid)
        }
        do {
            try AudioSystem.setOutputMuted(muted, of: id)
        } catch {
            throw .coreAudio(error)
        }
    }

    private func resolve(_ uid: String) throws(DeviceSwitcher.SwitchError) -> UInt32 {
        let found: UInt32?
        do {
            found = try AudioSystem.deviceID(forUID: uid)
        } catch {
            throw .coreAudio(error)
        }
        guard let found else { throw .deviceNotFound(uid: uid) }
        return found
    }
}
