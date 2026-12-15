import XCTest
@testable import InkCore

final class ColorMathTests: XCTestCase {
    private func hueDegrees(_ color: ColorMath.RGBA) -> Double {
        let r = color.r
        let g = color.g
        let b = color.b
        let maxValue = max(r, g, b)
        let minValue = min(r, g, b)
        let delta = maxValue - minValue
        guard delta > 1e-9 else { return 0 }
        var hue: Double
        if maxValue == r {
            hue = 60 * (((g - b) / delta).truncatingRemainder(dividingBy: 6))
        } else if maxValue == g {
            hue = 60 * (((b - r) / delta) + 2)
        } else {
            hue = 60 * (((r - g) / delta) + 4)
        }
        if hue < 0 { hue += 360 }
        if hue >= 360 - 1e-6 { hue = 0 }
        return hue
    }

    func testHexRoundTrip() {
        let hexes = [
            "#000000", "#ffffff", "#1e1e1e", "#e03131", "#1971c2",
            "#2f9e44", "#ffd43b", "#800000", "#123456", "#abcdef",
        ]
        for hex in hexes {
            guard let color = ColorMath.parseHex(hex) else {
                XCTFail("Failed to parse \(hex)")
                continue
            }
            XCTAssertEqual(ColorMath.toHex(color), hex)
        }

        XCTAssertEqual(ColorMath.parseHex("#abc").map { ColorMath.toHex($0) }, "#aabbcc")
        XCTAssertEqual(ColorMath.parseHex("ABC").map { ColorMath.toHex($0) }, "#aabbcc")
        XCTAssertEqual(ColorMath.toHex(ColorMath.parseHex("#11223380")!, includeAlpha: true), "#11223380")
        XCTAssertEqual(ColorMath.parseHex("transparent"), .clear)
        XCTAssertNil(ColorMath.parseHex("#12"))
        XCTAssertNil(ColorMath.parseHex("#gggggg"))
        XCTAssertNil(ColorMath.parseHex("nope"))
        XCTAssertNil(ColorMath.parseHex(""))

        let withAlpha = ColorMath.parseHex("#ff000080")!
        XCTAssertEqual(withAlpha.a, 128.0 / 255.0, accuracy: 1e-12)
        XCTAssertEqual(ColorMath.normalizeHex("#AB")?.isEmpty, nil)
        XCTAssertEqual(ColorMath.normalizeHex("#ABC"), "#aabbcc")
        XCTAssertEqual(ColorMath.normalizeHex("transparent"), "#00000000")
    }

    func testSRGBLinearRoundTrip() {
        XCTAssertEqual(ColorMath.srgbToLinear(0), 0, accuracy: 1e-12)
        XCTAssertEqual(ColorMath.srgbToLinear(1), 1, accuracy: 1e-12)
        XCTAssertEqual(ColorMath.srgbToLinear(0.5), 0.21404114048223255, accuracy: 1e-9)
        XCTAssertEqual(ColorMath.linearToSRGB(0), 0, accuracy: 1e-12)
        XCTAssertEqual(ColorMath.linearToSRGB(1), 1, accuracy: 1e-12)

        for value in [0.0, 0.01, 0.04045, 0.1, 0.25, 0.5, 0.75, 0.9, 1.0] {
            let linear = ColorMath.srgbToLinear(value)
            XCTAssertGreaterThanOrEqual(linear, 0)
            XCTAssertLessThanOrEqual(linear, 1)
            let back = ColorMath.linearToSRGB(linear)
            XCTAssertEqual(back, value, accuracy: 1e-9)
        }

        let color = ColorMath.parseHex("#1971c2cc")!
        let roundTripped = ColorMath.linearToRGBA(ColorMath.rgbaToLinear(color))
        XCTAssertEqual(roundTripped.r, color.r, accuracy: 1e-9)
        XCTAssertEqual(roundTripped.g, color.g, accuracy: 1e-9)
        XCTAssertEqual(roundTripped.b, color.b, accuracy: 1e-9)
        XCTAssertEqual(roundTripped.a, color.a, accuracy: 1e-12)
    }

