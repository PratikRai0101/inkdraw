import Foundation
import simd
import InkCore

/// Vertex layout consumed by `inkVertexShader`. Matches the 32-byte
/// `InkVertex` struct in `Shaders.metal`:
/// `float4 color; float2 position; float2 padding;`
struct InkVertex {
    var color: SIMD4<Float>
    var position: SIMD2<Float>
    var padding: SIMD2<Float> = .zero
}

/// Converts `PerfectFreehand` outline polygons into premultiplied-alpha Metal
/// triangle vertices using ear-clipping triangulation for concave variable-width
/// shapes.
enum StrokeTessellator {

    typealias Triangle = (Point2D, Point2D, Point2D)

    // MARK: - Public API

    /// Tessellates a committed or live stroke element from its world-space points.
    static func tessellate(stroke: StrokeElement, isComplete: Bool = true) -> [InkVertex] {
        let color = premultipliedColor(hex: stroke.strokeColor, opacity: stroke.opacity)
        return tessellate(
            points: stroke.worldPoints,
            penStyle: stroke.penStyle,
            width: stroke.strokeWidth,
            color: color,
            isComplete: isComplete
        )
    }

    /// Generates the freehand outline and triangulates it.
    static func tessellate(
        points: [StrokePoint],
        penStyle: PenStyle,
        width: Double,
        color: SIMD4<Float>,
        isComplete: Bool
    ) -> [InkVertex] {
        guard !points.isEmpty, width > 0 else { return [] }
        let outline = PerfectFreehand.outline(
            for: penStyle,
            points: points,
            width: width,
            isComplete: isComplete
        )
        return tessellate(outline: outline, color: color)
    }

    /// Triangulates a flow outline polygon.
    static func tessellate(outline: [Point2D], color: SIMD4<Float>) -> [InkVertex] {
        let cleaned = cleanPolygon(outline)
        guard cleaned.count >= 3 else { return [] }
        let triangles = triangulate(cleaned)
        guard !triangles.isEmpty else { return [] }
        var vertices: [InkVertex] = []
        vertices.reserveCapacity(triangles.count * 3)
        for triangle in triangles {
            vertices.append(InkVertex(color: color, position: SIMD2<Float>(Float(triangle.0.x), Float(triangle.0.y))))
            vertices.append(InkVertex(color: color, position: SIMD2<Float>(Float(triangle.1.x), Float(triangle.1.y))))
            vertices.append(InkVertex(color: color, position: SIMD2<Float>(Float(triangle.2.x), Float(triangle.2.y))))
        }
        return vertices
    }

    /// Premultiplied vertex color from an Excalidraw hex color and opacity.
    static func premultipliedColor(hex: String, opacity: Double) -> SIMD4<Float> {
        let parsed = ColorMath.parseHex(hex) ?? RGBA(r: 0.07, g: 0.07, b: 0.08, a: 1)
        let alpha = Float(min(1, max(0, parsed.a * opacity)))
        return SIMD4<Float>(
            Float(parsed.r) * alpha,
            Float(parsed.g) * alpha,
            Float(parsed.b) * alpha,
            alpha
        )
    }

    // MARK: - Polygon cleanup

    /// Removes consecutive duplicates, closing duplicate, and redundant
    /// collinear vertices so ear clipping is numerically stable.
    static func cleanPolygon(_ input: [Point2D]) -> [Point2D] {
        guard input.count >= 3 else { return input }

        var polygon: [Point2D] = []
        polygon.reserveCapacity(input.count)
        let duplicateEpsilonSquared = 1e-12

        for point in input {
            if let last = polygon.last, last.distanceSquared(to: point) <= duplicateEpsilonSquared {
                continue
            }
            polygon.append(point)
        }
        if polygon.count >= 2, let first = polygon.first, let last = polygon.last,
           first.distanceSquared(to: last) <= duplicateEpsilonSquared
        {
            polygon.removeLast()
        }
        guard polygon.count >= 3 else { return polygon }

        // Remove collinear vertices (curr lies on the segment prev -> next).
        var didRemove = true
        var pass = 0
        while didRemove && polygon.count >= 3 && pass < 8 {
            didRemove = false
            pass += 1
            var index = 0
            while index < polygon.count && polygon.count >= 3 {
                let count = polygon.count
                let prev = polygon[(index + count - 1) % count]
                let curr = polygon[index]
                let next = polygon[(index + 1) % count]
                let v1 = curr - prev
                let v2 = next - curr
                let cross = v1.cross(v2)
                if abs(cross) <= 1e-8 && v1.dot(v2) >= 0 {
                    polygon.remove(at: index)
                    didRemove = true
                } else {
                    index += 1
                }
            }
        }
        return polygon
    }

    // MARK: - Ear clipping

