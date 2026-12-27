import AppKit
import CoreImage.CIFilterBuiltins
import VibeDiffCore

/// Remote access: the login, the way through the user's server, and the browsers that are logged in.
final class RemoteWindowController: NSWindowController, NSTextFieldDelegate {
    private let hub: RemoteHub
    private let onSwitch = NSSwitch()
    private let status = NSTextField(wrappingLabelWithString: "")
    private let loginLabel = NSTextField(labelWithString: "")
    private let loginButton = NSButton(title: "", target: nil, action: nil)
    private let domain = NSTextField(), server = NSTextField()
    private let setUpButton = NSButton(title: "Copy Setup Command", target: nil, action: nil)
    private let terminalsBox = NSButton(checkboxWithTitle: "Allow terminals", target: nil, action: nil)
    private let awakeBox = NSButton(checkboxWithTitle: "Keep this Mac awake while remote access is on", target: nil, action: nil)
    private let devices = NSStackView()
    private var isSwitching = false

    init(_ hub: RemoteHub) {
        self.hub = hub
        let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 520, height: 600), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Remote Access"
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        super.init(window: window)

        for (button, action) in [(loginButton, #selector(setUpLogin(_:))), (setUpButton, #selector(copySetUp(_:))), (terminalsBox, #selector(terminalsClicked(_:))), (awakeBox, #selector(awakeClicked(_:)))] {
            button.target = self
            button.action = action
        }
        onSwitch.target = self
        onSwitch.action = #selector(switched(_:))
        onSwitch.setAccessibilityLabel("Remote access")
        domain.placeholderString = "vibediff.example.com"
        server.placeholderString = "203.0.113.7 or server.example.com:22"
        domain.setAccessibilityLabel("Address")
        server.setAccessibilityLabel("Server")
        for field in [domain, server] {
            field.delegate = self
            field.widthAnchor.constraint(equalToConstant: 300).isActive = true
        }
        devices.orientation = .vertical
        devices.alignment = .leading
        devices.spacing = 6

        let head = NSTextField(labelWithString: "Remote Access")
        head.font = .systemFont(ofSize: 15, weight: .semibold)
        let top = NSStackView(views: [head, NSView(), onSwitch])
        top.widthAnchor.constraint(equalToConstant: 480).isActive = true
        status.preferredMaxLayoutWidth = 480
        status.isSelectable = true
        loginLabel.lineBreakMode = .byTruncatingTail
        let grid = NSGridView(views: [
            [label("Login:"), NSStackView(views: [loginLabel, loginButton])],
            [label("Address:"), domain],
            [NSGridCell.emptyContentView, note("A name that you own and that points to your server.")],
            [label("Server:"), server],
            [NSGridCell.emptyContentView, setUpButton],
            [NSGridCell.emptyContentView, note("Paste it once on the server, as root. It lets this Mac listen on port 443 there and nothing else. The server needs Linux with systemd.")],
            [label("Options:"), terminalsBox],
            [NSGridCell.emptyContentView, awakeBox],
            [NSGridCell.emptyContentView, note("The Mac can be locked. It still sleeps when you close its lid.")],
            [label("Browsers:"), devices],
        ])
        grid.rowSpacing = 8
        grid.columnSpacing = 10
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        let content = NSStackView(views: [top, status, grid])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 14
        content.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 20, right: 20)
        window.contentView = content
        content.widthAnchor.constraint(equalToConstant: 520).isActive = true
        domain.stringValue = hub.domain
        server.stringValue = hub.serverName
        hub.onChange = { [weak self] in self?.show() }
        show()
        window.center()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func label(_ text: String) -> NSTextField { NSTextField(labelWithString: text) }

    private func note(_ text: String) -> NSTextField {
        let note = NSTextField(wrappingLabelWithString: text)
        note.font = .systemFont(ofSize: 12)
        note.textColor = .secondaryLabelColor
        note.preferredMaxLayoutWidth = 390
        return note
    }

    override func showWindow(_ sender: Any?) {
        show()
        super.showWindow(sender)
    }

    private func show() {
        onSwitch.state = hub.isOn ? .on : .off
        let account = hub.account
        loginLabel.stringValue = account.map(\.user) ?? "None yet"
        loginButton.title = account == nil ? "Set Up\u{2026}" : "Change\u{2026}"
        terminalsBox.state = hub.allowsTerminals ? .on : .off
        awakeBox.state = hub.keepsAwake ? .on : .off
        let (text, color): (String, NSColor) = if let problem = hub.problem { (problem, .systemRed) } else {
            switch hub.tunnel.state {
            case .off: ("Use this Mac\u{2019}s projects from a browser, through a server of your own.", .secondaryLabelColor)
            case .connecting: ("Connecting\u{2026} The certificate can take a minute the first time.", .secondaryLabelColor)
            case .connected: ("Open https://\(hub.domain) in a browser.", .systemGreen)
            case .failed(let reason): (reason, .systemRed)
            }
        }
        status.stringValue = text
        status.textColor = color
        enable()
        Task { await showDevices() }
    }

    private func enable() {
        let isComplete = RemoteTunnel.Place(domain: domain.stringValue, server: server.stringValue) != nil
        setUpButton.isEnabled = isComplete
        onSwitch.isEnabled = !isSwitching && (hub.isOn || isComplete && hub.account != nil)
        for field in [domain, server] { field.isEnabled = !hub.isOn }
    }

