import AppKit
import SwiftUI

/// A volume as a straight bar.
struct VolumeBar: View, Animatable {
    var level: Double
    let color: Color
    let height: CGFloat
    let isMuted: Bool
    /// The volume it goes back to after a call, as a small mark.
    var returnsTo: Double?
    @Environment(\.menuPalette) private var palette

    nonisolated var animatableData: Double {
        get { level }
        set { level = newValue }
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width, filled = width * min(max(level, 0), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(palette.well)
                // Nearly empty: the round end slides in from the left instead of getting squashed.
                Capsule().fill(color).frame(width: max(filled, height)).offset(x: min(filled - height, 0))
            }
            .clipShape(Capsule())
            .opacity(isMuted ? 0.4 : 1)
            .overlay(alignment: .leading) {
                if let returnsTo, abs(returnsTo - level) > 0.03 {
                    RoundedRectangle(cornerRadius: 1).fill(palette.mark).frame(width: 2, height: height + 6).offset(x: width * returnsTo - 1)
                }
            }
        }
        .frame(height: height)
    }
}

extension Animation {
    /// A volume that jumps to where it was clicked.
    static let barJump = Animation.interpolatingSpring(stiffness: 420, damping: 41)
}

/// Makes a bar a volume control: click to jump, drag, arrow keys, M to mute, two-finger scroll, VoiceOver.
struct BarControl: ViewModifier {
    let label: String
    let level: Double
    let height: CGFloat
    /// The level under the pointer while dragging, so a late answer from the device doesn't move the bar.
    @Binding var dragLevel: Double?
    /// True once the bar follows the pointer (a click springs there instead).
    @Binding var isFollowing: Bool
    let scrolls: Bool
    let set: (Double) -> Void
    var toggleMute: (() -> Void)?

    @State private var grabOffset: Double?
    @State private var width = 1.0
    @State private var usesMouse = true
    @FocusState private var isFocused: Bool
    @Environment(\.menuPalette) private var palette

    func body(content: Content) -> some View {
        content
            .overlay {
                // A thin bar is hard to hit, so the mouse gets a few points around it.
                BarMouse(pressed: press, dragged: follow, released: release, scrolled: scrolls ? { change(by: $0) } : nil)
                    .padding(.vertical, height > 10 ? -7 : -8)
            }
            .overlay {
                if isFocused, !usesMouse {
                    Capsule().strokeBorder(palette.soft, lineWidth: 1.5).padding(-4).allowsHitTesting(false)
                }
            }
            .onGeometryChange(for: Double.self) { $0.size.width } action: { width = max($0, 1) }
            .focusable()
            .focusEffectDisabled()
            .focused($isFocused)
            .onChange(of: isFocused) { _, focused in if !focused { usesMouse = false } }
            .onKeyPress(keys: [.leftArrow, .downArrow, .rightArrow, .upArrow], phases: [.down, .repeat]) { press in
                usesMouse = false
                let step = press.modifiers.contains(.shift) ? 0.01 : 0.05
                change(by: press.key == .leftArrow || press.key == .downArrow ? -step : step)
                return .handled
            }
            .onKeyPress("m") {
                guard let toggleMute else { return .ignored }
                toggleMute()
                return .handled
            }
            .accessibilityRepresentation {
                Slider(value: Binding(get: { level }, set: { set($0) }), in: 0...1) { Text(label) }
                    .accessibilityValue("\(Int((level * 100).rounded()))%")
            }
    }

    private func press(at x: Double) {
        usesMouse = true
        isFocused = true
        // Grabbing the bar's end keeps the level; anywhere else jumps there.
        let end = width * level
        grabOffset = abs(x - end) <= 7 ? x - end : 0
        if grabOffset == 0 { move(to: x) }
    }

    private func follow(to x: Double) {
        isFollowing = true
        move(to: x - (grabOffset ?? 0))
    }

    private func release() {
        grabOffset = nil
        dragLevel = nil
        isFollowing = false
    }

    private func move(to x: Double) {
        let new = (min(max(x / width, 0), 1) * 1000).rounded() / 1000
        guard new != dragLevel else { return }
        dragLevel = new
        set(new)
    }

    private func change(by step: Double) {
        set(min(max(((level + step) * 100).rounded() / 100, 0), 1))
    }
}

/// The mouse on a bar. An AppKit view, so a drag that leaves the bar keeps going, the first click in the
/// menu counts, and scrolling arrives here without watching every event. Right-clicks go on to the menu below.
private struct BarMouse: NSViewRepresentable {
    let pressed: (Double) -> Void
    let dragged: (Double) -> Void
    let released: () -> Void
    /// Nil in a long list, where scrolling moves the list.
    let scrolled: ((Double) -> Void)?

    func makeNSView(context: Context) -> Pad { Pad() }
    func updateNSView(_ view: Pad, context: Context) { view.bar = self }

    final class Pad: NSView {
        var bar: BarMouse?
        private var start: Double?
        private var isDragging = false
        private var collected = 0.0

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func isAccessibilityElement() -> Bool { false }

        override func hitTest(_ point: NSPoint) -> NSView? {
            if let event = NSApp.currentEvent,
               event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) { return nil }
            return super.hitTest(point)
        }

        private func x(_ event: NSEvent) -> Double { convert(event.locationInWindow, from: nil).x }

        override func mouseDown(with event: NSEvent) {
            start = x(event)
            isDragging = false
            bar?.pressed(x(event))
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start else { return }
            // A click that trembles isn't a drag.
            guard isDragging || abs(x(event) - start) > 2 else { return }
            isDragging = true
            bar?.dragged(x(event))
        }

        override func mouseUp(with event: NSEvent) {
            guard start != nil else { return }
            start = nil
            bar?.released()
        }

        /// Up or right is louder, whichever way the user scrolls. Whole percents add up, so slow scrolling counts.
        override func scrollWheel(with event: NSEvent) {
            guard let scrolled = bar?.scrolled else { return super.scrollWheel(with: event) }
            guard event.momentumPhase.isEmpty else { return }
            if event.phase == .began { collected = 0 }
            let natural: Double = event.isDirectionInvertedFromDevice ? 1 : -1
            let distance = (event.scrollingDeltaX - event.scrollingDeltaY) * natural
            collected += event.hasPreciseScrollingDeltas ? distance / 300 : distance / 40
            let step = (collected * 100).rounded(.towardZero) / 100
            guard step != 0 else { return }
            collected -= step
            scrolled(step)
        }
    }
}
