import Foundation
import Testing
import VibeDiffTestSupport
@testable import VibeDiffCore

struct LineColorTests {
    /// Per line, what is colored: "keyword if".
    private func parts(_ text: String, _ kind: LineColors.Kind) throws -> [[String]] {
        let lines = TextLines(text), colors = try #require(LineColors(lines, kind: kind))
        return colors.spans(in: 0..<lines.count).enumerated().map { index, spans in
            let units = Array(lines[index].utf16)
            #expect(zip(spans, spans.dropFirst()).allSatisfy { $0.utf16Range.upperBound <= $1.utf16Range.lowerBound } && spans.allSatisfy { !$0.utf16Range.isEmpty && $0.utf16Range.upperBound <= units.count })
            return spans.map { "\($0.kind) \(String(decoding: units[$0.utf16Range], as: UTF16.self))" }
        }
    }

    @Test func kinds() {
        #expect(["a/deploy.sh", "x.bash", ".zshrc", "deploy.env.sh"].allSatisfy { LineColors.Kind(path: $0) == .shell } && [".github/workflows/ci.yml", "a.YAML", ".env.yml"].allSatisfy { LineColors.Kind(path: $0) == .yaml })
        #expect([".env", ".env_sample", ".envrc"].allSatisfy { LineColors.Kind(path: $0) == .environment } && LineColors.Kind(path: "a.env.ts") == nil && LineColors.Kind(path: "a.txt") == nil)
        #expect(LineColors.Kind(path: ".husky/pre-commit", firstLine: "#!/usr/bin/env sh") == .shell && LineColors.Kind(path: "tool", firstLine: "#!/usr/bin/env python3") == .code(.python))
        #expect(LineColors.Kind(path: "a/Dockerfile.dev") == .code(.dockerfile) && LineColors.Kind(path: "Makefile") == .make && LineColors.Kind(path: "App.VUE") == .markup && LineColors.Kind(path: "a.php") == .template)
        #expect(LineColors.Kind(markdownHint: "php") == .code(.php) && LineColors.Kind(markdownHint: "C++ x") == .code(.c) && LineColors.Kind(markdownHint: "ts") == nil && LineColors.Kind(markdownHint: "") == nil)
    }

    @Test func everyLanguageHasRules() throws {
        for language in CodeLanguage.allCases {
            #expect(language.rules.comment != nil)
            // Every line is open where the one before ended, whatever is in it.
            #expect(try parts("'\n\"\n`\n/*\n<<<\n$\n@\n#[\n\\\n🙂é\n${\n0..1", .code(language)).count == 12)
        }
        for kind in [LineColors.Kind.markup, .template, .styles, .settings, .make, .markdown] {
            #expect(try parts("<a b='\n<?\n\"{\n/*\n```\n$(\n@\n#\n:\n🙂é\n=\n<!--", kind).count == 12)
        }
    }

