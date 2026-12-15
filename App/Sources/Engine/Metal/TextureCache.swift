import Foundation
import CoreGraphics
import CoreText
import Metal
import UIKit
import InkCore

/// CPU-rasterized RGBA bitmap ready to upload into a Metal texture.
struct RasterizedBitmap: Sendable {
    var data: Data
    var width: Int
    var height: Int
}

/// CoreText measurement + background rasterization helpers shared by the
/// TextureCache and text Element creation.
enum TextRasterizer {

    // MARK: - Font mapping

    /// Clean iPadOS font mapping for Excalidraw's three font families.
    static func font(for family: FontFamily, size: Double) -> CTFont {
        let candidates: [String]
        switch family {
        case .handDrawn:
            candidates = ["BradleyHandITCTT-Bold", "Noteworthy-Bold", "MarkerFelt-Wide", "HelveticaNeue"]
        case .normal:
            candidates = ["HelveticaNeue", "HelveticaNeue-Medium", "Helvetica"]
        case .code:
            candidates = ["Menlo-Regular", "CourierNewPSMT", "Courier"]
        }
        for name in candidates {
            let font = CTFontCreateWithName(name as CFString, CGFloat(max(size, 1)), nil)
            let resolved = CTFontCopyPostScriptName(font) as String
            if resolved.caseInsensitiveCompare(name) == .orderedSame || name == candidates.last {
                return font
            }
        }
        return CTFontCreateWithName("HelveticaNeue" as CFString, CGFloat(max(size, 1)), nil)
    }

    // MARK: - Measurement

