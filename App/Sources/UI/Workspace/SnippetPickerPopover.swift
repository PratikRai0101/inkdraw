import SwiftUI
import UniformTypeIdentifiers
import InkCore

/// Browse/search Snippets and `.excalidrawlib` packs, import a pack, save the
/// current selection as a Snippet, and tap to insert onto the active Board or Page.
struct SnippetPickerPopover: View {
    let viewModel: CanvasViewModel
    @Environment(AppEnvironment.self) private var environment

    @State private var query: String = ""
    @State private var snippetName: String = ""
    @State private var isShowingImporter: Bool = false
    @State private var statusMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            searchField

            if viewModel.hasSelection {
                saveSelectionSection
            }

            if let statusMessage {
                Text(statusMessage)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(MonochromeTheme.inkSecondary)
                    .lineLimit(2)
            }

            if filteredSnippets.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "square.on.square.dashed")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(MonochromeTheme.inkTertiary)
                    Text(query.isEmpty ? "No Snippets yet" : "No matching Snippets")
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(MonochromeTheme.inkSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(filteredPackNames, id: \.self) { pack in
                            packSection(pack)
                        }
                    }
                    .padding(.bottom, 8)
                }
            }
        }
        .padding(14)
        .frame(width: 372, height: 560)
        .background(MonochromeTheme.pillSurface)
        .fileImporter(
            isPresented: $isShowingImporter,
            allowedContentTypes: [UTType(filenameExtension: "excalidrawlib") ?? .json],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                do {
                    let added = try environment.snippets.importLibrary(from: url)
                    statusMessage = "Imported \(added.count) Snippet\(added.count == 1 ? "" : "s") from \(url.lastPathComponent)"
                } catch {
                    statusMessage = error.localizedDescription
                }
            case .failure(let error):
                statusMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Computed

    private var filteredSnippets: [Snippet] {
        environment.snippets.search(query)
    }

    private var filteredPackNames: [String] {
        var seen = Set<String>()
        var order: [String] = []
        for snippet in filteredSnippets where !seen.contains(snippet.packName) {
            seen.insert(snippet.packName)
            order.append(snippet.packName)
        }
        return order
    }

    // MARK: - Pieces

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Snippets")
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(MonochromeTheme.ink)
                Text("Drop reusable Elements onto any Board or Page")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(MonochromeTheme.inkSecondary)
            }
            Spacer()
            Button {
                isShowingImporter = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 10, weight: .semibold))
                    Text("Import")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                }
                .foregroundStyle(MonochromeTheme.ink)
                .padding(.horizontal, 8)
                .frame(height: 28)
                .background(Capsule().fill(MonochromeTheme.chipSurface))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Import .excalidrawlib")

            Button {
                viewModel.isSnippetPickerPresented = false
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(MonochromeTheme.inkSecondary)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(MonochromeTheme.subtleFill))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close Snippets")
        }
    }

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(MonochromeTheme.inkSecondary)
            TextField("Search Snippets…", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(MonochromeTheme.ink)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(MonochromeTheme.inkTertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 34)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(MonochromeTheme.chipSurface)
        )
    }

    private var saveSelectionSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("SAVE SELECTION")
                .font(.system(size: 9, weight: .semibold, design: .rounded))
                .tracking(0.8)
                .foregroundStyle(MonochromeTheme.inkTertiary)
            HStack(spacing: 6) {
                TextField("Snippet name", text: $snippetName)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(MonochromeTheme.ink)
                    .padding(.horizontal, 9)
                    .frame(height: 32)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(MonochromeTheme.chipSurface)
                    )
                Button {
                    let trimmed = snippetName.trimmingCharacters(in: .whitespacesAndNewlines)
                    if let snippet = environment.snippets.saveSnippet(
                        name: trimmed,
                        elements: viewModel.selectedElements
                    ) {
                        snippetName = ""
                        statusMessage = "Saved “\(snippet.name)” to \(snippet.packName)"
                    }
                } label: {
                    Text("Save")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(MonochromeTheme.invertedInk)
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .background(Capsule().fill(MonochromeTheme.activeInk))
                }
                .buttonStyle(.plain)
                .disabled(snippetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .opacity(snippetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1)
            }
        }
    }

    private func packSection(_ packName: String) -> some View {
        let snippets = filteredSnippets.filter { $0.packName == packName }
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(packName.uppercased())
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .tracking(0.8)
                    .foregroundStyle(MonochromeTheme.inkTertiary)
                Spacer()
                Text("\(snippets.count)")
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(MonochromeTheme.inkTertiary)
            }
            .contextMenu {
                if packName != "Starter" {
                    Button(role: .destructive) {
                        environment.snippets.deletePack(packName)
                    } label: {
                        Label("Delete Pack", systemImage: "trash")
                    }
                }
            }

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 154), spacing: 8, alignment: .top)],
                spacing: 8
            ) {
                ForEach(snippets) { snippet in
                    snippetCard(snippet)
                }
            }
        }
    }

    private func snippetCard(_ snippet: Snippet) -> some View {
        Button {
            if viewModel.insertSnippet(snippet) {
                viewModel.isSnippetPickerPresented = false
            }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Image(systemName: "square.on.square.dashed")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(MonochromeTheme.inkSecondary)
                    Spacer()
                    Text("\(snippet.elements.count) El")
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundStyle(MonochromeTheme.inkTertiary)
                }
                Text(snippet.name)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(MonochromeTheme.ink)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 72, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(MonochromeTheme.chipSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(MonochromeTheme.hairline, lineWidth: 0.75)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                if viewModel.insertSnippet(snippet) {
                    viewModel.isSnippetPickerPresented = false
                }
            } label: {
                Label("Insert", systemImage: "plus")
            }
            if snippet.packName != "Starter" {
                Button(role: .destructive) {
                    environment.snippets.deleteSnippet(id: snippet.id)
                } label: {
                    Label("Delete Snippet", systemImage: "trash")
                }
            }
        }
        .accessibilityLabel("Insert \(snippet.name)")
    }
}
