import Foundation
import SwiftTerm
import VibeDiffCore

/// What Claude does in a chat, for a page that shows something else.
nonisolated struct ChatStatus: Equatable, Sendable {
    /// The most pressing one first.
    enum Kind: Int, Sendable { case asks, works, done, quiet }
    var kind = Kind.quiet
    var text = ""
    var since: Date?

    var value: JSONValue {
        let name = switch kind {
        case .asks: "asks"
        case .works: "works"
        case .done: "done"
        case .quiet: "quiet"
        }
        return .object(["is": .string(name), "text": .string(text), "since": since.map(JSONValue.date) ?? .null])
    }
}

extension ClaudeTab {
    func status() async -> ChatStatus {
        // What is read here are the hooks, the file and the screen of Claude Code: of Codex nothing is known.
        guard tool == .claude, isRunning, let terminalView else { return ChatStatus() }
        let (status, next) = await Self.look(terminalView, record, (terminalView as? ProjectTerminalView)?.folder, glance)
        glance = next
        return status
    }

    @concurrent private static func look(_ view: TerminalView, _ record: ChatRecord?, _ root: URL?, _ glance: ChatConversation?) async -> (ChatStatus, ChatConversation?) {
        let rows = view.terminalContentSnapshot(region: .history(maximumScrollbackRows: 0))?.rows.map(\.text) ?? []
        if let question = ChatQuestion(rows: rows) { return (ChatStatus(kind: .asks, text: question.summary), nil) }
        guard record?.isWorking == true || rows.contains(where: { $0.contains("esc to interrupt") }) else {
            return (record?.doneSince.map { ChatStatus(kind: .done, text: "Done", since: $0) } ?? ChatStatus(), nil)
        }
        // Its last lines say enough, and a long conversation costs memory.
        var glance = glance ?? ChatConversation(root: root ?? URL(filePath: "/"), area: 256_000)
        _ = glance.read(record?.conversation)
        // The hook that says it is done does not run after an interruption.
        if glance.isInterrupted { return (ChatStatus(), glance) }
        return (ChatStatus(kind: .works, text: glance.doing ?? "Working", since: record?.workingSince), glance)
    }
}
