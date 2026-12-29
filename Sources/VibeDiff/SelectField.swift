import AppKit

/// A field that shows what is chosen and opens a list below itself, which typing filters.
final class SelectField: QuietButton {
    private static let height: CGFloat = 36, inset: CGFloat = 11, gap: CGFloat = 8
    var onOpen: (_ typed: String) -> Void = { _ in }
    private let symbol: String
    /// Nothing is chosen: the title says what to do.
    private var isEmpty = false

    init(_ symbol: String, label: String) {
        self.symbol = symbol
        super.init(frame: .zero)
        isBordered = false
        setAccessibilityLabel(label)
        setAccessibilityRole(.popUpButton)
        heightAnchor.constraint(equalToConstant: Self.height).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func show(_ title: String, isEmpty: Bool = false) {
        self.title = title
        self.isEmpty = isEmpty
        toolTip = title
        setAccessibilityValue(title)
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    // MARK: Opening

    override var acceptsFirstResponder: Bool { true }
    override func mouseDown(with event: NSEvent) { if isEnabled { onOpen("") } }
    override func performClick(_ sender: Any?) { if isEnabled { onOpen("") } }
    override func accessibilityPerformPress() -> Bool { performClick(nil); return isEnabled }
    override func accessibilityPerformShowMenu() -> Bool { accessibilityPerformPress() }

    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.isDisjoint(with: [.command, .control]), let first = event.characters?.unicodeScalars.first else { return super.keyDown(with: event) }
        switch Int(first.value) {
        case NSDownArrowFunctionKey, NSUpArrowFunctionKey, 0x20: onOpen("")
        case NSCarriageReturnCharacter, NSEnterCharacter: window?.defaultButtonCell?.performClick(nil)
        // Function keys, Tab and Esc go on.
        case 0xF700..., 0..<0x20, 0x7F: super.keyDown(with: event)
        default: onOpen(event.characters ?? "")
        }
    }

    // MARK: Drawing

    private static let font = NSFont.systemFont(ofSize: 14, weight: .medium)
    override var isEnabled: Bool { didSet { needsDisplay = true } }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill() }

    override var intrinsicContentSize: NSSize {
        let text = (title as NSString).size(withAttributes: [.font: Self.font]).width
        return NSSize(width: ceil(text) + 2 * Self.inset + 2 * Self.gap + 30, height: Self.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        (isEnabled && (isHovered || isOpen) ? Theme.fieldHovered : Theme.field).setFill()
        shape.fill()
        (isOpen ? Theme.accent : isHovered && isEnabled ? Theme.fieldEdge : Theme.separator).setStroke()
        shape.stroke()
        func draw(_ image: NSImage?, centeredAt x: CGFloat) {
            guard let image else { return }
            image.draw(in: NSRect(x: x - image.size.width / 2, y: (bounds.height - image.size.height) / 2, width: image.size.width, height: image.size.height),
                       from: .zero, operation: .sourceOver, fraction: isEnabled ? 1 : 0.5, respectFlipped: true, hints: nil)
        }
        draw(Self.symbol(symbol, 13, .secondaryLabelColor), centeredAt: Self.inset + 9)
        draw(Self.symbol("chevron.down", 10, .secondaryLabelColor, weight: .semibold), centeredAt: bounds.width - Self.inset - 5)
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingMiddle
        let text = NSAttributedString(string: title, attributes: [
            .font: Self.font, .paragraphStyle: style, .foregroundColor: isEnabled && !isEmpty ? NSColor.labelColor : .tertiaryLabelColor,
        ])
        let start = Self.inset + 18 + Self.gap, height = ceil(text.size().height)
        text.draw(with: NSRect(x: start, y: (bounds.height - height) / 2, width: bounds.width - start - Self.inset - 10 - Self.gap, height: height), options: [.usesLineFragmentOrigin])
    }
}

/// A word that is switched on and off, with others beside it.
/// A few choices beside each other, of which one is chosen.
final class ChoiceControl: NSControl {
    private static let font = NSFont.systemFont(ofSize: 13, weight: .medium)
    private let labels: [String]
    private let widths: [CGFloat]
    var selectedSegment = 0 {
        didSet {
            needsDisplay = true
            setAccessibilityValue(labels[selectedSegment])
        }
    }
    private var hovered: Int? { didSet { if hovered != oldValue { needsDisplay = true } } }

    init(labels: [String], label: String) {
        self.labels = labels
        widths = labels.map { ceil(($0 as NSString).size(withAttributes: [.font: Self.font]).width) + 24 }
        super.init(frame: .zero)
        setAccessibilityRole(.radioGroup)
        setAccessibilityLabel(label)
        setAccessibilityValue(labels[0])
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: widths.reduce(0, +) + 4, height: 28) }

    private func rect(_ index: Int) -> NSRect { NSRect(x: 2 + widths[..<index].reduce(0, +), y: 2, width: widths[index], height: bounds.height - 4) }
    private func index(at event: NSEvent) -> Int? {
        let point = convert(event.locationInWindow, from: nil)
        return labels.indices.first { rect($0).contains(point) }
    }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        Theme.field.setFill()
        shape.fill()
        Theme.separator.setStroke()
        shape.stroke()
        for (index, label) in labels.enumerated() {
            let rect = rect(index), isChosen = index == selectedSegment
            if isChosen || index == hovered {
                (isChosen ? Theme.badge : Theme.fieldHovered).setFill()
                NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
            }
            let text = NSAttributedString(string: label, attributes: [.font: Self.font, .foregroundColor: isChosen ? NSColor.labelColor : Theme.soft]), size = text.size()
            text.draw(at: NSPoint(x: (rect.midX - size.width / 2).rounded(), y: (rect.midY - size.height / 2).rounded()))
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        PointerArea.add(to: self, [.mouseEnteredAndExited, .mouseMoved, .activeInActiveApp])
    }

    override func mouseMoved(with event: NSEvent) { hovered = index(at: event) }
    override func mouseEntered(with event: NSEvent) { hovered = index(at: event) }
    override func mouseExited(with event: NSEvent) { hovered = nil }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled, let index = index(at: event), index != selectedSegment else { return }
        selectedSegment = index
        sendAction(action, to: target)
    }
}

final class OptionChip: QuietButton {
    private static let font = NSFont.systemFont(ofSize: 13)

    init(_ title: String, toolTip: String) {
        super.init(frame: .zero)
        self.title = title
        self.toolTip = toolTip
        isBordered = false
        setButtonType(.toggle)
        setAccessibilityRole(.checkBox)
        heightAnchor.constraint(equalToConstant: 28).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var state: NSControl.StateValue { didSet { needsDisplay = true } }
    override var isEnabled: Bool { didSet { needsDisplay = true } }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: 14, yRadius: 14).fill() }
    override var intrinsicContentSize: NSSize { NSSize(width: ceil((title as NSString).size(withAttributes: [.font: Self.font]).width) + 24, height: 28) }

    override func draw(_ dirtyRect: NSRect) {
        let isOn = state == .on, shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 13.5, yRadius: 13.5)
        (isOn ? Theme.track : isEnabled && isHovered ? Theme.fieldHovered : Theme.field).setFill()
        shape.fill()
        (isOn ? Theme.fill : Theme.separator).setStroke()
        shape.stroke()
        let text = NSAttributedString(string: title, attributes: [.font: Self.font, .foregroundColor: isEnabled ? NSColor.labelColor : .tertiaryLabelColor]), size = text.size()
        text.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2))
    }
}
