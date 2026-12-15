import XCTest
@testable import InkCore

final class ClipboardPayloadTests: XCTestCase {

    private func makePayload() -> ClipboardPayload {
        let shape = ShapeElement(
            id: "shape-1",
            x: 40,
            y: 60,
            width: 200,
            height: 100,
            strokeColor: "#1e1e1e",
            backgroundColor: "#ffc9c9",
            roughness: 1,
            seed: 5,
            groupIds: ["group-a"],
            shapeKind: .rectangle,
            fillStyle: .solid,
            boundElements: [BoundElementRef(id: "text-1", type: .text)]
        )
        let text = TextElement(
            id: "text-1",
            x: 80,
            y: 90,
            width: 120,
            height: 30,
            strokeColor: "#1e1e1e",
            seed: 6,
            groupIds: ["group-a"],
            text: "Hello",
            fontSize: 20,
            textAlign: .center,
            verticalAlign: .middle,
            containerId: "shape-1"
        )
        let arrow = ArrowElement(
            id: "arrow-1",
            x: 250,
            y: 100,
            width: 140,
            height: 20,
            strokeColor: "#1971c2",
            roughness: 1,
            seed: 7,
            groupIds: ["group-a"],
            points: [Point2D(x: 0, y: 0), Point2D(x: 140, y: 20)],
            startBinding: ArrowBinding(elementId: "shape-1", focus: 0.5, gap: 2),
            arrowheadEndStyle: .arrow
        )
        let image = ImageElement(
            id: "image-1",
            x: 400,
            y: 300,
            width: 100,
            height: 80,
            fileId: "file-1",
            mimeType: "image/png"
        )
        let file = ExcalidrawEmbeddedFile(
            id: "file-1",
            mimeType: "image/png",
            dataURL: "data:image/png;base64,iVBORw0KGgo=",
            created: 10,
            lastRetrieved: 20
        )
        return ClipboardPayload(
            sourceMode: .board,
            sourceIsDark: true,
            elements: [.shape(shape), .text(text), .arrow(arrow), .image(image)],
            embeddedFiles: ["file-1": file]
        )
    }

    // MARK: - Color adaptation

    func testDarkBoardToLightNotebookConvertsColorsToLegibleScenario() throws {
        let payload = makePayload()
        let result = payload.paste(
            into: .notebook,
            destinationIsDark: false,
            destinationPaperTheme: .light
        )
        let sourceContext = ColorMath.ColorContext.boardDark
        let destinationContext = ColorMath.ColorContext.notebook(.light)

        XCTAssertEqual(result.elements.count, 4)
        if case .shape(let shape) = result.elements[0] {
            let expectedStroke = ColorMath.convertStoredColor("#1e1e1e", from: sourceContext, to: destinationContext)
            let expectedFill = ColorMath.convertStoredColor("#ffc9c9", from: sourceContext, to: destinationContext)
            XCTAssertEqual(shape.strokeColor, expectedStroke)
            XCTAssertEqual(shape.backgroundColor, expectedFill)
            // Dark ink on a light page.
            let displayedStroke = ColorMath.displayedColor(forStoredHex: shape.strokeColor, context: destinationContext)
            XCTAssertLessThan(displayedStroke.luminance, 0.35)
        } else {
            XCTFail("Expected shape")
        }
        if case .arrow(let arrow) = result.elements[2] {
            let expected = ColorMath.convertStoredColor("#1971c2", from: sourceContext, to: destinationContext)
            XCTAssertEqual(arrow.strokeColor, expected)
        } else {
            XCTFail("Expected arrow")
        }
    }

    func testDarkBoardToDarkNotebookProducesLightInkOnDarkPaper() throws {
        let payload = makePayload()
        let result = payload.paste(
            into: .notebook,
            destinationIsDark: true,
            destinationPaperTheme: .dark
        )
        let destinationContext = ColorMath.ColorContext.notebook(.dark)
        if case .shape(let shape) = result.elements[0] {
            let expected = ColorMath.convertStoredColor(
                "#1e1e1e",
                from: .boardDark,
                to: destinationContext
            )
            XCTAssertEqual(shape.strokeColor, expected)
            let displayed = ColorMath.displayedColor(forStoredHex: shape.strokeColor, context: destinationContext)
            // Stored literal light ink visible on dark paper.
            XCTAssertGreaterThan(displayed.luminance, 0.65)
        } else {
            XCTFail("Expected shape")
        }
    }

    func testDarkNotebookToLightBoardMapsBackToCanonicalDarkInk() throws {
        let storedLightInk = ColorMath.toHex(ColorMath.darkModeFilter(RGBA(r: 0.118, g: 0.118, b: 0.118)))
        let shape = ShapeElement(
            id: "s",
            x: 0,
            y: 0,
            width: 80,
            height: 40,
            strokeColor: storedLightInk,
            backgroundColor: "transparent"
        )
        let payload = ClipboardPayload(
            sourceMode: .notebook,
            sourceIsDark: true,
            elements: [.shape(shape)]
        )
        let result = payload.paste(into: .board, destinationIsDark: false)
        guard case .shape(let pasted) = result.elements[0] else {
            return XCTFail("Expected shape")
        }
        XCTAssertEqual(
            pasted.strokeColor,
            ColorMath.convertStoredColor(
                storedLightInk,
                from: .notebook(.dark),
                to: .boardLight
            )
        )
        // Board canonical color renders light through the dark filter, and
        // dark on a light board.
        let displayedLightBoard = ColorMath.displayedColor(
            forStoredHex: pasted.strokeColor,
            context: .boardLight
        )
        XCTAssertLessThan(displayedLightBoard.luminance, 0.35)
        let displayedDarkBoard = ColorMath.displayedColor(
            forStoredHex: pasted.strokeColor,
            context: .boardDark
        )
        XCTAssertGreaterThan(displayedDarkBoard.luminance, 0.65)
    }

