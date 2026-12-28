import Foundation
import Network
import os

/// Answers a browser on 127.0.0.1. It knows nothing about who asks; the handler does.
public final class WebServer: Sendable {
    public enum Answer: Sendable {
        case response(WebResponse)
        /// The connection becomes a WebSocket, and ends when the work does.
        case socket(@Sendable (WebSocket) async -> Void)
    }
    public typealias Handler = @Sendable (WebRequest) async -> Answer

    static let longestBody = 64 << 10
    static let mostConnections = 100

    private let listener: NWListener
    private let handler: Handler
    private let open = OSAllocatedUnfairLock(initialState: [ObjectIdentifier: NWConnection]())
    private let queue = DispatchQueue(label: "VibeDiff.WebServer")

    /// `port` 0 takes any that is free.
    public init(port: UInt16, handler: @escaping Handler) throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port) ?? .any)
        parameters.allowLocalEndpointReuse = true
        listener = try NWListener(using: parameters)
        self.handler = handler
    }

    /// Returns the port.
    public func start() async throws -> UInt16 {
        listener.newConnectionHandler = { [weak self] in self?.take($0) }
        return try await withCheckedThrowingContinuation { continuation in
            let once = OSAllocatedUnfairLock<CheckedContinuation<UInt16, Error>?>(initialState: continuation)
            listener.stateUpdateHandler = { [listener] state in
                switch state {
                case .ready: once.withLock { $0.take() }?.resume(returning: listener.port?.rawValue ?? 0)
                case .failed(let error), .waiting(let error): once.withLock { $0.take() }?.resume(throwing: error)
                case .cancelled: once.withLock { $0.take() }?.resume(throwing: CancellationError())
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    public func stop() {
        listener.cancel()
        let connections = open.withLock { open in
            defer { open = [:] }
            return Array(open.values)
        }
        connections.forEach { $0.cancel() }
    }

    private func take(_ connection: NWConnection) {
        let isWelcome = open.withLock { open in
            guard open.count < Self.mostConnections else { return false }
            open[ObjectIdentifier(connection)] = connection
            return true
        }
        guard isWelcome else { return connection.cancel() }
        connection.start(queue: queue)
        Task { [weak self] in
            await self?.serve(connection)
            connection.cancel()
            self?.open.withLock { $0[ObjectIdentifier(connection)] = nil }
        }
    }

    private func serve(_ connection: NWConnection) async {
        let stream = WebStream(connection)
        while let (request, problem) = await next(on: stream) {
            guard let request else {
                try? await connection.sendAll(WebResponse(problem).data(closes: true))
                return
            }
            switch await handler(request) {
            case .response(let response):
                let closes = request.headers["connection"]?.lowercased() == "close"
                guard (try? await connection.sendAll(response.packed(for: request).data(closes: closes))) != nil, !closes else { return }
            case .socket(let work):
                let packs = request.packsMessages
                guard let key = request.webSocketKey, (try? await connection.sendAll(WebResponse.upgrade(key: key, packs: packs))) != nil else { return }
                let socket = WebSocket(stream, packs: packs)
                await work(socket)
                await socket.close()
                return
            }
        }
    }

    /// nil at the end; without a request, the status that says why.
    private func next(on stream: WebStream) async -> (WebRequest?, Int)? {
        // Whoever connects and says nothing does not keep the place.
        let patience = Task { [connection = stream.connection] in
            try await Task.sleep(for: .seconds(75))
            connection.cancel()
        }
        defer { patience.cancel() }
        let end = Data("\r\n\r\n".utf8)
        var found = stream.buffer.firstRange(of: end)
        while found == nil {
            guard stream.buffer.count <= WebRequest.longestHead else { return (nil, 413) }
            guard await stream.read() else { return nil }
            found = stream.buffer.firstRange(of: end)
        }
        guard let found, var request = WebRequest(head: Data(stream.buffer[..<found.lowerBound])), let length = request.bodyLength else { return (nil, 400) }
        guard length <= Self.longestBody else { return (nil, 413) }
        stream.buffer = Data(stream.buffer[found.upperBound...])
        while stream.buffer.count < length { guard await stream.read() else { return nil } }
        request.body = Data(stream.buffer.prefix(length))
        stream.buffer = Data(stream.buffer.dropFirst(length))
        return (request, 200)
    }
}

/// What was read of a connection and not used yet. Only the task that serves the connection touches it.
final class WebStream: @unchecked Sendable {
    let connection: NWConnection
    var buffer = Data()

    init(_ connection: NWConnection) { self.connection = connection }

    /// False at the end.
    func read() async -> Bool {
        let data: Data? = await withCheckedContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in continuation.resume(returning: data) }
        }
        guard let data, !data.isEmpty else { return false }
        buffer.append(data)
        return true
    }
}

extension NWConnection {
    func sendAll(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            send(content: data, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            })
        }
    }
}

/// Texts to and from one browser.
public final class WebSocket: Sendable {
    /// Longer than the page takes between two signs of life.
    static let silence: Duration = .seconds(60)

    private let stream: WebStream
    private let packs: Bool
    private let lastSign = OSAllocatedUnfairLock(initialState: ContinuousClock.now)

    init(_ stream: WebStream, packs: Bool) { (self.stream, self.packs) = (stream, packs) }

    /// nil when the browser is gone. For one reader only.
    public func receive() async -> Data? {
        let watch = Task { [stream, lastSign] in
            while true {
                try await Task.sleep(for: .seconds(15))
                if ContinuousClock.now - lastSign.withLock({ $0 }) > Self.silence { return stream.connection.cancel() }
            }
        }
        defer { watch.cancel() }
        var message = Data(), isOpen = false, isPacked = false
        while true {
            let next: WebFrame?
            do { next = try WebFrame.take(from: &stream.buffer, mayBePacked: packs) } catch { return nil }
            guard let frame = next else {
                guard await stream.read() else { return nil }
                lastSign.withLock { $0 = .now }
                continue
            }
            switch frame.code {
            case .ping: await send(WebFrame(code: .pong, payload: frame.payload))
            case .pong: break
            case .close: return nil
            case .text, .binary, .more:
                guard (frame.code == .more) == isOpen, message.count + frame.payload.count <= WebFrame.longest else { return nil }
                if !isOpen { isPacked = frame.isPacked }
                message.append(frame.payload)
                isOpen = !frame.isLast
                if frame.isLast { return isPacked ? Deflate.unpack(message: message, limit: WebFrame.longest) : message }
            }
        }
    }

    /// Returns when the system took it, so whoever sends a lot goes no faster than the browser reads.
    @discardableResult
    public func send(_ text: Data) async -> Bool {
        if packs, text.count >= Deflate.least, let small = Deflate.message(text), small.count < text.count {
            return await send(WebFrame(isPacked: true, code: .text, payload: small))
        }
        return await send(WebFrame(code: .text, payload: text))
    }

    @discardableResult
    private func send(_ frame: WebFrame) async -> Bool { (try? await stream.connection.sendAll(frame.data)) != nil }

    /// Ends `receive` too.
    public func cancel() { stream.connection.cancel() }

    func close() async { await send(WebFrame(code: .close, payload: Data([0x03, 0xE8]))) }
}
