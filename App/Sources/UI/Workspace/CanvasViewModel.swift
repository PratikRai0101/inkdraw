import Foundation
import Observation
import InkCore

/// Main-actor workspace state: tools, style defaults, selection, committed
/// Elements, document metadata, spatial index, overlay state and atomic undo.
@MainActor
@Observable
final class CanvasViewModel {

    // MARK: - Tool model

    enum Tool: Hashable, Sendable {
        case select
        case lasso
        case pen
        case highlighter
        case eraser
        case shape(ShapeKind)
        case arrow
        case text
        case laser

        var displayName: String {
            switch self {
            case .select: return "Select"
            case .lasso: return "Lasso"
            case .pen: return "Pen"
            case .highlighter: return "Highlighter"
            case .eraser: return "Eraser"
            case .shape(let kind):
                switch kind {
                case .rectangle: return "Rectangle"
                case .diamond: return "Diamond"
                case .ellipse: return "Ellipse"
                case .triangle: return "Triangle"
                case .line: return "Line"
                }
            case .arrow: return "Arrow"
            case .text: return "Text"
            case .laser: return "Laser"
            }
        }

        var systemImage: String {
            switch self {
            case .select: return "cursorarrow"
            case .lasso: return "lasso"
            case .pen: return "pencil.tip"
            case .highlighter: return "highlighter"
            case .eraser: return "eraser"
            case .shape(let kind):
                switch kind {
                case .rectangle: return "rectangle"
                case .diamond: return "diamond"
                case .ellipse: return "circle"
                case .triangle: return "triangle"
                case .line: return "line.diagonal"
                }
            case .arrow: return "arrow.up.right"
            case .text: return "textformat"
            case .laser: return "wand.and.rays"
            }
        }

        var shapeKind: ShapeKind? {
            if case .shape(let kind) = self { return kind }
            return nil
        }

        var isSelectionTool: Bool {
            self == .select || self == .lasso
        }

        var isDrawingTool: Bool {
            switch self {
            case .pen, .highlighter, .shape, .arrow:
                return true
            default:
                return false
            }
        }
    }

    enum DockEdge: String, CaseIterable, Sendable {
        case top
        case bottom
        case left
        case right
    }

    struct RenderBackdrop: Equatable, Sendable {
        enum Kind: Equatable, Sendable {
            case board
            case notebook
        }

        var kind: Kind
        var isDarkBoard: Bool
        var template: PaperTemplate
        var paperTheme: PaperTheme

        /// ADR-0005: Boards apply Excalidraw's perceptual dark filter; Notebooks
        /// keep literal WYSIWYG colors for their paper theme.
        var appliesPerceptualDarkFilter: Bool {
            kind == .board && isDarkBoard
        }
    }

    struct HoverState: Equatable, Sendable {
        var worldPoint: Point2D
        var tool: Tool
        var radiusScreen: Double
    }

    struct LaserSample: Equatable, Sendable {
        var point: Point2D
        var timestamp: TimeInterval
    }

    struct TextEditingSession: Equatable, Identifiable {
        var id: String { elementId }
        var elementId: String
        var containerId: String?
        var isNew: Bool
        var originalText: String
    }

    static let laserTrailLifetime: TimeInterval = 0.65

    // MARK: - Camera & scene

    var camera = Camera2D()

    var elements: [CanvasElement] = []
    private(set) var revision: Int = 0
    private(set) var overlayRevision: Int = 0
    private(set) var history = UndoHistory()

    @ObservationIgnored private var elementsByID: [String: CanvasElement] = [:]
    @ObservationIgnored private var orderByID: [String: Int] = [:]
    @ObservationIgnored private var spatialIndex = RTree<String>(maxEntries: 12)
    @ObservationIgnored private var interactiveSnapshot: [CanvasElement]?
    @ObservationIgnored private var interactiveEraserKind: EraserMode.Kind = .stroke
    @ObservationIgnored private var transformBaseline: [CanvasElement]?
    @ObservationIgnored private var transformName: String = ""
    @ObservationIgnored private var transformInitialBounds: Rect2D?
    @ObservationIgnored private var textEditBaseline: [CanvasElement]?

    // MARK: - Document metadata

    var boardID: String = UUID().uuidString
    var boardTitle: String = "Untitled Board"
    var boardAppState: [String: JSONValue] = [:]
    var boardFiles: [String: ExcalidrawEmbeddedFile] = [:]
    var boardSource: String = ExcalidrawCodec.defaultSource
    var boardExtraFields: [String: JSONValue] = [:]

    // MARK: - Tool state

    var activeTool: Tool = .pen
    var lastInkTool: Tool = .pen
    var penStyle: PenStyle = .ballpoint
    var selectedColorHex: String = "#1e1e1e"
    var favoriteColors: [String] = ["#1e1e1e", "#e03131", "#1971c2", "#2f9e44"]
    var penWidthPresets: [Double] = [2, 4, 8]
    var highlighterWidthPresets: [Double] = [16, 24, 36]
    var selectedPenWidthIndex: Int = 1
    var selectedHighlighterWidthIndex: Int = 1
    var eraserMode = EraserMode()

    // Shape / arrow / text defaults used when nothing is selected.
    var shapeKind: ShapeKind = .rectangle
    var defaultFillColor: String = "transparent"
    var defaultFillStyle: ShapeFillStyle = .hachure
    var defaultStrokeStyle: StrokeStyle = .solid
    var autoRoughness: Bool = true
    var roughnessOverride: Int = 1
    var cornerRounded: Bool = false
    var arrowRoutingStyle: ArrowRoutingStyle = .sharp
    var arrowStartStyle: ArrowheadStyle = .none
    var arrowEndStyle: ArrowheadStyle = .arrow
    var textFontFamily: FontFamily = .handDrawn
    var textFontSize: Double = 20
    var textTextAlign: TextAlign = .left
    var textVerticalAlign: VerticalAlign = .top
    var textFontColor: String?
    var snapRadiusWorld: Double = 22

    // MARK: - Selection & overlay state

    private(set) var selectedIDs: Set<String> = []
    private(set) var marqueeRect: Rect2D?
    private(set) var lassoPath: [Point2D] = []
    private(set) var snapTargets: [Point2D] = []
    private(set) var shapePreview: CanvasElement?
    private(set) var hoverState: HoverState?
    private(set) var laserTrail: [LaserSample] = []
    private(set) var textEditing: TextEditingSession?

