import Foundation

/// Finds the file that `import … from '<module>'` means, as TypeScript and bundlers do.
struct ModuleResolver {
    enum Target: Equatable {
        /// Relative to the repository.
        case file(String)
        /// From outside the project, without a file of it here.
        case package(String)
    }

    static let endings = [".ts", ".tsx", ".d.ts", ".js", ".jsx", ".mts", ".cts", ".mjs", ".cjs", ".json"]
    /// `./cart.js` is written for `cart.ts`.
    private static let sources = [".js": [".ts", ".tsx", ".d.ts"], ".jsx": [".tsx"], ".mjs": [".mts"], ".cjs": [".cts"]]

    let root: URL
    private let rootPath: String
    private var configs: [String: PathConfig?] = [:]

    init(root: URL) {
        self.root = root
        rootPath = Self.canonical(root.path) ?? root.path
    }

    /// nil also for an alias that no `tsconfig.json` explains; see `GitClient.file(endingLike:from:)`.
    mutating func resolve(_ module: String, from file: String) -> Target? {
        if let found = resolvePlain(module, from: file) { return found }
        // `./icon.svg?react`
        guard let query = module.firstIndex(of: "?"), query != module.startIndex else { return nil }
        return resolvePlain(String(module[..<query]), from: file)
    }

    private mutating func resolvePlain(_ module: String, from file: String) -> Target? {
        let folder = (rootPath + "/" + file as NSString).deletingLastPathComponent
        let isInstalled = Self.isInstalled(file)
        if module.hasPrefix(".") {
            guard isInstalled else { return self.file(at: folder + "/" + module).map(Target.file) }
            return installed(folder + "/" + module, prefersTypes: Self.isDeclaration(file)).map(Target.file)
        }
        let folders = self.folders(upFrom: folder)
        if module.hasPrefix("node:") || (isInstalled && Self.ofNode.contains(module)) { return ofNode(module, in: folders) }
        for folder in folders where !isInstalled {
            guard let config = config(in: folder) else { continue }
            for path in config.targets(of: module) { if let found = self.file(at: path) { return .file(found) } }
        }
        return package(module, in: folders) ?? (Self.ofNode.contains(module) ? ofNode(module, in: folders) : nil)
    }

    static func isInstalled(_ path: String) -> Bool { path.hasPrefix("node_modules/") || path.contains("/node_modules/") }
    static func isDeclaration(_ path: String) -> Bool { [".d.ts", ".d.mts", ".d.cts"].contains { path.hasSuffix($0) } }

    /// The folder of the package that an installed file belongs to.
    static func packageFolder(of path: String) -> String? {
        guard let range = path.range(of: "node_modules/", options: .backwards) else { return nil }
        let parts = path[range.upperBound...].split(separator: "/")
        return path[..<range.upperBound] + parts.prefix(parts.first?.hasPrefix("@") == true ? 2 : 1).joined(separator: "/")
    }

    /// From `folder` up to the top of the repository.
    private func folders(upFrom folder: String) -> [String] {
        var folders: [String] = []
        var folder = folder
        while folder == rootPath || folder.hasPrefix(rootPath + "/") {
            folders.append(folder)
            folder = (folder as NSString).deletingLastPathComponent
        }
        return folders
    }

    // MARK: Files

    /// Links resolved, spelled as on the disk.
    private static func canonical(_ path: String) -> String? {
        guard let real = realpath(path, nil) else { return nil }
        defer { free(real) }
        // `realpath` leaves upper and lower case as they were written.
        return (try? URL(fileURLWithPath: String(cString: real)).resourceValues(forKeys: [.canonicalPathKey]))?.canonicalPath
    }

