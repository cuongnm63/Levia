import Foundation

public enum ClaudeLaunchError: Error, Equatable, Sendable { case notFound }

/// Everything needed to start `claude`, or `codex`, in its own terminal window, in one folder.
public struct ClaudeLaunch: Equatable, Sendable {
    public enum Session: Equatable, Sendable {
        case new, continueLast
        /// The conversation with this id, which goes on in its own file.
        case resume(String)
        /// A copy of the conversation in this file, which can belong to another account and stays as it is.
        case copy(of: URL)
    }
    public typealias Launcher = @MainActor (ClaudeLaunch.Session) async -> Result<ClaudeLaunch, ClaudeLaunchError>

    public let executable: URL, folder: URL, environment: [String: String]
    public var session: Session
    /// Where its hooks write; without one it gets none.
    public var record: ChatRecord?
    public let tool: ChatTool

    public init(executable: URL, folder: URL, environment: [String: String], session: Session, record: ChatRecord? = nil, tool: ChatTool = .claude) {
        (self.executable, self.folder, self.environment, self.session, self.record, self.tool) = (executable, folder, environment, session, record, tool)
    }

    /// The login environment comes without a terminal; the user's own CLAUDE_CODE_* settings stay.
    public var terminalEnvironment: [String: String] {
        var all = environment
        all["TERM"] = "xterm-256color"
        all["COLORTERM"] = "truecolor"
        if all["LANG"] == nil { all["LANG"] = "en_US.UTF-8" }
        // Claude Code draws pictures only in the terminals it knows by name, unless it is told to.
        if tool == .claude {
            for name in ["CLAUDE_CODE_IMAGE_THUMBNAILS", "CLAUDE_CODE_FORCE_TERMINAL_IMAGES"] where all[name] == nil { all[name] = "1" }
        }
        return all
    }

    public var arguments: [String] {
        if tool == .codex {
            // Codex keeps its conversations by the folder; it cannot take over a copy, and has no hooks of ours.
            return switch session {
            case .new, .copy: []
            case .continueLast: ["resume", "--last"]
            case .resume(let id): ["resume", id]
            }
        }
        let start = switch session {
        case .new: [String]()
        case .continueLast: ["--continue"]
        case .resume(let id): ["--resume", id]
        case .copy(let file): ["--resume", file.path(percentEncoded: false), "--fork-session"]
        }
        return start + (record?.arguments ?? [])
    }

    /// Login environment (cached per app run, loaded again after a .notFound), repository root from GitClient, else folder,
    /// and the ClaudePath user default, or CodexPath.
    public static func live(folder: URL, tool: ChatTool = .claude) -> Launcher {
        { session in
            let root = (try? await GitClient.open(folder))?.layout.root ?? folder
            let environment = await LoginEnvironmentCache.environment()
            let result = ClaudeLaunch.prepare(folder: root, session: session, environment: environment,
                                              claudePath: UserDefaults.standard.string(forKey: tool == .claude ? "ClaudePath" : "CodexPath"), tool: tool)
            if case .failure(.notFound) = result { LoginEnvironmentCache.forget() }
            return result.map { launch in
                var launch = launch
                if tool == .claude { launch.record = ChatRecord(in: ChatRecord.base) }
                return launch
            }
        }
    }

    public var configDirectory: URL {
        if let directory = environment[tool.folderVariable], !directory.isEmpty {
            return URL(fileURLWithPath: directory, isDirectory: true)
        }
        let home = environment["HOME"] ?? NSHomeDirectory()
        return URL(fileURLWithPath: home, isDirectory: true).appendingPathComponent(tool.usualFolder, isDirectory: true)
    }

    /// environment: the login environment, passed on unchanged.
    /// claudePath: the ClaudePath user default, or CodexPath; when set it is used instead of a PATH lookup, and must be executable.
    public static func prepare(folder: URL, session: Session, environment: [String: String],
                               claudePath: String? = nil, tool: ChatTool = .claude) -> Result<ClaudeLaunch, ClaudeLaunchError> {
        let executable: URL?
        if var claudePath, !claudePath.isEmpty {
            if claudePath == "~" || claudePath.hasPrefix("~/") {
                claudePath = (environment["HOME"] ?? NSHomeDirectory()) + claudePath.dropFirst()
            }
            executable = LoginEnvironment.isExecutableFile(claudePath) ? URL(fileURLWithPath: claudePath) : nil
        } else {
            executable = LoginEnvironment.executable(named: tool.command, path: environment["PATH"])
        }
        guard let executable else { return .failure(.notFound) }
        return .success(ClaudeLaunch(executable: executable, folder: folder, environment: environment, session: session, tool: tool))
    }
}
