import AppKit
import SwiftTerm
import VibeDiffCore

/// One open page: it asks for things by a number, and gets what changes in the project and the terminal it looks at.
final class RemoteSession {
    let device: RemoteDevice
    private let socket: WebSocket
    private unowned let hub: RemoteHub
    private let isAllowed: () async -> Bool

    private weak var project: ProjectWindowController?
    /// Its files, branches, scripts, pull requests and issues.
    private var parts: RemoteProject?
    private var projectTask: Task<Void, Never>?
    private weak var tab: NSViewController?
    private weak var lent: ProjectTerminalView?
    private var size = (cols: 80, rows: 24)
    private var screenTask: Task<Void, Never>?
    /// Looks at the terminal that nothing changed in; a key makes it look often again.
    private var quietLooks = 0
    /// What the user was asked about.
    private var plan: PushPlan?
    private var isSending = false
    private var isVisible = true, heard = Date.now
    private let pictures = RemotePictures()
    /// What Claude Code asks in the shown chat, with a number that an answer has to name.
    private var question: (value: ChatQuestion, number: Int)?
    private var questions = 0
    /// Of the conversation on the page.
    private var talkPictures: [String: ChatConversation.PictureSource] = [:]

    init(_ socket: WebSocket, _ device: RemoteDevice, hub: RemoteHub, isAllowed: @escaping () async -> Bool) {
        (self.socket, self.device, self.hub, self.isAllowed) = (socket, device, hub, isAllowed)
    }

    private typealias Problem = RemoteProblem

    func run() async {
        while let data = await socket.receive() {
            guard let message = try? JSONDecoder().decode(JSONValue.self, from: data), let action = message["do"]?.stringValue else { break }
            heard = .now
            // In the order they were typed; the rest may take its time.
            switch action {
            case "key": key(message)
            case "visible": isVisible = message["is"] == .bool(true)
            case "size": if let (cols, rows) = size(message) { resize(cols, rows) }
            case "ping":
                guard await isAllowed() else { return end() }
                await send(["event": .string("pong")])
            default: Task { await self.answer(action, message) }
            }
        }
        end()
    }

    /// A phone that was put away says nothing any more, not even that.
    func isSeeing(_ chat: ClaudeTab) -> Bool { tab === chat && isVisible && Date.now.timeIntervalSince(heard) < 25 }

    func end() {
        projectTask?.cancel()
        parts?.end()
        parts = nil
        leaveTab()
        socket.cancel()
    }

    @discardableResult
    private func send(_ message: [String: JSONValue]) async -> Bool {
        guard let data = try? JSONEncoder().encode(JSONValue.object(message)) else { return false }
        return await socket.send(data)
    }

    private func answer(_ action: String, _ message: JSONValue) async {
        let id = message["id"] ?? .null
        do {
            await send(["id": id, "ok": try await work(action, message)])
        } catch {
            let text = (error as? Problem)?.text ?? (error as? GitError)?.message ?? (error as? ReviewProblem)?.text ?? (error as? LinearProblem)?.text ?? (error is CancellationError ? "It was stopped." : error.localizedDescription)
            await send(["id": id, "error": .string(text)])
        }
    }

