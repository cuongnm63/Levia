import Foundation
import Testing
@testable import VibeDiffCore

struct CodeEnclosingTests {
    /// Everything that Extend Selection selects, from the place marked with `|`.
    private func steps(_ marked: String, _ language: Language? = .tsx, kind: LineColors.Kind? = nil) throws -> [String] {
        let before = marked.prefix { $0 != "|" }, text = marked.replacing("|", with: "", maxReplacements: 1), lines = TextLines(text)
        var point = CodePoint(line: 0, utf16Offset: 0)
        let parts = before.split(separator: "\n", omittingEmptySubsequences: false)
        point = CodePoint(line: parts.count - 1, utf16Offset: parts.last!.utf16.count)
        let tree = language.flatMap { SyntaxTree(lines, language: $0) }
        var range = point..<point, found: [String] = []
        while let next = lines.extending(range, tree, kind: kind) {
            // From the spaces before a line it takes that line, without them.
            #expect(range.isEmpty || next.lowerBound <= range.lowerBound && next.upperBound >= range.upperBound && next != range)
            range = next
            let bytes = Array(text.utf8)[lines.byte(at: next.lowerBound)..<lines.byte(at: next.upperBound)]
            found.append(String(decoding: bytes, as: UTF8.self))
            if found.count > 40 { break }
        }
        return found
    }

    @Test func fromAWordToTheFunctionsAroundIt() throws {
        let inner = "function inner(a) {\n    return tax(a.pri|ce + 1);\n  }", plain = inner.replacing("|", with: "")
        let found = try steps("const x = 1;\nfunction outer() {\n  \(inner)\n  done();\n}\n")
        #expect(found.prefix(8) == ["price", "a.price", "a.price + 1", "(a.price + 1)", "tax(a.price + 1)", "return tax(a.price + 1);", "{\n    return tax(a.price + 1);\n  }", plain])
        #expect(found.contains("\(plain)\n  done();") && found.contains("function outer() {\n  \(plain)\n  done();\n}"))
        #expect(found.last?.hasPrefix("const x = 1;") == true)
    }

    @Test func stringsAndElements() throws {
        #expect(try steps("f('đường |dài');").prefix(4) == ["dài", "đường dài", "'đường dài'", "('đường dài')"])
        let found = try steps("const a = <Card t={1}><b>o|ne two</b></Card>;\n")
        #expect(found[0] == "one" && found.contains("one two") && found.contains("<b>one two</b>") && found.contains("<Card t={1}><b>one two</b></Card>"))
        #expect(try steps("{\"a\": [1, 2|3]}", .json) == ["23", "1, 23", "[1, 23]", "\"a\": [1, 23]", "{\"a\": [1, 23]}"])
    }

    @Test func partsOfTexts() throws {
        #expect(try steps("const a = \"flex items-cen|ter gap-2\";").prefix(4) == ["center", "items-center", "flex items-center gap-2", "\"flex items-center gap-2\""])
        #expect(try steps("import a from \"./x/fi|le-name\";").prefix(3) == ["file", "file-name", "./x/file-name"])
        #expect(try steps("// One\n// the t|wo\nconst a = 1;\n\nb();").prefix(5) == ["two", "the two", "// the two", "// One\n// the two", "// One\n// the two\nconst a = 1;"])
        #expect(try steps("/**\n * Adds t|ax.\n */\nf();").prefix(3) == ["tax", "Adds tax.", "/**\n * Adds tax.\n */"])
    }

    @Test func betweenTagsAndBrackets() throws {
        let list = try steps("a = (\n  <ul>\n    <li>o|ne</li>\n    <li>two</li>\n\n    {b}\n  </ul>\n);")
        #expect(list.prefix(5) == ["one", "<li>one</li>", "<li>one</li>\n    <li>two</li>", "<li>one</li>\n    <li>two</li>\n\n    {b}", "<ul>\n    <li>one</li>\n    <li>two</li>\n\n    {b}\n  </ul>"])
        #expect(try steps("let a: Map<string, num|ber>;").prefix(3) == ["number", "string, number", "<string, number>"])
        #expect(try steps("switch (a) {\n  case 1:\n    go();\n    st|op();\n}").prefix(5) == ["stop", "stop()", "stop();", "go();\n    stop();", "case 1:\n    go();\n    stop();"])
        #expect(try steps(".a {\n  margin: 0 au|to;\n}", .css).prefix(3) == ["auto", "0 auto", "margin: 0 auto;"])
        #expect(try steps("const f = () => {|};").first == "{}")
    }

