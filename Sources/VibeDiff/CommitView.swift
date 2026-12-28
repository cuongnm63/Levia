import AppKit

/// The message of a commit: Command-Return commits, Escape closes.
final class CommitTextView: PlaceholderTextView {
    var onCommit: () -> Void = {}
    var onClose: () -> Void = {}
    var onTextChange: () -> Void = {}

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.shift, .control, .option, .command])
        guard window?.firstResponder === self, flags == .command, [36, 76].contains(event.keyCode), !hasMarkedText() else {
            return super.performKeyEquivalent(with: event)
        }
        onCommit()
        return true
    }

    override func cancelOperation(_ sender: Any?) { onClose() }

    override func didChangeText() {
        super.didChangeText()
        onTextChange()
        needsDisplay = true
    }
}

/// Below the changes: the message, and the buttons that commit and push.
final class CommitView: NSView {
    /// With true, to push afterwards.
    var onCommit: (Bool) -> Void = { _ in }
    var onPush: () -> Void = {}
    var onClose: () -> Void = {}
    /// The box for all files was clicked.
    var onCheckAll: () -> Void = {}
    let textView = CommitTextView(usingTextLayoutManager: true)
    /// In the header above the files.
    let allBox: NSButton = CheckBox()
    /// Puts it into the latest commit.
    let amendBox: NSButton = CheckBox("Amend")
    var onAmend: (Bool) -> Void = { _ in }
    var amends: Bool { amendBox.state == .on }
    let commitButton: NSButton = FilledButton("Commit", isMain: true)
    /// Commits first when there is something to commit.
    let pushButton: NSButton = FilledButton("Push", symbol: "arrow.up")
    private var checked = 0, total = 0, canRun = false, canPush = false

    var message: String { textView.string }

    init() {
        super.init(frame: .zero)
        textView.placeholder = "Commit message"
        textView.setUpPlainText(font: .systemFont(ofSize: 13.5), color: .labelColor)
        textView.textContainerInset = NSSize(width: 0, height: 2)
        textView.setAccessibilityLabel("Commit message")
        textView.onCommit = { [weak self] in if let self, commitButton.isEnabled { onCommit(false) } else { NSSound.beep() } }
        textView.onClose = { [weak self] in self?.onClose() }
        textView.onTextChange = { [weak self] in self?.enable() }

        allBox.allowsMixedState = true
        allBox.target = self
        allBox.action = #selector(allClicked(_:))
        allBox.toolTip = "Choose all files, or none"
        for (button, action) in [(commitButton, #selector(commitClicked(_:))), (pushButton, #selector(pushClicked(_:)))] {
            button.target = self
            button.action = action
        }
        amendBox.target = self
        amendBox.action = #selector(amendClicked(_:))
        amendBox.toolTip = "Change the latest commit instead of making a new one. If it was pushed, the next push has to be forced."
        commitButton.toolTip = "Commit (\u{2318}\u{21A9} in the message)"
        pushButton.toolTip = "Show what would be pushed, and ask"
        commitButton.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        commitButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let scroll = NSScrollView()
        scroll.documentView = textView
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let box = InputBox()
        box.wantsLayer = true
        box.cornerRadius = 10
        for view in [scroll, amendBox] as [NSView] { box.addSubview(view) }
        amendBox.translatesAutoresizingMaskIntoConstraints = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        for view in [box, commitButton, pushButton] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            box.topAnchor.constraint(equalTo: topAnchor, constant: 13),
            box.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            box.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            box.heightAnchor.constraint(equalToConstant: 88),
            scroll.topAnchor.constraint(equalTo: box.topAnchor, constant: 7),
            scroll.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 7),
            scroll.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -7),
            scroll.bottomAnchor.constraint(equalTo: amendBox.topAnchor, constant: -4),
            amendBox.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 12),
            amendBox.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -9),
            commitButton.topAnchor.constraint(equalTo: box.bottomAnchor, constant: 10),
            commitButton.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            commitButton.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
            pushButton.centerYAnchor.constraint(equalTo: commitButton.centerYAnchor),
            pushButton.leadingAnchor.constraint(equalTo: commitButton.trailingAnchor, constant: 8),
            pushButton.trailingAnchor.constraint(equalTo: box.trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func show(checked: Int, of total: Int, canRun: Bool, canPush: Bool) {
        (self.checked, self.total, self.canRun, self.canPush) = (checked, total, canRun, canPush)
        allBox.state = checked == 0 ? .off : checked == total ? .on : .mixed
        enable()
    }

    /// No room for the number beside the longest title of the other button.
    private var isNarrow = false { didSet { if isNarrow != oldValue { enable() } } }

    override func layout() {
        super.layout()
        isNarrow = bounds.width < 285
    }

    private func enable() {
        commitButton.isEnabled = canRun && (checked > 0 || amends) && message.contains { !$0.isWhitespace }
        pushButton.isEnabled = canRun && canPush
        commitButton.title = amends ? "Amend" : checked == 0 || isNarrow ? "Commit" : "Commit \(checked) \(checked == 1 ? "file" : "files")"
        pushButton.title = commitButton.isEnabled ? amends ? "Amend & Push" : "Commit & Push" : "Push"
        (pushButton as? FilledButton)?.symbol = commitButton.isEnabled ? nil : "arrow.up"
        pushButton.toolTip = commitButton.isEnabled ? "Commit, then show what would be pushed and ask" : "Show what would be pushed, and ask"
    }

    /// Empties the message that was committed, unless another was typed since.
    func clear(_ message: String) {
        guard textView.string == message else { return }
        // As typing does, so that Undo brings it back.
        textView.insertText("", replacementRange: NSRange(location: 0, length: (message as NSString).length))
    }

    func focus() { window?.makeFirstResponder(textView) }

    @objc private func allClicked(_ sender: Any?) {
        // What is shown follows the files, not the click.
        show(checked: checked, of: total, canRun: canRun, canPush: canPush)
        onCheckAll()
    }
    /// The message of the latest commit, if none was typed; taken out again with the box.
    func amend(_ isOn: Bool, latest: String?) {
        amendBox.state = isOn ? .on : .off
        if let latest {
            if isOn, !message.contains(where: { !$0.isWhitespace }) { textView.string = latest } else if !isOn, message == latest { textView.string = "" }
            textView.didChangeText()
        }
        enable()
    }

    @objc private func amendClicked(_ sender: Any?) {
        enable()
        onAmend(amends)
    }
    @objc private func commitClicked(_ sender: Any?) { onCommit(false) }
    @objc private func pushClicked(_ sender: Any?) { if commitButton.isEnabled { onCommit(true) } else { onPush() } }

    override func draw(_ dirtyRect: NSRect) {
        Theme.hairline.setFill()
        NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
    }
}
