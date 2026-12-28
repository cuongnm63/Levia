import Foundation

/// The way from a phone to this Mac: Tailscale, a tunnel of Cloudflare, or a server of the user's with `ssh`, which lets it listen for us, and Caddy, which has the certificate.
@MainActor public final class RemoteTunnel {
    public struct Place: Equatable, Sendable {
        /// What the browser opens.
        public let domain: String
        public let server: String
        public let port: Int

        /// `server` is a name or an address, with a colon and a port when `sshd` does not listen on 22.
        public init?(domain: String, server: String) {
            let domain = domain.trimmingCharacters(in: .whitespaces).lowercased(), server = server.trimmingCharacters(in: .whitespaces)
            guard Self.isName(domain),
                  let parts = server.wholeMatch(of: /([A-Za-z0-9][A-Za-z0-9.-]{0,252})(?::([0-9]{1,5}))?/) else { return nil }
            let port = parts.2.map { Int($0) ?? 0 } ?? 22
            guard (1...65535).contains(port) else { return nil }
            self.domain = domain
            self.server = String(parts.1)
            self.port = port
        }

        /// It becomes part of an address and of Caddy's settings.
        public static func isName(_ text: String) -> Bool { text.wholeMatch(of: /([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z][a-z0-9-]{0,61}[a-z0-9]/) != nil }
    }

    public enum Way: Equatable, Sendable { case tailscale, cloudflare(domain: String), server(Place) }

    public enum State: Equatable, Sendable {
        case off, connecting, connected
        /// It goes on trying.
        case failed(String)
    }

    /// The name it logs in with; `setUp` makes it.
    static let user = "vibediff"
    /// Where the server listens for us, on its own loopback only.
    static let farPort = 8443
    /// Where the page is, if nothing else is there. The user writes it down at Cloudflare: never change it.
    public static let pagePort: UInt16 = 47820
    public static let pageAddress = "http://127.0.0.1:\(pagePort)"

    public private(set) var state = State.off { didSet { if state != oldValue { onChange() } } }
    public var onChange: () -> Void = {}

    /// The name that the phone opens, as soon as it is known.
    public private(set) var host: String? { didSet { if host != oldValue { onChange() } } }

    private let folder: URL
    private let findTailscale: () async -> URL?
    private var way: Way?
    private var failures = 0
    /// Whether this Mac answers there; replaced in tests.
    var reaches: (_ host: String, _ mark: String) async -> Bool = RemoteTunnel.answers
    /// What lets `cloudflared` be the end of the user's tunnel.
    public var cloudflareToken: () async -> String? = { nil }
    var findCloudflared: () async -> URL? = RemoteTunnel.cloudflared
    private var webPort: UInt16 = 0
    private var workers: [Worker] = []
    private var watch: Task<Void, Never>?
    /// What only this run of the app answers.
    public let mark = RemoteSecret.bytes(16).base64URL

    /// `folder`: for the key, the certificates and Caddy's settings.
    public init(folder: URL, findTailscale: @escaping () async -> URL? = RemoteTunnel.tailscale) {
        self.folder = folder
        self.findTailscale = findTailscale
    }

    private var key: URL { folder.appending(path: "id_ed25519") }

    private func makeFolder() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }

