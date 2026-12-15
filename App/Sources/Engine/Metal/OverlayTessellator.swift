import Foundation
import simd
import InkCore

/// Builds the live overlay pass rendered on top of committed layers: selection
/// box + resize/rotation handles, marquee & lasso paths, magnetic snap target
/// dots, M2 hover cursor ring, and the fading GPU laser pointer trail.
@MainActor
enum OverlayTessellator {

    static func tessellate(
        viewModel: CanvasViewModel,
        zoom: Double,
        now: TimeInterval
    ) -> [InkVertex] {
        var vertices: [InkVertex] = []
        let z = max(zoom, 0.0001)
        let dark = viewModel.isDarkBackdrop
        let inkHex = dark ? "#f1f3f5" : "#1e1e1e"
        let accentHex = dark ? "#91a7ff" : "#4c6ef5"
        let handleFillHex = "#ffffff"
        let laserHex = "#ff2d55"

        func px(_ screenPoints: Double) -> Double { screenPoints / z }

        // MARK: Selection box + handles + rotation handle

        if viewModel.textEditing == nil, let bounds = viewModel.selectionBounds {
            let accent = ElementTessellator.color(hex: accentHex, opacity: 0.95)
            let lineColor = ElementTessellator.color(hex: accentHex, opacity: 0.85)
            let rect = [
                Point2D(x: bounds.minX, y: bounds.minY),
                Point2D(x: bounds.maxX, y: bounds.minY),
                Point2D(x: bounds.maxX, y: bounds.maxY),
                Point2D(x: bounds.minX, y: bounds.maxY),
            ]
            ElementTessellator.appendPolylineStroke(
                points: rect,
                closed: true,
                width: px(1.5),
                color: accent,
                into: &vertices
            )

            let handleSize = px(9)
            let handleHalf = handleSize * 0.5
            let handleFill = ElementTessellator.color(hex: handleFillHex, opacity: 1)
            if !viewModel.selectedElementsLocked {
            for position in SelectionEngine.handlePositions(for: bounds).values {
                let square = [
                    Point2D(x: position.x - handleHalf, y: position.y - handleHalf),
                    Point2D(x: position.x + handleHalf, y: position.y - handleHalf),
                    Point2D(x: position.x + handleHalf, y: position.y + handleHalf),
                    Point2D(x: position.x - handleHalf, y: position.y + handleHalf),
                ]
                ElementTessellator.appendPolygonFill(points: square, color: handleFill, into: &vertices)
                ElementTessellator.appendPolylineStroke(
                    points: square,
                    closed: true,
                    width: px(1.5),
                    color: lineColor,
                    into: &vertices
                )
            }

            let rotationPosition = SelectionEngine.rotationHandlePosition(for: bounds, offset: px(30))
            let topCenter = Point2D(x: bounds.midX, y: bounds.minY)
            ElementTessellator.appendPolylineStroke(
                points: [topCenter, rotationPosition],
                closed: false,
                width: px(1.5),
                color: lineColor,
                into: &vertices
            )
            ElementTessellator.appendDisc(
                center: rotationPosition,
                radius: px(6),
                color: lineColor,
                segments: 16,
                into: &vertices
            )
            ElementTessellator.appendDisc(
                center: rotationPosition,
                radius: px(4),
                color: handleFill,
                segments: 16,
                into: &vertices
            )
            }
        }

        // MARK: Box marquee

        if let marquee = viewModel.marqueeRect {
            let normalized = normalizeRect(marquee)
            if normalized.width > 0 || normalized.height > 0 {
                let fill = ElementTessellator.color(hex: accentHex, opacity: 0.09)
                let rect = [
                    Point2D(x: normalized.minX, y: normalized.minY),
                    Point2D(x: normalized.maxX, y: normalized.minY),
                    Point2D(x: normalized.maxX, y: normalized.maxY),
                    Point2D(x: normalized.minX, y: normalized.maxY),
                ]
                ElementTessellator.appendPolygonFill(points: rect, color: fill, into: &vertices)
                appendDashedPolyline(
                    rect,
                    closed: true,
                    width: px(1.25),
                    dash: px(6),
                    gap: px(4),
                    color: ElementTessellator.color(hex: accentHex, opacity: 0.9),
                    into: &vertices
                )
            }
        }

        // MARK: PDF text selection highlight

        if !viewModel.pdfSelectionRects.isEmpty {
            let selectionFill = ElementTessellator.color(hex: accentHex, opacity: 0.26)
            for rect in viewModel.pdfSelectionRects {
                let corners = [
                    Point2D(x: rect.minX, y: rect.minY),
                    Point2D(x: rect.maxX, y: rect.minY),
                    Point2D(x: rect.maxX, y: rect.maxY),
                    Point2D(x: rect.minX, y: rect.maxY),
                ]
                ElementTessellator.appendPolygonFill(points: corners, color: selectionFill, into: &vertices)
            }
        }

        // MARK: Freeform lasso path

        if viewModel.lassoPath.count >= 2 {
            appendDashedPolyline(
                viewModel.lassoPath,
                closed: false,
                width: px(1.5),
                dash: px(6),
                gap: px(4),
                color: ElementTessellator.color(hex: accentHex, opacity: 0.9),
                into: &vertices
            )
        }

        // MARK: Magnetic snap target dots

        if !viewModel.snapTargets.isEmpty {
            let halo = ElementTessellator.color(hex: accentHex, opacity: 0.28)
            let dot = ElementTessellator.color(hex: accentHex, opacity: 1)
            for target in viewModel.snapTargets {
                ElementTessellator.appendDisc(
                    center: target,
                    radius: px(6.5),
                    color: halo,
                    segments: 14,
                    into: &vertices
                )
                ElementTessellator.appendDisc(
                    center: target,
                    radius: px(3.5),
                    color: dot,
                    segments: 14,
                    into: &vertices
                )
            }
        }

        // MARK: M2 Apple Pencil hover cursor ring

        if let hover = viewModel.hoverState {
            let worldRadius = hover.radiusScreen / z
            let ringColor = ElementTessellator.color(hex: inkHex, opacity: 0.85)
            switch hover.tool {
            case .pen, .highlighter, .eraser:
                let radius = max(worldRadius, px(4))
                appendCircle(
                    center: hover.worldPoint,
                    radius: radius,
                    width: px(1.5),
                    color: ringColor,
                    into: &vertices
                )
                let dotColor = ElementTessellator.color(hex: inkHex, opacity: 0.6)
                ElementTessellator.appendDisc(
                    center: hover.worldPoint,
                    radius: max(px(1.5), min(radius * 0.15, px(3))),
                    color: dotColor,
                    segments: 12,
                    into: &vertices
                )
            case .laser:
                appendCircle(
                    center: hover.worldPoint,
                    radius: px(5),
                    width: px(1.5),
                    color: ElementTessellator.color(hex: laserHex, opacity: 0.9),
                    into: &vertices
                )
            case .shape, .arrow, .text, .select, .lasso:
                let crossColor = ElementTessellator.color(hex: inkHex, opacity: 0.8)
                appendCircle(
                    center: hover.worldPoint,
                    radius: px(4.5),
                    width: px(1.25),
                    color: crossColor,
                    into: &vertices
                )
                let arm = px(9)
                ElementTessellator.appendPolylineStroke(
                    points: [
                        Point2D(x: hover.worldPoint.x - arm, y: hover.worldPoint.y),
                        Point2D(x: hover.worldPoint.x - px(2.5), y: hover.worldPoint.y),
                    ],
                    closed: false,
                    width: px(1.25),
                    color: crossColor,
                    into: &vertices
                )
                ElementTessellator.appendPolylineStroke(
                    points: [
                        Point2D(x: hover.worldPoint.x + px(2.5), y: hover.worldPoint.y),
                        Point2D(x: hover.worldPoint.x + arm, y: hover.worldPoint.y),
                    ],
                    closed: false,
                    width: px(1.25),
                    color: crossColor,
                    into: &vertices
                )
                ElementTessellator.appendPolylineStroke(
                    points: [
                        Point2D(x: hover.worldPoint.x, y: hover.worldPoint.y - arm),
                        Point2D(x: hover.worldPoint.x, y: hover.worldPoint.y - px(2.5)),
                    ],
                    closed: false,
                    width: px(1.25),
                    color: crossColor,
                    into: &vertices
                )
                ElementTessellator.appendPolylineStroke(
                    points: [
                        Point2D(x: hover.worldPoint.x, y: hover.worldPoint.y + px(2.5)),
                        Point2D(x: hover.worldPoint.x, y: hover.worldPoint.y + arm),
                    ],
                    closed: false,
                    width: px(1.25),
                    color: crossColor,
                    into: &vertices
                )
            }
        }

        // MARK: GPU laser pointer fading trail

        let lifetime = CanvasViewModel.laserTrailLifetime
        let samples = viewModel.laserTrail
        if samples.count >= 1 {
            let recent = samples.filter { now - $0.timestamp <= lifetime && $0.timestamp <= now + 0.05 }
            if recent.count == 1, let single = recent.first {
                let age = max(0, now - single.timestamp)
                let fade = pow(max(0, 1 - age / lifetime), 1.5)
                ElementTessellator.appendDisc(
                    center: single.point,
                    radius: max(px(2.5), px(7) * fade),
                    color: ElementTessellator.color(hex: laserHex, opacity: 0.9 * fade),
                    segments: 14,
                    into: &vertices
                )
            } else if recent.count >= 2 {
                for index in 0..<(recent.count - 1) {
                    let a = recent[index]
                    let b = recent[index + 1]
                    let ageA = max(0, now - a.timestamp)
                    let ageB = max(0, now - b.timestamp)
                    let fadeA = pow(max(0, 1 - ageA / lifetime), 1.5)
                    let fadeB = pow(max(0, 1 - ageB / lifetime), 1.5)
                    let colorA = ElementTessellator.color(hex: laserHex, opacity: min(1, 0.95 * fadeA))
                    let colorB = ElementTessellator.color(hex: laserHex, opacity: min(1, 0.95 * fadeB))
                    let widthA = max(px(1.5), px(8.5) * fadeA)
                    let widthB = max(px(1.5), px(8.5) * fadeB)
                    appendFadingSegment(
                        a.point,
                        b.point,
                        widthA: widthA,
                        widthB: widthB,
                        colorA: colorA,
                        colorB: colorB,
                        into: &vertices
                    )
                }
                if let latest = recent.last {
                    let age = max(0, now - latest.timestamp)
                    let fade = pow(max(0, 1 - age / lifetime), 1.5)
                    let radius = max(px(1.5), px(4.25) * fade)
                    ElementTessellator.appendDisc(
                        center: latest.point,
                        radius: radius,
                        color: ElementTessellator.color(hex: laserHex, opacity: min(1, 0.95 * fade)),
                        segments: 12,
                        into: &vertices
                    )
                }
            }
        }

        return vertices
    }

