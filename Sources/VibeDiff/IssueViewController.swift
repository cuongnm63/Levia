import AppKit
import VibeDiffCore

/// One issue: what it is about, its facts beside it with the branch for it at their end, and what was said, with a box for a comment below.
final class IssueViewController: NSViewController {
    let number: String
    /// What the list knows, until the rest is there.
    private let summary: LinearIssue?
    private let monitor: LinearMonitor
    private(set) var details: LinearDetails?
    private struct State: Equatable { let details: LinearDetails?, problem: String?, isOnBranch: Bool }
    private var shownState: State?

    let stateBar = NSStackView()
    let branchButton = PillButton("Create Branch\u{2026}"), claudeButton = PillButton("Send to Claude")
    private(set) lazy var branchStep = NextStep(branchButton)
    private let titleField = TextBlock(NSAttributedString())
    private let author = NSStackView()
    private let messageLabel = NSTextField(wrappingLabelWithString: "")
    let facts = FlowView(gap: NSSize(width: 36, height: 22))
    /// Which issue it is a part of.
    let parentBox = NSStackView()
    let parts = NSStackView()
    let body = NSStackView(), activity = NSStackView()
    let composer: ReplyBox

    /// The name of the current branch has its number.
    var isOnBranch: () -> Bool = { false }
    var onBranch: (LinearIssue) -> Void = { _ in }
    var onSendToClaude: (LinearDetails) -> Void = { _ in }
    var onOpen: (LinearIssue) -> Void = { _ in }
    var onOpenParent: (LinearIssue.Parent) -> Void = { _ in }
    var onFail: (_ title: String, _ reason: String) -> Void = { _, _ in }

