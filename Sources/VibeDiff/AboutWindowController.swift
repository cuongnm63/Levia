import AppKit

/// What the app is and which version, in the look of the other windows.
final class AboutWindowController: NSWindowController {
    private static let website = URL(string: "https://cuongnm63.github.io/VibeDiff/")!, source = URL(string: "https://github.com/cuongnm63/VibeDiff")!
    let websiteButton = PillButton("Website"), sourceButton = PillButton("Source Code")

    init() {
        let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 320, height: 300), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "About VibeDiff"
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        super.init(window: window)
        let icon = NSImageView(image: NSApp.applicationIconImage)
        let name = NSTextField(labelWithString: "VibeDiff"), version = NSTextField(labelWithString: Self.version)
        let text = NSTextField(wrappingLabelWithString: "A small app to review what Claude Code changes in a git repository.")
        name.font = .systemFont(ofSize: 20, weight: .semibold)
        version.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        version.textColor = Theme.soft
        version.isSelectable = true
        text.font = .systemFont(ofSize: 13)
        text.textColor = Theme.soft
        text.alignment = .center
        text.preferredMaxLayoutWidth = 260
        for (button, action) in [(websiteButton, #selector(openWebsite(_:))), (sourceButton, #selector(openSource(_:)))] {
            button.target = self
            button.action = action
        }
        websiteButton.fill = Theme.fill
        let buttons = NSStackView(views: [sourceButton, websiteButton]), all = NSStackView(views: [icon, name, version, text, buttons]), content = NSView()
        buttons.spacing = 10
        all.orientation = .vertical
        all.spacing = 4
        all.setCustomSpacing(10, after: icon)
        all.setCustomSpacing(14, after: version)
        all.setCustomSpacing(20, after: text)
        all.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(all)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 96), icon.heightAnchor.constraint(equalToConstant: 96), text.widthAnchor.constraint(equalToConstant: 260),
            all.topAnchor.constraint(equalTo: content.topAnchor, constant: 8), all.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -24),
            all.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 30), all.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -30),
        ])
        window.contentView = content
        window.becomeFlat()
        window.setContentSize(content.fittingSize)
        window.center()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// "Version 1.8.0"; a build that is no app has none.
    static var version: String { (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String).map { "Version \($0)" } ?? "A build without a version" }

    @objc private func openWebsite(_ sender: Any?) { NSWorkspace.shared.open(Self.website) }
    @objc private func openSource(_ sender: Any?) { NSWorkspace.shared.open(Self.source) }
}
