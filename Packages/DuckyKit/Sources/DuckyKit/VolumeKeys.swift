/// The keyboard's volume keys.
public enum VolumeKey: Equatable, Sendable {
    case up, down, mute
}

/// One press (or release) of a volume key, decoded from the system event macOS sends for media keys.
public struct VolumeKeyPress: Equatable, Sendable {
    public let key: VolumeKey
    public let isDown: Bool
    public let isRepeat: Bool
    /// Shift-Option: quarter steps, as macOS does.
    public let isFine: Bool

    public init(key: VolumeKey, isDown: Bool = true, isRepeat: Bool = false, isFine: Bool = false) {
        self.key = key
        self.isDown = isDown
        self.isRepeat = isRepeat
        self.isFine = isFine
    }

    /// `data1` of an NSEvent of type `.systemDefined`. nil for anything but a volume key, and for
    /// Option alone, which opens Sound settings.
    public init?(subtype: Int, data1: Int, shift: Bool, option: Bool) {
        guard subtype == 8 else { return nil } // NX_SUBTYPE_AUX_CONTROL_BUTTONS
        switch (data1 >> 16) & 0xFFFF {
        case 0: key = .up // NX_KEYTYPE_SOUND_UP
        case 1: key = .down // NX_KEYTYPE_SOUND_DOWN
        case 7: key = .mute // NX_KEYTYPE_MUTE
        default: return nil
        }
        guard !option || shift else { return nil }
        isDown = (data1 >> 8) & 0xFF == 0x0A
        isRepeat = data1 & 1 == 1
        isFine = option && shift
    }

    /// The level after pressing up or down: the next of macOS's 16 steps (64 when fine).
    public static func level(from level: Float, key: VolumeKey, fine: Bool) -> Float {
        let steps: Float = fine ? 64 : 16
        // Monitors store whole percents, so a level read back can be half a percent off its step.
        let tolerance = 0.0051 * steps
        let next: Float
        switch key {
        case .up: next = (level * steps + tolerance).rounded(.down) + 1
        case .down: next = (level * steps - tolerance).rounded(.up) - 1
        case .mute: return level
        }
        return min(max(next / steps, 0), 1)
    }
}
