import AppKit
import Testing
import VibeDiffTestSupport
@testable import VibeDiff
@testable import VibeDiffCore

@Suite(.serialized) @MainActor
struct IssueTests {
    private let key = "lin_api_" + UUID().uuidString.replacingOccurrences(of: "-", with: "")

    private func fake() throws -> FakeGitHub {
        let fake = try FakeGitHub("curl"), cups = FakeLinear.issue(7, "Count cups", ["priority": 2])
        try fake.answerHTTP("issueUpdate", "{\"data\":{\"done\":{\"success\":true}}}")
        try fake.answerHTTP("commentCreate", "{\"data\":{\"done\":{\"success\":true}}}")
        try fake.answerHTTP("assignedIssues", FakeLinear.inbox([FakeLinear.issue(9, "Later", state: FakeLinear.state("Todo", "unstarted")), cups]))
        try fake.answerHTTP("viewer { displayName }", "{\"data\":{\"viewer\":{\"displayName\":\"linh\"}}}")
        try fake.answerHTTP("\"id\":\"TEA-7\"", FakeLinear.details(cups, comments: [FakeLinear.comment("a", "Also mugs?")]))
        return fake
    }

    /// `isConnected`: with a key in a keychain of the test.
    private func open(_ fake: FakeGitHub, _ folder: TemporaryFolder, isConnected: Bool = true) async throws -> (WindowFixture, ProjectWindowController, KeychainToken) {
        let fixture = WindowFixture(), file = folder.url.appendingPathComponent("test.keychain-db").path
        try makeKeychain(file)
        let store = KeychainToken(name: "VibeDiff test", keychain: file)
        if isConnected {
            try await store.write(key)
            fixture.storage.write(true, "VibeDiff.usesLinear")
        }
        fixture.makeRepo(changing: ["a.ts": [3]])
        let linear = LinearMonitor(key: store, storage: fixture.storage, pauses: .init(list: .milliseconds(100), open: .milliseconds(100)), isActive: { true }) {
            LinearClient(key: $0, environment: fake.environment, executable: fake.executable)
        }
        let controller = fixture.open(command: nil, linear: linear)
        #expect(await waitUntil { controller.model.hasList && controller.model.loaded != nil })
        controller.setLinear(.init(isShown: true))
        return (fixture, controller, store)
    }

