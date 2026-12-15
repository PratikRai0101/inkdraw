import Foundation

// MARK: - JSONValue

/// A Codable, Equatable representation of arbitrary JSON used for forward-compatible
/// element metadata (`customData`) and unknown document fields.
public enum JSONValue: Codable, Hashable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
            return
        }
        if let value = try? container.decode(Bool.self) {
            self = .bool(value)
            return
        }
        if let value = try? container.decode(Double.self) {
            self = .number(value)
            return
        }
        if let value = try? container.decode(String.self) {
            self = .string(value)
            return
        }
        if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
            return
        }
        if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
            return
        }
        throw DecodingError.dataCorruptedError(
            in: container,
            debugDescription: "Unsupported JSON value"
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null:
            try container.encodeNil()
        case .bool(let value):
            try container.encode(value)
        case .number(let value):
            try container.encode(value)
        case .string(let value):
            try container.encode(value)
        case .array(let value):
            try container.encode(value)
        case .object(let value):
            try container.encode(value)
        }
    }

    public var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    public var numberValue: Double? {
        if case .number(let value) = self { return value }
        return nil
    }

    public var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    public var arrayValue: [JSONValue]? {
        if case .array(let value) = self { return value }
        return nil
    }

    public var objectValue: [String: JSONValue]? {
        if case .object(let value) = self { return value }
        return nil
    }

    public subscript(key: String) -> JSONValue? {
        get {
            guard case .object(let object) = self else { return nil }
            return object[key]
        }
        set {
            guard case .object(var object) = self else {
                if let newValue {
                    self = .object([key: newValue])
                }
                return
            }
            object[key] = newValue
            self = .object(object)
        }
    }
}

extension JSONValue: ExpressibleByNilLiteral {
    public init(nilLiteral: ()) { self = .null }
}

extension JSONValue: ExpressibleByBooleanLiteral {
    public init(booleanLiteral value: Bool) { self = .bool(value) }
}

extension JSONValue: ExpressibleByIntegerLiteral {
    public init(integerLiteral value: Int) { self = .number(Double(value)) }
}

extension JSONValue: ExpressibleByFloatLiteral {
    public init(floatLiteral value: Double) { self = .number(value) }
}

extension JSONValue: ExpressibleByStringLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
}

extension JSONValue: ExpressibleByArrayLiteral {
    public init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
}

extension JSONValue: ExpressibleByDictionaryLiteral {
    public init(dictionaryLiteral elements: (String, JSONValue)...) {
        var object: [String: JSONValue] = [:]
        for (key, value) in elements {
            object[key] = value
        }
        self = .object(object)
    }
}

// MARK: - Geometry primitives

public struct Point2D: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public static let zero = Point2D(x: 0, y: 0)

    public var lengthSquared: Double { x * x + y * y }
    public var length: Double { hypot(x, y) }

    public var normalized: Point2D {
        let length = self.length
        guard length > 0, length.isFinite else { return .zero }
        return Point2D(x: x / length, y: y / length)
    }

    /// Perpendicular rotation matching `perfect-freehand`'s `per()`: `(y, -x)`.
    public var perpendicular: Point2D { Point2D(x: y, y: -x) }

    public func distance(to other: Point2D) -> Double {
        hypot(x - other.x, y - other.y)
    }

    public func distanceSquared(to other: Point2D) -> Double {
        let dx = x - other.x
        let dy = y - other.y
        return dx * dx + dy * dy
    }

    public func dot(_ other: Point2D) -> Double {
        x * other.x + y * other.y
    }

    public func cross(_ other: Point2D) -> Double {
        x * other.y - y * other.x
    }

    public func rotated(around center: Point2D, radians: Double) -> Point2D {
        let s = sin(radians)
        let c = cos(radians)
        let px = x - center.x
        let py = y - center.y
        return Point2D(
            x: px * c - py * s + center.x,
            y: px * s + py * c + center.y
        )
    }

    public static func + (lhs: Point2D, rhs: Point2D) -> Point2D {
        Point2D(x: lhs.x + rhs.x, y: lhs.y + rhs.y)
    }

    public static func - (lhs: Point2D, rhs: Point2D) -> Point2D {
        Point2D(x: lhs.x - rhs.x, y: lhs.y - rhs.y)
    }

    public static func * (lhs: Point2D, rhs: Double) -> Point2D {
        Point2D(x: lhs.x * rhs, y: lhs.y * rhs)
    }

    public static func * (lhs: Double, rhs: Point2D) -> Point2D {
        Point2D(x: lhs * rhs.x, y: lhs * rhs.y)
    }

    public static func / (lhs: Point2D, rhs: Double) -> Point2D {
        Point2D(x: lhs.x / rhs, y: lhs.y / rhs)
    }

    public static prefix func - (value: Point2D) -> Point2D {
        Point2D(x: -value.x, y: -value.y)
    }
}

