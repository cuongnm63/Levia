import Foundation

/// What git ignores, for the tree of all files: a folder that is ignored as a whole is one path, and is read from the disk when it is opened.
/// And the empty folders, which git does not know.
public struct IgnoredPaths: Equatable, Sendable {
    private let paths: Set<String>
    private let empty: Set<String>
    /// By folder what is ignored in it, and the folders on the way there; true for a folder.
    private let children: [String: [String: Bool]]
    /// Never shown: git's own folder, and what Finder leaves behind.
    private static let hidden: Set<String> = [".git", ".DS_Store"]

    /// Both are paths ended by NUL, in `output` those of folders with a slash before it.
    public init(_ output: Data = Data(), emptyFolders: Data = Data()) {
        var paths: Set<String> = [], children: [String: [String: Bool]] = [:]
        func place(_ path: String, isFolder: Bool) {
            var path = path, isFolder = isFolder
            while !path.isEmpty {
                let folder = (path as NSString).deletingLastPathComponent, name = (path as NSString).lastPathComponent
                guard children[folder]?[name] == nil else { break }
                children[folder, default: [:]][name] = isFolder
                (path, isFolder) = (folder, true)
            }
        }
        for field in GitClient.splitFields(output) {
            let isFolder = field.hasSuffix("/"), path = isFolder ? String(field.dropLast()) : field
            guard !path.isEmpty, !Self.hidden.contains((path as NSString).lastPathComponent) else { continue }
            paths.insert(path)
            place(path, isFolder: isFolder)
        }
        empty = Set(GitClient.splitFields(emptyFolders))
        for path in empty { place(path, isFolder: true) }
        (self.paths, self.children) = (paths, children)
    }

    /// `path` itself is one, or has nothing but such in it.
    public func hasEmptyFolder(_ path: String) -> Bool { empty.contains { ($0 + "/").hasPrefix(path + "/") } }

    /// `path` itself, or a folder around it.
    public func contains(_ path: String) -> Bool {
        var path = path
        while !path.isEmpty {
            if paths.contains(path) { return true }
            path = (path as NSString).deletingLastPathComponent
        }
        return false
    }

    /// Looks no further than 2,000 folders: that many without git are no project of the user's.
    fileprivate static func emptyFolders(in folders: [String], root: URL, without ignored: IgnoredPaths) -> Data {
        var left = Array(folders.reversed()), found = Data(), count = 0
        while let folder = left.popLast(), count < 2000 {
            count += 1
            guard !ignored.contains(folder), let inside = try? FileManager.default.contentsOfDirectory(at: root.appendingPathComponent(folder), includingPropertiesForKeys: [.isDirectoryKey]) else { continue }
            let names = inside.map(\.lastPathComponent).filter { $0 != ".DS_Store" }
            // Another repository.
            if names.contains(".git") { continue }
            if names.isEmpty { found += Data(folder.utf8) + [0] }
            // Not where a link leads.
            left += inside.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }.map { folder + "/" + $0.lastPathComponent }
        }
        return found
    }

    fileprivate func entries(in folder: String, root: URL) -> [FileTree.Entry] {
        let place = folder.isEmpty ? root : root.appendingPathComponent(folder), manager = FileManager.default
        func isFolder(_ name: String) -> Bool {
            var isFolder: ObjCBool = false
            return manager.fileExists(atPath: place.appendingPathComponent(name).path, isDirectory: &isFolder) && isFolder.boolValue
        }
        if contains(folder) {
            return ((try? manager.contentsOfDirectory(atPath: place.path)) ?? []).filter { !Self.hidden.contains($0) }
                .map { FileTree.Entry(name: $0, isFolder: isFolder($0), isIgnored: true) }
        }
        return (children[folder] ?? [:]).map { name, isFolderHere in
            // To git a link to a folder is a file.
            FileTree.Entry(name: name, isFolder: isFolderHere || isFolder(name), isIgnored: paths.contains(folder.isEmpty ? name : folder + "/" + name))
        }
    }
}

extension FileTree {
    /// With what git ignores there, in the same order.
    public func entries(in folder: String, with ignored: IgnoredPaths, root: URL) -> [Entry] {
        let own = entries(in: folder), names = Set(own.map(\.name)), added = ignored.entries(in: folder, root: root).filter { !names.contains($0.name) }
        guard !added.isEmpty else { return own }
        return (own + added).sorted { $0.isFolder != $1.isFolder ? $0.isFolder : PathOrder.names($0.name, $1.name) }
    }
}

extension GitClient {
    /// Also those of the submodules that are here.
    @concurrent public func ignoredPaths() async throws -> IgnoredPaths {
        async let ignored = ignoredList(), untracked = untrackedFolders()
        let found = try await ignored, own = IgnoredPaths(found)
        return IgnoredPaths(found, emptyFolders: IgnoredPaths.emptyFolders(in: (try? await untracked) ?? [], root: layout.root, without: own))
    }

    /// Those that hold nothing git tracks, the outermost ones: an empty one is in or below one of them.
    private func untrackedFolders() async throws -> [String] {
        var found = Self.splitFields(try await run(["ls-files", "-z", "--others", "--exclude-standard", "--directory"])).filter { $0.hasSuffix("/") }.map { String($0.dropLast()) }
        guard hasSubmodules else { return found }
        for (path, _) in try await recordedSubmodules() {
            found += ((try? await repository(path).untrackedFolders()) ?? []).map { path + "/" + $0 }
        }
        return found
    }

    private func ignoredList() async throws -> Data {
        var found = try await run(["ls-files", "-z", "--others", "--ignored", "--exclude-standard", "--directory"])
        guard hasSubmodules else { return found }
        for (path, _) in try await recordedSubmodules() {
            guard let inner = try? await repository(path).ignoredList() else { continue }
            let prefix = Data((path + "/").utf8)
            for name in inner.split(separator: 0) { found += prefix + name + [0] }
        }
        return found
    }
}
