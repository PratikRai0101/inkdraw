import Foundation
import Metal
import MetalKit
import simd
import InkCore

struct BackgroundUniforms {
    var offset: SIMD2<Float>
    var viewport: SIMD2<Float>
    var surfaceColor: SIMD4<Float>
    var lineColor: SIMD4<Float>
    var deskColor: SIMD4<Float>
    var pageRect: SIMD4<Float>
    var params0: SIMD4<Float>
    var params1: SIMD4<Float>
}

/// Live in-progress stroke passed from the input layer to the renderer each frame.
struct LiveStrokeState {
    var points: [StrokePoint]
    var style: PenStyle
    var colorHex: String
    var width: Double
    var opacity: Double
    var isComplete: Bool = false
}

/// 120Hz hybrid Metal renderer. Runs dual-layer compositing:
/// background shader -> cached under-ink highlighter layer -> live highlighter
/// -> cached ink layer -> live active stroke. During active pan/zoom the cached
/// committed textures are immediately re-projected by the current camera, then
/// re-rendered crisply at the settled camera.
@MainActor
final class MetalCanvasRenderer: NSObject, MTKViewDelegate {

    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let inkPipelineRGBA: MTLRenderPipelineState
    private let inkPipelineBGRA: MTLRenderPipelineState
    private let compositePipeline: MTLRenderPipelineState
    private let backgroundPipeline: MTLRenderPipelineState
    private let cache: CommittedLayerCache

    weak var viewModel: CanvasViewModel?
    var liveStroke: LiveStrokeState?

    private var lastSceneRevision: Int = -1
    private var isCameraInteracting = false
    private var liveInkBuffer: MTLBuffer?
    private var liveInkCapacity = 0
    private var compositeBuffer: MTLBuffer?
    private var compositeCapacity = 0

    init?(device: MTLDevice, viewModel: CanvasViewModel?) {
        self.device = device
        self.viewModel = viewModel

        guard let queue = device.makeCommandQueue() else { return nil }
        self.commandQueue = queue
        self.cache = CommittedLayerCache(device: device)

        guard let library = device.makeDefaultLibrary() else { return nil }
        guard
            let inkVertex = library.makeFunction(name: "inkVertexShader"),
            let inkFragment = library.makeFunction(name: "inkFragmentShader"),
            let compositeVertex = library.makeFunction(name: "compositeVertexShader"),
            let compositeFragment = library.makeFunction(name: "compositeFragmentShader"),
            let backgroundVertex = library.makeFunction(name: "backgroundVertexShader"),
            let backgroundFragment = library.makeFunction(name: "backgroundFragmentShader")
        else {
            return nil
        }

        func makePipeline(
            vertex: MTLFunction,
            fragment: MTLFunction,
            pixelFormat: MTLPixelFormat,
            blending: Bool
        ) -> MTLRenderPipelineState? {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.label = "InkDraw.\(vertex.name)"
            descriptor.vertexFunction = vertex
            descriptor.fragmentFunction = fragment
            descriptor.rasterSampleCount = 1
            let attachment = descriptor.colorAttachments[0]
            attachment?.pixelFormat = pixelFormat
            if blending {
                attachment?.isBlendingEnabled = true
                attachment?.sourceRGBBlendFactor = .one
                attachment?.destinationRGBBlendFactor = .oneMinusSourceAlpha
                attachment?.sourceAlphaBlendFactor = .one
                attachment?.destinationAlphaBlendFactor = .oneMinusSourceAlpha
                attachment?.rgbBlendOperation = .add
                attachment?.alphaBlendOperation = .add
            }
            return try? device.makeRenderPipelineState(descriptor: descriptor)
        }

        guard
            let inkRGBA = makePipeline(
                vertex: inkVertex,
                fragment: inkFragment,
                pixelFormat: .rgba8Unorm,
                blending: true
            ),
            let inkBGRA = makePipeline(
                vertex: inkVertex,
                fragment: inkFragment,
                pixelFormat: .bgra8Unorm,
                blending: true
            ),
            let composite = makePipeline(
                vertex: compositeVertex,
                fragment: compositeFragment,
                pixelFormat: .bgra8Unorm,
                blending: true
            ),
            let background = makePipeline(
                vertex: backgroundVertex,
                fragment: backgroundFragment,
                pixelFormat: .bgra8Unorm,
                blending: false
            )
        else {
            return nil
        }

        self.inkPipelineRGBA = inkRGBA
        self.inkPipelineBGRA = inkBGRA
        self.compositePipeline = composite
        self.backgroundPipeline = background

        super.init()
    }

