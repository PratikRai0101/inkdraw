import Foundation
import Observation
import InkCore

/// A live, shared document loaded from a real `.excalidraw` or `.inkbook` URL.
///
/// Owns the authoritative in-memory document, debounced autosave, incremental
/// dirty-page tracking for `.inkbook`, external-change monitoring through
/// `FileCoordinatorStore`, and non-destructive conflict state.
@MainActor
@Observable
final class DocumentSession {

    let url: URL
    let kind: DocumentKind

    private(set) var boardDocument: BoardDocument
    private(set) var notebookDocument: NotebookDocument
    private(set) var pdfReferences: [String: PDFPageReference]
    private(set) var pageEmbeddedFiles: [String: [String: ExcalidrawEmbeddedFile]]
    private(set) var coverStyle: String

    /// Incremented on every local mutation or external reload so sibling
    /// windows observing the same session stay synchronized in real time.
    private(set) var revision: Int = 0
    private(set) var hasUnsavedChanges: Bool = false
    private(set) var lastSavedAt: Date?
    private(set) var conflict: DocumentConflict?
    private(set) var lastError: String?
    private(set) var conflictCopyURL: URL?

    @ObservationIgnored private let fileStore = FileCoordinatorStore()
    @ObservationIgnored private var dirtyPageIDs: Set<String> = []
    @ObservationIgnored private var autosaveTask: Task<Void, Never>?
    @ObservationIgnored private var suppressPresenterUntil: Date = .distantPast
    @ObservationIgnored private var lastKnownFingerprint: String = ""
    @ObservationIgnored private var isSaving = false
    @ObservationIgnored var onDidSave: (@MainActor () -> Void)?

    // MARK: - Init

    init(url: URL, kind: DocumentKind) throws {
        self.url = url
        self.kind = kind
        let fallbackTitle = url.deletingPathExtension().lastPathComponent

        switch kind {
        case .board:
            self.notebookDocument = NotebookDocument(title: fallbackTitle)
            self.pdfReferences = [:]
            self.pageEmbeddedFiles = [:]
            self.coverStyle = "monochrome"
            if FileManager.default.fileExists(atPath: url.path) {
                let data = try FileCoordinatorStore.coordinatedRead(from: url)
                var board = try ExcalidrawCodec.decode(data)
                if board.title.isEmpty || board.title == "Untitled Board" {
                    board.title = fallbackTitle
                }
                self.boardDocument = board
            } else {
                self.boardDocument = BoardDocument(title: fallbackTitle)
            }

        case .notebook:
            self.boardDocument = BoardDocument(title: fallbackTitle)
            if FileManager.default.fileExists(atPath: url.path) {
                let package = try FileCoordinatorStore.coordinatedReadPackage(at: url) {
                    try InkbookPackageCodec.load(from: $0)
                }
                var document = package.notebookDocument
                if document.title.isEmpty { document.title = fallbackTitle }
                self.notebookDocument = document
                self.pdfReferences = package.pdfReferences
                self.pageEmbeddedFiles = package.pageFiles
                self.coverStyle = package.manifest.coverStyle
            } else {
                let page = NotebookPage(template: .ruled, paperTheme: .light)
                self.notebookDocument = NotebookDocument(title: fallbackTitle, pages: [page])
                self.pdfReferences = [:]
                self.pageEmbeddedFiles = [:]
                self.coverStyle = "monochrome"
                self.dirtyPageIDs = [page.id]
                self.hasUnsavedChanges = true
            }
        }

        self.lastKnownFingerprint = diskFingerprint()
        fileStore.startPresenting(url: url) { [weak self] in
            self?.handleExternalChange()
        }
    }

    // MARK: - Identity & query helpers

    var title: String {
        switch kind {
        case .board:
            return boardDocument.title.isEmpty
                ? url.deletingPathExtension().lastPathComponent
                : boardDocument.title
        case .notebook:
            return notebookDocument.title.isEmpty
                ? url.deletingPathExtension().lastPathComponent
                : notebookDocument.title
        }
    }

    func pdfReference(forPageID pageID: String) -> PDFPageReference? {
        pdfReferences[pageID]
    }

    func assetURL(forHash hash: String) -> URL {
        InkbookPackageCodec.assetURL(in: url, hash: hash, fileExtension: "pdf")
    }

    func files(forPageID pageID: String) -> [String: ExcalidrawEmbeddedFile] {
        pageEmbeddedFiles[pageID] ?? [:]
    }

    func setPageFiles(_ files: [String: ExcalidrawEmbeddedFile], forPageID pageID: String) {
        if files.isEmpty {
            pageEmbeddedFiles.removeValue(forKey: pageID)
        } else {
            pageEmbeddedFiles[pageID] = files
        }
    }

