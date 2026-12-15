import XCTest
@testable import RoughSwift

final class RoughSwiftTests: XCTestCase {

    // MARK: - Helpers

    private func distanceToSegment(_ p: RoughPoint, _ a: RoughPoint, _ b: RoughPoint) -> Double {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lengthSq = dx * dx + dy * dy
        if lengthSq <= 1e-12 {
            return p.distance(to: a)
        }
        var t = ((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSq
        t = min(max(t, 0), 1)
        return p.distance(to: RoughPoint(x: a.x + dx * t, y: a.y + dy * t))
    }

    private func distanceToPolygon(_ p: RoughPoint, _ polygon: [RoughPoint]) -> Double {
        var best = Double.greatestFiniteMagnitude
        for index in 0..<polygon.count {
            let a = polygon[index]
            let b = polygon[(index + 1) % polygon.count]
            best = min(best, distanceToSegment(p, a, b))
        }
        return best
    }

    private func pointInPolygon(_ p: RoughPoint, _ polygon: [RoughPoint]) -> Bool {
        var inside = false
        var j = polygon.count - 1
        for i in 0..<polygon.count {
            let a = polygon[i]
            let b = polygon[j]
            if (a.y > p.y) != (b.y > p.y) {
                let x = (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x
                if p.x < x { inside.toggle() }
            }
            j = i
        }
        return inside
    }

    private func allPathPoints(_ opSet: RoughOpSet) -> [RoughPoint] {
        opSet.strokePaths.flatMap(\.points) + opSet.fillStrokes.flatMap(\.points)
    }

    // MARK: - PRNG determinism

    func testParkMillerPRNGMatchesReferenceFormula() {
        var random = RoughRandom(seed: 12345)
        var seed: UInt64 = 12345
        for _ in 0..<32 {
            seed = (seed * 48271) % 2147483647
            let expected = Double(seed) / 2147483647.0
            XCTAssertEqual(random.next(), expected, accuracy: 1e-15)
        }
        XCTAssertEqual(RoughRandom(seed: 0), RoughRandom(seed: 0))
        XCTAssertNotEqual(RoughRandom(seed: 1), RoughRandom(seed: 2))
    }

    func testSameSeedProducesByteForByteIdenticalGeometry() throws {
        let options = RoughOptions(seed: 4242, roughness: 1.5, fillStyle: .hachure)
        let shapes: [RoughShape] = [
            .rectangle(x: 0, y: 0, width: 240, height: 140),
            .rectangle(x: 0, y: 0, width: 240, height: 140, cornerRadius: 24),
            .diamond(x: 0, y: 0, width: 180, height: 120),
            .ellipse(x: 0, y: 0, width: 200, height: 110),
            .triangle(x: 0, y: 0, width: 160, height: 130),
            .line(x1: 0, y1: 0, x2: 180, y2: 90),
            .linearPath([RoughPoint(x: 0, y: 0), RoughPoint(x: 80, y: 40), RoughPoint(x: 150, y: 10)]),
            .curve([RoughPoint(x: 0, y: 0), RoughPoint(x: 60, y: 70), RoughPoint(x: 140, y: 20)]),
        ]
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        for shape in shapes {
            let first = RoughGenerator.generate(shape, options: options)
            let second = RoughGenerator.generate(shape, options: options)
            let firstData = try encoder.encode(first)
            let secondData = try encoder.encode(second)
            XCTAssertEqual(firstData, secondData, "Same seed must produce identical bytes for \(shape)")
            XCTAssertFalse(first.isEmpty)
        }
    }

    func testDifferentSeedsProduceDifferentWobble() throws {
        let shape = RoughShape.rectangle(x: 0, y: 0, width: 200, height: 120)
        let a = RoughGenerator.generate(shape, options: RoughOptions(seed: 111, roughness: 1))
        let b = RoughGenerator.generate(shape, options: RoughOptions(seed: 222, roughness: 1))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        XCTAssertNotEqual(try encoder.encode(a), try encoder.encode(b))
    }

    // MARK: - Roughness levels

    func testRoughnessZeroMatchesCleanGeometry() {
        let options = RoughOptions(seed: 5, roughness: 0, fillStyle: .hachure)
        let rect = RoughGenerator.rectangle(x: 10, y: 20, width: 120, height: 80, options: options)
        XCTAssertEqual(rect.strokePaths.count, 1)
        let corners = rect.strokePaths[0].points
        XCTAssertEqual(corners.count, 4)
        XCTAssertEqual(corners[0], RoughPoint(x: 10, y: 20))
        XCTAssertEqual(corners[1], RoughPoint(x: 130, y: 20))
        XCTAssertEqual(corners[2], RoughPoint(x: 130, y: 100))
        XCTAssertEqual(corners[3], RoughPoint(x: 10, y: 100))

        let line = RoughGenerator.line(x1: 0, y1: 0, x2: 100, y2: 50, options: options)
        XCTAssertEqual(line.strokePaths.count, 1)
        XCTAssertEqual(line.strokePaths[0].points, [RoughPoint(x: 0, y: 0), RoughPoint(x: 100, y: 50)])

        let ellipse = RoughGenerator.ellipse(x: 0, y: 0, width: 100, height: 60, options: options)
        XCTAssertEqual(ellipse.strokePaths.count, 1)
        for point in ellipse.strokePaths[0].points {
            let nx = (point.x - 50) / 50
            let ny = (point.y - 30) / 30
            XCTAssertEqual(nx * nx + ny * ny, 1, accuracy: 0.01)
        }
    }

    func testRoughnessOneAndTwoIncreaseDeviationFromCleanShape() {
        let cleanPolygon = RoughGenerator.cleanPolygons(
            for: .rectangle(x: 0, y: 0, width: 220, height: 130)
        )[0]
        func maxDeviation(roughness: Double) -> Double {
            let options = RoughOptions(seed: 909, roughness: roughness, disableMultiStroke: true)
            let opSet = RoughGenerator.rectangle(x: 0, y: 0, width: 220, height: 130, options: options)
            var maxDeviation = 0.0
            for point in opSet.strokePaths.flatMap(\.points) {
                maxDeviation = max(maxDeviation, distanceToPolygon(point, cleanPolygon))
            }
            return maxDeviation
        }
        let clean = maxDeviation(roughness: 0)
        let rough = maxDeviation(roughness: 1)
        let cartoon = maxDeviation(roughness: 2)
        XCTAssertEqual(clean, 0, accuracy: 1e-9)
        XCTAssertGreaterThan(rough, 0.3)
        XCTAssertGreaterThan(cartoon, rough * 1.5, "roughness 2 should wobble noticeably more than roughness 1")
    }

    func testMultiStrokeAddsSecondPassWhenEnabled() {
        let shape = RoughShape.rectangle(x: 0, y: 0, width: 120, height: 80)
        let multi = RoughGenerator.generate(shape, options: RoughOptions(seed: 9, roughness: 1))
        let single = RoughGenerator.generate(
            shape,
            options: RoughOptions(seed: 9, roughness: 1, disableMultiStroke: true)
        )
        XCTAssertGreaterThan(multi.strokePaths.count, single.strokePaths.count)
        XCTAssertEqual(single.strokePaths.count, 4, "one stroke per edge when multi-stroke is disabled")
    }

    // MARK: - Shapes

    func testRoundedRectangleHasArcPointsAndStaysWithinBounds() {
        let opSet = RoughGenerator.rectangle(
            x: 0, y: 0, width: 200, height: 100, cornerRadius: 24,
            options: RoughOptions(seed: 3, roughness: 0, fillStyle: .solid)
        )
        XCTAssertGreaterThan(opSet.strokePaths[0].points.count, 4)
        XCTAssertEqual(opSet.fillPolygons.count, 1)
        for point in opSet.strokePaths[0].points + opSet.fillPolygons[0] {
            XCTAssertGreaterThanOrEqual(point.x, -0.001)
            XCTAssertLessThanOrEqual(point.x, 200.001)
            XCTAssertGreaterThanOrEqual(point.y, -0.001)
            XCTAssertLessThanOrEqual(point.y, 100.001)
        }
        // Corners of the bounding box are clipped away by the rounded corner.
        let polygon = opSet.fillPolygons[0]
        XCTAssertGreaterThan(distanceToPolygon(RoughPoint(x: 0, y: 0), polygon), 5)
    }

    func testLineLinearPathAndCurveGenerators() {
        let options = RoughOptions(seed: 42, roughness: 0)
        let line = RoughGenerator.line(x1: 0, y1: 0, x2: 50, y2: 50, options: options)
        XCTAssertEqual(line.strokePaths.count, 1)
        XCTAssertEqual(line.strokePaths[0].points.count, 2)

        let points = [RoughPoint(x: 0, y: 0), RoughPoint(x: 40, y: 10), RoughPoint(x: 90, y: 60)]
        let linear = RoughGenerator.linearPath(points, options: options)
        XCTAssertEqual(linear.strokePaths[0].points, points)

        let curve = RoughGenerator.curve(points, options: options)
        XCTAssertEqual(curve.strokePaths.count, 1)
        XCTAssertGreaterThan(curve.strokePaths[0].points.count, points.count)
        XCTAssertEqual(curve.strokePaths[0].points.first, points.first)
        XCTAssertEqual(curve.strokePaths[0].points.last, points.last)
    }

    func testDashedAndDottedStrokeStylesSplitGeometry() {
        let shape = RoughShape.rectangle(x: 0, y: 0, width: 220, height: 120)
        let solid = RoughGenerator.generate(
            shape, options: RoughOptions(seed: 12, roughness: 0, strokeWidth: 4, strokeStyle: .solid)
        )
        let dashed = RoughGenerator.generate(
            shape, options: RoughOptions(seed: 12, roughness: 0, strokeWidth: 4, strokeStyle: .dashed)
        )
        let dotted = RoughGenerator.generate(
            shape, options: RoughOptions(seed: 12, roughness: 0, strokeWidth: 4, strokeStyle: .dotted)
        )
        XCTAssertEqual(solid.strokePaths.count, 1)
        XCTAssertGreaterThan(dashed.strokePaths.count, 6)
        XCTAssertGreaterThan(dotted.strokePaths.count, dashed.strokePaths.count)
        for path in dashed.strokePaths + dotted.strokePaths {
            XCTAssertGreaterThanOrEqual(path.points.count, 2)
        }
    }

    // MARK: - Fills

    private func assertFillInside(
        _ opSet: RoughOpSet,
        polygon: [RoughPoint],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let tolerance = 2.5
        for point in opSet.fillStrokes.flatMap(\.points) {
            let inside = pointInPolygon(point, polygon)
                || distanceToPolygon(point, polygon) <= tolerance
            XCTAssertTrue(inside, "fill point \(point) leaked outside shape polygon", file: file, line: line)
        }
        for solidPolygon in opSet.fillPolygons {
            for point in solidPolygon {
                let inside = pointInPolygon(point, polygon)
                    || distanceToPolygon(point, polygon) <= tolerance
                XCTAssertTrue(inside, "solid fill point \(point) leaked outside shape", file: file, line: line)
            }
        }
    }

    func testAllFourFillStylesForRectangleEllipseAndDiamond() {
        let shapes: [(String, RoughShape, [(x: Double, y: Double, w: Double, h: Double)])] = [
            (
                "rectangle",
                .rectangle(x: 0, y: 0, width: 200, height: 120),
                []
            ),
            (
                "ellipse",
                .ellipse(x: 0, y: 0, width: 200, height: 120),
                []
            ),
            (
                "diamond",
                .diamond(x: 0, y: 0, width: 200, height: 120),
                []
            ),
        ]

        for (name, shape, _) in shapes {
            let cleanPolygon = RoughGenerator.cleanPolygons(for: shape)[0]
            for fillStyle in RoughFillStyle.allCases {
                let options = RoughOptions(
                    seed: 314,
                    roughness: 1,
                    strokeWidth: 2,
                    fillStyle: fillStyle,
                    hachureGap: 9
                )
                let opSet = RoughGenerator.generate(shape, options: options)
                XCTAssertFalse(opSet.strokePaths.isEmpty, "\(name) missing outline")

                switch fillStyle {
                case .solid:
                    XCTAssertEqual(opSet.fillPolygons.count, 1, "\(name) solid fill")
                    XCTAssertTrue(opSet.fillStrokes.isEmpty, "\(name) solid fill should not emit hatching")
                case .hachure:
                    XCTAssertTrue(opSet.fillPolygons.isEmpty)
                    XCTAssertGreaterThan(opSet.fillStrokes.count, 3, "\(name) hachure lines")
                case .crossHatch:
                    XCTAssertTrue(opSet.fillPolygons.isEmpty)
                    let hachureOnly = RoughGenerator.generate(
                        shape,
                        options: RoughOptions(seed: 314, roughness: 1, strokeWidth: 2, fillStyle: .hachure, hachureGap: 9)
                    )
                    XCTAssertGreaterThan(
                        opSet.fillStrokes.count,
                        hachureOnly.fillStrokes.count,
                        "\(name) cross-hatch should add a second direction"
                    )
                case .zigzag:
                    XCTAssertTrue(opSet.fillPolygons.isEmpty)
                    XCTAssertGreaterThan(opSet.fillStrokes.count, 3, "\(name) zigzag segments")
                }

                assertFillInside(opSet, polygon: cleanPolygon)
                XCTAssertEqual(opSet.fillWeight, 1, accuracy: 1e-9)
            }
        }
    }

    func testFillDeterminismIsSeedDependent() throws {
        let shape = RoughShape.ellipse(x: 0, y: 0, width: 180, height: 100)
        let a = RoughGenerator.generate(shape, options: RoughOptions(seed: 7, fillStyle: .zigzag))
        let b = RoughGenerator.generate(shape, options: RoughOptions(seed: 7, fillStyle: .zigzag))
        let c = RoughGenerator.generate(shape, options: RoughOptions(seed: 8, fillStyle: .zigzag))
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a.fillStrokes, c.fillStrokes)
    }
}
