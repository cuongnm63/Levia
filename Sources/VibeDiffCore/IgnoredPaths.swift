import Foundation

/// What git ignores, for the tree of all files: a folder that is ignored as a whole is one path, and is read from the disk when it is opened.
public struct IgnoredPaths: Equatable, Sendable {
    private let paths: Set<String>
    /// By folder what is ignored in it, and the folders on the way there; true for a folder.
    private let children: [String: [String: Bool]]
    /// Never shown: git's own folder, and what Finder leaves behind.
    private static let hidden: Set<String> = [".git", ".DS_Store"]

    /// `output`: paths ended by NUL, those of folders with a slash before it.
    public init(_ output: Data = Data()) {
        var paths: Set<String> = [], children: [String: [String: Bool]] = [:]
        for field in GitClient.splitFields(output) {
            var isFolder = field.hasSuffix("/"), path = isFolder ? String(field.dropLast()) : field
            guard !path.isEmpty, !Self.hidden.contains((path as NSString).lastPathComponent) else { continue }
            paths.insert(path)
            while !path.isEmpty {
                let folder = (path as NSString).deletingLastPathComponent, name = (path as NSString).lastPathComponent
                guard children[folder]?[name] == nil else { break }
                children[folder, default: [:]][name] = isFolder
                (path, isFolder) = (folder, true)
            }
        }
        (self.paths, self.children) = (paths, children)
    }

    /// `path` itself, or a folder around it.
    public func contains(_ path: String) -> Bool {
        var path = path
        while !path.isEmpty {
            if paths.contains(path) { return true }
            path = (path as NSString).deletingLastPathComponent
        }
        return false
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
    public func ignoredPaths() async throws -> IgnoredPaths { IgnoredPaths(try await ignoredList()) }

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
