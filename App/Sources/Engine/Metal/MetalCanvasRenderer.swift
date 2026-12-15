import Foundation
import Metal
import MetalKit
import simd
import InkCore
import RoughSwift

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

/// 120Hz hybrid Metal renderer. Runs multi-layer compositing:
/// background shader -> cached under-ink highlighter layer -> live highlighter
/// -> cached ink layer (vector + textured text/images in z-order) -> live
/// stroke -> live shape preview -> overlay pass (selection, handles, marquee,
/// lasso, snap targets, hover ring, laser trail).
@MainActor
final class MetalCanvasRenderer: NSObject, MTKViewDelegate {

    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let inkPipelineRGBA: MTLRenderPipelineState
    private let inkPipelineBGRA: MTLRenderPipelineState
    private let texturedPipelineRGBA: MTLRenderPipelineState
    private let compositePipeline: MTLRenderPipelineState
    private let backgroundPipeline: MTLRenderPipelineState
    private let cache: CommittedLayerCache
    private let textureCache: TextureCache

    weak var viewModel: CanvasViewModel?
    var liveStroke: LiveStrokeState?
    var onNeedsRedraw: (@MainActor () -> Void)?

    private var lastSceneRevision: Int = -1
    private var lastBackdrop: CanvasViewModel.RenderBackdrop?
    private var isCameraInteracting = false

    private var liveInkBuffer: MTLBuffer?
    private var liveInkCapacity = 0
    private var previewBuffer: MTLBuffer?
    private var previewCapacity = 0
    private var overlayBuffer: MTLBuffer?
    private var overlayCapacity = 0
    private var compositeBuffer: MTLBuffer?
    private var compositeCapacity = 0
    private var pdfTexturedBuffer: MTLBuffer?
    private var pdfTexturedCapacity = 0

