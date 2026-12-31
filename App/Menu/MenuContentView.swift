import AppKit
import DuckyKit
import SwiftUI

/// The menu bar popover: where the sound goes, how loud, then a row for each app with its own volume and output.
struct MenuContentView: View {
    let model: AppModel
    @State private var open: OpenPicker?
    @State private var isNaming = false
    @Environment(\.colorScheme) private var colorScheme

    /// More apps than this scroll instead of growing past the screen.
    private let mostRows = 7

    private var palette: MenuPalette { MenuPalette(isDark: colorScheme == .dark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Notices(model: model)
            OutputHeader(model: model, open: $open)
            MainVolume(model: model).padding(.top, 12)
            rows(model.playingApps).padding(.top, 16)
            if !model.inputs.isEmpty {
                Rectangle().fill(palette.well).frame(height: 1).padding(.vertical, 12)
                MicrophoneRow(model: model, open: $open)
            }
            if isNaming { SceneNameBox(model: model) { isNaming = false }.padding(.top, 10) }
            BottomRow(model: model, isNaming: $isNaming).padding(.top, 8)
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 11)
        .frame(width: 330)
        .background { Rectangle().fill(palette.panel).ignoresSafeArea() }
        .environment(\.menuPalette, palette)
        .onAppear { model.popoverDidAppear() }
        .background {
            WindowVisibility { isVisible in
                guard isVisible != model.popoverIsOpen else { return }
                if isVisible { model.popoverDidAppear() } else { model.popoverDidDisappear() }
            }
        }
        .onChange(of: model.popoverIsOpen) { _, isOpen in if !isOpen { open = nil } }
    }

    // MARK: Apps

    @ViewBuilder private func rows(_ apps: [PlayingApp]) -> some View {
        let isLong = apps.count > mostRows
        let list = VStack(spacing: 12) {
            ForEach(apps) { AppRow(item: $0, scrolls: !isLong, model: model, open: $open) }
        }
        if apps.isEmpty {
            Text("Nothing is playing")
                .font(.system(size: 13))
                .foregroundStyle(palette.soft)
                .frame(height: 32)
        } else if isLong {
            // Room for the marks that reach past a row, and half a row to show there's more.
            ScrollView { list.padding(4) }
                .padding(-4)
                .frame(height: CGFloat(mostRows) * 44 - 24)
                .scrollIndicators(.automatic)
        } else {
            list
        }
    }
}

/// Says when the menu's window is shown or hidden. `onDisappear` can't be relied on: macOS
/// often keeps the closed menu's window and only hides it.
private struct WindowVisibility: NSViewRepresentable {
    let changed: (Bool) -> Void

    func makeNSView(context: Context) -> Watcher { Watcher() }
    func updateNSView(_ view: Watcher, context: Context) { view.changed = changed }

    final class Watcher: NSView {
        var changed: ((Bool) -> Void)?
        private var visibility: NSKeyValueObservation?

        override func viewDidMoveToWindow() {
            NotificationCenter.default.removeObserver(self)
            visibility = nil
            guard let window else { return }
            // Hidden counts at once; shown counts when macOS says it's really on screen (not behind the lock screen).
            visibility = window.observe(\.isVisible) { [weak self] window, _ in
                MainActor.assumeIsolated { if !window.isVisible { self?.changed?(false) } }
            }
            NotificationCenter.default.addObserver(self, selector: #selector(occlusionChanged),
                                                   name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }

        @objc private func occlusionChanged() {
            guard let window else { return }
            changed?(window.isVisible && window.occlusionState.contains(.visible))
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
