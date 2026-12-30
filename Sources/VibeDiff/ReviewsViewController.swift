import AppKit
import VibeDiffCore

/// The pull requests that wait for the user, those they reviewed and their own, as in Linear: two lines each, in groups that close. A tab has those that were merged.
final class ReviewsViewController: NSViewController, SidebarList {
    enum Row: Equatable {
        case group(ReviewInbox.Group, count: Int, isOpen: Bool)
        /// `place`: the repository, in a project that has none.
        case pull(PullRequest, ReviewInbox.Group, place: String?)

        var pull: PullRequest? { if case .pull(let pull, _, _) = self { pull } else { nil } }
    }

    enum Tab: Int, CaseIterable { case open, merged }

    var monitor: ReviewMonitor {
        didSet {
            guard monitor !== oldValue else { return }
            forgetMerged()
            describe()
            update()
        }
    }
    /// false: nobody knows yet where they are.
    var isReady = false
    let frame = ListFrame("Pull requests")
    var table: TreeTable { frame.table }
    var titleLabel: NSTextField { frame.titleLabel }
    var refreshButton: IconButton { frame.refreshButton }
    var messageLabel: NSTextField { frame.messageLabel }
    var noteLabel: NSTextField { frame.noteLabel }
    var actionButton: NSButton { frame.actionButton }
    private(set) var rows: [Row] = []
    private(set) var tab = Tab.open
    private var shownCount = 0
    /// What the service found for `mergedQuery`; nil until it answers.
    private var merged: ReviewInbox?
    private var mergedQuery = "", mergedProblem: ReviewProblem?
    private let search = LatestSearch<ReviewInbox>()
    private var closed: Set<ReviewInbox.Group> = []
    private var isApplying = false
    var shown: PullRequestID? { didSet { if shown != oldValue { select() } } }
    var onOpen: (PullRequest) -> Void = { _ in }
    var onLogIn: () -> Void = {}
    private var clock: Timer?

