import Foundation

extension LineColors {
    // MARK: Tags

    static func markup(_ units: [UInt16], _ state: inout State) -> [TokenSpan] {
        var line = Line(units)
        // The code at the top of an Astro file.
        if state.isStart, line.has([0x2D, 0x2D, 0x2D], at: 0) {
            (state.markup, state.section) = (.code, .front)
            line.index = 3
        }
        while !line.isAtEnd {
            let start = line.index
            switch state.markup {
            case .text: text(&line, &state)
            case .comment:
                while !line.isAtEnd, !line.has([0x2D, 0x2D, 0x3E], at: line.index) { line.index += 1 }
                if !line.isAtEnd {
                    line.index += 3
                    state.markup = .text
                }
                line.add(start, line.index, .comment)
            case .tag: attribute(&line, &state)
            case .value(let quote):
                line.index = line.end(of: start) { $0 != quote }
                if !line.isAtEnd {
                    line.index += 1
                    state.markup = .tag
                }
                line.add(start, line.index, .string)
            case .code:
                let end = sectionEnd(line, state.section), part = Array(units[start..<(end ?? units.count)])
                line.add(state.section == .style ? styles(part, &state) : code(part, CodeLanguage.javascript.rules, &state), from: start)
                line.index = end ?? units.count
                guard end != nil else { break }
                if state.section == .front { line.index += 3 }
                (state.markup, state.section, state.mode, state.isValue) = (.text, nil, .plain, false)
            }
        }
        return line.spans
    }

    private static func sectionEnd(_ line: Line, _ section: State.Section?) -> Int? {
        if section == .front { return line.index == 0 && line.has([0x2D, 0x2D, 0x2D], at: 0) ? 0 : nil }
        return (line.index..<line.units.count).first { line.at($0) == "<" && line.at($0 + 1) == "/" && ["script", "style"].contains(line.text($0 + 2, line.end(of: $0 + 2) { $0.isInName }).lowercased()) }
    }

    private static func text(_ line: inout Line, _ state: inout State) {
        let start = line.index
        if line.at(start) == "&" {
            let end = line.end(of: start + 1) { $0.isInName || $0 == "#" }
            line.index = end > start + 1 && line.at(end) == ";" ? end + 1 : start + 1
            if line.index > start + 1 { line.add(start, line.index, .constant) }
            return
        }
        guard line.at(start) == "<" else { line.index += 1; return }
        if line.has(Array("<!--".utf16), at: start) { state.markup = .comment; return }
        let isClosing = line.at(start + 1) == "/", name = start + (isClosing ? 2 : 1)
        if let mark = line.at(name), mark == "!" || mark == "?", line.at(name + 1).map({ $0.isInName || $0 == "[" }) == true {
            line.index = mark == "!" && line.at(name + 1) == "[" ? min(line.units.count, name + 8) : min(line.units.count, line.end(of: name) { $0 != ">" } + 1)
            line.add(start, line.index, .keyword)
            return
        }
        line.index = line.end(of: name) { $0.isInName || $0 == "-" || $0 == ":" || $0 == "." }
        guard line.index > name, line.at(name)?.isDigit == false else { line.index = start + 1; return }
        line.add(name, line.index, .tag)
        state.markup = .tag
        state.section = isClosing ? nil : ["script": .script, "style": .style][line.text(name, line.index).lowercased()]
    }

    private static func attribute(_ line: inout Line, _ state: inout State) {
        let start = line.index, unit = line.at(start)!
        switch unit {
        case ">":
            line.index += 1
            if line.at(start - 1) == "/" { state.section = nil }
            state.markup = state.section == nil ? .text : .code
        case "\"", "'":
            line.index += 1
            state.markup = .value(unit)
            line.add(start, line.index, .string)
        case "{":
            line.index = line.closing(start) ?? line.units.count
            var inner = State()
            line.add(code(Array(line.units[start..<line.index]), CodeLanguage.javascript.rules, &inner), from: start)
        case " ", "\t", "\r", "/", "=":
            line.index += 1
            guard unit == "=", let next = line.at(start + 1), !line.isBlank(start + 1), !["\"", "'", "{", ">"].contains(next) else { return }
            line.index = line.end(of: start + 1) { $0 != ">" && $0 != " " && $0 != "\t" && $0 != "\r" }
            line.add(start + 1, line.index, .string)
        default:
            line.index = max(start + 1, line.end(of: start) { !["\"", "'", "{", ">", "/", "=", " ", "\t", "\r"].contains($0) })
            line.add(start, line.index, .attribute)
        }
    }

