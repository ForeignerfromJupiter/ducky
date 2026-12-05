import AppKit
import DuckyKit
import SwiftUI

/// The menu bar popover. Each device in use is one card holding everything about it (volume,
/// apps, tabs); other devices are slim one-line rows you click to switch to.
struct MenuContentView: View {
    let model: AppModel
    @Environment(\.openSettings) private var openSettings

    /// Above this many rows the device lists scroll instead of growing past the screen.
    private let scrollThreshold = 12

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if model.isLocked {
                LockBanner(model: model).padding(.bottom, 6)
            }
            if model.call.isActive {
                CallBanner(model: model).padding(.bottom, 6)
            }
            if let crash = model.crashReporter.pending {
                CrashBanner(pending: crash, reporter: model.crashReporter).padding(.bottom, 6)
            }
            if let version = model.updates.justUpdatedTo {
                UpdatedBanner(version: version, updates: model.updates).padding(.bottom, 6)
            } else if let update = model.updates.availableUpdate {
                UpdateBanner(update: update, updates: model.updates).padding(.bottom, 6)
            }
            if let warning = model.silentOutputWarning {
                SilentOutputBanner(name: warning.name, fallback: warning.fallback, model: model).padding(.bottom, 6)
            }
            if model.needsCapturePermission {
                PermissionBanner(model: model).padding(.bottom, 6)
            }
            if let message = model.statusMessage {
                Banner(text: message, symbol: "exclamationmark.triangle.fill", tint: .orange)
                    .padding(.bottom, 4)
            } else if let note = model.recentAutoSwitchMessage {
                Banner(text: note, symbol: "arrow.triangle.swap", tint: .accentColor)
                    .padding(.bottom, 4)
            }

            if model.outputs.count + model.inputs.count > scrollThreshold {
                ScrollView { lists }
                    .frame(height: 520)
                    .scrollIndicators(.automatic)
            } else {
                lists
            }

            Divider().padding(.horizontal, 4).padding(.top, 10)
            footer
        }
        .padding(10)
        .frame(width: 330)
        .onAppear { model.popoverDidAppear() }
        .onDisappear { model.popoverDidDisappear() }
    }

    private var lists: some View {
        VStack(alignment: .leading, spacing: 4) {
            DeviceSection(title: "Output", direction: .output, entries: model.outputs, model: model)
            DeviceSection(title: "Input", direction: .input, entries: model.inputs, model: model)
                .padding(.top, 8)
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("Ducky")
                .font(.system(size: 13, weight: .semibold))
            Spacer()
            Button(action: model.toggleLock) {
                Image(systemName: model.isLocked ? "lock.fill" : "lock.open")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(model.isLocked ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(model.isLocked ? "Unlock devices" : "Stay on these devices: keep the current output and input")
            .accessibilityLabel(model.isLocked ? "Unlock devices" : "Lock to current devices")
            Text("Auto-switch")
                .font(.system(size: 11))
                .foregroundStyle(model.isLocked ? .tertiary : .secondary)
            MiniSwitch(title: "Auto-switch", isOn: Binding(
                get: { model.store.settings.autoSwitch },
                set: { model.setAutoSwitch($0) }
            ))
            .disabled(model.isLocked)
            .help(model.isLocked ? "Paused while devices are locked" : "Switch to your preferred device when one connects or the current one disconnects")
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 8)
    }

    private var footer: some View {
        HStack(spacing: 2) {
            FooterButton(title: "Settings…", symbol: "gearshape") {
                NSApp.activate()
                openSettings()
            }
            .keyboardShortcut(",", modifiers: .command)
            Spacer()
            FooterButton(title: "Quit", symbol: "power") {
                NSApp.terminate(nil)
            }
            .keyboardShortcut("q", modifiers: .command)
        }
        .padding(.top, 6)
    }
}
