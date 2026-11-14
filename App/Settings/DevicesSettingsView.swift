import DuckyKit
import SwiftUI

/// Settings › Devices: rename devices and choose which appear in the menu.
struct DevicesSettingsView: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Table(model.settingsEntries) {
                TableColumn("Icon") { entry in
                    IconPicker(entry: entry) { model.store.setIcon($0, uid: entry.uid) }
                }
                .width(54)

                TableColumn("Name") { entry in
                    DeviceNameField(entry: entry) { model.store.setCustomName($0, uid: entry.uid) }
                }
                .width(min: 180, ideal: 230)

                TableColumn("Type") { entry in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.transport?.label ?? "—")
                        Text(directions(entry))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .foregroundStyle(entry.isConnected ? .primary : .secondary)
                }
                .width(min: 90, ideal: 110)

                TableColumn("Status") { entry in
                    Text(entry.isConnected ? "Connected" : "Not connected")
                        .foregroundStyle(entry.isConnected ? .primary : .secondary)
                }
                .width(min: 80, ideal: 95)

                TableColumn("Show in Menu") { entry in
                    HStack(spacing: 4) {
                        Toggle("Show \(entry.displayName) in menu", isOn: Binding(
                            get: { !entry.isHidden },
                            set: { model.store.setHidden(!$0, uid: entry.uid) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.checkbox)
                        if !entry.hiddenIsOverridden && entry.isHiddenByDefault {
                            Text("default")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .width(min: 90, ideal: 100)

                TableColumn("") { entry in
                    HStack(spacing: 6) {
                        if entry.hiddenIsOverridden || entry.customName != nil || entry.iconIsCustom {
                            Button("Reset", systemImage: "arrow.uturn.backward") {
                                model.store.resetOverrides(uid: entry.uid)
                            }
                            .help("Use the system name, automatic icon and default visibility")
                        }
                        if !entry.isConnected {
                            Button("Forget", systemImage: "trash") {
                                model.store.forget(uid: entry.uid)
                            }
                            .help("Remove this device and its settings")
                        }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                }
                .width(52)
            }

            Text("Hidden devices stay out of the menu unless they're in use. Virtual devices (like Microsoft Teams Audio) and iPhone microphones are hidden by default. Click a name to rename it; leave it empty to use the system name. macOS can't tell what's plugged into a monitor's audio jack, so pick an icon (like Speakers for a monitor) to show what you actually hear.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding()
    }

    private func directions(_ entry: DeviceEntry) -> String {
        switch (entry.hasOutput, entry.hasInput) {
        case (true, true): "Output + Input"
        case (true, false): "Output"
        case (false, true): "Input"
        case (false, false): "No streams"
        }
    }
}

/// Chooses a device icon, or Automatic (picked from the connection type).
private struct IconPicker: View {
    let entry: DeviceEntry
    let choose: (DeviceIcon?) -> Void

    var body: some View {
        Menu {
            Button("Automatic") { choose(nil) }
            Divider()
            ForEach(DeviceIcon.allCases, id: \.self) { icon in
                Button(icon.displayName, systemImage: icon.symbolName) { choose(icon) }
            }
        } label: {
            Image(systemName: entry.icon.symbolName)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.visible)
        .fixedSize()
        .help(entry.iconIsCustom ? "Icon: \(entry.icon.displayName)" : "Icon: automatic")
    }
}

/// An inline name editor that commits on Return or when it loses focus (not per keystroke,
/// so rows don't re-sort while typing).
private struct DeviceNameField: View {
    let entry: DeviceEntry
    let commit: (String) -> Void
    @State private var draft = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(entry.systemName, text: $draft, prompt: Text(entry.systemName))
            .textFieldStyle(.plain)
            .focused($isFocused)
            .foregroundStyle(entry.isConnected ? .primary : .secondary)
            .onSubmit { commit(draft) }
            .onChange(of: isFocused) { _, focused in
                if !focused && draft != (entry.customName ?? "") { commit(draft) }
            }
            .onAppear { draft = entry.customName ?? "" }
            .onChange(of: entry.customName) { _, newValue in
                if !isFocused { draft = newValue ?? "" }
            }
            .help("System name: \(entry.systemName)")
    }
}
