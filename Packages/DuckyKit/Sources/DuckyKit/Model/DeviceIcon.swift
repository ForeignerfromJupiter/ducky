import Foundation

/// A user-chosen icon for a device — e.g. to show that a monitor's audio actually comes out of
/// desk speakers plugged into it, which macOS can't detect.
public enum DeviceIcon: String, CaseIterable, Codable, Sendable {
    case speakers
    case speaker
    case headphones
    case earbuds
    case display
    case laptop
    case tv
    case microphone
    case phone

    public var displayName: String {
        switch self {
        case .speakers: "Speakers"
        case .speaker: "Speaker"
        case .headphones: "Headphones"
        case .earbuds: "Earbuds"
        case .display: "Display"
        case .laptop: "Laptop"
        case .tv: "TV"
        case .microphone: "Microphone"
        case .phone: "Phone"
        }
    }

    /// Words in a Bluetooth device's name that mean it's a speaker rather than headphones.
    static let speakerNameHints = ["speaker", "soundlink", "jbl", "boom", "homepod", "sonos", "soundcore motion",
                                   "flip", "charge", "pulse", "xtreme", "soundbar", "megaboom", "wonderboom", "srs-", "bose home", "mivi fort"]
    /// And words that mean it goes in the ear.
    static let earbudNameHints = ["buds", "airpods", "airdopes", "earbud", "wf-"]

    /// The icon used when the user hasn't chosen one. It also decides whether Ducky treats the
    /// device as headphones or as speakers (see OutputKind), so a wrong guess is fixed by picking
    /// another icon in Settings › Devices.
    public static func automatic(uid: String, transport: TransportType?, direction: DeviceDirection, name: String = "") -> DeviceIcon {
        if uid.localizedCaseInsensitiveContains("Headphone") { return .headphones }
        switch transport {
        case .builtIn: return .laptop
        case .displayPort, .hdmi, .thunderbolt: return .display
        case .bluetooth, .bluetoothLE:
            if direction == .output, speakerNameHints.contains(where: { name.localizedCaseInsensitiveContains($0) }) { return .speaker }
            let isEarbuds = earbudNameHints.contains { name.localizedCaseInsensitiveContains($0) } && !name.localizedCaseInsensitiveContains("max")
            return isEarbuds ? .earbuds : .headphones
        case .airPlay: return .tv
        case .continuityCaptureWired, .continuityCaptureWireless: return .phone
        case .usb: return direction == .input ? .microphone : .speaker
        default: return direction == .input ? .microphone : .speaker
        }
    }
}
