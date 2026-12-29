import AppKit
import VibeDiffCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSMenuItemValidation {
    private var controllers: [String: ProjectWindowController] = [:]
    private let recentMenu = NSMenu(title: "Open Recent")
    private static let recentMenuLength = 10
    let recent: RecentProjects
    private(set) var welcome: WelcomeWindowController?

    private let storage: KeyValueStorage
    private let monitor = AccountMonitor(isAutomatic: true)
    private let reviews: ReviewMonitors
    private let linear: LinearMonitor
    private let accounts: ClaudeAccounts
    private let openProjects: OpenProjects
    /// The last window was closed: nothing is left to ask about.
    private var quitsWithoutAsking = false
    private var hasOpenedAgain = false
    /// macOS closes the windows itself then, which is not the user closing them.
    private var isTerminating = false
    var quit: () -> Void = { NSApp.terminate(nil) }
    /// Tests have windows of their own.
    lazy var makeController: (URL) -> ProjectWindowController = { [unowned self] in
        let controller = ProjectWindowController(folder: $0, storage: storage, monitor: monitor, reviews: reviews, linear: linear)
        controller.fetchesQuietly = true
        return controller
    }

    init(storage: KeyValueStorage, accounts: ClaudeAccounts? = nil) {
        self.storage = storage
        self.accounts = accounts ?? ClaudeAccounts(storage: storage)
        openProjects = OpenProjects(storage: storage)
        recent = RecentProjects(storage: storage)
        reviews = .live(storage: storage)
        linear = .live(storage: storage)
        super.init()
        self.accounts.find()
    }

    /// Before the folders the app is launched with are opened, which would already start the list.
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        recent.importOnce(NSDocumentController.shared.recentDocumentURLs)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // A key that is held down repeats, instead of offering accents.
        UserDefaults.standard.register(defaults: ["ApplePressAndHoldEnabled": false])
        recentMenu.delegate = self
        NSApp.mainMenu = MainMenu.make(recent: recentMenu)
        Shortcuts.shared.storage = storage
        NSApp.activate()
        remote.startIfOn()
        notices.start()
        Task.detached { ChatRecord.clean() }
        // An open event from Finder or `open -a` arrives around launch; wait for it before showing anything else.
        DispatchQueue.main.async { [self] in
            Task {
                await openAgain()
                await askForNotices()
            }
        }
    }

    /// The windows that were open when the app was quit, below one that was asked for now; without any, the welcome window.
    func openAgain() async {
        let given = controllers.values.compactMap(\.window), paths = openProjects.paths.filter { controllers[$0] == nil }
        let missing = await RecentProjects.missing(paths)
        missing.forEach(openProjects.closed)
        defer { hasOpenedAgain = true }
        for path in paths where !missing.contains(path) { open(URL(fileURLWithPath: path, isDirectory: true)) }
        given.forEach { $0.makeKeyAndOrderFront(nil) }
        if controllers.isEmpty { showWelcome(nil) }
        showTutorialOnce()
    }

    // MARK: The browser

    private(set) lazy var remote: RemoteHub = {
        let hub = RemoteHub(storage: storage)
        hub.windows = { [weak self] in self?.controllers ?? [:] }
        hub.recent = { [weak self] in self?.recent }
        hub.open = { [weak self] in self?.open(URL(fileURLWithPath: $0, isDirectory: true), isQuiet: true) }
        hub.onStatus = { [weak self, weak hub] in
            guard let self, let hub else { return }
            for controller in controllers.values { controller.showRemote(isOn: hub.isOn, hub.status) }
        }
        return hub
    }()
    private var remoteWindow: RemoteWindowController?

    @objc func showRemote(_ sender: Any?) {
        let shown = remoteWindow ?? RemoteWindowController(remote)
        remoteWindow = shown
        shown.showWindow(nil)
        shown.window?.makeKeyAndOrderFront(nil)
    }

    // MARK: Notifications

    private(set) lazy var notices: ChatNotices = {
        let notices = ChatNotices(storage: storage)
        notices.windows = { [weak self] in self?.controllers ?? [:] }
        notices.onNotice = { [weak self] notice, path, name, chat in
            guard let self else { return }
            Task { await self.remote.tell(ChatNotices.text(notice), project: name, path: path, chat: chat) }
        }
        notices.onOpen = { [weak self] path, chat in self?.showChat(chat, of: path) }
        return notices
    }()

    /// The project alone when the chat was closed.
    func showChat(_ id: String, of path: String) {
        NSApp.activate()
        open(URL(fileURLWithPath: path, isDirectory: true))
        guard let controller = controllers[path], let chat = controller.rightPane.chats.first(where: { RemoteSession.id($0) == id }) else { return }
        controller.rightPane.show(chat)
        controller.showSidePane(nil)
    }

    @objc func toggleNotices(_ sender: Any?) {
        notices.isOn.toggle()
        guard notices.isOn else { return }
        Task {
            await notices.ask()
            if await !notices.isAllowed() { sayNoticesAreOff() }
        }
    }

    /// At launch. That macOS refuses them is said once, and not over the tutorial.
    private func askForNotices() async {
        let wasAllowed = await notices.isAllowed()
        await notices.ask()
        guard !wasAllowed, notices.isOn, !notices.hasTold, tutorial == nil else { return }
        sayNoticesAreOff()
    }

    private func sayNoticesAreOff() {
        guard let window = frontController?.window ?? welcome?.window, window.attachedSheet == nil else { return }
        notices.hasTold = true
        let alert = Question()
        alert.messageText = "Notifications are off for VibeDiff"
        alert.informativeText = "macOS does not let VibeDiff say when Claude asks or is done. Allow it in System Settings, under Notifications."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Cancel")
        // A sheet and not a modal alert, which would stop the page of a phone until somebody comes to the Mac.
        alert.beginSheetModal(for: window) { answer in
            guard answer == .alertFirstButtonReturn, let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(Bundle.main.bundleIdentifier ?? "")") else { return }
            NSWorkspace.shared.open(url)
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(toggleNotices(_:)) { item.state = notices.isOn ? .on : .off }
        return true
    }

    // MARK: Tutorial and shortcuts

    private static let tutorialKey = "VibeDiff.tutorialShown"
    private(set) var tutorial: Tutorial?
    private(set) var shortcuts: ShortcutsWindowController?

    /// With the first project, for someone who has not seen it.
    private func showTutorialOnce() {
        guard !controllers.isEmpty, storage.read(Self.tutorialKey) == nil else { return }
        showTutorial(nil)
    }

    @objc func showTutorial(_ sender: Any?) {
        guard let front = frontController else { return NSSound.beep() }
        storage.write(true, Self.tutorialKey)
        tutorial?.close()
        front.window?.makeKeyAndOrderFront(nil)
        let tutorial = Tutorial(front)
        tutorial.onClose = { [weak self] in self?.tutorial = nil }
        self.tutorial = tutorial
        tutorial.start()
    }

    private var frontController: ProjectWindowController? {
        let windows = NSApp.orderedWindows
        return controllers.values.min { a, b in (a.window.flatMap(windows.firstIndex) ?? .max) < (b.window.flatMap(windows.firstIndex) ?? .max) }
    }

    private var about: AboutWindowController?

    @objc func showAbout(_ sender: Any?) {
        let about = about ?? AboutWindowController()
        self.about = about
        about.showWindow(nil)
        about.window?.makeKeyAndOrderFront(nil)
    }

    @objc func showShortcuts(_ sender: Any?) {
        let shortcuts = shortcuts ?? ShortcutsWindowController()
        self.shortcuts = shortcuts
        shortcuts.showWindow(nil)
        shortcuts.window?.makeKeyAndOrderFront(nil)
    }

    /// The welcome window comes first; closing that one quits.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showWelcome(nil) }
        return false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { open(url) }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let busy = controllers.values.filter { $0.hasRunningCommand || $0.runner.isRunning }.count
        // Logging out or restarting the Mac waits for no question that is only about habit.
        let isSystem = NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason)) != nil
        guard busy > 0 || !quitsWithoutAsking && !isSystem else { return .terminateNow }
        let alert = Question()
        alert.messageText = "Quit VibeDiff?"
        alert.informativeText = busy > 0
            ? "Claude, a command or a script is still working in \(busy) \(busy == 1 ? "window" : "windows"). Quitting stops it."
            : controllers.isEmpty ? "" : "\(controllers.count == 1 ? "The open window comes" : "The \(controllers.count) open windows come") back the next time."
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        isTerminating = true
        remote.stop()
        ProcessTeardown.finishAll(including: controllers.values.flatMap { $0.shutdown() })
    }

    @objc func showWelcome(_ sender: Any?) {
        let shown = welcome ?? WelcomeWindowController(recent: recent)
        shown.onOpen = { [weak self] urls in urls.forEach { self?.open($0) } }
        shown.onOpenFolder = { [weak self] in self?.showOpenPanel() }
        shown.onClose = { [weak self] in
            guard let self else { return }
            welcome = nil
            guard controllers.isEmpty, !isTerminating else { return }
            quitsWithoutAsking = true
            quit()
        }
        welcome = shown
        shown.showWindow(nil)
    }

    /// ⇧⌘W in a window without tabs, such as the welcome window.
    @objc func closeTab(_ sender: Any?) { NSApp.keyWindow?.performClose(sender) }

    /// ⌘W where no code has the keyboard: it closes a window that shows no project.
    @objc func extendSelection(_ sender: Any?) {
        guard let key = NSApp.keyWindow, !(key.windowController is ProjectWindowController) else { return NSSound.beep() }
        key.performClose(sender)
    }

    @objc func askForDiskAccess(_ sender: Any?) { DiskAccess.ask() }

    @objc func openDocument(_ sender: Any?) { showOpenPanel() }

    @objc private func openRecent(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { open(url) }
    }

    @objc private func clearRecent(_ sender: Any?) {
        recent.clear()
        NSDocumentController.shared.clearRecentDocuments(nil)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === recentMenu else { return }
        menu.removeAllItems()
        for entry in recent.entries.prefix(Self.recentMenuLength) {
            let url = URL(fileURLWithPath: entry.path, isDirectory: true)
            let item = NSMenuItem(title: entry.name, action: #selector(openRecent(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = url
            item.toolTip = entry.path
            menu.addItem(item)
        }
        let hasRecent = !menu.items.isEmpty
        if hasRecent { menu.addItem(.separator()) }
        let clear = NSMenuItem(title: "Clear Menu", action: #selector(clearRecent(_:)), keyEquivalent: "")
        clear.target = self
        clear.isEnabled = hasRecent
        menu.addItem(clear)
    }

    private func showOpenPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Open"
        NSApp.activate()
        guard panel.runModal() == .OK else { return }
        for url in panel.urls { open(url) }
    }

    /// `isQuiet`: for a browser, behind the other windows and without the keyboard.
    func open(_ url: URL, isQuiet: Bool = false) {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            NSSound.beep()
            return
        }
        let key = RecentProjects.path(url)
        recent.note(url)
        // The system's list is what the Dock menu shows.
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
        defer { welcome?.close() }
        if let existing = controllers[key] {
            guard !isQuiet else { return }
            existing.showWindow(nil)
            existing.window?.makeKeyAndOrderFront(nil)
            return
        }
        accounts.choose(for: ProjectStore(storage: storage, path: key))
        let hadFrame = ProjectStore(storage: storage, path: key).windowFrame != nil
        let controller = makeController(url)
        openProjects.opened(key)
        controller.onKey = { [openProjects] in openProjects.opened(key) }
        controller.onClose = { [weak self] _ in
            guard let self, !isTerminating else { return }
            controllers[key] = nil
            openProjects.closed(key)
            if controllers.isEmpty { showWelcome(nil) }
        }
        controller.recent = recent
        controller.onOpenProject = { [weak self] in self?.open($0) }
        controller.onHelp = { [weak self] in self?.showTutorial(nil) }
        controller.onRemote = { [weak self] in self?.showRemote(nil) }
        controller.showRemote(isOn: remote.isOn, remote.status)
        controller.onOpenFolder = { [weak self] in self?.showOpenPanel() }
        controllers[key] = controller
        let others = controllers.values.compactMap(\.window).filter { $0 !== controller.window && $0.isVisible }
        if !hadFrame, let front = NSApp.orderedWindows.first(where: { window in others.contains { $0 === window } }) {
            controller.cascade(from: front)
        }
        guard !isQuiet else {
            controller.window?.orderBack(nil)
            return
        }
        controller.showWindow(nil)
        if hasOpenedAgain { showTutorialOnce() }
    }
}
