import Foundation
import SQLite3
import UIKit
import PDFKit
import CryptoKit
import InkCore

// MARK: - Search models

enum SearchSource: String, Codable, Sendable, CaseIterable {
    case title
    case textElement
    case pdfText
    case handwriting
}

struct IndexedEntry: Sendable, Equatable {
    var documentURL: URL
    var pageIndex: Int
    var text: String
    var worldRect: Rect2D
    var source: SearchSource

    init(
        documentURL: URL,
        pageIndex: Int,
        text: String,
        worldRect: Rect2D,
        source: SearchSource
    ) {
        self.documentURL = documentURL
        self.pageIndex = pageIndex
        self.text = text
        self.worldRect = worldRect
        self.source = source
    }
}

struct SearchHit: Identifiable, Equatable, Sendable {
    var id: String
    var documentURL: URL
    var documentTitle: String
    var pageIndex: Int
    var matchText: String
    var worldRect: Rect2D
    var source: SearchSource
}

// MARK: - Local SQLite FTS5 search cache

/// Rebuildable local search cache stored at `Caches/InkDraw/search.sqlite`
/// (ADR-0003). Indexes document titles, typed Text Elements, PDF page text and
/// Vision handwriting OCR runs with page + world-space rectangles.
actor LocalSearchDB {

    private var db: OpaquePointer?
    private let databaseURL: URL
    private let transient: sqlite3_destructor_type = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let directory = caches.appendingPathComponent("InkDraw", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("search.sqlite", isDirectory: false)
        self.databaseURL = url

        var handle: OpaquePointer?
        if sqlite3_open_v2(
            url.path,
            &handle,
            SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX,
            nil
        ) == SQLITE_OK, let handle {
            db = handle
            Self.exec(handle, sql: "PRAGMA journal_mode=WAL;")
            Self.exec(handle, sql: Self.schemaSQL)
        } else {
            if let handle { sqlite3_close(handle) }
            db = nil
        }
    }

    private static let schemaSQL = """
    CREATE TABLE IF NOT EXISTS documents (
        document_url TEXT PRIMARY KEY,
        document_title TEXT NOT NULL,
        kind TEXT NOT NULL,
        modified_at REAL NOT NULL
    );
    CREATE VIRTUAL TABLE IF NOT EXISTS search_index USING fts5(
        document_url UNINDEXED,
        page_index UNINDEXED,
        source UNINDEXED,
        match_text,
        world_x UNINDEXED,
        world_y UNINDEXED,
        world_w UNINDEXED,
        world_h UNINDEXED,
        tokenize = 'unicode61 remove_diacritics 2'
    );
    """

    // MARK: - Public API

    /// Replaces the entries for the given `sources` of a document and updates its
    /// title metadata. Handwriting OCR entries are preserved unless `.handwriting`
    /// is explicitly included in `sources`.
    func replaceDocument(
        url: URL,
        title: String,
        kind: DocumentKind,
        entries: [IndexedEntry],
        sources: Set<SearchSource> = [.title, .textElement, .pdfText]
    ) {
        guard let db else { return }
        let urlString = url.standardizedFileURL.path
        let now = Date().timeIntervalSince1970

        Self.exec(db, sql: "BEGIN IMMEDIATE TRANSACTION;")
        defer { Self.exec(db, sql: "COMMIT;") }

        // Upsert document metadata.
        if let statement = prepare(db, sql: """
        INSERT INTO documents (document_url, document_title, kind, modified_at)
        VALUES (?, ?, ?, ?)
        ON CONFLICT(document_url) DO UPDATE SET
            document_title = excluded.document_title,
            kind = excluded.kind,
            modified_at = excluded.modified_at;
        """) {
            bindText(statement, 1, urlString)
            bindText(statement, 2, title)
            bindText(statement, 3, kind.rawValue)
            sqlite3_bind_double(statement, 4, now)
            sqlite3_step(statement)
            sqlite3_finalize(statement)
        }

        for source in sources {
            deleteEntries(db: db, documentURL: urlString, pageIndex: nil, source: source)
        }

        if sources.contains(.title) {
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                insertEntry(
                    db: db,
                    urlString: urlString,
                    pageIndex: 0,
                    text: trimmed,
                    worldRect: .zero,
                    source: .title
                )
            }
        }

        for entry in entries where sources.contains(entry.source) && entry.source != .title {
            let trimmed = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            insertEntry(
                db: db,
                urlString: urlString,
                pageIndex: entry.pageIndex,
                text: trimmed,
                worldRect: entry.worldRect,
                source: entry.source
            )
        }
    }

    /// Replaces entries for one source on one page (used by Vision OCR runs
    /// without touching typed text, PDF text or titles).
    func replaceSourceEntries(
        documentURL: URL,
        pageIndex: Int,
        source: SearchSource,
        entries: [IndexedEntry]
    ) {
        guard let db else { return }
        let urlString = documentURL.standardizedFileURL.path
        Self.exec(db, sql: "BEGIN IMMEDIATE TRANSACTION;")
        defer { Self.exec(db, sql: "COMMIT;") }
        deleteEntries(db: db, documentURL: urlString, pageIndex: pageIndex, source: source)
        for entry in entries {
            let trimmed = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            insertEntry(
                db: db,
                urlString: urlString,
                pageIndex: pageIndex,
                text: trimmed,
                worldRect: entry.worldRect,
                source: source
            )
        }
    }

    func removeDocument(url: URL) {
        guard let db else { return }
        let urlString = url.standardizedFileURL.path
        Self.exec(db, sql: "BEGIN IMMEDIATE TRANSACTION;")
        defer { Self.exec(db, sql: "COMMIT;") }
        if let statement = prepare(db, sql: "DELETE FROM documents WHERE document_url = ?;") {
            bindText(statement, 1, urlString)
            sqlite3_step(statement)
            sqlite3_finalize(statement)
        }
        if let statement = prepare(db, sql: "DELETE FROM search_index WHERE document_url = ?;") {
            bindText(statement, 1, urlString)
            sqlite3_step(statement)
            sqlite3_finalize(statement)
        }
    }

    func clearAll() {
        guard let db else { return }
        Self.exec(db, sql: "DELETE FROM documents;")
        Self.exec(db, sql: "DELETE FROM search_index;")
    }

    func search(_ rawQuery: String, limit: Int = 60) -> [SearchHit] {
        guard let db else { return [] }
        let tokens = rawQuery
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
            .filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return [] }

        let matchExpression = tokens.map { token -> String in
            let escaped = token.replacingOccurrences(of: "\"", with: "\"\"")
            return "\"\(escaped)\"*"
        }.joined(separator: " AND ")

        let sql = """
        SELECT search_index.rowid,
               search_index.document_url,
               COALESCE(documents.document_title, ''),
               search_index.page_index,
               search_index.source,
               search_index.match_text,
               search_index.world_x,
               search_index.world_y,
               search_index.world_w,
               search_index.world_h
        FROM search_index
        LEFT JOIN documents ON documents.document_url = search_index.document_url
        WHERE search_index MATCH ?
        ORDER BY bm25(search_index), search_index.rowid
        LIMIT ?;
        """
        guard let statement = prepare(db, sql: sql) else { return [] }
        defer { sqlite3_finalize(statement) }
        bindText(statement, 1, matchExpression)
        sqlite3_bind_int(statement, 2, Int32(max(1, min(limit, 500))))

        var hits: [SearchHit] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let rowID = sqlite3_column_int64(statement, 0)
            let urlString = columnText(statement, 1) ?? ""
            let title = columnText(statement, 2) ?? ""
            let pageIndex = Int(sqlite3_column_int(statement, 3))
            let sourceRaw = columnText(statement, 4) ?? SearchSource.textElement.rawValue
            let matchText = columnText(statement, 5) ?? ""
            let worldRect = Rect2D(
                x: sqlite3_column_double(statement, 6),
                y: sqlite3_column_double(statement, 7),
                width: sqlite3_column_double(statement, 8),
                height: sqlite3_column_double(statement, 9)
            )
            let url = URL(fileURLWithPath: urlString)
            hits.append(
                SearchHit(
                    id: "\(urlString)#\(rowID)",
                    documentURL: url,
                    documentTitle: title.isEmpty ? url.deletingPathExtension().lastPathComponent : title,
                    pageIndex: pageIndex,
                    matchText: matchText,
                    worldRect: worldRect,
                    source: SearchSource(rawValue: sourceRaw) ?? .textElement
                )
            )
        }
        return hits
    }

    func allIndexedDocumentURLs() -> [URL] {
        guard let db else { return [] }
        guard let statement = prepare(db, sql: "SELECT document_url FROM documents ORDER BY modified_at DESC;") else {
            return []
        }
        defer { sqlite3_finalize(statement) }
        var urls: [URL] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            if let urlString = columnText(statement, 0) {
                urls.append(URL(fileURLWithPath: urlString))
            }
        }
        return urls
    }

    func entryCount() -> Int {
        guard let db else { return 0 }
        guard let statement = prepare(db, sql: "SELECT COUNT(*) FROM search_index;") else { return 0 }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { return 0 }
        return Int(sqlite3_column_int64(statement, 0))
    }

    // MARK: - SQLite helpers

    private static func exec(_ db: OpaquePointer, sql: String) {
        sqlite3_exec(db, sql, nil, nil, nil)
    }

    private func prepare(_ db: OpaquePointer, sql: String) -> OpaquePointer? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            return nil
        }
        return statement
    }

    private func bindText(_ statement: OpaquePointer, _ index: Int32, _ value: String) {
        sqlite3_bind_text(statement, index, value, -1, transient)
    }

    private func columnText(_ statement: OpaquePointer, _ index: Int32) -> String? {
        guard let pointer = sqlite3_column_text(statement, index) else { return nil }
        return String(cString: pointer)
    }

    private func deleteEntries(
        db: OpaquePointer,
        documentURL: String,
        pageIndex: Int?,
        source: SearchSource
    ) {
        let sql: String
        if pageIndex != nil {
            sql = "DELETE FROM search_index WHERE document_url = ? AND page_index = ? AND source = ?;"
        } else {
            sql = "DELETE FROM search_index WHERE document_url = ? AND source = ?;"
        }
        guard let statement = prepare(db, sql: sql) else { return }
        defer { sqlite3_finalize(statement) }
        bindText(statement, 1, documentURL)
        if let pageIndex {
            sqlite3_bind_int(statement, 2, Int32(pageIndex))
            bindText(statement, 3, source.rawValue)
        } else {
            bindText(statement, 2, source.rawValue)
        }
        sqlite3_step(statement)
    }

    private func insertEntry(
        db: OpaquePointer,
        urlString: String,
        pageIndex: Int,
        text: String,
        worldRect: Rect2D,
        source: SearchSource
    ) {
        let sql = """
        INSERT INTO search_index
            (document_url, page_index, source, match_text, world_x, world_y, world_w, world_h)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?);
        """
        guard let statement = prepare(db, sql: sql) else { return }
        defer { sqlite3_finalize(statement) }
        bindText(statement, 1, urlString)
        sqlite3_bind_int(statement, 2, Int32(pageIndex))
        bindText(statement, 3, source.rawValue)
        bindText(statement, 4, text)
        sqlite3_bind_double(statement, 5, worldRect.x)
        sqlite3_bind_double(statement, 6, worldRect.y)
        sqlite3_bind_double(statement, 7, worldRect.width)
        sqlite3_bind_double(statement, 8, worldRect.height)
        sqlite3_step(statement)
    }
}

