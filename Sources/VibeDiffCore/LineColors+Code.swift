import Foundation

extension LineColors.Line {
    func has(_ text: [UInt16], at start: Int) -> Bool {
        guard start + text.count <= units.count else { return false }
        for index in text.indices where units[start + index] != text[index] { return false }
        return true
    }

    /// The place after the bracket that closes the one at `start`, if it does in this line.
    func closing(_ start: Int) -> Int? {
        let open = units[start], close: UInt16 = open == 0x28 ? 0x29 : open == 0x5B ? 0x5D : 0x7D
        var depth = 0
        for index in start..<units.count {
            if units[index] == open { depth += 1 }
            if units[index] == close { depth -= 1 }
            if depth == 0 { return index + 1 }
        }
        return nil
    }

    func end(of start: Int, where belongs: (Unicode.Scalar) -> Bool) -> Int {
        var end = start
        while let next = at(end), belongs(next) { end += 1 }
        return end
    }

    /// Colors of a part, which begins at `start`.
    mutating func add(_ part: [TokenSpan], from start: Int) {
        for span in part { add(span.utf16Range.lowerBound + start, span.utf16Range.upperBound + start, span.kind) }
    }

    /// `1_000`, `0xFF`, `1.5e-3` and `10px`, but only the first number of `1..2`.
    mutating func number() {
        let start = index, isHex = at(start) == "0" && (at(start + 1) == "x" || at(start + 1) == "X")
        while let next = at(index) {
            if next.isInName || next == "." && at(index + 1)?.isDigit == true { index += 1; continue }
            if next == "+" || next == "-", !isHex, at(index - 1) == "e" || at(index - 1) == "E", at(index + 1)?.isDigit == true { index += 1; continue }
            break
        }
        add(start, index, .number)
    }
}

extension LineColors {
    static func code(_ units: [UInt16], _ rules: CodeRules, _ state: inout State) -> [TokenSpan] {
        var line = Line(units)
        switch state.mode {
        case .comment(let block, let depth): comment(&line, rules, block, depth: depth, from: 0, &state)
        case .text(let text): string(&line, rules, text, from: 0, &state)
        case .lines(let end):
            let start = line.end(of: 0) { $0 == " " || $0 == "\t" }
            guard line.has(end, at: start), line.at(start + end.count)?.isInName != true else {
                line.add(0, units.count, .string)
                return line.spans
            }
            line.index = start + end.count
            line.add(start, line.index, .string)
            state.mode = .plain
        default: break
        }
        var naming: TokenKind?, isFirst = line.index == 0, heredoc: State.Mode?
        scan: while let unit = line.at(line.index) {
            let start = line.index
            if unit == " " || unit == "\t" || unit == "\r" { line.index += 1; continue }
            let isStart = isFirst
            isFirst = false

            if rules.hasBrackets, unit == "#", let open = line.at(start + 1) == "[" ? start + 1 : line.at(start + 1) == "!" && line.at(start + 2) == "[" ? start + 2 : nil {
                line.index = line.closing(open) ?? units.count
                line.add(start, line.index, .attribute)
                continue
            }
            if unit.value < 128, rules.begins[Int(unit.value)] {
                if let block = rules.blocks.firstIndex(where: { line.has($0.open, at: start) }) {
                    line.index += rules.blocks[block].open.count
                    comment(&line, rules, block, depth: 1, from: start, &state)
                    continue
                }
                if !rules.spacesComments || line.isBlank(start - 1), rules.comments.contains(where: { line.has($0, at: start) }) {
                    line.comment()
                    break scan
                }
                // A letter can begin a string, as in `r"…"`, only where a name could begin.
                if !unit.isInName || line.at(start - 1)?.isInName != true, let text = rules.texts.firstIndex(where: { line.has($0.open, at: start) }) {
                    line.index += rules.texts[text].open.count
                    string(&line, rules, text, from: start, &state)
                    naming = nil
                    continue
                }
            }
            if let open = rules.heredocs.first(where: { line.has($0, at: start) }), let end = wordBelow(&line, after: open.count) {
                heredoc = .lines(end: end)
                continue
            }
            switch unit {
            case "'" where rules.hasCharacters:
                character(&line, hasLifetimes: rules.hasLifetimes)
            case "@" where rules.at != nil && (line.at(start + 1)?.isInName == true || line.at(start + 1) == "@"):
                line.index = line.end(of: start) { $0 == "@" || $0.isInName || $0 == "." && rules.at == .attribute }
                line.add(start, line.index, rules.at!)
            case "#" where rules.hasDirectives && line.at(start + 1).map { $0.isInName || $0 == " " && isStart } == true && (line.isBlank(start - 1) || line.at(start - 1)!.endsWord):
                let word = line.end(of: start + 1) { $0 == " " }
                line.index = line.end(of: word) { $0.isInName }
                line.add(start, line.index, .keyword)
                let name = line.end(of: line.index) { $0 == " " }
                if line.at(name) == "<", ["include", "import"].contains(line.text(word, line.index)) {
                    line.index = min(units.count, line.end(of: name) { $0 != ">" } + 1)
                    line.add(name, line.index, .string)
                }
            case "$" where rules.hasVariables:
                line.index = line.variable(at: start) ?? start + 1
                if line.index > start + 1 { line.add(start, line.index, .property) }
            case ":" where rules.hasSymbols && line.at(start + 1).map { $0.isInName && !$0.isDigit } == true && line.at(start - 1) != ":" && line.at(start - 1)?.isInName != true:
                line.index = line.end(of: start + 1) { $0.isInName || $0 == "?" || $0 == "!" }
                line.add(start, line.index, .constant)
            case "[" where rules.hasSections && start == 0:
                let end = line.end(of: 0) { $0 != "," && $0 != "=" && $0 != "#" }, close = units[..<end].lastIndex(of: 0x5D).map { $0 + 1 }
                if let close, line.at(end) == nil || line.at(end) == "#" { line.add(0, close, .type) }
                line.index = close ?? 1
            case _ where unit.isDigit, "." where line.at(start + 1)?.isDigit == true && line.at(start - 1) != "." && line.at(start - 1)?.isInName != true:
                line.number()
                // A name can begin with a digit where keys can have any letters.
                if rules.keys == "=", isStart, line.at(line.end(of: line.index) { $0 == " " }) == "=" {
                    line.spans.removeLast()
                    line.add(start, line.index, .property)
                }
            case _ where unit.isLetter(rules):
                word(&line, rules, &naming)
            default:
                line.index += 1
                if unit != "." { naming = nil }
            }
        }
        if let heredoc, state.mode == .plain { state.mode = heredoc }
        return line.spans
    }

