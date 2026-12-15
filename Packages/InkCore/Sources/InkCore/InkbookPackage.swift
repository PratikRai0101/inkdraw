import Foundation
import CryptoKit

// MARK: - Manifest models

/// Reference from a Notebook Page to a page inside a content-addressed PDF
/// asset stored at `assets/<assetHash>.pdf`.
public struct PDFPageReference: Codable, Hashable, Sendable {
    public var assetHash: String
    public var pageIndex: Int
    public var width: Double
    public var height: Double

    public init(assetHash: String, pageIndex: Int, width: Double, height: Double) {
        self.assetHash = assetHash
        self.pageIndex = pageIndex
        self.width = width
        self.height = height
    }
}

/// Per-Page metadata stored in `manifest.json`.
public struct InkbookPageDescriptor: Codable, Hashable, Sendable {
    public var template: PaperTemplate
    public var paperTheme: PaperTheme
    public var width: Double
    public var height: Double
    public var pdf: PDFPageReference?
    public var createdAt: Date
    public var modifiedAt: Date

    public init(
        template: PaperTemplate = .blank,
        paperTheme: PaperTheme = .light,
        width: Double = NotebookPage.defaultWidth,
        height: Double = NotebookPage.defaultHeight,
        pdf: PDFPageReference? = nil,
        createdAt: Date = Date(),
        modifiedAt: Date = Date()
    ) {
        self.template = template
        self.paperTheme = paperTheme
        self.width = width
        self.height = height
        self.pdf = pdf
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
    }
}

/// `manifest.json` of an `.inkbook` directory package (ADR-0006).
public struct InkbookManifest: Codable, Hashable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    public var id: String
    public var title: String
    public var coverStyle: String
    public var pageOrder: [String]
    public var pages: [String: InkbookPageDescriptor]
    public var createdAt: Date
    public var modifiedAt: Date

    public init(
        version: Int = InkbookManifest.currentVersion,
        id: String = UUID().uuidString,
        title: String = "Untitled Notebook",
        coverStyle: String = "monochrome",
        pageOrder: [String] = [],
        pages: [String: InkbookPageDescriptor] = [:],
        createdAt: Date = Date(),
        modifiedAt: Date = Date()
    ) {
        self.version = version
        self.id = id
        self.title = title
        self.coverStyle = coverStyle
        self.pageOrder = pageOrder
        self.pages = pages
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
    }
}

// MARK: - Package model

/// Full in-memory representation of an `.inkbook` package.
public struct InkbookPackage: Equatable, Sendable {
    public var manifest: InkbookManifest
    /// Pages keyed by page id. Order comes from `manifest.pageOrder`.
    public var pages: [String: NotebookPage]
    /// Optional embedded image files per page id (Excalidraw `files` map).
    public var pageFiles: [String: [String: ExcalidrawEmbeddedFile]]

    public init(
        manifest: InkbookManifest,
        pages: [String: NotebookPage],
        pageFiles: [String: [String: ExcalidrawEmbeddedFile]] = [:]
    ) {
        self.manifest = manifest
        self.pages = pages
        self.pageFiles = pageFiles
    }

    public init(
        document: NotebookDocument,
        coverStyle: String = "monochrome",
        pdfReferences: [String: PDFPageReference] = [:],
        pageFiles: [String: [String: ExcalidrawEmbeddedFile]] = [:],
        manifestID: String? = nil
    ) {
        var descriptors: [String: InkbookPageDescriptor] = [:]
        var pageMap: [String: NotebookPage] = [:]
        var order: [String] = []
        for page in document.pages {
            var pdf = pdfReferences[page.id]
            if pdf == nil, let hash = page.pdfAssetHash {
                pdf = PDFPageReference(
                    assetHash: hash,
                    pageIndex: 0,
                    width: page.width,
                    height: page.height
                )
            }
            descriptors[page.id] = InkbookPageDescriptor(
                template: page.template,
                paperTheme: page.paperTheme,
                width: page.width,
                height: page.height,
                pdf: pdf,
                createdAt: page.createdAt,
                modifiedAt: page.modifiedAt
            )
            pageMap[page.id] = page
            if !order.contains(page.id) {
                order.append(page.id)
            }
        }
        let manifest = InkbookManifest(
            id: manifestID ?? document.id,
            title: document.title,
            coverStyle: coverStyle,
            pageOrder: order,
            pages: descriptors,
            createdAt: document.createdAt,
            modifiedAt: document.modifiedAt
        )
        self.manifest = manifest
        self.pages = pageMap
        self.pageFiles = pageFiles
    }

