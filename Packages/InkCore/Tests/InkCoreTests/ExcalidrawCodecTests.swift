import XCTest
@testable import InkCore

final class ExcalidrawCodecTests: XCTestCase {

    // MARK: - Realistic web Excalidraw v2 fixture

    private let fixtureJSON = """
    {
      "type": "excalidraw",
      "version": 2,
      "source": "https://excalidraw.com",
      "appState": {
        "gridSize": 20,
        "viewBackgroundColor": "#ffffff",
        "currentItemStrokeColor": "#1e1e1e",
        "customFlag": true,
        "nested": { "a": 1, "b": ["x", "y"] }
      },
      "files": {
        "file-img-1": {
          "id": "file-img-1",
          "mimeType": "image/png",
          "dataURL": "data:image/png;base64,iVBORw0KGgo=",
          "created": 1700000000000,
          "lastRetrieved": 1700000001000,
          "customFileKey": "keep-me"
        }
      },
      "elements": [
        {
          "id": "stroke-1",
          "type": "freedraw",
          "x": 20,
          "y": 30,
          "width": 100,
          "height": 50,
          "angle": 0,
          "strokeColor": "#1971c2",
          "backgroundColor": "transparent",
          "fillStyle": "solid",
          "strokeWidth": 4,
          "strokeStyle": "solid",
          "roughness": 0,
          "opacity": 100,
          "groupIds": [],
          "frameId": null,
          "index": "a0",
          "roundness": null,
          "seed": 111,
          "version": 7,
          "versionNonce": 999,
          "isDeleted": false,
          "boundElements": null,
          "updated": 1700000000123,
          "link": null,
          "locked": false,
          "customData": { "inkDraw": { "penStyle": "fountain" }, "author": "web" },
          "points": [[0, 0], [10, 5], [25, 18], [60, 32], [100, 50]],
          "pressures": [0.2, 0.35, 0.5, 0.75, 1.0],
          "simulatePressure": false,
          "extraElementFlag": 42
        },
        {
          "id": "rect-1",
          "type": "rectangle",
          "x": 300,
          "y": 120,
          "width": 220,
          "height": 110,
          "angle": 0,
          "strokeColor": "#e03131",
          "backgroundColor": "#ffc9c9",
          "fillStyle": "cross-hatch",
          "strokeWidth": 2,
          "strokeStyle": "dashed",
          "roughness": 1,
          "opacity": 100,
          "groupIds": ["group-1"],
          "frameId": null,
          "index": "a1",
          "roundness": { "type": 3 },
          "seed": 222,
          "version": 3,
          "versionNonce": 123,
          "isDeleted": false,
          "boundElements": [{ "id": "text-1", "type": "text" }],
          "updated": 1700000000456,
          "link": "https://example.com/rect",
          "locked": false,
          "customData": { "source": "web" },
          "webOnlyProperty": { "deep": [1, 2, 3] }
        },
        {
          "id": "text-1",
          "type": "text",
          "x": 350,
          "y": 155,
          "width": 120,
          "height": 40,
          "angle": 0,
          "strokeColor": "#e03131",
          "backgroundColor": "transparent",
          "fillStyle": "solid",
          "strokeWidth": 2,
          "strokeStyle": "solid",
          "roughness": 1,
          "opacity": 100,
          "groupIds": ["group-1"],
          "frameId": null,
          "index": "a2",
          "roundness": null,
          "seed": 333,
          "version": 2,
          "versionNonce": 555,
          "isDeleted": false,
          "boundElements": null,
          "updated": 1700000000789,
          "link": null,
          "locked": false,
          "customData": null,
          "text": "Hello\\nWorld",
          "fontSize": 20,
          "fontFamily": 1,
          "textAlign": "center",
          "verticalAlign": "middle",
          "containerId": "rect-1",
          "originalText": "Hello\\nWorld",
          "autoResize": true,
          "lineHeight": 1.25,
          "baseline": 17
        },
        {
          "id": "arrow-1",
          "type": "arrow",
          "x": 520,
          "y": 175,
          "width": 180,
          "height": 60,
          "angle": 0,
          "strokeColor": "#2f9e44",
          "backgroundColor": "transparent",
          "fillStyle": "hachure",
          "strokeWidth": 2,
          "strokeStyle": "dotted",
          "roughness": 1,
          "opacity": 100,
          "groupIds": [],
          "frameId": null,
          "index": "a3",
          "roundness": { "type": 2 },
          "seed": 444,
          "version": 5,
          "versionNonce": 777,
          "isDeleted": false,
          "boundElements": null,
          "updated": 1700000000999,
          "link": null,
          "locked": false,
          "customData": { "arrowMeta": "keep" },
          "points": [[0, 0], [90, -20], [180, 60]],
          "startBinding": { "elementId": "rect-1", "focus": 0.5, "gap": 4, "fixedPoint": [1, 0.5] },
          "endBinding": null,
          "startArrowhead": null,
          "endArrowhead": "triangle",
          "elbowed": false,
          "customArrowMeta": "xyz"
        },
        {
          "id": "frame-1",
          "type": "frame",
          "x": 40,
          "y": 240,
          "width": 480,
          "height": 320,
          "angle": 0,
          "strokeColor": "#1e1e1e",
          "backgroundColor": "transparent",
          "fillStyle": "solid",
          "strokeWidth": 1,
          "strokeStyle": "solid",
          "roughness": 0,
          "opacity": 100,
          "groupIds": [],
          "frameId": null,
          "index": "a4",
          "roundness": null,
          "seed": 555,
          "version": 1,
          "versionNonce": 1,
          "isDeleted": false,
          "boundElements": null,
          "updated": 1700000001111,
          "link": null,
          "locked": false,
          "customData": null,
          "name": "Section A"
        },
        {
          "id": "image-1",
          "type": "image",
          "x": 700,
          "y": 60,
          "width": 160,
          "height": 120,
          "angle": 0,
          "strokeColor": "transparent",
          "backgroundColor": "transparent",
          "fillStyle": "solid",
          "strokeWidth": 2,
          "strokeStyle": "solid",
          "roughness": 0,
          "opacity": 100,
          "groupIds": [],
          "frameId": null,
          "index": "a5",
          "roundness": null,
          "seed": 666,
          "version": 4,
          "versionNonce": 44,
          "isDeleted": false,
          "boundElements": null,
          "updated": 1700000001222,
          "link": null,
          "locked": false,
          "customData": null,
          "fileId": "file-img-1",
          "status": "saved",
          "scale": [1, 1],
          "crop": null
        },
        {
          "id": "embed-1",
          "type": "embeddable",
          "x": 900,
          "y": 300,
          "width": 320,
          "height": 240,
          "angle": 0.25,
          "strokeColor": "#6741d9",
          "backgroundColor": "transparent",
          "opacity": 100,
          "groupIds": [],
          "seed": 777,
          "version": 9,
          "versionNonce": 8,
          "isDeleted": false,
          "locked": false,
          "link": "https://example.com/embed",
          "customData": { "embed": true },
          "futureNested": { "rows": 3 }
        }
      ]
    }
    """

