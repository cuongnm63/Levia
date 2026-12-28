import Foundation

/// Pictures that a page sent for a chat: Claude Code takes one when its path is pasted.
public struct RemotePictures: Sendable {
    static let largest = 3 << 20, age: TimeInterval = 86_400
    private let folder: URL

    public init(folder: URL = FileManager.default.temporaryDirectory.appending(path: "vibediff-pictures", directoryHint: .isDirectory)) { self.folder = folder }

    /// The name to ask for it with; nil for what is no PNG or JPEG, or is too large.
    public func keep(_ data: Data, at now: Date = .now) throws -> String? {
        let type = data.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) ? "png" : data.starts(with: [0xFF, 0xD8, 0xFF]) ? "jpg" : nil
        guard let type, data.count <= Self.largest else { return nil }
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for old in (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            if let date = try? old.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, now.timeIntervalSince(date) > Self.age { try? files.removeItem(at: old) }
        }
        let name = "\(UUID().uuidString).\(type)"
        try data.write(to: folder.appending(path: name), options: .withoutOverwriting)
        return name
    }

    /// Only one that was kept here.
    public func path(of name: String) -> String? {
        guard name.wholeMatch(of: /[0-9A-F-]{36}\.(png|jpg)/) != nil else { return nil }
        let path = folder.appending(path: name).path(percentEncoded: false)
        return FileManager.default.fileExists(atPath: path) ? path : nil
    }

    /// The marks of pictures in what a terminal shows, without its spaces.
    public static func marks(in screen: String) -> [String] { screen.matches(of: /\[Image#\d+\]/).map { String($0.0) } }
}
