import XCTest
@testable import InkCore

final class InkbookPackageTests: XCTestCase {

    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("InkbookPackageTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
    }

    // MARK: - Fixtures

    private func makeStroke(id: String, color: String = "#1971c2") -> StrokeElement {
        StrokeElement(
            id: id,
            points: [
                StrokePoint(x: 40, y: 60, pressure: 0.4),
                StrokePoint(x: 90, y: 110, pressure: 0.8),
                StrokePoint(x: 160, y: 90, pressure: 0.6),
            ],
            penStyle: .fountain,
            strokeColor: color,
            strokeWidth: 5,
            opacity: 1,
            seed: 77,
            customData: ["inkDraw": ["penStyle": .string("fountain")], "note": .string("keep")],
            version: 3,
            versionNonce: 42,
            updated: 1_700_000_000_000
        )
    }

    private func makeNotebook(pdfHash: String) -> (NotebookDocument, [String: PDFPageReference]) {
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        let shape = ShapeElement(
            id: "shape-1",
            x: 120,
            y: 180,
            width: 220,
            height: 120,
            strokeColor: "#e03131",
            backgroundColor: "#ffc9c9",
            roughness: 1,
            seed: 21,
            shapeKind: .rectangle,
            fillStyle: .solid,
            strokeStyle: .solid,
            roundness: .adaptive,
            boundElements: [BoundElementRef(id: "text-1", type: .text)]
        )
        let text = TextElement(
            id: "text-1",
            x: 160,
            y: 220,
            width: 140,
            height: 32,
            strokeColor: "#1e1e1e",
            text: "Notebook Page",
            fontSize: 20,
            fontFamily: .handDrawn,
            textAlign: .center,
            verticalAlign: .middle,
            containerId: "shape-1"
        )
        let arrow = ArrowElement(
            id: "arrow-1",
            x: 340,
            y: 240,
            width: 180,
            height: 20,
            strokeColor: "#2f9e44",
            roughness: 1,
            seed: 33,
            points: [Point2D(x: 0, y: 0), Point2D(x: 180, y: 20)],
            startBinding: ArrowBinding(elementId: "shape-1", focus: 0.25, gap: 4),
            endBinding: nil,
            arrowheadEndStyle: .triangle
        )
        let image = ImageElement(
            id: "image-1",
            x: 40,
            y: 360,
            width: 120,
            height: 80,
            fileId: "file-1",
            mimeType: "image/png",
            naturalWidth: 120,
            naturalHeight: 80
        )

        let page1 = NotebookPage(
            id: "page-1",
            template: .ruled,
            paperTheme: .light,
            width: NotebookPage.defaultWidth,
            height: NotebookPage.defaultHeight,
            elements: [
                .stroke(makeStroke(id: "stroke-1")),
                .shape(shape),
                .text(text),
                .arrow(arrow),
                .image(image),
            ],
            createdAt: baseDate,
            modifiedAt: baseDate
        )
        let page2 = NotebookPage(
            id: "page-2",
            template: .blank,
            paperTheme: .light,
            width: 612,
            height: 792,
            elements: [
                .text(TextElement(
                    id: "pdf-annotation-1",
                    x: 80,
                    y: 120,
                    width: 180,
                    height: 28,
                    strokeColor: "#1e1e1e",
                    text: "Marginalia",
                    fontSize: 18
                )),
            ],
            pdfAssetHash: pdfHash,
            createdAt: baseDate,
            modifiedAt: baseDate
        )
        let page3 = NotebookPage(
            id: "page-3",
            template: .grid,
            paperTheme: .cream,
            width: NotebookPage.defaultWidth,
            height: NotebookPage.defaultHeight,
            elements: [
                .stroke(makeStroke(id: "stroke-3", color: "#e03131")),
            ],
            createdAt: baseDate,
            modifiedAt: baseDate
        )
        let document = NotebookDocument(
            id: "notebook-1",
            title: "Physics Notes",
            pages: [page1, page2, page3],
            createdAt: baseDate,
            modifiedAt: baseDate
        )
        let refs: [String: PDFPageReference] = [
            page2.id: PDFPageReference(
                assetHash: pdfHash,
                pageIndex: 2,
                width: 612,
                height: 792
            ),
        ]
        return (document, refs)
    }

    private func modificationDate(of url: URL) throws -> Date {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return try XCTUnwrap(attributes[.modificationDate] as? Date)
    }

    private func setModificationDate(_ date: Date, of url: URL) throws {
        try FileManager.default.setAttributes(
            [.modificationDate: date],
            ofItemAtPath: url.path
        )
    }

    // MARK: - Tests

