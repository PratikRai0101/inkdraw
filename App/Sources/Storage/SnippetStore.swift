import Foundation
import Observation
import InkCore

/// Persists user-saved Snippets and imported `.excalidrawlib` packs in
/// Application Support, pre-seeded with diagramming starter Snippets.
@MainActor
@Observable
final class SnippetStore {

    private(set) var snippets: [Snippet] = []

    @ObservationIgnored private let fileURL: URL
    @ObservationIgnored private let fileManager = FileManager.default

    init(storageDirectory: URL? = nil) {
        let directory: URL
        if let storageDirectory {
            directory = storageDirectory
        } else {
            let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fileManager.temporaryDirectory
            directory = support
                .appendingPathComponent("InkDraw", isDirectory: true)
                .appendingPathComponent("Snippets", isDirectory: true)
        }
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        self.fileURL = directory.appendingPathComponent("library.json", isDirectory: false)
        load()
    }

    // MARK: - Queries

    var packNames: [String] {
        var seen = Set<String>()
        var order: [String] = []
        for snippet in snippets where !seen.contains(snippet.packName) {
            seen.insert(snippet.packName)
            order.append(snippet.packName)
        }
        return order
    }

    func snippets(inPack packName: String) -> [Snippet] {
        snippets.filter { $0.packName == packName }
    }