    /// Ordered Notebook Document reconstructed from the manifest page order.
    public var notebookDocument: NotebookDocument {
        var seen = Set<String>()
        var ordered: [NotebookPage] = []
        for id in manifest.pageOrder {
            guard !seen.contains(id), let page = pages[id] else { continue }
            seen.insert(id)
            ordered.append(page)
        }
        for id in pages.keys.sorted() where !seen.contains(id) {
            if let page = pages[id] {
                ordered.append(page)
            }
        }
        return NotebookDocument(
            id: manifest.id,
            title: manifest.title,
            pages: ordered,
            createdAt: manifest.createdAt,
            modifiedAt: manifest.modifiedAt
        )
    }

    /// PDF references keyed by page id.
    public var pdfReferences: [String: PDFPageReference] {
        manifest.pages.compactMapValues(\.pdf)
    }

    public func files(forPageID pageID: String) -> [String: ExcalidrawEmbeddedFile] {
        pageFiles[pageID] ?? [:]
    }

    /// Single-page export to a BoardDocument using the shared Excalidraw schema.
    public func exportBoard(
        pageID: String,
        title: String? = nil,
        usePageFiles: Bool = true
    ) -> BoardDocument? {
        guard let page = pages[pageID] else { return nil }
        return InkbookPackageCodec.exportBoard(
            from: page,
            title: title ?? manifest.title,
            files: usePageFiles ? files(forPageID: pageID) : [:]
        )
    }
}

// MARK: - Codec

public enum InkbookPackageError: Error, LocalizedError, Equatable {
    case missingManifest
    case missingPage(String)
    case invalidManifest(String)
    case invalidPage(String)
    case duplicatePageID(String)

    public var errorDescription: String? {
        switch self {
        case .missingManifest:
            return "Notebook package is missing manifest.json"
        case .missingPage(let id):
            return "Notebook package is missing page \(id)"
        case .invalidManifest(let message):
            return "Invalid notebook manifest: \(message)"
        case .invalidPage(let message):
            return "Invalid notebook page: \(message)"
        case .duplicatePageID(let id):
            return "Duplicate notebook page id: \(id)"
        }
    }
}

/// Incremental `.inkbook` directory package codec (ADR-0006).
///
/// Layout:
/// - `manifest.json`
/// - `pages/<page-uuid>.json` (Element JSON uses `ExcalidrawCodec` schema)
/// - `assets/<sha256>.pdf` and `assets/<sha256>.<ext>` (content-addressed)
public enum InkbookPackageCodec {

    public static let manifestFileName = "manifest.json"
    public static let pagesDirectoryName = "pages"
    public static let assetsDirectoryName = "assets"

    // MARK: Paths

    public static func manifestURL(in packageURL: URL) -> URL {
        packageURL.appendingPathComponent(manifestFileName, isDirectory: false)
    }

    public static func pagesDirectory(in packageURL: URL) -> URL {
        packageURL.appendingPathComponent(pagesDirectoryName, isDirectory: true)
    }

    public static func assetsDirectory(in packageURL: URL) -> URL {
        packageURL.appendingPathComponent(assetsDirectoryName, isDirectory: true)
    }

    public static func pageFileURL(in packageURL: URL, pageID: String) -> URL {
        pagesDirectory(in: packageURL).appendingPathComponent("\(pageID).json", isDirectory: false)
    }

    public static func assetURL(
        in packageURL: URL,
        hash: String,
        fileExtension: String
    ) -> URL {
        assetsDirectory(in: packageURL)
            .appendingPathComponent(assetFileName(hash: hash, fileExtension: fileExtension))
    }

    private static func assetFileName(hash: String, fileExtension: String) -> String {
        let normalized = fileExtension
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            .lowercased()
        return normalized.isEmpty ? hash : "\(hash).\(normalized)"
    }

    // MARK: Load

