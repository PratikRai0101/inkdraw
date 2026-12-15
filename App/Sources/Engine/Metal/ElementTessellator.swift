import Foundation
import simd
import InkCore
import RoughSwift

/// Converts InkCore Elements into Metal triangle vertices for the committed
/// scene and live shape previews. Handles RoughSwift shape outlines/fills,
/// stroked polylines with round caps/joins, arrowheads and frames.
enum ElementTessellator {

    // MARK: - Basic primitives

    static func color(hex: String, opacity: Double) -> SIMD4<Float> {
        StrokeTessellator.premultipliedColor(hex: hex, opacity: opacity)
    }

    static func appendTriangle(
        _ a: Point2D,
        _ b: Point2D,
        _ c: Point2D,
        color: SIMD4<Float>,
        into vertices: inout [InkVertex]
    ) {
        vertices.append(InkVertex(color: color, position: SIMD2<Float>(Float(a.x), Float(a.y))))
        vertices.append(InkVertex(color: color, position: SIMD2<Float>(Float(b.x), Float(b.y))))
        vertices.append(InkVertex(color: color, position: SIMD2<Float>(Float(c.x), Float(c.y))))
    }

    static func appendQuad(
        _ a: Point2D,
        _ b: Point2D,
        _ c: Point2D,
        _ d: Point2D,
        color: SIMD4<Float>,
        into vertices: inout [InkVertex]
    ) {
        appendTriangle(a, b, c, color: color, into: &vertices)
        appendTriangle(b, d, c, color: color, into: &vertices)
    }

    static func appendLineSegment(
        _ a: Point2D,
        _ b: Point2D,
        width: Double,
        color: SIMD4<Float>,
        into vertices: inout [InkVertex]
    ) {
        let delta = b - a
        let length = delta.length
        guard length > 1e-9, width > 0 else { return }
        let normal = Point2D(x: -delta.y / length, y: delta.x / length) * (width * 0.5)
        let a0 = a + normal
        let a1 = a - normal
        let b0 = b + normal
        let b1 = b - normal
        appendQuad(a0, b0, a1, b1, color: color, into: &vertices)
    }

    static func appendDisc(
        center: Point2D,
        radius: Double,
        color: SIMD4<Float>,
        segments: Int = 12,
        into vertices: inout [InkVertex]
    ) {
        guard radius > 1e-9 else { return }
        let count = max(6, segments)
        let first = Point2D(x: center.x + radius, y: center.y)
        var previous = first
        for index in 1...count {
            let angle = Double(index) / Double(count) * .pi * 2
            let current = Point2D(
                x: center.x + cos(angle) * radius,
                y: center.y + sin(angle) * radius
            )
            appendTriangle(center, previous, current, color: color, into: &vertices)
            previous = current
        }
    }

    /// Strokes a polyline with round joins and round caps into triangle vertices.
    static func appendPolylineStroke(
        points: [Point2D],
        closed: Bool,
        width: Double,
        color: SIMD4<Float>,
        into vertices: inout [InkVertex]
    ) {
        guard !points.isEmpty, width > 0 else { return }
        let halfWidth = width * 0.5
        if points.count == 1 {
            appendDisc(center: points[0], radius: halfWidth, color: color, into: &vertices)
            return
        }
        let cleanup = cleanPolyline(points, closed: closed)
        guard !cleanup.isEmpty else { return }
        if cleanup.count == 1 {
            appendDisc(center: cleanup[0], radius: halfWidth, color: color, into: &vertices)
            return
        }
        let segmentCount = closed ? cleanup.count : cleanup.count - 1
        let capSegments = segmentCount <= 24 ? 10 : 8
        for index in 0..<segmentCount {
            let a = cleanup[index]
            let b = cleanup[(index + 1) % cleanup.count]
            appendLineSegment(a, b, width: width, color: color, into: &vertices)
        }
        // Round joins + caps: discs at endpoints and whenever the direction turns.
        if closed {
            for point in cleanup {
                appendDisc(center: point, radius: halfWidth, color: color, segments: capSegments, into: &vertices)
            }
        } else {
            if let first = cleanup.first {
                appendDisc(center: first, radius: halfWidth, color: color, segments: capSegments, into: &vertices)
            }
            if let last = cleanup.last {
                appendDisc(center: last, radius: halfWidth, color: color, segments: capSegments, into: &vertices)
            }
            guard cleanup.count >= 3 else { return }
            for index in 1..<(cleanup.count - 1) {
                let previous = cleanup[index - 1]
                let current = cleanup[index]
                let next = cleanup[index + 1]
                let d1 = (current - previous)
                let d2 = (next - current)
                let denominator = d1.length * d2.length
                if denominator > 1e-12 {
                    let cosine = max(-1, min(1, d1.dot(d2) / denominator))
                    if cosine < 0.995 {
                        appendDisc(center: current, radius: halfWidth, color: color, segments: capSegments, into: &vertices)
                    }
                }
            }
        }
    }

