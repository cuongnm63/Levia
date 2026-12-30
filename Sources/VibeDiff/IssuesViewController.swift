import AppKit
import VibeDiffCore

/// The open issues that are assigned to the user, a tab for each state; or what a search finds in Linear, also finished ones, those of the user or of everyone.
final class IssuesViewController: NSViewController, SidebarList {
    struct Row: Equatable {
        let entry: LinearInbox.Entry
        let isOpen: Bool
        /// In a list with several states.
        var showsState = false
        var showsAssignee = false
        var issue: LinearIssue { entry.issue }
    }

    private let monitor: LinearMonitor
    let frame = ListFrame("Issues")
    let moreButton = IconButton("ellipsis", "Connection", size: 22, pointSize: 13)
    private(set) var rows: [Row] = []
    private var groups: [LinearInbox.Group] = []
    /// The state whose issues are listed.
    private(set) var tab: String?
    private var tabTitles: [[String]] = []
    /// The tab of the one beside the list is still to be chosen.
    private var isLooking = false
    /// The issues whose parts are hidden, by `id`.
    private var closedIssues: Set<String> = []
    private var isApplying = false
    /// Not only what is assigned to the user.
    private(set) var searchesAll = false
    /// For `foundFor`; nil until Linear answers.
    private var found: [LinearIssue]?
    private var foundFor = "", searchProblem: LinearProblem?
    private let search = LatestSearch<[LinearIssue]>()
    /// The number of the one beside it.
    var shown: String? { didSet {
        guard shown != oldValue else { return }
        isLooking = shown != nil
        update()
        select()
    } }
    /// Only their issues are listed; none means all.
    var projects: [LinearProject] = [] { didSet {
        guard projects != oldValue else { return }
        if !foundFor.isEmpty { look() }
        update()
    } }
    var onOpen: (LinearIssue) -> Void = { _ in }
    var onConnect: () -> Void = {}
    var onDisconnect: () -> Void = {}
    var onSettings: () -> Void = {}
    private var clock: Timer?

