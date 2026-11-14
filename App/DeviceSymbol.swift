import DuckyKit
import SwiftUI

/// SF Symbol names for device icons (UI-only concern).
extension DeviceIcon {
    var symbolName: String {
        switch self {
        case .speakers: "hifispeaker.2.fill"
        case .speaker: "hifispeaker.fill"
        case .headphones: "headphones"
        case .earbuds: "airpodspro"
        case .display: "display"
        case .laptop: "laptopcomputer"
        case .tv: "tv"
        case .microphone: "mic.fill"
        case .phone: "iphone"
        }
    }
}

/// The menu bar icon: Ducky's wave-into-ring mark (a template image, so macOS tints it for light
/// and dark menu bars), with a dot during calls; the standard crossed-out speaker while muted.
struct MenuBarIcon: View {
    let isMuted: Bool
    let isOnCall: Bool

    var body: some View {
        Group {
            if isMuted {
                Image(systemName: "speaker.slash.fill")
            } else {
                Image(isOnCall ? "MenuBarIconCall" : "MenuBarIcon")
                    .renderingMode(.template)
            }
        }
        .accessibilityLabel(isMuted ? "Ducky, output muted" : isOnCall ? "Ducky, on a call" : "Ducky")
    }
}