    private func work(_ action: String, _ message: JSONValue) async throws -> JSONValue {
        switch action {
        case "projects": return await projects()
        case "usage": return await usage(message)
        case "push":
            // Without a key of its own it only asks how things are.
            if let endpoint = message["endpoint"]?.stringValue {
                guard let push = PushSubscription(endpoint: endpoint, key: message["key"]?.stringValue ?? "", auth: message["auth"]?.stringValue ?? "") else { throw Problem(text: "This browser uses a push service that VibeDiff does not know.") }
                await hub.login.setPush(push, of: device.id)
            } else if message["isOff"] == .bool(true) { await hub.login.setPush(nil, of: device.id) }
            return .bool(await hub.login.devices().first { $0.id == device.id }?.push != nil)
        case "pushKey": return .string(try await hub.push.publicKey())
        case "group":
            try hub.setGroup(message["group"]?.stringValue, of: message["path"]?.stringValue ?? "")
            return await projects()
        case "renameGroup":
            try hub.renameGroup(message["group"]?.stringValue ?? "", to: message["to"]?.stringValue)
            return await projects()
        case "open":
            guard let path = message["path"]?.stringValue, hub.recent()?.entries.contains(where: { $0.path == path }) == true || hub.windows()[path] != nil else { throw Problem(text: "This project is not in the list any more.") }
            hub.open(path)
            guard hub.windows()[path] != nil else { throw Problem(text: "The folder could not be opened.") }
            return .null
        case "watch":
            guard let path = message["path"]?.stringValue, let found = hub.windows()[path] else { throw Problem(text: "This project is not open on the Mac any more.") }
            watch(found)
            return .null
        case "leave":
            leave()
            return .null
        case "diff": return try await diff(message)
        case "commit": return try await commit(message)
        case "plan": return try await makePlan()
        case "push":
            guard let plan, message["commit"]?.stringValue == plan.commit, [.create, .push].contains(plan.kind) else { throw Problem(text: "Ask again what would be pushed.") }
            self.plan = nil
            try await shown().model.push(plan)
            return .null
        case "newChat":
            let chat = try shown().rightPane.addChat(continuingLast: message["continues"] == .bool(true))
            return .string(Self.id(chat))
        case "begin":
            let chat = try chat(message), id = message["resume"]?.stringValue
            guard let past = chat.past else { return .null }
            if let id { guard past.contains(where: { $0.id == id }) else { throw Problem(text: "This conversation is not in the list any more.") } }
            chat.choose(id.map { .resume($0) } ?? .new)
            return .null
        case "accounts": return try await accounts(message)
        case "accountChange":
            let (window, chat, account) = try chosen(message), change = window.change(of: chat, to: account)
            return .object(["title": .string(change.title), "text": .string(change.text), "handOver": change.handOver.map(JSONValue.string) ?? .null])
        case "useAccount": return try await useAccount(message)
        case "commands": return try await commands(message)
        case "outcome":
            guard let view = Self.terminal(of: try chat(message)) else { return .null }
            let rows = Self.rows(view)
            return .object(["text": .text(ChatPanel.outcome(of: message["text"]?.stringValue ?? "", in: rows)), "hasField": .bool(ChatPanel.hasField(rows))])
        case "newTerminal":
            guard hub.allowsTerminals else { throw Problem(text: "Terminals are turned off in VibeDiff on the Mac.") }
            return .string(Self.id(try shown().panel.addTerminal()))
        case "attach":
            guard let tab = try find(message) else { throw Problem(text: "It was closed on the Mac.") }
            if let chat = tab as? ClaudeTab {
                attach(chat, asTerminal: message["terminal"] == .bool(true))
            } else {
                guard let size = size(message) else { throw Problem(text: "It was closed on the Mac.") }
                attach(tab, size.cols, size.rows)
            }
            return .null
        case "detach":
            leaveTab()
            return .null
        case "again":
            (try find(message) as? ClaudeTab)?.startAgain()
            (try find(message) as? TerminalViewController)?.startAgain()
            return .null
        case "close": return try close(message)
        case "answer":
            try answerQuestion(message)
            return .null
        case "send":
            let names: [JSONValue] = if case .array(let list)? = message["pictures"] { list } else { [] }
            let paths = try names.map { name in
                guard let path = pictures.path(of: name.stringValue ?? "") else { throw Problem(text: "A picture is not on the Mac any more. Add it again.") }
                return path
            }
            // A message is a new chat, too.
            if let chat = tab as? ClaudeTab {
                chat.choose(.new)
                for _ in 0..<200 where !chat.isReady && chat.problem == nil { try await Task.sleep(for: .milliseconds(100)) }
                guard chat === tab else { throw Problem(text: "It was closed on the Mac.") }
            }
            return .bool(try await submit(message["text"]?.stringValue ?? "", pictures: paths))
        case "picture":
            guard let data = Data(base64Encoded: message["data"]?.stringValue ?? ""), let name = try pictures.keep(data) else { throw Problem(text: "This picture could not be read.") }
            return .string(name)
        case "chatPicture":
            guard let source = talkPictures[message["picture"]?.stringValue ?? ""] else { throw Problem(text: "This picture is not in the chat any more.") }
            guard let picture = await Self.picture(source, longest: message["isLarge"] == .bool(true) ? 1600 : 640) else { throw Problem(text: "This picture is not on the Mac any more.") }
            return .string(picture)
        case "sendNow":
            guard !isSending, tab is ClaudeTab, let view = Self.terminal(of: tab) else { throw Problem(text: "It was closed on the Mac.") }
            let rows = Self.rows(view)
            guard ChatQuestion(rows: rows) == nil, ChatPanel(rows: rows) == nil else { throw Problem(text: "Answer the question of Claude Code first.") }
            quietLooks = 0
            // Claude Code's `chat:sendNow` in the keys that every terminal can send.
            view.send(txt: "\u{18}\u{13}")
            return .null
        default:
            if ["run", "stop"].contains(action), !hub.allowsTerminals { throw Problem(text: "Terminals and scripts are turned off in VibeDiff on the Mac.") }
            guard let answer = try await parts?.work(action, message) else { throw Problem(text: project == nil ? "This project is not open on the Mac any more." : "This page is older than VibeDiff. Load it again.") }
            return answer
        }
    }

