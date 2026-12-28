import AppKit
import CoreImage.CIFilterBuiltins
import VibeDiffCore

/// Remote access: the way to this Mac, and the phones that are paired.
final class RemoteWindowController: NSWindowController, NSTextFieldDelegate {
    private let hub: RemoteHub
    private let onSwitch = NSSwitch()
    private let status = NSTextField(wrappingLabelWithString: "")
    private let addButton = NSButton(title: "Add Phone\u{2026}", target: nil, action: nil)
    private let pinBox = NSButton(checkboxWithTitle: "Ask for a 6-digit PIN on the phone", target: nil, action: nil)
    private let way = NSPopUpButton()
    private let downloadButton = NSButton(title: "Get Tailscale", target: nil, action: nil), httpsButton = NSButton(title: "Open DNS Page", target: nil, action: nil)
    private var tailscaleRows: [NSGridRow] = [], domainRow: NSGridRow?, directRows: [NSGridRow] = [], serverRows: [NSGridRow] = []
    private let tokenButton = NSButton(title: "Set Token\u{2026}", target: nil, action: nil), tokenPageButton = NSButton(title: "Open Cloudflare", target: nil, action: nil)
    private lazy var routerNote = note("")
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

        for (button, action) in [(addButton, #selector(addPhone(_:))), (downloadButton, #selector(getTailscale(_:))), (httpsButton, #selector(openDNSPage(_:))), (pinBox, #selector(pinClicked(_:))), (setUpButton, #selector(copySetUp(_:))), (tokenButton, #selector(setToken(_:))), (tokenPageButton, #selector(openTokenPage(_:))), (terminalsBox, #selector(terminalsClicked(_:))), (awakeBox, #selector(awakeClicked(_:)))] {
            button.target = self
            button.action = action
        }
        way.addItems(withTitles: ["Tailscale", "Your router and domain", "A server of your own"])
        way.target = self
        way.action = #selector(wayChosen(_:))
        way.setAccessibilityLabel("Connect through")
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
        let grid = NSGridView(views: [
            [label("Through:"), way],
            [NSGridCell.emptyContentView, note("Free for one person. Install it on this Mac and on the phone, and log in to the same account on both. Only your own devices get through, and nobody in between can read along.")],
            [NSGridCell.emptyContentView, downloadButton],
            [NSGridCell.emptyContentView, note("Once, on Tailscale\u{2019}s DNS page, turn on MagicDNS and HTTPS Certificates. The name of this Mac is then in a public list of certificates; you can change it in Tailscale first.")],
            [NSGridCell.emptyContentView, httpsButton],
            [label("Address:"), domain],
            [label("Cloudflare:"), NSStackView(views: [tokenButton, tokenPageButton])],
            [NSGridCell.emptyContentView, note("Make a token there with the template Edit zone DNS, for this domain only. It stays in the keychain. VibeDiff asks ip.me for the address of your network and keeps the record of this name on it. Everybody can look that address up.")],
            [label("Router:"), routerNote],
            [NSGridCell.emptyContentView, note("Caddy on this Mac gets the certificate: brew install caddy.")],
            [NSGridCell.emptyContentView, note("A name that you own and that points to your server.")],
            [label("Server:"), server],
            [NSGridCell.emptyContentView, setUpButton],
            [NSGridCell.emptyContentView, note("Paste it once on the server, as root. It lets this Mac listen on port 443 there and nothing else. The server needs Linux with systemd.")],
            [label("Options:"), terminalsBox],
            [NSGridCell.emptyContentView, awakeBox],
            [NSGridCell.emptyContentView, note("The Mac can be locked. It still sleeps when you close its lid.")],
            [NSGridCell.emptyContentView, pinBox],
            [NSGridCell.emptyContentView, note("Again after 15 minutes away. For a phone that others may hold unlocked.")],
            [label("Phones:"), devices],
            [NSGridCell.emptyContentView, addButton],
        ])
        tailscaleRows = (1...4).map(grid.row(at:))
        domainRow = grid.row(at: 5)
        directRows = (6...9).map(grid.row(at:))
        serverRows = (10...13).map(grid.row(at:))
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
        domain.stringValue = hub.serverDomain
        server.stringValue = hub.serverName
        hub.onChange = { [weak self] in self?.show() }
        hub.onRequest = { [weak self] in self?.ask($0) }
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
        pinBox.state = hub.hasPIN ? .on : .off
        addButton.isEnabled = hub.isServing
        terminalsBox.state = hub.allowsTerminals ? .on : .off
        awakeBox.state = hub.keepsAwake ? .on : .off
        let (text, color): (String, NSColor) = if let problem = hub.problem { (problem, .systemRed) } else {
            switch hub.tunnel.state {
            case .off: ("Use this Mac\u{2019}s projects from your phone.", .secondaryLabelColor)
            case .connecting: ("Connecting\u{2026} The certificate can take a minute the first time.", .secondaryLabelColor)
            case .connected: ("Phones reach this Mac at https://\(hub.domain).", .systemGreen)
            case .unseen: ("Ready at https://\(hub.domain), but this Mac cannot see itself from outside, as behind some routers. Try it on the phone with Wi-Fi off.", .systemOrange)
            case .failed(let reason): (reason, .systemRed)
            }
        }
        status.stringValue = text
        status.textColor = color
        enable()
        Task { await showDevices() }
        guard hub.way == .direct else { return }
        Task {
            await hub.lookForToken()
            enable()
        }
    }