    public static func load(from packageURL: URL) throws -> InkbookPackage {
        let manifestURL = manifestURL(in: packageURL)
        guard FileManager.default.fileExists(atPath: manifestURL.path) else {
            throw InkbookPackageError.missingManifest
        }
        let manifestData: Data
        do {
            manifestData = try Data(contentsOf: manifestURL)
        } catch {
            throw InkbookPackageError.invalidManifest("Could not read manifest.json")
        }
        let decodedManifest: InkbookManifest
        do {
            decodedManifest = try JSONDecoder().decode(InkbookManifest.self, from: manifestData)
        } catch {
            throw InkbookPackageError.invalidManifest("Could not decode manifest.json")
        }

        var manifest = decodedManifest
        var order: [String] = []
        var seen = Set<String>()
        for id in manifest.pageOrder where !seen.contains(id) {
            order.append(id)
            seen.insert(id)
        }
        for id in manifest.pages.keys.sorted() where !seen.contains(id) {
            order.append(id)
            seen.insert(id)
        }
        manifest.pageOrder = order

        var pages: [String: NotebookPage] = [:]
        var pageFiles: [String: [String: ExcalidrawEmbeddedFile]] = [:]

        for pageID in order {
            guard let descriptor = manifest.pages[pageID] else {
                throw InkbookPackageError.invalidManifest("Missing descriptor for page \(pageID)")
            }
            guard pageID.contains("/") == false, pageID != "..", !pageID.isEmpty else {
                throw InkbookPackageError.invalidPage("Invalid page id \(pageID)")
            }
            let fileURL = pageFileURL(in: packageURL, pageID: pageID)
            guard FileManager.default.fileExists(atPath: fileURL.path) else {
                throw InkbookPackageError.missingPage(pageID)
            }
            let data: Data
            do {
                data = try Data(contentsOf: fileURL)
            } catch {
                throw InkbookPackageError.invalidPage("Could not read page \(pageID)")
            }
            let decoded = try decodePageData(data)
            let page = NotebookPage(
                id: pageID,
                template: descriptor.template,
                paperTheme: descriptor.paperTheme,
                width: descriptor.width,
                height: descriptor.height,
                elements: decoded.elements,
                pdfAssetHash: descriptor.pdf?.assetHash,
                createdAt: descriptor.createdAt,
                modifiedAt: descriptor.modifiedAt
            )
            pages[pageID] = page
            if !decoded.files.isEmpty {
                pageFiles[pageID] = decoded.files
            }
        }

        return InkbookPackage(manifest: manifest, pages: pages, pageFiles: pageFiles)
    }

    // MARK: Save (incremental dirty-only)

