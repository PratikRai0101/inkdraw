import XCTest
@testable import InkCore

final class SelectionEngineTests: XCTestCase {

    private func rect(
        id: String,
        x: Double,
        y: Double,
        width: Double,
        height: Double,
        angle: Double = 0,
        groupIds: [String] = [],
        locked: Bool = false
    ) -> CanvasElement {
        .shape(
            ShapeElement(
                id: id,
                x: x,
                y: y,
                width: width,
                height: height,
                angle: angle,
                groupIds: groupIds,
                locked: locked,
                shapeKind: .rectangle
            )
        )
    }

    // MARK: - Hit testing

    func testHitTestUnrotatedAndRotatedShapesWithRTree() {
        let base = rect(id: "base", x: 100, y: 100, width: 120, height: 80)
        let rotated = rect(id: "rotated", x: 300, y: 160, width: 140, height: 60, angle: .pi / 4)
        let elements = [base, rotated]

        XCTAssertEqual(
            SelectionEngine.hitTest(point: Point2D(x: 150, y: 140), elements: elements, tolerance: 4),
            "base"
        )
        XCTAssertNil(
            SelectionEngine.hitTest(point: Point2D(x: 600, y: 600), elements: elements, tolerance: 4)
        )

        let tree = RTree<String>(maxEntries: 8)
        for element in elements {
            tree.insert(id: element.id, rect: ElementGeometry.worldBounds(of: element))
        }

        let element = rotated
        let hitWorld = ElementGeometry.localToWorld(Point2D(x: 10, y: 10), element: element)
        XCTAssertEqual(
            SelectionEngine.hitTest(
                point: hitWorld,
                elements: elements,
                tolerance: 3,
                spatialIndex: tree
            ),
            "rotated"
        )

        // A point that lies inside the unrotated AABB corner but outside the
        // 45°-rotated rectangle must miss at tight tolerance.
        let outsideWorld = ElementGeometry.localToWorld(Point2D(x: -25, y: -25), element: element)
        XCTAssertNil(
            SelectionEngine.hitTest(
                point: outsideWorld,
                elements: elements,
                tolerance: 2,
                spatialIndex: tree
            )
        )
    }

    func testHitTestStrokeUsesPolylineDistance() {
        let stroke = StrokeElement(
            id: "s",
            x: 0,
            y: 0,
            width: 100,
            height: 0,
            strokeWidth: 4,
            points: [StrokePoint(x: 0, y: 0), StrokePoint(x: 50, y: 0), StrokePoint(x: 100, y: 0)]
        )
        let elements: [CanvasElement] = [.stroke(stroke)]
        XCTAssertEqual(
            SelectionEngine.hitTest(point: Point2D(x: 50, y: 6), elements: elements, tolerance: 4),
            "s"
        )
        XCTAssertNil(
            SelectionEngine.hitTest(point: Point2D(x: 50, y: 40), elements: elements, tolerance: 4)
        )
    }

    // MARK: - Box + lasso + groups

    func testBoxSelectIntersectAndContainAndGroupAwareness() {
        let a = rect(id: "a", x: 0, y: 0, width: 100, height: 100, groupIds: ["g1"])
        let b = rect(id: "b", x: 300, y: 0, width: 100, height: 100, groupIds: ["g1"])
        let c = rect(id: "c", x: 600, y: 0, width: 100, height: 100)
        let locked = rect(id: "locked", x: 0, y: 300, width: 100, height: 100, locked: true)
        let elements = [a, b, c, locked]

        let marquee = Rect2D(x: -10, y: -10, width: 130, height: 130)
        let selected = SelectionEngine.boxSelect(rect: marquee, elements: elements)
        XCTAssertEqual(selected, ["a", "b"], "Group selection must pull in grouped peers")

        let contained = SelectionEngine.boxSelect(
            rect: Rect2D(x: -10, y: -10, width: 730, height: 150),
            elements: elements,
            mode: .contain
        )
        XCTAssertEqual(contained, ["a", "b", "c"])

        let lockedSelect = SelectionEngine.boxSelect(
            rect: Rect2D(x: -10, y: 250, width: 200, height: 200),
            elements: elements
        )
        XCTAssertTrue(lockedSelect.isEmpty)
        let includeLocked = SelectionEngine.boxSelect(
            rect: Rect2D(x: -10, y: 250, width: 200, height: 200),
            elements: elements,
            includeLocked: true
        )
        XCTAssertEqual(includeLocked, ["locked"])
    }

