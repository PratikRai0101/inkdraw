import SwiftUI
import InkCore

/// Edge-to-edge Metal canvas plus adaptive floating monochrome chrome.
struct WorkspaceView: View {
    @State private var viewModel = CanvasViewModel()

    var body: some View {
        ZStack {
            MonochromeTheme.canvas
                .ignoresSafeArea()

            GeometryReader { proxy in
                ZStack {
                    InkCanvasRepresentable(viewModel: viewModel)
                    TextEditorOverlay(viewModel: viewModel, canvasSize: proxy.size)
                }
            }
            .ignoresSafeArea()

            if viewModel.isZenMode {
                zenExitButton
            } else {
                GeometryReader { proxy in
                    ZStack {
                        topRightControls
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                            .padding(.top, 10)
                            .padding(.trailing, MonochromeTheme.overlayInset)

                        dockCluster(containerSize: proxy.size)
                            .frame(
                                maxWidth: .infinity,
                                maxHeight: .infinity,
                                alignment: alignment(for: viewModel.dockEdge)
                            )
                            .padding(edgePadding(for: viewModel.dockEdge))
                    }
                }
            }
        }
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

            controlDivider

            controlButton(
                systemImage: viewModel.isCanvasDarkMode ? "sun.max.fill" : "moon.fill",
                label: viewModel.isCanvasDarkMode ? "Switch to light canvas" : "Switch to dark canvas",
                isActive: viewModel.isCanvasDarkMode
            ) {
                viewModel.toggleCanvasDarkMode()
            }

            controlButton(
                systemImage: "square.and.arrow.up",
                label: "Export board or selection"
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
