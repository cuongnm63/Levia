import AppKit
import VibeDiffCore

// MARK: Claude accounts

extension ProjectWindowController {
    func setUpAccounts() {
        rightPane.accountButton.target = self
        rightPane.accountButton.action = #selector(showAccounts(_:))
        rightPane.onChange = { [weak self] in self?.chatsChanged() }
        accountObservers = [accounts.observe { [weak self] in
            guard let self else { return }
            rightPane.updateAccounts(accounts.all, project: accounts.chosen(for: project))
        }, monitor.observe { [weak self] in self?.showStatus() }]
        showStatus()
    }

    private func chatsChanged() {
        showStatus()
        guard monitor.isAutomatic else { return }
        // Only next to a Claude Code that runs: a window that is just looked at asks nothing.
        for chat in rightPane.chats where chat.isRunning {
            if monitor[chat.account].login == nil, loginsRead.insert(chat.account?.id ?? "").inserted { readLogin(of: chat.account) }
        }
    }

    private func readLogin(of account: ClaudeAccount?) {
        Task { [launcher, monitor] in
            if case .success(let launch) = await launcher(.continueLast) { _ = await monitor.readLogin(of: account, with: launch) }
        }
    }

    /// Of the shown chat, which may have begun with another account than the project has now.
    private func showStatus() {
        let account = chat.account, login = monitor[account].login.map { ": " + Self.text($0) } ?? ""
        rightPane.accountButton.show(account?.name ?? ClaudeAccounts.defaultName)
        rightPane.accountButton.toolTip = "The Claude account of the chat\(login)"
    }

    // MARK: The list

    @objc func showAccounts(_ sender: Any?) {
        if let accountPanel, accountPanel.parent != nil { return accountPanel.close() }
        guard accountPanel?.wasClosedByCurrentEvent != true, let window else { return }
        if split.sideItem.isCollapsed { showSidePane(sender) }
        // The logins that were shown last stay until Claude Code has answered again.
        let shown = chat.account, choices = accountChoices(for: chat).map { account in
            AccountPanel.Choice(account: account, login: login(of: account), isCurrent: account?.id == shown?.id)
        }
        let panel = AccountPanel(choices)
        panel.onChoose = { [weak self] in self?.askToUse($0) }
        panel.onRename = { [weak self] in self?.askForName(of: $0) }
        panel.onRemove = { [weak self] in self?.askAndRemove($0) }
        panel.onAdd = { [weak self] in self?.askForAccount() }
        accountPanel = panel
        panel.open(below: rightPane.accountButton, of: window)
        for (index, choice) in choices.enumerated() {
            Task { [weak panel, launcher, monitor] in
                guard case .success(let launch) = await launcher(.continueLast), let login = await monitor.readLogin(of: choice.account, with: launch) else { return }
                panel?.show(login: Self.text(login), ofRow: index)
            }
        }
    }

    /// nil is what the shell has.
    var allAccounts: [ClaudeAccount?] { (accounts.main != nil ? [] : [nil]) + accounts.all }

    func accountChoices(for chat: ClaudeTab) -> [ClaudeAccount?] { (accounts.main != nil && chat.account != nil ? [] : [nil]) + accounts.all }

    /// As it was last said; empty when it is not known.
    func login(of account: ClaudeAccount?) -> String { monitor[account].login.map(Self.text) ?? "" }

    /// nil when Claude Code does not answer.
    func askLogin(of account: ClaudeAccount?) async -> ClaudeLogin? {
        guard case .success(let launch) = await launcher(.continueLast) else { return nil }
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
        guard chat.conversation != nil else { return AccountChange(title: "Switch to \u{201C}\(name)\u{201D}?", text: text, handOver: nil) }
        let stop = chat.record?.isWorking == true ? " Claude is still working in it, and stops." : ""
        return AccountChange(title: "Switch to \u{201C}\(name)\u{201D}?", text: text,
                             handOver: "\(name) goes on with a copy of \u{201C}\(rightPane.title(chat))\u{201D}, so all of it, with the code in it, is sent with that account. This tab leaves \(old), which keeps the original.\(stop)")
    }

    private func askToUse(_ account: ClaudeAccount?) {
        let chat = chat
        guard let window, window.isVisible, chat.account?.id != account?.id || accounts.chosen(for: project)?.id != account?.id else { return }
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

    /// Opens a terminal with Claude Code's own login, which continues in the browser.
    func logIn(to account: ClaudeAccount?) {
        Task { [weak self, launcher] in
            let result = await launcher(.continueLast)
            guard let self else { return }
            switch result {
            case .success(let launch): logIn(with: launch.using(account))
            case .failure: report("Claude Code was not found", "Install it, or check that your shell's PATH includes it.")
            }
        }
    }

    private func logIn(with launch: ClaudeLaunch) {
        showProject()
        codeArea.showPanel(true)
        panel.openTerminal(command: launch.loginCommand)
    }

    // MARK: Questions

    private func askForAccount() {
        window?.askForName("Add a Claude account", button: "Add", name: "", accepts: { [accounts] in accounts.accepts($0) }, text: { [accounts] name in
            let folder = (accounts.folder(for: name.isEmpty ? "name" : name) as NSString).abbreviatingWithTildeInPath
            return "It has its own login, settings, plugins and conversations, which Claude Code keeps in \(folder). This project uses it from now on.\n\nYou log in with your browser; VibeDiff does not see the password."
        }) { [weak self] name in
            guard let self else { return }
            let account = accounts.add(name)
            use(account)
            Task { [weak self, launcher] in
                guard case .success(let launch) = await launcher(.continueLast) else { self?.logIn(to: account); return }
                // The folder may be one that was used before.
                if await self?.monitor.readLogin(of: account, with: launch)?.isLoggedIn != true { self?.logIn(with: launch.using(account)) }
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
