import Foundation

/// A question of Claude Code with numbered answers, found in the rows of its terminal.
public struct ChatQuestion: Equatable, Sendable {
    public struct Answer: Equatable, Sendable { public let number: Int, title: String, detail: String }

    public let text: [String]
    public let answers: [Answer]

    /// The answer that lets the person write one of their own.
    public var free: Answer? { answers.first { $0.title.lowercased().hasPrefix("type something") } }

    /// Without empty rows.
    private var lines: [String] { text.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }

    /// The command that waits for a yes, with what Claude Code says about it. nil for any other question.
    public var command: [String]? {
        let lines = lines
        return lines.count > 2 && lines[0] == "Bash command" && lines.last == "Do you want to proceed?" ? Array(lines[1..<(lines.count - 1)]) : nil
    }

    /// In one line, for whoever does not see the question.
    public var summary: String {
        let lines = lines
        if let command = command?.first { return "Asks to run \(command)" }
        if lines.count > 1 {
            switch lines[0] {
            case "Edit file": return "Asks to edit \(lines[1])"
            case "Create file", "Write file": return "Asks to write \(lines[1])"
            default: break
            }
        }
        return lines.last { $0.hasSuffix("?") } ?? "Asks something"
    }

    public init?(rows: [String]) {
        let rows = rows.map { row in
            var row = Substring(row)
            while let last = row.last, last.isWhitespace || last == "\u{2502}" { row.removeLast() }
            if row.first == "\u{2502}" { row.removeFirst() }
            return String(row)
        }
        func answer(_ row: String) -> (number: Int, title: String, isChosen: Bool)? {
            guard let found = row.wholeMatch(of: /\s*([❯›]\s*)?(\d{1,2})[.)]\s+(\S.*)/), let number = Int(found.2) else { return nil }
            return (number, String(found.3), found.1 != nil)
        }
        func isRule(_ row: String) -> Bool { row.count { "\u{2500}\u{2501}\u{256D}\u{256E}".contains($0) } >= 10 }

        guard let first = rows.lastIndex(where: { answer($0)?.number == 1 }) else { return nil }
        var answers: [Answer] = [], isChosen = false, isOpen = true, footer = ""
        for row in rows[first...] {
            if let next = answer(row), next.number == answers.count + 1 {
                answers.append(Answer(number: next.number, title: next.title, detail: ""))
                isChosen = isChosen || next.isChosen
                isOpen = true
            } else if row.allSatisfy(\.isWhitespace) || isRule(row) { isOpen = false } else if isOpen, row.first == " ", let last = answers.last {
                answers[answers.count - 1] = Answer(number: last.number, title: last.title, detail: (last.detail + " " + row.trimmingCharacters(in: .whitespaces)).trimmingCharacters(in: .whitespaces))
            }
            footer += row.lowercased() + "\n"
        }
        // A list that is being typed looks alike, but nothing below it says how to leave it.
        guard answers.count > 1, isChosen, footer.replacing("esc to interrupt", with: "").contains(/\besc\b/) else { return nil }

        var text: [String] = []
        for row in rows[..<first].reversed() {
            if isRule(row) || text.count == 60 { break }
            text.append(row)
        }
        while text.last?.allSatisfy(\.isWhitespace) == true { text.removeLast() }
        while text.first?.allSatisfy(\.isWhitespace) == true { text.removeFirst() }
        self.text = text.reversed()
        self.answers = answers
    }
}