    // MARK: Projects

    private func shown() throws -> ProjectWindowController {
        guard let project else { throw Problem(text: "This project is not open on the Mac any more.") }
        return project
    }

    /// Of every account, as the start page shows them.
    private func usage(_ message: JSONValue) async -> JSONValue {
        guard let window = hub.windows().values.first else { return .array([]) }
        if message["asks"] == .bool(true), window.monitor.isAutomatic {
            let asking = window.allAccounts.map { account in
                Task {
                    if window.monitor[account].login == nil { _ = await window.askLogin(of: account) }
                    if window.monitor[account].login?.isLoggedIn == true { await window.monitor.readUsage(of: account, with: window.launcher(for: account)) }
                }
            }
            for one in asking { await one.value }
        }
        return .list(window.allAccounts.filter { window.monitor[$0].usage != nil }) { account in
            .object(["name": .string(account?.name ?? ClaudeAccounts.defaultName), "login": .string(window.login(of: account)), "usage": Self.usage(of: account, in: window)])
        }
    }

    private func projects() async -> JSONValue {
        let open = hub.windows()
        var statuses: [String: ChatStatus] = [:]
        for (path, window) in open {
            for chat in window.rightPane.chats {
                let next = await chat.status()
                // Of two that are done, the one from a moment ago.
                if let old = statuses[path], (old.kind.rawValue, -(old.since?.timeIntervalSince1970 ?? 0)) <= (next.kind.rawValue, -(next.since?.timeIntervalSince1970 ?? 0)) { continue }
                statuses[path] = next
            }
        }
        let groups = hub.recent()?.groups ?? [:]
        func group(_ path: String) -> JSONValue { groups[path].map(JSONValue.string) ?? .null }
        let first = open.sorted { $0.value.folder.lastPathComponent.localizedStandardCompare($1.value.folder.lastPathComponent) == .orderedAscending }.map { path, window -> JSONValue in
            .object(["path": .string(path), "name": .string(window.folder.lastPathComponent), "group": group(path), "place": .string((path as NSString).abbreviatingWithTildeInPath), "branch": .string(window.model.head?.title ?? ""),
                     "changes": .number(Double(window.model.files.count)), "status": (statuses[path] ?? ChatStatus()).value])
        }
        let others = (hub.recent()?.entries ?? []).filter { open[$0.path] == nil }.map { JSONValue.object(["path": .string($0.path), "name": .string($0.name), "group": group($0.path), "place": .string($0.shownPath)]) }
        return .object(["open": .array(first), "recent": .array(others), "groups": .array(Set(groups.values).sorted(by: BranchFolder.isBefore).map(JSONValue.string))])
    }

    private func watch(_ window: ProjectWindowController) {
        if project !== window || parts == nil {
            leave()
            parts = RemoteProject(window) { [weak self] name, value in await self?.send(["event": .string("look"), "at": .string(name), "value": value]) ?? false }
        }
        project = window
        plan = nil
        projectTask?.cancel()
        projectTask = Task { [weak self, weak window] in
            var last: JSONValue?
            while !Task.isCancelled {
                guard let self, let window, hub.windows().values.contains(where: { $0 === window }) else { break }
                let state = await state(of: window, withTerminals: hub.allowsTerminals)
                guard !Task.isCancelled else { return }
                if window.monitor.isAutomatic, let chat = tab as? ClaudeTab, chat.isRunning { Task { await window.monitor.readUsage(of: chat.account, with: window.launcher(for: chat.account)) } }
                if state != last, await !send(["event": .string("project"), "value": state]) { return }
                last = state
                try? await Task.sleep(for: .milliseconds(600))
            }
            if !Task.isCancelled { await self?.send(["event": .string("closed")]) }
        }
    }

    private func leave() {
        projectTask?.cancel()
        leaveTab()
        parts?.end()
        parts = nil
        project = nil
        plan = nil
    }

