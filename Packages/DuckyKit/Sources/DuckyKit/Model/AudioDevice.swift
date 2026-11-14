import CoreAudio

/// Which system default a device is (or can be) used for.
public enum DefaultDeviceRole: String, CaseIterable, Sendable, Codable {
    /// System output (kAudioHardwarePropertyDefaultOutputDevice).
    case output
    /// System input (kAudioHardwarePropertyDefaultInputDevice).
    case input
    /// Alert and sound-effect output (kAudioHardwarePropertyDefaultSystemOutputDevice).
    case alertOutput
}

/// A device direction, used to build the Output and Input lists.
public enum DeviceDirection: String, CaseIterable, Sendable, Codable {
    case output
    case input

    /// The system default this direction controls.
    public var role: DefaultDeviceRole {
        switch self {
        case .output: .output
        case .input: .input
        }
    }
}

/// A snapshot of one Core Audio device. Identity is `uid`, which is stable across
/// reconnects; `objectID` is only valid for the lifetime of this snapshot.
public struct AudioDevice: Identifiable, Hashable, Sendable {
    public var id: String { uid }

    /// kAudioDevicePropertyDeviceUID — the persistent key for this device.
    public let uid: String
    /// Transient Core Audio object ID. Never persist this.
    public let objectID: UInt32
    public let name: String
    /// kAudioDevicePropertyModelUID — kept so later phases can re-match a device whose UID changed.
    public let modelUID: String?
    public let manufacturer: String?
    public let transport: TransportType
    public let inputChannels: Int
    public let outputChannels: Int
    public let canBeDefaultInput: Bool
    public let canBeDefaultOutput: Bool
    public let canBeDefaultAlertOutput: Bool

    public init(
        uid: String,
        objectID: UInt32 = 0,
        name: String,
        modelUID: String? = nil,
        manufacturer: String? = nil,
        transport: TransportType,
        inputChannels: Int = 0,
        outputChannels: Int = 0,
        canBeDefaultInput: Bool? = nil,
        canBeDefaultOutput: Bool? = nil,
        canBeDefaultAlertOutput: Bool? = nil
    ) {
        self.uid = uid
        self.objectID = objectID
        self.name = name
        self.modelUID = modelUID
        self.manufacturer = manufacturer
        self.transport = transport
        self.inputChannels = inputChannels
        self.outputChannels = outputChannels
        self.canBeDefaultInput = canBeDefaultInput ?? (inputChannels > 0)
        self.canBeDefaultOutput = canBeDefaultOutput ?? (outputChannels > 0)
        self.canBeDefaultAlertOutput = canBeDefaultAlertOutput ?? (outputChannels > 0)
    }

    public var hasInput: Bool { inputChannels > 0 }
    public var hasOutput: Bool { outputChannels > 0 }

    public func has(_ direction: DeviceDirection) -> Bool {
        switch direction {
        case .output: hasOutput
        case .input: hasInput
        }
    }

    /// Whether this device can be made the default for `role` (has streams in that direction
    /// and Core Audio allows it).
    public func canBeDefault(for role: DefaultDeviceRole) -> Bool {
        switch role {
        case .output: hasOutput && canBeDefaultOutput
        case .input: hasInput && canBeDefaultInput
        case .alertOutput: hasOutput && canBeDefaultAlertOutput
        }
    }
}

/// Hardware output volume of a device. `level` is nil when the device has no volume control
/// (e.g. a monitor over DisplayPort).
public struct OutputVolume: Equatable, Sendable {
    /// 0…1, or nil if the device has no hardware volume.
    public var level: Float?
    public var isMuted: Bool
    public var canMute: Bool

    public init(level: Float?, isMuted: Bool = false, canMute: Bool = false) {
        self.level = level
        self.isMuted = isMuted
        self.canMute = canMute
    }

    public var canSetLevel: Bool { level != nil }
    public var percent: Int? { level.map { Int(($0 * 100).rounded()) } }
}

/// The full device state at one moment: every device, the three system defaults, and the
/// default output's volume.
public struct AudioSnapshot: Equatable, Sendable {
    public var devices: [AudioDevice]
    public var defaultOutputUID: String?
    public var defaultInputUID: String?
    public var defaultAlertOutputUID: String?
    public var defaultOutputVolume: OutputVolume?
    /// Processes currently playing or recording.
    public var clients: [AudioClient]
    /// Every registered audio process object (transient IDs; used to install listeners).
    public var processObjectIDs: [UInt32]

    public init(
        devices: [AudioDevice] = [],
        defaultOutputUID: String? = nil,
        defaultInputUID: String? = nil,
        defaultAlertOutputUID: String? = nil,
        defaultOutputVolume: OutputVolume? = nil,
        clients: [AudioClient] = [],
        processObjectIDs: [UInt32] = []
    ) {
        self.devices = devices
        self.defaultOutputUID = defaultOutputUID
        self.defaultInputUID = defaultInputUID
        self.defaultAlertOutputUID = defaultAlertOutputUID
        self.defaultOutputVolume = defaultOutputVolume
        self.clients = clients
        self.processObjectIDs = processObjectIDs
    }

    public func defaultUID(for role: DefaultDeviceRole) -> String? {
        switch role {
        case .output: defaultOutputUID
        case .input: defaultInputUID
        case .alertOutput: defaultAlertOutputUID
        }
    }

    public func device(uid: String) -> AudioDevice? {
        devices.first { $0.uid == uid }
    }
}
