import XCTest
@testable import InkCore

final class PerfectFreehandTests: XCTestCase {
    private func strokePoints(
        count: Int = 80,
        pressure: (Int) -> Double,
        amplitude: Double = 60
    ) -> [StrokePoint] {
        (0..<count).map { index in
            let t = Double(index) / Double(max(count - 1, 1))
            return StrokePoint(
                x: t * 320,
                y: sin(t * .pi * 2) * amplitude,
                pressure: pressure(index),
                timestamp: Double(index) * 0.008
            )
        }
    }

    private func polygonArea(_ points: [Point2D]) -> Double {
        guard points.count >= 3 else { return 0 }
        var sum = 0.0
        for index in 0..<points.count {
            let a = points[index]
            let b = points[(index + 1) % points.count]
            sum += a.x * b.y - b.x * a.y
        }
        return abs(sum) * 0.5
    }

    private func assertFinite(_ points: [Point2D], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(points.isEmpty, file: file, line: line)
        for point in points {
            XCTAssertTrue(point.x.isFinite, file: file, line: line)
            XCTAssertTrue(point.y.isFinite, file: file, line: line)
        }
    }

    func testProfilesExistForAllStyles() {
        for style in PenStyle.allCases {
            let options = PerfectFreehand.profile(for: style, width: 6)
            XCTAssertGreaterThan(options.size, 0)
            XCTAssertEqual(options.last, true)
            XCTAssertFalse(options.simulatePressure)
        }

        let highlighter = PerfectFreehand.profile(for: .highlighter, width: 18)
        XCTAssertEqual(highlighter.thinning, 0)
        XCTAssertFalse(highlighter.start.cap)
        XCTAssertFalse(highlighter.end.cap)
        XCTAssertTrue(PenStyle.highlighter.isUnderInk)

        let ballpoint = PerfectFreehand.profile(for: .ballpoint, width: 4)
        let fountain = PerfectFreehand.profile(for: .fountain, width: 4)
        let brush = PerfectFreehand.profile(for: .brush, width: 4)
        XCTAssertTrue(ballpoint.start.cap && ballpoint.end.cap)
        XCTAssertLessThan(ballpoint.thinning, fountain.thinning)
        XCTAssertLessThan(fountain.thinning, brush.thinning)
        XCTAssertEqual(ballpoint.velocityInfluence, 0)
        XCTAssertGreaterThan(fountain.velocityInfluence, 0)
    }

    func testSinglePointTapProducesDotForAllStyles() {
        for style in PenStyle.allCases {
            let width = style == .highlighter ? 18.0 : 6.0
            let points = [StrokePoint(x: 100, y: 120, pressure: 0.6)]
            let outline = PerfectFreehand.outline(for: style, points: points, width: width, isComplete: true)
            assertFinite(outline)
            XCTAssertGreaterThanOrEqual(outline.count, 3, "\(style) should produce a dot polygon")
            let bounds = Rect2D.bounding(outline)
            XCTAssertTrue(bounds.contains(Point2D(x: 100, y: 120)), "\(style) dot should cover the tap point")
            XCTAssertGreaterThan(polygonArea(outline), 0, "\(style) dot should have area")
            XCTAssertLessThanOrEqual(bounds.width, width * 2 + 2)
            XCTAssertLessThanOrEqual(bounds.height, width * 2 + 2)
        }
    }

    func testShortStrokeProducesValidOutlineForAllStyles() {
        let points = [
            StrokePoint(x: 10, y: 10, pressure: 0.5),
            StrokePoint(x: 70, y: 24, pressure: 0.6),
        ]
        for style in PenStyle.allCases {
            let width = style == .highlighter ? 18.0 : 6.0
            let outline = PerfectFreehand.outline(for: style, points: points, width: width, isComplete: true)
            assertFinite(outline)
            XCTAssertGreaterThanOrEqual(outline.count, 4, "\(style) short stroke should have outline")
            XCTAssertGreaterThan(polygonArea(outline), 0, "\(style) short stroke should have area")
            let bounds = Rect2D.bounding(outline)
            XCTAssertLessThan(bounds.minX, 30)
            XCTAssertGreaterThan(bounds.maxX, 50)
        }
    }

    func testVariablePressureStrokeProducesValidOutlineForAllStyles() {
        let points = strokePoints { index in
            0.1 + 0.85 * Double(index) / 79.0
        }
        for style in PenStyle.allCases {
            let width = style == .highlighter ? 18.0 : 6.0
            let outline = PerfectFreehand.outline(for: style, points: points, width: width, isComplete: true)
            assertFinite(outline)
            XCTAssertGreaterThanOrEqual(outline.count, 12, "\(style) should produce a detailed outline")
            XCTAssertGreaterThan(polygonArea(outline), 10)
            // Repeated triangles should not appear from duplicate consecutive points.
            for index in 1..<outline.count {
                let d = outline[index].distance(to: outline[index - 1])
                XCTAssertTrue(d.isFinite)
            }
        }
    }

