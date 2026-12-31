import Foundation

/// A place that a `CodeLink` leads to.
public struct CodePlace: Equatable, Sendable {
    public let path: String
    /// From 1; nil for the file as a whole.
    public let line: Int?
    public let text: String
}

public enum CodeTarget: Equatable, Sendable {
    /// More than one when only the name says what it could be; none for an environment variable that no file sets.
    case places([CodePlace])
    /// It comes from a package without a file here, such as `node:fs` without its types.
    case package(String)
    case nothing
}

/// Follows names from file to file.
private struct LinkFollower {
    let client: GitClient
    var modules: ModuleResolver
    var trees: [String: SyntaxTree] = [:]
    /// Files can pass a name on in a circle.
    var visited: Set<String> = []
    /// Where the first owner in a package is, and what its types are called: another file there can have the member.
    var owner: (path: String, line: Int?)?
    var ownerNames: Set<String> = []
    /// The first name that was looked for in a file of a package.
    var missing: (name: String, path: String)?

    init(_ client: GitClient, tree: SyntaxTree, path: String) {
        self.client = client
        modules = ModuleResolver(root: client.layout.root)
        trees[path] = tree
    }

    mutating func tree(_ path: String) -> SyntaxTree? {
        if let known = trees[path] { return known }
        guard let language = Language(path: path), [.javascript, .typescript, .tsx].contains(language), let text = text(path) else { return nil }
        trees[path] = SyntaxTree(text, language: language)
        return trees[path]
    }

    private func text(_ path: String) -> TextLines? {
        guard case .text(let text)? = try? FileContent.load(client.layout.root.appendingPathComponent(path)) else { return nil }
        return text
    }

    enum Found {
        case place(path: String, line: Int, byte: Int)
        /// `isWhole`: that is what was asked for, with all that it exports, not just the best there is.
        case file(String, isWhole: Bool)
        case package(String)
    }

    mutating func file(_ module: String, from path: String) async throws -> ModuleResolver.Target? {
        if let found = modules.resolve(module, from: path) { return found }
        guard !ModuleResolver.isInstalled(path) else { return nil }
        return try await client.file(endingLike: module, from: path).map { .file($0) }
    }

    mutating func follow(_ binding: CodeBinding, in path: String) async throws -> Found? {
        try Task.checkCancellation()
        switch binding {
        case .local(let line, let byte): return .place(path: path, line: line, byte: byte)
        case .module(let module):
            switch try await file(module, from: path) {
            case .file(let file): return .file(file, isWhole: true)
            case .package(let name): return .package(name)
            case nil: return nil
            }
        case .imported(let module, let name):
            switch try await file(module, from: path) {
            case .file(let file): return try await export(name, of: file)
            case .package(let name): return .package(name)
            case nil: return nil
            }
        }
    }

    private mutating func export(_ name: String, of path: String) async throws -> Found? {
        guard visited.insert(path + "\0" + name).inserted else { return nil }
        if name != "default", ModuleResolver.isInstalled(path) { missing = missing ?? (name, path) }
        guard let tree = tree(path) else { return .file(path, isWhole: name == "default") }
        let export = tree.export(name)
        if let binding = export.binding { return try await follow(binding, in: path) ?? .file(path, isWhole: false) }
        var package: Found?
        for other in export.others {
            switch try await follow(.imported(module: other, name: name), in: path) {
            case .package(let name)?: package = package ?? .package(name)
            case .file(_, isWhole: false)?, nil: continue
            case let found?: return found
            }
        }
        if let whole = export.whole, let found = try await member(name, of: follow(whole, in: path)) { return found }
        // A package that Node.js requires has no default, and gets all of it for one.
        return package ?? .file(path, isWhole: name == "default" && ModuleResolver.isInstalled(path))
    }

    mutating func member(_ name: String, of owner: CodeBinding, via names: [String], in path: String) async throws -> Found? {
        var found = try await follow(owner, in: path)
        for name in names + [name] { found = try await member(name, of: found) }
        return found
    }

