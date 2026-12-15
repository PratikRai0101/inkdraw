import Foundation
import CoreGraphics
import Vision
import InkCore

struct RecognizedTextBlock: Sendable, Equatable {
    var text: String
    /// World-space bounding box of the recognized text line.
    var boundingBox: Rect2D
    var confidence: Float
}

/// Background Vision OCR indexing for handwritten `StrokeElement`s and
/// interactive Lasso → Convert Handwriting to Text recognition.
@MainActor
final class VisionOCRIndexer {

    private let database: LocalSearchDB
    private var tasks: [String: Task<Void, Never>] = [:]

    init(database: LocalSearchDB) {
        self.database = database
    }

    // MARK: - Background indexing

    /// Schedules low-priority Vision OCR once edits settle, then indexes the
    /// recognized lines + world bounding boxes as `.handwriting` entries.
    func scheduleIndexing(
        documentURL: URL,
        pageIndex: Int,
        strokes: [StrokeElement],
        delay: Duration = .milliseconds(1200)
    ) {
        let key = "\(documentURL.standardizedFileURL.path)#\(pageIndex)"
        tasks[key]?.cancel()
        let liveStrokes = strokes.filter { !$0.isDeleted && $0.penStyle != .highlighter && !$0.points.isEmpty }
        guard !liveStrokes.isEmpty else {
            tasks[key] = Task { [weak self] in
                await self?.database.replaceSourceEntries(
                    documentURL: documentURL,
                    pageIndex: pageIndex,
                    source: .handwriting,
                    entries: []
                )
                self?.tasks.removeValue(forKey: key)
            }
            return
        }

        let task = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            let blocks = await Self.recognize(strokes: liveStrokes)
            guard !Task.isCancelled else { return }
            let entries = blocks.map { block in
                IndexedEntry(
                    documentURL: documentURL,
                    pageIndex: pageIndex,
                    text: block.text,
                    worldRect: block.boundingBox,
                    source: .handwriting
                )
            }
            await self?.database.replaceSourceEntries(
                documentURL: documentURL,
                pageIndex: pageIndex,
                source: .handwriting,
                entries: entries
            )
            self?.tasks.removeValue(forKey: key)
        }
        tasks[key] = task
    }

    func cancelAll() {
        for task in tasks.values {
            task.cancel()
        }
        tasks.removeAll()
    }

    // MARK: - Recognition

    nonisolated static func recognize(strokes: [StrokeElement]) async -> [RecognizedTextBlock] {
        let input = strokes
        return await Task.detached(priority: .utility) {
            recognizeSync(strokes: input)
        }.value
    }

    nonisolated static func recognizeSync(strokes: [StrokeElement]) -> [RecognizedTextBlock] {
        var visible = strokes.filter {
            !$0.isDeleted && $0.penStyle != .highlighter && !$0.points.isEmpty
        }
        if visible.isEmpty {
            visible = strokes.filter { !$0.isDeleted && !$0.points.isEmpty }
        }
        guard !visible.isEmpty else { return [] }

        var union: Rect2D?
        for stroke in visible {
            let bounds = stroke.worldBounds
            union = union.map { $0.union(bounds) } ?? bounds
        }
        guard let union else { return [] }
        let padded = union.expanded(left: 16, right: 16, top: 16, bottom: 16)
        let rawScale = min(2000.0 / max(padded.width, 1), 2000.0 / max(padded.height, 1))
        let scale = min(max(rawScale, 0.5), 4.0)

        let pixelWidth = min(max(Int(ceil(padded.width * scale)), 1), 4096)
        let pixelHeight = min(max(Int(ceil(padded.height * scale)), 1), 4096)
        let bytesPerRow = pixelWidth * 4
        var pixels = [UInt8](repeating: 255, count: bytesPerRow * pixelHeight)

        let rendered: CGImage? = pixels.withUnsafeMutableBytes { rawBuffer -> CGImage? in
            guard let base = rawBuffer.baseAddress,
                  let context = CGContext(
                      data: base,
                      width: pixelWidth,
                      height: pixelHeight,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
                  )
            else { return nil }

            context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))

            // Map world (y down) into the bitmap so row 0 is the top of the
            // recognized region.
            context.translateBy(x: 0, y: CGFloat(pixelHeight))
            context.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
            context.translateBy(x: CGFloat(-padded.minX), y: CGFloat(-padded.minY))

            context.setFillColor(red: 0.05, green: 0.05, blue: 0.06, alpha: 1)
            for stroke in visible {
                let outline = PerfectFreehand.outline(
                    for: stroke.penStyle,
                    points: stroke.worldPoints,
                    width: max(stroke.strokeWidth, 2.5),
                    isComplete: true
                )
                guard outline.count >= 3 else { continue }
                context.beginPath()
                context.move(to: CGPoint(x: outline[0].x, y: outline[0].y))
                for point in outline.dropFirst() {
                    context.addLine(to: CGPoint(x: point.x, y: point.y))
                }
                context.closePath()
                context.fillPath()
            }
            return context.makeImage()
        }

        guard let image = rendered else { return [] }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }

        let observations = request.results ?? []
        var blocks: [RecognizedTextBlock] = []
        blocks.reserveCapacity(observations.count)
        for observation in observations {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let box = observation.boundingBox
            let worldX = padded.minX + Double(box.minX) * padded.width
            let worldY = padded.minY + Double(1.0 - box.maxY) * padded.height
            let worldWidth = Double(box.width) * padded.width
            let worldHeight = Double(box.height) * padded.height
            blocks.append(
                RecognizedTextBlock(
                    text: text,
                    boundingBox: Rect2D(
                        x: worldX,
                        y: worldY,
                        width: worldWidth,
                        height: worldHeight
                    ),
                    confidence: candidate.confidence
                )
            )
        }
        return blocks
    }

    /// Joins recognized blocks into readable lines sorted top-to-bottom.
    nonisolated static func combinedText(from blocks: [RecognizedTextBlock]) -> String {
        guard !blocks.isEmpty else { return "" }
        var lines: [[RecognizedTextBlock]] = []
        let sorted = blocks.sorted { lhs, rhs in
            let lhsMid = lhs.boundingBox.midY
            let rhsMid = rhs.boundingBox.midY
            let tolerance = max(min(lhs.boundingBox.height, rhs.boundingBox.height) * 0.6, 6)
            if abs(lhsMid - rhsMid) <= tolerance {
                return lhs.boundingBox.minX < rhs.boundingBox.minX
            }
            return lhsMid < rhsMid
        }
        for block in sorted {
            if let last = lines.last, let reference = last.first {
                let tolerance = max(min(reference.boundingBox.height, block.boundingBox.height) * 0.6, 6)
                if abs(reference.boundingBox.midY - block.boundingBox.midY) <= tolerance {
                    lines[lines.count - 1].append(block)
                    continue
                }
            }
            lines.append([block])
        }
        return lines
            .map { line in
                line.sorted { $0.boundingBox.minX < $1.boundingBox.minX }
                    .map(\.text)
                    .joined(separator: " ")
            }
            .joined(separator: "\n")
    }
}
