import CryptoKit
import Foundation

public struct WebRequest: Equatable, Sendable {
    public let method: String
    /// Without what follows a question mark.
    public let path: String
    /// What follows it.
    let query: String
    /// By lower case names; of several with one name the last counts.
    public let headers: [String: String]
    public internal(set) var body = Data()

    static let longestHead = 16_384

    /// nil when it is not a request this server takes.
    init?(head: Data) {
        let lines = String(decoding: head, as: UTF8.self).components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ", omittingEmptySubsequences: false)
        guard first.count == 3, first[2] == "HTTP/1.1", first[1].hasPrefix("/") else { return nil }
        method = String(first[0])
        path = String(first[1].prefix { $0 != "?" })
        query = String(first[1].dropFirst(path.count + 1))
        var headers: [String: String] = [:]
        for line in lines.dropFirst() where !line.isEmpty {
            guard let colon = line.firstIndex(of: ":"), colon != line.startIndex, !line[..<colon].contains(where: \.isWhitespace) else { return nil }
            let name = line[..<colon].lowercased(), value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            // Two readers that take different ones could be told different things.
            if ["host", "content-length"].contains(name), headers[name] != nil { return nil }
            headers[name] = headers[name].map { name == "cookie" ? $0 + "; " + value : value } ?? value
        }
        self.headers = headers
    }

    /// nil for a body of unknown length, which no browser sends here.
    var bodyLength: Int? {
        guard headers["transfer-encoding"] == nil else { return nil }
        guard let text = headers["content-length"] else { return 0 }
        return text.allSatisfy { $0.isASCII && $0.isNumber } ? Int(text) : nil
    }

    public func cookie(_ name: String) -> String? {
        for part in (headers["cookie"] ?? "").split(separator: ";") {
            let pair = part.trimmingCharacters(in: .whitespaces).split(separator: "=", maxSplits: 1)
            if pair.count == 2, pair[0] == name { return String(pair[1]) }
        }
        return nil
    }

    public func parameter(_ name: String) -> String? {
        URLComponents(string: "?" + query)?.queryItems?.first { $0.name == name }?.value
    }

    var webSocketKey: String? {
        guard method == "GET", headers["upgrade"]?.lowercased() == "websocket", headers["sec-websocket-version"] == "13" else { return nil }
        return headers["sec-websocket-key"]
    }

    /// Whether the messages of the socket may be packed (RFC 7692). An offer that asks for a smaller window is passed over.
    var packsMessages: Bool {
        (headers["sec-websocket-extensions"] ?? "").split(separator: ",").contains { offer in
            let words = offer.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            return words.first == "permessage-deflate" && words.dropFirst().allSatisfy {
                ["server_no_context_takeover", "client_no_context_takeover", "client_max_window_bits"].contains($0) || $0.hasPrefix("client_max_window_bits=")
            }
        }
    }

    var takesGzip: Bool {
        (headers["accept-encoding"] ?? "").lowercased().split(separator: ",").contains { $0.trimmingCharacters(in: .whitespaces).wholeMatch(of: /gzip(\s*;\s*q=(1(\.0*)?|0\.\d*[1-9]\d*))?/) != nil }
    }
}

public struct WebResponse: Sendable {
    public var status: Int
    public var headers: [(String, String)]
    public var body: Data

    public init(_ status: Int = 200, type: String = "text/plain; charset=utf-8", _ body: Data = Data(), headers: [(String, String)] = []) {
        self.status = status
        self.body = body
        self.headers = [("Content-Type", type)] + headers
    }

    public static func json(_ value: JSONValue, status: Int = 200, headers: [(String, String)] = []) -> WebResponse {
        WebResponse(status, type: "application/json", (try? JSONEncoder().encode(value)) ?? Data(), headers: headers)
    }

    private static let names = [101: "Switching Protocols", 200: "OK", 202: "Accepted", 204: "No Content", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden", 404: "Not Found",
                                405: "Method Not Allowed", 413: "Content Too Large", 421: "Misdirected Request", 429: "Too Many Requests", 503: "Service Unavailable"]

