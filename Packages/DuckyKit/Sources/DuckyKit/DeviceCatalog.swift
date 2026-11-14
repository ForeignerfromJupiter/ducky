import Foundation

/// A device as the UI shows it: display name, whether it's the active default, whether it's hidden.
public struct DeviceEntry: Identifiable, Equatable, Sendable {
    public var id: String { uid }
    public let uid: String
    public let displayName: String
    /// The name Core Audio reports (or last reported, for disconnected devices).
    public let systemName: String
    public let transport: TransportType?
    public let hasInput: Bool
    public let hasOutput: Bool
    public let isActive: Bool
    public let isHidden: Bool
    /// Whether the user explicitly chose hidden/visible (vs. the default rule).
    public let hiddenIsOverridden: Bool
    public let isHiddenByDefault: Bool
    public let isConnected: Bool
    public let customName: String?
    /// The icon to show: the user's choice, or one picked from the transport type.
    public let icon: DeviceIcon
    public let iconIsCustom: Bool
}

/// Pure rules for which devices appear where, what they're called, and in what order.
/// No Core Audio calls — fully unit-tested.
public enum DeviceCatalog {
    // MARK: Hidden rule

    /// Devices hidden unless the user says otherwise: virtual devices (e.g. Microsoft Teams Audio,
    /// loopback drivers) and Continuity iPhone microphones.
    public static func isHiddenByDefault(name: String, transport: TransportType?, hasInput: Bool, hasOutput: Bool) -> Bool {
        guard let transport else { return false }
        if transport == .virtual || transport.isContinuityCapture { return true }
        // Some iPhone mics have reported a generic transport; catch them by name as a fallback.
        if hasInput && !hasOutput && name.localizedCaseInsensitiveContains("iPhone") { return true }
        return false
    }

    public static func isHiddenByDefault(_ device: AudioDevice) -> Bool {
        isHiddenByDefault(name: device.name, transport: device.transport, hasInput: device.hasInput, hasOutput: device.hasOutput)
    }

    /// The user's explicit choice wins; otherwise the default rule applies.
    public static func isHidden(_ device: AudioDevice, settings: AppSettings) -> Bool {
        settings.devices[device.uid]?.hidden ?? isHiddenByDefault(device)
    }

    // MARK: Names

    public static func displayName(uid: String, systemName: String, settings: AppSettings) -> String {
        if let custom = settings.devices[uid]?.customName?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            return custom
        }
        return systemName
    }

    // MARK: Lists

    /// Devices for the menu's Output or Input list: usable for that direction and not hidden.
    /// The active device is always included (flagged `isHidden` if it is), so the menu never
    /// looks like nothing is selected.
    public static func menuEntries(for direction: DeviceDirection, snapshot: AudioSnapshot, settings: AppSettings) -> [DeviceEntry] {
        let role = direction.role
        let activeUID = snapshot.defaultUID(for: role)
        let entries = snapshot.devices
            .filter { $0.canBeDefault(for: role) }
            .filter { !isHidden($0, settings: settings) || $0.uid == activeUID }
            .map { entry(for: $0, activeUID: activeUID, settings: settings, direction: direction) }
        return sorted(entries)
    }

    /// Every device for the Settings › Devices tab: connected ones first, then remembered ones.
    public static func settingsEntries(snapshot: AudioSnapshot, settings: AppSettings) -> [DeviceEntry] {
        let connected = snapshot.devices
            .filter { $0.hasInput || $0.hasOutput }
            .map { entry(for: $0, activeUID: nil, settings: settings, direction: $0.hasOutput ? .output : .input) }
        let connectedUIDs = Set(connected.map(\.uid))
        let remembered = settings.devices
            .filter { !connectedUIDs.contains($0.key) }
            .map { uid, record in entry(uid: uid, record: record, settings: settings, direction: record.hasOutput ? .output : .input) }
        return sorted(connected) + sorted(remembered)
    }

    /// An entry for a connected device.
    static func entry(for device: AudioDevice, activeUID: String?, settings: AppSettings, direction: DeviceDirection) -> DeviceEntry {
        let record = settings.devices[device.uid]
        let byDefault = isHiddenByDefault(device)
        return DeviceEntry(
            uid: device.uid,
            displayName: displayName(uid: device.uid, systemName: device.name, settings: settings),
            systemName: device.name,
            transport: device.transport,
            hasInput: device.hasInput,
            hasOutput: device.hasOutput,
            isActive: device.uid == activeUID,
            isHidden: record?.hidden ?? byDefault,
            hiddenIsOverridden: record?.hidden != nil,
            isHiddenByDefault: byDefault,
            isConnected: true,
            customName: record?.customName,
            icon: record?.icon ?? DeviceIcon.automatic(uid: device.uid, transport: device.transport, direction: direction, name: device.name),
            iconIsCustom: record?.icon != nil
        )
    }

    /// An entry for a remembered device that isn't connected.
    static func entry(uid: String, record: DeviceRecord, settings: AppSettings, direction: DeviceDirection) -> DeviceEntry {
        let byDefault = isHiddenByDefault(name: record.lastKnownName, transport: record.transport, hasInput: record.hasInput, hasOutput: record.hasOutput)
        return DeviceEntry(
            uid: uid,
            displayName: displayName(uid: uid, systemName: record.lastKnownName, settings: settings),
            systemName: record.lastKnownName,
            transport: record.transport,
            hasInput: record.hasInput,
            hasOutput: record.hasOutput,
            isActive: false,
            isHidden: record.hidden ?? byDefault,
            hiddenIsOverridden: record.hidden != nil,
            isHiddenByDefault: byDefault,
            isConnected: false,
            customName: record.customName,
            icon: record.icon ?? DeviceIcon.automatic(uid: uid, transport: record.transport, direction: direction, name: record.lastKnownName),
            iconIsCustom: record.icon != nil
        )
    }

    // MARK: Sorting

    /// Built-in first, then wired (USB, DisplayPort, HDMI…), Bluetooth, AirPlay, other, and
    /// virtual/Continuity last; alphabetical (Finder-style) within a group; UID breaks ties.
    public static func sorted(_ entries: [DeviceEntry]) -> [DeviceEntry] {
        entries.sorted { a, b in
            let ra = rank(a.transport), rb = rank(b.transport)
            if ra != rb { return ra < rb }
            let byName = a.displayName.localizedStandardCompare(b.displayName)
            if byName != .orderedSame { return byName == .orderedAscending }
            return a.uid < b.uid
        }
    }

    static func rank(_ transport: TransportType?) -> Int {
        switch transport {
        case .builtIn: 0
        case .usb, .displayPort, .hdmi, .thunderbolt, .pci, .fireWire, .avb: 1
        case .bluetooth, .bluetoothLE: 2
        case .airPlay: 3
        case .virtual, .continuityCaptureWired, .continuityCaptureWireless: 5
        case .aggregate, .unknown, nil: 4
        }
    }
}