    private func showDevices() async {
        let all = await hub.login.devices(), formatter = RelativeDateTimeFormatter()
        devices.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if all.isEmpty {
            let none = NSTextField(labelWithString: "None is logged in")
            none.textColor = .secondaryLabelColor
            devices.addArrangedSubview(none)
        }
        for device in all.prefix(8) {
            let name = NSTextField(labelWithString: device.name), seen = note(Date.now.timeIntervalSince(device.seen) < 120 ? "now" : formatter.localizedString(for: device.seen, relativeTo: .now))
            let action = MenuAction("") { [hub] in Task { await hub.login.remove(device.id) } }
            let button = NSButton(title: "Remove", target: action, action: #selector(MenuAction.choose(_:)))
            button.cell?.representedObject = action
            button.controlSize = .small
            button.setAccessibilityLabel("Remove \(device.name)")
            devices.addArrangedSubview(NSStackView(views: [name, seen, button]))
        }
        window?.setContentSize(window?.contentView?.fittingSize ?? .zero)
    }

    func controlTextDidChange(_ notification: Notification) {
        hub.setPlace(domain: domain.stringValue.trimmingCharacters(in: .whitespaces).lowercased(), server: server.stringValue.trimmingCharacters(in: .whitespaces))
        enable()
    }

    @objc private func switched(_ sender: Any?) {
        let isOn = onSwitch.state == .on
        isSwitching = true
        Task {
            await hub.turn(on: isOn)
            isSwitching = false
            show()
        }
    }

    @objc private func terminalsClicked(_ sender: Any?) { hub.allowsTerminals = terminalsBox.state == .on }
    @objc private func awakeClicked(_ sender: Any?) { hub.keepsAwake = awakeBox.state == .on }

    @objc private func copySetUp(_ sender: Any?) {
        Task {
            do {
                let command = RemoteTunnel.setUp(publicKey: try await hub.tunnel.publicKey())
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("(\n" + command + "\n)\n", forType: .string)
                setUpButton.title = "Copied"
                try? await Task.sleep(for: .seconds(2))
                setUpButton.title = "Copy Setup Command"
            } catch { report((error as? GitError)?.message ?? error.localizedDescription) }
        }
    }

    private func report(_ text: String) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = "That did not work"
        alert.informativeText = text
        alert.beginSheetModal(for: window)
    }

    // MARK: The login

    @objc private func setUpLogin(_ sender: Any?) { askForLogin(codes: .random(), user: hub.account?.user ?? "", problem: nil) }

    private func askForLogin(codes: OneTimeCode, user: String, problem: String?) {
        guard let window, window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = "Set Up the Login"
        alert.informativeText = problem ?? "Scan the picture with an authenticator app, such as Google Authenticator, and type the code it shows. All browsers have to log in again."
        let name = NSTextField(string: user), password = NSSecureTextField(), again = NSSecureTextField(), code = NSTextField()
        let secret = NSTextField(wrappingLabelWithString: codes.secret)
        secret.isSelectable = true
        secret.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        secret.preferredMaxLayoutWidth = 230
        let picture = NSImageView(image: Self.picture(codes.address(user: user.isEmpty ? "me" : user, issuer: "VibeDiff")))
        picture.setAccessibilityLabel("QR code for the authenticator app")
        password.placeholderString = "At least \(RemoteAccount.shortestPassword) characters"
        for (field, text) in [(name, "User name"), (password, "Password"), (again, "Password again"), (code, "Code")] as [(NSTextField, String)] {
            field.setAccessibilityLabel(text)
            field.widthAnchor.constraint(equalToConstant: 230).isActive = true
        }
        let grid = NSGridView(views: [[label("User name:"), name], [label("Password:"), password], [label("Again:"), again],
                                      [NSGridCell.emptyContentView, picture], [label("Or type:"), secret], [label("Code:"), code]])
        grid.column(at: 0).xPlacement = .trailing
        grid.rowSpacing = 8
        grid.frame.size = grid.fittingSize
        alert.accessoryView = grid
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = user.isEmpty ? name : password
        alert.beginSheetModal(for: window) { [weak self] response in
            let user = name.stringValue.trimmingCharacters(in: .whitespaces), typed = password.stringValue, isSame = typed == again.stringValue
            password.stringValue = ""
            again.stringValue = ""
            guard response == .alertFirstButtonReturn, let self else { return }
            let problem: String? = if user.isEmpty { "Choose a user name." }
                else if typed.count < RemoteAccount.shortestPassword { "The password needs at least \(RemoteAccount.shortestPassword) characters. Whoever has it and your codes can run commands on this Mac." }
                else if !isSame { "The two passwords are not the same." }
                else if !codes.accepts(code.stringValue) { "This code does not fit. Scan the picture and type the code that the app shows now." }
                else { nil }
            // After this sheet is gone.
            Task {
                if let problem { return self.askForLogin(codes: codes, user: user, problem: problem) }
                do { try await self.hub.setAccount(user: user, password: typed, codes: codes) } catch { self.report((error as? ReviewProblem)?.text ?? error.localizedDescription) }
            }
        }
    }

    private static func picture(_ text: String) -> NSImage {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 4, y: 4)) else { return NSImage() }
        // Cameras need the white border, also in a dark window.
        let edge: CGFloat = 14, code = NSCIImageRep(ciImage: output)
        return NSImage(size: NSSize(width: output.extent.width + 2 * edge, height: output.extent.height + 2 * edge), flipped: false) { area in
            NSColor.white.setFill()
            area.fill()
            return code.draw(in: area.insetBy(dx: edge, dy: edge))
        }
    }
}
