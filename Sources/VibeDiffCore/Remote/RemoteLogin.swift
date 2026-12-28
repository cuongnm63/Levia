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

/// What is left of a PIN: of so few digits only the tries that are counted protect it.
struct RemotePIN: Codable, Equatable, Sendable {
    let salt: Data, hash: Data, rounds: Int

    init(_ digits: String, rounds: Int = 600_000) {
        self.rounds = rounds
        salt = RemoteSecret.bytes(16)
        hash = Self.derive(digits, salt: salt, rounds: rounds)
    }

    func accepts(_ digits: String) -> Bool { RemoteSecret.equal(Self.derive(digits, salt: salt, rounds: rounds), hash) }

    private static func derive(_ digits: String, salt: Data, rounds: Int) -> Data {
        let digits = Array(digits.utf8)
        var key = [UInt8](repeating: 0, count: 32)
        let status = digits.withUnsafeBytes { digits in
            salt.withUnsafeBytes { salt in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), digits.bindMemory(to: CChar.self).baseAddress, digits.count,
                                     salt.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                     CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(rounds), &key, key.count)
            }
        }
        precondition(status == kCCSuccess)
        return Data(key)
    }
}

/// A phone, or another browser, that was paired with this Mac.
public struct RemoteDevice: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    /// Such as "Safari on iPhone".
    public let name: String
    public let since: Date
    public internal(set) var seen: Date
    /// The public half of its key, uncompressed; the other half cannot leave the browser.
    let key: Data
    /// Set when it wants to hear of Claude while its page is closed.
    public internal(set) var push: PushSubscription?
}

/// What has to outlive the app; none of it lets anybody in.
public struct RemoteLoginState: Codable, Equatable, Sendable {
    public internal(set) var devices: [RemoteDevice] = []
    var pin: RemotePIN?
    public var hasPIN: Bool { pin != nil }

    public init() {}
}

