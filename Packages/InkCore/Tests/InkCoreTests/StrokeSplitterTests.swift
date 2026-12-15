import XCTest
@testable import InkCore

final class StrokeSplitterTests: XCTestCase {
    private func makeStroke(
        count: Int = 61,
        penStyle: PenStyle = .ballpoint,
        y: Double = 0
    ) -> StrokeElement {
        let points = (0..<count).map { index -> StrokePoint in
            let t = Double(index) / Double(max(count - 1, 1))
            return StrokePoint(
                x: t * 300,
                y: y,
                pressure: 0.3 + 0.6 * t,
                tiltX: 0.1,
                tiltY: -0.1,
                timestamp: t * 1.0
            )
        }
        return StrokeElement(
            points: points,
            penStyle: penStyle,
            strokeColor: "#1971c2",
            strokeWidth: 4,
            opacity: 0.9,
            seed: 42,
            groupIds: ["group-a"],
            customData: ["inkDraw": ["penStyle": "ballpoint"]]
        )
    }

    func testFullyErasedStrokeReturnsZeroPieces() {
        let stroke = makeStroke()
        let byCircle = StrokeSplitter.split(stroke: stroke, center: Point2D(x: 150, y: 0), radius: 500)
        XCTAssertTrue(byCircle.isEmpty)

        let byPath = StrokeSplitter.split(
            stroke: stroke,
            eraserPath: [Point2D(x: -50, y: 0), Point2D(x: 350, y: 0)],
            radius: 60
        )
        XCTAssertTrue(byPath.isEmpty)
    }