    init(monitor: LinearMonitor) {
        self.monitor = monitor
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func loadView() {
        for (button, action) in [(frame.refreshButton, #selector(refresh(_:))), (moreButton, #selector(showMore(_:))), (frame.actionButton, #selector(act(_:)))] as [(NSButton, Selector)] {
            button.target = self
            button.action = action
        }
        frame.buttons.insertArrangedSubview(moreButton, at: 0)
        frame.refreshButton.toolTip = "Ask Linear now"
        frame.searchButton.toolTip = "Search issues in Linear"
        frame.field.placeholderString = "Words or number, such as TEA-12"
        frame.onSearch = { [weak self] in
            guard let self else { return }
            if frame.query != foundFor { look(after: LatestSearch<[LinearIssue]>.pause) }
            update()
        }
        frame.onReturn = { [weak self] in self?.activate(0) }
        frame.table.setAccessibilityLabel("Issues")
        frame.table.dataSource = self
        frame.table.delegate = self
        frame.table.target = self
        frame.table.action = #selector(clicked(_:))
        frame.table.onKey = { [weak self] in self?.handle($0) ?? false }
        frame.table.onCopy = { [weak self] in
            guard let self, rows.indices.contains(frame.table.selectedRow) else { return }
            IssueViewController.copy(rows[frame.table.selectedRow].issue)
        }
        frame.table.onMenu = { [weak self] index in self.flatMap { $0.rows.indices.contains(index) ? $0.rows[index].issue : nil }.map { MenuAction.menu(Self.actions(for: $0)) } }
        view = frame
        update()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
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

    static func actions(for issue: LinearIssue) -> [MenuAction] {
        [
            MenuAction("Open in Linear") { IssueViewController.open(issue.url) },
            MenuAction("Copy Title as Link") { IssueViewController.copy(issue) },
            MenuAction("Copy URL") { IssueViewController.copy(issue.url.absoluteString) },
            MenuAction("Copy Number") { IssueViewController.copy(issue.number) },
            MenuAction("Copy Branch Name") { IssueViewController.copy(issue.branch) },
        ]
    }

    func update() {
        guard isViewLoaded else { return }
        let inbox = monitor.inbox, problem = monitor.problem, isConnected = monitor.isConnected, names = LinearSettings(projects: projects).names
        groups = inbox?.groups(of: LinearSettings(projects: projects).ids) ?? []
        if isLooking, inbox != nil {
            isLooking = false
            if let group = groups.first(where: { $0.issues.contains { $0.number == shown } }) { tab = Self.tab(group.state) }
        }
        let group = groups.first { Self.tab($0.state) == tab } ?? groups.first
        if inbox != nil { tab = group.map { Self.tab($0.state) } }
        showTabs()
        frame.searchButton.isHidden = !isConnected
        if !isConnected { frame.endSearch() }
        if !frame.query.isEmpty { return showFound() }
        let new = open(group?.entries ?? [])
        frame.note = new.isEmpty ? nil : problem.map { "Not up to date. " + $0.text }
        frame.messageLabel.isHidden = !new.isEmpty
        frame.messageLabel.stringValue = !isConnected ? "Your issues in Linear, beside the code.\n\nStart a branch for one, send it to Claude, change its state or comment on it."
            : problem?.text ?? (inbox == nil ? "Loading\u{2026}" : names.map { "No open issue of \($0) is assigned to you." } ?? "No open issue is assigned to you.")
        frame.actionButton.title = !isConnected ? "Connect Linear\u{2026}" : problem == .notLoggedIn ? "New API Key\u{2026}" : "Try Again"
        frame.actionButton.isHidden = !new.isEmpty || isConnected && problem == nil
        for button in [moreButton, frame.refreshButton] { button.isHidden = !isConnected }
        moreButton.toolTip = inbox.map { "\($0.workspace), as \($0.viewer)" + (names.map { "\nOnly issues of \($0)" } ?? "") } ?? "Connection"
        show(new)
    }

    private func show(_ new: [Row]) {
        guard new != rows else { return }
        frame.keepingPlace {
            rows = new
            isApplying = true
            frame.table.reloadData()
            isApplying = false
            select()
        }
    }

    /// Teams can use one name for different kinds of states.
    private static func tab(_ state: LinearState) -> String { "\(state.kind.rawValue) \(state.name)" }

    private func showTabs() {
        let isSearching = !frame.query.isEmpty, titles = isSearching ? [["Mine", ""], ["All", ""]] : groups.map { [$0.state.name, String($0.issues.count)] }
        frame.showsTabs = !titles.isEmpty
        if titles != tabTitles {
            tabTitles = titles
            frame.tabs.show(titles.enumerated().map { index, title in
                let button = PillButton(title[0], target: self, action: #selector(chooseTab(_:)))
                button.isTab = true
                button.detail = title[1]
                button.tag = index
                button.setAccessibilityLabel(title.filter { !$0.isEmpty }.joined(separator: ", "))
                return button
            })
        }
        if isSearching { return frame.tabs.items.forEach { ($0 as? PillButton)?.isSelected = ($0.tag == 1) == searchesAll } }
        for (view, group) in zip(frame.tabs.items, groups) { (view as? PillButton)?.isSelected = Self.tab(group.state) == tab }
    }

    @objc private func chooseTab(_ sender: NSButton) {
        if !frame.query.isEmpty {
            guard searchesAll != (sender.tag == 1) else { return }
            searchesAll.toggle()
            look()
            update()
            return frame.table.scroll(.zero)
        }
        guard groups.indices.contains(sender.tag) else { return }
        tab = Self.tab(groups[sender.tag].state)
        update()
        frame.table.scroll(.zero)
    }

    // MARK: Searching

    private func look(after pause: Duration = .zero) {
        let text = frame.query, isMine = !searchesAll, ids = LinearSettings(projects: projects).ids, monitor = monitor
        (found, foundFor, searchProblem) = (nil, text, nil)
        guard !text.isEmpty else { return search.stop() }
        search.ask(after: pause, { try await monitor.issues(matching: text, isMine: isMine, projects: ids) }) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let issues): found = issues
            case .failure(let error): searchProblem = error as? LinearProblem ?? .failed(error.localizedDescription)
            }
            update()
        }
    }

    private func showFound() {
        let place = LinearSettings(projects: projects).names.map { " of \($0)" } ?? ""
        frame.note = nil
        frame.messageLabel.isHidden = found?.isEmpty == false
        frame.messageLabel.stringValue = searchProblem?.text ?? (found == nil ? "Searching\u{2026}" : "No issue\(place)\(searchesAll ? "" : " that is assigned to you") fits \u{201C}\(foundFor)\u{201D}.")
        frame.actionButton.title = searchProblem == .notLoggedIn ? "New API Key\u{2026}" : "Try Again"
        frame.actionButton.isHidden = searchProblem == nil
        show((found ?? []).map { Row(entry: LinearInbox.Entry($0), isOpen: true, showsState: true, showsAssignee: searchesAll) })
    }

    private func open(_ entries: [LinearInbox.Entry]) -> [Row] {
        var hidden = Int.max
        return entries.compactMap { entry in
            guard entry.depth < hidden else { return nil }
            let isOpen = !closedIssues.contains(entry.issue.id)
            hidden = isOpen || entry.partCount == 0 ? .max : entry.depth + 1
            return Row(entry: entry, isOpen: isOpen)
        }
    }

    /// Shows or hides the parts of an issue.
    func setOpen(_ isOpen: Bool, _ index: Int) -> Bool {
        guard rows.indices.contains(index), rows[index].entry.partCount > 0, isOpen != rows[index].isOpen else { return false }
        if isOpen { closedIssues.remove(rows[index].issue.id) } else { closedIssues.insert(rows[index].issue.id) }
        update()
        return true
    }

    func focus() { view.window?.makeFirstResponder(frame.table) }

    private func select() {
        guard isViewLoaded else { return }
        isApplying = true
        defer { isApplying = false }
        let row = shown.flatMap { number in rows.firstIndex { $0.issue.number == number } }
        frame.table.selectRowIndexes(row.map { IndexSet(integer: $0) } ?? [], byExtendingSelection: false)
    }

    func moreMenu() -> NSMenu {
        MenuAction.menu([
            MenuAction("Choose Projects\u{2026}") { [weak self] in self?.onSettings() },
            MenuAction("New API Key\u{2026}") { [weak self] in self?.onConnect() },
            MenuAction("Disconnect Linear\u{2026}") { [weak self] in self?.onDisconnect() },
        ])
    }

    @objc private func showMore(_ sender: NSButton) { moreMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: sender.isFlipped ? sender.bounds.maxY + 4 : -4), in: sender) }
    @objc private func refresh(_ sender: Any?) {
        monitor.refresh()
        guard !frame.query.isEmpty else { return }
        look()
        update()
    }

    @objc private func act(_ sender: Any?) { if !monitor.isConnected || (frame.query.isEmpty ? monitor.problem : searchProblem) == .notLoggedIn { onConnect() } else { refresh(sender) } }
    @objc private func clicked(_ sender: Any?) {
        let index = frame.table.clickedRow
        if rows.indices.contains(index), let event = NSApp.currentEvent,
           frame.table.convert(event.locationInWindow, from: nil).x < IssueCell.arrow(rows[index].entry.depth) + 7, setOpen(!rows[index].isOpen, index) { return }
        activate(index)
    }

    func activate(_ index: Int) {
        if rows.indices.contains(index) { onOpen(rows[index].issue) }
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return false }
        if [123, 124].contains(event.keyCode) { return setOpen(event.keyCode == 124, frame.table.selectedRow) }
        guard [36, 76, 49].contains(event.keyCode), frame.table.selectedRow >= 0 else { return false }
        activate(frame.table.selectedRow)
        return true
    }
}

