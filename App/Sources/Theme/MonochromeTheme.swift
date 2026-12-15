import SwiftUI
import UIKit
import InkCore

/// Crisp minimalist monochrome design tokens shared by the workspace chrome
/// and the Metal backdrop shader.
enum MonochromeTheme {

    // MARK: - Adaptive colors

    /// Primary ink / text.
    static let ink = dynamic(light: UIColor(white: 0.07, alpha: 1), dark: UIColor(white: 0.96, alpha: 1))
    /// Secondary labels and idle icons.
    static let inkSecondary = dynamic(light: UIColor(white: 0.42, alpha: 1), dark: UIColor(white: 0.64, alpha: 1))
    /// Disabled controls and hints.
    static let inkTertiary = dynamic(light: UIColor(white: 0.65, alpha: 1), dark: UIColor(white: 0.42, alpha: 1))
    /// Icon color on a filled active control.
    static let invertedInk = dynamic(light: UIColor(white: 1.0, alpha: 1), dark: UIColor(white: 0.07, alpha: 1))
    /// Filled active control surface.
    static let activeInk = dynamic(light: UIColor(white: 0.07, alpha: 1), dark: UIColor(white: 0.96, alpha: 1))
    /// Subtle pressed/selected tint behind active tool rows.
    static let subtleFill = dynamic(light: UIColor(white: 0.0, alpha: 0.055), dark: UIColor(white: 1.0, alpha: 0.09))
    /// Hairline borders.
    static let hairline = dynamic(
        light: UIColor(white: 0.0, alpha: 0.09),
        dark: UIColor(white: 1.0, alpha: 0.13)
    )

    /// Floating pill surface.
    static let pillSurface = dynamic(
        light: UIColor(white: 0.99, alpha: 0.93),
        dark: UIColor(white: 0.11, alpha: 0.92)
    )
    /// Slightly raised chip fill inside pills.
    static let chipSurface = dynamic(
        light: UIColor(white: 0.0, alpha: 0.045),
        dark: UIColor(white: 1.0, alpha: 0.075)
    )

    /// Canvas background fallback behind the Metal view (matches board backdrop).
    static let canvas = dynamic(
        light: UIColor(red: 0.98, green: 0.98, blue: 0.973, alpha: 1),
        dark: UIColor(red: 0.071, green: 0.071, blue: 0.075, alpha: 1)
    )

    // MARK: - Metrics

    static let dockCornerRadius: CGFloat = 30
    static let dockHeight: CGFloat = 60
    static let dockPadding: CGFloat = 7
    static let controlSize: CGFloat = 44
    static let controlCornerRadius: CGFloat = 22
    static let quickSlotsHeight: CGFloat = 48
    static let clusterSpacing: CGFloat = 10
    static let overlayInset: CGFloat = 18
    static let pillShadowRadius: CGFloat = 20
    static let pillShadowY: CGFloat = 8
    static let pillStrokeWidth: CGFloat = 0.75

    // MARK: - Helpers

    private static func dynamic(light: UIColor, dark: UIColor) -> Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        })
    }

    /// Standard floating pill chrome: translucent fill, hairline stroke, soft elevation.
    static func pillBackground<S: InsettableShape>(_ shape: S) -> some View {
        shape
            .fill(pillSurface)
            .overlay(
                shape.strokeBorder(hairline, lineWidth: pillStrokeWidth)
            )
            .shadow(color: Color.black.opacity(0.16), radius: pillShadowRadius, x: 0, y: pillShadowY)
    }

    /// Hex string from a SwiftUI `Color`, for customizable favorite color slots.
    static func hexString(from color: Color) -> String {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 1
        let uiColor = UIColor(color)
        if uiColor.getRed(&red, green: &green, blue: &blue, alpha: &alpha) {
            return ColorMath.toHex(RGBA(r: Double(red), g: Double(green), b: Double(blue), a: Double(alpha)))
        }
        var white: CGFloat = 0
        if uiColor.getWhite(&white, alpha: &alpha) {
            return ColorMath.toHex(RGBA(r: Double(white), g: Double(white), b: Double(white), a: Double(alpha)))
        }
        return "#1e1e1e"
    }

    static func color(fromHex hex: String) -> Color {
        guard let rgba = ColorMath.parseHex(hex) else { return ink }
        return Color(.sRGB, red: rgba.r, green: rgba.g, blue: rgba.b, opacity: rgba.a)
    }

    // MARK: - GPU backdrop palettes

    struct BackdropPalette: Sendable {
        var surface: SIMD4<Float>
        var line: SIMD4<Float>
        var desk: SIMD4<Float>
    }

    static func boardPalette(isDark: Bool) -> BackdropPalette {
        if isDark {
            return BackdropPalette(
                surface: SIMD4<Float>(0.071, 0.071, 0.075, 1),
                line: SIMD4<Float>(1, 1, 1, 0.13),
                desk: SIMD4<Float>(0.071, 0.071, 0.075, 1)
            )
        }
        return BackdropPalette(
            surface: SIMD4<Float>(0.980, 0.980, 0.973, 1),
            line: SIMD4<Float>(0.07, 0.07, 0.08, 0.16),
            desk: SIMD4<Float>(0.980, 0.980, 0.973, 1)
        )
    }

    static func paperPalette(theme: PaperTheme) -> BackdropPalette {
        switch theme {
        case .light:
            return BackdropPalette(
                surface: SIMD4<Float>(0.988, 0.988, 0.976, 1),
                line: SIMD4<Float>(0.10, 0.10, 0.12, 0.13),
                desk: SIMD4<Float>(0.886, 0.886, 0.871, 1)
            )
        case .cream:
            return BackdropPalette(
                surface: SIMD4<Float>(0.969, 0.941, 0.875, 1),
                line: SIMD4<Float>(0.29, 0.25, 0.17, 0.16),
                desk: SIMD4<Float>(0.867, 0.827, 0.741, 1)
            )
        case .dark:
            return BackdropPalette(
                surface: SIMD4<Float>(0.078, 0.078, 0.086, 1),
                line: SIMD4<Float>(1, 1, 1, 0.12),
                desk: SIMD4<Float>(0.035, 0.035, 0.039, 1)
            )
        }
    }

    static func templateSpacing(for template: PaperTemplate) -> Double {
        switch template {
        case .blank: return 24
        case .ruled: return 36
        case .grid: return 28
        case .dotted: return 24
        case .cornell: return 32
        }
    }
}
