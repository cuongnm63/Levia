import Foundation
import Testing
import VibeDiffTestSupport
@testable import VibeDiffCore

struct SlashCommandTests {
    @Test func findsThoseOfTheUserTheProjectAndPlugins() throws {
        let folder = try TemporaryFolder()
        defer { withExtendedLifetime(folder) {} }
        func write(_ path: String, _ text: String) throws {
            let file = folder.url.appending(path: path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
        }
        try write("home/skills/roast/SKILL.md", "---\nname: toast\ndescription: >\n  Check\n  the roast\nargument-hint: \"[country]\"\n---\n")
        try write("home/skills/secret/SKILL.md", "---\nuser-invocable: false\n---\n")
        try write("shop/.claude/commands/menu/print.md", "Print it")
        try write("shop/.claude/skills/review-shop/SKILL.md", "---\ndescription: 'Mine'\n---\n")
        try write("shop/.claude/commands/compact.md", "---\ndescription: Own\n---\n")
        try write("beans/skills/grind/SKILL.md", "---\ndescription: Grind\n---\n")
        try write("home/settings.json", #"{"enabledPlugins":{"beans@shop":true,"milk@shop":false}}"#)
        let path = folder.url.appending(path: "beans").path(percentEncoded: false)
        try write("home/plugins/installed_plugins.json", #"{"plugins":{"beans@shop":[{"installPath":"\#(path)"}],"milk@shop":[{"installPath":"\#(path)"}]}}"#)

        let all = SlashCommand.all(root: folder.url.appending(path: "shop"), configFolder: folder.url.appending(path: "home"))
        #expect(all.prefix(5).map(\.name) == ["beans:grind", "compact", "menu:print", "review-shop", "toast"])
        #expect(all[4] == SlashCommand("toast", "[country]", "Check the roast") && all[3].detail == "Mine")
        #expect(all.filter { $0.name == "compact" }.map(\.detail) == ["Own"] && all.contains { $0.name == "model" })
        #expect(Set(SlashCommand.builtIn.map(\.name)).count == SlashCommand.builtIn.count)
    }
}