// MARK: - Indexing helpers

enum SearchIndexing {

    /// Notebook Pages are bounded rectangles centered on the world origin,
    /// matching `MetalCanvasRenderer`'s background pass.
    static func pageWorldRect(for page: NotebookPage) -> Rect2D {
        Rect2D(
            x: -page.width * 0.5,
            y: -page.height * 0.5,
            width: page.width,
            height: page.height
        )
    }

    static func textEntries(
        elements: [CanvasElement],
        pageIndex: Int,
        documentURL: URL
    ) -> [IndexedEntry] {
        var entries: [IndexedEntry] = []
        for element in elements where !element.isDeleted {
            guard case .text(let text) = element else { continue }
            let trimmed = text.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            entries.append(
                IndexedEntry(
                    documentURL: documentURL,
                    pageIndex: pageIndex,
                    text: trimmed,
                    worldRect: Rect2D(
                        x: text.x,
                        y: text.y,
                        width: max(text.width, 1),
                        height: max(text.height, 1)
                    ),
                    source: .textElement
                )
            )
        }
        return entries
    }

    static func entries(forBoard board: BoardDocument, documentURL: URL) -> [IndexedEntry] {
        textEntries(elements: board.elements, pageIndex: 0, documentURL: documentURL)
    }

    static func entries(
        forNotebook notebook: NotebookDocument,
        documentURL: URL,
        packageURL: URL,
        pdfReferences: [String: PDFPageReference]
    ) -> [IndexedEntry] {
        var entries: [IndexedEntry] = []
        var pdfDocuments: [String: PDFDocument] = [:]
        for (pageIndex, page) in notebook.pages.enumerated() {
            entries.append(contentsOf: textEntries(
                elements: page.elements,
                pageIndex: pageIndex,
                documentURL: documentURL
            ))
            guard let reference = pdfReferences[page.id], let assetHash = page.pdfAssetHash else { continue }
            let pdf: PDFDocument?
            if let cached = pdfDocuments[assetHash] {
                pdf = cached
            } else {
                let assetURL = InkbookPackageCodec.assetURL(in: packageURL, hash: assetHash, fileExtension: "pdf")
                let loaded = PDFDocument(url: assetURL)
                if let loaded {
                    pdfDocuments[assetHash] = loaded
                }
                pdf = loaded
            }
            guard let pdf, let pdfPage = pdf.page(at: reference.pageIndex) else { continue }
            entries.append(contentsOf: pdfTextEntries(
                pdfPage: pdfPage,
                notebookPageIndex: pageIndex,
                page: page,
                documentURL: documentURL
            ))
        }
        return entries
    }

