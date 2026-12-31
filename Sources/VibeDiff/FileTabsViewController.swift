import AppKit
import VibeDiffCore

/// The path, the tabs of the files, the code, and below it what to do next with a changed file. It follows the model's selection, which stays the one truth; a tab holds no content.
final class FileTabsViewController: NSViewController {
    final class Tab {
        var path: String
        /// Set for a version of the past.
        var past: ChangedFile?
        var id: String { past?.id ?? path }
        /// Passed by with the keyboard: the next file takes its place.
        var isPassing = true
        var lastShown = 0
        init(_ file: ChangedFile) {
            path = file.path
            take(file)
        }

        func take(_ file: ChangedFile) {
            path = file.path
            past = file.revision == nil ? nil : file
        }
    }

    static let limit = 30
    private let model: ProjectModel
    private let code: CodeViewController
    private(set) var tabs: [Tab] = []
    private(set) var shown: Tab?
    private var showCount = 0
    let modes = ModeControl(returnsToFile: true)
    private(set) lazy var bar = TabBar(addTitle: "Go to File or Folder", label: "Files", look: .files, trailing: placeLabel)
    /// Which of the changed files it is.
    private let placeLabel = NSTextField(labelWithString: "")
    /// Below the code: back and on through the changed files, each with its keys, and the file for the chat between them.
    let previousButton = FilledButton("Prev"), askButton = FilledButton("Ask Claude", symbol: "bubble.left"), nextButton = FilledButton("Next", isMain: true)
    private var keysObserver: NSObjectProtocol?
    private let steps = NSView()
    private var stepsHeight: NSLayoutConstraint?
    static let stepsHeight: CGFloat = 54
    var onAdd: () -> Void = {}
    /// A file was asked for, also the one that is shown.
    var onChoose: () -> Void = {}
    private var isFollowing = false
    /// The files in the tabs changed, or the one that is shown.
    var onFiles: (OpenFiles) -> Void = { _ in }
    /// nil until `open` was called: the tabs of before are still to come.
    private var saved: OpenFiles?

