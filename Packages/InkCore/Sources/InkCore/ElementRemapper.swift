import Foundation

/// Re-identifies and translates a set of Elements while preserving every
/// internal relationship (arrow bindings, container-bound text, frames and
/// group membership). Shared by Snippet placement and cross-document clipboard
/// paste so both paths behave identically.
public enum ElementRemapper {

    /// Returns fresh copies of `elements` translated by `delta` with new
    /// Element IDs, new group IDs (one-to-one per original group) and remapped
    /// internal references.
    public static func remap(
        _ elements: [CanvasElement],
        translateBy delta: Point2D = .zero
    ) -> [CanvasElement] {
        guard !elements.isEmpty else { return [] }

        var idMap: [String: String] = [:]
        idMap.reserveCapacity(elements.count)
        for element in elements where idMap[element.id] == nil {
            idMap[element.id] = UUID().uuidString
        }

        var groupMap: [String: String] = [:]
        let now = Int(Date().timeIntervalSince1970 * 1000)

        return elements.map { element in
            var copy = element
            copy.id = idMap[element.id] ?? UUID().uuidString
            copy.x += delta.x
            copy.y += delta.y
            copy.groupIds = element.groupIds.map { oldGroup in
                if let mapped = groupMap[oldGroup] { return mapped }
                let fresh = UUID().uuidString
                groupMap[oldGroup] = fresh
                return fresh
            }
            copy.frameId = element.frameId.flatMap { idMap[$0] }
            if let refs = element.boundElements {
                copy.boundElements = refs.map { ref in
                    BoundElementRef(id: idMap[ref.id] ?? ref.id, type: ref.type)
                }
            }
            copy.versionNonce = Int.random(in: 0...Int(Int32.max))
            copy.updated = now

            switch copy {
            case .arrow(var arrow):
                if let binding = arrow.startBinding {
                    if let mapped = idMap[binding.elementId] {
                        var updated = binding
                        updated.elementId = mapped
                        arrow.startBinding = updated
                    } else {
                        arrow.startBinding = nil
                    }
                }
                if let binding = arrow.endBinding {
                    if let mapped = idMap[binding.elementId] {
                        var updated = binding
                        updated.elementId = mapped
                        arrow.endBinding = updated
                    } else {
                        arrow.endBinding = nil
                    }
                }
                copy = .arrow(arrow)

            case .text(var text):
                text.containerId = text.containerId.flatMap { idMap[$0] }
                copy = .text(text)

            default:
                break
            }
            return copy
        }
    }

    /// Union of the world-space bounds of all live Elements (including stroke
    /// pressure margins), or `nil` for an empty list.
    public static func boundingBox(of elements: [CanvasElement]) -> Rect2D? {
        var union: Rect2D?
        for element in elements where !element.isDeleted {
            let bounds = ElementGeometry.worldBounds(of: element, includeStrokeMargin: true)
            union = union.map { $0.union(bounds) } ?? bounds
        }
        return union
    }

    /// Centers the bounds of `elements` on `worldPoint`.
    public static func centeredTranslation(
        of elements: [CanvasElement],
        at worldPoint: Point2D
    ) -> Point2D {
        guard let bounds = boundingBox(of: elements) else { return .zero }
        return worldPoint - bounds.center
    }
}
