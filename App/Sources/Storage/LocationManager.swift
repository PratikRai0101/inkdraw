import Foundation
import Observation
import UIKit
import SwiftUI
import UniformTypeIdentifiers
import PDFKit
import InkCore

// MARK: - Models

struct Location: Identifiable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable {
        case `default`
        case mounted
    }

    let id: String
    var name: String
    var kind: Kind
    var url: URL
    var isSecurityScoped: Bool
}

struct LibraryItem: Identifiable, Hashable, Sendable {
    enum Kind: String, Sendable {
        case folder
        case board
        case notebook
    }

    var id: String { url.standardizedFileURL.path }
    var url: URL
    var name: String
    var kind: Kind
    var modifiedAt: Date
    var isFavorite: Bool
}

enum LibrarySection: Hashable, Sendable {
    case all
    case recents
    case favorites
    case location(String)
}

enum LocationError: LocalizedError, Equatable {
    case invalidName
    case destinationExists
    case cannotMoveIntoItself
    case invalidPDF
    case missingLocation

    var errorDescription: String? {
        switch self {
        case .invalidName: return "Name cannot be empty."
        case .destinationExists: return "An item with that name already exists."
        case .cannotMoveIntoItself: return "Cannot move a folder into itself."
        case .invalidPDF: return "The selected file is not a readable PDF."
        case .missingLocation: return "The location is no longer available."
        }
    }
}

// MARK: - LocationManager

/// Manages the default iCloud Drive / local Documents Location and user-mounted
/// external folders persisted as security-scoped bookmarks (ADR-0003).
@MainActor
@Observable
final class LocationManager {

    private(set) var locations: [Location] = []
    private(set) var favorites: Set<String> = []
    private(set) var recentPaths: [String] = []

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private let fileManager = FileManager.default
    @ObservationIgnored private var mountedBookmarks: [String: Data] = [:]
    @ObservationIgnored private var accessedSecurityScopedURLs: [URL] = []

    private static let mountedLocationsKey = "InkDraw.MountedLocations.v1"
    private static let favoritesKey = "InkDraw.FavoritePaths.v1"
    private static let recentsKey = "InkDraw.RecentPaths.v1"

    private struct MountedRecord: Codable {
        var id: String
        var name: String
        var bookmark: Data
    }

    init() {
        loadDefaultLocation()
        loadMountedLocations()
        loadSideCache()
    }

    // MARK: - Default location

    private func loadDefaultLocation() {
        let fm = FileManager.default
        var root: URL?
        var usesICloud = false
        if fm.ubiquityIdentityToken != nil,
           let ubiquity = fm.url(forUbiquityContainerIdentifier: nil)
        {
            let documents = ubiquity.appendingPathComponent("Documents", isDirectory: true)
            try? fm.createDirectory(at: documents, withIntermediateDirectories: true)
            root = documents
            usesICloud = true
        }
        if root == nil {
            let documents = (try? fm.url(
                for: .documentDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )) ?? fm.temporaryDirectory
            try? fm.createDirectory(at: documents, withIntermediateDirectories: true)
            root = documents
        }
        guard let root else { return }
        let location = Location(
            id: "default",
            name: usesICloud ? "iCloud Drive" : "On My iPad",
            kind: .default,
            url: root,
            isSecurityScoped: false
        )
        locations = [location]
    }

    var defaultLocation: Location {
        locations.first ?? Location(
            id: "default",
            name: "On My iPad",
            kind: .default,
            url: fileManager.temporaryDirectory,
            isSecurityScoped: false
        )
    }

    var mountedLocations: [Location] {
        locations.filter { $0.kind == .mounted }
    }

    func location(id: String) -> Location? {
        locations.first { $0.id == id }
    }

    // MARK: - Mounted locations (security-scoped bookmarks)