    static func pdfTextEntries(
        pdfPage: PDFPage,
        notebookPageIndex: Int,
        page: NotebookPage,
        documentURL: URL
    ) -> [IndexedEntry] {
        let pdfBounds = pdfPage.bounds(for: .mediaBox)
        let pageRect = pageWorldRect(for: page)
        guard let selection = pdfPage.selection(for: pdfBounds) else { return [] }
        let lines = selection.selectionsByLine()
        var entries: [IndexedEntry] = []
        for line in lines {
            guard let raw = line.string else { continue }
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let lineBounds = line.bounds(for: pdfPage)
            entries.append(
                IndexedEntry(
                    documentURL: documentURL,
                    pageIndex: notebookPageIndex,
                    text: text,
                    worldRect: worldRect(
                        fromPDF: lineBounds,
                        pdfBounds: pdfBounds,
                        pageRect: pageRect
                    ),
                    source: .pdfText
                )
            )
        }
        if entries.isEmpty, let fullText = pdfPage.string?.trimmingCharacters(in: .whitespacesAndNewlines), !fullText.isEmpty {
            entries.append(
                IndexedEntry(
                    documentURL: documentURL,
                    pageIndex: notebookPageIndex,
                    text: fullText,
                    worldRect: pageRect,
                    source: .pdfText
                )
            )
        }
        return entries
    }

