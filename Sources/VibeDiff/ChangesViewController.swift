import AppKit
import VibeDiffCore

/// The files that are not committed yet, as a tree or as one list. Selecting a file selects it in the model.
final class ChangesViewController: SidebarListController {
    private let model: ProjectModel
    private let store: WindowLayoutStore
    private var closedFolders: Set<String> = []
    private var revealedPath: String?
    /// The message is below the list, and the files have boxes: always, but not while a merge is under way, which is committed as a whole.
    private(set) var isCommitting = false
    /// Files whose box the user changed; the others are checked unless git does not know them yet.
    private var choices: [String: Bool] = [:]
    let commitView = CommitView()
    /// The files have another order.
    var onLayout: () -> Void = {}
    var onCommit: (_ files: [ChangedFile], _ message: String, _ pushes: Bool) -> Void = { _, _, _ in }

    /// A list of files, or a tree of folders.
    let layoutControl = IconChoice([("list.bullet", "Files as a list"), ("list.bullet.indent", "Files in their folders")])
    private let countsLabel = NSTextField(labelWithString: "")
    override var titleView: NSView { heading }
    private lazy var heading: NSStackView = {
        let stack = NSStackView(views: [commitView.allBox, titleLabel])
        stack.spacing = 9
        stack.detachesHiddenViews = true
        return stack
    }()
    override var titleButton: NSView? { ending }
    private lazy var ending: NSStackView = {
        let stack = NSStackView(views: [countsLabel, layoutControl])
        stack.spacing = 8
        return stack
    }()

    init(model: ProjectModel, store: WindowLayoutStore) {
        self.model = model
        self.store = store
        super.init(label: "Changed files")
        titleLabel.stringValue = "Changes"
        list.allowsMultipleSelection = true
        // The file that is already selected can be chosen again: that ends a visit from a search.
        list.onOpen = { [weak self] in
            self?.choose($0.id)
            self?.model.keepSelection()
        }
        list.onMove = { [weak self] in self?.choose($0.id) }
        list.onToggle = { [weak self] id in
            guard let self else { return }
            let path = TreeRow.folderPath(id)
            if closedFolders.remove(path) == nil { closedFolders.insert(path) }
            showRows()
        }
        list.onCheck = { [weak self] in self?.check($0) }
        countsLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        showLayout()
        layoutControl.onChoose = { [weak self] index in
            guard let self else { return }
            store.changesAsList = index == 0
            showLayout()
            showRows()
            onLayout()
        }
        commitView.onCheckAll = { [weak self] in if let self { check(model.files) } }
        commitView.onClose = { [weak self] in self?.leaveCommit() }
        commitView.onCommit = { [weak self] pushes in if let self { onCommit(checkedFiles, commitView.message, pushes) } }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private var asList: Bool { store.changesAsList }

    /// One symbol, for the other way to show them.
    private func showLayout() {
        layoutControl.selected = asList ? 0 : 1
        for (index, button) in layoutControl.buttons.enumerated() { button.isHidden = index == layoutControl.selected }
        list.fitsPane = asList
        list.rowHeight = asList ? 38 : 28
    }

    /// In the order of the list.
    var shownFiles: [ChangedFile] { asList ? model.files.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending } : model.files }

    private func choose(_ id: String) {
        if let file = model.files.first(where: { $0.path == id }) { model.selection = file }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        showTitle()
    }

    /// Without its last word where that would be cut.
    private func showTitle() {
        let count = model.files.count, short = "\(count) \(count == 1 ? "file" : "files")", long = short + " changed"
        let room = view.bounds.width - 110 - countsLabel.intrinsicContentSize.width
        let title = count == 0 ? "Changes" : view.bounds.width > 0 && (long as NSString).size(withAttributes: [.font: titleLabel.font!]).width > room ? short : long
        if titleLabel.stringValue != title { titleLabel.stringValue = title }
    }

    override func update() {
        guard isViewLoaded else { return }
        updateCommit()
        errorLabel.stringValue = model.displayedError ?? ""
        errorLabel.isHidden = model.displayedError == nil
        emptyLabel.stringValue = "No changes"
        emptyLabel.isHidden = !model.files.isEmpty || model.displayedError != nil
        let count = model.files.count
        countsLabel.attributedStringValue = model.files.reduce(LineCount()) { $0 + (model.lineCounts[$1.path] ?? LineCount()) }.text()
        layoutControl.isHidden = count == 0
        showTitle()

        let selected = model.selection.flatMap { $0.status == .unchanged || $0.revision != nil ? nil : $0.path }
        // Another file opens the folders around it; a rebuilt list leaves them, the scrolling and the keyboard's row alone.
        let isNew = selected != revealedPath
        if isNew, let selected { closedFolders = closedFolders.filter { !selected.hasPrefix($0 + "/") } }
        showRows()
        guard isNew || list.selectedRow == nil else { return }
        revealedPath = selected
        list.select(selected, revealing: isNew)
    }