    func mountFolder(from url: URL) throws {
        let standardized = url.standardizedFileURL
        if locations.contains(where: { $0.url.standardizedFileURL.path == standardized.path }) {
            return
        }
        let scoped = standardized.startAccessingSecurityScopedResource()
        let bookmark = try standardized.bookmarkData(
            options: .minimalBookmark,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        if scoped {
            accessedSecurityScopedURLs.append(standardized)
        }
        let id = UUID().uuidString
        mountedBookmarks[id] = bookmark
        locations.append(
            Location(
                id: id,
                name: standardized.lastPathComponent.isEmpty ? "Folder" : standardized.lastPathComponent,
                kind: .mounted,
                url: standardized,
                isSecurityScoped: true
            )
        )
        persistMountedLocations()
    }

    func removeLocation(_ location: Location) {
        guard location.kind == .mounted else { return }
        if location.isSecurityScoped {
            location.url.stopAccessingSecurityScopedResource()
            accessedSecurityScopedURLs.removeAll { $0.standardizedFileURL.path == location.url.standardizedFileURL.path }
        }
        mountedBookmarks.removeValue(forKey: location.id)
        locations.removeAll { $0.id == location.id }
        persistMountedLocations()
    }

    private func loadMountedLocations() {
        guard let data = defaults.data(forKey: Self.mountedLocationsKey),
              let records = try? JSONDecoder().decode([MountedRecord].self, from: data)
        else { return }
        for record in records {
            var stale = false
            guard let resolved = try? URL(
                resolvingBookmarkData: record.bookmark,
                options: [],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            ) else { continue }
            let scoped = resolved.startAccessingSecurityScopedResource()
            if scoped {
                accessedSecurityScopedURLs.append(resolved)
            }
            let standardized = resolved.standardizedFileURL
            mountedBookmarks[record.id] = record.bookmark
            locations.append(
                Location(
                    id: record.id,
                    name: record.name,
                    kind: .mounted,
                    url: standardized,
                    isSecurityScoped: true
                )
            )
            if stale {
                refreshBookmark(for: record.id, url: standardized)
            }
        }
    }

    private func refreshBookmark(for id: String, url: URL) {
        guard let data = try? url.bookmarkData(
            options: .minimalBookmark,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) else { return }
        mountedBookmarks[id] = data
        persistMountedLocations()
    }

    private func persistMountedLocations() {
        let records: [MountedRecord] = locations
            .filter { $0.kind == .mounted }
            .compactMap { location in
                guard let bookmark = mountedBookmarks[location.id] else { return nil }
                return MountedRecord(id: location.id, name: location.name, bookmark: bookmark)
            }
        if let data = try? JSONEncoder().encode(records) {
            defaults.set(data, forKey: Self.mountedLocationsKey)
        }
    }

    // MARK: - Favorites & recents

    private func loadSideCache() {
        if let list = defaults.stringArray(forKey: Self.favoritesKey) {
            favorites = Set(list)
        }
        if let list = defaults.stringArray(forKey: Self.recentsKey) {
            recentPaths = list
        }
    }

    private func persistSideCache() {
        defaults.set(Array(favorites), forKey: Self.favoritesKey)
        defaults.set(recentPaths, forKey: Self.recentsKey)
    }

    func isFavorite(_ url: URL) -> Bool {
        favorites.contains(url.standardizedFileURL.path)
    }

    func toggleFavorite(_ item: LibraryItem) {
        let path = item.url.standardizedFileURL.path
        if favorites.contains(path) {
            favorites.remove(path)
        } else {
            favorites.insert(path)
        }
        persistSideCache()
    }

    func toggleFavorite(url: URL) {
        if let item = item(at: url) {
            toggleFavorite(item)
        }
    }

    func recordOpened(_ url: URL) {
        let path = url.standardizedFileURL.path
        recentPaths.removeAll { $0 == path }
        recentPaths.insert(path, at: 0)
        if recentPaths.count > 50 {
            recentPaths.removeLast(recentPaths.count - 50)
        }
        persistSideCache()
    }

    // MARK: - Enumeration

    nonisolated static func kind(for url: URL) -> LibraryItem.Kind? {
        let ext = url.pathExtension.lowercased()
        if ext == "excalidraw" { return .board }
        if ext == "inkbook" { return .notebook }
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
            return .folder
        }
        return nil
    }

