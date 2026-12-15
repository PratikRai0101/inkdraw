import Foundation
import CoreGraphics
import UIKit
import PDFKit
import Metal
import InkCore

enum PDFLinkTarget: Equatable, Sendable {
    case page(Int)
    case url(URL)
}

struct PDFOutlineNode: Identifiable, Hashable, Sendable {
    let id: String
    var title: String
    var pageIndex: Int?
    var children: [PDFOutlineNode]
}

struct PDFTextSelection: Equatable, Sendable {
    var text: String
    var worldRects: [Rect2D]
}

struct PDFTextureTile {
    var texture: MTLTexture
    var worldRect: Rect2D
}

private struct PDFTileKey: Hashable, Sendable {
    var pageIndex: Int
    var bucketKey: Int
    var col: Int
    var row: Int
    var cols: Int
    var rows: Int
}

private struct PDFTileEntry {
    var key: PDFTileKey
    var texture: MTLTexture
    var worldRect: Rect2D
}

private struct PDFRasterTileRequest: Sendable {
    var key: PDFTileKey
    var worldRect: Rect2D
    var pdfRect: CGRect
    var pixelWidth: Int
    var pixelHeight: Int
}

private struct PDFRasterTileResult: Sendable {
    var key: PDFTileKey
    var worldRect: Rect2D
    var bitmap: RasterizedBitmap?
}

/// Live `PDFDocument` / `PDFPage` backing for PDF-backed Notebook Pages.
///
/// Owns the coordinate bridge (`pageWorldPoint <-> pdfPagePoint`), async LOD
/// `PDFPage` tile rasterization to Metal textures, `PDFOutline` extraction,
/// annotation link hit-testing, text selection and PDF text-line-snapping
/// highlighter geometry.
@MainActor
final class InteractivePDFController {

    let assetURL: URL
    let pageReference: PDFPageReference
    /// Centered page world rectangle shared with `MetalCanvasRenderer`.
    let pageWorldRect: Rect2D
    private let document: PDFDocument
    private let pdfData: Data
    private let device: MTLDevice
    private let mediaBox: CGRect

    /// Non-destructive viewport-only Night Reading Invert state (ADR-0005).
    var nightReadingInvert: Bool = false
    var onTextureReady: (() -> Void)?

    private var pdfPage: PDFPage? {
        document.page(at: pageReference.pageIndex)
    }

    private var tileCache: [PDFTileKey: PDFTileEntry] = [:]
    private var failedKeys: Set<PDFTileKey> = []
    private var rasterTask: Task<Void, Never>?
    private var activeScheduleKey: String?
    private var pendingScheduleKey: String?
    private var activeBucketKey: Int = 0

    // MARK: - Init

    init?(
        assetURL: URL,
        pageReference: PDFPageReference,
        pageWorldWidth: Double,
        pageWorldHeight: Double,
        device: MTLDevice
    ) {
        guard let data = try? Data(contentsOf: assetURL),
              let document = PDFDocument(data: data),
              pageReference.pageIndex >= 0,
              pageReference.pageIndex < document.pageCount,
              let page = document.page(at: pageReference.pageIndex)
        else { return nil }
        self.assetURL = assetURL
        self.pageReference = pageReference
        self.document = document
        self.pdfData = data
        self.device = device
        self.mediaBox = page.bounds(for: .mediaBox)
        self.pageWorldRect = Rect2D(
            x: -pageWorldWidth * 0.5,
            y: -pageWorldHeight * 0.5,
            width: pageWorldWidth,
            height: pageWorldHeight
        )
    }

    var pageIndex: Int { pageReference.pageIndex }
    var pageCount: Int { document.pageCount }

    // MARK: - Coordinate bridge (world <-> PDF page points)

