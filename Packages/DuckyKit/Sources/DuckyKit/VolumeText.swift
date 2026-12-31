import Foundation

/// A volume typed as a percentage.
public enum VolumeText {
    /// "45", "45%" or " 45.5 % " → 0.45…, held to 0…100%. nil when it isn't a number.
    public static func level(from text: String) -> Float? {
        var number = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if number.hasSuffix("%") { number = String(number.dropLast()).trimmingCharacters(in: .whitespaces) }
        guard let percent = Float(number.replacingOccurrences(of: ",", with: ".")), percent.isFinite else { return nil }
        return min(max(percent / 100, 0), 1)
    }
}
