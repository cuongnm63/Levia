import AppKit
import VibeDiffCore

/// Lets a browser in: who may log in, the page and its connections, and the way to them.
final class RemoteHub {
    static let sessionCookie = "__Host-vibediff"

    enum Way: String, CaseIterable { case tailscale, cloudflare, server }

    private let storage: KeyValueStorage
    private let tunnelToken: KeychainToken
    let login: RemoteLogin
    let tunnel: RemoteTunnel
    let push: PushSender
    private var server: WebServer?
    private(set) var webPort: UInt16 = 0
    private var sessions: [ObjectIdentifier: RemoteSession] = [:]
    private var activity: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private(set) var problem: String?
    /// For the window that shows it.
    var onChange: () -> Void = {}
    /// For the buttons in the windows of the projects.
    var onStatus: () -> Void = {}
    private func tell() {
        onStatus()
        onChange()
    }

    /// "Remote Access is on", and what is in the way if something is.
    var status: String {
        guard isOn else { return "Remote Access is off" }
        if let problem { return "Remote Access is on, but: \(problem)" }
        return switch tunnel.state {
        case .failed(let reason): "Remote Access is on, but: \(reason)"
        case .connecting: "Remote Access is connecting"
        default: "Remote Access is on"
        }
    }

    /// Those of the app; by path.
    var windows: () -> [String: ProjectWindowController] = { [:] }
    var recent: () -> RecentProjects? = { nil }
    var open: (String) -> Void = { _ in }

    /// A phone sent the right code and waits for an answer.
    var onRequest: (RemoteLogin.Request) -> Void = { _ in }

    init(storage: KeyValueStorage, tunnel: RemoteTunnel = RemoteTunnel(folder: .applicationSupportDirectory.appending(path: "VibeDiff/remote")),
         tunnelToken: KeychainToken = KeychainToken(name: "VibeDiff Cloudflare Tunnel"), push: PushSender = PushSender()) {
        self.storage = storage
        self.tunnelToken = tunnelToken
        self.push = push
        let state = (storage.read(Self.loginKey) as? Data).flatMap { try? PropertyListDecoder().decode(RemoteLoginState.self, from: $0) } ?? RemoteLoginState()
        hasPIN = state.hasPIN
        let keeper = Keeper(storage)
        login = RemoteLogin(state: state) { state in
            // In the order of the changes.
            DispatchQueue.main.async { MainActor.assumeIsolated { keeper.save(state) } }
        }
        self.tunnel = tunnel
        tunnel.onChange = { [weak self] in self?.tell() }
        tunnel.cloudflareToken = { await tunnelToken.read() }
        Task { [weak self, login] in
            await login.observe(request: { request in Task { @MainActor in self?.onRequest(request) } }, end: { ids in Task { @MainActor in self?.end(ids) } })
        }
    }

    private final class Keeper {
        private let storage: KeyValueStorage
        init(_ storage: KeyValueStorage) { self.storage = storage }
        func save(_ state: RemoteLoginState) { storage.write(try? PropertyListEncoder().encode(state), RemoteHub.loginKey) }
    }

    // MARK: Settings

    private static let loginKey = "VibeDiff.remote.login", onKey = "VibeDiff.remote.isOn", domainKey = "VibeDiff.remote.domain", serverKey = "VibeDiff.remote.server", wayKey = "VibeDiff.remote.way"
    private static let terminalsKey = "VibeDiff.remote.terminals", awakeKey = "VibeDiff.remote.keepsAwake"

    private(set) var hasPIN: Bool
    var isOn: Bool { storage.read(Self.onKey) as? Bool ?? false }
    var way: Way {
        get { (storage.read(Self.wayKey) as? String).flatMap(Way.init) ?? .tailscale }
        set { storage.write(newValue.rawValue, Self.wayKey) }
    }
    /// What the browser opens; empty while Tailscale has not said it.
    var domain: String { way == .tailscale ? tunnel.host ?? "" : serverDomain }
    var serverDomain: String { storage.read(Self.domainKey) as? String ?? "" }
    var serverName: String { storage.read(Self.serverKey) as? String ?? "" }
    var allowsTerminals: Bool {
        get { storage.read(Self.terminalsKey) as? Bool ?? true }
        set {
            storage.write(newValue, Self.terminalsKey)
            if !newValue { sessions.values.forEach { $0.leaveTerminal() } }
        }
    }
    var keepsAwake: Bool {
        get { storage.read(Self.awakeKey) as? Bool ?? true }
        set {
            storage.write(newValue, Self.awakeKey)
            if server != nil { stayAwake() }
        }
    }

    func setPlace(domain: String, server: String) {
        storage.write(domain, Self.domainKey)
        storage.write(server, Self.serverKey)
    }

    /// Known after `lookForToken`: the keychain is not read before this way was chosen.
    private(set) var hasToken = false
    func lookForToken() async { hasToken = await tunnelToken.read() != nil }

