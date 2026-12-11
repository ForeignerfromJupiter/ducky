/// What we remember about a device, keyed by its UID in `AppSettings.devices`.
/// Records are kept after a device disconnects so its settings survive reconnects.
public struct DeviceRecord: Codable, Equatable, Sendable {
    /// The name Core Audio last reported (used to show disconnected devices).
    public var lastKnownName: String
    /// kAudioDevicePropertyModelUID, kept for re-matching a device whose UID changed (phase 2+).
    public var modelUID: String?
    public var transport: TransportType?
    public var hasInput: Bool
    public var hasOutput: Bool
    /// The user's explicit choice. nil means "follow the default rule" (see DeviceCatalog).
    public var hidden: Bool?
    /// A user-chosen display name. nil means "use the system name".
    public var customName: String?
    /// A user-chosen icon. nil means "pick from the transport type".
    public var icon: DeviceIcon?

    public init(
        lastKnownName: String,
        modelUID: String? = nil,
        transport: TransportType? = nil,
        hasInput: Bool = false,
        hasOutput: Bool = false,
        hidden: Bool? = nil,
        customName: String? = nil,
        icon: DeviceIcon? = nil
    ) {
        self.lastKnownName = lastKnownName
        self.modelUID = modelUID
        self.transport = transport
        self.hasInput = hasInput
        self.hasOutput = hasOutput
        self.hidden = hidden
        self.customName = customName
        self.icon = icon
    }

    public init(device: AudioDevice) {
        self.init(
            lastKnownName: device.name,
            modelUID: device.modelUID,
            transport: device.transport,
            hasInput: device.hasInput,
            hasOutput: device.hasOutput
        )
    }

    /// Updates the observed fields from a live device; leaves user choices alone.
    mutating func observe(_ device: AudioDevice) {
        lastKnownName = device.name
        modelUID = device.modelUID ?? modelUID
        transport = device.transport
        // A Bluetooth headset can briefly report no streams while connecting; never forget a direction.
        hasInput = hasInput || device.hasInput
        hasOutput = hasOutput || device.hasOutput
    }

    private enum CodingKeys: String, CodingKey {
        case lastKnownName, modelUID, transport, hasInput, hasOutput, hidden, customName, icon
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lastKnownName = try c.decodeIfPresent(String.self, forKey: .lastKnownName) ?? ""
        modelUID = try c.decodeIfPresent(String.self, forKey: .modelUID)
        transport = try c.decodeIfPresent(TransportType.self, forKey: .transport)
        hasInput = try c.decodeIfPresent(Bool.self, forKey: .hasInput) ?? false
        hasOutput = try c.decodeIfPresent(Bool.self, forKey: .hasOutput) ?? false
        hidden = try c.decodeIfPresent(Bool.self, forKey: .hidden)
        customName = try c.decodeIfPresent(String.self, forKey: .customName)
        // Unknown icon names (from a newer version) fall back to automatic instead of failing.
        icon = (try? c.decodeIfPresent(String.self, forKey: .icon)).flatMap { $0 }.flatMap(DeviceIcon.init(rawValue:))
    }
}

