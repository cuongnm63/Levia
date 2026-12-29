import AppKit
import VibeDiffCore

/// Draws a quiet background while the pointer is over it or it is pressed, as the buttons of WebStorm's header.
class QuietButton: NSButton {
    private(set) var isHovered = false { didSet { if isHovered != oldValue { needsDisplay = true } } }
    /// Its dropdown is open.
    var isOpen = false { didSet { if isOpen != oldValue { needsDisplay = true } } }

    /// When the pointer counts.
    var activity: NSTrackingArea.Options { .activeInActiveApp }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        PointerArea.add(to: self, [.mouseEnteredAndExited, activity])
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func draw(_ dirtyRect: NSRect) {
        drawBackground()
        super.draw(dirtyRect)
    }

    func drawBackground() {
        guard isEnabled, isHovered || isHighlighted || isOpen else { return }
        NSColor.labelColor.withAlphaComponent(isHighlighted || isOpen ? 0.13 : 0.07).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
    }

    static func symbol(_ name: String, _ size: CGFloat, _ color: NSColor, weight: NSFont.Weight = .medium) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: weight).applying(.init(paletteColors: [color])))
    }
}

/// A symbol without a border, such as the cross of a tab.
final class IconButton: QuietButton {
    init(_ symbol: String, _ title: String, size: CGFloat = 22, pointSize: CGFloat = 12, weight: NSFont.Weight = .regular) {
        super.init(frame: .zero)
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        symbolConfiguration = .init(pointSize: pointSize, weight: weight)
        imagePosition = .imageOnly
        isBordered = false
        refusesFirstResponder = true
        contentTintColor = .secondaryLabelColor
        toolTip = title
        setAccessibilityLabel(title)
        NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: size), heightAnchor.constraint(equalToConstant: size)])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}

extension IconButton {
    /// One that does `action` by itself; `confirms`: a check stands in its place for a moment, because a copy shows nothing else.
    convenience init(_ symbol: String, _ title: String, confirms: Bool = false, action: @escaping () -> Void) {
        self.init(symbol, title, size: 28, pointSize: 13)
        let run = MenuAction(title) { [weak self] in
            action()
            guard confirms, let self else { return }
            let usual = image
            image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: "Copied")
            contentTintColor = Theme.done
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                self?.image = usual
                self?.contentTintColor = .secondaryLabelColor
            }
        }
        target = run
        self.action = #selector(MenuAction.choose(_:))
        // The button holds its target only weakly.
        cell?.representedObject = run
    }

    /// Opens a menu below itself.
    convenience init(_ symbol: String, _ title: String, menu: @escaping () -> NSMenu) {
        weak var place: IconButton?
        self.init(symbol, title) {
            guard let place else { return }
            menu().popUp(positioning: nil, at: NSPoint(x: 0, y: place.isFlipped ? place.bounds.maxY + 4 : -4), in: place)
        }
        place = self
    }
}

/// One symbol, in a color that says what it does.
final class ActionButton: QuietButton {
    static let size: CGFloat = 28
    private(set) var symbol = ""
    private(set) var color = NSColor.labelColor

    init(_ symbol: String = "", _ title: String = "", target: AnyObject? = nil, action: Selector? = nil) {
        super.init(frame: .zero)
        isBordered = false
        title.isEmpty ? () : show(symbol, title)
        self.title = ""
        self.target = target
        self.action = action
        refusesFirstResponder = true
        NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: Self.size), heightAnchor.constraint(equalToConstant: Self.size)])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// `shortcut` stands behind the title in the tooltip.
    func show(_ symbol: String, _ title: String, shortcut: String = "", color: NSColor = .secondaryLabelColor) {
        self.symbol = symbol
        self.color = color
        toolTip = shortcut.isEmpty ? title : "\(title) (\(shortcut))"
        setAccessibilityLabel(title)
        needsDisplay = true
    }

    override var isEnabled: Bool { didSet { needsDisplay = true } }

    /// The system's symbol is a filled block in one color.
    static let phone = "phone.outline"
    private func drawPhone(_ color: NSColor) {
        let body = NSRect(x: bounds.midX - 5, y: bounds.midY - 8, width: 10, height: 16), outline = NSBezierPath(roundedRect: body.insetBy(dx: 0.65, dy: 0.65), xRadius: 2.4, yRadius: 2.4)
        outline.lineWidth = 1.3
        color.setStroke()
        outline.stroke()
        color.setFill()
        NSBezierPath(roundedRect: NSRect(x: bounds.midX - 1.75, y: isFlipped ? body.maxY - 4 : body.minY + 2.8, width: 3.5, height: 1.2), xRadius: 0.6, yRadius: 0.6).fill()
    }

    override func draw(_ dirtyRect: NSRect) {
        drawBackground()
        let color = isEnabled ? color : .quaternaryLabelColor
        if symbol == Self.phone { return drawPhone(color) }
        guard let image = Self.symbol(symbol, 13, color) else { return }
        let size = image.size
        image.draw(in: NSRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2, width: size.width, height: size.height),
                   from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}

