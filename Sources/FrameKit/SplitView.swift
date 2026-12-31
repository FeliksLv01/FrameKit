import AppKit

public final class SplitView: NSSplitView {
    public convenience init(_ panes: [NSView], vertical: Bool = true,
                            divider: NSSplitView.DividerStyle = .thin) {
        self.init(frame: .zero)
        isVertical = vertical
        dividerStyle = divider
        for pane in panes { addArrangedSubview(pane) }
    }
}