    /// Triangulates a simple (possibly concave) polygon with ear clipping.
    static func triangulate(_ input: [Point2D]) -> [Triangle] {
        var polygon = input
        guard polygon.count >= 3 else { return [] }

        let signedArea = signedArea2(polygon)
        if abs(signedArea) <= 1e-12 {
            return []
        }
        if signedArea < 0 {
            polygon.reverse()
        }

        var indices = Array(0..<polygon.count)
        var triangles: [Triangle] = []
        triangles.reserveCapacity(polygon.count - 2)

        let epsilon = 1e-9
        var iterations = 0
        let maxIterations = polygon.count * polygon.count + 32

        while indices.count > 3 && iterations < maxIterations {
            iterations += 1
            let count = indices.count
            var clipped = false

            for i in 0..<count {
                let prevIndex = indices[(i + count - 1) % count]
                let currIndex = indices[i]
                let nextIndex = indices[(i + 1) % count]
                let a = polygon[prevIndex]
                let b = polygon[currIndex]
                let c = polygon[nextIndex]

                // Convex corner for a positive-orientation polygon.
                let cross = (b - a).cross(c - a)
                if cross <= epsilon { continue }

                var containsVertex = false
                for j in 0..<count {
                    let testIndex = indices[j]
                    if testIndex == prevIndex || testIndex == currIndex || testIndex == nextIndex {
                        continue
                    }
                    if pointInTriangle(polygon[testIndex], a, b, c, epsilon: epsilon) {
                        containsVertex = true
                        break
                    }
                }
                if containsVertex { continue }

                triangles.append((a, b, c))
                indices.remove(at: i)
                clipped = true
                break
            }

            if clipped { continue }

            // Stalled: remove a near-collinear/degenerate vertex if one exists.
            let currentCount = indices.count
            var removedDegenerate = false
            for i in 0..<currentCount {
                let prevIndex = indices[(i + currentCount - 1) % currentCount]
                let currIndex = indices[i]
                let nextIndex = indices[(i + 1) % currentCount]
                let cross = (polygon[currIndex] - polygon[prevIndex])
                    .cross(polygon[nextIndex] - polygon[currIndex])
                if abs(cross) <= 1e-7 {
                    indices.remove(at: i)
                    removedDegenerate = true
                    break
                }
            }
            if removedDegenerate { continue }

            // Last resort for self-touching outlines: clip the most convex corner
            // even if a boundary vertex sits inside its ear.
            var bestIndex = -1
            var bestCross = -Double.greatestFiniteMagnitude
            for i in 0..<currentCount {
                let prevIndex = indices[(i + currentCount - 1) % currentCount]
                let currIndex = indices[i]
                let nextIndex = indices[(i + 1) % currentCount]
                let cross = (polygon[currIndex] - polygon[prevIndex])
                    .cross(polygon[nextIndex] - polygon[currIndex])
                if cross > bestCross {
                    bestCross = cross
                    bestIndex = i
                }
            }
            if bestIndex >= 0 && bestCross > epsilon {
                let prevIndex = indices[(bestIndex + currentCount - 1) % currentCount]
                let currIndex = indices[bestIndex]
                let nextIndex = indices[(bestIndex + 1) % currentCount]
                triangles.append((polygon[prevIndex], polygon[currIndex], polygon[nextIndex]))
                indices.remove(at: bestIndex)
            } else {
                break
            }
        }

        if indices.count == 3 {
            let a = polygon[indices[0]]
            let b = polygon[indices[1]]
            let c = polygon[indices[2]]
            if abs((b - a).cross(c - a)) > epsilon {
                triangles.append((a, b, c))
            }
        } else if indices.count > 3 {
            // Fan the remaining convex-free remainder so no area is dropped.
            let anchor = polygon[indices[0]]
            for i in 1..<(indices.count - 1) {
                let b = polygon[indices[i]]
                let c = polygon[indices[i + 1]]
                if abs((b - anchor).cross(c - anchor)) > epsilon {
                    triangles.append((anchor, b, c))
                }
            }
        }

        if triangles.isEmpty {
            let anchor = polygon[0]
            for i in 1..<(polygon.count - 1) {
                triangles.append((anchor, polygon[i], polygon[i + 1]))
            }
        }

        return triangles
    }

    // MARK: - Geometry helpers

    private static func signedArea2(_ polygon: [Point2D]) -> Double {
        guard polygon.count >= 3 else { return 0 }
        var sum = 0.0
        for index in 0..<polygon.count {
            let a = polygon[index]
            let b = polygon[(index + 1) % polygon.count]
            sum += a.x * b.y - b.x * a.y
        }
        return sum
    }

    private static func pointInTriangle(
        _ point: Point2D,
        _ a: Point2D,
        _ b: Point2D,
        _ c: Point2D,
        epsilon: Double
    ) -> Bool {
        let c1 = (b - a).cross(point - a)
        let c2 = (c - b).cross(point - b)
        let c3 = (a - c).cross(point - c)
        let hasNegative = c1 < -epsilon || c2 < -epsilon || c3 < -epsilon
        let hasPositive = c1 > epsilon || c2 > epsilon || c3 > epsilon
        return !(hasNegative && hasPositive)
    }
}
