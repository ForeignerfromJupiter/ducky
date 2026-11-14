/// One process tap the engine should run: an app's audio on one output device, at one gain.
public struct TapSpec: Hashable, Sendable {
    /// "<appKey>|<deviceUID>" — one tap per app per device keeps the app's routing intact.
    public var key: String { Self.key(appKey: appKey, deviceUID: deviceUID) }
    public static func key(appKey: String, deviceUID: String) -> String { "\(appKey)|\(deviceUID)" }
    public let appKey: String
    public let deviceUID: String
    /// The app's process objects playing on that device (sorted; several for browser helpers).
    public let processObjectIDs: [UInt32]
    /// Linear gain applied to the app's audio (0…1).
    public let gain: Float

    public init(appKey: String, deviceUID: String, processObjectIDs: [UInt32], gain: Float) {
        self.appKey = appKey
        self.deviceUID = deviceUID
        self.processObjectIDs = processObjectIDs
        self.gain = gain
    }
}

/// Pure rules for per-app volume: which taps should exist for the current audio state.
/// Apps at 100% and not muted get no tap at all, so they're never touched.
public enum AppVolumePlan {
    /// UID prefix of the private aggregate devices the engine creates; never shown or tapped.
    public static let aggregateUIDPrefix = "com.ashik.audiorouter.tap."

    /// Slider position (0…1) → linear gain. Squared so the slider feels even to the ear
    /// (50% ≈ −12 dB, 25% ≈ −24 dB).
    public static func gain(volume: Float, muted: Bool) -> Float {
        guard !muted else { return 0 }
        let v = min(max(volume, 0), 1)
        return v * v
    }

    /// The devices an app plays on right now (from its processes; the default output if none reported).
    public static func outputDevices(appKey: String, snapshot: AudioSnapshot) -> Set<String> {
        var devices = Set<String>()
        for client in snapshot.clients where client.isPlaying && !client.isBackground && (client.appBundleID ?? client.appName) == appKey {
            if client.outputDeviceUIDs.isEmpty {
                if let defaultUID = snapshot.defaultOutputUID { devices.insert(defaultUID) }
            } else {
                devices.formUnion(client.outputDeviceUIDs)
            }
        }
        return devices.filter { !$0.hasPrefix(aggregateUIDPrefix) }
    }

    /// For an app in a call that plays on several devices, the devices carrying the call. Only
    /// call pages/apps can send audio to a device other than the system output (e.g. Meet set to
    /// the MacBook speakers), so the call is on the non-default devices and media (YouTube in the
    /// same browser) on the default. nil = can't split: treat every device as the call.
    public static func callDevices(appKey: String, snapshot: AudioSnapshot) -> Set<String>? {
        let devices = outputDevices(appKey: appKey, snapshot: snapshot)
        guard devices.count > 1, let defaultUID = snapshot.defaultOutputUID, devices.contains(defaultUID) else { return nil }
        return devices.subtracting([defaultUID])
    }

    /// Whether an app's audio on `deviceUID` is being lowered for a call right now: every app not
    /// in the call, and the non-call part of a call app that plays on several devices.
    public static func isLowered(appKey: String, deviceUID: String, settings: AppSettings, call: CallState, snapshot: AudioSnapshot) -> Bool {
        guard settings.lowerOthersDuringCalls, call.isActive, !settings.neverLowerApps.contains(appKey) else { return false }
        guard call.callApps[appKey] != nil else { return true }
        guard let callDevices = callDevices(appKey: appKey, snapshot: snapshot) else { return false }
        return !callDevices.contains(deviceUID)
    }

    /// The volume the user set for an app on a device (0…1 slider scale): a per-device value
    /// (used when the app plays on several devices) or the app's own volume.
    public static func ownVolume(appKey: String, deviceUID: String, settings: AppSettings) -> Float {
        settings.appDeviceVolumes[TapSpec.key(appKey: appKey, deviceUID: deviceUID)] ?? settings.appVolumes[appKey] ?? 1
    }

    /// What the app actually plays at on that device: own volume × duck level when lowered.
    public static func effectiveVolume(appKey: String, deviceUID: String, settings: AppSettings, call: CallState, snapshot: AudioSnapshot) -> Float {
        let own = ownVolume(appKey: appKey, deviceUID: deviceUID, settings: settings)
        return isLowered(appKey: appKey, deviceUID: deviceUID, settings: settings, call: call, snapshot: snapshot) ? own * settings.duckLevel : own
    }

    public static func specs(snapshot: AudioSnapshot, settings: AppSettings, call: CallState = .none) -> [TapSpec] {
        var processes: [String: (appKey: String, deviceUID: String, ids: Set<UInt32>)] = [:]
        for client in snapshot.clients where client.isPlaying && !client.isBackground {
            let appKey = client.appBundleID ?? client.appName
            let devices = client.outputDeviceUIDs.isEmpty ? [snapshot.defaultOutputUID].compactMap { $0 } : client.outputDeviceUIDs
            for deviceUID in Set(devices) where !deviceUID.hasPrefix(aggregateUIDPrefix) {
                let key = TapSpec.key(appKey: appKey, deviceUID: deviceUID)
                processes[key, default: (appKey, deviceUID, [])].ids.insert(client.objectID)
            }
        }
        return processes.values
            .compactMap { entry -> TapSpec? in
                let muted = settings.mutedApps.contains(entry.appKey)
                let volume = effectiveVolume(appKey: entry.appKey, deviceUID: entry.deviceUID, settings: settings, call: call, snapshot: snapshot)
                guard muted || volume < 0.995 else { return nil } // untouched at 100%
                return TapSpec(appKey: entry.appKey, deviceUID: entry.deviceUID, processObjectIDs: entry.ids.sorted(),
                               gain: gain(volume: volume, muted: muted))
            }
            .sorted { $0.key < $1.key }
    }
}
