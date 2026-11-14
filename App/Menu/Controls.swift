import DuckyKit
import SwiftUI

/// Volume slider for the active output. Keeps its own value while dragging so hardware
/// notifications don't make the knob jump.
struct VolumeRow: View {
    let volume: OutputVolume?
    /// The slider drives the monitor's own volume over DDC.
    let isDisplay: Bool
    let setLevel: (Float) -> Void
    let toggleMute: () -> Void
    @State private var dragValue: Double?

    var body: some View {
        HStack(spacing: 8) {
            if let level = volume?.level {
                Button(action: toggleMute) {
                    Image(systemName: speakerSymbol(level: level))
                        .font(.system(size: 12))
                        .frame(width: 18)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .disabled(volume?.canMute != true)
                .help(volume?.isMuted == true ? "Unmute" : "Mute")

                Slider(
                    value: Binding(
                        get: { dragValue ?? Double(volume?.isMuted == true ? 0 : level) },
                        set: { dragValue = $0; setLevel(Float($0)) }
                    ),
                    in: 0...1,
                    onEditingChanged: { editing in if !editing { dragValue = nil } }
                )
                .controlSize(.small)
                .help(isDisplay ? "Sets the monitor's own volume (over the display cable)" : "Output volume")

                Text(volume?.isMuted == true ? "Muted" : "\(Int(((dragValue ?? Double(level)) * 100).rounded()))%")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 38, alignment: .trailing)
            } else {
                Image(systemName: "speaker.slash")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .frame(width: 18)
                Text("No volume control from macOS — use the device's buttons")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
        }
    }

    private func speakerSymbol(level: Float) -> String {
        if volume?.isMuted == true || level == 0 { return "speaker.slash.fill" }
        if level < 0.34 { return "speaker.wave.1.fill" }
        if level < 0.67 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }
}

/// The popover's small on/off switch. README renders can't make the app frontmost, and macOS
/// greys out switches in an inactive app, so renders draw a same-size replica in the active colour.
struct MiniSwitch: View {
    let title: String
    @Binding var isOn: Bool
    @Environment(\.isReadmeRender) private var isReadmeRender

    var body: some View {
        if isReadmeRender {
            Capsule()
                .fill(isOn ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary))
                .frame(width: 26, height: 15)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Circle().fill(.white).padding(1.5).shadow(color: .black.opacity(0.15), radius: 0.5, y: 0.5)
                }
        } else {
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
    }
}

extension EnvironmentValues {
    /// True while drawing README screenshots (debug builds only set it).
    @Entry var isReadmeRender = false
}

struct FooterButton: View {
    let title: String
    let symbol: String
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 12))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isHovering ? AnyShapeStyle(.quaternary.opacity(0.6)) : AnyShapeStyle(.clear))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}
