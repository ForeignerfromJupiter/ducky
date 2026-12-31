import DuckyKit
import SwiftUI

/// The output's own volume: one big number and one bar. It's always about everything playing there.
struct MainVolume: View {
    let model: AppModel
    @State private var dragLevel: Double?
    @State private var isFollowing = false
    @State private var isTyping = false
    @Environment(\.menuPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isMuted: Bool { model.outputVolume?.isMuted == true }
    private var canMute: Bool { model.outputVolume?.canMute == true }

    var body: some View {
        if let volume = model.outputVolume?.level {
            let level = dragLevel ?? Double(volume)
            VStack(spacing: 10) {
                HStack(alignment: .bottom, spacing: 6) {
                    VolumePercent(level: level, isMuted: isMuted, name: "Output", isBig: true, isEditing: $isTyping, set: model.setVolume)
                        .padding(.leading, -3)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("%").font(.system(size: 24, weight: .semibold)).frame(height: 28)
                        Spacer(minLength: 0)
                        Text(label).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    }
                    .foregroundStyle(palette.soft)
                    .padding(.top, 3)
                    .padding(.bottom, 6)
                    Spacer(minLength: 0)
                    if canMute { muteButton.padding(.bottom, 5) }
                }
                .frame(height: 64)
                bar(level: level)
            }
        } else {
            Text("Use the volume buttons on \(model.activeOutput.map { MenuOutputs.shortName($0.displayName) } ?? "the device")")
                .font(.system(size: 13))
                .foregroundStyle(palette.soft)
                .frame(maxWidth: .infinity, minHeight: 40, maxHeight: 40, alignment: .leading)
                .help("macOS can't change this device's volume")
        }
    }

    /// Whose volume this is. Apps sent to another output aren't part of it.
    private var label: String {
        if isMuted { return "Muted" }
        guard model.playingApps.contains(where: { $0.otherDevice != nil }), let output = model.activeOutput else { return "All apps" }
        return "Apps on \(MenuOutputs.shortName(output.displayName))"
    }

    private var muteButton: some View {
        Button(action: model.toggleMute) {
            Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isMuted ? palette.inverse : palette.ink)
                .frame(width: 32, height: 32)
                .background { Circle().fill(isMuted ? palette.ink : palette.button) }
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .help(isMuted ? "Unmute" : "Mute")
        .accessibilityLabel(isMuted ? "Unmute" : "Mute")
    }

    private func bar(level: Double) -> some View {
        VolumeBar(level: level, color: palette.ink, height: 14, isMuted: isMuted)
            .animation(isFollowing || reduceMotion ? nil : .barJump, value: level)
            .modifier(BarControl(label: "Volume, \(model.activeOutput?.displayName ?? "output")", level: level, height: 14,
                                 dragLevel: $dragLevel, isFollowing: $isFollowing, scrolls: true,
                                 set: { model.setVolume(Float($0)) }, toggleMute: canMute ? { model.toggleMute() } : nil))
            .contextMenu {
                if canMute { Button(isMuted ? "Unmute" : "Mute") { model.toggleMute() } }
                Button("Type a Level…") { isTyping = true }
            }
    }
}
