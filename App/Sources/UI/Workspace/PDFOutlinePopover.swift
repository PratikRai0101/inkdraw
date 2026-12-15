import SwiftUI
import InkCore

/// Hierarchical PDF Table of Contents popover driven by `PDFOutline`.
struct PDFOutlinePopover: View {
    let viewModel: CanvasViewModel
    let onSelect: (Int) -> Void

    var body: some View {
        let nodes = viewModel.pdfOutlineNodes
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Table of Contents")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(MonochromeTheme.ink)
                Spacer()
                Image(systemName: "list.bullet.indent")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(MonochromeTheme.inkSecondary)
            }
            if nodes.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "list.bullet.indent")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(MonochromeTheme.inkTertiary)
                    Text("This PDF has no outline.")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(MonochromeTheme.inkSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(nodes) { node in
                            PDFOutlineRow(node: node, depth: 0, onSelect: onSelect)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(14)
        .frame(width: 300, height: 380)
        .background(MonochromeTheme.pillSurface)
    }
}

private struct PDFOutlineRow: View {
    let node: PDFOutlineNode
    let depth: Int
    let onSelect: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button {
                if let pageIndex = node.pageIndex {
                    onSelect(pageIndex)
                }
            } label: {
                HStack(spacing: 6) {
                    if depth > 0 {
                        Rectangle()
                            .fill(Color.clear)
                            .frame(width: CGFloat(depth) * 12)
                    }
                    Image(systemName: node.children.isEmpty ? "doc.text" : "folder")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(MonochromeTheme.inkSecondary)
                    Text(node.title)
                        .font(.system(size: 12, weight: node.children.isEmpty ? .medium : .semibold, design: .rounded))
                        .foregroundStyle(node.pageIndex == nil ? MonochromeTheme.inkSecondary : MonochromeTheme.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    if let pageIndex = node.pageIndex {
                        Text("\(pageIndex + 1)")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(MonochromeTheme.inkTertiary)
                    }
                }
                .padding(.horizontal, 6)
                .frame(minHeight: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.clear)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(node.pageIndex == nil)

            ForEach(node.children) { child in
                PDFOutlineRow(node: child, depth: depth + 1, onSelect: onSelect)
            }
        }
    }
}
