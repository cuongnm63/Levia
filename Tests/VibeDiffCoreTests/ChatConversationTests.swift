import Foundation
import Testing
import VibeDiffTestSupport
@testable import VibeDiffCore

struct ChatConversationTests {
    private let folder = try! TemporaryFolder()
    private var file: URL { folder.url.appending(path: "a.jsonl") }

    private func page(_ lines: TranscriptLines) throws -> [JSONValue] {
        try (lines.data + Data("\n".utf8)).write(to: file)
        var conversation = ChatConversation(root: URL(filePath: "/shop"))
        let isNew = conversation.read(file)
        #expect(isNew)
        return conversation.page()
    }

    private func texts(_ items: [JSONValue]) -> [String] {
        items.map { item in
            if let text = item["text"]?.stringValue { return text }
            guard case .array(let blocks)? = item["blocks"], case .array(let pieces)? = blocks.first?["text"] else { return "" }
            return pieces.compactMap(\.stringValue).joined()
        }
    }

    private func call(_ id: String, _ name: String, _ input: [String: Any], parent: String, message: String = "m") -> [String: Any] {
        ["type": "assistant", "uuid": "a\(id)", "parentUuid": parent, "message": ["id": message, "role": "assistant", "content": [["type": "tool_use", "id": id, "name": name, "input": input]]]]
    }

