import Foundation
import UIKit
import CoreGraphics
import InkCore

/// Vector PDF export for entire Notebooks (PDF page backgrounds, vector ink,
/// shapes, arrows, text annotations and paper template pages) plus single-page
/// `.excalidraw` export.
@MainActor
enum PDFExporter {

    static func exportNotebookPDF(
        notebook: NotebookDocument,
        packageURL: URL? = nil,
        pageFiles: [String: [String: ExcalidrawEmbeddedFile]] = [:],
        pdfReferences: [String: PDFPageReference] = [:]
    ) -> Data? {
        guard !notebook.pages.isEmpty else { return nil }

        var pdfDataByHash: [String: Data] = [:]
        if let packageURL {
            for page in notebook.pages {
                let reference = pdfReferences[page.id]
                    ?? page.pdfAssetHash.map {
                        PDFPageReference(
                            assetHash: $0,
                            pageIndex: 0,
                            width: page.width,
                            height: page.height
                        )
                    }
                guard let reference else { continue }
                if pdfDataByHash[reference.assetHash] == nil {
                    let assetURL = InkbookPackageCodec.assetURL(
                        in: packageURL,
                        hash: reference.assetHash,
                        fileExtension: "pdf"
                    )
                    if let data = try? Data(contentsOf: assetURL) {
                        pdfDataByHash[reference.assetHash] = data
                    }
                }
            }
        }

        let firstPage = notebook.pages[0]
        let initialBounds = CGRect(
            x: 0,
            y: 0,
            width: max(firstPage.width, 1),
            height: max(firstPage.height, 1)
        )
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [
            kCGPDFContextTitle as String: notebook.title,
            kCGPDFContextCreator as String: "InkDraw",
        ]
        let renderer = UIGraphicsPDFRenderer(bounds: initialBounds, format: format)

        return renderer.pdfData { context in
            for page in notebook.pages {
                let pageBounds = CGRect(
                    x: 0,
                    y: 0,
                    width: max(page.width, 1),
                    height: max(page.height, 1)
                )
                context.beginPage(withBounds: pageBounds, pageInfo: [:])
                drawPage(
                    page,
                    files: pageFiles[page.id] ?? [:],
                    pdfReference: pdfReferences[page.id],
                    pdfDataByHash: pdfDataByHash,
                    context: context.cgContext
                )
            }
        }
    }

    static func exportPageExcalidraw(
        page: NotebookPage,
        title: String,
        files: [String: ExcalidrawEmbeddedFile] = [:]
    ) throws -> Data {
        try InkbookPackageCodec.exportExcalidrawData(
            from: page,
            title: title,
            files: files
        )
    }

    // MARK: - Page drawing

    private static func drawPage(
        _ page: NotebookPage,
        files: [String: ExcalidrawEmbeddedFile],
        pdfReference: PDFPageReference?,
        pdfDataByHash: [String: Data],
        context cg: CGContext
    ) {
        UIGraphicsPushContext(cg)
        defer { UIGraphicsPopContext() }

        cg.saveGState()
        cg.translateBy(x: CGFloat(page.width * 0.5), y: CGFloat(page.height * 0.5))

        let pageRect = Rect2D(
            x: -page.width * 0.5,
            y: -page.height * 0.5,
            width: page.width,
            height: page.height
        )
        drawPaperBackground(page: page, pageRect: pageRect, context: cg)

        let reference = pdfReference
            ?? page.pdfAssetHash.map {
                PDFPageReference(
                    assetHash: $0,
                    pageIndex: 0,
                    width: page.width,
                    height: page.height
                )
            }
        if let reference, let data = pdfDataByHash[reference.assetHash] {
            drawPDFBackground(
                data: data,
                pageIndex: reference.pageIndex,
                pageRect: pageRect,
                context: cg
            )
        }

        CanvasExporter.drawElements(page.elements, files: files, in: cg)
        cg.restoreGState()
    }

