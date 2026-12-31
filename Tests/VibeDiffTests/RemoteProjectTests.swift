import AppKit
import Foundation
import Testing
import VibeDiffTestSupport
@testable import VibeDiff
@testable import VibeDiffCore

/// What the page asks of a project, besides its changes and chats.
@Suite(.serialized) @MainActor
struct RemoteProjectTests {
    private final class Sent { var values: [(name: String, value: JSONValue)] = [] }

    private func object(_ values: [String: JSONValue]) -> JSONValue { .object(values) }
    private func list(_ value: JSONValue?) -> [JSONValue] { if case .array(let list)? = value { list } else { [] } }

    private func open(_ fixture: WindowFixture, reviews: ReviewMonitors = ReviewMonitors(), linear: LinearMonitor = LinearMonitor()) async -> (ProjectWindowController, RemoteProject, Sent) {
        let controller = fixture.open(command: nil, reviews: reviews, linear: linear), sent = Sent()
        #expect(await waitUntil { controller.model.hasList })
        return (controller, RemoteProject(controller) { name, value in sent.values.append((name, value)); return true }, sent)
    }

    @Test func filesAreListedFoundAndRead() async throws {
        let fixture = WindowFixture()
        defer { fixture.tearDown() }
        fixture.write("docs/guide.md", "# Tea\n\nHot.\n")
        fixture.makeRepo(changing: ["src/menu/a.ts": [3]])
        let (_, project, _) = await open(fixture)
        defer { project.end() }

        let folders = try #require(try await project.work("folders", object(["paths": .array([.string(""), .string("src/menu")])])))
        #expect(list(folders[""]).contains(.array([.string("src"), .bool(true), .string("\u{2022}")])))
        #expect(folders["src/menu"] == .array([.array([.string("a.ts"), .bool(false), .string("M")])]))

        #expect(try await project.work("find", object(["text": .string("menu")])) == .array([.string("src/menu/"), .string("src/menu/a.ts")]))
        #expect(try await project.work("find", object(["text": .string("a.ts")])) == .array([.string("src/menu/a.ts")]))

        let file = try #require(try await project.work("file", object(["path": .string("src/menu/a.ts")])))
        #expect(list(file["rows"]).count > 2 && file["blocks"] == nil)
        await #expect(throws: RemoteProblem.self) { _ = try await project.work("file", object(["path": .string("../outside")])) }
        await #expect(throws: RemoteProblem.self) { _ = try await project.work("file", object(["path": .string(".git/config")])) }
        #expect(try await project.work("unheard of", .object([:])) == nil)
    }

    @Test func ignoredFilesAreThereAsOnTheMac() async throws {
        let fixture = WindowFixture()
        defer { fixture.tearDown() }
        fixture.write(".gitignore", ".env\n")
        fixture.makeRepo(changing: ["a.ts": [3]])
        fixture.write(".env", "TEA=1\n")
        let (_, project, _) = await open(fixture)
        defer { project.end() }
        let folders = try #require(try await project.work("folders", object(["paths": .array([.string(""), .string("../")])])))
        #expect(list(folders[""]).contains(.array([.string(".env"), .bool(false), .string(""), .bool(true)])) && folders["../"] == nil)
        #expect(try await project.work("find", object(["text": .string(".env")])) == .array([.string(".env")]))
        #expect(try await list(project.work("file", object(["path": .string(".env")]))?["rows"]).count == 1)
        await #expect(throws: RemoteProblem.self) { _ = try await project.work("file", object(["path": .string(".env/../../outside")])) }
    }