    func testLassoSelectPointInPolygonAndEdgeIntersection() {
        let inside = rect(id: "inside", x: 100, y: 100, width: 60, height: 60)
        let crossed = rect(id: "crossed", x: 240, y: 100, width: 120, height: 80)
        let far = rect(id: "far", x: 800, y: 800, width: 60, height: 60)
        let elements = [inside, crossed, far]

        // Triangle lasso fully containing "inside" and cutting across "crossed".
        let lasso = [
            Point2D(x: 50, y: 50),
            Point2D(x: 380, y: 120),
            Point2D(x: 120, y: 260),
        ]
        XCTAssertTrue(SelectionEngine.pointInPolygon(Point2D(x: 130, y: 130), polygon: lasso))
        XCTAssertFalse(SelectionEngine.pointInPolygon(Point2D(x: 850, y: 850), polygon: lasso))

        let selected = SelectionEngine.lassoSelect(polygon: lasso, elements: elements)
        XCTAssertTrue(selected.contains("inside"))
        XCTAssertTrue(selected.contains("crossed"), "Lasso edge crossing must select the element")
        XCTAssertFalse(selected.contains("far"))
    }

    func testExpandToGroupsAndGroupUngroup() {
        var elements: [CanvasElement] = [
            rect(id: "a", x: 0, y: 0, width: 50, height: 50),
            rect(id: "b", x: 100, y: 0, width: 50, height: 50),
            rect(id: "c", x: 200, y: 0, width: 50, height: 50),
        ]
        elements = SelectionEngine.group(elements: elements, ids: ["a", "b"], groupId: "grp")
        let expanded = SelectionEngine.expandToGroups(ids: ["a"], elements: elements)
        XCTAssertEqual(expanded, ["a", "b"])
        XCTAssertEqual(elements[0].groupIds, ["grp"])
        XCTAssertTrue(elements[2].groupIds.isEmpty)

        elements = SelectionEngine.ungroup(elements: elements, ids: ["a", "b"])
        XCTAssertEqual(SelectionEngine.expandToGroups(ids: ["a"], elements: elements), ["a"])
    }

    // MARK: - Transforms

    func testTranslateMovesBoundTextAndReroutesBoundArrow() {
        let container = rect(id: "container", x: 100, y: 100, width: 200, height: 120)
        let boundText = CanvasElement.text(
            TextElement(
                id: "text",
                x: 160,
                y: 148,
                width: 80,
                height: 24,
                text: "Hi",
                textAlign: .center,
                verticalAlign: .middle,
                containerId: "container"
            )
        )
        let target = rect(id: "target", x: 420, y: 100, width: 120, height: 120)
        let arrow = ArrowElement(
            id: "arrow",
            x: 300,
            y: 160,
            width: 120,
            height: 0,
            points: [Point2D(x: 0, y: 0), Point2D(x: 120, y: 0)],
            startBinding: ArrowBinding(elementId: "container", focus: 0, gap: 0, fixedPoint: Point2D(x: 1, y: 0.5)),
            endBinding: ArrowBinding(elementId: "target", focus: 0, gap: 0, fixedPoint: Point2D(x: 0, y: 0.5))
        )
        let elements: [CanvasElement] = [container, boundText, target, .arrow(arrow)]
        let beforeArrow = ShapeSnapper.worldEndpoints(of: arrow)

        let moved = SelectionEngine.translate(
            elements: elements,
            ids: ["container"],
            by: Point2D(x: 40, y: 30)
        )

        guard case .shape(let movedContainer) = moved[0] else { return XCTFail("Missing container") }
        XCTAssertEqual(movedContainer.x, 140)
        XCTAssertEqual(movedContainer.y, 130)

        guard case .text(let movedText) = moved[1] else { return XCTFail("Missing text") }
        XCTAssertEqual(movedText.x + movedText.width * 0.5, movedContainer.x + movedContainer.width * 0.5, accuracy: 1e-6)
        XCTAssertEqual(movedText.y + movedText.height * 0.5, movedContainer.y + movedContainer.height * 0.5, accuracy: 1e-6)

        guard case .arrow(let movedArrow) = moved[3] else { return XCTFail("Missing arrow") }
        let afterArrow = ShapeSnapper.worldEndpoints(of: movedArrow)
        XCTAssertEqual(afterArrow.start.x, beforeArrow.start.x + 40, accuracy: 1e-6)
        XCTAssertEqual(afterArrow.start.y, beforeArrow.start.y + 30, accuracy: 1e-6)
        XCTAssertEqual(afterArrow.end.x, beforeArrow.end.x, accuracy: 1e-6)

        guard case .shape(let targetShape) = moved[2] else { return XCTFail("Missing target") }
        XCTAssertEqual(targetShape.x, 420, "Unselected shape must not move")
    }