    func item(at url: URL) -> LibraryItem? {
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        guard let kind = Self.kind(for: url) else { return nil }
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
        let modifiedAt = values?.contentModificationDate ?? Date.distantPast
        return LibraryItem(
            url: url,
            name: displayName(for: url),
            kind: kind,
            modifiedAt: modifiedAt,
            isFavorite: favorites.contains(url.standardizedFileURL.path)
        )
    }

    func displayName(for url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        if ext == "excalidraw" || ext == "inkbook" {
            return url.deletingPathExtension().lastPathComponent
        }
        return url.lastPathComponent
    }

    func items(in folder: URL) -> [LibraryItem] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey]
        guard let urls = try? fileManager.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var result: [LibraryItem] = []
        for url in urls {
            if url.lastPathComponent == ".DS_Store" { continue }
            guard let item = item(at: url) else { continue }
            result.append(item)
        }
        return result.sorted { lhs, rhs in
            let lhsFolder = lhs.kind == .folder
            let rhsFolder = rhs.kind == .folder
            if lhsFolder != rhsFolder { return lhsFolder }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    func url(for location: Location, relativePath: [String]) -> URL {
        relativePath.reduce(location.url) { partial, component in
            partial.appendingPathComponent(component, isDirectory: true)
        }
    }

    func items(
        in section: LibrarySection,
        locationID: String? = nil,
        relativePath: [String] = []
    ) -> [LibraryItem] {
        switch section {
        case .all:
            return allDocuments()
        case .recents:
            return recentItems()
        case .favorites:
            return favoriteItems()
        case .location(let id):
            guard let location = location(id: id) else { return [] }
            return items(in: url(for: location, relativePath: relativePath))
        }
    }

    func allDocuments(maxDepth: Int = 6) -> [LibraryItem] {
        var documents: [LibraryItem] = []
        for location in locations {
            collectDocuments(
                in: location.url,
                depth: 0,
                maxDepth: maxDepth,
                into: &documents
            )
        }
        return documents.sorted { lhs, rhs in
            if lhs.modifiedAt != rhs.modifiedAt { return lhs.modifiedAt > rhs.modifiedAt }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    private func collectDocuments(
        in folder: URL,
        depth: Int,
        maxDepth: Int,
        into documents: inout [LibraryItem]
    ) {
        guard depth <= maxDepth else { return }
        guard let urls = try? fileManager.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        for url in urls {
            let ext = url.pathExtension.lowercased()
            if ext == "excalidraw" || ext == "inkbook" {
                if let item = item(at: url) {
                    documents.append(item)
                }
                continue
            }
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory),
               isDirectory.boolValue,
               ext != "app",
               ext != "bundle"
            {
                collectDocuments(in: url, depth: depth + 1, maxDepth: maxDepth, into: &documents)
            }
        }
    }

    func recentItems() -> [LibraryItem] {
        var items: [LibraryItem] = []
        var seen = Set<String>()
        var missing: [String] = []
        for path in recentPaths {
            let url = URL(fileURLWithPath: path)
            if let item = item(at: url), item.kind != .folder {
                if seen.insert(item.id).inserted {
                    items.append(item)
                }
            } else {
                missing.append(path)
            }
        }
        if !missing.isEmpty {
            recentPaths.removeAll { missing.contains($0) }
            persistSideCache()
        }
        return items
    }

    func favoriteItems() -> [LibraryItem] {
        var items: [LibraryItem] = []
        var missing: [String] = []
        for path in favorites {
            let url = URL(fileURLWithPath: path)
            if let item = item(at: url), item.kind != .folder {
                items.append(item)
            } else {
                missing.append(path)
            }
        }
        if !missing.isEmpty {
            favorites.subtract(missing)
            persistSideCache()
        }
        return items.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: - Creation

    private func sanitizedName(_ raw: String, fallback: String = "Untitled") -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = trimmed
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        return cleaned.isEmpty ? fallback : cleaned
    }

    func uniqueURL(named rawName: String, fileExtension ext: String, in folder: URL) -> URL {
        let base = sanitizedName(rawName)
        let suffix = ext.isEmpty ? "" : ".\(ext)"
        var candidate = folder.appendingPathComponent("\(base)\(suffix)", isDirectory: false)
        var counter = 2
        while fileManager.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(base) \(counter)\(suffix)", isDirectory: false)
            counter += 1
        }
        return candidate
    }

    @discardableResult
    func createFolder(named name: String, in folder: URL) throws -> URL {
        let url = uniqueURL(named: name, fileExtension: "", in: folder)
        try fileManager.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    @discardableResult
    func createBoard(named name: String, in folder: URL) throws -> URL {
        let url = uniqueURL(named: name, fileExtension: "excalidraw", in: folder)
        let title = url.deletingPathExtension().lastPathComponent
        let board = BoardDocument(title: title)
        let data = try ExcalidrawCodec.encode(board)
        try FileCoordinatorStore.coordinatedWrite(data, to: url)
        return url
    }

    @discardableResult
    func createNotebook(
        named name: String,
        in folder: URL,
        template: PaperTemplate = .ruled,
        paperTheme: PaperTheme = .light
    ) throws -> URL {
        let url = uniqueURL(named: name, fileExtension: "inkbook", in: folder)
        let title = url.deletingPathExtension().lastPathComponent
        let page = NotebookPage(template: template, paperTheme: paperTheme)
        let document = NotebookDocument(title: title, pages: [page])
        let package = InkbookPackage(document: document, manifestID: document.id)
        try FileCoordinatorStore.coordinatedWritePackage(at: url) { writeURL in
            try InkbookPackageCodec.save(
                package,
                to: writeURL,
                dirtyPageIDs: [page.id]
            )
        }
        return url
    }

    @discardableResult
    func importPDF(
        from sourceURL: URL,
        into folder: URL,
        name: String? = nil
    ) throws -> URL {
        let scoped = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if scoped { sourceURL.stopAccessingSecurityScopedResource() }
        }
        let data = try Data(contentsOf: sourceURL)
        guard let pdf = PDFDocument(data: data), pdf.pageCount > 0 else {
            throw LocationError.invalidPDF
        }
        let baseName = sanitizedName(
            name ?? sourceURL.deletingPathExtension().lastPathComponent,
            fallback: "Imported PDF"
        )
        let packageURL = uniqueURL(named: baseName, fileExtension: "inkbook", in: folder)
        let hash = try InkbookPackageCodec.importAsset(
            data: data,
            fileExtension: "pdf",
            into: packageURL
        )
        var pages: [NotebookPage] = []
        var references: [String: PDFPageReference] = [:]
        for index in 0..<pdf.pageCount {
            guard let pdfPage = pdf.page(at: index) else { continue }
            let bounds = pdfPage.bounds(for: .mediaBox)
            let width = bounds.width > 1 ? Double(bounds.width) : 612
            let height = bounds.height > 1 ? Double(bounds.height) : 792
            let page = NotebookPage(
                template: .blank,
                paperTheme: .light,
                width: width,
                height: height,
                elements: [],
                pdfAssetHash: hash
            )
            pages.append(page)
            references[page.id] = PDFPageReference(
                assetHash: hash,
                pageIndex: index,
                width: width,
                height: height
            )
        }
        if pages.isEmpty {
            let page = NotebookPage(template: .blank, paperTheme: .light)
            pages = [page]
            references[page.id] = PDFPageReference(
                assetHash: hash,
                pageIndex: 0,
                width: page.width,
                height: page.height
            )
        }
        let document = NotebookDocument(title: baseName, pages: pages)
        let package = InkbookPackage(
            document: document,
            pdfReferences: references,
            manifestID: document.id
        )
        try FileCoordinatorStore.coordinatedWritePackage(at: packageURL) { writeURL in
            try InkbookPackageCodec.save(
                package,
                to: writeURL,
                dirtyPageIDs: Set(pages.map(\.id))
            )
        }
        return packageURL
    }

    // MARK: - File operations

    @discardableResult
    func rename(_ item: LibraryItem, to newName: String) throws -> URL {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw LocationError.invalidName }
        let ext = item.url.pathExtension
        var base = trimmed
        if !ext.isEmpty, base.lowercased().hasSuffix(".\(ext.lowercased())") {
            base = String(base.dropLast(ext.count + 1))
        }
        base = sanitizedName(base)
        let destination = item.url
            .deletingLastPathComponent()
            .appendingPathComponent(ext.isEmpty ? base : "\(base).\(ext)", isDirectory: item.kind == .folder)
        if destination.standardizedFileURL.path == item.url.standardizedFileURL.path {
            return item.url
        }
        if fileManager.fileExists(atPath: destination.path) {
            throw LocationError.destinationExists
        }
        try FileCoordinatorStore.coordinatedMove(from: item.url, to: destination)
        migrateSideCache(from: item.url, to: destination)
        return destination
    }

    @discardableResult
    func duplicate(_ item: LibraryItem) throws -> URL {
        let basename = item.url.deletingPathExtension().lastPathComponent + " Copy"
        let copyURL = uniqueURL(
            named: basename,
            fileExtension: item.url.pathExtension,
            in: item.url.deletingLastPathComponent()
        )
        try fileManager.copyItem(at: item.url, to: copyURL)
        return copyURL
    }

    @discardableResult
    func move(_ item: LibraryItem, to folder: URL) throws -> URL {
        let targetFolder = folder.standardizedFileURL
        let source = item.url.standardizedFileURL
        if item.kind == .folder {
            let sourcePath = source.path
            let targetPath = targetFolder.path
            if targetPath == sourcePath || targetPath.hasPrefix(sourcePath + "/") {
                throw LocationError.cannotMoveIntoItself
            }
        }
        if source.deletingLastPathComponent().path == targetFolder.path {
            return item.url
        }
        let destination = targetFolder.appendingPathComponent(item.url.lastPathComponent, isDirectory: item.kind == .folder)
        if fileManager.fileExists(atPath: destination.path) {
            throw LocationError.destinationExists
        }
        try FileCoordinatorStore.coordinatedMove(from: item.url, to: destination)
        migrateSideCache(from: item.url, to: destination)
        return destination
    }

    func delete(_ item: LibraryItem) throws {
        try FileCoordinatorStore.coordinatedDelete(item.url)
        removeSideCacheReferences(to: item.url)
    }

    private func migrateSideCache(from oldURL: URL, to newURL: URL) {
        let oldPath = oldURL.standardizedFileURL.path
        let newPath = newURL.standardizedFileURL.path
        func migrate(_ path: String) -> String {
            if path == oldPath { return newPath }
            if path.hasPrefix(oldPath + "/") {
                return newPath + path.dropFirst(oldPath.count)
            }
            return path
        }
        let migratedFavorites = Set(favorites.map(migrate))
        favorites = migratedFavorites
        recentPaths = recentPaths.map(migrate)
        persistSideCache()
    }

    private func removeSideCacheReferences(to url: URL) {
        let path = url.standardizedFileURL.path
        let removed = favorites.filter { $0 == path || $0.hasPrefix(path + "/") }
        if !removed.isEmpty {
            favorites.subtract(removed)
        }
        recentPaths.removeAll { $0 == path || $0.hasPrefix(path + "/") }
        persistSideCache()
    }

    // MARK: - Security-scoped access helper

    func withSecurityScopedAccess<T>(to url: URL, _ body: (URL) throws -> T) rethrows -> T {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        return try body(url)
    }
}

// MARK: - Folder picker (UIDocumentPickerViewController)

struct FolderPickerView: UIViewControllerRepresentable {
    var onPick: (URL) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void

        init(onPick: @escaping (URL) -> Void) {
            self.onPick = onPick
        }

        func documentPicker(
            _ controller: UIDocumentPickerViewController,
            didPickDocumentsAt urls: [URL]
        ) {
            guard let url = urls.first else { return }
            onPick(url)
        }
    }
}
