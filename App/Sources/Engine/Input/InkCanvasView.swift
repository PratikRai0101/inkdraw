import UIKit
import MetalKit
import SwiftUI
import InkCore

/// Edge-to-edge 120Hz canvas view with 240Hz coalesced Apple Pencil input,
/// predicted-touch tails, estimated-property refinement, Smart Pencil-First
/// routing, finger pan/pinch gestures, two/three-finger tap undo/redo, and
/// Pencil 2 double-tap tool switching.
final class InkCanvasView: MTKView, UIPencilInteractionDelegate {

    private enum DrawingOperation {
        case pen(PenPreset)
        case eraser(EraserMode)
    }

    private(set) var renderer: MetalCanvasRenderer?
    private weak var viewModel: CanvasViewModel?
    private var displayLink: CADisplayLink?
    private var pencilInteraction: UIPencilInteraction?

    // MARK: Active drawing state (Pencil, or finger when finger drawing is on)

    private var activeDrawingTouch: UITouch?
    private var drawingOperation: DrawingOperation?
    private var realStrokePoints: [StrokePoint] = []
    private var predictedStrokePoints: [StrokePoint] = []
    private var estimationIndexToPointIndex: [Int: Int] = [:]
    private var lastRealTimestamp: TimeInterval = 0
    private var lastRealLocation: CGPoint = .zero
    private var eraserLastWorldPoint: Point2D?
    private var activeTouchStartTimestamp: TimeInterval = 0
    private var activeTouchAccumulatedDistance: CGFloat = 0
    private var activeTouchLastLocation: CGPoint = .zero

    // MARK: Pencil / direct touch tracking

    private var pencilTouch: UITouch?

    // MARK: Direct finger gestures

