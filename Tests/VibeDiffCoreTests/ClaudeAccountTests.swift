import Foundation
import Testing
import VibeDiffTestSupport
@testable import VibeDiffCore

struct ClaudeAccountTests {
    private let work = ClaudeAccount(id: "1", name: "Work", folder: "/h/.claude-work")

    @Test func theAccountsOwnLoginCounts() {
        let shell = ["PATH": "/bin", "ANTHROPIC_API_KEY": "k", "ANTHROPIC_AUTH_TOKEN": "t", "ANTHROPIC_BASE_URL": "u", "CLAUDE_CODE_OAUTH_TOKEN": "o",
                     "CLAUDE_CODE_USE_BEDROCK": "1", "CLAUDE_CONFIG_DIR": "/other", "ANTHROPIC_MODEL": "m"]
        #expect(work.environment(from: shell) == ["PATH": "/bin", "CLAUDE_CONFIG_DIR": "/h/.claude-work", "ANTHROPIC_MODEL": "m"])
        let launch = ClaudeLaunch(executable: URL(fileURLWithPath: "/bin/claude"), folder: URL(fileURLWithPath: "/p"), environment: shell, session: .continueLast)
        #expect(launch.using(nil) == launch)
        #expect(launch.using(work).configDirectory.path == "/h/.claude-work" && launch.using(work).session == .continueLast)
    }

    @Test(arguments: [("Work", "work"), ("Công ty Đỏ", "cong-ty-do"), ("../../etc", "etc"), ("日本", "account"), ("a'b c", "a-b-c")])
    func foldersHavePlainNames(name: String, end: String) {
        #expect(ClaudeAccount.folder(named: name, home: "/h") == "/h/.claude-" + end)
    }

    @Test func theLoginCommandIsQuoted() {
        let launch = ClaudeLaunch(executable: URL(fileURLWithPath: "/opt/my tools/claude"), folder: URL(fileURLWithPath: "/p"), environment: [:], session: .continueLast)
        #expect(launch.loginCommand == "env -u CLAUDE_CONFIG_DIR '/opt/my tools/claude' auth login")
        let odd = ClaudeAccount(id: "1", name: "x", folder: "/h/it's; rm")
        #expect(launch.using(odd).loginCommand == "env CLAUDE_CONFIG_DIR='/h/it'\\''s; rm' '/opt/my tools/claude' auth login")
    }

    /// A stand-in for `claude auth status`.
    private func login(_ script: String, timeout: Duration = .seconds(15)) async throws -> ClaudeLogin? {
        let folder = try TemporaryFolder()
        defer { withExtendedLifetime(folder) {} }
        let file = folder.url.appendingPathComponent("claude")
        try "#!/bin/sh\n[ \"$1 $2\" = \"auth status\" ] || exit 9\n\(script)\n".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        return await ClaudeLaunch(executable: file, folder: folder.url, environment: [:], session: .continueLast).using(work).login(timeout: timeout)
    }

