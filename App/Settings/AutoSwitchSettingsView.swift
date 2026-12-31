import DuckyKit
import SwiftUI

/// Settings › Auto-switch: the on/off switch and the drag-to-reorder Output and Input priority lists.
struct AutoSwitchSettingsView: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: Binding(
                get: { model.store.settings.autoSwitch },
                set: { model.setAutoSwitch($0) }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Switch automatically")
                    Text("When a device connects, or the one in use disconnects, Ducky picks the highest connected device in each list. Choices you make by hand stay until the next connect or disconnect.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.switch)

            Toggle(isOn: Binding(
                get: { model.store.settings.micFollowsOutput },
                set: { model.setMicFollowsOutput($0) }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Mic follows the sound")
                    Text("Whenever the output changes: sound on a headset uses that headset's mic; sound anywhere else uses the highest mic in the Input list that isn't a headset's.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.switch)
            .disabled(!model.store.settings.autoSwitch)

            Toggle(isOn: Binding(
                get: { model.store.settings.headsetMicOnlyForCalls },
                set: { model.setHeadsetMicOnlyForCalls($0) }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Use a Bluetooth headset's mic only for calls")
                    Text("Bluetooth headphones drop to call quality while their mic is in use. Dictation and AI apps use your Mac's mic instead, so music keeps its full quality; the headset's mic takes over when a call starts.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.switch)
            .disabled(!model.store.settings.autoSwitch || !model.store.settings.micFollowsOutput)

            HStack(alignment: .top, spacing: 12) {
                PriorityList(title: "Output", direction: .output, model: model)
                PriorityList(title: "Input", direction: .input, model: model)
            }
            .disabled(!model.store.settings.autoSwitch)
            .opacity(model.store.settings.autoSwitch ? 1 : 0.6)

            Text("Drag to reorder. Devices that aren't connected keep their place for next time. Hidden devices aren't listed.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding()
    }
}

private struct PriorityList: View {
    let title: String
    let direction: DeviceDirection
    let model: AppModel

    var body: some View {
        let entries = model.priorityEntries(direction)
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            List {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    PriorityRow(rank: index + 1, entry: entry)
                }
                .onMove { source, destination in
                    model.store.movePriority(direction, visible: entries.map(\.uid), fromOffsets: source, toOffset: destination)
                }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))
        }
        .frame(maxWidth: .infinity)
    }
}

private struct PriorityRow: View {
    let rank: Int
    let entry: DeviceEntry

    var body: some View {
        HStack(spacing: 8) {
            Text("\(rank)")
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 16, alignment: .trailing)
            Image(systemName: entry.icon.symbolName)
                .frame(width: 18)
                .foregroundStyle(entry.isConnected ? .primary : .tertiary)
            VStack(alignment: .leading, spacing: 0) {
                Text(entry.displayName)
                    .lineLimit(1)
                    .foregroundStyle(entry.isConnected ? .primary : .secondary)
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
    }

    private var status: String {
        if entry.isActive { return "In use" }
        return entry.isConnected ? "Connected" : "Not connected"
    }
}
