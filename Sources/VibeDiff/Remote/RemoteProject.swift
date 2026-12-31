import AppKit
import ImageIO
import UniformTypeIdentifiers
import VibeDiffCore

nonisolated struct RemoteProblem: Error { let text: String }

nonisolated extension JSONValue {
    static func text(_ text: String?) -> JSONValue { text.map(JSONValue.string) ?? .null }
    static func count(_ number: Int) -> JSONValue { .number(Double(number)) }
    /// In seconds; the page says how long ago that is.
    static func date(_ date: Date) -> JSONValue { .number(date.timeIntervalSince1970.rounded()) }
    static func list<T>(_ all: some Sequence<T>, _ value: (T) -> JSONValue) -> JSONValue { .array(all.map(value)) }
}

/// What one open page sees of a project besides its changes and chats: files, commits, branches, scripts, pull requests and issues.
final class RemoteProject {
    private weak var shown: ProjectWindowController?
    private let send: (_ name: String, _ value: JSONValue) async -> Bool

    /// Asked for a moment ago, while Files on the Mac does not keep them.
    private var tree: (files: FileTree, ignored: IgnoredPaths, date: ContinuousClock.Instant)?
    private var commits: [String: Commit] = [:]
    /// The lines of the log as they are after so many commits, for whoever asks for the next ones.
    private var graphs: [String: CommitGraph] = [:]
    private var commitFiles: [String: [ChangedFile]] = [:]
    private(set) var lines: [String: LineCount] = [:]
    private(set) var unpushed: [Commit] = []
    private var counted = -1
    private var countTask: Task<Void, Never>?
    var branches: [String: Branch] = [:]
    var stashes: [String: Stash] = [:]
    /// What the user was asked about.
    var pullPlan: PullPlan?

    /// What is on the page and has to be kept up to date.
    struct Look: Equatable {
        var list: String?
        var pull: PullRequestID?
        var issue: String?
    }
    private(set) var look = Look()
    private var lookTask: Task<Void, Never>?
    private var searching: Task<JSONValue, any Error>?
    private var told: [String: JSONValue] = [:]
    /// Grows with every change in a monitor.
    private var news = 0
    private var reviews: ReviewMonitor?
    private var observers: [NSObjectProtocol] = []

    init(_ window: ProjectWindowController, send: @escaping (_ name: String, _ value: JSONValue) async -> Bool) {
        shown = window
        self.send = send
    }

    var window: ProjectWindowController {
        get throws {
            guard let shown else { throw RemoteProblem(text: "This project is not open on the Mac any more.") }
            return shown
        }
    }
    var model: ProjectModel { get throws { try window.model } }

    /// The lines of the changes and what waits to be pushed, again after each look at the disk.
    func count() {
        guard countTask == nil, let model = shown?.model, model.refreshes != counted else { return }
        counted = model.refreshes
        countTask = Task { [weak self] in
            let files = model.files
            async let lines = try? model.read { try await $0.lineCounts(since: model.baseCommit ?? "HEAD", of: files) }
            async let commits = try? model.read { try await $0.history(.unpushed, limit: 50) }
            let (nextLines, nextCommits) = await (lines, commits)
            guard let self else { return }
            if let nextLines { self.lines = nextLines }
            if let nextCommits {
                unpushed = nextCommits
                for commit in nextCommits { self.commits[commit.id] = commit }
            }
            countTask = nil
        }
    }

    func end() {
        countTask?.cancel()
        lookTask?.cancel()
        searching?.cancel()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        reviews?.forget(self)
        reviews = nil
        shown?.linear.forget(self)
    }

    /// nil: it is nothing for this one.
    func work(_ action: String, _ message: JSONValue) async throws -> JSONValue? {
        switch action {
        case "look":
            try look(at: message)
            return .null
        case "folders": return try await folders(message)
        case "icons": return Self.icons(message)
        case "find": return try await find(message)
        case "search": return try await search(message)
        case "createFile", "createFolder", "renameFile", "deleteFile": return try await changeFile(action, message)
        case "file": return try await file(message["path"]?.stringValue ?? "")
        case "log": return try await log(message)
        case "commitFiles": return try await files(ofCommit: message)
        case "commitDiff":
            guard let file = commitFiles[message["commit"]?.stringValue ?? ""]?.first(where: { $0.path == message["path"]?.stringValue }) else { throw RemoteProblem(text: "Open the commit again.") }
            return try await Self.value(try model.read { try await $0.load(file, since: "HEAD") }, file, message)
        case "run", "stop", "script": return try run(action, message)
        default:
            if let answer = try await branchWork(action, message) { return answer }
            if let answer = try await reviewWork(action, message) { return answer }
            return try await issueWork(action, message)
        }
    }