/// A button that opens something, mostly a dropdown: an icon, a name, and an arrow.
final class HeaderButton: QuietButton {
    enum Icon: Equatable { case none, symbol(String), file(String), letters }

    private static let height: CGFloat = 28
    static let usualName: CGFloat = 150
    /// A longer name is cut in the middle.
    var widestName = HeaderButton.usualName {
        didSet { if widestName != oldValue { showTitle() } }
    }
    /// Of the name as it is shown, and in full.
    var shownWidth: CGFloat { (title as NSString).size(withAttributes: [.font: textFont]).width }
    var wholeWidth: CGFloat { ((prefix + name) as NSString).size(withAttributes: [.font: textFont]).width }
    private let textFont: NSFont
    private let icon: Icon
    private let inset: CGFloat
    private let hasArrow: Bool
    /// Less important than the others.
    var isSoft = false
    /// A small picture before the name, in place of the icon.
    var mark: NSImage? {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }
    /// Small bars behind the name, each filled from below as far as its part of 1, and a short text behind them.
    var levels: [(part: Double, color: NSColor)] = [] {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }
    var note: (text: String, color: NSColor?)? {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }
    private static let levelWidth: CGFloat = 5, levelGap: CGFloat = 3
    private var levelsWidth: CGFloat { levels.isEmpty ? 0 : CGFloat(levels.count) * Self.levelWidth + CGFloat(levels.count - 1) * Self.levelGap }
    private var noteText: NSAttributedString? {
        note.map { NSAttributedString(string: $0.text, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: textFont.pointSize - 1, weight: .medium), .foregroundColor: $0.color ?? NSColor.labelColor]) }
    }
    /// Before the name.
    var prefix = ""
    /// Behind it, for the next button.
    var hasSlash = false
    private(set) var name = ""
    private(set) var badge = 0
    /// An arrow behind the name: there is something to pull.
    var hasNews = false {
        didSet {
            guard hasNews != oldValue else { return }
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }
    /// Right click, or Control and a click.
    var onSecondaryClick: (() -> Void)?

    init(icon: Icon = .none, label: String, fontSize: CGFloat = 14, weight: NSFont.Weight = .regular, isCode: Bool = false, inset: CGFloat = 8, widest: CGFloat? = 240, hasArrow: Bool = true) {
        self.hasArrow = hasArrow
        self.icon = icon
        self.inset = inset
        textFont = isCode ? ChatTheme.code(fontSize) : .systemFont(ofSize: fontSize, weight: weight)
        super.init(frame: .zero)
        isBordered = false
        refusesFirstResponder = true
        // On mouse down, like a menu; this also lets a click on the button of an open dropdown only close it.
        sendAction(on: .leftMouseDown)
        setAccessibilityLabel(label)
        if let widest { widthAnchor.constraint(lessThanOrEqualToConstant: widest).isActive = true }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // The toolbar has a context menu of its own, which a plain `menu` would compete with.
    override func rightMouseDown(with event: NSEvent) {
        if let onSecondaryClick { onSecondaryClick() } else { super.rightMouseDown(with: event) }
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control), let onSecondaryClick { onSecondaryClick() } else { super.mouseDown(with: event) }
    }

    /// `badge`: how many of them run; none at 0.
    func show(_ name: String, badge: Int = 0) {
        guard name != self.name || badge != self.badge else { return }
        self.name = name
        self.badge = badge
        showTitle()
        setAccessibilityValue(badge > 0 ? "\(name), \(badge) running" : name)
    }

    private func showTitle() {
        title = prefix + shortened(name)
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    /// The button itself would cut the end.
    private func shortened(_ name: String) -> String {
        func fits(_ text: String) -> Bool { (text as NSString).size(withAttributes: [.font: textFont]).width <= widestName }
        if fits(name) { return name }
        var kept = min(name.count, 60)
        while kept > 2, !fits(name.prefix((kept + 1) / 2) + "\u{2026}" + name.suffix(kept / 2)) { kept -= 1 }
        return name.prefix((kept + 1) / 2) + "\u{2026}" + name.suffix(kept / 2)
    }

    // MARK: Drawing

    private static let gap: CGFloat = 6
    private static let arrowWidth: CGFloat = 10, slashWidth: CGFloat = 13
    private var newsImage: NSImage? { Self.symbol("arrow.down", 12, Theme.news, weight: .bold) }

    private func image(_ color: NSColor) -> NSImage? {
        if let mark { return mark }
        return switch icon {
        case .none: nil
        case .symbol(let name): Self.symbol(name, textFont.pointSize, color)
        case .file(let path): FileIcons.image(of: path)
        case .letters: ProjectBadge.image(name)
        }
    }

    override var isEnabled: Bool { didSet { needsDisplay = true } }

    override var intrinsicContentSize: NSSize {
        let text = (title as NSString).size(withAttributes: [.font: textFont]).width
        let parts = [image(.labelColor)?.size.width, badge > 0 ? CountBadge.image(badge).size.width : nil, hasNews ? newsImage?.size.width : nil,
                     levels.isEmpty ? nil : levelsWidth, noteText.map { ceil($0.size().width) }].compactMap { $0.map { $0 + Self.gap } }
        return NSSize(width: ceil(2 * inset + parts.reduce(0, +) + text + (hasArrow ? Self.gap + Self.arrowWidth : 0) + (hasSlash ? Self.slashWidth : 0)), height: Self.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        drawBackground()
        let color: NSColor = !isEnabled ? .tertiaryLabelColor : isSoft && !isHovered && !isOpen ? Theme.soft : .labelColor
        var x = inset
        func draw(_ image: NSImage?, then gap: CGFloat) {
            guard let image else { return }
            let size = image.size
            image.draw(in: NSRect(x: x, y: ((bounds.height - size.height) / 2).rounded(), width: size.width, height: size.height),
                       from: .zero, operation: .sourceOver, fraction: isEnabled ? 1 : 0.5, respectFlipped: true, hints: nil)
            x += size.width + gap
        }
        draw(image(color), then: Self.gap)
        if badge > 0 { draw(CountBadge.image(badge), then: Self.gap) }
        let text = NSAttributedString(string: title, attributes: [.font: textFont, .foregroundColor: color]), size = text.size()
        text.draw(at: NSPoint(x: x, y: ((bounds.height - size.height) / 2).rounded()))
        x += size.width + Self.gap
        if !levels.isEmpty {
            for level in levels {
                let bar = NSRect(x: x, y: ((bounds.height - 16) / 2).rounded(), width: Self.levelWidth, height: 16), filled = max(2, (bar.height * min(1, max(0, level.part))).rounded())
                Theme.badge.setFill()
                NSBezierPath(roundedRect: bar, xRadius: 2, yRadius: 2).fill()
                level.color.setFill()
                NSBezierPath(roundedRect: NSRect(x: bar.minX, y: isFlipped ? bar.maxY - filled : bar.minY, width: bar.width, height: filled), xRadius: 2, yRadius: 2).fill()
                x += Self.levelWidth + Self.levelGap
            }
            x += Self.gap - Self.levelGap
        }
        if let noteText {
            noteText.draw(at: NSPoint(x: x, y: ((bounds.height - noteText.size().height) / 2).rounded()))
            x += ceil(noteText.size().width) + Self.gap
        }
        if hasNews { draw(newsImage, then: Self.gap) }
        if hasSlash { NSAttributedString(string: "/", attributes: [.font: NSFont.systemFont(ofSize: 15), .foregroundColor: NSColor.tertiaryLabelColor]).draw(at: NSPoint(x: bounds.maxX - 7, y: ((bounds.height - 18) / 2).rounded())) }
        guard hasArrow else { return }
        draw(Self.symbol("chevron.down", 9, isEnabled ? .secondaryLabelColor : .tertiaryLabelColor, weight: .semibold), then: 0)
    }
}

/// The first letters of a project or an account on a color of its own, which stays the same.
enum ProjectBadge {
    private static let colors: [(UInt32, UInt32)] = [
        (0x3574F0, 0x1F5AD1), (0x8A5CF5, 0x6B3FD4), (0x1F9D6B, 0x13784F), (0xE0752D, 0xBF5914), (0xD6487E, 0xB02F62), (0x168FA8, 0x0B6F85), (0xC79A1B, 0xA27B0C), (0xDB5C5C, 0xB84040),
    ]
    private static let size: CGFloat = 18

    static func letters(_ name: String) -> String {
        let words = name.split { !$0.isLetter && !$0.isNumber }
        return words.prefix(2).compactMap(\.first).map { $0.uppercased() }.joined()
    }

    /// Not `hashValue`, which is another one at every launch.
    static func color(_ name: String) -> Int { Int(name.utf8.reduce(UInt32(5381)) { $0 &* 33 &+ UInt32($1) } % UInt32(colors.count)) }

    private static func color(_ value: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255, blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    static func nsColor(_ name: String) -> NSColor { color(colors[color(name)].0) }

    static func image(_ name: String) -> NSImage {
        let (top, bottom) = colors[Self.color(name)], letters = letters(name)
        return NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            NSGradient(starting: color(top), ending: color(bottom))?.draw(in: NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5), angle: -90)
            let text = NSAttributedString(string: letters, attributes: [.font: NSFont.systemFont(ofSize: letters.count > 1 ? 9 : 11, weight: .bold), .foregroundColor: NSColor.white]), inner = text.size()
            text.draw(at: NSPoint(x: (rect.width - inner.width) / 2, y: (rect.height - inner.height) / 2))
            return true
        }
    }
}
