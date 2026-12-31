import Foundation

/// The next message that Claude Code suggests, faint in its empty message field.
public struct ChatSuggestion: Equatable, Sendable {
    public enum Look: Sendable { case plain, faint, cursor }
    public typealias Cell = (text: String, look: Look)

    public let text: String
    /// The rows of the field.
    public let rows: Range<Int>

    public init?(rows: [String], cells: (Int) -> [Cell]) {
        guard let field = ChatPanel.field(in: rows) else { return nil }
        var lines: [String] = [], looks: [Look] = []
        for row in field {
            let cells = cells(row).dropFirst(row == field.lowerBound ? 1 : 0)
            lines.append(cells.map(\.text).joined())
            looks += cells.filter { !$0.text.allSatisfy(\.isWhitespace) }.map(\.look)
        }
        // The cursor stands on the first letter.
        guard looks.count > 1, looks[0] != .plain, looks.dropFirst().allSatisfy({ $0 == .faint }) else { return nil }
        let text = lines.joined(separator: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        // What stands there before the first message, and while messages wait.
        guard text.count <= 500, !text.hasPrefix("Try \""), !text.hasPrefix("Press up ") else { return nil }
        (self.text, self.rows) = (text, field)
    }
}