    private mutating func member(_ name: String, of owner: Found?) async throws -> Found? {
        switch owner {
        case .package(let package)?: return .package(package)
        case .place(let file, let line, let byte)?:
            guard let tree = tree(file) else { return nil }
            if let binding = tree.member(name, ofNameAt: byte) { return try await follow(binding, in: file) }
            guard ModuleResolver.isInstalled(file), visited.insert("\(file)\0\(byte)\0\(name)").inserted else { return nil }
            self.owner = self.owner ?? (file, line)
            // `exports = module.exports = create; exports.Router = Router`
            if !ModuleResolver.isDeclaration(file), let binding = tree.export(name).binding { return try await follow(binding, in: file) }
            for base in tree.bases(ofNameAt: byte) {
                let found: Found?
                switch base {
                case .binding(let binding): found = try await follow(binding, in: file)
                case .member(let type, let owner?, let via):
                    ownerNames.insert(type)
                    found = try await member(type, of: owner, via: via, in: file)
                default: continue
                }
                if let found = try await member(name, of: found) { return found }
            }
            return nil
        case .file(let file, let isWhole)?:
            if ModuleResolver.isInstalled(file) { self.owner = self.owner ?? (file, nil) }
            if tree(file) != nil {
                guard isWhole else { return nil }
                let found = try await export(name, of: file)
                if case .file(_, isWhole: false)? = found { return nil }
                return found
            }
            // A class of a style sheet.
            guard [.css, .scss].contains(Language(path: file)), let text = text(file),
                  let pattern = try? Regex("\\." + NSRegularExpression.escapedPattern(for: name) + "(?![\\w-])") else { return nil }
            return (0..<text.count).first { text[$0].contains(pattern) }.map { .place(path: file, line: $0, byte: 0) }
        case nil: return nil
        }
    }

    func place(_ path: String, line: Int) -> CodePlace {
        let text = trees[path]?.text
        return CodePlace(path: path, line: line + 1, text: text.map { line < $0.count ? String($0[line].drop { $0.isWhitespace }.prefix(160)) : "" } ?? "")
    }

    // MARK: The other files of a package

    private static let fileLimit = 5_000, treeLimit = 40, placeLimit = 60

    /// By name alone, in the package that the file at `path` belongs to: many add to a type from several files.
    mutating func search(_ name: String, isMember: Bool, inPackageOf path: String) throws -> [CodePlace] {
        guard let folder = ModuleResolver.packageFolder(of: path) else { return [] }
        let wantsTypes = ModuleResolver.isDeclaration(path), root = client.layout.root
        guard let files = FileManager.default.enumerator(atPath: root.appendingPathComponent(folder).path) else { return [] }
        var paths: [String] = []
        for case let file as String in files {
            if file.hasSuffix("node_modules") { files.skipDescendants() }
            let isWanted = wantsTypes ? ModuleResolver.isDeclaration(file) : [".js", ".mjs", ".cjs", ".ts"].contains { file.hasSuffix($0) } && !file.contains(".min.") && !file.contains("production")
            if isWanted { paths.append(folder + "/" + file) }
            if paths.count == Self.fileLimit { break }
        }
        // A package can have all of it twice, as `es` and `lib`.
        let inside = path.dropFirst(folder.count + 1)
        if let top = inside.firstIndex(of: "/"), case let own = paths.filter({ $0.hasPrefix(folder + "/" + inside[...top]) }), !own.isEmpty { paths = own }
        func depth(_ file: String) -> Int { file == path ? 0 : file.utf8.count { $0 == UInt8(ascii: "/") } }
        paths.sort { (depth($0), $0) < (depth($1), $1) }

        let key = Data(name.utf8)
        var trees: [(path: String, tree: SyntaxTree)] = []
        for file in paths where trees.count < Self.treeLimit {
            try Task.checkCancellation()
            guard let data = try? Data(contentsOf: root.appendingPathComponent(file), options: .mappedIfSafe), data.range(of: key) != nil, let tree = tree(file) else { continue }
            trees.append((file, tree))
        }
        func places(isMember: Bool) -> [(place: CodePlace, owner: String?)] {
            trees.flatMap { file, tree in tree.declarations(of: name, isMember: isMember).map { (place(file, line: $0.line), $0.owner) } }
        }
        var found = places(isMember: isMember)
        if found.isEmpty { found = places(isMember: !isMember) }
        let own = found.filter { $0.owner.map(ownerNames.contains) == true }
        return (own.isEmpty ? found : own).prefix(Self.placeLimit).map(\.place)
    }
}

