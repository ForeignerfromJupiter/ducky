import AppKit
import DuckyKit
import SwiftUI

/// One app using the device, with its tabs when it's a browser.
struct AppRow: View {
    let app: AppActivity
    let deviceUID: String
    let direction: DeviceDirection
    /// True when several apps share the device; otherwise the device slider is enough.
    let showSlider: Bool
    let model: AppModel

    /// Per-device volume key when the app plays on several devices.
    private var volumeDevice: String? { app.outputDeviceUIDs.count > 1 ? deviceUID : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 7) {
                AppIcon(path: app.appPath).frame(width: 16, height: 16)
                Text(app.name)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                if direction == .output && model.isAppLowered(app.key, deviceUID: deviceUID) {
                    Text("Lowered for call")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.orange.opacity(0.15)))
                }
                Spacer(minLength: 4)
                ActivityBadge(direction: direction)
            }
            if direction == .output {
                if showSlider {
                    // An app on several devices (Brave: YouTube on the monitor, Meet on the MacBook) gets
                    // a slider per device, so turning one down doesn't touch the other.
                    AppVolumeSlider(appKey: app.key, name: app.name, deviceUID: volumeDevice, model: model)
                        .padding(.leading, 23)
                } else if isAdjusted {
                    // Alone on the device but left lower or muted: say so, with a one-click reset.
                    AdjustedVolumeChip(
                        text: model.isAppMuted(app.key) ? "Muted" : "Set to \(Int((model.appVolume(app.key, deviceUID: volumeDevice) * 100).rounded()))%",
                        reset: { model.resetAppVolume(app.key, deviceUID: volumeDevice) }
                    )
                    .padding(.leading, 23)
                }
            }
            let tabs = model.tabs(for: app, on: deviceUID, direction: direction)
            if !tabs.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(tabs) { tab in
                        HStack(spacing: 6) {
                            Capsule().fill(.quaternary).frame(width: 2, height: 12)
                            Text(tab.title)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer(minLength: 0)
                        }
                        .help(tab.title)
                    }
                }
                .padding(.leading, 23)
            } else if model.needsAccessibilityHint(for: app) {
                Button(action: model.requestAccessibility) {
                    Text("Show which tab…")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .padding(.leading, 23)
                .help("Allow Accessibility so Ducky can read \(app.name)'s tab names (read-only)")
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var isAdjusted: Bool {
        model.isAppMuted(app.key) || model.appVolume(app.key, deviceUID: volumeDevice) < 0.995
    }
}

/// "Set to 86% · Reset" for an app that's alone on its device but was left lower or muted.
struct AdjustedVolumeChip: View {
    let text: String
    let reset: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "speaker.wave.1.fill")
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Button("Reset", action: reset)
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .help("Back to 100%")
            Spacer(minLength: 0)
        }
    }
}

/// The app's own volume: mute button, slider, percentage. Same value in every card the app is in.
struct AppVolumeSlider: View {
    let appKey: String
    let name: String
    /// Set when the app plays on several devices: the slider then controls it on this device only.
    let deviceUID: String?
    let model: AppModel
    @State private var dragValue: Double?

    var body: some View {
        let muted = model.isAppMuted(appKey)
        let volume = Double(model.appVolume(appKey, deviceUID: deviceUID))
        HStack(spacing: 6) {
            Button { model.toggleAppMute(appKey) } label: {
                Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(muted ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    .frame(width: 14)
            }
            .buttonStyle(.plain)
            .help(muted ? "Unmute \(name)" : "Mute \(name)")
            Slider(
                value: Binding(
                    get: { dragValue ?? (muted ? 0 : volume) },
                    set: { dragValue = $0; model.setAppVolume(Float($0), appKey: appKey, deviceUID: deviceUID) }
                ),
                in: 0...1,
                onEditingChanged: { editing in if !editing { dragValue = nil } }
            )
            .controlSize(.mini)
            Text(muted ? "Muted" : "\(Int(((dragValue ?? volume) * 100).rounded()))%")
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 34, alignment: .trailing)
        }
        .help(deviceUID == nil ? "\(name)'s own volume, on any device" : "\(name)'s volume on this device only")
        .accessibilityLabel("\(name) volume")
    }
}

struct AppIcon: View {
    let path: String?

    var body: some View {
        if let path {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                .resizable()
                .interpolation(.high)
        } else {
            Image(systemName: "app.dashed")
                .foregroundStyle(.secondary)
        }
    }
}
