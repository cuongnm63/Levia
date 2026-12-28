import Foundation

/// A command that Claude Code knows after a slash, for the list on the page of a phone.
public struct SlashCommand: Equatable, Sendable {
    /// Without the slash.
    public let name: String
    /// What can follow it.
    public let hint: String
    public let detail: String

    public init(_ name: String, _ hint: String = "", _ detail: String) {
        self.name = name
        self.hint = hint
        self.detail = detail
    }

    /// Those of Claude Code itself that make sense away from the Mac. Any other one can still be typed.
    public static let builtIn: [SlashCommand] = [
        .init("add-dir", "<path>", "Let Claude work in another folder too"),
        .init("agents", "Subagents and how to change them"),
        .init("autocompact", "[auto|<tokens>]", "When the conversation is compacted by itself"),
        .init("background", "[prompt]", "Go on in the background"),
        .init("batch", "<instruction>", "A large change in parallel worktrees"),
        .init("branch", "[name]", "Try another direction from here"),
        .init("btw", "[question]", "Ask something aside, outside the conversation"),
        .init("bug", "[report]", "Report a bug to Anthropic"),
        .init("cd", "<path>", "Go on in another folder"),
        .init("changelog", "What is new in Claude Code"),
        .init("clear", "[name]", "Begin a new conversation"),
        .init("code-review", "[level] [target]", "Look for bugs in the changes"),
        .init("color", "[color]", "Color of the prompt bar"),
        .init("compact", "[instructions]", "Summarize the conversation to make room"),
        .init("config", "[key=value]", "Settings"),
        .init("context", "[all]", "What fills the context"),
        .init("copy", "[N]", "Copy an answer, on the Mac"),
        .init("debug", "[description]", "Find out what is wrong with this session"),
        .init("deep-research", "<question>", "Research on the web, with a report"),
        .init("diff", "What has changed"),
        .init("doctor", "Check the setup"),
        .init("effort", "[level]", "How long Claude thinks"),
        .init("export", "[file]", "Save the conversation as text"),
        .init("fast", "[on|off]", "Fast mode"),
        .init("feedback", "[report]", "Tell Anthropic what you think"),
        .init("fork", "[prompt]", "A copy of the conversation in the background"),
        .init("goal", "[condition|clear]", "Keep working until this is true"),
        .init("help", "Help and all commands"),
        .init("hooks", "The hooks that are set up"),
        .init("init", "Write a CLAUDE.md for the project"),
        .init("insights", "A report about your sessions"),
        .init("list-agents", "Subagents and sessions Claude can reach"),
        .init("loop", "[interval] [prompt]", "Run a prompt again and again"),
        .init("mcp", "[action server]", "MCP servers"),
        .init("memory", "Edit CLAUDE.md and what Claude remembers"),
        .init("model", "[model]", "Choose the model"),
        .init("notifications", "Notifications of this session"),
        .init("output-style", "[style]", "How Claude writes"),
        .init("permissions", "What Claude may do without asking"),
        .init("plan", "[description]", "Plan first, then change"),
        .init("plugin", "[action]", "Plugins"),
        .init("recap", "This session in one line"),
        .init("reload-plugins", "Load the plugins again"),
        .init("reload-skills", "Look for skills and commands again"),
        .init("rename", "[name]", "Name this conversation"),
        .init("resume", "[session]", "Go on with an earlier conversation"),
        .init("rewind", "Go back to an earlier point"),
        .init("run", "Start the app and look at the change"),
        .init("sandbox", "Turn the sandbox on or off"),
        .init("schedule", "[description]", "Tasks at set times in the cloud"),
        .init("security-review", "Look for security problems in the changes"),
        .init("ship", "[level] [pr]", "Commit, push, open a pull request and watch it"),
        .init("simplify", "[target]", "Clean up the changed code"),
        .init("skills", "All skills"),
        .init("status", "Version, model and account"),
        .init("steward", "[pr]", "Watch a pull request and fix it"),
        .init("subtask", "<task>", "Give a task to a subagent"),
        .init("tasks", "Work in the background"),
        .init("theme", "Colors of the terminal"),
        .init("update-config", "[request]", "Change settings by describing them"),
        .init("usage", "Cost, and how much of the plan is used"),
        .init("verify", "Run the app to see that a change works"),
        .init("workflows", "Workflows that run"),
    ]