    init(model: ProjectModel, code: CodeViewController) {
        self.model = model
        self.code = code
        super.init(nibName: nil, bundle: nil)
        code.headerEnd = modes
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func loadView() {
        let root = NSView()
        bar.onAdd = { [weak self] in self?.onAdd() }
        bar.onChoose = { [weak self] id in
            guard let self, let tab = tab(id) else { return }
            show(tab)
            code.focus()
        }
        bar.onKeep = { [weak self] id in if let self, let tab = tab(id), tab === shown { model.keepSelection() } }
        bar.onClose = { [weak self] id in
            if let self, let tab = tab(id) { close(tab) }
        }
        bar.onCloseOthers = { [weak self] id in
            guard let self, let tab = tab(id) else { return }
            show(tab)
            for other in tabs where other !== tab { close(other) }
        }
        placeLabel.font = ChatTheme.code(13)
        placeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        code.onTyped = { [weak self] in self?.update() }
        model.onChoose = { [weak self] in if let self, !isFollowing { onChoose() } }
        addChild(code)
        let line = HairlineView()
        for view in [previousButton, askButton, nextButton, line] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            steps.addSubview(view)
        }
        // In a narrow pane the one in the middle gives way.
        askButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        keysObserver = NotificationCenter.default.addObserver(forName: Shortcuts.changed, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.showKeys() } }
        showKeys()
        steps.clipsToBounds = true
        let height = steps.heightAnchor.constraint(equalToConstant: 0)
        stepsHeight = height
        for view in [code.header, bar, code.view, steps] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            code.header.topAnchor.constraint(equalTo: root.topAnchor),
            code.header.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            code.header.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bar.topAnchor.constraint(equalTo: code.header.bottomAnchor),
            bar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            code.view.topAnchor.constraint(equalTo: bar.bottomAnchor),
            code.view.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            code.view.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            code.view.bottomAnchor.constraint(equalTo: steps.topAnchor),
            steps.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            steps.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            steps.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            height,
            line.topAnchor.constraint(equalTo: steps.topAnchor), line.heightAnchor.constraint(equalToConstant: 1),
            line.leadingAnchor.constraint(equalTo: steps.leadingAnchor), line.trailingAnchor.constraint(equalTo: steps.trailingAnchor),
            previousButton.topAnchor.constraint(equalTo: steps.topAnchor, constant: 10),
            previousButton.leadingAnchor.constraint(equalTo: steps.leadingAnchor, constant: 16),
            askButton.centerYAnchor.constraint(equalTo: previousButton.centerYAnchor),
            askButton.leadingAnchor.constraint(equalTo: previousButton.trailingAnchor, constant: 10),
            nextButton.centerYAnchor.constraint(equalTo: previousButton.centerYAnchor),
            nextButton.trailingAnchor.constraint(equalTo: steps.trailingAnchor, constant: -16),
            nextButton.leadingAnchor.constraint(greaterThanOrEqualTo: askButton.trailingAnchor, constant: 10),
        ])
        view = root
        showTabs()
    }

    /// `files`: the changes, while their list is the one that is chosen.
    func showSteps(_ files: [ChangedFile]) {
        guard isViewLoaded else { return }
        let index = model.selection.flatMap { shown in shown.revision == nil ? files.firstIndex { $0.path == shown.path } : nil }
        placeLabel.stringValue = index.map { "\($0 + 1)/\(files.count)" } ?? ""
        stepsHeight?.constant = index == nil ? 0 : Self.stepsHeight
        steps.isHidden = index == nil
        let previous = index.flatMap { $0 > 0 ? files[$0 - 1] : nil }, next = index.flatMap { files.indices.contains($0 + 1) ? files[$0 + 1] : nil }
        // At an end the button stays in its place, dimmed, so that the others do not move.
        previousButton.isEnabled = previous != nil
        nextButton.isEnabled = next != nil
        // Where it leads is in the tooltip, with the keys once more.
        func name(_ file: ChangedFile?, _ title: String) -> String { file.map { "\(title): \(($0.path as NSString).lastPathComponent)" } ?? title }
        Shortcuts.shared.tip(previousButton, name(previous, "Previous file"), #selector(ProjectWindowController.previousFile(_:)))
        Shortcuts.shared.tip(nextButton, name(next, "Next file"), #selector(ProjectWindowController.nextFile(_:)))
    }

    /// The keys stand on the buttons, as the user has them now.
    private func showKeys() {
        previousButton.detail = Shortcuts.shared.text(#selector(ProjectWindowController.previousFile(_:)))
        nextButton.detail = Shortcuts.shared.text(#selector(ProjectWindowController.nextFile(_:)))
    }

    private func tab(_ id: ObjectIdentifier) -> Tab? { tabs.first { ObjectIdentifier($0) == id } }

    // MARK: Files

    /// Called after every update of the model, before the code is shown.
    func update() {
        isFollowing = true
        defer { isFollowing = false }
        followRenames()
        guard let file = model.selection else {
            // Its change is gone, and it was not kept.
            guard let gone = shown else { return }
            shown = nil
            remove(gone)
            if let last = tabs.max(by: { $0.lastShown < $1.lastShown }) { show(last) }
            return showTabs()
        }
        if shown?.id != file.id { follow(file) }
        guard let shown else { return }
        if model.keepsSelection, shown.isPassing {
            shown.isPassing = false
            limitTabs()
        } else if !shown.isPassing, !model.keepsSelection {
            // Calls this again.
            return model.keepSelection()
        }
        showTabs()
    }

    /// Opens these tabs again, before those that are there already.
    func open(_ files: OpenFiles) {
        // Nobody asked for them now.
        isFollowing = true
        defer { isFollowing = false }
        saved = files
        let kept = tabs.filter { !$0.isPassing }, paths = files.paths.filter { path in !kept.contains { $0.id == path } }
        guard !paths.isEmpty else { return save() }
        let old = paths.map { path in
            let tab = Tab(ChangedFile(path: path, status: .unchanged))
            tab.isPassing = false
            return tab
        }
        tabs = old + kept
        if kept.isEmpty {
            shown = nil
            show(old.first { $0.path == files.shown } ?? old[0])
        } else {
            showTabs()
        }
    }

    private func save() {
        guard let saved else { return }
        let now = tabs.filter { $0.past == nil && !$0.isPassing }, shownPath = now.contains { $0 === shown } ? shown?.path : nil
        let files = OpenFiles(paths: now.map(\.path), shown: shownPath)
        guard files != saved else { return }
        self.saved = files
        onFiles(files)
    }

    /// A file, or a folder with files in tabs, has another place now.
    func move(_ old: String, to new: String) {
        for tab in tabs where tab.past == nil && (tab.path + "/").hasPrefix(old + "/") {
            code.forgetPlace(of: tab.id)
            tab.path = new + tab.path.dropFirst(old.count)
            if tab === shown { model.open(path: tab.path) }
        }
        showTabs()
    }

    private func followRenames() {
        let paths = Set(tabs.map(\.path))
        for file in model.files where file.oldPath.map(paths.contains) == true {
            guard let tab = tabs.first(where: { $0.id == file.oldPath }), !model.files.contains(where: { $0.path == tab.path }) else { continue }
            if let other = tabs.first(where: { $0.id == file.path }) {
                if shown === tab { shown = other }
                other.isPassing = other.isPassing && tab.isPassing
                remove(tab)
            } else {
                code.forgetPlace(of: tab.id)
                tab.path = file.path
            }
        }
    }

    private func follow(_ file: ChangedFile) {
        let next: Tab
        if let known = tabs.first(where: { $0.id == file.id }) {
            next = known
        } else if let passing = tabs.first(where: \.isPassing) {
            code.forgetPlace(of: passing.id)
            passing.take(file)
            next = passing
        } else {
            next = Tab(file)
            tabs.append(next)
        }
        shown = next
        showCount += 1
        next.lastShown = showCount
    }

    private func limitTabs() {
        while tabs.count > Self.limit, let oldest = tabs.filter({ $0 !== shown }).min(by: { $0.lastShown < $1.lastShown }) { remove(oldest) }
    }

    private func remove(_ tab: Tab) {
        tabs.removeAll { $0 === tab }
        code.forgetPlace(of: tab.id)
    }

    private func show(_ tab: Tab) {
        guard tab !== shown else { return }
        if let file = tab.past ?? model.files.first(where: { $0.path == tab.path }) { model.selection = file } else { model.open(path: tab.path) }
        // The model says nothing about a file that it already shows.
        if shown !== tab { update() }
    }

    /// The neighbour takes the place of the shown one.
    func close(_ tab: Tab) {
        guard let index = tabs.firstIndex(where: { $0 === tab }) else { return }
        guard tab === shown else {
            remove(tab)
            return showTabs()
        }
        tabs.remove(at: index)
        shown = nil
        if tabs.isEmpty {
            model.selection = nil
        } else {
            show(tabs[min(index, tabs.count - 1)])
        }
        code.forgetPlace(of: tab.id)
        showTabs()
    }

    /// The one that was shown last comes first.
    var recent: [Tab] { tabs.sorted { $0.lastShown > $1.lastShown } }

    func choose(_ id: String) {
        guard let tab = tabs.first(where: { $0.id == id }) else { return }
        show(tab)
        code.focus()
    }

    func close(_ id: String) { if let tab = tabs.first(where: { $0.id == id }) { close(tab) } }

    /// False when there is none.
    func closeShown() -> Bool {
        guard let shown else { return false }
        close(shown)
        return true
    }

    func step(_ offset: Int) {
        guard tabs.count > 1, let index = tabs.firstIndex(where: { $0 === shown }) else { return }
        show(tabs[(index + offset + tabs.count) % tabs.count])
    }

    /// Before git was asked.
    private var isTyped: Bool {
        guard model.isEdited, case .diff(let diff)? = model.loaded else { return false }
        return !diff.hunks.isEmpty
    }

    private func showTabs() {
        guard isViewLoaded else { return }
        save()
        let names = Dictionary(grouping: tabs.filter { $0.past == nil }) { ($0.path as NSString).lastPathComponent }
        let paths = Set(tabs.map(\.path))
        let changed = Dictionary(model.allChanges.lazy.filter { paths.contains($0.path) }.map { ($0.path, $0) }, uniquingKeysWith: { $1 })
        bar.show(tabs.map { tab in
            let path = tab.path as NSString, icon = FileIcons.image(of: tab.path), name = path.lastPathComponent, folder = path.deletingLastPathComponent as NSString
            // Files of the same name say where they are.
            let title = names[name, default: []].count > 1 && folder.length > 0 ? "\(folder.lastPathComponent)/\(name)" : name
            if let past = tab.past?.revision {
                return .init(id: ObjectIdentifier(tab), title: "\(name) \(past.label)", toolTip: "\(tab.path) in \(past.pullRequest.map { "\($0.service.request) \($0.label) of \($0.repository)" } ?? "commit \(past.shortCommit)")", isPassing: tab.isPassing, isWhole: true, icon: icon)
            }
            return .init(id: ObjectIdentifier(tab), title: title, toolTip: tab.path, isPassing: tab.isPassing, isWhole: true,
                         mark: changed[tab.path].flatMap { FileMark($0) } ?? (tab === shown && isTyped ? .modified : nil), icon: icon)
        }, shown: shown.map { ObjectIdentifier($0) })
    }
}
