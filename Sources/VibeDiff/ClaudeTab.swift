import AppKit
import os
import SwiftTerm
import VibeDiffCore

/// One chat: Claude Code, or Codex, in its own terminal window, run in the project with one account, which it keeps.
/// It starts when the tab is first shown in an open pane.
final class ClaudeTab: NSViewController, LocalProcessTerminalViewDelegate {
    var account: ClaudeAccount? {
        didSet { if past != nil, account?.id != oldValue?.id { lookAgain() } }
    }
    private(set) var session: ClaudeLaunch.Session
    private let launcher: ClaudeLaunch.Launcher
    /// For an account of Codex; without one Codex counts as not found.
    private let codexLauncher: ClaudeLaunch.Launcher?
    /// What the account runs.
    var tool: ChatTool { account?.tool ?? .claude }
    /// The chat whose place it took, which a page may still show.
    var predecessor: ObjectIdentifier?
    private(set) var terminalView: LocalProcessTerminalView?
    private let clipboardGuard = ClipboardGuard()
    private let host = NSView()
    private let bar = NSStackView()
    private let barLabel = NSTextField(wrappingLabelWithString: "")
    /// The title, the run or the account changed.
    var onChange: (() -> Void)?

    private var mayStart = false
    private(set) var hasStarted = false
    private var isShutDown = false
    /// What was put in before Claude Code could take it.
    private var waiting: [String] = []
    private(set) var isReady = false
    /// What can be resumed, while the person has not chosen yet.
    private(set) var past: [TranscriptHistory.Past]?
    private var isChosen = false
    private var startPage: ChatStartView?
    /// Conversations that other tabs have.
    var openElsewhere: () -> Set<String> = { [] }
    private(set) var isRunning = false
    private(set) var problem: String?
    /// What its hooks say, for the page of a phone.
    private(set) var record: ChatRecord?
    /// The end of its conversation while Claude works; see `status`.
    var glance: ChatConversation?
    /// A question of Claude Code waits for an answer; `ChatNotices` looks for it.
    var isAsking = false { didSet { if isAsking != oldValue { onChange?() } } }
    /// What Claude Code calls the conversation, in the terminal's title.
    private(set) var conversationTitle = ""

    init(account: ClaudeAccount?, session: ClaudeLaunch.Session = .new, launcher: @escaping ClaudeLaunch.Launcher, codexLauncher: ClaudeLaunch.Launcher? = nil) {
        self.account = account
        self.session = session
        self.launcher = launcher
        self.codexLauncher = codexLauncher
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func loadView() {
        let root = NSView()
        host.wantsLayer = true

        // What is wrong, and what to do then, has to be readable in a narrow pane.
        barLabel.maximumNumberOfLines = 3
        barLabel.cell?.truncatesLastVisibleLine = true
        barLabel.isSelectable = false
        barLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        barLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let again = PillButton("Start Again", target: self, action: #selector(startAgain(_:)))
        bar.orientation = .horizontal
        bar.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        bar.addArrangedSubview(barLabel)
        bar.addArrangedSubview(again)
        bar.isHidden = true

        let stack = NSStackView(views: [host, bar])
        stack.orientation = .vertical
        stack.spacing = 0
        stack.alignment = .width
        stack.translatesAutoresizingMaskIntoConstraints = false
        host.setContentHuggingPriority(.defaultLow, for: .vertical)
        host.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(100), for: .vertical)
        host.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(100), for: .horizontal)
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            stack.topAnchor.constraint(equalTo: root.topAnchor),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        view = root
        installTerminalView()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        startIfPossible()
    }

    private func installTerminalView() {
        let terminal = TerminalViewController.makeTerminal(in: host, delegate: clipboardGuard, folder: URL(fileURLWithPath: "/"))
        terminal.processDelegate = self
        terminalView = terminal
        if let terminalView { TerminalViewController.applyColors(to: terminalView, host: host) }
    }

    var hasFocus: Bool {
        guard isViewLoaded, let responder = view.window?.firstResponder as? NSView else { return false }
        if let startPage { return responder.isDescendant(of: startPage) }
        guard let terminalView, !terminalView.isHiddenOrHasHiddenAncestor else { return false }
        return responder === terminalView || responder.isDescendant(of: terminalView)
    }