    @Test func anAccountOfCodexNamesItsOwnFolder() async throws {
        let codex = ClaudeAccount(id: "2", name: "Codex", folder: "/h/.codex-work", tool: .codex)
        let shell = ["PATH": "/bin", "ANTHROPIC_API_KEY": "k", "CODEX_HOME": "/other", "CLAUDE_CONFIG_DIR": "/c"]
        // What Claude Code would log in with is nothing to Codex, and stays.
        #expect(codex.environment(from: shell) == ["PATH": "/bin", "ANTHROPIC_API_KEY": "k", "CODEX_HOME": "/h/.codex-work", "CLAUDE_CONFIG_DIR": "/c"])
        #expect(ClaudeAccount.folder(named: "C\u{F4}ng ty", home: "/h", tool: .codex) == "/h/.codex-cong-ty")
        let launch = ClaudeLaunch(executable: URL(fileURLWithPath: "/opt/my tools/codex"), folder: URL(fileURLWithPath: "/p"), environment: [:], session: .new, tool: .codex)
        #expect(launch.using(codex).tool == .codex && launch.using(codex).configDirectory.path == "/h/.codex-work")
        #expect(launch.loginCommand == "env -u CODEX_HOME '/opt/my tools/codex' login")
        #expect(launch.using(codex).loginCommand == "env CODEX_HOME='/h/.codex-work' '/opt/my tools/codex' login")

        // `codex login status` says yes or no with its exit code only.
        let folder = try TemporaryFolder(), file = try folder.executable("codex")
        for (script, isLoggedIn) in [("exit 0", true), ("exit 1", false)] {
            try "#!/bin/sh\n[ \"$1 $2\" = \"login status\" ] || exit 9\n[ \"$CODEX_HOME\" = /h/.codex-work ] || exit 8\n\(script)\n".write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
            let login = await ClaudeLaunch(executable: file, folder: folder.url, environment: [:], session: .new, tool: .codex).using(codex).login()
            #expect(login == ClaudeLogin(isLoggedIn: isLoggedIn, email: nil))
        }
    }

    /// A stand-in for `codex app-server`: a line for each request, with one that nobody asked for in between.
    @Test func codexSaysWhoIsLoggedInAndHowMuchIsUsed() async throws {
        let codex = ClaudeAccount(id: "2", name: "Codex", folder: "/h/.codex-work", tool: .codex)
        let folder = try TemporaryFolder(), file = try folder.executable("codex")
        let script = """
        #!/bin/sh
        [ "$1" = "app-server" ] || exit 9
        while IFS= read -r line; do
          case "$line" in
            *'"id":0'*) echo '{"id":0,"result":{"userAgent":"stand-in"}}';;
            *account/read*) echo '{"method":"account/updated","params":{}}'; echo '{"id":1,"result":{"account":{"type":"chatgpt","email":"'"$CODEX_HOME"'","planType":"plus"},"requiresOpenaiAuth":true}}';;
            *account/rateLimits/read*) echo '{"id":2,"result":{"rateLimits":{"limitId":"codex","limitName":null,"primary":{"usedPercent":25,"windowDurationMins":300,"resetsAt":1730947200},"secondary":{"usedPercent":91.5,"windowDurationMins":10080,"resetsAt":1731000000}}}}';;
          esac
        done
        """
        try script.write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        let launch = ClaudeLaunch(executable: file, folder: folder.url, environment: [:], session: .new, tool: .codex).using(codex)
        #expect(await launch.login() == ClaudeLogin(isLoggedIn: true, email: "/h/.codex-work"))
        let usage = try #require(await launch.usage())
        #expect(usage.limits.map(\.name) == ["5 hours", "7 days"])
        #expect(usage.limits.map(\.percent) == [25, 91.5])
        #expect(usage.limits.map(\.severity) == ["normal", "critical"])
        #expect(usage.fiveHours?.resetsAt == Date(timeIntervalSince1970: 1_730_947_200) && usage.sevenDays?.minutes == 10080)
    }

