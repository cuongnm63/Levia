import AppKit
import VibeDiffCore

/// What a chat begins with: a new one, or one of the project's earlier conversations.
final class ChatStartView: NSView {
    let list = FilterListView(twoLines: true, label: "Conversations")
    private static let newChat = "new"

    /// `choose` gets the id of a conversation, or nil for a new chat.
    init(_ past: [TranscriptHistory.Past], choose: @escaping (String?) -> Void) {
        super.init(frame: .zero)
        let heading = NSTextField(labelWithString: "Start a chat"), hint = NSTextField(labelWithString: "Type to search earlier conversations")
        heading.font = .systemFont(ofSize: 14, weight: .semibold)
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .secondaryLabelColor
        let dates = RelativeDateTimeFormatter()
        list.rows = [.init(id: Self.newChat, title: "New chat", detail: "Begin without an earlier conversation", symbol: "plus")] + past.map { one in
            let when = dates.localizedString(for: one.date, relativeTo: .now)
            return .init(id: one.id, title: one.title, detail: one.branch.isEmpty ? when : "\(when), \(one.branch)", toolTip: one.title, symbol: "bubble.left")
        }
        list.emptyText = "No conversation has these words."
        list.marksOnlyPointed = true
        list.onChoose = { row in choose(row.id == Self.newChat ? nil : row.id) }
        for label in [heading, hint] {
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        for view in [heading, hint, list] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        setContentHuggingPriority(.defaultLow, for: .vertical)
        NSLayoutConstraint.activate([
            heading.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            heading.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            heading.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),
            hint.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 2),
            hint.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            hint.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),
            list.topAnchor.constraint(equalTo: hint.bottomAnchor, constant: 8),
            list.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            list.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            list.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}
