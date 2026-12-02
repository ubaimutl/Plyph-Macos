import AppKit
import SwiftUI

struct MacTextEditor: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String = ""
    var fontSize: CGFloat = 13.5
    var isEditable: Bool = true
    var wrapLines: Bool = true
    var focusOnAppear: Bool = false
    var submitOnEnter: Bool = false
    var onSubmit: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = !wrapLines
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder

        let textView = PlaceholderTextView()
        textView.placeholderString = placeholder
        textView.isEditable = isEditable
        textView.isSelectable = true
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.backgroundColor = .clear
        textView.font = .systemFont(ofSize: fontSize)
        textView.textColor = .labelColor
        textView.insertionPointColor = .controlAccentColor
        textView.textContainerInset = NSSize(width: 4, height: 6)
        textView.isVerticallyResizable = true
        textView.minSize = .zero
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude)
        textView.delegate = context.coordinator
        textView.string = text
        applyWrapping(wrapLines, to: textView, scroll: scroll)

        scroll.documentView = textView
        context.coordinator.textView = textView
        context.coordinator.scrollView = scroll

        if focusOnAppear {
            DispatchQueue.main.async {
                textView.window?.makeFirstResponder(textView)
            }
        }

        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scroll.documentView as? PlaceholderTextView else { return }

        if textView.string != text {
            let selected = textView.selectedRange()
            textView.string = text
            let clamped = min(selected.location, (text as NSString).length)
            textView.setSelectedRange(NSRange(location: clamped, length: 0))
        }
        textView.placeholderString = placeholder
        textView.isEditable = isEditable
        let targetFont = NSFont.systemFont(ofSize: fontSize)
        if textView.font != targetFont {
            textView.font = targetFont
        }
        applyWrapping(wrapLines, to: textView, scroll: scroll)
    }

    private func applyWrapping(_ wrap: Bool, to textView: NSTextView, scroll: NSScrollView) {
        let currentlyWrapping = textView.textContainer?.widthTracksTextView ?? true
        guard currentlyWrapping != wrap else { return }
        scroll.hasHorizontalScroller = !wrap
        textView.isHorizontallyResizable = !wrap
        textView.autoresizingMask = wrap ? [.width] : []
        if wrap {
            textView.textContainer?.containerSize = NSSize(
                width: max(1, scroll.contentSize.width),
                height: CGFloat.greatestFiniteMagnitude)
            textView.textContainer?.widthTracksTextView = true
        } else {
            textView.textContainer?.widthTracksTextView = false
            textView.textContainer?.containerSize = NSSize(
                width: 10_000,
                height: CGFloat.greatestFiniteMagnitude)
        }
        textView.needsLayout = true
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MacTextEditor
        weak var textView: PlaceholderTextView?
        weak var scrollView: NSScrollView?

        init(_ parent: MacTextEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView else { return }
            if parent.text != textView.string {
                parent.text = textView.string
            }
        }

        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)),
               parent.submitOnEnter
            {
                let flags = NSApp.currentEvent?.modifierFlags ?? []
                if !flags.contains(.shift) {
                    parent.onSubmit?()
                    return true
                }
            }
            if commandSelector == #selector(NSResponder.insertNewline(_:)),
               !parent.submitOnEnter,
               NSApp.currentEvent?.modifierFlags.contains(.command) == true
            {
                parent.onSubmit?()
                return true
            }
            return false
        }
    }
}