    private func decodeFixture() throws -> (BoardDocument, [String: JSONValue]) {
        let data = Data(fixtureJSON.utf8)
        let root = try JSONDecoder().decode(JSONValue.self, from: data).objectValue!
        let board = try ExcalidrawCodec.decode(data)
        return (board, root)
    }

    // MARK: - Decoding

    func testDecodeAllElementTypesAndFields() throws {
        let (board, _) = try decodeFixture()
        XCTAssertEqual(board.source, "https://excalidraw.com")
        XCTAssertEqual(board.appState["gridSize"]?.numberValue, 20)
        XCTAssertEqual(board.appState["customFlag"]?.boolValue, true)
        XCTAssertEqual(board.appState["nested"]?["b"]?.arrayValue?.count, 2)
        XCTAssertEqual(board.elements.count, 7)

        guard case .stroke(let stroke) = board.elements[0] else {
            return XCTFail("Expected freedraw stroke")
        }
        XCTAssertEqual(stroke.id, "stroke-1")
        XCTAssertEqual(stroke.penStyle, .fountain)
        XCTAssertEqual(stroke.points.count, 5)
        XCTAssertEqual(stroke.points[4].pressure, 1.0, accuracy: 1e-9)
        XCTAssertEqual(stroke.x, 20)
        XCTAssertEqual(stroke.width, 100)
        XCTAssertEqual(stroke.updated, 1_700_000_000_123)
        XCTAssertEqual(stroke.index, "a0")
        XCTAssertEqual(stroke.customData["author"]?.stringValue, "web")
        XCTAssertEqual(stroke.extraFields["extraElementFlag"]?.numberValue, 42)

        guard case .shape(let shape) = board.elements[1] else {
            return XCTFail("Expected rectangle")
        }
        XCTAssertEqual(shape.shapeKind, .rectangle)
        XCTAssertEqual(shape.fillStyle, .crossHatch)
        XCTAssertEqual(shape.strokeStyle, .dashed)
        XCTAssertEqual(shape.roundness, Roundness(type: 3))
        XCTAssertEqual(shape.boundElements, [BoundElementRef(id: "text-1", type: .text)])
        XCTAssertEqual(shape.groupIds, ["group-1"])
        XCTAssertEqual(shape.extraFields["webOnlyProperty"]?["deep"]?.arrayValue?.count, 3)

        guard case .text(let text) = board.elements[2] else {
            return XCTFail("Expected text")
        }
        XCTAssertEqual(text.text, "Hello\nWorld")
        XCTAssertEqual(text.containerId, "rect-1")
        XCTAssertEqual(text.fontFamily, .handDrawn)
        XCTAssertNil(text.excalidrawFontFamily)
        XCTAssertEqual(text.textAlign, .center)
        XCTAssertEqual(text.verticalAlign, .middle)
        XCTAssertEqual(text.lineHeight, 1.25)
        XCTAssertEqual(text.extraFields["autoResize"]?.boolValue, true)

        guard case .arrow(let arrow) = board.elements[3] else {
            return XCTFail("Expected arrow")
        }
        XCTAssertEqual(arrow.startBinding?.elementId, "rect-1")
        XCTAssertEqual(arrow.startBinding?.focus, 0.5)
        XCTAssertEqual(arrow.startBinding?.gap, 4)
        XCTAssertEqual(arrow.startBinding?.fixedPoint, Point2D(x: 1, y: 0.5))
        XCTAssertNil(arrow.endBinding)
        XCTAssertEqual(arrow.arrowheadStartStyle, .none)
        XCTAssertEqual(arrow.arrowheadEndStyle, .triangle)
        XCTAssertEqual(arrow.strokeStyle, .dotted)
        XCTAssertEqual(arrow.routingStyle, .curved)
        XCTAssertEqual(arrow.points.count, 3)

        guard case .frame(let frame) = board.elements[4] else {
            return XCTFail("Expected frame")
        }
        XCTAssertEqual(frame.name, "Section A")

        guard case .image(let image) = board.elements[5] else {
            return XCTFail("Expected image")
        }
        XCTAssertEqual(image.fileId, "file-img-1")
        XCTAssertEqual(image.mimeType, "image/png")

        guard case .unknown(let unknown) = board.elements[6] else {
            return XCTFail("Expected unknown embeddable element")
        }
        XCTAssertEqual(unknown.typeName, "embeddable")
        XCTAssertEqual(unknown.id, "embed-1")
        XCTAssertEqual(unknown.width, 320)
        XCTAssertEqual(unknown.raw["futureNested"]?["rows"]?.numberValue, 3)

        XCTAssertEqual(board.files["file-img-1"]?.dataURL, "data:image/png;base64,iVBORw0KGgo=")
        XCTAssertEqual(board.files["file-img-1"]?.extraFields["customFileKey"]?.stringValue, "keep-me")
    }

