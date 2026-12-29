import AppKit
import CoreImage.CIFilterBuiltins
import VibeDiffCore

/// Remote access: the way to this Mac, and the phones that are paired.
final class RemoteWindowController: NSWindowController, NSTextFieldDelegate {
    private let hub: RemoteHub
    private let onSwitch = ToggleSwitch()
    private let status = NSTextField(wrappingLabelWithString: "")
    private let addButton = PillButton("Add Phone\u{2026}")
    private let pinBox = CheckBox("Ask for a 6-digit PIN on the phone")
    private static let ways = ["Tailscale", "Cloudflare Tunnel", "A server of your own"]
    private let way = SelectField("point.3.connected.trianglepath.dotted", label: "Connect through")
    private let downloadButton = PillButton("Get Tailscale"), httpsButton = PillButton("Open DNS Page")
    private var tailscaleRows: [NSGridRow] = [], domainRow: NSGridRow?, tunnelRows: [NSGridRow] = [], serverRows: [NSGridRow] = []
    private let tokenButton = PillButton("Set Token\u{2026}"), tunnelPageButton = PillButton("Open Cloudflare")
    private let domain = NSTextField(), server = NSTextField()
    private let setUpButton = PillButton("Copy Setup Command")
    private let terminalsBox = CheckBox("Allow terminals")
    private let awakeBox = CheckBox("Keep this Mac awake while remote access is on")
    private let devices = NSStackView()
    private var isSwitching = false

    init(_ hub: RemoteHub) {
        self.hub = hub
        let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 520, height: 600), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Remote Access"
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        super.init(window: window)

        for (button, action) in [(addButton, #selector(addPhone(_:))), (downloadButton, #selector(getTailscale(_:))), (httpsButton, #selector(openDNSPage(_:))), (pinBox, #selector(pinClicked(_:))), (setUpButton, #selector(copySetUp(_:))), (tokenButton, #selector(setToken(_:))), (tunnelPageButton, #selector(openTunnelPage(_:))), (terminalsBox, #selector(terminalsClicked(_:))), (awakeBox, #selector(awakeClicked(_:)))] as [(NSButton, Selector)] {
            button.target = self
            button.action = action
        }
        way.onOpen = { [weak self] _ in self?.chooseWay() }
        way.widthAnchor.constraint(equalToConstant: 300).isActive = true
        onSwitch.target = self
        onSwitch.action = #selector(switched(_:))
        onSwitch.setAccessibilityLabel("Remote access")
        domain.placeholderString = "vibediff.example.com"
        server.placeholderString = "203.0.113.7 or server.example.com:22"
        domain.setAccessibilityLabel("Address")
        server.setAccessibilityLabel("Server")
        let boxes = [domain, server].map { field in
            field.delegate = self
            field.font = .systemFont(ofSize: 13)
            let box = FieldBox(field)
            box.widthAnchor.constraint(equalToConstant: 300).isActive = true
            return box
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
            [label("Address:"), boxes[0]],
            [label("Tunnel:"), NSStackView(views: [tokenButton, tunnelPageButton])],
            [NSGridCell.emptyContentView, note("At Cloudflare, make a tunnel and copy its token; its install command is not needed. Then add a route to it: a published application with the address above and the service \(RemoteTunnel.pageAddress).")],
            [NSGridCell.emptyContentView, note("cloudflared has to be on this Mac: brew install cloudflared. Nothing is opened in your router. Cloudflare passes everything on and could read it.")],
            [NSGridCell.emptyContentView, note("A name that you own and that points to your server.")],
            [label("Server:"), boxes[1]],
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
        tunnelRows = (6...8).map(grid.row(at:))
        serverRows = (9...12).map(grid.row(at:))
        grid.rowSpacing = 10
        grid.columnSpacing = 12
        grid.column(at: 0).xPlacement = .trailing
        // The buttons and boxes draw themselves and have no baseline.
        grid.rowAlignment = .none
        grid.yPlacement = .center
        grid.row(at: grid.numberOfRows - 2).yPlacement = .top
        let content = NSStackView(views: [top, status, grid])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 14
        content.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 20, right: 20)
        window.contentView = content
        content.widthAnchor.constraint(equalToConstant: 520).isActive = true
        window.becomeFlat()
        window.addTitleLine()
        domain.stringValue = hub.serverDomain
        server.stringValue = hub.serverName
        hub.onChange = { [weak self] in self?.show() }
        hub.onRequest = { [weak self] in self?.ask($0) }
        show()
        window.center()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func label(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .secondaryLabelColor
        return label
    }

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
        let (text, color): (String, NSColor) = if let problem = hub.problem { (problem, Theme.removedCount) } else {
            switch hub.tunnel.state {
            case .off: ("Use this Mac\u{2019}s projects from your phone.", .secondaryLabelColor)
            case .connecting: ("Connecting\u{2026}" + (hub.way == .cloudflare ? "" : " The certificate can take a minute the first time."), .secondaryLabelColor)
            case .connected: ("Phones reach this Mac at https://\(hub.domain).", Theme.done)
            case .failed(let reason): (reason, Theme.removedCount)
            }
        }
        status.stringValue = text
        status.textColor = color
        enable()
        Task { await showDevices() }
        guard hub.way == .cloudflare else { return }
        Task {
            await hub.lookForToken()
            enable()
        }
    }

