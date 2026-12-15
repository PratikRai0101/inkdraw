import UIKit
import MetalKit
import SwiftUI
import InkCore

/// Edge-to-edge 120Hz canvas view with coalesced Apple Pencil input,
/// Smart Pencil-First routing, two/three-finger tap undo/redo, M2 Apple Pencil
/// Hover, draw-and-hold shape snapping, full diagramming tools, and idle GPU
/// frame gating.
final class InkCanvasView: MTKView, UIPencilInteractionDelegate, UIGestureRecognizerDelegate, UIContextMenuInteractionDelegate {

    private enum Interaction {
        case pen(preset: PenPreset)
        case eraser(mode: EraserMode)
        case lasso
        case shape(kind: ShapeKind, startWorld: Point2D)
        case arrow(startWorld: Point2D)
        case laser
        case textTap(startScreen: CGPoint, moved: Bool)
        case selectPressed(startWorld: Point2D, startScreen: CGPoint)
        case selectMoving(startWorld: Point2D)
        case selectMarquee(startWorld: Point2D, started: Bool)
        case pdfTextSelect(startWorld: Point2D)
        case transformResize(handle: ResizeHandle)
        case transformRotate(pivot: Point2D, startAngle: Double)
    }

    private enum SelectionHandleHit {
        case resize(ResizeHandle)
        case rotate(pivot: Point2D, startAngle: Double)
    }

    private(set) var renderer: MetalCanvasRenderer?
    private weak var viewModel: CanvasViewModel?
    private var isActiveTab: Bool = true
    private var displayLink: CADisplayLink?
    private var pencilInteraction: UIPencilInteraction?
    private var hoverRecognizer: UIHoverGestureRecognizer?
    private var doubleTapRecognizer: UITapGestureRecognizer?
    private var scrollPanRecognizer: UIPanGestureRecognizer?
    private var pinchRecognizer: UIPinchGestureRecognizer?
    private var contextMenuInteraction: UIContextMenuInteraction?
    private var contextMenuWorldPoint: Point2D = .zero
    private var isSpacePressed = false

    // MARK: Primary interaction state (Pencil or finger)

    private var activePrimaryTouch: UITouch?
    private var interaction: Interaction?
    private var primaryHasMoved = false
    private var primaryStartTimestamp: TimeInterval = 0
    private var primaryLastScreenLocation: CGPoint = .zero

    // Pen state
    private var realStrokePoints: [StrokePoint] = []
    private var predictedStrokePoints: [StrokePoint] = []
    private var estimationIndexToPointIndex: [Int: Int] = [:]
    private var lastRealTimestamp: TimeInterval = 0
    private var lastRealLocation: CGPoint = .zero
    private var lastPenMoveTimestamp: TimeInterval = 0
    private var lastPenScreenLocation: CGPoint = .zero

    // Eraser / lasso / preview state
    private var eraserLastWorldPoint: Point2D?
    private var lassoPoints: [Point2D] = []
    private var previewSeed: UInt32 = 1

    // MARK: Pencil / direct touch tracking

    private var pencilTouch: UITouch?
    private var directTouches: [ObjectIdentifier: UITouch] = [:]
    private var directPrimaryTouch: UITouch?

    // MARK: Direct finger gestures (camera pan/pinch + 2/3 finger taps)

    private var gestureActive = false
    private var gestureStartedAt: TimeInterval = 0
    private var gestureMaxTouchCount = 0
    private var gestureHasMoved = false
    private var gestureLastCentroid: CGPoint = .zero
    private var gestureLastDistance: CGFloat?
    private var gestureAccumulatedMovement: CGFloat = 0
    private var gestureAccumulatedScaleDelta: CGFloat = 0
    private var cameraGestureActive = false

    // MARK: Idle GPU frame gating

    private var pendingRedraw = true
    private var lastSeenSceneRevision = -1
    private var lastSeenOverlayRevision = -1
    private var lastSeenCamera = Camera2D()

    // MARK: - Init

    override init(frame: CGRect, device: MTLDevice?) {
        super.init(frame: frame, device: device)
        configure()
    }

    required init(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    private func configure() {
        isMultipleTouchEnabled = true
        isExclusiveTouch = false
        isUserInteractionEnabled = true
        preferredFramesPerSecond = 120
        presentsWithTransaction = false
        isPaused = true
        enableSetNeedsDisplay = false
        framebufferOnly = true
        autoResizeDrawable = true
        colorPixelFormat = .bgra8Unorm
        sampleCount = 1
        clearColor = MTLClearColor(red: 0.98, green: 0.98, blue: 0.973, alpha: 1)

        let interaction = UIPencilInteraction()
        interaction.delegate = self
        addInteraction(interaction)
        pencilInteraction = interaction

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        hover.delegate = self
        hover.allowedTouchTypes = [
            NSNumber(value: UITouch.TouchType.pencil.rawValue),
            NSNumber(value: UITouch.TouchType.direct.rawValue),
        ]
        addGestureRecognizer(hover)
        hoverRecognizer = hover

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.cancelsTouchesInView = false
        doubleTap.delaysTouchesEnded = false
        doubleTap.delegate = self
        doubleTap.allowedTouchTypes = [
            NSNumber(value: UITouch.TouchType.direct.rawValue),
            NSNumber(value: UITouch.TouchType.pencil.rawValue),
        ]
        addGestureRecognizer(doubleTap)
        doubleTapRecognizer = doubleTap

        // Trackpad / mouse two-finger scroll pans the camera; Ctrl+scroll zooms.
        let scrollPan = UIPanGestureRecognizer(target: self, action: #selector(handleTrackpadScroll(_:)))
        scrollPan.allowedScrollTypesMask = .all
        scrollPan.cancelsTouchesInView = false
        scrollPan.delegate = self
        addGestureRecognizer(scrollPan)
        scrollPanRecognizer = scrollPan

        // Trackpad pinch zoom (direct touch pinch is handled manually).
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinchGesture(_:)))
        pinch.cancelsTouchesInView = false
        pinch.delegate = self
        addGestureRecognizer(pinch)
        pinchRecognizer = pinch

        // Right-click / long-press context menu.
        let contextMenu = UIContextMenuInteraction(delegate: self)
        addInteraction(contextMenu)
        contextMenuInteraction = contextMenu
    }

    // MARK: - Responder & keyboard shortcuts

    override var canBecomeFirstResponder: Bool { true }

