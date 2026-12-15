import UIKit
import CoreGraphics
import InkCore
import RoughSwift

/// Exports the Board or current selection as PNG, vector SVG or `.excalidraw`
/// JSON, and supports 1-tap clipboard copy.
@MainActor
enum CanvasExporter {

    enum Scope: String, CaseIterable, Identifiable {
        case board
        case selection

        var id: String { rawValue }
        var displayName: String {
            switch self {
            case .board: return "Board"
            case .selection: return "Selection"
            }
        }
    }

    enum ExportBackground: String, CaseIterable, Identifiable {
        case transparent
        case themed

        var id: String { rawValue }
        var displayName: String {
            switch self {
            case .transparent: return "Transparent"
            case .themed: return "Themed"
            }
        }
    }

    struct PNGExportOptions {
        var scope: Scope
        var scale: CGFloat
        var background: ExportBackground
        var applyDarkMode: Bool
        var padding: Double

        init(
            scope: Scope = .board,
            scale: CGFloat = 2,
            background: ExportBackground = .themed,
            applyDarkMode: Bool = false,
            padding: Double = 24
        ) {
            self.scope = scope
            self.scale = max(1, scale)
            self.background = background
            self.applyDarkMode = applyDarkMode
            self.padding = max(0, padding)
        }
    }

    struct SVGExportSettings {
        var scope: Scope
        var background: ExportBackground
        var applyDarkMode: Bool

        init(
            scope: Scope = .board,
            background: ExportBackground = .themed,
            applyDarkMode: Bool = false
        ) {
            self.scope = scope
            self.background = background
            self.applyDarkMode = applyDarkMode
        }
    }

    // MARK: - Element selection

    static func elements(for viewModel: CanvasViewModel, scope: Scope) -> [CanvasElement] {
        let live = viewModel.elements.filter { !$0.isDeleted }
        switch scope {
        case .board:
            return live
        case .selection:
            let selected = viewModel.selectedIDs
            guard !selected.isEmpty else { return [] }
            let containerIDs = Set(live.filter { selected.contains($0.id) }.map(\.id))
            var expanded = selected
            for element in live {
                if case .text(let text) = element, let containerID = text.containerId,
                   containerIDs.contains(containerID)
                {
                    expanded.insert(element.id)
                }
            }
            return live.filter { expanded.contains($0.id) }
        }
    }

    static func themedBackgroundHex(for viewModel: CanvasViewModel, applyDarkMode: Bool) -> String {
        switch viewModel.backdrop.kind {
        case .board:
            return (viewModel.isCanvasDarkMode || applyDarkMode) ? "#121214" : "#fafaf8"
        case .notebook:
            switch viewModel.paperTheme {
            case .light: return "#fcfcf9"
            case .cream: return "#f7f0e0"
            case .dark: return "#141416"
            }
        }
    }

    // MARK: - SVG

    static func exportSVG(viewModel: CanvasViewModel, settings: SVGExportSettings) -> String {
        let elements = elements(for: viewModel, scope: settings.scope)
        let background: String? = settings.background == .transparent
            ? nil
            : themedBackgroundHex(for: viewModel, applyDarkMode: settings.applyDarkMode)
        let options = SVGExportOptions(
            backgroundColor: background,
            applyDarkModeFilter: settings.applyDarkMode,
            padding: 20
        )
        return SVGExporter.export(elements: elements, files: viewModel.boardFiles, options: options)
    }

    // MARK: - Excalidraw JSON

    static func exportExcalidrawData(viewModel: CanvasViewModel, scope: Scope) throws -> Data {
        switch scope {
        case .board:
            return try viewModel.exportExcalidrawData()
        case .selection:
            let selectedElements = elements(for: viewModel, scope: .selection)
            var files: [String: ExcalidrawEmbeddedFile] = [:]
            for element in selectedElements {
                if case .image(let image) = element, let file = viewModel.boardFiles[image.fileId] {
                    files[image.fileId] = file
                }
            }
            let board = BoardDocument(
                id: viewModel.boardID,
                title: viewModel.boardTitle,
                elements: selectedElements,
                appState: viewModel.boardAppState,
                files: files,
                source: viewModel.boardSource,
                extraFields: viewModel.boardExtraFields
            )
            return try ExcalidrawCodec.encode(board)
        }
    }