    private func enable() {
        way.show(Self.ways[RemoteHub.Way.allCases.firstIndex(of: hub.way) ?? 0])
        way.isEnabled = !hub.isOn && !isSwitching
        tailscaleRows.forEach { $0.isHidden = hub.way != .tailscale }
        domainRow?.isHidden = hub.way == .tailscale
        tunnelRows.forEach { $0.isHidden = hub.way != .cloudflare }
        serverRows.forEach { $0.isHidden = hub.way != .server }
        setUpButton.isEnabled = hub.isComplete
        tokenButton.isEnabled = !hub.isOn
        tokenButton.title = hub.hasToken ? "Change Token\u{2026}" : "Set Token\u{2026}"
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
            button.isBordered = false
            button.font = .systemFont(ofSize: 12, weight: .medium)
            button.contentTintColor = Theme.accent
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

    private func chooseWay() {
        let menu = NSMenu()
        for (index, title) in Self.ways.enumerated() {
            let item = NSMenuItem(title: title, action: #selector(wayChosen(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.state = RemoteHub.Way.allCases[index] == hub.way ? .on : .off
            menu.addItem(item)
        }
        way.isOpen = true
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: way.bounds.height + 4), in: way)
        way.isOpen = false
    }

    @objc private func wayChosen(_ sender: NSMenuItem) {
        hub.way = RemoteHub.Way.allCases[sender.tag]
        show()
    }

    @objc private func getTailscale(_ sender: Any?) { NSWorkspace.shared.open(URL(string: "https://tailscale.com/download")!) }
    @objc private func openDNSPage(_ sender: Any?) { NSWorkspace.shared.open(URL(string: "https://login.tailscale.com/admin/dns")!) }

    @objc private func openTunnelPage(_ sender: Any?) { NSWorkspace.shared.open(URL(string: "https://dash.cloudflare.com/?to=/:account/tunnels")!) }

    @objc private func setToken(_ sender: Any?) { askForToken(problem: nil) }

    private func askForToken(problem: String?) {
        guard let window, window.attachedSheet == nil else { return }
        let alert = Question(), field = NSSecureTextField(), box = FieldBox(field)
        alert.messageText = "Token of the Tunnel"
        alert.informativeText = problem ?? "Whoever has it can take the place of this Mac at your address. It stays in the keychain."
        field.font = .systemFont(ofSize: 13)
        field.setAccessibilityLabel("Token")
        box.frame.size = NSSize(width: 420, height: 32)
        alert.accessoryView = box
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { return }
            let text = field.stringValue
            // After this sheet is gone.
            Task {
                do {
                    try await self.hub.saveToken(text)
                    self.show()
                } catch { self.askForToken(problem: (error as? GitError)?.message ?? error.localizedDescription) }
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
        let alert = Question()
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
            let alert = Question()
            alert.messageText = "Add a Phone"
            alert.informativeText = "Scan this with the camera of the phone. On another computer, open https://\(hub.domain) and type the code. It is good for one phone and ten minutes.\(hub.way == .tailscale ? " Tailscale has to be on there." : "")"
            let picture = NSImageView(image: Self.picture(hub.address(code: code))), text = NSTextField(labelWithString: "\(code.prefix(4)) \(code.suffix(4))")
            picture.setAccessibilityLabel("QR code with the address and the code")
            text.font = .monospacedSystemFont(ofSize: 20, weight: .medium)
            text.isSelectable = true
            let views = NSStackView(views: [picture, text])
            views.orientation = .vertical
            views.frame.size = NSSize(width: 420, height: views.fittingSize.height)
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
        let alert = Question()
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
        let alert = Question()
        alert.messageText = "Choose a PIN"
        alert.informativeText = problem ?? "Six digits, which every phone has to type to get in."
        let pin = NSSecureTextField(), again = NSSecureTextField()
        let boxes = [(pin, "PIN"), (again, "PIN again")].map { field, text in
            field.setAccessibilityLabel(text)
            field.font = .systemFont(ofSize: 13)
            let box = FieldBox(field)
            box.widthAnchor.constraint(equalToConstant: 140).isActive = true
            return box
        }
        let grid = NSGridView(views: [[label("PIN:"), boxes[0]], [label("Again:"), boxes[1]]])
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .none
        grid.yPlacement = .center
        grid.rowSpacing = 8
        grid.columnSpacing = 10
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