    // MARK: - Workspace UI state

    var documentKind: DocumentKind = .board
    var paperTemplate: PaperTemplate = .ruled
    var paperTheme: PaperTheme = .light
    var isCanvasDarkMode: Bool = false
    var isZenMode: Bool = false
    var allowsFingerDrawing: Bool = false
    var dockEdge: DockEdge = .bottom
    var isInspectorPresented: Bool = false
    var isExportPresented: Bool = false

    @ObservationIgnored private var hasCenteredCamera = false

    // MARK: - Computed tool state

    var isEraserActive: Bool { activeTool == .eraser }

    var currentWidthPresets: [Double] {
        activeTool == .highlighter ? highlighterWidthPresets : penWidthPresets
    }

    var selectedWidthIndex: Int {
        activeTool == .highlighter ? selectedHighlighterWidthIndex : selectedPenWidthIndex
    }

    var currentWidth: Double {
        let presets = currentWidthPresets
        let index = min(max(selectedWidthIndex, 0), presets.count - 1)
        return presets[index]
    }

    var currentPenPreset: PenPreset {
        switch activeTool {
        case .pen:
            return PenPreset(style: penStyle, colorHex: selectedColorHex, width: currentWidth, opacity: 1.0)
        case .highlighter:
            return PenPreset(
                style: .highlighter,
                colorHex: selectedColorHex,
                width: currentWidth,
                opacity: PenStyle.highlighter.defaultOpacity
            )
        default:
            return PenPreset(style: penStyle, colorHex: selectedColorHex, width: currentWidth, opacity: 1.0)
        }
    }

    var eraserScreenRadius: CGFloat {
        eraserMode.kind == .stroke ? 14 : 9
    }

    var canUndo: Bool { history.canUndo }
    var canRedo: Bool { history.canRedo }
    var nextUndoName: String? { history.nextUndoName }
    var nextRedoName: String? { history.nextRedoName }

    var backdrop: RenderBackdrop {
        switch documentKind {
        case .board:
            return RenderBackdrop(
                kind: .board,
                isDarkBoard: isCanvasDarkMode,
                template: .dotted,
                paperTheme: .light
            )
        case .notebook:
            return RenderBackdrop(
                kind: .notebook,
                isDarkBoard: false,
                template: paperTemplate,
                paperTheme: paperTheme
            )
        }
    }

    var appliesPerceptualDarkFilter: Bool {
        backdrop.appliesPerceptualDarkFilter
    }

    var isDarkBackdrop: Bool {
        switch backdrop.kind {
        case .board:
            return backdrop.isDarkBoard
        case .notebook:
            return backdrop.paperTheme == .dark
        }
    }

    var effectiveRoughness: Int {
        autoRoughness ? ShapeSnapper.defaultRoughness(for: documentKind) : roughnessOverride
    }

    var currentShapeStyle: ShapeSnapConfiguration {
        ShapeSnapConfiguration(
            documentKind: documentKind,
            strokeColor: selectedColorHex,
            backgroundColor: defaultFillColor,
            strokeWidth: currentWidth,
            fillStyle: defaultFillStyle,
            strokeStyle: defaultStrokeStyle,
            seed: UInt32.random(in: 0...UInt32.max),
            arrowheadEndStyle: arrowEndStyle,
            arrowRoutingStyle: arrowRoutingStyle
        )
    }

    // MARK: - Selection queries

    var hasSelection: Bool { !selectedIDs.isEmpty }

    var selectedElements: [CanvasElement] {
        elements.filter { selectedIDs.contains($0.id) && !$0.isDeleted }
    }

    var primarySelectedElement: CanvasElement? {
        selectedElements.first
    }

    var selectionBounds: Rect2D? {
        SelectionEngine.selectionBounds(elements: elements, ids: selectedIDs)
    }

    var selectedElementsLocked: Bool {
        let selected = selectedElements
        return !selected.isEmpty && selected.allSatisfy(\.locked)
    }

    // MARK: - Inspector style accessors (selection or active defaults)

    private var primaryShape: ShapeElement? {
        if case .shape(let shape) = primarySelectedElement { return shape }
        return nil
    }

    private var primaryArrow: ArrowElement? {
        if case .arrow(let arrow) = primarySelectedElement { return arrow }
        return nil
    }

    private var primaryText: TextElement? {
        if case .text(let text) = primarySelectedElement { return text }
        return nil
    }

    var styleStrokeColor: String {
        primarySelectedElement?.strokeColor ?? selectedColorHex
    }

    var styleBackgroundColor: String {
        primarySelectedElement?.backgroundColor ?? defaultFillColor
    }

    var styleStrokeWidth: Double {
        primarySelectedElement?.strokeWidth ?? currentWidth
    }

    var styleStrokeStyle: StrokeStyle {
        if let primary = primarySelectedElement {
            return primary.strokeStyle
        }
        return defaultStrokeStyle
    }

    var styleFillStyle: ShapeFillStyle {
        primaryShape?.fillStyle ?? defaultFillStyle
    }

    var styleRoughness: Int {
        primarySelectedElement?.roughness ?? effectiveRoughness
    }

    var styleCornerRounded: Bool {
        if let shape = primaryShape {
            return shape.roundness != nil || shape.cornerRadius > 0
        }
        return cornerRounded
    }

    var styleOpacity: Double {
        primarySelectedElement?.opacity ?? 1
    }

    var styleArrowRouting: ArrowRoutingStyle {
        primaryArrow?.routingStyle ?? arrowRoutingStyle
    }

    var styleArrowStart: ArrowheadStyle {
        primaryArrow?.arrowheadStartStyle ?? arrowStartStyle
    }

    var styleArrowEnd: ArrowheadStyle {
        primaryArrow?.arrowheadEndStyle ?? arrowEndStyle
    }

    var styleFontFamily: FontFamily {
        primaryText?.fontFamily ?? textFontFamily
    }

    var styleFontSize: Double {
        primaryText?.fontSize ?? textFontSize
    }

    var styleTextAlign: TextAlign {
        primaryText?.textAlign ?? textTextAlign
    }

    // MARK: - Tool actions

    func selectTool(_ tool: Tool) {
        if tool != .eraser {
            lastInkTool = tool
        }
        if case .shape(let kind) = tool {
            shapeKind = kind
        }
        activeTool = tool
        bumpOverlay()
    }