    // MARK: - PNG rendering

    static func renderPNG(viewModel: CanvasViewModel, options: PNGExportOptions) -> UIImage? {
        let visible = elements(for: viewModel, scope: options.scope)
        var union: Rect2D?
        for element in visible {
            let bounds = ElementGeometry.worldBounds(of: element, includeStrokeMargin: true)
            union = union.map { $0.union(bounds) } ?? bounds
        }
        guard var bounds = union else { return nil }
        bounds = bounds.expanded(by: options.padding)
        guard bounds.width > 1, bounds.height > 1 else { return nil }

        let backgroundColor: UIColor? = options.background == .transparent
            ? nil
            : resolvedColor(
                hex: themedBackgroundHex(for: viewModel, applyDarkMode: options.applyDarkMode),
                opacity: 1,
                applyDark: false
            )

        let format = UIGraphicsImageRendererFormat()
        format.scale = options.scale
        format.opaque = backgroundColor != nil
        format.preferredRange = .standard

        let size = CGSize(width: CGFloat(bounds.width), height: CGFloat(bounds.height))
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { rendererContext in
            let cg = rendererContext.cgContext
            if let backgroundColor {
                backgroundColor.setFill()
                cg.fill(CGRect(origin: .zero, size: size))
            }
            cg.translateBy(x: CGFloat(-bounds.minX), y: CGFloat(-bounds.minY))
            for element in visible {
                draw(element, context: cg, files: viewModel.boardFiles, applyDark: options.applyDarkMode)
            }
        }
        return image
    }

    static func pngData(viewModel: CanvasViewModel, options: PNGExportOptions) -> Data? {
        renderPNG(viewModel: viewModel, options: options)?.pngData()
    }

    // MARK: - Clipboard

    @discardableResult
    static func copyPNGToPasteboard(
        viewModel: CanvasViewModel,
        scope: Scope,
        scale: CGFloat = 2,
        background: ExportBackground = .themed,
        applyDarkMode: Bool = false
    ) -> Bool {
        let options = PNGExportOptions(
            scope: scope,
            scale: scale,
            background: background,
            applyDarkMode: applyDarkMode
        )
        guard let image = renderPNG(viewModel: viewModel, options: options) else { return false }
        UIPasteboard.general.image = image
        return true
    }

    @discardableResult
    static func copySVGToPasteboard(
        viewModel: CanvasViewModel,
        scope: Scope,
        background: ExportBackground = .transparent,
        applyDarkMode: Bool = false
    ) -> Bool {
        let svg = exportSVG(
            viewModel: viewModel,
            settings: SVGExportSettings(
                scope: scope,
                background: background,
                applyDarkMode: applyDarkMode
            )
        )
        guard !svg.isEmpty else { return false }
        UIPasteboard.general.string = svg
        return true
    }

    // MARK: - CoreGraphics element drawing

    private static func resolvedColor(hex: String, opacity: Double, applyDark: Bool) -> UIColor {
        guard var rgba = ColorMath.parseHex(hex) else {
            return UIColor(white: 0.07, alpha: CGFloat(min(max(opacity, 0), 1)))
        }
        if applyDark {
            rgba = ColorMath.darkModeFilter(rgba)
        }
        return UIColor(
            red: CGFloat(rgba.r),
            green: CGFloat(rgba.g),
            blue: CGFloat(rgba.b),
            alpha: CGFloat(min(max(opacity * rgba.a, 0), 1))
        )
    }

    /// Draws Elements with CoreGraphics/RoughSwift/PerfectFreehand in the
    /// current context. Shared by PNG export, Notebook thumbnail generation and
    /// vector PDF export.
    static func drawElements(
        _ elements: [CanvasElement],
        files: [String: ExcalidrawEmbeddedFile] = [:],
        in cg: CGContext,
        applyDark: Bool = false
    ) {
        for element in elements where !element.isDeleted {
            draw(element, context: cg, files: files, applyDark: applyDark)
        }
    }

