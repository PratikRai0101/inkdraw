import SwiftUI
import InkCore

/// Folder-backed monochrome Library shelf: sidebar Locations, breadcrumbs,
/// thumbnail grid, global FTS5 search, New Board / Notebook / Import PDF.
struct LibraryView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(WorkspaceCoordinator.self) private var coordinator

    @State private var section: LibrarySection = .location("default")
    @State private var currentLocationID: String = "default"
    @State private var relativePath: [String] = []
    @State private var items: [LibraryItem] = []

    @State private var isShowingNewSheet: Bool = false
    @State private var isShowingSearch: Bool = false
    @State private var isShowingFolderPicker: Bool = false
    @State private var isShowingNewFolderAlert: Bool = false
    @State private var newFolderName: String = ""
    @State private var renameTarget: LibraryItem?
    @State private var renameText: String = ""
    @State private var isShowingRenameAlert: Bool = false
    @State private var moveTarget: LibraryItem?
    @State private var isShowingMovePicker: Bool = false
    @State private var errorMessage: String?

    var body: some View {
        HStack(spacing: 0) {
            LocationSidebarView(
                section: $section,
                currentLocationID: $currentLocationID,
                relativePath: $relativePath,
                onMountFolder: { isShowingFolderPicker = true }
            )
            .frame(width: 236)

            Rectangle()
                .fill(MonochromeTheme.hairline)
                .frame(width: 1)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                breadcrumbBar
                DocumentGridView(
                    items: items,
                    section: section,
                    onAction: handleAction,
                    onNew: { isShowingNewSheet = true }
                )
            }
        }
        .background(MonochromeTheme.canvas.ignoresSafeArea())
        .onAppear {
            if environment.locations.location(id: currentLocationID) == nil {
                let defaultLocation = environment.locations.defaultLocation
                currentLocationID = defaultLocation.id
                section = .location(defaultLocation.id)
            }
            refresh()
        }
        .onChange(of: section) { _, _ in refresh() }
        .onChange(of: currentLocationID) { _, _ in refresh() }
        .onChange(of: environment.locations.locations) { _, _ in refresh() }
        .onChange(of: environment.locations.favorites) { _, _ in refreshIfNeeded() }
        .onChange(of: environment.locations.recentPaths) { _, _ in refreshIfNeeded() }
        .sheet(isPresented: $isShowingNewSheet) {
            NewDocumentSheet(
                folderURL: creationFolderURL,
                environment: environment
            ) { url in
                isShowingNewSheet = false
                refresh()
                coordinator.open(url: url, environment: environment)
            }
        }
        .sheet(isPresented: $isShowingSearch) {
            GlobalSearchView { hit in
                isShowingSearch = false
                coordinator.open(
                    url: hit.documentURL,
                    environment: environment,
                    highlight: WorkspaceCoordinator.HighlightRequest(
                        url: hit.documentURL,
                        pageIndex: hit.pageIndex,
                        worldRect: hit.worldRect
                    )
                )
            }
        }
        .sheet(isPresented: $isShowingFolderPicker) {
            FolderPickerView { url in
                isShowingFolderPicker = false
                mountFolder(url)
            }
        }
        .sheet(isPresented: $isShowingMovePicker) {
            FolderPickerView { destination in
                isShowingMovePicker = false
                moveTargetItem(to: destination)
            }
        }
        .alert("New Folder", isPresented: $isShowingNewFolderAlert) {
            TextField("Folder Name", text: $newFolderName)
            Button("Create") {
                createFolder()
            }
            Button("Cancel", role: .cancel) {
                newFolderName = ""
            }
        } message: {
            Text("Create a folder inside the current Location.")
        }
        .alert("Rename", isPresented: $isShowingRenameAlert) {
            TextField("Name", text: $renameText)
            Button("Rename") {
                confirmRename()
            }
            Button("Cancel", role: .cancel) {
                renameTarget = nil
            }
        } message: {
            Text("Enter a new name for this item.")
        }
        .alert(
            "Library Error",
            isPresented: Binding(
                get: { errorMessage != nil },
                set: { isPresented in
                    if !isPresented { errorMessage = nil }
                }
            )
        ) {
            Button("OK", role: .cancel) {
                errorMessage = nil
            }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    // MARK: - Top chrome

    private var topBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(sectionTitle)
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .foregroundStyle(MonochromeTheme.ink)
                    .lineLimit(1)
                Text(sectionSubtitle)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(MonochromeTheme.inkSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 12)

            Button {
                isShowingSearch = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13, weight: .medium))
                    Text("Search")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                    Text("⌘K")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(MonochromeTheme.inkTertiary)
                }
                .foregroundStyle(MonochromeTheme.ink)
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(
                    Capsule().fill(MonochromeTheme.chipSurface)
                )
            }
            .buttonStyle(.plain)
            .keyboardShortcut("k", modifiers: .command)
            .accessibilityLabel("Search Library")

            Button {
                newFolderName = ""
                isShowingNewFolderAlert = true
            } label: {
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(MonochromeTheme.ink)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(MonochromeTheme.chipSurface))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("New Folder")

            Button {
                isShowingNewSheet = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .semibold))
                    Text("New")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                }
                .foregroundStyle(MonochromeTheme.invertedInk)
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(Capsule().fill(MonochromeTheme.activeInk))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("New Board, Notebook or Import PDF")
        }
        .padding(.horizontal, 24)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }

    private var breadcrumbBar: some View {
        HStack(spacing: 6) {
            if case .location(let id) = section,
               let location = environment.locations.location(id: id)
            {
                breadcrumbButton(location.name, isCurrent: relativePath.isEmpty) {
                    relativePath = []
                    refresh()
                }
                ForEach(Array(relativePath.enumerated()), id: \.offset) { index, component in
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(MonochromeTheme.inkTertiary)
                    breadcrumbButton(
                        component,
                        isCurrent: index == relativePath.count - 1
                    ) {
                        relativePath = Array(relativePath.prefix(index + 1))
                        refresh()
                    }
                }
            } else {
                Image(systemName: sectionIcon)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(MonochromeTheme.inkTertiary)
                Text(sectionTitle)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(MonochromeTheme.inkSecondary)
            }
            Spacer()
            Text("\(items.count) \(items.count == 1 ? "item" : "items")")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(MonochromeTheme.inkTertiary)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 8)
    }

    private func breadcrumbButton(
        _ title: String,
        isCurrent: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: isCurrent ? .semibold : .medium, design: .rounded))
                .foregroundStyle(isCurrent ? MonochromeTheme.ink : MonochromeTheme.inkSecondary)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(
                    Capsule().fill(isCurrent ? MonochromeTheme.chipSurface : Color.clear)
                )
        }
        .buttonStyle(.plain)
    }

    private var sectionTitle: String {
        switch section {
        case .all:
            return "All Documents"
        case .recents:
            return "Recents"
        case .favorites:
            return "Favorites"
        case .location(let id):
            return environment.locations.location(id: id)?.name ?? "Location"
        }
    }

    private var sectionSubtitle: String {
        switch section {
        case .all:
            return "Every Board and Notebook across all Locations"
        case .recents:
            return "Recently opened documents"
        case .favorites:
            return "Starred Boards and Notebooks"
        case .location(let id):
            if let location = environment.locations.location(id: id) {
                if relativePath.isEmpty {
                    return location.kind == .default
                        ? "Default Location"
                        : "Mounted Location · \(location.url.lastPathComponent)"
                }
                return relativePath.joined(separator: " / ")
            }
            return "Location"
        }
    }

    private var sectionIcon: String {
        switch section {
        case .all: return "square.grid.2x2"
        case .recents: return "clock"
        case .favorites: return "star"
        case .location: return "folder"
        }
    }

    private var creationFolderURL: URL {
        let location = environment.locations.location(id: currentLocationID)
            ?? environment.locations.defaultLocation
        if case .location(let id) = section, id == location.id {
            return environment.locations.url(for: location, relativePath: relativePath)
        }
        return location.url
    }

    // MARK: - Actions

    @MainActor
    private func refresh() {
        if environment.locations.location(id: currentLocationID) == nil {
            currentLocationID = environment.locations.defaultLocation.id
        }
        if case .location(let id) = section, environment.locations.location(id: id) == nil {
            let fallback = environment.locations.defaultLocation.id
            currentLocationID = fallback
            section = .location(fallback)
            relativePath = []
        }
        items = environment.locations.items(
            in: section,
            locationID: currentLocationID,
            relativePath: relativePath
        )
    }

    private func refreshIfNeeded() {
        switch section {
        case .favorites, .recents:
            refresh()
        default:
            break
        }
    }

    private func handleAction(_ action: DocumentItemAction, item: LibraryItem) {
        switch action {
        case .open:
            if item.kind == .folder {
                if case .location = section {
                    relativePath.append(item.url.lastPathComponent)
                    refresh()
                } else {
                    let location = environment.locations.location(id: currentLocationID)
                        ?? environment.locations.defaultLocation
                    section = .location(location.id)
                    relativePath = [item.url.lastPathComponent]
                    refresh()
                }
            } else {
                coordinator.open(url: item.url, environment: environment)
            }

        case .rename:
            renameTarget = item
            renameText = item.name
            isShowingRenameAlert = true

        case .duplicate:
            do {
                _ = try environment.locations.duplicate(item)
                refresh()
            } catch {
                errorMessage = error.localizedDescription
            }

        case .move:
            moveTarget = item
            isShowingMovePicker = true

        case .delete:
            do {
                try environment.locations.delete(item)
                coordinator.closeTabs(matchingDeletedURL: item.url)
                environment.documents.closeSession(for: item.url)
                let deletedURL = item.url
                Task {
                    await environment.search.removeDocument(url: deletedURL)
                }
                refresh()
            } catch {
                errorMessage = error.localizedDescription
            }

        case .toggleFavorite:
            environment.locations.toggleFavorite(item)
            refresh()
        }
    }

    private func createFolder() {
        let folder = creationFolderURL
        let name = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        newFolderName = ""
        guard !name.isEmpty else { return }
        do {
            if case .location = section {
                _ = try environment.locations.createFolder(named: name, in: folder)
            } else {
                let location = environment.locations.location(id: currentLocationID)
                    ?? environment.locations.defaultLocation
                _ = try environment.locations.createFolder(named: name, in: location.url)
                section = .location(location.id)
                relativePath = []
            }
            refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func confirmRename() {
        guard let target = renameTarget else { return }
        renameTarget = nil
        do {
            if target.kind != .folder {
                environment.documents.existingSession(for: target.url)?.flush()
                coordinator.closeTabs(matchingDeletedURL: target.url)
                environment.documents.closeSession(for: target.url)
            }
            _ = try environment.locations.rename(target, to: renameText)
            refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func moveTargetItem(to destination: URL) {
        guard let target = moveTarget else { return }
        moveTarget = nil
        do {
            if target.kind != .folder {
                environment.documents.existingSession(for: target.url)?.flush()
                coordinator.closeTabs(matchingDeletedURL: target.url)
                environment.documents.closeSession(for: target.url)
            }
            _ = try environment.locations.move(target, to: destination)
            refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func mountFolder(_ url: URL) {
        do {
            try environment.locations.mountFolder(from: url)
            let targetPath = url.standardizedFileURL.path
            if let mounted = environment.locations.locations.first(where: {
                $0.kind == .mounted && $0.url.standardizedFileURL.path == targetPath
            }) ?? environment.locations.locations.last(where: { $0.kind == .mounted }) {
                currentLocationID = mounted.id
                relativePath = []
                section = .location(mounted.id)
            }
            refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
