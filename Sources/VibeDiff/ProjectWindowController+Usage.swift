import AppKit
import VibeDiffCore

// MARK: How much of a plan is used

extension ProjectWindowController {
    /// After an answer the numbers are new, so they may be asked for again soon; while Claude works, or Codex is looked at, once a minute.
    private static let pauseAfterAnswer: Duration = .seconds(10), pauseAtWork: Duration = .seconds(60)

    /// Every 10 seconds, a look at two files of each chat, which costs nothing. Claude Code itself is asked only when a chat has answered since the last look, or still works.
    func watchUsage() {
        guard monitor.isAutomatic else { return }
        let timer = Timer(timeInterval: 10, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.lookAtUsage() } }
        timer.tolerance = 2
        RunLoop.main.add(timer, forMode: .common)
        usageTimer = timer
    }

    func lookAtUsage() {
        guard monitor.isAutomatic else { return }
        for chat in rightPane.chats where chat.tool == .claude && chat.isRunning {
            guard let record = chat.record else { continue }
            let id = ObjectIdentifier(chat), done = record.doneSince
            if done != answered[id] {
                // Asked a moment ago, or an answer from before the end is on its way: at the next look then.
                guard monitor.mayReadUsage(of: chat.account, pause: Self.pauseAfterAnswer) else { continue }
                answered[id] = done
                askUsage(of: chat.account, pause: Self.pauseAfterAnswer)
            } else if record.isWorking {
                askUsage(of: chat.account, pause: Self.pauseAtWork)
            }
        }
        answered = answered.filter { id, _ in rightPane.chats.contains { ObjectIdentifier($0) == id } }
        // Codex has no hooks that say when it has answered: its numbers are asked for while its chat is looked at.
        if chat.tool == .codex, chat.isRunning, NSApp.isActive, window?.isKeyWindow == true { askUsage(of: chat.account, pause: Self.pauseAtWork) }
    }

    /// Not more often than `pause`, whoever asks, and only of somebody who is logged in: nobody else has a plan.
    func askUsage(of account: ClaudeAccount?, pause: Duration) {
        guard monitor[account].login?.isLoggedIn == true else { return }
        Task { [monitor, launcher = launcher(for: account)] in await monitor.readUsage(of: account, pause: pause, with: launcher) }
    }

    /// The two limits of the shown chat's account, beside its name.
    func showUsage(of account: ClaudeAccount?) -> String {
        let limits = UsageLook.main(monitor[account].usage)
        rightPane.accountButton.levels = limits.map { (Double(UsageLook.percent($0)) / 100, UsageLook.color($0)) }
        rightPane.accountButton.note = UsageLook.pressing(limits).map { ("\(UsageLook.percent($0))%", $0.severity == "normal" ? nil : UsageLook.color($0)) }
        return UsageLook.summary(limits)
    }

    /// What Claude Code said since the list was opened.
    func showAccountsAgain() {
        guard let panel = accountPanel, panel.parent != nil else { return }
        for (index, row) in panel.rows.enumerated() {
            let login = login(of: row.choice.account)
            panel.show(login: login.isEmpty ? nil : login, usage: monitor[row.choice.account].usage?.limits, ofRow: index)
        }
    }
}