    /// `text`: the token, or the command around it.
    func saveToken(_ text: String) async throws {
        guard let token = RemoteTunnel.tunnelToken(in: text) else { throw GitError(message: "This is no token of a tunnel. It is long and begins with eyJ.") }
        do { try await tunnelToken.write(token) } catch { throw GitError(message: "The token could not be saved in the keychain.") }
        await lookForToken()
        tell()
    }

    /// What is chosen in the window, when nothing is missing.
    private var chosenWay: RemoteTunnel.Way? {
        switch way {
        case .tailscale: .tailscale
        case .cloudflare: RemoteTunnel.Place.isName(serverDomain) ? .cloudflare(domain: serverDomain) : nil
        case .server: RemoteTunnel.Place(domain: serverDomain, server: serverName).map(RemoteTunnel.Way.server)
        }
    }
    var isComplete: Bool { chosenWay != nil && (way != .cloudflare || hasToken) }

    // MARK: Groups of projects

    /// nil takes it out of its group.
    func setGroup(_ name: String?, of path: String) throws {
        guard let recent = recent(), recent.entries.contains(where: { $0.path == path }) else { throw GitError(message: "This project is not in the list any more.") }
        recent.setGroup(try name.map(Self.groupName), of: path)
    }

    func renameGroup(_ name: String, to new: String?) throws {
        guard let recent = recent(), recent.groups.values.contains(name) else { throw GitError(message: "This group is not there any more.") }
        recent.renameGroup(name, to: try new.map(Self.groupName))
    }

    private static func groupName(_ text: String) throws -> String {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 100, !name.contains(where: \.isNewline) else { throw GitError(message: "The group needs a short name.") }
        return name
    }

    func setPIN(_ digits: String?) async {
        await login.setPIN(digits)
        hasPIN = digits != nil
        tell()
    }

    /// Whether a phone could reach the page to be paired.
    var isServing: Bool { server != nil && !domain.isEmpty }

    /// What the QR code says.
    func address(code: String) -> String { "https://\(domain)/?pair=\(code)" }

    var sessionCount: Int { sessions.count }

    // MARK: On and off

    func startIfOn() { if isOn { Task { await start() } } }

    func turn(on: Bool) async {
        storage.write(on, Self.onKey)
        if on { await start() } else { stop() }
    }

    private func start() async {
        stop()
        guard let way = chosenWay else {
            storage.write(false, Self.onKey)
            problem = "Fill in the address first."
            return tell()
        }
        do {
            try await listen()
            tunnel.start(way, webPort: webPort)
        } catch { problem = "The page could not be started. \(error.localizedDescription)" }
        tell()
    }

