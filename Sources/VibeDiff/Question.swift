import AppKit

/// A question in a sheet, in the look of the app. It is used as an `NSAlert` is, and answers with the same codes.
final class Question: NSObject {
    private static let width: CGFloat = 420
    var messageText = "" { didSet { messageLabel.stringValue = messageText } }
    var informativeText = "" {
        didSet {
            textLabel.stringValue = informativeText
            if isLaidOut { fit() }
        }
    }
    /// As large as its frame, between the text and the buttons.
    var accessoryView: NSView?
    let window: NSPanel = QuestionPanel(contentRect: NSRect(x: 0, y: 0, width: 460, height: 120), styleMask: [.titled], backing: .buffered, defer: true)
    private(set) var buttons: [NSButton] = []
    private let messageLabel = NSTextField(wrappingLabelWithString: ""), textLabel = NSTextField(wrappingLabelWithString: "")
    private let column = NSStackView()
    private var isLaidOut = false, isModal = false

    override init() {
        super.init()
        window.isReleasedWhenClosed = false
        window.backgroundColor = Theme.background
        (window as? QuestionPanel)?.onCancel = { [weak self] in self?.cancel() }
        (window as? QuestionPanel)?.onReturn = { [weak self] in self?.confirm(nil) }
    }

    /// The first one is the usual answer and has Return, Cancel has Escape.
    @discardableResult func addButton(withTitle title: String) -> NSButton {
        let button = FilledButton(title, isMain: buttons.isEmpty, target: self, action: #selector(clicked(_:)))
        button.tag = buttons.count
        button.keyEquivalent = buttons.isEmpty ? "\r" : title == "Cancel" ? "\u{1B}" : ""
        buttons.append(button)
        return button
    }

    func beginSheetModal(for parent: NSWindow, completionHandler handler: ((NSApplication.ModalResponse) -> Void)? = nil) {
        layOut()
        parent.beginSheet(window) { response in
            // Kept until it is answered, as an alert is.
            _ = self
            handler?(response)
        }
    }

    @discardableResult func runModal() -> NSApplication.ModalResponse {
        // Without a sheet's parent it is a window, whose title bar would be an empty band.
        window.styleMask.insert(.fullSizeContentView)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        layOut()
        fit()
        window.center()
        if !NSApp.isActive { NSApp.requestUserAttention(.criticalRequest) }
        isModal = true
        let response = NSApp.runModal(for: window)
        isModal = false
        window.orderOut(nil)
        return response
    }

    @objc private func clicked(_ sender: NSButton) {
        end(NSApplication.ModalResponse(rawValue: NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + sender.tag))
    }

    /// Return, also in a field of what is typed there, is the answer that has it.
    @objc private func confirm(_ sender: Any?) { buttons.first { $0.keyEquivalent == "\r" }?.performClick(nil) }

    /// Escape is the answer that has it, or the only one there is.
    private func cancel() { (buttons.first { $0.keyEquivalent == "\u{1B}" } ?? (buttons.count == 1 ? buttons[0] : nil))?.performClick(nil) }

    private func end(_ response: NSApplication.ModalResponse) {
        if let parent = window.sheetParent { parent.endSheet(window, returnCode: response) } else if isModal { NSApp.stopModal(withCode: response) }
    }

    private func layOut() {
        guard !isLaidOut else { return }
        isLaidOut = true
        if buttons.isEmpty { addButton(withTitle: "OK") }
        messageLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        textLabel.font = .systemFont(ofSize: 13)
        textLabel.textColor = Theme.soft
        var inner = Self.width
        let row = NSStackView(views: [NSView()] + buttons.reversed())
        row.spacing = 10
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 18
        for view in [messageLabel, textLabel] as [NSView] { column.addArrangedSubview(view) }
        if let accessoryView {
            let size = accessoryView.frame.size == .zero ? accessoryView.fittingSize : accessoryView.frame.size
            accessoryView.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([accessoryView.widthAnchor.constraint(equalToConstant: size.width), accessoryView.heightAnchor.constraint(equalToConstant: size.height)])
            inner = max(inner, size.width)
            for field in Self.fields(in: accessoryView) where field.isEditable && field.action == nil {
                field.target = self
                field.action = #selector(confirm(_:))
                // Return only: leaving a field for the next one is no answer.
                field.cell?.sendsActionOnEndEditing = false
            }
            column.addArrangedSubview(accessoryView)
            column.setCustomSpacing(14, after: textLabel)
        }
        column.addArrangedSubview(row)
        for view in [messageLabel, textLabel] {
            view.preferredMaxLayoutWidth = inner
            view.setContentCompressionResistancePriority(.required, for: .vertical)
        }
        let root = NSView()
        column.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(column)
        NSLayoutConstraint.activate([
            messageLabel.widthAnchor.constraint(equalToConstant: inner), textLabel.widthAnchor.constraint(equalToConstant: inner), row.widthAnchor.constraint(equalToConstant: inner),
            column.topAnchor.constraint(equalTo: root.topAnchor, constant: 20), column.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -18),
            column.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20), column.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
        ])
        window.contentView = root
        fit()
    }

    private static func fields(in view: NSView) -> [NSTextField] { ((view as? NSTextField).map { [$0] } ?? []) + view.subviews.flatMap(fields) }

    private func fit() {
        textLabel.isHidden = informativeText.isEmpty
        column.setCustomSpacing(informativeText.isEmpty ? 18 : 6, after: messageLabel)
        guard let content = window.contentView else { return }
        content.layoutSubtreeIfNeeded()
        window.setContentSize(content.fittingSize)
    }
}

/// It answers Return and Escape itself: a button without the system's border is not the default one by its key alone.
private final class QuestionPanel: NSPanel {
    var onCancel: () -> Void = {}, onReturn: () -> Void = {}
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel() }

    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]) else { return super.keyDown(with: event) }
        switch event.keyCode {
        case 36, 76: onReturn()
        case 53: onCancel()
        default: super.keyDown(with: event)
        }
    }
}
