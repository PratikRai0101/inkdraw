import Foundation
import Observation
import InkCore

/// Main-actor workspace state: tools, presets, document preview mode, camera,
/// committed Elements, spatial index, and atomic undo history.
@MainActor
@Observable
final class CanvasViewModel {

    // MARK: - Tool model

    enum Tool: String, CaseIterable, Sendable {
        case pen
        case highlighter
        case eraser

        var displayName: String {
            switch self {
            case .pen: return "Pen"
            case .highlighter: return "Highlighter"
            case .eraser: return "Eraser"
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

    // MARK: - Camera & scene

    var camera = Camera2D()

    var elements: [CanvasElement] = []
    private(set) var revision: Int = 0
    private(set) var history = UndoHistory()

    @ObservationIgnored private var elementsByID: [String: CanvasElement] = [:]
    @ObservationIgnored private var orderByID: [String: Int] = [:]
    @ObservationIgnored private var spatialIndex = RTree<String>(maxEntries: 12)
    @ObservationIgnored private var interactiveSnapshot: [CanvasElement]?
    @ObservationIgnored private var interactiveEraserKind: EraserMode.Kind = .stroke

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

    // MARK: - Workspace state

    var documentKind: DocumentKind = .board
    var paperTemplate: PaperTemplate = .ruled
    var paperTheme: PaperTheme = .light
    var isCanvasDarkMode: Bool = false
    var isZenMode: Bool = false
    var allowsFingerDrawing: Bool = false
    var dockEdge: DockEdge = .bottom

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
            return PenPreset(
                style: penStyle,
                colorHex: selectedColorHex,
                width: currentWidth,
                opacity: 1.0
            )
        case .highlighter:
            return PenPreset(
                style: .highlighter,
                colorHex: selectedColorHex,
                width: currentWidth,
                opacity: PenStyle.highlighter.defaultOpacity
            )
        case .eraser:
            return PenPreset(
                style: penStyle,
                colorHex: selectedColorHex,
                width: currentWidth,
                opacity: 1.0
            )
        }
    }

    /// Screen-space radius of the eraser tip (converted to world units by the input layer).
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

    // MARK: - Tool actions

    func selectTool(_ tool: Tool) {
        if tool != .eraser {
            lastInkTool = tool
        }
        activeTool = tool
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
        selectedColorHex = ColorMath.normalizeHex(hex) ?? hex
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
    }

    func togglePencilDoubleTap() {
        if activeTool == .eraser {
            activeTool = lastInkTool
        } else {
            lastInkTool = activeTool
            activeTool = .eraser
        }
    }

    func toggleCanvasDarkMode() {
        isCanvasDarkMode.toggle()
        if documentKind == .notebook {
            paperTheme = isCanvasDarkMode ? .dark : .light
        }
    }

    func toggleDocumentKind() {
        switch documentKind {
        case .board:
            documentKind = .notebook
            paperTheme = isCanvasDarkMode ? .dark : .light
        case .notebook:
            documentKind = .board
        }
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

    // MARK: - Committing ink

    @discardableResult
    func commitStroke(_ stroke: StrokeElement) -> Bool {
        guard !stroke.points.isEmpty else { return false }
        let element = CanvasElement.stroke(stroke)
        let insertIndex = elements.count
        elements.append(element)
        elementsByID[element.id] = element
        orderByID[element.id] = insertIndex
        spatialIndex.insert(id: element.id, rect: element.worldBounds)
        bumpRevision()
        history.record(
            UndoCommand(
                name: "Draw",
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
        )
        return true
    }

    // MARK: - Eraser

    func beginInteractiveErase(mode: EraserMode) {
        guard interactiveSnapshot == nil else { return }
        interactiveSnapshot = elements
        interactiveEraserKind = mode.kind
    }

    /// Applies the entire eraser drag as one atomic undo step.
    func endInteractiveErase() {
        guard let before = interactiveSnapshot else { return }
        interactiveSnapshot = nil
        guard before != elements else { return }
        history.commit(
            name: interactiveEraserKind == .stroke ? "Stroke Erase" : "Precision Erase",
            before: before,
            after: elements
        )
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
            guard let element = elementsByID[id], case .stroke(let stroke) = element else { continue }
            if StrokeSplitter.hitTest(
                stroke: stroke,
                eraserPath: eraserPath,
                radius: radius,
                highlighterOnly: highlighterOnly
            ) {
                removed.insert(id)
            }
        }
        guard !removed.isEmpty else { return }

        for id in removed {
            spatialIndex.remove(id: id)
            elementsByID.removeValue(forKey: id)
            orderByID.removeValue(forKey: id)
        }
        elements.removeAll { removed.contains($0.id) }
        reindexOrder()
        bumpRevision()
    }

    private func applyPrecisionEraser(eraserPath: [Point2D], radius: Double, highlighterOnly: Bool) {
        let eraserBounds = Rect2D.bounding(eraserPath).expanded(by: radius)
        let candidateIDs = spatialIndex.query(rect: eraserBounds)
        guard !candidateIDs.isEmpty else { return }

        var replacements: [String: [CanvasElement]] = [:]
        for id in candidateIDs {
            guard let element = elementsByID[id], case .stroke(let stroke) = element else { continue }
            let pieces = StrokeSplitter.split(
                stroke: stroke,
                eraserPath: eraserPath,
                radius: radius,
                highlighterOnly: highlighterOnly
            )
            // Untouched strokes are returned identically.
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
                spatialIndex.insert(id: newElement.id, rect: newElement.worldBounds)
            }
        }
        elements = updated
        reindexOrder()
        bumpRevision()
    }

    // MARK: - Undo / redo

    func undo() {
        guard interactiveSnapshot == nil else { return }
        guard history.undo(on: &elements) != nil else { return }
        rebuildSpatialState()
        bumpRevision()
    }

    func redo() {
        guard interactiveSnapshot == nil else { return }
        guard history.redo(on: &elements) != nil else { return }
        rebuildSpatialState()
        bumpRevision()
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

    // MARK: - Internal bookkeeping

    private func bumpRevision() {
        revision &+= 1
    }

    private func reindexOrder() {
        orderByID.removeAll(keepingCapacity: true)
        orderByID.reserveCapacity(elements.count)
        for (index, element) in elements.enumerated() {
            orderByID[element.id] = index
        }
    }

    private func rebuildSpatialState() {
        elementsByID.removeAll(keepingCapacity: true)
        orderByID.removeAll(keepingCapacity: true)
        spatialIndex.removeAll()
        elementsByID.reserveCapacity(elements.count)
        orderByID.reserveCapacity(elements.count)
        for (index, element) in elements.enumerated() {
            elementsByID[element.id] = element
            orderByID[element.id] = index
            spatialIndex.insert(id: element.id, rect: element.worldBounds)
        }
    }
}