    static func appendPolygonFill(
        points: [Point2D],
        color: SIMD4<Float>,
        into vertices: inout [InkVertex]
    ) {
        let triangles = StrokeTessellator.triangulate(StrokeTessellator.cleanPolygon(points))
        guard !triangles.isEmpty else { return }
        vertices.reserveCapacity(vertices.count + triangles.count * 3)
        for triangle in triangles {
            appendTriangle(triangle.0, triangle.1, triangle.2, color: color, into: &vertices)
        }
    }

    private static func cleanPolyline(_ input: [Point2D], closed: Bool) -> [Point2D] {
        var result: [Point2D] = []
        result.reserveCapacity(input.count)
        for point in input {
            if let last = result.last, last.distance(to: point) < 1e-6 { continue }
            result.append(point)
        }
        if closed, result.count >= 2, let first = result.first, let last = result.last,
           first.distance(to: last) < 1e-6
        {
            result.removeLast()
        }
        return result
    }

    // MARK: - RoughSwift bridge

    static func roughStrokeStyle(_ style: StrokeStyle) -> RoughStrokeStyle {
        switch style {
        case .solid: return .solid
        case .dashed: return .dashed
        case .dotted: return .dotted
        }
    }

    static func roughFillStyle(_ style: ShapeFillStyle) -> RoughFillStyle {
        switch style {
        case .hachure: return .hachure
        case .crossHatch: return .crossHatch
        case .solid: return .solid
        case .zigzag: return .zigzag
        }
    }

    static func roughShape(for shape: ShapeElement) -> RoughShape {
        switch shape.shapeKind {
        case .rectangle:
            return .rectangle(
                x: shape.x, y: shape.y,
                width: shape.width, height: shape.height,
                cornerRadius: shape.effectiveCornerRadius
            )
        case .diamond:
            return .diamond(x: shape.x, y: shape.y, width: shape.width, height: shape.height)
        case .ellipse:
            return .ellipse(x: shape.x, y: shape.y, width: shape.width, height: shape.height)
        case .triangle:
            return .triangle(x: shape.x, y: shape.y, width: shape.width, height: shape.height)
        case .line:
            let localPoints = ElementGeometry.localLinePoints(for: shape)
            let roughPoints = localPoints.map { RoughPoint(x: shape.x + $0.x, y: shape.y + $0.y) }
            return .linearPath(roughPoints, closed: false)
        }
    }

    static func roughOptions(
        seed: UInt32,
        roughness: Int,
        strokeWidth: Double,
        strokeStyle: StrokeStyle,
        fillStyle: ShapeFillStyle
    ) -> RoughOptions {
        RoughOptions(
            seed: seed,
            roughness: Double(max(0, roughness)),
            bowing: 1,
            strokeWidth: strokeWidth,
            strokeStyle: roughStrokeStyle(strokeStyle),
            fillStyle: roughFillStyle(fillStyle),
            hachureAngle: -41,
            hachureGap: nil
        )
    }