    private var directTouches: [ObjectIdentifier: UITouch] = [:]
    private var gestureActive = false
    private var gestureStartedAt: TimeInterval = 0
    private var gestureMaxTouchCount = 0
    private var gestureHasMoved = false
    private var gestureLastCentroid: CGPoint = .zero
    private var gestureLastDistance: CGFloat?
    private var gestureAccumulatedMovement: CGFloat = 0
    private var gestureAccumulatedScaleDelta: CGFloat = 0
    private var cameraGestureActive = false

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
        startDisplayLinkIfNeeded()
        setNeedsLayout()
    }

    // MARK: - Display link & layout

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            startDisplayLinkIfNeeded()
            setNeedsLayout()
        } else {
            stopDisplayLink()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let viewModel else { return }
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
        guard window != nil, renderer != nil else { return }
        draw()
    }

    // MARK: - Pencil interaction

    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
        guard activeDrawingTouch == nil else { return }
        viewModel?.togglePencilDoubleTap()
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
            if activeDrawingTouch === touch {
                processActiveTouch(touch, event: event, isEnding: false)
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
        guard let operation = drawingOperation else { return }
        guard case .pen = operation else { return }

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

    // MARK: - Pencil began / direct began

    private func handlePencilBegan(_ touch: UITouch, event: UIEvent?) {
        guard let viewModel else { return }
        if pencilTouch == nil {
            pencilTouch = touch
        }
        // Pencil preempts finger drawing or finger gestures.
        if !directTouches.isEmpty || (activeDrawingTouch != nil && activeDrawingTouch?.type != .pencil) {
            abandonDirectInteraction()
        }
        guard activeDrawingTouch == nil else { return }
        _ = viewModel
        beginDrawing(with: touch, event: event)
    }

    private func handleDirectTouchBegan(_ touch: UITouch, event: UIEvent?) {
        guard let viewModel else { return }
        // Hardware palm rejection: direct touches never draw or pan while Pencil is active.
        if pencilTouch != nil || activeDrawingTouch?.type == .pencil {
            return
        }

        let id = ObjectIdentifier(touch)
        directTouches[id] = touch

        // Finger drawing on simulator / no-pencil testing.
        if viewModel.allowsFingerDrawing, directTouches.count == 1, activeDrawingTouch == nil {
            beginDrawing(with: touch, event: event)
            return
        }

        // A second finger arrived while a finger stroke/erase was in progress:
        // discard the live finger stroke and transition to a two-finger gesture.
        // If the first finger barely moved, allow a quick two-finger tap to undo.
        if activeDrawingTouch != nil, activeDrawingTouch?.type != .pencil {
            let alreadyMoved = activeTouchAccumulatedDistance > 8
            let startedAt = activeTouchStartTimestamp
            cancelActiveDrawing()
            beginFingerGestureTracking(
                with: touch,
                maxTouchCount: max(2, directTouches.count),
                alreadyMoved: alreadyMoved,
                startedAt: startedAt
            )
            return
        }

        if directTouches.count == 1 {
            beginFingerGestureTracking(with: touch, maxTouchCount: 1, alreadyMoved: false)
        } else if gestureActive {
            gestureMaxTouchCount = max(gestureMaxTouchCount, directTouches.count)
            refreshGestureBaselines()
        } else {
            beginFingerGestureTracking(with: touch, maxTouchCount: directTouches.count, alreadyMoved: false)
        }
    }

    private func handleDirectTouchMoved(_ touch: UITouch, event: UIEvent?) {
        guard let viewModel else { return }
        if activeDrawingTouch === touch {
            let location = touch.location(in: self)
            let step = hypot(
                location.x - activeTouchLastLocation.x,
                location.y - activeTouchLastLocation.y
            )
            if step < 1000 {
                activeTouchAccumulatedDistance += step
            }
            activeTouchLastLocation = location
            processActiveTouch(touch, event: event, isEnding: false)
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
            if activeDrawingTouch === touch {
                finishActiveDrawing(touch, event: event, cancelled: cancelled)
            }
            if pencilTouch === touch {
                pencilTouch = nil
            }
        }

        for touch in touches where touch.type != .pencil {
            let id = ObjectIdentifier(touch)
            guard directTouches.removeValue(forKey: id) != nil else { continue }

            if activeDrawingTouch === touch {
                finishActiveDrawing(touch, event: event, cancelled: cancelled)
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
    }

    private func abandonDirectInteraction() {
        if activeDrawingTouch != nil, activeDrawingTouch?.type != .pencil {
            cancelActiveDrawing()
        }
        directTouches.removeAll()
        endCameraGestureIfNeeded()
        resetGestureState()
    }

    // MARK: - Drawing / erasing

    private func beginDrawing(with touch: UITouch, event: UIEvent?) {
        guard let viewModel, activeDrawingTouch == nil else { return }

        activeDrawingTouch = touch
        realStrokePoints.removeAll(keepingCapacity: true)
        predictedStrokePoints.removeAll(keepingCapacity: true)
        estimationIndexToPointIndex.removeAll(keepingCapacity: true)
        eraserLastWorldPoint = nil
        lastRealTimestamp = Double(touch.timestamp)
        lastRealLocation = touch.location(in: self)
        activeTouchStartTimestamp = touch.timestamp
        activeTouchAccumulatedDistance = 0
        activeTouchLastLocation = lastRealLocation

        switch viewModel.activeTool {
        case .pen, .highlighter:
            let preset = viewModel.currentPenPreset
            drawingOperation = .pen(preset)
            let initial = makeStrokePoint(touch: touch, fallbackPressure: 0.5)
            realStrokePoints = [initial]
            if let updateIndex = touch.estimationUpdateIndex?.intValue {
                estimationIndexToPointIndex[updateIndex] = 0
            }
            updatePredictedTail(for: touch, event: event)
            updateLiveStrokeRendering()

        case .eraser:
            let mode = viewModel.eraserMode
            drawingOperation = .eraser(mode)
            viewModel.beginInteractiveErase(mode: mode)
            let world = worldPoint(from: lastRealLocation)
            let radius = eraserRadiusWorld(for: mode)
            viewModel.erase(at: world, radius: radius, mode: mode)
            eraserLastWorldPoint = world
            renderer?.liveStroke = nil
        }
    }

    private func eraserRadiusWorld(for mode: EraserMode) -> Double {
        let screenRadius: Double = mode.kind == .stroke ? 14 : 9
        let zoom = max(viewModel?.camera.zoom ?? 1, 0.0001)
        return screenRadius / zoom
    }

    private func processActiveTouch(_ touch: UITouch, event: UIEvent?, isEnding: Bool) {
        guard let operation = drawingOperation else { return }
        switch operation {
        case .pen:
            processPenTouch(touch, event: event, isEnding: isEnding)
        case .eraser(let mode):
            processEraserTouch(touch, event: event, mode: mode, isEnding: isEnding)
        }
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
        guard let operation = drawingOperation else {
            renderer?.liveStroke = nil
            return
        }
        switch operation {
        case .pen(let preset):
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
        case .eraser:
            renderer?.liveStroke = nil
        }
    }

    private func finishActiveDrawing(_ touch: UITouch, event: UIEvent?, cancelled: Bool) {
        guard activeDrawingTouch === touch, let operation = drawingOperation else {
            resetActiveTouchState()
            return
        }
        guard let viewModel else {
            resetActiveTouchState()
            return
        }

        switch operation {
        case .pen(let preset):
            if !cancelled {
                processPenTouch(touch, event: event, isEnding: true)
                if !realStrokePoints.isEmpty {
                    let stroke = StrokeElement(
                        points: realStrokePoints,
                        penStyle: preset.style,
                        strokeColor: preset.colorHex,
                        strokeWidth: preset.width,
                        opacity: preset.opacity
                    )
                    viewModel.commitStroke(stroke)
                }
            }
        case .eraser(let mode):
            if !cancelled {
                processEraserTouch(touch, event: event, mode: mode, isEnding: true)
            }
            viewModel.endInteractiveErase()
        }

        resetActiveTouchState()
    }

    private func cancelActiveDrawing() {
        guard let operation = drawingOperation else {
            resetActiveTouchState()
            return
        }
        if case .eraser = operation {
            viewModel?.endInteractiveErase()
        }
        resetActiveTouchState()
    }

    private func resetActiveTouchState() {
        activeDrawingTouch = nil
        drawingOperation = nil
        realStrokePoints.removeAll(keepingCapacity: true)
        predictedStrokePoints.removeAll(keepingCapacity: true)
        estimationIndexToPointIndex.removeAll(keepingCapacity: true)
        eraserLastWorldPoint = nil
        lastRealTimestamp = 0
        lastRealLocation = .zero
        activeTouchStartTimestamp = 0
        activeTouchAccumulatedDistance = 0
        activeTouchLastLocation = .zero
        renderer?.liveStroke = nil
    }
}

// MARK: - SwiftUI bridge

struct InkCanvasRepresentable: UIViewRepresentable {
    let viewModel: CanvasViewModel

    func makeUIView(context: Context) -> InkCanvasView {
        let view = InkCanvasView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        view.attach(viewModel: viewModel)
        return view
    }

    func updateUIView(_ uiView: InkCanvasView, context: Context) {
        uiView.attach(viewModel: viewModel)
    }
}