    static func value(_ loaded: LoadedFile, _ file: ChangedFile, _ message: JSONValue) async throws -> JSONValue {
        let isWhole = message["whole"] == .bool(true)
        switch loaded {
        case .message(let text): return .object(["message": .string(text)])
        case .diff(let diff):
            let pullCommit = file.revision?.pullRequest == nil ? nil : file.revision?.commit
            guard case .object(var value) = await Task.detached(operation: { RemoteDiff.value(diff, path: file.path, oldPath: file.oldPath, isWhole: isWhole, takesComments: pullCommit != nil) }).value else { return .null }
            value["commit"] = pullCommit.map(JSONValue.string)
            return .object(value)
        }
    }

    nonisolated static func mark(_ file: ChangedFile) -> String {
        if file.isConflicted { return "!" }
        if file.isUntracked, !file.isUntrackedMove { return "?" }
        return switch file.status {
        case .modified: "M"
        case .added: "A"
        case .deleted: "D"
        case .renamed: "R"
        case .unchanged: ""
        }
    }

    // MARK: Files

    private func files() async throws -> (files: FileTree, ignored: IgnoredPaths) {
        let model = try model
        if let files = model.fileTree { return (files, model.ignored) }
        if let tree, ContinuousClock.now - tree.date < .seconds(4) { return (tree.files, tree.ignored) }
        let (files, ignored) = try await model.read { client in
            async let files = client.fileTree(), ignored = client.ignoredPaths()
            return (try await files, (try? await ignored) ?? IgnoredPaths())
        }
        tree = (files, ignored, .now)
        return (files, ignored)
    }

    private func folders(_ message: JSONValue) async throws -> JSONValue {
        guard case .array(let paths)? = message["paths"], paths.count <= 300 else { return .null }
        let (files, ignored) = try await files()
        guard let root = try model.root else { return .null }
        let exclusions = try model.searchExclusions
        let marks = Dictionary(try model.allChanges.map { ($0.path, Self.mark($0)) }) { first, _ in first }
        // A folder says that something in it changed.
        var changed: Set<String> = []
        for path in marks.keys {
            var folder = path[...]
            while let slash = folder.lastIndex(of: "/") {
                folder = folder[..<slash]
                guard changed.insert(String(folder)).inserted else { break }
            }
        }
        var found: [String: JSONValue] = [:]
        for path in paths.compactMap(\.stringValue) where !path.split(separator: "/").contains("..") {
            found[path] = .list(files.entries(in: path, with: ignored, root: root).filter { !$0.isFolder || !ProjectModel.editorFolders.contains($0.name) }) { entry in
                let own = path.isEmpty ? entry.name : path + "/" + entry.name
                return .array([.string(entry.name), .bool(entry.isFolder), .string(entry.isFolder ? changed.contains(own) ? "\u{2022}" : "" : marks[own] ?? "")] + (entry.isFolder && exclusions.covers(own) ? [.bool(entry.isIgnored), .bool(true)] : entry.isIgnored ? [.bool(true)] : []))
            }
        }
        return .object(found)
    }

