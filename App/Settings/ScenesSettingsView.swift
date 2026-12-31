import AppKit
import DuckyKit
import SwiftUI

/// Settings › Scenes: rename, reorder, update and delete saved setups.
struct ScenesSettingsView: View {
    let model: AppModel
    @State private var deleting: AudioScene?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("A scene saves the output and its volume, plus every app's volume and Movie mode, so one click in the menu brings it all back. Set things up the way you like, then save.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if model.scenes.isEmpty {
                ContentUnavailableView("No scenes yet", systemImage: "slider.horizontal.3",
                                       description: Text("Save one below, or from Ducky's menu."))
            } else {
                List {
                    ForEach(model.scenes) { scene in
                        SceneRow(scene: scene, model: model, delete: { deleting = scene })
                    }
                    .onMove { model.store.moveScenes(fromOffsets: $0, toOffset: $1) }
                }
                .listStyle(.bordered(alternatesRowBackgrounds: true))
            }
            HStack {
                Button("Save Current Setup") { model.saveScene(named: newName) }
                Spacer()
                Text("In the Shortcuts app, “Use Scene” lets a keyboard shortcut or an automation switch scenes.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Open Shortcuts") {
                    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.shortcuts") { NSWorkspace.shared.open(url) }
                }
            }
        }
        .padding()
        .confirmationDialog("Delete “\(deleting?.name ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { scene in
            Button("Delete", role: .destructive) { model.deleteScene(scene.id) }
        } message: { _ in
            Text("Your devices and volumes stay as they are now.")
        }
    }

    /// "Scene 1", "Scene 2"…, to be renamed in the list.
    private var newName: String {
        let taken = Set(model.scenes.map { $0.name.lowercased() })
        return (1...).lazy.map { "Scene \($0)" }.first { !taken.contains($0.lowercased()) } ?? "Scene"
    }
}

private struct SceneRow: View {
    let scene: AudioScene
    let model: AppModel
    let delete: () -> Void
    @State private var name = ""
    @FocusState private var isEditing: Bool

    var body: some View {
        HStack(spacing: 10) {
            Menu {
                ForEach(AudioScene.symbols, id: \.self) { symbol in
                    Button { model.editScene(scene.id, symbol: symbol) } label: { Image(systemName: symbol) }
                }
            } label: {
                Image(systemName: scene.symbol)
            }
            .menuStyle(.borderlessButton)
            .frame(width: 44)
            .accessibilityLabel("Icon for \(scene.name)")
            VStack(alignment: .leading, spacing: 2) {
                TextField("Name", text: $name)
                    .textFieldStyle(.plain)
                    .focused($isEditing)
                    .onSubmit(rename)
                Text(model.summary(of: scene))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            if model.isSceneActive(scene) {
                Text("In use").font(.caption).foregroundStyle(.secondary)
            } else {
                Button("Use") { model.applyScene(scene) }
                Button("Update") { model.updateSceneToCurrentSetup(scene.id) }
                    .help("Replace what's saved with what's set now")
            }
            Button("Delete", systemImage: "trash", action: delete)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
        }
        .controlSize(.small)
        .padding(.vertical, 4)
        .onAppear { name = scene.name }
        .onChange(of: scene.name) { name = scene.name }
        .onChange(of: isEditing) { if !isEditing { rename() } }
    }

    private func rename() {
        model.editScene(scene.id, name: name)
        name = model.scenes.first { $0.id == scene.id }?.name ?? name
    }
}
