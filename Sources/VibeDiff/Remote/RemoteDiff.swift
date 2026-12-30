import Foundation
import VibeDiffCore

/// A diff as the page draws it: rows with their texts cut where the look changes.
nonisolated enum RemoteDiff {
    static let mostRows = 4000, longestLine = 2000

    static func value(_ diff: FileDiff, path: String, oldPath: String?, isWhole: Bool, takesComments: Bool = false) -> JSONValue {
        let all = diff.rows(in: .unified, expanded: isWhole ? nil : []), rows = all.prefix(mostRows)
        let old = Colors(diff.old, path: oldPath ?? path, isNeeded: diff.hunks.contains { !$0.old.isEmpty }), new = Colors(diff.new, path: path, isNeeded: true)
        let shown = rows.map { row -> JSONValue in
            switch row {
            case .fold(_, let count): return .array([.string("f"), .number(Double(count))])
            default:
                guard let (side, line) = row.line(in: nil) else { return .null }
                let isOld = side == .old, text = isOld ? diff.old[line] : diff.new[line]
                var mark: Range<Int>?
                if row.isChange, let pair = diff.pair(of: line, on: side) {
                    mark = isOld ? inlineChanges(old: text, new: diff.new[pair])?.old : inlineChanges(old: diff.old[pair], new: text)?.new
                }
                let kind = row.isChange ? isOld ? "r" : "a" : "c"
                let parts: [JSONValue] = [.string(kind), .number(Double(line + 1)), .array(runs(text, (isOld ? old : new).spans(line), mark.map { [$0] } ?? []))]
                return .array(takesComments && diff.canComment(line...line, isOld: isOld) ? parts + [.bool(true)] : parts)
            }
        }
        return .object([
            "rows": .array(shown), "more": .number(Double(all.count - rows.count)),
            "added": .number(Double(diff.hunks.reduce(0) { $0 + $1.new.count })), "removed": .number(Double(diff.hunks.reduce(0) { $0 + $1.old.count })),
        ])
    }

    /// A whole file as it is.
    static func file(_ text: TextLines, path: String) -> [String: JSONValue] {
        let colors = Colors(text, path: path, isNeeded: true), count = min(text.count, mostRows)
        return ["rows": .array((0..<count).map { .array([.string("c"), .number(Double($0 + 1)), .array(runs(text[$0], colors.spans($0), []))]) }), "more": .number(Double(text.count - count))]
    }

    /// A line that a search found, without the space before it.
    static func match(_ match: SearchMatch, _ query: SearchQuery) -> JSONValue {
        let text = String(match.text.drop { $0.isWhitespace })
        let marks = query.ranges(in: text).map { NSRange($0, in: text) }.map { $0.location..<($0.location + $0.length) }
        return .array([.number(Double(match.line)), .array(runs(text[...], ExcerptColors.spans(ofLine: text, path: match.path), marks))])
    }

    /// The colors of one side, read a hundred lines at a time.
    private final class Colors {
        private let tree: SyntaxTree?, lines: LineColors?, count: Int
        private var known: [Int: [[TokenSpan]]] = [:]

        init(_ text: TextLines, path: String, isNeeded: Bool) {
            count = text.count
            let isColored = isNeeded && text.count > 0 && text.text.utf8.count <= SyntaxTree.byteLimit
            tree = isColored ? Language(path: path).flatMap { SyntaxTree(text, language: $0) } : nil
            lines = isColored && tree == nil ? LineColors.Kind(path: path, firstLine: text[0]).flatMap { LineColors(text, kind: $0) } : nil
        }

        func spans(_ line: Int) -> [TokenSpan] {
            guard tree != nil || lines != nil else { return [] }
            let part = line / 100
            if known[part] == nil {
                let range = (part * 100)..<min(count, part * 100 + 100)
                known[part] = tree?.spans(in: range) ?? lines?.spans(in: range) ?? []
            }
            return known[part].flatMap { $0.indices.contains(line % 100) ? $0[line % 100] : nil } ?? []
        }
    }

    /// A text alone, or with the kind of the word and whether it is marked: what changed, or what was searched for.
    private static func runs(_ line: Substring, _ spans: [TokenSpan], _ marks: [Range<Int>]) -> [JSONValue] {
        let text = Array(line.utf16.prefix(longestLine))
        var kinds = [UInt8](repeating: 0, count: text.count)
        for span in spans where !span.kind.isPlain { for index in span.utf16Range.clamped(to: 0..<text.count) { kinds[index] = span.kind.rawValue } }
        var runs: [JSONValue] = [], start = 0
        func look(_ index: Int) -> (UInt8, Bool) { (kinds[index], marks.contains { $0.contains(index) }) }
        while start < text.count {
            let (kind, isMarked) = look(start)
            var end = start + 1
            while end < text.count, look(end) == (kind, isMarked) { end += 1 }
            let part = JSONValue.string(String(decoding: text[start..<end], as: UTF16.self))
            runs.append(kind == 0 && !isMarked ? part : .array([part, .number(Double(kind)), .bool(isMarked)]))
            start = end
        }
        if line.utf16.count > longestLine { runs.append(.string("\u{2026}")) }
        return runs
    }
}