public struct Rect2D: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public static let zero = Rect2D(x: 0, y: 0, width: 0, height: 0)

    public var minX: Double { x }
    public var minY: Double { y }
    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
    public var midX: Double { x + width * 0.5 }
    public var midY: Double { y + height * 0.5 }
    public var center: Point2D { Point2D(x: midX, y: midY) }
    public var area: Double { max(0, width) * max(0, height) }
    public var isEmpty: Bool { width <= 0 || height <= 0 }

    public func contains(_ point: Point2D) -> Bool {
        point.x >= minX && point.x <= maxX && point.y >= minY && point.y <= maxY
    }

    public func contains(_ rect: Rect2D) -> Bool {
        rect.minX >= minX && rect.maxX <= maxX && rect.minY >= minY && rect.maxY <= maxY
    }

    public func intersects(_ other: Rect2D) -> Bool {
        minX <= other.maxX && maxX >= other.minX && minY <= other.maxY && maxY >= other.minY
    }

    public func union(_ other: Rect2D) -> Rect2D {
        let minX = min(self.minX, other.minX)
        let minY = min(self.minY, other.minY)
        let maxX = max(self.maxX, other.maxX)
        let maxY = max(self.maxY, other.maxY)
        return Rect2D(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    public func expanded(by amount: Double) -> Rect2D {
        Rect2D(
            x: x - amount,
            y: y - amount,
            width: width + amount * 2,
            height: height + amount * 2
        )
    }

    public func expanded(left: Double, right: Double, top: Double, bottom: Double) -> Rect2D {
        Rect2D(
            x: x - left,
            y: y - top,
            width: width + left + right,
            height: height + top + bottom
        )
    }

    public func translated(by delta: Point2D) -> Rect2D {
        Rect2D(x: x + delta.x, y: y + delta.y, width: width, height: height)
    }

    /// Bounding rectangle of a non-empty point collection. Returns `.zero` for empty input.
    public static func bounding(_ points: [Point2D]) -> Rect2D {
        guard let first = points.first else { return .zero }
        var minX = first.x
        var maxX = first.x
        var minY = first.y
        var maxY = first.y
        for point in points.dropFirst() {
            if point.x < minX { minX = point.x }
            if point.x > maxX { maxX = point.x }
            if point.y < minY { minY = point.y }
            if point.y > maxY { maxY = point.y }
        }
        return Rect2D(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}

// MARK: - Stroke inputs

/// A sampled input point for freehand ink. Coordinates are in the owning Element's
/// parent (world) space unless stored as part of a `StrokeElement`'s local points.
public struct StrokePoint: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var pressure: Double
    public var tiltX: Double
    public var tiltY: Double
    public var timestamp: Double

    public init(
        x: Double,
        y: Double,
        pressure: Double = 0.5,
        tiltX: Double = 0,
        tiltY: Double = 0,
        timestamp: Double = 0
    ) {
        self.x = x
        self.y = y
        self.pressure = pressure
        self.tiltX = tiltX
        self.tiltY = tiltY
        self.timestamp = timestamp
    }

    public init(
        point: Point2D,
        pressure: Double = 0.5,
        tiltX: Double = 0,
        tiltY: Double = 0,
        timestamp: Double = 0
    ) {
        self.init(
            x: point.x,
            y: point.y,
            pressure: pressure,
            tiltX: tiltX,
            tiltY: tiltY,
            timestamp: timestamp
        )
    }

    public var point: Point2D {
        get { Point2D(x: x, y: y) }
        set {
            x = newValue.x
            y = newValue.y
        }
    }

    public func translated(by delta: Point2D) -> StrokePoint {
        StrokePoint(
            x: x + delta.x,
            y: y + delta.y,
            pressure: pressure,
            tiltX: tiltX,
            tiltY: tiltY,
            timestamp: timestamp
        )
    }
}

// MARK: - Pen and eraser tools

public enum PenStyle: String, Codable, CaseIterable, Hashable, Sendable {
    case ballpoint
    case fountain
    case brush
    case highlighter

    /// Highlighters render in a dedicated under-ink pass (ADR-0004).
    public var isUnderInk: Bool { self == .highlighter }

    public var defaultOpacity: Double { self == .highlighter ? 0.35 : 1.0 }

    public var displayName: String {
        switch self {
        case .ballpoint: return "Ballpoint"
        case .fountain: return "Fountain"
        case .brush: return "Brush"
        case .highlighter: return "Highlighter"
        }
    }
}

public struct PenPreset: Codable, Hashable, Sendable {
    public var style: PenStyle
    public var colorHex: String
    public var width: Double
    public var opacity: Double

    public init(style: PenStyle, colorHex: String, width: Double, opacity: Double? = nil) {
        self.style = style
        self.colorHex = colorHex
        self.width = width
        self.opacity = opacity ?? style.defaultOpacity
    }
}

public struct EraserMode: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Hashable, Sendable {
        case stroke
        case precision

        public var displayName: String {
            switch self {
            case .stroke: return "Stroke"
            case .precision: return "Precision"
            }
        }
    }

    public var kind: Kind
    public var highlighterOnly: Bool

    public init(kind: Kind = .stroke, highlighterOnly: Bool = false) {
        self.kind = kind
        self.highlighterOnly = highlighterOnly
    }

    public static let stroke = EraserMode(kind: .stroke)
    public static let precision = EraserMode(kind: .precision)
}

// MARK: - Shared element metadata

public enum ShapeKind: String, Codable, CaseIterable, Hashable, Sendable {
    case rectangle
    case diamond
    case ellipse
    case triangle
    case line
}

public enum ShapeFillStyle: String, Codable, CaseIterable, Hashable, Sendable {
    case hachure
    case crossHatch = "cross-hatch"
    case solid
    case zigzag
}

public enum StrokeStyle: String, Codable, CaseIterable, Hashable, Sendable {
    case solid
    case dashed
    case dotted
}

public enum TextAlign: String, Codable, CaseIterable, Hashable, Sendable {
    case left
    case center
    case right
}

public enum VerticalAlign: String, Codable, CaseIterable, Hashable, Sendable {
    case top
    case middle
    case bottom
}

public enum FontFamily: String, Codable, CaseIterable, Hashable, Sendable {
    case handDrawn = "hand-drawn"
    case normal
    case code
}

public enum ElementKind: String, Codable, CaseIterable, Hashable, Sendable {
    case stroke
    case shape
    case arrow
    case text
    case frame
    case image
}

// MARK: - Concrete Elements

public struct StrokeElement: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var angle: Double
    public var strokeColor: String
    public var backgroundColor: String
    public var opacity: Double
    public var strokeWidth: Double
    public var roughness: Int
    public var seed: UInt32
    public var groupIds: [String]
    public var isDeleted: Bool
    public var locked: Bool
    public var customData: [String: JSONValue]

    /// Points in the element's local space, relative to `(x, y)`. This mirrors
    /// Excalidraw's `freedraw` representation so the Phase 2 codec drops straight on.
    public var points: [StrokePoint]
    public var penStyle: PenStyle

    /// Memberwise initializer for local-space points (codec / serialization path).
    public init(
        id: String = UUID().uuidString,
        x: Double,
        y: Double,
        width: Double,
        height: Double,
        angle: Double = 0,
        strokeColor: String = "#1e1e1e",
        backgroundColor: String = "transparent",
        opacity: Double = 1,
        strokeWidth: Double = 4,
        roughness: Int = 0,
        seed: UInt32 = 1,
        groupIds: [String] = [],
        isDeleted: Bool = false,
        locked: Bool = false,
        customData: [String: JSONValue] = [:],
        points: [StrokePoint],
        penStyle: PenStyle = .ballpoint
    ) {
        self.id = id
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.angle = angle
        self.strokeColor = strokeColor
        self.backgroundColor = backgroundColor
        self.opacity = opacity
        self.strokeWidth = strokeWidth
        self.roughness = roughness
        self.seed = seed
        self.groupIds = groupIds
        self.isDeleted = isDeleted
        self.locked = locked
        self.customData = customData
        self.points = points
        self.penStyle = penStyle
    }

    /// Convenience initializer taking world-space points. Computes the bounding
    /// origin and stores local offsets relative to `(x, y)`.
    public init(
        id: String = UUID().uuidString,
        points worldPoints: [StrokePoint],
        penStyle: PenStyle = .ballpoint,
        strokeColor: String = "#1e1e1e",
        strokeWidth: Double = 4,
        opacity: Double = 1,
        backgroundColor: String = "transparent",
        roughness: Int = 0,
        seed: UInt32 = 1,
        groupIds: [String] = [],
        locked: Bool = false,
        customData: [String: JSONValue] = [:]
    ) {
        let bounds = Rect2D.bounding(worldPoints.map(\.point))
        self.init(
            id: id,
            x: bounds.minX,
            y: bounds.minY,
            width: bounds.width,
            height: bounds.height,
            angle: 0,
            strokeColor: strokeColor,
            backgroundColor: backgroundColor,
            opacity: opacity,
            strokeWidth: strokeWidth,
            roughness: roughness,
            seed: seed,
            groupIds: groupIds,
            isDeleted: false,
            locked: locked,
            customData: customData,
            points: worldPoints.map {
                StrokePoint(
                    x: $0.x - bounds.minX,
                    y: $0.y - bounds.minY,
                    pressure: $0.pressure,
                    tiltX: $0.tiltX,
                    tiltY: $0.tiltY,
                    timestamp: $0.timestamp
                )
            },
            penStyle: penStyle
        )
    }

    /// Points in world space (element origin + local offsets).
    public var worldPoints: [StrokePoint] {
        points.map {
            StrokePoint(
                x: x + $0.x,
                y: y + $0.y,
                pressure: $0.pressure,
                tiltX: $0.tiltX,
                tiltY: $0.tiltY,
                timestamp: $0.timestamp
            )
        }
    }

    /// Replaces the point list from world-space samples, recomputing bounds.
    public mutating func setWorldPoints(_ worldPoints: [StrokePoint]) {
        let bounds = Rect2D.bounding(worldPoints.map(\.point))
        x = bounds.minX
        y = bounds.minY
        width = bounds.width
        height = bounds.height
        points = worldPoints.map {
            StrokePoint(
                x: $0.x - bounds.minX,
                y: $0.y - bounds.minY,
                pressure: $0.pressure,
                tiltX: $0.tiltX,
                tiltY: $0.tiltY,
                timestamp: $0.timestamp
            )
        }
    }

    public var isHighlighter: Bool { penStyle == .highlighter }

    /// World-space bounding box including a generous margin for pressure-thickened
    /// freehand outlines (up to ~1.2x strokeWidth radius on Brush/Fountain).
    public var worldBounds: Rect2D {
        Rect2D(x: x, y: y, width: width, height: height).expanded(by: max(strokeWidth * 1.5, 2.0))
    }
}

