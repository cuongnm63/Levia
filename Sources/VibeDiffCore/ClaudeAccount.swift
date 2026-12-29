import Foundation

/// What runs in a chat: Claude Code, or the Codex CLI of OpenAI.
public enum ChatTool: String, Sendable, CaseIterable {
    case claude, codex

    public var title: String { self == .claude ? "Claude Code" : "Codex" }
    /// The program on the PATH.
    public var command: String { rawValue }
    /// The variable that names its config folder.
    public var folderVariable: String { self == .claude ? "CLAUDE_CONFIG_DIR" : "CODEX_HOME" }
    /// The config folder it uses by itself, in the home folder.
    public var usualFolder: String { "." + rawValue }
}

/// A login of Claude Code or of Codex, kept apart by a config folder of its own. The app never sees the login itself:
/// the tool keeps it, one for each folder.
public struct ClaudeAccount: Equatable, Sendable {
    public let id: String
    public var name: String
    /// What `CLAUDE_CONFIG_DIR` is set to, or `CODEX_HOME`.
    public let folder: String
    public let tool: ChatTool

    public init(id: String, name: String, folder: String, tool: ChatTool = .claude) {
        self.id = id
        self.name = name
        self.folder = folder
        self.tool = tool
    }

    /// Other ways to log in, which Claude Code prefers to the account's own, and where they are sent.
    private static let otherLogins: Set<String> = [
        "ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_PROFILE", "ANTHROPIC_BASE_URL", "CLAUDE_CODE_OAUTH_TOKEN",
        "CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX", "CLAUDE_CODE_USE_FOUNDRY",
    ]

    public func environment(from shell: [String: String]) -> [String: String] {
        var environment = tool == .claude ? shell.filter { !Self.otherLogins.contains($0.key) } : shell
        environment[tool.folderVariable] = folder
        return environment
    }

    /// `~/.claude-work` for "Work", as Claude Code's documentation names them; `~/.codex-work` for Codex.
    public static func folder(named name: String, home: String, tool: ChatTool = .claude) -> String {
        let plain = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US")).replacingOccurrences(of: "\u{0111}", with: "d")
        let words = plain.split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
        return home + "/" + tool.usualFolder + "-" + (words.isEmpty ? "account" : words.joined(separator: "-"))
    }
}

/// What `claude auth status` says, or `codex login status`.
public struct ClaudeLogin: Equatable, Sendable {
    public let isLoggedIn: Bool
    /// Not in Claude Code's documentation, so it may be missing. Codex names none.
    public let email: String?
}

extension ClaudeLaunch {
    /// The same start with another login; nil leaves everything as the shell has it.
    public func using(_ account: ClaudeAccount?) -> ClaudeLaunch {
        guard let account else { return self }
        return ClaudeLaunch(executable: executable, folder: folder, environment: account.environment(from: environment), session: session, record: record, tool: tool)
    }

    /// nil when the tool does not answer.
    public func login(timeout: Duration = .seconds(15)) async -> ClaudeLogin? {
        if tool == .codex {
            if let login = await codexStatus(asksUsage: false, timeout: timeout)?.login { return login }
            // An older Codex has no such server. Its status says nothing but yes or no: 0 with a login.
            guard let (_, status) = await answer(to: ["login", "status"], in: folder, timeout: timeout) else { return nil }
            return ClaudeLogin(isLoggedIn: status == 0, email: nil)
        }
        guard let (output, status) = await answer(to: ["auth", "status"], in: folder, timeout: timeout),
              let answer = try? JSONDecoder().decode(JSONValue.self, from: output), case .object = answer else { return nil }
        return ClaudeLogin(isLoggedIn: status == 0, email: answer["email"]?.stringValue)
    }

    func answer(to arguments: [String], in folder: URL, timeout: Duration) async -> (output: Data, status: Int32)? {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = folder
        process.environment = environment
        let run = Task {
            try await ProcessStream.run(process, into: Data()) { output, piece in
                output.append(piece)
                return output.count < 2_000_000
            }
        }
        let clock = Task {
            try await Task.sleep(for: timeout)
            run.cancel()
        }
        defer { clock.cancel() }
        guard let result = try? await run.value, let status = result.status else { return nil }
        return (result.state, status)
    }

    /// Types nothing secret: the tool opens the browser, and the user logs in there.
    public var loginCommand: String {
        func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        // The terminal may have the folder of another account.
        let variable = tool.folderVariable, folder = environment[variable].map { variable + "=" + quoted($0) } ?? "-u " + variable
        return "env \(folder) \(quoted(executable.path)) \(tool == .claude ? "auth login" : "login")"
    }
}
