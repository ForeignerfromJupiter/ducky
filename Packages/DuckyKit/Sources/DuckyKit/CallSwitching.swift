import Foundation

/// What to do with devices when a call starts.
public enum CallSwitchMode: String, Codable, CaseIterable, Sendable {
    case off
    /// Offer the switch (notification + popover); the user decides.
    case suggest
    /// Switch right away; switch back after the call.
    case automatic
}

/// The devices to move to for a call. nil = leave that direction alone.
public struct CallSwitchTarget: Equatable, Sendable {
    public var outputUID: String?
    public var inputUID: String?

    public init(outputUID: String? = nil, inputUID: String? = nil) {
        self.outputUID = outputUID
        self.inputUID = inputUID
    }

    public var isEmpty: Bool { outputUID == nil && inputUID == nil }

    public func uid(for direction: DeviceDirection) -> String? {
        direction == .output ? outputUID : inputUID
    }
}

/// What kind of output a device is, for deciding whether a call is "on speakers".
public enum OutputKind: Equatable, Sendable {
    /// Headphones or earbuds (incl. the headphone jack unless marked as speakers): private, never touched.
    case headphones
    /// The Mac's own speakers: the call suggestion's destination.
    case builtInSpeakers
    /// A monitor, Bluetooth/aux/USB speaker, TV…: a call here is heard by the room.
    case speakers
    /// Virtual/aggregate/unknown: ignored.
    case other

    /// Decided by the device's icon (the user's choice, else the automatic one), so changing the
    /// icon in Settings › Devices changes how Ducky treats it.
    public static func of(_ device: AudioDevice, settings: AppSettings) -> OutputKind {
        switch device.transport {
        case .virtual, .aggregate, .unknown: return .other
        default: break
        }
        if device.transport == .builtIn && !device.uid.localizedCaseInsensitiveContains("Headphone") {
            return .builtInSpeakers
        }
        let icon = settings.devices[device.uid]?.icon
            ?? DeviceIcon.automatic(uid: device.uid, transport: device.transport, direction: .output, name: device.name)
        switch icon {
        case .headphones, .earbuds: return .headphones
        case .speakers, .speaker, .display, .tv, .laptop: return .speakers
        case .microphone, .phone: return .other
        }
    }
}

public enum CallSwitchPlan {
    /// The Mac's own speakers, if it has them.
    public static func builtInSpeakers(in snapshot: AudioSnapshot, settings: AppSettings) -> AudioDevice? {
        snapshot.devices.first { $0.canBeDefault(for: .output) && OutputKind.of($0, settings: settings) == .builtInSpeakers }
    }

    /// The switch worth offering for a call: from speakers (monitor, Bluetooth/aux speaker…) to the
    /// Mac's own speakers. Nothing when the call is on headphones or already on the Mac's speakers;
    /// input is never touched.
    public static func target(snapshot: AudioSnapshot, settings: AppSettings) -> CallSwitchTarget {
        guard let outputUID = snapshot.defaultOutputUID, let output = snapshot.device(uid: outputUID),
              OutputKind.of(output, settings: settings) == .speakers,
              let destination = builtInSpeakers(in: snapshot, settings: settings) else { return CallSwitchTarget() }
        return CallSwitchTarget(outputUID: destination.uid)
    }
}

/// Pure state machine for switching devices around a call. Feed it call start/end and the user's
/// answers; it returns what to do. Remembers the devices it replaced and restores them after the
/// call — unless the user changed that device themselves during the call.
public struct CallSwitchCoordinator: Sendable {
    public enum Action: Equatable, Sendable {
        case suggest(CallSwitchTarget)
        case switchTo(CallSwitchTarget)
        case restore(CallSwitchTarget)
        case clearSuggestion
    }

    private var pending: CallSwitchTarget?
    private var applied: CallSwitchTarget?
    /// The output the user said "Not now" on, so it isn't offered again during this call.
    private var dismissedOn: String?
    private var saved = CallSwitchTarget()

    public init() {}

    public var suggestion: CallSwitchTarget? { pending }
    public var switchedForCall: CallSwitchTarget? { applied }

    public mutating func callStarted(snapshot: AudioSnapshot, settings: AppSettings) -> [Action] {
        pending = nil
        applied = nil
        dismissedOn = nil
        guard !settings.lockDevices, settings.callSwitchMode != .off else { return [] }
        let target = CallSwitchPlan.target(snapshot: snapshot, settings: settings)
        guard !target.isEmpty else { return [] }
        switch settings.callSwitchMode {
        case .off:
            return []
        case .suggest:
            pending = target
            return [.suggest(target)]
        case .automatic:
            return [apply(target, snapshot: snapshot)]
        }
    }

