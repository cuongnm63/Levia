import Foundation

/// What `LineColors` colors by its words, comments and strings alone.
public enum CodeLanguage: String, CaseIterable, Sendable {
    case swift, java, kotlin, go, rust, c, csharp, php, python, ruby, dart, scala, groovy, sql, lua, haskell, elixir, r, perl, powershell, zig, julia
    case solidity, graphql, protobuf, prisma, terraform, toml, dockerfile, javascript, configuration, plain

    var rules: CodeRules { CodeRules.all[self]! }
}

struct CodeRules: Sendable {
    /// `open` up to `close`. The code inside `fill` keeps its own colors.
    struct Text: Sendable {
        let open: [UInt16], close: [UInt16], fill: [UInt16]?
        let escapes: Bool, isLong: Bool, hasVariables: Bool

        init(_ open: String, _ close: String? = nil, fill: String? = nil, escapes: Bool = true, long: Bool = false, variables: Bool = false) {
            (self.open, self.close, self.fill) = (Array(open.utf16), Array((close ?? open).utf16), fill.map { Array($0.utf16) })
            (self.escapes, isLong, hasVariables) = (escapes, long, variables)
        }
    }

    struct Block: Sendable {
        let open: [UInt16], close: [UInt16]

        init(_ open: String, _ close: String) { (self.open, self.close) = (Array(open.utf16), Array(close.utf16)) }
    }

    enum Capitals: Sendable { case none, types, typesOrCalls }

    private(set) var words: [String: TokenKind] = [:]
    /// A name follows that is defined, or that is a type.
    private(set) var naming: [String: TokenKind] = [:]
    private(set) var comments: [[UInt16]], blocks: [Block], texts: [Text]
    /// By the ASCII letter that a comment or a string can begin with.
    private(set) var begins = [Bool](repeating: false, count: 128)
    var nests = false, ignoresCase = false, capitals = Capitals.types
    /// Letters before a string that belong to it.
    var prefixes: Set<String> = []
    /// `'a'`, and `'a` as a name.
    var hasCharacters = false, hasLifetimes = false
    /// What `@name` is.
    var at: TokenKind?
    /// `#if`, `#[…]`, `$name`, `:name` and a comment only after a space.
    var hasDirectives = false, hasBrackets = false, hasVariables = false, hasSymbols = false, spacesComments = false
    /// In names, `$` and `-`.
    var hasDollarNames = false, hasDashes = false
    /// The mark after the name of a value.
    var keys: Unicode.Scalar?
    var hasSections = false
    var heredocs: [[UInt16]] = []

    init(_ comments: [String], _ blocks: [Block] = [], _ texts: [Text], keywords: String = "", constants: String = "", types: String = "", functions: String = "", kinds: String = "",
         _ more: (inout CodeRules) -> Void = { _ in }) {
        (self.comments, self.blocks, self.texts) = (comments.map { Array($0.utf16) }, blocks, texts)
        for (list, kind) in [(types, TokenKind.type), (constants, .constant), (keywords, .keyword), (functions, .keyword), (kinds, .keyword)] {
            for word in list.split(separator: " ") { words[String(word)] = kind }
        }
        for word in functions.split(separator: " ") { naming[String(word)] = .function }
        for word in kinds.split(separator: " ") { naming[String(word)] = .type }
        for first in (self.comments + blocks.map(\.open) + texts.map(\.open)).compactMap(\.first) { begins[Int(first)] = true }
        more(&self)
    }

    /// As `//` or `--`.
    var comment: String? { comments.first.map { String(decoding: $0, as: UTF16.self) } }

    private static let slashed = [Block("/*", "*/")]

    static let all: [CodeLanguage: CodeRules] = Dictionary(uniqueKeysWithValues: CodeLanguage.allCases.map { ($0, rules(of: $0)) })

