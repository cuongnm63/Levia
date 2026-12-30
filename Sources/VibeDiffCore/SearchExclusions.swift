import Foundation

/// Folders that the searches pass by: every `node_modules`, unless it is asked for, and those the user chose.
public struct SearchExclusions: Equatable, Sendable {
    /// Paths of folders without a slash at the end.
    public private(set) var chosen: Set<String>
    /// Folders of packages that are searched all the same.
    public private(set) var searched: Set<String>
    private var chosenBytes: [[UInt8]], searchedBytes: [[UInt8]]
    static let packages = "node_modules"
    private static let packageBytes = Array(packages.utf8)

    public init(chosen: Set<String> = [], searched: Set<String> = []) {
        (self.chosen, self.searched) = (chosen, searched)
        (chosenBytes, searchedBytes) = (chosen.map { Array($0.utf8) }, searched.map { Array($0.utf8) })
    }

    /// `path` itself, or a folder around it.
    public func covers(_ path: String) -> Bool {
        var path = path
        return path.withUTF8 { covers($0) }
    }

    func covers(_ path: UnsafeBufferPointer<UInt8>) -> Bool {
        func isIn(_ folder: [UInt8]) -> Bool { path.starts(with: folder) && (path.count == folder.count || path[folder.count] == 0x2F) }
        return chosenBytes.contains(where: isIn) || Self.isPackage(path) && !searchedBytes.contains(where: isIn)
    }

    private static func isPackage(_ path: UnsafeBufferPointer<UInt8>) -> Bool {
        guard let base = path.baseAddress else { return false }
        var start = 0
        while let found = memmem(base + start, path.count - start, packageBytes, packageBytes.count) {
            let from = UnsafeRawPointer(base).distance(to: UnsafeRawPointer(found)), end = from + packageBytes.count
            if from == 0 || path[from - 1] == 0x2F, end == path.count || path[end] == 0x2F { return true }
            start = end
        }
        return false
    }

    /// Whether the folder itself is one, and not only in one.
    public func isExcluded(_ folder: String) -> Bool { covers(folder) && !isInside(folder) }

    /// A folder around it is excluded, so that nothing can be chosen for it alone.
    public func isInside(_ folder: String) -> Bool { covers((folder as NSString).deletingLastPathComponent) }

    /// After a folder got another path.
    public func moved(_ old: String, to new: String) -> SearchExclusions {
        func path(_ one: String) -> String { (one + "/").hasPrefix(old + "/") ? new + one.dropFirst(old.count) : one }
        return SearchExclusions(chosen: Set(chosen.map(path)), searched: Set(searched.map(path)))
    }

    public mutating func setExcluded(_ isExcluded: Bool, _ folder: String) {
        var chosen = chosen, searched = searched
        if (folder as NSString).lastPathComponent == Self.packages {
            if isExcluded { searched.remove(folder) } else { searched.insert(folder) }
            chosen.remove(folder)
        } else if isExcluded { chosen.insert(folder) } else { chosen.remove(folder) }
        self = SearchExclusions(chosen: chosen, searched: searched)
    }

    /// The same for git, which cannot take a folder back in: with `searched` its answer has to be filtered.
    var pathspecs: [String] {
        chosen.sorted().map { ":(top,exclude,literal)\($0)" } + (searched.isEmpty ? [":(top,exclude,glob)**/\(Self.packages)/**"] : [])
    }
}

extension GitClient {
    /// The files that git ignores, those of the submodules too, without what is excluded: `node_modules` alone can have a hundred thousand.
    func ignoredFiles(without exclusions: SearchExclusions, below prefix: String = "") async throws -> [String] {
        func isWanted(_ path: String) -> Bool { !path.hasSuffix(".DS_Store") && !exclusions.covers(prefix + path) }
        let entries = Self.splitFields(try await run(["ls-files", "-z", "--others", "--ignored", "--exclude-standard", "--directory"]))
        var files = entries.filter { !$0.hasSuffix("/") && isWanted($0) }.map { prefix + $0 }
        for folders in Self.batches(entries.filter { $0.hasSuffix("/") && isWanted(String($0.dropLast())) }.map { ":(top,literal)\($0.dropLast())" }) {
            let inside = try await run(["ls-files", "-z", "--others", "--ignored", "--exclude-standard", "--"] + folders)
            // A name ending in a slash is another repository.
            files += Self.splitFields(inside).filter { !$0.hasSuffix("/") && isWanted($0) }.map { prefix + $0 }
        }
        guard hasSubmodules else { return files }
        for (path, _) in try await recordedSubmodules() where !exclusions.covers(prefix + path) {
            if let inner = try? await repository(path).ignoredFiles(without: exclusions, below: prefix + path + "/") { files += inner }
        }
        return files
    }
}
