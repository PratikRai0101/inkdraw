import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Export sheet for PNG (2x/3x), vector SVG, raw `.excalidraw` JSON, clipboard
/// copy and iPadOS share sheet.
struct ExportSheetView: View {
    let viewModel: CanvasViewModel

    enum Format: String, CaseIterable, Identifiable {
        case png
        case svg
        case excalidraw
        case pdf

        var id: String { rawValue }
        var displayName: String {
            switch self {
            case .png: return "PNG"
            case .svg: return "SVG"
            case .excalidraw: return "Excalidraw"
            case .pdf: return "PDF"
            }
        }
        var fileExtension: String {
            switch self {
            case .png: return "png"
            case .svg: return "svg"
            case .excalidraw: return "excalidraw"
            case .pdf: return "pdf"
            }
        }
    }

    private var availableFormats: [Format] {
        viewModel.documentKind == .notebook ? Format.allCases : [.png, .svg, .excalidraw]
    }

    @State private var scope: CanvasExporter.Scope = .board
    @State private var format: Format = .png
    @State private var pngScale: CGFloat = 2
    @State private var background: CanvasExporter.ExportBackground = .themed
    @State private var applyDarkMode: Bool = false
    @State private var statusMessage: String?
    @State private var sharePayload: SharePayload?

    private var hasSelection: Bool {
        !viewModel.selectedIDs.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header

            if format != .pdf {
                section("Scope") {
                    HStack(spacing: 6) {
                        ForEach(CanvasExporter.Scope.allCases) { option in
                            chipButton(
                                title: option == .selection && !hasSelection ? "Selection (none)" : option.displayName,
                                isSelected: scope == option,
                                isDisabled: option == .selection && !hasSelection
                            ) {
                                scope = option
                            }
                        }
                    }
                }
            }

            section("Format") {
                HStack(spacing: 6) {
                    ForEach(availableFormats) { option in
                        chipButton(title: option.displayName, isSelected: format == option) {
                            format = option
                        }
                    }
                }
            }

            if format == .png || format == .svg {
                section("Background") {
                    HStack(spacing: 6) {
                        ForEach(CanvasExporter.ExportBackground.allCases) { option in
                            chipButton(title: option.displayName, isSelected: background == option) {
                                background = option
                            }
                        }
                    }
                }

                if format == .png {
                    section("Resolution") {
                        HStack(spacing: 6) {
                            chipButton(title: "2x", isSelected: pngScale == 2) { pngScale = 2 }
                            chipButton(title: "3x", isSelected: pngScale == 3) { pngScale = 3 }
                        }
                    }
                }

                Toggle(isOn: $applyDarkMode) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Excalidraw Dark Mode colors")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(MonochromeTheme.ink)
                        Text("Applies perceptual inversion; images stay uninverted")
                            .font(.system(size: 10, weight: .regular))
                            .foregroundStyle(MonochromeTheme.inkSecondary)
                    }
                }
                .tint(MonochromeTheme.activeInk)
            }

            if let statusMessage {
                Text(statusMessage)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(MonochromeTheme.inkSecondary)
                    .transition(.opacity)
            }

            Spacer(minLength: 0)

            VStack(spacing: 8) {
                Button {
                    exportAndShare()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 14, weight: .semibold))
                        Text("Export & Share")
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                    }
                    .foregroundStyle(MonochromeTheme.invertedInk)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(MonochromeTheme.activeInk)
                    )
                }
                .buttonStyle(.plain)

                HStack(spacing: 8) {
                    secondaryButton(title: "Copy PNG", systemImage: "doc.on.doc") {
                        let success = CanvasExporter.copyPNGToPasteboard(
                            viewModel: viewModel,
                            scope: scope,
                            scale: pngScale,
                            background: background,
                            applyDarkMode: applyDarkMode
                        )
                        flashStatus(success ? "PNG copied to clipboard" : "Nothing to copy")
                    }
                    secondaryButton(title: "Copy SVG", systemImage: "doc.on.doc") {
                        let success = CanvasExporter.copySVGToPasteboard(
                            viewModel: viewModel,
                            scope: scope,
                            background: background,
                            applyDarkMode: applyDarkMode
                        )
                        flashStatus(success ? "SVG copied to clipboard" : "Nothing to copy")
                    }
                }
            }
        }
        .padding(20)
        .frame(maxWidth: 460, maxHeight: 640)
        .background(MonochromeTheme.pillSurface)
        .presentationDetents([.medium, .large])
        .onAppear {
            if !availableFormats.contains(format) {
                format = .png
            }
        }
        .sheet(item: $sharePayload) { payload in
            ShareSheet(items: payload.items)
                .presentationDetents([.medium, .large])
        }
    }

    // MARK: - Pieces

    private var headerSubtitle: String {
        if format == .pdf {
            let count = viewModel.notebookPages.count
            return "\(count) \(count == 1 ? "Page" : "Pages") · Vector PDF"
        }
        return scope == .board
            ? "\(viewModel.elements.count) Elements"
            : "\(viewModel.selectedIDs.count) selected"
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Export")
                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                    .foregroundStyle(MonochromeTheme.ink)
                Text(headerSubtitle)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(MonochromeTheme.inkSecondary)
            }
            Spacer()
            Button {
                viewModel.isExportPresented = false
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(MonochromeTheme.inkSecondary)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(MonochromeTheme.subtleFill))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close Export")
        }
    }

    @ViewBuilder
    private func section<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .tracking(0.8)
                .foregroundStyle(MonochromeTheme.inkTertiary)
            content()
        }
    }

    private func chipButton(
        title: String,
        isSelected: Bool,
        isDisabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(
                    isDisabled
                        ? MonochromeTheme.inkTertiary
                        : (isSelected ? MonochromeTheme.invertedInk : MonochromeTheme.ink)
                )
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(
                    Capsule().fill(isSelected ? MonochromeTheme.activeInk : MonochromeTheme.chipSurface)
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func secondaryButton(
        title: String,
        systemImage: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .medium))
                Text(title)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
            }
            .foregroundStyle(MonochromeTheme.ink)
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(MonochromeTheme.chipSurface)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Export actions

    private func flashStatus(_ message: String) {
        withAnimation(.easeOut(duration: 0.18)) {
            statusMessage = message
        }
    }

    private func exportAndShare() {
        let data: Data?
        if format == .pdf {
            guard let pdfData = viewModel.exportNotebookPDFData() else {
                flashStatus("Nothing to export")
                return
            }
            data = pdfData
        } else {
            let elements = CanvasExporter.elements(for: viewModel, scope: scope)
            guard !elements.isEmpty else {
                flashStatus("Nothing to export")
                return
            }
            switch format {
            case .png:
                data = CanvasExporter.pngData(
                    viewModel: viewModel,
                    options: CanvasExporter.PNGExportOptions(
                        scope: scope,
                        scale: pngScale,
                        background: background,
                        applyDarkMode: applyDarkMode
                    )
                )
            case .svg:
                let svg = CanvasExporter.exportSVG(
                    viewModel: viewModel,
                    settings: CanvasExporter.SVGExportSettings(
                        scope: scope,
                        background: background,
                        applyDarkMode: applyDarkMode
                    )
                )
                data = Data(svg.utf8)
            case .excalidraw:
                data = try? CanvasExporter.exportExcalidrawData(viewModel: viewModel, scope: scope)
            case .pdf:
                data = nil
            }
        }
        guard let data else {
            flashStatus("Export failed")
            return
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("InkDraw-\(UUID().uuidString.prefix(8)).\(format.fileExtension)")
        do {
            try data.write(to: url, options: .atomic)
            sharePayload = SharePayload(items: [url])
            flashStatus("Ready to share")
        } catch {
            flashStatus("Could not write export file")
        }
    }
}

struct SharePayload: Identifiable {
    let id = UUID()
    let items: [Any]
}

/// UIKit share sheet bridge for iPadOS.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