    // MARK: - Lossless round-trip

    func testRoundTripPreservesEveryFixtureField() throws {
        let (board, root) = try decodeFixture()
        let encodedData = try ExcalidrawCodec.encode(board)
        let encodedRoot = try JSONDecoder().decode(JSONValue.self, from: encodedData).objectValue!

        XCTAssertEqual(encodedRoot["type"]?.stringValue, "excalidraw")
        XCTAssertEqual(encodedRoot["version"]?.numberValue, 2)
        XCTAssertEqual(encodedRoot["source"]?.stringValue, "https://excalidraw.com")
        XCTAssertEqual(encodedRoot["appState"], root["appState"], "appState must round-trip verbatim")
        XCTAssertEqual(encodedRoot["files"], root["files"], "files map must round-trip verbatim")

        let originalElements = root["elements"]!.arrayValue!
        let encodedElements = encodedRoot["elements"]!.arrayValue!
        XCTAssertEqual(originalElements.count, encodedElements.count)
        for (index, original) in originalElements.enumerated() {
            let originalObject = original.objectValue!
            let encodedObject = encodedElements[index].objectValue!
            for (key, value) in originalObject {
                XCTAssertEqual(
                    encodedObject[key],
                    value,
                    "Element \(index) lost or altered key '\(key)'"
                )
            }
        }
    }