    /// PHP between `<?` and `?>`, the rest as in HTML.
    static func template(_ units: [UInt16], _ state: inout State) -> [TokenSpan] {
        var line = Line(units)
        while !line.isAtEnd {
            let start = line.index, mark: [UInt16] = state.isInside ? [0x3F, 0x3E] : [0x3C, 0x3F]
            let end = (start..<units.count).first { line.has(mark, at: $0) }, part = Array(units[start..<(end ?? units.count)])
            line.add(state.isInside ? code(part, CodeLanguage.php.rules, &state) : markup(part, &state), from: start)
            line.index = end ?? units.count
            guard let end else { break }
            if state.isInside {
                line.index = end + 2
                state.mode = .plain
            } else {
                line.index = line.end(of: end + 2) { $0 == "=" || $0.isInName }
            }
            line.add(end, line.index, .keyword)
            state.isInside.toggle()
        }
        return line.spans
    }

    // MARK: Styles

    private static let rules: Set<String> = ["@media", "@import", "@charset", "@namespace", "@supports", "@keyframes", "@font-face", "@include", "@mixin", "@extend", "@if", "@else", "@for", "@each", "@while", "@function", "@return",
                                             "@use", "@forward", "@layer", "@container", "@page", "@apply", "@tailwind", "@property", "@plugin", "@content", "@at-root", "@debug", "@warn", "@error", "@starting-style", "@scope", "@theme",
                                             "@utility", "@variant", "@custom-variant", "@reference", "@config", "@source"]

    static func styles(_ units: [UInt16], _ state: inout State) -> [TokenSpan] {
        var line = Line(units)
        func comment(from start: Int) {
            while !line.isAtEnd, !line.has([0x2A, 0x2F], at: line.index) { line.index += 1 }
            state.mode = line.isAtEnd ? .comment(0, depth: 1) : .plain
            line.index = min(units.count, line.index + 2)
            line.add(start, line.index, .comment)
        }
        func name(_ start: Int) -> Int { line.end(of: start) { $0.isInName || $0 == "-" || $0 == "\u{FFFD}" } }
        if case .comment = state.mode { comment(from: 0) }
        while let unit = line.at(line.index) {
            let start = line.index, next = line.at(start + 1)
            switch unit {
            case "/" where next == "*":
                line.index += 2
                comment(from: start)
            case "/" where next == "/" && line.at(start - 1) != ":":
                line.comment()
            case "\"", "'":
                line.index += 1
                _ = line.string(from: start, until: unit, escapes: true, hasVariables: false)
            case ";", "{", "}":
                line.index += 1
                state.isValue = false
            case "@", "$":
                line.index = max(start + 1, name(start + 1))
                let isRule = unit == "@" && rules.contains(line.text(start, line.index))
                line.add(start, line.index, isRule ? .keyword : .property)
                if !isRule, line.at(line.end(of: line.index) { $0 == " " }) == ":" { state.isValue = true }
            case "#":
                line.index = max(start + 1, name(start + 1))
                line.add(start, line.index, state.isValue ? .number : .property)
            case "." where next?.isDigit == false && !state.isValue:
                line.index = max(start + 1, name(start + 1))
                line.add(start + 1, line.index, .property)
            case "&":
                line.index += 1
                line.add(start, line.index, .tag)
            case "!":
                line.index = name(start + 1)
                line.add(start, line.index, .keyword)
            case ":" where !state.isValue && (next == ":" || next?.isInName == true):
                line.index = line.end(of: start) { $0 == ":" }
                let end = name(line.index)
                line.add(line.index, end, .attribute)
                line.index = end
            case _ where unit.isDigit, "." where next?.isDigit == true:
                line.index = line.end(of: start) { $0.isInName || $0 == "." || $0 == "%" }
                line.add(start, line.index, .number)
            case _ where unit.isInName || unit == "-" && (next?.isInName == true && next?.isDigit == false || next == "-") || unit == "\u{FFFD}":
                line.index = name(start)
                let after = line.end(of: line.index) { $0 == " " }
                if line.at(line.index) == "(" {
                    line.add(start, line.index, .function)
                } else if !state.isValue, line.at(after) == ":", isProperty(line, after) {
                    line.add(start, line.index, .property)
                    line.index = after + 1
                    state.isValue = true
                } else if !state.isValue {
                    line.add(start, line.index, .tag)
                }
            default:
                line.index += 1
            }
        }
        // Without semicolons a value ends with its line.
        let last = units.last { $0 != 0x20 && $0 != 0x09 && $0 != 0x0D }
        if last != 0x2C, last != 0x3A, last != 0x28 { state.isValue = false }
        return line.spans
    }

    /// `a:hover {` has a colon too.
    private static func isProperty(_ line: Line, _ colon: Int) -> Bool {
        if line.isBlank(colon + 1) { return true }
        let rest = line.units[colon...]
        return rest.contains(0x3B) && !(rest.firstIndex(of: 0x7B).map { $0 < rest.firstIndex(of: 0x3B)! } ?? false)
    }

    // MARK: Lists of values