    func selectShapeKind(_ kind: ShapeKind) {
        shapeKind = kind
        activeTool = .shape(kind)
        lastInkTool = activeTool
        bumpOverlay()
    }

    func cycleShapeKind() {
        let all = ShapeKind.allCases
        let currentIndex = all.firstIndex(of: shapeKind) ?? 0
        let next = all[(currentIndex + 1) % all.count]
        selectShapeKind(next)
    }

    func selectPenStyle(_ style: PenStyle) {
        if style == .highlighter {
            selectTool(.highlighter)
        } else {
            penStyle = style
            selectTool(.pen)
        }
    }

    func selectColor(_ hex: String) {
        let normalized = ColorMath.normalizeHex(hex) ?? hex
        selectedColorHex = normalized
        if hasSelection {
            mutateSelected(name: "Change Stroke Color") { $0.strokeColor = normalized }
        }
        bumpOverlay()
    }

    func setFavoriteColor(at index: Int, hex: String) {
        guard favoriteColors.indices.contains(index) else { return }
        let normalized = ColorMath.normalizeHex(hex) ?? hex
        favoriteColors[index] = normalized
        selectedColorHex = normalized
    }

    func selectWidthPreset(_ index: Int) {
        let clamped = min(max(index, 0), 2)
        if activeTool == .highlighter {
            selectedHighlighterWidthIndex = clamped
        } else {
            selectedPenWidthIndex = clamped
        }
        if hasSelection {
            let width = currentWidth
            mutateSelected(name: "Change Stroke Width") { $0.strokeWidth = width }
        }
        bumpOverlay()
    }

    func togglePencilDoubleTap() {
        if activeTool == .eraser {
            activeTool = lastInkTool
        } else {
            lastInkTool = activeTool
            activeTool = .eraser
        }
        bumpOverlay()
    }

    func toggleCanvasDarkMode() {
        isCanvasDarkMode.toggle()
        if documentKind == .notebook {
            paperTheme = isCanvasDarkMode ? .dark : .light
        }
        bumpRevision()
    }

    func toggleDocumentKind() {
        switch documentKind {
        case .board:
            documentKind = .notebook
            paperTheme = isCanvasDarkMode ? .dark : .light
        case .notebook:
            documentKind = .board
        }
        bumpRevision()
    }

    func toggleZenMode() {
        isZenMode.toggle()
    }

    func toggleFingerDrawing() {
        allowsFingerDrawing.toggle()
    }

    func setDockEdge(_ edge: DockEdge) {
        dockEdge = edge
    }

    // MARK: - Camera

    func centerCameraIfNeeded(in size: CGSize) {
        guard !hasCenteredCamera, size.width > 0, size.height > 0 else { return }
        hasCenteredCamera = true
        camera.offset = Point2D(x: Double(size.width) * 0.5, y: Double(size.height) * 0.5)
    }

    // MARK: - Selection mutations

    func selectElement(_ id: String?) {
        guard let id else {
            clearSelection()
            return
        }
        let expanded = SelectionEngine.expandToGroups(ids: [id], elements: elements)
        selectedIDs = Set(expanded)
        bumpOverlay()
    }

    func setSelection(_ ids: [String], expandGroups: Bool = true) {
        let final = expandGroups ? SelectionEngine.expandToGroups(ids: ids, elements: elements) : ids
        selectedIDs = Set(final)
        bumpOverlay()
    }

    func clearSelection() {
        guard !selectedIDs.isEmpty else { return }
        selectedIDs.removeAll()
        bumpOverlay()
    }

    func selectAll() {
        selectedIDs = Set(elements.filter { !$0.isDeleted && !$0.locked }.map(\.id))
        bumpOverlay()
    }

    // MARK: - Committing Elements

    @discardableResult
    func commitStroke(_ stroke: StrokeElement) -> Bool {
        guard !stroke.points.isEmpty else { return false }
        return commitElement(.stroke(stroke), name: "Draw", selectAfter: false)
    }

    @discardableResult
    func commitShape(_ shape: ShapeElement, selectAfter: Bool = false) -> Bool {
        commitElement(.shape(shape), name: "Draw Shape", selectAfter: selectAfter)
    }

    @discardableResult
    func commitElement(
        _ element: CanvasElement,
        name: String = "Draw",
        selectAfter: Bool = false
    ) -> Bool {
        guard !element.isDeleted else { return false }
        let before = elements
        let insertIndex = elements.count
        elements.append(element)
        elementsByID[element.id] = element
        orderByID[element.id] = insertIndex
        spatialIndex.insert(id: element.id, rect: ElementGeometry.worldBounds(of: element))
        bumpRevision()
        let command = UndoCommand(
            name: name,
            changes: [
                ElementChange(
                    elementId: element.id,
                    before: nil,
                    after: element,
                    indexBefore: nil,
                    indexAfter: insertIndex
                ),
            ]
        )
        history.record(command)
        _ = before
        if selectAfter {
            selectedIDs = Set(SelectionEngine.expandToGroups(ids: [element.id], elements: elements))
            bumpOverlay()
        }
        return true
    }

    /// Binds an arrow to nearby shapes, routes it, and commits the arrow plus
    /// any updated `boundElements` references atomically.
    @discardableResult
    func commitArrow(_ arrow: ArrowElement, selectAfter: Bool = false) -> ArrowElement {
        let before = elements
        let result = ShapeSnapper.bindArrow(arrow, among: elements, snapRadius: snapRadiusWorld)
        var updatedElements = result.elements
        var routed = result.arrow
        routed.routingStyle = arrow.routingStyle
        if routed.routingStyle != .sharp {
            routed = ShapeSnapper.routeArrow(routed, among: updatedElements)
            // Keep arrowheads/styles in sync after routing.
        }
        updatedElements.append(.arrow(routed))
        elements = updatedElements
        rebuildSpatialState()
        bumpRevision()
        history.commit(name: "Draw Arrow", before: before, after: elements)
        if selectAfter {
            selectedIDs = Set(SelectionEngine.expandToGroups(ids: [routed.id], elements: elements))
            bumpOverlay()
        }
        return routed
    }

    // MARK: - Live shape preview & overlay updates

    func setShapePreview(_ element: CanvasElement?) {
        guard shapePreview != element else { return }
        shapePreview = element
        bumpOverlay()
    }