public struct ShapeElement: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var angle: Double
    public var strokeColor: String
    public var backgroundColor: String
    public var opacity: Double
    public var strokeWidth: Double
    public var roughness: Int
    public var seed: UInt32
    public var groupIds: [String]
    public var isDeleted: Bool
    public var locked: Bool
    public var customData: [String: JSONValue]

    public var shapeKind: ShapeKind
    public var fillStyle: ShapeFillStyle
    public var strokeStyle: StrokeStyle
    public var cornerRadius: Double
    /// Optional extra control points in local space (lines, polygons, custom shapes).
    public var points: [Point2D]

    public init(
        id: String = UUID().uuidString,
        x: Double = 0,
        y: Double = 0,
        width: Double,
        height: Double,
        angle: Double = 0,
        strokeColor: String = "#1e1e1e",
        backgroundColor: String = "transparent",
        opacity: Double = 1,
        strokeWidth: Double = 2,
        roughness: Int = 1,
        seed: UInt32 = 1,
        groupIds: [String] = [],
        isDeleted: Bool = false,
        locked: Bool = false,
        customData: [String: JSONValue] = [:],
        shapeKind: ShapeKind = .rectangle,
        fillStyle: ShapeFillStyle = .hachure,
        strokeStyle: StrokeStyle = .solid,
        cornerRadius: Double = 0,
        points: [Point2D] = []
    ) {
        self.id = id
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.angle = angle
        self.strokeColor = strokeColor
        self.backgroundColor = backgroundColor
        self.opacity = opacity
        self.strokeWidth = strokeWidth
        self.roughness = roughness
        self.seed = seed
        self.groupIds = groupIds
        self.isDeleted = isDeleted
        self.locked = locked
        self.customData = customData
        self.shapeKind = shapeKind
        self.fillStyle = fillStyle
        self.strokeStyle = strokeStyle
        self.cornerRadius = cornerRadius
        self.points = points
    }
}