    /// Between `def` or `create table` and the name.
    private static let passing: Set<String> = ["self", "if", "not", "exists"]

    private static func word(_ line: inout Line, _ rules: CodeRules, _ naming: inout TokenKind?) {
        let start = line.index, hasDashes = rules.keys == "=" || rules.hasDashes
        var end = line.end(of: start) { $0.isLetter(rules) || $0.isDigit || hasDashes && $0 == "-" }
        let written = line.text(start, end)
        if rules.prefixes.contains(written), line.at(end) == "\"" || line.at(end) == "'" {
            line.add(start, end, .string)
            line.index = end
            return
        }
        if rules.hasSymbols, line.at(end) == "?" || line.at(end) == "!", line.at(end + 1) != "=" { end += 1 }
        line.index = end
        let next = line.at(end), before = line.at(start - 1)
        let isMember = before == "." && line.at(start - 2) != "." || before == ">" && line.at(start - 2) == "-"
        let word = rules.ignoresCase ? written.lowercased() : written
        let isCall = next == "(" || next == "!" && (line.at(end + 1) == "(" || line.at(end + 1) == "[")
        let isCapital = rules.capitals != .none && line.units[start] >= 0x41 && line.units[start] <= 0x5A

        if let keys = rules.keys, keys == ":" ? next == ":" && line.at(end + 1) != ":" && !isMember : isAssigned(line, end) {
            line.add(start, end, .property)
            naming = nil
        } else if !isMember, let kind = rules.words[word] {
            line.add(start, end, kind)
            if let name = rules.naming[word] { naming = name } else if !passing.contains(word) { naming = nil }
        } else if let name = naming, next != "." {
            line.add(start, end, name)
            naming = nil
        } else if isCall, !(isCapital && rules.capitals == .types) {
            line.add(start, end, .function)
        } else if isCapital, !(isMember && rules.capitals == .typesOrCalls) {
            line.add(start, end, written.utf16.count > 1 && !written.utf8.contains { $0 >= 0x61 && $0 <= 0x7A } ? .constant : .type)
        } else if isMember {
            line.add(start, end, .property)
        }
    }

