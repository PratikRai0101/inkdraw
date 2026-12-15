import SwiftUI
import UIKit
import InkCore

@main
struct InkDrawApp: App {
    var body: some Scene {
        WindowGroup {
            AppRootView()
        }
    }
}

/// Per-scene root: folder-backed Library or the multi-tab Workspace, with
/// shared app-lifetime services injected through the environment.
struct AppRootView: View {
    @State private var environment = AppEnvironment.shared
    @State private var coordinator = WorkspaceCoordinator()

    var body: some View {
        Group {
            if coordinator.isShowingLibrary || coordinator.tabs.isEmpty {
                LibraryView()
            } else {
                WorkspaceRootView()
            }
        }
        .environment(environment)
        .environment(coordinator)
        .onOpenURL { url in
            handleOpenURL(url)
        }
        .onContinueUserActivity("com.inkdraw.openDocument") { activity in
            handleContinueUserActivity(activity)
        }
    }

    // MARK: - Files / new-window URLs

    @MainActor
    private func handleOpenURL(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "excalidraw", "inkbook":
            let scoped = url.startAccessingSecurityScopedResource()
            let target = importIntoLibraryIfNeeded(url) ?? url
            if scoped { url.stopAccessingSecurityScopedResource() }
            coordinator.open(url: target, environment: environment)

        case "excalidrawlib":
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            _ = try? environment.snippets.importLibrary(from: url)
            coordinator.isShowingLibrary = true

        case "pdf":
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let imported = try? environment.locations.importPDF(
                from: url,
                into: environment.locations.defaultLocation.url
            ) {
                coordinator.open(url: imported, environment: environment)
            }

        default:
            break
        }
    }

    private func importIntoLibraryIfNeeded(_ url: URL) -> URL? {
        let standardized = url.standardizedFileURL
        for location in environment.locations.locations {
            let root = location.url.standardizedFileURL.path
            if standardized.path == root || standardized.path.hasPrefix(root + "/") {
                return standardized
            }
        }
        let folder = environment.locations.defaultLocation.url
        let ext = url.pathExtension.lowercased()
        let base = standardized.deletingPathExtension().lastPathComponent
        let destination = environment.locations.uniqueURL(
            named: base,
            fileExtension: ext,
            in: folder
        )
        do {
            try FileManager.default.copyItem(at: standardized, to: destination)
            return destination
        } catch {
            return nil
        }
    }

    private func handleContinueUserActivity(_ activity: NSUserActivity) {
        guard let urlString = activity.userInfo?["url"] as? String,
              let url = URL(string: urlString)
        else { return }
        coordinator.open(url: url, environment: environment)
    }
}

private struct WorkspaceRootView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(WorkspaceCoordinator.self) private var coordinator

    var body: some View {
        ZStack {
            MonochromeTheme.canvas.ignoresSafeArea()

            ForEach(coordinator.tabs) { tab in
                let isActive = coordinator.activeTabID == tab.id
                WorkspaceView(url: tab.url)
                    .opacity(isActive ? 1 : 0)
                    .allowsHitTesting(isActive)
                    .zIndex(isActive ? 1 : 0)
            }
        }
        .sheet(
            isPresented: Binding(
                get: { coordinator.isGlobalSearchPresented },
                set: { coordinator.isGlobalSearchPresented = $0 }
            )
        ) {
            GlobalSearchView { hit in
                coordinator.isGlobalSearchPresented = false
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
    }
}
