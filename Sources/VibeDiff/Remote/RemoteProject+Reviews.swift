import Foundation
import VibeDiffCore

// MARK: Pull requests

extension RemoteProject {
    private nonisolated static func blocks(_ text: String) -> JSONValue { .array(ChatConversation.blocks(ReviewText.clean(String(text.prefix(20_000))))) }

    func pullID(_ value: JSONValue, _ window: ProjectWindowController) -> PullRequestID? {
        guard let repository = value["repository"]?.stringValue, case .number(let number)? = value["number"], (1...1e9).contains(number) else { return nil }
        let id = PullRequestID(repository: repository, number: Int(number), service: window.reviews.service)
        // Only what the lists named: the name becomes part of an address.
        return window.reviews.isKnown(id) ? id : nil
    }

    private nonisolated static func id(_ id: PullRequestID) -> JSONValue { .object(["repository": .string(id.repository), "number": .count(id.number)]) }

    static func list(_ monitor: ReviewMonitor) -> JSONValue {
        .object(["title": .string(monitor.service.requests), "problem": .text(monitor.problem?.text ?? monitor.inbox?.warning), "isLoading": .bool(monitor.inbox == nil && monitor.problem == nil), "groups": groups(monitor.inbox)])
    }

    private static func groups(_ inbox: ReviewInbox?) -> JSONValue {
        .list(ReviewInbox.Group.allCases) { group in
            let title = switch group {
            case .waiting: "Waiting for you"
            case .reviewing: "Reviewed by you"
            case .own: "Yours"
            }
            return .object(["title": .string(title), "pulls": .list(inbox?[group] ?? []) { pull in
                .object(["id": id(pull.id), "label": .string(pull.id.label), "title": .string(pull.title), "author": .string(pull.author), "date": .date(pull.updated),
                         "state": .string(pull.stateName), "status": .string(pull.status(in: group).text)])
            }])
        }
    }

