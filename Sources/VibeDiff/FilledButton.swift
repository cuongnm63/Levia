import AppKit
import VibeDiffCore

/// A button with a fill: pink for what is usually next, gray for the rest.
final class FilledButton: QuietButton {
    static let height: CGFloat = 34
    private let isMain: Bool
    var symbol: String? { didSet { if symbol != oldValue { changed() } } }
    /// Behind the title, in the font of the code.
    var detail = "" { didSet { if detail != oldValue { changed() } } }

    init(_ title: String, symbol: String? = nil, isMain: Bool = false, target: AnyObject? = nil, action: Selector? = nil) {
        (self.symbol, self.isMain) = (symbol, isMain)
        super.init(frame: .zero)
        self.title = title
        self.target = target
        self.action = action
        isBordered = false
        refusesFirstResponder = true
        setAccessibilityLabel(title)
        heightAnchor.constraint(equalToConstant: Self.height).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var title: String { didSet { if title != oldValue { changed() } } }
    override var isEnabled: Bool { didSet { if isEnabled != oldValue { needsDisplay = true } } }

    private func changed() {
        setAccessibilityLabel([title, detail].filter { !$0.isEmpty }.joined(separator: " "))
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    private var color: NSColor { isMain ? .white.withAlphaComponent(isEnabled ? 1 : 0.6) : isEnabled ? .labelColor : .tertiaryLabelColor }

    private var text: NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let text = NSMutableAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 13.5, weight: isMain ? .semibold : .medium), .foregroundColor: color, .paragraphStyle: style])
        if !detail.isEmpty { text.append(NSAttributedString(string: "  " + detail, attributes: [.font: ChatTheme.code(13), .foregroundColor: color, .paragraphStyle: style])) }
        return text
    }

    private var glyph: NSImage? { symbol.flatMap { Self.symbol($0, 13, color, weight: .medium) } }

    override var intrinsicContentSize: NSSize { NSSize(width: ceil(text.size().width) + 28 + (glyph.map { $0.size.width + 8 } ?? 0), height: Self.height) }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8), isLit = isEnabled && (isHovered || isHighlighted)
        (isMain ? (isLit ? Theme.fillHovered : Theme.fill).withAlphaComponent(isEnabled ? 1 : 0.4) : isLit ? Theme.badge : Theme.pressed).setFill()
        shape.fill()
        let text = text, image = glyph, mark = image.map { $0.size.width + 8 } ?? 0
        let width = min(ceil(text.size().width), bounds.width - 16 - mark), height = ceil(text.size().height)
        var x = ((bounds.width - width - mark) / 2).rounded()
        if let image {
            image.draw(in: NSRect(x: x, y: (bounds.height - image.size.height) / 2, width: image.size.width, height: image.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            x += mark
        }
        text.draw(with: NSRect(x: x, y: ((bounds.height - height) / 2).rounded(), width: width + 1, height: height), options: [.usesLineFragmentOrigin])
    }
}

/// A box in the color of the app, whatever the accent color of the system is.
final class CheckBox: NSButton {
    private static let side: CGFloat = 16
    private static let titleFont = NSFont.systemFont(ofSize: 13)

    init(_ title: String = "") {
        super.init(frame: .zero)
        setButtonType(.switch)
        self.title = title
        isBordered = false
        refusesFirstResponder = true
        setContentHuggingPriority(.required, for: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var title: String { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }
    override var intrinsicContentSize: NSSize {
        NSSize(width: Self.side + (title.isEmpty ? 0 : 7 + ceil((title as NSString).size(withAttributes: [.font: Self.titleFont]).width)), height: Self.side)
    }

    override func draw(_ dirtyRect: NSRect) {
        let box = NSRect(x: 0, y: (bounds.height - Self.side) / 2, width: Self.side, height: Self.side)
        let isEmpty = state == .off, shape = NSBezierPath(roundedRect: isEmpty ? box.insetBy(dx: 0.75, dy: 0.75) : box, xRadius: 5, yRadius: 5)
        if isEmpty {
            Theme.soft.withAlphaComponent(isHighlighted ? 1 : 0.6).setStroke()
            shape.lineWidth = 1.5
            shape.stroke()
        } else {
            Theme.fill.withAlphaComponent(isEnabled ? 1 : 0.5).setFill()
            shape.fill()
            let mark = NSBezierPath()
            mark.lineWidth = 1.8
            mark.lineCapStyle = .round
            mark.lineJoinStyle = .round
            func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: box.minX + x, y: isFlipped ? box.minY + y : box.maxY - y) }
            if state == .mixed {
                mark.move(to: point(4.5, 8))
                mark.line(to: point(11.5, 8))
            } else {
                mark.move(to: point(4.6, 8.4))
                mark.line(to: point(7, 10.8))
                mark.line(to: point(11.4, 5.6))
            }
            NSColor.white.setStroke()
            mark.stroke()
        }
        guard !title.isEmpty else { return }
        let text = NSAttributedString(string: title, attributes: [.font: Self.titleFont, .foregroundColor: isEnabled ? Theme.soft : .tertiaryLabelColor])
        text.draw(at: NSPoint(x: Self.side + 7, y: ((bounds.height - text.size().height) / 2).rounded()))
    }
}

extension LineCount {
    /// "+5 −7"; what is zero is left out.
    func text(size: CGFloat = 12.5) -> NSAttributedString {
        let font = ChatTheme.code(size), text = NSMutableAttributedString()
        if added > 0 { text.append(NSAttributedString(string: "+\(added)", attributes: [.font: font, .foregroundColor: Theme.addedCount])) }
        if removed > 0 { text.append(NSAttributedString(string: (added > 0 ? " " : "") + "\u{2212}\(removed)", attributes: [.font: font, .foregroundColor: Theme.removedCount])) }
        return text
    }
}

enum PathText {
    /// The folder softer than the name, in the font of the code.
    static func text(_ path: String, before: String = "", after: String = "", size: CGFloat = 13.5) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingMiddle
        let folder = (path as NSString).deletingLastPathComponent, regular = ChatTheme.code(size)
        let text = NSMutableAttributedString(string: before + (folder.isEmpty ? "" : folder + "/"), attributes: [.font: regular, .foregroundColor: Theme.soft])
        text.append(NSAttributedString(string: (path as NSString).lastPathComponent, attributes: [.font: NSFont.monospacedSystemFont(ofSize: size, weight: .bold), .foregroundColor: Theme.text]))
        if !after.isEmpty { text.append(NSAttributedString(string: after, attributes: [.font: regular, .foregroundColor: Theme.soft])) }
        text.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: text.length))
        return text
    }
}
