import Foundation
import UIKit
import CoreGraphics
import InkCore

/// Sendable document snapshot used to render cached library thumbnails.
enum ThumbnailSource: Sendable {
    case board(BoardDocument)
    case notebook(InkbookPackage, packageURL: URL)
}

/// Renders light, monochrome document thumbnails with CoreGraphics/UIKit and
/// caches them as PNGs through `ThumbnailCache`.
@MainActor
enum DocumentThumbnailRenderer {

    static func render(
        source: ThumbnailSource,
        size: CGSize = CGSize(width: 360, height: 270)
    ) -> UIImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { context in
            let cg = context.cgContext
            UIGraphicsPushContext(cg)
            defer { UIGraphicsPopContext() }
            switch source {
            case .board(let board):
                drawBoard(board, size: size, cg: cg)
            case .notebook(let package, let packageURL):
                drawNotebookFirstPage(package: package, packageURL: packageURL, size: size, cg: cg)
            }
        }
    }

    // MARK: - Board

    private static func drawBoard(_ board: BoardDocument, size: CGSize, cg: CGContext) {
        UIColor(red: 0.980, green: 0.980, blue: 0.973, alpha: 1).setFill()
        cg.fill(CGRect(origin: .zero, size: size))
        // Subtle dot grid matching the Board backdrop.
        cg.setFillColor(UIColor(white: 0.07, alpha: 0.12).cgColor)
        let spacing: CGFloat = 18
        var y: CGFloat = spacing
        while y < size.height {
            var x: CGFloat = spacing
            while x < size.width {
                cg.fillEllipse(in: CGRect(x: x - 1.1, y: y - 1.1, width: 2.2, height: 2.2))
                x += spacing
            }
            y += spacing
        }
        guard let bounds = ElementRemapper.boundingBox(of: board.elements) else { return }
        let transform = fitTransform(
            bounds: bounds.expanded(left: 24, right: 24, top: 24, bottom: 24),
            size: size
        )
        cg.saveGState()
        cg.concatenate(transform)
        CanvasExporter.drawElements(board.elements, files: board.files, in: cg)
        cg.restoreGState()
    }

    // MARK: - Notebook

    private static func drawNotebookFirstPage(
        package: InkbookPackage,
        packageURL: URL,
        size: CGSize,
        cg: CGContext
    ) {
        guard let page = package.notebookDocument.pages.first else {
            UIColor(white: 0.95, alpha: 1).setFill()
            cg.fill(CGRect(origin: .zero, size: size))
            return
        }
        let palette = MonochromeTheme.paperPalette(theme: page.paperTheme)
        let desk = UIColor(
            red: CGFloat(palette.desk.x),
            green: CGFloat(palette.desk.y),
            blue: CGFloat(palette.desk.z),
            alpha: 1
        )
        desk.setFill()
        cg.fill(CGRect(origin: .zero, size: size))

        let pageRect = SearchIndexing.pageWorldRect(for: page)
        let transform = fitTransform(
            bounds: pageRect.expanded(left: 12, right: 12, top: 12, bottom: 12),
            size: size
        )
        cg.saveGState()
        cg.concatenate(transform)

        let pageCGRect = CGRect(
            x: pageRect.minX,
            y: pageRect.minY,
            width: pageRect.width,
            height: pageRect.height
        )
        let shadowRect = pageCGRect.offsetBy(dx: 6, dy: 8)
        cg.setFillColor(UIColor.black.withAlphaComponent(0.10).cgColor)
        cg.fill(shadowRect)

        PDFExporter.drawPaperBackground(page: page, pageRect: pageRect, context: cg)

        // Optional PDF page preview.
        let reference = package.pdfReferences[page.id]
            ?? page.pdfAssetHash.map {
                PDFPageReference(
                    assetHash: $0,
                    pageIndex: 0,
                    width: page.width,
                    height: page.height
                )
            }
        if let hash = page.pdfAssetHash, let reference {
            let assetURL = InkbookPackageCodec.assetURL(in: packageURL, hash: hash, fileExtension: "pdf")
            if let data = try? Data(contentsOf: assetURL),
               let provider = CGDataProvider(data: data as CFData),
               let pdf = CGPDFDocument(provider),
               let pdfPage = pdf.page(at: reference.pageIndex + 1)
            {
                let mediaBox = pdfPage.getBoxRect(.mediaBox)
                if mediaBox.width > 0, mediaBox.height > 0 {
                    cg.saveGState()
                    cg.clip(to: pageCGRect)
                    cg.setFillColor(UIColor.white.cgColor)
                    cg.fill(pageCGRect)
                    cg.translateBy(x: pageCGRect.minX, y: pageCGRect.maxY)
                    cg.scaleBy(
                        x: pageCGRect.width / mediaBox.width,
                        y: -pageCGRect.height / mediaBox.height
                    )
                    cg.translateBy(x: -mediaBox.minX, y: -mediaBox.minY)
                    cg.drawPDFPage(pdfPage)
                    cg.restoreGState()
                }
            }
        }

        cg.saveGState()
        cg.clip(to: pageCGRect)
        CanvasExporter.drawElements(
            page.elements,
            files: package.files(forPageID: page.id),
            in: cg
        )
        cg.restoreGState()
        cg.restoreGState()
    }

    // MARK: - Fit transform

    private static func fitTransform(bounds: Rect2D, size: CGSize) -> CGAffineTransform {
        let width = CGFloat(max(bounds.width, 1))
        let height = CGFloat(max(bounds.height, 1))
        let scale = min(size.width / width, size.height / height)
        let offsetX = (size.width - width * scale) * 0.5 - CGFloat(bounds.minX) * scale
        let offsetY = (size.height - height * scale) * 0.5 - CGFloat(bounds.minY) * scale
        return CGAffineTransform(
            a: scale,
            b: 0,
            c: 0,
            d: scale,
            tx: offsetX,
            ty: offsetY
        )
    }
}
