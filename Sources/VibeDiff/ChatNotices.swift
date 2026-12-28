import AppKit
import UserNotifications
import VibeDiffCore

/// Finds the moments in what one chat does that somebody who is away wants to know.
nonisolated struct NoticeTracker {
    enum Notice: Equatable { case asks, done }

    /// Somebody still remembers what a short turn was about.
    static let shortest: TimeInterval = 30
    private(set) var began: Date?
    private var hasAsked = false

    /// `isSeen`: the chat is being looked at. A question waits until it is not.
    mutating func next(_ status: ChatStatus, isSeen: Bool, at now: Date = .now) -> Notice? {
        switch status.kind {
        case .asks:
            began = began ?? now
            guard !hasAsked, !isSeen else { return nil }
            hasAsked = true
            return .asks
        case .works:
            began = began ?? status.since ?? now
            hasAsked = false
            return nil
        case .done:
            let start = began
            self = NoticeTracker()
            guard let start, !isSeen else { return nil }
            return (status.since ?? now).timeIntervalSince(start) >= Self.shortest ? .done : nil
        case .quiet:
            self = NoticeTracker()
            return nil
        }
    }
}

/// Says on this Mac and on paired phones when Claude asks something or is done.
final class ChatNotices: NSObject, UNUserNotificationCenterDelegate {
    private static let key = "VibeDiff.notices", toldKey = "VibeDiff.noticesRefused"
    private let storage: KeyValueStorage
    var windows: () -> [String: ProjectWindowController] = { [:] }
    /// To the phones: what it is, the project's path, its name and the chat.
    var onNotice: (NoticeTracker.Notice, String, String, ClaudeTab) -> Void = { _, _, _, _ in }
    /// A click on one: the project's path and the chat.
    var onOpen: (String, String) -> Void = { _, _ in }
    private var trackers: [ObjectIdentifier: NoticeTracker] = [:]
    private var shown = Set<String>()
    private var watching: Task<Void, Never>?

    init(storage: KeyValueStorage) { self.storage = storage }

    var isOn: Bool {
        get { storage.read(Self.key) as? Bool ?? true }
        set { storage.write(newValue, Self.key) }
    }

    /// Only an app has them; asked without one, macOS ends the process.
    private var center: UNUserNotificationCenter? { Bundle.main.bundleURL.pathExtension == "app" ? .current() : nil }

    func start() {
        center?.delegate = self
        watching = Task { [weak self] in
            while !Task.isCancelled {
                await self?.look()
                try? await Task.sleep(for: .seconds(2), tolerance: .seconds(1))
            }
        }
    }

    func look() async {
        var present = Set<ObjectIdentifier>()
        for (path, window) in windows() {
            for chat in window.rightPane.chats {
                let id = ObjectIdentifier(chat)
                present.insert(id)
                var tracker = trackers[id] ?? NoticeTracker()
                // A chat that does nothing costs one look for a file.
                guard chat.isRunning, tracker.began != nil || chat.record?.isWorking == true else {
                    chat.isAsking = false
                    continue
                }
                let status = await chat.status(), notice = tracker.next(status, isSeen: isSeen(chat, in: window))
                trackers[id] = tracker
                chat.isAsking = status.kind == .asks
                if status.kind != .asks { withdraw(RemoteSession.id(chat), unless: notice) }
                guard let notice else { continue }
                let name = window.folder.lastPathComponent
                show(notice, path, name, window.rightPane.title(chat), RemoteSession.id(chat))
                onNotice(notice, path, name, chat)
            }
        }
        trackers = trackers.filter { present.contains($0.key) }
    }

    /// Somebody who left the Mac also leaves the chat on its screen.
    private func isSeen(_ chat: ClaudeTab, in window: ProjectWindowController) -> Bool {
        guard NSApp.isActive, window.window?.isKeyWindow == true, window.chat === chat, !window.split.sideItem.isCollapsed else { return false }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) < 60
    }

    // MARK: On this Mac

    /// macOS asks the user only once, whatever comes of it.
    func ask() async {
        guard isOn, let center, await center.notificationSettings().authorizationStatus == .notDetermined else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
    }

    /// The user was told that macOS refuses them.
    var hasTold: Bool {
        get { storage.read(Self.toldKey) != nil }
        set { storage.write(newValue ? true : nil, Self.toldKey) }
    }

    private func show(_ notice: NoticeTracker.Notice, _ path: String, _ project: String, _ title: String, _ chat: String) {
        guard isOn, let center else { return }
        let content = UNMutableNotificationContent()
        content.title = project
        content.body = "\(Self.text(notice)): \(title)"
        content.sound = .default
        content.userInfo = ["path": path, "chat": chat]
        shown.insert(chat)
        Task { try? await center.add(UNNotificationRequest(identifier: chat, content: content, trigger: nil)) }
    }

    /// The question was answered.
    private func withdraw(_ chat: String, unless notice: NoticeTracker.Notice?) {
        guard notice == nil, shown.remove(chat) != nil else { return }
        center?.removeDeliveredNotifications(withIdentifiers: [chat])
    }

    static func text(_ notice: NoticeTracker.Notice) -> String { notice == .asks ? "Claude asks" : "Claude is done" }

    /// true unless the user turned them off for the app in System Settings.
    func isAllowed() async -> Bool { await center?.notificationSettings().authorizationStatus != .denied }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .list, .sound] }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        guard let path = info["path"] as? String, let chat = info["chat"] as? String else { return }
        await MainActor.run { onOpen(path, chat) }
    }
}