    /// On this Mac only.
    func listen() async throws {
        let handler: WebServer.Handler = { [weak self] in await self?.answer($0) ?? .response(WebResponse(503)) }
        do {
            let first = try WebServer(port: RemoteTunnel.pagePort, handler: handler)
            webPort = try await first.start()
            server = first
        } catch {
            let other = try WebServer(port: 0, handler: handler)
            webPort = try await other.start()
            server = other
        }
        problem = nil
        stayAwake()
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tunnel.startAgain() }
        }
    }

    func stop() {
        tunnel.stop()
        sessions.values.forEach { $0.end() }
        server?.stop()
        server = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeObserver = nil
        problem = nil
        tell()
    }

    /// macOS would also slow down an app that nobody sees.
    private func stayAwake() {
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = ProcessInfo.processInfo.beginActivity(options: keepsAwake ? .userInitiated : .userInitiatedAllowingIdleSystemSleep, reason: "Remote access is on")
    }

    private func end(_ devices: Set<String>) {
        for session in sessions.values where devices.contains(session.device.id) { session.end() }
        tell()
    }

    // MARK: Notifications

    /// To the phones that want them and do not show this chat. The push service only learns when: the rest is encrypted, and names no more than the project.
    func tell(_ text: String, project: String, path: String, chat: ClaudeTab) async {
        guard server != nil else { return }
        let message = JSONValue.object(["title": .string(project), "body": .string(text), "path": .string(path), "chat": .string(RemoteSession.id(chat))])
        for device in await login.devices() {
            guard let subscription = device.push, !sessions.values.contains(where: { $0.device.id == device.id && $0.isSeeing(chat) }) else { continue }
            Task { [push, login] in if await push.send(message, to: subscription) == .gone { await login.setPush(nil, of: device.id) } }
        }
    }

    // MARK: Requests

    private var origins: [String: String] {
        ["127.0.0.1:\(webPort)": "http://127.0.0.1:\(webPort)", "localhost:\(webPort)": "http://localhost:\(webPort)", domain.lowercased(): "https://\(domain.lowercased())"]
    }

    func answer(_ request: WebRequest) async -> WebServer.Answer {
        // Another name that leads here can be a page that tries to reach this Mac.
        guard let host = request.headers["host"]?.lowercased(), !host.isEmpty, let origin = origins[host] else { return .response(WebResponse(421)) }
        // Cloudflare also takes what is not encrypted.
        if request.headers["x-forwarded-proto"] == "http" { return .response(WebResponse(301, headers: [("Location", origin + "/")])) }
        let isOurs = request.headers["origin"] == origin
        switch (request.method, request.path) {
        case ("GET", "/api/mark"): return .response(WebResponse(200, Data(tunnel.mark.utf8)))
        case ("GET", "/api/session"):
            guard let device = await login.device(session: request.cookie(Self.sessionCookie)) else { return .response(WebResponse(401)) }
            return .response(.json(.object(["device": .string(device.name)])))
        case ("GET", "/api/challenge"): return .response(WebResponse(200, Data(await login.challenge().utf8)))
        case ("POST", "/api/login"): return .response(isOurs ? await logIn(request, host: host) : WebResponse(403))
        // Only while the Mac shows a code; the page has nothing to type it in otherwise.
        case ("GET", "/api/pair"): return .response(WebResponse(await login.isPairing() ? 204 : 404))
        case ("POST", "/api/pair"): return .response(isOurs ? await pair(request) : WebResponse(403))
        case ("POST", "/api/pair/state"):
            guard isOurs, let id = Self.fields(request)?["id"] else { return .response(WebResponse(403)) }
            let status = switch await login.pairing(id) {
            case .waiting: 202
            case .accepted: 204
            case .refused: 403
            }
            return .response(WebResponse(status))
        case ("POST", "/api/unpair"):
            guard isOurs, let device = await login.device(session: request.cookie(Self.sessionCookie)) else { return .response(WebResponse(403)) }
            await login.remove(device.id)
            return .response(WebResponse(204, headers: [("Set-Cookie", Self.cookie("", seconds: 0))]))
        case ("GET", "/api/socket"):
            guard isOurs else { return .response(WebResponse(403)) }
            let token = request.cookie(Self.sessionCookie)
            guard let device = await login.device(session: token) else { return .response(WebResponse(401)) }
            return .socket { [weak self] socket in await self?.serve(socket, device, token) }
        case ("GET", "/remote.webmanifest"): return .response(WebPage.manifest(code: request.parameter("pair")))
        case ("GET", let path): return .response(WebPage.file(path) ?? WebResponse(404))
        default: return .response(WebResponse(405))
        }
    }

    private static func fields(_ request: WebRequest) -> [String: String]? { try? JSONDecoder().decode([String: String].self, from: request.body) }

    private func pair(_ request: WebRequest) async -> WebResponse {
        guard let sent = Self.fields(request), let code = sent["code"], let key = sent["key"].flatMap({ Data(base64Encoded: $0) }) else { return WebResponse(400) }
        guard let asked = await login.pair(code: code, key: key, name: Self.deviceName(request.headers["user-agent"] ?? "")) else { return WebResponse(403) }
        return .json(.object(["id": .string(asked.id), "number": .string(asked.number)]))
    }

    private func logIn(_ request: WebRequest, host: String) async -> WebResponse {
        guard let sent = Self.fields(request), let id = sent["id"], let challenge = sent["challenge"], let signature = sent["signature"].flatMap({ Data(base64Encoded: $0) }) else { return WebResponse(400) }
        switch await login.logIn(device: id, challenge: challenge, signature: signature, pin: sent["pin"], host: host) {
        case .accepted(let session):
            tell()
            return WebResponse(204, headers: [("Set-Cookie", Self.cookie(session, seconds: 86400))])
        case .unknown: return WebResponse(404)
        case .refused: return WebResponse(403)
        case .needsPIN(let isWrong): return .json(.object(["isWrong": .bool(isWrong)]), status: 401)
        case .wait(let seconds): return .json(.object(["seconds": .number(Double(seconds))]), status: 429)
        }
    }

    private static func cookie(_ value: String, seconds: Int) -> String {
        "\(sessionCookie)=\(value); Path=/; Max-Age=\(seconds); Secure; HttpOnly; SameSite=Strict"
    }

    static func deviceName(_ agent: String) -> String {
        let browsers = [("Edg", "Edge"), ("OPR/", "Opera"), ("Firefox/", "Firefox"), ("FxiOS/", "Firefox"), ("CriOS/", "Chrome"), ("Chrome/", "Chrome"), ("Safari/", "Safari")]
        let systems = [("iPhone", "iPhone"), ("iPad", "iPad"), ("Android", "Android"), ("Mac OS X", "a Mac"), ("Windows", "Windows"), ("Linux", "Linux")]
        let browser = browsers.first { agent.contains($0.0) }?.1 ?? "Browser", system = systems.first { agent.contains($0.0) }?.1
        return system.map { "\(browser) on \($0)" } ?? browser
    }

    private func serve(_ socket: WebSocket, _ device: RemoteDevice, _ token: String?) async {
        let session = RemoteSession(socket, device, hub: self) { [login] in await login.device(session: token) != nil }
        sessions[ObjectIdentifier(session)] = session
        tell()
        await session.run()
        sessions[ObjectIdentifier(session)] = nil
        tell()
    }
}
