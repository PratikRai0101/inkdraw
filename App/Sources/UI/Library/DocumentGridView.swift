import SwiftUI
import UIKit
import InkCore

enum DocumentItemAction {
    case open
    case rename
    case duplicate
    case move
    case delete
    case toggleFavorite
}

/// Thumbnail grid for folders, Boards and Notebooks.
struct DocumentGridView: View {
    let items: [LibraryItem]
    let section: LibrarySection
    let onAction: (DocumentItemAction, LibraryItem) -> Void
    let onNew: () -> Void

    private let columns = [
        GridItem(.adaptive(minimum: 168, maximum: 230), spacing: 20, alignment: .top),
    ]

    var body: some View {
        if items.isEmpty {
            emptyState
        } else {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 24) {
                    ForEach(items) { item in
                        DocumentGridCell(
                            item: item,
                            onAction: { action in onAction(action, item) }
                        )
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 22)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: emptyIcon)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(MonochromeTheme.inkTertiary)
            Text(emptyTitle)
                .font(.system(size: 16, weight: .semibold, design: .rounded))
                .foregroundStyle(MonochromeTheme.ink)
            Text(emptySubtitle)
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(MonochromeTheme.inkSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 330)
            Button(action: onNew) {
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .semibold))
                    Text("New Document")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                }
                .foregroundStyle(MonochromeTheme.invertedInk)
                .padding(.horizontal, 16)
                .frame(height: 38)
                .background(Capsule().fill(MonochromeTheme.activeInk))
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyIcon: String {
        switch section {
        case .favorites: return "star"
        case .recents: return "clock"
        default: return "folder"
        }
    }

    private var emptyTitle: String {
        switch section {
        case .favorites: return "No Favorites Yet"
        case .recents: return "No Recent Documents"
        default: return "This Folder Is Empty"
        }
    }

    private var emptySubtitle: String {
        switch section {
        case .favorites:
            return "Long-press any Board or Notebook and choose Add Favorite."
        case .recents:
            return "Open a Board or Notebook to see it here."
        default:
            return "Create a Board or Notebook, or import a PDF to start annotating."
        }
    }
}

private struct DocumentGridCell: View {
    let item: LibraryItem
    let onAction: (DocumentItemAction) -> Void

    var body: some View {
        Button {
            onAction(.open)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .topTrailing) {
                    preview
                        .frame(maxWidth: .infinity)
                        .aspectRatio(4 / 3, contentMode: .fit)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(MonochromeTheme.chipSurface)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(MonochromeTheme.hairline, lineWidth: 0.75)
                        )

                    if item.isFavorite {
                        Image(systemName: "star.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(MonochromeTheme.activeInk)
                            .padding(6)
                            .background(Circle().fill(MonochromeTheme.pillSurface))
                            .padding(6)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(MonochromeTheme.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(footer)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(MonochromeTheme.inkSecondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                onAction(.open)
            } label: {
                Label("Open", systemImage: "arrow.up.right.square")
            }
            if item.kind != .folder {
                Button {
                    onAction(.toggleFavorite)
                } label: {
                    Label(item.isFavorite ? "Remove Favorite" : "Add Favorite", systemImage: item.isFavorite ? "star.slash" : "star")
                }
            }
            Button {
                onAction(.rename)
            } label: {
                Label("Rename", systemImage: "pencil")
            }
            Button {
                onAction(.duplicate)
            } label: {
                Label("Duplicate", systemImage: "plus.square.on.square")
            }
            Button {
                onAction(.move)
            } label: {
                Label("Move to Folder…", systemImage: "folder")
            }
            Divider()
            Button(role: .destructive) {
                onAction(.delete)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private var preview: some View {
        switch item.kind {
        case .folder:
            ZStack {
                Image(systemName: "folder")
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(MonochromeTheme.inkSecondary)
            }
        case .board:
            DocumentThumbnailView(item: item, placeholderIcon: "rectangle.dashed")
        case .notebook:
            DocumentThumbnailView(item: item, placeholderIcon: "book.closed")
        }
    }

    private var footer: String {
        switch item.kind {
        case .folder:
            return "Folder"
        case .board:
            return "Board · \(relativeDate)"
        case .notebook:
            return "Notebook · \(relativeDate)"
        }
    }

    private var relativeDate: String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: item.modifiedAt, relativeTo: Date())
    }
}

/// Loads/generates a disk-cached PNG thumbnail for a Board or Notebook.
struct DocumentThumbnailView: View {
    let item: LibraryItem
    let placeholderIcon: String

    @Environment(AppEnvironment.self) private var environment
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: placeholderIcon)
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(MonochromeTheme.inkTertiary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(4)
        .task(id: item.modifiedAt) {
            await loadThumbnail()
        }
    }

    private func loadThumbnail() async {
        let url = item.url
        let modifiedAt = item.modifiedAt
        if let cached = ThumbnailCache.shared.image(for: url, modifiedAt: modifiedAt) {
            image = cached
            return
        }
        let source: ThumbnailSource? = await Task.detached(priority: .utility) { () -> ThumbnailSource? in
            switch item.kind {
            case .board:
                guard let data = try? FileCoordinatorStore.coordinatedRead(from: url),
                      let board = try? ExcalidrawCodec.decode(data)
                else { return nil }
                return .board(board)
            case .notebook:
                guard let package = try? FileCoordinatorStore.coordinatedReadPackage(at: url, {
                    try InkbookPackageCodec.load(from: $0)
                }) else { return nil }
                return .notebook(package, packageURL: url)
            case .folder:
                return nil
            }
        }.value
        guard let source else { return }
        let rendered = await MainActor.run {
            DocumentThumbnailRenderer.render(source: source)
        }
        if let rendered {
            ThumbnailCache.shared.store(rendered, for: url, modifiedAt: modifiedAt)
            image = rendered
        }
    }
}