    /// Where the caret is after a step to the next change.
    @Test func fromTheEdgesOfALine() throws {
        let line = "f(() => {\n@  one();@\n  two();\n\n  three();\n});"
        for place in [0, 1] {
            let parts = line.split(separator: "@", omittingEmptySubsequences: false), marked = place == 0 ? parts[0] + "|" + parts[1] + parts[2] : parts[0] + parts[1] + "|" + parts[2]
            #expect(try steps(String(marked)).prefix(4) == ["one();", "one();\n  two();", "one();\n  two();\n\n  three();", "{\n  one();\n  two();\n\n  three();\n}"])
        }
    }

    @Test func linesThatAreIndented() throws {
        let found = try steps("on:\n  push:\n    branches: [main, \"rel|ease\"]\n  other: 1\n\njobs:\n  a: 1", nil)
        #expect(found == ["release", "\"release\"", "main, \"release\"", "[main, \"release\"]", "branches: [main, \"release\"]", "push:\n    branches: [main, \"release\"]", "push:\n    branches: [main, \"release\"]\n  other: 1",
                          "on:\n  push:\n    branches: [main, \"release\"]\n  other: 1", "on:\n  push:\n    branches: [main, \"release\"]\n  other: 1\n\njobs:\n  a: 1"])
        #expect(try steps("it's o|ne that's", nil) == ["one", "it's one that's"])
    }

    @Test func namesAndValuesOfSettings() throws {
        func env(_ text: String) throws -> [String] { try steps(text, nil, kind: .environment) }
        let address = "https://shop.example.com:3002/a"
        #expect(try env("A=1\nLOGIN_URL=https://shop.exa|mple.com:3002/a\nB=2").prefix(4) == ["example", address, "LOGIN_URL=\(address)", "A=1\nLOGIN_URL=\(address)\nB=2"])
        #expect(try env("LOG|IN_URL=\(address)").prefix(2) == ["LOGIN_URL", "LOGIN_URL=\(address)"])
        #expect(try env("LOGIN_URL=https:|//a.b/") == ["https://a.b/", "LOGIN_URL=https://a.b/"])
        #expect(try env("LOGIN_URL=https://a.b/|").prefix(2) == ["https://a.b/", "LOGIN_URL=https://a.b/"])
        #expect(try env("export SHOP = Coffee and c|akes  # for now").prefix(3) == ["cakes", "Coffee and cakes", "export SHOP = Coffee and cakes  # for now"])
        #expect(try env("SHOP=\"Coffee and c|akes\"").prefix(4) == ["cakes", "Coffee and cakes", "\"Coffee and cakes\"", "SHOP=\"Coffee and cakes\""])
        #expect(try env("KEY=ab|c==").prefix(3) == ["abc", "abc==", "KEY=abc=="])
        #expect(try env("# to do: a|sk") == ["ask", "# to do: ask"])
        // Also where such a line stands in another file.
        #expect(try steps("run:\n  - URL=https://a.exa|mple/b next", nil).prefix(4) == ["example", "https://a.example/b", "URL=https://a.example/b", "- URL=https://a.example/b next"])
        #expect(try steps("see https://a.b/c?d=e|f", nil).prefix(2) == ["ef", "https://a.b/c?d=ef"])
    }

    @Test func textWithoutASyntax() throws {
        #expect(try steps("first line\nsecond o|ne\nthird", nil) == ["one", "second one", "first line\nsecond one\nthird"])
        #expect(try steps("|", nil).isEmpty)
        #expect(try steps("a\n  |\nb", nil) == ["  ", "a\n  \nb"])
    }
}
