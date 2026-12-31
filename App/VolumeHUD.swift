import AppKit
import SwiftUI

/// The small volume display shown when the volume keys change the monitor's volume (macOS shows its
/// own only for outputs it controls). Never takes focus or clicks, and is removed from the screen,
/// not just hidden, when done.
@MainActor
final class VolumeHUD {
    private var panel: NSPanel?
    private var hosting: NSHostingView<VolumeHUDView>?
    private var hide: Task<Void, Never>?

    func show(name: String, level: Float, muted: Bool) {
        let view = VolumeHUDView(name: name, level: Double(level), muted: muted)
        let panel = panel ?? makePanel(view)
        hosting?.rootView = view
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main {
            let area = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: area.maxX - panel.frame.width - 12, y: area.maxY - panel.frame.height - 12))
        }
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        hide?.cancel()
        hide = Task {
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            await NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                panel.animator().alphaValue = 0
            }
            guard !Task.isCancelled else { return }
            panel.orderOut(nil)
        }
    }

    private func makePanel(_ view: VolumeHUDView) -> NSPanel {
        let hosting = NSHostingView(rootView: view)
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: VolumeHUDView.size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.contentView = hosting
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        self.hosting = hosting
        self.panel = panel
        return panel
    }
}

struct VolumeHUDView: View {
    static let size = CGSize(width: 240, height: 58)
    let name: String
    let level: Double
    let muted: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(name).lineLimit(1)
                Spacer(minLength: 8)
                Text(muted ? "Muted" : "\(Int((level * 100).rounded()))%")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .font(.system(size: 12, weight: .semibold))
            HStack(spacing: 8) {
                Image(systemName: muted || level == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 11))
                    .frame(width: 16)
                Capsule().fill(.quaternary)
                    .overlay(alignment: .leading) {
                        GeometryReader { bar in
                            Capsule().fill(.primary).frame(width: bar.size.width * (muted ? 0 : level))
                        }
                    }
                    .frame(height: 5)
            }
        }
        .padding(.horizontal, 14)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
