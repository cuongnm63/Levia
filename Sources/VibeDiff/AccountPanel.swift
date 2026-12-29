import AppKit
import VibeDiffCore

/// How the limits of a plan are named and colored, as on the page of a phone.
enum UsageLook {
    static func name(_ limit: PlanUsage.Limit) -> String {
        let name = limit.kind == "session" ? "5 hours" : limit.group == "weekly" ? "7 days" : limit.kind.replacingOccurrences(of: "_", with: " ")
        return limit.scope.map { "\(name), \($0)" } ?? name
    }

    static func color(_ limit: PlanUsage.Limit) -> NSColor { limit.severity == "normal" ? Theme.accent : limit.severity == "warning" ? Theme.asks : Theme.removedCount }
    static func percent(_ limit: PlanUsage.Limit) -> Int { Int(limit.percent(at: .now).rounded()) }

    /// The two that stand beside the name of an account: of these hours, and of the week for everything.
    static func main(_ usage: PlanUsage?) -> [PlanUsage.Limit] { (usage?.limits ?? []).filter { $0.scope == nil && ["session", "weekly_all"].contains($0.kind) } }
    /// The one that is nearest to its end.
    static func pressing(_ limits: [PlanUsage.Limit]) -> PlanUsage.Limit? { limits.first { $0.severity != "normal" } ?? limits.first }

    /// "Resets 14:30", and with the day when that is not today.
    static func reset(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate(Calendar.current.isDateInToday(date) ? "jm" : "EEEjm")
        return "Resets " + formatter.string(from: date)
    }

    static func summary(_ limits: [PlanUsage.Limit]) -> String { limits.map { "\(name($0)): \(percent($0))% used" }.joined(separator: ", ") }
}

/// The accounts, below their button, as the page of a phone lists them: a card for each with who is logged in and how much of its plan is used.
/// A click chooses one, and beside each are buttons to rename and to remove it.
final class AccountPanel: NSPanel {
    struct Choice {
        /// nil: what the shell has, which cannot be renamed or removed.
        let account: ClaudeAccount?
        /// Who is logged in.
        var login = ""
        var isCurrent = false
        /// The limits of its plan, once Claude Code has said them.
        var usage: [PlanUsage.Limit] = []
        var name: String { account?.name ?? ClaudeAccounts.defaultName }
        var tool: ChatTool { account?.tool ?? .claude }
    }

    static let width: CGFloat = 340
    private static let padding: CGFloat = 8
    private(set) var rows: [AccountRow] = []
    let addButton = AddButton("Add Account")
    private let noteLabel = NSTextField(labelWithString: "")
    /// Beside the title: what is being asked.
    var note = "" { didSet { noteLabel.stringValue = note } }
    var onChoose: (ClaudeAccount?) -> Void = { _ in }
    var onRename: (ClaudeAccount) -> Void = { _ in }
    var onRemove: (ClaudeAccount) -> Void = { _ in }
    var onAdd: () -> Void = {}
    private weak var button: QuietButton?
    private var isClosing = false
    private var closingEvent: TimeInterval?

    override var canBecomeKey: Bool { true }