extension IssuesViewController: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { 56 }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { ReviewRowView() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = IssueCell()
        cell.row = rows[row]
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = frame.table.selectedRow
        guard !isApplying, NSApp.currentEvent?.type != .leftMouseDown, NSApp.currentEvent?.type != .leftMouseUp, rows.indices.contains(row) else { return }
        onOpen(rows[row].issue)
    }
}

private final class IssueCell: ListCell {
    var row: IssuesViewController.Row? { didSet { describe() } }
    private static let step: CGFloat = 20
    /// The list is narrow: deeper ones stand no further to the right.
    private static func inset(_ depth: Int) -> CGFloat { CGFloat(min(depth, 4)) * step }
    /// Where the arrow of one with parts is.
    static func arrow(_ depth: Int) -> CGFloat { 14 + inset(depth) }

    private func describe() {
        needsDisplay = true
        if let issue = row?.issue {
            toolTip = ([issue.title, "\(issue.number), \(issue.state.name), \(issue.priorityName)"] + (issue.parent.map { ["Sub-issue of \($0.number) \($0.title)"] } ?? []) + (issue.labels.isEmpty ? [] : [issue.labels.map(\.name).joined(separator: ", ")])).joined(separator: "\n")
            setAccessibilityLabel("\(issue.title), \(issue.number), \(issue.state.name), \(issue.priorityName)")
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.cell)
    }

