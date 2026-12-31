import Foundation

/// A conversation as a page shows it, read from Claude Code's own file while it grows. The format of that file is
/// internal to Claude Code: what cannot be read is skipped.
public struct ChatConversation: Sendable {
    public enum Part: Equatable, Sendable {
        case you(String, images: Int), claude([JSONValue]), tool(Tool), note(String, isProblem: Bool)
        /// They belong to the message before them; those that Claude sent stand for themselves.
        case pictures([Picture])
    }

    public struct Picture: Equatable, Sendable { let id: String, title: String }

    /// Where a picture is: it is read when a page asks for it.
    public enum PictureSource: Equatable, Sendable {
        case line(URL, offset: UInt64, length: Int, index: Int), file(URL)

        static let largest = 50 << 20

        public func data() -> Data? {
            switch self {
            case .line(let file, let offset, let length, let index):
                guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
                defer { try? handle.close() }
                guard (try? handle.seek(toOffset: offset)) != nil, let line = try? handle.read(upToCount: length),
                      let value = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { return nil }
                let all = ChatConversation.pictures(in: value)
                guard all.indices.contains(index), let source = all[index].block["source"] as? [String: Any], let text = source["data"] as? String else { return nil }
                return Data(base64Encoded: text)
            case .file(let url):
                guard let facts = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                      facts.isRegularFile == true, let size = facts.fileSize, size <= Self.largest else { return nil }
                return try? Data(contentsOf: url)
            }
        }
    }

    public struct Tool: Equatable, Sendable {
        enum Kind: Hashable { case command, edit, read, search, fetch, other }
        let id: String, kind: Kind, verb: Verb, what: String, path: String?
        /// What Claude says a command is for.
        var purpose = ""
        var title: String { kind != .command ? [verb.name, what].filter { !$0.isEmpty }.joined(separator: " ") : purpose.isEmpty ? what : purpose }
    }

    /// How a call is named: before it is done, afterwards, and meanwhile.
    struct Verb: Equatable, Sendable {
        let name, done, doing: String
        init(_ name: String, _ done: String, _ doing: String) { (self.name, self.done, self.doing) = (name, done, doing) }
        init(_ name: String) { self.init(name, name, name) }
    }

    /// What came of a call, as far as Claude Code says it.
    private struct Outcome { let isGood: Bool, note: String, added: Int, removed: Int }

    /// Only the end of a long conversation is read, and only its last parts are shown.
    static let limit = 400
    private let area: UInt64

    private struct Entry { let parent: String?, message: String?, parts: [Part], isInterruption: Bool }

    private let root: URL
    private var file: URL?
    private var offset: UInt64 = 0
    private var rest = Data()
    private var isCut = false
    private var entries: [String: Entry] = [:]
    /// Of one answer, in their order: calls made at once hang beside each other, not below.
    private var answers: [String: [String]] = [:]
    private var leaf: String?
    private var results: [String: Outcome] = [:]
    /// What a call brought, such as a screenshot.
    private var brought: [String: [Picture]] = [:]
    public private(set) var pictures: [String: PictureSource] = [:]

    public init(root: URL, area: Int = 12_000_000) { (self.root, self.area) = (root, UInt64(area)) }

    /// True when there is something new. A conversation can move to another file, as after `/clear`.
    public mutating func read(_ next: URL?) -> Bool {
        var isNew = false
        if next != file {
            self = ChatConversation(root: root, area: Int(area))
            file = next
            isNew = true
        }
        guard let file, let handle = try? FileHandle(forReadingFrom: file) else { return isNew }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd(), end != offset else { return isNew }
        if end < offset {
            self = ChatConversation(root: root, area: Int(area))
            self.file = file
        }
        if offset == 0, end > area {
            offset = end - area
            isCut = true
        }
        let isMiddle = isCut && entries.isEmpty && rest.isEmpty
        guard (try? handle.seek(toOffset: offset)) != nil, let data = try? handle.read(upToCount: Int(end - offset)) else { return isNew }
        var place = offset - UInt64(rest.count)
        offset += UInt64(data.count)
        rest.append(data)
        var lines = rest.split(separator: 0x0A, omittingEmptySubsequences: false)
        rest = Data(lines.popLast() ?? Data())
        if isMiddle, !lines.isEmpty { place += UInt64(lines.removeFirst().count + 1) }
        for line in lines {
            // A picture makes a line of megabytes.
            autoreleasepool { add(Data(line), at: place) }
            place += UInt64(line.count + 1)
        }
        return true
    }