    private func state(of window: ProjectWindowController, withTerminals: Bool) async -> JSONValue {
        let model = window.model, id = Self.id as (NSViewController) -> String, tabID = Self.id as (ObjectIdentifier) -> String
        var statuses: [ObjectIdentifier: ChatStatus] = [:]
        for chat in window.rightPane.chats { statuses[ObjectIdentifier(chat)] = await chat.status() }
        parts?.count()
        let lines = parts?.lines ?? [:], unpushed = parts?.unpushed ?? []
        func value(_ file: ChangedFile) -> JSONValue {
            let count = lines[file.path].map { [JSONValue.count($0.added), .count($0.removed)] } ?? []
            return .array([.string(file.path), .string(RemoteProject.mark(file))] + count)
        }
        return .object([
            "name": .string(window.folder.lastPathComponent), "branch": .string(model.head?.title ?? ""), "problem": model.displayedError.map(JSONValue.string) ?? .null,
            "news": .number(Double(model.newCommits)), "isBusy": .bool(model.activity != nil), "isStopped": .bool(model.operation != nil),
            "doing": .text(model.activity?.title ?? model.operation?.title), "isRunning": .bool(window.hasRunningCommand),
            "requests": .string(window.reviews.service.requests), "waiting": .count(window.reviews.inbox?[.waiting].count ?? 0), "hasIssues": .bool(window.showsIssues),
            "hasScripts": .bool(withTerminals && model.hasScripts), "running": .count(window.runner.runningCount),
            "files": .array(model.files.map(value)),
            "unpushed": .list(unpushed) { .object(["id": .string($0.id), "short": .string($0.shortID), "subject": .string($0.subject), "author": .string($0.author), "date": .date($0.date)]) },
            "chats": .array(window.rightPane.chats.map { chat in
                .object(["id": .string(id(chat)), "was": chat.predecessor.map { .string(tabID($0)) } ?? .null, "status": (statuses[ObjectIdentifier(chat)] ?? ChatStatus()).value, "title": .string(window.rightPane.title(chat)), "account": .string(chat.account?.name ?? ClaudeAccounts.defaultName), "tool": .string(chat.tool.rawValue), "usage": Self.usage(of: chat.account, in: window), "problem": chat.problem.map(JSONValue.string) ?? .null])
            }),
            "terminals": withTerminals ? .array(window.panel.terminals.map { terminal in
                .object(["id": .string(id(terminal)), "title": .string(terminal.title ?? "Terminal"), "isBusy": .bool(terminal.hasRunningCommand),
                         "problem": terminal.isReopenBarVisible ? .string("The shell has ended.") : .null])
            }) : .null,
        ])
    }

    // MARK: Accounts

    private func chat(_ message: JSONValue) throws -> ClaudeTab {
        guard let chat = try find(message) as? ClaudeTab else { throw Problem(text: "This chat was closed.") }
        return chat
    }

    private static func usage(of account: ClaudeAccount?, in window: ProjectWindowController) -> JSONValue {
        .list(window.monitor[account].usage?.limits ?? []) { limit in
            .object(["kind": .string(limit.kind), "group": .string(limit.group), "name": .string(limit.name), "scope": .text(limit.scope), "percent": .number(limit.percent(at: .now).rounded()),
                     "resetsAt": limit.resetsAt.map(JSONValue.date) ?? .null, "severity": .string(limit.severity)])
        }
    }

    private func commands(_ message: JSONValue) async throws -> JSONValue {
        let window = try shown(), chat = try chat(message)
        // The list is Claude Code's; Codex shows its own in its terminal.
        guard chat.tool == .claude, case .success(let launch) = await window.launcher(.new) else { return .array([]) }
        return .list(await Self.commands(launch.folder, launch.using(chat.account).configDirectory)) { .array([.string($0.name), .string($0.hint), .string($0.detail)]) }
    }

    @concurrent private static func commands(_ root: URL, _ configFolder: URL) async -> [SlashCommand] { SlashCommand.all(root: root, configFolder: configFolder) }

    /// With `asks` Claude Code says who is logged in and how much of the plan is used, which takes a moment.
    private func accounts(_ message: JSONValue) async throws -> JSONValue {
        let window = try shown(), chat = try chat(message), choices = window.accountChoices(for: chat)
        await withTaskGroup(of: Void.self) { group in
            for account in choices {
                switch message["asks"]?.stringValue {
                case "login": group.addTask { _ = await window.askLogin(of: account) }
                // Only somebody who is logged in has a plan.
                case "usage" where window.monitor[account].login?.isLoggedIn != false: group.addTask { await window.monitor.readUsage(of: account, pause: .seconds(30), with: window.launcher(for: account)) }
                default: break
                }
            }
        }
        return .list(choices) { account in
            .object(["id": .string(account?.id ?? ProjectStore.defaultAccount), "name": .string(account?.name ?? ClaudeAccounts.defaultName),
                     "login": .string(window.login(of: account)), "tool": .string((account?.tool ?? .claude).rawValue), "usage": Self.usage(of: account, in: window), "isCurrent": .bool(account?.id == chat.account?.id)])
        }
    }