    func setHoverState(_ state: HoverState?) {
        guard hoverState != state else { return }
        hoverState = state
        bumpOverlay()
    }

    func setSnapTargets(_ points: [Point2D]) {
        guard snapTargets != points else { return }
        snapTargets = points
        bumpOverlay()
    }

    func setMarqueeRect(_ rect: Rect2D?) {
        guard marqueeRect != rect else { return }
        marqueeRect = rect
        bumpOverlay()
    }

    func setLassoPath(_ points: [Point2D]) {
        guard lassoPath != points else { return }
        lassoPath = points
        bumpOverlay()
    }

    func appendLaserSample(_ worldPoint: Point2D, timestamp: TimeInterval) {
        laserTrail.append(LaserSample(point: worldPoint, timestamp: timestamp))
        if laserTrail.count > 240 {
            laserTrail.removeFirst(laserTrail.count - 240)
        }
        bumpOverlay()
    }

    /// Removes expired laser samples. Returns true when the trail still needs
    /// animation frames.
    @discardableResult
    func pruneLaserTrail(now: TimeInterval) -> Bool {
        guard !laserTrail.isEmpty else { return false }
        let cutoff = now - Self.laserTrailLifetime
        let originalCount = laserTrail.count
        laserTrail.removeAll { $0.timestamp < cutoff }
        if laserTrail.count != originalCount {
            bumpOverlay()
        }
        return !laserTrail.isEmpty
    }

    // MARK: - Text editing

    /// Begins editing text at a world point (empty canvas creates free text;
    /// double-tap on a shape creates/edits bound container text).
    func beginTextEditing(at worldPoint: Point2D, boundToContainer: Bool) {
        if textEditing != nil {
            commitTextEditingCurrent()
        }
        if boundToContainer,
           let hitID = SelectionEngine.hitTest(
               point: worldPoint,
               elements: elements,
               tolerance: 8,
               spatialIndex: spatialIndex
           ),
           let hit = elementsByID[hitID]
        {
            if case .text = hit {
                beginEditingExistingText(hitID)
                return
            }
            switch hit {
            case .shape, .frame, .image:
                beginBoundText(for: hit)
                return
            default:
                break
            }
        }
        if boundToContainer,
           let hitID = SelectionEngine.hitTest(
               point: worldPoint,
               elements: elements,
               tolerance: 8,
               spatialIndex: spatialIndex
           ),
           case .text = elementsByID[hitID]
        {
            beginEditingExistingText(hitID)
            return
        }
        beginNewFreeText(at: worldPoint)
    }

    /// Double-tap entry point: hits text -> edit, hits a container shape ->
    /// bound text, empty canvas -> new free text.
    func beginTextEditingForDoubleTap(at worldPoint: Point2D) {
        beginTextEditing(at: worldPoint, boundToContainer: true)
    }

    /// Single tap with the Text tool always creates free text at the point.
    func beginFreeText(at worldPoint: Point2D) {
        beginTextEditing(at: worldPoint, boundToContainer: false)
    }

    private func beginNewFreeText(at worldPoint: Point2D) {
        textEditBaseline = elements
        let fontSize = textFontSize
        let size = TextRasterizer.measure(text: " ", fontSize: fontSize, fontFamily: textFontFamily, maxWidth: nil)
        let element = TextElement(
            x: worldPoint.x,
            y: worldPoint.y - fontSize * 0.5,
            width: max(Double(size.width), 80),
            height: Double(size.height),
            strokeColor: selectedColorHex,
            opacity: 1,
            roughness: effectiveRoughness,
            seed: UInt32.random(in: 1...UInt32.max),
            text: "",
            fontSize: fontSize,
            fontFamily: textFontFamily,
            textAlign: textTextAlign,
            verticalAlign: textVerticalAlign
        )
        elements.append(.text(element))
        rebuildSpatialState()
        bumpRevision()
        textEditing = TextEditingSession(
            elementId: element.id,
            containerId: nil,
            isNew: true,
            originalText: ""
        )
        selectedIDs = [element.id]
        bumpOverlay()
    }

    private func beginEditingExistingText(_ elementID: String) {
        guard case .text(let text)? = elementsByID[elementID] else { return }
        textEditBaseline = elements
        textEditing = TextEditingSession(
            elementId: text.id,
            containerId: text.containerId,
            isNew: false,
            originalText: text.text
        )
        selectedIDs = [text.id]
        bumpOverlay()
    }

    private func beginBoundText(for container: CanvasElement) {
        // Edit existing bound text if present.
        if let refs = container.boundElements {
            for ref in refs where ref.type == .text {
                if case .text? = elementsByID[ref.id] {
                    beginEditingExistingText(ref.id)
                    return
                }
            }
        }
        if let existing = elements.first(where: {
            if case .text(let text) = $0 { return text.containerId == container.id }
            return false
        }) {
            beginEditingExistingText(existing.id)
            return
        }

        textEditBaseline = elements
        let fontSize = max(16, textFontSize)
        let size = TextRasterizer.measure(
            text: " ",
            fontSize: fontSize,
            fontFamily: textFontFamily,
            maxWidth: max(container.width - 12, 40)
        )
        let text = TextElement(
            x: container.x + (container.width - Double(size.width)) * 0.5,
            y: container.y + (container.height - Double(size.height)) * 0.5,
            width: max(Double(size.width), 40),
            height: Double(size.height),
            strokeColor: container.strokeColor,
            opacity: container.opacity,
            roughness: container.roughness,
            seed: UInt32.random(in: 1...UInt32.max),
            text: "",
            fontSize: fontSize,
            fontFamily: textFontFamily,
            textAlign: .center,
            verticalAlign: .middle,
            containerId: container.id
        )
        let element = CanvasElement.text(text)
        elements.append(element)
        if let index = elements.firstIndex(where: { $0.id == container.id }) {
            var refs = elements[index].boundElements ?? []
            refs.append(BoundElementRef(id: text.id, type: .text))
            elements[index].boundElements = refs
        }
        rebuildSpatialState()
        bumpRevision()
        textEditing = TextEditingSession(
            elementId: text.id,
            containerId: container.id,
            isNew: true,
            originalText: ""
        )
        selectedIDs = [text.id]
        bumpOverlay()
    }

