import Foundation

/// Non-destructive external-change conflict state surfaced when a document has
/// unsaved local edits and its on-disk file changes underneath it (ADR-0006).
struct DocumentConflict: Identifiable, Equatable, Sendable {
    let id: UUID
    var url: URL
    var documentTitle: String
    var detectedAt: Date
    var localWasDirty: Bool

    init(
        id: UUID = UUID(),
        url: URL,
        documentTitle: String,
        detectedAt: Date = Date(),
        localWasDirty: Bool = true
    ) {
        self.id = id
        self.url = url
        self.documentTitle = documentTitle
        self.detectedAt = detectedAt
        self.localWasDirty = localWasDirty
    }
}

enum ConflictResolution: String, CaseIterable, Identifiable, Sendable {
    case keepLocal
    case loadExternal
    case duplicateBoth

    var id: String { rawValue }

    var title: String {
        switch self {
        case .keepLocal: return "Keep Local"
        case .loadExternal: return "Load External"
        case .duplicateBoth: return "Duplicate Both"
        }
    }

    var systemImage: String {
        switch self {
        case .keepLocal: return "arrow.up.doc"
        case .loadExternal: return "arrow.down.doc"
        case .duplicateBoth: return "doc.on.doc"
        }
    }
}

enum ConflictResolver {

    /// Produces a non-colliding sibling URL for `Duplicate Both`, e.g.
    /// `Notes (Conflicted Copy).excalidraw` or `Notes (Conflicted Copy) 2.inkbook`.
    static func duplicateURL(for url: URL) -> URL {
        let directory = url.deletingLastPathComponent()
        let ext = url.pathExtension
        let base = url.deletingPathExtension().lastPathComponent
        let stem = "\(base) (Conflicted Copy)"
        let fileManager = FileManager.default

        func candidate(_ suffix: String) -> URL {
            let name = suffix.isEmpty ? stem : "\(stem) \(suffix)"
            return directory
                .appendingPathComponent(name)
                .appendingPathExtension(ext)
        }

        var url = candidate("")
        var counter = 2
        while fileManager.fileExists(atPath: url.path) {
            url = candidate("\(counter)")
            counter += 1
        }
        return url
    }
}