    // MARK: - Shapes

    static func tessellateShape(_ shape: ShapeElement) -> [InkVertex] {
        var vertices: [InkVertex] = []
        let center = Point2D(x: shape.x + shape.width * 0.5, y: shape.y + shape.height * 0.5)
        func rotate(_ point: Point2D) -> Point2D {
            shape.angle == 0 ? point : point.rotated(around: center, radians: shape.angle)
        }

        let roughShape = roughShape(for: shape)
        let options = roughOptions(
            seed: shape.seed,
            roughness: shape.roughness,
            strokeWidth: shape.strokeWidth,
            strokeStyle: shape.strokeStyle,
            fillStyle: shape.fillStyle
        )
        let opSet = RoughGenerator.generate(roughShape, options: options)

        let hasFill = shape.backgroundColor.lowercased() != "transparent" && !shape.backgroundColor.isEmpty
        if hasFill {
            let fillColor = color(hex: shape.backgroundColor, opacity: shape.opacity)
            for polygon in opSet.fillPolygons {
                let points = polygon.map { rotate(Point2D(x: $0.x, y: $0.y)) }
                appendPolygonFill(points: points, color: fillColor, into: &vertices)
            }
            for path in opSet.fillStrokes {
                let points = path.points.map { rotate(Point2D(x: $0.x, y: $0.y)) }
                appendPolylineStroke(
                    points: points,
                    closed: path.closed,
                    width: max(opSet.fillWeight, 0.5),
                    color: fillColor,
                    into: &vertices
                )
            }
        }

        let strokeColor = color(hex: shape.strokeColor, opacity: shape.opacity)
        for path in opSet.strokePaths {
            let points = path.points.map { rotate(Point2D(x: $0.x, y: $0.y)) }
            appendPolylineStroke(
                points: points,
                closed: path.closed,
                width: shape.strokeWidth,
                color: strokeColor,
                into: &vertices
            )
        }
        return vertices
    }

    // MARK: - Arrows

    static func tessellateArrow(_ arrow: ArrowElement) -> [InkVertex] {
        var vertices: [InkVertex] = []
        let localPoints = arrow.points.count >= 2
            ? arrow.points
            : [Point2D(x: 0, y: 0), Point2D(x: arrow.width, y: arrow.height)]
        let center = Point2D(x: arrow.x + arrow.width * 0.5, y: arrow.y + arrow.height * 0.5)
        func rotate(_ point: Point2D) -> Point2D {
            arrow.angle == 0 ? point : point.rotated(around: center, radians: arrow.angle)
        }
        let unrotatedWorld = localPoints.map { Point2D(x: arrow.x + $0.x, y: arrow.y + $0.y) }
        let roughPoints = unrotatedWorld.map { RoughPoint(x: $0.x, y: $0.y) }
        let base = roughOptions(
            seed: arrow.seed,
            roughness: arrow.roughness,
            strokeWidth: arrow.strokeWidth,
            strokeStyle: arrow.strokeStyle,
            fillStyle: .hachure
        )
        let opSet: RoughOpSet
        if arrow.routingStyle == .curved, roughPoints.count >= 2 {
            opSet = RoughGenerator.generate(.curve(roughPoints), options: base)
        } else {
            opSet = RoughGenerator.generate(.linearPath(roughPoints, closed: false), options: base)
        }
        let strokeColor = color(hex: arrow.strokeColor, opacity: arrow.opacity)
        for path in opSet.strokePaths {
            let points = path.points.map { rotate(Point2D(x: $0.x, y: $0.y)) }
            appendPolylineStroke(
                points: points,
                closed: path.closed,
                width: arrow.strokeWidth,
                color: strokeColor,
                into: &vertices
            )
        }

        let shaft = unrotatedWorld.map(rotate)
        if arrow.arrowheadStartStyle != .none, shaft.count >= 2 {
            let head = ArrowheadGeometry.build(
                style: arrow.arrowheadStartStyle,
                tip: shaft[0],
                tangent: (shaft[0] - shaft[1]).normalized,
                strokeWidth: arrow.strokeWidth
            )
            appendArrowhead(head, strokeColor: strokeColor, strokeWidth: arrow.strokeWidth, into: &vertices)
        }
        if arrow.arrowheadEndStyle != .none, shaft.count >= 2 {
            let head = ArrowheadGeometry.build(
                style: arrow.arrowheadEndStyle,
                tip: shaft[shaft.count - 1],
                tangent: (shaft[shaft.count - 1] - shaft[shaft.count - 2]).normalized,
                strokeWidth: arrow.strokeWidth
            )
            appendArrowhead(head, strokeColor: strokeColor, strokeWidth: arrow.strokeWidth, into: &vertices)
        }
        return vertices
    }

