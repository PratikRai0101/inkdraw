import Foundation

/// Geometric Precision Eraser (ADR-0004).
///
/// Splits a vector Stroke against an eraser capsule (a path of discs with a
/// common radius) into zero, one, or more valid sub-strokes. Pressure, tilt,
/// timestamps, pen style, colors, width, opacity and `customData` are preserved,
/// and cut endpoints are linearly interpolated for clean joins.
public enum StrokeSplitter {

    // MARK: - Public API

    /// Splits `stroke` against an eraser capsule defined by `eraserPath` and `radius`.
    ///
    /// - Returns: `[]` when the stroke is completely erased, `[stroke]` (identical
    ///   value) when untouched or filtered out, or the surviving sub-strokes.
    public static func split(
        stroke: StrokeElement,
        eraserPath rawPath: [Point2D],
        radius: Double,
        highlighterOnly: Bool = false
    ) -> [StrokeElement] {
        if highlighterOnly && !stroke.isHighlighter {
            return [stroke]
        }
        guard radius.isFinite, radius > 0 else { return [stroke] }
        let eraserPath = normalizePath(rawPath)
        guard !eraserPath.isEmpty else { return [stroke] }

        let world = stroke.worldPoints
        guard !world.isEmpty else { return [stroke] }

        let radiusSquared = radius * radius

        if world.count == 1 {
            let inside = distanceSquaredToPath(world[0].point, path: eraserPath) <= radiusSquared + 1e-9
            return inside ? [] : [stroke]
        }

        var anyInside = false
        var runs: [[StrokePoint]] = []
        var current: [StrokePoint] = []

        func flush() {
            if current.count >= 2 {
                runs.append(current)
            }
            current = []
        }

        func appendPoint(_ point: StrokePoint) {
            if let last = current.last, last.x == point.x && last.y == point.y {
                return
            }
            current.append(point)
        }

        for index in 0..<(world.count - 1) {
            let p0 = world[index]
            let p1 = world[index + 1]
            let ts = breakpoints(a: p0.point, b: p1.point, eraserPath: eraserPath, radius: radius)

            if ts.count <= 2 {
                let midpoint = interpolate(p0, p1, 0.5)
                if pointInside(midpoint.point, path: eraserPath, radiusSquared: radiusSquared) {
                    anyInside = true
                    flush()
                } else {
                    appendPoint(p0)
                    appendPoint(p1)
                }
                continue
            }

            for breakIndex in 0..<(ts.count - 1) {
                let t0 = ts[breakIndex]
                let t1 = ts[breakIndex + 1]
                guard t1 - t0 > 1e-9 else { continue }
                let middle = interpolate(p0, p1, (t0 + t1) * 0.5)
                if pointInside(middle.point, path: eraserPath, radiusSquared: radiusSquared) {
                    anyInside = true
                    flush()
                } else {
                    appendPoint(sample(p0, p1, t0))
                    appendPoint(sample(p0, p1, t1))
                }
            }
        }

        flush()

        guard anyInside else { return [stroke] }
        guard !runs.isEmpty else { return [] }

        return runs.map { run in
            StrokeElement(
                points: run,
                penStyle: stroke.penStyle,
                strokeColor: stroke.strokeColor,
                strokeWidth: stroke.strokeWidth,
                opacity: stroke.opacity,
                backgroundColor: stroke.backgroundColor,
                roughness: stroke.roughness,
                seed: stroke.seed,
                groupIds: stroke.groupIds,
                locked: stroke.locked,
                customData: stroke.customData
            )
        }
    }

    /// Splits a stroke against a circular eraser centred at `center`.
    public static func split(
        stroke: StrokeElement,
        center: Point2D,
        radius: Double,
        highlighterOnly: Bool = false
    ) -> [StrokeElement] {
        split(
            stroke: stroke,
            eraserPath: [center],
            radius: radius,
            highlighterOnly: highlighterOnly
        )
    }

    /// Whole-stroke eraser hit test: true if the stroke's ink comes within
    /// `radius` of `point`. Accounts for half the stroke's width.
    public static func hitTest(
        stroke: StrokeElement,
        at point: Point2D,
        radius: Double,
        highlighterOnly: Bool = false
    ) -> Bool {
        hitTest(
            stroke: stroke,
            eraserPath: [point],
            radius: radius,
            highlighterOnly: highlighterOnly
        )
    }