    @Test func code() throws {
        #expect(try parts("func add(_ item: Item?) -> Int { self.items.append(\"a \\(b + 1)\") } // c", .code(.swift))
            == [["keyword func", "function add", "type Item", "type Int", "keyword self", "property items", "function append", "string \"a ", "number 1", "string \"", "comment // c"]])
        #expect(try parts("@app.route(\"/x\")\ndef total(self, n: int = 1_000):\n  \"\"\"Doc\n  more\"\"\"\n  return f\"{n}\" is None # c", .code(.python))
            == [["attribute @app.route", "string \"/x\""], ["keyword def", "function total", "keyword self", "type int", "number 1_000"], ["string \"\"\"Doc"], ["string   more\"\"\""],
                ["keyword return", "string f\"{n}\"", "keyword is", "constant None", "comment # c"]])
        #expect(try parts("fn first<'a>(x: &'a str) { 'x'; r#\"a\"b\"#; 0..10 } /* a /* b */ c */", .code(.rust))
            == [["keyword fn", "function first", "type 'a", "type 'a", "type str", "string 'x'", "string r#\"a\"b\"#", "number 0", "number 10", "comment /* a /* b */ c */"]])
        #expect(try parts("select count(*) FROM users u\ncreate table if not exists a (id int) -- c", .code(.sql))
            == [["keyword select", "function count", "keyword FROM", "type users"], ["keyword create", "keyword table", "keyword if", "keyword not", "keyword exists", "type a", "type int", "comment -- c"]])
        #expect(try parts("#include <a.h>\nint a = 'b'; // it's", .code(.c)) == [["keyword #include", "string <a.h>"], ["type int", "string 'b'", "comment // it's"]])
        #expect(try parts("[a.b] # c\ndash-key = { v = \"1\" }", .code(.toml)) == [["type [a.b]", "comment # c"], ["property dash-key", "property v", "string \"1\""]])
        #expect(try parts("a = <<~SQL\n  select 'x\n  SQL\nb :c", .code(.ruby)) == [["string <<~SQL"], ["string   select 'x"], ["string SQL"], ["constant :c"]])
    }

    @Test func pages() throws {
        #expect(try parts("<!-- a\nb --><p a=\"b\nc\" d>1 < 2 &amp;</p>\n<script lang=\"ts\">\nconst a = `x\n${b}`</script><style>\n.a:hover { color: #fff }\n</style><i>", .markup)
            == [["comment <!-- a"], ["comment b -->", "tag p", "attribute a", "string \"b"], ["string c\"", "attribute d", "constant &amp;", "tag p"], ["tag script", "attribute lang", "string \"ts\""],
                ["keyword const", "string `x"], ["string `", "tag script", "tag style"], ["property a", "attribute hover", "property color", "number #fff"], ["tag style", "tag i"]])
        #expect(try parts("<b><?= $a ?></b>\n<?php\nfunction total() { return 'x'; }\n?>\n<p>it's</p>", .template)
            == [["tag b", "keyword <?=", "property $a", "keyword ?>", "tag b"], ["keyword <?php"], ["keyword function", "function total", "keyword return", "string 'x'"], ["keyword ?>"], ["tag p", "tag p"]])
    }

    @Test func settingsAndMakefiles() throws {
        #expect(try parts("; c\n[core]\n  name = a b ; c\non=true", .settings) == [["comment ; c"], ["type [core]"], ["property name", "string a b", "comment ; c"], ["property on", "keyword true"]])
        #expect(try parts("FLAGS ?= -O2 $(X) # c\nbuild: a.o\n\tmake all\nifeq ($(A),1)", .make)
            == [["property FLAGS", "property $(X)", "comment # c"], ["function build"], ["function make"], ["keyword ifeq", "property $(A)"]])
        #expect(try parts("# T\n- `a` [b](c)\n```js\n# x\n```\nd", .markdown) == [["keyword # T"], ["keyword -", "string `a`", "property c"], ["string ```js"], ["string # x"], ["string ```"], []])
    }

    @Test func aShellScript() throws {
        let found = try parts("""
        #!/bin/bash
        export PORT=3000 HOST
        NAME="shop ${1:-dev}" npm run build # for now
        if [ "$#" -lt 2 ]; then echo 'no "name"'; exit 1; fi
        for file in src/*.ts; do
          cp -r "$file" $OUT/a#b && rm x 2>&1 >log &
        done
        start() { total=$(wc -l < a | tr -d " "); }
        case $1 in
          build) make all ;;
        esac
        docker run \\
          image ls
        args=(one two); (( a = 1 << 2 ))
        """, .shell)
        #expect(found[0] == ["comment #!/bin/bash"])
        #expect(found[1] == ["keyword export", "property PORT", "number 3000", "property HOST"])
        #expect(found[2] == ["property NAME", "string \"shop ", "property ${1:-dev}", "string \"", "function npm", "comment # for now"])
        #expect(found[3] == ["keyword if", "string \"", "property $#", "string \"", "number 2", "keyword then", "function echo", "string 'no \"name\"'", "keyword exit", "number 1", "keyword fi"])
        #expect(found[4] == ["keyword for", "keyword in", "keyword do"])
        #expect(found[5] == ["function cp", "string \"", "property $file", "string \"", "property $OUT", "function rm", "number 2", "number 1"])
        #expect(found[7] == ["function start", "property total", "function wc", "function tr", "string \" \""])
        #expect(found[8] == ["keyword case", "property $1", "keyword in"] && found[9] == ["function make"] && found[10] == ["keyword esac"])
        #expect(found[11] == ["function docker"] && found[12].isEmpty)
        #expect(found[13] == ["property args", "number 1", "number 2"])
    }

    @Test func whatGoesOverSeveralLines() throws {
        #expect(try parts("echo \"one\ntwo $A\" three\nls", .shell) == [["function echo", "string \"one"], ["string two ", "property $A", "string \""], ["function ls"]])
        #expect(try parts("cat <<-'END' > a\n\tif $A\n\tEND\ncat <<END\n$A # b\nEND\nls", .shell)
            == [["function cat", "string 'END'"], ["string \tif $A"], ["string \tEND"], ["function cat", "string END"], ["property $A", "string  # b"], ["string END"], ["function ls"]])
        // A window in the middle knows what is above it.
        let colors = try #require(LineColors(TextLines("a='x\nif\n'\nif"), kind: .shell))
        #expect(colors.spans(in: 1..<2) == [[TokenSpan(utf16Range: 0..<2, kind: .string)]] && colors.spans(in: 3..<5).map(\.count) == [1, 0])
    }

    @Test func yaml() throws {
        let found = try parts("""
        --- # shop
        name: Build the shop # now
        on: { push: [main, "dev"], retry: 3 }
        "quoted key": 'it''s'
        url: https://example.com/#top
        env: &base
          DEBUG: true
          PORT: 3000
        steps:
          - uses: actions/checkout@v4
          - run: |
              npm ci
              # no comment

              if: no key
            name: Test
          - <<: *base
          - plain
        text: "one
          two: 2"
        last: ~
        """, .yaml)
        #expect(found[0] == ["keyword ---", "comment # shop"] && found[1] == ["property name", "string Build the shop", "comment # now"])
        #expect(found[2] == ["property on", "property push", "string main", "string \"dev\"", "property retry", "number 3"])
        #expect(found[3] == ["property \"quoted key\"", "string 'it''s'"] && found[4] == ["property url", "string https://example.com/#top"])
        #expect(found[5] == ["property env", "type &base"] && found[6] == ["property DEBUG", "keyword true"] && found[7] == ["property PORT", "number 3000"])
        #expect(found[9] == ["property uses", "string actions/checkout@v4"] && found[10] == ["property run"])
        #expect(found[11] == ["string npm ci"] && found[12] == ["string # no comment"] && found[13].isEmpty && found[14] == ["string if: no key"])
        #expect(found[15] == ["property name", "string Test"] && found[16] == ["property <<", "type *base"] && found[17] == ["string plain"])
        #expect(found[18] == ["property text", "string \"one"] && found[19] == ["string two: 2\""] && found[20] == ["property last", "keyword ~"])
    }

    @Test func whatStartsAShellScript() throws {
        let folder = try TemporaryFolder()
        func command(_ name: String, _ text: String) throws -> [String]? {
            let file = folder.url.appendingPathComponent(name)
            try Data(text.utf8).write(to: file)
            return ShellScript.command(of: file).map { $0.map { $0 == file.path ? "FILE" : $0 } }
        }
        #expect(try command("a b.sh", "#!/usr/bin/env bash\r\necho") == ["/usr/bin/env", "bash", "FILE"])
        #expect(try command("b.sh", "echo") == ["/bin/bash", "FILE"] && command("c.zsh", "") == ["/bin/zsh", "FILE"])
        #expect(ShellScript.command(of: folder.url.appendingPathComponent("gone.sh")) == nil && ShellScript.command(of: folder.url) == nil)
    }

    @Test func theScriptsOfAProject() async throws {
        let repo = try TemporaryRepo()
        for path in ["scripts/deploy.sh", "setup.sh", "old.sh", "a.ts"] { try repo.write(path, "x\n") }
        try repo.git("add", ".")
        try FileManager.default.removeItem(at: repo.root.appendingPathComponent("old.sh"))
        try repo.write("new.sh", "x\n")
        let found = try await GitClient.open(repo.root).scripts(untracked: ["new.sh"])
        #expect(found.files == ["new.sh", "scripts/deploy.sh", "setup.sh"] && found.packages.isEmpty)
    }
}
