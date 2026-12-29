import Foundation

/// How much of a Claude plan is used, as `/usage` reports it. No limits: the login has none, such as an API key.
public struct PlanUsage: Equatable, Sendable {
    public struct Limit: Equatable, Sendable {
        /// Such as `session`, `weekly_all` or `weekly_scoped`; others may come.
        public let kind: String, group: String
        /// 0 to 100.
        public let percent: Double
        public let resetsAt: Date?
        /// The model or surface it is for.
        public let scope: String?
        /// Such as `normal`, `warning` or `critical`.
        public let severity: String
        /// How long its window is, where the tool says so: Codex does, Claude Code names the window instead.
        public let minutes: Int?

        public init(kind: String, group: String, percent: Double, resetsAt: Date? = nil, scope: String? = nil, severity: String = "normal", minutes: Int? = nil) {
            self.kind = kind
            self.group = group
            self.percent = percent
            self.resetsAt = resetsAt
            self.scope = scope
            self.severity = severity
            self.minutes = minutes
        }

        /// "5 hours", "7 days": the window by its length, or by its name without one.
        public var name: String {
            let span: String
            if let minutes {
                func count(_ number: Int, _ unit: String) -> String { "\(number) \(unit)\(number == 1 ? "" : "s")" }
                span = minutes % 1440 == 0 ? count(minutes / 1440, "day") : minutes % 60 == 0 ? count(minutes / 60, "hour") : count(minutes, "minute")
            } else {
                span = kind == "session" ? "5 hours" : group == "weekly" ? "7 days" : kind.replacingOccurrences(of: "_", with: " ")
            }
            return scope.map { "\(span), \($0)" } ?? span
        }

        /// Nothing is used once the window has begun again.
        public func percent(at date: Date) -> Double { resetsAt.map { $0 <= date } == true ? 0 : percent }
    }

    public let limits: [Limit]

    public init(limits: [Limit]) { self.limits = limits }

    public var fiveHours: Limit? { limits.first { $0.kind == "session" } }
    public var sevenDays: Limit? { limits.first { $0.kind == "weekly_all" } }

    /// From the assistant message that answers `/usage`; nil for every other line.
    init?(_ line: JSONValue) {
        guard line["type"]?.stringValue == "assistant" else { return nil }
        limits = (line["usage_report"]?["rate_limits"]?["limits"]?.arrayValue ?? []).compactMap { row in
            guard let kind = row["kind"]?.stringValue, case .number(let percent) = row["percent"] else { return nil }
            return Limit(kind: kind, group: row["group"]?.stringValue ?? "", percent: min(max(percent, 0), 100), resetsAt: row["resets_at"]?.stringValue.flatMap(Self.date),
                         scope: (row["scope"]?["model"]?["display_name"] ?? row["scope"]?["surface"]?["display_name"])?.stringValue, severity: row["severity"]?.stringValue ?? "normal")
        }
    }

    /// Fractions of a second come with any number of digits, which the parser does not take.
    private static func date(_ text: String) -> Date? {
        try? Date(text.replacing(/\.\d+/, with: ""), strategy: .iso8601)
    }
}

extension ClaudeLaunch {
    static let usageArguments = ["-p", "/usage", "--output-format", "stream-json", "--verbose", "--no-session-persistence",
                                 "--strict-mcp-config", "--settings", #"{"disableAllHooks":true}"#]

    /// Asks a Claude Code of its own, outside the project and the conversation, or a Codex. nil when there is no answer.
    public func usage(timeout: Duration = .seconds(30)) async -> PlanUsage? {
        if tool == .codex { return await codexStatus(asksUsage: true, timeout: timeout)?.usage }
        let output = await answer(to: Self.usageArguments, in: FileManager.default.temporaryDirectory, timeout: timeout)?.output ?? Data()
        for line in output.split(separator: UInt8(ascii: "\n")) {
            if let value = try? JSONDecoder().decode(JSONValue.self, from: Data(line)), let usage = PlanUsage(value) { return usage }
        }
        return nil
    }
}