    func testDoubleRoundTripStability() throws {
        let (board, _) = try decodeFixture()
        let firstData = try ExcalidrawCodec.encode(board)
        let decodedAgain = try ExcalidrawCodec.decode(firstData)
        let secondData = try ExcalidrawCodec.encode(decodedAgain)

        XCTAssertEqual(board.elements, decodedAgain.elements)
        XCTAssertEqual(board.appState, decodedAgain.appState)
        XCTAssertEqual(board.files, decodedAgain.files)
        XCTAssertEqual(board.extraFields, decodedAgain.extraFields)
        XCTAssertEqual(board.source, decodedAgain.source)

        let firstRoot = try JSONDecoder().decode(JSONValue.self, from: firstData)
        let secondRoot = try JSONDecoder().decode(JSONValue.self, from: secondData)
        XCTAssertEqual(firstRoot, secondRoot, "Encode -> decode -> encode must be byte-stable semantically")
    }

    func testUnknownElementRoundTripsRawJSONVerbatim() throws {
        let (board, root) = try decodeFixture()
        let unknown = try XCTUnwrap(board.elements.last)
        guard case .unknown(let raw) = unknown else { return XCTFail("Expected unknown") }
        let original = root["elements"]!.arrayValue![6]
        XCTAssertEqual(JSONValue.object(raw.raw), original)

        let encoded = ExcalidrawCodec.encodeElement(unknown)
        XCTAssertEqual(JSONValue.object(encoded), original)
    }

    // MARK: - Programmatic encode/decode

