import Foundation

/// Result of pasting a `ClipboardPayload` into a destination document.
public struct ClipboardPasteResult: Equatable, Sendable {
    public var elements: [CanvasElement]
    public var embeddedFiles: [String: ExcalidrawEmbeddedFile]

    public init(
        elements: [CanvasElement],
        embeddedFiles: [String: ExcalidrawEmbeddedFile] = [:]
    ) {
        self.elements = elements
        self.embeddedFiles = embeddedFiles
    }
}

/// Cross-mode Element clipboard payload (ADR-0005).
///
/// Carries the source mode and dark state so displayed colors can be mapped
/// cleanly between a Dark/Light Board and a Light/Cream/Dark Notebook Page.
/// Pasting always issues fresh Element IDs while preserving internal arrow
/// bindings, container-bound text, frames and group links.
public struct ClipboardPayload: Codable, Equatable, Sendable {
    public static let pasteboardType = "com.inkdraw.clipboard.elements"
    public static let textPrefix = "INKDRAW-ELEMENTS:"

    public var sourceMode: DocumentKind
    public var sourceIsDark: Bool
    public var elements: [CanvasElement]
    public var embeddedFiles: [String: ExcalidrawEmbeddedFile]

    public init(
        sourceMode: DocumentKind,
        sourceIsDark: Bool,
        elements: [CanvasElement],
        embeddedFiles: [String: ExcalidrawEmbeddedFile] = [:]
    ) {
        self.sourceMode = sourceMode
        self.sourceIsDark = sourceIsDark
        self.elements = elements
        self.embeddedFiles = embeddedFiles
    }

    public init(
        elements: [CanvasElement],
        sourceMode: DocumentKind,
        sourceIsDark: Bool,
        embeddedFiles: [String: ExcalidrawEmbeddedFile] = [:]
    ) {
        self.init(
            sourceMode: sourceMode,
            sourceIsDark: sourceIsDark,
            elements: elements,
            embeddedFiles: embeddedFiles
        )
    }

    // MARK: - Serialization

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    public static func decode(from data: Data) throws -> ClipboardPayload {
        try JSONDecoder().decode(ClipboardPayload.self, from: data)
    }

    // MARK: - Paste

    /// Maps stored colors from the source semantic context to the destination
    /// semantic context and returns fresh-ID Elements translated by `offset`.
    public func paste(
        into destinationMode: DocumentKind,
        destinationIsDark: Bool,
        destinationPaperTheme: PaperTheme? = nil,
        offset: Point2D = .zero
    ) -> ClipboardPasteResult {
        let sourceContext = Self.context(for: sourceMode, isDark: sourceIsDark)
        let destinationContext = Self.context(
            for: destinationMode,
            isDark: destinationIsDark,
            paperTheme: destinationPaperTheme
        )
        let shouldConvert = sourceContext != destinationContext

        let converted: [CanvasElement] = elements.map { element in
            // ADR-0005: embedded images are never color-converted or inverted.
            if case .image = element { return element }
            guard shouldConvert else { return element }
            var copy = element
            copy.strokeColor = ColorMath.convertStoredColor(
                copy.strokeColor,
                from: sourceContext,
                to: destinationContext
            )
            copy.backgroundColor = ColorMath.convertStoredColor(
                copy.backgroundColor,
                from: sourceContext,
                to: destinationContext
            )
            return copy
        }

        let pasted = ElementRemapper.remap(converted, translateBy: offset)
        return ClipboardPasteResult(elements: pasted, embeddedFiles: embeddedFiles)
    }

    /// Pastes the payload centered on `worldPoint`.
    public func paste(
        at worldPoint: Point2D,
        into destinationMode: DocumentKind,
        destinationIsDark: Bool,
        destinationPaperTheme: PaperTheme? = nil
    ) -> ClipboardPasteResult {
        let offset = ElementRemapper.centeredTranslation(of: elements, at: worldPoint)
        return paste(
            into: destinationMode,
            destinationIsDark: destinationIsDark,
            destinationPaperTheme: destinationPaperTheme,
            offset: offset
        )
    }

    // MARK: - Semantic contexts

    public static func context(for mode: DocumentKind, isDark: Bool) -> ColorMath.ColorContext {
        switch mode {
        case .board:
            return isDark ? .boardDark : .boardLight
        case .notebook:
            return .notebook(isDark ? .dark : .light)
        }
    }

    public static func context(
        for mode: DocumentKind,
        isDark: Bool,
        paperTheme: PaperTheme?
    ) -> ColorMath.ColorContext {
        switch mode {
        case .board:
            return isDark ? .boardDark : .boardLight
        case .notebook:
            if let paperTheme {
                return .notebook(paperTheme)
            }
            return .notebook(isDark ? .dark : .light)
        }
    }
}
