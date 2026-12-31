import AppKit
import VibeDiffCore

/// A name for what is new, and below it whether it is a file or a folder: the arrows choose while the field keeps the keyboard.
final class NewFilePanel: FloatingPanel {
    enum Kind: String, CaseIterable { case file = "File", folder = "Folder" }
    private static let width: CGFloat = 400
    private static let rowHeight: CGFloat = 30

    let table = NSTableView()
    private let message = NSTextField(labelWithString: "")
    private var folder = ""
    var kind: Kind { Kind.allCases.indices.contains(table.selectedRow) ? Kind.allCases[table.selectedRow] : .file }
    var status: String { message.stringValue }
    /// The path for a name in a folder; nil if there cannot be one.
    var path: (_ name: String, _ folder: String) -> String? = { _, _ in nil }
    /// What the top folder is called.
    var root: () -> String = { "" }
    var onCreate: (_ path: String, Kind) -> Void = { _, _ in }

    init() {
        super.init(placeholder: "Name")
        field.font = .systemFont(ofSize: 16)
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.onChange = { [weak self] _ in self?.showPlace() }
        field.onCommand = { [weak self] in self?.handle($0) ?? false }
        let scroll = Self.style(table, label: "Kind"), line = HairlineView()
        table.rowHeight = Self.rowHeight
        table.allowsEmptySelection = false
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(doubleClicked(_:))
        scroll.hasVerticalScroller = false
        scroll.verticalScrollElasticity = .none
        message.font = .systemFont(ofSize: 12)
        message.lineBreakMode = .byTruncatingMiddle
        for view in [field, message] as [NSView] {
            view.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(1), for: .horizontal)
            view.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        }
        for view in [field, line, scroll, message] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            field.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            field.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            field.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            line.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 11),
            line.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            line.heightAnchor.constraint(equalToConstant: 1),
            scroll.topAnchor.constraint(equalTo: line.bottomAnchor, constant: 5),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.heightAnchor.constraint(equalToConstant: CGFloat(Kind.allCases.count) * Self.rowHeight),
            message.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 7),
            message.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            message.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            message.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -11),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func placement(in host: NSView) -> [NSLayoutConstraint] {
        // Weaker than what holds the panes and the window at their size.
        let width = widthAnchor.constraint(equalToConstant: Self.width)
        width.priority = NSLayoutConstraint.Priority(200)
        return [
            width, NSLayoutConstraint(item: self, attribute: .top, relatedBy: .equal, toItem: host, attribute: .bottom, multiplier: 0.28, constant: 0),
            centerXAnchor.constraint(equalTo: host.centerXAnchor),
            leadingAnchor.constraint(greaterThanOrEqualTo: host.leadingAnchor, constant: 16),
        ]
    }

    func open(_ kind: Kind, in folder: String, over host: NSView) {
        self.folder = folder
        field.stringValue = ""
        table.reloadData()
        select(kind)
        open(over: host)
        showPlace()
    }

    private var name: String { field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func showPlace() {
        let isPossible = name.isEmpty || path(name, folder) != nil
        message.stringValue = isPossible ? "In \(folder.isEmpty ? root() : folder)" : "This name is taken or not possible."
        message.textColor = isPossible ? .secondaryLabelColor : Theme.removedCount
    }

    private func handle(_ command: Selector) -> Bool {
        switch command {
        // There are two: every way leads to the other one.
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)), #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
            select(kind == .file ? .folder : .file)
        case #selector(NSResponder.insertNewline(_:)): create()
        case #selector(NSResponder.cancelOperation(_:)): close(restoringFocus: true)
        default: return false
        }
        return true
    }

    private func select(_ kind: Kind) {
        table.selectRowIndexes(IndexSet(integer: Kind.allCases.firstIndex(of: kind)!), byExtendingSelection: false)
    }

    @objc private func doubleClicked(_ sender: Any?) { if table.clickedRow >= 0 { create() } }

    private func create() {
        guard !name.isEmpty, let path = path(name, folder) else { return NSSound.beep() }
        let kind = kind
        close(restoringFocus: true)
        onCreate(path, kind)
    }
}

extension NewFilePanel: NSTableViewDataSource, NSTableViewDelegate {
    private static let cell = NSUserInterfaceItemIdentifier("NewFileCell")

    func numberOfRows(in tableView: NSTableView) -> Int { Kind.allCases.count }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { FilterListRowView() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = tableView.makeView(withIdentifier: Self.cell, owner: nil) as? FilterListCell ?? FilterListCell(identifier: Self.cell, twoLines: false), kind = Kind.allCases[row]
        cell.show(.init(id: kind.rawValue, title: kind.rawValue, icon: kind == .file ? .file("") : .folder("", isOpen: false)), FilterMatch(index: 0, titleRanges: [], detailRanges: []), hasMenu: false, remove: nil)
        return cell
    }
}