public struct ArrowElement: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var angle: Double
    public var strokeColor: String
    public var backgroundColor: String
    public var opacity: Double
    public var strokeWidth: Double
    public var roughness: Int
    public var seed: UInt32
    public var groupIds: [String]
    public var isDeleted: Bool
    public var locked: Bool
    public var customData: [String: JSONValue]

    /// Points in local space relative to `(x, y)`. A simple arrow has two points
    /// (start and end); routed arrows may carry more.
    public var points: [Point2D]
    public var strokeStyle: StrokeStyle
    public var arrowheadStart: Bool
    public var arrowheadEnd: Bool
    public var elbowed: Bool
    public var startElementId: String?
    public var endElementId: String?

    public init(
        id: String = UUID().uuidString,
        x: Double = 0,
        y: Double = 0,
        width: Double,
        height: Double,
        angle: Double = 0,
        strokeColor: String = "#1e1e1e",
        backgroundColor: String = "transparent",
        opacity: Double = 1,
        strokeWidth: Double = 2,
        roughness: Int = 1,
        seed: UInt32 = 1,
        groupIds: [String] = [],
        isDeleted: Bool = false,
        locked: Bool = false,
        customData: [String: JSONValue] = [:],
        points: [Point2D] = [],
        strokeStyle: StrokeStyle = .solid,
        arrowheadStart: Bool = false,
        arrowheadEnd: Bool = true,
        elbowed: Bool = false,
        startElementId: String? = nil,
        endElementId: String? = nil
    ) {
        self.id = id
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.angle = angle
        self.strokeColor = strokeColor
        self.backgroundColor = backgroundColor
        self.opacity = opacity
        self.strokeWidth = strokeWidth
        self.roughness = roughness
        self.seed = seed
        self.groupIds = groupIds
        self.isDeleted = isDeleted
        self.locked = locked
        self.customData = customData
        self.points = points
        self.strokeStyle = strokeStyle
        self.arrowheadStart = arrowheadStart
        self.arrowheadEnd = arrowheadEnd
        self.elbowed = elbowed
        self.startElementId = startElementId
        self.endElementId = endElementId
    }
}

public struct TextElement: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var angle: Double
    public var strokeColor: String
    public var backgroundColor: String
    public var opacity: Double
    public var strokeWidth: Double
    public var roughness: Int
    public var seed: UInt32
    public var groupIds: [String]
    public var isDeleted: Bool
    public var locked: Bool
    public var customData: [String: JSONValue]

    public var text: String
    public var originalText: String?
    public var fontSize: Double
    public var fontFamily: FontFamily
    public var textAlign: TextAlign
    public var verticalAlign: VerticalAlign
    public var containerId: String?

    public init(
        id: String = UUID().uuidString,
        x: Double = 0,
        y: Double = 0,
        width: Double = 0,
        height: Double = 0,
        angle: Double = 0,
        strokeColor: String = "#1e1e1e",
        backgroundColor: String = "transparent",
        opacity: Double = 1,
        strokeWidth: Double = 0,
        roughness: Int = 1,
        seed: UInt32 = 1,
        groupIds: [String] = [],
        isDeleted: Bool = false,
        locked: Bool = false,
        customData: [String: JSONValue] = [:],
        text: String = "",
        originalText: String? = nil,
        fontSize: Double = 20,
        fontFamily: FontFamily = .handDrawn,
        textAlign: TextAlign = .left,
        verticalAlign: VerticalAlign = .top,
        containerId: String? = nil
    ) {
        self.id = id
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.angle = angle
        self.strokeColor = strokeColor
        self.backgroundColor = backgroundColor
        self.opacity = opacity
        self.strokeWidth = strokeWidth
        self.roughness = roughness
        self.seed = seed
        self.groupIds = groupIds
        self.isDeleted = isDeleted
        self.locked = locked
        self.customData = customData
        self.text = text
        self.originalText = originalText
        self.fontSize = fontSize
        self.fontFamily = fontFamily
        self.textAlign = textAlign
        self.verticalAlign = verticalAlign
        self.containerId = containerId
    }
}