    /// The key that the server has to know; made the first time.
    public func publicKey() async throws -> String {
        try makeFolder()
        if !FileManager.default.fileExists(atPath: key.path) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
            process.arguments = ["-q", "-t", "ed25519", "-N", "", "-C", "vibediff", "-f", key.path]
            let (_, status, errors) = try await Self.output(of: process)
            guard status == 0 else { throw GitError(message: "The key for the server could not be made. \(errors)") }
        }
        return try String(contentsOf: key.appendingPathExtension("pub"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// To run once on the server as root. The key may do nothing there but listen on one port of the loopback.
    public static func setUp(publicKey: String) -> String {
        """
        set -e
        if ! systemctl is-active --quiet vibediff-remote.socket && ss -Hltn 'sport = :443' | grep -q .; then
        echo "Something else on this server uses port 443 already. Nothing was changed."
        exit 1
        fi
        id \(user) >/dev/null 2>&1 || useradd --system --create-home --shell /usr/sbin/nologin \(user)
        usermod -p '*' \(user)
        install -d -m 700 -o \(user) -g \(user) ~\(user)/.ssh
        cat > ~\(user)/.ssh/authorized_keys <<'END'
        restrict,port-forwarding,permitlisten="127.0.0.1:\(farPort)",permitopen="127.0.0.1:1" \(publicKey)
        END
        chown \(user):\(user) ~\(user)/.ssh/authorized_keys
        chmod 600 ~\(user)/.ssh/authorized_keys
        cat > /etc/systemd/system/vibediff-remote.socket <<'END'
        [Socket]
        ListenStream=443
        [Install]
        WantedBy=sockets.target
        END
        cat > /etc/systemd/system/vibediff-remote.service <<END
        [Service]
        ExecStart=$(ls /usr/lib/systemd/systemd-socket-proxyd /lib/systemd/systemd-socket-proxyd 2>/dev/null | head -n 1) 127.0.0.1:\(farPort)
        DynamicUser=yes
        END
        if [ -d /etc/ssh/sshd_config.d ]; then
        printf 'Match User \(user)\\n  ClientAliveInterval 15\\n  ClientAliveCountMax 3\\n' > /etc/ssh/sshd_config.d/vibediff.conf
        systemctl reload ssh 2>/dev/null || systemctl reload sshd
        fi
        systemctl daemon-reload
        systemctl enable --now vibediff-remote.socket
        if command -v ufw >/dev/null; then ufw allow 443/tcp; fi
        echo "Done. Go back to VibeDiff."
        """
    }

    static func sshArguments(_ place: Place, key: String, knownHosts: String, to port: UInt16) -> [String] {
        // None of the user's own settings and keys: the agent may want a finger on the Mac.
        ["-F", "/dev/null", "-N", "-T", "-i", key, "-p", String(place.port),
         "-o", "IdentitiesOnly=yes", "-o", "IdentityAgent=none", "-o", "BatchMode=yes", "-o", "UserKnownHostsFile=\(knownHosts.sshQuoted)",
         "-o", "StrictHostKeyChecking=accept-new", "-o", "ExitOnForwardFailure=yes", "-o", "ConnectTimeout=15",
         "-o", "ServerAliveInterval=15", "-o", "ServerAliveCountMax=3",
         "-R", "127.0.0.1:\(farPort):127.0.0.1:\(port)", "--", "\(user)@\(place.server)"]
    }

    static func caddyfile(_ place: Place, storage: String, tlsPort: UInt16, webPort: UInt16) -> String {
        """
        {
        	admin off
        	persist_config off
        	auto_https disable_redirects
        	https_port \(tlsPort)
        	storage file_system "\(storage)"
        	servers {
        		protocols h1 h2
        	}
        }
        \(place.domain) {
        	bind 127.0.0.1
        	tls {
        		issuer acme {
        			disable_http_challenge
        		}
        	}
        	reverse_proxy 127.0.0.1:\(webPort)
        }

        """
    }

    public func start(_ way: Way, webPort: UInt16) {
        stop()
        self.way = way
        self.webPort = webPort
        failures = 0
        state = .connecting
        watch = Task { [weak self] in
            switch way {
            case .tailscale: await self?.runTailscale()
            case .cloudflare(let domain): await self?.runCloudflare(domain)
            case .server(let place): await self?.run(place)
            }
        }
    }

    /// At once, when the Mac woke up or the network changed.
    public func startAgain() {
        if let way, state != .off { start(way, webPort: webPort) }
    }

    public func stop() {
        watch?.cancel()
        watch = nil
        stopWorkers()
        way = nil
        host = nil
        state = .off
    }

    private func stopWorkers() {
        workers.forEach { $0.stop() }
        workers = []
    }

    private func run(_ place: Place) async {
        let environment = await LoginEnvironmentCache.environment()
        guard !Task.isCancelled else { return }
        guard let caddy = LoginEnvironment.executable(named: "caddy", path: (environment["PATH"] ?? "") + ":/opt/homebrew/bin:/usr/local/bin") else {
            LoginEnvironmentCache.forget()
            return state = .failed("Caddy is missing. Install it with \u{201C}brew install caddy\u{201D}, then turn this on again.")
        }
        do {
            _ = try await publicKey()
            let tlsPort = try Self.freePort(), settings = folder.appending(path: "Caddyfile")
            try Self.caddyfile(place, storage: folder.appending(path: "certificates").path, tlsPort: tlsPort, webPort: webPort).write(to: settings, atomically: true, encoding: .utf8)
            guard !Task.isCancelled else { return }
            endThoseLeft()
            workers = [
                Worker(caddy, ["run", "--config", settings.path, "--adapter", "caddyfile"], environment, name: "Caddy"),
                Worker(URL(fileURLWithPath: "/usr/bin/ssh"), Self.sshArguments(place, key: key.path, knownHosts: folder.appending(path: "known_hosts").path, to: tlsPort), environment, name: "The connection to the server"),
            ]
            workers.forEach { $0.start() }
            host = place.domain
        } catch {
            return state = .failed((error as? GitError)?.message ?? error.localizedDescription)
        }
        while !Task.isCancelled { await check(place.domain, "Check that the name points to the server and that port 443 is open there.") }
    }

    /// The whole way, as a browser would go it: nothing else tells whether all of it works.
    private func check(_ host: String, _ advice: String) async {
        keepProcesses()
        let answers = await reaches(host, mark)
        guard !Task.isCancelled else { return }
        keepProcesses()
        if answers { (state, failures) = (.connected, 0) } else {
            failures += 1
            // The certificate takes a moment the first time.
            if failures > 4 || workers.contains(where: { $0.problem != nil }) {
                state = .failed(workers.compactMap(\.problem).first ?? "\(host) does not lead to this Mac yet. \(advice)")
            }
        }
        try? await Task.sleep(for: .seconds(answers ? 120 : 5))
    }

    // MARK: Cloudflare

    private static func cloudflared() async -> URL? {
        LoginEnvironment.executable(named: "cloudflared", path: (await LoginEnvironmentCache.environment()["PATH"] ?? "") + ":/opt/homebrew/bin:/usr/local/bin")
    }

    /// The token in what the user copied, which can be the whole command that Cloudflare shows.
    public static func tunnelToken(in text: String) -> String? {
        struct Token: Decodable { var a: String, t: String, s: String }
        return text.matches(of: /eyJ[A-Za-z0-9+\/=]{20,1900}/).lazy.map { String($0.output) }.last {
            Data(base64Encoded: $0).flatMap { try? JSONDecoder().decode(Token.self, from: $0) } != nil
        }
    }

    /// The file is only there so that `endThoseLeft` knows it is ours.
    static func cloudflareArguments(folder: URL) -> [String] {
        ["tunnel", "--no-autoupdate", "--loglevel", "error", "--pidfile", folder.appending(path: "cloudflared.pid").path, "run"]
    }

    private func runCloudflare(_ domain: String) async {
        let program = await findCloudflared(), token = await cloudflareToken()
        guard !Task.isCancelled else { return }
        guard let program else {
            LoginEnvironmentCache.forget()
            return state = .failed("cloudflared is missing. Install it with \u{201C}brew install cloudflared\u{201D}, then turn this on again.")
        }
        guard let token else { return state = .failed("Set the token of the tunnel first.") }
        guard webPort == Self.pagePort else { return state = .failed("Another program uses port \(Self.pagePort) of this Mac, where the tunnel leads. End it, then turn this on again.") }
        do { try makeFolder() } catch { return state = .failed(error.localizedDescription) }
        endThoseLeft()
        // A home of its own: settings of the user's other tunnels do not count here. The token is no argument, which every program could read.
        let environment = ["PATH": "/usr/bin:/bin", "HOME": folder.path, "TUNNEL_TOKEN": token]
        workers = [Worker(program, Self.cloudflareArguments(folder: folder), environment, name: "cloudflared")]
        workers.forEach { $0.start() }
        host = domain
        while !Task.isCancelled { await check(domain, "Check that the tunnel at Cloudflare has a route from this name to \(Self.pageAddress).") }
    }

    // MARK: Tailscale

    /// Its app if it is there: the program of Homebrew talks only to a service of its own.
    public static func tailscale() async -> URL? {
        for folder in ["/Applications", URL.homeDirectory.appending(path: "Applications").path] {
            let app = URL(fileURLWithPath: folder).appending(path: "Tailscale.app/Contents/MacOS/Tailscale")
            if LoginEnvironment.isExecutableFile(app.path) { return app }
        }
        return LoginEnvironment.executable(named: "tailscale", path: (await LoginEnvironmentCache.environment()["PATH"] ?? "") + ":/opt/homebrew/bin:/usr/local/bin")
    }

    /// In the foreground, so that it ends with us. Never `funnel`, which would open it to everybody.
    static func serveArguments(webPort: UInt16) -> [String] { ["serve", "--https=443", "http://127.0.0.1:\(webPort)"] }

    /// The name of this Mac in the user's own network, from `tailscale status --json`.
    static func tailnetHost(_ status: Data) throws -> String {
        struct Status: Decodable {
            struct Node: Decodable { var DNSName: String? }
            var BackendState: String
            var CertDomains: [String]?
            var `Self`: Node?
        }
        guard let status = try? JSONDecoder().decode(Status.self, from: status) else { throw GitError(message: "Tailscale does not answer. Open it on this Mac.") }
        switch status.BackendState {
        case "Running": break
        case "NeedsLogin": throw GitError(message: "Log in to Tailscale on this Mac.")
        case "NeedsMachineAuth": throw GitError(message: "Allow this Mac on the Machines page of Tailscale.")
        case "Stopped": throw GitError(message: "Tailscale is off on this Mac. Connect it in its menu.")
        default: throw GitError(message: "Tailscale is still starting.")
        }
        let name = (status.`Self`?.DNSName ?? "").lowercased(), host = name.hasSuffix(".") ? String(name.dropLast()) : name
        guard Place.isName(host), status.CertDomains?.contains(where: { $0.lowercased() == host }) == true else {
            throw GitError(message: "Turn on MagicDNS and HTTPS Certificates on the DNS page of Tailscale.")
        }
        return host
    }

    private func runTailscale() async {
        endThoseLeft()
        var environment = ProcessInfo.processInfo.environment
        // Its app would open a window otherwise.
        environment["TAILSCALE_BE_CLI"] = "1"
        while !Task.isCancelled {
            do {
                guard let program = await findTailscale() else { throw GitError(message: "Tailscale is missing on this Mac. Install it, open it and log in.") }
                let process = Process()
                process.executableURL = program
                process.arguments = ["status", "--json", "--peers=false"]
                process.environment = environment
                let name = try Self.tailnetHost(Data(try await Self.output(of: process).0.utf8))
                guard !Task.isCancelled else { return }
                if host != name || workers.isEmpty {
                    stopWorkers()
                    (host, failures, state) = (name, 0, .connecting)
                    workers = [Worker(program, Self.serveArguments(webPort: webPort), environment, name: "Tailscale")]
                    workers.forEach { $0.start() }
                }
                await check(name, "The certificate can take some minutes the first time.")
            } catch {
                guard !Task.isCancelled else { return }
                stopWorkers()
                host = nil
                state = .failed((error as? GitError)?.message ?? error.localizedDescription)
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private static func answers(_ domain: String, mark: String) async -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        process.arguments = ["--silent", "--fail", "--max-time", "10", "--proto", "=https", "https://\(domain)/api/mark"]
        guard let (output, status, _) = try? await output(of: process) else { return false }
        return status == 0 && output == mark
    }

    private static func output(of process: Process) async throws -> (String, Int32, String) {
        let output = Pipe.closedOnExec(), errors = Pipe.closedOnExec()
        process.standardOutput = output
        process.standardError = errors
        process.standardInput = FileHandle.nullDevice
        return try await Task.detached {
            try process.run()
            // Both are short: neither fills its pipe while the other one is read.
            let text = output.fileHandleForReading.readDataToEndOfFile(), problem = errors.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return (String(decoding: text, as: UTF8.self), process.terminationStatus, String(decoding: problem, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        }.value
    }

    private static func freePort() throws -> UInt16 {
        let socket = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(socket) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let isBound = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(socket, $0, size) == 0 && getsockname(socket, $0, &size) == 0 }
        }
        guard isBound else { throw GitError(message: "No port is free.") }
        return UInt16(bigEndian: address.sin_port)
    }

    // MARK: Processes that outlived a crash

    private var processList: URL { folder.appending(path: "processes") }

    private func keepProcesses() {
        try? makeFolder()
        try? workers.compactMap(\.pid).map(String.init).joined(separator: "\n").write(to: processList, atomically: true, encoding: .utf8)
    }

    /// They would hold the port. Only those that are ours: the numbers may belong to others by now.
    private func endThoseLeft() {
        for text in ((try? String(contentsOf: processList, encoding: .utf8)) ?? "").split(separator: "\n") {
            guard let pid = pid_t(text), pid > 1, let arguments = LiveProcesses.arguments(of: pid),
                  arguments.contains(where: { $0.contains(folder.path) }) || arguments.suffix(3).starts(with: Self.serveArguments(webPort: 0).prefix(2)) else { continue }
            kill(pid, SIGTERM)
        }
        try? FileManager.default.removeItem(at: processList)
    }

    /// One process, started again when it ends.
    @MainActor private final class Worker {
        private let executable: URL, arguments: [String], environment: [String: String], name: String
        private var process: Process?
        private var isStopped = false
        private var delay: TimeInterval = 2
        private var startedAt = Date.now
        /// Why it is not running now.
        private(set) var problem: String?
        var pid: pid_t? { process.flatMap { $0.isRunning ? $0.processIdentifier : nil } }

        init(_ executable: URL, _ arguments: [String], _ environment: [String: String], name: String) {
            (self.executable, self.arguments, self.environment, self.name) = (executable, arguments, environment, name)
        }

        func start() {
            guard !isStopped else { return }
            let process = Process(), errors = Pipe.closedOnExec(), tail = Tail()
            process.executableURL = executable
            process.arguments = arguments
            process.environment = environment
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = errors
            errors.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty { handle.readabilityHandler = nil } else { tail.add(data) }
            }
            process.terminationHandler = { [weak self] _ in Task { @MainActor in self?.ended(tail.lastLine) } }
            startedAt = .now
            do {
                try process.run()
                self.process = process
            } catch { ended(error.localizedDescription) }
        }

        private func ended(_ reason: String) {
            process = nil
            guard !isStopped else { return }
            if Date.now.timeIntervalSince(startedAt) > 60 { delay = 2 }
            problem = "\(name) ended\(reason.isEmpty ? "." : ": \(reason)")"
            Task { [delay] in
                try? await Task.sleep(for: .seconds(delay))
                start()
                // Its problem is over when it stays.
                try? await Task.sleep(for: .seconds(5))
                if pid != nil { problem = nil }
            }
            delay = min(60, delay * 2)
        }

        func stop() {
            isStopped = true
            process?.terminate()
        }
    }

    private final class Tail: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()

        func add(_ more: Data) { lock.withLock { data = Data((data + more).suffix(4096)) } }

        var lastLine: String {
            let text = lock.withLock { String(decoding: data, as: UTF8.self) }
            let lines = text.split(whereSeparator: \.isNewline)
            // Tailscale and cloudflared say how they are used after the reason.
            return String((lines.last { $0.hasPrefix("error:") } ?? lines.last { !$0.hasPrefix("See '") } ?? "").prefix(300))
        }
    }
}

private extension String {
    /// `ssh -o` splits its value at spaces.
    var sshQuoted: String { "\"\(self)\"" }
}