    func testResizeScalesShapeAndRecentersBoundText() {
        let container = rect(id: "container", x: 100, y: 100, width: 200, height: 100)
        let text = CanvasElement.text(
            TextElement(
                id: "text",
                x: 150,
                y: 138,
                width: 100,
                height: 24,
                text: "Bound",
                textAlign: .center,
                verticalAlign: .middle,
                containerId: "container"
            )
        )
        let elements: [CanvasElement] = [container, text]
        let initialBounds = Rect2D(x: 100, y: 100, width: 200, height: 100)
        let resized = SelectionEngine.resize(
            elements: elements,
            ids: ["container"],
            initialBounds: initialBounds,
            handle: .bottomRight,
            to: Point2D(x: 400, y: 300)
        )
        guard case .shape(let shape) = resized[0] else { return XCTFail("Missing shape") }
        XCTAssertEqual(shape.width, 300, accuracy: 1e-6)
        XCTAssertEqual(shape.height, 200, accuracy: 1e-6)
        guard case .text(let resizedText) = resized[1] else { return XCTFail("Missing text") }
        XCTAssertEqual(
            resizedText.x + resizedText.width * 0.5,
            shape.x + shape.width * 0.5,
            accuracy: 1e-6
        )
        XCTAssertEqual(
            resizedText.y + resizedText.height * 0.5,
            shape.y + shape.height * 0.5,
            accuracy: 1e-6
        )
    }

    func testRotateRotatesShapeAndBoundText() {
        let container = rect(id: "container", x: 100, y: 100, width: 200, height: 100)
        let text = CanvasElement.text(
            TextElement(
                id: "text",
                x: 160,
                y: 138,
                width: 80,
                height: 24,
                text: "Rotate",
                textAlign: .center,
                verticalAlign: .middle,
                containerId: "container"
            )
        )
        let elements: [CanvasElement] = [container, text]
        let pivot = Point2D(x: 150, y: 150)
        let rotated = SelectionEngine.rotate(
            elements: elements,
            ids: ["container"],
            by: .pi / 2,
            around: pivot
        )
        guard case .shape(let shape) = rotated[0] else { return XCTFail("Missing shape") }
        XCTAssertEqual(shape.angle, .pi / 2, accuracy: 1e-9)
        // Center rotates from (200,150) to (150,200).
        XCTAssertEqual(shape.x + shape.width * 0.5, 150, accuracy: 1e-6)
        XCTAssertEqual(shape.y + shape.height * 0.5, 200, accuracy: 1e-6)
        guard case .text(let rotatedText) = rotated[1] else { return XCTFail("Missing text") }
        XCTAssertEqual(rotatedText.angle, .pi / 2, accuracy: 1e-9)
        XCTAssertEqual(
            rotatedText.x + rotatedText.width * 0.5,
            shape.x + shape.width * 0.5,
            accuracy: 1e-6
        )
        XCTAssertEqual(
            rotatedText.y + rotatedText.height * 0.5,
            shape.y + shape.height * 0.5,
            accuracy: 1e-6
        )
    }

    func testBoundTextCenteringInsideContainer() {
        let container = rect(id: "c", x: 100, y: 100, width: 200, height: 120)
        let text = CanvasElement.text(
            TextElement(
                id: "t",
                x: 0,
                y: 0,
                width: 80,
                height: 30,
                text: "Centered",
                textAlign: .center,
                verticalAlign: .middle,
                containerId: "c"
            )
        )
        let recentered = SelectionEngine.recenterBoundText(elements: [container, text])
        guard case .text(let centered) = recentered[1] else { return XCTFail("Missing text") }
        XCTAssertEqual(centered.x, 160, accuracy: 1e-9)
        XCTAssertEqual(centered.y, 145, accuracy: 1e-9)
        XCTAssertEqual(centered.angle, 0)
    }

