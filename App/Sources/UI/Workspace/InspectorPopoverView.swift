import SwiftUI
import UIKit
import InkCore

/// Compact monochrome popover for selected Elements or active style defaults.
struct InspectorPopoverView: View {
    let viewModel: CanvasViewModel

    private let fillSwatches: [String] = [
        "transparent", "#ffc9c9", "#b2f2bb", "#a5d8ff", "#ffec99",
    ]

    private var isArrowContext: Bool {
        if viewModel.primarySelectedElement != nil {
            if case .arrow = viewModel.primarySelectedElement { return true }
            return false
        }
        return viewModel.activeTool == .arrow
    }

    private var isTextContext: Bool {
        if let primary = viewModel.primarySelectedElement {
            if case .text = primary { return true }
            return false
        }
        return viewModel.activeTool == .text
    }

    private var isShapeContext: Bool {
        if let primary = viewModel.primarySelectedElement {
            if case .shape = primary { return true }
            return false
        }
        if case .shape = viewModel.activeTool { return true }
        return false
    }

    private var showsCornerRounding: Bool {
        if let primary = viewModel.primarySelectedElement {
            if case .shape(let shape) = primary { return shape.shapeKind == .rectangle }
            return false
        }
        return viewModel.shapeKind == .rectangle
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header

                section("Stroke") {
                    colorRow(
                        colors: Array(viewModel.favoriteColors.prefix(4)) + ["#f08c00", "#9c36b5"],
                        selectedHex: viewModel.styleStrokeColor,
                        allowTransparent: false
                    ) { hex in
                        viewModel.setStyleStrokeColor(hex)
                    }
                }

                if isShapeContext || viewModel.hasSelection {
                    section("Fill") {
                        colorRow(
                            colors: fillSwatches,
                            selectedHex: viewModel.styleBackgroundColor,
                            allowTransparent: true
                        ) { hex in
                            viewModel.setStyleBackgroundColor(hex)
                        }
                    }
                }

                section("Stroke Width") {
                    HStack(spacing: 6) {
                        ForEach(viewModel.penWidthPresets, id: \.self) { width in
                            chipButton(
                                title: widthLabel(width),
                                isSelected: abs(viewModel.styleStrokeWidth - width) < 0.01
                            ) {
                                viewModel.setStyleStrokeWidth(width)
                            }
                        }
                    }
                }

                section("Stroke Style") {
                    HStack(spacing: 6) {
                        ForEach(InkCore.StrokeStyle.allCases, id: \.self) { style in
                            chipButton(
                                title: styleTitle(style),
                                isSelected: viewModel.styleStrokeStyle == style
                            ) {
                                viewModel.setStyleStrokeStyle(style)
                            }
                        }
                    }
                }

                section("Roughness") {
                    HStack(spacing: 6) {
                        ForEach([0, 1, 2], id: \.self) { value in
                            chipButton(
                                title: roughnessTitle(value),
                                isSelected: viewModel.styleRoughness == value
                            ) {
                                viewModel.setStyleRoughness(value)
                            }
                        }
                    }
                }

                if isShapeContext || viewModel.hasSelection {
                    section("Fill Style") {
                        HStack(spacing: 6) {
                            ForEach(ShapeFillStyle.allCases, id: \.self) { style in
                                chipButton(
                                    title: fillStyleTitle(style),
                                    isSelected: viewModel.styleFillStyle == style
                                ) {
                                    viewModel.setStyleFillStyle(style)
                                }
                            }
                        }
                    }
                }

                if showsCornerRounding {
                    section("Corners") {
                        HStack(spacing: 6) {
                            chipButton(title: "Sharp", isSelected: !viewModel.styleCornerRounded) {
                                viewModel.setStyleCornerRounded(false)
                            }
                            chipButton(title: "Rounded", isSelected: viewModel.styleCornerRounded) {
                                viewModel.setStyleCornerRounded(true)
                            }
                        }
                    }
                }

                if isArrowContext {
                    section("Arrowheads") {
                        VStack(alignment: .leading, spacing: 8) {
                            arrowheadRow(title: "Start", selection: viewModel.styleArrowStart) { style in
                                viewModel.setStyleArrowStart(style)
                            }
                            arrowheadRow(title: "End", selection: viewModel.styleArrowEnd) { style in
                                viewModel.setStyleArrowEnd(style)
                            }
                            HStack(spacing: 6) {
                                ForEach(ArrowRoutingStyle.allCases, id: \.self) { routing in
                                    chipButton(
                                        title: routingTitle(routing),
                                        isSelected: viewModel.styleArrowRouting == routing
                                    ) {
                                        viewModel.setStyleArrowRouting(routing)
                                    }
                                }
                            }
                        }
                    }
                }

                if isTextContext {
                    section("Text") {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 6) {
                                ForEach(FontFamily.allCases, id: \.self) { family in
                                    chipButton(
                                        title: fontTitle(family),
                                        isSelected: viewModel.styleFontFamily == family
                                    ) {
                                        viewModel.setStyleFontFamily(family)
                                    }
                                }
                            }
                            HStack(spacing: 6) {
                                ForEach([16.0, 20.0, 28.0, 40.0], id: \.self) { size in
                                    chipButton(
                                        title: "\(Int(size))",
                                        isSelected: abs(viewModel.styleFontSize - size) < 0.5
                                    ) {
                                        viewModel.setStyleFontSize(size)
                                    }
                                }
                            }
                            HStack(spacing: 6) {
                                ForEach(TextAlign.allCases, id: \.self) { align in
                                    chipButton(
                                        title: alignTitle(align),
                                        isSelected: viewModel.styleTextAlign == align
                                    ) {
                                        viewModel.setStyleTextAlign(align)
                                    }
                                }
                            }
                        }
                    }
                }

                section("Opacity") {
                    HStack(spacing: 10) {
                        Slider(
                            value: Binding(
                                get: { viewModel.styleOpacity },
                                set: { viewModel.setStyleOpacity($0) }
                            ),
                            in: 0.05...1.0
                        )
                        .tint(MonochromeTheme.ink)
                        .disabled(!viewModel.hasSelection)
                        Text("\(Int((viewModel.styleOpacity * 100).rounded()))%")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(MonochromeTheme.inkSecondary)
                            .frame(width: 38, alignment: .trailing)
                    }
                }

                if viewModel.canConvertSelectedHandwritingToText {
                    section("Handwriting") {
                        Button {
                            Task {
                                _ = await viewModel.convertSelectedHandwritingToText()
                            }
                        } label: {
                            HStack(spacing: 8) {
                                if viewModel.isConvertingHandwriting {
                                    ProgressView()
                                        .controlSize(.small)
                                } else {
                                    Image(systemName: "text.viewfinder")
                                        .font(.system(size: 13, weight: .medium))
                                }
                                Text(viewModel.isConvertingHandwriting ? "Recognizing…" : "Convert Handwriting to Text")
                                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                                Spacer()
                            }
                            .foregroundStyle(MonochromeTheme.ink)
                            .padding(.horizontal, 10)
                            .frame(height: 34)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(MonochromeTheme.chipSurface)
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(viewModel.isConvertingHandwriting)
                    }
                }

                if viewModel.hasSelection {
                    section("Arrange") {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 6) {
                                chipButton(title: "Back", isSelected: false) {
                                    viewModel.sendToBackSelection()
                                }
                                chipButton(title: "Backward", isSelected: false) {
                                    viewModel.sendBackwardSelection()
                                }
                                chipButton(title: "Forward", isSelected: false) {
                                    viewModel.bringForwardSelection()
                                }
                                chipButton(title: "Front", isSelected: false) {
                                    viewModel.bringToFrontSelection()
                                }
                            }
                            HStack(spacing: 6) {
                                chipButton(title: "Align Left", isSelected: false) {
                                    viewModel.alignSelection(.left)
                                }
                                chipButton(title: "Center", isSelected: false) {
                                    viewModel.alignSelection(.centerHorizontal)
                                }
                                chipButton(title: "Align Top", isSelected: false) {
                                    viewModel.alignSelection(.top)
                                }
                            }
                            HStack(spacing: 6) {
                                chipButton(title: "Group", isSelected: false) {
                                    viewModel.groupSelection()
                                }
                                chipButton(title: "Ungroup", isSelected: false) {
                                    viewModel.ungroupSelection()
                                }
                                chipButton(
                                    title: viewModel.selectedElementsLocked ? "Unlock" : "Lock",
                                    isSelected: false
                                ) {
                                    viewModel.toggleLockSelection()
                                }
                            }
                            HStack(spacing: 6) {
                                chipButton(title: "Duplicate", isSelected: false) {
                                    viewModel.duplicateSelection()
                                }
                                chipButton(title: "Delete", isSelected: false) {
                                    viewModel.deleteSelection()
                                }
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
        .frame(width: 308, height: 530)
        .background(MonochromeTheme.pillSurface)
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Inspector")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(MonochromeTheme.ink)
                Text(subtitle)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(MonochromeTheme.inkSecondary)
            }
            Spacer()
            Button {
                viewModel.isInspectorPresented = false
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(MonochromeTheme.inkSecondary)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(MonochromeTheme.subtleFill))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close Inspector")
        }
    }

    private var subtitle: String {
        if viewModel.hasSelection {
            let count = viewModel.selectedElements.count
            return count == 1 ? "1 Element selected" : "\(count) Elements selected"
        }
        return "\(viewModel.activeTool.displayName) defaults"
    }

    // MARK: - Sections & controls

    @ViewBuilder
    private func section<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .tracking(0.8)
                .foregroundStyle(MonochromeTheme.inkTertiary)
            content()
        }
    }

    private func colorRow(
        colors: [String],
        selectedHex: String,
        allowTransparent: Bool,
        onSelect: @escaping (String) -> Void
    ) -> some View {
        HStack(spacing: 8) {
            ForEach(colors, id: \.self) { hex in
                let isSelected = selectedHex.caseInsensitiveCompare(hex) == .orderedSame
                Button {
                    onSelect(hex)
                } label: {
                    ZStack {
                        if hex == "transparent" {
                            Circle()
                                .fill(MonochromeTheme.chipSurface)
                            Image(systemName: "line.diagonal")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(MonochromeTheme.inkSecondary)
                        } else {
                            Circle().fill(MonochromeTheme.color(fromHex: hex))
                        }
                        Circle().strokeBorder(Color.black.opacity(0.14), lineWidth: 0.5)
                        if isSelected {
                            Circle()
                                .strokeBorder(MonochromeTheme.ink, lineWidth: 2)
                                .padding(-3)
                        }
                    }
                    .frame(width: 24, height: 24)
                    .frame(width: 32, height: 32)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(hex == "transparent" ? "Transparent" : hex)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
            ColorPicker(
                "",
                selection: Binding(
                    get: {
                        if selectedHex.lowercased() == "transparent" { return .clear }
                        return MonochromeTheme.color(fromHex: selectedHex)
                    },
                    set: { newColor in
                        guard allowTransparent else {
                            onSelect(MonochromeTheme.hexString(from: newColor))
                            return
                        }
                        let uiColor = UIColor(newColor)
                        var alpha: CGFloat = 1
                        if uiColor.getRed(nil, green: nil, blue: nil, alpha: &alpha), alpha < 0.05 {
                            onSelect("transparent")
                        } else {
                            onSelect(MonochromeTheme.hexString(from: newColor))
                        }
                    }
                ),
                supportsOpacity: false
            )
            .labelsHidden()
            .frame(width: 30, height: 30)
            Spacer(minLength: 0)
        }
    }

    private func chipButton(
        title: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(isSelected ? MonochromeTheme.invertedInk : MonochromeTheme.ink)
                .padding(.horizontal, 9)
                .frame(height: 28)
                .background(
                    Capsule().fill(isSelected ? MonochromeTheme.activeInk : MonochromeTheme.chipSurface)
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func arrowheadRow(
        title: String,
        selection: ArrowheadStyle,
        onSelect: @escaping (ArrowheadStyle) -> Void
    ) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(MonochromeTheme.inkSecondary)
                .frame(width: 34, alignment: .leading)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(ArrowheadStyle.allCases, id: \.self) { style in
                        chipButton(
                            title: arrowheadTitle(style),
                            isSelected: selection == style
                        ) {
                            onSelect(style)
                        }
                    }
                }
            }
        }
    }

    private func widthLabel(_ width: Double) -> String {
        if width <= 2.5 { return "Thin" }
        if width <= 5 { return "Bold" }
        return "Extra"
    }

    private func styleTitle(_ style: InkCore.StrokeStyle) -> String {
        switch style {
        case .solid: return "Solid"
        case .dashed: return "Dashed"
        case .dotted: return "Dotted"
        }
    }

    private func roughnessTitle(_ value: Int) -> String {
        switch value {
        case 0: return "Architect"
        case 1: return "Artist"
        default: return "Cartoonist"
        }
    }

    private func fillStyleTitle(_ style: ShapeFillStyle) -> String {
        switch style {
        case .hachure: return "Hachure"
        case .crossHatch: return "Cross"
        case .solid: return "Solid"
        case .zigzag: return "Zigzag"
        }
    }

    private func routingTitle(_ style: ArrowRoutingStyle) -> String {
        switch style {
        case .sharp: return "Sharp"
        case .curved: return "Curved"
        case .elbowed: return "Elbow"
        }
    }

    private func arrowheadTitle(_ style: ArrowheadStyle) -> String {
        switch style {
        case .none: return "None"
        case .arrow: return "Arrow"
        case .bar: return "Bar"
        case .dot: return "Dot"
        case .triangle: return "Triangle"
        case .crowfootOne: return "Crow 1"
        case .crowfootMany: return "Crow N"
        case .crowfootOneOrMany: return "Crow 1N"
        }
    }

    private func fontTitle(_ family: FontFamily) -> String {
        switch family {
        case .handDrawn: return "Hand"
        case .normal: return "Sans"
        case .code: return "Code"
        }
    }

    private func alignTitle(_ align: TextAlign) -> String {
        switch align {
        case .left: return "Left"
        case .center: return "Center"
        case .right: return "Right"
        }
    }
}