    private func enable() {
        way.selectItem(at: RemoteHub.Way.allCases.firstIndex(of: hub.way) ?? 0)
        way.isEnabled = !hub.isOn && !isSwitching
        tailscaleRows.forEach { $0.isHidden = hub.way != .tailscale }
        domainRow?.isHidden = hub.way == .tailscale
        directRows.forEach { $0.isHidden = hub.way != .direct }
        serverRows.forEach { $0.isHidden = hub.way != .server }
        setUpButton.isEnabled = hub.isComplete
        tokenButton.isEnabled = RemoteTunnel.Place.isName(hub.serverDomain)
        tokenButton.title = hub.hasToken ? "Change Token\u{2026}" : "Set Token\u{2026}"
        routerNote.stringValue = "In the router, send port \(RemoteTunnel.directPort) (TCP) to \(HomeAddress.current() ?? "this Mac"), also port \(RemoteTunnel.directPort) there. Let it give this Mac always the same address."
        onSwitch.isEnabled = !isSwitching && (hub.isOn || hub.isComplete)
        for field in [domain, server] { field.isEnabled = !hub.isOn }
    }

    private func showDevices() async {
        let all = await hub.login.devices(), formatter = RelativeDateTimeFormatter()
        devices.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if all.isEmpty {
            let none = NSTextField(labelWithString: "None yet")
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

    @objc private func wayChosen(_ sender: Any?) {
        hub.way = RemoteHub.Way.allCases[max(0, way.indexOfSelectedItem)]
        show()
    }

    @objc private func getTailscale(_ sender: Any?) { NSWorkspace.shared.open(URL(string: "https://tailscale.com/download")!) }
    @objc private func openDNSPage(_ sender: Any?) { NSWorkspace.shared.open(URL(string: "https://login.tailscale.com/admin/dns")!) }

    @objc private func openTokenPage(_ sender: Any?) { NSWorkspace.shared.open(URL(string: "https://dash.cloudflare.com/profile/api-tokens")!) }

    @objc private func setToken(_ sender: Any?) { askForToken(problem: nil) }

    private func askForToken(problem: String?) {
        guard let window, window.attachedSheet == nil else { return }
        let alert = NSAlert(), field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        alert.messageText = "Token for Cloudflare"
        alert.informativeText = problem ?? "It may edit the DNS of the domain of \(hub.serverDomain) and nothing else."
        field.setAccessibilityLabel("Token")
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { return }
            let token = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            tokenButton.isEnabled = false
            // After this sheet is gone.
            Task {
                do {
                    try await self.hub.saveToken(token)
                    self.show()
                } catch {
                    self.show()
                    self.askForToken(problem: (error as? GitError)?.message ?? error.localizedDescription)
                }
            }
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

    // MARK: Phones

    private var pairingSheet: NSWindow?
    private var pairingEnd: Task<Void, Never>?

    @objc private func addPhone(_ sender: Any?) {
        Task { [weak self, hub] in
            guard let self, let window, window.attachedSheet == nil else { return }
            let code = await hub.login.startPairing()
            // Another sheet may have come in the meantime.
            guard window.attachedSheet == nil else { return }
            let alert = NSAlert()
            alert.messageText = "Add a Phone"
            alert.informativeText = "Scan this with the camera of the phone. On another computer, open https://\(hub.domain) and type the code. It is good for one phone and ten minutes.\(hub.way == .tailscale ? " Tailscale has to be on there." : "")"
            let picture = NSImageView(image: Self.picture(hub.address(code: code))), text = NSTextField(labelWithString: "\(code.prefix(4)) \(code.suffix(4))")
            picture.setAccessibilityLabel("QR code with the address and the code")
            text.font = .monospacedSystemFont(ofSize: 20, weight: .medium)
            text.isSelectable = true
            let views = NSStackView(views: [picture, text])
            views.orientation = .vertical
            views.frame.size = views.fittingSize
            alert.accessoryView = views
            alert.addButton(withTitle: "Cancel")
            pairingSheet = alert.window
            pairingEnd = Task { [weak self] in
                try? await Task.sleep(for: .seconds(600))
                if !Task.isCancelled { self?.endPairingSheet() }
            }
            alert.beginSheetModal(for: window) { [weak self] _ in
                // Not when a phone was faster.
                guard let self, pairingSheet === alert.window else { return }
                pairingSheet = nil
                pairingEnd?.cancel()
                Task { await self.hub.login.stopPairing() }
            }
        }
    }

    private func endPairingSheet() { if let pairingSheet { window?.endSheet(pairingSheet) } }

    private func ask(_ request: RemoteLogin.Request) {
        guard let window, let shown = pairingSheet else { return }
        pairingSheet = nil
        pairingEnd?.cancel()
        window.endSheet(shown)
        let alert = NSAlert()
        alert.messageText = "Allow \u{201C}\(request.name)\u{201D}?"
        alert.informativeText = "Its screen has to show \(request.number). It can then use your projects, Claude Code and terminals on this Mac until you remove it."
        alert.addButton(withTitle: "Allow")
        alert.addButton(withTitle: "Don\u{2019}t Allow")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            Task {
                await self.hub.login.answer(request.id, isAllowed: response == .alertFirstButtonReturn)
                self.show()
            }
        }
    }

    @objc private func pinClicked(_ sender: Any?) {
        if pinBox.state == .on { askForPIN(problem: nil) } else { Task { await hub.setPIN(nil) } }
    }

    private func askForPIN(problem: String?) {
        guard let window, window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = "Choose a PIN"
        alert.informativeText = problem ?? "Six digits, which every phone has to type to get in."
        let pin = NSSecureTextField(), again = NSSecureTextField()
        for (field, text) in [(pin, "PIN"), (again, "PIN again")] {
            field.setAccessibilityLabel(text)
            field.widthAnchor.constraint(equalToConstant: 120).isActive = true
        }
        let grid = NSGridView(views: [[label("PIN:"), pin], [label("Again:"), again]])
        grid.column(at: 0).xPlacement = .trailing
        grid.rowSpacing = 8
        grid.frame.size = grid.fittingSize
        alert.accessoryView = grid
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = pin
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            let typed = pin.stringValue, isSame = typed == again.stringValue
            // After this sheet is gone.
            Task {
                guard response == .alertFirstButtonReturn else { return self.show() }
                guard RemoteLogin.isPIN(typed) else { return self.askForPIN(problem: "A PIN has six digits.") }
                guard isSame else { return self.askForPIN(problem: "The two PINs are not the same.") }
                await self.hub.setPIN(typed)
            }
        }
    }

    private static func picture(_ text: String) -> NSImage {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 6, y: 6)) else { return NSImage() }
        // Cameras need the white border, also in a dark window.
        let edge: CGFloat = 14, code = NSCIImageRep(ciImage: output)
        return NSImage(size: NSSize(width: output.extent.width + 2 * edge, height: output.extent.height + 2 * edge), flipped: false) { area in
            NSColor.white.setFill()
            area.fill()
            return code.draw(in: area.insetBy(dx: edge, dy: edge))
        }
    }
}
