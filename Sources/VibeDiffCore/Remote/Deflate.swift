import Foundation
import zlib

/// Makes what goes to a phone smaller, as browsers read it.
enum Deflate {
    /// Less than this gains nothing.
    static let least = 512

    /// What RFC 7692 leaves out at the end of each message.
    private static let tail = Data([0, 0, 0xFF, 0xFF])

    static func gzip(_ data: Data) -> Data? { pack(data, window: 31, flush: Z_FINISH) }

    /// One message of a WebSocket, which stands for itself.
    static func message(_ data: Data) -> Data? {
        guard let packed = pack(data, window: -15, flush: Z_SYNC_FLUSH), packed.suffix(4) == tail else { return nil }
        return packed.dropLast(4)
    }

    /// nil when it is broken or longer than `limit`: a few bytes can stand for a lot.
    static func unpack(message: Data, limit: Int) -> Data? {
        var stream = z_stream(), result = Data(), input = message + tail, buffer = [UInt8](repeating: 0, count: 65536)
        guard inflateInit2_(&stream, -15, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return nil }
        defer { inflateEnd(&stream) }
        return input.withUnsafeMutableBytes { bytes in
            stream.next_in = bytes.bindMemory(to: UInt8.self).baseAddress
            stream.avail_in = UInt32(bytes.count)
            while true {
                let (status, count) = buffer.withUnsafeMutableBufferPointer { space in
                    stream.next_out = space.baseAddress
                    stream.avail_out = UInt32(space.count)
                    return (inflate(&stream, Z_NO_FLUSH), space.count - Int(stream.avail_out))
                }
                guard status == Z_OK || status == Z_STREAM_END || status == Z_BUF_ERROR, result.count + count <= limit else { return nil }
                result.append(contentsOf: buffer[..<count])
                if status == Z_STREAM_END || stream.avail_in == 0 && stream.avail_out > 0 { return result }
                if count == 0 { return nil }
            }
        }
    }

    private static func pack(_ data: Data, window: Int32, flush: Int32) -> Data? {
        var stream = z_stream(), input = data
        guard deflateInit2_(&stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, window, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return nil }
        defer { deflateEnd(&stream) }
        var result = Data(count: Int(deflateBound(&stream, UInt(data.count))) + 16)
        let status = input.withUnsafeMutableBytes { from in
            result.withUnsafeMutableBytes { to in
                stream.next_in = from.bindMemory(to: UInt8.self).baseAddress
                stream.avail_in = UInt32(from.count)
                stream.next_out = to.bindMemory(to: UInt8.self).baseAddress
                stream.avail_out = UInt32(to.count)
                return deflate(&stream, flush)
            }
        }
        guard status == (flush == Z_FINISH ? Z_STREAM_END : Z_OK), stream.avail_in == 0, stream.avail_out > 0 else { return nil }
        return result.prefix(Int(stream.total_out))
    }
}
