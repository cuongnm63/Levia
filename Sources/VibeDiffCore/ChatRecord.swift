import Foundation

/// What Claude Code says about one chat through its hooks: the file of its conversation, and whether it is working.
public struct ChatRecord: Equatable, Sendable {
    public let folder: URL

    public init(in base: URL) {
        folder = base.appending(path: "\(getpid())-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
    }

    public static let base = URL.applicationSupportDirectory.appending(path: "VibeDiff/chats", directoryHint: .isDirectory)

    /// Added to the user's own hooks for this run only; they write nothing to the output, which Claude would read.
    public var arguments: [String] {
        let place = "'" + folder.path(percentEncoded: false).replacing("'", with: "'\\''") + "'"
        func hook(_ command: String) -> JSONValue {
            .array([.object(["hooks": .array([.object(["type": .string("command"), "command": .string("{ \(command); } 2>/dev/null || true")])])])])
        }
        let hooks: [String: JSONValue] = [
            "SessionStart": hook("/bin/cat > \(place)/new && /bin/mv -f \(place)/new \(place)/session"),
            "UserPromptSubmit": hook(": > \(place)/working"),
            "Stop": hook("/bin/rm -f \(place)/working; : > \(place)/done"),
        ]
        guard let text = try? JSONEncoder().encode(JSONValue.object(["hooks": .object(hooks)])) else { return [] }
        return ["--settings", String(decoding: text, as: UTF8.self)]
    }

    public func begin() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    public func end() { try? FileManager.default.removeItem(at: folder) }

    /// The file can come later than its name: Claude Code writes it with the first message.
    public var conversation: URL? {
        guard let data = try? Data(contentsOf: folder.appending(path: "session")), let said = try? JSONDecoder().decode(JSONValue.self, from: data),
              let path = said["transcript_path"]?.stringValue, path.hasPrefix("/"), path.hasSuffix(".jsonl") else { return nil }
        return URL(fileURLWithPath: path)
    }

    /// When it began to work, and when it was last done.
    public var workingSince: Date? { date("working") }
    public var doneSince: Date? { date("done") }
    private func date(_ name: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: folder.appending(path: name).path(percentEncoded: false)))?[.modificationDate] as? Date
    }

    public var isWorking: Bool { FileManager.default.fileExists(atPath: folder.appending(path: "working").path(percentEncoded: false)) }

    /// Those that a crash left behind.
    public static func clean(_ base: URL = base) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: base.path(percentEncoded: false))) ?? [] {
            guard let pid = name.split(separator: "-").first.flatMap({ pid_t($0) }), pid > 1, kill(pid, 0) != 0, errno == ESRCH else { continue }
            try? FileManager.default.removeItem(at: base.appending(path: name))
        }
    }
}