    func search(_ rawQuery: String) -> [Snippet] {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return snippets }
        return snippets.filter { snippet in
            if snippet.name.lowercased().contains(query) { return true }
            if snippet.packName.lowercased().contains(query) { return true }
            for element in snippet.elements {
                if case .text(let text) = element, text.text.lowercased().contains(query) {
                    return true
                }
            }
            return false
        }
    }

    // MARK: - Mutations

    @discardableResult
    func saveSnippet(
        name: String,
        elements: [CanvasElement],
        packName: String = "My Snippets"
    ) -> Snippet? {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let live = elements.filter { !$0.isDeleted }
        guard !trimmedName.isEmpty, !live.isEmpty else { return nil }
        let snippet = Snippet(
            name: trimmedName,
            packName: packName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "My Snippets" : packName,
            elements: live
        )
        snippets.append(snippet)
        save()
        return snippet
    }

    @discardableResult
    func importLibrary(from url: URL) throws -> [Snippet] {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        let data = try Data(contentsOf: url)
        let packName = url.deletingPathExtension().lastPathComponent
        return try importLibrary(data: data, packName: packName.isEmpty ? "Imported" : packName)
    }

    @discardableResult
    func importLibrary(data: Data, packName: String) throws -> [Snippet] {
        let decoded = try SnippetCodec.decodeLibrary(data, packName: packName)
        guard !decoded.isEmpty else { return [] }
        let existingIDs = Set(snippets.map(\.id))
        var added: [Snippet] = []
        for snippet in decoded {
            var copy = snippet
            if existingIDs.contains(copy.id) || added.contains(where: { $0.id == copy.id }) {
                copy.id = UUID().uuidString
            }
            added.append(copy)
        }
        snippets.append(contentsOf: added)
        save()
        return added
    }

    func deleteSnippet(id: String) {
        snippets.removeAll { $0.id == id }
        save()
    }

    func deletePack(_ packName: String) {
        snippets.removeAll { $0.packName == packName }
        save()
    }

    func exportLibraryData() throws -> Data {
        try SnippetCodec.encodeLibrary(snippets)
    }

    // MARK: - Persistence

    private func load() {
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([Snippet].self, from: data)
        {
            snippets = decoded
            if snippets.isEmpty {
                snippets = Self.starterSnippets()
                save()
            }
            return
        }
        snippets = Self.starterSnippets()
        save()
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes, .prettyPrinted]
        guard let data = try? encoder.encode(snippets) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    // MARK: - Starter snippets

    private static func starterSnippets() -> [Snippet] {
        [
            flowchartSnippet(),
            processCardSnippet(),
            stickyNoteSnippet(),
            checklistSnippet(),
        ]
    }

    private static func boundShape(
        id: String,
        kind: ShapeKind,
        x: Double,
        y: Double,
        width: Double,
        height: Double,
        label: String,
        fill: String,
        stroke: String = "#1e1e1e",
        seed: UInt32,
        cornerRadius: Double = 0
    ) -> [CanvasElement] {
        let textID = "\(id)-text"
        let fontSize = 18.0
        let measured = TextRasterizer.measure(
            text: label,
            fontSize: fontSize,
            fontFamily: .handDrawn,
            maxWidth: max(width - 16, 40)
        )
        let textWidth = max(Double(measured.width), 24)
        let textHeight = max(Double(measured.height), fontSize)
        let shape = ShapeElement(
            id: id,
            x: x,
            y: y,
            width: width,
            height: height,
            strokeColor: stroke,
            backgroundColor: fill,
            roughness: 1,
            seed: seed,
            shapeKind: kind,
            fillStyle: .solid,
            strokeStyle: .solid,
            cornerRadius: cornerRadius,
            roundness: kind == .rectangle && cornerRadius > 0 ? .adaptive : nil,
            boundElements: [BoundElementRef(id: textID, type: .text)]
        )
        let text = TextElement(
            id: textID,
            x: x + (width - textWidth) * 0.5,
            y: y + (height - textHeight) * 0.5,
            width: textWidth,
            height: textHeight,
            strokeColor: stroke,
            seed: seed &+ 1,
            text: label,
            originalText: label,
            fontSize: fontSize,
            fontFamily: .handDrawn,
            textAlign: .center,
            verticalAlign: .middle,
            containerId: id
        )
        return [.shape(shape), .text(text)]
    }

    private static func flowchartSnippet() -> Snippet {
        var elements: [CanvasElement] = []
        elements.append(contentsOf: boundShape(
            id: "starter-start",
            kind: .ellipse,
            x: -60,
            y: -120,
            width: 140,
            height: 72,
            label: "Start",
            fill: "#b2f2bb",
            seed: 101
        ))
        let arrow1 = ArrowElement(
            id: "starter-arrow-1",
            x: 80,
            y: -88,
            width: 90,
            height: 8,
            strokeColor: "#1e1e1e",
            roughness: 1,
            seed: 102,
            points: [Point2D(x: 0, y: 0), Point2D(x: 90, y: 8)],
            startBinding: ArrowBinding(elementId: "starter-start", focus: 0.1, gap: 6),
            endBinding: ArrowBinding(elementId: "starter-decision", focus: -0.2, gap: 6),
            arrowheadEndStyle: .arrow
        )
        elements.append(.arrow(arrow1))
        elements.append(contentsOf: boundShape(
            id: "starter-decision",
            kind: .diamond,
            x: 180,
            y: -140,
            width: 190,
            height: 112,
            label: "Decision?",
            fill: "#ffec99",
            seed: 103
        ))
        let arrow2 = ArrowElement(
            id: "starter-arrow-2",
            x: 370,
            y: -88,
            width: 90,
            height: 8,
            strokeColor: "#1e1e1e",
            roughness: 1,
            seed: 104,
            points: [Point2D(x: 0, y: 0), Point2D(x: 90, y: 8)],
            startBinding: ArrowBinding(elementId: "starter-decision", focus: -0.1, gap: 6),
            endBinding: ArrowBinding(elementId: "starter-action", focus: -0.1, gap: 6),
            arrowheadEndStyle: .arrow
        )
        elements.append(.arrow(arrow2))
        elements.append(contentsOf: boundShape(
            id: "starter-action",
            kind: .rectangle,
            x: 460,
            y: -124,
            width: 170,
            height: 80,
            label: "Action",
            fill: "#a5d8ff",
            seed: 105,
            cornerRadius: 14
        ))
        return Snippet(
            id: "starter-flowchart",
            name: "Flowchart: Start → Decision → Action",
            packName: "Starter",
            elements: elements,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
    }

    private static func processCardSnippet() -> Snippet {
        let card = ShapeElement(
            id: "starter-card",
            x: -150,
            y: -70,
            width: 300,
            height: 140,
            strokeColor: "#1e1e1e",
            backgroundColor: "#e9ecef",
            roughness: 1,
            seed: 201,
            shapeKind: .rectangle,
            fillStyle: .solid,
            strokeStyle: .solid,
            cornerRadius: 18,
            roundness: .adaptive
        )
        let title = TextElement(
            id: "starter-card-title",
            x: -125,
            y: -46,
            width: 250,
            height: 32,
            strokeColor: "#1e1e1e",
            seed: 202,
            text: "Process Card",
            originalText: "Process Card",
            fontSize: 22,
            fontFamily: .handDrawn,
            textAlign: .center,
            verticalAlign: .top
        )
        let body = TextElement(
            id: "starter-card-body",
            x: -120,
            y: 12,
            width: 240,
            height: 28,
            strokeColor: "#495057",
            seed: 203,
            text: "Describe the next step",
            originalText: "Describe the next step",
            fontSize: 16,
            fontFamily: .normal,
            textAlign: .center,
            verticalAlign: .top
        )
        return Snippet(
            id: "starter-process-card",
            name: "Process Card",
            packName: "Starter",
            elements: [.shape(card), .text(title), .text(body)],
            createdAt: Date(timeIntervalSince1970: 1_700_000_010)
        )
    }

    private static func stickyNoteSnippet() -> Snippet {
        var elements: [CanvasElement] = []
        elements.append(contentsOf: boundShape(
            id: "starter-sticky",
            kind: .rectangle,
            x: -95,
            y: -95,
            width: 190,
            height: 190,
            label: "Note",
            fill: "#ffec99",
            seed: 301,
            cornerRadius: 6
        ))
        return Snippet(
            id: "starter-sticky-note",
            name: "Sticky Note",
            packName: "Starter",
            elements: elements,
            createdAt: Date(timeIntervalSince1970: 1_700_000_020)
        )
    }

    private static func checklistSnippet() -> Snippet {
        let title = TextElement(
            id: "starter-checklist-title",
            x: -120,
            y: -70,
            width: 240,
            height: 34,
            strokeColor: "#1e1e1e",
            seed: 401,
            text: "Checklist",
            originalText: "Checklist",
            fontSize: 24,
            fontFamily: .handDrawn,
            textAlign: .left,
            verticalAlign: .top
        )
        let ellipse1 = ShapeElement(
            id: "starter-check-1",
            x: -120,
            y: -16,
            width: 16,
            height: 16,
            strokeColor: "#1e1e1e",
            roughness: 1,
            seed: 402,
            shapeKind: .ellipse,
            fillStyle: .hachure
        )
        let item1 = TextElement(
            id: "starter-item-1",
            x: -92,
            y: -20,
            width: 200,
            height: 24,
            strokeColor: "#1e1e1e",
            seed: 403,
            text: "First item",
            originalText: "First item",
            fontSize: 18,
            fontFamily: .handDrawn
        )
        let ellipse2 = ShapeElement(
            id: "starter-check-2",
            x: -120,
            y: 20,
            width: 16,
            height: 16,
            strokeColor: "#1e1e1e",
            roughness: 1,
            seed: 404,
            shapeKind: .ellipse,
            fillStyle: .hachure
        )
        let item2 = TextElement(
            id: "starter-item-2",
            x: -92,
            y: 16,
            width: 200,
            height: 24,
            strokeColor: "#1e1e1e",
            seed: 405,
            text: "Second item",
            originalText: "Second item",
            fontSize: 18,
            fontFamily: .handDrawn
        )
        return Snippet(
            id: "starter-checklist",
            name: "Checklist",
            packName: "Starter",
            elements: [.text(title), .shape(ellipse1), .text(item1), .shape(ellipse2), .text(item2)],
            createdAt: Date(timeIntervalSince1970: 1_700_000_030)
        )
    }
}
