import DuckyKit
import SwiftUI

/// The Mac's microphone and which app is using it. macOS has one for everything that doesn't choose its own.
struct MicrophoneRow: View {
    let model: AppModel
    @Binding var open: OpenPicker?
    @Environment(\.menuPalette) private var palette

    /// Apps recording now, whichever microphone they use.
    private var recording: [AppActivity] {
        var seen = Set<String>()
        return model.inputs.flatMap { model.apps(on: $0.uid, direction: .input) }.filter { seen.insert($0.key).inserted }
    }

    var body: some View {
        let apps = recording, active = model.inputs.first(where: \.isActive)
        let device = active?.displayName ?? "None"
        let users = apps.map { MenuOutputs.appName($0.name) }.joined(separator: ", ")
        VStack(spacing: 10) {
            HStack(spacing: 11) {
                Image(systemName: apps.isEmpty ? "mic" : "mic.fill")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(apps.isEmpty ? palette.soft : palette.mic)
                    .frame(width: 32, height: 32)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Microphone").font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.ink)
                    Text(apps.isEmpty ? device : "In use by \(users)")
                        .font(.system(size: 12))
                        .foregroundStyle(apps.isEmpty ? palette.soft : palette.mic)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(([device] + apps.flatMap(tabs)).joined(separator: "\n"))
                .accessibilityElement(children: .combine)
                if model.inputs.count > 1 {
                    PickerButton(symbol: active?.menuSymbol ?? DeviceIcon.microphone.symbolName, isOpen: open == .microphone) {
                        open = open == .microphone ? nil : .microphone
                    }
                    .help("\(device). Click to change")
                    .accessibilityLabel("Microphone: \(device). Change")
                }
            }
            .frame(height: 32)
            if open == .microphone {
                DevicePicker(title: "Listen with", entries: model.inputs, selected: active?.uid,
                             choose: { model.select($0, as: .input); open = nil }, close: { open = nil })
            }
        }
    }

    private func tabs(of app: AppActivity) -> [String] {
        model.inputs.flatMap { model.tabs(for: app, on: $0.uid, direction: .input) }.map(\.title)
    }
}
