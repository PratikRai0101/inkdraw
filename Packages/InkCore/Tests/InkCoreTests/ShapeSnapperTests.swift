import XCTest
@testable import InkCore

final class ShapeSnapperTests: XCTestCase {

    // MARK: - Synthetic hand-drawn paths

    private func ovalPoints(cx: Double, cy: Double, rx: Double, ry: Double, count: Int = 72) -> [StrokePoint] {
        (0..<count).map { index in
            let t = Double(index) / Double(count) * .pi * 2
            let wobble = sin(t * 7) * 1.5
            return StrokePoint(
                x: cx + cos(t) * (rx + wobble),
                y: cy + sin(t) * (ry + wobble),
                pressure: 0.6,
                timestamp: Double(index) * 0.01
            )
        }
    }

    private func polylinePoints(_ vertices: [Point2D], pointsPerEdge: Int = 18, closed: Bool = true) -> [StrokePoint] {
        var result: [StrokePoint] = []
        let edgeCount = closed ? vertices.count : vertices.count - 1
        for edge in 0..<edgeCount {
            let a = vertices[edge]
            let b = vertices[(edge + 1) % vertices.count]
            for step in 0..<pointsPerEdge {
                let t = Double(step) / Double(pointsPerEdge)
                let wobble = sin((Double(edge) + t) * 5.0) * 1.1
                let point = Point2D(
                    x: a.x + (b.x - a.x) * t + wobble,
                    y: a.y + (b.y - a.y) * t - wobble * 0.5
                )
                result.append(
                    StrokePoint(
                        x: point.x,
                        y: point.y,
                        pressure: 0.5,
                        timestamp: Double(result.count) * 0.008
                    )
                )
            }
        }
        if closed {
            let a = vertices[vertices.count - 1]
            let b = vertices[0]
            for step in 0..<pointsPerEdge {
                let t = Double(step) / Double(pointsPerEdge)
                result.append(
                    StrokePoint(
                        x: a.x + (b.x - a.x) * t,
                        y: a.y + (b.y - a.y) * t,
                        pressure: 0.5,
                        timestamp: Double(result.count) * 0.008
                    )
                )
            }
        } else if let last = vertices.last {
            result.append(StrokePoint(x: last.x, y: last.y, pressure: 0.5))
        }
        return result
    }

    private func rectanglePoints() -> [StrokePoint] {
        polylinePoints([
            Point2D(x: 100, y: 80),
            Point2D(x: 320, y: 80),
            Point2D(x: 320, y: 230),
            Point2D(x: 100, y: 230),
        ])
    }

    private func ellipsePoints() -> [StrokePoint] {
        ovalPoints(cx: 250, cy: 200, rx: 130, ry: 80)
    }

    private func diamondPoints() -> [StrokePoint] {
        polylinePoints([
            Point2D(x: 260, y: 90),
            Point2D(x: 400, y: 200),
            Point2D(x: 260, y: 310),
            Point2D(x: 120, y: 200),
        ])
    }

    private func trianglePoints() -> [StrokePoint] {
        polylinePoints([
            Point2D(x: 250, y: 90),
            Point2D(x: 390, y: 280),
            Point2D(x: 110, y: 280),
        ])
    }

    private func linePoints() -> [StrokePoint] {
        (0..<40).map { index in
            let t = Double(index) / 39.0
            return StrokePoint(
                x: 40 + t * 260,
                y: 60 + t * 130 + sin(t * 9) * 1.4,
                pressure: 0.5
            )
        }
    }

    private func arrowPoints() -> [StrokePoint] {
        var points: [StrokePoint] = []
        for index in 0...24 {
            let t = Double(index) / 24.0
            points.append(StrokePoint(x: 60 + t * 240, y: 200 + sin(t * 5) * 1.1))
        }
        // Hook back down-left to form an arrowhead barb at the tip.
        for index in 1...10 {
            let t = Double(index) / 10.0
            points.append(StrokePoint(x: 300 - t * 34, y: 200 - t * 28))
        }
        return points
    }

    // MARK: - Recognition