    /// Live text updates while the overlay text view is edited.
    func updateEditingText(_ newText: String) {
        guard let session = textEditing,
              let index = elements.firstIndex(where: { $0.id == session.elementId }),
              case .text(var text) = elements[index]
        else { return }
        let trimmed = newText
        if trimmed == text.text { return }
        text.text = trimmed
        text.originalText = trimmed
        let container = session.containerId.flatMap { elementsByID[$0] }
        let maxWidth = container.map { max($0.width - 12, 40) }
        let measured = TextRasterizer.measure(
            text: trimmed.isEmpty ? " " : trimmed,
            fontSize: text.fontSize,
            fontFamily: text.fontFamily,
            maxWidth: maxWidth
        )
        text.width = max(Double(measured.width), 20)
        text.height = max(Double(measured.height), text.fontSize)
        elements[index] = .text(text)
        bumpRevision()
    }

    func commitTextEditingCurrent() {
        guard let session = textEditing else { return }
        let baseline = textEditBaseline ?? elements
        guard let index = elements.firstIndex(where: { $0.id == session.elementId }),
              case .text(var text) = elements[index]
        else {
            finishTextEditing(baseline: baseline, session: session)
            return
        }

        let content = text.text
        let isBlank = content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        if isBlank {
            let containerID = text.containerId
            elements.removeAll { $0.id == text.id }
            if let containerID, let containerIndex = elements.firstIndex(where: { $0.id == containerID }) {
                var refs = elements[containerIndex].boundElements ?? []
                refs.removeAll { $0.id == text.id }
                elements[containerIndex].boundElements = refs.isEmpty ? nil : refs
            }
        } else {
            let container = text.containerId.flatMap { id in
                elements.first { $0.id == id }
            }
            let maxWidth = container.map { max($0.width - 12, 40) }
            let measured = TextRasterizer.measure(
                text: content,
                fontSize: text.fontSize,
                fontFamily: text.fontFamily,
                maxWidth: maxWidth
            )
            text.width = max(Double(measured.width), 12)
            text.height = max(Double(measured.height), text.fontSize)
            text.originalText = content
            if container != nil {
                text.textAlign = .center
                text.verticalAlign = .middle
            }
            elements[index] = .text(text)
            // Grow a bound container vertically when text no longer fits.
            if let containerID = text.containerId,
               let containerIndex = elements.firstIndex(where: { $0.id == containerID })
            {
                var container = elements[containerIndex]
                let minHeight = text.height + 14
                if minHeight > container.height {
                    container.height = minHeight
                    elements[containerIndex] = container
                }
            }
            elements = SelectionEngine.recenterBoundText(elements: elements)
        }

        rebuildSpatialState()
        bumpRevision()
        finishTextEditing(baseline: baseline, session: session, recordName: session.isNew ? "Add Text" : "Edit Text")
    }

    private func finishTextEditing(
        baseline: [CanvasElement],
        session: TextEditingSession,
        recordName: String? = nil
    ) {
        if let recordName {
            history.commit(name: recordName, before: baseline, after: elements)
        }
        textEditing = nil
        textEditBaseline = nil
        if session.isNew || !elements.contains(where: { $0.id == session.elementId }) {
            selectedIDs.remove(session.elementId)
        }
        bumpOverlay()
    }

    func cancelTextEditing() {
        guard let session = textEditing else { return }
        if let baseline = textEditBaseline {
            elements = baseline
            rebuildSpatialState()
            bumpRevision()
        }
        textEditing = nil
        textEditBaseline = nil
        selectedIDs.remove(session.elementId)
        bumpOverlay()
    }

    // MARK: - Interactive transforms

    func beginTransform(name: String) {
        transformBaseline = elements
        transformName = name
        transformInitialBounds = selectionBounds
    }

    func applyLiveTranslate(by delta: Point2D) {
        guard let baseline = transformBaseline else { return }
        let updated = SelectionEngine.translate(elements: baseline, ids: selectedIDs, by: delta)
        applyLiveElements(updated)
    }

    func applyLiveResize(handle: ResizeHandle, to point: Point2D, keepAspect: Bool) {
        guard let baseline = transformBaseline, let initialBounds = transformInitialBounds else { return }
        let updated = SelectionEngine.resize(
            elements: baseline,
            ids: selectedIDs,
            initialBounds: initialBounds,
            handle: handle,
            to: point,
            keepAspect: keepAspect
        )
        applyLiveElements(updated)
    }

    func applyLiveRotate(angleDelta: Double, around pivot: Point2D) {
        guard let baseline = transformBaseline else { return }
        let updated = SelectionEngine.rotate(
            elements: baseline,
            ids: selectedIDs,
            by: angleDelta,
            around: pivot
        )
        applyLiveElements(updated)
    }

    func endTransform() {
        guard let baseline = transformBaseline else { return }
        transformBaseline = nil
        transformInitialBounds = nil
        history.commit(name: transformName, before: baseline, after: elements)
        bumpOverlay()
    }

    func cancelTransform() {
        guard let baseline = transformBaseline else { return }
        transformBaseline = nil
        transformInitialBounds = nil
        elements = baseline
        rebuildSpatialState()
        bumpRevision()
        bumpOverlay()
    }

    private func applyLiveElements(_ updated: [CanvasElement]) {
        elements = updated
        rebuildSpatialState(preserveOrderDictionaries: true)
        bumpRevision()
        bumpOverlay()
    }

    // MARK: - Inspector mutations

    @discardableResult
    func mutateSelected(name: String, _ transform: (inout CanvasElement) -> Void) -> Bool {
        guard !selectedIDs.isEmpty else { return false }
        let before = elements
        var changed = false
        var updated: [CanvasElement] = []
        updated.reserveCapacity(elements.count)
        for element in elements {
            if selectedIDs.contains(element.id) && !element.isDeleted {
                var copy = element
                transform(&copy)
                if copy != element { changed = true }
                updated.append(copy)
            } else {
                updated.append(element)
            }
        }
        guard changed else { return false }
        elements = updated
        rebuildSpatialState()
        let command = UndoHistory.makeCommand(name: name, before: before, after: elements)
        if let command { history.record(command) }
        bumpRevision()
        bumpOverlay()
        return true
    }

    func setStyleStrokeColor(_ hex: String) {
        let normalized = ColorMath.normalizeHex(hex) ?? hex
        if hasSelection {
            mutateSelected(name: "Change Stroke Color") { $0.strokeColor = normalized }
        } else {
            selectedColorHex = normalized
        }
        bumpOverlay()
    }