    private static func isFolder(_ path: String) -> Bool? {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) ? isFolder.boolValue : nil
    }

    /// With the ending or the `index` that the import leaves out; nil outside the repository.
    private func file(at path: String) -> String? {
        let path = (path as NSString).standardizingPath
        var candidates = [path]
        for (ending, sources) in Self.sources where path.hasSuffix(ending) { candidates += sources.map { path.dropLast(ending.count) + $0 } }
        candidates += Self.endings.map { path + $0 } + Self.endings.map { path + "/index" + $0 }
        guard let found = candidates.first(where: { Self.isFolder($0) == false }), let real = Self.canonical(found), real.hasPrefix(rootPath + "/") else { return nil }
        return String(real.dropFirst(rootPath.count + 1))
    }

    // MARK: Packages

    private func package(_ module: String, in folders: [String]) -> Target? {
        let parts = module.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        let count = module.hasPrefix("@") ? 2 : 1
        guard parts.count >= count, !parts.contains(""), !parts.contains("..") else { return nil }
        let name = parts.prefix(count).joined(separator: "/"), inside = parts.dropFirst(count).joined(separator: "/")
        let typesName = "@types/" + (count == 2 ? parts[0].dropFirst() + "__" + parts[1] : parts[0])
        var installed: [String] = []
        for folder in folders {
            let modules = folder + "/node_modules/"
            if let real = Self.canonical(modules + name), Self.isFolder(real) == true {
                // One of the project's own is a link to its folder.
                if real.hasPrefix(rootPath + "/"), !real.contains("/node_modules/") { return ownFile(in: real, inside).map(Target.file) }
                installed.append(modules + name)
                if let types = types(in: modules + name, inside) { return .file(types) }
            }
            if let types = types(in: modules + typesName, inside) { return .file(types) }
        }
        guard !installed.isEmpty else { return nil }
        return installed.lazy.compactMap { code(in: $0, inside) }.first.map(Target.file) ?? .package(name)
    }

    /// What Node.js brings itself is described by `@types/node`, one file for each module.
    private func ofNode(_ module: String, in folders: [String]) -> Target? {
        let name = module.hasPrefix("node:") ? String(module.dropFirst(5)) : module
        guard !name.isEmpty, !name.split(separator: "/").contains("..") else { return nil }
        return folders.lazy.compactMap { relative($0 + "/node_modules/@types/node/" + name + ".d.ts") }.first.map(Target.file) ?? .package(module)
    }

    private static let ofNode: Set<String> = [
        "assert", "assert/strict", "async_hooks", "buffer", "child_process", "cluster", "console", "constants", "crypto", "dgram", "diagnostics_channel", "dns", "dns/promises",
        "domain", "events", "fs", "fs/promises", "http", "http2", "https", "inspector", "module", "net", "os", "path", "path/posix", "path/win32", "perf_hooks", "process",
        "punycode", "querystring", "readline", "readline/promises", "repl", "stream", "stream/consumers", "stream/promises", "stream/web", "string_decoder", "timers",
        "timers/promises", "tls", "tty", "url", "util", "util/types", "v8", "vm", "wasi", "worker_threads", "zlib",
    ]

    /// Relative to the repository. What a link leads out of it to keeps the path with the link: pnpm and worktrees do that.
    private func relative(_ path: String) -> String? {
        let path = (path as NSString).standardizingPath
        guard Self.isFolder(path) == false, let real = Self.canonical(path) else { return nil }
        guard let found = [real, path].first(where: { $0.hasPrefix(rootPath + "/") }).map({ String($0.dropFirst(rootPath.count + 1)) }) else { return nil }
        return Self.isInstalled(found) ? found : nil
    }

    private func installed(_ path: String, prefersTypes: Bool) -> String? {
        let types = declaration(at: path), code = script(at: path)
        return prefersTypes ? types ?? code : code ?? types
    }

    private func script(at path: String) -> String? {
        ([path] + Self.endings.map { path + $0 } + Self.endings.map { path + "/index" + $0 }).lazy.compactMap(relative).first
    }

    /// `index.d.ts` beside `index.js`.
    private func declaration(at path: String) -> String? {
        if Self.isDeclaration(path) { return relative(path) }
        var candidates: [String] = []
        for (ending, types) in [(".js", ".d.ts"), (".jsx", ".d.ts"), (".mjs", ".d.mts"), (".cjs", ".d.cts")] where path.hasSuffix(ending) { candidates.append(path.dropLast(ending.count) + types) }
        candidates += [".d.ts", ".d.mts", ".d.cts", "/index.d.ts", "/index.d.mts"].map { path + $0 }
        if path.hasSuffix(".ts") || path.hasSuffix(".tsx") { candidates.append(path) }
        return candidates.lazy.compactMap(relative).first
    }

    private static func manifest(in folder: String) -> [String: Any] {
        (try? Data(contentsOf: URL(fileURLWithPath: folder + "/package.json"))).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any] ?? [:]
    }

    private func types(in folder: String, _ inside: String) -> String? {
        guard Self.isFolder(folder) == true else { return nil }
        let package = Self.manifest(in: folder), exported = Self.exported(inside, by: package)
        var paths = exported.filter { $0.conditions.contains { $0.hasPrefix("types") } }.map(\.path)
        if inside.isEmpty { paths += ["types", "typings"].compactMap { package[$0] as? String } }
        paths += exported.map(\.path)
        if inside.isEmpty { paths += ["module", "main"].compactMap { package[$0] as? String } + ["index"] } else { paths.append(inside) }
        if let found = paths.lazy.compactMap({ self.declaration(at: folder + "/" + $0) }).first { return found }
        return inside.isEmpty ? nil : types(in: folder + "/" + inside, "")
    }

    private func code(in folder: String, _ inside: String) -> String? {
        let package = Self.manifest(in: folder)
        var paths = Self.exported(inside, by: package).map(\.path)
        paths += inside.isEmpty ? ["module", "main"].compactMap { package[$0] as? String } + ["index"] : [inside]
        if let found = paths.lazy.compactMap({ self.script(at: folder + "/" + $0) }).first { return found }
        return inside.isEmpty || Self.isFolder(folder + "/" + inside) != true ? nil : code(in: folder + "/" + inside, "")
    }

    /// What `exports` in a `package.json` names for a path in the package, the best for reading first.
    private static func exported(_ inside: String, by package: [String: Any]) -> [(path: String, conditions: [String])] {
        guard let exports = package["exports"] else { return [] }
        let wanted = inside.isEmpty ? "." : "./" + inside
        let entries = (exports as? [String: Any]).flatMap { $0.keys.contains { $0.hasPrefix(".") } ? $0 : nil } ?? [".": exports]
        // The most exact pattern counts.
        guard let (pattern, value) = entries.filter({ PathConfig.match(wanted, $0.key) != nil }).max(by: { $0.key.count < $1.key.count }),
              let match = PathConfig.match(wanted, pattern) else { return [] }
        let order = ["types", "development", "import", "module", "default", "node", "browser", "require", "production"]
        func collect(_ value: Any, _ conditions: [String]) -> [(path: String, conditions: [String])] {
            switch value {
            case let text as String: return [(text.replacingOccurrences(of: "*", with: match), conditions)]
            case let list as [Any]: return list.flatMap { collect($0, conditions) }
            case let choices as [String: Any]:
                func rank(_ key: String) -> Int { order.firstIndex(of: key) ?? 4 }
                return choices.sorted { (rank($0.key), $0.key) < (rank($1.key), $1.key) }.flatMap { collect($0.value, conditions + [$0.key]) }
            default: return []
            }
        }
        return collect(value, [])
    }

    /// The source where there is one, not what was built from it.
    private func ownFile(in folder: String, _ inside: String) -> String? {
        let package = Self.manifest(in: folder)
        var paths: [String] = []
        if let exports = package["exports"] {
            let wanted = inside.isEmpty ? "." : "./" + inside
            let entries = (exports as? [String: Any]).flatMap { $0.keys.contains { $0.hasPrefix(".") } ? $0 : nil } ?? [".": exports]
            for (pattern, value) in entries {
                guard let match = PathConfig.match(wanted, pattern) else { continue }
                paths += Self.strings(value).map { $0.replacingOccurrences(of: "*", with: match) }
            }
        }
        if inside.isEmpty {
            paths += ["source", "types", "typings", "module", "main"].compactMap { package[$0] as? String }
            paths += ["src/index", "index"]
        } else {
            paths += [inside, "src/" + inside]
        }
        let found = paths.compactMap { file(at: folder + "/" + $0) }
        return found.first { !$0.hasSuffix(".d.ts") && !$0.contains("/dist/") && !$0.contains("/build/") && !$0.contains("/lib/") } ?? found.first
    }

    private static func strings(_ value: Any) -> [String] {
        switch value {
        case let text as String: [text]
        case let list as [Any]: list.flatMap(strings)
        case let conditions as [String: Any]: conditions.sorted { $0.key < $1.key }.flatMap { strings($0.value) }
        default: []
        }
    }

    // MARK: tsconfig.json

    private mutating func config(in folder: String) -> PathConfig? {
        if let known = configs[folder] { return known }
        let found = ["tsconfig.json", "jsconfig.json"].lazy.map { folder + "/" + $0 }.first { Self.isFolder($0) == false }
        let config = found.map { PathConfig(readingAt: $0) }
        configs[folder] = config
        return config
    }
}

