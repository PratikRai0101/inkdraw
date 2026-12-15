import SwiftUI
import InkCore

/// Slim collapsible top Tab Bar for 1-tap switching between open Boards and
/// Notebooks, Library back button, Search (⌘K) and Open in New Window.
struct DocumentTabBar: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(WorkspaceCoordinator.self) private var coordinator

    var body: some View {
        HStack(spacing: 8) {
            Button {
                environment.documents.flushAll()
                coordinator.showLibrary()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(MonochromeTheme.ink)
                    .frame(width: 30, height: 28)
                    .background(Capsule().fill(MonochromeTheme.chipSurface))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back to Library")

            if !coordinator.isTabBarCollapsed {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(coordinator.tabs) { tab in
                            tabChip(tab)
                        }
                    }
                    .padding(.vertical, 2)
                }
            } else if let active = coordinator.activeTab {
                Text(title(for: active))
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(MonochromeTheme.ink)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }

            Spacer(minLength: 4)

            Button {
                coordinator.isGlobalSearchPresented = true
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(MonochromeTheme.inkSecondary)
                    .frame(width: 30, height: 28)
                    .background(Circle().fill(MonochromeTheme.chipSurface))
            }
            .buttonStyle(.plain)
            .keyboardShortcut("k", modifiers: .command)
            .accessibilityLabel("Search Documents")

            Button {
                withAnimation(.snappy(duration: 0.22)) {
                    coordinator.isTabBarCollapsed.toggle()
                }
            } label: {
                Image(systemName: coordinator.isTabBarCollapsed ? "chevron.down" : "chevron.up")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(MonochromeTheme.inkSecondary)
                    .frame(width: 30, height: 28)
                    .background(Circle().fill(MonochromeTheme.chipSurface))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(coordinator.isTabBarCollapsed ? "Expand Tab Bar" : "Collapse Tab Bar")

            if let active = coordinator.activeTab {
                Button {
                    coordinator.openInNewWindow(url: active.url)
                } label: {
                    Image(systemName: "plus.rectangle.on.rectangle")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(MonochromeTheme.inkSecondary)
                        .frame(width: 30, height: 28)
                        .background(Circle().fill(MonochromeTheme.chipSurface))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open in New Window")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(MonochromeTheme.pillSurface)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(MonochromeTheme.hairline)
                .frame(height: 0.75)
        }
    }

    private func title(for tab: WorkspaceCoordinator.OpenTab) -> String {
        environment.documents.existingSession(for: tab.url)?.title ?? tab.title
    }

    private func tabChip(_ tab: WorkspaceCoordinator.OpenTab) -> some View {
        let isActive = coordinator.activeTabID == tab.id
        return HStack(spacing: 0) {
            Button {
                coordinator.setActiveTab(tab.id)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: tab.kind == .notebook ? "book.closed" : "rectangle.dashed")
                        .font(.system(size: 10, weight: .medium))
                    Text(title(for: tab))
                        .font(.system(size: 12, weight: isActive ? .semibold : .medium, design: .rounded))
                        .lineLimit(1)
                }
                .foregroundStyle(isActive ? MonochromeTheme.invertedInk : MonochromeTheme.ink)
                .padding(.leading, 10)
                .padding(.trailing, 5)
                .frame(maxWidth: 190, minHeight: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                environment.documents.existingSession(for: tab.url)?.flush()
                coordinator.closeTab(tab.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(
                        isActive
                            ? MonochromeTheme.invertedInk.opacity(0.7)
                            : MonochromeTheme.inkSecondary
                    )
                    .frame(width: 20, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close Tab")
        }
        .background(
            Capsule().fill(isActive ? MonochromeTheme.activeInk : MonochromeTheme.chipSurface)
        )
        .clipShape(Capsule())
    }
}
