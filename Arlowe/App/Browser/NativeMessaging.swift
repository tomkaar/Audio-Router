import Foundation

/// Chrome's native messaging framing: every message is UTF-8 JSON, preceded by its length as a 32-bit unsigned
/// integer in the machine's byte order (little-endian on every Mac). The same both ways, over the host's
/// stdin (browser → host) and stdout (host → browser).
///
/// A read from stdin can hold half a message, or several: `Reader` buffers until a whole one is there.
enum NativeMessaging {
    /// The largest message we accept from the browser. Chrome allows up to 64 MiB; ours are a few KB (a list of tab
    /// sessions), so anything near this is a bug, and stopping beats buffering it.
    static let maxIncomingBytes = 1 << 20
    /// The largest message Chrome accepts from a host (1 MB, per Chrome's docs).
    static let maxOutgoingBytes = 1_000_000

    enum FrameError: Error, Equatable, CustomStringConvertible {
        case incomingTooLarge(Int)
        case outgoingTooLarge(Int)

        var description: String {
            switch self {
            case .incomingTooLarge(let length): "Message from the browser too large: \(length) bytes"
            case .outgoingTooLarge(let length): "Message to the browser too large: \(length) bytes"
            }
        }
    }

    /// `json` with its length in front, ready to write to stdout.
    static func frame(_ json: Data) throws(FrameError) -> Data {
        guard json.count <= maxOutgoingBytes else { throw .outgoingTooLarge(json.count) }
        var length = UInt32(json.count).littleEndian
        var framed = Data(bytes: &length, count: 4)
        framed.append(json)
        return framed
    }

    /// Collects stdin's chunks into whole messages.
    struct Reader {
        private var buffer = Data()

        /// Adds a chunk; returns every message it completed (none, one or several), in order.
        mutating func append(_ chunk: Data) throws(FrameError) -> [Data] {
            buffer.append(chunk)
            var messages: [Data] = []
            while buffer.count >= 4 {
                let length = Int(buffer.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) })
                guard length <= maxIncomingBytes else { throw .incomingTooLarge(length) }
                guard buffer.count >= 4 + length else { break }  // the rest comes in a later chunk
                messages.append(buffer.subdata(in: buffer.startIndex + 4 ..< buffer.startIndex + 4 + length))
                // A fresh Data, so indices start at 0 again (a slice keeps its parent's).
                buffer = Data(buffer.dropFirst(4 + length))
            }
            return messages
        }

        /// Bytes received that don't make a whole message yet.
        var pendingByteCount: Int { buffer.count }
    }
}