public struct FrameElement: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var angle: Double
    public var strokeColor: String
    public var backgroundColor: String
    public var opacity: Double
    public var strokeWidth: Double
    public var roughness: Int
    public var seed: UInt32
    public var groupIds: [String]
    public var isDeleted: Bool
    public var locked: Bool
    public var customData: [String: JSONValue]

    public var name: String?

    public init(
        id: String = UUID().uuidString,
        x: Double = 0,
        y: Double = 0,
        width: Double = 0,
        height: Double = 0,
        angle: Double = 0,
        strokeColor: String = "#1e1e1e",
        backgroundColor: String = "transparent",
        opacity: Double = 1,
        strokeWidth: Double = 1,
        roughness: Int = 0,
        seed: UInt32 = 1,
        groupIds: [String] = [],
        isDeleted: Bool = false,
        locked: Bool = false,
        customData: [String: JSONValue] = [:],
        name: String? = nil
    ) {
        self.id = id
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.angle = angle
        self.strokeColor = strokeColor
        self.backgroundColor = backgroundColor
        self.opacity = opacity
        self.strokeWidth = strokeWidth
        self.roughness = roughness
        self.seed = seed
        self.groupIds = groupIds
        self.isDeleted = isDeleted
        self.locked = locked
        self.customData = customData
        self.name = name
    }
}

public struct ImageElement: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var angle: Double
    public var strokeColor: String
    public var backgroundColor: String
    public var opacity: Double
    public var strokeWidth: Double
    public var roughness: Int
    public var seed: UInt32
    public var groupIds: [String]
    public var isDeleted: Bool
    public var locked: Bool
    public var customData: [String: JSONValue]

    /// Excalidraw `fileId` / `.inkbook` content-addressed `assets/<sha256>` reference.
    public var fileId: String
    public var assetHash: String?
    public var mimeType: String
    public var naturalWidth: Double
    public var naturalHeight: Double

    public init(
        id: String = UUID().uuidString,
        x: Double = 0,
        y: Double = 0,
        width: Double = 0,
        height: Double = 0,
        angle: Double = 0,
        strokeColor: String = "transparent",
        backgroundColor: String = "transparent",
        opacity: Double = 1,
        strokeWidth: Double = 0,
        roughness: Int = 0,
        seed: UInt32 = 1,
        groupIds: [String] = [],
        isDeleted: Bool = false,
        locked: Bool = false,
        customData: [String: JSONValue] = [:],
        fileId: String = "",
        assetHash: String? = nil,
        mimeType: String = "image/png",
        naturalWidth: Double = 0,
        naturalHeight: Double = 0
    ) {
        self.id = id
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.angle = angle
        self.strokeColor = strokeColor
        self.backgroundColor = backgroundColor
        self.opacity = opacity
        self.strokeWidth = strokeWidth
        self.roughness = roughness
        self.seed = seed
        self.groupIds = groupIds
        self.isDeleted = isDeleted
        self.locked = locked
        self.customData = customData
        self.fileId = fileId
        self.assetHash = assetHash
        self.mimeType = mimeType
        self.naturalWidth = naturalWidth
        self.naturalHeight = naturalHeight
    }
}

// MARK: - CanvasElement

/// Unified Element enum shared by Boards and Notebook Pages. Every case exposes the
/// common Excalidraw-compatible metadata via computed properties.
public enum CanvasElement: Codable, Equatable, Hashable, Sendable, Identifiable {
    case stroke(StrokeElement)
    case shape(ShapeElement)
    case arrow(ArrowElement)
    case text(TextElement)
    case frame(FrameElement)
    case image(ImageElement)

    private enum CodingKeys: String, CodingKey {
        case type
        case element
    }

    private enum ElementTypeKey: String, Codable {
        case stroke, shape, arrow, text, frame, image
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(ElementTypeKey.self, forKey: .type)
        switch type {
        case .stroke:
            self = .stroke(try container.decode(StrokeElement.self, forKey: .element))
        case .shape:
            self = .shape(try container.decode(ShapeElement.self, forKey: .element))
        case .arrow:
            self = .arrow(try container.decode(ArrowElement.self, forKey: .element))
        case .text:
            self = .text(try container.decode(TextElement.self, forKey: .element))
        case .frame:
            self = .frame(try container.decode(FrameElement.self, forKey: .element))
        case .image:
            self = .image(try container.decode(ImageElement.self, forKey: .element))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .stroke(let element):
            try container.encode(ElementTypeKey.stroke, forKey: .type)
            try container.encode(element, forKey: .element)
        case .shape(let element):
            try container.encode(ElementTypeKey.shape, forKey: .type)
            try container.encode(element, forKey: .element)
        case .arrow(let element):
            try container.encode(ElementTypeKey.arrow, forKey: .type)
            try container.encode(element, forKey: .element)
        case .text(let element):
            try container.encode(ElementTypeKey.text, forKey: .type)
            try container.encode(element, forKey: .element)
        case .frame(let element):
            try container.encode(ElementTypeKey.frame, forKey: .type)
            try container.encode(element, forKey: .element)
        case .image(let element):
            try container.encode(ElementTypeKey.image, forKey: .type)
            try container.encode(element, forKey: .element)
        }
    }

    public var kind: ElementKind {
        switch self {
        case .stroke: return .stroke
        case .shape: return .shape
        case .arrow: return .arrow
        case .text: return .text
        case .frame: return .frame
        case .image: return .image
        }
    }