    func setPDFReference(_ reference: PDFPageReference?, forPageID pageID: String) {
        if let reference {
            pdfReferences[pageID] = reference
        } else {
            pdfReferences.removeValue(forKey: pageID)
        }
    }

    // MARK: - Local mutations (debounced autosave + revision broadcast)

    func updateBoard(_ board: BoardDocument) {
        guard kind == .board else { return }
        var copy = board
        copy.modifiedAt = Date()
        boardDocument = copy
        hasUnsavedChanges = true
        revision &+= 1
        scheduleAutosave()
    }

    func updateNotebook(
        _ document: NotebookDocument,
        dirtyPageIDs newDirtyPageIDs: Set<String>
    ) {
        guard kind == .notebook else { return }
        var copy = document
        copy.modifiedAt = Date()
        notebookDocument = copy
        dirtyPageIDs.formUnion(newDirtyPageIDs)
        let liveIDs = Set(copy.pages.map(\.id))
        dirtyPageIDs = dirtyPageIDs.intersection(liveIDs)
        pdfReferences = pdfReferences.filter { liveIDs.contains($0.key) }
        pageEmbeddedFiles = pageEmbeddedFiles.filter { liveIDs.contains($0.key) }
        hasUnsavedChanges = true
        revision &+= 1
        scheduleAutosave()
    }

    // MARK: - Autosave