    func worldPoint(fromPDF pdfPoint: CGPoint) -> Point2D {
        let scaleX = pageWorldRect.width / max(Double(mediaBox.width), 1)
        let scaleY = pageWorldRect.height / max(Double(mediaBox.height), 1)
        let x = pageWorldRect.minX + (Double(pdfPoint.x) - Double(mediaBox.minX)) * scaleX
        let y = pageWorldRect.minY + (Double(mediaBox.maxY) - Double(pdfPoint.y)) * scaleY
        return Point2D(x: x, y: y)
    }

    func pdfPoint(fromWorld worldPoint: Point2D) -> CGPoint {
        let scaleX = max(Double(mediaBox.width), 1) / pageWorldRect.width
        let scaleY = max(Double(mediaBox.height), 1) / pageWorldRect.height
        let pdfX = Double(mediaBox.minX) + (worldPoint.x - pageWorldRect.minX) * scaleX
        let pdfY = Double(mediaBox.maxY) - (worldPoint.y - pageWorldRect.minY) * scaleY
        return CGPoint(x: pdfX, y: pdfY)
    }

    func worldRect(fromPDF rect: CGRect) -> Rect2D {
        let scaleX = pageWorldRect.width / max(Double(mediaBox.width), 1)
        let scaleY = pageWorldRect.height / max(Double(mediaBox.height), 1)
        let x = pageWorldRect.minX + (Double(rect.minX) - Double(mediaBox.minX)) * scaleX
        let y = pageWorldRect.minY + (Double(mediaBox.maxY) - Double(rect.maxY)) * scaleY
        return Rect2D(
            x: x,
            y: y,
            width: Double(rect.width) * scaleX,
            height: Double(rect.height) * scaleY
        )
    }

    private func pdfRect(fromWorldRect rect: Rect2D) -> CGRect {
        let topLeft = pdfPoint(fromWorld: Point2D(x: rect.minX, y: rect.minY))
        let bottomRight = pdfPoint(fromWorld: Point2D(x: rect.maxX, y: rect.maxY))
        return CGRect(
            x: min(topLeft.x, bottomRight.x),
            y: min(topLeft.y, bottomRight.y),
            width: abs(bottomRight.x - topLeft.x),
            height: abs(bottomRight.y - topLeft.y)
        )
    }

    // MARK: - LOD tile rasterizer

    private static let scaleBuckets: [Double] = [0.5, 0.75, 1.0, 1.5, 2.0, 3.0, 4.0, 6.0, 8.0]

    private static func quantizedBucket(_ requested: Double) -> Double {
        let clamped = min(max(requested, 0.5), 8.0)
        return scaleBuckets.first(where: { $0 >= clamped }) ?? 8.0
    }