    public var asStroke: StrokeElement? {
        get {
            if case .stroke(let element) = self { return element }
            return nil
        }
        set {
            if let newValue { self = .stroke(newValue) }
        }
    }

    public var id: String {
        get {
            switch self {
            case .stroke(let e): return e.id
            case .shape(let e): return e.id
            case .arrow(let e): return e.id
            case .text(let e): return e.id
            case .frame(let e): return e.id
            case .image(let e): return e.id
            }
        }
        set {
            switch self {
            case .stroke(var e): e.id = newValue; self = .stroke(e)
            case .shape(var e): e.id = newValue; self = .shape(e)
            case .arrow(var e): e.id = newValue; self = .arrow(e)
            case .text(var e): e.id = newValue; self = .text(e)
            case .frame(var e): e.id = newValue; self = .frame(e)
            case .image(var e): e.id = newValue; self = .image(e)
            }
        }
    }

    public var x: Double {
        get {
            switch self {
            case .stroke(let e): return e.x
            case .shape(let e): return e.x
            case .arrow(let e): return e.x
            case .text(let e): return e.x
            case .frame(let e): return e.x
            case .image(let e): return e.x
            }
        }
        set {
            switch self {
            case .stroke(var e): e.x = newValue; self = .stroke(e)
            case .shape(var e): e.x = newValue; self = .shape(e)
            case .arrow(var e): e.x = newValue; self = .arrow(e)
            case .text(var e): e.x = newValue; self = .text(e)
            case .frame(var e): e.x = newValue; self = .frame(e)
            case .image(var e): e.x = newValue; self = .image(e)
            }
        }
    }

    public var y: Double {
        get {
            switch self {
            case .stroke(let e): return e.y
            case .shape(let e): return e.y
            case .arrow(let e): return e.y
            case .text(let e): return e.y
            case .frame(let e): return e.y
            case .image(let e): return e.y
            }
        }
        set {
            switch self {
            case .stroke(var e): e.y = newValue; self = .stroke(e)
            case .shape(var e): e.y = newValue; self = .shape(e)
            case .arrow(var e): e.y = newValue; self = .arrow(e)
            case .text(var e): e.y = newValue; self = .text(e)
            case .frame(var e): e.y = newValue; self = .frame(e)
            case .image(var e): e.y = newValue; self = .image(e)
            }
        }
    }

    public var width: Double {
        get {
            switch self {
            case .stroke(let e): return e.width
            case .shape(let e): return e.width
            case .arrow(let e): return e.width
            case .text(let e): return e.width
            case .frame(let e): return e.width
            case .image(let e): return e.width
            }
        }
        set {
            switch self {
            case .stroke(var e): e.width = newValue; self = .stroke(e)
            case .shape(var e): e.width = newValue; self = .shape(e)
            case .arrow(var e): e.width = newValue; self = .arrow(e)
            case .text(var e): e.width = newValue; self = .text(e)
            case .frame(var e): e.width = newValue; self = .frame(e)
            case .image(var e): e.width = newValue; self = .image(e)
            }
        }
    }

    public var height: Double {
        get {
            switch self {
            case .stroke(let e): return e.height
            case .shape(let e): return e.height
            case .arrow(let e): return e.height
            case .text(let e): return e.height
            case .frame(let e): return e.height
            case .image(let e): return e.height
            }
        }
        set {
            switch self {
            case .stroke(var e): e.height = newValue; self = .stroke(e)
            case .shape(var e): e.height = newValue; self = .shape(e)
            case .arrow(var e): e.height = newValue; self = .arrow(e)
            case .text(var e): e.height = newValue; self = .text(e)
            case .frame(var e): e.height = newValue; self = .frame(e)
            case .image(var e): e.height = newValue; self = .image(e)
            }
        }
    }

    public var angle: Double {
        get {
            switch self {
            case .stroke(let e): return e.angle
            case .shape(let e): return e.angle
            case .arrow(let e): return e.angle
            case .text(let e): return e.angle
            case .frame(let e): return e.angle
            case .image(let e): return e.angle
            }
        }
        set {
            switch self {
            case .stroke(var e): e.angle = newValue; self = .stroke(e)
            case .shape(var e): e.angle = newValue; self = .shape(e)
            case .arrow(var e): e.angle = newValue; self = .arrow(e)
            case .text(var e): e.angle = newValue; self = .text(e)
            case .frame(var e): e.angle = newValue; self = .frame(e)
            case .image(var e): e.angle = newValue; self = .image(e)
            }
        }
    }

    public var strokeColor: String {
        get {
            switch self {
            case .stroke(let e): return e.strokeColor
            case .shape(let e): return e.strokeColor
            case .arrow(let e): return e.strokeColor
            case .text(let e): return e.strokeColor
            case .frame(let e): return e.strokeColor
            case .image(let e): return e.strokeColor
            }
        }
        set {
            switch self {
            case .stroke(var e): e.strokeColor = newValue; self = .stroke(e)
            case .shape(var e): e.strokeColor = newValue; self = .shape(e)
            case .arrow(var e): e.strokeColor = newValue; self = .arrow(e)
            case .text(var e): e.strokeColor = newValue; self = .text(e)
            case .frame(var e): e.strokeColor = newValue; self = .frame(e)
            case .image(var e): e.strokeColor = newValue; self = .image(e)
            }
        }
    }

