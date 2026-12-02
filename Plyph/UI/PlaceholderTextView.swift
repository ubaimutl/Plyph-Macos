import AppKit

final class PlaceholderTextView: NSTextView {
    var placeholderString: String? {
        didSet { needsDisplay = true }
    }

    override func didChangeText() {
        super.didChangeText()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty,
              let placeholderString,
              !placeholderString.isEmpty else { return }

        let attributes: [NSAttributedString.Key: Any] = [
            .font: font ?? NSFont.systemFont(ofSize: NSFont.systemFontSize),
            .foregroundColor: NSColor.placeholderTextColor,
        ]
        let linePadding = textContainer?.lineFragmentPadding ?? 0
        placeholderString.draw(
            at: NSPoint(
                x: textContainerInset.width + linePadding,
                y: textContainerInset.height),
            withAttributes: attributes)
    }
}