    init(monitor: ReviewMonitor) {
        self.monitor = monitor
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func loadView() {
        for (control, action) in [(refreshButton, #selector(refresh(_:))), (actionButton, #selector(act(_:)))] as [(NSButton, Selector)] {
            control.target = self
            control.action = action
        }
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked(_:))
        table.onKey = { [weak self] in self?.handle($0) ?? false }
        table.onMenu = { [weak self] in self?.menu(for: $0) }
        frame.onSearch = { [weak self] in
            guard let self else { return }
            if tab == .merged, frame.query != mergedQuery { lookForMerged(after: frame.query.isEmpty ? .zero : LatestSearch<ReviewInbox>.pause) }
            update()
        }
        frame.onReturn = { [weak self] in
            if let self, let first = rows.firstIndex(where: { $0.pull != nil }) { activate(first) }
        }
        view = frame
        describe()
        update()
    }

    private func describe() {
        guard isViewLoaded else { return }
        titleLabel.stringValue = monitor.service.requests
        refreshButton.toolTip = "Ask \(monitor.service.name) now"
        frame.searchButton.toolTip = "Search your \(monitor.service.request)s"
        frame.field.placeholderString = "Title or number"
        table.setAccessibilityLabel(monitor.service.requests)
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        if tab == .merged { lookForMerged() }
        // The ages grow also while nothing else changes.
        clock = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.frame.redrawCells() }
        }
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        clock?.invalidate()
        clock = nil
    }

    // MARK: Those that were merged

    @objc private func chooseTab(_ sender: NSButton) { if let tab = Tab(rawValue: sender.tag) { show(tab) } }

    func show(_ new: Tab) {
        guard new != tab else { return }
        tab = new
        if tab == .merged { lookForMerged() } else { search.stop() }
        update()
        table.scroll(.zero)
    }

    private func forgetMerged() {
        search.stop()
        (merged, mergedQuery, mergedProblem) = (nil, "", nil)
        if tab == .merged, isViewLoaded { lookForMerged() }
    }

    /// What is known already is shown until the answer comes.
    private func lookForMerged(after pause: Duration = .zero) {
        let text = frame.query, monitor = monitor
        if text != mergedQuery || merged == nil { merged = monitor.merged?.matching(text) }
        (mergedQuery, mergedProblem) = (text, nil)
        search.ask(after: pause, { try await monitor.merged(matching: text) }) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let found): merged = found
            case .failure(let error): mergedProblem = error as? ReviewProblem
            }
            update()
        }
    }

    private func showTabs(_ count: Int) {
        // They are measured when they are shown.
        if frame.tabs.items.isEmpty || count != shownCount {
            shownCount = count
            frame.tabs.show(Tab.allCases.map { tab in
                let button = PillButton(tab == .open ? "Open" : "Merged", target: self, action: #selector(chooseTab(_:)))
                button.isTab = true
                button.tag = tab.rawValue
                if tab == .open { button.detail = String(count) }
                return button
            })
        }
        for case let button as PillButton in frame.tabs.items { button.isSelected = button.tag == tab.rawValue }
    }

    // MARK: Rows

    func update() {
        guard isViewLoaded else { return }
        let isMerged = tab == .merged, text = frame.query, repositories = monitor.source.repositories
        let inbox = isMerged ? merged : monitor.inbox?.matching(text), problem = isMerged ? mergedProblem : monitor.problem
        var new: [Row] = []
        for group in ReviewInbox.Group.allCases {
            guard let pulls = inbox?[group], !pulls.isEmpty else { continue }
            // What was looked for is not hidden.
            let isOpen = !closed.contains(group) || !text.isEmpty
            new.append(.group(group, count: pulls.count, isOpen: isOpen))
            if isOpen { new += pulls.map { .pull($0, group, place: repositories.isEmpty ? $0.id.repository : nil) } }
        }
        frame.showsTabs = monitor.inbox != nil
        showTabs(monitor.inbox.map { Set($0.groups.values.flatMap { $0.map(\.id) }).count } ?? 0)
        frame.note = new.isEmpty ? nil : problem.map { "Not up to date. " + $0.text } ?? inbox?.warning
        messageLabel.isHidden = !new.isEmpty
        messageLabel.stringValue = problem?.text ?? (inbox == nil || isMerged && search.isRunning ? isMerged && !text.isEmpty ? "Searching\u{2026}" : "Loading\u{2026}"
            : [emptyText(isMerged, text, repositories), inbox?.warning ?? ""].filter { !$0.isEmpty }.joined(separator: "\n\n"))
        actionButton.title = problem?.needsLogin == true ? "Log In\(monitor.service == .bitbucket ? "\u{2026}" : "")" : "Try Again"
        actionButton.isHidden = !new.isEmpty || problem == nil
        guard new != rows else { return }
        frame.keepingPlace {
            rows = new
            isApplying = true
            table.reloadData()
            isApplying = false
            select()
        }
    }

    private func emptyText(_ isMerged: Bool, _ text: String, _ repositories: [String]) -> String {
        let requests = monitor.service.request + "s", place = repositories.isEmpty ? "" : " in \(repositories.joined(separator: " or "))"
        if !text.isEmpty { return "None of your \(isMerged ? "merged" : "open") \(requests) fits \u{201C}\(text)\u{201D}." }
        return isMerged ? "None of your \(requests)\(place) was merged yet." : "No \(requests)\(place) wait for you."
    }

    func focus() { view.window?.makeFirstResponder(table) }

    private func select() {
        guard isViewLoaded else { return }
        isApplying = true
        defer { isApplying = false }
        // One can be in two groups; the row that was clicked stays.
        if let shown, rows.indices.contains(table.selectedRow), rows[table.selectedRow].pull?.id == shown { return }
        let row = shown.flatMap { id in rows.firstIndex { $0.pull?.id == id } }
        table.selectRowIndexes(row.map { IndexSet(integer: $0) } ?? [], byExtendingSelection: false)
    }

    @objc private func refresh(_ sender: Any?) {
        monitor.refresh()
        guard tab == .merged else { return }
        lookForMerged()
        update()
    }

    @objc private func act(_ sender: Any?) { if (tab == .merged ? mergedProblem : monitor.problem)?.needsLogin == true { onLogIn() } else { refresh(sender) } }
    @objc private func clicked(_ sender: Any?) { activate(table.clickedRow) }

    func activate(_ index: Int) {
        guard rows.indices.contains(index) else { return }
        switch rows[index] {
        case .group(let group, _, _):
            if closed.remove(group) == nil { closed.insert(group) }
            update()
        case .pull(let pull, _, _): onOpen(pull)
        }
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty, [36, 76, 49].contains(event.keyCode), table.selectedRow >= 0 else { return false }
        activate(table.selectedRow)
        return true
    }

    private func menu(for index: Int) -> NSMenu? {
        guard rows.indices.contains(index), let pull = rows[index].pull else { return nil }
        guard let page = monitor.source.page(of: pull.id) else { return nil }
        return MenuAction.menu([
            MenuAction("Open on \(monitor.service.name)") { NSWorkspace.shared.open(page) },
            MenuAction("Copy Link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(page.absoluteString, forType: .string)
            },
        ])
    }
}