    /// Whole-stroke eraser hit test against an eraser capsule path.
    public static func hitTest(
        stroke: StrokeElement,
        eraserPath rawPath: [Point2D],
        radius: Double,
        highlighterOnly: Bool = false
    ) -> Bool {
        if highlighterOnly && !stroke.isHighlighter {
            return false
        }
        let path = normalizePath(rawPath)
        guard !path.isEmpty else { return false }
        let world = stroke.worldPoints
        guard !world.isEmpty else { return false }

        let threshold = max(0, radius) + max(stroke.strokeWidth * 0.5, 0.5)
        let thresholdSquared = threshold * threshold

        if world.count == 1 {
            return distanceSquaredToPath(world[0].point, path: path) <= thresholdSquared
        }

        for index in 0..<(world.count - 1) {
            let a0 = world[index].point
            let a1 = world[index + 1].point
            if path.count == 1 {
                if distanceSquared(from: path[0], toSegment: a0, a1) <= thresholdSquared {
                    return true
                }
            } else {
                for pathIndex in 0..<(path.count - 1) {
                    let d2 = distanceSquared(
                        segmentA: a0, a1,
                        segmentB: path[pathIndex], path[pathIndex + 1]
                    )
                    if d2 <= thresholdSquared {
                        return true
                    }
                }
            }
        }
        return false
    }

    // MARK: - Sampling helpers

    private static func interpolate(_ a: StrokePoint, _ b: StrokePoint, _ t: Double) -> StrokePoint {
        if t <= 0 { return a }
        if t >= 1 { return b }
        return StrokePoint(
            x: a.x + (b.x - a.x) * t,
            y: a.y + (b.y - a.y) * t,
            pressure: a.pressure + (b.pressure - a.pressure) * t,
            tiltX: a.tiltX + (b.tiltX - a.tiltX) * t,
            tiltY: a.tiltY + (b.tiltY - a.tiltY) * t,
            timestamp: a.timestamp + (b.timestamp - a.timestamp) * t
        )
    }

    private static func sample(_ a: StrokePoint, _ b: StrokePoint, _ t: Double) -> StrokePoint {
        if t <= 0 { return a }
        if t >= 1 { return b }
        return interpolate(a, b, t)
    }

    private static func normalizePath(_ path: [Point2D]) -> [Point2D] {
        var result: [Point2D] = []
        result.reserveCapacity(path.count)
        for point in path {
            if let last = result.last, last.distanceSquared(to: point) < 1e-18 {
                continue
            }
            result.append(point)
        }
        return result
    }

    // MARK: - Capsule inside test

    private static func pointInside(
        _ point: Point2D,
        path: [Point2D],
        radiusSquared: Double
    ) -> Bool {
        distanceSquaredToPath(point, path: path) <= radiusSquared + 1e-9
    }

    private static func distanceSquaredToPath(_ point: Point2D, path: [Point2D]) -> Double {
        if path.count == 1 {
            return point.distanceSquared(to: path[0])
        }
        var best = Double.infinity
        for index in 0..<(path.count - 1) {
            best = min(best, distanceSquared(from: point, toSegment: path[index], path[index + 1]))
        }
        return best
    }

    private static func distanceSquared(
        from point: Point2D,
        toSegment a: Point2D,
        _ b: Point2D
    ) -> Double {
        let ab = b - a
        let lengthSquared = ab.lengthSquared
        if lengthSquared <= 1e-18 {
            return point.distanceSquared(to: a)
        }
        let t = max(0, min(1, (point - a).dot(ab) / lengthSquared))
        let projection = a + ab * t
        return point.distanceSquared(to: projection)
    }

