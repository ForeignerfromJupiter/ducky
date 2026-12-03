import Foundation

/// Decides when to move the default output/input to the preferred device. Pure state machine:
/// feed it every snapshot change and it returns the switches to make. No Core Audio calls.
///
/// It only acts around connect/disconnect events, never on its own: when a device appears in a
/// direction, or that direction's current default disappears, a short *settle window* opens.
/// During the window, whenever the default isn't the preferred device it asks for a switch —
/// which also undoes macOS's own switch (e.g. to a Bluetooth mic) made just after a connect.
/// Outside the window, manual choices (menu, Control Center) are left alone.
///
/// With `micFollowsOutput` the input is chosen by `DevicePriority.micForOutput` instead of the
/// input list alone, and it is also re-chosen whenever the output changes (by Ducky, the menu or
/// Control Center): headset mic while the headset plays, the Mac's mic otherwise. A mic picked by
/// hand stays until the output changes.
public struct AutoSwitchEngine: Sendable {
    public static let defaultSettleWindow: TimeInterval = 3

    public let settleWindow: TimeInterval
    private var settleUntil: [DeviceDirection: Date] = [:]

    public init(settleWindow: TimeInterval = AutoSwitchEngine.defaultSettleWindow) {
        self.settleWindow = settleWindow
    }

    /// The user picked a device by hand: stop correcting that direction.
    public mutating func userDidSelect(_ direction: DeviceDirection) {
        settleUntil[direction] = nil
    }

    /// Returns the device UID to make default, per direction, for this change.
    public mutating func evaluate(old: AudioSnapshot, new: AudioSnapshot, settings: AppSettings, now: Date) -> [DeviceDirection: String] {
        // The first snapshot after launch isn't a connect event; don't move anything on launch.
        guard !old.devices.isEmpty else { return [:] }
        var switches: [DeviceDirection: String] = [:]
        for direction in DeviceDirection.allCases {
            let role = direction.role
            let oldUIDs = Set(old.devices.filter { $0.has(direction) }.map(\.uid))
            let newUIDs = Set(new.devices.filter { $0.has(direction) }.map(\.uid))
            let connected = !newUIDs.subtracting(oldUIDs).isEmpty
            let defaultGone = old.defaultUID(for: role).map { !newUIDs.contains($0) } ?? false
            if connected || defaultGone {
                settleUntil[direction] = now.addingTimeInterval(settleWindow)
            }
            guard settings.autoSwitch else { continue }
            if direction == .input, settings.micFollowsOutput {
                // Output is decided first (allCases order), so this sees where the sound is going.
                let output = switches[.output] ?? new.defaultOutputUID
                let outputChanged = output != old.defaultOutputUID
                let settling = settleUntil[direction].map { now <= $0 } ?? false
                guard outputChanged || settling,
                      let mic = DevicePriority.micForOutput(output, snapshot: new, settings: settings) else { continue }
                if new.defaultUID(for: role) != mic.uid {
                    switches[direction] = mic.uid
                }
                continue
            }
            guard let until = settleUntil[direction], now <= until else { continue }
            guard let preferred = DevicePriority.preferredDevice(for: direction, snapshot: new, settings: settings) else { continue }
            if new.defaultUID(for: role) != preferred.uid {
                switches[direction] = preferred.uid
            }
        }
        return switches
    }
}