    override var keyCommands: [UIKeyCommand]? {
        [
            keyCommand("Rectangle", "r", [], #selector(shortcutRectangle(_:))),
            keyCommand("Diamond", "d", [], #selector(shortcutDiamond(_:))),
            keyCommand("Ellipse", "o", [], #selector(shortcutEllipse(_:))),
            keyCommand("Arrow", "a", [], #selector(shortcutArrow(_:))),
            keyCommand("Line", "l", [], #selector(shortcutLine(_:))),
            keyCommand("Pen", "p", [], #selector(shortcutPen(_:))),
            keyCommand("Highlighter", "h", [], #selector(shortcutHighlighter(_:))),
            keyCommand("Text", "t", [], #selector(shortcutText(_:))),
            keyCommand("Eraser", "e", [], #selector(shortcutEraser(_:))),
            keyCommand("Selection", "v", [], #selector(shortcutSelect(_:))),
            keyCommand("Undo", "z", .command, #selector(shortcutUndo(_:))),
            keyCommand("Redo", "z", [.command, .shift], #selector(shortcutRedo(_:))),
            keyCommand("Duplicate", "d", .command, #selector(shortcutDuplicate(_:))),
            keyCommand("Group", "g", .command, #selector(shortcutGroup(_:))),
            keyCommand("Ungroup", "g", [.command, .shift], #selector(shortcutUngroup(_:))),
            keyCommand("Copy", "c", .command, #selector(shortcutCopy(_:))),
            keyCommand("Paste", "v", .command, #selector(shortcutPaste(_:))),
            keyCommand("Search", "k", .command, #selector(shortcutSearch(_:))),
            keyCommand("Delete", UIKeyCommand.inputDelete, [], #selector(shortcutDelete(_:))),
        ]
    }

    private func keyCommand(
        _ title: String,
        _ input: String,
        _ modifiers: UIKeyModifierFlags,
        _ action: Selector
    ) -> UIKeyCommand {
        let command = UIKeyCommand(
            title: title,
            image: nil,
            action: action,
            input: input,
            modifierFlags: modifiers,
            propertyList: nil
        )
        command.wantsPriorityOverSystemBehavior = true
        return command
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var handled = false
        for press in presses {
            if press.key?.charactersIgnoringModifiers == " " {
                isSpacePressed = true
                handled = true
            }
        }
        if !handled {
            super.pressesBegan(presses, with: event)
        }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var handled = false
        for press in presses {
            if press.key?.charactersIgnoringModifiers == " " {
                isSpacePressed = false
                handled = true
            }
        }
        if !handled {
            super.pressesEnded(presses, with: event)
        }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var handled = false
        for press in presses {
            if press.key?.charactersIgnoringModifiers == " " {
                isSpacePressed = false
                handled = true
            }
        }
        if !handled {
            super.pressesCancelled(presses, with: event)
        }
    }

    private var shortcutsAllowed: Bool {
        viewModel?.textEditing == nil
    }

    @objc private func shortcutRectangle(_ sender: Any?) {
        guard shortcutsAllowed, let viewModel else { return }
        viewModel.selectShapeKind(.rectangle)
    }

    @objc private func shortcutDiamond(_ sender: Any?) {
        guard shortcutsAllowed, let viewModel else { return }
        viewModel.selectShapeKind(.diamond)
    }

    @objc private func shortcutEllipse(_ sender: Any?) {
        guard shortcutsAllowed, let viewModel else { return }
        viewModel.selectShapeKind(.ellipse)
    }

    @objc private func shortcutArrow(_ sender: Any?) {
        guard shortcutsAllowed, let viewModel else { return }
        viewModel.selectTool(.arrow)
    }

    @objc private func shortcutLine(_ sender: Any?) {
        guard shortcutsAllowed, let viewModel else { return }
        viewModel.selectShapeKind(.line)
    }

    @objc private func shortcutPen(_ sender: Any?) {
        guard shortcutsAllowed, let viewModel else { return }
        viewModel.selectPenStyle(.ballpoint)
    }

    @objc private func shortcutHighlighter(_ sender: Any?) {
        guard shortcutsAllowed, let viewModel else { return }
        viewModel.selectTool(.highlighter)
    }

    @objc private func shortcutText(_ sender: Any?) {
        guard shortcutsAllowed, let viewModel else { return }
        viewModel.selectTool(.text)
    }

    @objc private func shortcutEraser(_ sender: Any?) {
        guard shortcutsAllowed, let viewModel else { return }
        viewModel.selectTool(.eraser)
    }

    @objc private func shortcutSelect(_ sender: Any?) {
        guard shortcutsAllowed, let viewModel else { return }
        viewModel.selectTool(.select)
    }

    @objc private func shortcutUndo(_ sender: Any?) {
        guard shortcutsAllowed, let viewModel else { return }
        viewModel.undo()
    }

    @objc private func shortcutRedo(_ sender: Any?) {
        guard shortcutsAllowed, let viewModel else { return }
        viewModel.redo()
    }

    @objc private func shortcutDuplicate(_ sender: Any?) {
        guard shortcutsAllowed, let viewModel else { return }
        viewModel.duplicateSelection()
    }

    @objc private func shortcutGroup(_ sender: Any?) {
        guard shortcutsAllowed, let viewModel else { return }
        viewModel.groupSelection()
    }

    @objc private func shortcutUngroup(_ sender: Any?) {
        guard shortcutsAllowed, let viewModel else { return }
        viewModel.ungroupSelection()
    }

    @objc private func shortcutCopy(_ sender: Any?) {
        guard shortcutsAllowed, let viewModel else { return }
        _ = viewModel.copySelectionToPasteboard()
    }

    @objc private func shortcutPaste(_ sender: Any?) {
        guard shortcutsAllowed, let viewModel else { return }
        _ = viewModel.pasteFromPasteboard()
    }

    @objc private func shortcutSearch(_ sender: Any?) {
        guard shortcutsAllowed, let viewModel else { return }
        viewModel.onRequestGlobalSearch?()
    }

    @objc private func shortcutDelete(_ sender: Any?) {
        guard shortcutsAllowed, let viewModel else { return }
        viewModel.deleteSelection()
    }

    // MARK: - Trackpad & pinch gestures

    @objc private func handleTrackpadScroll(_ recognizer: UIPanGestureRecognizer) {
        guard let viewModel else { return }
        guard directTouches.isEmpty, activePrimaryTouch == nil, !gestureActive else { return }
        switch recognizer.state {
        case .began:
            renderer?.beginCameraInteraction()
            pendingRedraw = true
        case .changed:
            let translation = recognizer.translation(in: self)
            recognizer.setTranslation(.zero, in: self)
            if recognizer.modifierFlags.contains(.control) {
                let factor = exp(Double(-translation.y) * 0.01)
                let location = recognizer.location(in: self)
                viewModel.camera.zoom(
                    by: Double(factor),
                    about: Point2D(x: Double(location.x), y: Double(location.y))
                )
            } else if abs(translation.x) > 0.001 || abs(translation.y) > 0.001 {
                viewModel.camera.pan(
                    by: Point2D(x: Double(translation.x), y: Double(translation.y))
                )
            }
            pendingRedraw = true
        case .ended, .cancelled, .failed:
            renderer?.endCameraInteraction()
            pendingRedraw = true
        default:
            break
        }
    }

    @objc private func handlePinchGesture(_ recognizer: UIPinchGestureRecognizer) {
        guard let viewModel else { return }
        // Direct two-finger pinch is handled by raw touch tracking; this
        // recognizer covers trackpad pinch gestures (no direct touches).
        guard directTouches.isEmpty else { return }
        switch recognizer.state {
        case .began:
            renderer?.beginCameraInteraction()
            pendingRedraw = true
        case .changed:
            let location = recognizer.location(in: self)
            viewModel.camera.zoom(
                by: Double(recognizer.scale),
                about: Point2D(x: Double(location.x), y: Double(location.y))
            )
            recognizer.scale = 1
            pendingRedraw = true
        case .ended, .cancelled, .failed:
            renderer?.endCameraInteraction()
            pendingRedraw = true
        default:
            break
        }
    }

    // MARK: - Context menu

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let viewModel else { return nil }
        let world = worldPoint(from: location)
        contextMenuWorldPoint = world
        if let hitID = viewModel.hitTestElement(at: world, tolerance: 10), !viewModel.hasSelection {
            viewModel.selectElement(hitID)
        }
        let pdfText = viewModel.pdfText(at: world)
        let pdfLink = viewModel.pdfLink(at: world)
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self, weak viewModel] _ in
            guard let self, let viewModel else { return nil }
            var actions: [UIMenuElement] = []
            if viewModel.hasSelection {
                actions.append(UIAction(title: "Copy", image: UIImage(systemName: "doc.on.doc")) { _ in
                    _ = viewModel.copySelectionToPasteboard()
                })
                actions.append(UIAction(title: "Duplicate", image: UIImage(systemName: "plus.square.on.square")) { _ in
                    viewModel.duplicateSelection()
                })
                if viewModel.canConvertSelectedHandwritingToText {
                    actions.append(UIAction(title: "Convert Handwriting to Text", image: UIImage(systemName: "text.viewfinder")) { _ in
                        Task { _ = await viewModel.convertSelectedHandwritingToText() }
                    })
                }
                if viewModel.selectedIDs.count > 1 {
                    actions.append(UIAction(title: "Group", image: UIImage(systemName: "square.on.square")) { _ in
                        viewModel.groupSelection()
                    })
                }
                actions.append(UIAction(title: "Ungroup", image: UIImage(systemName: "square.dashed")) { _ in
                    viewModel.ungroupSelection()
                })
                actions.append(UIAction(title: viewModel.selectedElementsLocked ? "Unlock" : "Lock", image: UIImage(systemName: viewModel.selectedElementsLocked ? "lock.open" : "lock")) { _ in
                    viewModel.toggleLockSelection()
                })
                actions.append(UIAction(title: "Delete", image: UIImage(systemName: "trash"), attributes: .destructive) { _ in
                    viewModel.deleteSelection()
                })
            } else {
                actions.append(UIAction(title: "Paste", image: UIImage(systemName: "doc.on.clipboard")) { _ in
                    _ = viewModel.pasteFromPasteboard()
                })
                actions.append(UIAction(title: "Select All", image: UIImage(systemName: "square.dashed")) { _ in
                    viewModel.selectAll()
                })
            }
            if let pdfText, !pdfText.isEmpty {
                actions.append(UIAction(title: "Copy PDF Text", image: UIImage(systemName: "doc.on.doc")) { _ in
                    self.copyPDFText(pdfText)
                })
            }
            if let pdfLink {
                let title: String
                switch pdfLink {
                case .page: title = "Open Link in Notebook"
                case .url(let url): title = "Open \(url.host ?? url.absoluteString)"
                }
                actions.append(UIAction(title: title, image: UIImage(systemName: "link")) { _ in
                    _ = self.activatePDFLink(pdfLink)
                })
            }
            return UIMenu(title: "", children: actions)
        }
    }

    private func copyPDFText(_ text: String) {
        UIPasteboard.general.string = text
    }

    private func activatePDFLink(_ link: PDFLinkTarget) -> Bool {
        guard let viewModel else { return false }
        switch link {
        case .page(let pdfPageIndex):
            viewModel.openPDFPage(pdfPageIndex)
        case .url(let url):
            viewModel.onOpenExternalURL?(url)
        }
        return true
    }

    /// Connects the view to its main-actor view model and renderer.
    func attach(viewModel: CanvasViewModel) {
        self.viewModel = viewModel
        if renderer == nil, let device {
            let created = MetalCanvasRenderer(device: device, viewModel: viewModel)
            renderer = created
            delegate = created
        } else {
            renderer?.viewModel = viewModel
        }
        renderer?.onNeedsRedraw = { [weak self] in
            self?.pendingRedraw = true
        }
        startDisplayLinkIfNeeded()
        if isActiveTab, !isFirstResponder {
            _ = becomeFirstResponder()
        }
        pendingRedraw = true
        setNeedsLayout()
    }

    func setActiveTab(_ active: Bool) {
        isActiveTab = active
        if active {
            if !isFirstResponder {
                _ = becomeFirstResponder()
            }
        } else if isFirstResponder {
            resignFirstResponder()
        }
    }

    // MARK: - Display link & layout

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            startDisplayLinkIfNeeded()
            if isActiveTab, !isFirstResponder {
                _ = becomeFirstResponder()
            }
            pendingRedraw = true
            setNeedsLayout()
        } else {
            stopDisplayLink()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let viewModel else { return }
        viewModel.updateCanvasSize(bounds.size)
        viewModel.centerCameraIfNeeded(in: bounds.size)
    }

    private func startDisplayLinkIfNeeded() {
        guard displayLink == nil, window != nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(handleDisplayLink(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func handleDisplayLink(_ link: CADisplayLink) {
        guard window != nil, renderer != nil, let viewModel else { return }
        let now = CACurrentMediaTime()

        checkHoldSnap(now: now)
        let laserActive = viewModel.pruneLaserTrail(now: now)

        let sceneRevision = viewModel.revision
        let overlayRevision = viewModel.overlayRevision
        let camera = viewModel.camera

        var shouldDraw = pendingRedraw
        if sceneRevision != lastSeenSceneRevision
            || overlayRevision != lastSeenOverlayRevision
            || camera != lastSeenCamera
        {
            shouldDraw = true
        }
        if activePrimaryTouch != nil
            || interaction != nil
            || gestureActive
            || cameraGestureActive
            || viewModel.shapePreview != nil
            || laserActive
            || renderer?.liveStroke != nil
        {
            shouldDraw = true
        }

        guard shouldDraw else { return }
        pendingRedraw = false
        lastSeenSceneRevision = sceneRevision
        lastSeenOverlayRevision = overlayRevision
        lastSeenCamera = camera
        draw()
    }

    // MARK: - Pencil interaction

    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
        guard activePrimaryTouch == nil else { return }
        viewModel?.togglePencilDoubleTap()
    }

    // MARK: - Gesture recognizers

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        true
    }

    @objc private func handleHover(_ recognizer: UIHoverGestureRecognizer) {
        guard let viewModel else { return }
        switch recognizer.state {
        case .began, .changed:
            let screen = recognizer.location(in: self)
            let world = worldPoint(from: screen)
            let zoom = max(viewModel.camera.zoom, 0.0001)
            let radiusScreen: Double
            switch viewModel.activeTool {
            case .pen, .highlighter:
                radiusScreen = max(viewModel.currentWidth * 0.5 * zoom, 3)
            case .eraser:
                radiusScreen = Double(viewModel.eraserScreenRadius)
            case .laser:
                radiusScreen = 5
            default:
                radiusScreen = 0
            }
            viewModel.setHoverState(
                CanvasViewModel.HoverState(
                    worldPoint: world,
                    tool: viewModel.activeTool,
                    radiusScreen: radiusScreen
                )
            )
            if viewModel.activeTool == .arrow, !isArrowDragging {
                viewModel.setSnapTargets(
                    ShapeSnapper.snapTargets(
                        near: world,
                        among: viewModel.elements,
                        snapRadius: viewModel.snapRadiusWorld * 1.4
                    )
                )
            }
        case .ended, .cancelled:
            viewModel.setHoverState(nil)
            if viewModel.activeTool == .arrow, !isArrowDragging {
                viewModel.setSnapTargets([])
            }
        default:
            break
        }
    }

    private var isArrowDragging: Bool {
        if case .arrow = interaction { return true }
        return false
    }

    @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended, let viewModel, viewModel.textEditing == nil else { return }
        let screen = recognizer.location(in: self)
        let world = worldPoint(from: screen)
        viewModel.beginTextEditingForDoubleTap(at: world)
        pendingRedraw = true
    }

    // MARK: - Coordinate & sample helpers

    private func worldPoint(from screenPoint: CGPoint) -> Point2D {
        let camera = viewModel?.camera ?? Camera2D()
        return camera.screenToWorld(
            Point2D(x: Double(screenPoint.x), y: Double(screenPoint.y))
        )
    }

    private func pressure(for touch: UITouch, fallback: Double) -> Double {
        guard touch.type == .pencil else { return fallback }
        let maxForce = Double(touch.maximumPossibleForce)
        if touch.force > 0, maxForce > 0 {
            return min(1, max(0, Double(touch.force) / maxForce))
        }
        return fallback
    }

    private func tilt(for touch: UITouch) -> (Double, Double) {
        guard touch.type == .pencil else { return (0, 0) }
        let altitude = Double(touch.altitudeAngle)
        let magnitude = cos(altitude)
        let azimuth = Double(touch.azimuthAngle(in: self))
        return (cos(azimuth) * magnitude, sin(azimuth) * magnitude)
    }

    private func makeStrokePoint(
        touch: UITouch,
        fallbackPressure: Double,
        locationOverride: CGPoint? = nil
    ) -> StrokePoint {
        let screenLocation = locationOverride ?? touch.location(in: self)
        let world = worldPoint(from: screenLocation)
        let normalizedPressure = pressure(for: touch, fallback: fallbackPressure)
        let (tiltX, tiltY) = tilt(for: touch)
        return StrokePoint(
            x: world.x,
            y: world.y,
            pressure: normalizedPressure,
            tiltX: tiltX,
            tiltY: tiltY,
            timestamp: Double(touch.timestamp)
        )
    }

    // MARK: - Touch lifecycle

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        guard viewModel != nil else { return }
        if viewModel?.textEditing == nil, !isFirstResponder {
            becomeFirstResponder()
        }

        // Process Pencil first so a palm landing in the same event is rejected.
        for touch in touches where touch.type == .pencil {
            handlePencilBegan(touch, event: event)
        }
        for touch in touches where touch.type != .pencil {
            handleDirectTouchBegan(touch, event: event)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesMoved(touches, with: event)
        guard viewModel != nil else { return }
        for touch in touches where touch.type == .pencil {
            if activePrimaryTouch === touch {
                handlePrimaryMoved(touch, event: event)
            }
        }
        for touch in touches where touch.type != .pencil {
            handleDirectTouchMoved(touch, event: event)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        handleTouchesEndedOrCancelled(touches, event: event, cancelled: false)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        handleTouchesEndedOrCancelled(touches, event: event, cancelled: true)
    }

    /// Force/altitude refinement for estimated touch properties.
    override func touchesEstimatedPropertiesUpdated(_ touches: Set<UITouch>) {
        super.touchesEstimatedPropertiesUpdated(touches)
        guard case .pen? = interaction else { return }
        var didChange = false
        for touch in touches {
            guard let updateIndex = touch.estimationUpdateIndex?.intValue else { continue }
            guard let pointIndex = estimationIndexToPointIndex[updateIndex],
                  realStrokePoints.indices.contains(pointIndex)
            else {
                continue
            }
            let existing = realStrokePoints[pointIndex]
            let updatedPressure = pressure(for: touch, fallback: existing.pressure)
            let (updatedTiltX, updatedTiltY) = tilt(for: touch)
            realStrokePoints[pointIndex].pressure = updatedPressure
            realStrokePoints[pointIndex].tiltX = updatedTiltX
            realStrokePoints[pointIndex].tiltY = updatedTiltY
            didChange = true
        }
        if didChange {
            updateLiveStrokeRendering()
        }
    }

    // MARK: - Pencil / direct began

    private func handlePencilBegan(_ touch: UITouch, event: UIEvent?) {
        guard viewModel != nil else { return }
        if pencilTouch == nil {
            pencilTouch = touch
        }
        if !directTouches.isEmpty || directPrimaryTouch != nil {
            abandonDirectInteraction()
        }
        guard activePrimaryTouch == nil else { return }
        beginPrimaryInteraction(touch: touch, event: event)
    }

    private func handleDirectTouchBegan(_ touch: UITouch, event: UIEvent?) {
        guard viewModel != nil else { return }
        // Hardware palm rejection: direct touches never draw or pan while Pencil is active.
        if pencilTouch != nil || activePrimaryTouch?.type == .pencil {
            return
        }

        let id = ObjectIdentifier(touch)
        directTouches[id] = touch

        if directTouches.count == 1 {
            if shouldDirectInteract(touch: touch) {
                directPrimaryTouch = touch
                beginPrimaryInteraction(touch: touch, event: event)
            } else {
                beginFingerGestureTracking(with: touch, maxTouchCount: 1, alreadyMoved: false)
            }
            return
        }

        // A second finger arrived while a direct primary interaction was active:
        // cancel it and transition to a camera gesture (or two-finger tap undo).
        if let primary = directPrimaryTouch {
            let alreadyMoved = primaryHasMoved
            let startedAt = primaryStartTimestamp
            cancelPrimaryInteraction()
            directPrimaryTouch = nil
            _ = primary
            beginFingerGestureTracking(
                with: touch,
                maxTouchCount: max(2, directTouches.count),
                alreadyMoved: alreadyMoved,
                startedAt: startedAt
            )
            return
        }

        if gestureActive {
            gestureMaxTouchCount = max(gestureMaxTouchCount, directTouches.count)
            refreshGestureBaselines()
        } else {
            beginFingerGestureTracking(with: touch, maxTouchCount: directTouches.count, alreadyMoved: false)
        }
    }

    private func shouldDirectInteract(touch: UITouch) -> Bool {
        guard let viewModel else { return false }
        if isSpacePressed {
            return false
        }
        if viewModel.activeTool.isSelectionTool {
            return true
        }
        if viewModel.hasSelection {
            let screen = touch.location(in: self)
            if let bounds = viewModel.selectionBounds, selectionHandleHit(at: screen, bounds: bounds) != nil {
                return true
            }
        }
        return viewModel.allowsFingerDrawing
    }

    private func handleDirectTouchMoved(_ touch: UITouch, event: UIEvent?) {
        guard let viewModel else { return }
        if directPrimaryTouch === touch {
            handlePrimaryMoved(touch, event: event)
            return
        }
        guard gestureActive, directTouches[ObjectIdentifier(touch)] != nil else { return }

        let count = directTouches.count
        let centroid = centroidOfDirectTouches()
        let deltaX = centroid.x - gestureLastCentroid.x
        let deltaY = centroid.y - gestureLastCentroid.y

        var scale: CGFloat = 1
        var hasScale = false
        if count >= 2, let previousDistance = gestureLastDistance,
           let currentDistance = distanceBetweenFirstTwoTouches(),
           previousDistance > 1, currentDistance > 0
        {
            scale = currentDistance / previousDistance
            hasScale = true
            gestureAccumulatedScaleDelta += abs(scale - 1)
            gestureLastDistance = currentDistance
        } else if count >= 2 {
            gestureLastDistance = distanceBetweenFirstTwoTouches()
        }

        gestureAccumulatedMovement += hypot(deltaX, deltaY)
        if !gestureHasMoved {
            if gestureAccumulatedMovement > 8 || abs(gestureAccumulatedScaleDelta) > 0.03 {
                gestureHasMoved = true
            }
        }

        if gestureHasMoved {
            if abs(deltaX) > 1e-6 || abs(deltaY) > 1e-6 {
                beginCameraGestureIfNeeded()
                viewModel.camera.pan(by: Point2D(x: Double(deltaX), y: Double(deltaY)))
            }
            if hasScale, abs(scale - 1) > 1e-5 {
                beginCameraGestureIfNeeded()
                viewModel.camera.zoom(
                    by: Double(scale),
                    about: Point2D(x: Double(centroid.x), y: Double(centroid.y))
                )
            }
        }
        gestureLastCentroid = centroid
    }

    private func handleTouchesEndedOrCancelled(_ touches: Set<UITouch>, event: UIEvent?, cancelled: Bool) {
        guard viewModel != nil else { return }

        for touch in touches where touch.type == .pencil {
            if activePrimaryTouch === touch {
                handlePrimaryEnded(touch, event: event, cancelled: cancelled)
            }
            if pencilTouch === touch {
                pencilTouch = nil
            }
        }

        for touch in touches where touch.type != .pencil {
            let id = ObjectIdentifier(touch)
            guard directTouches.removeValue(forKey: id) != nil else { continue }

            if directPrimaryTouch === touch {
                handlePrimaryEnded(touch, event: event, cancelled: cancelled)
                directPrimaryTouch = nil
            }

            if directTouches.isEmpty {
                endFingerGesture(cancelled: cancelled, endingTouch: touch)
            } else if gestureActive {
                refreshGestureBaselines()
                if directTouches.count < 2 {
                    gestureLastDistance = nil
                }
            }
        }
    }

    // MARK: - Finger gesture tracking

    private func beginFingerGestureTracking(
        with touch: UITouch,
        maxTouchCount: Int,
        alreadyMoved: Bool,
        startedAt: TimeInterval? = nil
    ) {
        gestureActive = true
        gestureStartedAt = startedAt ?? touch.timestamp
        gestureMaxTouchCount = maxTouchCount
        gestureHasMoved = alreadyMoved
        gestureAccumulatedMovement = alreadyMoved ? 100 : 0
        gestureAccumulatedScaleDelta = 0
        gestureLastDistance = nil
        refreshGestureBaselines()
    }

    private func refreshGestureBaselines() {
        gestureLastCentroid = centroidOfDirectTouches()
        if directTouches.count >= 2 {
            gestureLastDistance = distanceBetweenFirstTwoTouches()
        } else {
            gestureLastDistance = nil
        }
    }

    private func centroidOfDirectTouches() -> CGPoint {
        guard !directTouches.isEmpty else { return .zero }
        var sumX: CGFloat = 0
        var sumY: CGFloat = 0
        for touch in directTouches.values {
            let point = touch.location(in: self)
            sumX += point.x
            sumY += point.y
        }
        let count = CGFloat(directTouches.count)
        return CGPoint(x: sumX / count, y: sumY / count)
    }

    private func distanceBetweenFirstTwoTouches() -> CGFloat? {
        guard directTouches.count >= 2 else { return nil }
        let touches = Array(directTouches.values)
        let first = touches[0].location(in: self)
        let second = touches[1].location(in: self)
        return hypot(first.x - second.x, first.y - second.y)
    }

    private func endFingerGesture(cancelled: Bool, endingTouch: UITouch?) {
        if gestureActive {
            let endTimestamp = endingTouch.map { Double($0.timestamp) } ?? gestureStartedAt
            let duration = endTimestamp - gestureStartedAt
            let isTap = !cancelled
                && !gestureHasMoved
                && duration >= 0
                && duration < 0.45
                && gestureMaxTouchCount >= 2
            if isTap, let viewModel {
                if gestureMaxTouchCount == 2 {
                    viewModel.undo()
                } else if gestureMaxTouchCount == 3 {
                    viewModel.redo()
                }
            }
        }
        endCameraGestureIfNeeded()
        resetGestureState()
    }

    private func resetGestureState() {
        gestureActive = false
        gestureStartedAt = 0
        gestureMaxTouchCount = 0
        gestureHasMoved = false
        gestureLastCentroid = .zero
        gestureLastDistance = nil
        gestureAccumulatedMovement = 0
        gestureAccumulatedScaleDelta = 0
    }

    private func beginCameraGestureIfNeeded() {
        guard !cameraGestureActive else { return }
        cameraGestureActive = true
        renderer?.beginCameraInteraction()
    }

    private func endCameraGestureIfNeeded() {
        guard cameraGestureActive else { return }
        cameraGestureActive = false
        renderer?.endCameraInteraction()
        pendingRedraw = true
    }

    private func abandonDirectInteraction() {
        if directPrimaryTouch != nil {
            cancelPrimaryInteraction()
            directPrimaryTouch = nil
        }
        directTouches.removeAll()
        endCameraGestureIfNeeded()
        resetGestureState()
    }

    // MARK: - Primary interaction lifecycle

    private func beginPrimaryInteraction(touch: UITouch, event: UIEvent?) {
        guard let viewModel, activePrimaryTouch == nil else { return }
        activePrimaryTouch = touch
        primaryHasMoved = false
        primaryStartTimestamp = touch.timestamp
        let screen = touch.location(in: self)
        primaryLastScreenLocation = screen
        realStrokePoints.removeAll(keepingCapacity: true)
        predictedStrokePoints.removeAll(keepingCapacity: true)
        estimationIndexToPointIndex.removeAll(keepingCapacity: true)
        eraserLastWorldPoint = nil
        lastRealTimestamp = Double(touch.timestamp)
        lastRealLocation = screen
        lassoPoints.removeAll(keepingCapacity: true)
        previewSeed = UInt32.random(in: 1...UInt32.max)

        switch viewModel.activeTool {
        case .pen, .highlighter:
            let preset = viewModel.currentPenPreset
            interaction = .pen(preset: preset)
            let initial = makeStrokePoint(touch: touch, fallbackPressure: 0.5)
            realStrokePoints = [initial]
            if let updateIndex = touch.estimationUpdateIndex?.intValue {
                estimationIndexToPointIndex[updateIndex] = 0
            }
            lastPenMoveTimestamp = CACurrentMediaTime()
            lastPenScreenLocation = screen
            updatePredictedTail(for: touch, event: event)
            updateLiveStrokeRendering()

        case .eraser:
            let mode = viewModel.eraserMode
            interaction = .eraser(mode: mode)
            viewModel.beginInteractiveErase(mode: mode)
            let world = worldPoint(from: screen)
            let radius = eraserRadiusWorld(for: mode)
            viewModel.erase(at: world, radius: radius, mode: mode)
            eraserLastWorldPoint = world
            renderer?.liveStroke = nil

        case .shape(let kind):
            let world = worldPoint(from: screen)
            interaction = .shape(kind: kind, startWorld: world)
            viewModel.setShapePreview(nil)
            viewModel.setSnapTargets([])
            renderer?.liveStroke = nil

        case .arrow:
            let world = worldPoint(from: screen)
            interaction = .arrow(startWorld: world)
            viewModel.setShapePreview(nil)
            viewModel.setSnapTargets(
                ShapeSnapper.snapTargets(
                    near: world,
                    among: viewModel.elements,
                    snapRadius: viewModel.snapRadiusWorld
                )
            )
            renderer?.liveStroke = nil

        case .laser:
            interaction = .laser
            let world = worldPoint(from: screen)
            viewModel.appendLaserSample(world, timestamp: CACurrentMediaTime())
            renderer?.liveStroke = nil

        case .text:
            interaction = .textTap(startScreen: screen, moved: false)
            renderer?.liveStroke = nil

        case .select:
            beginSelectInteraction(touch: touch)
            renderer?.liveStroke = nil

        case .lasso:
            let world = worldPoint(from: screen)
            interaction = .lasso
            lassoPoints = [world]
            viewModel.setLassoPath(lassoPoints)
            renderer?.liveStroke = nil
        }
        pendingRedraw = true
    }

    private func handlePrimaryMoved(_ touch: UITouch, event: UIEvent?) {
        guard let viewModel else { return }
        let screen = touch.location(in: self)
        if hypot(screen.x - primaryLastScreenLocation.x, screen.y - primaryLastScreenLocation.y) > 2 {
            primaryHasMoved = true
            primaryLastScreenLocation = screen
        }
        guard let current = interaction else { return }

        switch current {
        case .pen:
            processPenTouch(touch, event: event, isEnding: false)
        case .eraser(let mode):
            processEraserTouch(touch, event: event, mode: mode, isEnding: false)
        case .shape(let kind, let start):
            let world = worldPoint(from: screen)
            if let preview = makeShapePreview(kind: kind, start: start, end: world) {
                viewModel.setShapePreview(.shape(preview))
            }
        case .arrow(let start):
            let world = worldPoint(from: screen)
            if let preview = makeArrowPreview(start: start, end: world) {
                viewModel.setShapePreview(.arrow(preview))
            }
        case .laser:
            let coalesced = event?.coalescedTouches(for: touch) ?? [touch]
            for sample in coalesced {
                let world = worldPoint(from: sample.location(in: self))
                if let last = viewModel.laserTrail.last,
                   last.point.distance(to: world) < 0.5 / max(viewModel.camera.zoom, 0.0001)
                {
                    continue
                }
                viewModel.appendLaserSample(world, timestamp: CACurrentMediaTime())
            }
        case .lasso:
            let world = worldPoint(from: screen)
            let minDistance = 2.0 / max(viewModel.camera.zoom, 0.0001)
            if let last = lassoPoints.last, last.distance(to: world) < minDistance { return }
            lassoPoints.append(world)
            viewModel.setLassoPath(lassoPoints)
        case .selectPressed(let start, let startScreen):
            if viewModel.selectedElementsLocked { return }
            let distance = hypot(screen.x - startScreen.x, screen.y - startScreen.y)
            if distance > 3 {
                viewModel.beginTransform(name: "Move")
                interaction = .selectMoving(startWorld: start)
                let world = worldPoint(from: screen)
                viewModel.applyLiveTranslate(by: world - start)
            }
        case .selectMoving(let start):
            let world = worldPoint(from: screen)
            viewModel.applyLiveTranslate(by: world - start)
        case .pdfTextSelect(let start):
            let world = worldPoint(from: screen)
            viewModel.updatePDFTextSelection(from: start, to: world)
        case .selectMarquee(let start, let started):
            let world = worldPoint(from: screen)
            let distance = start.distance(to: world) * max(viewModel.camera.zoom, 0.0001)
            if !started && distance > 3 {
                interaction = .selectMarquee(startWorld: start, started: true)
            }
            if started || distance > 3 {
                let rect = normalizedRect(from: start, to: world)
                viewModel.setMarqueeRect(rect)
            }
        case .transformResize(let handle):
            let world = worldPoint(from: screen)
            viewModel.applyLiveResize(handle: handle, to: world, keepAspect: false)
        case .transformRotate(let pivot, let startAngle):
            let world = worldPoint(from: screen)
            let current = atan2(world.y - pivot.y, world.x - pivot.x)
            var delta = current - startAngle
            while delta > .pi { delta -= .pi * 2 }
            while delta < -.pi { delta += .pi * 2 }
            viewModel.applyLiveRotate(angleDelta: delta, around: pivot)
        case .textTap(let startScreen, let moved):
            let distance = hypot(screen.x - startScreen.x, screen.y - startScreen.y)
            if !moved && distance > 5 {
                interaction = .textTap(startScreen: startScreen, moved: true)
            }
        }
        viewModelDidChange()
    }

    private func handlePrimaryEnded(_ touch: UITouch, event: UIEvent?, cancelled: Bool) {
        guard let viewModel else {
            resetPrimaryInteraction()
            return
        }
        let screen = touch.location(in: self)
        let world = worldPoint(from: screen)

        switch interaction {
        case .pen(let preset):
            if cancelled {
                break
            }
            if let preview = viewModel.shapePreview {
                viewModel.setShapePreview(nil)
                renderer?.liveStroke = nil
                if case .arrow(let snappedArrow) = preview {
                    viewModel.commitArrow(snappedArrow, selectAfter: true)
                } else {
                    viewModel.commitElement(preview, name: "Snap Shape", selectAfter: true)
                }
            } else {
                processPenTouch(touch, event: event, isEnding: true)
                if !realStrokePoints.isEmpty {
                    let stroke = StrokeElement(
                        points: realStrokePoints,
                        penStyle: preset.style,
                        strokeColor: preset.colorHex,
                        strokeWidth: preset.width,
                        opacity: preset.opacity
                    )
                    if preset.style == .highlighter {
                        viewModel.commitHighlighterStroke(stroke)
                    } else {
                        viewModel.commitStroke(stroke)
                    }
                }
            }

        case .eraser(let mode):
            if !cancelled {
                processEraserTouch(touch, event: event, mode: mode, isEnding: true)
            }
            viewModel.endInteractiveErase()

        case .shape(let kind, let start):
            viewModel.setShapePreview(nil)
            if !cancelled, let shape = makeShapePreview(kind: kind, start: start, end: world) {
                viewModel.commitShape(shape, selectAfter: true)
            }

        case .arrow:
            if let preview = viewModel.shapePreview {
                viewModel.setShapePreview(nil)
                if !cancelled, case .arrow(let arrow) = preview {
                    viewModel.commitArrow(arrow, selectAfter: true)
                }
            }
            viewModel.setSnapTargets([])

        case .laser:
            break

        case .textTap(let startScreen, let moved):
            let distance = hypot(screen.x - startScreen.x, screen.y - startScreen.y)
            if !cancelled, !moved, distance <= 5 {
                viewModel.beginFreeText(at: world)
            }

        case .lasso:
            viewModel.setLassoPath([])
            if !cancelled, lassoPoints.count >= 3 {
                let ids = SelectionEngine.lassoSelect(polygon: lassoPoints, elements: viewModel.elements)
                viewModel.setSelection(ids, expandGroups: false)
            }
            lassoPoints.removeAll(keepingCapacity: true)

        case .selectPressed:
            if !cancelled, !primaryHasMoved, !viewModel.hasSelection {
                _ = viewModel.handleCanvasTap(at: world)
            }

        case .selectMoving:
            viewModel.endTransform()

        case .pdfTextSelect:
            if cancelled {
                viewModel.clearPDFTextSelection()
            } else {
                if !primaryHasMoved {
                    _ = viewModel.activatePDFLink(at: world)
                }
                viewModel.endPDFTextSelection()
            }

        case .selectMarquee(let start, let started):
            if cancelled {
                viewModel.setMarqueeRect(nil)
                break
            }
            let distance = start.distance(to: world) * max(viewModel.camera.zoom, 0.0001)
            if started || distance > 3 {
                let rect = normalizedRect(from: start, to: world)
                viewModel.setMarqueeRect(nil)
                let ids = SelectionEngine.boxSelect(rect: rect, elements: viewModel.elements)
                viewModel.setSelection(ids, expandGroups: false)
            } else {
                viewModel.setMarqueeRect(nil)
                _ = viewModel.handleCanvasTap(at: world)
            }

        case .transformResize, .transformRotate:
            if cancelled {
                viewModel.cancelTransform()
            } else {
                viewModel.endTransform()
            }

        case nil:
            break
        }

        resetPrimaryInteraction()
        viewModelDidChange()
    }

    private func cancelPrimaryInteraction() {
        guard let viewModel else {
            resetPrimaryInteraction()
            return
        }
        switch interaction {
        case .eraser:
            viewModel.endInteractiveErase()
        case .selectMoving, .transformResize, .transformRotate:
            viewModel.cancelTransform()
        case .selectMarquee:
            viewModel.setMarqueeRect(nil)
        case .pdfTextSelect:
            viewModel.clearPDFTextSelection()
        case .lasso:
            viewModel.setLassoPath([])
            lassoPoints.removeAll()
        case .arrow:
            viewModel.setSnapTargets([])
        default:
            break
        }
        resetPrimaryInteraction()
    }

    private func resetPrimaryInteraction() {
        activePrimaryTouch = nil
        interaction = nil
        realStrokePoints.removeAll(keepingCapacity: true)
        predictedStrokePoints.removeAll(keepingCapacity: true)
        estimationIndexToPointIndex.removeAll(keepingCapacity: true)
        eraserLastWorldPoint = nil
        lastRealTimestamp = 0
        lastRealLocation = .zero
        lastPenMoveTimestamp = 0
        lastPenScreenLocation = .zero
        lassoPoints.removeAll(keepingCapacity: true)
        renderer?.liveStroke = nil
        viewModel?.setShapePreview(nil)
        viewModel?.setMarqueeRect(nil)
        viewModel?.setLassoPath([])
    }

    private func viewModelDidChange() {
        pendingRedraw = true
    }

    // MARK: - Select & lasso interactions

    private func selectionHandleHit(at screen: CGPoint, bounds: Rect2D) -> SelectionHandleHit? {
        guard let viewModel, !viewModel.selectedElementsLocked else { return nil }
        let camera = viewModel.camera
        let zoom = max(camera.zoom, 0.0001)

        let rotationWorld = SelectionEngine.rotationHandlePosition(for: bounds, offset: 30.0 / zoom)
        let rotationScreen = camera.worldToScreen(rotationWorld)
        if hypot(rotationScreen.x - Double(screen.x), rotationScreen.y - Double(screen.y)) <= 16 {
            let center = bounds.center
            let world = worldPoint(from: screen)
            let startAngle = atan2(world.y - center.y, world.x - center.x)
            return .rotate(pivot: center, startAngle: startAngle)
        }

        for (handle, worldPosition) in SelectionEngine.handlePositions(for: bounds) {
            let screenPosition = camera.worldToScreen(worldPosition)
            if hypot(screenPosition.x - Double(screen.x), screenPosition.y - Double(screen.y)) <= 14 {
                return .resize(handle)
            }
        }
        return nil
    }

    private func beginSelectInteraction(touch: UITouch) {
        guard let viewModel else { return }
        let screen = touch.location(in: self)
        let world = worldPoint(from: screen)
        let zoom = max(viewModel.camera.zoom, 0.0001)

        if viewModel.textEditing == nil,
           let bounds = viewModel.selectionBounds,
           let hit = selectionHandleHit(at: screen, bounds: bounds)
        {
            switch hit {
            case .resize(let handle):
                viewModel.beginTransform(name: "Resize")
                interaction = .transformResize(handle: handle)
            case .rotate(let pivot, let startAngle):
                viewModel.beginTransform(name: "Rotate")
                interaction = .transformRotate(pivot: pivot, startAngle: startAngle)
            }
            return
        }

        if let hitID = viewModel.hitTestElement(at: world, tolerance: 10 / zoom) {
            viewModel.selectElement(hitID)
            interaction = .selectPressed(startWorld: world, startScreen: screen)
        } else {
            viewModel.clearSelection()
            if viewModel.documentKind == .notebook, viewModel.beginPDFTextSelection(at: world) {
                interaction = .pdfTextSelect(startWorld: world)
            } else {
                interaction = .selectMarquee(startWorld: world, started: false)
            }
        }
        pendingRedraw = true
    }

    private func normalizedRect(from start: Point2D, to end: Point2D) -> Rect2D {
        let minX = min(start.x, end.x)
        let maxX = max(start.x, end.x)
        let minY = min(start.y, end.y)
        let maxY = max(start.y, end.y)
        return Rect2D(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    // MARK: - Shape & arrow previews

    private func makeShapePreview(kind: ShapeKind, start: Point2D, end: Point2D) -> ShapeElement? {
        guard let viewModel else { return nil }
        let minX = min(start.x, end.x)
        let maxX = max(start.x, end.x)
        let minY = min(start.y, end.y)
        let maxY = max(start.y, end.y)
        let width = maxX - minX
        let height = maxY - minY
        guard width >= 1 || height >= 1 else { return nil }
        let localStart = Point2D(x: start.x - minX, y: start.y - minY)
        let localEnd = Point2D(x: end.x - minX, y: end.y - minY)
        return ShapeElement(
            x: minX,
            y: minY,
            width: width,
            height: height,
            strokeColor: viewModel.selectedColorHex,
            backgroundColor: viewModel.defaultFillColor,
            opacity: 1,
            strokeWidth: viewModel.currentWidth,
            roughness: viewModel.effectiveRoughness,
            seed: previewSeed,
            shapeKind: kind,
            fillStyle: viewModel.defaultFillStyle,
            strokeStyle: viewModel.defaultStrokeStyle,
            cornerRadius: 0,
            points: kind == .line ? [localStart, localEnd] : [],
            roundness: (kind == .rectangle && viewModel.cornerRounded) ? .adaptive : nil
        )
    }

    private func makeArrowPreview(start: Point2D, end: Point2D) -> ArrowElement? {
        guard let viewModel else { return nil }
        guard start.distance(to: end) >= 2 else { return nil }
        let bounds = Rect2D.bounding([start, end])
        var arrow = ArrowElement(
            x: bounds.minX,
            y: bounds.minY,
            width: bounds.width,
            height: bounds.height,
            strokeColor: viewModel.selectedColorHex,
            backgroundColor: "transparent",
            opacity: 1,
            strokeWidth: viewModel.currentWidth,
            roughness: viewModel.effectiveRoughness,
            seed: previewSeed,
            points: [
                Point2D(x: start.x - bounds.minX, y: start.y - bounds.minY),
                Point2D(x: end.x - bounds.minX, y: end.y - bounds.minY),
            ],
            strokeStyle: viewModel.defaultStrokeStyle,
            elbowed: viewModel.arrowRoutingStyle == .elbowed,
            arrowheadStartStyle: viewModel.arrowStartStyle,
            arrowheadEndStyle: viewModel.arrowEndStyle,
            roundness: viewModel.arrowRoutingStyle == .curved ? Roundness(type: 2, value: nil) : nil
        )
        arrow.routingStyle = viewModel.arrowRoutingStyle

        let snapRadius = viewModel.snapRadiusWorld
        let startAnchor = ShapeSnapper.nearestAnchor(
            to: start,
            among: viewModel.elements,
            snapRadius: snapRadius
        )
        let endAnchor = ShapeSnapper.nearestAnchor(
            to: end,
            among: viewModel.elements,
            snapRadius: snapRadius
        )
        arrow.startBinding = startAnchor.map {
            ArrowBinding(elementId: $0.elementId, focus: $0.focus, gap: $0.gap, fixedPoint: $0.fixedPoint)
        }
        arrow.endBinding = endAnchor.map {
            ArrowBinding(elementId: $0.elementId, focus: $0.focus, gap: $0.gap, fixedPoint: $0.fixedPoint)
        }
        let routed = ShapeSnapper.routeArrow(arrow, among: viewModel.elements)

        var targets: [Point2D] = []
        for anchor in [startAnchor, endAnchor].compactMap({ $0 }) {
            if let element = viewModel.elements.first(where: { $0.id == anchor.elementId }) {
                targets.append(contentsOf: ElementGeometry.snapAnchorPoints(for: element))
            }
        }
        if targets.isEmpty {
            targets = ShapeSnapper.snapTargets(
                near: end,
                among: viewModel.elements,
                snapRadius: snapRadius * 1.5
            )
        }
        var unique: [Point2D] = []
        for target in targets where !unique.contains(where: { $0.distance(to: target) < 1.5 }) {
            unique.append(target)
        }
        viewModel.setSnapTargets(unique)
        return routed
    }

    // MARK: - Drawing / erasing

    private func currentSnapConfiguration(preferArrow: Bool) -> ShapeSnapConfiguration {
        guard let viewModel else { return ShapeSnapConfiguration() }
        return ShapeSnapConfiguration(
            documentKind: viewModel.documentKind,
            strokeColor: viewModel.selectedColorHex,
            backgroundColor: viewModel.defaultFillColor,
            strokeWidth: viewModel.currentWidth,
            fillStyle: viewModel.defaultFillStyle,
            strokeStyle: viewModel.defaultStrokeStyle,
            seed: previewSeed,
            arrowheadEndStyle: viewModel.arrowEndStyle,
            arrowRoutingStyle: viewModel.arrowRoutingStyle,
            preferArrow: preferArrow,
            roughnessOverride: viewModel.autoRoughness ? nil : viewModel.roughnessOverride
        )
    }

    private func checkHoldSnap(now: TimeInterval) {
        guard let viewModel else { return }
        guard case .pen? = interaction, activePrimaryTouch != nil else { return }
        guard viewModel.shapePreview == nil else { return }
        guard realStrokePoints.count >= 6 else { return }
        guard now - lastPenMoveTimestamp >= ShapeSnapper.holdDuration else { return }
        let config = currentSnapConfiguration(preferArrow: false)
        guard let snapped = ShapeSnapper.snap(points: realStrokePoints, configuration: config) else {
            return
        }
        predictedStrokePoints.removeAll(keepingCapacity: true)
        viewModel.setShapePreview(snapped)
        renderer?.liveStroke = nil
        pendingRedraw = true
    }

    private func eraserRadiusWorld(for mode: EraserMode) -> Double {
        let screenRadius: Double = mode.kind == .stroke ? 14 : 9
        let zoom = max(viewModel?.camera.zoom ?? 1, 0.0001)
        return screenRadius / zoom
    }

    private func processPenTouch(_ touch: UITouch, event: UIEvent?, isEnding: Bool) {
        let coalesced = event?.coalescedTouches(for: touch) ?? [touch]
        var lastFallback = realStrokePoints.last?.pressure ?? 0.5

        for sample in coalesced {
            let sampleTimestamp = Double(sample.timestamp)
            guard sampleTimestamp > lastRealTimestamp + 1e-9 else { continue }
            let point = makeStrokePoint(touch: sample, fallbackPressure: lastFallback)
            if let updateIndex = sample.estimationUpdateIndex?.intValue {
                estimationIndexToPointIndex[updateIndex] = realStrokePoints.count
            }
            realStrokePoints.append(point)
            lastFallback = point.pressure
            lastRealTimestamp = sampleTimestamp
            lastRealLocation = sample.location(in: self)

            let screenDistance = hypot(
                lastRealLocation.x - lastPenScreenLocation.x,
                lastRealLocation.y - lastPenScreenLocation.y
            )
            if screenDistance > 2.5 {
                lastPenMoveTimestamp = CACurrentMediaTime()
                lastPenScreenLocation = lastRealLocation
                if viewModel?.shapePreview != nil, screenDistance > 6 {
                    viewModel?.setShapePreview(nil)
                }
            }
        }

        if isEnding {
            let endingLocation = touch.location(in: self)
            let endingTimestamp = Double(touch.timestamp)
            let moved = hypot(
                endingLocation.x - lastRealLocation.x,
                endingLocation.y - lastRealLocation.y
            ) > 0.05
            if endingTimestamp > lastRealTimestamp + 1e-9
                || (moved && endingTimestamp >= lastRealTimestamp - 1e-9)
            {
                let point = makeStrokePoint(
                    touch: touch,
                    fallbackPressure: lastFallback,
                    locationOverride: endingLocation
                )
                if let updateIndex = touch.estimationUpdateIndex?.intValue {
                    estimationIndexToPointIndex[updateIndex] = realStrokePoints.count
                }
                realStrokePoints.append(point)
                lastFallback = point.pressure
                lastRealTimestamp = max(lastRealTimestamp, endingTimestamp)
                lastRealLocation = endingLocation
            }
            predictedStrokePoints.removeAll(keepingCapacity: true)
        } else {
            updatePredictedTail(for: touch, event: event)
        }

        updateLiveStrokeRendering()
    }

    private func processEraserTouch(
        _ touch: UITouch,
        event: UIEvent?,
        mode: EraserMode,
        isEnding: Bool
    ) {
        guard let viewModel else { return }
        let coalesced = event?.coalescedTouches(for: touch) ?? [touch]
        let radius = eraserRadiusWorld(for: mode)

        for sample in coalesced {
            let sampleTimestamp = Double(sample.timestamp)
            guard sampleTimestamp > lastRealTimestamp + 1e-9 else { continue }
            let sampleLocation = sample.location(in: self)
            let world = worldPoint(from: sampleLocation)
            if let last = eraserLastWorldPoint {
                if last.distanceSquared(to: world) > 1e-12 {
                    viewModel.erase(from: last, to: world, radius: radius, mode: mode)
                }
            } else {
                viewModel.erase(at: world, radius: radius, mode: mode)
            }
            eraserLastWorldPoint = world
            lastRealTimestamp = sampleTimestamp
            lastRealLocation = sampleLocation
        }

        if isEnding, let last = eraserLastWorldPoint {
            let endingLocation = touch.location(in: self)
            let world = worldPoint(from: endingLocation)
            if last.distanceSquared(to: world) > 1e-12 {
                viewModel.erase(from: last, to: world, radius: radius, mode: mode)
                eraserLastWorldPoint = world
            }
            lastRealLocation = endingLocation
        }
    }

    private func updatePredictedTail(for touch: UITouch, event: UIEvent?) {
        let predicted = event?.predictedTouches(for: touch) ?? []
        guard !predicted.isEmpty else {
            predictedStrokePoints.removeAll(keepingCapacity: true)
            return
        }
        let fallback = realStrokePoints.last?.pressure ?? 0.5
        var points: [StrokePoint] = []
        points.reserveCapacity(predicted.count)
        for sample in predicted {
            let point = makeStrokePoint(touch: sample, fallbackPressure: fallback)
            if point.timestamp > lastRealTimestamp {
                points.append(point)
            }
        }
        predictedStrokePoints = points
    }

    private func updateLiveStrokeRendering() {
        guard let interaction else {
            renderer?.liveStroke = nil
            return
        }
        switch interaction {
        case .pen(let preset):
            if viewModel?.shapePreview != nil {
                renderer?.liveStroke = nil
                return
            }
            var points = realStrokePoints
            if !predictedStrokePoints.isEmpty {
                points.append(contentsOf: predictedStrokePoints)
            }
            renderer?.liveStroke = LiveStrokeState(
                points: points,
                style: preset.style,
                colorHex: preset.colorHex,
                width: preset.width,
                opacity: preset.opacity,
                isComplete: false
            )
        default:
            renderer?.liveStroke = nil
        }
    }
}

// MARK: - SwiftUI bridge

struct InkCanvasRepresentable: UIViewRepresentable {
    let viewModel: CanvasViewModel
    var isActiveTab: Bool = true

    func makeUIView(context: Context) -> InkCanvasView {
        let view = InkCanvasView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        view.setActiveTab(isActiveTab)
        view.attach(viewModel: viewModel)
        return view
    }

    func updateUIView(_ uiView: InkCanvasView, context: Context) {
        uiView.setActiveTab(isActiveTab)
        uiView.attach(viewModel: viewModel)
    }
}
