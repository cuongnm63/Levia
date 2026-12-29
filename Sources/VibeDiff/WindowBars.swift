import AppKit
import VibeDiffCore

/// What the window can show, in the middle of its header.
final class NavigationTabs: NSStackView {
    typealias Content = SidebarViewController.Content

    private(set) var buttons: [Content: BarButton] = [:]
    var onChoose: (Content) -> Void = { _ in }
    private(set) var waiting = 0
    private(set) var service = ReviewService.gitHub

    init() {
        super.init(frame: .zero)
        spacing = 2
        detachesHiddenViews = true
        for (index, content) in Content.allCases.enumerated() {
            let button = BarButton(.tab, content.title, symbol: content.image, target: self, action: #selector(clicked(_:)))
            button.tag = index
            Shortcuts.shared.tip(button, content.title, content.action)
            buttons[content] = button
            addArrangedSubview(button)
            button.heightAnchor.constraint(equalToConstant: 34).isActive = true
        }
        setAccessibilityRole(.tabGroup)
        setAccessibilityLabel("What the window shows")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func show(_ shown: Content) { for (content, button) in buttons { button.state = content == shown ? .on : .off } }
    func showIssues(_ isShown: Bool) { buttons[.issues]?.isHidden = !isShown }
    func showChanges(_ count: Int) { buttons[.changes]?.count = count }

    /// How many pull requests wait for the user.
    func showWaiting(_ count: Int) {
        guard count != waiting else { return }
        waiting = count
        describeReviews()
    }

    /// Where the project's pull requests are.
    func showService(_ new: ReviewService) {
        guard new != service else { return }
        service = new
        describeReviews()
    }

    private func describeReviews() {
        guard let button = buttons[.reviews] else { return }
        let title = service.requests, text = waiting > 0 ? "\(title): \(waiting) waiting for your review" : title
        button.title = title
        button.count = waiting
        Shortcuts.shared.tip(button, text, #selector(ProjectWindowController.showReviews(_:)))
        button.setAccessibilityLabel(text)
    }

    /// Without the words where the header has no room for them; returns the width.
    func fit(_ width: CGFloat, beside sides: CGFloat) -> CGFloat {
        for isShort in [false, true] {
            for button in buttons.values { button.isShort = isShort }
            if (width - fittingSize.width) / 2 >= sides { break }
        }
        return fittingSize.width
    }

    @objc private func clicked(_ sender: NSButton) { onChoose(Content.allCases[sender.tag]) }
}

/// The bar at the bottom of the window: the terminal, the scripts that run, the history, and what scripts run with.
final class StatusBar: NSView {
    static let height: CGFloat = 36
    let terminalButton = BarButton(.status, "Terminal", symbol: BarSymbol.system("apple.terminal", 13))
    let scriptsButton = BarButton(.status, "Scripts", symbol: BarSymbol.system("shippingbox", 13))
    let historyButton = BarButton(.status, "History", symbol: BarSymbol.history)
    private(set) var runButtons: [BarButton] = []
    private let runs = NSStackView()
    var onTerminal: () -> Void = {}
    var onScripts: () -> Void = {}
    var onHistory: () -> Void = {}
    /// A click on one that runs, by its place.
    var onRun: (Int) -> Void = { _ in }
    var running: Int { runButtons.count }

    /// `trailing` stands at the right.
    init(trailing: [NSView]) {
        super.init(frame: .zero)
        runs.spacing = 6
        terminalButton.target = self
        terminalButton.action = #selector(terminalClicked(_:))
        Shortcuts.shared.tip(terminalButton, "Terminal", #selector(ProjectWindowController.toggleTerminal(_:)))
        scriptsButton.target = self
        scriptsButton.action = #selector(scriptsClicked(_:))
        Shortcuts.shared.tip(scriptsButton, "Scripts", #selector(ProjectWindowController.toggleScriptList(_:)))
        historyButton.target = self
        historyButton.action = #selector(historyClicked(_:))
        Shortcuts.shared.tip(historyButton, "History", #selector(ProjectWindowController.toggleGitLog(_:)))
        let left = NSStackView(views: [terminalButton, runs, scriptsButton, historyButton]), right = NSStackView(views: trailing), line = HairlineView()
        left.spacing = 6
        left.detachesHiddenViews = true
        runs.isHidden = true
        right.spacing = 4
        for view in [left, right, line] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        left.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.height),
            line.topAnchor.constraint(equalTo: topAnchor), line.heightAnchor.constraint(equalToConstant: 1),
            line.leadingAnchor.constraint(equalTo: leadingAnchor), line.trailingAnchor.constraint(equalTo: trailingAnchor),
            left.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            left.centerYAnchor.constraint(equalTo: centerYAnchor),
            left.trailingAnchor.constraint(lessThanOrEqualTo: right.leadingAnchor, constant: -8),
            right.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            right.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func showTerminal(_ isShown: Bool) { terminalButton.state = isShown ? .on : .off }
    func showHistory(_ isShown: Bool) { historyButton.state = isShown ? .on : .off }

    func showScripts(_ isShown: Bool, hasScripts: Bool) {
        scriptsButton.state = isShown ? .on : .off
        if scriptsButton.isHidden == hasScripts { scriptsButton.isHidden = !hasScripts }
    }

    /// The scripts that run, with the address one said it can be reached at.
    func showRuns(_ shown: [(title: String, address: String)]) {
        while runButtons.count > shown.count { runButtons.removeLast().removeFromSuperview() }
        while runButtons.count < shown.count {
            let button = BarButton(.status, "", target: self, action: #selector(runClicked(_:)))
            button.tag = runButtons.count
            button.hasDot = true
            runButtons.append(button)
            runs.addArrangedSubview(button)
        }
        for (button, run) in zip(runButtons, shown) {
            button.title = run.title
            button.detail = run.address
            button.toolTip = "\(run.title) runs. Click to see what it says."
            button.setAccessibilityLabel("\(run.title), running")
        }
        runs.isHidden = shown.isEmpty
    }

    @objc private func terminalClicked(_ sender: Any?) { onTerminal() }
    @objc private func scriptsClicked(_ sender: Any?) { onScripts() }
    @objc private func historyClicked(_ sender: Any?) { onHistory() }
    @objc private func runClicked(_ sender: NSButton) { onRun(sender.tag) }
}