    private static func rules(of language: CodeLanguage) -> CodeRules {
        switch language {
        case .swift:
            CodeRules(["//"], slashed, [Text("#\"\"\"", "\"\"\"#", escapes: false, long: true), Text("\"\"\"", fill: "\\(", long: true), Text("#\"", "\"#", escapes: false), Text("\"", fill: "\\(")],
                      keywords: "actor any as associatedtype async await borrowing break case catch consuming continue convenience defer deinit default didSet do dynamic else fallthrough fileprivate final for get guard if import in indirect infix init inout internal is isolated lazy let mutating nonisolated nonmutating open operator optional override package postfix precedencegroup prefix private public repeat required rethrows return self Self sending set some static subscript super switch throw throws try unowned var weak where while willSet",
                      constants: "true false nil", functions: "func macro", kinds: "class struct enum protocol extension typealias") { $0.nests = true; $0.at = .attribute; $0.hasDirectives = true }
        case .java:
            CodeRules(["//"], slashed, [Text("\"\"\"", long: true), Text("\"")],
                      keywords: "abstract assert break case catch continue default do else exports final finally for goto if implements import instanceof module native non-sealed open opens package permits private protected provides public requires return sealed static strictfp super switch synchronized this throw throws to transient transitive try uses var volatile while with yield",
                      constants: "true false null", types: "boolean byte char double float int long short void", kinds: "class interface enum record extends new") { $0.hasCharacters = true; $0.at = .attribute }
        case .kotlin:
            CodeRules(["//"], slashed, [Text("\"\"\"", fill: "${", escapes: false, long: true, variables: true), Text("\"", fill: "${", variables: true)],
                      keywords: "abstract actual annotation as break by catch companion const constructor continue crossinline data do else expect external final finally for get if import in infix init inline inner internal is it lateinit noinline open operator out override package private protected public reified return sealed set super suspend tailrec this throw try val value var vararg when where while",
                      constants: "true false null", functions: "fun", kinds: "class interface object typealias enum") { $0.nests = true; $0.hasCharacters = true; $0.at = .attribute }
        case .go:
            CodeRules(["//"], slashed, [Text("`", escapes: false, long: true), Text("\"")],
                      keywords: "break case chan const continue default defer else exclude fallthrough for go goto if import interface map module package range replace require retract return select struct switch toolchain var",
                      constants: "true false nil iota", types: "any bool byte comparable complex64 complex128 error float32 float64 int int8 int16 int32 int64 rune string uint uint8 uint16 uint32 uint64 uintptr", functions: "func", kinds: "type") {
                $0.hasCharacters = true; $0.capitals = .none
            }
        case .rust:
            CodeRules(["//"], slashed, [Text("r##\"", "\"##", escapes: false, long: true), Text("r#\"", "\"#", escapes: false, long: true), Text("r\"", "\"", escapes: false, long: true), Text("\"", long: true)],
                      keywords: "as async await break const continue crate default dyn else extern for if in let loop match move mut pub ref return self Self static super unsafe use where while yield",
                      constants: "true false", types: "bool char f32 f64 i8 i16 i32 i64 i128 isize str u8 u16 u32 u64 u128 usize", functions: "fn", kinds: "struct enum trait type impl mod union") {
                $0.nests = true; $0.hasCharacters = true; $0.hasLifetimes = true; $0.hasBrackets = true; $0.prefixes = ["b", "c", "br"]
            }
        case .c:
            CodeRules(["//"], slashed, [Text("R\"(", ")\"", escapes: false, long: true), Text("@\""), Text("\"")],
                      keywords: "alignas alignof asm auto break case catch co_await co_return co_yield concept const consteval constexpr constinit const_cast continue decltype default delete do dynamic_cast else explicit export extern final for friend goto if in inline mutable new noexcept operator out override private protected public register reinterpret_cast requires restrict return self sizeof static static_assert static_cast super switch template this thread_local throw try typedef typeid typename using varying uniform virtual volatile while",
                      constants: "true false NULL nullptr nil YES NO", types: "BOOL bool char char8_t char16_t char32_t double float id instancetype int int8_t int16_t int32_t int64_t long ptrdiff_t short signed size_t ssize_t uint8_t uint16_t uint32_t uint64_t unsigned void wchar_t vec2 vec3 vec4 mat2 mat3 mat4",
                      kinds: "class struct enum union namespace") { $0.hasCharacters = true; $0.at = .keyword; $0.hasDirectives = true; $0.prefixes = ["L", "u", "U", "u8"] }
        case .csharp:
            CodeRules(["//"], slashed, [Text("$\"\"\"", "\"\"\"", fill: "{", escapes: false, long: true), Text("\"\"\"", escapes: false, long: true), Text("$@\"", "\"", fill: "{", escapes: false, long: true),
                                        Text("@$\"", "\"", fill: "{", escapes: false, long: true), Text("@\"", "\"", escapes: false, long: true), Text("$\"", "\"", fill: "{"), Text("\"")],
                      keywords: "abstract add and as async await base break case catch checked const continue default delegate do else event explicit extern file finally fixed for foreach from get global goto group if implicit in init internal into is join let lock nameof not on operator or orderby out override params partial private protected public readonly ref remove required return sealed select set sizeof stackalloc static switch this throw try typeof unchecked unsafe using value var virtual volatile when where while with yield",
                      constants: "true false null", types: "bool byte char decimal double dynamic float int long nint nuint object sbyte short string uint ulong ushort void", kinds: "class struct interface enum record namespace new") {
                $0.hasCharacters = true; $0.hasDirectives = true; $0.capitals = .typesOrCalls
            }
        case .php:
            CodeRules(["//", "#"], slashed, [Text("\"", fill: "{$", long: true, variables: true), Text("'", long: true)],
                      keywords: "abstract and array as break callable case catch clone const continue declare default die do echo else elseif empty enddeclare endfor endforeach endif endswitch endwhile exit final finally for foreach global goto if include include_once insteadof isset list match or parent print private protected public readonly require require_once return self static switch throw try unset use var while xor yield",
                      constants: "true false null TRUE FALSE NULL", types: "bool float int iterable mixed never object string void", functions: "function fn", kinds: "class interface trait enum namespace extends implements instanceof new") {
                $0.hasBrackets = true; $0.hasVariables = true; $0.heredocs = [Array("<<<".utf16)]
            }
        case .python:
            CodeRules(["#"], [], [Text("\"\"\"", long: true), Text("'''", long: true), Text("\""), Text("'")],
                      keywords: "and as assert async await break case continue del elif else except finally for from global if import in is lambda match nonlocal not or pass raise return self cls try while with yield",
                      constants: "True False None Ellipsis NotImplemented", types: "bool bytes complex dict float frozenset int list object set str tuple", functions: "def", kinds: "class type") {
                $0.at = .attribute; $0.prefixes = ["r", "b", "u", "f", "t", "R", "B", "U", "F", "rb", "br", "Rb", "bR", "fr", "rf", "RB", "BR"]
            }
        case .ruby:
            CodeRules(["#"], [Block("=begin", "=end")], [Text("\"", fill: "#{"), Text("'"), Text("`", fill: "#{")],
                      keywords: "alias and attr_accessor attr_reader attr_writer begin break case do else elsif end ensure extend for if in include next not or prepend private protected public raise redo require require_relative rescue retry return self super then undef unless until when while yield __FILE__ __method__ lambda proc",
                      constants: "true false nil", functions: "def", kinds: "class module") { $0.at = .property; $0.hasVariables = true; $0.hasSymbols = true; $0.keys = ":"; $0.heredocs = [Array("<<~".utf16), Array("<<-".utf16)] }
        case .dart:
            CodeRules(["//"], slashed, [Text("\"\"\"", fill: "${", long: true, variables: true), Text("'''", fill: "${", long: true, variables: true), Text("\"", fill: "${", variables: true), Text("'", fill: "${", variables: true)],
                      keywords: "abstract as assert async await base break case catch const continue covariant default deferred do else export external factory final finally for get hide if import in interface is late library native of on operator part required rethrow return sealed set show static super switch sync this throw try var when while with yield",
                      constants: "true false null", types: "bool double dynamic int num void", kinds: "class enum extension mixin typedef extends implements new") { $0.nests = true; $0.at = .attribute; $0.prefixes = ["r"] }
        case .scala:
            CodeRules(["//"], slashed, [Text("\"\"\"", fill: "${", escapes: false, long: true), Text("\"", fill: "${")],
                      keywords: "abstract as case catch derives do else end export extension final finally for forSome given if implicit import infix inline lazy match open opaque override package private protected return sealed super then this throw transparent try using val var while with yield",
                      constants: "true false null", functions: "def", kinds: "class trait object enum type extends new") { $0.nests = true; $0.hasCharacters = true; $0.at = .attribute; $0.prefixes = ["s", "f", "raw"] }
        case .groovy:
            CodeRules(["//"], slashed, [Text("\"\"\"", fill: "${", long: true, variables: true), Text("'''", long: true), Text("\"", fill: "${", variables: true), Text("'")],
                      keywords: "abstract as assert break case catch const continue def default do else final finally for goto if implements import in instanceof native package private protected public return static super switch synchronized this throw throws trait try var volatile while",
                      constants: "true false null", types: "boolean byte char double float int long short void", kinds: "class interface enum extends new") { $0.at = .attribute }
        case .sql:
            CodeRules(["--"], slashed, [Text("$$", escapes: false, long: true), Text("'", escapes: false, long: true)],
                      keywords: "add after all alter always and any as asc authorization auto_increment before begin between by call cascade case cast check collate column commit concurrently conflict constraint create cross cube current_date current_time current_timestamp cursor database declare default deferrable delete desc distinct do domain drop each else elsif end enum escape except exec execute exists explain extension fetch filter first following for foreign full function generated grant group grouping having identity if ilike in increment index inner insert instead intersect interval is isnull key language last lateral left like limit lock loop materialized merge minvalue natural next no not nothing notnull nulls of off offset on only or order outer over partition policy preceding primary privileges procedure raise range recursive references release rename replace restrict return returning returns revoke right role rollback rollup row rows savepoint schema security select sequence serializable set show similar some start temp temporary then to transaction trigger truncate type unbounded union unique unlogged until use using vacuum values when where while window with without work zone",
                      constants: "true false null", types: "array bigint bigserial binary bit blob bool boolean bytea char character cidr date datetime decimal double float inet int int2 int4 int8 integer json jsonb longtext mediumtext money nchar numeric nvarchar precision real serial smallint text time timestamp timestamptz tinyint tsvector uuid varbinary varchar varying xml",
                      kinds: "table view from join into update") { $0.ignoresCase = true; $0.capitals = .none; $0.at = .property }
        case .lua:
            CodeRules(["--"], [Block("--[[", "]]"), Block("--[=[", "]=]")], [Text("[[", "]]", escapes: false, long: true), Text("[=[", "]=]", escapes: false, long: true), Text("\""), Text("'")],
                      keywords: "and break do else elseif end for goto if in local not or repeat return self then until while", constants: "true false nil", functions: "function")
        case .haskell:
            CodeRules(["--"], [Block("{-", "-}")], [Text("\"")],
                      keywords: "as case class data default deriving do else family forall foreign hiding if import in infix infixl infixr instance let module newtype of otherwise pattern qualified then type where") { $0.nests = true; $0.hasCharacters = true }
        case .elixir:
            CodeRules(["#"], [], [Text("\"\"\"", fill: "#{", long: true), Text("'''", long: true), Text("\"", fill: "#{"), Text("'")],
                      keywords: "after alias and case catch cond do else end fn for if import in not or quote raise receive require rescue try unless unquote use when with",
                      constants: "true false nil", functions: "def defp defmacro defmacrop defguard defdelegate", kinds: "defmodule defprotocol defimpl defstruct defexception") { $0.at = .attribute; $0.hasSymbols = true; $0.keys = ":" }
        case .r:
            CodeRules(["#"], [], [Text("\""), Text("'")], keywords: "break else for function if in library next repeat require return source while", constants: "TRUE FALSE NULL NA NaN Inf") { $0.capitals = .none }
        case .perl:
            CodeRules(["#"], [Block("=pod", "=cut"), Block("=head", "=cut")], [Text("\"", variables: true), Text("'")],
                      keywords: "and bless defined delete die do each else elsif eq eval exists foreach for ge given goto grep gt if join keys last le local lt map my ne next no not or our print push qw redo ref require return say scalar shift sort split state undef unless unshift until use values wantarray warn when while xor",
                      functions: "sub", kinds: "package") { $0.hasVariables = true; $0.at = .property }
        case .powershell:
            CodeRules(["#"], [Block("<#", "#>")], [Text("@\"", "\"@", escapes: false, long: true, variables: true), Text("@'", "'@", escapes: false, long: true), Text("\"", fill: "$(", escapes: false, variables: true), Text("'", escapes: false)],
                      keywords: "begin break catch continue data do dynamicparam else elseif end exit finally for foreach from hidden if in param process return static switch throw trap try until using while",
                      types: "bool datetime hashtable int object string", functions: "function filter", kinds: "class enum") { $0.ignoresCase = true; $0.capitals = .none; $0.hasVariables = true; $0.hasDashes = true }
        case .zig:
            CodeRules(["//"], [], [Text("\"")],
                      keywords: "align allowzero and anyframe asm async await break callconv catch comptime const continue defer else enum errdefer error export extern for if inline linksection noalias noinline nosuspend opaque or orelse packed pub resume return struct suspend switch test threadlocal try union unreachable usingnamespace var volatile while",
                      constants: "true false null undefined", types: "anyerror anyopaque anytype bool comptime_float comptime_int f16 f32 f64 f128 i8 i16 i32 i64 i128 isize noreturn type u8 u16 u32 u64 u128 usize void", functions: "fn") { $0.hasCharacters = true; $0.at = .function }
        case .julia:
            CodeRules(["#"], [Block("#=", "=#")], [Text("\"\"\"", fill: "$(", long: true, variables: true), Text("\"", fill: "$(", variables: true)],
                      keywords: "baremodule begin break catch const continue do else elseif end export finally for global if import in isa let local module quote return try using where while",
                      constants: "true false nothing missing", functions: "function macro", kinds: "struct type abstract primitive mutable") { $0.nests = true; $0.hasCharacters = true; $0.at = .attribute }
        case .solidity:
            CodeRules(["//"], slashed, [Text("\""), Text("'")],
                      keywords: "abstract anonymous as assembly break calldata case catch constant constructor continue default delete do else emit external fallback final for if immutable import indexed internal is let mapping memory new override payable pragma private public pure receive return returns revert solidity storage super switch this throw try unchecked using view virtual while",
                      constants: "true false", types: "address bool bytes bytes4 bytes32 int int256 string uint uint8 uint16 uint32 uint64 uint128 uint256", functions: "function modifier event error", kinds: "contract interface library struct enum type")
        case .graphql:
            CodeRules(["#"], [], [Text("\"\"\"", long: true), Text("\"")], keywords: "directive on repeatable schema extend", constants: "true false null", types: "Boolean Float ID Int String",
                      functions: "query mutation subscription fragment", kinds: "type input interface union enum scalar implements") { $0.at = .attribute; $0.hasVariables = true; $0.keys = ":" }
        case .protobuf:
            CodeRules(["//"], slashed, [Text("\""), Text("'")], keywords: "edition extend extensions import max oneof option optional package public repeated required reserved returns stream syntax to weak map",
                      constants: "true false", types: "bool bytes double fixed32 fixed64 float int32 int64 sfixed32 sfixed64 sint32 sint64 string uint32 uint64", functions: "rpc", kinds: "message enum service")
        case .prisma:
            CodeRules(["//"], [], [Text("\"")], constants: "true false null", types: "BigInt Boolean Bytes DateTime Decimal Float Int Json String", kinds: "datasource generator model enum type view") { $0.at = .attribute; $0.keys = "=" }
        case .terraform:
            CodeRules(["#", "//"], slashed, [Text("\"", fill: "${")], keywords: "check data dynamic for for_each if import in locals module moved output provider removed resource terraform variable",
                      constants: "true false null", types: "any bool list map number object set string tuple") { $0.capitals = .none; $0.keys = "="; $0.heredocs = [Array("<<-".utf16), Array("<<".utf16)] }
        case .toml:
            CodeRules(["#"], [], [Text("\"\"\"", long: true), Text("'''", escapes: false, long: true), Text("\""), Text("'", escapes: false)], constants: "true false inf nan") { $0.capitals = .none; $0.keys = "="; $0.hasSections = true }
        case .dockerfile:
            CodeRules(["#"], [], [Text("\"", variables: true), Text("'")], keywords: "FROM AS as RUN CMD LABEL MAINTAINER EXPOSE ENV ADD COPY ENTRYPOINT VOLUME USER WORKDIR ARG ONBUILD STOPSIGNAL HEALTHCHECK SHELL NONE") {
                $0.capitals = .none; $0.hasVariables = true; $0.spacesComments = true; $0.keys = "="
            }
        case .javascript:
            CodeRules(["//"], slashed, [Text("`", fill: "${", long: true), Text("\""), Text("'")],
                      keywords: "abstract as async await break case catch const continue debugger declare default delete do else export finally for from get if import in is keyof let namespace of override private protected public readonly return satisfies set static super switch this throw try typeof var void while with yield",
                      constants: "true false null undefined NaN Infinity", types: "any bigint boolean never number object string symbol unknown", functions: "function", kinds: "class interface type enum extends implements instanceof new") {
                $0.at = .attribute; $0.hasDollarNames = true
            }
        case .configuration:
            CodeRules(["#"], [], [Text("\"", variables: true), Text("'")], keywords: "if else elseif endif foreach endforeach function endfunction macro endmacro while endwhile include return server location upstream http events",
                      constants: "on off true false ON OFF TRUE FALSE") { $0.capitals = .none; $0.hasVariables = true; $0.spacesComments = true }
        case .plain:
            CodeRules(["#"], [], []) { $0.capitals = .none; $0.spacesComments = true }
        }
    }
}