    private static func draw(
        _ element: CanvasElement,
        context cg: CGContext,
        files: [String: ExcalidrawEmbeddedFile],
        applyDark: Bool
    ) {
        cg.saveGState()
        defer { cg.restoreGState() }

        if element.angle != 0 {
            let center = ElementGeometry.center(of: element)
            cg.translateBy(x: CGFloat(center.x), y: CGFloat(center.y))
            cg.rotate(by: CGFloat(element.angle))
            cg.translateBy(x: CGFloat(-center.x), y: CGFloat(-center.y))
        }

        switch element {
        case .stroke(let stroke):
            drawStroke(stroke, context: cg, applyDark: applyDark)
        case .shape(let shape):
            drawShape(shape, context: cg, applyDark: applyDark)
        case .arrow(let arrow):
            drawArrow(arrow, context: cg, applyDark: applyDark)
        case .text(let text):
            drawText(text, context: cg, applyDark: applyDark)
        case .frame(let frame):
            drawFrame(frame, context: cg, applyDark: applyDark)
        case .image(let image):
            drawImage(image, context: cg, files: files)
        case .unknown:
            break
        }
    }

    private static func fillPolygon(_ points: [Point2D], color: UIColor, context: CGContext) {
        guard points.count >= 3 else { return }
        let path = UIBezierPath()
        path.move(to: CGPoint(x: points[0].x, y: points[0].y))
        for point in points.dropFirst() {
            path.addLine(to: CGPoint(x: point.x, y: point.y))
        }
        path.close()
        color.setFill()
        path.fill()
    }

    private static func strokePolyline(
        _ points: [Point2D],
        closed: Bool,
        width: Double,
        color: UIColor,
        context: CGContext
    ) {
        guard !points.isEmpty, width > 0 else { return }
        let path = UIBezierPath()
        if points.count == 1 {
            let radius = CGFloat(width * 0.5)
            let center = CGPoint(x: points[0].x, y: points[0].y)
            color.setFill()
            UIBezierPath(
                ovalIn: CGRect(
                    x: center.x - radius,
                    y: center.y - radius,
                    width: radius * 2,
                    height: radius * 2
                )
            ).fill()
            return
        }
        path.move(to: CGPoint(x: points[0].x, y: points[0].y))
        for point in points.dropFirst() {
            path.addLine(to: CGPoint(x: point.x, y: point.y))
        }
        if closed { path.close() }
        path.lineWidth = CGFloat(width)
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        color.setStroke()
        path.stroke()
    }

    private static func drawStroke(_ stroke: StrokeElement, context cg: CGContext, applyDark: Bool) {
        let outline = PerfectFreehand.outline(
            for: stroke.penStyle,
            points: stroke.worldPoints,
            width: stroke.strokeWidth,
            isComplete: true
        )
        guard outline.count >= 3 else { return }
        let color = resolvedColor(hex: stroke.strokeColor, opacity: stroke.opacity, applyDark: applyDark)
        fillPolygon(outline, color: color, context: cg)
    }

    private static func drawShape(_ shape: ShapeElement, context cg: CGContext, applyDark: Bool) {
        let roughShape = ElementTessellator.roughShape(for: shape)
        let options = ElementTessellator.roughOptions(
            seed: shape.seed,
            roughness: shape.roughness,
            strokeWidth: shape.strokeWidth,
            strokeStyle: shape.strokeStyle,
            fillStyle: shape.fillStyle
        )
        let opSet = RoughGenerator.generate(roughShape, options: options)
        let hasFill = shape.backgroundColor.lowercased() != "transparent" && !shape.backgroundColor.isEmpty
        if hasFill {
            let fillColor = resolvedColor(hex: shape.backgroundColor, opacity: shape.opacity, applyDark: applyDark)
            for polygon in opSet.fillPolygons {
                fillPolygon(polygon.map { Point2D(x: $0.x, y: $0.y) }, color: fillColor, context: cg)
            }
            for path in opSet.fillStrokes {
                strokePolyline(
                    path.points.map { Point2D(x: $0.x, y: $0.y) },
                    closed: path.closed,
                    width: max(opSet.fillWeight, 0.5),
                    color: fillColor,
                    context: cg
                )
            }
        }
        let strokeColor = resolvedColor(hex: shape.strokeColor, opacity: shape.opacity, applyDark: applyDark)
        for path in opSet.strokePaths {
            strokePolyline(
                path.points.map { Point2D(x: $0.x, y: $0.y) },
                closed: path.closed,
                width: shape.strokeWidth,
                color: strokeColor,
                context: cg
            )
        }
    }

