import DuckyKit
import SwiftUI

/// A volume's percentage. Click it to type an exact one: Return or clicking elsewhere sets it, Escape
/// keeps the old one.
struct VolumePercent: View {
    let level: Double
    let isMuted: Bool
    /// What the volume belongs to, for VoiceOver.
    let name: String
    /// The menu's big number: digits alone, also while muted.
    var isBig = false
    @Binding var isEditing: Bool
    let set: (Float) -> Void
    @State private var text = ""
    @State private var isHovering = false
    @FocusState private var isFocused: Bool
    @Environment(\.menuPalette) private var palette

    private var percent: String { "\(Int((level * 100).rounded()))" }

    var body: some View {
        Group {
            if isEditing {
                TextField("", text: $text)
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(isBig ? .leading : .trailing)
                    .frame(width: isBig ? 124 : 44)
                    .focused($isFocused)
                    .onAppear {
                        text = percent
                        isFocused = true
                    }
                    .onSubmit(commit)
                    .onExitCommand { isEditing = false }
                    .onChange(of: isFocused) { _, focused in if !focused { commit() } }
                    .accessibilityLabel("\(name) volume in percent")
            } else {
                Button { isEditing = true } label: {
                    Text(isBig ? tight(percent) : AttributedString(isMuted ? "Muted" : "\(percent)%"))
                        .frame(minWidth: isBig ? 0 : 36, minHeight: isBig ? 64 : 17, maxHeight: isBig ? 64 : 17, alignment: isBig ? .leading : .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Click to type a volume")
                .accessibilityLabel("\(name) volume")
                .accessibilityValue(isMuted ? "Muted" : "\(percent)%")
                .accessibilityHint("Type an exact volume")
            }
        }
        .font(.system(size: isBig ? 68 : 13, weight: .semibold).monospacedDigit())
        .foregroundStyle(isBig && isMuted ? palette.soft : palette.ink)
        .background {
            RoundedRectangle(cornerRadius: isBig ? 12 : 6, style: .continuous)
                .fill(isHovering || isEditing ? palette.hover : .clear)
                .padding(.horizontal, -4)
                .padding(.vertical, isBig ? 0 : -2)
        }
        .onHover { isHovering = $0 }
        .fixedSize()
        .frame(height: isBig ? 64 : 17)
    }

    /// Large digits set closer. Not after the last one: that would cut its edge off.
    private func tight(_ digits: String) -> AttributedString {
        var most = AttributedString(digits.dropLast())
        most.kern = -3.5
        return most + AttributedString(digits.suffix(1))
    }

    private func commit() {
        guard isEditing else { return }
        isEditing = false
        // Unchanged, or not a number: leave the volume as it was.
        guard text != percent, let level = VolumeText.level(from: text) else { return }
        set(level)
    }
}

/// A small icon button that only shows under the pointer, but is always there for the keyboard and VoiceOver.
struct HoverSlot<Content: View>: View {
    let isShown: Bool
    @ViewBuilder let content: Content

    var body: some View {
        content
            .frame(width: 24, height: 24)
            .opacity(isShown ? 1 : 0)
            .frame(width: isShown ? 24 : 0, alignment: .trailing)
            .allowsHitTesting(isShown)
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
                .resizable()
                .foregroundStyle(.secondary)
        }
    }
}
