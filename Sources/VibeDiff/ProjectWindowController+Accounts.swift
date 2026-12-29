import AppKit
import VibeDiffCore

// MARK: Accounts of Claude Code and of Codex

extension ProjectWindowController {
    /// What runs in the shown chat, as the buttons name it that put something there.
    var chatName: String { chat.tool == .claude ? "Claude" : "Codex" }

    /// They say Claude or Codex with the chat that is shown.
    func showChatName() {
        let name = chatName
        guard name != shownChatName else { return }
        shownChatName = name
        fileTabs.askButton.title = "Ask \(name)"
        Shortcuts.shared.tip(fileTabs.askButton, "Send the file, or the selected code, to \(name)", #selector(addFileToClaude(_:)))
        code.codeView.sendButton.show(name)
        reviewScreen.review?.chatName = name
        issueScreen.issue?.claudeButton.title = "Send to \(name)"
        ThreadCard.chatName = name
    }

    /// Finds what the account runs.
    func launcher(for account: ClaudeAccount?) -> ClaudeLaunch.Launcher { account?.tool == .codex ? codexLauncher : launcher }

    func setUpAccounts() {
        rightPane.accountButton.target = self
        rightPane.accountButton.action = #selector(showAccounts(_:))
        rightPane.onChange = { [weak self] in self?.chatsChanged() }
        accountObservers = [accounts.observe { [weak self] in
            guard let self else { return }
            rightPane.updateAccounts(accounts.all, project: accounts.chosen(for: project))
        }, monitor.observe { [weak self] in
            self?.showStatus()
            self?.showAccountsAgain()
        }]
        showStatus()
        watchUsage()
    }

    private func chatsChanged() {
        showStatus()
        guard monitor.isAutomatic else { return }
        // Only next to a Claude Code that runs: a window that is just looked at asks nothing.
        for chat in rightPane.chats where chat.isRunning {
            if monitor[chat.account].login == nil, loginsRead.insert(chat.account?.id ?? "").inserted { readLogin(of: chat.account) }
            // Once for a chat that begins with a login that is known; the monitor does not ask again within its pause.
            askUsage(of: chat.account, pause: AccountMonitor.pause)
        }
    }

    private func readLogin(of account: ClaudeAccount?) {
        Task { [weak self, monitor, launcher = launcher(for: account)] in
            guard case .success(let launch) = await launcher(.continueLast), await monitor.readLogin(of: account, with: launch)?.isLoggedIn == true else { return }
            // Only somebody who is logged in has a plan.
            self?.askUsage(of: account, pause: AccountMonitor.pause)
        }
    }

    /// Of the shown chat, which may have begun with another account than the project has now.
    private func showStatus() {
        let account = chat.account, login = monitor[account].login.map { ": " + Self.text($0) } ?? ""
        rightPane.accountButton.show(account?.name ?? ClaudeAccounts.defaultName)
        rightPane.accountButton.mark = ToolMark.image(chat.tool)
        showChatName()
        let usage = showUsage(of: account)
        rightPane.accountButton.toolTip = "The \(chat.tool == .claude ? "Claude" : "Codex") account of the chat\(login)" + (usage.isEmpty ? "" : ". " + usage)
    }

    // MARK: The list

    @objc func showAccounts(_ sender: Any?) {
        if let accountPanel, accountPanel.parent != nil { return accountPanel.close() }
        guard accountPanel?.wasClosedByCurrentEvent != true, let window else { return }
        if split.sideItem.isCollapsed { showSidePane(sender) }
        // The logins that were shown last stay until Claude Code has answered again.
        let shown = chat.account, choices = accountChoices(for: chat).map { account in
            AccountPanel.Choice(account: account, login: login(of: account), isCurrent: account?.id == shown?.id, usage: monitor[account].usage?.limits ?? [])
        }
        let panel = AccountPanel(choices)
        panel.note = "For this chat"
        panel.onChoose = { [weak self] in self?.askToUse($0) }
        panel.onRename = { [weak self] in self?.askForName(of: $0) }
        panel.onRemove = { [weak self] in self?.askAndRemove($0) }
        panel.onAdd = { [weak self] in self?.askForAccount() }
        accountPanel = panel
        panel.open(below: rightPane.accountButton, of: window)
        for (index, choice) in choices.enumerated() {
            Task { [weak self, weak panel, monitor, launcher = launcher(for: choice.account)] in
                guard case .success(let launch) = await launcher(.continueLast), let login = await monitor.readLogin(of: choice.account, with: launch) else { return }
                panel?.show(login: Self.text(login), ofRow: index)
                // Only somebody who is logged in has a plan. The list is open, so its numbers may be half a minute old at most.
                if monitor.isAutomatic { self?.askUsage(of: choice.account, pause: .seconds(30)) }
            }
        }
    }

    /// nil is what the shell has.
    var allAccounts: [ClaudeAccount?] { (accounts.main != nil ? [] : [nil]) + accounts.all }

    func accountChoices(for chat: ClaudeTab) -> [ClaudeAccount?] { (accounts.main != nil && chat.account != nil ? [] : [nil]) + accounts.all }

    /// As it was last said; empty when it is not known.
    func login(of account: ClaudeAccount?) -> String { monitor[account].login.map(Self.text) ?? "" }

    /// nil when the tool does not answer.
    func askLogin(of account: ClaudeAccount?) async -> ClaudeLogin? {
        guard case .success(let launch) = await launcher(for: account)(.continueLast) else { return nil }
        return await monitor.readLogin(of: account, with: launch)
    }

    private static func text(_ login: ClaudeLogin) -> String { login.isLoggedIn ? login.email ?? "Logged in" : "Not logged in" }

    /// What another account means for the chat, in the question here and on the page of a phone.
    struct AccountChange {
        let title, text: String
        /// nil when nothing was said yet.
        let handOver: String?
    }

    func change(of chat: ClaudeTab, to account: ClaudeAccount?) -> AccountChange {
        let name = account?.name ?? ClaudeAccounts.defaultName, old = chat.account?.name ?? ClaudeAccounts.defaultName
        let text = "New chats of this project use it from now on, on this Mac and on your phone."
        // Neither tool can go on with a conversation of the other.
        guard chat.conversation != nil, chat.tool == account?.tool ?? .claude else { return AccountChange(title: "Switch to \u{201C}\(name)\u{201D}?", text: text, handOver: nil) }
        let stop = chat.record?.isWorking == true ? " Claude is still working in it, and stops." : ""
        return AccountChange(title: "Switch to \u{201C}\(name)\u{201D}?", text: text,
                             handOver: "\(name) goes on with a copy of \u{201C}\(rightPane.title(chat))\u{201D}, so all of it, with the code in it, is sent with that account. This tab leaves \(old), which keeps the original.\(stop)")
    }

    private func askToUse(_ account: ClaudeAccount?) {
        let chat = chat
        guard let window, window.isVisible, chat.account?.id != account?.id || accounts.chosen(for: project)?.id != account?.id else { return }
        // To the other tool there is nothing to hand over, so nothing is asked: the chat stays as it is, and the next one begins beside it.
        if chat.tool != account?.tool ?? .claude { return use(account, for: chat) }
        // The chat has it already; only the next ones change.
        let change = chat.account?.id == account?.id ? AccountChange(title: "Switch to \u{201C}\(account?.name ?? ClaudeAccounts.defaultName)\u{201D}?", text: "New chats of this project use it from now on.", handOver: nil) : change(of: chat, to: account)
        guard let handOver = change.handOver else { return ask(change.title, change.text, button: "Switch") { $0.use(account, for: chat) } }
        let alert = Question()
        alert.messageText = change.title
        alert.informativeText = "\(change.text)\n\nContinue Conversation: \(handOver)\n\nNew Chat: this one stays open with its account."
        for title in ["Continue Conversation", "New Chat", "Cancel"] { alert.addButton(withTitle: title) }
        alert.beginSheetModal(for: window) { [weak self] response in
            switch response {
            case .alertFirstButtonReturn: self?.handOver(chat, to: account)
            case .alertSecondButtonReturn: self?.use(account, for: chat)
            default: break
            }
        }
    }

    private func handOver(_ chat: ClaudeTab, to account: ClaudeAccount?) {
        Task { [weak self] in
            // Its tab would be gone for an account that cannot go on.
            guard let self, await askLogin(of: account)?.isLoggedIn != false else {
                self?.report("\u{201C}\(account?.name ?? ClaudeAccounts.defaultName)\u{201D} is not logged in", "Nothing was changed. Log in below, then choose the account again.")
                self?.logIn(to: account)
                return
            }
            use(account, for: chat, handsOver: true)
        }
    }

    func use(_ account: ClaudeAccount?) { use(account, for: chat) }

    private func use(_ account: ClaudeAccount?, for chat: ClaudeTab, handsOver: Bool = false) {
        let next = switchAccount(of: chat, to: account, handsOver: handsOver)
        if next !== chat {
            rightPane.show(next)
            rightPane.focus()
        }
        showSidePane(nil)
    }

    /// For this project from now on. A running chat stays with the account it began with, as Claude Code keeps its conversation there:
    /// it goes on with a new one next to it, or a copy of it takes its place.
    func switchAccount(of chat: ClaudeTab, to account: ClaudeAccount?, handsOver: Bool) -> ClaudeTab {
        let file = chat.conversation
        project.account = account?.id ?? ProjectStore.defaultAccount
        rightPane.updateAccounts(accounts.all, project: account)
        guard chat.account?.id != account?.id, rightPane.chats.contains(where: { $0 === chat }) else { return chat }
        if handsOver, let file { return rightPane.replace(chat, continuing: file) }
        // Nothing was said in it.
        if chat.record != nil, file == nil { return rightPane.replace(chat, continuing: nil) }
        return rightPane.addChat(continuingLast: false)
    }

    /// Opens a terminal with the tool's own login, which continues in the browser.
    func logIn(to account: ClaudeAccount?) {
        Task { [weak self, launcher = launcher(for: account)] in
            let result = await launcher(.continueLast)
            guard let self else { return }
            switch result {
            case .success(let launch): logIn(with: launch.using(account))
            case .failure: report("\((account?.tool ?? .claude).title) was not found", "Install it, or check that your shell's PATH includes it.")
            }
        }
    }

    private func logIn(with launch: ClaudeLaunch) {
        showProject()
        codeArea.showPanel(true)
        panel.openTerminal(command: launch.loginCommand)
    }

    // MARK: Questions

    /// A name, and whether it is one of Claude Code or of Codex.
    private func askForAccount() {
        guard let window, window.attachedSheet == nil else { return }
        let alert = Question(), field = NameField(), box = FieldBox(field), tools = ChoiceControl(labels: ChatTool.allCases.map(\.title), label: "What the account runs")
        let whole = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 70))
        alert.messageText = "Add an account"
        field.font = .systemFont(ofSize: 13)
        field.placeholderString = "Name, such as Work"
        tools.frame = NSRect(origin: NSPoint(x: 0, y: 42), size: tools.intrinsicContentSize)
        box.frame = NSRect(x: 0, y: 0, width: 420, height: 32)
        whole.addSubview(tools)
        whole.addSubview(box)
        let add = alert.addButton(withTitle: "Add")
        alert.addButton(withTitle: "Cancel")
        let show = { [weak alert, weak add, weak field, weak tools, accounts] in
            guard let field, let tools else { return }
            let name = field.name, tool = ChatTool.allCases[tools.selectedSegment]
            let folder = (accounts.folder(for: name.isEmpty ? "name" : name, tool: tool) as NSString).abbreviatingWithTildeInPath
            let kept = tool == .claude ? "login, settings, plugins and conversations, which Claude Code keeps" : "login, settings and conversations, which Codex keeps"
            alert?.informativeText = "It has its own \(kept) in \(folder). This project uses it from now on.\n\nYou log in with your browser; VibeDiff does not see the password."
            add?.isEnabled = accounts.accepts(name)
        }
        let chooser = MenuAction("") { show() }
        tools.target = chooser
        tools.action = #selector(MenuAction.choose(_:))
        field.onChange = { _ in show() }
        show()
        alert.accessoryView = whole
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            // The choice holds it only weakly.
            _ = chooser
            let name = field.name, tool = ChatTool.allCases[tools.selectedSegment]
            guard response == .alertFirstButtonReturn, let self, accounts.accepts(name) else { return }
            let account = accounts.add(name, tool: tool)
            use(account)
            Task { [weak self] in
                guard let self else { return }
                guard case .success(let launch) = await launcher(for: account)(.continueLast) else { return logIn(to: account) }
                // The folder may be one that was used before.
                if await monitor.readLogin(of: account, with: launch)?.isLoggedIn != true { logIn(with: launch.using(account)) }
            }
        }
    }

    private func askForName(of account: ClaudeAccount) {
        window?.askForName("Rename \u{201C}\(account.name)\u{201D}", button: "Rename", name: account.name, accepts: { [accounts] in accounts.accepts($0, for: account) },
                   text: { _ in "Its folder stays \((account.folder as NSString).abbreviatingWithTildeInPath)." }) { [weak self] in
            self?.accounts.rename(account, to: $0)
        }
    }

    private func askAndRemove(_ account: ClaudeAccount) {
        ask("Remove \u{201C}\(account.name)\u{201D}?", "Projects that use it go back to \(ClaudeAccounts.defaultName). The login and the conversations stay in \((account.folder as NSString).abbreviatingWithTildeInPath), so you can add it again with the same name.",
            button: "Remove") { $0.accounts.remove(account) }
    }
}
