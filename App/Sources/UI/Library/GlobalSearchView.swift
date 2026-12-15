import SwiftUI
import InkCore

/// Global FTS5 search across every Location, jumping straight to matching
/// document, page and world-space highlight.
struct GlobalSearchView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    let onOpen: (SearchHit) -> Void

    @State private var query: String = ""
    @State private var results: [SearchHit] = []
    @State private var isSearching: Bool = false
    @State private var isIndexing: Bool = false
    @State private var didStartIndexing: Bool = false
    @FocusState private var isSearchFieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            searchField

            if isIndexing {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Updating search index…")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(MonochromeTheme.inkSecondary)
                }
            }

            if trimmedQuery.isEmpty {
                emptyHint
            } else if results.isEmpty, !isSearching {
                VStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(MonochromeTheme.inkTertiary)
                    Text("No matches for “\(trimmedQuery)”")
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(MonochromeTheme.inkSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(results) { hit in
                            resultRow(hit)
                        }
                    }
                    .padding(.bottom, 8)
                }
            }
        }
        .padding(20)
        .frame(maxWidth: 660, maxHeight: 580)
        .background(MonochromeTheme.pillSurface)
        .presentationDetents([.medium, .large])
        .task {
            isSearchFieldFocused = true
            guard !didStartIndexing else { return }
            didStartIndexing = true
            isIndexing = true
            await environment.reindexAll(force: false)
            isIndexing = false
            if !trimmedQuery.isEmpty {
                await runSearch()
            }
        }
        .task(id: query) {
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            await runSearch()
        }
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Search")
                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                    .foregroundStyle(MonochromeTheme.ink)
                Text("Titles, typed text, PDF pages and handwriting")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(MonochromeTheme.inkSecondary)
            }
            Spacer()
            Button {
                Task {
                    isIndexing = true
                    await environment.reindexAll(force: true)
                    isIndexing = false
                    await runSearch()
                }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(MonochromeTheme.inkSecondary)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(MonochromeTheme.subtleFill))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Rebuild search index")
            .disabled(isIndexing)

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
            .accessibilityLabel("Close Search")
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(MonochromeTheme.inkSecondary)
            TextField("Search Boards, Notebooks, PDFs, handwriting…", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 14, weight: .medium, design: .rounded))
                .foregroundStyle(MonochromeTheme.ink)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .focused($isSearchFieldFocused)
                .submitLabel(.search)
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(MonochromeTheme.inkTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear Search")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 42)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(MonochromeTheme.chipSurface)
        )
    }

    private var emptyHint: some View {
        VStack(spacing: 10) {
            Image(systemName: "text.magnifyingglass")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(MonochromeTheme.inkTertiary)
            Text("Search across every Location")
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(MonochromeTheme.ink)
            Text("Find Boards and Notebooks by title, typed text, PDF page text, or handwriting recognized by Vision OCR.")
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(MonochromeTheme.inkSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func resultRow(_ hit: SearchHit) -> some View {
        Button {
            onOpen(hit)
            dismiss()
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: sourceIcon(hit.source))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(MonochromeTheme.ink)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(MonochromeTheme.subtleFill))
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(hit.documentTitle)
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(MonochromeTheme.ink)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(sourceLabel(hit.source))
                            .font(.system(size: 9, weight: .semibold))
                            .tracking(0.6)
                            .foregroundStyle(MonochromeTheme.inkSecondary)
                            .padding(.horizontal, 7)
                            .frame(height: 20)
                            .background(Capsule().fill(MonochromeTheme.chipSurface))
                    }
                    Text(hit.matchText)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(MonochromeTheme.inkSecondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    HStack(spacing: 6) {
                        if showsPage(hit) {
                            Text("Page \(hit.pageIndex + 1)")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(MonochromeTheme.inkTertiary)
                        }
                        Text(hit.documentURL.deletingPathExtension().lastPathComponent)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(MonochromeTheme.inkTertiary)
                            .lineLimit(1)
                    }
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(MonochromeTheme.inkTertiary)
                    .padding(.top, 8)
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(MonochromeTheme.chipSurface.opacity(0.7))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func showsPage(_ hit: SearchHit) -> Bool {
        hit.source == .pdfText || hit.source == .handwriting || hit.pageIndex > 0
    }

    private func sourceIcon(_ source: SearchSource) -> String {
        switch source {
        case .title: return "doc.text"
        case .textElement: return "character.cursor.ibeam"
        case .pdfText: return "doc.richtext"
        case .handwriting: return "pencil.and.scribble"
        }
    }

    private func sourceLabel(_ source: SearchSource) -> String {
        switch source {
        case .title: return "TITLE"
        case .textElement: return "TEXT"
        case .pdfText: return "PDF"
        case .handwriting: return "HANDWRITING"
        }
    }

    private func runSearch() async {
        let current = query
        let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            results = []
            isSearching = false
            return
        }
        isSearching = true
        let hits = await environment.search.search(trimmed)
        if current == query {
            results = hits
        }
        isSearching = false
    }
}
