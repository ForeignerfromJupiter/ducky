import DuckyKit
import SwiftUI

/// One app playing on one output. An app on two outputs (Brave: YouTube on the monitor, Meet on the
/// MacBook) gets a row for each, so turning one down doesn't touch the other.
struct PlayingApp: Identifiable {
    let app: AppActivity
    let deviceUID: String
    /// Set when it plays somewhere else than the output in use.
    let otherDevice: String?

    var id: String { TapSpec.key(appKey: app.key, deviceUID: deviceUID) }
    /// Per-device volume key when the app plays on several devices.
    var ownDevice: String? { app.outputDeviceUIDs.count > 1 ? deviceUID : nil }
}

extension AppModel {
    /// What's playing: apps on a call first, then by name. Where an app plays doesn't change its place, so its
    /// row stays under the pointer when it's sent somewhere else.
    var playingApps: [PlayingApp] {
        let entries = outputs.filter(\.isActive) + outputs.filter { !$0.isActive }
        let all = entries.flatMap { entry in
            apps(on: entry.uid, direction: .output).map {
                PlayingApp(app: $0, deviceUID: entry.uid, otherDevice: entry.isActive ? nil : entry.displayName)
            }
        }
        let sorted = all.enumerated().sorted { a, b in
            let order = a.element.app.name.localizedStandardCompare(b.element.app.name)
            return order == .orderedSame ? a.offset < b.offset : order == .orderedAscending
        }.map(\.element)
        return sorted.filter { isOnCall($0) } + sorted.filter { !isOnCall($0) }
    }

    func isOnCall(_ item: PlayingApp) -> Bool {
        call.callApps[item.app.key] != nil && !isAppLowered(item.app.key, deviceUID: item.deviceUID)
    }
}

struct AppRow: View {
    let item: PlayingApp
    /// Off in a long list, where two-finger scroll moves the list.
    let scrolls: Bool
    let model: AppModel
    @Binding var open: OpenPicker?
    @State private var dragLevel: Double?
    @State private var isFollowing = false
    @State private var isTyping = false
    @State private var isHovering = false
    @State private var isHoveringIcon = false
    @Environment(\.menuPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var app: AppActivity { item.app }
    private var isMuted: Bool { model.isAppMuted(app.key) }
    private var isLowered: Bool { model.isAppLowered(app.key, deviceUID: item.deviceUID) }
    private var level: Double { dragLevel ?? Double(model.shownAppVolume(app.key, on: item.deviceUID)) }
    private var ownLevel: Double { Double(model.appVolume(app.key, deviceUID: item.ownDevice)) }

    private func set(_ level: Double) {
        model.setShownAppVolume(Float(level), appKey: app.key, on: item.deviceUID, ownDevice: item.ownDevice)
    }

    private var name: String { MenuOutputs.appName(app.name) }
    private var color: Color { AppColors.color(for: app, onDark: palette.isDark) }
    private var isOpen: Bool { open == .app(item.id) }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 11) {
                icon
                VStack(spacing: 6) {
                    title
                    bar
                }
                if model.outputs.count > 1 { outputButton }
            }
            .frame(height: 32)
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
            .contextMenu { actions }
            if isOpen {
                DevicePicker(title: "Play \(name) on", entries: model.outputs, selected: item.deviceUID, color: color,
                             choose: { model.setAppOutput($0.uid, appKey: app.key); open = nil }, close: { open = nil })
                    .padding(.bottom, 2)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(app.name)
    }

    // MARK: Where it plays

    private var outputButton: some View {
        let output = model.outputs.first { $0.uid == item.deviceUID }
        let device = output?.displayName ?? "another output"
        return PickerButton(symbol: output?.menuSymbol ?? DeviceIcon.speaker.symbolName, isOpen: isOpen, color: item.otherDevice == nil ? nil : color) {
            open = isOpen ? nil : .app(item.id)
        }
        .help("\(name) plays on \(device). Click to change")
        .accessibilityLabel("\(name) plays on \(device). Change")
    }

    // MARK: Icon