    static func appendArrowhead(
        _ geometry: ArrowheadGeometry.Geometry,
        strokeColor: SIMD4<Float>,
        strokeWidth: Double,
        into vertices: inout [InkVertex]
    ) {
        for line in geometry.strokes {
            appendPolylineStroke(
                points: line,
                closed: false,
                width: strokeWidth,
                color: strokeColor,
                into: &vertices
            )
        }
        for fill in geometry.fills {
            appendPolygonFill(points: fill, color: strokeColor, into: &vertices)
        }
    }

    // MARK: - Frames

    static func frameTitlePillRect(for frame: FrameElement) -> Rect2D? {
        guard let name = frame.name, !name.isEmpty else { return nil }
        let width = max(Double(name.count) * 7.2 + 18, 40)
        return Rect2D(x: frame.x, y: frame.y - 30, width: width, height: 24)
    }

    /// Vector portion of a Frame: background fill, subtle border and title pill.
    static func tessellateFrame(_ frame: FrameElement) -> [InkVertex] {
        var vertices: [InkVertex] = []
        let rect = [
            Point2D(x: frame.x, y: frame.y),
            Point2D(x: frame.x + frame.width, y: frame.y),
            Point2D(x: frame.x + frame.width, y: frame.y + frame.height),
            Point2D(x: frame.x, y: frame.y + frame.height),
        ]
        if frame.backgroundColor.lowercased() != "transparent", !frame.backgroundColor.isEmpty {
            let fill = color(hex: frame.backgroundColor, opacity: frame.opacity)
            appendPolygonFill(points: rect, color: fill, into: &vertices)
        }
        let borderHex = frame.strokeColor.lowercased() == "#1e1e1e" ? "#868e96" : frame.strokeColor
        let borderColor = color(hex: borderHex, opacity: frame.opacity * 0.75)
        appendPolylineStroke(
            points: rect,
            closed: true,
            width: max(frame.strokeWidth, 1),
            color: borderColor,
            into: &vertices
        )
        if let pill = frameTitlePillRect(for: frame) {
            let pillRect = [
                Point2D(x: pill.x, y: pill.y),
                Point2D(x: pill.x + pill.width, y: pill.y),
                Point2D(x: pill.x + pill.width, y: pill.y + pill.height),
                Point2D(x: pill.x, y: pill.y + pill.height),
            ]
            let pillColor = color(hex: borderHex, opacity: frame.opacity * 0.14)
            appendPolygonFill(points: pillRect, color: pillColor, into: &vertices)
        }
        return vertices
    }

    // MARK: - Unified vector element tessellation

    static func tessellateVector(_ element: CanvasElement) -> [InkVertex] {
        switch element {
        case .stroke(let stroke):
            return StrokeTessellator.tessellate(stroke: stroke, isComplete: true)
        case .shape(let shape):
            return tessellateShape(shape)
        case .arrow(let arrow):
            return tessellateArrow(arrow)
        case .frame(let frame):
            return tessellateFrame(frame)
        case .text, .image, .unknown:
            return []
        }
    }
}
