import SwiftUI
import UIKit
import InkCore

/// Contextual quick slots shown next to the dock: four favorite color dots,
/// three stroke-width presets, and the pen-style switcher (Ballpoint, Fountain,
/// Brush) when a Pen or Highlighter is active; eraser options when erasing;
/// color/width slots for Shape/Arrow tools; color slots for Text.
struct PenQuickSlotsView: View {
    let viewModel: CanvasViewModel

    @State private var editingColorSlot: Int?

    var body: some View {
        Group {
            if showsSlots {
                content
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        MonochromeTheme.pillBackground(
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                        )
                    )
            }
        }
        .animation(.snappy(duration: 0.22), value: viewModel.activeTool)
    }

    private var showsSlots: Bool {
        switch viewModel.activeTool {
        case .pen, .highlighter, .eraser, .shape, .arrow, .text:
            return true
        case .select, .lasso, .laser:
            return false
        }
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.activeTool {
        case .pen, .highlighter:
            penSlots
        case .eraser:
            eraserSlots
        case .shape, .arrow:
            styleSlots
        case .text:
            textSlots
        case .select, .lasso, .laser:
            EmptyView()
        }
    }

    // MARK: - Pen / Highlighter slots

    private var penSlots: some View {
        HStack(spacing: 4) {
            favoriteColorDots
            divider
            widthPresets
            divider
            HStack(spacing: 2) {
                ForEach([PenStyle.ballpoint, .fountain, .brush], id: \.self) { style in
                    styleButton(style)
                }
            }
        }
    }

    private var favoriteColorDots: some View {
        HStack(spacing: 4) {
            ForEach(Array(viewModel.favoriteColors.enumerated()), id: \.offset) { index, hex in
                colorDot(index: index, hex: hex)
            }
        }
    }

    private var widthPresets: some View {
        HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { index in
                widthButton(index: index)
            }
        }
    }

    private var styleSlots: some View {
        HStack(spacing: 4) {
            favoriteColorDots
            divider
            widthPresets
        }
    }

    private var textSlots: some View {
        HStack(spacing: 4) {
            favoriteColorDots
            divider
            HStack(spacing: 2) {
                ForEach(FontFamily.allCases, id: \.self) { family in
                    fontButton(family)
                }
            }
        }
    }

    private var divider: some View {
        Rectangle()
            .fill(MonochromeTheme.hairline)
            .frame(width: 1, height: 22)
            .padding(.horizontal, 4)
            .accessibilityHidden(true)
    }

    private func colorDot(index: Int, hex: String) -> some View {
        let isSelected = viewModel.styleStrokeColor.caseInsensitiveCompare(hex) == .orderedSame
        return Button {
            viewModel.selectColor(hex)
        } label: {
            ZStack {
                Circle()
                    .fill(MonochromeTheme.color(fromHex: hex))
                    .frame(width: 20, height: 20)
                    .overlay(
                        Circle().strokeBorder(Color.black.opacity(0.12), lineWidth: 0.5)
                    )
                if isSelected {
                    Circle()
                        .strokeBorder(MonochromeTheme.ink, lineWidth: 2)
                        .frame(width: 28, height: 28)
                }
            }
            .frame(width: 32, height: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.45).onEnded { _ in
                editingColorSlot = index
            }
        )
        .popover(
            isPresented: Binding(
                get: { editingColorSlot == index },
                set: { isPresented in
                    if !isPresented, editingColorSlot == index {
                        editingColorSlot = nil
                    }
                }
            ),
            arrowEdge: .bottom
        ) {
            colorEditor(index: index)
                .presentationCompactAdaptation(.popover)
        }
        .accessibilityLabel("Favorite color \(index + 1)")
        .accessibilityValue(hex)
        .accessibilityHint("Double tap to select, long press to customize")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func colorEditor(index: Int) -> some View {
        let binding = Binding<Color>(
            get: {
                let hex = viewModel.favoriteColors.indices.contains(index)
                    ? viewModel.favoriteColors[index]
                    : "#1e1e1e"
                return MonochromeTheme.color(fromHex: hex)
            },
            set: { newColor in
                viewModel.setFavoriteColor(at: index, hex: MonochromeTheme.hexString(from: newColor))
            }
        )
        return VStack(alignment: .leading, spacing: 10) {
            Text("Favorite Color \(index + 1)")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(MonochromeTheme.ink)
            ColorPicker("Color", selection: binding, supportsOpacity: false)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(MonochromeTheme.ink)
        }
        .padding(14)
        .frame(width: 220)
        .background(MonochromeTheme.pillSurface)
    }

    private func widthButton(index: Int) -> some View {
        let isSelected = abs(viewModel.styleStrokeWidth - viewModel.penWidthPresets[index]) < 0.01
        let baseDiameter: CGFloat = [5, 8, 12][index]
        let isHighlighter = viewModel.activeTool == .highlighter
        let diameter = baseDiameter + (isHighlighter ? 2 : 0)
        return Button {
            viewModel.setStyleStrokeWidth(viewModel.penWidthPresets[index])
        } label: {
            ZStack {
                Circle()
                    .fill(isSelected ? MonochromeTheme.activeInk : MonochromeTheme.inkSecondary)
                    .frame(width: diameter, height: diameter)
            }
            .frame(width: 32, height: 36)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected ? MonochromeTheme.subtleFill : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Stroke width \(index + 1)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func styleButton(_ style: PenStyle) -> some View {
        let isSelected = viewModel.activeTool == .pen && viewModel.penStyle == style
        return Button {
            viewModel.selectPenStyle(style)
        } label: {
            Text(style.displayName)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(isSelected ? MonochromeTheme.invertedInk : MonochromeTheme.inkSecondary)
                .padding(.horizontal, 8)
                .frame(height: 30)
                .background(
                    Capsule().fill(isSelected ? MonochromeTheme.activeInk : Color.clear)
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(style.displayName)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func fontButton(_ family: FontFamily) -> some View {
        let isSelected = viewModel.styleFontFamily == family
        let label: String
        switch family {
        case .handDrawn: label = "Hand"
        case .normal: label = "Sans"
        case .code: label = "Code"
        }
        return Button {
            viewModel.setStyleFontFamily(family)
        } label: {
            Text(label)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(isSelected ? MonochromeTheme.invertedInk : MonochromeTheme.inkSecondary)
                .padding(.horizontal, 8)
                .frame(height: 30)
                .background(
                    Capsule().fill(isSelected ? MonochromeTheme.activeInk : Color.clear)
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(family.rawValue)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - Eraser slots

    private var eraserSlots: some View {
        HStack(spacing: 4) {
            ForEach(EraserMode.Kind.allCases, id: \.self) { kind in
                eraserKindButton(kind)
            }
            divider
            highlighterOnlyButton
        }
    }

    private func eraserKindButton(_ kind: EraserMode.Kind) -> some View {
        let isSelected = viewModel.eraserMode.kind == kind
        return Button {
            viewModel.eraserMode.kind = kind
        } label: {
            HStack(spacing: 5) {
                Image(systemName: kind == .stroke ? "eraser" : "scissors")
                    .font(.system(size: 12, weight: .medium))
                Text(kind.displayName)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
            }
            .foregroundStyle(isSelected ? MonochromeTheme.invertedInk : MonochromeTheme.ink)
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(
                Capsule().fill(isSelected ? MonochromeTheme.activeInk : Color.clear)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(kind.displayName) eraser")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var highlighterOnlyButton: some View {
        let isOn = viewModel.eraserMode.highlighterOnly
        return Button {
            viewModel.eraserMode.highlighterOnly.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 13, weight: .medium))
                Text("Highlighters only")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
            }
            .foregroundStyle(isOn ? MonochromeTheme.ink : MonochromeTheme.inkSecondary)
            .padding(.horizontal, 8)
            .frame(height: 32)
            .background(
                Capsule().fill(isOn ? MonochromeTheme.subtleFill : Color.clear)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Erase highlighters only")
        .accessibilityValue(isOn ? "On" : "Off")
    }
}
