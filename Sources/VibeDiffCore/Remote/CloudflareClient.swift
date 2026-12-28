import Foundation

/// Keeps one name at Cloudflare on the address of this Mac's network, with macOS's own `curl` and a token that the user made for it.
public struct CloudflareClient: Sendable {
    private static let address = "https://api.cloudflare.com/client/v4"
    /// Tells the record that VibeDiff made from those of the user.
    static let mark = "Kept up to date by VibeDiff"

    private let token: String
    private let curl: ReviewTool

    public init(token: String, environment: [String: String] = ProcessInfo.processInfo.environment, executable: URL = URL(fileURLWithPath: "/usr/bin/curl")) {
        self.token = token
        curl = ReviewTool(service: .bitbucket, executable: executable, environment: environment)
    }

    /// Whether the token reaches the domain that `name` belongs to.
    public func check(_ name: String) async throws { _ = try await zone(of: name) }

    /// Sets the record of `name` when it says something else. One that the user made is left alone.
    public func point(_ name: String, to address: String) async throws {
        guard RemoteTunnel.Place.isName(name), Self.isPublic(address) else { throw GitError(message: "\(name) cannot be set to \(address).") }
        let records = "zones/\(try await zone(of: name))/dns_records"
        let found = try await ask("\(records)?name=\(name)&per_page=100", as: [Record].self).filter { ["A", "AAAA", "CNAME"].contains($0.type) }
        let own = found.first { $0.type == "A" && ($0.comment == Self.mark || $0.content == address) }
        guard found.allSatisfy({ $0.id == own?.id }) else {
            throw GitError(message: "Cloudflare already has another record for \(name). Choose another name, or delete that record there.")
        }
        // Proxied, Cloudflare would end the encryption and read along.
        let wanted = Wanted(type: "A", name: name, content: address, ttl: 60, proxied: false, comment: Self.mark)
        guard let own else { return _ = try await ask(records, "POST", wanted, as: Record.self) }
        if own.content == address, own.proxied != true, own.comment == Self.mark { return }
        guard Self.isID(own.id) else { throw Self.unreadable }
        _ = try await ask("\(records)/\(own.id)", "PATCH", wanted, as: Record.self)
    }

    /// The address that the internet sees, from ip.me.
    public func publicAddress() async throws -> String {
        let answer = try? await curl.run(input: nil, secret: "", limit: 1000) { _ in ["--disable", "--silent", "--fail", "--ipv4", "--proto", "=https", "--max-time", "15", "https://ip.me"] }
        let text = String(decoding: answer?.output ?? Data(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard answer?.status == 0, Self.isPublic(text) else { throw GitError(message: "ip.me did not say the address of this network.") }
        return text
    }

    /// An IPv4 address that others can reach: not one of a home, of a provider's inside or of this Mac.
    static func isPublic(_ text: String) -> Bool {
        var address = in_addr()
        guard text.wholeMatch(of: /[0-9]{1,3}(\.[0-9]{1,3}){3}/) != nil, inet_pton(AF_INET, text, &address) == 1 else { return false }
        let bits = UInt32(bigEndian: address.s_addr)
        let others: [(UInt32, UInt32)] = [(0x0000_0000, 8), (0x0A00_0000, 8), (0x6440_0000, 10), (0x7F00_0000, 8), (0xA9FE_0000, 16), (0xAC10_0000, 12), (0xC0A8_0000, 16), (0xE000_0000, 3)]
        return !others.contains { bits >> (32 - $1) == $0 >> (32 - $1) }
    }

    // MARK: Asking

    private static let unreadable = GitError(message: "Cloudflare gave an answer that VibeDiff cannot read.")

    /// Ids become part of a path.
    private static func isID(_ text: String) -> Bool { text.wholeMatch(of: /[A-Za-z0-9]{1,64}/) != nil }

    private func zone(of name: String) async throws -> String {
        guard RemoteTunnel.Place.isName(name) else { throw GitError(message: "Fill in the address first.") }
        let zones = try await ask("zones?per_page=50", as: [Zone].self).filter { name == $0.name || name.hasSuffix("." + $0.name) }
        guard let zone = zones.max(by: { $0.name.count < $1.name.count }) else {
            throw GitError(message: "This token does not reach the domain of \(name). It needs the permission to edit DNS there.")
        }
        guard Self.isID(zone.id) else { throw Self.unreadable }
        return zone.id
    }

    private func ask<T: Decodable>(_ path: String, _ method: String = "GET", _ body: Wanted? = nil, as type: T.Type) async throws -> T {
        // It is written into a line of curl's settings.
        guard BitbucketClient.isToken(token) else { throw GitError(message: "The token for Cloudflare is missing.") }
        let input = try body.map { try JSONEncoder().encode($0) }
        let answer: (output: Data, status: Int32?, errors: String)
        do {
            answer = try await curl.run(input: input, secret: "header = \"Authorization: Bearer \(token)\"\n", limit: 5_000_000) { file in
                // Without the user's .curlrc and without --location the token goes to no other host.
                ["--disable", "--silent", "--show-error", "--globoff", "--proto", "=https", "--max-time", "30", "--config", "-", "--request", method]
                    + (file.map { ["--header", "Content-Type: application/json", "--data-binary", "@\($0.path)"] } ?? []) + ["\(Self.address)/\(path)"]
            }
        } catch is ReviewProblem { throw GitError(message: "Cloudflare cannot be reached.") }
        guard answer.status == 0 else { throw GitError(message: "Cloudflare cannot be reached.") }
        guard let read = try? JSONDecoder().decode(Answer<T>.self, from: answer.output) else { throw Self.unreadable }
        if let result = read.result, read.success { return result }
        throw GitError(message: "Cloudflare refused: \(read.errors?.first?.message ?? "no reason given")")
    }

    private struct Answer<T: Decodable>: Decodable {
        struct Reason: Decodable { var message: String }
        var success: Bool
        var errors: [Reason]?
        var result: T?
    }

    private struct Zone: Decodable { var id: String, name: String }
    private struct Record: Decodable { var id: String, type: String, content: String?, proxied: Bool?, comment: String? }
    private struct Wanted: Encodable { var type: String, name: String, content: String, ttl: Int, proxied: Bool, comment: String }
}

/// The address of this Mac in the network at home, which the router has to know.
public enum HomeAddress {
    public static func current() -> String? {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return nil }
        defer { freeifaddrs(first) }
        var found: [(name: String, address: String)] = []
        for entry in sequence(first: first, next: { $0?.pointee.ifa_next }) {
            guard let entry = entry?.pointee, entry.ifa_flags & UInt32(IFF_UP) != 0, let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: entry.ifa_name)
            var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard name.hasPrefix("en"), getnameinfo(address, socklen_t(address.pointee.sa_len), &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            found.append((name, String(decoding: text.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)))
        }
        return found.filter { !$0.address.hasPrefix("169.254.") }.min { $0.name.localizedStandardCompare($1.name) == .orderedAscending }?.address
    }
}