    static func worldRect(
        fromPDF rect: CGRect,
        pdfBounds: CGRect,
        pageRect: Rect2D
    ) -> Rect2D {
        let scaleX = pageRect.width / max(Double(pdfBounds.width), 1)
        let scaleY = pageRect.height / max(Double(pdfBounds.height), 1)
        let x = pageRect.minX + (Double(rect.minX) - Double(pdfBounds.minX)) * scaleX
        let y = pageRect.minY + (Double(pdfBounds.maxY) - Double(rect.maxY)) * scaleY
        return Rect2D(
            x: x,
            y: y,
            width: Double(rect.width) * scaleX,
            height: Double(rect.height) * scaleY
        )
    }
}

// MARK: - Thumbnail disk cache

/// Rebuildable PNG thumbnail cache under `Caches/InkDraw/thumbnails/`.
@MainActor
final class ThumbnailCache {

    static let shared = ThumbnailCache()

    private let memory = NSCache<NSString, UIImage>()
    let directory: URL

    init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let url = caches
            .appendingPathComponent("InkDraw", isDirectory: true)
            .appendingPathComponent("thumbnails", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        self.directory = url
        memory.countLimit = 120
    }

    private func key(for url: URL, modifiedAt: Date) -> String {
        let raw = "\(url.standardizedFileURL.path)#\(Int64(modifiedAt.timeIntervalSince1970 * 1000))"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func fileURL(for key: String) -> URL {
        directory.appendingPathComponent("\(key).png", isDirectory: false)
    }

    func image(for url: URL, modifiedAt: Date) -> UIImage? {
        let key = key(for: url, modifiedAt: modifiedAt) as NSString
        if let cached = memory.object(forKey: key) {
            return cached
        }
        let fileURL = fileURL(for: key as String)
        guard let data = try? Data(contentsOf: fileURL), let image = UIImage(data: data) else {
            return nil
        }
        memory.setObject(image, forKey: key)
        return image
    }

    func store(_ image: UIImage, for url: URL, modifiedAt: Date) {
        let keyString = key(for: url, modifiedAt: modifiedAt)
        memory.setObject(image, forKey: keyString as NSString)
        guard let data = image.pngData() else { return }
        let fileURL = fileURL(for: keyString)
        try? data.write(to: fileURL, options: .atomic)
    }

    func clear() {
        memory.removeAllObjects()
        if let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            for file in files {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }
}