    /// The user tapped "Switch". Re-checks against the current state.
    public mutating func accept(snapshot: AudioSnapshot, settings: AppSettings) -> Action? {
        guard pending != nil else { return nil }
        pending = nil
        let target = CallSwitchPlan.target(snapshot: snapshot, settings: settings)
        return target.isEmpty ? .clearSuggestion : apply(target, snapshot: snapshot)
    }

    public mutating func dismiss(snapshot: AudioSnapshot) -> Action? {
        guard pending != nil else { return nil }
        pending = nil
        dismissedOn = snapshot.defaultOutputUID
        return .clearSuggestion
    }

    /// The output changed during the call (headphones connected, a speaker took over…). Offer the
    /// switch again if the call is now on speakers, withdraw the offer if it no longer applies.
    /// Never fights a device change after Ducky already switched for this call.
    public mutating func outputChanged(snapshot: AudioSnapshot, settings: AppSettings) -> [Action] {
        guard applied == nil, !settings.lockDevices, settings.callSwitchMode != .off else { return [] }
        let target = CallSwitchPlan.target(snapshot: snapshot, settings: settings)
        if target.isEmpty {
            guard pending != nil else { return [] }
            pending = nil
            return [.clearSuggestion]
        }
        guard target != pending, snapshot.defaultOutputUID != dismissedOn else { return [] }
        switch settings.callSwitchMode {
        case .off: return []
        case .suggest:
            pending = target
            return [.suggest(target)]
        case .automatic:
            return [apply(target, snapshot: snapshot)]
        }
    }

    public mutating func callEnded(snapshot: AudioSnapshot) -> [Action] {
        var actions: [Action] = []
        if pending != nil {
            pending = nil
            actions.append(.clearSuggestion)
        }
        if let restore = restoreTarget(snapshot: snapshot) { actions.append(.restore(restore)) }
        applied = nil
        dismissedOn = nil
        saved = CallSwitchTarget()
        return actions
    }

    /// The output "Move back" would return to.
    public func previousOutput(snapshot: AudioSnapshot) -> String? { restoreTarget(snapshot: snapshot)?.outputUID }

    /// "Move back", during the call: undoes Ducky's switch and doesn't offer it again on that output.
    public mutating func moveBack(snapshot: AudioSnapshot) -> Action? {
        guard let restore = restoreTarget(snapshot: snapshot) else { return nil }
        dismissedOn = restore.outputUID
        applied = nil
        saved = CallSwitchTarget()
        return .restore(restore)
    }

    /// The devices to go back to: only what's still as Ducky set it, and only to a device that's still there.
    private func restoreTarget(snapshot: AudioSnapshot) -> CallSwitchTarget? {
        guard let applied else { return nil }
        var restore = CallSwitchTarget()
        for direction in DeviceDirection.allCases {
            guard let ours = applied.uid(for: direction), snapshot.defaultUID(for: direction.role) == ours,
                  let previous = saved.uid(for: direction), snapshot.device(uid: previous) != nil else { continue }
            if direction == .output { restore.outputUID = previous } else { restore.inputUID = previous }
        }
        return restore.isEmpty ? nil : restore
    }

    private mutating func apply(_ target: CallSwitchTarget, snapshot: AudioSnapshot) -> Action {
        saved = CallSwitchTarget(
            outputUID: target.outputUID == nil ? nil : snapshot.defaultOutputUID,
            inputUID: target.inputUID == nil ? nil : snapshot.defaultInputUID
        )
        applied = target
        return .switchTo(target)
    }
}

/// "Stay on these devices": while locked, the chosen devices are put back whenever they're
/// connected and something else (macOS, another app, a connect) became the default.
public enum DeviceLock {
    public static func corrections(snapshot: AudioSnapshot, settings: AppSettings) -> CallSwitchTarget {
        guard settings.lockDevices else { return CallSwitchTarget() }
        func want(_ uid: String?, _ direction: DeviceDirection) -> String? {
            guard let uid, let device = snapshot.device(uid: uid), device.canBeDefault(for: direction.role),
                  snapshot.defaultUID(for: direction.role) != uid else { return nil }
            return uid
        }
        return CallSwitchTarget(outputUID: want(settings.lockedOutputUID, .output), inputUID: want(settings.lockedInputUID, .input))
    }
}