extension LineColors.Kind {
    private static let endings: [String: LineColors.Kind] = {
        var found: [String: LineColors.Kind] = [:]
        func add(_ names: String, _ kind: LineColors.Kind) { for name in names.split(separator: " ") { found[String(name)] = kind } }
        let code: [(String, CodeLanguage)] = [
            ("swift", .swift), ("java", .java), ("kt kts kotlin", .kotlin), ("go golang", .go), ("rs rust", .rust), ("c h cc cpp cxx hpp hh hxx m mm ino glsl vert frag metal hlsl c++ objc objectivec objective-c", .c),
            ("cs csharp c#", .csharp), ("py pyi pyw bzl python python3", .python), ("rb rake gemspec podspec jbuilder ru ruby", .ruby), ("dart", .dart), ("scala sc sbt", .scala), ("groovy gradle", .groovy),
            ("sql psql mysql postgres postgresql sqlite plpgsql", .sql), ("lua luau", .lua), ("hs haskell", .haskell), ("ex exs elixir", .elixir), ("r", .r), ("pl pm perl", .perl), ("ps1 psm1 psd1 powershell pwsh", .powershell),
            ("zig", .zig), ("jl julia", .julia), ("sol solidity", .solidity), ("graphql gql graphqls", .graphql), ("proto protobuf", .protobuf), ("prisma", .prisma), ("tf tfvars hcl terraform", .terraform), ("toml", .toml),
            ("dockerfile docker containerfile", .dockerfile), ("conf cmake nginx", .configuration),
        ]
        for (names, language) in code { add(names, .code(language)) }
        add("html htm xhtml xml svg plist xsl xslt xsd storyboard xib csproj props targets vue svelte astro ejs erb hbs handlebars", .markup)
        add("php phtml", .template)
        add("less sass styl stylus", .styles)
        add("ini properties editorconfig cfg", .settings)
        add("md mdx markdown", .markdown)
        add("mk make makefile", .make)
        add("fish ksh", .shell)
        return found
    }()