    private func chosen(_ message: JSONValue) throws -> (ProjectWindowController, ClaudeTab, ClaudeAccount?) {
        let window = try shown(), chat = try chat(message)
        guard let id = message["account"]?.stringValue, let account = window.accountChoices(for: chat).first(where: { ($0?.id ?? ProjectStore.defaultAccount) == id }) else {
            throw Problem(text: "This account is not in the list any more.")
        }
        return (window, chat, account)
    }

    private func useAccount(_ message: JSONValue) async throws -> JSONValue {
        let (window, chat, account) = try chosen(message), handsOver = message["handsOver"] == .bool(true)
        if handsOver {
            guard await window.askLogin(of: account)?.isLoggedIn != false else {
                throw Problem(text: "\u{201C}\(account?.name ?? ClaudeAccounts.defaultName)\u{201D} is not logged in. Log in on the Mac first; nothing was changed.")
            }
            guard chat.conversation != nil else { throw Problem(text: "There is no conversation to go on with. Nothing was changed.") }
        }
        let next = window.switchAccount(of: chat, to: account, handsOver: handsOver)
        if next !== chat, chat === tab { leaveTab() }
        return .string(Self.id(next))
    }

    // MARK: Changes

    private func file(_ path: String) throws -> ChangedFile {
        guard let file = try shown().model.allChanges.first(where: { $0.path == path }) else { throw Problem(text: "\(path) has no changes any more.") }
        return file
    }

    private func diff(_ message: JSONValue) async throws -> JSONValue {
        let file = try file(message["path"]?.stringValue ?? ""), model = try shown().model, isWhole = message["whole"] == .bool(true)
        // What was typed on the Mac is part of it.
        model.saveText()
        switch try await model.read({ try await $0.load(file, since: model.baseCommit ?? "HEAD") }) {
        case .message(let text): return .object(["message": .string(text)])
        case .diff(let diff): return await Task.detached { RemoteDiff.value(diff, path: file.path, oldPath: file.oldPath, isWhole: isWhole) }.value
        }
    }

    private func commit(_ message: JSONValue) async throws -> JSONValue {
        guard case .array(let paths)? = message["paths"], let text = message["message"]?.stringValue, text.contains(where: { !$0.isWhitespace }), !paths.isEmpty else { throw Problem(text: "Choose files and write a message.") }
        try await shown().model.commit(try paths.map { try file($0.stringValue ?? "") }, message: text)
        return .null
    }

    private func makePlan() async throws -> JSONValue {
        plan = nil
        guard let found = try await shown().model.pushPlan() else { return .object(["text": .string("Nothing to push")]) }
        let target = "\(found.remote)/\(found.branch)"
        let refusal: String? = switch found.kind {
        case .nothing: "Nothing to push"
        case .behind: "\(target) has commits that this branch does not have. Pull on the Mac first."
        case .protected: "\(target) has commits that this branch does not have. Pull on the Mac first. VibeDiff never force pushes to this branch."
        case .force: "\(target) has other commits, so this would be a force push. That is only possible in VibeDiff on the Mac."
        case .create, .push: nil
        }
        if let refusal { return .object(["text": .string(refusal)]) }
        plan = found
        return .object(["commit": .string(found.commit), "target": .string(target), "isNew": .bool(found.kind == .create),
                        "count": .number(Double(found.ahead)), "commits": .array(found.commits.map(JSONValue.string))])
    }

    // MARK: Terminals

    static func id(_ tab: NSViewController) -> String { id(ObjectIdentifier(tab)) }
    private static func id(_ tab: ObjectIdentifier) -> String { String(UInt(bitPattern: tab.hashValue), radix: 36) }

    private func find(_ message: JSONValue) throws -> NSViewController? {
        let window = try shown()
        let tabs: [NSViewController] = window.rightPane.chats + (hub.allowsTerminals ? window.panel.terminals + window.runner.runs : [])
        return tabs.first { Self.id($0) == message["tab"]?.stringValue }
    }

    private static func terminal(of tab: NSViewController?) -> ProjectTerminalView? {
        ((tab as? ClaudeTab)?.terminalView ?? (tab as? TerminalViewController)?.terminalView ?? (tab as? ScriptRun)?.terminalView) as? ProjectTerminalView
    }

    private func size(_ message: JSONValue) -> (cols: Int, rows: Int)? {
        guard case .number(let cols)? = message["cols"], case .number(let rows)? = message["rows"], (20...400).contains(cols), (4...200).contains(rows) else { return nil }
        return (Int(cols), Int(rows))
    }