    func testUntouchedStrokeReturnsOriginal() {
        let stroke = makeStroke()
        let result = StrokeSplitter.split(stroke: stroke, center: Point2D(x: 150, y: 400), radius: 10)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0], stroke)
        XCTAssertEqual(result[0].id, stroke.id)
    }

    func testEndpointTrimReturnsOneTrimmedPiece() {
        let stroke = makeStroke()
        let result = StrokeSplitter.split(stroke: stroke, center: Point2D(x: 0, y: 0), radius: 10)
        XCTAssertEqual(result.count, 1)
        let piece = result[0]
        XCTAssertNotEqual(piece.id, stroke.id)
        XCTAssertEqual(piece.penStyle, stroke.penStyle)
        XCTAssertEqual(piece.strokeColor, stroke.strokeColor)
        XCTAssertEqual(piece.strokeWidth, stroke.strokeWidth)
        XCTAssertEqual(piece.opacity, stroke.opacity)
        XCTAssertEqual(piece.backgroundColor, stroke.backgroundColor)
        XCTAssertEqual(piece.seed, stroke.seed)
        XCTAssertEqual(piece.groupIds, stroke.groupIds)
        XCTAssertEqual(piece.customData, stroke.customData)
        let world = piece.worldPoints
        XCTAssertEqual(world.first!.x, 10, accuracy: 1e-9)
        XCTAssertEqual(world.last!.x, 300, accuracy: 1e-9)
        XCTAssertGreaterThanOrEqual(world.count, 2)
        XCTAssertEqual(piece.x, 10, accuracy: 1e-9)
        XCTAssertEqual(piece.width, 290, accuracy: 1e-9)
        XCTAssertEqual(piece.points.first!.x, 0, accuracy: 1e-9)
        // Pressure is preserved near the starting pressure at the cut.
        XCTAssertGreaterThanOrEqual(world.first!.pressure, 0.3)
        XCTAssertLessThanOrEqual(world.first!.pressure, 0.5)
    }

    func testMiddleCutSplitsIntoTwoPieces() {
        let stroke = makeStroke()
        let result = StrokeSplitter.split(stroke: stroke, center: Point2D(x: 150, y: 0), radius: 12)
        XCTAssertEqual(result.count, 2)
        let first = result[0]
        let second = result[1]

        let firstWorld = first.worldPoints
        let secondWorld = second.worldPoints
        XCTAssertEqual(firstWorld.first!.x, 0, accuracy: 1e-9)
        XCTAssertEqual(firstWorld.last!.x, 138, accuracy: 1e-9)
        XCTAssertEqual(secondWorld.first!.x, 162, accuracy: 1e-9)
        XCTAssertEqual(secondWorld.last!.x, 300, accuracy: 1e-9)
        XCTAssertEqual(secondWorld.first!.x - firstWorld.last!.x, 24, accuracy: 1e-9)

        for piece in result {
            XCTAssertNotEqual(piece.id, stroke.id)
            XCTAssertEqual(piece.penStyle, stroke.penStyle)
            XCTAssertEqual(piece.strokeColor, stroke.strokeColor)
            XCTAssertEqual(piece.strokeWidth, stroke.strokeWidth)
            XCTAssertEqual(piece.opacity, stroke.opacity)
            XCTAssertEqual(piece.seed, stroke.seed)
            XCTAssertEqual(piece.groupIds, stroke.groupIds)
            XCTAssertEqual(piece.customData, stroke.customData)
            XCTAssertGreaterThanOrEqual(piece.worldPoints.count, 2)
            let bounds = Rect2D.bounding(piece.worldPoints.map(\.point))
            XCTAssertEqual(piece.x, bounds.minX, accuracy: 1e-9)
            XCTAssertEqual(piece.y, bounds.minY, accuracy: 1e-9)
            XCTAssertEqual(piece.width, bounds.width, accuracy: 1e-9)
            XCTAssertEqual(piece.height, bounds.height, accuracy: 1e-9)
        }
        XCTAssertNotEqual(first.id, second.id)

        // Interpolated cut pressure lies between the neighboring sampled pressures.
        let lastPressure = firstWorld.last!.pressure
        let secondPressure = secondWorld.first!.pressure
        XCTAssertEqual(lastPressure, 0.576, accuracy: 0.02)
        XCTAssertEqual(secondPressure, 0.624, accuracy: 0.02)
    }

    func testTwoSeparateEraseLocationsSplitIntoThreePieces() {
        let stroke = makeStroke()
        let eraserPath = [
            Point2D(x: 80, y: -40),
            Point2D(x: 80, y: 40),
            Point2D(x: 220, y: 40),
            Point2D(x: 220, y: -40),
        ]
        let result = StrokeSplitter.split(stroke: stroke, eraserPath: eraserPath, radius: 10)
        XCTAssertEqual(result.count, 3)
        let pieces = result.map(\.worldPoints)
        XCTAssertEqual(pieces[0].first!.x, 0, accuracy: 1e-9)
        XCTAssertEqual(pieces[0].last!.x, 70, accuracy: 1e-9)
        XCTAssertEqual(pieces[1].first!.x, 90, accuracy: 1e-9)
        XCTAssertEqual(pieces[1].last!.x, 210, accuracy: 1e-9)
        XCTAssertEqual(pieces[2].first!.x, 230, accuracy: 1e-9)
        XCTAssertEqual(pieces[2].last!.x, 300, accuracy: 1e-9)
    }

    func testHighlighterOnlyFilter() {
        let ballpoint = makeStroke(penStyle: .ballpoint)
        let highlighter = makeStroke(penStyle: .highlighter)
        let center = Point2D(x: 150, y: 0)

        let filteredBallpoint = StrokeSplitter.split(
            stroke: ballpoint,
            center: center,
            radius: 20,
            highlighterOnly: true
        )
        XCTAssertEqual(filteredBallpoint, [ballpoint])

        let filteredHighlighter = StrokeSplitter.split(
            stroke: highlighter,
            center: center,
            radius: 20,
            highlighterOnly: true
        )
        XCTAssertEqual(filteredHighlighter.count, 2)
        XCTAssertTrue(filteredHighlighter.allSatisfy { $0.penStyle == .highlighter })

        let unfilteredBallpoint = StrokeSplitter.split(
            stroke: ballpoint,
            center: center,
            radius: 20,
            highlighterOnly: false
        )
        XCTAssertEqual(unfilteredBallpoint.count, 2)

        XCTAssertFalse(StrokeSplitter.hitTest(stroke: ballpoint, at: center, radius: 4, highlighterOnly: true))
        XCTAssertTrue(StrokeSplitter.hitTest(stroke: highlighter, at: center, radius: 4, highlighterOnly: true))
        XCTAssertTrue(StrokeSplitter.hitTest(stroke: ballpoint, at: center, radius: 4, highlighterOnly: false))
    }

    func testWholeStrokeHitTest() {
        let stroke = makeStroke()
        XCTAssertTrue(StrokeSplitter.hitTest(stroke: stroke, at: Point2D(x: 150, y: 2), radius: 3))
        XCTAssertTrue(StrokeSplitter.hitTest(stroke: stroke, at: Point2D(x: 150, y: 5), radius: 3))
        XCTAssertFalse(StrokeSplitter.hitTest(stroke: stroke, at: Point2D(x: 150, y: 20), radius: 3))
        XCTAssertFalse(StrokeSplitter.hitTest(stroke: stroke, at: Point2D(x: 400, y: 0), radius: 10))

        // Capsule path that crosses the stroke.
        XCTAssertTrue(
            StrokeSplitter.hitTest(
                stroke: stroke,
                eraserPath: [Point2D(x: 150, y: -20), Point2D(x: 150, y: 20)],
                radius: 4
            )
        )
        XCTAssertFalse(
            StrokeSplitter.hitTest(
                stroke: stroke,
                eraserPath: [Point2D(x: 150, y: 30), Point2D(x: 150, y: 60)],
                radius: 4
            )
        )
    }

    func testSinglePointStroke() {
        let dot = StrokeElement(
            points: [StrokePoint(x: 50, y: 50, pressure: 0.5)],
            penStyle: .ballpoint,
            strokeWidth: 4
        )
        XCTAssertTrue(StrokeSplitter.split(stroke: dot, center: Point2D(x: 52, y: 50), radius: 4).isEmpty)
        let untouched = StrokeSplitter.split(stroke: dot, center: Point2D(x: 70, y: 50), radius: 4)
        XCTAssertEqual(untouched, [dot])
        XCTAssertTrue(StrokeSplitter.hitTest(stroke: dot, at: Point2D(x: 52, y: 50), radius: 4))
        XCTAssertFalse(StrokeSplitter.hitTest(stroke: dot, at: Point2D(x: 90, y: 50), radius: 4))
    }

    func testCurvedStrokeSplitPreservesPressureAndTimestamps() {
        let points = (0..<81).map { index -> StrokePoint in
            let t = Double(index) / 80.0
            return StrokePoint(
                x: t * 320,
                y: sin(t * .pi * 2) * 50,
                pressure: 0.2 + 0.7 * t,
                tiltX: 0.25,
                tiltY: -0.15,
                timestamp: t * 2
            )
        }
        let stroke = StrokeElement(points: points, penStyle: .fountain, strokeWidth: 5, opacity: 1)
        let result = StrokeSplitter.split(stroke: stroke, center: Point2D(x: 160, y: 0), radius: 14)
        XCTAssertEqual(result.count, 2)
        for piece in result {
            for point in piece.worldPoints {
                XCTAssertGreaterThanOrEqual(point.pressure, 0.2 - 1e-9)
                XCTAssertLessThanOrEqual(point.pressure, 0.9 + 1e-9)
                XCTAssertEqual(point.tiltX, 0.25, accuracy: 1e-9)
                XCTAssertEqual(point.tiltY, -0.15, accuracy: 1e-9)
                XCTAssertGreaterThanOrEqual(point.timestamp, 0)
                XCTAssertLessThanOrEqual(point.timestamp, 2 + 1e-9)
            }
        }
    }
}
