import Foundation

/// The colour of an app's line in the menu, taken from its icon and adjusted until it reads well on the
/// menu's light or dark background. Pure: the app hands in the icon's pixels.
public struct AppTint: Hashable, Sendable {
    /// 0…1 around the colour wheel.
    public let hue: Double
    /// 0…1.
    public let saturation: Double

    public init(hue: Double, saturation: Double) {
        self.hue = hue
        self.saturation = saturation
    }

    public struct RGB: Hashable, Sendable {
        public let red, green, blue: Double

        /// Relative luminance as WCAG defines it.
        public var luminance: Double {
            func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        }
    }

    /// The icon's main colour from RGBA pixels (alpha premultiplied or not), or nil for a black, white or
    /// grey icon.
    public init?(rgba pixels: [UInt8]) {
        let binCount = 24
        var bins = [(weight: Double, x: Double, y: Double, saturation: Double)](repeating: (0, 0, 0, 0), count: binCount)
        var visible = 0
        for i in stride(from: 0, to: pixels.count - 3, by: 4) where pixels[i + 3] > 127 {
            visible += 1
            let (r, g, b) = (Double(pixels[i]) / 255, Double(pixels[i + 1]) / 255, Double(pixels[i + 2]) / 255)
            let high = max(r, g, b), chroma = high - min(r, g, b)
            guard high > 0.2, chroma / high > 0.25 else { continue }
            var sector = high == r ? (g - b) / chroma : high == g ? 2 + (b - r) / chroma : 4 + (r - g) / chroma
            if sector < 0 { sector += 6 }
            let hue = sector / 6, weight = chroma, bin = min(Int(hue * Double(binCount)), binCount - 1)
            bins[bin].weight += weight
            bins[bin].x += cos(hue * 2 * .pi) * weight
            bins[bin].y += sin(hue * 2 * .pi) * weight
            bins[bin].saturation += chroma / high * weight
        }
        // A bin counts together with its neighbours, so a colour on the edge of two isn't split.
        func weight(around i: Int) -> Double { [-1, 0, 1].reduce(0) { $0 + bins[(i + $1 + binCount) % binCount].weight } }
        guard visible > 0, let best = bins.indices.max(by: { weight(around: $0) < weight(around: $1) }),
              weight(around: best) > Double(visible) * 0.03 else { return nil }
        let near = [-1, 0, 1].map { bins[(best + $0 + binCount) % binCount] }
        let angle = atan2(near.reduce(0) { $0 + $1.y }, near.reduce(0) { $0 + $1.x }) / (2 * .pi)
        self.init(hue: angle < 0 ? angle + 1 : angle,
                  saturation: near.reduce(0) { $0 + $1.saturation } / near.reduce(0) { $0 + $1.weight })
    }

    /// For an app whose icon has no colour: always the same one for the same app.
    public static func fallback(for key: String) -> AppTint {
        let hues = [0.04, 0.11, 0.46, 0.55, 0.65, 0.77, 0.93]
        let hash = key.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        return AppTint(hue: hues[Int(hash % UInt64(hues.count))], saturation: 0.75)
    }

    /// Light enough for a dark menu, or dark enough for a light one (at least 4.5:1 on the menu's background).
    public func color(onDark: Bool) -> RGB {
        let saturation = min(max(saturation, 0.65), 0.95)
        var lightness = onDark ? 0.54 : 0.46
        var rgb = Self.rgb(hue, saturation, lightness)
        while onDark ? (rgb.luminance < 0.265 && lightness < 0.95) : (rgb.luminance > 0.165 && lightness > 0.05) {
            lightness += onDark ? 0.01 : -0.01
            rgb = Self.rgb(hue, saturation, lightness)
        }
        return rgb
    }

    private static func rgb(_ hue: Double, _ saturation: Double, _ lightness: Double) -> RGB {
        let a = saturation * min(lightness, 1 - lightness)
        func channel(_ n: Double) -> Double {
            let k = (n + hue * 12).truncatingRemainder(dividingBy: 12)
            return lightness - a * max(-1, min(k - 3, 9 - k, 1))
        }
        return RGB(red: channel(0), green: channel(8), blue: channel(4))
    }
}
