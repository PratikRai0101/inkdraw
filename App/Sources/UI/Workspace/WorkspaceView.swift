import SwiftUI
import UIKit
import InkCore

/// Edge-to-edge Metal canvas plus adaptive floating monochrome chrome, top
/// collapsible tab bar, Notebook page rail, conflict banner and session backing.
struct WorkspaceView: View {
    let url: URL

    @Environment(AppEnvironment.self) private var environment
    @Environment(WorkspaceCoordinator.self) private var coordinator

    @State private var viewModel = CanvasViewModel()
    @State private var session: DocumentSession?
    @State private var loadError: String?
    @State private var didAttach: Bool = false
    @State private var isShowingPageRail: Bool = true
    @State private var isShowingOutline: Bool = false
    @State private var canvasSize: CGSize = .zero

    var body: some View {
        Group {
            if let loadError {
                errorView(loadError)
            } else {
                workspaceContent
            }
        }
        .task(id: url) {
            await MainActor.run {
                loadSession()
            }
        }
        .onChange(of: session?.revision) { _, _ in
            viewModel.sessionDidBroadcastChange()
            processPendingHighlightIfNeeded(size: canvasSize)
        }
        .onChange(of: coordinator.pendingHighlight) { _, _ in
            processPendingHighlightIfNeeded(size: canvasSize)
        }
        .onChange(of: canvasSize) { _, newSize in
            processPendingHighlightIfNeeded(size: newSize)
        }
        .task(id: viewModel.revision) {
            try? await Task.sleep(for: .milliseconds(950))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard didAttach, let session else { return }
                let strokes = viewModel.elements.compactMap { element -> StrokeElement? in
                    if case .stroke(let stroke) = element, !stroke.isDeleted, !stroke.isHighlighter {
                        return stroke
                    }
                    return nil
                }
                let pageIndex = viewModel.documentKind == .notebook ? viewModel.currentPageIndex : 0
                environment.scheduleOCRIndexing(
                    documentURL: session.url,
                    pageIndex: pageIndex,
                    strokes: strokes
                )
            }
        }
        .onDisappear {
            session?.flush()
        }
    }

    // MARK: - Main layout

    private var workspaceContent: some View {
        VStack(spacing: 0) {
            if !viewModel.isZenMode {
                DocumentTabBar()
            }

            GeometryReader { proxy in
                ZStack {
                    MonochromeTheme.canvas
                        .ignoresSafeArea()

                    InkCanvasRepresentable(
                        viewModel: viewModel,
                        isActiveTab: coordinator.activeTabID == url.standardizedFileURL.path
                    )
                    TextEditorOverlay(viewModel: viewModel, canvasSize: proxy.size)

                    if viewModel.isZenMode {
                        zenExitButton
                    } else {
                        overlays(containerSize: proxy.size)
                    }
                }
                .onAppear {
                    canvasSize = proxy.size
                    processPendingHighlightIfNeeded(size: proxy.size)
                }
                .onChange(of: proxy.size) { _, newSize in
                    canvasSize = newSize
                    processPendingHighlightIfNeeded(size: newSize)
                }
            }
        }
        .background(MonochromeTheme.canvas)
        .persistentSystemOverlays(viewModel.isZenMode ? .hidden : .automatic)
        .sheet(
            isPresented: Binding(
                get: { viewModel.isExportPresented },
                set: { viewModel.isExportPresented = $0 }
            )
        ) {
            ExportSheetView(viewModel: viewModel)
        }
    }

    @ViewBuilder
    private func overlays(containerSize: CGSize) -> some View {
        ZStack {
            topRightControls
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(.top, 10)
                .padding(.trailing, MonochromeTheme.overlayInset)

            if viewModel.documentKind == .notebook, isShowingPageRail {
                HStack {
                    NotebookPageRailView(
                        viewModel: viewModel,
                        isPresented: $isShowingPageRail,
                        onShowOutline: { isShowingOutline = true }
                    )
                    .padding(.leading, 12)
                    .padding(.top, 10)
                    .padding(.bottom, 104)
                    .popover(isPresented: $isShowingOutline, arrowEdge: .trailing) {
                        PDFOutlinePopover(viewModel: viewModel) { pdfPageIndex in
                            viewModel.jumpToPDFOutlineDestination(pdfPageIndex)
                            isShowingOutline = false
                        }
                        .presentationCompactAdaptation(.popover)
                    }
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }

            if let conflict = session?.conflict {
                ConflictBannerView(conflict: conflict) { resolution in
                    session?.resolveConflict(resolution)
                    viewModel.sessionDidBroadcastChange()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.top, 6)
            }

            dockCluster(containerSize: containerSize)
                .frame(
                    maxWidth: .infinity,
                    maxHeight: .infinity,
                    alignment: alignment(for: viewModel.dockEdge)
                )
                .padding(edgePadding(for: viewModel.dockEdge))
        }
    }

    // MARK: - Session loading

    @MainActor
    private func loadSession() {
        if didAttach {
            if let session {
                viewModel.attach(session: session)
            }
            return
        }
        do {
            let loaded = try environment.documents.session(for: url)
            session = loaded
            viewModel.attach(session: loaded)
            viewModel.onRequestGlobalSearch = { [weak coordinator] in
                coordinator?.isGlobalSearchPresented = true
            }
            viewModel.onOpenExternalURL = { target in
                UIApplication.shared.open(target)
            }
            didAttach = true
            loadError = nil
            processPendingHighlightIfNeeded(size: canvasSize)
        } catch {
            loadError = error.localizedDescription
        }
    }

    @MainActor
    private func processPendingHighlightIfNeeded(size: CGSize) {
        guard didAttach, let session, let request = coordinator.pendingHighlight else { return }
        guard request.url.standardizedFileURL.path == session.url.standardizedFileURL.path else { return }
        guard size.width > 1, size.height > 1 else { return }
        coordinator.pendingHighlight = nil
        viewModel.jumpToSearchHit(
            pageIndex: request.pageIndex,
            worldRect: request.worldRect,
            viewSize: size
        )
    }

    private func errorView(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(MonochromeTheme.inkSecondary)
            Text("Could not open document")
                .font(.system(size: 16, weight: .semibold, design: .rounded))
                .foregroundStyle(MonochromeTheme.ink)
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(MonochromeTheme.inkSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
            Button {
                coordinator.showLibrary()
            } label: {
                Text("Back to Library")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(MonochromeTheme.invertedInk)
                    .padding(.horizontal, 16)
                    .frame(height: 36)
                    .background(Capsule().fill(MonochromeTheme.activeInk))
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MonochromeTheme.canvas)
    }

    // MARK: - Dock + quick slots cluster

    @ViewBuilder
    private func dockCluster(containerSize: CGSize) -> some View {
        let dock = FloatingDockView(viewModel: viewModel, containerSize: containerSize)
        let slots = PenQuickSlotsView(viewModel: viewModel)
        switch viewModel.dockEdge {
        case .top:
            VStack(spacing: MonochromeTheme.clusterSpacing) {
                dock
                slots
            }
        case .bottom:
            VStack(spacing: MonochromeTheme.clusterSpacing) {
                slots
                dock
            }
        case .left:
            HStack(spacing: MonochromeTheme.clusterSpacing) {
                dock
                slots
            }
        case .right:
            HStack(spacing: MonochromeTheme.clusterSpacing) {
                slots
                dock
            }
        }
    }

    private func alignment(for edge: CanvasViewModel.DockEdge) -> Alignment {
        switch edge {
        case .top: return .top
        case .bottom: return .bottom
        case .left: return .leading
        case .right: return .trailing
        }
    }

    private func edgePadding(for edge: CanvasViewModel.DockEdge) -> EdgeInsets {
        switch edge {
        case .top:
            return EdgeInsets(top: 14, leading: 0, bottom: 0, trailing: 0)
        case .bottom:
            return EdgeInsets(top: 0, leading: 0, bottom: 14, trailing: 0)
        case .left:
            return EdgeInsets(top: 0, leading: MonochromeTheme.overlayInset, bottom: 0, trailing: 0)
        case .right:
            return EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: MonochromeTheme.overlayInset)
        }
    }

    // MARK: - Top-right minimal controls

    private var topRightControls: some View {
        HStack(spacing: 0) {
            controlButton(
                systemImage: "arrow.uturn.backward",
                label: "Undo",
                isDisabled: !viewModel.canUndo
            ) {
                viewModel.undo()
            }
            .disabled(!viewModel.canUndo)

            controlButton(
                systemImage: "arrow.uturn.forward",
                label: "Redo",
                isDisabled: !viewModel.canRedo
            ) {
                viewModel.redo()
            }
            .disabled(!viewModel.canRedo)

            controlDivider

            if viewModel.documentKind == .notebook {
                controlButton(
                    systemImage: "sidebar.left",
                    label: isShowingPageRail ? "Hide Page Rail" : "Show Page Rail",
                    isActive: isShowingPageRail
                ) {
                    withAnimation(.snappy(duration: 0.22)) {
                        isShowingPageRail.toggle()
                    }
                }
            }

            controlButton(
                systemImage: darkControlActive ? "sun.max.fill" : "moon.fill",
                label: darkControlLabel,
                isActive: darkControlActive
            ) {
                if viewModel.documentKind == .notebook {
                    viewModel.toggleNightReadingInvert()
                } else {
                    viewModel.toggleCanvasDarkMode()
                }
            }

            controlButton(
                systemImage: "square.and.arrow.up",
                label: "Export board, notebook or selection"
            ) {
                viewModel.isExportPresented = true
            }

            controlButton(
                systemImage: "arrow.up.left.and.arrow.down.right",
                label: "Enter Zen mode"
            ) {
                viewModel.toggleZenMode()
            }
        }
        .padding(5)
        .background(
            MonochromeTheme.pillBackground(
                RoundedRectangle(cornerRadius: 25, style: .continuous)
            )
        )
    }

    private var darkControlActive: Bool {
        viewModel.documentKind == .notebook ? viewModel.isNightReadingInvert : viewModel.isCanvasDarkMode
    }

    private var darkControlLabel: String {
        if viewModel.documentKind == .notebook {
            return viewModel.isNightReadingInvert
                ? "Turn off Night Reading Invert"
                : "Turn on Night Reading Invert"
        }
        return viewModel.isCanvasDarkMode
            ? "Switch to light canvas"
            : "Switch to dark canvas"
    }

    private func controlButton(
        systemImage: String,
        label: String,
        isDisabled: Bool = false,
        isActive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .medium))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(isDisabled ? MonochromeTheme.inkTertiary : MonochromeTheme.ink)
                .frame(width: 40, height: 40)
                .background(
                    Circle().fill(isActive ? MonochromeTheme.subtleFill : Color.clear)
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private var controlDivider: some View {
        Rectangle()
            .fill(MonochromeTheme.hairline)
            .frame(width: 1, height: 22)
            .padding(.horizontal, 2)
            .accessibilityHidden(true)
    }

    // MARK: - Zen mode

    private var zenExitButton: some View {
        Button {
            viewModel.toggleZenMode()
        } label: {
            Image(systemName: "arrow.down.right.and.arrow.up.left")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(MonochromeTheme.inkSecondary)
                .frame(width: 40, height: 40)
                .background(
                    MonochromeTheme.pillBackground(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                    )
                )
                .opacity(0.72)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Exit Zen mode")
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .padding(.top, 10)
        .padding(.trailing, MonochromeTheme.overlayInset)
    }
}