    /// Returns crisp PDF page tile textures at the active zoom LOD and kicks
    /// off background rasterization for any missing visible tiles.
    func tiles(
        forZoom zoom: Double,
        pixelScale: Double,
        visibleWorldRect: Rect2D
    ) -> [PDFTextureTile] {
        let desired = max(zoom * pixelScale, 0.5)
        let bucket = Self.quantizedBucket(desired)
        let bucketKey = Int((bucket * 100).rounded())
        activeBucketKey = bucketKey

        let pixelWidth = pageWorldRect.width * bucket
        let pixelHeight = pageWorldRect.height * bucket
        let cols = max(1, min(8, Int(ceil(pixelWidth / 1024.0))))
        let rows = max(1, min(8, Int(ceil(pixelHeight / 1024.0))))
        let scheduleKey = "\(bucketKey)-\(cols)-\(rows)"

        if scheduleKey != activeScheduleKey {
            activeScheduleKey = scheduleKey
            pendingScheduleKey = nil
            rasterTask?.cancel()
            rasterTask = nil
            failedKeys.removeAll()
        }

        let tileWorldWidth = pageWorldRect.width / Double(cols)
        let tileWorldHeight = pageWorldRect.height / Double(rows)
        let pdfTileWidth = mediaBox.width / CGFloat(cols)
        let pdfTileHeight = mediaBox.height / CGFloat(rows)

        var result: [PDFTextureTile] = []
        var missing: [PDFRasterTileRequest] = []

        for row in 0..<rows {
            for col in 0..<cols {
                let worldRect = Rect2D(
                    x: pageWorldRect.minX + Double(col) * tileWorldWidth,
                    y: pageWorldRect.minY + Double(row) * tileWorldHeight,
                    width: tileWorldWidth,
                    height: tileWorldHeight
                )
                guard worldRect.intersects(visibleWorldRect) else { continue }
                let key = PDFTileKey(
                    pageIndex: pageReference.pageIndex,
                    bucketKey: bucketKey,
                    col: col,
                    row: row,
                    cols: cols,
                    rows: rows
                )
                if let entry = tileCache[key] {
                    result.append(PDFTextureTile(texture: entry.texture, worldRect: entry.worldRect))
                    continue
                }
                if failedKeys.contains(key) { continue }
                let tilePixelWidth = max(1, min(Int(ceil(tileWorldWidth * bucket)), 2048))
                let tilePixelHeight = max(1, min(Int(ceil(tileWorldHeight * bucket)), 2048))
                let pdfRect = CGRect(
                    x: mediaBox.minX + CGFloat(col) * pdfTileWidth,
                    y: mediaBox.maxY - CGFloat(row + 1) * pdfTileHeight,
                    width: pdfTileWidth,
                    height: pdfTileHeight
                )
                missing.append(
                    PDFRasterTileRequest(
                        key: key,
                        worldRect: worldRect,
                        pdfRect: pdfRect,
                        pixelWidth: tilePixelWidth,
                        pixelHeight: tilePixelHeight
                    )
                )
            }
        }

        if !missing.isEmpty, pendingScheduleKey != scheduleKey {
            pendingScheduleKey = scheduleKey
            startRasterization(requests: missing, scheduleKey: scheduleKey, bucketKey: bucketKey)
        }

        if result.isEmpty, !tileCache.isEmpty {
            // Fallback to the previous LOD while the new bucket rasterizes.
            for entry in tileCache.values where entry.worldRect.intersects(visibleWorldRect) {
                result.append(PDFTextureTile(texture: entry.texture, worldRect: entry.worldRect))
            }
        }
        return result
    }

    private func startRasterization(
        requests: [PDFRasterTileRequest],
        scheduleKey: String,
        bucketKey: Int
    ) {
        let data = pdfData
        let pageIndex = pageReference.pageIndex
        rasterTask = Task { [weak self] in
            let results = await Task.detached(priority: .utility) {
                Self.rasterize(requests: requests, pdfData: data, pageIndex: pageIndex)
            }.value
            guard !Task.isCancelled, let self else { return }
            var addedCurrentBucket = false
            for result in results {
                if let bitmap = result.bitmap, let texture = self.makeTexture(bitmap) {
                    self.tileCache[result.key] = PDFTileEntry(
                        key: result.key,
                        texture: texture,
                        worldRect: result.worldRect
                    )
                    if result.key.bucketKey == bucketKey {
                        addedCurrentBucket = true
                    }
                } else {
                    self.failedKeys.insert(result.key)
                }
            }
            if addedCurrentBucket {
                self.tileCache = self.tileCache.filter { $0.key.bucketKey == bucketKey }
            }
            if self.pendingScheduleKey == scheduleKey {
                self.pendingScheduleKey = nil
            }
            self.rasterTask = nil
            self.onTextureReady?()
        }
    }

