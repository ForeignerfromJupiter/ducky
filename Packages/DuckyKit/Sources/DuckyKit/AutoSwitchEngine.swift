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
/// hand stays until the output changes. A call starting or ending (or the lid closing) can also move
/// it, but only from the mic Ducky itself would have chosen before (`micAfterChange`).
public struct AutoSwitchEngine: Sendable {
    public static let defaultSettleWindow: TimeInterval = 3

    public let settleWindow: TimeInterval
    private var settleUntil: [DeviceDirection: Date] = [:]
    /// A mic chosen together with an output (a scene): kept until the sound leaves that output.
    private var heldMic: (output: String, input: String)?
    /// The mic the rules last settled on. A headset mic that isn't this one was picked by hand.
    private var ruleMic: String?

    public init(settleWindow: TimeInterval = AutoSwitchEngine.defaultSettleWindow) {
        self.settleWindow = settleWindow
    }

    /// The user picked a device by hand: stop correcting that direction.
    public mutating func userDidSelect(_ direction: DeviceDirection) {
        settleUntil[direction] = nil
        if direction == .input { (heldMic, ruleMic) = (nil, nil) }
    }

    /// Use this mic when the sound arrives at `output`, instead of the one the rules would pick.
    public mutating func holdMic(_ input: String, with output: String) {
        heldMic = (output, input)
    }

    /// Forgets any mic chosen by hand or by a scene and goes back to the rules for this output.
    /// Returns the mic to switch to, or nil if it's already in use or the rules don't choose mics.
    public mutating func returnMicToRules(for output: String?, snapshot: AudioSnapshot, settings: AppSettings, mic context: MicContext) -> String? {
        heldMic = nil
        guard settings.autoSwitch, settings.micFollowsOutput, !settings.lockDevices,
              let mic = DevicePriority.micForOutput(output, snapshot: snapshot, settings: settings, context: context) else { return nil }
        ruleMic = mic.uid
        return mic.uid == snapshot.defaultInputUID ? nil : mic.uid
    }

    /// Returns the device UID to make default, per direction, for this change.
    public mutating func evaluate(old: AudioSnapshot, new: AudioSnapshot, settings: AppSettings, mic context: MicContext = MicContext(), now: Date) -> [DeviceDirection: String] {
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
                if let held = heldMic, outputChanged, held.output != output { heldMic = nil }
                if let held = heldMic, held.output == output, newUIDs.contains(held.input) {
                    if outputChanged || settling, new.defaultUID(for: role) != held.input { switches[direction] = held.input }
                    continue
                }
                guard outputChanged || settling,
                      let mic = DevicePriority.micForOutput(output, snapshot: new, settings: settings, context: context) else { continue }
                ruleMic = mic.uid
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

    /// The mic to switch to when only the context changed (a call started or ended, the lid closed or
    /// opened) and the output didn't. nil if nothing should change, including when the current mic
    /// isn't the one the rules had picked: then the user (or a scene) chose it.
    public mutating func micAfterChange(from old: MicContext, to new: MicContext, snapshot: AudioSnapshot, settings: AppSettings) -> String? {
        guard settings.autoSwitch, settings.micFollowsOutput, !settings.lockDevices else { return nil }
        let before = DevicePriority.micForOutput(snapshot.defaultOutputUID, snapshot: snapshot, settings: settings, context: old)
        let after = DevicePriority.micForOutput(snapshot.defaultOutputUID, snapshot: snapshot, settings: settings, context: new)
        guard let after, let before, after.uid != before.uid, snapshot.defaultInputUID == before.uid,
              heldMic?.input != before.uid, !before.isBluetooth || ruleMic == before.uid else { return nil }
        ruleMic = after.uid
        return after.uid
    }
}