    private func lend() {
        // A chat keeps the size it has on the Mac.
        guard !(tab is ClaudeTab), let view = Self.terminal(of: tab) else { return }
        view.lend(to: ObjectIdentifier(self), cols: size.cols, rows: size.rows)
        lent = view
    }

    private func resize(_ cols: Int, _ rows: Int) {
        guard let tab, !(tab is ClaudeTab), size != (cols, rows) || lent?.lender != ObjectIdentifier(self) else { return }
        size = (cols, rows)
        lend()
        quietLooks = 0
    }

    private func show(_ tab: NSViewController) {
        leaveTab()
        self.tab = tab
        if !tab.isViewLoaded || tab.view.window == nil, tab.view.bounds.width < 100 { tab.view.setFrameSize(NSSize(width: 800, height: 600)) }
        quietLooks = 0
    }

    private func attach(_ tab: NSViewController, _ cols: Int, _ rows: Int) {
        show(tab)
        size = (cols, rows)
        lend()
        (tab as? TerminalViewController)?.startUnseen()
        followScreen(of: tab)
    }

    private func attach(_ chat: ClaudeTab, asTerminal: Bool) {
        show(chat)
        chat.startUnseen()
        // Codex writes no conversation that could be read: its chat is its terminal.
        if asTerminal || chat.tool == .codex { followScreen(of: chat) } else { followConversation(of: chat) }
    }

    /// Messages instead of the terminal: the conversation from its file, and a question from the screen.
    private func followConversation(of chat: ClaudeTab) {
        screenTask = Task { [weak self, weak chat] in
            var conversation: ChatConversation?, sent: [JSONValue] = [], last: JSONValue?
            while !Task.isCancelled {
                guard let self, let chat, let view = Self.terminal(of: chat) else { return }
                let record = chat.record, root = view.folder
                let (next, isNew, screen, suggestion) = await Self.read(conversation ?? ChatConversation(root: root ?? URL(filePath: "/")), root == nil ? nil : record?.conversation, view)
                guard !Task.isCancelled else { return }
                if root != nil { conversation = next }
                if isNew { talkPictures = next.pictures }
                let asked = ChatQuestion(rows: screen)
                if asked != question?.value {
                    questions += 1
                    question = asked.map { ($0, questions) }
                }
                let panel = asked == nil ? ChatPanel(rows: screen) : nil
                let isWorking = chat.isRunning && asked == nil && panel == nil && !next.isInterrupted && (record?.isWorking == true || screen.contains { $0.contains("esc to interrupt") })
                var state: [String: JSONValue] = ["isWorking": .bool(isWorking), "isStarting": .bool(!chat.isRunning && chat.problem == nil)]
                if let past = chat.past {
                    state["past"] = .list(past) { .object(["id": .string($0.id), "title": .string($0.title), "date": .date($0.date), "branch": .string($0.branch)]) }
                }
                if let question { state["question"] = Self.value(question.value, question.number) }
                if let suggestion, asked == nil, panel == nil, !isWorking { state["suggestion"] = .string(suggestion) }
                if let panel { state["panel"] = .string(panel.rows.joined(separator: "\n")) }
                if isNew || last != .object(state) {
                    last = .object(state)
                    if isNew || sent.isEmpty {
                        let items = await Self.page(next), same = zip(items, sent).prefix { $0 == $1 }.count
                        sent = items
                        (state["from"], state["items"]) = (.number(Double(same)), .array(Array(items[same...])))
                    }
                    guard !Task.isCancelled, await send(["event": .string("chat"), "tab": .string(Self.id(chat)), "value": .object(state)]) else { return }
                    quietLooks = 0
                } else { quietLooks += 1 }
                try? await Task.sleep(for: .milliseconds(quietLooks < 100 ? 200 : 600))
            }
        }
    }

    @concurrent private static func read(_ conversation: ChatConversation, _ file: URL?, _ view: TerminalView) async -> (ChatConversation, Bool, [String], String?) {
        var conversation = conversation
        let isNew = conversation.read(file)
        let (rows, suggestion) = look(view)
        return (conversation, isNew, rows, suggestion?.text)
    }

    private nonisolated static func look(_ view: TerminalView) -> ([String], ChatSuggestion?) {
        guard let screen = view.terminalContentSnapshot(region: .history(maximumScrollbackRows: 0)) else { return ([], nil) }
        let rows = screen.rows.map(\.text)
        return (rows, ChatSuggestion(rows: rows) { row in
            screen.rows[row].cells.filter { $0.width > 0 || !$0.isBlank }.map { ($0.isBlank ? " " : $0.text, look(of: $0.attribute)) }
        })
    }