    /// The number of each icon, and the drawings that are not `known` there. The one after a folder's is the folder opened, and `/` is a folder that is excluded from the search.
    static func icons(_ message: JSONValue) -> JSONValue {
        func texts(_ name: String) -> [String] {
            guard case .array(let all)? = message[name] else { return [] }
            return all.prefix(500).compactMap(\.stringValue)
        }
        var known: Set<Int> = [], drawings: [String: JSONValue] = [:]
        if case .array(let all)? = message["known"] { known = Set(all.compactMap { if case .number(let one) = $0 { Int(exactly: one) } else { nil } }) }
        func number(_ icon: FileIcon) -> JSONValue {
            let number = FileIcons.number(icon), isFolder = switch icon {
            case .file: false
            case .folder, .excluded: true
            }
            for one in isFolder ? [number, number + 1] : [number] where known.insert(one).inserted {
                drawings["\(one)"] = .string(FileIcons.drawing(one).base64EncodedString())
            }
            return .number(Double(number))
        }
        let files = texts("files").map { number(.file($0)) }, folders = texts("folders").map { number($0 == "/" ? .excluded(isOpen: false) : .folder($0, isOpen: false)) }
        return .object(["files": .array(files), "folders": .array(folders), "drawings": .object(drawings)])
    }

    private func find(_ message: JSONValue) async throws -> JSONValue {
        guard let query = FileQuery(message["text"]?.stringValue ?? "") else { return .array([]) }
        return .list(try await model.searchedFiles().files(matching: query, folders: true, limit: 60), JSONValue.string)
    }

    /// As Find in Files on the Mac. A new search ends the one before.
    private func search(_ message: JSONValue) async throws -> JSONValue {
        let model = try model, text = message["text"]?.stringValue ?? "", limit = 200
        var options = SearchOptions()
        options.matchesCase = message["matchesCase"] == .bool(true)
        options.wholeWords = message["wholeWords"] == .bool(true)
        options.isRegex = message["isRegex"] == .bool(true)
        options.folder = message["folder"]?.stringValue ?? ""
        searching?.cancel()
        guard let query = SearchQuery(text, options: options) else { return .object(["files": .array([]), "hasMore": .bool(false)]) }
        let task = Task.detached { [options] in
            let found = try await model.search(text, options: options, limit: limit + 1), shown = found.prefix(limit)
            var files: [(path: String, lines: [JSONValue])] = []
            for match in shown {
                if files.last?.path != match.path { files.append((match.path, [])) }
                files[files.count - 1].lines.append(RemoteDiff.match(match, query))
            }
            return JSONValue.object(["files": .list(files) { .array([.string($0.path), .array($0.lines)]) }, "hasMore": .bool(found.count > limit)])
        }
        searching = task
        return try await task.value
    }

    /// As in the menu of Files on the Mac, where tabs and folders follow a new name. Only what the tree shows can be renamed or deleted, and that goes to the Trash.
    private func changeFile(_ action: String, _ message: JSONValue) async throws -> JSONValue {
        let window = try window, model = window.model, name = (message["name"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines), path = message["path"]?.stringValue ?? ""
        let (files, ignored) = try await files()
        func isFolder(_ path: String) -> Bool { !files.entries(in: path).isEmpty || ignored.hasEmptyFolder(path) }
        let isListed = !path.split(separator: "/").contains { $0 == ".." || $0.lowercased() == ".git" } && (files.contains(path) || isFolder(path) || ignored.contains(path) || model.allChanges.contains { $0.path == path })
        guard let root = model.root, isListed || action.hasPrefix("create") && path.isEmpty, FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path) else { throw RemoteProblem(text: "\(path) is not in the project any more.") }
        defer { tree = nil }
        switch action {
        case "createFile", "createFolder":
            guard let new = model.newPath(name, in: path) else { throw RemoteProblem(text: "This name is taken or not possible.") }
            if action == "createFile" { try model.createFile(new) } else { try model.createFolder(new) }
            return .string(new)
        case "renameFile":
            guard !name.contains("/"), let new = model.newPath(name, in: (path as NSString).deletingLastPathComponent, renaming: path) else { throw RemoteProblem(text: "This name is taken or not possible.") }
            _ = try await model.rename(path, to: new)
            window.follow(path, to: new)
            return .string(new)
        default:
            guard !path.isEmpty else { return .null }
            try model.delete([path])
            return .null
        }
    }

