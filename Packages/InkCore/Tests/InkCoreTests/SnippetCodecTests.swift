import XCTest
@testable import InkCore

final class SnippetCodecTests: XCTestCase {

    private func makeSnippet() -> Snippet {
        let shape1 = ShapeElement(
            id: "shape-1",
            x: 100,
            y: 100,
            width: 160,
            height: 90,
            strokeColor: "#1e1e1e",
            backgroundColor: "#a5d8ff",
            roughness: 1,
            seed: 11,
            groupIds: ["group-1"],
            shapeKind: .rectangle,
            fillStyle: .solid,
            boundElements: [BoundElementRef(id: "text-1", type: .text)]
        )
        let text = TextElement(
            id: "text-1",
            x: 140,
            y: 130,
            width: 80,
            height: 24,
            strokeColor: "#1e1e1e",
            seed: 12,
            groupIds: ["group-1"],
            text: "Start",
            fontSize: 20,
            textAlign: .center,
            verticalAlign: .middle,
            containerId: "shape-1"
        )
        let arrow = ArrowElement(
            id: "arrow-1",
            x: 260,
            y: 140,
            width: 120,
            height: 10,
            strokeColor: "#1971c2",
            roughness: 1,
            seed: 13,
            groupIds: ["group-1"],
            points: [Point2D(x: 0, y: 0), Point2D(x: 120, y: 10)],
            startBinding: ArrowBinding(elementId: "shape-1", focus: 0.3, gap: 4),
            endBinding: ArrowBinding(elementId: "shape-2", focus: -0.2, gap: 3),
            arrowheadEndStyle: .arrow
        )
        let shape2 = ShapeElement(
            id: "shape-2",
            x: 380,
            y: 110,
            width: 140,
            height: 80,
            strokeColor: "#2f9e44",
            backgroundColor: "transparent",
            roughness: 1,
            seed: 14,
            groupIds: ["group-1"],
            shapeKind: .ellipse,
            fillStyle: .hachure
        )
        let stroke = StrokeElement(
            id: "stroke-1",
            points: [
                StrokePoint(x: 110, y: 220, pressure: 0.5),
                StrokePoint(x: 180, y: 250, pressure: 0.9),
            ],
            penStyle: .brush,
            strokeColor: "#e03131",
            strokeWidth: 6,
            seed: 15,
            customData: ["inkDraw": ["penStyle": .string("brush")]]
        )
        return Snippet(
            id: "snippet-1",
            name: "Start Flow",
            packName: "Flowchart Pack",
            elements: [.shape(shape1), .text(text), .arrow(arrow), .shape(shape2), .stroke(stroke)],
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
    }

    // MARK: - Codec round-trip

    func testExcalidrawlibV2EncodeDecodeRoundTrip() throws {
        let snippet = makeSnippet()
        let data = try SnippetCodec.encodeLibrary([snippet])

        let root = try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: data).objectValue)
        XCTAssertEqual(root["type"]?.stringValue, "excalidrawlib")
        XCTAssertEqual(root["version"]?.numberValue, 2)
        let items = try XCTUnwrap(root["libraryItems"]?.arrayValue)
        XCTAssertEqual(items.count, 1)
        let item = try XCTUnwrap(items[0].objectValue)
        XCTAssertEqual(item["id"]?.stringValue, "snippet-1")
        XCTAssertEqual(item["name"]?.stringValue, "Start Flow")
        XCTAssertEqual(item["status"]?.stringValue, "published")
        let elements = try XCTUnwrap(item["elements"]?.arrayValue)
        XCTAssertEqual(elements.count, 5)
        let first = try XCTUnwrap(elements[0].objectValue)
        XCTAssertEqual(first["type"]?.stringValue, "rectangle")
        XCTAssertEqual(first["boundElements"]?.arrayValue?.count, 1)
        let arrow = try XCTUnwrap(elements[2].objectValue)
        XCTAssertEqual(arrow["type"]?.stringValue, "arrow")
        XCTAssertEqual(arrow["startBinding"]?["elementId"]?.stringValue, "shape-1")
        XCTAssertEqual(arrow["endBinding"]?["elementId"]?.stringValue, "shape-2")
        let text = try XCTUnwrap(elements[1].objectValue)
        XCTAssertEqual(text["containerId"]?.stringValue, "shape-1")