    /// Nothing from elsewhere may run, and the page may not be shown within another.
    private static let guards = [
        ("Content-Security-Policy", "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' data:; font-src 'self'; connect-src 'self'; manifest-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"),
        ("X-Content-Type-Options", "nosniff"), ("Referrer-Policy", "no-referrer"), ("X-Frame-Options", "DENY"),
        ("Cross-Origin-Opener-Policy", "same-origin"), ("Cross-Origin-Resource-Policy", "same-origin"), ("Cache-Control", "no-store, no-transform"),
    ]

    /// Text gets much smaller; a picture is packed already.
    func packed(for request: WebRequest) -> WebResponse {
        let type = headers.first { $0.0 == "Content-Type" }?.1 ?? ""
        guard body.count >= Deflate.least, type.hasPrefix("text/") || type.hasPrefix("application/") else { return self }
        var packed = self
        packed.headers.append(("Vary", "Accept-Encoding"))
        guard request.takesGzip, let small = Deflate.gzip(body), small.count < body.count else { return packed }
        packed.body = small
        packed.headers.append(("Content-Encoding", "gzip"))
        return packed
    }

    func data(closes: Bool) -> Data {
        var head = "HTTP/1.1 \(status) \(Self.names[status] ?? "Status")\r\n"
        for (name, value) in Self.guards + headers + [("Content-Length", "\(body.count)"), ("Connection", closes ? "close" : "keep-alive")] { head += "\(name): \(value)\r\n" }
        return Data((head + "\r\n").utf8) + body
    }

    static func upgrade(key: String, packs: Bool = false) -> Data {
        // Each message for itself: what was said before would have to be kept for every page.
        let extensions = packs ? "Sec-WebSocket-Extensions: permessage-deflate; server_no_context_takeover; client_no_context_takeover\r\n" : ""
        let accept = Data(Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))).base64EncodedString()
        return Data("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(accept)\r\n\(extensions)\r\n".utf8)
    }
}

/// One frame of a WebSocket (RFC 6455).
struct WebFrame: Equatable {
    enum Code: UInt8 { case more = 0, text = 1, binary = 2, close = 8, ping = 9, pong = 10 }
    struct Broken: Error {}

    static let longest = 4 << 20

    var isLast = true
    /// Said by the first frame of a message for all of them.
    var isPacked = false
    var code: Code
    var payload: Data

    /// Takes the first whole frame off `buffer`; nil when more bytes are needed.
    static func take(from buffer: inout Data, mayBePacked: Bool = false) throws -> WebFrame? {
        let bytes = buffer.prefix(14).map { $0 }
        guard bytes.count >= 2 else { return nil }
        // Browsers always mask.
        let isPacked = bytes[0] & 0x40 != 0
        guard bytes[0] & 0x30 == 0, let code = Code(rawValue: bytes[0] & 0x0F), bytes[1] & 0x80 != 0, !isPacked || mayBePacked && [.text, .binary].contains(code) else { throw Broken() }
        var length = Int(bytes[1] & 0x7F), start = 2
        if length >= 126 {
            let count = length == 126 ? 2 : 8
            guard bytes.count >= 2 + count else { return nil }
            let long = bytes[2..<(2 + count)].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            guard long <= UInt64(longest) else { throw Broken() }
            (length, start) = (Int(long), 2 + count)
        }
        let isControl = code.rawValue >= 8, isLast = bytes[0] & 0x80 != 0
        guard length <= longest, !isControl || length < 126 && isLast else { throw Broken() }
        guard buffer.count >= start + 4 + length else { return nil }
        let mask = Array(bytes[start..<(start + 4)]), first = buffer.startIndex + start + 4
        var payload = Data(buffer[first..<(first + length)])
        payload.withUnsafeMutableBytes { bytes in for index in bytes.indices { bytes[index] ^= mask[index & 3] } }
        buffer = Data(buffer[(first + length)...])
        return WebFrame(isLast: isLast, isPacked: isPacked, code: code, payload: payload)
    }

    /// As a server sends it, without a mask.
    var data: Data {
        var data = Data([(isLast ? 0x80 : 0) | (isPacked ? 0x40 : 0) | code.rawValue])
        switch payload.count {
        case ..<126: data.append(UInt8(payload.count))
        case ..<65536: data.append(contentsOf: [126, UInt8(payload.count >> 8), UInt8(payload.count & 255)])
        default:
            data.append(127)
            withUnsafeBytes(of: UInt64(payload.count).bigEndian) { data.append(contentsOf: $0) }
        }
        return data + payload
    }
}