    private nonisolated static func rasterize(
        requests: [PDFRasterTileRequest],
        pdfData: Data,
        pageIndex: Int
    ) -> [PDFRasterTileResult] {
        guard let provider = CGDataProvider(data: pdfData as CFData),
              let cgDocument = CGPDFDocument(provider),
              let cgPage = cgDocument.page(at: pageIndex + 1)
        else {
            return requests.map { PDFRasterTileResult(key: $0.key, worldRect: $0.worldRect, bitmap: nil) }
        }

        var results: [PDFRasterTileResult] = []
        results.reserveCapacity(requests.count)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        for request in requests {
            let width = request.pixelWidth
            let height = request.pixelHeight
            guard width > 0, height > 0, request.pdfRect.width > 0, request.pdfRect.height > 0 else {
                results.append(PDFRasterTileResult(key: request.key, worldRect: request.worldRect, bitmap: nil))
                continue
            }
            var pixels = [UInt8](repeating: 255, count: width * height * 4)
            let drawn: Bool = pixels.withUnsafeMutableBytes { rawBuffer -> Bool in
                guard let base = rawBuffer.baseAddress,
                      let context = CGContext(
                          data: base,
                          width: width,
                          height: height,
                          bitsPerComponent: 8,
                          bytesPerRow: width * 4,
                          space: colorSpace,
                          bitmapInfo: bitmapInfo
                      )
                else { return false }

                context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
                context.fill(CGRect(x: 0, y: 0, width: width, height: height))
                context.saveGState()
                context.clip(to: CGRect(x: 0, y: 0, width: width, height: height))
                let scaleX = CGFloat(width) / request.pdfRect.width
                let scaleY = CGFloat(height) / request.pdfRect.height
                context.scaleBy(x: scaleX, y: scaleY)
                context.translateBy(x: -request.pdfRect.minX, y: -request.pdfRect.minY)
                context.drawPDFPage(cgPage)
                context.restoreGState()
                return true
            }
            guard drawn else {
                results.append(PDFRasterTileResult(key: request.key, worldRect: request.worldRect, bitmap: nil))
                continue
            }
            results.append(
                PDFRasterTileResult(
                    key: request.key,
                    worldRect: request.worldRect,
                    bitmap: RasterizedBitmap(
                        data: Data(pixels),
                        width: width,
                        height: height
                    )
                )
            )
        }
        return results
    }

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

    // MARK: - PDF outline (TOC)