    /// Measures multi-line text with the same CoreText pipeline used to
    /// rasterize Element textures, including the small 2pt content padding.
    static func measure(
        text: String,
        fontSize: Double,
        fontFamily: FontFamily,
        maxWidth: Double? = nil
    ) -> CGSize {
        let trimmed = text.isEmpty ? " " : text
        let font = font(for: fontFamily, size: fontSize)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
        ]
        let attributed = NSAttributedString(string: trimmed, attributes: attributes)
        let framesetter = CTFramesetterCreateWithAttributedString(attributed as CFAttributedString)
        let constraintWidth = CGFloat(maxWidth ?? 8_000)
        let suggested = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter,
            CFRange(location: 0, length: 0),
            nil,
            CGSize(width: max(constraintWidth - 4, 1), height: 100_000),
            nil
        )
        let lines = max(1, trimmed.components(separatedBy: "\n").count)
        let fallbackHeight = CGFloat(fontSize * 1.25 * Double(lines))
        let width = max(ceil(suggested.width) + 4, 8)
        let height = max(ceil(max(suggested.height, fallbackHeight)) + 4, ceil(CGFloat(fontSize)) + 4)
        return CGSize(width: width, height: height)
    }

    // MARK: - Text rasterization

    static func rasterizeText(_ request: TextRasterRequest) -> RasterizedBitmap? {
        let width = request.pixelWidth
        let height = request.pixelHeight
        guard width > 0, height > 0 else { return nil }

        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let rendered: Bool = bytes.withUnsafeMutableBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return false }
            guard let context = CGContext(
                data: base,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            ) else { return false }

            let pixelWidth = CGFloat(width)
            let pixelHeight = CGFloat(height)

            if request.backgroundColor.lowercased() != "transparent",
               !request.backgroundColor.isEmpty,
               let background = ColorMath.parseHex(request.backgroundColor)
            {
                context.setFillColor(
                    red: CGFloat(background.r),
                    green: CGFloat(background.g),
                    blue: CGFloat(background.b),
                    alpha: CGFloat(background.a)
                )
                context.fill(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
            }

            guard !request.text.isEmpty else { return true }
            let scale = CGFloat(request.scale)
            let font = font(for: request.fontFamily, size: request.fontSize * request.scale)
            let color = ColorMath.parseHex(request.colorHex) ?? RGBA(r: 0.07, g: 0.07, b: 0.08, a: 1)
            let cgColor = CGColor(
                colorSpace: CGColorSpaceCreateDeviceRGB(),
                components: [CGFloat(color.r), CGFloat(color.g), CGFloat(color.b), CGFloat(color.a)]
            ) ?? CGColor(gray: 0, alpha: 1)

            var alignment: CTTextAlignment
            switch request.textAlign {
            case .left: alignment = .left
            case .center: alignment = .center
            case .right: alignment = .right
            }
            var lineBreakMode: CTLineBreakMode = .byWordWrapping
            let paragraphStyle: CTParagraphStyle = withUnsafePointer(to: &alignment) { alignmentPointer in
                withUnsafePointer(to: &lineBreakMode) { lineBreakPointer in
                    let settings = [
                        CTParagraphStyleSetting(
                            spec: .alignment,
                            valueSize: MemoryLayout<CTTextAlignment>.size,
                            value: alignmentPointer
                        ),
                        CTParagraphStyleSetting(
                            spec: .lineBreakMode,
                            valueSize: MemoryLayout<CTLineBreakMode>.size,
                            value: lineBreakPointer
                        ),
                    ]
                    return CTParagraphStyleCreate(settings, settings.count)
                }
            }

            let attributes: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): cgColor,
                NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paragraphStyle,
            ]
            let attributed = NSAttributedString(string: request.text, attributes: attributes)
            let framesetter = CTFramesetterCreateWithAttributedString(attributed as CFAttributedString)

            let pad = 2 * scale
            let availableWidth = max(pixelWidth - pad * 2, 1)
            let availableHeight = max(pixelHeight - pad * 2, 1)
            let suggested = CTFramesetterSuggestFrameSizeWithConstraints(
                framesetter,
                CFRange(location: 0, length: 0),
                nil,
                CGSize(width: availableWidth, height: .greatestFiniteMagnitude),
                nil
            )
            let fallbackLineHeight = CTFontGetAscent(font) - CTFontGetDescent(font) + CTFontGetLeading(font)
            let textHeight = min(max(ceil(suggested.height), fallbackLineHeight), availableHeight)
            let topInset: CGFloat
            switch request.verticalAlign {
            case .top: topInset = pad
            case .middle: topInset = pad + max(0, (availableHeight - textHeight) * 0.5)
            case .bottom: topInset = pad + max(0, availableHeight - textHeight)
            }
            let pathRect = CGRect(
                x: pad,
                y: pixelHeight - topInset - textHeight,
                width: availableWidth,
                height: textHeight
            )
            let path = CGPath(rect: pathRect, transform: nil)
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)
            context.textMatrix = .identity
            CTFrameDraw(frame, context)
            return true
        }

        guard rendered else { return nil }
        return RasterizedBitmap(data: Data(bytes), width: width, height: height)
    }

    // MARK: - Image rasterization

    /// Decodes a `data:image/...;base64,...` (or raw base64) payload into a
    /// straight RGBA bitmap for an uninverted Metal texture.
    static func rasterizeImage(dataURL: String) -> RasterizedBitmap? {
        guard let commaIndex = dataURL.firstIndex(of: ",") else { return nil }
        let base64 = String(dataURL[dataURL.index(after: commaIndex)...])
        guard let data = Data(base64Encoded: base64, options: [.ignoreUnknownCharacters]) else {
            return nil
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }

        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0, width <= 8192, height <= 8192 else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn: Bool = bytes.withUnsafeMutableBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return false }
            guard let context = CGContext(
                data: base,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            ) else { return false }
            context.interpolationQuality = .high
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        return RasterizedBitmap(data: Data(bytes), width: width, height: height)
    }
}

struct TextRasterRequest: Sendable {
    var text: String
    var fontSize: Double
    var fontFamily: FontFamily
    var colorHex: String
    var backgroundColor: String
    var textAlign: TextAlign
    var verticalAlign: VerticalAlign
    var scale: Double
    var pixelWidth: Int
    var pixelHeight: Int
}

private struct TextTextureKey: Hashable {
    var elementId: String
    var text: String
    var fontSize: Double
    var fontFamily: FontFamily
    var colorHex: String
    var backgroundColor: String
    var textAlign: TextAlign
    var verticalAlign: VerticalAlign
    var width: Double
    var height: Double
    var scaleBucket: Int
}

/// Async CoreText/image rasterization cache backed by Metal textures at the
/// active zoom LOD. Textures are created on demand and the renderer is notified
/// through `onTextureReady` when a bitmap finishes uploading.
@MainActor
final class TextureCache {

    private let device: MTLDevice
    private var textEntries: [TextTextureKey: (texture: MTLTexture, lastUsed: Int)] = [:]
    private var pendingText: Set<TextTextureKey> = []
    private var imageEntries: [String: (texture: MTLTexture, lastUsed: Int)] = [:]
    private var pendingImages: Set<String> = []
    private var failedImages: Set<String> = []
    private var accessCounter: Int = 0

    /// Called on the main actor whenever a background rasterization finishes.
    var onTextureReady: (() -> Void)?

    init(device: MTLDevice) {
        self.device = device
    }

    // MARK: - LOD quantization