/// `paths` and `baseUrl` of a `tsconfig.json`, also of those it extends or refers to.
struct PathConfig {
    private var paths: [(pattern: String, targets: [String])] = []
    private var baseURL: String?

    init(readingAt path: String) {
        var visited: Set<String> = []
        self.init(path, &visited)
    }

    private init(_ path: String, _ visited: inout Set<String>) {
        let path = (path as NSString).standardizingPath
        guard visited.insert(path).inserted, visited.count < 30, let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              // It may have comments and commas at the end.
              let json = try? JSONSerialization.jsonObject(with: data, options: .json5Allowed) as? [String: Any] else { return }
        let folder = (path as NSString).deletingLastPathComponent
        let options = json["compilerOptions"] as? [String: Any]
        baseURL = (options?["baseUrl"] as? String).map { folder + "/" + $0 }
        if let own = options?["paths"] as? [String: Any] {
            paths = own.map { pattern, targets in (pattern, (targets as? [String] ?? []).map { ($0.hasPrefix("/") ? "" : (baseURL ?? folder) + "/") + $0 }) }
        }
        let parents = (json["extends"] as? String).map { [$0] } ?? json["extends"] as? [String] ?? []
        for parent in parents.reversed() where parent.hasPrefix(".") || parent.hasPrefix("/") {
            let base = parent.hasPrefix("/") ? parent : folder + "/" + parent
            inherit(PathConfig(base.hasSuffix(".json") ? base : base + ".json", &visited))
        }
        for reference in json["references"] as? [[String: Any]] ?? [] {
            guard let other = reference["path"] as? String, other.hasPrefix(".") else { continue }
            let base = folder + "/" + other
            let config = PathConfig(base.hasSuffix(".json") ? base : base + "/tsconfig.json", &visited)
            paths += config.paths
        }
        // The most exact pattern first.
        paths.sort { $0.pattern.count > $1.pattern.count }
    }

    private mutating func inherit(_ parent: PathConfig) {
        if paths.isEmpty { paths = parent.paths }
        baseURL = baseURL ?? parent.baseURL
    }

    func targets(of module: String) -> [String] {
        paths.flatMap { pattern, targets in
            Self.match(module, pattern).map { match in targets.map { $0.replacingOccurrences(of: "*", with: match) } } ?? []
        } + (baseURL.map { [$0 + "/" + module] } ?? [])
    }

    /// What the `*` of a pattern stands for; empty when there is none.
    static func match(_ text: String, _ pattern: String) -> String? {
        guard let star = pattern.firstIndex(of: "*") else { return text == pattern ? "" : nil }
        let (start, end) = (pattern[..<star], pattern[pattern.index(after: star)...])
        guard text.count >= start.count + end.count, text.hasPrefix(start), text.hasSuffix(end) else { return nil }
        return String(text.dropFirst(start.count).dropLast(end.count))
    }
}