    static func settings(_ units: [UInt16]) -> [TokenSpan] {
        var line = Line(units)
        let start = line.end(of: 0) { $0 == " " || $0 == "\t" }
        guard let unit = line.at(start) else { return [] }
        line.index = start
        if unit == "#" || unit == ";" || unit == "!" { line.comment(); return line.spans }
        if unit == "[", let end = units.lastIndex(of: 0x5D) { line.add(start, end + 1, .type); return line.spans }
        guard let mark = units.firstIndex(of: 0x3D) ?? units.firstIndex(of: 0x3A), mark > start else { return [] }
        var end = mark
        while line.isBlank(end - 1) { end -= 1 }
        line.add(start, end, .property)
        let value = line.end(of: mark + 1) { $0 == " " || $0 == "\t" }
        guard value < units.count else { return line.spans }
        let comment = (value..<units.count).first { (line.at($0) == "#" || line.at($0) == ";") && line.isBlank($0 - 1) } ?? units.count
        end = comment
        while end > value, line.isBlank(end - 1) { end -= 1 }
        if end > value { line.add(value, end, valueKind(line.text(value, end))) }
        line.add(comment, units.count, .comment)
        return line.spans
    }

    // MARK: Makefiles

    private static let directives: Set<String> = ["ifeq", "ifneq", "ifdef", "ifndef", "else", "endif", "include", "-include", "sinclude", "define", "endef", "export", "unexport", "override", "vpath"]

    static func make(_ units: [UInt16], _ state: inout State) -> [TokenSpan] {
        if units.first == 0x09 { return shell(units, &state) }
        state = State()
        var line = Line(units)
        func variables(until end: Int) {
            while line.index < end {
                let start = line.index
                if line.at(start) == "#" { line.comment(); return }
                if line.at(start) == "$", line.at(start + 1) == "(" || line.at(start + 1) == "{" {
                    line.index = line.closing(start + 1) ?? units.count
                    line.add(start, line.index, .property)
                } else {
                    line.index += 1
                }
            }
        }
        line.index = line.end(of: 0) { $0 == " " }
        let word = line.end(of: line.index) { $0.isInName || $0 == "-" }
        if directives.contains(line.text(line.index, word)) {
            line.add(line.index, word, .keyword)
            line.index = line.end(of: word) { $0 == " " }
        }
        let start = line.index
        if let mark = (start..<units.count).first(where: { line.at($0) == "=" || line.at($0) == ":" || line.at($0) == "#" }), line.at(mark) != "#", mark > start {
            let isValue = line.at(mark) == "=" || line.at(mark + 1) == "=" || line.at(mark + 1) == ":" && line.at(mark + 2) == "="
            var end = mark
            while end > start, line.isBlank(end - 1) || line.at(end - 1) == "?" || line.at(end - 1) == "+" || line.at(end - 1) == "!" { end -= 1 }
            if !units[start..<end].contains(0x24) {
                line.add(start, end, isValue ? .property : .function)
                line.index = mark
            }
        }
        variables(until: units.count)
        return line.spans
    }

    // MARK: Markdown

    static func markdown(_ units: [UInt16], _ state: inout State) -> [TokenSpan] {
        var line = Line(units)
        let start = line.end(of: 0) { $0 == " " || $0 == "\t" }
        guard let unit = line.at(start) else { return [] }
        if unit == "`" || unit == "~" {
            let end = line.end(of: start) { $0 == unit }, fence = Array(units[start..<end])
            if case .lines(let open) = state.mode {
                if fence.starts(with: open), units[end...].allSatisfy({ $0 == 0x20 || $0 == 0x0D }) { state.mode = .plain }
                line.add(start, units.count, .string)
                return line.spans
            }
            if fence.count >= 3, !units[end...].contains(units[start]) {
                state.mode = .lines(end: fence)
                line.add(start, units.count, .string)
                return line.spans
            }
        }
        if case .lines = state.mode { line.add(start, units.count, .string); return line.spans }
        line.index = start
        switch unit {
        case "#" where line.isBlank(line.end(of: start) { $0 == "#" }):
            line.add(start, units.count, .keyword)
            return line.spans
        case ">": line.comment()
        case "-" where line.isBlank(start + 1), "*" where line.isBlank(start + 1), "+" where line.isBlank(start + 1):
            line.add(start, start + 1, .keyword)
            line.index += 1
        case _ where unit.isDigit:
            let end = line.end(of: start) { $0.isDigit }
            if line.at(end) == ".", line.isBlank(end + 1) { line.add(start, end + 1, .keyword) }
            line.index = end
        default: break
        }
        while let unit = line.at(line.index) {
            let start = line.index
            line.index += 1
            if unit == "\\" { line.index += 1 }
            if unit == "`" {
                let open = line.end(of: start) { $0 == "`" }, marks = Array(units[start..<open])
                let close = (open..<max(open, units.count)).first { line.has(marks, at: $0) }
                line.index = close.map { $0 + marks.count } ?? open
                if close != nil { line.add(start, line.index, .string) }
            }
            if unit == "]", line.at(start + 1) == "(", let end = line.closing(start + 1) {
                line.add(start + 2, end - 1, .property)
                line.index = end
            }
        }
        return line.spans
    }
}