    private static func drawArrow(_ arrow: ArrowElement, context cg: CGContext, applyDark: Bool) {
        let localPoints = arrow.points.count >= 2
            ? arrow.points
            : [Point2D(x: 0, y: 0), Point2D(x: arrow.width, y: arrow.height)]
        let worldPoints = localPoints.map { Point2D(x: arrow.x + $0.x, y: arrow.y + $0.y) }
        let roughPoints = worldPoints.map { RoughPoint(x: $0.x, y: $0.y) }
        let options = ElementTessellator.roughOptions(
            seed: arrow.seed,
            roughness: arrow.roughness,
            strokeWidth: arrow.strokeWidth,
            strokeStyle: arrow.strokeStyle,
            fillStyle: .hachure
        )
        let opSet: RoughOpSet
        if arrow.routingStyle == .curved, roughPoints.count >= 2 {
            opSet = RoughGenerator.generate(.curve(roughPoints), options: options)
        } else {
            opSet = RoughGenerator.generate(.linearPath(roughPoints, closed: false), options: options)
        }
        let color = resolvedColor(hex: arrow.strokeColor, opacity: arrow.opacity, applyDark: applyDark)
        for path in opSet.strokePaths {
            strokePolyline(
                path.points.map { Point2D(x: $0.x, y: $0.y) },
                closed: false,
                width: arrow.strokeWidth,
                color: color,
                context: cg
            )
        }
        if arrow.arrowheadStartStyle != .none, worldPoints.count >= 2 {
            let head = ArrowheadGeometry.build(
                style: arrow.arrowheadStartStyle,
                tip: worldPoints[0],
                tangent: (worldPoints[0] - worldPoints[1]).normalized,
                strokeWidth: arrow.strokeWidth
            )
            drawArrowhead(head, color: color, strokeWidth: arrow.strokeWidth, context: cg)
        }
        if arrow.arrowheadEndStyle != .none, worldPoints.count >= 2 {
            let head = ArrowheadGeometry.build(
                style: arrow.arrowheadEndStyle,
                tip: worldPoints[worldPoints.count - 1],
                tangent: (worldPoints[worldPoints.count - 1] - worldPoints[worldPoints.count - 2]).normalized,
                strokeWidth: arrow.strokeWidth
            )
            drawArrowhead(head, color: color, strokeWidth: arrow.strokeWidth, context: cg)
        }
    }

    private static func drawArrowhead(
        _ geometry: ArrowheadGeometry.Geometry,
        color: UIColor,
        strokeWidth: Double,
        context cg: CGContext
    ) {
        for line in geometry.strokes {
            strokePolyline(line, closed: false, width: strokeWidth, color: color, context: cg)
        }
        for fill in geometry.fills {
            fillPolygon(fill, color: color, context: cg)
        }
    }

    private static func uiFont(family: FontFamily, size: CGFloat) -> UIFont {
        let names: [String]
        switch family {
        case .handDrawn:
            names = ["BradleyHandITCTT-Bold", "Noteworthy-Bold", "MarkerFelt-Wide"]
        case .normal:
            names = ["HelveticaNeue", "HelveticaNeue-Medium"]
        case .code:
            names = ["Menlo-Regular", "Courier"]
        }
        for name in names {
            if let font = UIFont(name: name, size: size) {
                return font
            }
        }
        return UIFont.systemFont(ofSize: size)
    }