    func testExcalidrawDarkModeFilterAccuracy() {
        // #1e1e1e (canonical Excalidraw dark ink) inverts to a light gray.
        let darkInk = ColorMath.parseHex("#1e1e1e")!
        let filteredDarkInk = ColorMath.darkModeFilter(darkInk)
        XCTAssertGreaterThan(filteredDarkInk.luminance, 0.5)
        XCTAssertEqual(ColorMath.toHex(filteredDarkInk), "#d3d3d3")
        XCTAssertEqual(ColorMath.darkModeHex("#1e1e1e"), "#d3d3d3")
        XCTAssertEqual(filteredDarkInk.r, filteredDarkInk.g, accuracy: 1e-12)
        XCTAssertEqual(filteredDarkInk.g, filteredDarkInk.b, accuracy: 1e-12)

        // White inverts to a dark gray.
        let white = ColorMath.parseHex("#ffffff")!
        let filteredWhite = ColorMath.darkModeFilter(white)
        XCTAssertLessThan(filteredWhite.luminance, 0.1)
        XCTAssertEqual(ColorMath.toHex(filteredWhite), "#121212")
        XCTAssertEqual(ColorMath.darkModeHex("#ffffff"), "#121212")

        // Saturated hues are preserved.
        let blue = ColorMath.parseHex("#0000ff")!
        let filteredBlue = ColorMath.darkModeFilter(blue)
        XCTAssertGreaterThan(filteredBlue.b, filteredBlue.r)
        XCTAssertGreaterThan(filteredBlue.b, filteredBlue.g)
        XCTAssertEqual(filteredBlue.r, filteredBlue.g, accuracy: 1e-9)
        XCTAssertEqual(hueDegrees(blue), 240, accuracy: 0.01)
        XCTAssertEqual(hueDegrees(filteredBlue), 240, accuracy: 0.1)
        XCTAssertEqual(ColorMath.toHex(filteredBlue), "#ceceff")
        XCTAssertGreaterThan(filteredBlue.luminance, 0.5)

        let red = ColorMath.parseHex("#ff0000")!
        let filteredRed = ColorMath.darkModeFilter(red)
        XCTAssertGreaterThan(filteredRed.r, filteredRed.g)
        XCTAssertGreaterThan(filteredRed.r, filteredRed.b)
        XCTAssertEqual(filteredRed.g, filteredRed.b, accuracy: 1e-9)
        XCTAssertEqual(hueDegrees(red), 0, accuracy: 0.01)
        XCTAssertEqual(hueDegrees(filteredRed), 0, accuracy: 0.1)
        XCTAssertEqual(ColorMath.toHex(filteredRed), "#ff9090")

        // Alpha is preserved.
        let translucent = ColorMath.parseHex("#1971c280")!
        let filteredTranslucent = ColorMath.darkModeFilter(translucent)
        XCTAssertEqual(filteredTranslucent.a, translucent.a, accuracy: 1e-12)

        // Filter + inverse round-trip within rounding error.
        let roundTripped = ColorMath.inverseDarkModeFilter(filteredDarkInk)
        XCTAssertEqual(roundTripped.r, darkInk.r, accuracy: 0.002)
        XCTAssertEqual(roundTripped.g, darkInk.g, accuracy: 0.002)
        XCTAssertEqual(roundTripped.b, darkInk.b, accuracy: 0.002)
    }

    func testDisplayedAndCrossModeConversion() {
        // Boards display canonical colors directly in light, filtered in dark.
        let canonical = "#1e1e1e"
        XCTAssertEqual(ColorMath.displayedColor(forStoredHex: canonical, context: .boardLight), ColorMath.parseHex(canonical))
        XCTAssertEqual(ColorMath.displayedColor(forStoredHex: canonical, context: .boardDark), ColorMath.darkModeFilter(ColorMath.parseHex(canonical)!))
        // Notebooks always show stored literal colors.
        XCTAssertEqual(ColorMath.displayedColor(forStoredHex: canonical, context: .notebook(.light)), ColorMath.parseHex(canonical))
        XCTAssertEqual(ColorMath.displayedColor(forStoredHex: canonical, context: .notebook(.dark)), ColorMath.parseHex(canonical))

        // Dark board -> light notebook keeps canonical dark ink (legible on light paper).
        XCTAssertEqual(
            ColorMath.convertStoredColor(canonical, from: .boardDark, to: .notebook(.light)),
            "#1e1e1e"
        )
        // Dark board -> dark notebook maps to literal light ink.
        XCTAssertEqual(
            ColorMath.convertStoredColor(canonical, from: .boardDark, to: .notebook(.dark)),
            "#d3d3d3"
        )
        // Round-trip dark notebook literal ink -> board restores canonical dark ink.
        XCTAssertEqual(
            ColorMath.convertStoredColor("#d3d3d3", from: .notebook(.dark), to: .boardDark),
            "#1e1e1e"
        )
        XCTAssertEqual(
            ColorMath.convertStoredColor("#d3d3d3", from: .notebook(.dark), to: .boardLight),
            "#1e1e1e"
        )
        // Light notebook -> dark notebook converts literal dark ink to light ink.
        XCTAssertEqual(
            ColorMath.convertStoredColor(canonical, from: .notebook(.light), to: .notebook(.dark)),
            "#d3d3d3"
        )
        // Board -> board is identity.
        XCTAssertEqual(ColorMath.convertStoredColor("#e03131", from: .boardDark, to: .boardLight), "#e03131")
        // Alpha survives conversion.
        let convertedAlpha = ColorMath.convertStoredColor("#11223380", from: .boardLight, to: .notebook(.light))
        XCTAssertTrue(convertedAlpha.hasSuffix("80"))
        XCTAssertEqual(convertedAlpha.count, 9)
        // Invalid strings pass through untouched.
        XCTAssertEqual(ColorMath.convertStoredColor("bogus", from: .boardLight, to: .boardDark), "bogus")
    }
}