    func testDuplicateGroupZOrderAndAlign() {
        let a = rect(id: "a", x: 100, y: 100, width: 80, height: 60)
        let text = CanvasElement.text(
            TextElement(
                id: "t",
                x: 120,
                y: 118,
                width: 40,
                height: 24,
                text: "Hi",
                containerId: "a"
            )
        )
        let b = rect(id: "b", x: 400, y: 220, width: 60, height: 40)
        var elements: [CanvasElement] = [a, text, b]

        let copies = SelectionEngine.duplicateElements(in: elements, ids: ["a"], offset: Point2D(x: 20, y: 20))
        XCTAssertEqual(copies.count, 2, "Container + bound text should duplicate together")
        let copyIDs = Set(copies.map(\.id))
        XCTAssertEqual(copyIDs.count, 2)
        XCTAssertFalse(copyIDs.contains("a"))
        guard case .shape(let copiedShape) = copies[0] else { return XCTFail("Missing copied shape") }
        XCTAssertEqual(copiedShape.x, 120)
        XCTAssertEqual(copiedShape.y, 120)
        guard case .text(let copiedText) = copies[1] else { return XCTFail("Missing copied text") }
        XCTAssertEqual(copiedText.containerId, copiedShape.id)

        elements = SelectionEngine.bringForward(elements: elements, ids: ["a"])
        XCTAssertEqual(elements.map(\.id), ["t", "a", "b"])
        elements = SelectionEngine.sendToBack(elements: elements, ids: ["b"])
        XCTAssertEqual(elements.map(\.id), ["b", "t", "a"])
        elements = SelectionEngine.bringToFront(elements: elements, ids: ["t"])
        XCTAssertEqual(elements.map(\.id), ["b", "a", "t"])
        elements = SelectionEngine.sendBackward(elements: elements, ids: ["t"])
        XCTAssertEqual(elements.map(\.id), ["b", "t", "a"])

        let aligned = SelectionEngine.align(elements: elements, ids: ["b", "a"], mode: .left)
        guard case .shape(let alignedA) = aligned.first(where: { $0.id == "a" }),
              case .shape(let alignedB) = aligned.first(where: { $0.id == "b" })
        else { return XCTFail("Missing shapes") }
        XCTAssertEqual(alignedA.x, alignedB.x, accuracy: 1e-6)
    }

    func testSelectionHandlePositions() {
        let bounds = Rect2D(x: 10, y: 20, width: 100, height: 60)
        let handles = SelectionEngine.handlePositions(for: bounds)
        XCTAssertEqual(handles.count, 8)
        XCTAssertEqual(handles[.topLeft], Point2D(x: 10, y: 20))
        XCTAssertEqual(handles[.bottomRight], Point2D(x: 110, y: 80))
        XCTAssertEqual(handles[.top], Point2D(x: 60, y: 20))
        XCTAssertEqual(handles[.left], Point2D(x: 10, y: 50))
        XCTAssertEqual(
            SelectionEngine.rotationHandlePosition(for: bounds, offset: 30),
            Point2D(x: 60, y: -10)
        )
        XCTAssertEqual(
            SelectionEngine.handle(at: Point2D(x: 111, y: 81), bounds: bounds, tolerance: 6),
            .bottomRight
        )
    }

    // MARK: - SVG export