    private static func drawText(_ text: TextElement, context cg: CGContext, applyDark: Bool) {
        if text.backgroundColor.lowercased() != "transparent", !text.backgroundColor.isEmpty {
            let background = resolvedColor(
                hex: text.backgroundColor,
                opacity: text.opacity,
                applyDark: applyDark
            )
            background.setFill()
            cg.fill(CGRect(x: text.x, y: text.y, width: max(text.width, 1), height: max(text.height, 1)))
        }
        guard !text.text.isEmpty else { return }
        let color = resolvedColor(hex: text.strokeColor, opacity: text.opacity, applyDark: applyDark)
        let font = uiFont(family: text.fontFamily, size: CGFloat(text.fontSize))
        let paragraph = NSMutableParagraphStyle()
        switch text.textAlign {
        case .left: paragraph.alignment = .left
        case .center: paragraph.alignment = .center
        case .right: paragraph.alignment = .right
        }
        paragraph.lineBreakMode = .byWordWrapping
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraph,
        ]
        let string = NSAttributedString(string: text.text, attributes: attributes)
        let bounding = string.boundingRect(
            with: CGSize(width: max(text.width, 1), height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil
        )
        let drawY: Double
        switch text.verticalAlign {
        case .top: drawY = text.y
        case .middle: drawY = text.y + (text.height - Double(bounding.height)) * 0.5
        case .bottom: drawY = text.y + text.height - Double(bounding.height)
        }
        let rect = CGRect(
            x: text.x,
            y: drawY,
            width: max(text.width, Double(bounding.width)),
            height: max(Double(bounding.height), text.height)
        )
        string.draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
    }

    private static func drawFrame(_ frame: FrameElement, context cg: CGContext, applyDark: Bool) {
        if frame.backgroundColor.lowercased() != "transparent", !frame.backgroundColor.isEmpty {
            let fill = resolvedColor(
                hex: frame.backgroundColor,
                opacity: frame.opacity,
                applyDark: applyDark
            )
            fill.setFill()
            cg.fill(CGRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height))
        }
        let borderHex = frame.strokeColor.lowercased() == "#1e1e1e" ? "#868e96" : frame.strokeColor
        let border = resolvedColor(hex: borderHex, opacity: frame.opacity * 0.75, applyDark: applyDark)
        let rect = CGRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height)
        let path = UIBezierPath(rect: rect)
        path.lineWidth = max(CGFloat(frame.strokeWidth), 1)
        border.setStroke()
        path.stroke()

        if let name = frame.name, !name.isEmpty, let pill = ElementTessellator.frameTitlePillRect(for: frame) {
            let pillColor = resolvedColor(hex: borderHex, opacity: frame.opacity * 0.14, applyDark: applyDark)
            pillColor.setFill()
            UIBezierPath(
                roundedRect: CGRect(x: pill.x, y: pill.y, width: pill.width, height: pill.height),
                cornerRadius: 6
            ).fill()
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 12, weight: .medium),
                .foregroundColor: resolvedColor(hex: borderHex, opacity: frame.opacity, applyDark: applyDark),
            ]
            NSAttributedString(string: name, attributes: attributes).draw(
                at: CGPoint(x: pill.x + 9, y: pill.y + 4)
            )
        }
    }

    private static func drawImage(
        _ image: ImageElement,
        context cg: CGContext,
        files: [String: ExcalidrawEmbeddedFile]
    ) {
        guard let file = files[image.fileId],
              let commaIndex = file.dataURL.firstIndex(of: ",")
        else { return }
        let base64 = String(file.dataURL[file.dataURL.index(after: commaIndex)...])
        guard let data = Data(base64Encoded: base64, options: [.ignoreUnknownCharacters]),
              let uiImage = UIImage(data: data)
        else { return }
        // ADR-0005: images are never perceptually inverted.
        uiImage.draw(
            in: CGRect(x: image.x, y: image.y, width: image.width, height: image.height),
            blendMode: .normal,
            alpha: CGFloat(min(max(image.opacity, 0), 1))
        )
    }
}
