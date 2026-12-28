import Foundation
import VibeDiffCore

// MARK: Branches, pulling and stashes. What loses something for good stays on the Mac.

extension RemoteProject {
    func branchWork(_ action: String, _ message: JSONValue) async throws -> JSONValue? {
        let model = try model
        switch action {
        case "branches": return try await branchList()
        case "fetch":
            try await model.fetch()
            return Self.note("Fetched")
        case "pull": return try await pull(how: message["how"]?.stringValue)
        case "switch":
            let branch = try branch(message)
            guard !branch.hasLocal else { throw RemoteProblem(text: "There is a branch \(branch.name) here already, at another commit.") }
            return try await switchTo(branch)
        case "newBranch":
            guard let name = message["name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { throw RemoteProblem(text: "Give the branch a name.") }
            let start = message["reference"] == nil ? "HEAD" : try branch(message).reference
            return Self.told(try await model.createBranch(name, at: start), name) ?? Self.note("Created \(name)")
        case "merge":
            // Only into the branch that the page showed.
            guard let current = message["current"]?.stringValue else { return .null }
            return result(try await model.merge(try branch(message), into: current), done: "Merged")
        case "rebase":
            guard let current = message["current"]?.stringValue else { return .null }
            return result(try await model.rebase(current, onto: try branch(message)), done: "Rebased")
        case "rename":
            guard let name = message["name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { throw RemoteProblem(text: "Give the branch a name.") }
            let branch = try branch(message)
            guard !branch.isRemote else { return .null }
            try await model.git(.working) { git, environment, _ in try await git.rename(branch, to: name, environment: environment) }
            return Self.note("Renamed")
        case "deleteBranch":
            let branch = try branch(message)
            guard !branch.isRemote else { throw RemoteProblem(text: "A branch on the remote can only be deleted in VibeDiff on the Mac.") }
            let (commit, lost) = try await model.read { (try await $0.commit(of: branch), try await $0.commitsOnly(on: branch)) }
            guard lost.count == 0 else {
                throw RemoteProblem(text: "\(ProjectWindowController.commits(lost.count)) of \(branch.name) \(lost.count == 1 ? "is" : "are") on no other branch and would be lost. Delete it in VibeDiff on the Mac if you want that.")
            }
            try await model.git(.working) { try await $0.delete(branch, at: commit, environment: $1, stopper: $2) }
            return Self.note("Deleted")
        case "continue", "abort":
            guard let operation = model.operation, let id = message["operation"]?.stringValue, id == model.operationID else { throw RemoteProblem(text: "Nothing waits any more.") }
            if action == "continue" { return result(try await model.continueOperation(id), done: operation.done) }
            try await model.abortOperation(id)
            return Self.note("Aborted")
        case "stash":
            let text = message["message"]?.stringValue ?? "", withNew = message["withNew"] == .bool(true)
            let did = try await model.git(.stashing) { git, environment, _ in try await git.stash(text, withNewFiles: withNew, environment: environment) }
            return Self.note(did ? "Stashed" : "Nothing to stash")
        case "stashes":
            let found = try await model.read { try await $0.stashes() }
            stashes = Dictionary(found.map { ($0.commit, $0) }) { first, _ in first }
            return .list(found) { .object(["commit": .string($0.commit), "message": .string($0.message), "date": .date($0.date)]) }
        case "applyStash":
            guard let stash = stashes[message["commit"]?.stringValue ?? ""] else { throw RemoteProblem(text: "This stash is not there any more.") }
            let drops = message["drops"] == .bool(true)
            return result(try await model.git(.stashing) { git, environment, _ in try await git.apply(stash, drops: drops, environment: environment) }, done: "Applied")
        default: return nil
        }
    }

    private static func note(_ text: String) -> JSONValue { .object(["note": .string(text)]) }
    private static func report(_ title: String, _ text: String) -> JSONValue { .object(["title": .string(title), "text": .string(text)]) }

    private func branch(_ message: JSONValue) throws -> Branch {
        guard let branch = branches[message["reference"]?.stringValue ?? ""] else { throw RemoteProblem(text: "This branch is not there any more.") }
        return branch
    }

    private func branchList() async throws -> JSONValue {
        let window = try window, model = window.model
        let (found, new) = try await model.read { (try await $0.branches(), (try? await $0.newCounts()) ?? [:]) }
        branches = Dictionary(found.map { ($0.reference, $0) }) { first, _ in first }
        let current: String? = if case .branch(let name)? = model.head { name } else { nil }
        return .object([
            "current": .text(current), "head": .text(model.head?.title), "isRunning": .bool(window.hasRunningCommand),
            "operation": model.operation.map { .object(["noun": .string($0.noun), "id": .text(model.operationID)]) } ?? .null,
            "branches": .list(found) { branch in
                .object(["reference": .string(branch.reference), "name": .string(branch.name), "isRemote": .bool(branch.isRemote), "hasLocal": .bool(branch.hasLocal),
                         "isCurrent": .bool(!branch.isRemote && branch.name == current), "date": .date(branch.date), "new": .count(new[branch.reference] ?? 0)])
            },
        ])
    }

    private static func told(_ notice: SwitchNotice?, _ target: String) -> JSONValue? {
        switch notice {
        case .hookFailed(let detail): report("Switched to \u{201C}\(target)\u{201D}, but a git hook failed", detail)
        case .leftCommits(let count, let commit):
            report("\(ProjectWindowController.commits(count)) \(count == 1 ? "is" : "are") on no branch now", "You were at commit \(commit) without a branch. To keep it, make a branch there:\n\ngit branch new-name \(commit)")
        case nil: nil
        }
    }

    private func switchTo(_ branch: Branch) async throws -> JSONValue {
        let window = try window, notice = try await window.model.switchTo(branch)
        var problems: [String] = []
        if window.hasSubmodules {
            // The branch is switched either way.
            do { problems = try await window.model.git(.updatingSubmodules) { try await $0.updateSubmodules(downloads: false, environment: $1, stopper: $2) } }
            catch { problems = [ProjectWindowController.message(error)] }
        }
        if let told = Self.told(notice, branch.name) { return told }
        return problems.isEmpty ? Self.note("On \(branch.name)") : Self.report("Some submodules could not follow", problems.joined(separator: "\n\n"))
    }

    private func result(_ result: GitResult, done: String) -> JSONValue {
        let next = "Then open the branch menu at the top and choose Continue, or Abort to go back."
        switch result {
        case .done: return Self.note(done)
        case .upToDate: return Self.note("Up to date")
        case .stopped(conflicts: 0): return Self.report("Git resolved the conflicts as you did before", "Look at the changes. " + next)
        case .stopped(let count):
            let isOpen = (try? model)?.operation != nil
            return Self.report("\(count) \(count == 1 ? "file is" : "files are") in conflict", "Marked ! in Changes. Ask Claude to resolve \(count == 1 ? "it" : "them"). " + (isOpen ? next : "The stash is kept."))
        }
    }

    /// Without `how` it says so when both sides have commits, and the page asks.
    private func pull(how: String?) async throws -> JSONValue {
        let model = try model, plan: PullPlan
        if let how {
            guard let asked = pullPlan, ["merge", "rebase"].contains(how) else { throw RemoteProblem(text: "Pull again.") }
            plan = asked
        } else {
            plan = try await model.git(.pulling) { try await $0.pullPlan(environment: $1, stopper: $2) }
        }
        pullPlan = nil
        var news = "Up to date"
        if plan.behind > 0 {
            if how == nil, plan.ahead > 0, plan.branch != nil {
                pullPlan = plan
                return .object(["branch": .text(plan.branch), "from": .string(plan.upstream.name), "ahead": .count(plan.ahead), "behind": .count(plan.behind), "prefersRebase": .bool(plan.prefersRebase)])
            }
            let done = try await model.git(how == "rebase" ? .rebasing : .merging) { git, environment, _ in
                if plan.branch == nil { return try await git.moveForward(to: plan.upstream, environment: environment) }
                if how == "rebase" { return try await git.rebase(onto: plan.upstream, current: plan.branch, environment: environment) }
                return try await git.merge(plan.upstream, into: plan.branch, options: [], environment: environment)
            }
            news = "Pulled \(ProjectWindowController.commits(plan.behind))"
            if case .stopped = done { return result(done, done: news) }
        }
        let problems = try await model.git(.updatingSubmodules) { git, environment, stopper in git.hasSubmodules ? try await git.pullSubmodules(environment: environment, stopper: stopper) : [] }
        return problems.isEmpty ? Self.note(news) : Self.report("Pulled, but not all submodules", problems.joined(separator: "\n\n"))
    }
}
