import SwiftUI
import UniformTypeIdentifiers
import InkCore

/// New Board / New Notebook (paper template + theme picker) / Import PDF sheet.
struct NewDocumentSheet: View {
    let folderURL: URL
    let environment: AppEnvironment
    let onCreated: (URL) -> Void

    @Environment(\.dismiss) private var dismiss

    enum Mode: String, CaseIterable, Identifiable {
        case board
        case notebook
        case pdf

        var id: String { rawValue }
        var title: String {
            switch self {
            case .board: return "Board"
            case .notebook: return "Notebook"
            case .pdf: return "Import PDF"
            }
        }
        var systemImage: String {
            switch self {
            case .board: return "rectangle.dashed"
            case .notebook: return "book.closed"
            case .pdf: return "doc.richtext"
            }
        }
    }

    @State private var mode: Mode = .board
    @State private var name: String = ""
    @State private var template: PaperTemplate = .ruled
    @State private var paperTheme: PaperTheme = .light
    @State private var selectedPDFURL: URL?
    @State private var isShowingPDFImporter: Bool = false
    @State private var isWorking: Bool = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header

            HStack(spacing: 6) {
                ForEach(Mode.allCases) { option in
                    chipButton(title: option.title, isSelected: mode == option) {
                        mode = option
                        errorMessage = nil
                    }
                }
            }

            switch mode {
            case .board:
                nameSection(
                    title: "Board Name",
                    placeholder: "Untitled Board"
                )
                Text("Boards are infinite Excalidraw-compatible `.excalidraw` files you can open anywhere.")
                    .font(.system(size: 11))
                    .foregroundStyle(MonochromeTheme.inkSecondary)

            case .notebook:
                nameSection(
                    title: "Notebook Name",
                    placeholder: "Untitled Notebook"
                )
                section("Paper Template") {
                    HStack(spacing: 6) {
                        ForEach(PaperTemplate.allCases, id: \.self) { option in
                            chipButton(title: option.displayName, isSelected: template == option) {
                                template = option
                            }
                        }
                    }
                }
                section("Paper Theme") {
                    HStack(spacing: 6) {
                        ForEach(PaperTheme.allCases, id: \.self) { option in
                            themeChip(option)
                        }
                    }
                }

            case .pdf:
                section("PDF to Import") {
                    Button {
                        isShowingPDFImporter = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "doc.badge.plus")
                                .font(.system(size: 18, weight: .medium))
                                .foregroundStyle(MonochromeTheme.ink)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(selectedPDFURL?.lastPathComponent ?? "Choose PDF…")
                                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                                    .foregroundStyle(MonochromeTheme.ink)
                                    .lineLimit(1)
                                Text("Creates a Notebook with every PDF page as a page backing.")
                                    .font(.system(size: 11))
                                    .foregroundStyle(MonochromeTheme.inkSecondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(MonochromeTheme.inkTertiary)
                        }
                        .padding(14)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(MonochromeTheme.chipSurface)
                        )
                    }
                    .buttonStyle(.plain)
                }
                Text("The PDF is stored once as a content-addressed asset inside the `.inkbook` package and its pages stay vector-sharp.")
                    .font(.system(size: 11))
                    .foregroundStyle(MonochromeTheme.inkSecondary)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(MonochromeTheme.ink)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(MonochromeTheme.subtleFill)
                    )
            }

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                Button {
                    dismiss()
                } label: {
                    Text("Cancel")
                        .font(.system(size: 14, weight: .medium, design: .rounded))
                        .foregroundStyle(MonochromeTheme.ink)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(MonochromeTheme.chipSurface)
                        )
                }
                .buttonStyle(.plain)

                Button {
                    create()
                } label: {
                    HStack(spacing: 8) {
                        if isWorking {
                            ProgressView()
                                .controlSize(.small)
                                .tint(MonochromeTheme.invertedInk)
                        }
                        Text(createTitle)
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
                .disabled(isWorking || (mode == .pdf && selectedPDFURL == nil))
                .opacity((mode == .pdf && selectedPDFURL == nil) ? 0.45 : 1)
            }
        }
        .padding(20)
        .frame(maxWidth: 480, maxHeight: 640)
        .background(MonochromeTheme.pillSurface)
        .presentationDetents([.medium, .large])
        .fileImporter(
            isPresented: $isShowingPDFImporter,
            allowedContentTypes: [.pdf],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                selectedPDFURL = urls.first
                errorMessage = nil
            case .failure(let error):
                errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Pieces

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("New")
                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                    .foregroundStyle(MonochromeTheme.ink)
                Text(folderLabel)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(MonochromeTheme.inkSecondary)
                    .lineLimit(1)
            }
            Spacer()
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(MonochromeTheme.inkSecondary)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(MonochromeTheme.subtleFill))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close New Document")
        }
    }

    private var folderLabel: String {
        "Creating in \(environment.locations.displayName(for: folderURL))"
    }

    private var createTitle: String {
        switch mode {
        case .board: return "Create Board"
        case .notebook: return "Create Notebook"
        case .pdf: return "Import PDF"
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

    private func nameSection(title: String, placeholder: String) -> some View {
        section(title) {
            TextField(placeholder, text: $name)
                .textFieldStyle(.plain)
                .font(.system(size: 14, weight: .medium, design: .rounded))
                .foregroundStyle(MonochromeTheme.ink)
                .padding(.horizontal, 12)
                .frame(height: 42)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(MonochromeTheme.chipSurface)
                )
        }
    }

    private func chipButton(
        title: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(isSelected ? MonochromeTheme.invertedInk : MonochromeTheme.ink)
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(
                    Capsule().fill(isSelected ? MonochromeTheme.activeInk : MonochromeTheme.chipSurface)
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func themeChip(_ option: PaperTheme) -> some View {
        let isSelected = paperTheme == option
        let swatch: Color
        switch option {
        case .light: swatch = Color(red: 0.988, green: 0.988, blue: 0.976)
        case .cream: swatch = Color(red: 0.969, green: 0.941, blue: 0.875)
        case .dark: swatch = Color(red: 0.078, green: 0.078, blue: 0.086)
        }
        return Button {
            paperTheme = option
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(swatch)
                    .frame(width: 14, height: 14)
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.16), lineWidth: 0.5))
                Text(option.displayName)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(isSelected ? MonochromeTheme.invertedInk : MonochromeTheme.ink)
            }
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(
                Capsule().fill(isSelected ? MonochromeTheme.activeInk : MonochromeTheme.chipSurface)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - Creation

    private func create() {
        errorMessage = nil
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let url: URL
            switch mode {
            case .board:
                url = try environment.locations.createBoard(
                    named: trimmed.isEmpty ? "Untitled Board" : trimmed,
                    in: folderURL
                )
            case .notebook:
                url = try environment.locations.createNotebook(
                    named: trimmed.isEmpty ? "Untitled Notebook" : trimmed,
                    in: folderURL,
                    template: template,
                    paperTheme: paperTheme
                )
            case .pdf:
                guard let selectedPDFURL else { return }
                isWorking = true
                defer { isWorking = false }
                url = try environment.locations.importPDF(
                    from: selectedPDFURL,
                    into: folderURL,
                    name: trimmed.isEmpty ? nil : trimmed
                )
            }
            onCreated(url)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