/// Pairs phones with this Mac and knows them again by their keys.
public actor RemoteLogin {
    public enum Answer: Equatable, Sendable {
        case accepted(session: String)
        /// Not paired, or removed.
        case unknown
        /// Of a signature that is too old, for example.
        case refused
        case needsPIN(isWrong: Bool)
        case wait(seconds: Int)
    }

    /// A phone that wants in, for the user to compare with what its screen says.
    public struct Request: Equatable, Sendable {
        public let id: String, name: String, number: String
    }

    public enum Pairing: Equatable, Sendable { case waiting, accepted, refused }

    static let pairingTime: TimeInterval = 600, challengeTime: TimeInterval = 60, wrongCodes = 10, freeTries = 5
    /// With a PIN a phone may be away this long before it is asked for again.
    public static let idleWithPIN: TimeInterval = 900
    static let idle: TimeInterval = 86400

    private struct Tries { var count = 0, until = Date.distantPast, last = Date.distantPast }
    private struct Open { var code: String, until: Date, wrong = 0, request: Request?, key = Data(), result = Pairing.waiting }
    private struct Session { let device: String; var seen: Date }

    public private(set) var state: RemoteLoginState
    private let save: @Sendable (RemoteLoginState) -> Void
    private var open: Open?
    private var tries: [String: Tries] = [:]
    /// By their hashes; they end with the app.
    private var sessions: [Data: Session] = [:]
    private let challengeKey = SymmetricKey(size: .bits256)
    private var used: [Data: Date] = [:]
    private var onRequest: @Sendable (Request) -> Void = { _ in }
    private var onEnd: @Sendable (Set<String>) -> Void = { _ in }

    public init(state: RemoteLoginState, save: @escaping @Sendable (RemoteLoginState) -> Void) {
        self.state = state
        self.save = save
    }

    /// `request`: a phone sent the right code. `end`: these may no longer be connected.
    public func observe(request: @escaping @Sendable (Request) -> Void, end: @escaping @Sendable (Set<String>) -> Void) {
        onRequest = request
        onEnd = end
    }

    // MARK: Pairing

    /// Without letters and digits that look alike.
    private static let letters = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")

    /// The code for one phone. An earlier one is worth nothing from now on.
    public func startPairing(at now: Date = .now) -> String {
        let code = String(RemoteSecret.bytes(8).map { Self.letters[Int($0) % Self.letters.count] })
        open = Open(code: code, until: now + Self.pairingTime, request: nil)
        return code
    }

    public func stopPairing() { open = nil }

    /// Whether a code would be taken now.
    public func isPairing(at now: Date = .now) -> Bool { open.map { $0.until > now && $0.request == nil } ?? false }

    /// nil when the code is wrong or the key is none.
    public func pair(code: String, key: Data, name: String, at now: Date = .now) -> Request? {
        guard isPairing(at: now), var mine = open else { return nil }
        let typed = code.uppercased().filter { $0.isLetter || $0.isNumber }
        guard RemoteSecret.equal(Data(typed.utf8), Data(mine.code.utf8)) else {
            mine.wrong += 1
            open = mine.wrong < Self.wrongCodes ? mine : nil
            return nil
        }
        guard (try? P256.Signing.PublicKey(x963Representation: key)) != nil else { return nil }
        let number = SHA256.hash(data: key).prefix(4).reduce(0) { $0 << 8 | Int($1) } % 10_000
        let request = Request(id: RemoteSecret.bytes(16).base64URL, name: String(name.prefix(60)), number: String(format: "%04d", number))
        mine.request = request
        mine.key = key
        open = mine
        onRequest(request)
        return request
    }

    /// The user's answer on the Mac.
    public func answer(_ id: String, isAllowed: Bool, at now: Date = .now) {
        guard var mine = open, mine.request?.id == id, mine.result == .waiting else { return }
        mine.result = isAllowed ? .accepted : .refused
        open = mine
        guard isAllowed else { return }
        state.devices.append(RemoteDevice(id: id, name: mine.request?.name ?? "", since: now, seen: now, key: mine.key))
        save(state)
    }

    public func pairing(_ id: String) -> Pairing {
        if state.devices.contains(where: { $0.id == id }) { return .accepted }
        return open?.request?.id == id ? open?.result ?? .refused : .refused
    }

    // MARK: Logging in

    /// Says itself when it was made, so that nothing has to be kept for those who only ask.
    public func challenge(at now: Date = .now) -> String {
        let text = "\(Int(now.timeIntervalSince1970)).\(RemoteSecret.bytes(16).base64URL)"
        return text + "." + mark(of: text)
    }

    private func mark(of text: String) -> String { Data(HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: challengeKey)).base64URL }

    private func isFresh(_ challenge: String, _ now: Date) -> Bool {
        let parts = challenge.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, let made = Int(parts[0]), RemoteSecret.equal(Data(mark(of: parts[0] + "." + parts[1]).utf8), Data(parts[2].utf8)) else { return false }
        return abs(now.timeIntervalSince1970 - Double(made)) <= Self.challengeTime
    }

    /// What a phone signs.
    static func text(_ challenge: String, host: String) -> Data { Data("VibeDiff login\n\(host)\n\(challenge)".utf8) }

    public func logIn(device id: String, challenge: String, signature: Data, pin: String?, host: String, at now: Date = .now) async -> Answer {
        guard let device = state.devices.first(where: { $0.id == id }) else { return .unknown }
        used = used.filter { $0.value > now }
        guard isFresh(challenge, now), used[RemoteSecret.hash(challenge)] == nil,
              let key = try? P256.Signing.PublicKey(x963Representation: device.key), let signature = try? P256.Signing.ECDSASignature(rawRepresentation: signature),
              key.isValidSignature(signature, for: Self.text(challenge, host: host)) else { return .refused }
        used[RemoteSecret.hash(challenge)] = now + 2 * Self.challengeTime

        if let wanted = state.pin {
            // Only a paired phone gets here, so nobody else can use up its tries.
            if let until = tries[id]?.until, until > now { return .wait(seconds: Int(until.timeIntervalSince(now).rounded(.up))) }
            guard let pin, !pin.isEmpty else { return .needsPIN(isWrong: false) }
            // Counted before the check, which takes a while: many at once would all be free.
            count(id, now)
            let isRight = await Task.detached { pin.utf8.count <= 20 && wanted.accepts(pin) }.value
            guard isRight, state.pin == wanted else { return .needsPIN(isWrong: true) }
            tries[id] = nil
        }
        guard let index = state.devices.firstIndex(where: { $0.id == id }) else { return .unknown }
        state.devices[index].seen = now
        save(state)
        let token = RemoteSecret.bytes(32).base64URL
        sessions = sessions.filter { isAlive($0.value, now) }
        sessions[RemoteSecret.hash(token)] = Session(device: id, seen: now)
        return .accepted(session: token)
    }

    private func count(_ id: String, _ now: Date) {
        var mine = tries[id] ?? Tries()
        if now.timeIntervalSince(mine.last) > 86400 { mine = Tries() }
        mine.count += 1
        mine.last = now
        if mine.count >= Self.freeTries { mine.until = now + min(3600, 60 * pow(2, Double(mine.count - Self.freeTries))) }
        tries[id] = mine
    }

    /// The device a session belongs to.
    public func device(session: String?, at now: Date = .now) -> RemoteDevice? {
        guard let hash = session.map(RemoteSecret.hash), let mine = sessions[hash], isAlive(mine, now), let index = state.devices.firstIndex(where: { $0.id == mine.device }) else { return nil }
        sessions[hash]?.seen = now
        // Not with every request to the disk.
        if now.timeIntervalSince(state.devices[index].seen) > 300 {
            state.devices[index].seen = now
            save(state)
        }
        return state.devices[index]
    }

    private func isAlive(_ session: Session, _ now: Date) -> Bool { now.timeIntervalSince(session.seen) < (state.pin == nil ? Self.idle : Self.idleWithPIN) }

    // MARK: What the user changes on the Mac

    public func devices() -> [RemoteDevice] { state.devices.sorted { $0.seen > $1.seen } }

    public static func isPIN(_ text: String) -> Bool { text.count == 6 && text.allSatisfy { $0.isASCII && $0.isNumber } }

    /// nil for none. Every phone that is in has to log in again.
    public func setPIN(_ digits: String?) async {
        state.pin = if let digits { await Task.detached { RemotePIN(digits) }.value } else { nil }
        tries = [:]
        sessions = [:]
        save(state)
        onEnd(Set(state.devices.map(\.id)))
    }

    /// What a phone asks for itself; nil for no more messages.
    public func setPush(_ push: PushSubscription?, of id: String) {
        guard let index = state.devices.firstIndex(where: { $0.id == id }), state.devices[index].push != push else { return }
        state.devices[index].push = push
        save(state)
    }

    public func remove(_ id: String) {
        state.devices.removeAll { $0.id == id }
        sessions = sessions.filter { $0.value.device != id }
        tries[id] = nil
        save(state)
        onEnd([id])
    }
}

extension Data {
    var base64URL: String { base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "") }
}
