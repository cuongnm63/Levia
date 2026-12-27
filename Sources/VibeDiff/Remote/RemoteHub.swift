import AppKit
import VibeDiffCore

/// Lets a browser in: who may log in, the page and its connections, and the way to the user's server.
final class RemoteHub {
    static let sessionCookie = "__Host-vibediff", knownCookie = "__Host-vibediff-known"
    static let port: UInt16 = 47820

    private let storage: KeyValueStorage
    let login: RemoteLogin
    private let secret: KeychainToken
    let tunnel: RemoteTunnel
    private var server: WebServer?
    private(set) var webPort: UInt16 = 0
    private var sessions: [ObjectIdentifier: RemoteSession] = [:]
    private var activity: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private(set) var problem: String?
    /// For the window that shows it.
    var onChange: () -> Void = {}

    /// Those of the app; by path.
    var windows: () -> [String: ProjectWindowController] = { [:] }
    var recent: () -> RecentProjects? = { nil }
    var open: (String) -> Void = { _ in }

    init(storage: KeyValueStorage, secret: KeychainToken = KeychainToken(name: "VibeDiff Remote Codes"),
         folder: URL = .applicationSupportDirectory.appending(path: "VibeDiff/remote")) {
        self.storage = storage
        self.secret = secret
        let state = (storage.read(Self.loginKey) as? Data).flatMap { try? PropertyListDecoder().decode(RemoteLoginState.self, from: $0) }
        account = state?.account
        let keeper = Keeper(storage)
        login = RemoteLogin(state: state ?? RemoteLoginState(), secret: { await secret.read() }) { state in
            // In the order of the changes.
            DispatchQueue.main.async { MainActor.assumeIsolated { keeper.save(state) } }
        }
        tunnel = RemoteTunnel(folder: folder)
        tunnel.onChange = { [weak self] in self?.onChange() }
        Task { [weak self, login] in
            await login.onRemove { ids in Task { @MainActor in self?.end(ids) } }
        }
    }

    private final class Keeper {
        private let storage: KeyValueStorage
        init(_ storage: KeyValueStorage) { self.storage = storage }
        func save(_ state: RemoteLoginState) { storage.write(try? PropertyListEncoder().encode(state), RemoteHub.loginKey) }
    }

    // MARK: Settings

    private static let loginKey = "VibeDiff.remote.login", onKey = "VibeDiff.remote.isOn", domainKey = "VibeDiff.remote.domain", serverKey = "VibeDiff.remote.server"
    private static let terminalsKey = "VibeDiff.remote.terminals", awakeKey = "VibeDiff.remote.keepsAwake"

    private(set) var account: RemoteAccount?
    var isOn: Bool { storage.read(Self.onKey) as? Bool ?? false }
    var domain: String { storage.read(Self.domainKey) as? String ?? "" }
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

    func setAccount(user: String, password: String, codes: OneTimeCode) async throws {
        let account = await Task.detached { RemoteAccount(user: user, password: password) }.value
        try await secret.write(codes.secret)
        self.account = account
        await login.setAccount(account)
        onChange()
    }

    var sessionCount: Int { sessions.count }

    // MARK: On and off

    func startIfOn() { if isOn { Task { await start() } } }

    func turn(on: Bool) async {
        storage.write(on, Self.onKey)
        if on { await start() } else { stop() }
    }

    private func start() async {
        stop()
        guard account != nil, let place = RemoteTunnel.Place(domain: domain, server: serverName) else {
            storage.write(false, Self.onKey)
            problem = "Set up the login, the address and the server first."
            return onChange()
        }
        do {
            try await listen()
            tunnel.start(place, webPort: webPort)
        } catch { problem = "The page could not be started. \(error.localizedDescription)" }
        onChange()
    }

    /// On this Mac only.
    func listen() async throws {
        let handler: WebServer.Handler = { [weak self] in await self?.answer($0) ?? .response(WebResponse(503)) }
        do {
            let first = try WebServer(port: Self.port, handler: handler)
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
        onChange()
    }

    /// macOS would also slow down an app that nobody sees.
    private func stayAwake() {
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = ProcessInfo.processInfo.beginActivity(options: keepsAwake ? .userInitiated : .userInitiatedAllowingIdleSystemSleep, reason: "Remote access is on")
    }

    private func end(_ devices: Set<String>) {
        for session in sessions.values where devices.contains(session.device.id) { session.end() }
        onChange()
    }

    // MARK: Requests

    private var origins: [String: String] {
        ["127.0.0.1:\(webPort)": "http://127.0.0.1:\(webPort)", "localhost:\(webPort)": "http://localhost:\(webPort)", domain.lowercased(): "https://\(domain.lowercased())"]
    }

    func answer(_ request: WebRequest) async -> WebServer.Answer {
        // Another name that leads here can be a page that tries to reach this Mac.
        guard let host = request.headers["host"]?.lowercased(), !host.isEmpty, let origin = origins[host] else { return .response(WebResponse(421)) }
        let isOurs = request.headers["origin"] == origin
        switch (request.method, request.path) {
        case ("GET", "/api/mark"): return .response(WebResponse(200, Data(tunnel.mark.utf8)))
        case ("GET", "/api/session"):
            guard let device = await login.device(session: request.cookie(Self.sessionCookie)) else { return .response(WebResponse(401)) }
            return .response(.json(.object(["device": .string(device.name)])))
        case ("POST", "/api/login"): return .response(isOurs ? await logIn(request) : WebResponse(403))
        case ("POST", "/api/logout"):
            guard isOurs else { return .response(WebResponse(403)) }
            if let device = await login.device(session: request.cookie(Self.sessionCookie)) { await login.remove(device.id) }
            return .response(WebResponse(204, headers: [("Set-Cookie", Self.cookie(Self.sessionCookie, "", days: 0))]))
        case ("GET", "/api/socket"):
            guard isOurs else { return .response(WebResponse(403)) }
            let token = request.cookie(Self.sessionCookie)
            guard let device = await login.device(session: token) else { return .response(WebResponse(401)) }
            return .socket { [weak self] socket in await self?.serve(socket, device, token) }
        case ("GET", let path): return .response(WebPage.file(path) ?? WebResponse(404))
        default: return .response(WebResponse(405))
        }
    }

    private func logIn(_ request: WebRequest) async -> WebResponse {
        guard let sent = try? JSONDecoder().decode([String: String].self, from: request.body), let user = sent["user"], let password = sent["password"], let code = sent["code"] else { return WebResponse(400) }
        let answer = await login.logIn(user: user, password: password, code: code, known: request.cookie(Self.knownCookie), device: Self.deviceName(request.headers["user-agent"] ?? ""))
        switch answer {
        case .accepted(let session, let known):
            onChange()
            return WebResponse(204, headers: [("Set-Cookie", Self.cookie(Self.sessionCookie, session, days: 30)), ("Set-Cookie", Self.cookie(Self.knownCookie, known, days: 365))])
        case .refused: return WebResponse(401)
        case .wait(let seconds): return .json(.object(["seconds": .number(Double(seconds))]), status: 429)
        }
    }

    private static func cookie(_ name: String, _ value: String, days: Int) -> String {
        "\(name)=\(value); Path=/; Max-Age=\(days * 86400); Secure; HttpOnly; SameSite=Strict"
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
        onChange()
        await session.run()
        sessions[ObjectIdentifier(session)] = nil
        onChange()
    }
}