    public var backgroundColor: String {
        get {
            switch self {
            case .stroke(let e): return e.backgroundColor
            case .shape(let e): return e.backgroundColor
            case .arrow(let e): return e.backgroundColor
            case .text(let e): return e.backgroundColor
            case .frame(let e): return e.backgroundColor
            case .image(let e): return e.backgroundColor
            }
        }
        set {
            switch self {
            case .stroke(var e): e.backgroundColor = newValue; self = .stroke(e)
            case .shape(var e): e.backgroundColor = newValue; self = .shape(e)
            case .arrow(var e): e.backgroundColor = newValue; self = .arrow(e)
            case .text(var e): e.backgroundColor = newValue; self = .text(e)
            case .frame(var e): e.backgroundColor = newValue; self = .frame(e)
            case .image(var e): e.backgroundColor = newValue; self = .image(e)
            }
        }
    }

    public var opacity: Double {
        get {
            switch self {
            case .stroke(let e): return e.opacity
            case .shape(let e): return e.opacity
            case .arrow(let e): return e.opacity
            case .text(let e): return e.opacity
            case .frame(let e): return e.opacity
            case .image(let e): return e.opacity
            }
        }
        set {
            switch self {
            case .stroke(var e): e.opacity = newValue; self = .stroke(e)
            case .shape(var e): e.opacity = newValue; self = .shape(e)
            case .arrow(var e): e.opacity = newValue; self = .arrow(e)
            case .text(var e): e.opacity = newValue; self = .text(e)
            case .frame(var e): e.opacity = newValue; self = .frame(e)
            case .image(var e): e.opacity = newValue; self = .image(e)
            }
        }
    }

    public var strokeWidth: Double {
        get {
            switch self {
            case .stroke(let e): return e.strokeWidth
            case .shape(let e): return e.strokeWidth
            case .arrow(let e): return e.strokeWidth
            case .text(let e): return e.strokeWidth
            case .frame(let e): return e.strokeWidth
            case .image(let e): return e.strokeWidth
            }
        }
        set {
            switch self {
            case .stroke(var e): e.strokeWidth = newValue; self = .stroke(e)
            case .shape(var e): e.strokeWidth = newValue; self = .shape(e)
            case .arrow(var e): e.strokeWidth = newValue; self = .arrow(e)
            case .text(var e): e.strokeWidth = newValue; self = .text(e)
            case .frame(var e): e.strokeWidth = newValue; self = .frame(e)
            case .image(var e): e.strokeWidth = newValue; self = .image(e)
            }
        }
    }

    public var roughness: Int {
        get {
            switch self {
            case .stroke(let e): return e.roughness
            case .shape(let e): return e.roughness
            case .arrow(let e): return e.roughness
            case .text(let e): return e.roughness
            case .frame(let e): return e.roughness
            case .image(let e): return e.roughness
            }
        }
        set {
            switch self {
            case .stroke(var e): e.roughness = newValue; self = .stroke(e)
            case .shape(var e): e.roughness = newValue; self = .shape(e)
            case .arrow(var e): e.roughness = newValue; self = .arrow(e)
            case .text(var e): e.roughness = newValue; self = .text(e)
            case .frame(var e): e.roughness = newValue; self = .frame(e)
            case .image(var e): e.roughness = newValue; self = .image(e)
            }
        }
    }

    public var seed: UInt32 {
        get {
            switch self {
            case .stroke(let e): return e.seed
            case .shape(let e): return e.seed
            case .arrow(let e): return e.seed
            case .text(let e): return e.seed
            case .frame(let e): return e.seed
            case .image(let e): return e.seed
            }
        }
        set {
            switch self {
            case .stroke(var e): e.seed = newValue; self = .stroke(e)
            case .shape(var e): e.seed = newValue; self = .shape(e)
            case .arrow(var e): e.seed = newValue; self = .arrow(e)
            case .text(var e): e.seed = newValue; self = .text(e)
            case .frame(var e): e.seed = newValue; self = .frame(e)
            case .image(var e): e.seed = newValue; self = .image(e)
            }
        }
    }

    public var groupIds: [String] {
        get {
            switch self {
            case .stroke(let e): return e.groupIds
            case .shape(let e): return e.groupIds
            case .arrow(let e): return e.groupIds
            case .text(let e): return e.groupIds
            case .frame(let e): return e.groupIds
            case .image(let e): return e.groupIds
            }
        }
        set {
            switch self {
            case .stroke(var e): e.groupIds = newValue; self = .stroke(e)
            case .shape(var e): e.groupIds = newValue; self = .shape(e)
            case .arrow(var e): e.groupIds = newValue; self = .arrow(e)
            case .text(var e): e.groupIds = newValue; self = .text(e)
            case .frame(var e): e.groupIds = newValue; self = .frame(e)
            case .image(var e): e.groupIds = newValue; self = .image(e)
            }
        }
    }

    public var isDeleted: Bool {
        get {
            switch self {
            case .stroke(let e): return e.isDeleted
            case .shape(let e): return e.isDeleted
            case .arrow(let e): return e.isDeleted
            case .text(let e): return e.isDeleted
            case .frame(let e): return e.isDeleted
            case .image(let e): return e.isDeleted
            }
        }
        set {
            switch self {
            case .stroke(var e): e.isDeleted = newValue; self = .stroke(e)
            case .shape(var e): e.isDeleted = newValue; self = .shape(e)
            case .arrow(var e): e.isDeleted = newValue; self = .arrow(e)
            case .text(var e): e.isDeleted = newValue; self = .text(e)
            case .frame(var e): e.isDeleted = newValue; self = .frame(e)
            case .image(var e): e.isDeleted = newValue; self = .image(e)
            }
        }
    }