    func testRecognizesRectangleEllipseDiamondTriangleAndLine() {
        let cases: [(String, [StrokePoint], ShapeKind)] = [
            ("rectangle", rectanglePoints(), .rectangle),
            ("ellipse", ellipsePoints(), .ellipse),
            ("diamond", diamondPoints(), .diamond),
            ("triangle", trianglePoints(), .triangle),
            ("line", linePoints(), .line),
        ]
        for (name, points, expectedKind) in cases {
            let snapped = ShapeSnapper.snap(points: points)
            guard case .shape(let shape)? = snapped else {
                XCTFail("\(name) did not snap to a ShapeElement")
                continue
            }
            XCTAssertEqual(shape.shapeKind, expectedKind, "\(name) classified incorrectly")
            XCTAssertEqual(shape.points.count, expectedKind == .line ? 2 : 0)
        }
    }

    func testRecognizeReturnsMatchingKinds() {
        XCTAssertEqual(ShapeSnapper.recognize(points: rectanglePoints().map(\.point)), .rectangle)
        XCTAssertEqual(ShapeSnapper.recognize(points: ellipsePoints().map(\.point)), .ellipse)
        XCTAssertEqual(ShapeSnapper.recognize(points: diamondPoints().map(\.point)), .diamond)
        XCTAssertEqual(ShapeSnapper.recognize(points: trianglePoints().map(\.point)), .triangle)
        XCTAssertEqual(ShapeSnapper.recognize(points: linePoints().map(\.point)), .line)
        XCTAssertEqual(ShapeSnapper.recognize(points: arrowPoints().map(\.point)), .arrow)
    }

    func testArrowHookSnapsToArrowElement() {
        let snapped = ShapeSnapper.snap(
            points: arrowPoints(),
            configuration: ShapeSnapConfiguration(strokeColor: "#e03131", strokeWidth: 3)
        )
        guard case .arrow(let arrow)? = snapped else {
            return XCTFail("Expected arrow snap")
        }
        XCTAssertEqual(arrow.arrowheadEndStyle, .arrow)
        XCTAssertEqual(arrow.arrowheadStartStyle, .none)
        XCTAssertEqual(arrow.strokeColor, "#e03131")
        XCTAssertEqual(arrow.strokeWidth, 3)
        XCTAssertEqual(arrow.x, 60, accuracy: 3)
        XCTAssertEqual(arrow.width, 240, accuracy: 4)
        XCTAssertEqual(arrow.points.count, 2)
    }

    func testBoardDefaultsToRoughnessOneAndNotebookToZero() {
        XCTAssertEqual(ShapeSnapper.defaultRoughness(for: .board), 1)
        XCTAssertEqual(ShapeSnapper.defaultRoughness(for: .notebook), 0)

        let boardConfig = ShapeSnapConfiguration(documentKind: .board)
        let notebookConfig = ShapeSnapConfiguration(documentKind: .notebook)
        guard case .shape(let boardShape)? = ShapeSnapper.snap(points: rectanglePoints(), configuration: boardConfig) else {
            return XCTFail("Board rectangle snap failed")
        }
        guard case .shape(let notebookShape)? = ShapeSnapper.snap(points: rectanglePoints(), configuration: notebookConfig) else {
            return XCTFail("Notebook rectangle snap failed")
        }
        XCTAssertEqual(boardShape.roughness, 1)
        XCTAssertEqual(notebookShape.roughness, 0)

        guard case .arrow(let boardArrow)? = ShapeSnapper.snap(points: arrowPoints(), configuration: boardConfig) else {
            return XCTFail("Board arrow snap failed")
        }
        guard case .arrow(let notebookArrow)? = ShapeSnapper.snap(points: arrowPoints(), configuration: notebookConfig) else {
            return XCTFail("Notebook arrow snap failed")
        }
        XCTAssertEqual(boardArrow.roughness, 1)
        XCTAssertEqual(notebookArrow.roughness, 0)
    }

    func testPreferArrowSnapsStraightLineIntoArrow() {
        let config = ShapeSnapConfiguration(documentKind: .board, preferArrow: true)
        guard case .arrow(let arrow)? = ShapeSnapper.snap(points: linePoints(), configuration: config) else {
            return XCTFail("Expected arrow")
        }
        XCTAssertEqual(arrow.arrowheadEndStyle, .arrow)
        XCTAssertEqual(arrow.points.count, 2)
    }

    // MARK: - Magnetic binding & routing

    private func rectangleElement(id: String = "shape-1", x: Double = 100, y: Double = 100, width: Double = 200, height: Double = 120) -> CanvasElement {
        .shape(
            ShapeElement(
                id: id,
                x: x,
                y: y,
                width: width,
                height: height,
                shapeKind: .rectangle
            )
        )
    }

