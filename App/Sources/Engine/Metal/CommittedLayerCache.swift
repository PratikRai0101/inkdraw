import Foundation
import Metal
import simd
import InkCore

// MARK: - Shared GPU uniform layouts (match Shaders.metal)

struct CameraUniforms {
    var offset: SIMD2<Float>
    var viewport: SIMD2<Float>
    var zoom: Float
    var pixelScale: Float

    init(camera: Camera2D, viewportPoints: CGSize, pixelScale: Float) {
        self.offset = SIMD2<Float>(Float(camera.offset.x), Float(camera.offset.y))
        self.viewport = SIMD2<Float>(Float(viewportPoints.width), Float(viewportPoints.height))
        self.zoom = Float(camera.zoom)
        self.pixelScale = pixelScale
    }
}

struct FilterUniforms {
    var params: SIMD4<Float>

    static let disabled = FilterUniforms(params: SIMD4<Float>(0, 0, 0, 0))
    static let darkMode = FilterUniforms(params: SIMD4<Float>(1, 0, 0, 0))
}

struct CompositeVertex {
    var position: SIMD4<Float>
    var uv: SIMD2<Float>
    var padding: SIMD2<Float> = .zero
}

/// Caches the committed scene in two offscreen textures: an under-ink
/// Highlighter layer and an opaque Ink layer. When the camera is being actively
/// panned/zoomed the renderer re-projects these textures immediately; on camera
/// settle, element commit, or drawable resize the cache is marked dirty and
/// re-rendered at the new camera.
@MainActor
final class CommittedLayerCache {

    private let device: MTLDevice

    private(set) var highlighterTexture: MTLTexture?
    private(set) var inkTexture: MTLTexture?
    private(set) var cachedCamera: Camera2D?
    private(set) var cachedViewportSize: CGSize = .zero
    private(set) var texturePixelSize: CGSize = .zero
    private(set) var needsRerender = true

    private var highlighterVertexBuffer: MTLBuffer?
    private var inkVertexBuffer: MTLBuffer?
    private var highlighterCapacity = 0
    private var inkCapacity = 0

    init(device: MTLDevice) {
        self.device = device
    }

    var hasRenderableCache: Bool {
        cachedCamera != nil && highlighterTexture != nil && inkTexture != nil
    }

    /// Marks the cached scene stale because Elements changed or the camera settled.
    func markNeedsRerender() {
        needsRerender = true
    }

    func invalidateAll() {
        needsRerender = true
        cachedCamera = nil
        cachedViewportSize = .zero
    }

    /// Creates or resizes the two offscreen render targets for the given drawable
    /// pixel dimensions. Returns false if allocation fails.
    @discardableResult
    func ensureTextures(pixelWidth: Int, pixelHeight: Int) -> Bool {
        let width = max(pixelWidth, 1)
        let height = max(pixelHeight, 1)
        if let highlighterTexture, let inkTexture,
           highlighterTexture.width == width, highlighterTexture.height == height,
           inkTexture.width == width, inkTexture.height == height
        {
            return true
        }

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private

        guard
            let newHighlighter = device.makeTexture(descriptor: descriptor),
            let newInk = device.makeTexture(descriptor: descriptor)
        else {
            return false
        }
        newHighlighter.label = "InkDraw.CommittedHighlighter"
        newInk.label = "InkDraw.CommittedInk"

        highlighterTexture = newHighlighter
        inkTexture = newInk
        texturePixelSize = CGSize(width: width, height: height)
        cachedCamera = nil
        cachedViewportSize = .zero
        needsRerender = true
        return true
    }

    /// Renders committed strokes into the under-ink highlighter texture and the
    /// ink texture using the shared camera. The textures store canonical
    /// (unfiltered) colors; dark-mode inversion happens at composite time.
    func render(
        commandBuffer: MTLCommandBuffer,
        highlighterVertices: [InkVertex],
        inkVertices: [InkVertex],
        camera: Camera2D,
        viewportPoints: CGSize,
        inkPipeline: MTLRenderPipelineState
    ) {
        guard let highlighterTexture, let inkTexture else { return }
        let pixelWidth = highlighterTexture.width
        let pixelScale = Float(pixelWidth) / Float(max(viewportPoints.width, 1))

        var cameraUniforms = CameraUniforms(
            camera: camera,
            viewportPoints: viewportPoints,
            pixelScale: pixelScale
        )
        var filterUniforms = FilterUniforms.disabled

        let highlighterBuffer = upload(
            vertices: highlighterVertices,
            buffer: &highlighterVertexBuffer,
            capacity: &highlighterCapacity
        )
        let inkBuffer = upload(
            vertices: inkVertices,
            buffer: &inkVertexBuffer,
            capacity: &inkCapacity
        )

        encodeLayerPass(
            commandBuffer: commandBuffer,
            target: highlighterTexture,
            pipeline: inkPipeline,
            vertexBuffer: highlighterBuffer,
            vertexCount: highlighterVertices.count,
            cameraUniforms: &cameraUniforms,
            filterUniforms: &filterUniforms
        )
        encodeLayerPass(
            commandBuffer: commandBuffer,
            target: inkTexture,
            pipeline: inkPipeline,
            vertexBuffer: inkBuffer,
            vertexCount: inkVertices.count,
            cameraUniforms: &cameraUniforms,
            filterUniforms: &filterUniforms
        )

        cachedCamera = camera
        cachedViewportSize = viewportPoints
        needsRerender = false
    }

    // MARK: - Private

    private func upload(
        vertices: [InkVertex],
        buffer: inout MTLBuffer?,
        capacity: inout Int
    ) -> MTLBuffer? {
        guard !vertices.isEmpty else { return nil }
        let stride = MemoryLayout<InkVertex>.stride
        let byteCount = vertices.count * stride
        if buffer == nil || capacity < byteCount {
            let newCapacity = max(byteCount, 4096)
            buffer = device.makeBuffer(length: newCapacity, options: .storageModeShared)
            capacity = newCapacity
        }
        guard let metalBuffer = buffer else { return nil }
        vertices.withUnsafeBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else { return }
            memcpy(metalBuffer.contents(), baseAddress, byteCount)
        }
        return metalBuffer
    }

    private func encodeLayerPass(
        commandBuffer: MTLCommandBuffer,
        target: MTLTexture,
        pipeline: MTLRenderPipelineState,
        vertexBuffer: MTLBuffer?,
        vertexCount: Int,
        cameraUniforms: inout CameraUniforms,
        filterUniforms: inout FilterUniforms
    ) {
        let descriptor = MTLRenderPassDescriptor()
        let attachment = descriptor.colorAttachments[0]
        attachment?.texture = target
        attachment?.loadAction = .clear
        attachment?.storeAction = .store
        attachment?.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)

        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else {
            return
        }
        encoder.setViewport(
            MTLViewport(
                originX: 0,
                originY: 0,
                width: Double(target.width),
                height: Double(target.height),
                znear: 0,
                zfar: 1
            )
        )
        if let vertexBuffer, vertexCount > 0 {
            encoder.setRenderPipelineState(pipeline)
            encoder.setVertexBuffer(vertexBuffer, offset: 0, index: 0)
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
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertexCount)
        }
        encoder.endEncoding()
    }
}