    @concurrent private static func value(_ pull: PullRequestDetails, _ files: ReviewMonitor.Files?, _ viewer: String) async -> JSONValue {
        func thread(_ thread: PullRequestThread) -> JSONValue {
            .object(["id": .string(thread.id), "path": .string(thread.spot.path), "from": .count(thread.spot.lines.lowerBound), "line": .count(thread.spot.lines.upperBound), "isOld": .bool(thread.spot.isOld), "isResolved": .bool(thread.isResolved), "isOutdated": .bool(thread.isOutdated),
                     "canResolve": .bool(thread.canResolve), "code": .list(thread.code.suffix(4)) { .array([.string($0.kind == .added ? "a" : $0.kind == .removed ? "r" : "c"), .count($0.number), .string($0.text)]) },
                     "comments": .list(thread.comments) { .object(["author": .string($0.author), "date": .date($0.date), "body": blocks($0.body)]) }])
        }
        let threads = pull.threads + pull.outdatedThreads, known = Set(threads.flatMap { $0.comments.map(\.id) })
        var activity: [(Date, JSONValue)] = threads.compactMap { one in one.comments.first.map { ($0.date, .object(["thread": thread(one)])) } }
        for event in pull.events {
            // Those in threads stand there.
            let others = event.comments.filter { comment in comment.id.map { !known.contains($0) } ?? true }, hasText = !ReviewText.clean(event.body).isEmpty
            if !hasText, others.isEmpty, event.review == nil || event.review == .commented { continue }
            let what = switch event.review {
            case .approved: "approved"
            case .changesRequested: "requested changes"
            case .dismissed: "had a review dismissed"
            default: "commented"
            }
            activity.append((event.date, .object(["author": .string(event.author), "date": .date(event.date), "what": .string(what), "body": hasText ? blocks(event.body) : .array([]),
                                                  "lines": .list(others) { .object(["path": .string($0.path), "line": $0.line.map(JSONValue.count) ?? .null, "body": blocks($0.body)]) }])))
        }
        func state(_ state: CheckState) -> JSONValue {
            switch state {
            case .passed: .string("passed")
            case .failed: .string("failed")
            case .running: .string("running")
            case .skipped: .string("skipped")
            }
        }
        let isOpen = pull.summary.state == .open || pull.summary.state == .draft
        var value: [String: JSONValue] = [
            "id": id(pull.id), "label": .string(pull.id.label), "request": .string(pull.id.service.request), "service": .string(pull.id.service.name), "title": .string(pull.summary.title),
            "author": .string(pull.summary.author), "date": .date(pull.summary.updated), "head": .string(pull.headBranch), "base": .string(pull.baseBranch), "commit": .string(pull.headCommit), "url": .string(pull.url.absoluteString),
            "isOpen": .bool(isOpen), "isOwn": .bool(pull.isOwn), "isApproved": .bool(pull.isApprovedByViewer), "canAsk": .bool(PullRequestViewController.canAsk(pull)), "viewer": .string(viewer), "body": blocks(pull.body),
            "additions": .count(pull.additions), "deletions": .count(pull.deletions), "mergedBy": .text(pull.summary.mergedBy),
            "checks": .list(pull.checks) { .array([.string($0.name), state($0.state), .text($0.url.flatMap { ["https", "http"].contains($0.scheme?.lowercased()) ? $0.absoluteString : nil })]) },
            "reviewers": .list(pull.reviewers) { one in
                let said: String? = switch one.state {
                case .approved: "Approved"
                case .changesRequested: "Changes requested"
                case .commented: "Commented"
                case .dismissed: "Dismissed"
                default: nil
                }
                return .array([.string(one.name), .string(said ?? "Waiting"), .bool(one.isTeam)])
            },
            "activity": .array(activity.sorted { $0.0 < $1.0 }.map(\.1)),
            "files": files.map { .list($0.files) { .array([.string($0.file.path), .string(RemoteProject.mark($0.file)), .count($0.additions), .count($0.deletions)]) } } ?? .null,
        ]
        value["state"] = .string(pull.summary.stateName)
        if isOpen, let options = pull.merging {
            value["merging"] = .object(["blocker": .text(options.blocker), "methods": .list(options.methods) { .array([.string($0.rawValue), .string($0.title), .string($0.meaning(into: pull.baseBranch))]) }])
        }
        return .object(value)
    }

    /// `issue`: that of its branch.
    static func value(_ id: PullRequestID, _ monitor: ReviewMonitor, issue: LinearIssue?) async -> JSONValue {
        guard let details = monitor.details[id] else { return .object(["id": Self.id(id), "problem": .text(monitor.failures[id]?.text)]) }
        guard case .object(var parts) = await value(details, monitor.files[id], monitor.inbox?.viewer ?? "") else { return .null }
        parts["problem"] = .text(monitor.failures[id]?.text)
        parts["issue"] = issue.map { value($0) } ?? .null
        return .object(parts)
    }