    // MARK: - Camera interaction

    /// Called when a pan/zoom gesture begins. Committed textures keep reprojecting
    /// immediately with the live camera until the gesture ends.
    func beginCameraInteraction() {
        isCameraInteracting = true
    }

    /// Called when a pan/zoom gesture settles: triggers a crisp re-render of the
    /// committed layers at the final camera.
    func endCameraInteraction() {
        guard isCameraInteracting else { return }
        isCameraInteracting = false
        cache.markNeedsRerender()
    }

    /// Forces the committed scene cache to re-render on the next frame.
    func invalidateCommittedCache() {
        cache.markNeedsRerender()
    }

    // MARK: - MTKViewDelegate

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        cache.markNeedsRerender()
    }

    func draw(in view: MTKView) {
        guard let viewModel else { return }
        let viewportPoints = view.bounds.size
        guard viewportPoints.width > 0, viewportPoints.height > 0 else { return }
        guard let drawable = view.currentDrawable, let passDescriptor = view.currentRenderPassDescriptor else {
            return
        }

        let drawableSize = view.drawableSize
        let pixelWidth = max(Int(drawableSize.width.rounded()), 1)
        let pixelHeight = max(Int(drawableSize.height.rounded()), 1)
        let pixelScale = Float(drawableSize.width / max(viewportPoints.width, 1))

        // Element commit / undo / redo marks the committed scene stale.
        let sceneRevision = viewModel.revision
        if sceneRevision != lastSceneRevision {
            lastSceneRevision = sceneRevision
            cache.markNeedsRerender()
        }

        let camera = viewModel.camera
        // Programmatic camera changes outside an active gesture re-render instead
        // of stretching the old cache.
        if !isCameraInteracting, cache.hasRenderableCache, let cachedCamera = cache.cachedCamera,
           cachedCamera != camera
        {
            cache.markNeedsRerender()
        }

        cache.ensureTextures(pixelWidth: pixelWidth, pixelHeight: pixelHeight)

        guard let commandBuffer = commandQueue.makeCommandBuffer() else { return }
        commandBuffer.label = "InkDraw.Frame"

        if cache.needsRerender || !cache.hasRenderableCache {
            renderCommittedScene(
                commandBuffer: commandBuffer,
                camera: camera,
                viewportPoints: viewportPoints
            )
        }

        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: passDescriptor) else {
            return
        }
        encoder.setViewport(
            MTLViewport(
                originX: 0,
                originY: 0,
                width: Double(pixelWidth),
                height: Double(pixelHeight),
                znear: 0,
                zfar: 1
            )
        )

        let backdrop = viewModel.backdrop
        encodeBackground(
            encoder: encoder,
            backdrop: backdrop,
            camera: camera,
            viewportPoints: viewportPoints,
            pixelScale: pixelScale
        )

        var filterUniforms = backdrop.appliesPerceptualDarkFilter
            ? FilterUniforms.darkMode
            : FilterUniforms.disabled
        var cameraUniforms = CameraUniforms(
            camera: camera,
            viewportPoints: viewportPoints,
            pixelScale: pixelScale
        )

        // Under-ink highlighter pass, then opaque ink pass. The live stroke slots
        // into the same layering so a live highlighter sits under committed ink.
        encodeComposite(
            encoder: encoder,
            texture: cache.highlighterTexture,
            camera: camera,
            cachedCamera: cache.cachedCamera,
            cachedViewportSize: cache.cachedViewportSize,
            viewportPoints: viewportPoints,
            filterUniforms: &filterUniforms
        )

        if let live = liveStroke, live.style == .highlighter, !live.points.isEmpty {
            encodeLiveStroke(
                live,
                encoder: encoder,
                cameraUniforms: &cameraUniforms,
                filterUniforms: &filterUniforms
            )
        }

        encodeComposite(
            encoder: encoder,
            texture: cache.inkTexture,
            camera: camera,
            cachedCamera: cache.cachedCamera,
            cachedViewportSize: cache.cachedViewportSize,
            viewportPoints: viewportPoints,
            filterUniforms: &filterUniforms
        )

        if let live = liveStroke, live.style != .highlighter, !live.points.isEmpty {
            encodeLiveStroke(
                live,
                encoder: encoder,
                cameraUniforms: &cameraUniforms,
                filterUniforms: &filterUniforms
            )
        }

        encoder.endEncoding()
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    // MARK: - Committed scene rendering

    private func renderCommittedScene(
        commandBuffer: MTLCommandBuffer,
        camera: Camera2D,
        viewportPoints: CGSize
    ) {
        let visibleRect = camera.visibleWorldRect(
            screenSize: Point2D(x: Double(viewportPoints.width), y: Double(viewportPoints.height))
        )
        let elements: [CanvasElement]
        if let viewModel {
            elements = viewModel.visibleElements(in: visibleRect)
        } else {
            elements = []
        }

        var highlighterVertices: [InkVertex] = []
        var inkVertices: [InkVertex] = []

        for element in elements {
            guard case .stroke(let stroke) = element else { continue }
            let vertices = StrokeTessellator.tessellate(stroke: stroke, isComplete: true)
            guard !vertices.isEmpty else { continue }
            if stroke.isHighlighter {
                highlighterVertices.append(contentsOf: vertices)
            } else {
                inkVertices.append(contentsOf: vertices)
            }
        }

        cache.render(
            commandBuffer: commandBuffer,
            highlighterVertices: highlighterVertices,
            inkVertices: inkVertices,
            camera: camera,
            viewportPoints: viewportPoints,
            inkPipeline: inkPipelineRGBA
        )
    }

    // MARK: - Background / paper template

    private func encodeBackground(
        encoder: MTLRenderCommandEncoder,
        backdrop: CanvasViewModel.RenderBackdrop,
        camera: Camera2D,
        viewportPoints: CGSize,
        pixelScale: Float
    ) {
        let palette: MonochromeTheme.BackdropPalette
        let mode: Float
        let spacing: Double
        var bounded: Float = 0
        var pageRect = SIMD4<Float>(0, 0, 0, 0)

        switch backdrop.kind {
        case .board:
            palette = MonochromeTheme.boardPalette(isDark: backdrop.isDarkBoard)
            mode = 0
            spacing = 32
        case .notebook:
            palette = MonochromeTheme.paperPalette(theme: backdrop.paperTheme)
            mode = Float(Self.paperMode(for: backdrop.template))
            spacing = MonochromeTheme.templateSpacing(for: backdrop.template)
            bounded = 1
            let width = Float(NotebookPage.defaultWidth)
            let height = Float(NotebookPage.defaultHeight)
            pageRect = SIMD4<Float>(-width * 0.5, -height * 0.5, width, height)
        }

        let lineHalfWidthWorld = Float(0.8) / Float(max(camera.zoom, 0.0001))
        var uniforms = BackgroundUniforms(
            offset: SIMD2<Float>(Float(camera.offset.x), Float(camera.offset.y)),
            viewport: SIMD2<Float>(Float(viewportPoints.width), Float(viewportPoints.height)),
            surfaceColor: palette.surface,
            lineColor: palette.line,
            deskColor: palette.desk,
            pageRect: pageRect,
            params0: SIMD4<Float>(Float(camera.zoom), pixelScale, mode, 0),
            params1: SIMD4<Float>(Float(spacing), lineHalfWidthWorld, bounded, 0)
        )

        encoder.setRenderPipelineState(backgroundPipeline)
        encoder.setFragmentBytes(
            &uniforms,
            length: MemoryLayout<BackgroundUniforms>.stride,
            index: 0
        )
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }

    private static func paperMode(for template: PaperTemplate) -> Int {
        switch template {
        case .blank: return 1
        case .ruled: return 2
        case .grid: return 3
        case .dotted: return 4
        case .cornell: return 5
        }
    }

    // MARK: - Cached layer compositing

    private func encodeComposite(
        encoder: MTLRenderCommandEncoder,
        texture: MTLTexture?,
        camera: Camera2D,
        cachedCamera: Camera2D?,
        cachedViewportSize: CGSize,
        viewportPoints: CGSize,
        filterUniforms: inout FilterUniforms
    ) {
        guard let texture,
              let cachedCamera,
              cachedViewportSize.width > 0,
              cachedViewportSize.height > 0
        else {
            return
        }

        // The cached texture covers the world rect visible at `cachedCamera`.
        // Projecting its corners through the live `camera` gives instant
        // reprojection during active pan/zoom.
        let worldRect = cachedCamera.visibleWorldRect(
            screenSize: Point2D(
                x: Double(cachedViewportSize.width),
                y: Double(cachedViewportSize.height)
            )
        )
        let topLeft = clipPoint(
            camera.worldToScreen(Point2D(x: worldRect.minX, y: worldRect.minY)),
            viewportPoints: viewportPoints
        )
        let topRight = clipPoint(
            camera.worldToScreen(Point2D(x: worldRect.maxX, y: worldRect.minY)),
            viewportPoints: viewportPoints
        )
        let bottomLeft = clipPoint(
            camera.worldToScreen(Point2D(x: worldRect.minX, y: worldRect.maxY)),
            viewportPoints: viewportPoints
        )
        let bottomRight = clipPoint(
            camera.worldToScreen(Point2D(x: worldRect.maxX, y: worldRect.maxY)),
            viewportPoints: viewportPoints
        )

        let vertices: [CompositeVertex] = [
            CompositeVertex(position: topLeft, uv: SIMD2<Float>(0, 0)),
            CompositeVertex(position: topRight, uv: SIMD2<Float>(1, 0)),
            CompositeVertex(position: bottomLeft, uv: SIMD2<Float>(0, 1)),
            CompositeVertex(position: topRight, uv: SIMD2<Float>(1, 0)),
            CompositeVertex(position: bottomRight, uv: SIMD2<Float>(1, 1)),
            CompositeVertex(position: bottomLeft, uv: SIMD2<Float>(0, 1)),
        ]

        guard let buffer = uploadComposite(vertices) else { return }
        encoder.setRenderPipelineState(compositePipeline)
        encoder.setVertexBuffer(buffer, offset: 0, index: 0)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.setFragmentBytes(
            &filterUniforms,
            length: MemoryLayout<FilterUniforms>.stride,
            index: 0
        )
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
    }

    private func clipPoint(_ screen: Point2D, viewportPoints: CGSize) -> SIMD4<Float> {
        let ndcX = Float(screen.x) / Float(max(viewportPoints.width, 1)) * 2.0 - 1.0
        let ndcY = 1.0 - Float(screen.y) / Float(max(viewportPoints.height, 1)) * 2.0
        return SIMD4<Float>(ndcX, ndcY, 0, 1)
    }

    // MARK: - Live stroke

    private func encodeLiveStroke(
        _ live: LiveStrokeState,
        encoder: MTLRenderCommandEncoder,
        cameraUniforms: inout CameraUniforms,
        filterUniforms: inout FilterUniforms
    ) {
        let color = StrokeTessellator.premultipliedColor(hex: live.colorHex, opacity: live.opacity)
        let vertices = StrokeTessellator.tessellate(
            points: live.points,
            penStyle: live.style,
            width: live.width,
            color: color,
            isComplete: live.isComplete
        )
        guard !vertices.isEmpty, let buffer = uploadLive(vertices) else { return }

        encoder.setRenderPipelineState(inkPipelineBGRA)
        encoder.setVertexBuffer(buffer, offset: 0, index: 0)
        encoder.setVertexBytes(
            &cameraUniforms,
            length: MemoryLayout<CameraUniforms>.stride,
            index: 1
        )
        encoder.setFragmentBytes(
            &filterUniforms,
            length: MemoryLayout<FilterUniforms>.stride,
            index: 0
        )
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertices.count)
    }

    // MARK: - Dynamic buffers

    private func uploadLive(_ vertices: [InkVertex]) -> MTLBuffer? {
        let byteCount = vertices.count * MemoryLayout<InkVertex>.stride
        if liveInkBuffer == nil || liveInkCapacity < byteCount {
            let newCapacity = max(byteCount, 8192)
            liveInkBuffer = device.makeBuffer(length: newCapacity, options: .storageModeShared)
            liveInkCapacity = newCapacity
        }
        guard let buffer = liveInkBuffer else { return nil }
        vertices.withUnsafeBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else { return }
            memcpy(buffer.contents(), baseAddress, byteCount)
        }
        return buffer
    }

    private func uploadComposite(_ vertices: [CompositeVertex]) -> MTLBuffer? {
        let byteCount = vertices.count * MemoryLayout<CompositeVertex>.stride
        if compositeBuffer == nil || compositeCapacity < byteCount {
            let newCapacity = max(byteCount, 1024)
            compositeBuffer = device.makeBuffer(length: newCapacity, options: .storageModeShared)
            compositeCapacity = newCapacity
        }
        guard let buffer = compositeBuffer else { return nil }
        vertices.withUnsafeBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else { return }
            memcpy(buffer.contents(), baseAddress, byteCount)
        }
        return buffer
    }
}