    static func drawPaperBackground(
        page: NotebookPage,
        pageRect: Rect2D,
        context cg: CGContext
    ) {
        let palette = MonochromeTheme.paperPalette(theme: page.paperTheme)
        let surface = UIColor(
            red: CGFloat(palette.surface.x),
            green: CGFloat(palette.surface.y),
            blue: CGFloat(palette.surface.z),
            alpha: 1
        )
        let line = UIColor(
            red: CGFloat(palette.line.x),
            green: CGFloat(palette.line.y),
            blue: CGFloat(palette.line.z),
            alpha: CGFloat(palette.line.w)
        )
        let rect = CGRect(
            x: pageRect.minX,
            y: pageRect.minY,
            width: pageRect.width,
            height: pageRect.height
        )
        cg.setFillColor(surface.cgColor)
        cg.fill(rect)

        let spacing = MonochromeTheme.templateSpacing(for: page.template)
        guard spacing > 0 else { return }
        cg.saveGState()
        cg.clip(to: rect)
        cg.setStrokeColor(line.cgColor)
        cg.setFillColor(line.cgColor)
        cg.setLineWidth(1.0)

        let localRect = CGRect(x: 0, y: 0, width: rect.width, height: rect.height)
        switch page.template {
        case .blank:
            break

        case .ruled:
            var y = spacing
            while y < rect.height {
                cg.move(to: CGPoint(x: localRect.minX, y: rect.minY + CGFloat(y)))
                cg.addLine(to: CGPoint(x: localRect.maxX, y: rect.minY + CGFloat(y)))
                y += spacing
            }
            cg.strokePath()

        case .grid:
            var y = spacing
            while y < rect.height {
                cg.move(to: CGPoint(x: localRect.minX, y: rect.minY + CGFloat(y)))
                cg.addLine(to: CGPoint(x: localRect.maxX, y: rect.minY + CGFloat(y)))
                y += spacing
            }
            var x = spacing
            while x < rect.width {
                cg.move(to: CGPoint(x: rect.minX + CGFloat(x), y: localRect.minY))
                cg.addLine(to: CGPoint(x: rect.minX + CGFloat(x), y: localRect.maxY))
                x += spacing
            }
            cg.strokePath()

        case .dotted:
            let radius: CGFloat = 1.2
            var y = spacing
            while y < rect.height {
                var x = spacing
                while x < rect.width {
                    cg.fillEllipse(
                        in: CGRect(
                            x: rect.minX + CGFloat(x) - radius,
                            y: rect.minY + CGFloat(y) - radius,
                            width: radius * 2,
                            height: radius * 2
                        )
                    )
                    x += spacing
                }
                y += spacing
            }

        case .cornell:
            var y = spacing
            while y < rect.height {
                cg.move(to: CGPoint(x: rect.minX, y: rect.minY + CGFloat(y)))
                cg.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + CGFloat(y)))
                y += spacing
            }
            let cueX = rect.width * 0.28
            cg.move(to: CGPoint(x: rect.minX + cueX, y: rect.minY))
            cg.addLine(to: CGPoint(x: rect.minX + cueX, y: rect.maxY))
            let headerY = rect.minY + CGFloat(spacing * 2.5)
            cg.move(to: CGPoint(x: rect.minX, y: headerY))
            cg.addLine(to: CGPoint(x: rect.maxX, y: headerY))
            cg.strokePath()
        }
        cg.restoreGState()
    }

    private static func drawPDFBackground(
        data: Data,
        pageIndex: Int,
        pageRect: Rect2D,
        context cg: CGContext
    ) {
        guard let provider = CGDataProvider(data: data as CFData),
              let document = CGPDFDocument(provider),
              let page = document.page(at: pageIndex + 1)
        else { return }
        let mediaBox = page.getBoxRect(.mediaBox)
        guard mediaBox.width > 0, mediaBox.height > 0 else { return }
        let target = CGRect(
            x: pageRect.minX,
            y: pageRect.minY,
            width: pageRect.width,
            height: pageRect.height
        )
        cg.saveGState()
        cg.clip(to: target)
        cg.setFillColor(UIColor.white.cgColor)
        cg.fill(target)
        cg.translateBy(x: target.minX, y: target.maxY)
        cg.scaleBy(x: target.width / mediaBox.width, y: -target.height / mediaBox.height)
        cg.translateBy(x: -mediaBox.minX, y: -mediaBox.minY)
        cg.drawPDFPage(page)
        cg.restoreGState()
    }
}
