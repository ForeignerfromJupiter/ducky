import CoreAudio

/// Hardware output volume and mute. Devices expose volume either on the main element (0) or
/// only per channel (1, 2…); we use the main element when it's settable, otherwise the
/// device's preferred stereo channels. Devices with neither (e.g. DisplayPort monitors) have
/// no hardware volume: `outputVolume(of:)` returns a value with `canSetLevel == false`.
extension AudioSystem {
    private static let main = kAudioObjectPropertyElementMain
    private static let output = kAudioObjectPropertyScopeOutput

    /// The elements that carry the output volume of a device.
    private static func volumeElements(_ object: AudioObject) -> [AudioObjectPropertyElement] {
        func settableVolume(_ element: AudioObjectPropertyElement) -> Bool {
            let address = PropertyAddress(kAudioDevicePropertyVolumeScalar, scope: output, element: element)
            return object.has(address) && ((try? object.isSettable(address)) ?? false)
        }
        if settableVolume(main) { return [main] }
        let preferred: [UInt32] = (try? object.getArray(
            PropertyAddress(kAudioDevicePropertyPreferredChannelsForStereo, scope: output)
        )) ?? [1, 2]
        return preferred.filter(settableVolume)
    }

    private static func muteElements(_ object: AudioObject) -> [AudioObjectPropertyElement] {
        func settableMute(_ element: AudioObjectPropertyElement) -> Bool {
            let address = PropertyAddress(kAudioDevicePropertyMute, scope: output, element: element)
            return object.has(address) && ((try? object.isSettable(address)) ?? false)
        }
        if settableMute(main) { return [main] }
        let preferred: [UInt32] = (try? object.getArray(
            PropertyAddress(kAudioDevicePropertyPreferredChannelsForStereo, scope: output)
        )) ?? [1, 2]
        return preferred.filter(settableMute)
    }

    static func outputVolume(of id: AudioObjectID) -> OutputVolume {
        let object = AudioObject(id: id)
        let volumeElements = volumeElements(object)
        let levels: [Float32] = volumeElements.compactMap {
            try? object.get(PropertyAddress(kAudioDevicePropertyVolumeScalar, scope: output, element: $0))
        }
        let muteElements = muteElements(object)
        let mutes: [UInt32] = muteElements.compactMap {
            try? object.get(PropertyAddress(kAudioDevicePropertyMute, scope: output, element: $0))
        }
        return OutputVolume(
            level: levels.isEmpty ? nil : levels.max(),
            isMuted: !mutes.isEmpty && mutes.allSatisfy { $0 != 0 },
            canMute: !muteElements.isEmpty
        )
    }

    static func setOutputVolume(_ level: Float, of id: AudioObjectID) throws(CoreAudioError) {
        let object = AudioObject(id: id)
        let elements = volumeElements(object)
        guard !elements.isEmpty else {
            throw CoreAudioError(status: kAudioHardwareUnknownPropertyError, operation: "Set volume on \(id) (no volume control)")
        }
        let clamped = Float32(min(max(level, 0), 1))
        for element in elements {
            try object.set(PropertyAddress(kAudioDevicePropertyVolumeScalar, scope: output, element: element), to: clamped)
        }
    }

    static func setOutputMuted(_ muted: Bool, of id: AudioObjectID) throws(CoreAudioError) {
        let object = AudioObject(id: id)
        let elements = muteElements(object)
        guard !elements.isEmpty else {
            throw CoreAudioError(status: kAudioHardwareUnknownPropertyError, operation: "Set mute on \(id) (no mute control)")
        }
        for element in elements {
            try object.set(PropertyAddress(kAudioDevicePropertyMute, scope: output, element: element), to: UInt32(muted ? 1 : 0))
        }
    }
}