    func testNotebookThemeCrossPasteLightToDarkConvertsLiteralColor() throws {
        let shape = ShapeElement(
            id: "s",
            x: 0,
            y: 0,
            width: 80,
            height: 40,
            strokeColor: "#1e1e1e",
            backgroundColor: "#ffec99"
        )
        let payload = ClipboardPayload(
            sourceMode: .notebook,
            sourceIsDark: false,
            elements: [.shape(shape)]
        )
        let result = payload.paste(
            into: .notebook,
            destinationIsDark: true,
            destinationPaperTheme: .dark
        )
        guard case .shape(let pasted) = result.elements[0] else {
            return XCTFail("Expected shape")
        }
        XCTAssertEqual(
            pasted.strokeColor,
            ColorMath.convertStoredColor(
                "#1e1e1e",
                from: .notebook(.light),
                to: .notebook(.dark)
            )
        )
        XCTAssertNotEqual(pasted.strokeColor, "#1e1e1e")
        let displayed = ColorMath.displayedColor(
            forStoredHex: pasted.strokeColor,
            context: .notebook(.dark)
        )
        XCTAssertGreaterThan(displayed.luminance, 0.65)
    }

    func testSameContextPastePreservesColorsAndImages() throws {
        let payload = makePayload()
        let result = payload.paste(
            into: .board,
            destinationIsDark: true,
            destinationPaperTheme: nil
        )
        guard case .shape(let shape) = result.elements[0],
              case .image(let image) = result.elements[3]
        else {
            return XCTFail("Unexpected elements")
        }
        XCTAssertEqual(shape.strokeColor, "#1e1e1e")
        XCTAssertEqual(shape.backgroundColor, "#ffc9c9")
        // ADR-0005: images are never inverted or recolored.
        XCTAssertEqual(image.strokeColor, "transparent")
        XCTAssertEqual(image.backgroundColor, "transparent")
        XCTAssertEqual(image.fileId, "file-1")
        XCTAssertEqual(result.embeddedFiles["file-1"]?.dataURL, "data:image/png;base64,iVBORw0KGgo=")
    }

    // MARK: - Fresh IDs & bindings

    func testPasteRemapsIDsAndPreservesBindingsGroupsAndText() throws {
        let payload = makePayload()
        let result = payload.paste(into: .notebook, destinationIsDark: false, destinationPaperTheme: .light)
        let originalIDs = Set(payload.elements.map(\.id))
        let newIDs = result.elements.map(\.id)
        XCTAssertEqual(Set(newIDs).count, newIDs.count)
        XCTAssertTrue(Set(newIDs).isDisjoint(with: originalIDs))

        let idMap = Dictionary(uniqueKeysWithValues: zip(payload.elements.map(\.id), newIDs))
        guard case .shape(let shape) = result.elements[0],
              case .text(let text) = result.elements[1],
              case .arrow(let arrow) = result.elements[2]
        else {
            return XCTFail("Unexpected elements")
        }
        XCTAssertEqual(arrow.startBinding?.elementId, idMap["shape-1"])
        XCTAssertEqual(text.containerId, idMap["shape-1"])
        XCTAssertEqual(shape.boundElements, [BoundElementRef(id: idMap["text-1"] ?? "", type: .text)])
        XCTAssertEqual(Set(shape.groupIds), Set(text.groupIds))
        XCTAssertEqual(Set(shape.groupIds), Set(arrow.groupIds))
        XCTAssertEqual(shape.groupIds.count, 1)
        XCTAssertFalse(shape.groupIds.contains("group-a"))

        // Two pastes are independent copies.
        let second = payload.paste(into: .notebook, destinationIsDark: false)
        XCTAssertTrue(Set(second.elements.map(\.id)).isDisjoint(with: Set(newIDs)))
    }

    func testPasteAtDropPointCentersBounds() throws {
        let payload = makePayload()
        let bounds = try XCTUnwrap(ElementRemapper.boundingBox(of: payload.elements))
        let dropPoint = Point2D(x: 500, y: 700)
        let result = payload.paste(
            at: dropPoint,
            into: .notebook,
            destinationIsDark: false,
            destinationPaperTheme: .cream
        )
        let pastedBounds = try XCTUnwrap(ElementRemapper.boundingBox(of: result.elements))
        XCTAssertEqual(pastedBounds.center.x, dropPoint.x, accuracy: 1e-6)
        XCTAssertEqual(pastedBounds.center.y, dropPoint.y, accuracy: 1e-6)
        XCTAssertEqual(pastedBounds.width, bounds.width, accuracy: 1e-6)
        XCTAssertEqual(pastedBounds.height, bounds.height, accuracy: 1e-6)
    }

    func testPayloadSerializationRoundTrip() throws {
        let payload = makePayload()
        let data = try payload.encoded()
        let decoded = try ClipboardPayload.decode(from: data)
        XCTAssertEqual(decoded, payload)
    }
}
