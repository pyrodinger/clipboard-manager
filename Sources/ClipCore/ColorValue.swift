import Foundation

/// An sRGB colour parsed from "#RGB", "#RRGGBB" or "#RRGGBBAA" (the "#" is optional),
/// with the formats, contrast and name the colour detail shows.
public struct ColorValue: Equatable, Sendable {
    /// Channels from 0 to 1.
    public let red, green, blue, alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        guard s.count == 6 || s.count == 8, s.allSatisfy(\.isHexDigit), let v = UInt64(s, radix: 16) else { return nil }
        let rgb = s.count == 8 ? v >> 8 : v
        self.init(red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255,
                  blue: Double(rgb & 0xFF) / 255, alpha: s.count == 8 ? Double(v & 0xFF) / 255 : 1)
    }

    private var bytes: [Int] { [red, green, blue].map { Int(($0 * 255).rounded()) } }

    // MARK: Formats

    public var hex: String {
        let a = alpha < 1 ? String(format: "%02X", Int((alpha * 255).rounded())) : ""
        return "#" + bytes.map { String(format: "%02X", $0) }.joined() + a
    }

    public var rgb: String { bytes.map(String.init).joined(separator: ", ") }

    public var hsl: String {
        let mx = max(red, green, blue), mn = min(red, green, blue), d = mx - mn
        let l = (mx + mn) / 2
        let s = d == 0 ? 0 : d / (1 - abs(2 * l - 1))
        var h: Double = 0
        if d != 0 {
            if mx == red { h = ((green - blue) / d).truncatingRemainder(dividingBy: 6) }
            else if mx == green { h = (blue - red) / d + 2 }
            else { h = (red - green) / d + 4 }
            h *= 60
            if h < 0 { h += 360 }
        }
        return "\(Int(h.rounded()))°, \(Int((s * 100).rounded()))%, \(Int((l * 100).rounded()))%"
    }

    /// OKLCH as "L C H", with L from 0 to 1.
    public var oklch: String {
        let (r, g, b) = (Self.linear(red), Self.linear(green), Self.linear(blue))
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let L = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        let A = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let B = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        let C = (A * A + B * B).squareRoot()
        var H = atan2(B, A) * 180 / .pi
        if H < 0 { H += 360 }
        return String(format: "%.2f %.2f %d", L, C, C < 0.005 ? 0 : Int(H.rounded()))
    }

    public var swiftUI: String {
        let f: (Double) -> String = { v in
            let s = String(format: "%.2f", v)
            return s.hasSuffix(".00") ? String(s.dropLast(3)) : (s.hasSuffix("0") ? String(s.dropLast()) : s)
        }
        let a = alpha < 1 ? ", opacity: \(f(alpha))" : ""
        return "Color(red: \(f(red)), green: \(f(green)), blue: \(f(blue))\(a))"
    }

    // MARK: Contrast

    /// WCAG relative luminance.
    public var luminance: Double {
        0.2126 * Self.linear(red) + 0.7152 * Self.linear(green) + 0.0722 * Self.linear(blue)
    }

    public func contrast(with other: ColorValue) -> Double {
        let a = luminance, b = other.luminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// The WCAG level a contrast ratio reaches for text.
    public static func grade(_ ratio: Double) -> String {
        if ratio >= 7 { return "AAA" }
        if ratio >= 4.5 { return "AA" }
        if ratio >= 3 { return "AA Large" }
        return "Fails"
    }

    public static let white = ColorValue(red: 1, green: 1, blue: 1)
    public static let black = ColorValue(red: 0, green: 0, blue: 0)

    private static func linear(_ c: Double) -> Double {
        c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    // MARK: Name

    /// The closest name from a small list, measured in OKLab so it matches what people see.
    public var name: String {
        let me = oklab
        return Self.names.min { a, b in distance(me, a.1.oklab) < distance(me, b.1.oklab) }!.0
    }

    private var oklab: (Double, Double, Double) {
        let (r, g, b) = (Self.linear(red), Self.linear(green), Self.linear(blue))
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return (0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }

    private func distance(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Double {
        let d = (a.0 - b.0, a.1 - b.1, a.2 - b.2)
        return d.0 * d.0 + d.1 * d.1 + d.2 * d.2
    }

    private static let names: [(String, ColorValue)] = [
        ("Black", "#000000"), ("Charcoal", "#36454F"), ("Gray", "#808080"), ("Silver", "#C0C0C0"), ("White", "#FFFFFF"),
        ("Red", "#E53935"), ("Crimson", "#B0103A"), ("Maroon", "#800000"), ("Coral", "#FF7F50"), ("Salmon", "#FA8072"),
        ("Orange", "#FF8C00"), ("Tangerine", "#FF6A3D"), ("Amber", "#FFBF00"), ("Gold", "#F5C542"), ("Yellow", "#FFE135"),
        ("Cream", "#FFF5D6"), ("Beige", "#E8DCC4"), ("Tan", "#D2B48C"), ("Brown", "#8B5A2B"), ("Chocolate", "#5C3317"),
        ("Lime", "#A4DE02"), ("Green", "#2E9E4F"), ("Emerald", "#17A05D"), ("Forest", "#1F5F3A"), ("Olive", "#808000"),
        ("Mint", "#98E8C1"), ("Teal", "#008080"), ("Turquoise", "#30D5C8"), ("Cyan", "#00BCD4"), ("Sky", "#87CEEB"),
        ("Azure", "#3D8BFF"), ("Blue", "#1E5BD8"), ("Navy", "#0B1F5C"), ("Cobalt", "#0047AB"), ("Indigo", "#4B3BC4"),
        ("Violet", "#7B5CFF"), ("Purple", "#7E3FA8"), ("Lavender", "#C3B1E1"), ("Plum", "#5E2750"), ("Magenta", "#D81B9C"),
        ("Pink", "#FF8FB8"), ("Rose", "#E8457A"), ("Ink", "#16161A"),
    ].map { ($0.0, ColorValue(hex: $0.1)!) }
}