    private func result(_ id: String, isError: Bool = false) -> [String: Any] {
        ["type": "user", "uuid": "r\(id)", "parentUuid": "a\(id)", "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": id, "content": "x", "is_error": isError]]]]
    }

    @Test func aFileIsReadAsItGrows() throws {
        var lines = TranscriptLines()
        lines.add("user", "Hello")
        let hello = lines.data
        lines.add("assistant", "Hi **you**")
        try lines.data.prefix(hello.count + 16).write(to: file)
        var conversation = ChatConversation(root: URL(filePath: "/shop"))
        let first = conversation.read(file), again = conversation.read(file)
        #expect(first && !again)
        #expect(texts(conversation.page()) == ["Hello"])
        try (lines.data + Data("\n".utf8)).write(to: file)
        let more = conversation.read(file)
        #expect(more)
        #expect(texts(conversation.page()) == ["Hello", "Hi "])
        let other = conversation.read(nil)
        #expect(other && conversation.page().isEmpty)
    }

    @Test func codeIsColoredByItsLanguage() {
        let ts = ChatConversation.blocks("```ts\nconst a = 1 // \u{1F600} b\nlet c\n```").first
        #expect(ts?["language"]?.stringValue == "ts")
        guard case .array(let pieces)? = ts?["text"] else { Issue.record("no pieces"); return }
        #expect(pieces.first == .array([.string("const"), .number(Double(TokenKind.keyword.rawValue))]))
        let whole = pieces.compactMap { piece -> String? in if case .array(let parts) = piece { parts.first?.stringValue } else { piece.stringValue } }.joined()
        #expect(whole == "const a = 1 // \u{1F600} b\nlet c")
        let shell = ChatConversation.blocks("```bash\n# x\n```").first
        #expect(shell?["text"] == .array([.array([.string("# x"), .number(Double(TokenKind.comment.rawValue))])]))
        let other = ChatConversation.blocks("```\nplain\n```").first
        #expect(other?["text"] == .array([.string("plain")]) && other?["language"] == nil)
    }

    @Test func tasksLinksAndColumnsKeepTheirLook() {
        let tasks = ChatConversation.blocks("- [x] done\n- [ ] **open**\n- [y] none")
        #expect(tasks.map { $0["task"] } == [.bool(true), .bool(false), nil])
        #expect(tasks[0]["text"] == .array([.string("done")]) && tasks[2]["text"] == .array([.string("[y] none")]))
        #expect(ChatConversation.blocks("**[x](https://example.com)**").first?["text"] == .array([.array([.string("x"), .number(2), .string("https://example.com")])]))
        #expect(ChatConversation.blocks("| a | b |\n|---|--:|\n| 1 | 2 |").first?["align"] == .array([.string("left"), .string("right")]))
        #expect(ChatConversation.blocks("- a\n\n  ```\n  b\n  ```").last?["in"] == .number(1))
    }

    @Test func callsMadeAtOnceStayTogether() throws {
        var lines = TranscriptLines()
        lines.add("user", "Go", uuid: "u")
        lines.raw(call("1", "Read", ["file_path": "/shop/a.ts"], parent: "u"))
        lines.raw(call("2", "Bash", ["command": "npm test\nx"], parent: "a1"))
        lines.raw(call("3", "Edit", ["file_path": "/shop/src/b.ts"], parent: "a2"))
        lines.raw(result("1"))
        lines.raw(result("2", isError: true))
        let open = try page(lines)
        #expect(texts(open) == ["Go", "Read 1 file, ran 1 command, edited 1 file"])
        guard case .array(let calls)? = open.last?["calls"] else { return }
        #expect(calls.map { $0["state"]?.stringValue } == ["done", "failed", "open"])
        #expect(calls.map { $0["title"]?.stringValue } == ["Read a.ts", "npm test", "Edit src/b.ts"])
        #expect(calls.map { $0["verb"]?.stringValue } == ["Read", "Ran", "Edit"] && calls.map { $0["what"]?.stringValue } == ["a.ts", "npm test", "src/b.ts"])
        #expect(calls.map { $0["path"]?.stringValue } == [nil, nil, "src/b.ts"])
        lines.add("assistant", "Done", parent: "r1")
        #expect(try texts(page(lines)) == ["Go", "Read 1 file, ran 1 command, edited 1 file", "Done"])
    }

    @Test func whatCameOfACallStandsBesideIt() throws {
        var lines = TranscriptLines()
        lines.add("user", "Go", uuid: "u")
        lines.raw(call("1", "Edit", ["file_path": "/shop/a.ts"], parent: "u"))
        lines.raw(result("1").merging(["toolUseResult": ["structuredPatch": [["lines": [" a", "-b", "+c", "+d"]]]]]) { $1 })
        lines.raw(call("2", "Read", ["file_path": "/shop/a.ts"], parent: "r1", message: "n"))
        lines.raw(result("2").merging(["toolUseResult": ["type": "text", "file": ["numLines": 38]]]) { $1 })
        lines.raw(call("3", "Write", ["file_path": "/shop/src/b.ts"], parent: "r2", message: "o"))
        guard case .array(let calls)? = try page(lines).last?["calls"] else { return #expect(Bool(false)) }
        #expect(calls[0]["added"] == .number(2) && calls[0]["removed"] == .number(1) && calls[1]["note"] == .string("38 lines"))
        var conversation = ChatConversation(root: URL(filePath: "/shop"), area: 100_000)
        _ = conversation.read(file)
        #expect(conversation.doing == "Writing src/b.ts")
        lines.raw(result("3"))
        try (lines.data + Data("\n".utf8)).write(to: file)
        _ = conversation.read(file)
        #expect(conversation.doing == nil)
    }

    @Test func whatWasTakenBackIsNotShown() throws {
        var lines = TranscriptLines()
        lines.add("user", "One", uuid: "1")
        lines.add("assistant", "First", uuid: "2")
        lines.add("user", "Two", uuid: "3")
        lines.add("user", "Three", uuid: "4", parent: "2")
        lines.add("user", "Aside", parent: "4", extra: ["isSidechain": true])
        lines.add("user", "Hidden", uuid: "5", parent: "4", extra: ["isMeta": true])
        #expect(try texts(page(lines)) == ["One", "First", "Three"])
    }

    @Test func theMarksOfPicturesAreLeftOut() {
        #expect(ChatConversation.typed("Look here [Image #1] [Image #2]", images: 2) == [.you("Look here", images: 2)])
        #expect(ChatConversation.typed("[Image #1]", images: 1) == [.you("", images: 1)])
        #expect(ChatConversation.typed("What is [Image #1]?", images: 0) == [.you("What is [Image #1]?", images: 0)])
    }

    @Test func picturesAreFoundWhereTheyAreAndReadLater() throws {
        func block(_ text: String) -> [String: Any] { ["type": "image", "source": ["type": "base64", "media_type": "image/png", "data": Data(text.utf8).base64EncodedString()]] }
        func ids(_ item: JSONValue?) -> [String] { if case .array(let all)? = item?["pictures"] { all.compactMap { $0["id"]?.stringValue } } else { [] } }
        let sent = folder.url.appending(path: "sent.png")
        try Data("sent".utf8).write(to: sent)
        var lines = TranscriptLines()
        lines.raw(["type": "user", "uuid": "u", "message": ["role": "user", "content": [["type": "text", "text": "Look [Image #1]"], block("mine")]]])
        lines.raw(call("1", "Read", ["file_path": "/shop/a.png"], parent: "u"))
        lines.raw(["type": "user", "uuid": "r1", "parentUuid": "a1", "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": "1", "content": [block("shot")]]]]])
        lines.raw(call("2", "SendUserFile", ["files": [sent.path(percentEncoded: false), "/shop/notes.txt"]], parent: "r1", message: "n"))
        lines.add("assistant", "Here:\n\n![The page](page.png) ![Far](https://example.com/far.png)\n\n```\n![No](no.png)\n```", uuid: "e", parent: "a2")
        try (lines.data + Data("\n".utf8)).write(to: file)
        var conversation = ChatConversation(root: URL(filePath: "/shop"))
        _ = conversation.read(file)
        let page = conversation.page()
        guard page.count == 4, case .array(let calls)? = page[1]["calls"] else {
            Issue.record("\(page)")
            return
        }
        #expect(page.map { $0["kind"]?.stringValue } == ["you", "tools", "pictures", "claude"])
        #expect(calls.last?["title"] == .string("Send sent.png, notes.txt"))
        func data(_ ids: [String]) -> [String] { ids.map { conversation.pictures[$0]?.data().map { String(decoding: $0, as: UTF8.self) } ?? "" } }
        #expect(data(ids(page[0])) == ["mine"])
        #expect(data(ids(calls.first)) == ["shot"])
        #expect(data(ids(page[2])) == ["sent"])
        #expect(ids(page[3]).map { conversation.pictures[$0] } == [.file(URL(filePath: "/shop/page.png"))])
    }

    @Test func aPictureIsFoundAlsoWhenOnlyTheEndWasRead() throws {
        let picture: [String: Any] = ["type": "image", "source": ["type": "base64", "data": Data("mine".utf8).base64EncodedString()]]
        var lines = TranscriptLines()
        lines.add("user", String(repeating: "x", count: 3_000), uuid: "0")
        lines.raw(["type": "user", "uuid": "u", "parentUuid": "0", "message": ["role": "user", "content": [picture]]])
        try (lines.data + Data("\n".utf8)).write(to: file)
        var conversation = ChatConversation(root: URL(filePath: "/shop"), area: 1_000)
        _ = conversation.read(file)
        #expect(conversation.pictures["u-0"]?.data() == Data("mine".utf8))
        lines.raw(["type": "user", "uuid": "v", "parentUuid": "u", "message": ["role": "user", "content": [picture]]])
        try (lines.data + Data("\n".utf8)).write(to: file)
        _ = conversation.read(file)
        #expect(conversation.pictures["v-0"]?.data() == Data("mine".utf8))
    }

    @Test func aSuggestionIsFaintInTheEmptyField() {
        let edge = String(repeating: "\u{2500}", count: 40)
        func found(_ field: [String], _ look: @escaping (Int, Int) -> ChatSuggestion.Look) -> String? {
            let rows = ["Done.", edge] + field + [edge, "  ? for shortcuts"]
            return ChatSuggestion(rows: rows) { row in rows[row].enumerated().map { (String($0.element), look(row - 2, $0.offset)) } }?.text
        }
        #expect(found(["❯ Run the tests"]) { _, column in column == 2 ? .cursor : .faint } == "Run the tests")
        #expect(found(["❯ Run the tests", "  and commit"]) { _, _ in .faint } == "Run the tests and commit")
        #expect(found(["❯ Run the tests"]) { _, _ in .plain } == nil)
        // Being typed, with the rest of a command behind it.
        #expect(found(["❯ /model"]) { _, column in column < 5 ? .plain : .faint } == nil)
        #expect(found(["❯ Try \"fix the coupon\""]) { _, _ in .faint } == nil)
        #expect(found(["❯  "]) { _, _ in .cursor } == nil)
    }

    @Test func whatClaudeCodePutsAroundATextIsLeftOut() {
        #expect(ChatConversation.typed("<command-name>/review</command-name><command-args>a b</command-args>", images: 0) == [.you("/review a b", images: 0)])
        #expect(ChatConversation.typed("<system-reminder>x</system-reminder>Hi", images: 1) == [.you("Hi", images: 1)])
        #expect(ChatConversation.typed("<local-command-stdout>\u{1B}[1mSet\u{1B}[22m</local-command-stdout>", images: 0) == [.note("Set", isProblem: false)])
        #expect(ChatConversation.typed("<task-notification>x</task-notification>", images: 0).isEmpty)
        #expect(ChatConversation.typed("<pasted_content id=\"8035\">\na < b\n</pasted_content id=\"8035\"> Why?", images: 0) == [.you("a < b\n Why?", images: 0)])
    }

    @Test func whatACommandSaidIsShown() throws {
        var lines = TranscriptLines()
        lines.add("system", "", uuid: "1", extra: ["subtype": "local_command", "content": "<command-name>/model</command-name><command-args></command-args>"])
        lines.add("system", "", uuid: "2", parent: "1", extra: ["subtype": "local_command", "content": "<local-command-stdout>Set model</local-command-stdout>"])
        #expect(try texts(page(lines)) == ["/model", "Set model"])
        #expect(ChatConversation.typed("<local-command-stdout>(no content)</local-command-stdout>", images: 0).isEmpty)
        #expect(ChatConversation.typed("<local-command-stderr>No</local-command-stderr>", images: 0) == [.note("No", isProblem: true)])
    }

    @Test func aMenuOfACommandIsFoundOnTheScreen() throws {
        let rule = String(repeating: "\u{2500}", count: 40), field = [rule, "❯ ", rule, "  ? for shortcuts"]
        let panel = try #require(ChatPanel(rows: ["❯ /config", rule, "", "  Settings  Config", " ❯ Theme   Dark", "", "  Esc to cancel", ""]))
        #expect(panel.rows == ["  Settings  Config", " ❯ Theme   Dark", "", "  Esc to cancel"])
        #expect(ChatPanel(rows: ["Esc to cancel"] + field) == nil && ChatPanel(rows: ["Loading"]) == nil && ChatPanel(rows: [rule, " esc to interrupt"]) == nil)
        #expect(ChatPanel.hasField(field) && !ChatPanel.hasField(["❯ /config", rule]))
        let said = ["❯ /cost", "  ⎿  Total cost: $1", "     Total duration: 2s", ""] + field
        #expect(ChatPanel.outcome(of: "/cost ", in: said) == "Total cost: $1\nTotal duration: 2s")
        #expect(ChatPanel.outcome(of: "/usage", in: said) == nil && ChatPanel.outcome(of: "/cost", in: [rule, "❯ /cost", rule]) == nil)
    }

    @Test func anInterruptionEndsTheWork() throws {
        var lines = TranscriptLines()
        lines.add("user", "Go")
        lines.add("user", "[Request interrupted by user]")
        try (lines.data + Data("\n".utf8)).write(to: file)
        var conversation = ChatConversation(root: URL(filePath: "/shop"))
        _ = conversation.read(file)
        #expect(conversation.isInterrupted && texts(conversation.page()) == ["Go", "Interrupted"])
    }

    @Test func aQuestionIsFoundOnTheScreen() throws {
        let rule = String(repeating: "\u{2500}", count: 40)
        let rows = ["old text", rule, " Bash command", "", "   npm test", " Do you want to proceed?", " ❯ 1. Yes", "   2. Yes, and don't ask again for", "      npm test", "   3. No (esc)", "", " Esc to cancel", ""]
        let question = try #require(ChatQuestion(rows: rows))
        #expect(question.text == [" Bash command", "", "   npm test", " Do you want to proceed?"])
        #expect(question.answers.map(\.title) == ["Yes", "Yes, and don't ask again for", "No (esc)"])
        #expect(question.answers[1].detail == "npm test" && question.free == nil)
        #expect(question.command == ["npm test"] && question.summary == "Asks to run npm test")
        #expect(ChatQuestion(rows: [rule, " Which one?", " ❯ 1. This", "   2. That", " Esc to cancel"])?.summary == "Which one?")
        var moved = rows
        moved[6] = "   1. Yes"
        moved[9] = " ❯ 3. No (esc)"
        #expect(ChatQuestion(rows: moved) == question)
    }

    @Test func aListThatIsTypedIsNoQuestion() {
        let rule = String(repeating: "\u{2500}", count: 40)
        #expect(ChatQuestion(rows: [rule, "❯ 1. one", "  2. two", rule, "  ? for shortcuts"]) == nil)
        #expect(ChatQuestion(rows: [rule, "❯ 1. one", "  2. two", rule, "  esc to interrupt"]) == nil)
        #expect(ChatQuestion(rows: ["1. one", "2. two", "Press esc"]) == nil)
    }

    @Test func theHooksSayWhichConversationItIs() async throws {
        let record = ChatRecord(in: folder.url.appending(path: "it's here"))
        record.begin()
        defer { record.end() }
        #expect(record.conversation == nil && !record.isWorking)
        let given = try #require(record.arguments.last), hooks = try JSONDecoder().decode(JSONValue.self, from: Data(given.utf8))["hooks"]
        func run(_ name: String) throws -> Data {
            guard case .array(let groups)? = hooks?[name], case .array(let all)? = groups.first?["hooks"], let command = all.first?["command"]?.stringValue else { return Data("missing".utf8) }
            let process = Process(), input = Pipe(), output = Pipe()
            process.executableURL = URL(filePath: "/bin/sh")
            process.arguments = ["-c", command]
            (process.standardInput, process.standardOutput, process.standardError) = (input, output, output)
            try process.run()
            input.fileHandleForWriting.write(Data(#"{"transcript_path":"/c/projects/a/b.jsonl","source":"startup"}"#.utf8))
            try input.fileHandleForWriting.close()
            process.waitUntilExit()
            return output.fileHandleForReading.readDataToEndOfFile()
        }
        #expect(try run("SessionStart").isEmpty)
        #expect(record.conversation?.path == "/c/projects/a/b.jsonl")
        #expect(try run("UserPromptSubmit").isEmpty && record.isWorking && record.workingSince != nil && record.doneSince == nil)
        #expect(try run("Stop").isEmpty && !record.isWorking && record.doneSince != nil)
        ChatRecord.clean(record.folder.deletingLastPathComponent())
        #expect(record.conversation != nil)
    }
}