    func outlineTree() -> [PDFOutlineNode] {
        guard let root = document.outlineRoot else { return [] }
        func pageIndex(for outline: PDFOutline) -> Int? {
            if let destination = outline.destination, let page = destination.page {
                let index = document.index(for: page)
                if index != NSNotFound { return index }
            }
            if let goTo = outline.action as? PDFActionGoTo, let page = goTo.destination.page {
                let index = document.index(for: page)
                if index != NSNotFound { return index }
            }
            return nil
        }
        func build(_ outline: PDFOutline, path: String) -> PDFOutlineNode? {
            let title = (outline.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let index = pageIndex(for: outline)
            var children: [PDFOutlineNode] = []
            for childIndex in 0..<outline.numberOfChildren {
                if let child = outline.child(at: childIndex),
                   let node = build(child, path: "\(path).\(childIndex)")
                {
                    children.append(node)
                }
            }
            if title.isEmpty && children.isEmpty && index == nil { return nil }
            return PDFOutlineNode(
                id: path,
                title: title.isEmpty ? "Untitled" : title,
                pageIndex: index,
                children: children
            )
        }
        var nodes: [PDFOutlineNode] = []
        for index in 0..<root.numberOfChildren {
            if let child = root.child(at: index),
               let node = build(child, path: "\(index)")
            {
                nodes.append(node)
            }
        }
        return nodes
    }

    // MARK: - Link hit-testing

    func link(at worldPoint: Point2D) -> PDFLinkTarget? {
        guard let page = pdfPage else { return nil }
        let pdfPoint = pdfPoint(fromWorld: worldPoint)
        for annotation in page.annotations {
            guard annotation.bounds.contains(pdfPoint) else { continue }
            if let action = annotation.action {
                if let goTo = action as? PDFActionGoTo, let destinationPage = goTo.destination.page {
                    let index = document.index(for: destinationPage)
                    if index != NSNotFound { return .page(index) }
                }
                if let urlAction = action as? PDFActionURL, let url = urlAction.url {
                    return .url(url)
                }
                if let remote = action as? PDFActionRemoteGoTo {
                    return .url(remote.url)
                }
            }
            if let destination = annotation.destination, let destinationPage = destination.page {
                let index = document.index(for: destinationPage)
                if index != NSNotFound { return .page(index) }
            }
        }
        return nil
    }

    // MARK: - PDF text selection & copy

    func text(at worldPoint: Point2D) -> PDFTextSelection? {
        guard let page = pdfPage else { return nil }
        let pdfPoint = pdfPoint(fromWorld: worldPoint)
        let probe = CGRect(x: pdfPoint.x - 14, y: pdfPoint.y - 14, width: 28, height: 28)
        guard let selection = page.selection(for: probe) else { return nil }
        return textSelection(from: selection, page: page)
    }

    func textSelection(in worldRect: Rect2D) -> PDFTextSelection? {
        guard let page = pdfPage else { return nil }
        let rect = pdfRect(fromWorldRect: worldRect)
        guard let selection = page.selection(for: rect) else { return nil }
        return textSelection(from: selection, page: page)
    }

    private func textSelection(from selection: PDFSelection, page: PDFPage) -> PDFTextSelection? {
        let text = (selection.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        var rects = selection.selectionsByLine().map { worldRect(fromPDF: $0.bounds(for: page)) }
        if rects.isEmpty {
            rects = [worldRect(fromPDF: selection.bounds(for: page))]
        }
        return PDFTextSelection(text: text, worldRects: rects)
    }

    // MARK: - Text-line-snapping highlighter

    /// Converts a freehand highlighter gesture across PDF text into crisp
    /// horizontal under-ink `StrokeElement`s snapped to the PDF line bounds.
    func snappedHighlighterStrokes(
        worldPoints: [StrokePoint],
        colorHex: String,
        width: Double,
        opacity: Double
    ) -> [StrokeElement] {
        guard let page = pdfPage, worldPoints.count >= 2 else { return [] }
        let rawPoints = worldPoints.map(\.point)
        let rawBounds = Rect2D.bounding(rawPoints).expanded(by: max(width * 0.3, 6))
        guard let selection = page.selection(for: pdfRect(fromWorldRect: rawBounds)) else { return [] }
        let lines = selection.selectionsByLine()
        guard !lines.isEmpty else { return [] }

        let xMin = rawPoints.map(\.x).min() ?? rawBounds.minX
        let xMax = rawPoints.map(\.x).max() ?? rawBounds.maxX
        var strokes: [StrokeElement] = []

        for line in lines {
            let lineWorld = worldRect(fromPDF: line.bounds(for: page))
            let band = lineWorld.expanded(by: max(width * 0.25, 4))
            guard crossesBand(points: rawPoints, minY: band.minY, maxY: band.maxY) else { continue }
            let start = max(xMin, lineWorld.minX)
            let end = min(xMax, lineWorld.maxX)
            guard end - start > 2 else { continue }
            let y = lineWorld.midY
            let highlightWidth = max(8, min(lineWorld.height * 0.9, max(width, 12)))
            let points = [
                StrokePoint(x: start, y: y, pressure: 0.5),
                StrokePoint(x: (start + end) * 0.5, y: y, pressure: 0.5),
                StrokePoint(x: end, y: y, pressure: 0.5),
            ]
            strokes.append(
                StrokeElement(
                    points: points,
                    penStyle: .highlighter,
                    strokeColor: colorHex,
                    strokeWidth: highlightWidth,
                    opacity: opacity
                )
            )
        }
        return strokes
    }

    private func crossesBand(points: [Point2D], minY: Double, maxY: Double) -> Bool {
        if points.contains(where: { $0.y >= minY && $0.y <= maxY }) { return true }
        guard points.count >= 2 else { return false }
        for index in 0..<(points.count - 1) {
            let a = points[index]
            let b = points[index + 1]
            let lower = min(a.y, b.y)
            let upper = max(a.y, b.y)
            if upper >= minY && lower <= maxY { return true }
        }
        return false
    }
}