    init(number: String, summary: LinearIssue?, monitor: LinearMonitor) {
        (self.number, self.summary, self.monitor) = (number, summary, monitor)
        composer = ReplyBox(draft: monitor.drafts[number] ?? "")
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private var shown: LinearIssue? { details?.issue ?? summary }

    override func loadView() {
        let root = IssuePage()
        root.onCopy = { [weak self] in self?.copyLink(nil) }
        stateBar.spacing = 8
        stateBar.setClippingResistancePriority(.defaultLow, for: .horizontal)
        stateBar.edgeInsets = NSEdgeInsets(top: 0, left: 16, bottom: 0, right: 8)
        author.spacing = 6
        messageLabel.textColor = .secondaryLabelColor
        for (button, action) in [(branchButton, #selector(createBranch(_:))), (claudeButton, #selector(sendToClaude(_:)))] {
            button.target = self
            button.action = action
        }
        branchButton.fill = Theme.fill
        claudeButton.linkSymbol = "bubble.left"
        claudeButton.toolTip = "Put this issue in the input of the open chat"
        let top = NSStackView(views: [Self.outdented(parentBox), titleField, author, messageLabel]), bottom = NSStackView(views: [body, Self.outdented(parts), activity])
        for stack in [top, bottom, parentBox, parts, body, activity] {
            stack.orientation = .vertical
            stack.alignment = .leading
        }
        for stack in [top, bottom] { for view in stack.arrangedSubviews { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true } }
        top.spacing = 10
        bottom.spacing = 30
        body.spacing = 12
        activity.spacing = 12
        parts.spacing = 0
        let layout = OverviewLayout(top: top, side: facts, action: branchStep, bottom: bottom)
        facts.isColumn = layout.isWide == true
        layout.onChange = { [facts] in facts.isColumn = $0 }

        composer.canResolve = false
        composer.textView.placeholder = "Leave a comment\u{2026}"
        composer.textView.setAccessibilityLabel("Comment on the issue")
        composer.sendButton.toolTip = "Send the comment (\u{2318}\u{21A9})"
        composer.onTextChange = { [monitor, number] in monitor.drafts[number] = $0.isEmpty ? nil : $0 }
        composer.onSend = { [weak self] in self?.comment() }
        let box = InputBox(), line = SeparatorLine(), bottomLine = HairlineView()
        box.wantsLayer = true
        box.cornerRadius = 8
        composer.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(composer)
        for view in [stateBar, line, layout, bottomLine, box] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            stateBar.topAnchor.constraint(equalTo: root.topAnchor), stateBar.heightAnchor.constraint(equalToConstant: SidebarListController.headerHeight - 1),
            stateBar.leadingAnchor.constraint(equalTo: root.leadingAnchor), stateBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            line.topAnchor.constraint(equalTo: stateBar.bottomAnchor), line.heightAnchor.constraint(equalToConstant: 1),
            line.leadingAnchor.constraint(equalTo: root.leadingAnchor), line.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            layout.topAnchor.constraint(equalTo: line.bottomAnchor), layout.leadingAnchor.constraint(equalTo: root.leadingAnchor), layout.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bottomLine.topAnchor.constraint(equalTo: layout.bottomAnchor), bottomLine.heightAnchor.constraint(equalToConstant: 1),
            bottomLine.leadingAnchor.constraint(equalTo: root.leadingAnchor), bottomLine.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            box.topAnchor.constraint(equalTo: bottomLine.bottomAnchor, constant: 13), box.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14),
            box.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16), box.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            composer.topAnchor.constraint(equalTo: box.topAnchor), composer.bottomAnchor.constraint(equalTo: box.bottomAnchor),
            composer.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 12), composer.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -8),
        ])
        view = root
        update()
    }

    /// The rows in it have room for a fill around their text, which then stands below the title.
    private static func outdented(_ stack: NSStackView) -> NSView {
        let frame = NSView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        frame.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: frame.topAnchor), stack.bottomAnchor.constraint(equalTo: frame.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: frame.leadingAnchor, constant: -OverviewLayout.rowInset), stack.trailingAnchor.constraint(equalTo: frame.trailingAnchor, constant: OverviewLayout.rowInset),
        ])
        return frame
    }

    func focus() { view.window?.makeFirstResponder(composer.textView.isEditable ? composer.textView : view) }

    /// Takes what the monitor knows now.
    func update() {
        guard isViewLoaded else { return }
        details = monitor.details[number]
        composer.viewer = monitor.inbox?.viewer ?? ""
        let state = State(details: details, problem: monitor.failures[number]?.text, isOnBranch: isOnBranch())
        guard state != shownState else { return }
        let before = shownState
        shownState = state
        showState(state)
        titleField.attributedStringValue = PullRequestLook.text(shown?.title ?? number, size: 23, weight: .semibold)
        if before == nil || before?.details?.issue.parent != details?.issue.parent { showParent() }
        messageLabel.isHidden = details != nil
        messageLabel.stringValue = state.problem ?? "Loading\u{2026}"
        composer.superview?.isHidden = details == nil
        guard let details else { return }
        showAuthor(details)
        showFacts()
        if before?.details?.body != details.body {
            body.show(ReviewText.clean(details.body).isEmpty ? [TextBlock(PullRequestLook.text("No description.", size: 14, color: .tertiaryLabelColor))] : views(of: details.body))
        }
        if before?.details?.children != details.children { showParts(details.children) }
        if before?.details?.comments != details.comments { showActivity(details) }
    }

    // MARK: Parts

    private func views(of markdown: String) -> [NSView] {
        IssueLook.pieces(markdown).map { piece in
            switch piece {
            case .text(let text): return TextBlock(IssueLook.text(text))
            case .picture(let url, let title):
                let view = PictureView(url, title: title, monitor: monitor)
                view.onOpen = { [weak self] in self?.open($0) }
                return view
            }
        }
    }

    private(set) var popup: PopupPanel?

    private func open(_ picture: PictureView) {
        guard let window = view.window, let data = monitor.keptPicture(picture.url), let size = PictureView.size(of: data) else { return }
        popup?.close()
        let room = (window.screen?.visibleFrame.size ?? window.frame.size).applying(.init(scaleX: 0.85, y: 0.85)), scale = min(1, room.width / size.width, room.height / size.height)
        let panel = PopupPanel(title: picture.title, content: PicturePage(data, size), size: NSSize(width: max(480, size.width * scale), height: max(300, size.height * scale)))
        panel.onClose = { [weak self, weak panel] in if self?.popup === panel { self?.popup = nil } }
        popup = panel
        panel.open(over: window)
    }

    private func showState(_ state: State) {
        stateBar.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let place = PullRequestLook.line(PullRequestLook.text(shown?.number ?? number, color: .secondaryLabelColor))
        let space = NSView()
        place.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(760), for: .horizontal)
        space.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        let more = IconButton("ellipsis", "More", size: 28, pointSize: 13)
        more.target = self
        more.action = #selector(showMore(_:))
        more.isEnabled = shown != nil
        // The rest, and all of it in a narrow pane, is in the menu.
        let buttons = shown.map { issue in
            isRoomy ? [
                IconButton("arrow.up.right.square", "Open in Linear") { Self.open(issue.url) },
                IconButton("link", "Copy Title as Link", confirms: true) { Self.copy(issue) },
                IconButton("arrow.triangle.branch", "Copy Branch Name", confirms: true) { Self.copy(issue.branch) },
            ] : []
        } ?? []
        var views: [NSView] = [shown.flatMap { IssueLook.icon($0.state, size: 15) }.map { NSImageView(image: $0) }, place, space].compactMap(\.self)
        if state.details != nil, let problem = state.problem {
            let warning = PullRequestLook.line(PullRequestLook.text("Not up to date", color: ReviewLook.running))
            warning.toolTip = problem
            views.append(warning)
        }
        branchButton.isEnabled = shown != nil && !state.isOnBranch
        branchButton.title = state.isOnBranch ? "On Its Branch" : "Create Branch\u{2026}"
        branchButton.toolTip = shown.map { state.isOnBranch ? "The current branch is for this issue" : "Start \($0.branch)" }
        claudeButton.isEnabled = state.details != nil
        for view in views + buttons + [more, claudeButton] { stateBar.addArrangedSubview(view) }
        for view in buttons { stateBar.setCustomSpacing(4, after: view) }
    }

    private var isRoomy = true

    override func viewDidLayout() {
        super.viewDidLayout()
        let isRoomy = view.bounds.width >= 560
        guard isRoomy != self.isRoomy else { return }
        self.isRoomy = isRoomy
        // Not during layout.
        DispatchQueue.main.async { [weak self] in if let self, let shownState { showState(shownState) } }
    }

    private func showAuthor(_ details: LinearDetails) {
        author.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let name = details.creator ?? "Someone", line = NSMutableAttributedString(attributedString: PullRequestLook.text(name, weight: .medium))
        line.append(PullRequestLook.text("  \(ReviewLook.age(details.created))", color: .tertiaryLabelColor))
        let label = PullRequestLook.line(line), space = NSView()
        label.toolTip = "Written on \(details.created.formatted(date: .abbreviated, time: .shortened))"
        space.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        for view in [NSImageView(image: Avatar.image(name, size: 18)), label, space] { author.addArrangedSubview(view) }
    }

    private var isChanging = false { didSet { showFacts() } }
    private weak var stateRow: NSView?

    private func showFacts() {
        guard let details else { return }
        let issue = details.issue
        let state = SideRow(image: IssueLook.icon(issue.state), text: PullRequestLook.text(isChanging ? "Changing\u{2026}" : issue.state.name), trailing: isChanging ? nil : ReviewLook.symbol("chevron.down", .secondaryLabelColor, size: 9, weight: .semibold),
                            toolTip: "Change the state", onClick: isChanging ? nil : { [weak self] in self?.showStates() })
        stateRow = state
        let priority = SideRow(image: IssueLook.priority(issue.priority), text: PullRequestLook.text(issue.priorityName, color: issue.priority == 0 ? .secondaryLabelColor : .labelColor))
        let assignee = details.assignee.map { SideRow(image: Avatar.image($0, size: 18), text: PullRequestLook.text($0), toolTip: "It is assigned to them") }
            ?? SideRow(image: ReviewLook.symbol("person.crop.circle.dashed", .secondaryLabelColor, size: 14), text: PullRequestLook.text("Nobody", color: .secondaryLabelColor))
        func plain(_ symbol: String, _ text: String, _ toolTip: String) -> SideRow { SideRow(image: ReviewLook.symbol(symbol, .secondaryLabelColor, size: 12), text: PullRequestLook.text(text), toolTip: toolTip) }
        var shown = [PullRequestLook.fact("Status", [state]), PullRequestLook.fact("Priority", [priority]), PullRequestLook.fact("Assigned to", [assignee])]
        if let due = details.due { shown.append(PullRequestLook.fact("Due", [plain("calendar", IssueLook.day(due), "")])) }
        if let estimate = details.estimate { shown.append(PullRequestLook.fact("Estimate", [plain("triangle", estimate.formatted(), "")])) }
        if !issue.labels.isEmpty { shown.append(PullRequestLook.fact("Labels", issue.labels.map { SideRow(image: IssueLook.dot($0), text: PullRequestLook.text($0.name)) })) }
        shown.append(PullRequestLook.fact(issue.project == nil ? "Team" : "Project", [plain(issue.project == nil ? "person.2" : "square.stack.3d.up", issue.project?.name ?? details.team, "")]))
        if !details.links.isEmpty {
            shown.append(PullRequestLook.fact("Links", details.links.prefix(8).map { link in
                SideRow(image: ReviewLook.symbol("link", .secondaryLabelColor, size: 12), text: PullRequestLook.text(link.title), toolTip: link.url.absoluteString) { Self.open(link.url) }
            }))
        }
        facts.show(shown)
    }

    private func showParent() {
        let above = shown?.parent
        for view in [parentBox, parentBox.superview] { view?.isHidden = above == nil }
        parentBox.show(above.map { above in
            let text = NSMutableAttributedString(attributedString: PullRequestLook.text("Sub-issue of  \(above.number)  ", color: .secondaryLabelColor))
            text.append(PullRequestLook.text(above.title, weight: .medium))
            return [SideRow(image: ReviewLook.symbol("arrow.turn.left.up", .secondaryLabelColor, size: 11), text: text, toolTip: "Open \(above.number)") { [weak self] in self?.onOpenParent(above) }]
        } ?? [])
    }

    private func showParts(_ issues: [LinearIssue]) {
        for view in [parts, parts.superview] { view?.isHidden = issues.isEmpty }
        let title = NSMutableAttributedString(attributedString: PullRequestLook.text("Sub-issues", size: 15, weight: .semibold))
        title.append(PullRequestLook.text("  \(issues.count { $0.state.kind.isDone }) of \(issues.count) done", color: .secondaryLabelColor))
        let label = PullRequestLook.inset(title), rows = issues.map { issue in
            let text = NSMutableAttributedString(attributedString: PullRequestLook.text(issue.number + "  ", color: .secondaryLabelColor))
            text.append(PullRequestLook.text(issue.title, color: issue.state.kind.isDone ? .secondaryLabelColor : .labelColor))
            return SideRow(image: IssueLook.icon(issue.state), text: text, trailing: issue.assignee.map { Avatar.image($0, size: 18) },
                           toolTip: [issue.state.name, issue.priorityName, issue.assignee ?? "Nobody"].joined(separator: ", ")) { [weak self] in self?.onOpen(issue) }
        }
        parts.show(issues.isEmpty ? [] : [label] + rows)
        if !issues.isEmpty { parts.setCustomSpacing(8, after: label) }
    }

    private func showActivity(_ details: LinearDetails) {
        let title = NSTextField(labelWithAttributedString: PullRequestLook.text("Activity", size: 15, weight: .semibold))
        let cards = details.threads.map { thread in
            CardView(NSStackView(views: thread.enumerated().flatMap { index, comment -> [NSView] in
                (index > 0 ? [SeparatorLine(height: 1)] : []) + [ThreadCard.who(comment.author, comment.date, index == 0 && comment.isResolved ? TagView("Resolved") : nil)] + views(of: comment.body)
            }), isVertical: true)
        }
        activity.show(cards.isEmpty ? [] : [title] + cards)
    }

    // MARK: What the user does

    func stateMenu() -> NSMenu {
        let current = details?.issue.state, states = details?.states ?? []
        let menu = MenuAction.menu(states.map { state in MenuAction(state.name) { [weak self] in self?.change(to: state) } })
        for (item, state) in zip(menu.items, states) {
            item.image = IssueLook.icon(state, size: 12)
            item.state = state.id == current?.id ? .on : .off
        }
        return menu
    }

    private func showStates() { if let stateRow { stateMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: stateRow.isFlipped ? stateRow.bounds.maxY + 4 : -4), in: stateRow) } }

    private func change(to state: LinearState) {
        guard let issue = details?.issue, issue.state.id != state.id, !isChanging else { return }
        isChanging = true
        Task { [weak self, monitor] in
            do { try await monitor.setState(state, of: issue) } catch { self?.fail("Could not change the state of \(issue.number)", error) }
            self?.isChanging = false
        }
    }

    private func comment() {
        guard let issue = details?.issue, !composer.isSending else { return }
        let text = composer.text
        composer.isSending = true
        Task { [weak self, monitor] in
            do {
                try await monitor.comment(text, on: issue)
                self?.composer.isSending = false
                self?.composer.clear(text)
            } catch {
                self?.composer.isSending = false
                self?.fail("Could not send the comment", error)
            }
        }
    }

    private func fail(_ title: String, _ error: any Error) { onFail(title, (error as? LinearProblem)?.text ?? error.localizedDescription) }

    @objc private func createBranch(_ sender: Any?) { if let shown { onBranch(shown) } }
    @objc private func sendToClaude(_ sender: Any?) { if let details { onSendToClaude(details) } }
    @objc private func copyLink(_ sender: Any?) { if let shown { Self.copy(shown) } }
    @objc private func openPage(_ sender: Any?) { if let shown { Self.open(shown.url) } }
    @objc private func showMore(_ sender: NSButton) {
        if let shown { MenuAction.menu([MenuAction("Create Branch\u{2026}", isEnabled: branchButton.isEnabled) { [weak self] in self?.createBranch(nil) }] + IssuesViewController.actions(for: shown)).popUp(positioning: nil, at: NSPoint(x: 0, y: sender.isFlipped ? sender.bounds.maxY + 4 : -4), in: sender) }
    }

    /// Where text can have links it is one, elsewhere it is Markdown.
    static func copy(_ issue: LinearIssue, to pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        pasteboard.setString(issue.htmlLink, forType: .html)
        pasteboard.setString(issue.markdownLink, forType: .string)
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Anyone can have written the address.
    static func open(_ url: URL) { if ["https", "http"].contains(url.scheme?.lowercased()) { NSWorkspace.shared.open(url) } }
}

private final class IssuePage: ReviewBackground {
    var onCopy: () -> Void = {}

    /// A click on a text of the page puts the keyboard there, and without a selection it has nothing to copy.
    private var hasNothingElseToCopy: Bool {
        guard let text = window?.firstResponder as? NSTextView else { return window?.firstResponder === self }
        return !text.isEditable && text.selectedRange().length == 0 && text.isDescendant(of: self)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command, event.charactersIgnoringModifiers == "c", hasNothingElseToCopy {
            onCopy()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
