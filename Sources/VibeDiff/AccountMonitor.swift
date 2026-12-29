import Foundation
import VibeDiffCore

/// What Claude Code last said about each account: who is logged in, and how much of the plan is used. Shared by all windows.
final class AccountMonitor {
    static let changed = Notification.Name("VibeDiff.AccountMonitor.changed")

    struct Status: Equatable {
        var login: ClaudeLogin?
        var usage: PlanUsage?
    }

    /// Each answer takes a Claude Code of its own for a moment, and the server limits how often it may be asked.
    static let pause: Duration = .seconds(300)

    /// Asks by itself while chats are used.
    let isAutomatic: Bool
    private var statuses: [String: Status] = [:]
    private var asked: [String: ContinuousClock.Instant] = [:]
    private var asking: [String: Task<Void, Never>] = [:]

    init(isAutomatic: Bool = false) { self.isAutomatic = isAutomatic }

    subscript(account: ClaudeAccount?) -> Status { statuses[Self.id(account)] ?? Status() }

    private static func id(_ account: ClaudeAccount?) -> String { account?.id ?? "" }

    private func set(_ account: ClaudeAccount?, _ change: (inout Status) -> Void) {
        change(&statuses[Self.id(account), default: Status()])
        NotificationCenter.default.post(name: Self.changed, object: self)
    }

    func readLogin(of account: ClaudeAccount?, with launch: ClaudeLaunch) async -> ClaudeLogin? {
        let login = await launch.using(account).login()
        if let login { set(account) { $0.login = login } }
        return login
    }

    /// Whether it would ask now: not while an answer is on its way, and not within `pause` of the last question.
    func mayReadUsage(of account: ClaudeAccount?, pause: Duration) -> Bool {
        let id = Self.id(account)
        return account?.tool != .codex && asking[id] == nil && asked[id].map { ContinuousClock.now - $0 >= pause } ?? true
    }

    /// Not again within `pause`, also after no answer.
    func readUsage(of account: ClaudeAccount?, pause: Duration = AccountMonitor.pause, with launcher: @escaping ClaudeLaunch.Launcher) async {
        // Only Claude Code says how much of a plan is used.
        guard account?.tool != .codex else { return }
        let id = Self.id(account)
        if let task = asking[id] { return await task.value }
        guard asked[id].map({ ContinuousClock.now - $0 >= pause }) ?? true else { return }
        asked[id] = .now
        let task = Task {
            if case .success(let launch) = await launcher(.new), let usage = await launch.using(account).usage() { set(account) { $0.usage = usage } }
            asking[id] = nil
        }
        asking[id] = task
        await task.value
    }

    func observe(_ work: @escaping @MainActor @Sendable () -> Void) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(forName: Self.changed, object: self, queue: .main) { _ in MainActor.assumeIsolated(work) }
    }
}