    private static let scaleBuckets: [Double] = [0.75, 1.0, 1.5, 2.0, 3.0, 4.0, 6.0]

    static func quantizedScale(_ requested: Double) -> Double {
        let clamped = min(max(requested, 0.5), 6.0)
        return scaleBuckets.first(where: { $0 >= clamped }) ?? 6.0
    }

    // MARK: - Text textures

    func textTexture(for text: TextElement, requestedScale: Double) -> MTLTexture? {
        let bucket = Self.quantizedScale(requestedScale)
        let key = TextTextureKey(
            elementId: text.id,
            text: text.text,
            fontSize: text.fontSize,
            fontFamily: text.fontFamily,
            colorHex: text.strokeColor,
            backgroundColor: text.backgroundColor,
            textAlign: text.textAlign,
            verticalAlign: text.verticalAlign,
            width: text.width,
            height: text.height,
            scaleBucket: Int((bucket * 100).rounded())
        )
        accessCounter += 1
        if var entry = textEntries[key] {
            entry.lastUsed = accessCounter
            textEntries[key] = entry
            return entry.texture
        }
        guard text.width > 0, text.height > 0, !text.text.isEmpty else { return nil }
        if pendingText.contains(key) { return nil }
        pendingText.insert(key)

        let pixelWidth = min(max(Int(ceil(text.width * bucket)), 1), 4096)
        let pixelHeight = min(max(Int(ceil(text.height * bucket)), 1), 4096)
        let request = TextRasterRequest(
            text: text.text,
            fontSize: text.fontSize,
            fontFamily: text.fontFamily,
            colorHex: text.strokeColor,
            backgroundColor: text.backgroundColor,
            textAlign: text.textAlign,
            verticalAlign: text.verticalAlign,
            scale: bucket,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight
        )

        Task { [weak self] in
            let bitmap = await Task.detached(priority: .userInitiated) {
                TextRasterizer.rasterizeText(request)
            }.value
            guard let self else { return }
            self.pendingText.remove(key)
            guard let bitmap else { return }
            if let texture = self.makeTexture(bitmap) {
                self.accessCounter += 1
                self.textEntries[key] = (texture, self.accessCounter)
                self.evictTextIfNeeded()
                self.onTextureReady?()
            }
        }
        return nil
    }

    // MARK: - Image textures

    func imageTexture(fileId: String, dataURL: String) -> MTLTexture? {
        let key = fileId.isEmpty ? String(dataURL.prefix(96)) : fileId
        accessCounter += 1
        if var entry = imageEntries[key] {
            entry.lastUsed = accessCounter
            imageEntries[key] = entry
            return entry.texture
        }
        if pendingImages.contains(key) || failedImages.contains(key) { return nil }
        guard !dataURL.isEmpty else { return nil }
        pendingImages.insert(key)

        Task { [weak self] in
            let bitmap = await Task.detached(priority: .utility) {
                TextRasterizer.rasterizeImage(dataURL: dataURL)
            }.value
            guard let self else { return }
            self.pendingImages.remove(key)
            guard let bitmap else {
                self.failedImages.insert(key)
                return
            }
            if let texture = self.makeTexture(bitmap) {
                self.accessCounter += 1
                self.imageEntries[key] = (texture, self.accessCounter)
                self.evictImagesIfNeeded()
                self.onTextureReady?()
            }
        }
        return nil
    }

    // MARK: - Texture creation & eviction

    private func makeTexture(_ bitmap: RasterizedBitmap) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm,
            width: bitmap.width,
            height: bitmap.height,
            mipmapped: false
        )
        descriptor.usage = [.shaderRead]
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        bitmap.data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            texture.replace(
                region: MTLRegionMake2D(0, 0, bitmap.width, bitmap.height),
                mipmapLevel: 0,
                withBytes: base,
                bytesPerRow: bitmap.width * 4
            )
        }
        return texture
    }

    private func evictTextIfNeeded() {
        let limit = 192
        guard textEntries.count > limit else { return }
        let sorted = textEntries.sorted { $0.value.lastUsed < $1.value.lastUsed }
        for entry in sorted.prefix(textEntries.count - limit) {
            textEntries.removeValue(forKey: entry.key)
        }
    }

    private func evictImagesIfNeeded() {
        let limit = 24
        guard imageEntries.count > limit else { return }
        let sorted = imageEntries.sorted { $0.value.lastUsed < $1.value.lastUsed }
        for entry in sorted.prefix(imageEntries.count - limit) {
            imageEntries.removeValue(forKey: entry.key)
        }
    }
}
