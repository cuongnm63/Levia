import Foundation

/// What a command of Claude Code opened in its terminal in place of the message field, such as `/config`.
public struct ChatPanel: Equatable, Sendable {
    public let rows: [String]

    public init?(rows: [String]) {
        guard !Self.hasField(rows) else { return nil }
        // Only its last lines say that something can be left.
        let filled = rows.filter { !$0.allSatisfy(\.isWhitespace) }
        guard filled.suffix(4).joined(separator: "\n").lowercased().replacing("esc to interrupt", with: "").contains(/\besc\b/) else { return nil }
        let first = rows.lastIndex(where: Self.isEdge).map { $0 + 1 } ?? 0, shown = Self.trimmed(rows[first...])
        self.rows = shown.isEmpty ? Self.trimmed(rows[...]) : shown
        if self.rows.isEmpty { return nil }
    }

    /// The field where messages are written, between two lines.
    public static func hasField(_ rows: [String]) -> Bool { field(in: rows) != nil }

    static func field(in rows: [String]) -> Range<Int>? {
        guard let first = rows.indices.dropFirst().last(where: { (rows[$0].hasPrefix("❯") || rows[$0].hasPrefix(">")) && isEdge(rows[$0 - 1]) }) else { return nil }
        return first..<(rows[first...].firstIndex(where: isEdge) ?? rows.count)
    }

    /// What Claude Code said below a command that it keeps out of the conversation.
    public static func outcome(of command: String, in rows: [String]) -> String? {
        func plain(_ row: some StringProtocol) -> String { row.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        let command = plain(command)
        guard let place = rows.indices.last(where: { index in
            guard let mark = rows[index].first, "❯>".contains(mark), index == 0 || !isEdge(rows[index - 1]) else { return false }
            return plain(rows[index].dropFirst()) == command
        }) else { return nil }
        let said = trimmed(rows[(place + 1)...].prefix { !isEdge($0) }).map { $0.replacing(/^(\s*⎿\s*|\s{1,5})/, with: "") }
        return said.isEmpty ? nil : said.joined(separator: "\n")
    }

    /// A line across the terminal; the boxes inside a panel have corners.
    private static func isEdge(_ row: String) -> Bool {
        guard let first = row.first, "\u{2500}\u{2501}\u{2594}".contains(first) else { return false }
        return row.count { "\u{2500}\u{2501}\u{2594}".contains($0) } >= 20
    }

    private static func trimmed(_ rows: ArraySlice<String>) -> [String] {
        var rows = rows.map { row in String(row.reversed().drop(while: \.isWhitespace).reversed()) }[...]
        while rows.last?.isEmpty == true { rows.removeLast() }
        while rows.first?.isEmpty == true { rows.removeFirst() }
        return Array(rows)
    }
}