    private init(_ name: String, _ detail: String) { self.init(name, "", detail) }

    /// The user's own come first, by name; one of them hides a built-in one with the same name.
    public static func all(root: URL, configFolder: URL) -> [SlashCommand] {
        var own: [String: SlashCommand] = [:]
        for folder in [configFolder, root.appending(path: ".claude")] {
            for command in found(in: folder) { own[command.name] = command }
        }
        for (plugin, folder) in plugins(root: root, configFolder: configFolder) {
            for command in found(in: folder) { own["\(plugin):\(command.name)"] = SlashCommand("\(plugin):\(command.name)", command.hint, command.detail) }
        }
        return own.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } + builtIn.filter { own[$0.name] == nil }
    }

    private static func names(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []).filter { !$0.hasPrefix(".") }
    }

    /// Skills, and commands as they were before skills.
    static func found(in folder: URL) -> [SlashCommand] {
        let skills = folder.appending(path: "skills"), commands = folder.appending(path: "commands")
        return commandFiles(in: commands, "", depth: 0) + names(in: skills).compactMap { name in
            command(skills.appending(path: "\(name)/SKILL.md"), name, takesName: true)
        }
    }

    private static func commandFiles(in folder: URL, _ prefix: String, depth: Int) -> [SlashCommand] {
        names(in: folder).flatMap { name -> [SlashCommand] in
            if name.hasSuffix(".md") { return command(folder.appending(path: name), prefix + name.dropLast(3), takesName: false).map { [$0] } ?? [] }
            return depth < 3 ? commandFiles(in: folder.appending(path: name), prefix + name + ":", depth: depth + 1) : []
        }
    }

    private static func command(_ file: URL, _ name: String, takesName: Bool) -> SlashCommand? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        let head = header(String(decoding: (try? handle.read(upToCount: 16_000)) ?? Data(), as: UTF8.self))
        guard head["user-invocable"]?.lowercased() != "false" else { return nil }
        let detail = head["description"] ?? "", own = takesName ? head["name"].flatMap { $0.contains(where: \.isWhitespace) || $0.isEmpty ? nil : $0 } : nil
        return SlashCommand(own ?? name, head["argument-hint"] ?? "", detail.count > 160 ? detail.prefix(160) + "\u{2026}" : detail)
    }

    /// The simple values between the two `---` at the top.
    static func header(_ text: String) -> [String: String] {
        let lines = text.replacing("\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else { return [:] }
        var values: [String: String] = [:], last: String?
        for line in lines[1..<end] {
            if line.first?.isWhitespace == true {
                if let last { values[last] = [values[last] ?? "", line.trimmingCharacters(in: .whitespaces)].filter { !$0.isEmpty }.joined(separator: " ") }
                continue
            }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon])
            var value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if [">", "|", ">-", "|-"].contains(value) { value = "" }
            if value.count > 1, let quote = value.first, "\"'".contains(quote), value.last == quote { value = String(value.dropFirst().dropLast()) }
            values[key] = value
            last = key
        }
        return values
    }

    private static func object(_ file: URL) -> [String: Any] {
        (try? Data(contentsOf: file)).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any] ?? [:]
    }

    /// Those that are turned on for this project.
    private static func plugins(root: URL, configFolder: URL) -> [(name: String, folder: URL)] {
        var isOn: [String: Bool] = [:]
        for file in [configFolder.appending(path: "settings.json"), root.appending(path: ".claude/settings.json"), root.appending(path: ".claude/settings.local.json")] {
            for (id, value) in object(file)["enabledPlugins"] as? [String: Any] ?? [:] { isOn[id] = value as? Bool ?? true }
        }
        let installed = object(configFolder.appending(path: "plugins/installed_plugins.json"))["plugins"] as? [String: Any] ?? [:]
        return installed.compactMap { id, places in
            guard isOn[id] == true, let name = id.split(separator: "@").first else { return nil }
            let places = places as? [[String: Any]] ?? []
            let place = places.first { $0["projectPath"] as? String == root.path } ?? places.first { $0["projectPath"] == nil }
            guard let path = place?["installPath"] as? String else { return nil }
            return (String(name), URL(filePath: path, directoryHint: .isDirectory))
        }
    }
}