    init(_ choices: [Choice]) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 100), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        animationBehavior = .none
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        let box = NSBox(), stack = NSStackView(), title = NSTextField(labelWithString: "Accounts")
        box.boxType = .custom
        box.cornerRadius = 12
        box.borderColor = Theme.separator
        box.fillColor = Theme.background
        box.contentViewMargins = .zero
        contentView = box
        rows = choices.map { choice in
            let row = AccountRow(choice)
            row.onChoose = { [weak self] in self?.answer { $0.onChoose(choice.account) } }
            if let account = choice.account {
                row.onRename = { [weak self] in self?.answer { $0.onRename(account) } }
                row.onRemove = { [weak self] in self?.answer { $0.onRemove(account) } }
            }
            return row
        }
        addButton.target = self
        addButton.action = #selector(addClicked(_:))
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        noteLabel.font = .systemFont(ofSize: 12)
        noteLabel.textColor = Theme.soft
        noteLabel.lineBreakMode = .byTruncatingTail
        noteLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let head = NSStackView(views: [title, NSView(), noteLabel])
        head.edgeInsets = NSEdgeInsets(top: 2, left: 6, bottom: 0, right: 6)
        stack.orientation = .vertical
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: Self.padding, left: Self.padding, bottom: Self.padding, right: Self.padding)
        stack.translatesAutoresizingMaskIntoConstraints = false
        for view in [head] + rows + [addButton] as [NSView] {
            stack.addArrangedSubview(view)
            view.widthAnchor.constraint(equalToConstant: Self.width - 2 * Self.padding).isActive = true
        }
        let content = box.contentView!
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor), stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor), stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
        ])
        setContentSize(NSSize(width: Self.width, height: box.fittingSize.height))
    }

    /// What Claude Code said in the meantime; nil leaves what is shown.
    func show(login: String? = nil, usage: [PlanUsage.Limit]? = nil, ofRow index: Int) {
        guard rows.indices.contains(index) else { return }
        if let login { rows[index].choice.login = login }
        if let usage { rows[index].choice.usage = usage }
        fit()
    }

    /// A card grows with its limits: the panel stays below its button.
    private func fit() {
        guard let box = contentView else { return }
        box.layoutSubtreeIfNeeded()
        let height = box.fittingSize.height
        guard abs(height - frame.height) > 0.5 else { return }
        setFrame(NSRect(x: frame.minX, y: frame.maxY - height, width: Self.width, height: height), display: true)
    }

    /// Right below the button, and as far to the right.
    func open(below button: QuietButton, of parent: NSWindow) {
        self.button = button
        let anchor = button.window?.convertToScreen(button.convert(button.bounds, to: nil)) ?? parent.frame
        appearance = parent.appearance
        let left = (parent.screen ?? NSScreen.main)?.visibleFrame.minX ?? 0
        setFrameOrigin(NSPoint(x: max(left, anchor.maxX - frame.width), y: anchor.minY - 4 - frame.height))
        button.isOpen = true
        parent.addChildWindow(self, ordered: .above)
        makeKeyAndOrderFront(nil)
    }

    private func answer(_ work: (AccountPanel) -> Void) {
        close()
        work(self)
    }

    @objc private func addClicked(_ sender: Any?) { answer { $0.onAdd() } }

    // MARK: The keyboard

    private enum Key { static let enter = 36, keypadEnter = 76, escape = 53, down = 125, up = 126 }

    override func keyDown(with event: NSEvent) {
        let marked = rows.firstIndex(where: \.isMarked)
        switch Int(event.keyCode) {
        case Key.escape: close()
        case Key.down: mark(min((marked ?? -1) + 1, rows.count - 1))
        case Key.up: mark(max((marked ?? rows.count) - 1, 0))
        case Key.enter, Key.keypadEnter: if let marked { rows[marked].onChoose() }
        default: super.keyDown(with: event)
        }
    }

    private func mark(_ index: Int) { for (place, row) in rows.enumerated() { row.isMarked = place == index } }

    // MARK: Closing

    override func resignKey() {
        super.resignKey()
        close(returningKey: false)
    }

    override func close() { close(returningKey: true) }
    override func performClose(_ sender: Any?) { close() }

    private func close(returningKey: Bool) {
        guard !isClosing, let parent else { return }
        isClosing = true
        closingEvent = NSApp.currentEvent?.timestamp
        parent.removeChildWindow(self)
        super.close()
        if returningKey { parent.makeKey() }
        button?.isOpen = false
        isClosing = false
    }

    /// Whether the click that is being handled has just closed it: that one must not open it again.
    var wasClosedByCurrentEvent: Bool { closingEvent != nil && closingEvent == NSApp.currentEvent?.timestamp }
}