    func testProgrammaticBoardExportsStandardExcalidrawV2() throws {
        let stroke = StrokeElement(
            id: "s1",
            points: [
                StrokePoint(x: 10, y: 10, pressure: 0.4),
                StrokePoint(x: 40, y: 30, pressure: 0.8),
            ],
            penStyle: .brush,
            strokeColor: "#1971c2",
            strokeWidth: 6,
            opacity: 1,
            seed: 12
        )
        let rect = ShapeElement(
            id: "r1",
            x: 100,
            y: 100,
            width: 200,
            height: 120,
            strokeColor: "#e03131",
            backgroundColor: "#ffc9c9",
            roughness: 2,
            seed: 34,
            shapeKind: .rectangle,
            fillStyle: .zigzag,
            strokeStyle: .dashed,
            roundness: .adaptive,
            boundElements: [BoundElementRef(id: "t1", type: .text)]
        )
        let text = TextElement(
            id: "t1",
            x: 150,
            y: 148,
            width: 100,
            height: 24,
            text: "Bound",
            fontSize: 20,
            fontFamily: .code,
            textAlign: .center,
            verticalAlign: .middle,
            containerId: "r1"
        )
        let arrow = ArrowElement(
            id: "a1",
            x: 300,
            y: 160,
            width: 140,
            height: 20,
            roughness: 1,
            seed: 56,
            points: [Point2D(x: 0, y: 0), Point2D(x: 140, y: 20)],
            strokeStyle: .solid,
            elbowed: true,
            startBinding: ArrowBinding(elementId: "r1", focus: 0.2, gap: 4, fixedPoint: Point2D(x: 1, y: 0.5)),
            endBinding: nil,
            arrowheadStartStyle: .dot,
            arrowheadEndStyle: .crowfootMany
        )
        let frame = FrameElement(id: "f1", x: 0, y: 0, width: 600, height: 400, name: "Board Frame")
        let imageFile = ExcalidrawEmbeddedFile(
            id: "file-1",
            mimeType: "image/jpeg",
            dataURL: "data:image/jpeg;base64,/9j/4AAQ",
            created: 100,
            lastRetrieved: 200
        )
        let image = ImageElement(
            id: "i1",
            x: 420,
            y: 240,
            width: 120,
            height: 90,
            fileId: "file-1",
            mimeType: "image/jpeg"
        )
        let unknown = UnknownElement(
            id: "u1",
            type: "magicframe",
            x: 10,
            y: 20,
            width: 30,
            height: 40,
            fields: ["prompt": "future", "nested": ["k": 1]]
        )
        let board = BoardDocument(
            title: "Codec Test",
            elements: [.stroke(stroke), .shape(rect), .text(text), .arrow(arrow), .frame(frame), .image(image), .unknown(unknown)],
            appState: ["viewBackgroundColor": "#ffffff", "zoom": ["value": 1.25]],
            files: ["file-1": imageFile],
            source: "https://inkdraw.app",
            extraFields: ["customRoot": ["hello": "world"]]
        )

        let data = try ExcalidrawCodec.encode(board)
        let root = try JSONDecoder().decode(JSONValue.self, from: data).objectValue!
        XCTAssertEqual(root["type"]?.stringValue, "excalidraw")
        XCTAssertEqual(root["version"]?.numberValue, 2)
        XCTAssertEqual(root["source"]?.stringValue, "https://inkdraw.app")
        XCTAssertEqual(root["customRoot"]?["hello"]?.stringValue, "world")
        XCTAssertEqual(root["files"]?["file-1"]?["mimeType"]?.stringValue, "image/jpeg")

        let elements = root["elements"]!.arrayValue!.compactMap { $0.objectValue }
        XCTAssertEqual(elements[0]["type"]?.stringValue, "freedraw")
        XCTAssertEqual(elements[0]["customData"]?["inkDraw"]?["penStyle"]?.stringValue, "brush")
        XCTAssertEqual(elements[0]["points"]?.arrayValue?.count, 2)
        XCTAssertEqual(elements[0]["pressures"]?.arrayValue?.count, 2)
        XCTAssertEqual(elements[0]["opacity"]?.numberValue, 100)
        XCTAssertEqual(elements[1]["type"]?.stringValue, "rectangle")
        XCTAssertEqual(elements[1]["fillStyle"]?.stringValue, "zigzag")
        XCTAssertEqual(elements[1]["strokeStyle"]?.stringValue, "dashed")
        XCTAssertEqual(elements[1]["roundness"]?["type"]?.numberValue, 3)
        XCTAssertEqual(elements[2]["type"]?.stringValue, "text")
        XCTAssertEqual(elements[2]["containerId"]?.stringValue, "r1")
        XCTAssertEqual(elements[2]["fontFamily"]?.numberValue, 3)
        XCTAssertEqual(elements[3]["type"]?.stringValue, "arrow")
        XCTAssertEqual(elements[3]["startArrowhead"]?.stringValue, "dot")
        XCTAssertEqual(elements[3]["endArrowhead"]?.stringValue, "crowfoot_many")
        XCTAssertEqual(elements[3]["elbowed"]?.boolValue, true)
        XCTAssertEqual(elements[3]["startBinding"]?["elementId"]?.stringValue, "r1")
        XCTAssertEqual(elements[3]["startBinding"]?["fixedPoint"]?.arrayValue?.count, 2)
        XCTAssertEqual(elements[4]["name"]?.stringValue, "Board Frame")
        XCTAssertEqual(elements[5]["fileId"]?.stringValue, "file-1")
        XCTAssertEqual(elements[6]["type"]?.stringValue, "magicframe")
        XCTAssertEqual(elements[6]["prompt"]?.stringValue, "future")

        let decoded = try ExcalidrawCodec.decode(data)
        XCTAssertEqual(decoded.appState, board.appState)
        XCTAssertEqual(decoded.files, board.files)
        XCTAssertEqual(decoded.extraFields, board.extraFields)
        XCTAssertEqual(decoded.elements.count, board.elements.count)
        // Freedraw round-trip injects the ADR-0004 `customData.inkDraw.penStyle`
        // hint, so compare decoded Stroke fields explicitly.
        if case .stroke(let decodedStroke) = decoded.elements[0] {
            XCTAssertEqual(decodedStroke.penStyle, .brush)
            XCTAssertEqual(decodedStroke.points.count, 2)
            XCTAssertEqual(
                decodedStroke.customData["inkDraw"]?["penStyle"]?.stringValue,
                "brush"
            )
        } else {
            XCTFail("Expected stroke")
        }
        XCTAssertEqual(Array(decoded.elements.dropFirst()), Array(board.elements.dropFirst()))
        if case .shape(let decodedShape) = decoded.elements[1] {
            XCTAssertEqual(decodedShape.shapeKind, .rectangle)
            XCTAssertEqual(decodedShape.roundness, .adaptive)
            XCTAssertEqual(decodedShape.effectiveCornerRadius, 30, accuracy: 1e-9)
        } else {
            XCTFail("Expected shape")
        }
        if case .arrow(let decodedArrow) = decoded.elements[3] {
            XCTAssertEqual(decodedArrow.arrowheadStartStyle, .dot)
            XCTAssertEqual(decodedArrow.arrowheadEndStyle, .crowfootMany)
            XCTAssertEqual(decodedArrow.routingStyle, .elbowed)
            XCTAssertEqual(decodedArrow.startBinding, arrow.startBinding)
        } else {
            XCTFail("Expected arrow")
        }
    }