    init?(device: MTLDevice, viewModel: CanvasViewModel?) {
        self.device = device
        self.viewModel = viewModel

        guard let queue = device.makeCommandQueue() else { return nil }
        self.commandQueue = queue
        self.cache = CommittedLayerCache(device: device)
        self.textureCache = TextureCache(device: device)

        guard let library = device.makeDefaultLibrary() else { return nil }
        guard
            let inkVertex = library.makeFunction(name: "inkVertexShader"),
            let inkFragment = library.makeFunction(name: "inkFragmentShader"),
            let texturedVertex = library.makeFunction(name: "texturedVertexShader"),
            let texturedFragment = library.makeFunction(name: "texturedFragmentShader"),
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
            let texturedRGBA = makePipeline(
                vertex: texturedVertex,
                fragment: texturedFragment,
                pixelFormat: .rgba8Unorm,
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
        self.texturedPipelineRGBA = texturedRGBA
        self.compositePipeline = composite
        self.backgroundPipeline = background

        super.init()

        textureCache.onTextureReady = { [weak self] in
            guard let self else { return }
            self.cache.markNeedsRerender()
            self.onNeedsRedraw?()
        }
    }

    // MARK: - Camera interaction

    func beginCameraInteraction() {
        isCameraInteracting = true
    }

    func endCameraInteraction() {
        guard isCameraInteracting else { return }
        isCameraInteracting = false
        cache.markNeedsRerender()
    }

    func invalidateCommittedCache() {
        cache.markNeedsRerender()
    }

    // MARK: - MTKViewDelegate

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        cache.markNeedsRerender()
        onNeedsRedraw?()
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

        let sceneRevision = viewModel.revision
        if sceneRevision != lastSceneRevision {
            lastSceneRevision = sceneRevision
            cache.markNeedsRerender()
        }

        let backdrop = viewModel.backdrop
        if backdrop != lastBackdrop {
            lastBackdrop = backdrop
            cache.markNeedsRerender()
        }

        let camera = viewModel.camera
        if !isCameraInteracting, cache.hasRenderableCache, let cachedCamera = cache.cachedCamera,
           cachedCamera != camera
        {
            cache.markNeedsRerender()
        }

        cache.ensureTextures(pixelWidth: pixelWidth, pixelHeight: pixelHeight)

        guard let commandBuffer = commandQueue.makeCommandBuffer() else { return }
        commandBuffer.label = "InkDraw.Frame"

        let darkFilter = backdrop.appliesPerceptualDarkFilter ? FilterUniforms.darkMode : FilterUniforms.disabled
        let appliesNightInvert = backdrop.kind == .notebook && viewModel.isNightReadingInvert
        let liveFilter = appliesNightInvert ? FilterUniforms.nightReadingInvert : darkFilter

        if cache.needsRerender || !cache.hasRenderableCache {
            renderCommittedScene(
                commandBuffer: commandBuffer,
                camera: camera,
                viewportPoints: viewportPoints,
                backdrop: backdrop,
                pixelScale: pixelScale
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

        encodeBackground(
            encoder: encoder,
            backdrop: backdrop,
            camera: camera,
            viewportPoints: viewportPoints,
            pixelScale: pixelScale
        )

        encodePDFBackground(
            encoder: encoder,
            camera: camera,
            viewportPoints: viewportPoints,
            pixelScale: pixelScale
        )

        var compositeFilter = appliesNightInvert
            ? FilterUniforms.nightReadingInvert
            : FilterUniforms.disabled
        var cameraUniforms = CameraUniforms(
            camera: camera,
            viewportPoints: viewportPoints,
            pixelScale: pixelScale
        )

        // Under-ink highlighter layer (filter baked during committed render).
        encodeComposite(
            encoder: encoder,
            texture: cache.highlighterTexture,
            camera: camera,
            cachedCamera: cache.cachedCamera,
            cachedViewportSize: cache.cachedViewportSize,
            viewportPoints: viewportPoints,
            filterUniforms: &compositeFilter
        )

        if let live = liveStroke, live.style == .highlighter, !live.points.isEmpty {
            var filter = liveFilter
            encodeLiveStroke(
                live,
                encoder: encoder,
                cameraUniforms: &cameraUniforms,
                filterUniforms: &filter
            )
        }

        encodeComposite(
            encoder: encoder,
            texture: cache.inkTexture,
            camera: camera,
            cachedCamera: cache.cachedCamera,
            cachedViewportSize: cache.cachedViewportSize,
            viewportPoints: viewportPoints,
            filterUniforms: &compositeFilter
        )

        if let live = liveStroke, live.style != .highlighter, !live.points.isEmpty {
            var filter = liveFilter
            encodeLiveStroke(
                live,
                encoder: encoder,
                cameraUniforms: &cameraUniforms,
                filterUniforms: &filter
            )
        }

        // Live draw-and-hold / shape-tool preview.
        if let preview = viewModel.shapePreview {
            let vertices = ElementTessellator.tessellateVector(preview)
            if !vertices.isEmpty {
                encodeOverlayVertices(
                    vertices,
                    pipeline: inkPipelineBGRA,
                    buffer: &previewBuffer,
                    capacity: &previewCapacity,
                    encoder: encoder,
                    cameraUniforms: &cameraUniforms,
                    filterUniforms: liveFilter
                )
            }
        }

        // Overlay pass: selection, handles, marquee, lasso, snap, hover, laser.
        let overlayVertices = OverlayTessellator.tessellate(
            viewModel: viewModel,
            zoom: camera.zoom,
            now: CACurrentMediaTime()
        )
        if !overlayVertices.isEmpty {
            encodeOverlayVertices(
                overlayVertices,
                pipeline: inkPipelineBGRA,
                buffer: &overlayBuffer,
                capacity: &overlayCapacity,
                encoder: encoder,
                cameraUniforms: &cameraUniforms,
                filterUniforms: .disabled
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
        viewportPoints: CGSize,
        backdrop: CanvasViewModel.RenderBackdrop,
        pixelScale: Float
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

        let darkFilter = backdrop.appliesPerceptualDarkFilter ? FilterUniforms.darkMode : FilterUniforms.disabled
        let textScale = Double(max(camera.zoom, 0.05) * Double(pixelScale))

        var highlighterVertices: [InkVertex] = []
        var inkVertices: [InkVertex] = []
        var texturedVertices: [TexturedVertex] = []
        var commands: [CommittedDrawCommand] = []

        func appendInkBatch(_ vertices: [InkVertex]) {
            guard !vertices.isEmpty else { return }
            let offset = inkVertices.count
            inkVertices.append(contentsOf: vertices)
            commands.append(.ink(offset: offset, count: vertices.count))
        }

        func appendTexturedBatch(
            texture: MTLTexture,
            element: CanvasElement,
            opacity: Double,
            filter: FilterUniforms
        ) {
            let quads = texturedQuadVertices(for: element, opacity: opacity)
            guard quads.count == 6 else { return }
            let offset = texturedVertices.count
            texturedVertices.append(contentsOf: quads)
            commands.append(.textured(offset: offset, count: 6, texture: texture, filter: filter))
        }

        for element in elements {
            switch element {
            case .stroke(let stroke):
                let vertices = StrokeTessellator.tessellate(stroke: stroke, isComplete: true)
                guard !vertices.isEmpty else { continue }
                if stroke.isHighlighter {
                    highlighterVertices.append(contentsOf: vertices)
                } else {
                    appendInkBatch(vertices)
                }

            case .shape(let shape):
                appendInkBatch(ElementTessellator.tessellateShape(shape))

            case .arrow(let arrow):
                appendInkBatch(ElementTessellator.tessellateArrow(arrow))

            case .frame(let frame):
                appendInkBatch(ElementTessellator.tessellateFrame(frame))
                if let name = frame.name, !name.isEmpty,
                   let pill = ElementTessellator.frameTitlePillRect(for: frame)
                {
                    let borderHex = frame.strokeColor.lowercased() == "#1e1e1e" ? "#868e96" : frame.strokeColor
                    let titleElement = TextElement(
                        id: "\(frame.id)-frame-title",
                        x: pill.x + 8,
                        y: pill.y,
                        width: max(pill.width - 12, 12),
                        height: pill.height,
                        strokeColor: borderHex,
                        opacity: frame.opacity,
                        text: name,
                        fontSize: 12,
                        fontFamily: .normal,
                        textAlign: .left,
                        verticalAlign: .middle
                    )
                    if let texture = textureCache.textTexture(for: titleElement, requestedScale: textScale) {
                        appendTexturedBatch(
                            texture: texture,
                            element: .text(titleElement),
                            opacity: frame.opacity,
                            filter: darkFilter
                        )
                    }
                }

            case .text(let text):
                if let editing = viewModel?.textEditing, editing.elementId == text.id {
                    continue
                }
                if let texture = textureCache.textTexture(for: text, requestedScale: textScale) {
                    appendTexturedBatch(
                        texture: texture,
                        element: .text(text),
                        opacity: text.opacity,
                        filter: darkFilter
                    )
                }

            case .image(let image):
                let dataURL = viewModel?.boardFiles[image.fileId]?.dataURL ?? ""
                if let texture = textureCache.imageTexture(fileId: image.fileId, dataURL: dataURL) {
                    // ADR-0005: images are never perceptually inverted.
                    appendTexturedBatch(
                        texture: texture,
                        element: .image(image),
                        opacity: image.opacity,
                        filter: .disabled
                    )
                }

            case .unknown:
                break
            }
        }

        let content = CommittedSceneContent(
            highlighterVertices: highlighterVertices,
            inkVertices: inkVertices,
            texturedVertices: texturedVertices,
            commands: commands
        )
        cache.render(
            commandBuffer: commandBuffer,
            content: content,
            camera: camera,
            viewportPoints: viewportPoints,
            inkPipeline: inkPipelineRGBA,
            texturedPipeline: texturedPipelineRGBA,
            filterUniforms: darkFilter
        )
    }

    private func texturedQuadVertices(for element: CanvasElement, opacity: Double) -> [TexturedVertex] {
        let width = element.width
        let height = element.height
        guard width > 0, height > 0 else { return [] }
        let topLeft = ElementGeometry.localToWorld(Point2D(x: 0, y: 0), element: element)
        let topRight = ElementGeometry.localToWorld(Point2D(x: width, y: 0), element: element)
        let bottomRight = ElementGeometry.localToWorld(Point2D(x: width, y: height), element: element)
        let bottomLeft = ElementGeometry.localToWorld(Point2D(x: 0, y: height), element: element)
        let color = SIMD4<Float>(1, 1, 1, Float(min(max(opacity, 0), 1)))
        func vertex(_ point: Point2D, _ u: Float, _ v: Float) -> TexturedVertex {
            TexturedVertex(
                color: color,
                position: SIMD2<Float>(Float(point.x), Float(point.y)),
                uv: SIMD2<Float>(u, v)
            )
        }
        return [
            vertex(topLeft, 0, 0),
            vertex(topRight, 1, 0),
            vertex(bottomLeft, 0, 1),
            vertex(topRight, 1, 0),
            vertex(bottomRight, 1, 1),
            vertex(bottomLeft, 0, 1),
        ]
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
            let width = Float(backdrop.pageWidth)
            let height = Float(backdrop.pageHeight)
            pageRect = SIMD4<Float>(-width * 0.5, -height * 0.5, width, height)
        }

        let lineHalfWidthWorld = Float(0.8) / Float(max(camera.zoom, 0.0001))
        let nightInvert: Float = (backdrop.kind == .notebook && (viewModel?.isNightReadingInvert ?? false)) ? 1 : 0
        var uniforms = BackgroundUniforms(
            offset: SIMD2<Float>(Float(camera.offset.x), Float(camera.offset.y)),
            viewport: SIMD2<Float>(Float(viewportPoints.width), Float(viewportPoints.height)),
            surfaceColor: palette.surface,
            lineColor: palette.line,
            deskColor: palette.desk,
            pageRect: pageRect,
            params0: SIMD4<Float>(Float(camera.zoom), pixelScale, mode, nightInvert),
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

    // MARK: - PDF page background pass

    private func encodePDFBackground(
        encoder: MTLRenderCommandEncoder,
        camera: Camera2D,
        viewportPoints: CGSize,
        pixelScale: Float
    ) {
        guard let viewModel,
              viewModel.documentKind == .notebook,
              let controller = viewModel.pdfController
        else { return }
        let visible = camera.visibleWorldRect(
            screenSize: Point2D(x: Double(viewportPoints.width), y: Double(viewportPoints.height))
        )
        let tiles = controller.tiles(
            forZoom: camera.zoom,
            pixelScale: Double(pixelScale),
            visibleWorldRect: visible
        )
        guard !tiles.isEmpty else { return }

        var vertices: [TexturedVertex] = []
        vertices.reserveCapacity(tiles.count * 6)
        let color = SIMD4<Float>(1, 1, 1, 1)
        for tile in tiles {
            let rect = tile.worldRect
            let topLeft = SIMD2<Float>(Float(rect.minX), Float(rect.minY))
            let topRight = SIMD2<Float>(Float(rect.maxX), Float(rect.minY))
            let bottomLeft = SIMD2<Float>(Float(rect.minX), Float(rect.maxY))
            let bottomRight = SIMD2<Float>(Float(rect.maxX), Float(rect.maxY))
            vertices.append(TexturedVertex(color: color, position: topLeft, uv: SIMD2<Float>(0, 0)))
            vertices.append(TexturedVertex(color: color, position: topRight, uv: SIMD2<Float>(1, 0)))
            vertices.append(TexturedVertex(color: color, position: bottomLeft, uv: SIMD2<Float>(0, 1)))
            vertices.append(TexturedVertex(color: color, position: topRight, uv: SIMD2<Float>(1, 0)))
            vertices.append(TexturedVertex(color: color, position: bottomRight, uv: SIMD2<Float>(1, 1)))
            vertices.append(TexturedVertex(color: color, position: bottomLeft, uv: SIMD2<Float>(0, 1)))
        }
        guard let buffer = uploadPDFTextured(vertices) else { return }

        var cameraUniforms = CameraUniforms(
            camera: camera,
            viewportPoints: viewportPoints,
            pixelScale: pixelScale
        )
        let nightInvert: Float = viewModel.isNightReadingInvert ? 1 : 0
        var filter = FilterUniforms(params: SIMD4<Float>(0, nightInvert, 0, 0))
        let stride = MemoryLayout<TexturedVertex>.stride

        encoder.setRenderPipelineState(texturedPipelineRGBA)
        encoder.setVertexBytes(
            &cameraUniforms,
            length: MemoryLayout<CameraUniforms>.stride,
            index: 1
        )
        encoder.setFragmentBytes(
            &filter,
            length: MemoryLayout<FilterUniforms>.stride,
            index: 0
        )
        for (index, tile) in tiles.enumerated() {
            encoder.setVertexBuffer(buffer, offset: index * 6 * stride, index: 0)
            encoder.setFragmentTexture(tile.texture, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
        }
    }

    private func uploadPDFTextured(_ vertices: [TexturedVertex]) -> MTLBuffer? {
        let byteCount = vertices.count * MemoryLayout<TexturedVertex>.stride
        if pdfTexturedBuffer == nil || pdfTexturedCapacity < byteCount {
            let newCapacity = max(byteCount, 4096)
            pdfTexturedBuffer = device.makeBuffer(length: newCapacity, options: .storageModeShared)
            pdfTexturedCapacity = newCapacity
        }
        guard let buffer = pdfTexturedBuffer else { return nil }
        vertices.withUnsafeBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else { return }
            memcpy(buffer.contents(), baseAddress, byteCount)
        }
        return buffer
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

    // MARK: - Live stroke / overlay passes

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

    private func encodeOverlayVertices(
        _ vertices: [InkVertex],
        pipeline: MTLRenderPipelineState,
        buffer: inout MTLBuffer?,
        capacity: inout Int,
        encoder: MTLRenderCommandEncoder,
        cameraUniforms: inout CameraUniforms,
        filterUniforms: FilterUniforms
    ) {
        guard !vertices.isEmpty else { return }
        let byteCount = vertices.count * MemoryLayout<InkVertex>.stride
        if buffer == nil || capacity < byteCount {
            let newCapacity = max(byteCount, 8192)
            buffer = device.makeBuffer(length: newCapacity, options: .storageModeShared)
            capacity = newCapacity
        }
        guard let target = buffer else { return }
        vertices.withUnsafeBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else { return }
            memcpy(target.contents(), baseAddress, byteCount)
        }

        var filterCopy = filterUniforms
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBuffer(target, offset: 0, index: 0)
        encoder.setVertexBytes(
            &cameraUniforms,
            length: MemoryLayout<CameraUniforms>.stride,
            index: 1
        )
        encoder.setFragmentBytes(
            &filterCopy,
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

