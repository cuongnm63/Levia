import AppKit
import VibeDiffCore

/// A symbol and a word: a tab of the window, or what is in the bar at its bottom.
final class BarButton: QuietButton {
    enum Look { case tab, status }

    private let look: Look
    var symbol: NSImage? { didSet { changed() } }
    /// Behind the title, in the font of the code.
    var detail = "" { didSet { if detail != oldValue { changed() } } }
    var count = 0 { didSet { if count != oldValue { changed() } } }
    /// Something runs.
    var hasDot = false { didSet { if hasDot != oldValue { changed() } } }
    /// Only the symbol, unless it is chosen.
    var isShort = false { didSet { if isShort != oldValue { changed() } } }

    init(_ look: Look, _ title: String, symbol: NSImage? = nil, target: AnyObject? = nil, action: Selector? = nil) {
        self.look = look
        self.symbol = symbol
        super.init(frame: .zero)
        self.title = title
        self.target = target
        self.action = action
        setButtonType(.momentaryChange)
        isBordered = false
        refusesFirstResponder = true
        setAccessibilityLabel(title)
        setContentHuggingPriority(.required, for: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var title: String { didSet { if title != oldValue { changed() } } }
    override var state: NSControl.StateValue { didSet { if state != oldValue { changed() } } }

    private func changed() {
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    private var isTab: Bool { look == .tab }
    private var inset: CGFloat { isTab ? isShort ? 11 : 14 : 8 }
    private var gap: CGFloat { isTab ? 9 : 8 }

    private func text(_ color: NSColor, _ detailColor: NSColor) -> NSAttributedString {
        let text = NSMutableAttributedString()
        if !isShort || state == .on { text.append(NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: isTab ? 14 : 13, weight: isTab ? .medium : .regular), .foregroundColor: color])) }
        if !detail.isEmpty { text.append(NSAttributedString(string: "  " + detail, attributes: [.font: ChatTheme.code(12), .foregroundColor: detailColor])) }
        return text
    }

    private func badge(_ color: NSColor) -> NSAttributedString {
        NSAttributedString(string: count > 99 ? "99+" : String(count), attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold), .foregroundColor: color])
    }

    override var intrinsicContentSize: NSSize {
        var parts: [CGFloat] = []
        if hasDot { parts.append(8) }
        if let symbol { parts.append(symbol.size.width) }
        let width = text(.labelColor, .labelColor).size().width
        if width > 0 { parts.append(ceil(width)) }
        if count > 0 { parts.append(max(18, ceil(badge(.labelColor).size().width) + 10)) }
        return NSSize(width: 2 * inset + parts.reduce(0, +) + gap * CGFloat(max(0, parts.count - 1)), height: isTab ? 36 : 26)
    }

    override func drawBackground() {
        guard isTab, state == .on else { return super.drawBackground() }
        Theme.track.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10).fill()
    }

    override func draw(_ dirtyRect: NSRect) {
        drawBackground()
        let isOn = state == .on, color: NSColor = isOn || !isTab && isHovered ? .labelColor : Theme.soft
        var x = inset
        if hasDot {
            Theme.done.setFill()
            NSBezierPath(ovalIn: NSRect(x: x, y: (bounds.height - 8) / 2, width: 8, height: 8)).fill()
            x += 8 + gap
        }
        if let symbol {
            let size = symbol.size
            symbol.tinted(isOn ? Theme.accent : color).draw(in: NSRect(x: x, y: ((bounds.height - size.height) / 2).rounded(), width: size.width, height: size.height),
                                                            from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            x += size.width + gap
        }
        let text = text(color, Theme.soft), size = text.size()
        if size.width > 0 {
            text.draw(at: NSPoint(x: x, y: ((bounds.height - size.height) / 2).rounded()))
            x += ceil(size.width) + gap
        }
        guard count > 0 else { return }
        let number = badge(.labelColor), inner = number.size(), box = NSRect(x: x, y: (bounds.height - 18) / 2, width: max(18, ceil(inner.width) + 10), height: 18)
        Theme.badge.setFill()
        NSBezierPath(roundedRect: box, xRadius: 9, yRadius: 9).fill()
        number.draw(at: NSPoint(x: box.midX - inner.width / 2, y: box.midY - inner.height / 2))
    }
}

extension NSImage {
    /// The shape of a template in a color that follows the appearance.
    func tinted(_ color: NSColor) -> NSImage {
        let shape = self
        return NSImage(size: size, flipped: false) { rect in
            shape.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
    }
}

/// The symbols that the system does not have.
enum BarSymbol {
    static func system(_ name: String, _ size: CGFloat = 14) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: .medium))
    }

    private static func drawn(_ draw: @escaping (NSBezierPath) -> Void) -> NSImage {
        NSImage(size: NSSize(width: 17, height: 17), flipped: true) { _ in
            let path = NSBezierPath()
            path.lineWidth = 1.5
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            draw(path)
            NSColor.black.setStroke()
            path.stroke()
            return true
        }
    }

    private static func line(_ path: NSBezierPath, _ points: (CGFloat, CGFloat)...) {
        for (index, point) in points.enumerated() {
            let place = NSPoint(x: point.0, y: point.1)
            if index == 0 { path.move(to: place) } else { path.line(to: place) }
        }
    }

    static let code = drawn { path in
        line(path, (1.5, 13.5), (1.5, 3.5), (6.2, 3.5), (8, 5.5), (15.5, 5.5), (15.5, 13.5), (1.5, 13.5))
        line(path, (7, 8), (5.4, 9.6), (7, 11.2))
        line(path, (10, 8), (11.6, 9.6), (10, 11.2))
    }
    static let changes = drawn { path in
        path.appendRoundedRect(NSRect(x: 2, y: 2, width: 13, height: 13), xRadius: 3, yRadius: 3)
        line(path, (8.5, 5), (8.5, 9))
        line(path, (6.5, 7), (10.5, 7))
        line(path, (6.5, 11.6), (10.5, 11.6))
    }
    static let pull = drawn { path in
        for (x, y) in [(4.5, 4), (4.5, 13), (12.5, 13)] as [(CGFloat, CGFloat)] { path.appendOval(in: NSRect(x: x - 1.9, y: y - 1.9, width: 3.8, height: 3.8)) }
        line(path, (4.5, 6), (4.5, 11))
        path.move(to: NSPoint(x: 8.2, y: 4))
        path.line(to: NSPoint(x: 10.8, y: 4))
        path.curve(to: NSPoint(x: 12.5, y: 5.7), controlPoint1: NSPoint(x: 11.9, y: 4), controlPoint2: NSPoint(x: 12.5, y: 4.6))
        path.line(to: NSPoint(x: 12.5, y: 11))
        line(path, (9.8, 2.2), (8, 4), (9.8, 5.8))
    }
    static let history = drawn { path in
        path.appendOval(in: NSRect(x: 5.5, y: 5.5, width: 6, height: 6))
        line(path, (8.5, 1.5), (8.5, 5.5))
        line(path, (8.5, 11.5), (8.5, 15.5))
    }
}