    @Test func theAnswersOfCodexAreReadLineByLine() throws {
        var reading = CodexStatus.Reading()
        let begun = #"{"id":0,"result":{}}"# + "\n" + #"{"method":"account/updated","params":{}}"# + "\n" + #"{"id":1,"result":{"account":null,"requiresOpenaiAuth":true}}"#
        // The line of the account has not ended yet.
        let afterGreeting = reading.take(Data(begun.utf8), wanted: [1, 2])
        #expect(afterGreeting && reading.status.login == nil)
        let afterAccount = reading.take(Data("\n".utf8), wanted: [1, 2])
        #expect(afterAccount && reading.status.login == ClaudeLogin(isLoggedIn: false, email: nil))
        // An error is an answer too: there is nothing more to wait for.
        let afterLimits = reading.take(Data((#"{"id":2,"error":{"code":-32600,"message":"no"}}"# + "\n").utf8), wanted: [1, 2])
        #expect(!afterLimits && reading.status.usage == nil && reading.answered == [0, 1, 2])

        let odd = try JSONDecoder().decode(JSONValue.self, from: Data(#"{"rateLimits":{"primary":{"usedPercent":120,"windowDurationMins":15,"resetsAt":1730947200},"secondary":null}}"#.utf8))
        let usage = try #require(PlanUsage(codex: odd))
        #expect(usage.limits.map(\.name) == ["15 minutes"])
        #expect(usage.limits[0].percent == 100 && usage.limits[0].kind == "session")
        #expect(PlanUsage.Limit(kind: "x", group: "", percent: 1, minutes: 60).name == "1 hour")
        #expect(PlanUsage.Limit(kind: "weekly_scoped", group: "weekly", percent: 1, scope: "Opus").name == "7 days, Opus")
        #expect(PlanUsage.Limit(kind: "session", group: "session", percent: 1).name == "5 hours")
    }

    @Test func asksWhoIsLoggedIn() async throws {
        #expect(try await login(#"echo '{"authMethod":"claude.ai","email":"'"$CLAUDE_CONFIG_DIR"'"}'"#) == ClaudeLogin(isLoggedIn: true, email: "/h/.claude-work"))
        #expect(try await login(#"echo '{"authMethod":"none"}'; exit 1"#) == ClaudeLogin(isLoggedIn: false, email: nil))
        #expect(try await login("echo 'unknown command' >&2; exit 1") == nil)
        #expect(try await login("exec sleep 60", timeout: .milliseconds(200)) == nil)
    }
}

struct SettingsDatabaseTests {
    private func url(_ folder: TemporaryFolder) -> URL { folder.url.appendingPathComponent("Settings/VibeDiff.db") }

    @Test func keepsEveryKindOfValue() throws {
        let folder = try TemporaryFolder(), date = Date(timeIntervalSince1970: 1000)
        do {
            let database = try SettingsDatabase(at: url(folder))
            #expect(database.isNew && database.read("a") == nil)
            database.write(true, "a")
            database.write(12.5, "b")
            database.write("it's \u{0111}\u{1F600} <x>", "c")
            database.write([["folder", "name"]], "d")
            database.write([["path": "/x", "openedAt": date]], "e")
            database.write("old", "f")
            database.write("new", "f")
            database.write("gone", "g")
            database.write(nil, "g")
        }
        let database = try SettingsDatabase(at: url(folder))
        #expect(!database.isNew && database.read("a") as? Bool == true && database.read("b") as? Double == 12.5)
        #expect(database.read("c") as? String == "it's \u{0111}\u{1F600} <x>" && database.read("d") as? [[String]] == [["folder", "name"]])
        #expect((database.read("e") as? [[String: Any]])?.first?["openedAt"] as? Date == date)
        #expect(database.read("f") as? String == "new" && database.read("g") == nil)
    }

    @Test func aDamagedFileIsMovedAside() throws {
        let folder = try TemporaryFolder(), file = url(folder)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try String(repeating: "not a database ", count: 200).write(to: file, atomically: true, encoding: .utf8)
        let database = try SettingsDatabase(at: file)
        database.write(1, "a")
        #expect(database.isNew && database.read("a") as? Int == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path).contains { $0.contains("damaged") })
    }

    @Test func aFolderThatCannotBeWrittenIsAnError() {
        #expect(throws: (any Error).self) { try SettingsDatabase(at: URL(fileURLWithPath: "/dev/null/VibeDiff.db")) }
    }

    @Test func manyWritesAreQuick() throws {
        let folder = try TemporaryFolder(), database = try SettingsDatabase(at: url(folder))
        let start = ContinuousClock.now
        for index in 0..<1000 { database.write(index, "frame") }
        #expect(ContinuousClock.now - start < .seconds(2))
    }
}