    private final class XMLValidatorDelegate: NSObject, XMLParserDelegate {
        var error: Error?
        func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
            error = parseError
        }
    }

    private func parseXML(_ xml: String) -> XMLValidatorDelegate {
        let delegate = XMLValidatorDelegate()
        let parser = XMLParser(data: Data(xml.utf8))
        parser.delegate = delegate
        XCTAssertTrue(parser.parse(), "SVG must be well-formed XML")
        return delegate
    }

    func testSVGExportIsValidStandaloneXML() {
        let shape = CanvasElement.shape(
            ShapeElement(
                id: "r",
                x: 100,
                y: 80,
                width: 200,
                height: 120,
                strokeColor: "#e03131",
                backgroundColor: "#ffc9c9",
                strokeWidth: 2,
                roughness: 1,
                seed: 7,
                shapeKind: .rectangle,
                fillStyle: .hachure,
                strokeStyle: .dashed
            )
        )
        let ellipse = CanvasElement.shape(
            ShapeElement(
                id: "e",
                x: 360,
                y: 80,
                width: 160,
                height: 100,
                backgroundColor: "#b2f2bb",
                roughness: 0,
                shapeKind: .ellipse,
                fillStyle: .solid
            )
        )
        let arrow = CanvasElement.arrow(
            ArrowElement(
                id: "a",
                x: 300,
                y: 200,
                width: 120,
                height: 40,
                points: [Point2D(x: 0, y: 0), Point2D(x: 120, y: 40)],
                arrowheadEndStyle: .triangle
            )
        )
        let text = CanvasElement.text(
            TextElement(
                id: "t",
                x: 110,
                y: 120,
                width: 160,
                height: 30,
                text: "Hello <SVG> & \"friends\"",
                fontSize: 20,
                textAlign: .center
            )
        )
        let frame = CanvasElement.frame(
            FrameElement(id: "f", x: 60, y: 40, width: 500, height: 260, name: "Frame <1>")
        )
        let stroke = CanvasElement.stroke(
            StrokeElement(
                id: "s",
                x: 60,
                y: 320,
                width: 200,
                height: 40,
                strokeColor: "#1971c2",
                strokeWidth: 5,
                points: (0..<20).map { index in
                    let t = Double(index) / 19
                    return StrokePoint(x: t * 200, y: sin(t * .pi) * 40, pressure: 0.6)
                }
            )
        )
        let image = CanvasElement.image(
            ImageElement(id: "i", x: 560, y: 80, width: 120, height: 90, fileId: "file-1")
        )
        let file = ExcalidrawEmbeddedFile(
            id: "file-1",
            mimeType: "image/png",
            dataURL: "data:image/png;base64,iVBORw0KGgo="
        )
        let board = BoardDocument(
            elements: [frame, shape, ellipse, arrow, text, stroke, image],
            files: ["file-1": file]
        )

        let svg = SVGExporter.export(
            board: board,
            options: SVGExportOptions(backgroundColor: "#ffffff", padding: 20)
        )
        let validator = parseXML(svg)
        XCTAssertNil(validator.error)
        XCTAssertTrue(svg.hasPrefix("<?xml version=\"1.0\" encoding=\"UTF-8\"?>"))
        XCTAssertTrue(svg.contains("<svg xmlns=\"http://www.w3.org/2000/svg\""))
        XCTAssertTrue(svg.contains("viewBox="))
        XCTAssertTrue(svg.contains("<text"))
        XCTAssertTrue(svg.contains("Hello &lt;SVG&gt; &amp; \"friends\""))
        XCTAssertTrue(svg.contains("<image"))
        XCTAssertTrue(svg.contains("data:image/png;base64,iVBORw0KGgo="))
        XCTAssertTrue(svg.contains("#e03131"))
        XCTAssertTrue(svg.contains("#ffc9c9"))
        XCTAssertTrue(svg.contains("stroke-linecap=\"round\""))
        XCTAssertTrue(svg.contains("Frame &lt;1&gt;"))
        XCTAssertTrue(svg.contains("stroke-dasharray") == false, "Dashes are baked into vector geometry")
    }

    func testSVGExportDarkModeFilterInvertsColorsButNotImages() {
        let shape = CanvasElement.shape(
            ShapeElement(
                id: "r",
                x: 0,
                y: 0,
                width: 100,
                height: 60,
                strokeColor: "#ff0000",
                backgroundColor: "transparent",
                roughness: 0
            )
        )
        let image = CanvasElement.image(
            ImageElement(id: "i", x: 120, y: 0, width: 80, height: 60, fileId: "f")
        )
        let file = ExcalidrawEmbeddedFile(id: "f", mimeType: "image/png", dataURL: "data:image/png;base64,AAAA")
        let board = BoardDocument(elements: [shape, image], files: ["f": file])

        let light = SVGExporter.export(board: board)
        let dark = SVGExporter.export(
            board: board,
            options: SVGExportOptions(backgroundColor: "#121212", applyDarkModeFilter: true)
        )
        XCTAssertTrue(light.contains("#ff0000"))
        XCTAssertFalse(dark.contains("#ff0000"), "Stroke color must be converted through the dark filter")
        XCTAssertTrue(dark.contains("data:image/png;base64,AAAA"), "Images stay uninverted")

        let validator = parseXML(dark)
        XCTAssertNil(validator.error)
    }

    func testSVGExportEmptyDocumentIsValid() {
        let board = BoardDocument(elements: [])
        let svg = SVGExporter.export(board: board)
        XCTAssertTrue(svg.contains("<svg"))
        let validator = parseXML(svg)
        XCTAssertNil(validator.error)
    }
}