    private nonisolated static func look(of attribute: Attribute) -> ChatSuggestion.Look {
        if attribute.style.contains(.inverse) { return .cursor }
        if attribute.style.contains(.dim) { return .faint }
        switch attribute.fg {
        case .trueColor(let red, let green, let blue): return max(red, green, blue) < 170 && max(red, green, blue) - min(red, green, blue) < 16 ? .faint : .plain
        case .ansi256(let code): return code == 8 || (236...249).contains(code) ? .faint : .plain
        case .defaultColor, .defaultInvertedColor: return .plain
        }
    }

    @concurrent private static func picture(_ source: ChatConversation.PictureSource, longest: Int) async -> String? {
        guard let data = source.data() else { return nil }
        return await RemoteProject.picture(data, longest: longest)
    }

    @concurrent private static func page(_ conversation: ChatConversation) async -> [JSONValue] { conversation.page() }

    private static func value(_ question: ChatQuestion, _ number: Int) -> JSONValue {
        .object(["number": .number(Double(number)), "text": .string(question.text.joined(separator: "\n")), "command": question.command.map { .array($0.map(JSONValue.string)) } ?? .null, "isFree": .bool(question.free != nil),
                 "answers": .array(question.answers.filter { $0 != question.free }.map { .object(["number": .number(Double($0.number)), "title": .string($0.title), "detail": .string($0.detail)]) })])
    }

    private static func rows(_ view: TerminalView) -> [String] { view.terminalContentSnapshot(region: .history(maximumScrollbackRows: 0))?.rows.map(\.text) ?? [] }

    /// Only for the question that the page showed, and only while it is still on the screen.
    private func answerQuestion(_ message: JSONValue) throws {
        guard let question, message["question"] == .number(Double(question.number)), let view = Self.terminal(of: tab), ChatQuestion(rows: Self.rows(view)) == question.value else {
            throw Problem(text: "Claude Code asks something else by now.")
        }
        quietLooks = 0
        if message["answer"] == .null { return view.send(txt: "\u{1B}") }
        guard case .number(let number)? = message["answer"], number < 10, question.value.answers.contains(where: { Double($0.number) == number }) else { throw Problem(text: "Answer this one in the terminal.") }
        view.send(txt: String(Int(number)))
    }

    private func followScreen(of tab: NSViewController) {
        screenTask = Task { [weak self, weak tab] in
            var feed = ScreenFeed()
            weak var view = Self.terminal(of: tab)
            while !Task.isCancelled {
                guard let self, let tab else { return }
                guard let now = Self.terminal(of: tab) else {
                    // A script that is about to start has none yet.
                    guard tab is ScriptRun else { return }
                    try? await Task.sleep(for: .milliseconds(200))
                    continue
                }
                // It was started again.
                if now !== view {
                    (feed, view) = (ScreenFeed(), now)
                    lend()
                }
                let (next, message) = await Self.look(feed, now)
                guard !Task.isCancelled else { return }
                feed = next
                if let message {
                    quietLooks = 0
                    guard await send(["event": .string("screen"), "tab": .string(Self.id(tab)), "value": message]) else { return }
                } else { quietLooks += 1 }
                try? await Task.sleep(for: .milliseconds(quietLooks < 50 ? 40 : 200))
            }
        }
    }

    @concurrent private static func look(_ feed: ScreenFeed, _ view: TerminalView) async -> (ScreenFeed, JSONValue?) {
        var feed = feed
        let message = feed.next(view)
        return (feed, message)
    }

    private func leaveTab() {
        screenTask?.cancel()
        screenTask = nil
        lent?.takeBack(from: ObjectIdentifier(self))
        lent = nil
        tab = nil
        question = nil
    }

    /// Terminals were turned off.
    func leaveTerminal() { if !(tab is ClaudeTab) { leaveTab() } }

    private func close(_ message: JSONValue) throws -> JSONValue {
        guard let found = try find(message) else { return .null }
        if let terminal = found as? TerminalViewController, terminal.hasRunningCommand, message["isSure"] != .bool(true) { return .string("busy") }
        if found === tab { leaveTab() }
        if let chat = found as? ClaudeTab { try shown().rightPane.close(chat) } else { try shown().panel.close(found) }
        return .null
    }