    /// Click it to mute the app.
    private var icon: some View {
        Button { model.toggleAppMute(app.key) } label: {
            AppIcon(path: app.appPath)
                .frame(width: 37, height: 37)
                .saturation(isMuted ? 0 : 1)
                .opacity(isMuted ? 0.55 : 1)
                .overlay {
                    if isHoveringIcon {
                        RoundedRectangle(cornerRadius: 7.5, style: .continuous).fill(.black.opacity(0.5)).frame(width: 30, height: 30)
                            .overlay { Image(systemName: isMuted ? "speaker.wave.2.fill" : "speaker.slash.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white) }
                    }
                }
                .frame(width: 32, height: 32)
                .overlay(alignment: .bottomTrailing) { if !isHoveringIcon { badge } }
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .onHover { isHoveringIcon = $0 }
        .help(isMuted ? "Unmute \(name)" : "Mute \(name)")
        .accessibilityLabel(isMuted ? "Unmute \(name)" : "Mute \(name)")
    }

    @ViewBuilder private var badge: some View {
        if isMuted {
            badge("speaker.slash.fill")
        } else if model.isMovieModeOn(app.key) {
            badge("film.fill")
        }
    }

    private func badge(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 7.5, weight: .bold))
            .foregroundStyle(palette.inverse)
            .frame(width: 16, height: 16)
            .background { Circle().fill(palette.ink).overlay { Circle().strokeBorder(palette.solid, lineWidth: 1.5).padding(-1.5) } }
            .offset(x: 4, y: 4)
    }

    // MARK: Name and volume

    private var title: some View {
        HStack(spacing: 6) {
            Text(name)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(palette.ink)
                .lineLimit(1)
                .layoutPriority(1)
            subtitle
            Spacer(minLength: 0)
            if isHovering || isTyping {
                Menu { actions } label: { Image(systemName: "ellipsis").font(.system(size: 11, weight: .semibold)) }
                    .menuStyle(.button)
                    .menuIndicator(.hidden)
                    .buttonStyle(QuietButtonStyle(padding: 0, height: 20))
                    .foregroundStyle(palette.soft)
                    .fixedSize()
                    .padding(.vertical, -2)
                    .help("More")
                    .accessibilityLabel("More for \(name)")
            }
            VolumePercent(level: level, isMuted: isMuted, name: name, isEditing: $isTyping) { set(Double($0)) }
                .layoutPriority(2)
        }
        .frame(height: 17)
    }

    @ViewBuilder private var subtitle: some View {
        let tabs = model.tabs(for: app, on: item.deviceUID, direction: .output).map(\.title)
        if model.isOnCall(item) {
            quiet("On the call", color: palette.call, weight: .medium)
        } else if isLowered, abs(ownLevel - level) > 0.005 {
            quiet("Back to \(Int((ownLevel * 100).rounded()))% after")
                .help("\(name) goes back to \(Int((ownLevel * 100).rounded()))% when the call ends")
        } else if let device = item.otherDevice {
            quiet("on \(MenuOutputs.shortName(device))", color: palette.ink, weight: .medium)
                .help(([device] + tabs).joined(separator: "\n"))
        } else if tabs.isEmpty, model.needsAccessibilityHint(for: app) {
            Button("Show which tab…", action: model.requestAccessibility)
                .buttonStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(palette.soft)
                .lineLimit(1)
                .underline()
                .help("Allow Accessibility so Ducky can read \(name)'s tab names (read-only)")
        } else {
            quiet(tabs.joined(separator: " · ")).help(tabs.joined(separator: "\n"))
        }
    }

    private func quiet(_ text: String, color: Color? = nil, weight: Font.Weight = .regular) -> some View {
        Text(text)
            .font(.system(size: 13, weight: weight))
            .foregroundStyle(color ?? palette.soft)
            .lineLimit(1)
            .truncationMode(.tail)
    }

    // MARK: Bar

    private var bar: some View {
        VolumeBar(level: level, color: color, height: 6, isMuted: isMuted, returnsTo: isLowered ? ownLevel : nil)
            .animation(isFollowing || reduceMotion ? nil : .barJump, value: level)
            .modifier(BarControl(label: "\(name) volume", level: level, height: 6, dragLevel: $dragLevel, isFollowing: $isFollowing,
                                 scrolls: scrolls, set: set, toggleMute: { model.toggleAppMute(app.key) }))
    }

    // MARK: Menu

    @ViewBuilder private var actions: some View {
        Button(isMuted ? "Unmute" : "Mute") { model.toggleAppMute(app.key) }
        if !model.isOnCall(item) {
            Toggle("Movie Mode", isOn: Binding(get: { model.isMovieModeOn(app.key) }, set: { _ in model.toggleMovieMode(app.key) }))
                .help("Clearer voices, and loud and quiet scenes closer together")
        }
        Divider()
        Button("Set to 100%") {
            if isLowered { set(1) } else { model.resetAppVolume(app.key, deviceUID: item.ownDevice) }
        }
        .disabled(level > 0.995 && !isMuted)
        Button("Type a Level…") { isTyping = true }
    }
}