    func setStyleBackgroundColor(_ hex: String) {
        let normalized = hex.lowercased() == "transparent" ? "transparent" : (ColorMath.normalizeHex(hex) ?? hex)
        if hasSelection {
            mutateSelected(name: "Change Fill Color") { $0.backgroundColor = normalized }
        } else {
            defaultFillColor = normalized
        }
        bumpOverlay()
    }

    func setStyleStrokeWidth(_ width: Double) {
        if hasSelection {
            mutateSelected(name: "Change Stroke Width") { $0.strokeWidth = width }
        } else if let index = penWidthPresets.firstIndex(where: { abs($0 - width) < 0.01 }) {
            selectedPenWidthIndex = index
        } else {
            penWidthPresets[selectedPenWidthIndex] = width
        }
        bumpOverlay()
    }

    func setStyleStrokeStyle(_ style: StrokeStyle) {
        if hasSelection {
            mutateSelected(name: "Change Stroke Style") { $0.strokeStyle = style }
        } else {
            defaultStrokeStyle = style
        }
        bumpOverlay()
    }

    func setStyleFillStyle(_ style: ShapeFillStyle) {
        if hasSelection {
            mutateSelected(name: "Change Fill Style") { $0.fillStyle = style }
        } else {
            defaultFillStyle = style
        }
        bumpOverlay()
    }

    func setStyleRoughness(_ roughness: Int) {
        let clamped = min(max(roughness, 0), 2)
        if hasSelection {
            mutateSelected(name: "Change Roughness") { $0.roughness = clamped }
        } else {
            autoRoughness = false
            roughnessOverride = clamped
        }
        bumpOverlay()
    }

    func setStyleCornerRounded(_ rounded: Bool) {
        if hasSelection {
            mutateSelected(name: "Toggle Rounded Corners") { element in
                guard case .shape = element else { return }
                element.roundness = rounded ? .adaptive : nil
                if case .shape(var shape) = element {
                    shape.cornerRadius = 0
                    element = .shape(shape)
                }
            }
        } else {
            cornerRounded = rounded
        }
        bumpOverlay()
    }

    func setStyleOpacity(_ opacity: Double) {
        let clamped = min(max(opacity, 0.05), 1)
        if hasSelection {
            mutateSelected(name: "Change Opacity") { $0.opacity = clamped }
        }
        bumpOverlay()
    }

    func setStyleArrowRouting(_ style: ArrowRoutingStyle) {
        if hasSelection {
            mutateSelected(name: "Change Arrow Routing") { element in
                guard case .arrow = element else { return }
                element.roundness = style == .curved ? Roundness(type: 2, value: nil) : nil
                if case .arrow(var arrow) = element {
                    arrow.elbowed = style == .elbowed
                    element = .arrow(arrow)
                }
            }
            elements = ShapeSnapper.rerouteConnectedArrows(in: elements)
            rebuildSpatialState()
            bumpRevision()
        } else {
            arrowRoutingStyle = style
        }
        bumpOverlay()
    }

    func setStyleArrowStart(_ style: ArrowheadStyle) {
        if hasSelection {
            mutateSelected(name: "Change Start Arrowhead") { element in
                guard case .arrow(var arrow) = element else { return }
                arrow.arrowheadStartStyle = style
                element = .arrow(arrow)
            }
        } else {
            arrowStartStyle = style
        }
        bumpOverlay()
    }

    func setStyleArrowEnd(_ style: ArrowheadStyle) {
        if hasSelection {
            mutateSelected(name: "Change End Arrowhead") { element in
                guard case .arrow(var arrow) = element else { return }
                arrow.arrowheadEndStyle = style
                element = .arrow(arrow)
            }
        } else {
            arrowEndStyle = style
        }
        bumpOverlay()
    }

    func setStyleFontFamily(_ family: FontFamily) {
        if hasSelection {
            mutateSelected(name: "Change Font") { element in
                guard case .text(var text) = element else { return }
                text.fontFamily = family
                element = .text(text)
            }
        } else {
            textFontFamily = family
        }
        bumpOverlay()
    }

    func setStyleFontSize(_ size: Double) {
        let clamped = min(max(size, 8), 120)
        if hasSelection {
            mutateSelected(name: "Change Font Size") { element in
                guard case .text(var text) = element else { return }
                text.fontSize = clamped
                element = .text(text)
            }
            elements = SelectionEngine.recenterBoundText(elements: elements)
            rebuildSpatialState()
            bumpRevision()
        } else {
            textFontSize = clamped
        }
        bumpOverlay()
    }

    func setStyleTextAlign(_ align: TextAlign) {
        if hasSelection {
            mutateSelected(name: "Change Text Alignment") { element in
                guard case .text(var text) = element else { return }
                text.textAlign = align
                element = .text(text)
            }
            elements = SelectionEngine.recenterBoundText(elements: elements)
            rebuildSpatialState()
            bumpRevision()
        } else {
            textTextAlign = align
        }
        bumpOverlay()
    }

    // MARK: - Selection commands (z-order, group, duplicate, delete, lock)

    func duplicateSelection() {
        guard !selectedIDs.isEmpty else { return }
        let copies = SelectionEngine.duplicateElements(in: elements, ids: selectedIDs)
        guard !copies.isEmpty else { return }
        let before = elements
        elements.append(contentsOf: copies)
        rebuildSpatialState()
        history.commit(name: "Duplicate", before: before, after: elements)
        selectedIDs = Set(copies.map(\.id))
        bumpRevision()
        bumpOverlay()
    }

    func deleteSelection() {
        guard !selectedIDs.isEmpty else { return }
        let before = elements
        let deletedIDs = Set(elements.filter { selectedIDs.contains($0.id) && !$0.locked }.map(\.id))
        guard !deletedIDs.isEmpty else { return }
        elements.removeAll { deletedIDs.contains($0.id) }
        // Remove bound text attached to deleted containers and arrows bound to them.
        let remainingBoundText = elements.filter { element in
            if case .text(let text) = element, let container = text.containerId {
                return deletedIDs.contains(container)
            }
            return false
        }.map(\.id)
        let removeIDs = deletedIDs.union(remainingBoundText)
        elements.removeAll { removeIDs.contains($0.id) }
        elements = elements.map { element in
            var copy = element
            if var refs = copy.boundElements {
                refs.removeAll { removeIDs.contains($0.id) }
                copy.boundElements = refs.isEmpty ? nil : refs
            }
            if case .arrow(var arrow) = copy {
                if let id = arrow.startBinding?.elementId, removeIDs.contains(id) { arrow.startBinding = nil }
                if let id = arrow.endBinding?.elementId, removeIDs.contains(id) { arrow.endBinding = nil }
                copy = .arrow(arrow)
            }
            return copy
        }
        elements = ShapeSnapper.rerouteConnectedArrows(in: elements)
        rebuildSpatialState()
        history.commit(name: "Delete", before: before, after: elements)
        selectedIDs.removeAll()
        bumpRevision()
        bumpOverlay()
    }

