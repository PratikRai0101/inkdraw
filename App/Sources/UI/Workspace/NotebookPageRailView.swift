import SwiftUI
import InkCore

/// Collapsible page rail for Notebooks: page thumbnails, add page with
/// template/theme picker, duplicate, reorder, delete, Night Reading Invert
/// toggle and PDF TOC button.
struct NotebookPageRailView: View {
    let viewModel: CanvasViewModel
    @Binding var isPresented: Bool
    let onShowOutline: () -> Void

    @State private var isShowingAddPage: Bool = false
    @State private var newTemplate: PaperTemplate = .ruled
    @State private var newTheme: PaperTheme = .light

    var body: some View {
        VStack(spacing: 8) {
            header
            pageList
            footer
        }
        .frame(width: 164)
        .padding(.vertical, 10)
        .padding(.horizontal, 6)
        .background(
            MonochromeTheme.pillBackground(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
            )
        )
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 4) {
            Text("Pages")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(MonochromeTheme.ink)
            Spacer()
            Button {
                newTemplate = viewModel.paperTemplate
                newTheme = viewModel.paperTheme
                isShowingAddPage = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(MonochromeTheme.ink)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(MonochromeTheme.chipSurface))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Add Page")
            .popover(isPresented: $isShowingAddPage, arrowEdge: .trailing) {
                addPagePopover
                    .presentationCompactAdaptation(.popover)
            }

            Button {
                withAnimation(.snappy(duration: 0.22)) {
                    isPresented = false
                }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(MonochromeTheme.inkSecondary)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(MonochromeTheme.chipSurface))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Collapse Page Rail")
        }
        .padding(.horizontal, 4)
    }

    private var addPagePopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add Page")
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(MonochromeTheme.ink)
            VStack(alignment: .leading, spacing: 6) {
                Text("TEMPLATE")
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .tracking(0.8)
                    .foregroundStyle(MonochromeTheme.inkTertiary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 6)], spacing: 6) {
                    ForEach(PaperTemplate.allCases, id: \.self) { option in
                        chip(option.displayName, isSelected: newTemplate == option) {
                            newTemplate = option
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("THEME")
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .tracking(0.8)
                    .foregroundStyle(MonochromeTheme.inkTertiary)
                HStack(spacing: 6) {
                    ForEach(PaperTheme.allCases, id: \.self) { option in
                        chip(option.displayName, isSelected: newTheme == option) {
                            newTheme = option
                        }
                    }
                }
            }
            Button {
                viewModel.addNotebookPage(template: newTemplate, theme: newTheme)
                isShowingAddPage = false
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Add Page")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                }
                .foregroundStyle(MonochromeTheme.invertedInk)
                .frame(maxWidth: .infinity)
                .frame(height: 34)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(MonochromeTheme.activeInk))
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .frame(width: 244)
        .background(MonochromeTheme.pillSurface)
    }

    private func chip(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(isSelected ? MonochromeTheme.invertedInk : MonochromeTheme.ink)
                .padding(.horizontal, 8)
                .frame(height: 28)
                .background(
                    Capsule().fill(isSelected ? MonochromeTheme.activeInk : MonochromeTheme.chipSurface)
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Page list

    private var pageList: some View {
        List {
            ForEach(Array(viewModel.notebookPages.enumerated()), id: \.element.id) { index, page in
                pageRow(index: index, page: page)
                    .listRowInsets(EdgeInsets(top: 3, leading: 2, bottom: 3, trailing: 2))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private func pageRow(index: Int, page: NotebookPage) -> some View {
        let isCurrent = index == viewModel.currentPageIndex
        let previewPage: NotebookPage
        if isCurrent {
            var live = page
            live.elements = viewModel.elements
            live.template = viewModel.paperTemplate
            live.paperTheme = viewModel.paperTheme
            previewPage = live
        } else {
            previewPage = page
        }
        return Button {
            viewModel.switchNotebookPage(to: index)
        } label: {
            VStack(spacing: 4) {
                ZStack(alignment: .bottomTrailing) {
                    MiniPageThumbnail(page: previewPage, elements: previewPage.elements)
                        .frame(width: 72, height: 96)
                    if page.pdfAssetHash != nil {
                        Text("PDF")
                            .font(.system(size: 7, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.black.opacity(0.55)))
                            .padding(4)
                    }
                }
                Text("Page \(index + 1)")
                    .font(.system(size: 9, weight: isCurrent ? .semibold : .medium, design: .rounded))
                    .foregroundStyle(isCurrent ? MonochromeTheme.ink : MonochromeTheme.inkSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isCurrent ? MonochromeTheme.subtleFill : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if index > 0 {
                Button {
                    viewModel.moveNotebookPages(from: IndexSet(integer: index), to: index - 1)
                } label: {
                    Label("Move Page Up", systemImage: "arrow.up")
                }
            }
            if index < viewModel.notebookPages.count - 1 {
                Button {
                    viewModel.moveNotebookPages(from: IndexSet(integer: index), to: index + 2)
                } label: {
                    Label("Move Page Down", systemImage: "arrow.down")
                }
            }
            Button {
                viewModel.duplicateNotebookPage(at: index)
            } label: {
                Label("Duplicate Page", systemImage: "plus.square.on.square")
            }
            if viewModel.notebookPages.count > 1 {
                Button(role: .destructive) {
                    viewModel.deleteNotebookPage(at: index)
                } label: {
                    Label("Delete Page", systemImage: "trash")
                }
            }
        }
    }

    // MARK: - Footer controls

    private var footer: some View {
        HStack(spacing: 6) {
            Button {
                viewModel.toggleNightReadingInvert()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: viewModel.isNightReadingInvert ? "moon.fill" : "moon")
                        .font(.system(size: 11, weight: .medium))
                    Text("Night")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                }
                .foregroundStyle(
                    viewModel.isNightReadingInvert
                        ? MonochromeTheme.invertedInk
                        : MonochromeTheme.inkSecondary
                )
                .frame(maxWidth: .infinity)
                .frame(height: 28)
                .background(
                    Capsule().fill(
                        viewModel.isNightReadingInvert
                            ? MonochromeTheme.activeInk
                            : MonochromeTheme.chipSurface
                    )
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Toggle Night Reading Invert")

            if viewModel.hasPDFOutline {
                Button {
                    onShowOutline()
                } label: {
                    Image(systemName: "list.bullet.indent")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(MonochromeTheme.ink)
                        .frame(width: 30, height: 28)
                        .background(Circle().fill(MonochromeTheme.chipSurface))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("PDF Table of Contents")
            }
        }
        .padding(.horizontal, 4)
    }
}

/// Lightweight SwiftUI Canvas page thumbnail used in the page rail.
struct MiniPageThumbnail: View {
    let page: NotebookPage
    let elements: [CanvasElement]

    var body: some View {
        Canvas { context, size in
            let palette = MonochromeTheme.paperPalette(theme: page.paperTheme)
            let surface = Color(
                .sRGB,
                red: Double(palette.surface.x),
                green: Double(palette.surface.y),
                blue: Double(palette.surface.z),
                opacity: 1
            )
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(surface))

            let scale = min(size.width / CGFloat(max(page.width, 1)), size.height / CGFloat(max(page.height, 1)))
            let originX = (size.width - CGFloat(page.width) * scale) * 0.5
            let originY = (size.height - CGFloat(page.height) * scale) * 0.5
            func map(_ point: Point2D) -> CGPoint {
                CGPoint(
                    x: originX + CGFloat(point.x + page.width * 0.5) * scale,
                    y: originY + CGFloat(point.y + page.height * 0.5) * scale
                )
            }

            // Template lines.
            if page.template != .blank {
                let lineColor = Color(
                    .sRGB,
                    red: Double(palette.line.x),
                    green: Double(palette.line.y),
                    blue: Double(palette.line.z),
                    opacity: min(Double(palette.line.w) * 2.0, 0.35)
                )
                let spacing = MonochromeTheme.templateSpacing(for: page.template)
                let stepY = CGFloat(spacing) * scale
                if stepY > 3 {
                    var y = originY + stepY
                    while y < originY + CGFloat(page.height) * scale {
                        var line = Path()
                        line.move(to: CGPoint(x: originX, y: y))
                        line.addLine(to: CGPoint(x: originX + CGFloat(page.width) * scale, y: y))
                        context.stroke(line, with: .color(lineColor), lineWidth: 0.4)
                        y += stepY
                    }
                }
            }

            for element in elements where !element.isDeleted {
                switch element {
                case .stroke(let stroke):
                    let points = stroke.worldPoints.map { map($0.point) }
                    guard let first = points.first else { continue }
                    var path = Path()
                    path.move(to: first)
                    for point in points.dropFirst() {
                        path.addLine(to: point)
                    }
                    let color = MonochromeTheme.color(fromHex: stroke.strokeColor)
                        .opacity(stroke.isHighlighter ? 0.35 : min(max(stroke.opacity, 0), 1))
                    context.stroke(
                        path,
                        with: .color(color),
                        style: StrokeStyle(
                            lineWidth: max(CGFloat(stroke.strokeWidth) * scale, 0.6),
                            lineCap: .round,
                            lineJoin: .round
                        )
                    )

                case .shape(let shape):
                    let rect = CGRect(
                        x: originX + CGFloat(shape.x + page.width * 0.5) * scale,
                        y: originY + CGFloat(shape.y + page.height * 0.5) * scale,
                        width: CGFloat(shape.width) * scale,
                        height: CGFloat(shape.height) * scale
                    )
                    let path: Path
                    switch shape.shapeKind {
                    case .ellipse:
                        path = Path(ellipseIn: rect)
                    case .diamond:
                        var p = Path()
                        p.move(to: CGPoint(x: rect.midX, y: rect.minY))
                        p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
                        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
                        p.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
                        p.closeSubpath()
                        path = p
                    case .triangle:
                        var p = Path()
                        p.move(to: CGPoint(x: rect.midX, y: rect.minY))
                        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
                        p.closeSubpath()
                        path = p
                    case .line:
                        let local = ElementGeometry.localLinePoints(for: shape)
                        guard let first = local.first else { continue }
                        var p = Path()
                        p.move(to: map(Point2D(x: shape.x + first.x, y: shape.y + first.y)))
                        for point in local.dropFirst() {
                            p.addLine(to: map(Point2D(x: shape.x + point.x, y: shape.y + point.y)))
                        }
                        let color = MonochromeTheme.color(fromHex: shape.strokeColor)
                        context.stroke(p, with: .color(color), lineWidth: max(CGFloat(shape.strokeWidth) * scale, 0.5))
                        continue
                    case .rectangle:
                        path = Path(
                            roundedRect: rect,
                            cornerRadius: CGFloat(shape.effectiveCornerRadius) * scale
                        )
                    }
                    if shape.backgroundColor.lowercased() != "transparent", !shape.backgroundColor.isEmpty {
                        context.fill(
                            path,
                            with: .color(MonochromeTheme.color(fromHex: shape.backgroundColor).opacity(shape.opacity))
                        )
                    }
                    context.stroke(
                        path,
                        with: .color(MonochromeTheme.color(fromHex: shape.strokeColor).opacity(shape.opacity)),
                        lineWidth: max(CGFloat(shape.strokeWidth) * scale, 0.5)
                    )

                case .arrow(let arrow):
                    let local = arrow.points.count >= 2
                        ? arrow.points
                        : [Point2D(x: 0, y: 0), Point2D(x: arrow.width, y: arrow.height)]
                    guard let first = local.first else { continue }
                    var path = Path()
                    path.move(to: map(Point2D(x: arrow.x + first.x, y: arrow.y + first.y)))
                    for point in local.dropFirst() {
                        path.addLine(to: map(Point2D(x: arrow.x + point.x, y: arrow.y + point.y)))
                    }
                    let color = MonochromeTheme.color(fromHex: arrow.strokeColor).opacity(arrow.opacity)
                    context.stroke(
                        path,
                        with: .color(color),
                        style: StrokeStyle(
                            lineWidth: max(CGFloat(arrow.strokeWidth) * scale, 0.5),
                            lineCap: .round,
                            lineJoin: .round
                        )
                    )

                case .text(let text):
                    let trimmed = text.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { continue }
                    let fontSize = max(CGFloat(text.fontSize) * scale * 0.9, 3.2)
                    let position = map(Point2D(x: text.x, y: text.y))
                    context.draw(
                        Text(String(trimmed.prefix(48)).replacingOccurrences(of: "\n", with: " "))
                            .font(.system(size: fontSize, weight: .regular))
                            .foregroundColor(MonochromeTheme.color(fromHex: text.strokeColor)),
                        at: position,
                        anchor: .topLeading
                    )

                case .frame(let frame):
                    let rect = CGRect(
                        x: originX + CGFloat(frame.x + page.width * 0.5) * scale,
                        y: originY + CGFloat(frame.y + page.height * 0.5) * scale,
                        width: CGFloat(frame.width) * scale,
                        height: CGFloat(frame.height) * scale
                    )
                    context.stroke(
                        Path(rect),
                        with: .color(MonochromeTheme.color(fromHex: frame.strokeColor).opacity(0.6)),
                        lineWidth: 0.5
                    )

                case .image, .unknown:
                    break
                }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color.white)
        )
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(Color.black.opacity(0.14), lineWidth: 0.5)
        )
        .shadow(color: Color.black.opacity(0.12), radius: 3, x: 0, y: 1.5)
    }
}