    private static func orientation(_ a: Point2D, _ b: Point2D, _ c: Point2D) -> Double {
        (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
    }

    private static func onSegment(_ a: Point2D, _ b: Point2D, _ p: Point2D) -> Bool {
        let eps = 1e-9
        return p.x >= min(a.x, b.x) - eps
            && p.x <= max(a.x, b.x) + eps
            && p.y >= min(a.y, b.y) - eps
            && p.y <= max(a.y, b.y) + eps
    }

    private static func segmentsIntersect(
        _ a0: Point2D, _ a1: Point2D,
        _ b0: Point2D, _ b1: Point2D
    ) -> Bool {
        let eps = 1e-9
        let o1 = orientation(a0, a1, b0)
        let o2 = orientation(a0, a1, b1)
        let o3 = orientation(b0, b1, a0)
        let o4 = orientation(b0, b1, a1)

        if ((o1 > eps && o2 < -eps) || (o1 < -eps && o2 > eps))
            && ((o3 > eps && o4 < -eps) || (o3 < -eps && o4 > eps))
        {
            return true
        }
        if abs(o1) <= eps && onSegment(a0, a1, b0) { return true }
        if abs(o2) <= eps && onSegment(a0, a1, b1) { return true }
        if abs(o3) <= eps && onSegment(b0, b1, a0) { return true }
        if abs(o4) <= eps && onSegment(b0, b1, a1) { return true }
        return false
    }

    private static func distanceSquared(
        segmentA a0: Point2D, _ a1: Point2D,
        segmentB b0: Point2D, _ b1: Point2D
    ) -> Double {
        if segmentsIntersect(a0, a1, b0, b1) {
            return 0
        }
        return min(
            min(
                distanceSquared(from: a0, toSegment: b0, b1),
                distanceSquared(from: a1, toSegment: b0, b1)
            ),
            min(
                distanceSquared(from: b0, toSegment: a0, a1),
                distanceSquared(from: b1, toSegment: a0, a1)
            )
        )
    }

    // MARK: - Capsule boundary intersections with a stroke segment

    /// Collects all stroke-segment parameter values `t` where the segment
    /// crosses the boundary of the eraser capsule (union of vertex discs and
    /// offset rectangles for each eraser segment).
    private static func breakpoints(
        a: Point2D,
        b: Point2D,
        eraserPath: [Point2D],
        radius: Double
    ) -> [Double] {
        let d = b - a
        let aCoefficient = d.lengthSquared
        guard aCoefficient > 1e-18 else { return [0, 1] }

        let radiusSquared = radius * radius
        var ts: [Double] = [0, 1]
        ts.reserveCapacity(2 + eraserPath.count * 2 + max(0, eraserPath.count - 1) * 2)

        // Circle intersections with discs at every eraser sample.
        for center in eraserPath {
            let f = a - center
            let bCoefficient = 2 * f.dot(d)
            let cCoefficient = f.lengthSquared - radiusSquared
            let discriminant = bCoefficient * bCoefficient - 4 * aCoefficient * cCoefficient
            guard discriminant >= 0 else { continue }
            let sqrtDiscriminant = sqrt(discriminant)
            let inverse = 1 / (2 * aCoefficient)
            let t1 = (-bCoefficient - sqrtDiscriminant) * inverse
            let t2 = (-bCoefficient + sqrtDiscriminant) * inverse
            if t1 > 0 && t1 < 1 { ts.append(t1) }
            if t2 > 0 && t2 < 1 { ts.append(t2) }
        }

        // Crossings with the two offset edges of each eraser capsule segment.
        if eraserPath.count >= 2 {
            for index in 0..<(eraserPath.count - 1) {
                let c0 = eraserPath[index]
                let c1 = eraserPath[index + 1]
                let e = c1 - c0
                let eLength = e.length
                guard eLength > 1e-12 else { continue }
                let normal = Point2D(x: -e.y / eLength, y: e.x / eLength) * radius
                let denominator = d.cross(e)
                guard abs(denominator) > 1e-12 else { continue }
                for sign in [-1.0, 1.0] {
                    let offsetPoint = c0 + normal * sign
                    let t = (offsetPoint - a).cross(e) / denominator
                    if t > 0 && t < 1 { ts.append(t) }
                }
            }
        }

        ts.sort()
        var unique: [Double] = []
        unique.reserveCapacity(ts.count)
        for t in ts {
            if let last = unique.last, abs(t - last) <= 1e-7 {
                continue
            }
            unique.append(t)
        }
        return unique
    }
}