    func groupSelection() {
        guard selectedIDs.count > 1 else { return }
        let before = elements
        elements = SelectionEngine.group(elements: elements, ids: selectedIDs)
        rebuildSpatialState()
        history.commit(name: "Group", before: before, after: elements)
        bumpRevision()
        bumpOverlay()
    }

    func ungroupSelection() {
        guard !selectedIDs.isEmpty else { return }
        let before = elements
        elements = SelectionEngine.ungroup(elements: elements, ids: selectedIDs)
        rebuildSpatialState()
        history.commit(name: "Ungroup", before: before, after: elements)
        bumpRevision()
        bumpOverlay()
    }

    func toggleLockSelection() {
        guard !selectedIDs.isEmpty else { return }
        let shouldLock = !selectedElementsLocked
        let before = elements
        elements = elements.map { element in
            guard selectedIDs.contains(element.id) else { return element }
            var copy = element
            copy.locked = shouldLock
            return copy
        }
        rebuildSpatialState()
        history.commit(name: shouldLock ? "Lock" : "Unlock", before: before, after: elements)
        bumpRevision()
        bumpOverlay()
    }

    func bringForwardSelection() {
        applyZOrder(name: "Bring Forward") { SelectionEngine.bringForward(elements: $0, ids: selectedIDs) }
    }

    func sendBackwardSelection() {
        applyZOrder(name: "Send Backward") { SelectionEngine.sendBackward(elements: $0, ids: selectedIDs) }
    }

    func bringToFrontSelection() {
        applyZOrder(name: "Bring to Front") { SelectionEngine.bringToFront(elements: $0, ids: selectedIDs) }
    }

    func sendToBackSelection() {
        applyZOrder(name: "Send to Back") { SelectionEngine.sendToBack(elements: $0, ids: selectedIDs) }
    }

    private func applyZOrder(name: String, _ transform: ([CanvasElement]) -> [CanvasElement]) {
        guard !selectedIDs.isEmpty else { return }
        let before = elements
        let updated = transform(elements)
        guard updated != before else { return }
        elements = updated
        rebuildSpatialState()
        history.commit(name: name, before: before, after: elements)
        bumpRevision()
        bumpOverlay()
    }

    func alignSelection(_ mode: AlignMode) {
        guard selectedIDs.count > 1 else { return }
        let before = elements
        let updated = SelectionEngine.align(elements: elements, ids: selectedIDs, mode: mode)
        guard updated != before else { return }
        elements = updated
        rebuildSpatialState()
        history.commit(name: "Align", before: before, after: elements)
        bumpRevision()
        bumpOverlay()
    }

    // MARK: - Eraser

    func beginInteractiveErase(mode: EraserMode) {
        guard interactiveSnapshot == nil else { return }
        interactiveSnapshot = elements
        interactiveEraserKind = mode.kind
    }

    func endInteractiveErase() {
        guard let before = interactiveSnapshot else { return }
        interactiveSnapshot = nil
        guard before != elements else { return }
        history.commit(
            name: interactiveEraserKind == .stroke ? "Stroke Erase" : "Precision Erase",
            before: before,
            after: elements
        )
        bumpOverlay()
    }

    func erase(at worldPoint: Point2D, radius: Double, mode: EraserMode) {
        erase(from: worldPoint, to: worldPoint, radius: radius, mode: mode)
    }

    func erase(from start: Point2D, to end: Point2D, radius: Double, mode: EraserMode) {
        guard radius.isFinite, radius > 0 else { return }
        let path: [Point2D] = start.distanceSquared(to: end) <= 1e-12 ? [start] : [start, end]
        switch mode.kind {
        case .stroke:
            applyStrokeEraser(eraserPath: path, radius: radius, highlighterOnly: mode.highlighterOnly)
        case .precision:
            applyPrecisionEraser(eraserPath: path, radius: radius, highlighterOnly: mode.highlighterOnly)
        }
    }

    private func applyStrokeEraser(eraserPath: [Point2D], radius: Double, highlighterOnly: Bool) {
        let eraserBounds = Rect2D.bounding(eraserPath).expanded(by: radius)
        let candidateIDs = spatialIndex.query(rect: eraserBounds)
        guard !candidateIDs.isEmpty else { return }

        var removed = Set<String>()
        for id in candidateIDs {
            guard let element = elementsByID[id], !element.isDeleted else { continue }
            if let stroke = element.asStroke {
                if StrokeSplitter.hitTest(
                    stroke: stroke,
                    eraserPath: eraserPath,
                    radius: radius,
                    highlighterOnly: highlighterOnly
                ) {
                    removed.insert(id)
                }
            } else if !highlighterOnly {
                // Whole-element erase for shapes, arrows, text, images and frames.
                let bounds = ElementGeometry.worldBounds(of: element, includeStrokeMargin: true)
                let expanded = bounds.expanded(by: radius)
                if eraserPath.contains(where: { expanded.contains($0) }) {
                    let hit = eraserPath.contains { point in
                        ElementGeometry.distance(from: point, to: element)
                            <= radius + max(element.strokeWidth * 0.5, 4)
                    }
                    if hit { removed.insert(id) }
                }
            }
        }
        guard !removed.isEmpty else { return }

        for id in removed {
            spatialIndex.remove(id: id)
            elementsByID.removeValue(forKey: id)
            orderByID.removeValue(forKey: id)
        }
        elements.removeAll { removed.contains($0.id) }
        // Drop arrows bound to erased shapes and bound text of erased containers.
        let removedTexts = elements.filter { element in
            if case .text(let text) = element, let container = text.containerId {
                return removed.contains(container)
            }
            return false
        }.map(\.id)
        if !removedTexts.isEmpty {
            for id in removedTexts {
                spatialIndex.remove(id: id)
                elementsByID.removeValue(forKey: id)
            }
            elements.removeAll { removedTexts.contains($0.id) }
        }
        elements = elements.map { element in
            guard case .arrow(var arrow) = element else { return element }
            if let startID = arrow.startBinding?.elementId, removed.contains(startID) {
                arrow.startBinding = nil
            }
            if let endID = arrow.endBinding?.elementId, removed.contains(endID) {
                arrow.endBinding = nil
            }
            return .arrow(arrow)
        }
        reindexOrder()
        bumpRevision()
        bumpOverlay()
    }

