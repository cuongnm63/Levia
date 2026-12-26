import AppKit
import VibeDiffCore

/// A picture in an issue, at most as wide as the text. It is loaded, and kept decoded, only near what can be seen: a large one takes some megabytes.
final class PictureView: NSView {
    private static let tallest: CGFloat = 480, sharpest = 1_500
    private nonisolated static let mostPixels: CGFloat = 100_000_000
    let url: URL, title: String
    private let monitor: LinearMonitor
    private let label = NSTextField(labelWithString: "Loading the picture\u{2026}")
    let picture = PictureLayerView()
    private var pixels: NSSize?
    private(set) var problem: String?
    private var task: Task<Void, Never>?
    var onOpen: (PictureView) -> Void = { _ in }

    init(_ url: URL, title: String, monitor: LinearMonitor) {
        (self.url, self.title, self.monitor) = (url, title, monitor)
        super.init(frame: .zero)
        pixels = monitor.keptPicture(url).flatMap(Self.size)
        label.font = .systemFont(ofSize: 13)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        for view in [label, picture] { addSubview(view) }
        setContentHuggingPriority(.required, for: .vertical)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Picture: \(title)")
        toolTip = title
        show()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }

    // MARK: Size

    private var shownSize: NSSize {
        guard let pixels, bounds.width > 0 else { return .zero }
        let scale = min(1, bounds.width / pixels.width, Self.tallest / pixels.height)
        return NSSize(width: (pixels.width * scale).rounded(), height: (pixels.height * scale).rounded())
    }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: pixels == nil ? 20 : max(1, shownSize.height)) }

    override func setFrameSize(_ size: NSSize) {
        let isNew = size.width != frame.width
        super.setFrameSize(size)
        if isNew { invalidateIntrinsicContentSize() }
    }

    override func layout() {
        super.layout()
        picture.frame = NSRect(origin: .zero, size: shownSize)
        label.frame = NSRect(x: 0, y: 0, width: bounds.width, height: 18)
        look()
    }

    private func show() {
        label.isHidden = pixels != nil
        if let problem { label.stringValue = "\u{201C}\(title)\u{201D} cannot be shown. \(problem)" }
        label.toolTip = problem
        picture.isHidden = pixels == nil
        invalidateIntrinsicContentSize()
        needsLayout = true
        window?.invalidateCursorRects(for: self)
    }

    // MARK: Loading

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: nil)
        if window != nil, let clip = enclosingScrollView?.contentView {
            clip.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(scrolled(_:)), name: NSView.boundsDidChangeNotification, object: clip)
        }
        look()
    }

    @objc private func scrolled(_ notification: Notification) { look() }

    /// Less than the height of the window away.
    private var isNear: Bool {
        guard window != nil, bounds.width > 0, let clip = enclosingScrollView?.contentView else { return false }
        return clip.convert(bounds, from: self).insetBy(dx: 0, dy: -clip.bounds.height).intersects(clip.bounds)
    }

    private func look() {
        guard isNear else { return picture.image = nil }
        guard picture.image == nil, task == nil, problem == nil else { return }
        task = Task { [weak self, monitor, url] in
            var image: CGImage?, size: NSSize?, problem: String?
            do {
                let data = try await monitor.picture(url)
                size = Self.size(of: data)
                image = size == nil ? nil : await Self.decode(data, most: Self.sharpest)
                if image == nil { problem = "macOS cannot read it." }
            } catch { problem = (error as? LinearProblem)?.text ?? error.localizedDescription }
            guard let self else { return }
            task = nil
            self.problem = problem
            pixels = image == nil ? nil : size
            picture.image = isNear ? image : nil
            show()
        }
    }

    nonisolated static func size(of data: Data) -> NSSize? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = facts[kCGImagePropertyPixelWidth] as? CGFloat, let height = facts[kCGImagePropertyPixelHeight] as? CGFloat, width > 0, height > 0, width * height <= mostPixels else { return nil }
        // From 5 on it lies on its side.
        return (facts[kCGImagePropertyOrientation] as? Int ?? 1) >= 5 ? NSSize(width: height, height: width) : NSSize(width: width, height: height)
    }

    /// `most`: pixels of the longer side.
    @concurrent nonisolated static func decode(_ data: Data, most: Int) async -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                               kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: most] as CFDictionary)
    }

    // MARK: What the user does

    override func resetCursorRects() { addCursorRect(pixels == nil ? .zero : picture.frame, cursor: .pointingHand) }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if (problem == nil ? picture : label).frame.contains(convert(event.locationInWindow, from: nil)) { act() }
    }
    override func accessibilityPerformPress() -> Bool {
        act()
        return true
    }

    /// After a failure it tries again.
    private func act() {
        if problem != nil {
            problem = nil
            label.stringValue = "Loading the picture\u{2026}"
            look()
        } else if pixels != nil { onOpen(self) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        MenuAction.menu([
            MenuAction("Open", isEnabled: pixels != nil) { [weak self] in self?.act() },
            MenuAction("Copy Picture", isEnabled: monitor.keptPicture(url) != nil) { [monitor, url] in
                guard let image = monitor.keptPicture(url).flatMap(NSImage.init(data:)) else { return NSSound.beep() }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects([image])
            },
            MenuAction("Open in Browser") { [url] in IssueViewController.open(url) },
        ])
    }
}

/// Shows an image without a second copy of it, which `draw` would need.
final class PictureLayerView: NSView {
    var image: CGImage? { didSet { if image !== oldValue { needsDisplay = true } } }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.contents = image
        layer?.contentsGravity = .resizeAspect
        layer?.cornerRadius = 6
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = Theme.separator.cgColor
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// One picture in a window, never larger than it is.
final class PicturePage: NSViewController {
    private final class Page: NSView {
        let picture = PictureLayerView()
        var size = NSSize.zero
        override func layout() {
            super.layout()
            let scale = min(1, bounds.width / size.width, bounds.height / size.height), width = (size.width * scale).rounded(), height = (size.height * scale).rounded()
            picture.frame = NSRect(x: ((bounds.width - width) / 2).rounded(), y: ((bounds.height - height) / 2).rounded(), width: width, height: height)
        }
    }

    private static let sharpest = 4_000
    private let data: Data, size: NSSize

    init(_ data: Data, _ size: NSSize) {
        (self.data, self.size) = (data, size)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func loadView() {
        let page = Page()
        page.size = size
        page.addSubview(page.picture)
        view = page
        Task { [weak page, data] in page?.picture.image = await PictureView.decode(data, most: Self.sharpest) }
    }
}