    func testNonStandardFontFamilyRoundTripsVerbatim() throws {
        let json = """
        {
          "type": "excalidraw",
          "version": 2,
          "elements": [
            {
              "id": "t",
              "type": "text",
              "x": 0, "y": 0, "width": 40, "height": 20, "angle": 0,
              "strokeColor": "#1e1e1e", "backgroundColor": "transparent",
              "fillStyle": "solid", "strokeWidth": 2, "strokeStyle": "solid",
              "roughness": 1, "opacity": 100, "groupIds": [], "frameId": null,
              "index": "a0", "roundness": null, "seed": 1, "version": 1,
              "versionNonce": 1, "isDeleted": false, "boundElements": null,
              "updated": 1, "link": null, "locked": false,
              "text": "Hi", "fontSize": 20, "fontFamily": 5,
              "textAlign": "left", "verticalAlign": "top", "containerId": null,
              "originalText": "Hi", "autoResize": true, "lineHeight": 1.25
            }
          ],
          "appState": {},
          "files": {}
        }
        """
        let board = try ExcalidrawCodec.decode(Data(json.utf8))
        guard case .text(let text) = try XCTUnwrap(board.elements.first) else {
            return XCTFail("Expected text")
        }
        XCTAssertEqual(text.fontFamily, .handDrawn)
        XCTAssertEqual(text.excalidrawFontFamily, 5)
        let encoded = try ExcalidrawCodec.encode(board)
        let root = try JSONDecoder().decode(JSONValue.self, from: encoded).objectValue!
        let element = root["elements"]!.arrayValue![0].objectValue!
        XCTAssertEqual(element["fontFamily"]?.numberValue, 5)
    }

    func testInvalidDocumentsThrow() {
        XCTAssertThrowsError(try ExcalidrawCodec.decode(Data("not json".utf8)))
        XCTAssertThrowsError(try ExcalidrawCodec.decode(Data("[]".utf8)))
        XCTAssertThrowsError(try ExcalidrawCodec.decode(Data("{\"type\":\"excalidraw\",\"version\":2}".utf8)))
    }
}
