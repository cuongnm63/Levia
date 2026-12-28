import AppKit
import VibeDiffCore

/// The left pane: one of its lists, chosen with the `NavigationTabs`, and the npm scripts below it.
final class SidebarViewController: NSViewController, NSSplitViewDelegate {
    enum Content: String, CaseIterable {
        case files, changes, reviews, issues, history

        /// It has the place of the lists and the code.
        var isScreen: Bool { self == .reviews || self == .issues || self == .history }

        var title: String {
            switch self {
            case .files: "Code"
            case .changes: "Changes"
            case .reviews: "Pull requests"
            case .issues: "Issues"
            case .history: "History"
            }
        }

        /// In the Navigate menu, which has its shortcut.
        var action: Selector {
            switch self {
            case .files: #selector(ProjectWindowController.showFiles(_:))
            case .changes: #selector(ProjectWindowController.showChanges(_:))
            case .reviews: #selector(ProjectWindowController.showReviews(_:))
            case .issues: #selector(ProjectWindowController.showIssues(_:))
            case .history: #selector(ProjectWindowController.toggleGitLog(_:))
            }
        }

        var image: NSImage? {
            switch self {
            case .files: BarSymbol.code
            case .changes: BarSymbol.changes
            case .reviews: BarSymbol.system("arrow.triangle.pull")
            case .issues: BarSymbol.system("checklist")
            case .history: BarSymbol.history
            }
        }
    }

    let changes: ChangesViewController
    let files: FilesViewController
    let scripts: ScriptsViewController
    let reviews: ReviewsViewController
    let issues: IssuesViewController
    private let model: ProjectModel
    private let store: WindowLayoutStore
    private(set) var content: Content
    /// Before the pull requests or the issues.
    private(set) var previous = Content.changes
    /// Whether the pane is open: the list of all files is read only while it can be seen.
    var isOpen = true { didSet { if isOpen != oldValue { readFiles() } } }
    private let panes = IslandSplitView()
    let lists = NSView()
    /// The scripts were just added and have no height yet.
    private var needsHeight = false
    /// Whether the scripts are wanted; without any there is nothing to show.
    var showsScripts: Bool {
        didSet {
            guard showsScripts != oldValue else { return }
            store.showsScripts = showsScripts
            placeScripts()
        }
    }
    var areScriptsShown: Bool { showsScripts && model.hasScripts }

    init(model: ProjectModel, runner: ScriptRunner, store: WindowLayoutStore, project: ProjectStore, reviews monitor: ReviewMonitor, linear: LinearMonitor) {
        self.model = model
        self.store = store
        changes = ChangesViewController(model: model, store: store)
        files = FilesViewController(model: model, store: project)
        scripts = ScriptsViewController(model: model, runner: runner)
        reviews = ReviewsViewController(monitor: monitor)
        issues = IssuesViewController(monitor: linear)
        // It is the same for all projects, and this one may have no issues.
        content = store.sidebar == .issues && !project.linear.isShown ? .changes : store.sidebar
        showsScripts = store.showsScripts
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func loadView() {
        panes.isVertical = false
        panes.delegate = self
        lists.becomeIsland()
        scripts.view.becomeIsland()
        panes.addArrangedSubview(lists)
        view = panes
        place()
        placeScripts()
    }

    /// The history is no list.
    private func controller(_ content: Content) -> (any NSViewController & SidebarList)? {
        switch content {
        case .files: files
        case .changes: changes
        case .reviews: reviews
        case .issues: issues
        case .history: nil
        }
    }

    var shown: Content { content }

    func show(_ content: Content) {
        if !self.content.isScreen { previous = self.content }
        self.content = content
        store.sidebar = content
        place()
    }

    func update() {
        place()
        placeScripts()
        controller(shown)?.update()
    }

    // MARK: The scripts

    private func placeScripts() {
        guard isViewLoaded, areScriptsShown != (scripts.parent != nil) else { return }
        if areScriptsShown {
            addChild(scripts)
            panes.addArrangedSubview(scripts.view)
            scripts.update()
            needsHeight = true
            view.needsLayout = true
        } else {
            let hadFocus = (view.window?.firstResponder as? NSView)?.isDescendant(of: scripts.view) == true
            panes.removeArrangedSubview(scripts.view)
            drop(scripts)
            if hadFocus { focus() }
        }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        guard needsHeight, panes.bounds.height > 0 else { return }
        needsHeight = false
        panes.setPosition((panes.bounds.height * (1 - store.scriptsShare)).rounded(), ofDividerAt: 0)
    }

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposed: CGFloat, ofSubviewAt index: Int) -> CGFloat { 100 }
    func splitView(_ splitView: NSSplitView, effectiveRect proposedEffectiveRect: NSRect, forDrawnRect drawnRect: NSRect, ofDividerAt dividerIndex: Int) -> NSRect {
        splitView.grabArea(of: drawnRect)
    }
    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposed: CGFloat, ofSubviewAt index: Int) -> CGFloat { splitView.bounds.height - 80 }

    func splitViewDidResizeSubviews(_ notification: Notification) {
        // Only a drag of the divider is a choice.
        guard areScriptsShown, !needsHeight, NSApp.currentEvent?.type == .leftMouseDragged, panes.bounds.height > 0 else { return }
        store.scriptsShare = scripts.view.frame.height / panes.bounds.height
    }

    func focus() { controller(shown)?.focus() }

    private func place() {
        guard isViewLoaded else { return }
        readFiles()
        guard !shown.isScreen, let wanted = controller(shown) else { return }
        guard wanted.parent == nil || wanted.view.isHidden else { return }
        let hadFocus = (view.window?.firstResponder as? NSView)?.isDescendant(of: lists) == true
        if wanted.parent == nil {
            addChild(wanted)
            let child = wanted.view
            child.translatesAutoresizingMaskIntoConstraints = false
            lists.addSubview(child)
            NSLayoutConstraint.activate([
                child.topAnchor.constraint(equalTo: lists.topAnchor),
                child.bottomAnchor.constraint(equalTo: lists.bottomAnchor),
                child.leadingAnchor.constraint(equalTo: lists.leadingAnchor),
                child.trailingAnchor.constraint(equalTo: lists.trailingAnchor),
            ])
        }
        wanted.view.isHidden = false
        wanted.update()
        if hadFocus { wanted.focus() }
        for other in children where other !== wanted && other !== scripts { other.view.isHidden = true }
    }

    private func readFiles() {
        let wanted = isOpen && shown == .files
        guard model.showsAllFiles != wanted else { return }
        model.showsAllFiles = wanted
        if !wanted { files.update() }
    }
}

/// A number in a capsule, green if nothing else is said.
enum CountBadge {
    static func image(_ count: Int, color: NSColor = NSColor(srgbRed: 0.12, green: 0.52, blue: 0.25, alpha: 1)) -> NSImage {
        let text = NSAttributedString(string: count > 99 ? "99+" : "\(count)", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .bold), .foregroundColor: NSColor.white,
        ])
        let size = NSSize(width: max(16, text.size().width.rounded(.up) + 8), height: 16)
        return NSImage(size: size, flipped: false) { rect in
            color.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8).fill()
            let inner = text.size()
            text.draw(at: NSPoint(x: (rect.width - inner.width) / 2, y: (rect.height - inner.height) / 2))
            return true
        }
    }
}