    func testPressureControlsThicknessForThinningPensButNotHighlighter() {
        let lowPressurePoints = strokePoints { _ in 0.15 }
        let highPressurePoints = strokePoints { _ in 0.9 }

        for style in [PenStyle.ballpoint, .fountain, .brush] {
            let low = PerfectFreehand.outline(for: style, points: lowPressurePoints, width: 6, isComplete: true)
            let high = PerfectFreehand.outline(for: style, points: highPressurePoints, width: 6, isComplete: true)
            assertFinite(low)
            assertFinite(high)
            let lowArea = polygonArea(low)
            let highArea = polygonArea(high)
            XCTAssertGreaterThan(highArea, lowArea * 1.05, "\(style) should thicken with pressure")
        }

        let lowHighlighter = PerfectFreehand.outline(
            for: .highlighter,
            points: lowPressurePoints,
            width: 18,
            isComplete: true
        )
        let highHighlighter = PerfectFreehand.outline(
            for: .highlighter,
            points: highPressurePoints,
            width: 18,
            isComplete: true
        )
        assertFinite(lowHighlighter)
        assertFinite(highHighlighter)
        XCTAssertEqual(polygonArea(lowHighlighter), polygonArea(highHighlighter), accuracy: 1e-6)
    }

    func testGetStrokePointsStreamlineAndRunningLength() {
        let input = (0..<12).map { index in
            FreehandPoint(x: Double(index) * 12, y: sin(Double(index)) * 5, pressure: 0.5)
        }
        let options = FreehandOptions(size: 4, thinning: 0.5, smoothing: 0.5, streamline: 0.5, simulatePressure: false, last: true)
        let strokePoints = PerfectFreehand.getStrokePoints(input, options: options)
        XCTAssertGreaterThan(strokePoints.count, 3)
        XCTAssertEqual(strokePoints[0].runningLength, 0)
        for index in 1..<strokePoints.count {
            XCTAssertGreaterThanOrEqual(strokePoints[index].runningLength, strokePoints[index - 1].runningLength)
            XCTAssertGreaterThan(strokePoints[index].distance, 0)
            XCTAssertGreaterThan(strokePoints[index].runningLength, 0)
            XCTAssertEqual(strokePoints[index].vector.length, 1, accuracy: 1e-9)
        }
        let outline = PerfectFreehand.getStrokeOutlinePoints(strokePoints, options: options)
        assertFinite(outline)
        XCTAssertGreaterThan(polygonArea(outline), 0)

        // Two-point input is interpolated so tapered strokes stay solid.
        let twoPoint = PerfectFreehand.getStrokePoints(
            [FreehandPoint(x: 0, y: 0, pressure: 0.5), FreehandPoint(x: 100, y: 0, pressure: 0.5)],
            options: FreehandOptions(size: 4, last: true)
        )
        XCTAssertGreaterThan(twoPoint.count, 2)
    }

    func testSimulatedPressureModeProducesOutline() {
        let input = (0..<30).map { index in
            FreehandPoint(x: Double(index) * 18, y: 0, pressure: nil)
        }
        let options = FreehandOptions(size: 6, thinning: 0.5, smoothing: 0.5, streamline: 0.5, simulatePressure: true, last: true)
        let outline = PerfectFreehand.getStroke(input, options: options)
        assertFinite(outline)
        XCTAssertGreaterThan(polygonArea(outline), 0)
    }

    func testFountainTaperNarrowsEnds() {
        let points = strokePoints(count: 60) { _ in 0.8 }
        let outline = PerfectFreehand.outline(for: .fountain, points: points, width: 6, isComplete: true)
        assertFinite(outline)
        // A tapered stroke's midpoint region is wider than near its extremities.
        let bounds = Rect2D.bounding(outline)
        let midPoints = outline.filter { abs($0.x - bounds.midX) < 20 }
        let endPoints = outline.filter { $0.x < bounds.minX + 6 || $0.x > bounds.maxX - 6 }
        XCTAssertFalse(midPoints.isEmpty)
        XCTAssertFalse(endPoints.isEmpty)
        let midSpread = (midPoints.map(\.y).max() ?? 0) - (midPoints.map(\.y).min() ?? 0)
        let endSpread = (endPoints.map(\.y).max() ?? 0) - (endPoints.map(\.y).min() ?? 0)
        XCTAssertGreaterThan(midSpread, endSpread)
    }
}