    private func key(_ message: JSONValue) {
        guard !isSending, let view = Self.terminal(of: tab) else { return }
        quietLooks = 0
        switch message["key"]?.stringValue {
        case "up": view.sendKeyUp()
        case "down": view.sendKeyDown()
        case "left": view.sendKeyLeft()
        case "right": view.sendKeyRight()
        case "home": view.sendKeyHome()
        case "end": view.sendKeyEnd()
        default:
            guard let text = message["text"]?.stringValue, text.utf8.count <= 100_000 else { return }
            guard message["isPaste"] == .bool(true) else { return view.send(txt: text) }
            let clean = Self.withoutControls(text)
            view.send(txt: view.terminalInputStateSnapshot()?.bracketedPasteMode == true ? "\u{1B}[200~" + clean + "\u{1B}[201~" : clean.replacing("\n", with: "\r"))
        }
    }

    /// Return follows only when the terminal shows the text: a question of Claude Code would take it for a yes.
    private func submit(_ given: String, pictures: [String]) async throws -> Bool {
        guard !isSending, let view = Self.terminal(of: tab) else { throw Problem(text: "It was closed on the Mac.") }
        var text = Self.withoutControls(given)
        // With a space after it Return takes the command itself, and not another one from the list that opens there.
        if tab is ClaudeTab, text.wholeMatch(of: /\/\S+/) != nil { text += " " }
        let hasText = text.contains { !$0.isWhitespace }
        guard hasText || !pictures.isEmpty else { return false }
        guard pictures.isEmpty || tab is ClaudeTab else { throw Problem(text: "Only a chat takes pictures.") }
        isSending = true
        defer { isSending = false }
        quietLooks = 0
        guard tab is ClaudeTab else {
            view.send(txt: text.replacing("\n", with: "\r") + "\r")
            return true
        }
        if let asked = ChatQuestion(rows: Self.rows(view)) {
            // Its keys would answer it.
            guard pictures.isEmpty, let free = asked.free, free.number < 10 else { return false }
            view.send(txt: String(free.number))
            try await Task.sleep(for: .milliseconds(250))
        }
        // Return would choose something in it.
        guard ChatPanel(rows: Self.rows(view)) == nil else { return false }
        let last = text.filter { !$0.isWhitespace }.suffix(8), before = Self.screen(view), pasted = "[Pastedtext"
        let counts = (before.ranges(of: last).count, before.ranges(of: pasted).count)
        // A command is typed as a person would, or Claude Code may take it for a pasted text.
        let takesPaste = view.terminalInputStateSnapshot()?.bracketedPasteMode == true, isBracketed = takesPaste && !(text.hasPrefix("/") && !text.contains("\n"))
        guard hasText else {
            guard takesPaste, try await add(pictures, to: view) else { return false }
            view.send(txt: "\r")
            return true
        }
        guard pictures.isEmpty || takesPaste else { return false }
        view.send(txt: isBracketed ? "\u{1B}[200~" + text + "\u{1B}[201~" : text.replacing("\n", with: " "))
        for _ in 0..<25 {
            try await Task.sleep(for: .milliseconds(50))
            let now = Self.screen(view)
            guard now.ranges(of: last).count > counts.0 || now.ranges(of: pasted).count > counts.1 else { continue }
            try await Task.sleep(for: .milliseconds(80))
            guard try await add(pictures, to: view) else { return false }
            view.send(txt: "\r")
            return true
        }
        return false
    }

    /// Each as its path, which Claude Code replaces with a mark once it has read the file.
    private func add(_ pictures: [String], to view: ProjectTerminalView) async throws -> Bool {
        for path in pictures {
            let before = RemotePictures.marks(in: Self.screen(view))
            view.send(txt: "\u{1B}[200~" + path + "\u{1B}[201~")
            var isTaken = false
            for _ in 0..<100 where !isTaken {
                try await Task.sleep(for: .milliseconds(50))
                let now = RemotePictures.marks(in: Self.screen(view))
                isTaken = now.count > before.count || !Set(now).isSubset(of: before)
            }
            guard isTaken else { throw Problem(text: "Claude Code did not take the picture. Look at its terminal with +.") }
        }
        if !pictures.isEmpty { try await Task.sleep(for: .milliseconds(80)) }
        return true
    }

    private static func withoutControls(_ text: String) -> String {
        var clean = String.UnicodeScalarView()
        clean.append(contentsOf: text.replacing("\r\n", with: "\n").unicodeScalars.filter { $0 == "\n" || $0 == "\t" || $0.properties.generalCategory != .control })
        return String(clean)
    }

    /// Without spaces and line breaks, which depend on the width, and without a suggestion, which can be the same text.
    private static func screen(_ view: ProjectTerminalView) -> String {
        var (rows, suggestion) = look(view)
        if let suggestion { rows.removeSubrange(suggestion.rows) }
        return rows.joined().filter { !$0.isWhitespace && $0 != "\u{2502}" }
    }
}
