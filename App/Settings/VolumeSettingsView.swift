import AppKit
import DuckyKit
import SwiftUI

/// Settings › Volume: lowering apps during calls, and every app's own volume and call behaviour.
struct VolumeSettingsView: View {
    let model: AppModel

    var body: some View {
        Form {
            Section {
                Toggle("Lower other apps while any app uses the mic", isOn: Binding(
                    get: { model.store.settings.lowerOthersDuringCalls },
                    set: { model.setLowerOthersDuringCalls($0) }
                ))
                LabeledContent("Lower them to") {
                    HStack {
                        Slider(value: Binding(
                            get: { Double(model.store.settings.duckLevel) },
                            set: { model.setDuckLevel(Float($0)) }
                        ), in: 0...1, step: 0.05)
                        .frame(width: 200)
                        Text("\(Int((model.store.settings.duckLevel * 100).rounded()))%")
                            .monospacedDigit()
                            .frame(width: 40, alignment: .trailing)
                    }
                }
                Picker("Bring volumes back", selection: Binding(
                    get: { model.store.settings.callEndGraceSeconds },
                    set: { model.store.setCallEndGrace($0) }
                )) {
                    Text("Right away").tag(0.0)
                    Text("After 2 seconds").tag(2.0)
                    Text("After 5 seconds").tag(5.0)
                    Text("After 10 seconds").tag(10.0)
                    Text("After 30 seconds").tag(30.0)
                }
            } header: {
                Text("During calls")
            } footer: {
                Text("A call is any app using the microphone: WhatsApp, Slack, Zoom, Teams, FaceTime, Meet in a browser, Granola, and apps you install later. The apps in the call keep their volume; everything else fades down, then back up when the mic stops.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker("When a call plays through speakers", selection: Binding(
                    get: { model.store.settings.callSwitchMode },
                    set: { model.setCallSwitchMode($0) }
                )) {
                    Text("Do nothing").tag(CallSwitchMode.off)
                    Text("Suggest the Mac's speakers").tag(CallSwitchMode.suggest)
                    Text("Switch to the Mac's speakers").tag(CallSwitchMode.automatic)
                }
            } header: {
                Text("Calls on speakers")
            } footer: {
                Text("If a call starts while sound plays through speakers (a monitor, a Bluetooth or aux speaker), Ducky offers to move it to your Mac's own speakers, then switches back after the call. Headphones are left alone. Ducky tells headphones from speakers by each device's icon in Settings › Devices, so change the icon if it guesses wrong (for example, speakers plugged into the headphone jack). Paused while devices are locked.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Lower the next output if something is playing", isOn: Binding(
                    get: { model.store.settings.lowerWhenHeadphonesDisconnect },
                    set: { model.store.setLowerWhenHeadphonesDisconnect($0) }
                ))
                if model.store.settings.lowerWhenHeadphonesDisconnect {
                    LabeledContent("Lower it to") {
                        HStack {
                            Slider(value: Binding(
                                get: { Double(model.store.settings.headphonesDisconnectLevel) },
                                set: { model.store.setHeadphonesDisconnectLevel(Float($0)) }
                            ), in: 0...1, step: 0.05)
                            .frame(width: 200)
                            Text("\(Int((model.store.settings.headphonesDisconnectLevel * 100).rounded()))%")
                                .monospacedDigit()
                                .frame(width: 40, alignment: .trailing)
                        }
                    }
                }
            } header: {
                Text("When headphones disconnect")
            } footer: {
                Text("Keeps your music from carrying on loudly through the speakers when headphones run out of battery or are unplugged. Ducky only ever turns the volume down here, and leaves it alone if you pick the output yourself.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Volume keys change the monitor's volume", isOn: Binding(
                    get: { model.store.settings.volumeKeysControlDisplay },
                    set: { model.setVolumeKeysControlDisplay($0) }
                ))
                if !model.browserTabs.isTrusted {
                    LabeledContent("Accessibility") {
                        Button("Allow…") { model.requestAccessibility() }
                    }
                }
            } header: {
                Text("Monitor")
            } footer: {
                Text("When sound plays through a monitor macOS can't control, the keyboard's volume and mute keys set the monitor's own volume. Hold Shift and Option for smaller steps. Needs Accessibility; Ducky only sees the volume keys, never what you type.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                if apps.isEmpty {
                    Text("Apps appear here once they play sound or use the mic.")
                        .foregroundStyle(.secondary)
                }
                ForEach(apps, id: \.key) { app in
                    AppSettingsRow(appKey: app.key, name: app.name, model: model)
                }
            } header: {
                Text("Apps")
            } footer: {
                Text("“Starts a call”: turn off for apps that use the mic without being a call, like dictation tools. “Lowered in calls”: turn off for apps that should stay loud, like a call recorder's playback.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                LabeledContent("System Audio Recording") {
                    switch model.captureStatus {
                    case .authorized:
                        Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    case .denied:
                        Button("Open Settings…") { model.requestCapturePermission() }
                    case .unknown:
                        Button("Allow…") { model.requestCapturePermission() }
                    }
                }
            } footer: {
                Text("Needed to change app volumes: Ducky passes the app's sound through itself at your level. Nothing is recorded or saved. If Ducky quits, apps play at full volume again.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { refreshPermissions() }
        // Permissions may have changed in System Settings while we're open.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refreshPermissions() }
    }

    private func refreshPermissions() {
        model.refreshCapturePermission()
        model.browserTabs.refreshTrust()
        model.updateVolumeKeys()
    }

    private var apps: [(key: String, name: String)] {
        model.store.settings.knownApps
            .map { (key: $0.key, name: $0.value) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

private struct AppSettingsRow: View {
    let appKey: String
    let name: String
    let model: AppModel

    var body: some View {
        let settings = model.store.settings
        HStack(spacing: 10) {
            Image(nsImage: icon)
                .resizable()
                .frame(width: 20, height: 20)
            Text(name)
                .lineLimit(1)
                .frame(width: 130, alignment: .leading)
            Slider(value: Binding(
                get: { Double(model.appVolume(appKey)) },
                set: { model.setAppVolume(Float($0), appKey: appKey) }
            ), in: 0...1)
            .controlSize(.small)
            .frame(minWidth: 90)
            Text("\(Int((model.appVolume(appKey) * 100).rounded()))%")
                .font(.caption.monospacedDigit())
                .frame(width: 34, alignment: .trailing)
            Toggle("Starts a call", isOn: Binding(
                get: { settings.triggersCall(appKey: appKey, name: settings.knownApps[appKey]) },
                set: { model.store.setTriggersCall($0, appKey: appKey) }
            ))
            .toggleStyle(.checkbox)
            .font(.caption)
            Toggle("Lowered in calls", isOn: Binding(
                get: { !settings.neverLowerApps.contains(appKey) },
                set: { model.store.setLowersDuringCalls($0, appKey: appKey) }
            ))
            .toggleStyle(.checkbox)
            .font(.caption)
            Button("Reset", systemImage: "arrow.uturn.backward") {
                model.store.resetApp(appKey)
                model.setAppVolume(1, appKey: appKey)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .help("Back to 100%, starts calls, lowered in calls")
        }
    }

    private var icon: NSImage {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: appKey) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        return NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil) ?? NSImage()
    }
}