    // MARK: - Overlay helpers

    private static func normalizeRect(_ rect: Rect2D) -> Rect2D {
        let minX = min(rect.minX, rect.maxX)
        let maxX = max(rect.minX, rect.maxX)
        let minY = min(rect.minY, rect.maxY)
        let maxY = max(rect.minY, rect.maxY)
        return Rect2D(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private static func appendCircle(
        center: Point2D,
        radius: Double,
        width: Double,
        color: SIMD4<Float>,
        into vertices: inout [InkVertex]
    ) {
        guard radius > 0 else { return }
        let segments = 32
        var points: [Point2D] = []
        points.reserveCapacity(segments)
        for index in 0..<segments {
            let angle = Double(index) / Double(segments) * .pi * 2
            points.append(
                Point2D(
                    x: center.x + cos(angle) * radius,
                    y: center.y + sin(angle) * radius
                )
            )
        }
        ElementTessellator.appendPolylineStroke(
            points: points,
            closed: true,
            width: width,
            color: color,
            into: &vertices
        )
    }

    private static func appendDashedPolyline(
        _ points: [Point2D],
        closed: Bool,
        width: Double,
        dash: Double,
        gap: Double,
        color: SIMD4<Float>,
        into vertices: inout [InkVertex]
    ) {
        guard points.count >= 2 else { return }
        var segments: [(Point2D, Point2D)] = []
        for index in 0..<(points.count - 1) {
            segments.append((points[index], points[index + 1]))
        }
        if closed, let first = points.first, let last = points.last {
            segments.append((last, first))
        }
        let pattern = max(dash, 0.01) + max(gap, 0.01)
        var travelled = 0.0
        for segment in segments {
            let a = segment.0
            let b = segment.1
            let length = a.distance(to: b)
            guard length > 1e-9 else { continue }
            let direction = Point2D(x: (b.x - a.x) / length, y: (b.y - a.y) / length)
            var cursor = 0.0
            while cursor < length - 1e-9 {
                let phase = travelled.truncatingRemainder(dividingBy: pattern)
                let inDash = phase < dash
                let remainingPhase = inDash ? (dash - phase) : (pattern - phase)
                let step = min(remainingPhase, length - cursor)
                if inDash {
                    let p0 = Point2D(x: a.x + direction.x * cursor, y: a.y + direction.y * cursor)
                    let p1 = Point2D(
                        x: a.x + direction.x * (cursor + step),
                        y: a.y + direction.y * (cursor + step)
                    )
                    ElementTessellator.appendLineSegment(p0, p1, width: width, color: color, into: &vertices)
                }
                cursor += step
                travelled += step
            }
        }
    }

    private static func appendFadingSegment(
        _ a: Point2D,
        _ b: Point2D,
        widthA: Double,
        widthB: Double,
        colorA: SIMD4<Float>,
        colorB: SIMD4<Float>,
        into vertices: inout [InkVertex]
    ) {
        let delta = b - a
        let length = delta.length
        guard length > 1e-9 else { return }
        let normal = Point2D(x: -delta.y / length, y: delta.x / length)
        let a0 = a + normal * (widthA * 0.5)
        let a1 = a - normal * (widthA * 0.5)
        let b0 = b + normal * (widthB * 0.5)
        let b1 = b - normal * (widthB * 0.5)

        func vertex(_ point: Point2D, _ color: SIMD4<Float>) -> InkVertex {
            InkVertex(color: color, position: SIMD2<Float>(Float(point.x), Float(point.y)))
        }

        vertices.append(vertex(a0, colorA))
        vertices.append(vertex(b0, colorB))
        vertices.append(vertex(a1, colorA))
        vertices.append(vertex(b0, colorB))
        vertices.append(vertex(b1, colorB))
        vertices.append(vertex(a1, colorA))
    }
}
