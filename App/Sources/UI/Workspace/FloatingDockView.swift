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

    private let toolCount = 12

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
        toolButton(.select, systemImage: CanvasViewModel.Tool.select.systemImage)
        toolButton(.lasso, systemImage: CanvasViewModel.Tool.lasso.systemImage)
        toolButton(.pen, systemImage: CanvasViewModel.Tool.pen.systemImage)
        toolButton(.highlighter, systemImage: CanvasViewModel.Tool.highlighter.systemImage)
        toolButton(.eraser, systemImage: CanvasViewModel.Tool.eraser.systemImage)
        shapeToolButton
        toolButton(.arrow, systemImage: CanvasViewModel.Tool.arrow.systemImage)
        toolButton(.text, systemImage: CanvasViewModel.Tool.text.systemImage)
        toolButton(.laser, systemImage: CanvasViewModel.Tool.laser.systemImage)
        snippetButton
        divider
        inspectorButton
        moreMenu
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

    private var shapeToolButton: some View {
        let activeShape = viewModel.activeTool.shapeKind
        let isActive = activeShape != nil
        let currentKind = activeShape ?? viewModel.shapeKind
        let icon: String
        switch currentKind {
        case .rectangle: icon = "rectangle"
        case .diamond: icon = "diamond"
        case .ellipse: icon = "circle"
        case .triangle: icon = "triangle"
        case .line: icon = "line.diagonal"
        }
        return Menu {
            ForEach(ShapeKind.allCases, id: \.self) { kind in
                Button {
                    viewModel.selectShapeKind(kind)
                } label: {
                    Label(kindName(kind), systemImage: shapeIcon(kind))
                }
            }
        } label: {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(isActive ? MonochromeTheme.invertedInk : MonochromeTheme.ink)
                .frame(width: MonochromeTheme.controlSize, height: MonochromeTheme.controlSize)
                .background(
                    Circle().fill(isActive ? MonochromeTheme.activeInk : Color.clear)
                )
                .contentShape(Circle())
        }
        .accessibilityLabel("Shapes")
        .accessibilityValue(kindName(currentKind))
    }

    private func kindName(_ kind: ShapeKind) -> String {
        switch kind {
        case .rectangle: return "Rectangle"
        case .diamond: return "Diamond"
        case .ellipse: return "Ellipse"
        case .triangle: return "Triangle"
        case .line: return "Line"
        }
    }

    private func shapeIcon(_ kind: ShapeKind) -> String {
        switch kind {
        case .rectangle: return "rectangle"
        case .diamond: return "diamond"
        case .ellipse: return "circle"
        case .triangle: return "triangle"
        case .line: return "line.diagonal"
        }
    }

    private var inspectorButton: some View {
        let isActive = viewModel.isInspectorPresented
        return Button {
            viewModel.isInspectorPresented.toggle()
        } label: {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 16, weight: .medium))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(isActive ? MonochromeTheme.invertedInk : MonochromeTheme.ink)
                .frame(width: MonochromeTheme.controlSize, height: MonochromeTheme.controlSize)
                .background(
                    Circle().fill(isActive ? MonochromeTheme.activeInk : Color.clear)
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Inspector")
        .popover(
            isPresented: Binding(
                get: { viewModel.isInspectorPresented },
                set: { viewModel.isInspectorPresented = $0 }
            ),
            arrowEdge: popoverArrowEdge
        ) {
            InspectorPopoverView(viewModel: viewModel)
                .presentationCompactAdaptation(.popover)
        }
    }

    private var snippetButton: some View {
        let isActive = viewModel.isSnippetPickerPresented
        return Button {
            viewModel.isSnippetPickerPresented.toggle()
        } label: {
            Image(systemName: "square.on.square.dashed")
                .font(.system(size: 16, weight: .medium))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(isActive ? MonochromeTheme.invertedInk : MonochromeTheme.ink)
                .frame(width: MonochromeTheme.controlSize, height: MonochromeTheme.controlSize)
                .background(
                    Circle().fill(isActive ? MonochromeTheme.activeInk : Color.clear)
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Snippets")
        .popover(
            isPresented: Binding(
                get: { viewModel.isSnippetPickerPresented },
                set: { viewModel.isSnippetPickerPresented = $0 }
            ),
            arrowEdge: popoverArrowEdge
        ) {
            SnippetPickerPopover(viewModel: viewModel)
                .presentationCompactAdaptation(.popover)
        }
    }

    private var popoverArrowEdge: Edge {
        switch viewModel.dockEdge {
        case .top: return .bottom
        case .bottom: return .top
        case .left: return .trailing
        case .right: return .leading
        }
    }

    private var moreMenu: some View {
        Menu {
            Button {
                _ = viewModel.copySelectionToPasteboard()
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
            }
            .disabled(!viewModel.hasSelection)
            Button {
                _ = viewModel.pasteFromPasteboard()
            } label: {
                Label("Paste", systemImage: "doc.on.clipboard")
            }
            Button {
                viewModel.selectAll()
            } label: {
                Label("Select All", systemImage: "square.dashed")
            }
            Divider()
            Button {
                viewModel.toggleFingerDrawing()
            } label: {
                Label(
                    viewModel.allowsFingerDrawing ? "Finger Drawing: On" : "Finger Drawing: Off",
                    systemImage: "hand.point.up.left"
                )
            }
            Button {
                viewModel.isExportPresented = true
            } label: {
                Label("Export…", systemImage: "square.and.arrow.up")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 17, weight: .medium))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(MonochromeTheme.ink)
                .frame(width: MonochromeTheme.controlSize, height: MonochromeTheme.controlSize)
                .contentShape(Circle())
        }
        .accessibilityLabel("More options")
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
        let longSide = CGFloat(toolCount) * (MonochromeTheme.controlSize + 4) + 32
        let dockSize = horizontalLayout
            ? CGSize(width: longSide, height: MonochromeTheme.dockHeight)
            : CGSize(width: MonochromeTheme.dockHeight, height: longSide)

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
