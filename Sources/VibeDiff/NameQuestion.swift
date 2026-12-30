import AppKit

extension NSWindow {
    /// `text` explains what a name leads to while it is typed. `selects`: only this part of `name` is selected.
    func askForName(_ title: String, button: String, name: String, placeholder: String = "Name, such as Work", selects: NSRange? = nil, accepts: @escaping (String) -> Bool, text: @escaping (String) -> String, then work: @escaping (String) -> Void) {
        guard attachedSheet == nil else { return }
        let alert = Question()
        alert.messageText = title
        let field = NameField()
        field.font = .systemFont(ofSize: 13)
        field.placeholderString = placeholder
        field.stringValue = name
        let box = FieldBox(field)
        box.frame.size = NSSize(width: 420, height: 32)
        let confirm = alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        field.onChange = { [weak alert, weak confirm] name in
            alert?.informativeText = text(name)
            confirm?.isEnabled = accepts(name)
        }
        field.onChange(field.name)
        alert.accessoryView = box
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: self) { response in
            if response == .alertFirstButtonReturn, accepts(field.name) { work(field.name) }
        }
        if let selects { field.currentEditor()?.selectedRange = selects }
    }
}

final class NameField: NSTextField {
    var onChange: (String) -> Void = { _ in }
    var name: String { stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }

    override func textDidChange(_ notification: Notification) {
        super.textDidChange(notification)
        onChange(name)
    }
}