        let decoded = try SnippetCodec.decodeLibrary(data, packName: "Flowchart Pack")
        XCTAssertEqual(decoded.count, 1)
        let round = try XCTUnwrap(decoded.first)
        XCTAssertEqual(round.id, snippet.id)
        XCTAssertEqual(round.name, snippet.name)
        XCTAssertEqual(round.packName, "Flowchart Pack")
        XCTAssertEqual(round.createdAt.timeIntervalSince1970, snippet.createdAt.timeIntervalSince1970, accuracy: 0.001)
        XCTAssertEqual(round.elements.count, snippet.elements.count)

        // Geometry and relationships round-trip exactly.
        if case .shape(let shape) = round.elements[0] {
            XCTAssertEqual(shape.id, "shape-1")
            XCTAssertEqual(shape.groupIds, ["group-1"])
            XCTAssertEqual(shape.boundElements, [BoundElementRef(id: "text-1", type: .text)])
            XCTAssertEqual(shape.backgroundColor, "#a5d8ff")
        } else {
            XCTFail("Expected shape")
        }
        if case .text(let textElement) = round.elements[1] {
            XCTAssertEqual(textElement.containerId, "shape-1")
            XCTAssertEqual(textElement.text, "Start")
        } else {
            XCTFail("Expected text")
        }
        if case .arrow(let arrowElement) = round.elements[2] {
            XCTAssertEqual(arrowElement.startBinding, ArrowBinding(elementId: "shape-1", focus: 0.3, gap: 4))
            XCTAssertEqual(arrowElement.endBinding, ArrowBinding(elementId: "shape-2", focus: -0.2, gap: 3))
            XCTAssertEqual(arrowElement.arrowheadEndStyle, .arrow)
        } else {
            XCTFail("Expected arrow")
        }
        if case .stroke(let strokeElement) = round.elements[4] {
            XCTAssertEqual(strokeElement.penStyle, .brush)
            XCTAssertEqual(strokeElement.strokeColor, "#e03131")
        } else {
            XCTFail("Expected stroke")
        }
    }

    func testLegacyArrayOfArraysLibraryDecodes() throws {
        let json = """
        {
          "type": "excalidrawlib",
          "version": 1,
          "libraryItems": [
            [
              {
                "id": "r1",
                "type": "rectangle",
                "x": 0, "y": 0, "width": 80, "height": 40, "angle": 0,
                "strokeColor": "#1e1e1e", "backgroundColor": "transparent",
                "fillStyle": "solid", "strokeWidth": 2, "strokeStyle": "solid",
                "roughness": 1, "opacity": 100, "groupIds": [], "frameId": null,
                "seed": 1, "version": 1, "versionNonce": 1, "isDeleted": false,
                "boundElements": null, "updated": 1, "locked": false
              }
            ]
          ]
        }
        """
        let snippets = try SnippetCodec.decodeLibrary(Data(json.utf8), packName: "Legacy")
        XCTAssertEqual(snippets.count, 1)
        XCTAssertEqual(snippets[0].elements.count, 1)
        XCTAssertEqual(snippets[0].elements[0].id, "r1")
        XCTAssertEqual(snippets[0].packName, "Legacy")
    }

    func testInvalidLibraryThrows() {
        XCTAssertThrowsError(try SnippetCodec.decodeLibrary(Data("not json".utf8)))
        XCTAssertThrowsError(try SnippetCodec.decodeLibrary(Data("{\"type\":\"other\"}".utf8)))
        XCTAssertThrowsError(try SnippetCodec.decodeLibrary(Data("{\"type\":\"excalidrawlib\",\"version\":2}".utf8)))
        XCTAssertThrowsError(
            try SnippetCodec.decodeLibrary(Data("{\"type\":\"excalidrawlib\",\"version\":2,\"libraryItems\":[[]]}".utf8))
        )
    }

    // MARK: - Placement

    func testPlacementNormalizesToDropPointWithFreshIDsAndBindings() throws {
        let snippet = makeSnippet()
        let originalBounds = try XCTUnwrap(ElementRemapper.boundingBox(of: snippet.elements))
        let dropPoint = Point2D(x: 1200, y: -450)

        let placed = snippet.placed(at: dropPoint)
        XCTAssertEqual(placed.count, snippet.elements.count)

        // Fresh IDs, no duplicates, none equal to originals.
        let originalIDs = Set(snippet.elements.map(\.id))
        let newIDs = placed.map(\.id)
        XCTAssertEqual(Set(newIDs).count, newIDs.count)
        XCTAssertTrue(Set(newIDs).isDisjoint(with: originalIDs))

        // Bounds are centered on the drop point.
        let placedBounds = try XCTUnwrap(ElementRemapper.boundingBox(of: placed))
        XCTAssertEqual(placedBounds.center.x, dropPoint.x, accuracy: 1e-6)
        XCTAssertEqual(placedBounds.center.y, dropPoint.y, accuracy: 1e-6)
        XCTAssertEqual(placedBounds.width, originalBounds.width, accuracy: 1e-6)
        XCTAssertEqual(placedBounds.height, originalBounds.height, accuracy: 1e-6)

        // Map original IDs to placed IDs positionally.
        let idMap = Dictionary(uniqueKeysWithValues: zip(snippet.elements.map(\.id), newIDs))

        guard case .shape(let shape1) = placed[0],
              case .text(let text) = placed[1],
              case .arrow(let arrow) = placed[2],
              case .shape(let shape2) = placed[3]
        else {
            return XCTFail("Unexpected placed element kinds")
        }

        // Internal arrow bindings remapped.
        XCTAssertEqual(arrow.startBinding?.elementId, idMap["shape-1"])
        XCTAssertEqual(arrow.endBinding?.elementId, idMap["shape-2"])
        XCTAssertEqual(arrow.startBinding?.focus, 0.3)
        XCTAssertEqual(arrow.endBinding?.gap, 3)

        // Container-bound text and boundElements references remapped.
        XCTAssertEqual(text.containerId, idMap["shape-1"])
        XCTAssertEqual(shape1.boundElements, [BoundElementRef(id: idMap["text-1"] ?? "", type: .text)])

        // Group membership preserved through fresh group IDs.
        let originalGroups = Set(snippet.elements.flatMap(\.groupIds))
        let placedGroups = Set(placed.flatMap(\.groupIds))
        XCTAssertTrue(originalGroups.isDisjoint(with: placedGroups))
        XCTAssertEqual(placedGroups.count, 1)
        XCTAssertEqual(Set(shape1.groupIds), placedGroups)
        XCTAssertEqual(Set(shape2.groupIds), placedGroups)
        XCTAssertEqual(Set(arrow.groupIds), placedGroups)
        XCTAssertEqual(Set(text.groupIds), placedGroups)

        // Relative geometry is preserved (pure translation).
        let originalCenter2 = ElementGeometry.center(of: snippet.elements[3])
        let placedCenter2 = ElementGeometry.center(of: placed[3])
        let originalRectangleOrigin = Point2D(x: 100, y: 100)
        let placedRectangleOrigin = Point2D(x: shape1.x, y: shape1.y)
        let delta = placedRectangleOrigin - originalRectangleOrigin
        XCTAssertEqual(placedCenter2.x - originalCenter2.x, delta.x, accuracy: 1e-6)
        XCTAssertEqual(placedCenter2.y - originalCenter2.y, delta.y, accuracy: 1e-6)

        // Placing twice produces distinct IDs.
        let placedAgain = snippet.placed(at: dropPoint)
        XCTAssertTrue(Set(placedAgain.map(\.id)).isDisjoint(with: Set(newIDs)))
    }
}
