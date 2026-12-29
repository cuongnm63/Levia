import Foundation
import os

/// What a Codex of its own says about its account, over the lines of JSON of `codex app-server`: who is logged in, and the limits of the plan.
public struct CodexStatus: Equatable, Sendable {
    /// nil when it did not say.
    public var login: ClaudeLogin?
    public var usage: PlanUsage?

    /// The greeting, which has to be answered before anything else is asked.
    static let greeting = Data((#"{"method":"initialize","id":0,"params":{"clientInfo":{"name":"vibediff","title":"VibeDiff","version":"1"}}}"# + "\n").utf8)

    /// One request in a line: who is logged in, and the limits if they are wanted.
    static func questions(asksUsage: Bool) -> Data {
        var lines = [#"{"method":"initialized","params":{}}"#, #"{"method":"account/read","id":1,"params":{"refreshToken":false}}"#]
        if asksUsage { lines.append(#"{"method":"account/rateLimits/read","id":2}"#) }
        return Data((lines.joined(separator: "\n") + "\n").utf8)
    }

    /// A Codex that has ended must not end the app with a signal.
    static func write(_ data: Data, to descriptor: Int32) {
        guard descriptor >= 0 else { return }
        _ = fcntl(descriptor, F_SETNOSIGPIPE, 1)
        data.withUnsafeBytes { _ = Darwin.write(descriptor, $0.baseAddress, $0.count) }
    }

    static func login(_ result: JSONValue) -> ClaudeLogin? {
        guard let account = result["account"] else { return nil }
        // Without a login the account is null. A login with an API key has no email.
        guard case .object = account else { return ClaudeLogin(isLoggedIn: false, email: nil) }
        return ClaudeLogin(isLoggedIn: true, email: account["email"]?.stringValue)
    }

    /// The answers, as far as they have come.
    struct Reading: Sendable {
        private var rest = Data()
        private(set) var status = CodexStatus()
        private(set) var answered: Set<Int> = []

        /// False once everything that was asked for is answered, also with an error.
        mutating func take(_ piece: Data, wanted: Set<Int>) -> Bool {
            rest.append(piece)
            while let end = rest.firstIndex(of: UInt8(ascii: "\n")) {
                let line = Data(rest[rest.startIndex..<end])
                rest = Data(rest[rest.index(after: end)...])
                guard let value = try? JSONDecoder().decode(JSONValue.self, from: line), case .number(let number)? = value["id"] else { continue }
                answered.insert(Int(number))
                guard let result = value["result"] else { continue }
                if number == 1 { status.login = CodexStatus.login(result) }
                if number == 2 { status.usage = PlanUsage(codex: result) }
            }
            return !wanted.isSubset(of: answered) && rest.count < 2_000_000
        }
    }
}

extension PlanUsage {
    /// From the answer to `account/rateLimits/read`: Codex names two windows by their minutes, and no severity.
    init?(codex result: JSONValue) {
        guard let limits = result["rateLimits"], case .object = limits else { return nil }
        self.init(limits: ["primary", "secondary"].compactMap { name in
            guard let window = limits[name], case .number(let used)? = window["usedPercent"] else { return nil }
            let percent = min(max(used, 0), 100)
            var minutes: Int?, resetsAt: Date?
            if case .number(let value)? = window["windowDurationMins"], value > 0 { minutes = Int(value) }
            if case .number(let seconds)? = window["resetsAt"], seconds > 0 { resetsAt = Date(timeIntervalSince1970: seconds) }
            // The first is the short one, of some hours, the second the long one: they stand where those of Claude do.
            let isLong = name == "secondary"
            return Limit(kind: isLong ? "weekly_all" : "session", group: isLong ? "weekly" : "session", percent: percent, resetsAt: resetsAt,
                         severity: percent >= 90 ? "critical" : percent >= 75 ? "warning" : "normal", minutes: minutes)
        })
    }
}

extension ClaudeLaunch {
    /// Asks a Codex of its own, outside the project and without a conversation. nil when it does not answer, as an older one that has no such server.
    func codexStatus(asksUsage: Bool, timeout: Duration = .seconds(20)) async -> CodexStatus? {
        let process = Process()
        process.executableURL = executable
        process.arguments = ["app-server"]
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        process.environment = environment
        let questions = CodexStatus.questions(asksUsage: asksUsage), wanted: Set<Int> = asksUsage ? [1, 2] : [1]
        let input = OSAllocatedUnfairLock(initialState: Int32(-1))
        let run = Task {
            try await ProcessStream.run(process, into: CodexStatus.Reading(), launch: { process in
                // It answers while its input stays open, which the end of the run closes with the process.
                let pipe = Pipe.closedOnExec()
                process.standardInput = pipe
                try process.run()
                let descriptor = pipe.fileHandleForWriting.fileDescriptor
                input.withLock { $0 = descriptor }
                CodexStatus.write(CodexStatus.greeting, to: descriptor)
            }) { reading, piece in
                let wasGreeted = reading.answered.contains(0), goesOn = reading.take(piece, wanted: wanted)
                // Before its answer to the greeting it refuses every question.
                if !wasGreeted, reading.answered.contains(0) { CodexStatus.write(questions, to: input.withLock { $0 }) }
                return goesOn
            }
        }
        let clock = Task {
            try await Task.sleep(for: timeout)
            run.cancel()
        }
        defer { clock.cancel() }
        guard let reading = try? await run.value.state, wanted.isSubset(of: reading.answered) else { return nil }
        return reading.status
    }
}