    public var locked: Bool {
        get {
            switch self {
            case .stroke(let e): return e.locked
            case .shape(let e): return e.locked
            case .arrow(let e): return e.locked
            case .text(let e): return e.locked
            case .frame(let e): return e.locked
            case .image(let e): return e.locked
            }
        }
        set {
            switch self {
            case .stroke(var e): e.locked = newValue; self = .stroke(e)
            case .shape(var e): e.locked = newValue; self = .shape(e)
            case .arrow(var e): e.locked = newValue; self = .arrow(e)
            case .text(var e): e.locked = newValue; self = .text(e)
            case .frame(var e): e.locked = newValue; self = .frame(e)
            case .image(var e): e.locked = newValue; self = .image(e)
            }
        }
    }

    public var customData: [String: JSONValue] {
        get {
            switch self {
            case .stroke(let e): return e.customData
            case .shape(let e): return e.customData
            case .arrow(let e): return e.customData
            case .text(let e): return e.customData
            case .frame(let e): return e.customData
            case .image(let e): return e.customData
            }
        }
        set {
            switch self {
            case .stroke(var e): e.customData = newValue; self = .stroke(e)
            case .shape(var e): e.customData = newValue; self = .shape(e)
            case .arrow(var e): e.customData = newValue; self = .arrow(e)
            case .text(var e): e.customData = newValue; self = .text(e)
            case .frame(var e): e.customData = newValue; self = .frame(e)
            case .image(var e): e.customData = newValue; self = .image(e)
            }
        }
    }

    public var isHighlighter: Bool {
        if case .stroke(let stroke) = self {
            return stroke.isHighlighter
        }
        return false
    }

    /// Bounding rectangle in world space used for spatial indexing and culling.
    public var worldBounds: Rect2D {
        switch self {
        case .stroke(let e):
            return e.worldBounds
        case .shape(let e):
            return Rect2D(x: e.x, y: e.y, width: e.width, height: e.height)
                .expanded(by: max(e.strokeWidth * 0.5, 0.5))
        case .arrow(let e):
            return Rect2D(x: e.x, y: e.y, width: e.width, height: e.height)
                .expanded(by: max(e.strokeWidth * 0.5, 0.5))
        case .text(let e):
            return Rect2D(x: e.x, y: e.y, width: e.width, height: e.height)
        case .frame(let e):
            return Rect2D(x: e.x, y: e.y, width: e.width, height: e.height)
        case .image(let e):
            return Rect2D(x: e.x, y: e.y, width: e.width, height: e.height)
        }
    }
}

// MARK: - Documents

public enum DocumentKind: String, Codable, CaseIterable, Hashable, Sendable {
    case board
    case notebook
}

public enum PaperTemplate: String, Codable, CaseIterable, Hashable, Sendable {
    case blank
    case ruled
    case grid
    case dotted
    case cornell

    public var displayName: String {
        switch self {
        case .blank: return "Blank"
        case .ruled: return "Ruled"
        case .grid: return "Grid"
        case .dotted: return "Dotted"
        case .cornell: return "Cornell"
        }
    }
}

public enum PaperTheme: String, Codable, CaseIterable, Hashable, Sendable {
    case light
    case cream
    case dark

    public var displayName: String {
        switch self {
        case .light: return "Light"
        case .cream: return "Cream"
        case .dark: return "Dark"
        }
    }
}

public struct NotebookPage: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var template: PaperTemplate
    public var paperTheme: PaperTheme
    public var width: Double
    public var height: Double
    public var elements: [CanvasElement]
    /// Content-addressed asset hash of an imported PDF page backing, if any.
    public var pdfAssetHash: String?
    public var createdAt: Date
    public var modifiedAt: Date

    public static let defaultWidth: Double = 768
    public static let defaultHeight: Double = 1024

    public init(
        id: String = UUID().uuidString,
        template: PaperTemplate = .blank,
        paperTheme: PaperTheme = .light,
        width: Double = NotebookPage.defaultWidth,
        height: Double = NotebookPage.defaultHeight,
        elements: [CanvasElement] = [],
        pdfAssetHash: String? = nil,
        createdAt: Date = Date(),
        modifiedAt: Date = Date()
    ) {
        self.id = id
        self.template = template
        self.paperTheme = paperTheme
        self.width = width
        self.height = height
        self.elements = elements
        self.pdfAssetHash = pdfAssetHash
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
    }
}

public struct BoardDocument: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var elements: [CanvasElement]
    /// Forward-compatible bag for Excalidraw `appState` fields not yet modeled.
    public var appState: [String: JSONValue]
    public var createdAt: Date
    public var modifiedAt: Date

    public init(
        id: String = UUID().uuidString,
        title: String = "Untitled Board",
        elements: [CanvasElement] = [],
        appState: [String: JSONValue] = [:],
        createdAt: Date = Date(),
        modifiedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.elements = elements
        self.appState = appState
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
    }
}

public struct NotebookDocument: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var pages: [NotebookPage]
    public var createdAt: Date
    public var modifiedAt: Date

    public init(
        id: String = UUID().uuidString,
        title: String = "Untitled Notebook",
        pages: [NotebookPage] = [NotebookPage(template: .ruled, paperTheme: .light)],
        createdAt: Date = Date(),
        modifiedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.pages = pages
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
    }
}
