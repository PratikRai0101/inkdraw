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
    static let nightReadingInvert = FilterUniforms(params: SIMD4<Float>(0, 1, 0, 0))
}

struct CompositeVertex {
    var position: SIMD4<Float>
    var uv: SIMD2<Float>
    var padding: SIMD2<Float> = .zero
}

/// Matches `TexturedVertex` in Shaders.metal:
/// `float4 color; float2 position; float2 uv;`
struct TexturedVertex {
    var color: SIMD4<Float>
    var position: SIMD2<Float>
    var uv: SIMD2<Float>
}

/// Ordered draw command for the committed ink texture pass. Vector geometry and
/// textured Elements are interleaved in z-order.
enum CommittedDrawCommand {
    case ink(offset: Int, count: Int)
    case textured(offset: Int, count: Int, texture: MTLTexture, filter: FilterUniforms)
}

struct CommittedSceneContent {
    var highlighterVertices: [InkVertex]
    var inkVertices: [InkVertex]
    var texturedVertices: [TexturedVertex]
    var commands: [CommittedDrawCommand]
}

/// Caches the committed scene in two offscreen textures: an under-ink
/// Highlighter layer and an opaque Ink layer. Colors are baked through the
/// active dark-mode filter during the committed pass (text respects the filter;
/// images explicitly disable it per ADR-0005), then both layers are composited
/// without re-filtering so images stay uninverted.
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
    private var texturedVertexBuffer: MTLBuffer?
    private var highlighterCapacity = 0
    private var inkCapacity = 0
    private var texturedCapacity = 0

    init(device: MTLDevice) {
        self.device = device
    }

    var hasRenderableCache: Bool {
        cachedCamera != nil && highlighterTexture != nil && inkTexture != nil
    }

    func markNeedsRerender() {
        needsRerender = true
    }

    func invalidateAll() {
        needsRerender = true
        cachedCamera = nil
        cachedViewportSize = .zero
    }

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

    /// Renders the committed scene into the highlighter and ink textures.
    func render(
        commandBuffer: MTLCommandBuffer,
        content: CommittedSceneContent,
        camera: Camera2D,
        viewportPoints: CGSize,
        inkPipeline: MTLRenderPipelineState,
        texturedPipeline: MTLRenderPipelineState,
        filterUniforms: FilterUniforms
    ) {
        guard let highlighterTexture, let inkTexture else { return }
        let pixelWidth = highlighterTexture.width
        let pixelScale = Float(pixelWidth) / Float(max(viewportPoints.width, 1))

        var cameraUniforms = CameraUniforms(
            camera: camera,
            viewportPoints: viewportPoints,
            pixelScale: pixelScale
        )
        var inkFilter = filterUniforms

        let highlighterBuffer = uploadInk(
            vertices: content.highlighterVertices,
            buffer: &highlighterVertexBuffer,
            capacity: &highlighterCapacity
        )
        let inkBuffer = uploadInk(
            vertices: content.inkVertices,
            buffer: &inkVertexBuffer,
            capacity: &inkCapacity
        )
        let texturedBuffer = uploadTextured(
            vertices: content.texturedVertices,
            buffer: &texturedVertexBuffer,
            capacity: &texturedCapacity
        )

        encodeHighlighterPass(
            commandBuffer: commandBuffer,
            target: highlighterTexture,
            pipeline: inkPipeline,
            vertexBuffer: highlighterBuffer,
            vertexCount: content.highlighterVertices.count,
            cameraUniforms: &cameraUniforms,
            filterUniforms: &inkFilter
        )

        encodeInkPass(
            commandBuffer: commandBuffer,
            target: inkTexture,
            inkPipeline: inkPipeline,
            texturedPipeline: texturedPipeline,
            inkBuffer: inkBuffer,
            texturedBuffer: texturedBuffer,
            content: content,
            cameraUniforms: &cameraUniforms,
            filterUniforms: &inkFilter
        )

        cachedCamera = camera
        cachedViewportSize = viewportPoints
        needsRerender = false
    }

    // MARK: - Pass encoding

    private func encodeHighlighterPass(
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

    private func encodeInkPass(
        commandBuffer: MTLCommandBuffer,
        target: MTLTexture,
        inkPipeline: MTLRenderPipelineState,
        texturedPipeline: MTLRenderPipelineState,
        inkBuffer: MTLBuffer?,
        texturedBuffer: MTLBuffer?,
        content: CommittedSceneContent,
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
        encoder.setVertexBytes(
            &cameraUniforms,
            length: MemoryLayout<CameraUniforms>.stride,
            index: 1
        )

        let inkStride = MemoryLayout<InkVertex>.stride
        let texturedStride = MemoryLayout<TexturedVertex>.stride

        for command in content.commands {
            switch command {
            case .ink(let offset, let count):
                guard let inkBuffer, count > 0 else { continue }
                encoder.setRenderPipelineState(inkPipeline)
                encoder.setVertexBuffer(inkBuffer, offset: offset * inkStride, index: 0)
                encoder.setFragmentBytes(
                    &filterUniforms,
                    length: MemoryLayout<FilterUniforms>.stride,
                    index: 0
                )
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: count)

            case .textured(let offset, let count, let texture, let filter):
                guard let texturedBuffer, count > 0 else { continue }
                var filterCopy = filter
                encoder.setRenderPipelineState(texturedPipeline)
                encoder.setVertexBuffer(texturedBuffer, offset: offset * texturedStride, index: 0)
                encoder.setFragmentTexture(texture, index: 0)
                encoder.setFragmentBytes(
                    &filterCopy,
                    length: MemoryLayout<FilterUniforms>.stride,
                    index: 0
                )
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: count)
            }
        }
        encoder.endEncoding()
    }

    // MARK: - Buffers

    private func uploadInk(
        vertices: [InkVertex],
        buffer: inout MTLBuffer?,
        capacity: inout Int
    ) -> MTLBuffer? {
        guard !vertices.isEmpty else { return nil }
        let byteCount = vertices.count * MemoryLayout<InkVertex>.stride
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

    private func uploadTextured(
        vertices: [TexturedVertex],
        buffer: inout MTLBuffer?,
        capacity: inout Int
    ) -> MTLBuffer? {
        guard !vertices.isEmpty else { return nil }
        let byteCount = vertices.count * MemoryLayout<TexturedVertex>.stride
        if buffer == nil || capacity < byteCount {
            let newCapacity = max(byteCount, 2048)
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
}