    func testNearestAnchorFindsPerimeterWithinSnapRadius() {
        let shape = rectangleElement()
        let anchor = ShapeSnapper.nearestAnchor(
            to: Point2D(x: 95, y: 160),
            among: [shape],
            snapRadius: 20
        )
        XCTAssertEqual(anchor?.elementId, "shape-1")
        XCTAssertEqual(anchor?.point.x ?? 0, 100, accuracy: 1e-6)
        XCTAssertEqual(anchor?.point.y ?? 0, 160, accuracy: 1e-6)
        XCTAssertEqual(anchor?.fixedPoint.x ?? 0, 0, accuracy: 1e-6)
        XCTAssertEqual(anchor?.fixedPoint.y ?? 0, 0.5, accuracy: 1e-6)

        XCTAssertNil(
            ShapeSnapper.nearestAnchor(to: Point2D(x: 500, y: 500), among: [shape], snapRadius: 20)
        )
    }

    func testBindArrowCreatesBindingsAndUpdatesBoundElements() {
        let shape = rectangleElement()
        let arrow = ArrowElement(
            id: "arrow-1",
            x: 80,
            y: 160,
            width: 250,
            height: 0,
            points: [Point2D(x: 0, y: 0), Point2D(x: 250, y: 0)]
        )
        let result = ShapeSnapper.bindArrow(arrow, among: [shape, .arrow(arrow)], snapRadius: 30)
        XCTAssertEqual(result.arrow.startBinding?.elementId, "shape-1")
        XCTAssertEqual(result.arrow.endBinding?.elementId, "shape-1")
        XCTAssertNotNil(result.arrow.startBinding?.fixedPoint)
        XCTAssertNotNil(result.arrow.endBinding?.fixedPoint)

        guard case .shape(let updatedShape)? = result.elements.first(where: { $0.id == "shape-1" }) else {
            return XCTFail("Missing updated shape")
        }
        XCTAssertTrue(
            updatedShape.boundElements?.contains(BoundElementRef(id: "arrow-1", type: .arrow)) == true
        )
        let endpoints = ShapeSnapper.worldEndpoints(of: result.arrow)
        XCTAssertEqual(endpoints.start.x, 100, accuracy: 1e-6)
        XCTAssertEqual(endpoints.end.x, 300, accuracy: 1e-6)
        XCTAssertEqual(endpoints.start.y, 160, accuracy: 1e-6)
    }

    func testRerouteConnectedArrowsFollowsMovedAndResizedBoundShape() {
        let shape = rectangleElement()
        let arrow = ArrowElement(
            id: "arrow-1",
            x: 80,
            y: 160,
            width: 250,
            height: 0,
            points: [Point2D(x: 0, y: 0), Point2D(x: 250, y: 0)],
            arrowheadEndStyle: .arrow
        )
        let bound = ShapeSnapper.bindArrow(arrow, among: [shape, .arrow(arrow)], snapRadius: 30)
        let originalEndpoints = ShapeSnapper.worldEndpoints(of: bound.arrow)

        // Move the shape +60, +40.
        var movedShape = shape
        movedShape.x += 60
        movedShape.y += 40
        let afterMove = ShapeSnapper.rerouteConnectedArrows(in: [movedShape, .arrow(bound.arrow)])
        guard case .arrow(let movedArrow)? = afterMove.first(where: { $0.id == "arrow-1" }) else {
            return XCTFail("Missing rerouted arrow")
        }
        let movedEndpoints = ShapeSnapper.worldEndpoints(of: movedArrow)
        XCTAssertEqual(movedEndpoints.start.x, originalEndpoints.start.x + 60, accuracy: 1e-6)
        XCTAssertEqual(movedEndpoints.start.y, originalEndpoints.start.y + 40, accuracy: 1e-6)
        XCTAssertEqual(movedEndpoints.end.x, originalEndpoints.end.x + 60, accuracy: 1e-6)
        XCTAssertEqual(movedEndpoints.end.y, originalEndpoints.end.y + 40, accuracy: 1e-6)

        // Resize width +100: right-hand endpoint tracks the right edge.
        var resizedShape = movedShape
        resizedShape.width += 100
        let afterResize = ShapeSnapper.rerouteConnectedArrows(in: [resizedShape, .arrow(movedArrow)])
        guard case .arrow(let resizedArrow)? = afterResize.first(where: { $0.id == "arrow-1" }) else {
            return XCTFail("Missing resized arrow")
        }
        let resizedEndpoints = ShapeSnapper.worldEndpoints(of: resizedArrow)
        XCTAssertEqual(resizedEndpoints.start.x, movedEndpoints.start.x, accuracy: 1e-6)
        XCTAssertEqual(resizedEndpoints.end.x, movedEndpoints.end.x + 100, accuracy: 1e-6)
        XCTAssertEqual(resizedEndpoints.end.y, movedEndpoints.end.y, accuracy: 1e-6)
    }