    func focus() {
        if let startPage { view.window?.makeFirstResponder(startPage.list); return }
        guard isViewLoaded, let terminalView, !terminalView.isHiddenOrHasHiddenAncestor else { return }
        view.window?.makeFirstResponder(terminalView)
    }

    // MARK: Running

    /// Once the pane is open; Claude Code draws for the size it starts with.
    func startIfNeeded() {
        mayStart = true
        startIfPossible()
    }

    /// Before the first start only: a running conversation stays what it is.
    func continueLast() {
        guard !hasStarted else { return }
        if past != nil { return choose(.continueLast) }
        session = .continueLast
    }

    /// Before the first start only.
    func continueCopy(of file: URL) {
        guard !hasStarted else { return }
        session = .copy(of: file)
    }

    // MARK: What it begins with

    /// The id of the conversation it has or is about to go on with.
    var conversationID: String? {
        if let file = record?.conversation { return file.deletingPathExtension().lastPathComponent }
        return if case .resume(let id) = session { id } else { nil }
    }

    private func offer(_ found: [TranscriptHistory.Past]) {
        let hadFocus = hasFocus
        past = found
        hasStarted = false
        let page = ChatStartView(found) { [weak self] id in self?.choose(id.map { .resume($0) } ?? .new) }
        startPage = page
        host.isHidden = true
        if let stack = host.superview as? NSStackView {
            stack.insertArrangedSubview(page, at: 0)
            // The empty label in the list would pull the page together: the stack's own alignment is weaker.
            page.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        if hadFocus { focus() }
        onChange?()
    }

    private func leaveStartPage() {
        past = nil
        startPage?.removeFromSuperview()
        startPage = nil
        host.isHidden = false
    }

    func choose(_ session: ClaudeLaunch.Session) {
        guard past != nil, !isShutDown else { return }
        // Another tab went on with it in the meantime.
        if case .resume(let id) = session, openElsewhere().contains(id) { return lookAgain() }
        let hadFocus = hasFocus
        leaveStartPage()
        view.layoutSubtreeIfNeeded()
        (self.session, isChosen, hasStarted) = (session, true, true)
        start()
        if hadFocus { focus() }
    }

    private func lookAgain() {
        let hadFocus = hasFocus
        leaveStartPage()
        hasStarted = true
        start()
        if hadFocus { focus() }
    }

    /// The file of its conversation, once something was said.
    var conversation: URL? { record?.conversation.flatMap { TranscriptHistory.hasMessage($0) ? $0 : nil } }

    private func startIfPossible() {
        guard mayStart, !hasStarted, past == nil, !isShutDown, isViewLoaded, view.window != nil, view.bounds.width >= 100, terminalView != nil else { return }
        hasStarted = true
        start()
    }

    /// For a browser, also in a pane that was never open.
    func startUnseen() {
        guard !hasStarted, past == nil, !isShutDown, terminalView != nil else { return }
        hasStarted = true
        start()
    }

    private func start() {
        let session = session, account = account, tool = tool
        Task { [weak self, launcher, codexLauncher] in
            let result = tool == .claude ? await launcher(session) : await codexLauncher?(session) ?? .failure(.notFound)
            guard let self, !isShutDown, let terminalView else { return }
            switch result {
            case .success(let launch):
                let launch = launch.using(account)
                // Only Claude Code keeps conversations where the app can list them; Codex has its own `/resume`.
                if tool == .claude, session == .new, !isChosen, waiting.isEmpty {
                    let found = await TranscriptHistory.all(configDirectory: launch.configDirectory, cwd: launch.folder)
                    guard !isShutDown, self.terminalView === terminalView else { return }
                    guard self.account?.id == account?.id else { return start() }
                    let others = openElsewhere(), free = found.filter { !others.contains($0.id) }
                    if !free.isEmpty, waiting.isEmpty { return offer(free) }
                }
                (terminalView as? ProjectTerminalView)?.folder = launch.folder
                isReady = false
                record?.end()
                record = launch.record
                record?.begin()
                terminalView.setProcessOutputHandler(Self.firstOutputHandler { [weak self] in self?.becameReady() })
                // The login environment comes without a terminal; the user's own CLAUDE_CODE_* settings stay.
                var environment = launch.environment
                environment["TERM"] = "xterm-256color"
                environment["COLORTERM"] = "truecolor"
                if environment["LANG"] == nil { environment["LANG"] = "en_US.UTF-8" }
                terminalView.startProcess(executable: launch.executable.path, args: launch.arguments,
                                          environment: environment.map { "\($0.key)=\($0.value)" },
                                          execName: tool.command, currentDirectory: launch.folder.path)
                isRunning = true
                problem = nil
            case .failure:
                fail("\(tool.title) was not found. Install it, or check that your shell\u{2019}s PATH includes it.")
            }
            onChange?()
        }
    }

    private nonisolated static func firstOutputHandler(_ onFirst: @escaping @MainActor @Sendable () -> Void) -> @Sendable () -> Void {
        let fired = OSAllocatedUnfairLock(initialState: false)
        return {
            let first = fired.withLock { state -> Bool in
                defer { state = true }
                return !state
            }
            if first { DispatchQueue.main.async { MainActor.assumeIsolated { onFirst() } } }
        }
    }

    /// Its input is drawn a moment after the first output.
    private func becameReady() {
        terminalView?.setProcessOutputHandler(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self, isRunning else { return }
            isReady = true
            waiting.forEach(type)
            waiting = []
        }
    }

    /// Into the input, as a paste: a line break does not send it.
    func paste(_ text: String) {
        if past != nil { choose(.new) }
        if isReady { type(text) } else { waiting.append(text) }
    }

    /// Claude Code turns on bracketed paste, so several lines stay in the input.
    private func type(_ text: String) {
        guard let terminalView else { return }
        terminalView.send(txt: text.contains("\n") ? "\u{1B}[200~" + text + "\u{1B}[201~" : text)
    }

    @objc private func startAgain(_ sender: Any?) {
        startAgain()
        focus()
    }

    func startAgain() {
        guard !isShutDown, !isRunning else { return }
        bar.isHidden = true
        terminalView?.removeFromSuperview()
        terminalView = nil
        installTerminalView()
        // The conversation it had goes on.
        switch session {
        case .copy where conversation == nil: break
        case .resume: if let conversationID { session = .resume(conversationID) }
        default: session = .continueLast
        }
        start()
    }

    private func fail(_ message: String) {
        problem = message
        isRunning = false
        barLabel.stringValue = message
        bar.isHidden = false
    }

    /// Releases the terminal; the caller hangs up Claude Code with the teardown, and escalates for what survives.
    func shutdown() -> [ProcessTeardown] {
        isShutDown = true
        leaveStartPage()
        record?.end()
        guard let terminalView else { return [] }
        var teardowns: [ProcessTeardown] = []
        if let process = terminalView.process, process.running, process.shellPid > 1 {
            var group = process.shellPid
            if case .success(.some(let descriptor)) = process.duplicatePrimaryDescriptor() {
                let foreground = tcgetpgrp(descriptor)
                if foreground > 0 { group = foreground }
                close(descriptor)
            }
            teardowns.append(ProcessTeardown(shell: process.shellPid, group: group == process.shellPid ? nil : group, signal: SIGHUP, patience: 0))
        }
        terminalView.terminate()
        terminalView.processDelegate = nil
        terminalView.setProcessOutputHandler(nil)
        terminalView.removeFromSuperview()
        self.terminalView = nil
        isRunning = false
        return teardowns
    }

    // MARK: LocalProcessTerminalViewDelegate

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        // Claude Code puts a mark before the name of the conversation.
        let name = String(title.drop { !$0.isLetter && !$0.isNumber }).trimmingCharacters(in: .whitespaces)
        guard name != conversationTitle else { return }
        conversationTitle = name
        onChange?()
    }

    func processTerminated(source: TerminalView, exitCode: Int32?) {
        guard !isShutDown, source === terminalView else { return }
        let name = tool.title
        fail(exitCode == 0 ? "\(name) has ended." : exitCode.map { "\(name) ended with code \($0)." } ?? "\(name) was stopped by a signal.")
        onChange?()
    }

    func processFailedToStart(source: TerminalView, error: LocalProcessError) {
        guard !isShutDown, source === terminalView else { return }
        fail("\(tool.title) could not start: \(TerminalViewController.reason(error))")
        onChange?()
    }
}
