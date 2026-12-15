import SwiftUI
import UIKit
import InkCore

/// Inline text editor positioned in screen coordinates from the Element's world
/// rect via `Camera2D`. Uses a real `UITextView` so the keyboard and Apple
/// Pencil Scribble both work inside canvas shapes and free text.
struct TextEditorOverlay: View {
    let viewModel: CanvasViewModel
    let canvasSize: CGSize

    var body: some View {
        if let session = viewModel.textEditing,
           let element = viewModel.elements.first(where: { $0.id == session.elementId }),
           case .text(let textElement) = element
        {
            GeometryReader { proxy in
                let layout = editorLayout(textElement: textElement, canvasSize: proxy.size)
                ZStack(alignment: .topLeading) {
                    Color.clear

                    ScribbleTextView(
                        text: Binding(
                            get: { currentText(for: session) },
                            set: { newText in viewModel.updateEditingText(newText) }
                        ),
                        fontSize: layout.fontSize,
                        textAlignment: uiAlignment(for: textElement.textAlign),
                        topInset: layout.topInset,
                        onCommit: { viewModel.commitTextEditingCurrent() }
                    )
                    .frame(width: layout.rect.width, height: layout.rect.height)
                    .background(
                        MonochromeTheme.pillSurface.opacity(0.97),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(MonochromeTheme.ink.opacity(0.45), lineWidth: 1)
                    )
                    .offset(x: layout.rect.minX, y: layout.rect.minY)

                    HStack(spacing: 6) {
                        Button {
                            viewModel.commitTextEditingCurrent()
                        } label: {
                            Text("Done")
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(MonochromeTheme.invertedInk)
                                .padding(.horizontal, 12)
                                .frame(height: 28)
                                .background(Capsule().fill(MonochromeTheme.activeInk))
                        }
                        .buttonStyle(.plain)

                        Button {
                            viewModel.cancelTextEditing()
                        } label: {
                            Text("Cancel")
                                .font(.system(size: 12, weight: .medium, design: .rounded))
                                .foregroundStyle(MonochromeTheme.ink)
                                .padding(.horizontal, 12)
                                .frame(height: 28)
                                .background(Capsule().fill(MonochromeTheme.chipSurface))
                        }
                        .buttonStyle(.plain)

                        Spacer()
                    }
                    .frame(width: layout.rect.width)
                    .offset(x: layout.rect.minX, y: max(layout.rect.minY - 36, 8))
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            }
            .ignoresSafeArea()
        }
    }

    private func currentText(for session: CanvasViewModel.TextEditingSession) -> String {
        if let element = viewModel.elements.first(where: { $0.id == session.elementId }),
           case .text(let text) = element
        {
            return text.text
        }
        return ""
    }

    private struct EditorLayout {
        var rect: CGRect
        var fontSize: CGFloat
        var topInset: CGFloat
    }

    private func editorLayout(textElement: TextElement, canvasSize: CGSize) -> EditorLayout {
        let zoom = max(viewModel.camera.zoom, 0.0001)
        var worldRect: Rect2D
        var isBound = false
        if let containerID = textElement.containerId,
           let container = viewModel.elements.first(where: { $0.id == containerID })
        {
            worldRect = Rect2D(
                x: container.x,
                y: container.y,
                width: container.width,
                height: container.height
            )
            isBound = true
        } else {
            worldRect = Rect2D(
                x: textElement.x,
                y: textElement.y,
                width: max(textElement.width, 160 / zoom),
                height: max(textElement.height, textElement.fontSize * 1.6)
            )
        }

        let topLeft = viewModel.camera.worldToScreen(
            Point2D(x: worldRect.minX, y: worldRect.minY)
        )
        let width = min(max(worldRect.width * zoom, 160), max(canvasSize.width - 16, 120))
        let height = min(max(worldRect.height * zoom, 44), max(canvasSize.height - 16, 80))
        let x = min(max(CGFloat(topLeft.x), 8), max(canvasSize.width - width - 8, 8))
        let y = min(max(CGFloat(topLeft.y), 44), max(canvasSize.height - height - 8, 44))
        let fontSize = max(14, CGFloat(textElement.fontSize) * zoom)
        let textHeight = max(CGFloat(textElement.height) * zoom, fontSize * 1.25)
        let topInset: CGFloat = isBound ? max(6, (height - textHeight) * 0.5) : 6
        return EditorLayout(
            rect: CGRect(x: x, y: y, width: width, height: height),
            fontSize: fontSize,
            topInset: topInset
        )
    }

    private func uiAlignment(for align: TextAlign) -> NSTextAlignment {
        switch align {
        case .left: return .left
        case .center: return .center
        case .right: return .right
        }
    }
}

// MARK: - UIKit text view bridge

private struct ScribbleTextView: UIViewRepresentable {
    @Binding var text: String
    let fontSize: CGFloat
    let textAlignment: NSTextAlignment
    let topInset: CGFloat
    let onCommit: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> UITextView {
        let textView = UITextView()
        textView.delegate = context.coordinator
        textView.backgroundColor = .clear
        textView.isScrollEnabled = false
        textView.textContainer.lineFragmentPadding = 4
        textView.textContainerInset = UIEdgeInsets(top: max(topInset, 4), left: 6, bottom: 6, right: 6)
        textView.autocorrectionType = .default
        textView.spellCheckingType = .default
        textView.typingAttributes = [:]
        textView.text = text
        textView.font = Self.font(size: fontSize)
        textView.textColor = UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(white: 0.96, alpha: 1)
                : UIColor(white: 0.07, alpha: 1)
        }
        textView.textAlignment = textAlignment
        textView.returnKeyType = .default
        return textView
    }

    func updateUIView(_ uiView: UITextView, context: Context) {
        context.coordinator.parent = self
        let font = Self.font(size: fontSize)
        if uiView.font != font {
            uiView.font = font
        }
        if uiView.textAlignment != textAlignment {
            uiView.textAlignment = textAlignment
        }
        let inset = UIEdgeInsets(top: max(topInset, 4), left: 6, bottom: 6, right: 6)
        if uiView.textContainerInset != inset {
            uiView.textContainerInset = inset
        }
        if uiView.markedTextRange == nil, uiView.text != text {
            uiView.text = text
        }
        if !context.coordinator.didFocus {
            context.coordinator.didFocus = true
            uiView.becomeFirstResponder()
        }
    }

    private static func font(size: CGFloat) -> UIFont {
        let clamped = max(size, 10)
        if let font = UIFont(name: "Noteworthy-Bold", size: clamped) {
            return font
        }
        return UIFont.systemFont(ofSize: clamped, weight: .regular)
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: ScribbleTextView
        var didFocus = false

        init(_ parent: ScribbleTextView) {
            self.parent = parent
        }

        func textViewDidChange(_ textView: UITextView) {
            if parent.text != textView.text {
                parent.text = textView.text
            }
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            if parent.text != textView.text {
                parent.text = textView.text
            }
        }
    }
}