    func reviewWork(_ action: String, _ message: JSONValue) async throws -> JSONValue? {
        if action == "mergedPulls" {
            let found = try await window.reviews.merged(matching: String((message["text"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(200)))
            return .object(["problem": .text(found.warning), "groups": Self.groups(found)])
        }
        guard ["pullDiff", "review", "people", "askPeople", "comment", "reply", "resolve", "mergePull", "pullText"].contains(action) else { return nil }
        let window = try window, monitor = window.reviews
        guard let id = message["pull"].flatMap({ pullID($0, window) }), let details = monitor.details[id] else { throw RemoteProblem(text: "It is not loaded any more. Open it again.") }
        func thread() throws -> PullRequestThread {
            guard let thread = (details.threads + details.outdatedThreads).first(where: { $0.id == message["thread"]?.stringValue }) else { throw RemoteProblem(text: "This thread is not there any more.") }
            return thread
        }
        /// What the page showed is still what would be answered.
        func requireSeen() throws {
            guard message["commit"]?.stringValue == details.headCommit else { throw RemoteProblem(text: "New commits were pushed in the meantime. Nothing was sent. Look at them, then try again.") }
        }
        let text = (message["text"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        switch action {
        case "pullDiff":
            guard let file = monitor.files[id]?.files.first(where: { $0.file.path == message["path"]?.stringValue })?.file else { throw RemoteProblem(text: "This file is not in it any more.") }
            return try await Self.value(try await monitor.load(file), file, message)
        case "review":
            let answer: ReviewAnswer
            switch message["answer"]?.stringValue {
            case "approve": answer = .approve
            case "changes": answer = .requestChanges
            case "comment": answer = .comment
            default: return .null
            }
            guard answer == .approve || !text.isEmpty else { throw RemoteProblem(text: "Write something first.") }
            if answer != .comment { try requireSeen() }
            try await monitor.send(answer, text, to: id, commit: details.headCommit)
        case "people", "askPeople":
            guard PullRequestViewController.canAsk(details) else { throw RemoteProblem(text: "Only the author asks for a review, while it is open.") }
            let people = try await monitor.candidates(for: id)
            if action == "people" { return .list(people) { .object(["name": .string($0.name), "detail": .string($0.detail), "isTeam": .bool($0.isTeam)]) } }
            let asked = message["people"]?.arrayValue ?? []
            // Only who the service lists: the name becomes part of what is sent.
            let chosen = people.filter { one in asked.contains { $0["name"]?.stringValue == one.name && ($0["isTeam"] == .bool(true)) == one.isTeam } }
            guard !chosen.isEmpty, chosen.count == asked.count else { throw RemoteProblem(text: "Some of them cannot be asked any more. Nobody was asked. Choose again.") }
            try await monitor.request(chosen, for: id)
        case "comment":
            guard !text.isEmpty else { throw RemoteProblem(text: "Write something first.") }
            try requireSeen()
            guard let file = monitor.files[id]?.files.first(where: { $0.file.path == message["path"]?.stringValue })?.file, let commit = file.revision?.commit,
                  case .number(let first)? = message["from"], case .number(let last)? = message["line"], first >= 1, first <= last, last < 1e9, case .diff(let diff) = try await monitor.load(file) else { throw RemoteProblem(text: "These lines are not in it any more. Open the file again.") }
            let spot = CodeSpot(path: file.path, lines: Int(first)...Int(last), isOld: message["isOld"] == .bool(true))
            guard diff.canComment((spot.lines.lowerBound - 1)...(spot.lines.upperBound - 1), isOld: spot.isOld) else { throw RemoteProblem(text: "Only lines near a change can be commented on.") }
            try await monitor.send(text, on: diff.place(of: spot, oldPath: file.oldPath ?? file.path), answering: nil, of: id, commit: commit)
        case "reply":
            guard !text.isEmpty else { throw RemoteProblem(text: "Write something first.") }
            try await monitor.reply(text, to: try thread(), of: id)
        case "resolve": try await monitor.resolve(try thread(), message["isResolved"] == .bool(true), of: id)
        case "mergePull":
            try requireSeen()
            guard let method = message["method"]?.stringValue.flatMap(MergeMethod.init) else { return .null }
            try await monitor.merge(details, by: method)
        default: return .string(message["thread"] == nil ? ClaudeMention.pullRequest(details) : ClaudeMention.thread(try thread(), of: details))
        }
        return .null
    }
}

// MARK: Issues

extension RemoteProject {
    private static func value(_ state: LinearState) -> JSONValue { .object(["id": .string(state.id), "name": .string(state.name), "color": .string(state.color), "kind": .string(state.kind.rawValue)]) }

    private static func value(_ issue: LinearIssue, depth: Int = 0) -> JSONValue {
        .object(["number": .string(issue.number), "title": .string(issue.title), "priority": .count(issue.priority), "priorityName": .string(issue.priorityName), "date": .date(issue.updated), "depth": .count(depth), "state": value(issue.state),
                 "labels": .list(issue.labels) { .array([.string($0.name), .string($0.color)]) }, "project": .text(issue.project?.name), "branch": .string(issue.branch), "url": .string(issue.url.absoluteString),
                 "assignee": .text(issue.assignee), "parent": issue.parent.map { .object(["number": .string($0.number), "title": .string($0.title)]) } ?? .null])
    }

    static func list(_ monitor: LinearMonitor, _ settings: LinearSettings) -> JSONValue {
        .object([
            "problem": .text(monitor.isConnected ? monitor.problem?.text : "Connect Linear in VibeDiff on the Mac first."), "isLoading": .bool(monitor.isConnected && monitor.inbox == nil && monitor.problem == nil),
            "groups": .list(monitor.inbox?.groups(of: settings.ids) ?? []) { group in
                .object(["state": value(group.state), "issues": .list(group.entries) { value($0.issue, depth: $0.depth) }])
            },
        ])
    }

    @concurrent private static func body(_ markdown: String) async -> JSONValue {
        .list(IssueLook.pieces(markdown)) { piece in
            switch piece {
            case .text(let text): .object(["blocks": blocks(IssueLook.readable(text))])
            case .picture(let url, let title): .object(["picture": .string(url.absoluteString), "title": .string(title)])
            }
        }
    }

    static func value(_ number: String, _ monitor: LinearMonitor) async -> JSONValue {
        guard let details = monitor.details[number] else { return .object(["number": .string(number), "problem": .text(monitor.failures[number]?.text)]) }
        guard case .object(var parts) = value(details.issue) else { return .null }
        parts["body"] = await body(details.body)
        parts["problem"] = .text(monitor.failures[number]?.text)
        parts["assignee"] = .text(details.assignee)
        parts["due"] = .text(details.due.map(IssueLook.day))
        parts["estimate"] = .text(details.estimate?.formatted())
        parts["team"] = .string(details.team)
        parts["creator"] = .text(details.creator)
        parts["created"] = .date(details.created)
        parts["copies"] = .object(["text": .string(details.issue.markdownLink), "html": .string(details.issue.htmlLink)])
        parts["states"] = .list(details.states, value)
        parts["children"] = .list(details.children) { value($0) }
        parts["links"] = .list(details.links) { .array([.string($0.title), .string($0.url.absoluteString)]) }
        var comments: [JSONValue] = []
        for thread in details.threads {
            for (index, comment) in thread.enumerated() {
                comments.append(.object(["author": .string(comment.author), "date": .date(comment.date), "body": await body(comment.body), "isAnswer": .bool(index > 0), "isResolved": .bool(comment.isResolved)]))
            }
        }
        parts["comments"] = .array(comments)
        return .object(parts)
    }

    func issueWork(_ action: String, _ message: JSONValue) async throws -> JSONValue? {
        guard ["issueState", "issueComment", "issueText", "picture", "findIssues"].contains(action) else { return nil }
        let window = try window, monitor = window.linear
        guard window.showsIssues else { throw RemoteProblem(text: "Linear is turned off for this project.") }
        if action == "findIssues" {
            guard let text = message["text"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return .array([]) }
            return .list(try await monitor.issues(matching: text, isMine: message["isMine"] != .bool(false), projects: window.project.linear.ids)) { Self.value($0) }
        }
        if action == "picture" {
            guard let url = message["url"]?.stringValue.flatMap({ URL(string: $0) }), LinearClient.isPicture(url) else { return .null }
            guard let picture = await Self.picture(try await monitor.picture(url)) else { throw RemoteProblem(text: "This picture cannot be shown.") }
            return .string(picture)
        }
        guard let details = monitor.details[message["number"]?.stringValue ?? ""] else { throw RemoteProblem(text: "The issue is not loaded any more. Open it again.") }
        switch action {
        case "issueState":
            guard let state = details.states.first(where: { $0.id == message["state"]?.stringValue }) else { throw RemoteProblem(text: "The team has no such state any more.") }
            try await monitor.setState(state, of: details.issue)
        case "issueComment":
            let text = (message["text"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { throw RemoteProblem(text: "Write something first.") }
            try await monitor.comment(text, on: details.issue)
        default: return .string(window.textForClaude(details))
        }
        return .null
    }
}