    private func file(_ path: String) async throws -> JSONValue {
        let model = try model
        let (files, ignored) = try await files()
        let isIgnored = !path.split(separator: "/").contains("..") && ignored.contains(path)
        guard files.contains(path) || isIgnored || model.allChanges.contains(where: { $0.path == path }) else { throw RemoteProblem(text: "\(path) is not in the project any more.") }
        // What was typed on the Mac is part of it.
        model.saveText()
        switch try await model.read({ try await $0.load(ChangedFile(path: path, status: .unchanged), since: "HEAD") }) {
        case .message(let text): return .object(["message": .string(text)])
        case .diff(let diff):
            return await Task.detached {
                var value = RemoteDiff.file(diff.new, path: path)
                let kind = (path as NSString).pathExtension.lowercased()
                if ["md", "markdown"].contains(kind), diff.new.count <= RemoteDiff.mostRows {
                    value["blocks"] = .array(ChatConversation.blocks(ReviewText.clean((0..<diff.new.count).map { String(diff.new[$0]) }.joined(separator: "\n"))))
                }
                return .object(value)
            }.value
        }
    }

    // MARK: Commits

    private func log(_ message: JSONValue) async throws -> JSONValue {
        guard case .number(let skip)? = message["skip"], (0...100_000).contains(skip) else { return .null }
        let limit = 50, isAll = message["all"] == .bool(true), scope = isAll ? HistoryScope.all : .branch("HEAD"), start = Int(skip)
        let known = start == 0 ? CommitGraph() : graphs["\(isAll) \(start)"]
        // A page that was connected again goes on where another session was.
        let earlier = known == nil ? try await model.read { try await $0.history(scope, limit: start) } : []
        let found = try await model.read { try await $0.history(scope, skip: start, limit: limit) }
        for commit in earlier + found { commits[commit.id] = commit }
        var graph = known ?? CommitGraph()
        for commit in earlier { _ = graph.add(commit.id, parents: commit.parents) }
        let lanes = Dictionary(found.map { ($0.id, graph.add($0.id, parents: $0.parents)) }, uniquingKeysWith: { first, _ in first })
        graphs["\(isAll) \(start + found.count)"] = graph
        return .object(["hasMore": .bool(found.count == limit), "commits": .list(found) { commit in
            .object(["id": .string(commit.id), "short": .string(commit.shortID), "subject": .string(commit.subject), "author": .string(commit.author), "date": .date(commit.date),
                     "names": .list(commit.references.filter { $0.kind != .head }.prefix(8)) { .array([.string($0.name), .string($0.kind == .tag ? "tag" : $0.kind == .remote ? "remote" : "branch")]) },
                     "lanes": lanes[commit.id].map { row in .array([.number(Double(row.lane))] + [row.passing, row.above, row.below].map { .list($0) { .number(Double($0)) } }) } ?? .null])
        }])
    }

    private func files(ofCommit message: JSONValue) async throws -> JSONValue {
        guard let commit = commits[message["commit"]?.stringValue ?? ""] else { throw RemoteProblem(text: "Load the log again.") }
        let (files, said) = try await model.read { (try await $0.files(of: commit.revision), try await $0.message(of: commit.id)) }
        commitFiles[commit.id] = files
        return .object(["text": .string(said.text.trimmingCharacters(in: .whitespacesAndNewlines)), "files": .list(files) { .array([.string($0.path), .string(Self.mark($0))]) }])
    }

    // MARK: Scripts

    private func run(_ action: String, _ message: JSONValue) throws -> JSONValue {
        let window = try window, runner = window.runner
        guard let name = message["name"]?.stringValue, let folder = message["folder"]?.stringValue else { return .null }
        let script = message["isFile"] == .bool(true) ? ScriptID(file: name) : ScriptID(folder: folder, name: name)
        if action == "stop" {
            runner.stop(script)
            return .null
        }
        let isKnown = script.isFile ? window.model.shellScripts.contains(name) : window.model.packages.contains { $0.folder == folder && $0.scripts.contains { $0.name == name } }
        guard isKnown else { throw RemoteProblem(text: "There is no script \(name) any more.") }
        // As on the Mac, a tap on a running one only shows it.
        if action == "run", message["again"] == .bool(true) || !runner.isActive(script) { runner.run(script, shows: false) }
        return .text(runner.run(of: script).map(RemoteSession.id))
    }

