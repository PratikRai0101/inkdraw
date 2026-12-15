import Foundation
import Observation
import SwiftUI
import UIKit
import InkCore

/// Shared app-lifetime services injected into every Library and Workspace scene.
@MainActor
@Observable
final class AppEnvironment {

    static let shared = AppEnvironment()

    let locations: LocationManager
    let documents: SharedDocumentStore
    let snippets: SnippetStore
    let search: LocalSearchDB
    let ocr: VisionOCRIndexer

    private(set) var isReindexing: Bool = false

    init() {
        let locations = LocationManager()
        let documents = SharedDocumentStore()
        let snippets = SnippetStore()
        let search = LocalSearchDB()
        let ocr = VisionOCRIndexer(database: search)
        self.locations = locations
        self.documents = documents
        self.snippets = snippets
        self.search = search
        self.ocr = ocr
        documents.onDocumentSaved = { [weak self] url in
            guard let self else { return }
            Task { await self.reindexDocument(at: url) }
        }
    }

    // MARK: - Search indexing

    /// Rebuilds the FTS5 cache for one Board or Notebook from disk (titles,
    /// typed Text Elements and PDF page text). Existing OCR handwriting entries
    /// are preserved unless `force` clears the whole cache first.
    func reindexDocument(at url: URL) async {
        let kind = SharedDocumentStore.kind(for: url)
        let entriesResult: (String, [IndexedEntry])? = await Task.detached(priority: .utility) { () -> (String, [IndexedEntry])? in
            let fallbackTitle = url.deletingPathExtension().lastPathComponent
            switch kind {
            case .board:
                guard let data = try? FileCoordinatorStore.coordinatedRead(from: url),
                      let board = try? ExcalidrawCodec.decode(data)
                else { return nil }
                let title = board.title.isEmpty || board.title == "Untitled Board" ? fallbackTitle : board.title
                let entries = SearchIndexing.entries(forBoard: board, documentURL: url)
                return (title, entries)

            case .notebook:
                guard let package = try? FileCoordinatorStore.coordinatedReadPackage(at: url, {
                    try InkbookPackageCodec.load(from: $0)
                }) else { return nil }
                let document = package.notebookDocument
                let title = document.title.isEmpty ? fallbackTitle : document.title
                let entries = SearchIndexing.entries(
                    forNotebook: document,
                    documentURL: url,
                    packageURL: url,
                    pdfReferences: package.pdfReferences
                )
                return (title, entries)
            }
        }.value
        guard let (title, entries) = entriesResult else { return }
        await search.replaceDocument(url: url, title: title, kind: kind, entries: entries)
    }

    func reindexAll(force: Bool = false) async {
        if isReindexing { return }
        isReindexing = true
        defer { isReindexing = false }
        if force {
            await search.clearAll()
        }
        let documentURLs = locations.allDocuments().map(\.url)
        let livePaths = Set(documentURLs.map { $0.standardizedFileURL.path })
        if !force {
            let indexed = await search.allIndexedDocumentURLs()
            for stale in indexed where !livePaths.contains(stale.standardizedFileURL.path) {
                await search.removeDocument(url: stale)
            }
        }
        for url in documentURLs {
            if Task.isCancelled { return }
            await reindexDocument(at: url)
        }
    }

    func scheduleOCRIndexing(
        documentURL: URL,
        pageIndex: Int,
        strokes: [StrokeElement]
    ) {
        ocr.scheduleIndexing(
            documentURL: documentURL,
            pageIndex: pageIndex,
            strokes: strokes,
            delay: .milliseconds(50)
        )
    }
}

/// Per-scene navigation state: open document tabs, Library visibility and
/// cross-tab highlight requests. Kept separate from `AppEnvironment` so each
/// iPadOS window / Stage Manager scene manages its own tabs.
@MainActor
@Observable
final class WorkspaceCoordinator {

    struct OpenTab: Identifiable, Hashable, Sendable {
        var id: String { url.standardizedFileURL.path }
        var url: URL
        var kind: DocumentKind
        var title: String
    }

    struct HighlightRequest: Equatable, Sendable {
        var url: URL
        var pageIndex: Int
        var worldRect: Rect2D
        var nonce: UUID = UUID()
    }

    var isShowingLibrary: Bool = true
    private(set) var tabs: [OpenTab] = []
    var activeTabID: String?
    var isTabBarCollapsed: Bool = false
    var isGlobalSearchPresented: Bool = false
    var pendingHighlight: HighlightRequest?

    var activeTab: OpenTab? {
        guard let activeTabID else { return tabs.first }
        return tabs.first { $0.id == activeTabID } ?? tabs.first
    }

    func open(
        url: URL,
        title: String? = nil,
        environment: AppEnvironment,
        highlight: HighlightRequest? = nil
    ) {
        let id = url.standardizedFileURL.path
        if tabs.contains(where: { $0.id == id }) {
            activeTabID = id
        } else {
            let tab = OpenTab(
                url: url,
                kind: SharedDocumentStore.kind(for: url),
                title: title ?? url.deletingPathExtension().lastPathComponent
            )
            tabs.append(tab)
            activeTabID = id
        }
        isShowingLibrary = false
        environment.locations.recordOpened(url)
        if let highlight {
            pendingHighlight = highlight
        }
    }

    func setActiveTab(_ id: String) {
        guard tabs.contains(where: { $0.id == id }) else { return }
        activeTabID = id
    }

    func closeTab(_ id: String) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs.remove(at: index)
        if activeTabID == id {
            if tabs.indices.contains(index) {
                activeTabID = tabs[index].id
            } else if let last = tabs.last {
                activeTabID = last.id
            } else {
                activeTabID = nil
            }
        }
        if tabs.isEmpty {
            isShowingLibrary = true
        }
    }

    func closeTabs(matchingDeletedURL url: URL) {
        let deletedPath = url.standardizedFileURL.path
        let matching = tabs.filter { tab in
            let path = tab.url.standardizedFileURL.path
            return path == deletedPath || path.hasPrefix(deletedPath + "/")
        }
        for tab in matching {
            closeTab(tab.id)
        }
    }

    func showLibrary() {
        isShowingLibrary = true
    }

    func openInNewWindow(url: URL) {
        let activity = NSUserActivity(activityType: "com.inkdraw.openDocument")
        activity.userInfo = ["url": url.absoluteString]
        activity.targetContentIdentifier = url.path
        activity.title = url.deletingPathExtension().lastPathComponent
        UIApplication.shared.requestSceneSessionActivation(
            nil,
            userActivity: activity,
            options: nil,
            errorHandler: nil
        )
    }
}