    @Test func filesAreMadeRenamedAndDeleted() async throws {
        let fixture = WindowFixture()
        defer { fixture.tearDown() }
        fixture.makeRepo(changing: ["src/a.ts": [3]])
        let (controller, project, _) = await open(fixture), trash = try TemporaryFolder()
        defer { project.end() }
        controller.model.moveToTrash = { try FileManager.default.moveItem(at: $0, to: trash.url.appendingPathComponent($0.lastPathComponent)) }
        func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: fixture.folder.appendingPathComponent(path).path) }
        #expect(try await project.work("createFile", object(["path": .string("src"), "name": .string("tax/rates.ts")])) == .string("src/tax/rates.ts") && exists("src/tax/rates.ts"))
        #expect(try await project.work("createFolder", object(["path": .string("src"), "name": .string("empty")])) == .string("src/empty") && exists("src/empty"))
        let inside = try #require(try await project.work("folders", object(["paths": .array([.string("src")])])))
        #expect(list(inside["src"]).contains(.array([.string("empty"), .bool(true), .string("")])))
        #expect(try await project.work("renameFile", object(["path": .string("src/a.ts"), "name": .string("b.ts")])) == .string("src/b.ts") && exists("src/b.ts") && !exists("src/a.ts"))
        for (action, path, name) in [("createFile", "src", "b.ts"), ("createFile", "../", "x"), ("createFile", ".git", "x"), ("renameFile", "src/b.ts", "tax/b.ts"), ("renameFile", ".git", "x"), ("deleteFile", ".git/config", ""), ("deleteFile", "src/../../x", "")] {
            await #expect(throws: RemoteProblem.self, "\(action) \(path)") { _ = try await project.work(action, object(["path": .string(path), "name": .string(name)])) }
        }
        _ = try await project.work("deleteFile", object(["path": .string("src/b.ts")]))
        #expect(!exists("src/b.ts") && FileManager.default.fileExists(atPath: trash.url.appendingPathComponent("b.ts").path))
    }

    @Test func textIsFoundInAllFilesOrInOneFolder() async throws {
        let fixture = WindowFixture()
        defer { fixture.tearDown() }
        fixture.write("docs/guide.md", "  Hot tea\nteapot\n")
        fixture.write("src/tea.ts", "const tea = 1\n")
        fixture.makeRepo(changing: ["a.ts": [3]])
        let (_, project, _) = await open(fixture)
        defer { project.end() }
        func files(_ more: [String: JSONValue]) async throws -> [JSONValue] { list(try await project.work("search", object(["text": .string("tea")].merging(more) { $1 }))?["files"]) }

        let all = try await files([:])
        #expect(all.map { list($0).first } == [.string("docs/guide.md"), .string("src/tea.ts")])
        #expect(all.first == .array([.string("docs/guide.md"), .array([
            .array([.number(1), .array([.string("Hot "), .array([.string("tea"), .number(0), .bool(true)])])]),
            .array([.number(2), .array([.array([.string("tea"), .number(0), .bool(true)]), .string("pot")])]),
        ])]))
        #expect(try await files(["folder": .string("src")]).count == 1)
        #expect(list(list(try await files(["wholeWords": .bool(true)]).first).last).count == 1)
        #expect(try await project.work("search", object(["text": .string(" ")]))?["files"] == .array([]))
    }

    @Test func theLogOpensOnlyWhatItListed() async throws {
        let fixture = WindowFixture()
        defer { fixture.tearDown() }
        fixture.makeRepo(changing: ["a.ts": [3]])
        let (_, project, _) = await open(fixture)
        defer { project.end() }
        await #expect(throws: RemoteProblem.self) { _ = try await project.work("commitFiles", object(["commit": .string("HEAD")])) }
        let log = try #require(try await project.work("log", object(["skip": .number(0)]))), commit = try #require(list(log["commits"]).first?["id"])
        #expect(log["hasMore"] == .bool(false))
        // The first commit of a branch: in the first lane, with nothing beside or above it.
        #expect(list(list(log["commits"]).first?["lanes"]).prefix(3) == [.number(0), .array([]), .array([])])
        let files = try #require(try await project.work("commitFiles", object(["commit": commit])))
        #expect(list(files["files"]).contains(.array([.string("a.ts"), .string("A")])))
        let diff = try #require(try await project.work("commitDiff", object(["commit": commit, "path": .string("a.ts")])))
        #expect(diff["removed"] == .number(0) && !list(diff["rows"]).isEmpty)
        await #expect(throws: RemoteProblem.self) { _ = try await project.work("commitDiff", object(["commit": commit, "path": .string("b.ts")])) }
    }

    @Test func branchesAreMadeSwitchedAndDeleted() async throws {
        let fixture = WindowFixture()
        defer { fixture.tearDown() }
        fixture.makeRepo(changing: ["a.ts": [3]])
        let (controller, project, _) = await open(fixture)
        defer { project.end() }
        func names() async throws -> [String] { list(try await project.work("branches", .object([:]))?["branches"]).compactMap { $0["name"]?.stringValue } }
        let first = try #require(try await project.work("branches", .object([:]))?["current"]?.stringValue)

        _ = try await project.work("newBranch", object(["name": .string("tea")]))
        #expect(await waitUntil { controller.model.head == .branch("tea") })
        #expect(try await names().sorted() == [first, "tea"].sorted())
        _ = try await project.work("switch", object(["reference": .string("refs/heads/" + first)]))
        #expect(await waitUntil { controller.model.head == .branch(first) })
        _ = try await project.work("rename", object(["reference": .string("refs/heads/tea"), "name": .string("coffee")]))
        #expect(try await names().contains("coffee"))
        _ = try await project.work("deleteBranch", object(["reference": .string("refs/heads/coffee")]))
        #expect(try await names() == [first])
        // The page showed another branch than the one that is there now.
        await #expect(throws: (any Error).self) { _ = try await project.work("merge", object(["reference": .string("refs/heads/" + first), "current": .string("tea")])) }
    }

    @Test func onlyListedScriptsRun() async throws {
        let fixture = WindowFixture()
        defer { fixture.tearDown() }
        fixture.makeRepo(changing: ["a.ts": [3]])
        let (_, project, _) = await open(fixture)
        defer { project.end() }
        await #expect(throws: RemoteProblem.self) { _ = try await project.work("run", object(["name": .string("rm"), "folder": .string("")])) }
        await #expect(throws: RemoteProblem.self) { _ = try await project.work("run", object(["name": .string("../a.sh"), "folder": .string(""), "isFile": .bool(true)])) }
    }

    @Test func pullRequestsAreSentWhileTheyAreLookedAt() async throws {
        let gh = try FakeGitHub(), pull = FakeGitHub.pull(12, "Coupons"), head = String(repeating: "a", count: 40), base = String(repeating: "c", count: 40)
        try gh.answer("--method POST", "{}")
        try gh.answerInbox(waiting: [pull])
        try gh.answerDetails(FakeGitHub.details(pull))
        try gh.answer("/pulls/12/files", "{\"filename\":\"src/cart.ts\",\"status\":\"modified\",\"additions\":1,\"deletions\":1}\n")
        try gh.answer("/compare/", base)
        try gh.answer("cart.ts?ref=\(base)", "one\ntwo\n")
        try gh.answer("cart.ts?ref=\(head)", "one\n2\n")
        let fixture = WindowFixture()
        defer { fixture.tearDown() }
        fixture.makeRepo(changing: ["a.ts": [3]])
        fixture.git(["remote", "add", "origin", "git@github.com:shop/coffee.git"])
        // The app is behind others: a phone still sees them.
        let reviews = ReviewMonitors(make: { source in
            ReviewMonitor(source, pauses: .init(list: .milliseconds(100), open: .milliseconds(100), idle: .seconds(600)), isActive: { false }, connect: { GitHubClient(repositories: source.repositories, environment: gh.environment) })
        })
        let (_, project, sent) = await open(fixture, reviews: reviews)
        defer { project.end() }
        let id = object(["repository": .string("shop/coffee"), "number": .number(12)])
        await #expect(throws: RemoteProblem.self) { _ = try await project.work("review", object(["pull": id, "answer": .string("approve"), "commit": .string(head)])) }

        _ = try await project.work("look", object(["list": .string("pulls")]))
        #expect(await waitUntil { sent.values.contains { $0.name == "pulls" && self.list(self.list($0.value["groups"]).first?["pulls"]).first?["title"] == .string("Coupons") } })
        _ = try await project.work("look", object(["pull": id]))
        #expect(await waitUntil { sent.values.contains { $0.name == "pull" && $0.value["commit"] == .string(head) && self.list($0.value["files"]).count == 1 } })
        let diff = try #require(try await project.work("pullDiff", object(["pull": id, "path": .string("src/cart.ts")])))
        #expect(diff["added"] == .number(1) && diff["removed"] == .number(1))

        // Another commit than the one that was on the page.
        await #expect(throws: RemoteProblem.self) { _ = try await project.work("review", object(["pull": id, "answer": .string("approve"), "commit": .string(base)])) }
        await #expect(throws: RemoteProblem.self) { _ = try await project.work("mergePull", object(["pull": id, "method": .string("squash"), "commit": .string(base)])) }
        #expect(gh.calls("--method POST").isEmpty && gh.calls("--method PUT").isEmpty)
        _ = try await project.work("review", object(["pull": id, "answer": .string("approve"), "commit": .string(head)]))
        #expect(gh.calls("--method POST").count == 1)
    }

    @Test(arguments: [true, false]) func onlyTheAuthorAsksForAReview(isOwn: Bool) async throws {
        let gh = try FakeGitHub(), pull = FakeGitHub.pull(12, "Coupons")
        try gh.answerInbox(waiting: [pull])
        try gh.answerDetails(FakeGitHub.details(pull, ["viewerDidAuthor": isOwn]))
        try gh.answer("/pulls/12/files", "")
        try gh.answer("/assignees", "an\nbinh\n")
        try gh.answer("/requested_reviewers", "{}")
        let fixture = WindowFixture()
        defer { fixture.tearDown() }
        fixture.makeRepo(changing: ["a.ts": [3]])
        fixture.git(["remote", "add", "origin", "git@github.com:shop/coffee.git"])
        let reviews = ReviewMonitors(make: { source in
            ReviewMonitor(source, pauses: .init(list: .milliseconds(100), open: .milliseconds(100), idle: .seconds(600)), isActive: { false }, connect: { GitHubClient(repositories: source.repositories, environment: gh.environment) })
        })
        let (_, project, sent) = await open(fixture, reviews: reviews)
        defer { project.end() }
        let id = object(["repository": .string("shop/coffee"), "number": .number(12)])
        func asking(_ name: String) -> JSONValue { object(["pull": id, "people": .array([object(["name": .string(name), "isTeam": .bool(false)])])]) }
        _ = try await project.work("look", object(["list": .string("pulls")]))
        #expect(await waitUntil { sent.values.contains { $0.name == "pulls" && !self.list(self.list($0.value["groups"]).first?["pulls"]).isEmpty } })
        _ = try await project.work("look", object(["pull": id]))
        #expect(await waitUntil { sent.values.contains { $0.name == "pull" && $0.value["canAsk"] == .bool(isOwn) } })
        guard isOwn else {
            await #expect(throws: RemoteProblem.self) { _ = try await project.work("people", object(["pull": id])) }
            await #expect(throws: RemoteProblem.self) { _ = try await project.work("askPeople", asking("an")) }
            return #expect(gh.calls("requested_reviewers").isEmpty)
        }
        #expect(list(try await project.work("people", object(["pull": id]))).map { $0["name"] } == [.string("an"), .string("binh")])
        await #expect(throws: RemoteProblem.self) { _ = try await project.work("askPeople", asking("somebody")) }
        #expect(gh.calls("requested_reviewers").isEmpty)
        _ = try await project.work("askPeople", asking("binh"))
        #expect(gh.calls("requested_reviewers").last?.contains(#""binh""#) == true)
    }

    @Test(arguments: [true, false]) func aPullRequestComesWithItsPeopleChecksAndIssue(showsIssues: Bool) async throws {
        let gh = try FakeGitHub(), linear = try FakeGitHub("curl"), folder = try TemporaryFolder(), pull = FakeGitHub.pull(12, "Coupons"), cups = FakeLinear.issue(7, "Count cups")
        try gh.answerInbox(waiting: [pull])
        try gh.answerDetails(FakeGitHub.details(pull, [
            "headRefName": "mai/tea-7-count-cups",
            "reviewRequests": ["nodes": [["requestedReviewer": ["login": "linh"]], ["requestedReviewer": ["name": "kitchen"]]]],
            "rollup": ["contexts": ["nodes": [["name": "test", "status": "COMPLETED", "conclusion": "SUCCESS", "detailsUrl": "https://example.com/1"], ["name": "lint", "status": "COMPLETED", "conclusion": "FAILURE", "detailsUrl": "file:///etc"]]]],
        ]))
        try gh.answer("/pulls/12/files", "")
        try linear.answerHTTP("assignedIssues", FakeLinear.inbox([FakeLinear.issue(9, "Later")]))
        try linear.answerHTTP("\"id\":\"TEA-7\"", FakeLinear.details(cups))
        let fixture = WindowFixture(), file = folder.url.appendingPathComponent("test.keychain-db").path
        defer { fixture.tearDown() }
        try makeKeychain(file)
        let key = KeychainToken(name: "VibeDiff test", keychain: file)
        try await key.write("lin_api_test")
        fixture.storage.write(true, "VibeDiff.usesLinear")
        fixture.makeRepo(changing: ["a.ts": [3]])
        fixture.git(["remote", "add", "origin", "git@github.com:shop/coffee.git"])
        let reviews = ReviewMonitors(make: { source in
            ReviewMonitor(source, pauses: .init(list: .milliseconds(100), open: .milliseconds(100), idle: .seconds(600)), isActive: { false }, connect: { GitHubClient(repositories: source.repositories, environment: gh.environment) })
        })
        let issues = LinearMonitor(key: key, storage: fixture.storage, pauses: .init(list: .milliseconds(100), open: .milliseconds(100)), isActive: { false }) {
            LinearClient(key: $0, environment: linear.environment, executable: linear.executable)
        }
        let (controller, project, sent) = await open(fixture, reviews: reviews, linear: issues)
        defer { project.end() }
        controller.setLinear(.init(isShown: showsIssues))
        _ = try await project.work("look", object(["list": .string("pulls")]))
        #expect(await waitUntil { sent.values.contains { $0.name == "pulls" && !self.list(self.list($0.value["groups"]).first?["pulls"]).isEmpty } })
        _ = try await project.work("look", object(["pull": object(["repository": .string("shop/coffee"), "number": .number(12)])]))
        #expect(await waitUntil { sent.values.contains { $0.name == "pull" && $0.value["head"] == .string("mai/tea-7-count-cups") } })
        func shown() -> JSONValue? { sent.values.last { $0.name == "pull" }?.value }
        #expect(shown()?["reviewers"] == .array([.array([.string("linh"), .string("Waiting"), .bool(false)]), .array([.string("kitchen"), .string("Waiting"), .bool(true)])]))
        #expect(shown()?["checks"] == .array([.array([.string("test"), .string("passed"), .string("https://example.com/1")]), .array([.string("lint"), .string("failed"), .null])]))
        guard showsIssues else {
            await pump(0.6)
            #expect(shown()?["issue"] == .null)
            return #expect(linear.calls.isEmpty)
        }
        #expect(await waitUntil { shown()?["issue"]?["number"] == .string("TEA-7") })
        #expect(shown()?["issue"]?["title"] == .string("Count cups"))
    }

    @Test func aLineOfAPullRequestIsCommentedOn() async throws {
        let gh = try FakeGitHub(), pull = FakeGitHub.pull(12, "Coupons"), base = String(repeating: "c", count: 40), head = String(repeating: "a", count: 40)
        try gh.answer("--method POST", "{}")
        try gh.answerInbox(waiting: [pull])
        try gh.answerDetails(FakeGitHub.details(pull))
        try gh.answer("/pulls/12/files", "{\"filename\":\"src/cart.ts\",\"status\":\"modified\",\"additions\":1,\"deletions\":1}\n")
        try gh.answer("/compare/", base)
        try gh.answer("cart.ts?ref=\(base)", (1...20).map { "line \($0)\n" }.joined())
        try gh.answer("cart.ts?ref=\(head)", (1...20).map { $0 == 10 ? "new\n" : "line \($0)\n" }.joined())
        let fixture = WindowFixture()
        defer { fixture.tearDown() }
        fixture.makeRepo(changing: ["a.ts": [3]])
        fixture.git(["remote", "add", "origin", "git@github.com:shop/coffee.git"])
        let reviews = ReviewMonitors(make: { source in
            ReviewMonitor(source, pauses: .init(list: .milliseconds(100), open: .milliseconds(100), idle: .seconds(600)), isActive: { false }, connect: { GitHubClient(repositories: source.repositories, environment: gh.environment) })
        })
        let (_, project, sent) = await open(fixture, reviews: reviews)
        defer { project.end() }
        let id = object(["repository": .string("shop/coffee"), "number": .number(12)])
        _ = try await project.work("look", object(["list": .string("pulls")]))
        #expect(await waitUntil { sent.values.contains { $0.name == "pulls" && !self.list(self.list($0.value["groups"]).first?["pulls"]).isEmpty } })
        _ = try await project.work("look", object(["pull": id]))
        #expect(await waitUntil { sent.values.contains { $0.name == "pull" && !self.list($0.value["files"]).isEmpty } })

        let diff = try await project.work("pullDiff", object(["pull": id, "path": .string("src/cart.ts"), "whole": .bool(true)]))
        let open = list(diff?["rows"]).compactMap { row -> String? in
            guard case .array(let parts) = row, parts.count == 4, case .string(let kind) = parts[0], case .number(let line) = parts[1] else { return nil }
            return "\(kind)\(Int(line))"
        }
        #expect(diff?["commit"] == .string(head) && open == ["c7", "c8", "c9", "r10", "a10", "c11", "c12", "c13"])

        func comment(_ from: Double, _ line: Double, isOld: Bool = false, commit: String? = nil, text: String = "All of it") async throws {
            _ = try await project.work("comment", object(["pull": id, "path": .string("src/cart.ts"), "from": .number(from), "line": .number(line), "isOld": .bool(isOld), "commit": .string(commit ?? head), "text": .string(text)]))
        }
        await #expect(throws: RemoteProblem.self) { try await comment(2, 2) }
        await #expect(throws: RemoteProblem.self) { try await comment(9, 14) }
        await #expect(throws: RemoteProblem.self) { try await comment(9, 9, isOld: true) }
        await #expect(throws: RemoteProblem.self) { try await comment(10, 10, commit: base) }
        await #expect(throws: RemoteProblem.self) { try await comment(10, 10, text: " ") }
        #expect(gh.calls("--method POST").isEmpty)
        try await comment(9, 11)
        try await comment(10, 10, isOld: true)
        let calls = gh.calls("--method POST")
        #expect(calls.count == 2 && calls.first?.contains("\"start_line\":9") == true && calls.first?.contains("\"line\":11") == true && calls.first?.contains(head) == true)
        #expect(calls.last?.contains("\"LEFT\"") == true && calls.last?.contains("start_line") == false)
    }

    @Test func issuesNeedTheirProjectToShowThem() async throws {
        let fixture = WindowFixture()
        defer { fixture.tearDown() }
        fixture.makeRepo(changing: ["a.ts": [3]])
        let (_, project, sent) = await open(fixture)
        defer { project.end() }
        _ = try await project.work("look", object(["list": .string("issues"), "issue": .string("TEA-7")]))
        await #expect(throws: RemoteProblem.self) { _ = try await project.work("issueComment", object(["number": .string("TEA-7"), "text": .string("Hello")])) }
        await pump(0.6)
        #expect(sent.values.isEmpty)
    }

    @Test func anIssueComesWithAllThatTheMacShows() async throws {
        let linear = try FakeGitHub("curl"), folder = try TemporaryFolder(), cups = FakeLinear.issue(7, "Count cups", FakeLinear.parent(3, "Count all"))
        try linear.answerHTTP("assignedIssues", FakeLinear.inbox([cups]))
        try linear.answerHTTP("\"id\":\"TEA-7\"", FakeLinear.details(cups, comments: [FakeLinear.comment("a", "Also mugs?", resolved: true), FakeLinear.comment("b", "Yes", parent: "a", minute: 1)],
                                                                       ["estimate": 3, "children": ["nodes": [FakeLinear.issue(8, "Count mugs")]]]))
        let fixture = WindowFixture(), file = folder.url.appendingPathComponent("test.keychain-db").path
        defer { fixture.tearDown() }
        try makeKeychain(file)
        let key = KeychainToken(name: "VibeDiff test", keychain: file)
        try await key.write("lin_api_test")
        fixture.storage.write(true, "VibeDiff.usesLinear")
        fixture.makeRepo(changing: ["a.ts": [3]])
        let issues = LinearMonitor(key: key, storage: fixture.storage, pauses: .init(list: .milliseconds(100), open: .milliseconds(100)), isActive: { false }) {
            LinearClient(key: $0, environment: linear.environment, executable: linear.executable)
        }
        let (controller, project, sent) = await open(fixture, linear: issues)
        defer { project.end() }
        controller.setLinear(.init(isShown: true))
        _ = try await project.work("look", object(["list": .string("issues"), "issue": .string("TEA-7")]))
        #expect(await waitUntil { sent.values.contains { $0.name == "issue" && $0.value["creator"] == .string("mai") } })
        let issue = try #require(sent.values.last { $0.name == "issue" }?.value)
        #expect(issue["assignee"] == .string("linh") && issue["team"] == .string("Tea") && issue["estimate"] == .string("3"))
        #expect(issue["parent"]?["number"] == .string("TEA-3") && issue["parent"]?["title"] == .string("Count all"))
        #expect(issue["copies"]?["text"] == .string("[TEA-7: Count cups](https://linear.app/tea/issue/TEA-7)"))
        #expect(list(issue["children"]).map { $0["number"] } == [.string("TEA-8")])
        #expect(list(issue["comments"]).map { $0["isAnswer"] } == [.bool(false), .bool(true)] && list(issue["comments"]).first?["isResolved"] == .bool(true))
    }

    @Test func iconsAreThoseOfTheMacAndSentOnce() throws {
        func ask(_ known: [JSONValue]) throws -> (file: JSONValue, folder: Int, drawings: [String: JSONValue]) {
            let answer = RemoteProject.icons(.object(["files": .array([.string("src/cart.ts")]), "folders": .array([.string("src")]), "known": .array(known)]))
            guard case .array(let files)? = answer["files"], case .array(let folders)? = answer["folders"], case .number(let folder) = folders[0], case .object(let drawings)? = answer["drawings"] else {
                throw GitError(message: "No icons")
            }
            return (files[0], Int(folder), drawings)
        }
        let first = try ask([]), file = FileIcons.number(.file("src/cart.ts"))
        #expect(first.file == .number(Double(file)) && first.folder == FileIcons.number(.folder("src", isOpen: false)))
        // The open folder comes along.
        #expect(Set(first.drawings.keys) == ["\(file)", "\(first.folder)", "\(first.folder + 1)"])
        guard case .string(let icon)? = first.drawings["\(file)"] else { throw GitError(message: "No drawing") }
        let drawing = try #require(Data(base64Encoded: icon))
        #expect(String(decoding: drawing, as: UTF8.self).contains("<svg"))
        #expect(try ask([first.file, .number(Double(first.folder)), .number(Double(first.folder + 1))]).drawings.isEmpty)
    }
}
