import AppKit
import VibeDiffCore

/// What `SidebarViewController` needs of a list.
protocol SidebarList {
    /// Called after every update of the model, also while the list is not shown.
    func update()
    func focus()
}

/// One list of the left pane: a title, an error, the tree, and a text when there is nothing to show.
class SidebarListController: NSViewController, SidebarList {
    /// The same in every pane, so that their lines meet.
    static let headerHeight: CGFloat = 46
    let titleLabel = NSTextField(labelWithString: "")
    let errorLabel = NSTextField(wrappingLabelWithString: "")
    let emptyLabel = NSTextField(wrappingLabelWithString: "")
    let list: TreeListView
    /// In place of the title.
    var titleView: NSView { titleLabel }
    /// At the right of the title.
    var titleButton: NSView? { nil }
    /// Gives way to what a list puts below itself.
    private(set) var listBottom: NSLayoutConstraint!

    init(label: String) {
        list = TreeListView(label: label)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func loadView() {
        titleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        errorLabel.font = .systemFont(ofSize: 12)
        errorLabel.textColor = .systemRed
        errorLabel.isHidden = true
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.isSelectable = false

        let title = NSStackView(views: [titleView, NSView()] + [titleButton].compactMap(\.self)), line = HairlineView()
        let top = NSStackView(views: [title, errorLabel])
        top.orientation = .vertical
        top.alignment = .leading
        top.spacing = 4
        top.edgeInsets = NSEdgeInsets(top: 0, left: 16, bottom: 0, right: 12)

        let root = NSView()
        for subview in [top, line, list, emptyLabel] as [NSView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(subview)
        }
        listBottom = list.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: root.topAnchor),
            top.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            top.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            title.widthAnchor.constraint(equalTo: top.widthAnchor, constant: -28),
            title.heightAnchor.constraint(equalToConstant: Self.headerHeight - 1),
            line.leadingAnchor.constraint(equalTo: root.leadingAnchor), line.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            line.topAnchor.constraint(equalTo: root.topAnchor, constant: Self.headerHeight - 1), line.heightAnchor.constraint(equalToConstant: 1),
            errorLabel.widthAnchor.constraint(equalTo: top.widthAnchor, constant: -28),
            list.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 6),
            list.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            listBottom,
            emptyLabel.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            emptyLabel.widthAnchor.constraint(lessThanOrEqualTo: root.widthAnchor, constant: -32),
        ])
        view = root
        update()
    }

    /// Called after every update of the model, also while the list is not shown.
    func update() {}
    func focus() { list.focus() }
}