    private func showRows() {
        var rows: [TreeRow] = []
        var checkedCounts: [String: Int] = [:]
        @discardableResult func count(_ folder: ChangeFolder) -> Int {
            let count = folder.folders.reduce(folder.files.count(where: isChecked)) { $0 + count($1) }
            checkedCounts[folder.path] = count
            return count
        }
        let tree = model.changeTree
        if isCommitting { count(tree) }
        func state(_ checked: Int, of total: Int) -> NSControl.StateValue? {
            isCommitting ? checked == 0 ? .off : checked == total ? .on : .mixed : nil
        }
        func add(_ folder: ChangeFolder, depth: Int) {
            for inner in folder.folders {
                let isOpen = !closedFolders.contains(inner.path)
                rows.append(TreeRow(inner, depth: depth, isOpen: isOpen, check: state(checkedCounts[inner.path] ?? 0, of: inner.count)))
                if isOpen { add(inner, depth: depth + 1) }
            }
            rows += folder.files.map { TreeRow($0, depth: depth, check: state(isChecked($0) ? 1 : 0, of: 1), counts: model.lineCounts[$0.path]) }
        }
        if asList {
            rows = shownFiles.map { TreeRow($0, depth: 0, check: state(isChecked($0) ? 1 : 0, of: 1), showsFolder: true, counts: model.lineCounts[$0.path]) }
        } else {
            add(tree, depth: 0)
        }
        list.show(rows)
    }

    // MARK: Committing

    private func isChecked(_ file: ChangedFile) -> Bool { choices[file.path] ?? (!file.isUntracked || file.isUntrackedMove) }
    var checkedFiles: [ChangedFile] { model.files.filter(isChecked) }

    /// The keyboard goes to the message.
    func openCommit() {
        loadViewIfNeeded()
        if isCommitting { commitView.focus() }
    }

    /// Back to the list; the message stays.
    func leaveCommit() {
        if (view.window?.firstResponder as? NSView)?.isDescendant(of: commitView) == true { list.focus() }
    }

    private func showCommit(_ isShown: Bool) {
        guard isShown != isCommitting else { return }
        if !isShown { leaveCommit() }
        isCommitting = isShown
        commitView.allBox.isHidden = !isShown
        if isShown {
            commitView.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(commitView)
            listBottom.isActive = false
            NSLayoutConstraint.activate([
                commitView.topAnchor.constraint(equalTo: list.bottomAnchor),
                commitView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                commitView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                commitView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            ])
        } else {
            commitView.removeFromSuperview()
            listBottom.isActive = true
        }
    }

    func committed(_ message: String) {
        commitView.clear(message)
        commitView.amend(false, latest: nil)
        leaveCommit()
    }

    private func updateCommit() {
        showCommit(!model.files.isEmpty && model.operation == nil)
        guard isCommitting else { return }
        if model.isListCurrent, !choices.isEmpty {
            let paths = Set(model.files.map(\.path))
            choices = choices.filter { paths.contains($0.key) }
        }
        let isOnBranch = if case .branch? = model.head { true } else { false }
        commitView.show(checked: model.files.count(where: isChecked), of: model.files.count,
                        canRun: model.isListCurrent && model.activity == nil, canPush: isOnBranch)
    }

    private func check(_ id: String) {
        check(id.hasSuffix("/") ? model.files.filter { $0.path.hasPrefix(id) } : model.files.filter { $0.path == id })
    }

    /// All of them, or none if all are.
    private func check(_ files: [ChangedFile]) {
        let isOn = !files.allSatisfy(isChecked)
        for file in files { choices[file.path] = isOn }
        updateCommit()
        showRows()
    }
}

extension TreeRow {
    init(_ folder: ChangeFolder, depth: Int, isOpen: Bool, check: NSControl.StateValue? = nil) {
        self.init(id: Self.folderID(folder.path), name: folder.name, depth: depth, kind: .folder(isOpen: isOpen), icon: .folder(folder.path, isOpen: isOpen),
                  trailing: "\(folder.count)", toolTip: folder.path, check: check)
    }

    /// `showsFolder`: in a list of files, the folder follows the name.
    init(_ file: ChangedFile, depth: Int, check: NSControl.StateValue? = nil, showsFolder: Bool = false, counts: LineCount? = nil) {
        let folder = (file.path as NSString).deletingLastPathComponent
        self.init(id: file.path, name: (file.path as NSString).lastPathComponent, depth: depth, icon: .file(file.path), mark: FileMark(file),
                  trailing: showsFolder && !folder.isEmpty ? folder + "/" : "", toolTip: file.oldPath.map { "\($0) \u{2192} \(file.path)" } ?? file.path, check: check, counts: counts, isFlat: showsFolder)
    }
}

/// Symbols of which one is chosen, as the diff modes are.
final class IconChoice: NSStackView {
    let buttons: [IconButton]
    var onChoose: (Int) -> Void = { _ in }
    var selected = 0 { didSet { showSelected() } }

    init(_ choices: [(symbol: String, title: String)]) {
        buttons = choices.enumerated().map { index, choice in
            let button = IconButton(choice.symbol, choice.title, size: 24, pointSize: 13)
            button.tag = index
            return button
        }
        super.init(frame: .zero)
        spacing = 2
        for button in buttons {
            button.target = self
            button.action = #selector(clicked(_:))
            addArrangedSubview(button)
        }
        showSelected()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func showSelected() {
        for button in buttons {
            button.isOpen = button.tag == selected
            button.contentTintColor = button.tag == selected ? .labelColor : .secondaryLabelColor
            button.setAccessibilityValue(button.tag == selected)
        }
    }

    @objc private func clicked(_ sender: NSButton) { onChoose(sender.tag) }
}