/// The card of an account: its letter, its name with the sign of what it runs, who is logged in, and the limits of its plan.
final class AccountRow: QuietButton {
    var choice: AccountPanel.Choice { didSet { describe() } }
    var isMarked = false { didSet { needsDisplay = true } }
    var onChoose: () -> Void = {}
    var onRename: (() -> Void)? { didSet { renameButton.isHidden = onRename == nil } }
    var onRemove: (() -> Void)? { didSet { removeButton.isHidden = onRemove == nil } }
    let renameButton: NSButton = IconButton("pencil", "Rename", size: 24, pointSize: 13), removeButton: NSButton = IconButton("trash", "Remove", size: 24, pointSize: 12)
    override var activity: NSTrackingArea.Options { .activeAlways }
    private static let headHeight: CGFloat = 54, meterHeight: CGFloat = 44, meterGap: CGFloat = 10, side: CGFloat = 12
    private static let stateFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
    private lazy var height = heightAnchor.constraint(equalToConstant: Self.headHeight)
    private lazy var controlsEnd = removeButton.trailingAnchor.constraint(equalTo: trailingAnchor)

    init(_ choice: AccountPanel.Choice) {
        self.choice = choice
        super.init(frame: .zero)
        title = ""
        isBordered = false
        refusesFirstResponder = true
        target = self
        action = #selector(chosen(_:))
        for (button, action) in [(renameButton, #selector(rename(_:))), (removeButton, #selector(remove(_:)))] {
            button.target = self
            button.action = action
            button.isHidden = true
            button.translatesAutoresizingMaskIntoConstraints = false
            addSubview(button)
            button.centerYAnchor.constraint(equalTo: topAnchor, constant: Self.headHeight / 2).isActive = true
        }
        NSLayoutConstraint.activate([height, controlsEnd, renameButton.trailingAnchor.constraint(equalTo: removeButton.leadingAnchor, constant: -2)])
        describe()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// "In use" on the card of the chat's account, "Switch" on the others.
    private var stateText: NSAttributedString {
        NSAttributedString(string: choice.isCurrent ? "In use" : "Switch", attributes: [.font: Self.stateFont, .foregroundColor: choice.isCurrent ? NSColor.white : Theme.accent])
    }
    private var stateWidth: CGFloat { ceil(stateText.size().width) + (choice.isCurrent ? 18 : 0) }

    private func describe() {
        let lines = (choice.usage.count + 1) / 2
        height.constant = Self.headHeight + (lines == 0 ? 0 : 4 + CGFloat(lines) * Self.meterHeight + CGFloat(lines - 1) * Self.meterGap + Self.side)
        controlsEnd.constant = -(Self.side + stateWidth + 6)
        toolTip = choice.login.isEmpty ? nil : choice.login
        setAccessibilityLabel([choice.name, choice.tool.title, choice.login, UsageLook.summary(choice.usage)].filter { !$0.isEmpty }.joined(separator: ", "))
        setAccessibilityValue(choice.isCurrent)
        needsDisplay = true
    }

    @objc private func chosen(_ sender: Any?) { onChoose() }
    @objc private func rename(_ sender: Any?) { onRename?() }
    @objc private func remove(_ sender: Any?) { onRemove?() }

    private func draw(_ text: String, _ font: NSFont, _ color: NSColor, in rect: NSRect, alignment: NSTextAlignment = .left) {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        style.alignment = alignment
        (text as NSString).draw(in: rect, withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
    }

    override func draw(_ dirtyRect: NSRect) {
        let isCurrent = choice.isCurrent, shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 12, yRadius: 12)
        (isCurrent ? Theme.accountInUse : isMarked || (isEnabled && (isHovered || isHighlighted)) ? Theme.pressed : Theme.raised).setFill()
        shape.fill()
        if isCurrent {
            Theme.accountInUseEdge.setStroke()
            shape.stroke()
        }
        let side = Self.side, circle = NSRect(x: side, y: (Self.headHeight - 32) / 2, width: 32, height: 32)
        (isCurrent ? Theme.fill : Theme.badge).setFill()
        NSBezierPath(ovalIn: circle).fill()
        let letter = NSAttributedString(string: choice.name.prefix(1).uppercased(), attributes: [.font: NSFont.systemFont(ofSize: 14, weight: .semibold), .foregroundColor: isCurrent ? NSColor.white : Theme.soft])
        letter.draw(at: NSPoint(x: (circle.midX - letter.size().width / 2).rounded(), y: (circle.midY - letter.size().height / 2).rounded()))

        let state = stateText, stateWidth = stateWidth, stateBox = NSRect(x: bounds.maxX - side - stateWidth, y: (Self.headHeight - 20) / 2, width: stateWidth, height: 20)
        if isCurrent {
            Theme.fill.setFill()
            NSBezierPath(roundedRect: stateBox, xRadius: 10, yRadius: 10).fill()
        }
        state.draw(at: NSPoint(x: (stateBox.midX - state.size().width / 2).rounded(), y: (stateBox.midY - state.size().height / 2).rounded()))

        let x = circle.maxX + 10, room = (onRename == nil ? stateBox.minX - 8 : renameButton.frame.minX - 4) - x
        let nameFont = NSFont.systemFont(ofSize: 14, weight: .semibold), mark = ToolMark.image(choice.tool), nameY: CGFloat = choice.login.isEmpty ? 18 : 9
        let nameWidth = min(room - mark.size.width - 6, ceil((choice.name as NSString).size(withAttributes: [.font: nameFont]).width))
        draw(choice.name, nameFont, .labelColor, in: NSRect(x: x, y: nameY, width: nameWidth, height: 18))
        mark.draw(in: NSRect(x: x + nameWidth + 6, y: nameY + 3, width: mark.size.width, height: mark.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        draw(choice.login, .systemFont(ofSize: 12), Theme.soft, in: NSRect(x: x, y: 29, width: room, height: 16))

        // Two beside each other, as on the phone.
        let width = (bounds.width - 2 * side - 14) / 2
        for (index, limit) in choice.usage.enumerated() {
            let left = side + CGFloat(index % 2) * (width + 14), top = Self.headHeight + 4 + CGFloat(index / 2) * (Self.meterHeight + Self.meterGap)
            let color = UsageLook.color(limit), percent = UsageLook.percent(limit)
            draw(UsageLook.name(limit), .systemFont(ofSize: 12), Theme.soft, in: NSRect(x: left, y: top, width: width - 44, height: 16))
            draw("\(percent)%", .monospacedDigitSystemFont(ofSize: 13, weight: .semibold), limit.severity == "normal" ? .labelColor : color, in: NSRect(x: left + width - 44, y: top - 1, width: 44, height: 17), alignment: .right)
            let bar = NSRect(x: left, y: top + 21, width: width, height: 5)
            (isCurrent ? Theme.track : Theme.badge).setFill()
            NSBezierPath(roundedRect: bar, xRadius: 2.5, yRadius: 2.5).fill()
            if percent > 0 {
                color.setFill()
                NSBezierPath(roundedRect: NSRect(x: bar.minX, y: bar.minY, width: max(5, bar.width * CGFloat(percent) / 100), height: bar.height), xRadius: 2.5, yRadius: 2.5).fill()
            }
            if let date = limit.resetsAt, date > .now { draw(UsageLook.reset(date), .systemFont(ofSize: 11), Theme.soft, in: NSRect(x: left, y: top + 30, width: width, height: 14)) }
        }
    }
}

/// The one button below a list, with an edge.
final class AddButton: QuietButton {
    override var activity: NSTrackingArea.Options { .activeAlways }

    init(_ title: String) {
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        refusesFirstResponder = true
        setAccessibilityLabel(title)
        heightAnchor.constraint(equalToConstant: 30).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        drawBackground()
        let edge = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        Theme.separator.setStroke()
        edge.stroke()
        let text = NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.labelColor]), size = text.size()
        let plus = Self.symbol("plus", 12, .labelColor), mark = plus?.size ?? .zero, x = (bounds.width - size.width - mark.width - 6) / 2
        plus?.draw(in: NSRect(x: x, y: (bounds.height - mark.height) / 2, width: mark.width, height: mark.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        text.draw(at: NSPoint(x: x + mark.width + 6, y: (bounds.height - size.height) / 2))
    }
}
