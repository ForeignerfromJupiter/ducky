/// One process tap the engine should run: an app's audio on one output device, at one gain.
public struct TapSpec: Hashable, Sendable {
    /// "<appKey>|<deviceUID>": one tap per app and device, so an app playing on several keeps doing so.
    public var key: String { Self.key(appKey: appKey, deviceUID: deviceUID) }
    public static func key(appKey: String, deviceUID: String) -> String { "\(appKey)|\(deviceUID)" }
    public let appKey: String
    /// Where the sound comes out.
    public let deviceUID: String
    /// The app's process objects playing on that device (sorted; several for browser helpers).
    public let processObjectIDs: [UInt32]
    /// Linear gain applied to the app's audio (0…1).
    public let gain: Float
    /// Clearer voices, loud and quiet scenes closer together (`MovieMode`).
    public let movieMode: Bool
    /// The app itself plays on another device: Ducky silences it there and plays it on `deviceUID`.
    public let isMoved: Bool

    public init(appKey: String, deviceUID: String, processObjectIDs: [UInt32], gain: Float, movieMode: Bool = false, isMoved: Bool = false) {
        self.appKey = appKey
        self.deviceUID = deviceUID
        self.processObjectIDs = processObjectIDs
        self.gain = gain
        self.movieMode = movieMode
        self.isMoved = isMoved
    }
}

/// Pure rules for per-app volume: which taps should exist for the current audio state.
/// Apps at 100%, not muted, not in Movie mode and without an output of their own get no tap at all, so they're never touched.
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
        for client in snapshot.clients where client.isPlaying && !client.isBackground && client.appKey == appKey {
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

    /// What the app actually plays at on that device: its own volume, or while lowered for a call the level
    /// the user picked during this call (`callLevels`, by `TapSpec.key`), else own volume × duck level.
    public static func effectiveVolume(appKey: String, deviceUID: String, settings: AppSettings, call: CallState,
                                       callLevels: [String: Float] = [:], snapshot: AudioSnapshot) -> Float {
        let own = ownVolume(appKey: appKey, deviceUID: deviceUID, settings: settings)
        guard isLowered(appKey: appKey, deviceUID: deviceUID, settings: settings, call: call, snapshot: snapshot) else { return own }
        return callLevels[TapSpec.key(appKey: appKey, deviceUID: deviceUID)] ?? own * settings.duckLevel
    }

    /// The gain a new tap starts at, before it fades to `target`:
    /// - replacing a running tap (the app's processes changed): carry on from that tap's level;
    /// - an app already playing untouched (just turned down, or a call started): from full, a smooth fade;
    /// - an app that just started playing: at its own volume, so it never starts loud;
    /// - an app moving to or from an output of its own (`isMoving`): from silence, while it fades out on the other.
    public static func startGain(target: Float, replacing level: Float?, wasPlaying: Bool, isMoving: Bool = false) -> Float {
        level ?? (isMoving ? 0 : wasPlaying ? 1 : target)
    }

    /// `TapSpec.key` of every app and device with sound playing right now, tapped or not.
    public static func playingKeys(snapshot: AudioSnapshot) -> Set<String> {
        Set(playing(snapshot).keys)
    }

    private static func playing(_ snapshot: AudioSnapshot) -> [String: (appKey: String, deviceUID: String, ids: Set<UInt32>)] {
        var processes: [String: (appKey: String, deviceUID: String, ids: Set<UInt32>)] = [:]
        for client in snapshot.clients where client.isPlaying && !client.isBackground {
            let appKey = client.appKey
            let devices = client.outputDeviceUIDs.isEmpty ? [snapshot.defaultOutputUID].compactMap { $0 } : client.outputDeviceUIDs
            for deviceUID in Set(devices) where !deviceUID.hasPrefix(aggregateUIDPrefix) {
                let key = TapSpec.key(appKey: appKey, deviceUID: deviceUID)
                processes[key, default: (appKey, deviceUID, [])].ids.insert(client.objectID)
            }
        }
        return processes
    }

    /// The taps to run. `snapshot`: as macOS reports it; apps with an output of their own are moved here.
    public static func specs(snapshot: AudioSnapshot, settings: AppSettings, call: CallState = .none, callLevels: [String: Float] = [:]) -> [TapSpec] {
        let routes = AppRoutes.active(settings: settings, snapshot: snapshot)
        let heard = AppRoutes.heard(snapshot, settings: settings)
        let moved = Set(snapshot.clients.compactMap { client -> String? in
            guard client.isPlaying, let uid = routes[client.appKey],
                  AppRoutes.needsMoving(client, to: uid, defaultOutputUID: snapshot.defaultOutputUID) else { return nil }
            return client.appKey
        })
        return playing(heard).values
            .compactMap { entry -> TapSpec? in
                let muted = settings.mutedApps.contains(entry.appKey)
                let volume = effectiveVolume(appKey: entry.appKey, deviceUID: entry.deviceUID, settings: settings, call: call,
                                             callLevels: callLevels, snapshot: heard)
                // An app in a call is left alone: Movie mode is for watching, not talking.
                let movieMode = settings.movieModeApps.contains(entry.appKey) && call.callApps[entry.appKey] == nil
                let isMoved = moved.contains(entry.appKey)
                guard muted || volume < 0.995 || movieMode || isMoved else { return nil } // untouched at 100%
                return TapSpec(appKey: entry.appKey, deviceUID: entry.deviceUID, processObjectIDs: entry.ids.sorted(),
                               gain: gain(volume: volume, muted: muted), movieMode: movieMode, isMoved: isMoved)
            }
            .sorted { $0.key < $1.key }
    }
}