    private static func value(_ script: ScriptID, _ command: String, _ runner: ScriptRunner) -> JSONValue {
        let run = runner.run(of: script), state: String? = run.map {
            switch $0.state {
            case .starting, .running: "running"
            case .stopping: "stopping"
            case .ended(exitCode: let code): (code ?? 0) == 0 ? "ended" : "failed"
            case .failed: "failed"
            }
        }
        return .object(["name": .string(script.name), "folder": .string(script.folder), "isFile": .bool(script.isFile), "command": .string(command),
                        "state": .text(state), "status": .text(run?.status), "tab": .text(run.map(RemoteSession.id))])
    }

    private static func scripts(_ window: ProjectWindowController) -> JSONValue {
        let runner = window.runner
        var groups = window.model.packages.map { package -> JSONValue in
            .object(["name": .string(package.name), "side": .string(package.manager.rawValue), "scripts": .list(package.scripts) { value(ScriptID(folder: package.folder, name: $0.name), $0.command, runner) }])
        }
        if !window.model.shellScripts.isEmpty {
            groups.append(.object(["name": .string("Shell Scripts"), "side": .string(""), "scripts": .list(window.model.shellScripts) { value(ScriptID(file: $0), "", runner) }]))
        }
        return .array(groups)
    }

    // MARK: What the page looks at

    private func look(at message: JSONValue) throws {
        let window = try window
        var next = Look(list: message["list"]?.stringValue)
        if let pull = message["pull"] { next.pull = pullID(pull, window) }
        if window.showsIssues { next.issue = message["issue"]?.stringValue }
        if next.list == "issues", !window.showsIssues { next.list = nil }
        look = next
        told = [:]
        news += 1
        lookTask?.cancel()
        attend(window)
        guard look != Look() else { return }
        lookTask = Task { [weak self] in
            var seen = 0
            while !Task.isCancelled {
                guard let self, let shown else { return }
                attend(shown)
                var values: [(String, JSONValue)] = []
                if look.list == "scripts" { values.append(("scripts", Self.scripts(shown))) }
                if news != seen {
                    seen = news
                    if look.list == "pulls", let reviews { values.append(("pulls", Self.list(reviews))) }
                    if let id = look.pull, let reviews {
                        let branch = reviews.details[id]?.headBranch
                        if let branch { shown.lookForIssue(of: branch) }
                        values.append(("pull", await Self.value(id, reviews, issue: branch.flatMap(shown.issue))))
                    }
                    if look.list == "issues" { values.append(("issues", Self.list(shown.linear, shown.project.linear))) }
                    if let number = look.issue { values.append(("issue", await Self.value(number, shown.linear))) }
                }
                for (name, value) in values where told[name] != value {
                    guard !Task.isCancelled else { return }
                    told[name] = value
                    guard await send(name, value) else { return }
                }
                try? await Task.sleep(for: .milliseconds(400))
            }
        }
    }

    /// The remotes can turn out to be somewhere else, which is another monitor.
    private func attend(_ window: ProjectWindowController) {
        let wantsReviews = look.list == "pulls" || look.pull != nil
        if reviews !== window.reviews || observers.isEmpty {
            reviews?.forget(self)
            observers.forEach(NotificationCenter.default.removeObserver)
            reviews = window.reviews
            let isNews: @MainActor @Sendable () -> Void = { [weak self] in self?.news += 1 }
            observers = [window.reviews.observe(isNews), window.linear.observe(isNews)]
            news += 1
        }
        if wantsReviews { reviews?.watch(self, list: look.list == "pulls", pull: look.pull, isRemote: true) } else { reviews?.forget(self) }
        if look.list == "issues" || look.issue != nil { window.linear.watch(self, list: look.list == "issues", issue: look.issue, isRemote: true) } else { window.linear.forget(self) }
    }

    // MARK: Pictures

    /// Small enough for a phone.
    @concurrent static func picture(_ data: Data, longest: Int = 1600) async -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: longest,
        ] as CFDictionary) else { return nil }
        let hasAlpha = ![CGImageAlphaInfo.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo), type = hasAlpha ? UTType.png : .jpeg, output = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(target) else { return nil }
        return "data:\(hasAlpha ? "image/png" : "image/jpeg");base64," + (output as Data).base64EncodedString()
    }
}