    func testElbowedRoutingProducesOrthogonalSegments() {
        let left = rectangleElement(id: "left", x: 0, y: 0, width: 120, height: 80)
        let right = rectangleElement(id: "right", x: 400, y: 200, width: 120, height: 80)
        var arrow = ArrowElement(
            id: "elbow",
            x: 110,
            y: 40,
            width: 300,
            height: 200,
            points: [Point2D(x: 0, y: 0), Point2D(x: 300, y: 200)],
            elbowed: true
        )
        arrow.routingStyle = .elbowed
        arrow.startBinding = ArrowBinding(
            elementId: "left",
            focus: 0,
            gap: 0,
            fixedPoint: Point2D(x: 1, y: 0.5)
        )
        arrow.endBinding = ArrowBinding(
            elementId: "right",
            focus: 0,
            gap: 0,
            fixedPoint: Point2D(x: 0, y: 0.5)
        )
        let routed = ShapeSnapper.routeArrow(arrow, among: [left, right, .arrow(arrow)])
        XCTAssertGreaterThanOrEqual(routed.points.count, 4)
        for index in 0..<(routed.points.count - 1) {
            let a = routed.points[index]
            let b = routed.points[index + 1]
            let axisAligned = abs(a.x - b.x) < 1e-6 || abs(a.y - b.y) < 1e-6
            XCTAssertTrue(axisAligned, "Elbowed segment \(index) is not orthogonal: \(a) -> \(b)")
        }
        let endpoints = ShapeSnapper.worldEndpoints(of: routed)
        XCTAssertEqual(endpoints.start.x, 120, accuracy: 1e-6)
        XCTAssertEqual(endpoints.end.x, 400, accuracy: 1e-6)
    }

    func testCurvedAndSharpRoutingStyles() {
        let arrow = ArrowElement(
            id: "a",
            x: 0,
            y: 0,
            width: 160,
            height: 80,
            points: [Point2D(x: 0, y: 0), Point2D(x: 160, y: 80)]
        )
        var sharp = arrow
        sharp.routingStyle = .sharp
        let sharpRouted = ShapeSnapper.routeArrow(sharp, among: [.arrow(sharp)])
        XCTAssertEqual(sharpRouted.points.count, 2)

        var curved = arrow
        curved.routingStyle = .curved
        XCTAssertEqual(curved.routingStyle, .curved)
        let curvedRouted = ShapeSnapper.routeArrow(curved, among: [.arrow(curved)])
        XCTAssertGreaterThan(curvedRouted.points.count, 8)
        let endpoints = ShapeSnapper.worldEndpoints(of: curvedRouted)
        XCTAssertEqual(endpoints.start.x, 0, accuracy: 1e-6)
        XCTAssertEqual(endpoints.end.x, 160, accuracy: 1e-6)
        // Curve has a visible bow away from the straight chord.
        let maxDeviation = curvedRouted.points.map { point -> Double in
            let world = Point2D(x: curvedRouted.x + point.x, y: curvedRouted.y + point.y)
            return abs((world - endpoints.start).cross((endpoints.end - endpoints.start).normalized))
        }.max() ?? 0
        XCTAssertGreaterThan(maxDeviation, 3)
    }

    func testSnapTargetsNearShapePerimeter() {
        let shape = rectangleElement()
        let targets = ShapeSnapper.snapTargets(
            near: Point2D(x: 95, y: 160),
            among: [shape],
            snapRadius: 20
        )
        XCTAssertFalse(targets.isEmpty)
        XCTAssertTrue(targets.contains { abs($0.x - 100) < 1e-6 && abs($0.y - 100) < 1e-6 })
    }

    func testHoldDurationIs350ms() {
        XCTAssertEqual(ShapeSnapper.holdDuration, 0.35, accuracy: 1e-9)
    }
}
