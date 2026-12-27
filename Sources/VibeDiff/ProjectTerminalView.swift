import AppKit
import SwiftTerm
import VibeDiffCore

/// Opens a link on a click: files of the project in the app, the rest as the terminal library does.
final class ProjectTerminalView: LocalProcessTerminalView {
    /// Where its process was started.
    var folder: URL?
    private var hasCommand = false
    /// Those that keep its size to that of the pane.
    var paneEdges: [NSLayoutConstraint] = []
    private var lentSize: [NSLayoutConstraint] = []
    private(set) var lender: ObjectIdentifier?

    private var project: ProjectWindowController? { window?.windowController as? ProjectWindowController }

    override func mouseUp(with event: NSEvent) {
        if let lender { takeBack(from: lender) }
        hasCommand = event.modifierFlags.contains(.command)
        defer { hasCommand = false }
        // A click belongs to a program that asked for the mouse, and the second one of a double click selects a word.
        let opens = hasCommand || currentMouseMode == .off && event.clickCount == 1
            && event.modifierFlags.isDisjoint(with: [.shift, .option, .control])
        if opens { return super.mouseUp(with: event) }
        linkHighlightMode = .hoverWithModifier
        super.mouseUp(with: event)
        linkHighlightMode = .hover
    }

    /// The size of a browser instead of the pane's: a process has one size. It draws beyond a smaller pane, which cuts it.
    func lend(to browser: ObjectIdentifier, cols: Int, rows: Int) {
        lender = browser
        superview?.clipsToBounds = true
        NSLayoutConstraint.deactivate(paneEdges + lentSize)
        lentSize = [widthAnchor.constraint(equalToConstant: 100), heightAnchor.constraint(equalToConstant: 100)]
        NSLayoutConstraint.activate(lentSize)
        let pixels = getWindowSize(), scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1
        guard pixels.ws_col > 0, pixels.ws_row > 0 else { return }
        let width = CGFloat(pixels.ws_xpixel) / scale / CGFloat(pixels.ws_col), height = CGFloat(pixels.ws_ypixel) / scale / CGFloat(pixels.ws_row)
        var size = NSSize(width: (width * CGFloat(cols)).rounded(.up) + 2, height: (height * CGFloat(rows)).rounded(.up) + 2)
        // A scroll bar can take some of it.
        for _ in 0..<3 {
            (lentSize[0].constant, lentSize[1].constant) = (size.width, size.height)
            superview?.layoutSubtreeIfNeeded()
            let got = terminalDimensions
            if got.cols == cols, got.rows == rows { break }
            size.width += width * CGFloat(cols - got.cols)
            size.height += height * CGFloat(rows - got.rows)
        }
    }

    func takeBack(from browser: ObjectIdentifier) {
        guard lender == browser else { return }
        lender = nil
        NSLayoutConstraint.deactivate(lentSize)
        lentSize = []
        NSLayoutConstraint.activate(paneEdges)
        superview?.layoutSubtreeIfNeeded()
    }

    override func requestOpenLink(source: TerminalView, request: TerminalLinkRequest) {
        if let file = file(request.link) {
            project?.openFile(file.path, line: file.line)
        } else if hasCommand || Self.isAddress(request.link) {
            super.requestOpenLink(source: source, request: request)
        }
    }

    override func pointerShowsHand(overLink link: String, isExplicit: Bool) -> Bool {
        let command = NSEvent.modifierFlags.contains(.command)
        guard command || currentMouseMode == .off else { return false }
        if file(link) != nil { return true }
        return (command || Self.isAddress(link)) && super.pointerShowsHand(overLink: link, isExplicit: isExplicit)
    }

    /// Anything else is a path, which a plain click opens only in the app.
    private static func isAddress(_ link: String) -> Bool {
        !link.hasPrefix("file:") && link.firstMatch(of: /^[A-Za-z][A-Za-z0-9+.\-]*:/) != nil
    }

    private func file(_ link: String) -> FileReference? {
        guard let root = project?.model.root else { return nil }
        let current = process.running ? LiveProcesses.folder(of: process.shellPid) : nil
        return FileReference(link, root: root, folders: [current, folder, root].compactMap(\.self))
    }
}