extension GitClient {
    /// Where a name is defined, or the file that an import means. `tree` is the file at `path`, which the link is in.
    @concurrent public func target(of link: CodeLink, in tree: SyntaxTree, path: String) async throws -> CodeTarget {
        var follower = LinkFollower(self, tree: tree, path: path)
        var found: LinkFollower.Found?
        switch link.reference {
        case .binding(let binding):
            found = try await follower.follow(binding, in: path)
            if case .file(_, isWhole: false)? = found, let (name, file) = follower.missing {
                let places = try follower.search(name, isMember: false, inPackageOf: file)
                if !places.isEmpty { return .places(places) }
            }
        case .environment(let name): return .places(EnvironmentFiles.places(of: name, from: path, in: layout.root))
        case .member(let name, let owner, let via):
            if let owner { found = try await follower.member(name, of: owner, via: via, in: path) }
            if found == nil, let owner = follower.owner {
                let places = try follower.search(name, isMember: true, inPackageOf: owner.path)
                return .places(places.isEmpty ? [owner.line.map { follower.place(owner.path, line: $0) } ?? CodePlace(path: owner.path, line: nil, text: "")] : places)
            }
            if found == nil, ModuleResolver.isInstalled(path) {
                let places = try follower.search(name, isMember: true, inPackageOf: path)
                return places.isEmpty ? .nothing : .places(places)
            }
            if found == nil { return try await members(named: name) }
        }
        return switch found {
        case .place(let path, let line, _): .places([follower.place(path, line: line)])
        case .file(let path, _): .places([CodePlace(path: path, line: nil, text: "")])
        case .package(let name): .package(name)
        case nil: .nothing
        }
    }

    /// Methods of any class or object: what a value is an instance of is not known here.
    private func members(named name: String) async throws -> CodeTarget {
        var places: [CodePlace] = []
        guard !name.hasPrefix("#") else { return .nothing }
        for file in try await scriptFiles(containing: [name]).prefix(Self.usageFileLimit) {
            try Task.checkCancellation()
            guard let language = Language(path: file), case .text(let text)? = try? FileContent.load(layout.root.appendingPathComponent(file)),
                  let tree = SyntaxTree(text, language: language) else { continue }
            let lines = Set(tree.outline.definitions.filter { $0.isMember && $0.name == name }.map(\.line) + tree.functionProperties(named: name)).sorted()
            for line in lines { places.append(CodePlace(path: file, line: line + 1, text: String(text[line].drop { $0.isWhitespace }.prefix(160)))) }
        }
        return places.isEmpty ? .nothing : .places(places)
    }

    /// For an alias that only a bundler's settings explain, such as `@/utils/format`: what follows it is the end of a path.
    /// Of several files it is the one nearest to `path`.
    func file(endingLike module: String, from path: String) async throws -> String? {
        let parts = module.split(separator: "/").map(String.init)
        guard parts.count > 1, !module.hasPrefix("."), !module.hasPrefix("node:"), !parts.contains("..") else { return nil }
        var endings = [parts.joined(separator: "/")]
        // Without such a sign the first part is the name of a package.
        if let sign = parts[0].first, "@~#$".contains(sign) {
            if parts[0].count > 1 { endings.append(String(endings[0].dropFirst())) }
            endings.append(parts.dropFirst().joined(separator: "/"))
        }
        let patterns = endings.flatMap { ending -> [String] in
            let escaped = ending.replacing(/[\\*?\[\]]/) { "\\" + $0.output }
            return [":(top,glob)**/\(escaped)", ":(top,glob)**/\(escaped).*", ":(top,glob)**/\(escaped)/index.*"]
        }
        let output = try await run(["ls-files", "-z", "--cached", "--others", "--exclude-standard", "--deduplicate", "--"] + patterns)
        let files = Self.splitFields(output).filter { FileManager.default.fileExists(atPath: layout.root.appendingPathComponent($0).path) }
        func stem(_ file: String) -> String {
            for ending in ModuleResolver.endings where file.hasSuffix(ending) { return String(file.dropLast(ending.count)) }
            return file
        }
        func distance(_ file: String) -> Int {
            let (a, b) = (file.split(separator: "/"), path.split(separator: "/"))
            return a.count + b.count - 2 * zip(a, b).prefix { $0 == $1 }.count
        }
        for ending in endings {
            let found = files.filter { file in
                [file, stem(file)].contains { $0 == ending || $0.hasSuffix("/" + ending) || $0 == ending + "/index" || $0.hasSuffix("/" + ending + "/index") }
            }
            if let nearest = found.min(by: { (distance($0), $0) < (distance($1), $1) }) { return nearest }
        }
        return nil
    }
}
