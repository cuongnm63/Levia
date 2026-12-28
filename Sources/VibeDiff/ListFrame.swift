import AppKit

/// What the lists with a screen of their own have in common: a title with its buttons, a note, the rows, and in place of these a message with a button.
final class ListFrame: NSView {
    let table = TreeTable()
    private let scroll = NSScrollView()
    let titleLabel: NSTextField
    /// Beside the one that refreshes.
    let buttons = NSStackView()
    let refreshButton = IconButton("arrow.clockwise", "Refresh", size: 22, pointSize: 13)
    let messageLabel = NSTextField(wrappingLabelWithString: "")
    /// Below the title, if the list has any.
    let tabs = FlowView(gap: NSSize(width: 2, height: 4))
    var showsTabs = false {
        didSet {
            tabs.isHidden = !showsTabs
            content.edgeInsets.bottom = showsTabs ? 8 : 0
        }
    }
    private let content = NSStackView()
    /// Above the list, while an older one can still be shown.
    let noteLabel = NSTextField(wrappingLabelWithString: "")
    let actionButton = NSButton(title: "", target: nil, action: nil)

    init(_ title: String) {
        titleLabel = NSTextField(labelWithString: title)
        super.init(frame: .zero)
        titleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        messageLabel.alignment = .center
        messageLabel.textColor = .secondaryLabelColor
        noteLabel.font = .systemFont(ofSize: 12)
        noteLabel.textColor = .secondaryLabelColor
        noteLabel.maximumNumberOfLines = 4
        noteLabel.lineBreakMode = .byTruncatingTail
        noteLabel.cell?.truncatesLastVisibleLine = true
        actionButton.bezelStyle = .push

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("row"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false

        let message = NSStackView(views: [messageLabel, actionButton])
        message.orientation = .vertical
        message.spacing = 10
        buttons.spacing = 4
        buttons.addArrangedSubview(refreshButton)
        let top = NSStackView(views: [titleLabel, NSView(), buttons]), line = HairlineView()
        tabs.isHidden = true
        for view in [tabs, noteLabel] as [NSView] { content.addArrangedSubview(view) }
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 4
        content.edgeInsets = NSEdgeInsets(top: 8, left: 14, bottom: 0, right: 10)
        content.detachesHiddenViews = true
        for view in [top, line, content, scroll, message] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: topAnchor), top.heightAnchor.constraint(equalToConstant: SidebarListController.headerHeight - 1),
            top.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16), top.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            line.topAnchor.constraint(equalTo: top.bottomAnchor), line.heightAnchor.constraint(equalToConstant: 1),
            line.leadingAnchor.constraint(equalTo: leadingAnchor), line.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.topAnchor.constraint(equalTo: line.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            tabs.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -24),
            noteLabel.widthAnchor.constraint(lessThanOrEqualTo: content.widthAnchor, constant: -22),
            scroll.topAnchor.constraint(equalTo: content.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            message.centerXAnchor.constraint(equalTo: centerXAnchor),
            message.centerYAnchor.constraint(equalTo: centerYAnchor),
            message.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -32),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    var note: String? {
        get { noteLabel.isHidden ? nil : noteLabel.stringValue }
        set {
            noteLabel.stringValue = newValue ?? ""
            noteLabel.isHidden = newValue == nil
        }
    }

    /// Scrolled as before after other rows came.
    func keepingPlace(_ change: () -> Void) {
        let origin = scroll.contentView.bounds.origin
        change()
        scroll.contentView.scroll(to: scroll.contentView.constrainBoundsRect(NSRect(origin: origin, size: scroll.contentView.bounds.size)).origin)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    func redrawCells() { table.enumerateAvailableRowViews { view, _ in view.subviews.forEach { $0.needsDisplay = true } } }
}

/// A soft fill in place of the accent color, on which the states would not be readable.
final class ReviewRowView: IslandRowView {}

/// Draws its two lines itself.
class ListCell: NSTableCellView {
    override var isFlipped: Bool { true }

    @discardableResult
    func draw(_ text: String, _ font: NSFont, _ color: NSColor, x: CGFloat, middle: CGFloat, width: CGFloat = .greatestFiniteMagnitude) -> CGFloat {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let line = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
        let size = line.size(), shown = min(ceil(size.width), max(0, width))
        line.draw(with: NSRect(x: x, y: middle - size.height / 2, width: shown, height: size.height), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        return x + shown
    }

    func draw(_ image: NSImage?, center: NSPoint) {
        guard let image else { return }
        image.draw(in: NSRect(x: center.x - image.size.width / 2, y: center.y - image.size.height / 2, width: image.size.width, height: image.size.height),
                   from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    func draw(group title: String, _ count: Int, _ isOpen: Bool) {
        let middle: CGFloat = 18
        var x = draw(title, .systemFont(ofSize: 13), Theme.soft, x: 16, middle: middle)
        x = draw(String(count), .monospacedDigitSystemFont(ofSize: 13, weight: .regular), .tertiaryLabelColor, x: x + 6, middle: middle)
        draw(ReviewLook.symbol(isOpen ? "chevron.down" : "chevron.right", .tertiaryLabelColor, size: 8, weight: .semibold), center: NSPoint(x: x + 11, y: middle))
    }

    /// The first line, with how long ago it changed.
    func draw(title: String, age date: Date, x: CGFloat, right: CGFloat, middle: CGFloat) {
        let age = NSAttributedString(string: ReviewLook.age(date), attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular), .foregroundColor: NSColor.tertiaryLabelColor])
        age.draw(at: NSPoint(x: right - age.size().width, y: middle - age.size().height / 2))
        draw(title, .systemFont(ofSize: 14, weight: .medium), .labelColor, x: x, middle: middle, width: right - age.size().width - 8 - x)
    }
}
