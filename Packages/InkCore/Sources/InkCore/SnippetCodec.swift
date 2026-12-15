import Foundation

/// A reusable group of Elements saved by the user or imported from an
/// `.excalidrawlib` pack, ready to drop onto any Board or Page.
public struct Snippet: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var packName: String
    public var elements: [CanvasElement]
    public var createdAt: Date

    public init(
        id: String = UUID().uuidString,
        name: String,
        packName: String = "My Snippets",
        elements: [CanvasElement],
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.packName = packName
        self.elements = elements
        self.createdAt = createdAt
    }

    /// Fresh-ID Elements translated so the Snippet's bounds are centered on
    /// `worldPoint`, preserving internal arrow bindings, bound text and groups.
    public func placed(at worldPoint: Point2D) -> [CanvasElement] {
        let delta = ElementRemapper.centeredTranslation(of: elements, at: worldPoint)
        return ElementRemapper.remap(elements, translateBy: delta)
    }

    /// Returns fresh-ID Elements normalized to their own bounds centered at the
    /// world origin (useful for storage and pack export).
    public func normalizedElements() -> [CanvasElement] {
        let delta = ElementRemapper.centeredTranslation(of: elements, at: .zero)
        return ElementRemapper.remap(elements, translateBy: delta)
    }
}

public enum SnippetCodecError: Error, LocalizedError, Equatable {
    case invalidLibrary(String)
    case invalidItem(Int, String)

    public var errorDescription: String? {
        switch self {
        case .invalidLibrary(let message):
            return "Invalid .excalidrawlib file: \(message)"
        case .invalidItem(let index, let message):
            return "Invalid library item \(index): \(message)"
        }
    }
}

/// `.excalidrawlib` v2 JSON codec. Elements use the exact same Element JSON
/// schema as Boards via `ExcalidrawCodec.encodeElement` / `decodeElement`.
public enum SnippetCodec {

    // MARK: - Decode

    public static func decodeLibrary(
        _ data: Data,
        packName: String = "Imported",
        createdAt: Date = Date()
    ) throws -> [Snippet] {
        let value: JSONValue
        do {
            value = try JSONDecoder().decode(JSONValue.self, from: data)
        } catch {
            throw SnippetCodecError.invalidLibrary("Could not parse JSON")
        }
        guard let root = value.objectValue else {
            throw SnippetCodecError.invalidLibrary("Root must be a JSON object")
        }
        if let type = root["type"]?.stringValue, type != "excalidrawlib" {
            throw SnippetCodecError.invalidLibrary("Unexpected type \(type)")
        }
        guard let items = root["libraryItems"]?.arrayValue else {
            throw SnippetCodecError.invalidLibrary("Missing libraryItems array")
        }

        var snippets: [Snippet] = []
        snippets.reserveCapacity(items.count)

        for (index, item) in items.enumerated() {
            let rawElements: [JSONValue]
            var itemID: String?
            var itemName: String?
            var itemCreated = createdAt

            if let direct = item.arrayValue {
                rawElements = direct
            } else if let object = item.objectValue,
                      let elementsValue = object["elements"]?.arrayValue
            {
                rawElements = elementsValue
                itemID = object["id"]?.stringValue
                itemName = object["name"]?.stringValue
                if let millis = object["created"]?.numberValue, millis > 0 {
                    itemCreated = Date(timeIntervalSince1970: millis / 1000.0)
                }
            } else {
                throw SnippetCodecError.invalidItem(index, "Expected an Elements array or item object")
            }

            var elements: [CanvasElement] = []
            elements.reserveCapacity(rawElements.count)
            for elementValue in rawElements {
                guard let object = elementValue.objectValue else {
                    throw SnippetCodecError.invalidItem(index, "Element must be a JSON object")
                }
                do {
                    elements.append(try ExcalidrawCodec.decodeElement(object))
                } catch {
                    throw SnippetCodecError.invalidItem(index, "Could not decode element")
                }
            }
            guard !elements.isEmpty else {
                throw SnippetCodecError.invalidItem(index, "Item contains no Elements")
            }

            let resolvedName = itemName
                ?? derivedName(from: elements)
                ?? "Snippet \(index + 1)"
            snippets.append(
                Snippet(
                    id: itemID ?? UUID().uuidString,
                    name: resolvedName,
                    packName: packName,
                    elements: elements,
                    createdAt: itemCreated
                )
            )
        }
        return snippets
    }

    private static func derivedName(from elements: [CanvasElement]) -> String? {
        for element in elements {
            if case .text(let text) = element {
                let trimmed = text.text
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .components(separatedBy: .newlines)
                    .first?
                    .trimmingCharacters(in: .whitespaces) ?? ""
                if !trimmed.isEmpty {
                    return String(trimmed.prefix(40))
                }
            }
        }
        return nil
    }

    // MARK: - Encode

    public static func encodeLibrary(
        _ snippets: [Snippet],
        source: String = ExcalidrawCodec.defaultSource,
        prettyPrinted: Bool = true
    ) throws -> Data {
        let items: [JSONValue] = snippets.map { snippet in
            let elements = snippet.elements.map { element in
                JSONValue.object(ExcalidrawCodec.encodeElement(element))
            }
            return .object([
                "id": .string(snippet.id),
                "status": .string("published"),
                "created": .number(snippet.createdAt.timeIntervalSince1970 * 1000),
                "name": .string(snippet.name),
                "elements": .array(elements),
            ])
        }
        let root: [String: JSONValue] = [
            "type": .string("excalidrawlib"),
            "version": .number(2),
            "source": .string(source),
            "libraryItems": .array(items),
        ]
        let encoder = JSONEncoder()
        var formatting: JSONEncoder.OutputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        if prettyPrinted {
            formatting.insert(.prettyPrinted)
        }
        encoder.outputFormatting = formatting
        return try encoder.encode(JSONValue.object(root))
    }
}
