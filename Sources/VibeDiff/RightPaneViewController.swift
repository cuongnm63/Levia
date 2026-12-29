import AppKit
import VibeDiffCore

/// The right pane: a tab per chat, with the account at their right, each Claude Code in its own terminal window, which starts when the tab is first shown in an open pane.
final class RightPaneViewController: NSViewController {
    /// With this account, or that of the project.
    private let makeChat: (ClaudeAccount?) -> ClaudeTab
    private(set) var chats: [ClaudeTab] = []
    private(set) var current: ClaudeTab
    /// A chat came, went or does something else.
    var onChange: () -> Void = {}
    /// Of the shown chat.
    let accountButton = HeaderButton(label: "Claude account", fontSize: 13, inset: 8)
    /// Claude waits for an answer in the shown chat.
    let asksSign = AsksSign()
    private(set) lazy var bar = TabBar(addTitle: "New Chat", label: "Chats", look: .chats, trailing: {
        let stack = NSStackView(views: [asksSign, accountButton])
        stack.spacing = 8
        stack.detachesHiddenViews = true
        return stack
    }())
    private let container = NSView()
    /// Set by the first start, so layout during the window's setup starts nothing.
    private var starts = false

    init(makeChat: @escaping (ClaudeAccount?) -> ClaudeTab) {
        self.makeChat = makeChat
        current = makeChat(nil)
        super.init(nibName: nil, bundle: nil)
        add(current)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func add(_ chat: ClaudeTab) {
        chats.append(chat)
        connect(chat)
    }

    private func connect(_ chat: ClaudeTab) {
        chat.onChange = { [weak self] in self?.showTabs() }
        chat.openElsewhere = { [weak self, weak chat] in Set(self?.chats.filter { $0 !== chat }.compactMap(\.conversationID) ?? []) }
    }

    override func loadView() {
        accountButton.isSoft = true
        let root = NSView()
        bar.onAdd = { [weak self] in self?.newChat() }
        bar.onChoose = { [weak self] id in
            guard let self, let chat = chats.first(where: { ObjectIdentifier($0) == id }) else { return }
            show(chat)
            focus()
        }
        bar.onClose = { [weak self] id in
            if let self, let chat = chats.first(where: { ObjectIdentifier($0) == id }) { close(chat) }
        }
        bar.onCloseOthers = { [weak self] id in
            guard let self, let chat = chats.first(where: { ObjectIdentifier($0) == id }) else { return }
            for other in chats where other !== chat { close(other) }
            show(chat)
        }
        for view in [bar, container] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bar.topAnchor.constraint(equalTo: root.topAnchor),
            container.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            container.topAnchor.constraint(equalTo: bar.bottomAnchor),
            container.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        view = root
        showTabs()
        showOnly(current, in: container)
    }

    // MARK: Tabs

    /// A new chat next to the others, with the keyboard; or one that continues the project's last conversation.
    @discardableResult
    func newChat(continuingLast: Bool = false) -> ClaudeTab {
        // The page that asks is already there.
        if !continuingLast, current.past != nil {
            current.choose(.new)
            focus()
            return current
        }
        let chat = makeChat(nil)
        add(chat)
        if continuingLast { chat.continueLast() }
        show(chat)
        focus()
        return chat
    }

    /// For a browser: behind the shown one, and without the keyboard.
    func addChat(continuingLast: Bool) -> ClaudeTab {
        let chat = makeChat(nil)
        add(chat)
        if continuingLast { chat.continueLast() }
        showTabs()
        return chat
    }

    /// In the shown chat while it has not started, else in a new tab.
    func continueLast() {
        if !current.hasStarted { current.continueLast() } else { newChat(continuingLast: true) }
    }

    func show(_ chat: ClaudeTab) {
        current = chat
        if isViewLoaded { showOnly(chat, in: container) }
        showTabs()
        if starts { startShown() }
    }

    func step(_ offset: Int) {
        guard chats.count > 1, let index = chats.firstIndex(where: { $0 === current }) else { return }
        show(chats[(index + offset + chats.count) % chats.count])
        focus()
    }

    /// False when there is only one, not started: a new one would take its place.
    func closeShown() -> Bool {
        if chats.count == 1, !current.hasStarted { return false }
        close(current)
        return true
    }

    /// The neighbour takes its place; the last one is replaced by a new chat. Claude Code keeps the conversation for `/resume`.
    func close(_ chat: ClaudeTab) {
        guard let index = chats.firstIndex(where: { $0 === chat }) else { return }
        let hadFocus = hasFocus
        chats.remove(at: index)
        chat.onChange = nil
        ProcessTeardown.finishLater(chat.shutdown())
        if chats.isEmpty { add(makeChat(nil)) }
        if current === chat { show(chats[min(index, chats.count - 1)]) } else { showTabs() }
        drop(chat)
        if hadFocus { focus() }
    }

    /// A new chat takes its place, with the account of the project now, and goes on with a copy of `file`. Claude Code keeps the old conversation.
    func replace(_ chat: ClaudeTab, continuing file: URL?) -> ClaudeTab {
        let next = makeChat(nil), hadFocus = current === chat && hasFocus
        if let file { next.continueCopy(of: file) }
        next.predecessor = ObjectIdentifier(chat)
        if let index = chats.firstIndex(where: { $0 === chat }) {
            chats[index] = next
            chat.onChange = nil
            connect(next)
            if current === chat { show(next) } else { showTabs() }
            drop(chat)
            if hadFocus { focus() }
        }
        ProcessTeardown.finishLater(chat.shutdown())
        return next
    }

    /// Chats that have not started change to the project's account; a running one keeps its own.
    func updateAccounts(_ all: [ClaudeAccount], project: ClaudeAccount?) {
        for chat in chats {
            if let renamed = all.first(where: { $0.id == chat.account?.id }) { chat.account = renamed }
            if !chat.hasStarted { chat.account = project }
        }
        showTabs()
    }

    func title(_ chat: ClaudeTab) -> String {
        let words = chat.conversationTitle.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        // What the tools call a terminal in which nothing was said yet.
        guard !words.isEmpty, !["claude code", "codex", "openai codex"].contains(words.lowercased()) else { return "New Chat" }
        return words.count > 40 ? words.prefix(40) + "\u{2026}" : words
    }

    private func showTabs() {
        guard isViewLoaded else { return }
        onChange()
        asksSign.isHidden = !current.isAsking
        bar.show(chats.map { chat in
            .init(id: ObjectIdentifier(chat), title: title(chat), status: chat.problem != nil ? .failed : chat.isAsking && chat !== current ? .waiting : .none)
        }, shown: ObjectIdentifier(current))
    }

    func focus() { current.focus() }
    var hasFocus: Bool { current.hasFocus }

    /// Starts the shown chat once the pane is open.
    func startShown() {
        starts = true
        if isViewLoaded, view.window != nil, !view.isHiddenOrHasHiddenAncestor { current.startIfNeeded() }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        // Most of a narrow pane is for the tabs.
        accountButton.widestName = min(150, view.bounds.width * 0.3)
        if starts { startShown() }
    }

    /// Hangs up every Claude Code.
    func shutdown() -> [ProcessTeardown] { chats.flatMap { $0.shutdown() } }
}

/// "Asks", beside the account.
final class AsksSign: NSView {
    private static let font = NSFont.systemFont(ofSize: 13)

    init() {
        super.init(frame: .zero)
        isHidden = true
        toolTip = "Claude waits for your answer"
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel("Claude asks")
        setContentHuggingPriority(.required, for: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var intrinsicContentSize: NSSize { NSSize(width: 22 + ceil(("Asks" as NSString).size(withAttributes: [.font: Self.font]).width), height: 18) }

    override func draw(_ dirtyRect: NSRect) {
        Theme.asks.setFill()
        let circle = NSRect(x: 0, y: (bounds.height - 16) / 2, width: 16, height: 16)
        NSBezierPath(ovalIn: circle).fill()
        let mark = NSAttributedString(string: "?", attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .bold), .foregroundColor: Theme.onAsks]), size = mark.size()
        mark.draw(at: NSPoint(x: circle.midX - size.width / 2, y: circle.midY - size.height / 2))
        let text = NSAttributedString(string: "Asks", attributes: [.font: Self.font, .foregroundColor: Theme.asks])
        text.draw(at: NSPoint(x: 22, y: (bounds.height - text.size().height) / 2))
    }
}
