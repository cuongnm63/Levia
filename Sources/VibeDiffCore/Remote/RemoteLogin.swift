import CommonCrypto
import CryptoKit
import Foundation

enum RemoteSecret {
    static func bytes(_ count: Int) -> Data {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
    }

    static func hash(_ text: String) -> Data { Data(SHA256.hash(data: Data(text.utf8))) }

    /// Takes as long for any difference.
    static func equal(_ a: Data, _ b: Data) -> Bool {
        guard a.count == b.count else { return false }
        return zip(a, b).reduce(UInt8(0)) { $0 | $1.0 ^ $1.1 } == 0
    }
}

/// Who may log in: a name, and what is left of the password.
public struct RemoteAccount: Codable, Equatable, Sendable {
    public static let shortestPassword = 12
    static let rounds = 600_000

    public let user: String
    let salt: Data, hash: Data, rounds: Int

    public init(user: String, password: String) { self.init(user: user, password: password, rounds: Self.rounds) }

    init(user: String, password: String, rounds: Int) {
        self.user = user
        self.rounds = rounds
        salt = RemoteSecret.bytes(16)
        hash = Self.derive(password, salt: salt, rounds: rounds)
    }

    /// As slow for a wrong name as for a wrong password.
    func accepts(user: String, password: String) -> Bool {
        let isUser = RemoteSecret.equal(RemoteSecret.hash(user), RemoteSecret.hash(self.user))
        let isPassword = RemoteSecret.equal(Self.derive(password, salt: salt, rounds: rounds), hash)
        return isUser && isPassword
    }

    private static func derive(_ password: String, salt: Data, rounds: Int) -> Data {
        // The same letter can be typed as one character or as two.
        let password = Array(password.precomposedStringWithCanonicalMapping.utf8)
        var key = [UInt8](repeating: 0, count: 32)
        let status = password.withUnsafeBytes { password in
            salt.withUnsafeBytes { salt in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), password.bindMemory(to: CChar.self).baseAddress, password.count,
                                     salt.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                     CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(rounds), &key, key.count)
            }
        }
        precondition(status == kCCSuccess)
        return Data(key)
    }
}

/// A browser that logged in.
public struct RemoteDevice: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    /// Such as "Safari on iPhone".
    public let name: String
    public let since: Date
    public internal(set) var seen: Date
    let token: Data
}

/// What has to outlive the app; none of it is a secret by itself.
public struct RemoteLoginState: Codable, Equatable, Sendable {
    public internal(set) var account: RemoteAccount?
    public internal(set) var devices: [RemoteDevice] = []
    /// Hashes of what browsers keep that have logged in before.
    var known: [Data] = []
    var lastStep = 0

    public init() {}
}

/// Checks logins and sessions.
public actor RemoteLogin {
    public enum Answer: Equatable, Sendable {
        case accepted(session: String, known: String)
        case refused
        case wait(seconds: Int)
    }

    static let idle: TimeInterval = 7 * 86400, longest: TimeInterval = 30 * 86400
    static let freeTries = 5, mostKnown = 20

    private struct Tries { var count = 0, until = Date.distantPast, last = Date.distantPast }

    public private(set) var state: RemoteLoginState
    private let secret: @Sendable () async -> String?
    private let save: @Sendable (RemoteLoginState) -> Void
    private var tries: [Data: Tries] = [:]
    private var isChecking = false
    private var ended: [UUID: @Sendable (Set<String>) -> Void] = [:]

    /// `secret`: of the codes.
    public init(state: RemoteLoginState, secret: @escaping @Sendable () async -> String?, save: @escaping @Sendable (RemoteLoginState) -> Void) {
        self.state = state
        self.secret = secret
        self.save = save
    }

    public func setAccount(_ account: RemoteAccount) {
        state.account = account
        state.lastStep = 0
        state.known = []
        removeAll()
    }

    public func devices(at now: Date = .now) -> [RemoteDevice] { state.devices.filter { isAlive($0, now) }.sorted { $0.seen > $1.seen } }

    /// `known`: what this browser got when it logged in before.
    public func logIn(user: String, password: String, code: String, known: String?, device: String, at now: Date = .now) async -> Answer {
        let mark = known.map(RemoteSecret.hash).flatMap { state.known.contains($0) ? $0 : nil }
        // Everybody else shares one count: they all come from the same address.
        let key = mark ?? Data()
        if let until = tries[key]?.until, until > now { return .wait(seconds: Int(until.timeIntervalSince(now).rounded(.up))) }
        // One at a time, because each takes a processor for a while.
        guard !isChecking else { return .wait(seconds: 1) }
        isChecking = true
        defer { isChecking = false }
        guard let account = state.account, user.utf8.count <= 200, password.utf8.count <= 1000 else { return refuse(key, now) }
        let isRight = await Task.detached { account.accepts(user: user, password: password) }.value
        guard let codes = await secret().flatMap(OneTimeCode.init(secret:)) else { return refuse(key, now) }
        let step = codes.step(of: code.filter { !$0.isWhitespace }, at: now, after: state.lastStep)
        guard isRight, let step, account == state.account else { return refuse(key, now) }

        tries[key] = nil
        state.lastStep = step
        let token = RemoteSecret.bytes(32).base64URL, mine = mark != nil ? known! : RemoteSecret.bytes(32).base64URL
        if mark == nil { state.known = (state.known + [RemoteSecret.hash(mine)]).suffix(Self.mostKnown) }
        state.devices.removeAll { !isAlive($0, now) }
        state.devices.append(RemoteDevice(id: UUID().uuidString, name: String(device.prefix(60)), since: now, seen: now, token: RemoteSecret.hash(token)))
        save(state)
        return .accepted(session: token, known: mine)
    }

    private func refuse(_ key: Data, _ now: Date) -> Answer {
        var mine = tries[key] ?? Tries()
        if now.timeIntervalSince(mine.last) > 3600 { mine = Tries() }
        mine.count += 1
        mine.last = now
        if mine.count >= Self.freeTries { mine.until = now + min(900, 60 * pow(2, Double(mine.count - Self.freeTries))) }
        tries[key] = mine
        return .refused
    }

    /// The device a session belongs to.
    public func device(session: String?, at now: Date = .now) -> RemoteDevice? {
        guard let session else { return nil }
        let hash = RemoteSecret.hash(session)
        guard let index = state.devices.firstIndex(where: { RemoteSecret.equal($0.token, hash) }), isAlive(state.devices[index], now) else { return nil }
        // Not with every request to the disk.
        if now.timeIntervalSince(state.devices[index].seen) > 60 {
            state.devices[index].seen = now
            save(state)
        }
        return state.devices[index]
    }

    public func remove(_ id: String) {
        state.devices.removeAll { $0.id == id }
        save(state)
        ended.values.forEach { $0([id]) }
    }

    public func removeAll() {
        let ids = Set(state.devices.map(\.id))
        state.devices = []
        save(state)
        ended.values.forEach { $0(ids) }
    }

    /// Told which devices were removed.
    public func onRemove(_ work: @escaping @Sendable (Set<String>) -> Void) { ended[UUID()] = work }

    private func isAlive(_ device: RemoteDevice, _ now: Date) -> Bool {
        now.timeIntervalSince(device.seen) < Self.idle && now.timeIntervalSince(device.since) < Self.longest
    }
}

extension Data {
    var base64URL: String {
        base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
    }
}