    private func applyPrecisionEraser(eraserPath: [Point2D], radius: Double, highlighterOnly: Bool) {
        let eraserBounds = Rect2D.bounding(eraserPath).expanded(by: radius)
        let candidateIDs = spatialIndex.query(rect: eraserBounds)
        guard !candidateIDs.isEmpty else { return }

        var replacements: [String: [CanvasElement]] = [:]
        for id in candidateIDs {
            guard let element = elementsByID[id], let stroke = element.asStroke else { continue }
            let pieces = StrokeSplitter.split(
                stroke: stroke,
                eraserPath: eraserPath,
                radius: radius,
                highlighterOnly: highlighterOnly
            )
            if pieces.count == 1, pieces[0].id == stroke.id { continue }
            replacements[id] = pieces.map { CanvasElement.stroke($0) }
        }
        guard !replacements.isEmpty else { return }

        var updated: [CanvasElement] = []
        updated.reserveCapacity(elements.count + replacements.count)
        for element in elements {
            if let replacement = replacements[element.id] {
                updated.append(contentsOf: replacement)
            } else {
                updated.append(element)
            }
        }

        for id in replacements.keys {
            spatialIndex.remove(id: id)
            elementsByID.removeValue(forKey: id)
            orderByID.removeValue(forKey: id)
        }
        for replacement in replacements.values {
            for newElement in replacement {
                elementsByID[newElement.id] = newElement
                spatialIndex.insert(id: newElement.id, rect: ElementGeometry.worldBounds(of: newElement))
            }
        }
        elements = updated
        reindexOrder()
        bumpRevision()
    }

    // MARK: - Undo / redo

    func undo() {
        guard interactiveSnapshot == nil, transformBaseline == nil else { return }
        if textEditing != nil {
            commitTextEditingCurrent()
        }
        guard history.undo(on: &elements) != nil else { return }
        rebuildSpatialState()
        pruneSelection()
        bumpRevision()
        bumpOverlay()
    }

    func redo() {
        guard interactiveSnapshot == nil, transformBaseline == nil else { return }
        if textEditing != nil {
            commitTextEditingCurrent()
        }
        guard history.redo(on: &elements) != nil else { return }
        rebuildSpatialState()
        pruneSelection()
        bumpRevision()
        bumpOverlay()
    }

    private func pruneSelection() {
        let live = Set(elements.filter { !$0.isDeleted }.map(\.id))
        selectedIDs = selectedIDs.intersection(live)
        bumpOverlay()
    }

    // MARK: - Scene queries for rendering

    func visibleElements(in worldRect: Rect2D) -> [CanvasElement] {
        let ids = spatialIndex.query(rect: worldRect)
        guard !ids.isEmpty else { return [] }
        var result: [CanvasElement] = []
        result.reserveCapacity(ids.count)
        for id in ids {
            if let element = elementsByID[id], !element.isDeleted {
                result.append(element)
            }
        }
        result.sort { lhs, rhs in
            (orderByID[lhs.id] ?? Int.max) < (orderByID[rhs.id] ?? Int.max)
        }
        return result
    }

    func elements(for ids: [String]) -> [CanvasElement] {
        ids.compactMap { elementsByID[$0] }
    }

    func hitTestElement(at worldPoint: Point2D, tolerance: Double) -> String? {
        SelectionEngine.hitTest(
            point: worldPoint,
            elements: elements,
            tolerance: tolerance,
            spatialIndex: spatialIndex,
            includeLocked: true
        )
    }

    // MARK: - Excalidraw import / export

    func exportBoardDocument() -> BoardDocument {
        BoardDocument(
            id: boardID,
            title: boardTitle,
            elements: elements,
            appState: boardAppState,
            files: boardFiles,
            source: boardSource,
            extraFields: boardExtraFields
        )
    }

    func exportExcalidrawData(prettyPrinted: Bool = true) throws -> Data {
        try ExcalidrawCodec.encode(exportBoardDocument(), prettyPrinted: prettyPrinted)
    }

    func importExcalidrawData(_ data: Data) throws {
        let board = try ExcalidrawCodec.decode(data)
        loadBoard(board)
    }

    func loadBoard(_ board: BoardDocument) {
        if textEditing != nil { cancelTextEditing() }
        boardID = board.id
        boardTitle = board.title
        boardAppState = board.appState
        boardFiles = board.files
        boardSource = board.source
        boardExtraFields = board.extraFields
        elements = board.elements
        history.clear()
        selectedIDs.removeAll()
        interactiveSnapshot = nil
        transformBaseline = nil
        shapePreview = nil
        marqueeRect = nil
        lassoPath.removeAll()
        snapTargets.removeAll()
        laserTrail.removeAll()
        rebuildSpatialState()
        bumpRevision()
        bumpOverlay()
    }

    // MARK: - Internal bookkeeping

    private func bumpRevision() {
        revision &+= 1
    }

    private func bumpOverlay() {
        overlayRevision &+= 1
    }

    private func reindexOrder() {
        orderByID.removeAll(keepingCapacity: true)
        orderByID.reserveCapacity(elements.count)
        for (index, element) in elements.enumerated() {
            orderByID[element.id] = index
        }
    }

    private func rebuildSpatialState(preserveOrderDictionaries: Bool = false) {
        _ = preserveOrderDictionaries
        elementsByID.removeAll(keepingCapacity: true)
        orderByID.removeAll(keepingCapacity: true)
        spatialIndex.removeAll()
        elementsByID.reserveCapacity(elements.count)
        orderByID.reserveCapacity(elements.count)
        for (index, element) in elements.enumerated() {
            elementsByID[element.id] = element
            orderByID[element.id] = index
            spatialIndex.insert(id: element.id, rect: ElementGeometry.worldBounds(of: element))
        }
    }
}
