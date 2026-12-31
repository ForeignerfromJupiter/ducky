import AppKit
import DuckyKit
import SwiftUI

/// The menu's own colours; everything else is an app's colour, taken from its icon.
struct MenuPalette {
    let isDark: Bool

    var ink: Color { isDark ? Color(hex: 0xF7F7F9) : Color(hex: 0x17181B) }
    var soft: Color { isDark ? Color(hex: 0xB3B5BE) : Color(hex: 0x565861) }
    /// On top of `ink` or `call`.
    var inverse: Color { isDark ? Color(hex: 0x17181B) : .white }
    var call: Color { isDark ? Color(hex: 0x5FE39A) : Color(hex: 0x0B6F38) }
    var mic: Color { isDark ? Color(hex: 0xFFB35C) : Color(hex: 0x944600) }
    /// The empty part of a bar, and the panel behind a choice.
    var well: Color { isDark ? .white.opacity(0.10) : Color(hex: 0x141628).opacity(0.085) }
    /// A round button at rest.
    var button: Color { isDark ? .white.opacity(0.11) : Color(hex: 0x141628).opacity(0.07) }
    /// On top of an app's colour.
    var onColor: Color { isDark ? Color(hex: 0x17181B) : .white }
    var mark: Color { isDark ? .white.opacity(0.75) : .black.opacity(0.6) }
    var solid: Color { isDark ? Color(hex: 0x23252A) : Color(hex: 0xFAFBFC) }
    var hover: Color { isDark ? .white.opacity(0.12) : Color(hex: 0x14161E).opacity(0.08) }
    var shadow: Color { isDark ? .black.opacity(0.46) : Color(hex: 0x181E2E).opacity(0.24) }

    var glass: LinearGradient {
        LinearGradient(colors: isDark ? [.white.opacity(0.17), .white.opacity(0.07)] : [.white.opacity(0.95), .white.opacity(0.55)],
                       startPoint: .top, endPoint: .bottom)
    }
    var rim: Color { isDark ? .white.opacity(0.16) : Color(hex: 0x141822).opacity(0.13) }
    /// Laid over the window's own material.
    var panel: LinearGradient {
        LinearGradient(colors: isDark ? [Color(hex: 0x2C2D33).opacity(0.88), Color(hex: 0x1E1F24).opacity(0.92)]
                                      : [Color(hex: 0xFDFDFE).opacity(0.85), Color(hex: 0xF0F1F5).opacity(0.85)],
                       startPoint: .top, endPoint: .bottom)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    init(_ rgb: AppTint.RGB) {
        self.init(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue)
    }
}

extension EnvironmentValues {
    /// True while drawing README screenshots (debug builds only set it).
    @Entry var isReadmeRender = false
    @Entry var menuPalette = MenuPalette(isDark: true)
}

/// Each app's bar colour, worked out from its icon once.
@MainActor
enum AppColors {
    /// Music's icon can be black and white; its own colour is pink.
    private static var tints: [String: AppTint] = ["com.apple.Music": AppTint(hue: 0.976, saturation: 0.95)]

    static func color(for app: AppActivity, onDark: Bool) -> Color {
        Color(tint(for: app).color(onDark: onDark))
    }

    private static func tint(for app: AppActivity) -> AppTint {
        if let known = tints[app.key] { return known }
        let tint = app.appPath.flatMap { AppTint(rgba: pixels(of: NSWorkspace.shared.icon(forFile: $0))) } ?? .fallback(for: app.key)
        tints[app.key] = tint
        return tint
    }

    private static func pixels(of icon: NSImage) -> [UInt8] {
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        var rect = CGRect(x: 0, y: 0, width: side, height: side)
        guard let image = icon.cgImage(forProposedRect: &rect, context: nil, hints: nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return [] }
        pixels.withUnsafeMutableBytes { buffer in
            CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                .draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        return pixels
    }
}

/// A small round or pill-shaped button that lights up under the pointer.
struct QuietButtonStyle: ButtonStyle {
    var padding: CGFloat = 9
    var height: CGFloat = 28

    func makeBody(configuration: Configuration) -> some View {
        HoverPill(isPressed: configuration.isPressed, padding: padding, height: height) { configuration.label }
    }
}

struct HoverPill<Label: View>: View {
    var isPressed = false
    let padding: CGFloat
    let height: CGFloat
    @ViewBuilder let label: Label
    @State private var isHovering = false
    @Environment(\.menuPalette) private var palette

    var body: some View {
        label
            .padding(.horizontal, padding)
            .frame(minWidth: height, minHeight: height, maxHeight: height)
            .background(Capsule().fill(isHovering || isPressed ? palette.hover : .clear))
            .contentShape(Capsule())
            .scaleEffect(isPressed ? 0.96 : 1)
            .onHover { isHovering = $0 }
    }
}