    override func draw(_ dirtyRect: NSRect) {
        if let row { draw(row) }
    }

    /// The title and how long ago it changed; below, how much it matters, its number, its project and the dots of its labels.
    private func draw(_ row: IssuesViewController.Row) {
        let entry = row.entry, isOpen = row.isOpen
        let issue = entry.issue, inset = Self.inset(entry.depth), first: CGFloat = 17, second: CGFloat = 39, left = 45 + inset, right = bounds.maxX - 14
        NSColor.separatorColor.setFill()
        for level in 0..<Int(inset / Self.step) { NSRect(x: 27.5 + CGFloat(level) * Self.step, y: 0, width: 1, height: bounds.height).fill() }
        if entry.partCount > 0 { draw(ReviewLook.symbol(isOpen ? "chevron.down" : "chevron.right", .secondaryLabelColor, size: 8, weight: .semibold), center: NSPoint(x: Self.arrow(entry.depth), y: first)) }
        draw(IssueLook.priority(issue.priority), center: NSPoint(x: 28 + inset, y: first))
        draw(title: issue.title, age: issue.updated, x: left, right: right, middle: first)
        let dots = issue.labels.prefix(4)
        for (index, label) in dots.enumerated() { draw(IssueLook.dot(label), center: NSPoint(x: right - 5 - CGFloat(dots.count - 1 - index) * 12, y: second)) }
        var x = left
        // It is in the tab of its parent.
        if entry.depth > 0 || row.showsState {
            draw(IssueLook.icon(issue.state, size: 12), center: NSPoint(x: left + 6, y: second))
            x += 18
        }
        // Below its parent both would only repeat what stands there.
        let place = entry.depth > 0 ? nil : issue.parent.map { "\u{2039} \($0.title)" } ?? issue.project?.name
        let hidden = entry.partCount > 0 && !isOpen ? "\(entry.partCount) sub-issue\(entry.partCount == 1 ? "" : "s")" : nil
        draw([issue.number, hidden, row.showsAssignee ? issue.assignee : nil, place].compactMap(\.self).joined(separator: "  \u{00B7}  "), .systemFont(ofSize: 13), .secondaryLabelColor, x: x, middle: second, width: right - CGFloat(dots.count) * 12 - 8 - x)
    }
}