    // MARK: Lines

    private mutating func add(_ line: Data, at place: UInt64) {
        guard !line.isEmpty, let value = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], let type = value["type"] as? String else { return }
        if type == "last-prompt" {
            if let given = value["leafUuid"] as? String, entries[given] != nil { leaf = given }
            return
        }
        guard let id = value["uuid"] as? String else { return }
        let parent = value["parentUuid"] as? String ?? value["logicalParentUuid"] as? String
        let isAside = value["isSidechain"] as? Bool == true
        let isHidden = isAside || value["isMeta"] as? Bool == true || value["isCompactSummary"] as? Bool == true
        let message = value["message"] as? [String: Any], content = message?["content"]
        var parts: [Part] = [], isInterruption = false, isAnswerOfTool = false
        var own: [Picture] = []
        if !isAside, let file {
            for (index, found) in Self.pictures(in: value).enumerated() {
                let picture = keep(.line(file, offset: place, length: line.count, index: index), "\(id)-\(index)", "")
                if let call = found.call { brought[call, default: []].append(picture) } else { own.append(picture) }
            }
        }
        switch type {
        case "user":
            let blocks = content as? [[String: Any]] ?? (content as? String).map { [["type": "text", "text": $0]] } ?? []
            for block in blocks where block["type"] as? String == "tool_result" {
                isAnswerOfTool = true
                if let call = block["tool_use_id"] as? String { results[call] = Self.outcome(isGood: block["is_error"] as? Bool != true, value["toolUseResult"]) }
            }
            guard !isHidden else { break }
            let text = blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: "\n")
            isInterruption = text.hasPrefix("[Request interrupted by user")
            parts = isInterruption ? [.note("Interrupted", isProblem: false)] : Self.typed(text, images: blocks.count { $0["type"] as? String == "image" })
        case "assistant":
            guard !isHidden else { break }
            let blocks = content as? [[String: Any]] ?? []
            if value["isApiErrorMessage"] as? Bool == true {
                parts = [.note(blocks.compactMap { $0["text"] as? String }.joined(separator: "\n"), isProblem: true)]
            } else if message?["model"] as? String != "<synthetic>" { parts = blocks.flatMap { self.parts($0, of: id) } }
        case "attachment":
            // What was typed while Claude was working.
            guard !isHidden, let given = value["attachment"] as? [String: Any], given["type"] as? String == "queued_command" else { break }
            let blocks = given["prompt"] as? [[String: Any]] ?? []
            parts = Self.typed(given["prompt"] as? String ?? blocks.compactMap { $0["text"] as? String }.joined(separator: "\n"), images: blocks.count { $0["type"] as? String == "image" })
        case "system":
            if value["subtype"] as? String == "compact_boundary" { parts = [.note("The conversation was compacted", isProblem: false)] }
            // What a command said.
            if value["subtype"] as? String == "local_command", !isHidden, let text = value["content"] as? String { parts = Self.typed(text, images: 0) }
        default: break
        }
        if !own.isEmpty, !parts.isEmpty { parts.append(.pictures(own)) }
        let answer = type == "assistant" ? message?["id"] as? String : nil
        entries[id] = Entry(parent: parent, message: answer, parts: parts, isInterruption: isInterruption)
        if let answer { answers[answer, default: []].append(id) }
        guard !isAside, ["user", "assistant", "attachment", "system"].contains(type) else { return }
        // The results of calls made at once come one by one, each below its own call.
        if isAnswerOfTool, let leaf, leaf != parent, entries[leaf]?.message != nil, entries[leaf]?.message == parent.flatMap({ entries[$0]?.message }) { return }
        leaf = id
    }

    private mutating func parts(_ block: [String: Any], of entry: String) -> [Part] {
        switch block["type"] as? String {
        case "text":
            guard let text = block["text"] as? String, text.contains(where: { !$0.isWhitespace }) else { return [] }
            let pictures = text.contains("![") ? MarkdownDocument(markdown: text).pictures.filter { $0.url.scheme == nil || $0.url.isFileURL } : []
            return [.claude(Self.blocks(text))] + shown(pictures.map { ($0.url.path(percentEncoded: false), $0.title) }, entry)
        case "tool_use":
            guard let id = block["id"] as? String, let name = block["name"] as? String else { return [] }
            let input = block["input"] as? [String: Any] ?? [:], files = name == "SendUserFile" ? input["files"] as? [String] ?? [] : []
            return [.tool(tool(id, name, input))] + shown(files.map { ($0, ($0 as NSString).lastPathComponent) }, id)
        default: return []
        }
    }

    // MARK: Pictures

    private mutating func shown(_ files: [(path: String, title: String)], _ owner: String) -> [Part] {
        let types: Set = ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "avif", "bmp", "tif", "tiff"]
        let found = files.enumerated().filter { types.contains(($0.element.path as NSString).pathExtension.lowercased()) }.map { index, file in
            keep(.file(URL(filePath: (file.path as NSString).expandingTildeInPath, relativeTo: root).absoluteURL), "\(owner)-f\(index)", file.title)
        }
        return found.isEmpty ? [] : [.pictures(found)]
    }

    private mutating func keep(_ source: PictureSource, _ id: String, _ title: String) -> Picture {
        pictures[id] = source
        return Picture(id: id, title: title)
    }

    /// Those in a line of the file, with the call that brought them.
    private static func pictures(in value: [String: Any]) -> [(call: String?, block: [String: Any])] {
        let given = (value["message"] as? [String: Any])?["content"] ?? (value["attachment"] as? [String: Any])?["prompt"]
        func isPicture(_ block: [String: Any]) -> Bool { block["type"] as? String == "image" }
        return (given as? [[String: Any]] ?? []).flatMap { block -> [(call: String?, block: [String: Any])] in
            if isPicture(block) { return [(nil, block)] }
            guard block["type"] as? String == "tool_result", let call = block["tool_use_id"] as? String else { return [] }
            return (block["content"] as? [[String: Any]] ?? []).filter(isPicture).map { (call, $0) }
        }
    }

    private static func outcome(isGood: Bool, _ given: Any?) -> Outcome {
        guard isGood, let given = given as? [String: Any] else { return Outcome(isGood: isGood, note: "", added: 0, removed: 0) }
        func some(_ count: Any?, _ noun: String) -> String? { (count as? Int).map { "\($0) \(noun)\($0 == 1 ? "" : "s")" } }
        var note = "", added = 0, removed = 0
        if let patch = given["structuredPatch"] as? [[String: Any]], !patch.isEmpty {
            for line in patch.flatMap({ $0["lines"] as? [String] ?? [] }) {
                if line.hasPrefix("+") { added += 1 } else if line.hasPrefix("-") { removed += 1 }
            }
        } else if given["type"] as? String == "create", let text = given["content"] as? String {
            added = text.split(separator: "\n", omittingEmptySubsequences: false).count - (text.hasSuffix("\n") ? 1 : 0)
        } else if let file = given["file"] as? [String: Any] { note = some(file["numLines"], "line") ?? "" } else if given["mode"] as? String == "content" {
            note = some(given["numLines"], "line") ?? ""
        } else { note = some(given["numFiles"], "file") ?? "" }
        return Outcome(isGood: true, note: note, added: added, removed: removed)
    }

    /// Claude Code marks where a pasted text begins and ends; the text itself stays.
    static func withoutPasteMarks(_ text: String) -> String { text.replacing(/<\/?pasted_content(\s[^<>]*)?>/, with: "") }

    /// What the person typed, without what Claude Code puts around it.
    static func typed(_ given: String, images: Int) -> [Part] {
        func inside(_ name: String) -> String? {
            guard let open = given.range(of: "<\(name)>"), let close = given.range(of: "</\(name)>", range: open.upperBound..<given.endIndex) else { return nil }
            return given[open.upperBound..<close.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        func said(_ output: String, isProblem: Bool) -> [Part] {
            let clean = output.replacing(/\u{1B}\[[0-9;]*m/, with: "")
            return clean.isEmpty || clean == "(no content)" ? [] : [.note(String(clean.prefix(8_000)), isProblem: isProblem)]
        }
        let answer = (inside("local-command-stdout") ?? inside("bash-stdout")).map { said($0, isProblem: false) } ?? []
        let problem = (inside("local-command-stderr") ?? inside("bash-stderr")).map { said($0, isProblem: true) } ?? []
        if let name = inside("command-name") {
            return [.you([name.hasPrefix("/") ? name : "/" + name, inside("command-args") ?? ""].filter { !$0.isEmpty }.joined(separator: " "), images: 0)] + answer + problem
        }
        if let command = inside("bash-input") { return [.you("! " + command, images: 0)] }
        if !answer.isEmpty || !problem.isEmpty { return answer + problem }
        if ["<task-notification>", "<local-command", "<bash-"].contains(where: given.hasPrefix) { return [] }
        let own = withoutPasteMarks(given.replacing(/<(system-reminder|ide_[a-z_]+)>[\s\S]*?<\/\1>/, with: ""))
        let text = (images > 0 ? own.replacing(#/ ?\[Image #\d+\]/#, with: "") : own).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty && images == 0 ? [] : [.you(text, images: images)]
    }

    private func tool(_ id: String, _ name: String, _ input: [String: Any]) -> Tool {
        func text(_ key: String) -> String { input[key] as? String ?? "" }
        func line(_ text: String) -> String {
            let first = text.trimmingCharacters(in: .whitespacesAndNewlines).prefix { !$0.isNewline }
            return first.count > 120 ? first.prefix(120) + "\u{2026}" : String(first)
        }
        func made(_ kind: Tool.Kind, _ verb: Verb, _ what: String = "", _ path: String? = nil) -> Tool { Tool(id: id, kind: kind, verb: verb, what: what, path: path) }
        func file(_ kind: Tool.Kind, _ verb: Verb, _ key: String) -> Tool {
            let path = inProject(text(key))
            return made(kind, verb, path ?? text(key), kind == .edit ? path : nil)
        }
        let edit = Verb("Edit", "Edited", "Editing"), search = Verb("Search", "Searched", "Searching")
        switch name {
        case "Bash":
            // Where it runs says little.
            var call = made(.command, Verb("Run", "Ran", "Running"), line(text("command").replacing(/^\s*cd\s+\S+\s*&&\s*/, with: "")))
            call.purpose = line(text("description"))
            return call
        case "Edit", "MultiEdit": return file(.edit, edit, "file_path")
        case "Write": return file(.edit, Verb("Write", "Wrote", "Writing"), "file_path")
        case "NotebookEdit": return file(.edit, edit, "notebook_path")
        case "Read": return file(.read, Verb("Read", "Read", "Reading"), "file_path")
        case "Grep": return made(.search, search, "\u{201C}\(line(text("pattern")))\u{201D}")
        case "Glob": return made(.search, Verb("Find", "Found", "Finding"), "\u{201C}\(line(text("pattern")))\u{201D}")
        case "WebSearch": return made(.search, search, "the web: \(line(text("query")))")
        case "WebFetch": return made(.fetch, Verb("Fetch", "Fetched", "Fetching"), URL(string: text("url"))?.host() ?? line(text("url")))
        case "Task", "Agent": return made(.other, Verb("Agent"), line(text("description")))
        case "ExitPlanMode": return made(.other, Verb("Plan", "Planned", "Planning"))
        case "SendUserFile": return made(.other, Verb("Send", "Sent", "Sending"), line((input["files"] as? [String] ?? []).map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")))
        case "TodoWrite", "TaskCreate", "TaskUpdate": return made(.other, Verb("Update", "Updated", "Updating"), "the tasks")
        case "AskUserQuestion":
            let first = (input["questions"] as? [[String: Any]])?.first?["question"] as? String
            return made(.other, Verb("Ask", "Asked", "Asking"), line(first ?? ""))
        default:
            guard name.hasPrefix("mcp__") else { return made(.other, Verb("Use", "Used", "Using"), name) }
            let words = name.dropFirst(5).split(separator: "__", maxSplits: 1).map { $0.replacing(/^claude_ai_|^plugin_/, with: "").split { "_-".contains($0) }.joined(separator: " ") }
            return made(.other, Verb("Use", "Used", "Using"), words.joined(separator: ": "))
        }
    }

    private func inProject(_ path: String) -> String? {
        for base in Set([root.path(percentEncoded: false), root.resolvingSymlinksInPath().path(percentEncoded: false)]) {
            let folder = base.hasSuffix("/") ? base : base + "/"
            if path.hasPrefix(folder), path.count > folder.count { return String(path.dropFirst(folder.count)) }
        }
        return nil
    }

    // MARK: The page

    /// The way back from the newest message, so an answer that was taken back is not in it.
    private var shown: (parts: [Part], isWhole: Bool, isInterrupted: Bool) {
        var newest: [Part] = [], next = leaf, seen = Set<String>(), done = Set<String>(), isInterrupted: Bool?, isWhole = !isCut
        while let id = next, seen.insert(id).inserted {
            guard let entry = entries[id] else {
                isWhole = false
                break
            }
            next = entry.parent
            if isInterrupted == nil, !entry.parts.isEmpty { isInterrupted = entry.isInterruption }
            if let message = entry.message {
                guard done.insert(message).inserted else { continue }
                for id in (answers[message] ?? []).reversed() { newest += (entries[id]?.parts ?? []).reversed() }
            } else { newest += entry.parts.reversed() }
            if newest.count >= Self.limit {
                isWhole = isWhole && next == nil
                break
            }
        }
        return (newest.reversed(), isWhole, isInterrupted ?? false)
    }

    public var isInterrupted: Bool { shown.isInterrupted }

    /// The call it is busy with, such as "Editing src/a.ts".
    public var doing: String? {
        for part in shown.parts.reversed() {
            switch part {
            case .tool(let call) where results[call.id] == nil: return [call.verb.doing, call.what].filter { !$0.isEmpty }.joined(separator: " ")
            case .you, .claude: return nil
            default: continue
            }
        }
        return nil
    }

    /// One value for a message, a note, or the calls between two of them.
    public func page() -> [JSONValue] {
        let shown = shown
        var items: [JSONValue] = [], calls: [Tool] = []
        func finish() {
            guard !calls.isEmpty else { return }
            let each = calls.map { call -> JSONValue in
                let outcome = results[call.id]
                var value: [String: JSONValue] = ["title": .string(call.title), "state": .string(outcome.map { $0.isGood ? "done" : "failed" } ?? "open"),
                                                  "verb": .string(outcome == nil ? call.verb.name : call.verb.done), "what": .string(call.what)]
                if let outcome, !outcome.note.isEmpty { value["note"] = .string(outcome.note) }
                if let outcome, outcome.added + outcome.removed > 0 { (value["added"], value["removed"]) = (.number(Double(outcome.added)), .number(Double(outcome.removed))) }
                if let path = call.path { value["path"] = .string(path) }
                if let pictures = brought[call.id] { value["pictures"] = Self.value(pictures) }
                return .object(value)
            }
            items.append(.object(["kind": .string("tools"), "text": .string(Self.summary(calls)), "calls": .array(each)]))
            calls = []
        }
        if !shown.isWhole { items.append(.object(["kind": .string("note"), "text": .string("Older messages are only shown on the Mac")])) }
        for part in shown.parts {
            if case .tool(let call) = part {
                calls.append(call)
                continue
            }
            let isSent = !calls.isEmpty
            finish()
            switch part {
            case .pictures(let pictures):
                if !isSent, case .object(var item)? = items.last {
                    item["pictures"] = Self.value(pictures)
                    items[items.count - 1] = .object(item)
                } else { items.append(.object(["kind": .string("pictures"), "pictures": Self.value(pictures)])) }
            case .you(let text, let images): items.append(.object(["kind": .string("you"), "text": .string(text), "images": .number(Double(images))]))
            case .claude(let blocks): items.append(.object(["kind": .string("claude"), "blocks": .array(blocks)]))
            case .note(let text, let isProblem): items.append(.object(["kind": .string("note"), "text": .string(text), "isProblem": .bool(isProblem)]))
            case .tool: break
            }
        }
        finish()
        return items
    }

    private static func value(_ pictures: [Picture]) -> JSONValue { .array(pictures.map { .object(["id": .string($0.id), "title": .string($0.title)]) }) }

    /// "Ran 3 commands, edited 2 files", in the order they came first.
    static func summary(_ calls: [Tool]) -> String {
        if calls.count == 1 { return calls[0].title }
        var order: [Tool.Kind] = [], members: [Tool.Kind: [Tool]] = [:]
        for call in calls {
            if members[call.kind] == nil { order.append(call.kind) }
            members[call.kind, default: []].append(call)
        }
        let text = order.map { kind -> String in
            let calls = members[kind] ?? [], files = Set(calls.map(\.title)).count
            let (verb, count, noun) = switch kind {
            case .command: ("ran", calls.count, "command")
            case .edit: ("edited", files, "file")
            case .read: ("read", files, "file")
            case .search: ("searched", calls.count, "time")
            case .fetch: ("fetched", calls.count, "page")
            case .other: ("used", calls.count, "tool")
            }
            return "\(verb) \(count) \(noun)\(count == 1 ? "" : "s")"
        }.joined(separator: ", ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// Markdown in the pieces that a page can show as text alone.
    public static func blocks(_ markdown: String) -> [JSONValue] {
        func inline(_ all: [MarkdownDocument.Inline]) -> JSONValue {
            .array(all.map { piece in
                switch piece {
                case .text(let text, let style): style.isEmpty ? .string(text) : .array([.string(text), .number(Double(style.rawValue))])
                case .link(let text, let url, let style): .array([.string(text), .number(Double(style.rawValue)), .string(url)])
                case .lineBreak: .string("\n")
                }
            })
        }
        return MarkdownDocument(markdown: markdown).blocks.map { block in
            var value: [String: JSONValue] = [:]
            switch block.kind {
            case .paragraph: value = ["is": .string("p"), "text": inline(block.inlines)]
            case .heading(let level): value = ["is": .string("h"), "level": .number(Double(level)), "text": inline(block.inlines)]
            case .listItem(let depth, let marker):
                var inlines = block.inlines
                value = ["is": .string("li"), "depth": .number(Double(depth)), "marker": .string(marker)]
                if !marker.isEmpty, case .text(let text, let style)? = inlines.first, let box = text.prefixMatch(of: #/\[([ xX])\] /#) {
                    value["task"] = .bool(box.1 != " ")
                    let rest = String(text[box.range.upperBound...])
                    inlines.replaceSubrange(0..<1, with: rest.isEmpty ? [] : [.text(rest, style)])
                }
                value["text"] = inline(inlines)
            case .code(let hint, let text):
                value = ["is": .string("code"), "text": .array(colored(text, hint: hint ?? ""))]
                if let language = hint?.split(whereSeparator: \.isWhitespace).first { value["language"] = .string(String(language)) }
            case .table(let header, let rows): value = ["is": .string("table"), "header": .array(header.map(inline)), "rows": .array(rows.map { .array($0.map(inline)) })]
            case .rule: value = ["is": .string("rule")]
            }
            if !block.alignments.isEmpty { value["align"] = .array(block.alignments.map { .string($0.rawValue) }) }
            if block.listDepth > 0 { value["in"] = .number(Double(block.listDepth)) }
            if block.quoteDepth > 0 { value["quote"] = .number(Double(block.quoteDepth)) }
            return .object(value)
        }
    }

    /// Code cut where its color changes: a text alone, or with the kind of the word.
    private static func colored(_ code: String, hint: String) -> [JSONValue] {
        let lines = TextLines(code), all = 0..<lines.count
        guard let found = Language(markdownHint: hint).flatMap({ SyntaxTree(lines, language: $0) })?.spans(in: all)
            ?? LineColors.Kind(markdownHint: hint).flatMap({ LineColors(lines, kind: $0) })?.spans(in: all) else { return [.string(code)] }
        let text = Array(code.utf16)
        var kinds = [UInt8](repeating: 0, count: text.count), start = 0
        for (index, line) in text.split(separator: 0x0A, omittingEmptySubsequences: false).enumerated() where index < found.count {
            for span in found[index] where !span.kind.isPlain {
                for place in span.utf16Range.clamped(to: 0..<line.count) { kinds[start + place] = span.kind.rawValue }
            }
            start += line.count + 1
        }
        var pieces: [JSONValue] = []
        start = 0
        while start < text.count {
            let end = kinds[start...].firstIndex { $0 != kinds[start] } ?? text.count
            let part = JSONValue.string(String(decoding: text[start..<end], as: UTF16.self))
            pieces.append(kinds[start] == 0 ? part : .array([part, .number(Double(kinds[start]))]))
            start = end
        }
        return pieces
    }
}