/// Everything Ducky persists. Decoding tolerates missing keys so older and newer
/// files load without losing data.
public struct AppSettings: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    /// Keyed by kAudioDevicePropertyDeviceUID — never by AudioObjectID.
    public var devices: [String: DeviceRecord]
    /// When choosing an output from the menu, also move alert sounds to it.
    public var alertSoundsFollowOutput: Bool
    /// When a device connects, or the current one disconnects, switch to the first available
    /// device in the priority list.
    public var autoSwitch: Bool
    /// With auto-switch on, the mic follows the output: a headset's own mic while sound plays on
    /// that headset, otherwise the highest mic in the input list that isn't a Bluetooth headset's.
    public var micFollowsOutput: Bool
    /// Output device UIDs, most preferred first. Includes disconnected and hidden devices.
    public var outputPriority: [String]
    /// Input device UIDs, most preferred first. Includes disconnected and hidden devices.
    public var inputPriority: [String]
    /// Read browser tab strips (Accessibility) to show which tab is playing or using the mic.
    public var showBrowserTabs: Bool
    /// Per-app volume (0…1) by app bundle ID. Missing means 100% (the app isn't touched).
    public var appVolumes: [String: Float]
    /// Per-device volume for an app that plays on several devices at once (e.g. Brave: YouTube on
    /// a monitor, Meet on the MacBook speakers), keyed "<bundle ID>|<device UID>".
    public var appDeviceVolumes: [String: Float]
    /// Apps muted from the popover, by bundle ID (their volume is kept for unmuting).
    public var mutedApps: Set<String>
    /// Lower other apps while any app is using the mic (a call, a meeting, a recording).
    public var lowerOthersDuringCalls: Bool
    /// What other apps are lowered to during a call, as a fraction of their own volume.
    public var duckLevel: Float
    /// How long after the mic stops before volumes come back (seconds).
    public var callEndGraceSeconds: Double
    /// Apps the user said don't start a call, by bundle ID.
    public var callTriggerExclusions: Set<String>
    /// Apps the user said do start a call, by bundle ID: overrides `DictationApps`, which
    /// otherwise don't count (see `triggersCall`).
    public var callTriggerInclusions: Set<String>
    /// Apps never lowered during calls, by bundle ID.
    public var neverLowerApps: Set<String>
    /// Every app seen playing or using the mic: bundle ID → name (for Settings › Volume).
    public var knownApps: [String: String]
    /// Check GitHub once a day for a newer Ducky release.
    public var checkForUpdates: Bool
    /// When a check finds a newer release: download it, verify its signature, and install it
    /// (relaunching Ducky) when no call is on and the popover is closed.
    public var installUpdatesAutomatically: Bool
    /// What happens when a call plays through speakers (monitor, Bluetooth/aux speaker…).
    public var callSwitchMode: CallSwitchMode
    /// "Stay on these devices": keep the locked devices whenever they're connected; pauses
    /// auto-switch and call switching.
    public var lockDevices: Bool
    public var lockedOutputUID: String?
    public var lockedInputUID: String?

    public init(
        devices: [String: DeviceRecord] = [:],
        alertSoundsFollowOutput: Bool = true,
        autoSwitch: Bool = true,
        micFollowsOutput: Bool = true,
        outputPriority: [String] = [],
        inputPriority: [String] = [],
        showBrowserTabs: Bool = true,
        appVolumes: [String: Float] = [:],
        appDeviceVolumes: [String: Float] = [:],
        mutedApps: Set<String> = [],
        lowerOthersDuringCalls: Bool = true,
        duckLevel: Float = 0.3,
        callEndGraceSeconds: Double = 5,
        callTriggerExclusions: Set<String> = [],
        callTriggerInclusions: Set<String> = [],
        neverLowerApps: Set<String> = [],
        knownApps: [String: String] = [:],
        checkForUpdates: Bool = true,
        installUpdatesAutomatically: Bool = true,
        callSwitchMode: CallSwitchMode = .suggest,
        lockDevices: Bool = false,
        lockedOutputUID: String? = nil,
        lockedInputUID: String? = nil
    ) {
        self.version = Self.currentVersion
        self.devices = devices
        self.alertSoundsFollowOutput = alertSoundsFollowOutput
        self.autoSwitch = autoSwitch
        self.micFollowsOutput = micFollowsOutput
        self.outputPriority = outputPriority
        self.inputPriority = inputPriority
        self.showBrowserTabs = showBrowserTabs
        self.appVolumes = appVolumes
        self.appDeviceVolumes = appDeviceVolumes
        self.mutedApps = mutedApps
        self.lowerOthersDuringCalls = lowerOthersDuringCalls
        self.duckLevel = duckLevel
        self.callEndGraceSeconds = callEndGraceSeconds
        self.callTriggerExclusions = callTriggerExclusions
        self.callTriggerInclusions = callTriggerInclusions
        self.neverLowerApps = neverLowerApps
        self.knownApps = knownApps
        self.checkForUpdates = checkForUpdates
        self.installUpdatesAutomatically = installUpdatesAutomatically
        self.callSwitchMode = callSwitchMode
        self.lockDevices = lockDevices
        self.lockedOutputUID = lockedOutputUID
        self.lockedInputUID = lockedInputUID
    }

    /// Whether this app's mic use counts as a call: the user's choice if they made one, otherwise
    /// yes for every app except known dictation tools.
    public func triggersCall(appKey: String, name: String?) -> Bool {
        if callTriggerExclusions.contains(appKey) { return false }
        if callTriggerInclusions.contains(appKey) { return true }
        return !DictationApps.contains(appKey: appKey, name: name)
    }

    public func priority(for direction: DeviceDirection) -> [String] {
        switch direction {
        case .output: outputPriority
        case .input: inputPriority
        }
    }

    public mutating func setPriority(_ list: [String], for direction: DeviceDirection) {
        switch direction {
        case .output: outputPriority = list
        case .input: inputPriority = list
        }
    }

    // Every stored property must have a key here: a property left out compiles fine but is never
    // saved. AppSettingsCodingTests catches that.
    private enum CodingKeys: String, CodingKey {
        case version, devices, alertSoundsFollowOutput, autoSwitch, outputPriority, inputPriority, showBrowserTabs, appVolumes, appDeviceVolumes, mutedApps
        case lowerOthersDuringCalls, duckLevel, callEndGraceSeconds, callTriggerExclusions, neverLowerApps, knownApps
        case checkForUpdates, installUpdatesAutomatically, callSwitchMode, lockDevices, lockedOutputUID, lockedInputUID
        case micFollowsOutput, callTriggerInclusions
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? Self.currentVersion
        devices = try c.decodeIfPresent([String: DeviceRecord].self, forKey: .devices) ?? [:]
        alertSoundsFollowOutput = try c.decodeIfPresent(Bool.self, forKey: .alertSoundsFollowOutput) ?? true
        autoSwitch = try c.decodeIfPresent(Bool.self, forKey: .autoSwitch) ?? true
        micFollowsOutput = try c.decodeIfPresent(Bool.self, forKey: .micFollowsOutput) ?? true
        outputPriority = try c.decodeIfPresent([String].self, forKey: .outputPriority) ?? []
        inputPriority = try c.decodeIfPresent([String].self, forKey: .inputPriority) ?? []
        showBrowserTabs = try c.decodeIfPresent(Bool.self, forKey: .showBrowserTabs) ?? true
        appVolumes = try c.decodeIfPresent([String: Float].self, forKey: .appVolumes) ?? [:]
        appDeviceVolumes = try c.decodeIfPresent([String: Float].self, forKey: .appDeviceVolumes) ?? [:]
        mutedApps = try c.decodeIfPresent(Set<String>.self, forKey: .mutedApps) ?? []
        lowerOthersDuringCalls = try c.decodeIfPresent(Bool.self, forKey: .lowerOthersDuringCalls) ?? true
        duckLevel = try c.decodeIfPresent(Float.self, forKey: .duckLevel) ?? 0.3
        callEndGraceSeconds = try c.decodeIfPresent(Double.self, forKey: .callEndGraceSeconds) ?? 5
        callTriggerExclusions = try c.decodeIfPresent(Set<String>.self, forKey: .callTriggerExclusions) ?? []
        callTriggerInclusions = try c.decodeIfPresent(Set<String>.self, forKey: .callTriggerInclusions) ?? []
        neverLowerApps = try c.decodeIfPresent(Set<String>.self, forKey: .neverLowerApps) ?? []
        knownApps = try c.decodeIfPresent([String: String].self, forKey: .knownApps) ?? [:]
        checkForUpdates = try c.decodeIfPresent(Bool.self, forKey: .checkForUpdates) ?? true
        installUpdatesAutomatically = try c.decodeIfPresent(Bool.self, forKey: .installUpdatesAutomatically) ?? true
        callSwitchMode = (try? c.decodeIfPresent(CallSwitchMode.self, forKey: .callSwitchMode)).flatMap { $0 } ?? .suggest
        lockDevices = try c.decodeIfPresent(Bool.self, forKey: .lockDevices) ?? false
        lockedOutputUID = try c.decodeIfPresent(String.self, forKey: .lockedOutputUID)
        lockedInputUID = try c.decodeIfPresent(String.self, forKey: .lockedInputUID)
    }
}
