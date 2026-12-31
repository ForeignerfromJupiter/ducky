import AppKit
import DuckyKit
import SwiftUI

/// The bottom row: the saved scenes, a button to save one, and everything else.
struct BottomRow: View {
    let model: AppModel
    @Binding var isNaming: Bool
    @Environment(\.openSettings) private var openSettings
    @Environment(\.menuPalette) private var palette

    var body: some View {
        HStack(spacing: 0) {
            scenes
            Button { isNaming.toggle() } label: {
                Image(systemName: "plus").font(.system(size: 13, weight: .medium))
            }
            .buttonStyle(QuietButtonStyle(padding: 0))
            .help("Save the output, volumes and Movie mode set now, to bring them back in one click")
            .accessibilityLabel("Save this setup as a scene")
            Spacer(minLength: 6)
            more
        }
        .foregroundStyle(palette.soft)
        .frame(height: 32)
        .padding(.trailing, -6)
        .background { shortcuts }
    }

    // MARK: Scenes

    @ViewBuilder private var scenes: some View {
        if model.scenes.isEmpty {
            Button("Save as a scene") { isNaming.toggle() }
                .buttonStyle(QuietButtonStyle())
                .font(.system(size: 13, weight: .medium))
                .padding(.leading, -9)
                .accessibilityHidden(true)
        } else {
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    HStack(spacing: 0) {
                        ForEach(model.scenes) { SceneWord(scene: $0, model: model) }
                    }
                }
                .scrollIndicators(.never)
                .scrollBounceBehavior(.basedOnSize)
                .scrollEdgeFade()
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: scenesWidth, alignment: .leading)
                .onAppear {
                    if let active = model.scenes.first(where: { model.isSceneActive($0) }) { reader.scrollTo(active.id, anchor: .center) }
                }
            }
            .padding(.leading, -9)
        }
    }

    /// As wide as the words, up to what's left beside the buttons.
    private var scenesWidth: CGFloat {
        let font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        let words = model.scenes.reduce(CGFloat(0)) { $0 + ($1.name as NSString).size(withAttributes: [.font: font]).width.rounded(.up) + 18 }
        return min(words, 228)
    }

    // MARK: More

    private var more: some View {
        let settings = model.store.settings
        return Menu {
            Toggle("Switch by Itself", isOn: Binding(get: { settings.autoSwitch }, set: { model.setAutoSwitch($0) }))
                .disabled(model.isLocked)
            Toggle("Stay on \(model.activeOutput?.displayName ?? "These Devices")", isOn: Binding(get: { model.isLocked }, set: { _ in model.toggleLock() }))
            Toggle("Lower Other Apps During Calls", isOn: Binding(get: { settings.lowerOthersDuringCalls }, set: { model.setLowerOthersDuringCalls($0) }))
            Divider()
            Button("Settings…", action: showSettings).keyboardShortcut(",", modifiers: .command)
            Button("Quit Ducky") { NSApp.terminate(nil) }.keyboardShortcut("q", modifiers: .command)
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold))
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(QuietButtonStyle(padding: 0))
        .fixedSize()
        .help("More")
        .accessibilityLabel("More")
    }

    private func showSettings() {
        NSApp.activate()
        openSettings()
    }

    /// A menu's shortcuts work only while that menu is open, so the menu bar window has its own.
    private var shortcuts: some View {
        Group {
            Button("Settings…", action: showSettings).keyboardShortcut(",", modifiers: .command)
            Button("Quit Ducky") { NSApp.terminate(nil) }.keyboardShortcut("q", modifiers: .command)
        }
        .buttonStyle(.plain)
        .opacity(0)
        .frame(width: 0, height: 0)
        .focusable(false)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct SceneWord: View {
    let scene: AudioScene
    let model: AppModel
    @Environment(\.menuPalette) private var palette

    var body: some View {
        let isOn = model.isSceneActive(scene)
        Button { model.applyScene(scene) } label: {
            Text(scene.name)
                .font(.system(size: 13, weight: isOn ? .semibold : .medium))
                .foregroundStyle(isOn ? palette.ink : palette.soft)
                .lineLimit(1)
                .fixedSize()
        }
        .buttonStyle(QuietButtonStyle(height: 26))
        .background { if isOn { Capsule().fill(palette.button) } }
        .contextMenu {
            Button("Update to Current Setup") { model.updateSceneToCurrentSetup(scene.id) }
        }
        .help(model.summary(of: scene))
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .id(scene.id)
    }
}

private extension View {
    /// Fades the side where more scenes are hidden.
    func scrollEdgeFade() -> some View { modifier(ScrollEdgeFade()) }
}

private struct ScrollEdgeFade: ViewModifier {
    private struct Edges: Equatable { var leading = false, trailing = false }
    @State private var hidden = Edges()

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Edges.self) { geometry in
                Edges(leading: geometry.contentOffset.x > 2,
                      trailing: geometry.contentSize.width - geometry.contentOffset.x - geometry.containerSize.width > 2)
            } action: { _, new in hidden = new }
            .mask {
                HStack(spacing: 0) {
                    LinearGradient(colors: [hidden.leading ? .clear : .black, .black], startPoint: .leading, endPoint: .trailing).frame(width: 22)
                    Rectangle()
                    LinearGradient(colors: [.black, hidden.trailing ? .clear : .black], startPoint: .leading, endPoint: .trailing).frame(width: 22)
                }
            }
    }
}

/// Names and saves the setup in use, saying what will be saved.
struct SceneNameBox: View {
    let model: AppModel
    let close: () -> Void
    @State private var name = ""
    @FocusState private var isFocused: Bool
    @Environment(\.menuPalette) private var palette

    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }
    private var replaces: Bool {
        model.scenes.contains { $0.name.localizedCaseInsensitiveCompare(trimmed) == .orderedSame }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            TextField("Name, like Work or Film", text: $name)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 13))
                .focused($isFocused)
                .onSubmit(save)
            Text("Saves \(model.summary(of: model.currentSetup(named: "")))")
                .font(.system(size: 11))
                .foregroundStyle(palette.soft)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button(replaces ? "Replace" : "Save", action: save).disabled(trimmed.isEmpty)
            }
            .controlSize(.small)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(palette.hover))
        .onAppear { isFocused = true }
    }

    private func save() {
        guard !trimmed.isEmpty else { return }
        model.saveScene(named: trimmed)
        close()
    }
}