    /// Writes the manifest and ONLY the dirty (or not-yet-persisted) Page JSON
    /// files using atomic temp-file swaps. Unmodified Page JSONs and all
    /// content-addressed assets are never touched.
    public static func save(
        _ package: InkbookPackage,
        to packageURL: URL,
        dirtyPageIDs: Set<String> = [],
        modifiedAt: Date = Date()
    ) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: packageURL, withIntermediateDirectories: true)
        let pagesDir = pagesDirectory(in: packageURL)
        try fileManager.createDirectory(at: pagesDir, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: assetsDirectory(in: packageURL), withIntermediateDirectories: true)

        var manifest = package.manifest
        var order: [String] = []
        var seen = Set<String>()
        for id in manifest.pageOrder where package.pages[id] != nil && !seen.contains(id) {
            order.append(id)
            seen.insert(id)
        }
        for id in package.pages.keys.sorted() where !seen.contains(id) {
            order.append(id)
            seen.insert(id)
        }
        manifest.pageOrder = order

        var descriptors: [String: InkbookPageDescriptor] = [:]
        for id in order {
            guard let page = package.pages[id] else { continue }
            let previous = manifest.pages[id]
            var pdf: PDFPageReference?
            if let hash = page.pdfAssetHash {
                if let existing = previous?.pdf, existing.assetHash == hash {
                    pdf = PDFPageReference(
                        assetHash: hash,
                        pageIndex: existing.pageIndex,
                        width: page.width,
                        height: page.height
                    )
                } else {
                    pdf = PDFPageReference(
                        assetHash: hash,
                        pageIndex: 0,
                        width: page.width,
                        height: page.height
                    )
                }
            }
            let isDirty = dirtyPageIDs.contains(id)
            descriptors[id] = InkbookPageDescriptor(
                template: page.template,
                paperTheme: page.paperTheme,
                width: page.width,
                height: page.height,
                pdf: pdf,
                createdAt: previous?.createdAt ?? page.createdAt,
                modifiedAt: isDirty ? modifiedAt : (previous?.modifiedAt ?? page.modifiedAt)
            )
        }
        manifest.pages = descriptors
        manifest.modifiedAt = modifiedAt

        // Dirty-only Page JSON writes. New pages are always written on first
        // save so a package is never saved with missing page files.
        for id in order {
            guard let page = package.pages[id] else { continue }
            let pageURL = pageFileURL(in: packageURL, pageID: id)
            let isDirty = dirtyPageIDs.contains(id)
            let exists = fileManager.fileExists(atPath: pageURL.path)
            guard isDirty || !exists else { continue }
            guard !id.contains("/"), id != "..", !id.isEmpty else {
                throw InkbookPackageError.invalidPage("Invalid page id \(id)")
            }
            let files = package.pageFiles[id] ?? [:]
            let data = try encodePageData(elements: page.elements, files: files)
            try atomicWrite(data, to: pageURL)
        }

        // Remove page files for pages deleted from the package.
        let validNames = Set(order.map { "\($0).json" })
        if let contents = try? fileManager.contentsOfDirectory(atPath: pagesDir.path) {
            for name in contents where name.hasSuffix(".json") && !validNames.contains(name) {
                try? fileManager.removeItem(at: pagesDir.appendingPathComponent(name))
            }
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes, .prettyPrinted]
        let manifestData = try encoder.encode(manifest)
        try atomicWrite(manifestData, to: manifestURL(in: packageURL))
    }

    // MARK: Assets

    /// Content-addresses `data` under `assets/<sha256>.<ext>` and returns the
    /// lowercase SHA-256 hex digest. Existing assets are deduplicated untouched.
    @discardableResult
    public static func importAsset(
        data: Data,
        fileExtension: String,
        into packageURL: URL
    ) throws -> String {
        let hash = sha256Hex(data)
        let assetsDir = assetsDirectory(in: packageURL)
        try FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)
        let destination = assetsDir.appendingPathComponent(
            assetFileName(hash: hash, fileExtension: fileExtension),
            isDirectory: false
        )
        if !FileManager.default.fileExists(atPath: destination.path) {
            try atomicWrite(data, to: destination)
        }
        return hash
    }

    public static func sha256Hex(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Single-page export

    public static func exportBoard(
        from page: NotebookPage,
        title: String? = nil,
        files: [String: ExcalidrawEmbeddedFile] = [:]
    ) -> BoardDocument {
        BoardDocument(
            id: page.id,
            title: title ?? "Untitled Board",
            elements: page.elements,
            appState: [:],
            files: files,
            source: ExcalidrawCodec.defaultSource,
            extraFields: [:],
            createdAt: page.createdAt,
            modifiedAt: page.modifiedAt
        )
    }

    public static func exportExcalidrawData(
        from page: NotebookPage,
        title: String? = nil,
        files: [String: ExcalidrawEmbeddedFile] = [:],
        prettyPrinted: Bool = true
    ) throws -> Data {
        try ExcalidrawCodec.encode(
            exportBoard(from: page, title: title, files: files),
            prettyPrinted: prettyPrinted
        )
    }

    // MARK: Page JSON (shared Excalidraw Element schema)

    private static func encodePageData(
        elements: [CanvasElement],
        files: [String: ExcalidrawEmbeddedFile]
    ) throws -> Data {
        let board = BoardDocument(elements: elements, files: files)
        let encoded = ExcalidrawCodec.encodeJSONObject(board)
        let root: [String: JSONValue] = [
            "type": .string("inkbook-page"),
            "version": .number(1),
            "elements": encoded["elements"] ?? .array([]),
            "files": encoded["files"] ?? .object([:]),
        ]
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes, .prettyPrinted]
        return try encoder.encode(JSONValue.object(root))
    }

    private static func decodePageData(
        _ data: Data
    ) throws -> (elements: [CanvasElement], files: [String: ExcalidrawEmbeddedFile]) {
        let value: JSONValue
        do {
            value = try JSONDecoder().decode(JSONValue.self, from: data)
        } catch {
            throw InkbookPackageError.invalidPage("Could not parse page JSON")
        }
        guard let root = value.objectValue,
              let elements = root["elements"]?.arrayValue
        else {
            throw InkbookPackageError.invalidPage("Missing elements array")
        }
        let synthetic: [String: JSONValue] = [
            "type": .string("excalidraw"),
            "version": .number(2),
            "elements": .array(elements),
            "files": root["files"] ?? .object([:]),
        ]
        let syntheticData = try JSONEncoder().encode(JSONValue.object(synthetic))
        do {
            let board = try ExcalidrawCodec.decode(syntheticData)
            return (board.elements, board.files)
        } catch {
            throw InkbookPackageError.invalidPage("Could not decode page Elements")
        }
    }

    // MARK: Atomic writes

    static func atomicWrite(_ data: Data, to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let tempURL = directory.appendingPathComponent(
            ".\(url.lastPathComponent).\(UUID().uuidString).tmp"
        )
        try data.write(to: tempURL, options: .atomic)
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: tempURL)
            } else {
                try FileManager.default.moveItem(at: tempURL, to: url)
            }
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            throw error
        }
    }
}