    private static let names: [String: LineColors.Kind] = [
        "dockerfile": .code(.dockerfile), "containerfile": .code(.dockerfile), "makefile": .make, "gnumakefile": .make, "jenkinsfile": .code(.groovy),
        "gemfile": .code(.ruby), "rakefile": .code(.ruby), "podfile": .code(.ruby), "fastfile": .code(.ruby), "appfile": .code(.ruby), "brewfile": .code(.ruby), "vagrantfile": .code(.ruby),
        "cargo.lock": .code(.toml), "poetry.lock": .code(.toml), "uv.lock": .code(.toml), "pipfile": .code(.toml), "go.mod": .code(.go), "cmakelists.txt": .code(.configuration),
        "requirements.txt": .code(.plain), "codeowners": .code(.plain), ".gitattributes": .code(.plain), "robots.txt": .settings, ".npmrc": .settings, ".gitconfig": .settings, ".gitmodules": .settings, ".yarnrc": .settings,
    ]

    /// A name in lowercase.
    init?(name: String) {
        let ending = (name as NSString).pathExtension
        if let kind = Self.names[name] ?? Self.endings[ending] { self = kind; return }
        // `.editorconfig` alone has no extension.
        if name == ".editorconfig" { self = .settings; return }
        if name.hasPrefix("dockerfile.") { self = .code(.dockerfile); return }
        if name.hasPrefix("."), name.hasSuffix("ignore") { self = .code(.plain); return }
        return nil
    }

    init?(word: String) {
        guard let kind = Self.endings[word] else { return nil }
        self = kind == .template ? .code(.php) : kind
    }

    /// What runs a file that has no extension.
    init?(program line: Substring) {
        guard line.hasPrefix("#!") else { return nil }
        let words = line.split { $0 == "/" || $0.isWhitespace }.map { $0.prefix { $0.isLetter } }
        for (name, kind) in [("python", Self.code(.python)), ("node", .code(.javascript)), ("deno", .code(.javascript)), ("bun", .code(.javascript)), ("ruby", .code(.ruby)), ("perl", .code(.perl)),
                             ("php", .template), ("lua", .code(.lua)), ("Rscript", .code(.r)), ("elixir", .code(.elixir)), ("groovy", .code(.groovy)), ("swift", .code(.swift)), ("fish", .shell)] where words.contains(where: { $0 == name }) {
            self = kind
            return
        }
        return nil
    }
}