    private static func isAssigned(_ line: Line, _ end: Int) -> Bool {
        let mark = line.end(of: end) { $0 == " " }
        return line.at(mark) == "=" && line.at(mark + 1) != "=" && line.at(mark + 1) != ">"
    }

    private static func comment(_ line: inout Line, _ rules: CodeRules, _ block: Int, depth: Int, from start: Int, _ state: inout State) {
        let marks = rules.blocks[block]
        var depth = depth
        while !line.isAtEnd {
            if line.has(marks.close, at: line.index) {
                line.index += marks.close.count
                depth -= 1
                if depth == 0 { break }
            } else if rules.nests, line.has(marks.open, at: line.index) {
                line.index += marks.open.count
                depth += 1
            } else {
                line.index += 1
            }
        }
        line.add(start, line.index, .comment)
        state.mode = depth == 0 ? .plain : .comment(block, depth: depth)
    }

    private static func string(_ line: inout Line, _ rules: CodeRules, _ number: Int, from start: Int, _ state: inout State) {
        let text = rules.texts[number]
        var from = start
        state.mode = .plain
        while !line.isAtEnd {
            let index = line.index
            if let fill = text.fill, line.has(fill, at: index), let end = line.closing(fill.last == 0x24 ? index : index + fill.count - 1) {
                line.add(from, index, .string)
                var inner = State()
                let first = index + (fill.last == 0x24 ? 1 : fill.count)
                line.add(code(Array(line.units[first..<(end - 1)]), rules, &inner), from: first)
                (line.index, from) = (end, end)
            } else if text.escapes, line.units[index] == 0x5C {
                line.index = min(index + 2, line.units.count)
                // The string goes on below.
                if index == line.units.count - 1 { state.mode = .text(number) }
            } else if line.has(text.close, at: index) {
                line.index += text.close.count
                line.add(from, line.index, .string)
                return
            } else if text.hasVariables, line.at(index) == "$", line.at(index + 1).map({ $0.isInName && !$0.isDigit || $0 == "{" }) == true, let end = line.variable(at: index) {
                line.add(from, index, .string)
                line.add(index, end, .property)
                (line.index, from) = (end, end)
            } else {
                line.index += 1
            }
        }
        line.add(from, line.units.count, .string)
        if text.isLong { state.mode = .text(number) }
    }

    private static func character(_ line: inout Line, hasLifetimes: Bool) {
        let start = line.index
        var end: Int?
        if line.at(start + 1) == "\\" {
            end = (start + 3..<start + 14).first { line.at($0) == "'" }
        } else {
            // One outside the basic plane takes two units.
            end = line.at(start + 2) == "'" ? start + 2 : line.at(start + 1) == "\u{FFFD}" && line.at(start + 3) == "'" ? start + 3 : nil
        }
        if let end {
            line.index = end + 1
            line.add(start, line.index, .string)
        } else {
            line.index = hasLifetimes ? line.end(of: start + 1) { $0.isInName } : start + 1
            if line.index > start + 1 { line.add(start, line.index, .type) }
        }
    }

    /// The word that ends the text below; nil when it is a shift.
    private static func wordBelow(_ line: inout Line, after count: Int) -> [UInt16]? {
        let start = line.index
        var word = line.end(of: start + count) { $0 == " " }
        let isQuoted = line.at(word) == "'" || line.at(word) == "\""
        if isQuoted { word += 1 }
        let end = line.end(of: word) { $0.isInName }
        guard end > word, line.at(word)?.isDigit == false else { return nil }
        line.index = min(line.units.count, isQuoted ? end + 1 : end)
        line.add(start, line.index, .string)
        return Array(line.units[word..<end])
    }
}

private extension Unicode.Scalar {
    /// Letters beyond ASCII are in names too.
    func isLetter(_ rules: CodeRules) -> Bool { isInName && !isDigit || self == "\u{FFFD}" || rules.hasDollarNames && self == "$" }
}