    private func scheduleAutosave() {
        autosaveTask?.cancel()
        guard conflict == nil else { return }
        autosaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    /// Synchronously persists the current document if it has unsaved changes.
    func saveNow() {
        guard conflict == nil, hasUnsavedChanges, !isSaving else { return }
        autosaveTask?.cancel()
        autosaveTask = nil
        isSaving = true
        defer { isSaving = false }
        let saveDate = Date()

        do {
            switch kind {
            case .board:
                var board = boardDocument
                let fileTitle = url.deletingPathExtension().lastPathComponent
                if board.title.isEmpty || board.title == "Untitled Board" {
                    board.title = fileTitle
                }
                board.modifiedAt = saveDate
                boardDocument = board
                let data = try ExcalidrawCodec.encode(board)
                try FileCoordinatorStore.coordinatedWrite(data, to: url)

            case .notebook:
                var document = notebookDocument
                document.modifiedAt = saveDate
                notebookDocument = document
                let package = InkbookPackage(
                    document: document,
                    coverStyle: coverStyle,
                    pdfReferences: pdfReferences,
                    pageFiles: pageEmbeddedFiles,
                    manifestID: document.id
                )
                let dirty = dirtyPageIDs
                try FileCoordinatorStore.coordinatedWritePackage(at: url) { writeURL in
                    try InkbookPackageCodec.save(
                        package,
                        to: writeURL,
                        dirtyPageIDs: dirty,
                        modifiedAt: saveDate
                    )
                }
            }

            suppressPresenterUntil = Date().addingTimeInterval(1.0)
            hasUnsavedChanges = false
            dirtyPageIDs.removeAll()
            lastSavedAt = saveDate
            lastError = nil
            lastKnownFingerprint = diskFingerprint()
            onDidSave?()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func flush() {
        autosaveTask?.cancel()
        autosaveTask = nil
        if hasUnsavedChanges, conflict == nil {
            saveNow()
        }
    }

    func close() {
        flush()
        fileStore.stopPresenting()
    }

    // MARK: - External change monitoring

    private func handleExternalChange() {
        guard Date() >= suppressPresenterUntil else { return }
        let fingerprint = diskFingerprint()
        guard fingerprint != lastKnownFingerprint else { return }

        if hasUnsavedChanges || isSaving || conflict != nil {
            if conflict == nil {
                conflict = DocumentConflict(
                    url: url,
                    documentTitle: title,
                    localWasDirty: true
                )
            }
            return
        }

        do {
            try reloadFromDisk()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func reloadFromDisk() throws {
        switch kind {
        case .board:
            if FileManager.default.fileExists(atPath: url.path) {
                let data = try FileCoordinatorStore.coordinatedRead(from: url)
                var board = try ExcalidrawCodec.decode(data)
                let fallbackTitle = url.deletingPathExtension().lastPathComponent
                if board.title.isEmpty || board.title == "Untitled Board" {
                    board.title = fallbackTitle
                }
                boardDocument = board
            }
        case .notebook:
            if FileManager.default.fileExists(atPath: url.path) {
                let package = try FileCoordinatorStore.coordinatedReadPackage(at: url) {
                    try InkbookPackageCodec.load(from: $0)
                }
                var document = package.notebookDocument
                if document.title.isEmpty {
                    document.title = url.deletingPathExtension().lastPathComponent
                }
                notebookDocument = document
                pdfReferences = package.pdfReferences
                pageEmbeddedFiles = package.pageFiles
                coverStyle = package.manifest.coverStyle
                let liveIDs = Set(document.pages.map(\.id))
                dirtyPageIDs = dirtyPageIDs.intersection(liveIDs)
            }
        }
        hasUnsavedChanges = false
        dirtyPageIDs.removeAll()
        conflict = nil
        lastSavedAt = Date()
        lastKnownFingerprint = diskFingerprint()
        revision &+= 1
    }

    // MARK: - Conflict resolution

    func resolveConflict(_ resolution: ConflictResolution) {
        guard conflict != nil else { return }
        switch resolution {
        case .keepLocal:
            conflict = nil
            hasUnsavedChanges = true
            saveNow()
            revision &+= 1

        case .loadExternal:
            conflict = nil
            hasUnsavedChanges = false
            do {
                try reloadFromDisk()
            } catch {
                lastError = error.localizedDescription
            }

        case .duplicateBoth:
            do {
                let copyURL = try writeConflictCopy()
                conflictCopyURL = copyURL
                conflict = nil
                hasUnsavedChanges = false
                try reloadFromDisk()
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    private func writeConflictCopy() throws -> URL {
        let copyURL = ConflictResolver.duplicateURL(for: url)
        switch kind {
        case .board:
            let data = try ExcalidrawCodec.encode(boardDocument)
            try FileCoordinatorStore.coordinatedWrite(data, to: copyURL)
        case .notebook:
            let package = InkbookPackage(
                document: notebookDocument,
                coverStyle: coverStyle,
                pdfReferences: pdfReferences,
                pageFiles: pageEmbeddedFiles,
                manifestID: notebookDocument.id
            )
            try FileCoordinatorStore.coordinatedWritePackage(at: copyURL) { writeURL in
                try InkbookPackageCodec.save(
                    package,
                    to: writeURL,
                    dirtyPageIDs: Set(notebookDocument.pages.map(\.id)),
                    modifiedAt: Date()
                )
            }
            let sourceAssets = InkbookPackageCodec.assetsDirectory(in: url)
            let destinationAssets = InkbookPackageCodec.assetsDirectory(in: copyURL)
            if FileManager.default.fileExists(atPath: sourceAssets.path) {
                try? FileManager.default.removeItem(at: destinationAssets)
                try FileManager.default.copyItem(at: sourceAssets, to: destinationAssets)
            }
        }
        return copyURL
    }

    // MARK: - Disk fingerprint

    private func diskFingerprint() -> String {
        let fileManager = FileManager.default
        switch kind {
        case .board:
            return Self.fileFingerprint(url)
        case .notebook:
            var parts: [String] = [
                Self.fileFingerprint(InkbookPackageCodec.manifestURL(in: url)),
            ]
            let pagesDir = InkbookPackageCodec.pagesDirectory(in: url)
            if let names = try? fileManager.contentsOfDirectory(atPath: pagesDir.path) {
                for name in names.sorted() where name.hasSuffix(".json") {
                    parts.append(Self.fileFingerprint(pagesDir.appendingPathComponent(name)))
                }
            }
            return parts.joined(separator: "|")
        }
    }

    private nonisolated static func fileFingerprint(_ url: URL) -> String {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else {
            return "\(url.lastPathComponent):missing"
        }
        let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        let date = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let inode = (attributes[.systemFileNumber] as? NSNumber)?.int64Value ?? 0
        return "\(url.lastPathComponent):\(size):\(date):\(inode)"
    }
}

// MARK: - Shared per-URL registry

/// Shared `@MainActor` per-URL registry of open `DocumentSession`s so Split View,
/// Stage Manager and multiple tabs editing the same file stay synchronized.
@MainActor
@Observable
final class SharedDocumentStore {

    @ObservationIgnored private var sessions: [String: DocumentSession] = [:]
    var onDocumentSaved: (@MainActor (URL) -> Void)?

    nonisolated static func key(for url: URL) -> String {
        url.standardizedFileURL.path
    }

    nonisolated static func kind(for url: URL) -> DocumentKind {
        url.pathExtension.lowercased() == "inkbook" ? .notebook : .board
    }

    func session(for url: URL) throws -> DocumentSession {
        let key = Self.key(for: url)
        if let existing = sessions[key] {
            return existing
        }
        let session = try DocumentSession(url: url, kind: Self.kind(for: url))
        session.onDidSave = { [weak self] in
            self?.onDocumentSaved?(url)
        }
        sessions[key] = session
        return session
    }

    func existingSession(for url: URL) -> DocumentSession? {
        sessions[Self.key(for: url)]
    }

    func allOpenSessions() -> [DocumentSession] {
        Array(sessions.values)
    }

    func closeSession(for url: URL) {
        let key = Self.key(for: url)
        sessions[key]?.close()
        sessions.removeValue(forKey: key)
    }

    func flushAll() {
        for session in sessions.values {
            session.flush()
        }
    }
}
