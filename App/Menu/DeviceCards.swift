import DuckyKit
import SwiftUI

struct DeviceSection: View {
    let title: String
    let direction: DeviceDirection
    let entries: [DeviceEntry]
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.bottom, 2)
            if entries.isEmpty {
                Text("No \(title.lowercased()) devices")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 6)
            }
            ForEach(entries) { entry in
                let apps = model.apps(on: entry.uid, direction: direction)
                if entry.isActive || !apps.isEmpty {
                    DeviceCard(entry: entry, direction: direction, apps: apps, model: model)
                } else {
                    CompactDeviceRow(entry: entry) { model.select(entry, as: direction) }
                }
            }
        }
    }
}

/// A device that's selected or has apps on it: header, volume (outputs), and the apps — with their
/// tabs — using it. Visual language: the icon turns blue only while sound is going through the
/// device; the checkmark marks the system default; the card itself is always neutral.
struct DeviceCard: View {
    let entry: DeviceEntry
    let direction: DeviceDirection
    let apps: [AppActivity]
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { model.select(entry, as: direction) } label: {
                HStack(spacing: 10) {
                    DeviceIconView(icon: entry.icon, isActive: !apps.isEmpty, size: 30)
                        .help(apps.isEmpty ? "Nothing playing through it right now" : "In use: sound is going through it")
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.displayName)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if entry.isActive {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(Color.accentColor)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(entry.isActive ? "Selected as the system \(direction == .output ? "output" : "input")" : "Switch to \(entry.displayName)")

            if direction == .output && entry.isActive {
                VolumeRow(volume: model.outputVolume, isDisplay: model.outputVolumeIsDisplay,
                          setLevel: model.setVolume, toggleMute: model.toggleMute)
            }

            if !apps.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(apps) { app in
                        // Sliders only when there's something to balance: 2+ apps on this device.
                        AppRow(app: app, deviceUID: entry.uid, direction: direction,
                               showSlider: apps.count > 1, model: model)
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.quaternary.opacity(0.5))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
        )
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(entry.displayName)
    }

    private var subtitle: String {
        var parts: [String] = []
        if entry.displayName != entry.systemName { parts.append(entry.systemName) }
        parts.append(entry.transport?.label ?? "Unknown")
        if entry.isHidden { parts.append("Hidden") }
        return parts.joined(separator: " · ")
    }
}

/// A device not in use: one line, click to switch.
struct CompactDeviceRow: View {
    let entry: DeviceEntry
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                DeviceIconView(icon: entry.icon, isActive: false, size: 22)
                Text(entry.displayName)
                    .font(.system(size: 13))
                    .lineLimit(1)
                if entry.isHidden {
                    Text("Hidden").font(.system(size: 10)).foregroundStyle(.tertiary)
                }
                Spacer(minLength: 4)
                if isHovering {
                    Text("Switch")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isHovering ? AnyShapeStyle(.quaternary.opacity(0.7)) : AnyShapeStyle(.clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help("\(entry.systemName) · \(entry.transport?.label ?? "")")
        .accessibilityLabel("Switch to \(entry.displayName)")
    }
}

struct DeviceIconView: View {
    let icon: DeviceIcon
    let isActive: Bool
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle()
                .fill(isActive ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary))
            Image(systemName: icon.symbolName)
                .font(.system(size: size * 0.45, weight: .medium))
                .foregroundStyle(isActive ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
        }
        .frame(width: size, height: size)
    }
}

struct ActivityBadge: View {
    let direction: DeviceDirection

    var body: some View {
        if direction == .output {
            Image(systemName: "waveform")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .symbolEffect(.variableColor.iterative, options: .repeating)
                .help("Playing")
        } else {
            HStack(spacing: 3) {
                Image(systemName: "mic.fill")
                Text("Live")
            }
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.orange)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.orange.opacity(0.15)))
            .help("Using the microphone")
        }
    }
}