    func testContentAddressedAssetImportDeduplicates() throws {
        let packageURL = tempRoot.appendingPathComponent("Assets.inkbook", isDirectory: true)
        let pdfData = Data("%PDF-1.4 fake pdf bytes for hashing".utf8)

        let hash1 = try InkbookPackageCodec.importAsset(data: pdfData, fileExtension: "pdf", into: packageURL)
        let expectedHash = InkbookPackageCodec.sha256Hex(pdfData)
        XCTAssertEqual(hash1, expectedHash)
        XCTAssertEqual(hash1.count, 64)

        let assetURL = InkbookPackageCodec.assetURL(in: packageURL, hash: hash1, fileExtension: "pdf")
        XCTAssertEqual(assetURL.lastPathComponent, "\(expectedHash).pdf")
        XCTAssertTrue(FileManager.default.fileExists(atPath: assetURL.path))
        XCTAssertEqual(try Data(contentsOf: assetURL), pdfData)

        let oldDate = Date(timeIntervalSince1970: 1_600_000_000)
        try setModificationDate(oldDate, of: assetURL)

        // Re-importing identical bytes returns the same hash and does not rewrite.
        let hash2 = try InkbookPackageCodec.importAsset(data: pdfData, fileExtension: ".PDF", into: packageURL)
        XCTAssertEqual(hash2, hash1)
        XCTAssertEqual(try modificationDate(of: assetURL), oldDate)

        // Different bytes produce a distinct content-addressed asset.
        let otherData = Data("%PDF-1.4 different bytes".utf8)
        let hash3 = try InkbookPackageCodec.importAsset(data: otherData, fileExtension: "pdf", into: packageURL)
        XCTAssertNotEqual(hash3, hash1)
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: InkbookPackageCodec.assetURL(in: packageURL, hash: hash3, fileExtension: "pdf").path
            )
        )
    }

    func testMultiPagePDFNotebookSaveIncrementalSaveAndReload() throws {
        let packageURL = tempRoot.appendingPathComponent("Physics.inkbook", isDirectory: true)
        let pdfData = Data("%PDF-1.4 page one content payload".utf8)

        // Content-address the PDF asset first.
        let pdfHash = try InkbookPackageCodec.importAsset(
            data: pdfData,
            fileExtension: "pdf",
            into: packageURL
        )
        let pdfAssetURL = InkbookPackageCodec.assetURL(in: packageURL, hash: pdfHash, fileExtension: "pdf")

        let (document, refs) = makeNotebook(pdfHash: pdfHash)
        let initialPackage = InkbookPackage(
            document: document,
            coverStyle: "linen",
            pdfReferences: refs,
            pageFiles: ["page-1": document.pages[0].elements.isEmpty ? [:] : [
                "file-1": ExcalidrawEmbeddedFile(
                    id: "file-1",
                    mimeType: "image/png",
                    dataURL: "data:image/png;base64,iVBORw0KGgo=",
                    created: 100,
                    lastRetrieved: 200
                ),
            ]],
            manifestID: document.id
        )

        let initialSaveDate = Date(timeIntervalSince1970: 1_700_000_100)
        try InkbookPackageCodec.save(
            initialPackage,
            to: packageURL,
            dirtyPageIDs: Set(document.pages.map(\.id)),
            modifiedAt: initialSaveDate
        )

        // Package directory structure exists.
        let manifestURL = InkbookPackageCodec.manifestURL(in: packageURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: manifestURL.path))
        let page1URL = InkbookPackageCodec.pageFileURL(in: packageURL, pageID: "page-1")
        let page2URL = InkbookPackageCodec.pageFileURL(in: packageURL, pageID: "page-2")
        let page3URL = InkbookPackageCodec.pageFileURL(in: packageURL, pageID: "page-3")
        for url in [page1URL, page2URL, page3URL] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "Missing \(url.lastPathComponent)")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: pdfAssetURL.path))

        // Page JSON uses the Excalidraw Element schema.
        let page1Root = try JSONDecoder().decode(
            JSONValue.self,
            from: try Data(contentsOf: page1URL)
        ).objectValue!
        let page1Elements = try XCTUnwrap(page1Root["elements"]?.arrayValue)
        XCTAssertEqual(page1Elements.count, 5)
        XCTAssertEqual(page1Elements[0]["type"]?.stringValue, "freedraw")
        XCTAssertEqual(page1Elements[1]["type"]?.stringValue, "rectangle")
        XCTAssertEqual(page1Elements[2]["type"]?.stringValue, "text")
        XCTAssertEqual(page1Elements[3]["type"]?.stringValue, "arrow")
        XCTAssertEqual(page1Elements[4]["type"]?.stringValue, "image")
        XCTAssertEqual(page1Root["files"]?["file-1"]?["mimeType"]?.stringValue, "image/png")

        // Initial reload round-trips identically.
        let loadedInitial = try InkbookPackageCodec.load(from: packageURL)
        XCTAssertEqual(loadedInitial.manifest.title, "Physics Notes")
        XCTAssertEqual(loadedInitial.manifest.coverStyle, "linen")
        XCTAssertEqual(loadedInitial.manifest.pageOrder, ["page-1", "page-2", "page-3"])
        XCTAssertEqual(loadedInitial.manifest.pages["page-2"]?.pdf?.pageIndex, 2)
        XCTAssertEqual(loadedInitial.manifest.pages["page-2"]?.pdf?.assetHash, pdfHash)
        XCTAssertEqual(loadedInitial.manifest.pages["page-2"]?.pdf?.width, 612)
        XCTAssertEqual(loadedInitial.notebookDocument.pages.map(\.id), ["page-1", "page-2", "page-3"])
        XCTAssertEqual(loadedInitial.pages["page-1"]?.elements, document.pages[0].elements)
        XCTAssertEqual(loadedInitial.pages["page-2"]?.elements, document.pages[1].elements)
        XCTAssertEqual(loadedInitial.pages["page-3"]?.elements, document.pages[2].elements)
        XCTAssertEqual(loadedInitial.pages["page-1"]?.template, .ruled)
        XCTAssertEqual(loadedInitial.pages["page-3"]?.paperTheme, .cream)
        XCTAssertEqual(loadedInitial.pages["page-2"]?.pdfAssetHash, pdfHash)
        XCTAssertEqual(loadedInitial.files(forPageID: "page-1")["file-1"]?.dataURL, "data:image/png;base64,iVBORw0KGgo=")

        // Stamp old modification dates on everything that must remain untouched.
        let untouchedDate = Date(timeIntervalSince1970: 1_600_000_000)
        try setModificationDate(untouchedDate, of: page1URL)
        try setModificationDate(untouchedDate, of: page3URL)
        try setModificationDate(untouchedDate, of: pdfAssetURL)
        let manifestDateBefore = try modificationDate(of: manifestURL)
        let page1DataBefore = try Data(contentsOf: page1URL)
        let page3DataBefore = try Data(contentsOf: page3URL)
        let pdfDataBefore = try Data(contentsOf: pdfAssetURL)

        // Mutate ONLY page-2 and perform an incremental save.
        var mutatedPackage = loadedInitial
        var page2 = try XCTUnwrap(mutatedPackage.pages["page-2"])
        page2.elements.append(.shape(ShapeElement(
            id: "pdf-highlight-box",
            x: 120,
            y: 300,
            width: 180,
            height: 40,
            strokeColor: "#f08c00",
            backgroundColor: "transparent",
            roughness: 0,
            seed: 99,
            shapeKind: .rectangle,
            fillStyle: .solid
        )))
        mutatedPackage.pages["page-2"] = page2

        let incrementalDate = Date(timeIntervalSince1970: 1_700_000_500)
        try InkbookPackageCodec.save(
            mutatedPackage,
            to: packageURL,
            dirtyPageIDs: ["page-2"],
            modifiedAt: incrementalDate
        )

        // ONLY page-2 JSON was rewritten.
        XCTAssertGreaterThan(try modificationDate(of: page2URL), untouchedDate)
        XCTAssertEqual(try modificationDate(of: page1URL), untouchedDate)
        XCTAssertEqual(try modificationDate(of: page3URL), untouchedDate)
        XCTAssertEqual(try modificationDate(of: pdfAssetURL), untouchedDate)
        XCTAssertEqual(try Data(contentsOf: page1URL), page1DataBefore)
        XCTAssertEqual(try Data(contentsOf: page3URL), page3DataBefore)
        XCTAssertEqual(try Data(contentsOf: pdfAssetURL), pdfDataBefore)
        XCTAssertTrue(FileManager.default.fileExists(atPath: pdfAssetURL.path))

        // Manifest was rewritten with preserved PDF descriptor & new timestamp.
        XCTAssertNotEqual(try modificationDate(of: manifestURL), manifestDateBefore)
        let manifestAfterIncremental = try JSONDecoder().decode(
            InkbookManifest.self,
            from: try Data(contentsOf: manifestURL)
        )
        XCTAssertEqual(manifestAfterIncremental.modifiedAt, incrementalDate)
        XCTAssertEqual(manifestAfterIncremental.pages["page-2"]?.pdf?.pageIndex, 2)
        XCTAssertEqual(manifestAfterIncremental.pages["page-2"]?.modifiedAt, incrementalDate)
        XCTAssertEqual(manifestAfterIncremental.pages["page-1"]?.modifiedAt, loadedInitial.manifest.pages["page-1"]?.modifiedAt)

        // Full reload matches the mutated in-memory package identically.
        let reloaded = try InkbookPackageCodec.load(from: packageURL)
        XCTAssertEqual(reloaded.notebookDocument.pages.map(\.id), ["page-1", "page-2", "page-3"])
        XCTAssertEqual(reloaded.pages["page-1"]?.elements, loadedInitial.pages["page-1"]?.elements)
        XCTAssertEqual(reloaded.pages["page-2"]?.elements.count, 2)
        XCTAssertEqual(reloaded.pages["page-2"]?.elements.last?.id, "pdf-highlight-box")
        XCTAssertEqual(reloaded.pages["page-2"]?.elements, page2.elements)
        XCTAssertEqual(reloaded.pages["page-3"]?.elements, loadedInitial.pages["page-3"]?.elements)
        XCTAssertEqual(reloaded.manifest.pages["page-2"]?.pdf?.pageIndex, 2)
        XCTAssertEqual(reloaded.files(forPageID: "page-1"), loadedInitial.files(forPageID: "page-1"))

        // Second round-trip is byte-stable semantically.
        let secondPackageURL = tempRoot.appendingPathComponent("PhysicsCopy.inkbook", isDirectory: true)
        try InkbookPackageCodec.save(
            reloaded,
            to: secondPackageURL,
            dirtyPageIDs: [],
            modifiedAt: incrementalDate
        )
        let reloadedAgain = try InkbookPackageCodec.load(from: secondPackageURL)
        XCTAssertEqual(reloadedAgain.pages, reloaded.pages)
        XCTAssertEqual(reloadedAgain.manifest.pageOrder, reloaded.manifest.pageOrder)
        XCTAssertEqual(reloadedAgain.manifest.pages["page-2"]?.pdf, reloaded.manifest.pages["page-2"]?.pdf)
    }

    func testSinglePageExportToExcalidrawBoard() throws {
        let packageURL = tempRoot.appendingPathComponent("Export.inkbook", isDirectory: true)
        let pdfHash = try InkbookPackageCodec.importAsset(
            data: Data("%PDF-1.4 export test".utf8),
            fileExtension: "pdf",
            into: packageURL
        )
        let (document, refs) = makeNotebook(pdfHash: pdfHash)
        let package = InkbookPackage(
            document: document,
            pdfReferences: refs,
            pageFiles: ["page-1": [
                "file-1": ExcalidrawEmbeddedFile(
                    id: "file-1",
                    mimeType: "image/png",
                    dataURL: "data:image/png;base64,iVBORw0KGgo="
                ),
            ]],
            manifestID: document.id
        )
        try InkbookPackageCodec.save(package, to: packageURL, dirtyPageIDs: [])

        let loaded = try InkbookPackageCodec.load(from: packageURL)
        let page1 = try XCTUnwrap(loaded.pages["page-1"])
        let board = try XCTUnwrap(loaded.exportBoard(pageID: "page-1", title: "Exported Page"))
        XCTAssertEqual(board.title, "Exported Page")
        XCTAssertEqual(board.elements, page1.elements)
        XCTAssertEqual(board.files["file-1"]?.mimeType, "image/png")

        let data = try InkbookPackageCodec.exportExcalidrawData(
            from: page1,
            title: "Exported Page",
            files: loaded.files(forPageID: "page-1")
        )
        let root = try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: data).objectValue)
        XCTAssertEqual(root["type"]?.stringValue, "excalidraw")
        XCTAssertEqual(root["version"]?.numberValue, 2)
        XCTAssertEqual(root["elements"]?.arrayValue?.count, page1.elements.count)

        let decoded = try ExcalidrawCodec.decode(data)
        XCTAssertEqual(decoded.elements.count, page1.elements.count)
        XCTAssertEqual(decoded.files["file-1"]?.dataURL, "data:image/png;base64,iVBORw0KGgo=")
        XCTAssertEqual(decoded.elements[1].id, "shape-1")
        XCTAssertEqual(decoded.elements[3].id, "arrow-1")
    }

    func testMissingManifestOrPageThrows() throws {
        let empty = tempRoot.appendingPathComponent("Empty.inkbook", isDirectory: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        XCTAssertThrowsError(try InkbookPackageCodec.load(from: empty)) { error in
            XCTAssertEqual(error as? InkbookPackageError, .missingManifest)
        }

        let packageURL = tempRoot.appendingPathComponent("MissingPage.inkbook", isDirectory: true)
        let (document, refs) = makeNotebook(pdfHash: "hash")
        let package = InkbookPackage(document: document, pdfReferences: refs, manifestID: document.id)
        try InkbookPackageCodec.save(package, to: packageURL, dirtyPageIDs: [])
        try FileManager.default.removeItem(
            at: InkbookPackageCodec.pageFileURL(in: packageURL, pageID: "page-2")
        )
        XCTAssertThrowsError(try InkbookPackageCodec.load(from: packageURL)) { error in
            XCTAssertEqual(error as? InkbookPackageError, .missingPage("page-2"))
        }
    }
}
