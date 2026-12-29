import AppKit

/// The panes lie flat beside each other, with a thin line between them.
enum Island {
    static let gap: CGFloat = 1
}

extension NSView {
    /// With a background of its own.
    func becomeIsland() {
        wantsLayer = true
        clipsToBounds = true
        let background = IslandBackground()
        background.translatesAutoresizingMaskIntoConstraints = false
        addSubview(background, positioned: .below, relativeTo: nil)
        NSLayoutConstraint.activate([
            background.topAnchor.constraint(equalTo: topAnchor), background.bottomAnchor.constraint(equalTo: bottomAnchor),
            background.leadingAnchor.constraint(equalTo: leadingAnchor), background.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }
}

extension NSWindow {
    /// Like the window of a project: one background, up to the top edge.
    func becomeFlat() {
        titlebarAppearsTransparent = true
        backgroundColor = Theme.background
    }

    /// A line below the title bar, above everything in the window.
    func addTitleLine() {
        guard let content = contentView else { return }
        let line = HairlineView()
        line.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(line)
        NSLayoutConstraint.activate([
            line.topAnchor.constraint(equalTo: content.topAnchor), line.heightAnchor.constraint(equalToConstant: 1),
            line.leadingAnchor.constraint(equalTo: content.leadingAnchor), line.trailingAnchor.constraint(equalTo: content.trailingAnchor),
        ])
    }
}

extension NSPopover {
    /// The background of the app in place of the material of macOS, also behind the arrow. After it is shown.
    func becomeFlat() {
        guard let frame = contentViewController?.view.window?.contentView?.superview, !frame.subviews.contains(where: { $0 is IslandBackground }) else { return }
        let background = IslandBackground(frame: frame.bounds)
        background.autoresizingMask = [.width, .height]
        frame.addSubview(background, positioned: .below, relativeTo: frame.subviews.first)
    }
}

/// One color, which a layer shows without a bitmap.
class IslandBackground: NSView {
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = Theme.background.cgColor }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// A line between two panes, or below a header.
final class HairlineView: IslandBackground {
    override func updateLayer() { layer?.backgroundColor = Theme.hairline.cgColor }
}

final class IslandSplitView: NSSplitView {
    override var dividerThickness: CGFloat { Island.gap }
    override var dividerColor: NSColor { Theme.hairline }
    override func drawDivider(in rect: NSRect) {
        Theme.hairline.setFill()
        rect.fill()
    }
}

/// Behind everything in the window, also below the toolbar.
final class FrameView: NSView {
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = Theme.background.cgColor }
}

/// A selected row, from edge to edge, whose text keeps its colors.
class IslandRowView: NSTableRowView {
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }

    override func drawSelection(in dirtyRect: NSRect) {
        (isEmphasized ? Theme.rowSelection : Theme.pressed).setFill()
        bounds.fill()
    }
}