extension ReviewsViewController: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { rows[row].pull == nil ? 34 : 56 }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { rows[row].pull != nil }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { ReviewRowView() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = ReviewCell()
        cell.service = monitor.service
        cell.isMerged = tab == .merged
        cell.row = rows[row]
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isApplying, NSApp.currentEvent?.type != .leftMouseDown, NSApp.currentEvent?.type != .leftMouseUp,
              rows.indices.contains(table.selectedRow), let pull = rows[table.selectedRow].pull else { return }
        onOpen(pull)
    }
}

final class ReviewCell: ListCell {
    var service = ReviewService.gitHub
    var isMerged = false
    var row: ReviewsViewController.Row = .group(.waiting, count: 0, isOpen: true) { didSet { describe() } }

    private func describe() {
        needsDisplay = true
        switch row {
        case .group(let group, let count, _):
            setAccessibilityLabel("\(group.title(service, isMerged: isMerged)), \(count)")
        case .pull(let pull, let group, _):
            let status = pull.status(in: group).text
            toolTip = "\(pull.title)\n\(pull.id.repository) \(pull.id.label), by \(pull.author)\n\(status)"
            setAccessibilityLabel("\(pull.title), number \(pull.id.number), by \(pull.author), \(status)")
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.cell)
    }

    override func draw(_ dirtyRect: NSRect) {
        switch row {
        case .group(let group, let count, let isOpen): draw(group: group.title(service, isMerged: isMerged), count, isOpen)
        case .pull(let pull, let group, let place): draw(pull, group, place)
        }
    }

    /// Its state, the title and how long ago; below, what matters about it most and who wants it.
    private func draw(_ pull: PullRequest, _ group: ReviewInbox.Group, _ place: String?) {
        let first: CGFloat = 17, second: CGFloat = 39, left: CGFloat = 40, right = bounds.maxX - 14
        let status = pull.status(in: group)
        draw(ReviewLook.icon(pull.state, size: 15), center: NSPoint(x: 23, y: first))
        draw(title: pull.title, age: pull.updated, x: left, right: right, middle: first)
        Avatar.draw(pull.author, in: NSRect(x: right - 16, y: second - 8, width: 16, height: 16))
        draw(ReviewLook.symbol(status.symbol, status.color, size: 12), center: NSPoint(x: left + 6, y: second))
        draw([status.text, pull.id.label, place].compactMap(\.self).joined(separator: "  \u{00B7}  "), .systemFont(ofSize: 13), .secondaryLabelColor, x: left + 18, middle: second, width: right - 24 - left - 18)
    }
}

extension ReviewInbox.Group {
    func title(_ service: ReviewService, isMerged: Bool = false) -> String {
        switch self {
        case .waiting: "Waiting for your review"
        case .reviewing: isMerged ? "Reviewed by you" : "You\u{2019}re reviewing"
        case .own: "Your \(service.request)s"
        }
    }
}
