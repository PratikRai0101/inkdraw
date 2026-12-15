import SwiftUI
import InkCore

/// Minimalist monochrome pill dock that snaps to any workspace edge via drag.
struct FloatingDockView: View {
    let viewModel: CanvasViewModel
    let containerSize: CGSize

    @State private var dragTranslation: CGSize = .zero

    private var isVertical: Bool {
        viewModel.dockEdge == .left || viewModel.dockEdge == .right
    }

    var body: some View {
        Group {
            if isVertical {
                VStack(spacing: 4) {
                    grip
                    toolButtons
                }
            } else {
                HStack(spacing: 4) {
                    grip
                    toolButtons
                }
            }
        }
        .padding(MonochromeTheme.dockPadding)
        .background(
            MonochromeTheme.pillBackground(
                RoundedRectangle(cornerRadius: MonochromeTheme.dockCornerRadius, style: .continuous)
            )
        )
        .offset(dragTranslation)
        .simultaneousGesture(dragGesture)
        .animation(.spring(response: 0.34, dampingFraction: 0.84), value: viewModel.dockEdge)
        .animation(.interactiveSpring(response: 0.22, dampingFraction: 0.86), value: dragTranslation)
    }

    // MARK: - Pieces

    @ViewBuilder
    private var grip: some View {
        if isVertical {
            Capsule()
                .fill(MonochromeTheme.inkTertiary.opacity(0.75))
                .frame(width: 4, height: 18)
                .frame(width: 14, height: 22)
                .accessibilityHidden(true)
        } else {
            Capsule()
                .fill(MonochromeTheme.inkTertiary.opacity(0.75))
                .frame(width: 18, height: 4)
                .frame(width: 16, height: 24)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var toolButtons: some View {
        toolButton(.pen, systemImage: "pencil.tip")
        toolButton(.highlighter, systemImage: "highlighter")
        toolButton(.eraser, systemImage: "eraser")
        divider
        documentKindButton
        fingerDrawingButton
    }

    private var divider: some View {
        Rectangle()
            .fill(MonochromeTheme.hairline)
            .frame(width: isVertical ? 24 : 1, height: isVertical ? 1 : 24)
            .accessibilityHidden(true)
    }

    private func toolButton(_ tool: CanvasViewModel.Tool, systemImage: String) -> some View {
        let isActive = viewModel.activeTool == tool
        return Button {
            viewModel.selectTool(tool)
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .medium))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(isActive ? MonochromeTheme.invertedInk : MonochromeTheme.ink)
                .frame(width: MonochromeTheme.controlSize, height: MonochromeTheme.controlSize)
                .background(
                    Circle().fill(isActive ? MonochromeTheme.activeInk : Color.clear)
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tool.displayName)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private var documentKindButton: some View {
        let isNotebook = viewModel.documentKind == .notebook
        return Button {
            viewModel.toggleDocumentKind()
        } label: {
            Image(systemName: isNotebook ? "book.closed" : "rectangle")
                .font(.system(size: 16, weight: .medium))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(isNotebook ? MonochromeTheme.invertedInk : MonochromeTheme.ink)
                .frame(width: MonochromeTheme.controlSize, height: MonochromeTheme.controlSize)
                .background(
                    Circle().fill(isNotebook ? MonochromeTheme.activeInk : Color.clear)
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Document preview")
        .accessibilityValue(isNotebook ? "Notebook" : "Board")
        .accessibilityHint("Toggles between Board and Notebook preview")
    }

    private var fingerDrawingButton: some View {
        let isOn = viewModel.allowsFingerDrawing
        return Button {
            viewModel.toggleFingerDrawing()
        } label: {
            Image(systemName: "hand.point.up.left")
                .font(.system(size: 16, weight: .medium))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(isOn ? MonochromeTheme.invertedInk : MonochromeTheme.ink)
                .frame(width: MonochromeTheme.controlSize, height: MonochromeTheme.controlSize)
                .background(
                    Circle().fill(isOn ? MonochromeTheme.activeInk : Color.clear)
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Finger drawing")
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityHint("When on, a finger draws or erases with the active tool instead of panning")
    }

    // MARK: - Drag & snap

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .onChanged { value in
                dragTranslation = value.translation
            }
            .onEnded { value in
                let targetEdge = nearestEdge(for: value.translation)
                withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                    viewModel.setDockEdge(targetEdge)
                    dragTranslation = .zero
                }
            }
    }

    private func nearestEdge(for translation: CGSize) -> CanvasViewModel.DockEdge {
        let current = viewModel.dockEdge
        let horizontalLayout = current == .top || current == .bottom
        let dockSize = horizontalLayout
            ? CGSize(width: 228, height: MonochromeTheme.dockHeight)
            : CGSize(width: MonochromeTheme.dockHeight, height: 228)

        let baseCenter: CGPoint
        switch current {
        case .top:
            baseCenter = CGPoint(
                x: containerSize.width * 0.5,
                y: MonochromeTheme.overlayInset + dockSize.height * 0.5
            )
        case .bottom:
            baseCenter = CGPoint(
                x: containerSize.width * 0.5,
                y: containerSize.height - MonochromeTheme.overlayInset - dockSize.height * 0.5
            )
        case .left:
            baseCenter = CGPoint(
                x: MonochromeTheme.overlayInset + dockSize.width * 0.5,
                y: containerSize.height * 0.5
            )
        case .right:
            baseCenter = CGPoint(
                x: containerSize.width - MonochromeTheme.overlayInset - dockSize.width * 0.5,
                y: containerSize.height * 0.5
            )
        }

        let projected = CGPoint(
            x: baseCenter.x + translation.width,
            y: baseCenter.y + translation.height
        )
        let candidates: [(CanvasViewModel.DockEdge, CGFloat)] = [
            (.top, max(0, projected.y)),
            (.bottom, max(0, containerSize.height - projected.y)),
            (.left, max(0, projected.x)),
            (.right, max(0, containerSize.width - projected.x)),
        ]
        return candidates.min(by: { $0.1 < $1.1 })?.0 ?? current
    }
}