    private func texts(_ view: NSView) -> String {
        ([(view as? NSTextField)?.stringValue, (view as? NSButton)?.title, (view as? SideRow)?.accessibilityLabel()] + view.subviews.map(texts)).compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " ")
    }

    @Test func searchingInLinear() async throws {
        let fake = try fake(), folder = try TemporaryFolder(), (fixture, controller, _) = try await open(fake, folder), list = controller.sidebar.issues
        defer { fixture.tearDown() }
        try fake.answerHTTP("searchIssues", FakeLinear.found([FakeLinear.issue(3, "Wash cups", state: FakeLinear.state("Done", "completed"), ["assignee": ["displayName": "an"]])]))
        controller.showIssues(nil)
        #expect(await waitUntil { !list.rows.isEmpty })
        controller.showFindBar(nil)
        #expect(list.frame.isSearching && fake.calls("searchIssues").isEmpty)
        for text in ["c", "cu", "cups"] {
            list.frame.field.stringValue = text
            list.frame.onSearch()
        }
        #expect(await waitUntil { list.rows.map(\.issue.number) == ["TEA-3"] } && fake.calls("searchIssues").count == 1)
        list.frame.endSearch()
        #expect(await waitUntil { list.rows.map(\.issue.number).contains("TEA-7") } && !list.frame.isSearching)
    }

    @Test func connecting() async throws {
        let fake = try fake(), folder = try TemporaryFolder(), (fixture, controller, store) = try await open(fake, folder, isConnected: false)
        defer { fixture.tearDown() }
        controller.showIssues(nil)
        let list = controller.sidebar.issues
        #expect(controller.isOnIssues && !controller.isInProject && list.frame.actionButton.title == "Connect Linear\u{2026}" && fake.calls.isEmpty)

        func paste(_ text: String) throws {
            click(list.frame.actionButton)
            let sheet = try #require(controller.window?.attachedSheet)
            func field(_ view: NSView) -> NSSecureTextField? { view as? NSSecureTextField ?? view.subviews.lazy.compactMap(field).first }
            try #require(field(sheet.contentView!)).stringValue = text
            controller.window?.endSheet(sheet, returnCode: .alertFirstButtonReturn)
        }
        try paste("no key")
        #expect(await waitUntil { controller.window?.attachedSheet.map { texts($0.contentView!).contains("does not accept") } == true })
        controller.window?.endSheet(try #require(controller.window?.attachedSheet), returnCode: .alertFirstButtonReturn)
        #expect(await waitUntil { controller.window?.attachedSheet == nil })
        #expect(await store.read() == nil)
        try paste(" \(key)\n")
        #expect(await waitUntil { list.rows.count == 1 })
        #expect(await store.read() == key)

        list.moreMenu().performActionForItem(at: 2)
        controller.window?.endSheet(try #require(controller.window?.attachedSheet), returnCode: .alertFirstButtonReturn)
        #expect(await waitUntil { list.rows.isEmpty && list.frame.actionButton.title == "Connect Linear\u{2026}" })
        for _ in 0..<100 where await store.read() != nil { try await Task.sleep(for: .milliseconds(50)) }
        #expect(await store.read() == nil)
    }

    @Test func anIssueIsReadChangedAndSentToClaude() async throws {
        let fake = try fake(), folder = try TemporaryFolder(), (fixture, controller, _) = try await open(fake, folder)
        defer { fixture.tearDown() }
        #expect(controller.linear.inbox == nil && fake.calls.isEmpty)
        controller.showIssues(nil)
        let list = controller.sidebar.issues
        #expect(await waitUntil { list.rows.count == 1 })
        func tabs() -> [String] { list.frame.tabs.items.compactMap { $0 as? PillButton }.map { "\($0.title) \($0.detail)" + ($0.isSelected ? "*" : "") } }
        #expect(tabs() == ["Todo 1*", "In Progress 1"] && list.rows.map(\.issue.number) == ["TEA-9"])
        click(try #require(list.frame.tabs.items[1] as? PillButton))
        #expect(tabs() == ["Todo 1", "In Progress 1*"] && list.rows.map(\.issue.number) == ["TEA-7"])
        click(try #require(list.frame.tabs.items[0] as? PillButton))
        // One that is opened from elsewhere shows its tab.
        controller.showIssue("TEA-7")
        #expect(tabs() == ["Todo 1", "In Progress 1*"] && list.frame.table.selectedRow == 0)
        let issue = try #require(controller.issueScreen.issue)
        #expect(await waitUntil { issue.details != nil })
        #expect(texts(issue.body).contains("Counts the cups.") && texts(issue.activity).contains("Also mugs?") && texts(issue.facts).contains("High"))

        // Nothing was changed until now.
        #expect(fake.calls("mutation").isEmpty)
        issue.stateMenu().performActionForItem(at: 2)
        #expect(await waitUntil { fake.calls("issueUpdate").count == 1 })
        #expect(fake.calls("issueUpdate")[0].contains("{\"id\":\"issue-7\",\"state\":\"state-Done\"}"))
        issue.composer.textView.insertText("Yes", replacementRange: NSRange(location: 0, length: 0))
        #expect(controller.linear.drafts["TEA-7"] == "Yes")
        click(issue.composer.sendButton)
        #expect(await waitUntil { issue.composer.text.isEmpty && controller.linear.drafts.isEmpty })
        #expect(fake.calls("commentCreate").count == 1)

        let chat = controller.chat
        click(issue.claudeButton)
        #expect(controller.isOnIssues && controller.chat === chat && !controller.split.sideItem.isCollapsed && controller.focusedArea == .chat)
    }

    @Test func aBranchForAnIssue() async throws {
        let fake = try fake(), folder = try TemporaryFolder(), (fixture, controller, _) = try await open(fake, folder)
        defer { fixture.tearDown() }
        controller.showIssue("TEA-7")
        let issue = try #require(controller.issueScreen.issue)
        #expect(await waitUntil { issue.details != nil && controller.linear.inbox != nil })
        click(issue.branchButton)
        controller.window?.endSheet(try #require(controller.window?.attachedSheet), returnCode: .alertFirstButtonReturn)
        #expect(await waitUntil { controller.model.head == .branch("mai/tea-7-count-cups") && !issue.branchButton.isEnabled })
        // The header does not name it; the page knows that this is its branch.
        #expect(controller.branchIssue?.number == "TEA-7" && issue.branchButton.title == "On Its Branch")
        #expect(controller.window?.toolbar?.items.contains { $0.view is HeaderButton && ($0.view as? HeaderButton)?.name == "TEA-7" } == false)
    }

    @Test func linearIsShownOnlyWhereItIsWanted() async throws {
        let fake = try fake(), folder = try TemporaryFolder(), (fixture, controller, _) = try await open(fake, folder)
        defer { fixture.tearDown() }
        try fake.answerHTTP("projects(first", FakeLinear.projects(["Menu", "Coupons"]))
        controller.showIssues(nil)
        #expect(await waitUntil { controller.sidebar.issues.rows.count == 1 })
        controller.showProjectSettings(nil)
        let sheet = try #require(controller.window?.attachedSheet), settings = try #require(sheet.contentViewController as? ProjectSettingsSheet)
        #expect(await waitUntil { settings.projects?.map(\.name) == ["Coupons", "Menu"] })
        #expect(settings.commandField.stringValue.isEmpty)
        for typed in ["/fix-issue", ""] {
            settings.commandField.stringValue = typed
            settings.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
            #expect(controller.project.linear.command == (typed.isEmpty ? nil : typed))
        }
        settings.openProjects()
        let list = try #require(settings.dropdown?.list)
        list.onChoose(list.shown[2])
        // None of the issues is of this project.
        #expect(settings.dropdown != nil && controller.project.linear.projects.map(\.name) == ["Menu"] && controller.sidebar.issues.rows.isEmpty)
        list.onChoose(list.shown[1])
        #expect(settings.projectsField.title == "Menu and Coupons" && list.shown.map(\.isCurrent) == [false, true, true])
        list.onChoose(list.shown[0])
        #expect(settings.dropdown == nil && controller.project.linear.projects.isEmpty && controller.sidebar.issues.rows.count == 1)
        settings.linearSwitch.performClick(nil)
        #expect(controller.isInProject && !controller.showsIssues && controller.navigation.buttons[.issues]?.isHidden == true && ProjectStore(storage: fixture.storage, path: controller.project.path).linear == LinearSettings())
        click(settings.doneButton)
        #expect(await waitUntil { controller.window?.attachedSheet == nil })
    }

    @Test func partsOfAnIssue() async throws {
        let fake = try fake(), folder = try TemporaryFolder(), (fixture, controller, _) = try await open(fake, folder)
        defer { fixture.tearDown() }
        let whole = FakeLinear.issue(7, "Count cups"), part = FakeLinear.issue(8, "Count mugs", FakeLinear.parent(7, "Count cups"))
        try fake.answerHTTP("assignedIssues", FakeLinear.inbox([part, whole]))
        try fake.answerHTTP("\"id\":\"TEA-7\"", FakeLinear.details(whole, ["children": ["nodes": [part]]]))
        try fake.answerHTTP("\"id\":\"TEA-8\"", FakeLinear.details(part))
        controller.showIssues(nil)
        let list = controller.sidebar.issues
        #expect(await waitUntil { list.rows.map(\.entry.depth) == [0, 1] })
        #expect(!list.setOpen(false, 1) && list.setOpen(false, 0) && list.rows.count == 1 && list.setOpen(true, 0) && list.rows.count == 2)
        list.activate(0)
        let issue = try #require(controller.issueScreen.issue)
        #expect(await waitUntil { issue.details != nil })
        #expect(texts(issue.parts).contains("0 of 1 done") && texts(issue.parts).contains("Count mugs") && issue.parentBox.isHidden)
        issue.onOpen(issue.details!.children[0])
        let below = try #require(controller.issueScreen.issue)
        #expect(below.number == "TEA-8" && !below.parentBox.isHidden && texts(below.parentBox).contains("TEA-7"))
    }

    @Test func theTitleIsCopiedAsALink() async throws {
        let fake = try fake(), folder = try TemporaryFolder(), (fixture, controller, _) = try await open(fake, folder)
        defer { fixture.tearDown() }
        controller.showIssues(nil)
        let list = controller.sidebar.issues
        #expect(await waitUntil { list.rows.count == 1 })
        #expect(list.frame.table.onCopy != nil)
        #expect(IssuesViewController.actions(for: list.rows[0].issue).map(\.title).prefix(3) == ["Open in Linear", "Copy Title as Link", "Copy URL"])

        let issue = LinearIssue(id: "a", number: "TEA-7", title: "[Shop] Đếm <cups> & \"mugs\"", url: URL(string: "https://linear.app/tea/issue/TEA-7")!, branch: "", state: .init(id: "s", name: "Todo", color: "", kind: .unstarted, position: 0), updated: .now)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        IssueViewController.copy(issue, to: pasteboard)
        #expect(pasteboard.string(forType: .string) == #"[TEA-7: \[Shop\] Đếm <cups> & "mugs"](https://linear.app/tea/issue/TEA-7)"#)
        #expect(pasteboard.string(forType: .html) == #"<meta charset="utf-8"><a href="https://linear.app/tea/issue/TEA-7">TEA-7: [Shop] Đếm &lt;cups&gt; &amp; &quot;mugs&quot;</a>"#)
    }

    @Test func picturesInAnIssue() async throws {
        let fake = try fake(), folder = try TemporaryFolder(), (fixture, controller, _) = try await open(fake, folder)
        defer { fixture.tearDown() }
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 300, pixelsHigh: 200, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        try fake.answerHTTP("uploads.linear.app/bill", "")
        try fake.replaceOutput(of: "uploads.linear.app/bill", with: try #require(rep.representation(using: .png, properties: [:])))
        try fake.answerHTTP("\"id\":\"TEA-7\"", FakeLinear.details(FakeLinear.issue(7, "Count cups"), ["description": "Before\n![Bill](https://uploads.linear.app/bill)\nAfter\n\n![Gone](https://uploads.linear.app/gone)"]))
        controller.showIssue("TEA-7")
        let issue = try #require(controller.issueScreen.issue)
        #expect(await waitUntil { issue.body.arrangedSubviews.count == 4 })
        let pictures = issue.body.arrangedSubviews.compactMap { $0 as? PictureView }
        #expect(pictures.map(\.title) == ["Bill", "Gone"])
        #expect(await waitUntil { pictures[0].picture.image != nil && pictures[1].problem != nil })
        issue.view.layoutSubtreeIfNeeded()
        #expect(pictures[0].picture.frame.size == NSSize(width: 300, height: 200) && fake.calls("uploads.linear.app/bill").count == 1)
        #expect(pictures[0].accessibilityPerformPress() && issue.popup?.title == "Bill")
        issue.popup?.close()
        #expect(issue.popup == nil)
    }

    @Test func piecesOfAText() {
        let url = URL(string: "https://uploads.linear.app/a/b")!, mark = "![Bill](https://uploads.linear.app/a/b)"
        #expect(IssueLook.pieces("a\n\n\(mark)\n\nb") == [.text("a\n"), .picture(url, title: "Bill"), .text("\nb")])
        #expect(IssueLook.pieces("- \(mark)") == [.picture(url, title: "Bill")])
        #expect(IssueLook.pieces("see \(mark) here") == [.text("see "), .picture(url, title: "Bill"), .text(" here")])
        #expect(IssueLook.pieces("```\n\(mark)\n```") == [.text("```\n\(mark)\n```")])
        #expect(IssueLook.pieces("![x](https://example.com/x.png)") == [.text("![x](https://example.com/x.png)")] && IssueLook.pieces(" \n").isEmpty)
    }

    @Test func whatOnlyLinearHasInItsTexts() {
        #expect(IssueLook.readable("a\n+++ More\nb\n+++\n![Bill](https://uploads.linear.app/x.png)\n```diff\n+++ b/a.ts\n```") == "a\n**More**\n\nb\n\n[Bill](https://uploads.linear.app/x.png)\n```diff\n+++ b/a.ts\n```")
        #expect(IssueLook.day("2026-12-31").contains("31") && IssueLook.day("soon") == "soon")
    }
}
