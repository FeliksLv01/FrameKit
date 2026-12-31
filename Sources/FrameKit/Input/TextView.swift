import AppKit

public final class TextView: NSTextView {
    public convenience init(_ text: NSAttributedString, editable: Bool = false) {
        self.init(frame: .zero)
        drawsBackground = false
        textStorage?.setAttributedString(text)
        isEditable = editable
        isSelectable = true
        isRichText = true
        allowsUndo = editable
    }
}
