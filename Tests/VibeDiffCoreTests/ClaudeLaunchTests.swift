import Foundation
import Testing
import VibeDiffTestSupport
@testable import VibeDiffCore

struct ClaudeLaunchTests {
    private func launch(_ session: ClaudeLaunch.Session = .new, environment: [String: String] = [:]) throws -> ClaudeLaunch {
        try ClaudeLaunch.prepare(folder: URL(fileURLWithPath: "/tmp"), session: session, environment: environment, claudePath: "/bin/sh").get()
    }

    /// Claude Code's own terminal window, new or with the folder's last conversation.
    @Test func arguments() throws {
        #expect(try launch().arguments == [])
        #expect(try launch(.continueLast).arguments == ["--continue"])
        #expect(try launch(.resume("a-1")).arguments == ["--resume", "a-1"])
    }

    // The login environment has no nesting variables; the user's own CLAUDE_CODE_* settings must arrive.
    @Test func passesTheEnvironmentUnchanged() throws {
        let given = ["CLAUDE_CODE_USE_BEDROCK": "1", "ANTHROPIC_BASE_URL": "http://localhost:1", "CLAUDE_CONFIG_DIR": "/c", "PATH": "/usr/bin"]
        #expect(try launch(environment: given).environment == given)
    }

    @Test func picturesAreAskedForUnlessTheUserSaysOtherwise() throws {
        let name = "CLAUDE_CODE_IMAGE_THUMBNAILS"
        #expect(try launch().terminalEnvironment[name] == "1")
        #expect(try launch(environment: [name: "0"]).terminalEnvironment[name] == "0")
        #expect(try launch().terminalEnvironment["TERM"] == "xterm-256color")
    }

    @Test func notFoundWithoutClaude() throws {
        let folder = try TemporaryFolder()
        let result = ClaudeLaunch.prepare(folder: folder.url, session: .continueLast, environment: ["PATH": folder.url.path])
        #expect(result == .failure(.notFound))
    }

    @Test func findsClaudeOnThePath() throws {
        let folder = try TemporaryFolder()
        let claude = try folder.executable("claude")
        let launch = try ClaudeLaunch.prepare(folder: folder.url, session: .continueLast, environment: ["PATH": folder.url.path]).get()
        #expect(launch.executable.path == claude.path)
        #expect(launch.folder == folder.url)
    }

    @Test func claudePathWins() throws {
        let folder = try TemporaryFolder()
        let claude = try folder.executable("chosen/claude")
        let onPath = try folder.executable("path/claude")
        let environment = ["PATH": onPath.deletingLastPathComponent().path]

        let chosen = ClaudeLaunch.prepare(folder: folder.url, session: .continueLast, environment: environment, claudePath: claude.path)
        #expect(try chosen.get().executable.path == claude.path)

        let plain = folder.url.appendingPathComponent("plain")
        try "text".write(to: plain, atomically: true, encoding: .utf8)
        #expect(ClaudeLaunch.prepare(folder: folder.url, session: .continueLast, environment: environment, claudePath: plain.path) == .failure(.notFound))
    }

    @Test func claudePathExpandsATilde() throws {
        let folder = try TemporaryFolder()
        let claude = try folder.executable("tools/claude")
        let launch = ClaudeLaunch.prepare(folder: folder.url, session: .continueLast, environment: ["HOME": folder.url.path],
                                          claudePath: "~/tools/claude")
        #expect(try launch.get().executable.path == claude.path)
    }

    @Test func configDirectory() throws {
        #expect(try launch(environment: ["CLAUDE_CONFIG_DIR": "/c", "HOME": "/h"]).configDirectory.path == "/c")
        #expect(try launch(environment: ["HOME": "/h"]).configDirectory.path == "/h/.claude")
    }

    /// Codex goes on with what it kept for the folder; it has no hooks of ours and takes over no copy.
    @Test func codexHasItsOwnArguments() throws {
        let folder = try TemporaryFolder(), codex = try folder.executable("codex")
        _ = try folder.executable("claude")
        func prepared(_ session: ClaudeLaunch.Session, _ environment: [String: String] = [:]) throws -> ClaudeLaunch {
            var launch = try ClaudeLaunch.prepare(folder: folder.url, session: session, environment: environment.merging(["PATH": folder.url.path]) { old, _ in old }, tool: .codex).get()
            launch.record = ChatRecord(in: folder.url)
            return launch
        }
        #expect(try prepared(.new).executable.path == codex.path && prepared(.new).tool == .codex)
        #expect(try prepared(.new).arguments == [] && prepared(.continueLast).arguments == ["resume", "--last"] && prepared(.resume("a-1")).arguments == ["resume", "a-1"])
        #expect(try prepared(.copy(of: URL(fileURLWithPath: "/c.jsonl"))).arguments == [])
        #expect(try prepared(.new, ["CODEX_HOME": "/c", "HOME": "/h"]).configDirectory.path == "/c" && prepared(.new, ["HOME": "/h"]).configDirectory.path == "/h/.codex")
        #expect(ClaudeLaunch.prepare(folder: folder.url, session: .new, environment: ["PATH": "/nowhere"], tool: .codex) == .failure(.notFound))
    }
}
