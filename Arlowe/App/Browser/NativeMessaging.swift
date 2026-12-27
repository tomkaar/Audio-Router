import Foundation

/// Chrome's native messaging framing: every message is UTF-8 JSON, preceded by its length as a 32-bit unsigned
/// integer in the machine's byte order (little-endian on every Mac). The same both ways, over the host's
/// stdin (browser → host) and stdout (host → browser).
///
/// A read from stdin can hold half a message, or several: `Reader` buffers until a whole one is there.
enum NativeMessaging {
    /// The largest message we accept from the browser. Chrome allows up to 64 MiB; ours are a few KB (a list of tab
    /// sessions), so anything near this is a bug — we drop the oversized frame but keep the connection so one
    /// bad tab doesn't kill every other tab's session.
    static let maxIncomingBytes = 1 << 20
    /// The largest message Chrome accepts from a host (1 MB, per Chrome's docs).
    static let maxOutgoingBytes = 1_000_000

    enum FrameError: Error, Equatable, CustomStringConvertible {
        case outgoingTooLarge(Int)

        var description: String {
            switch self {
            case .outgoingTooLarge(let length): "Message to the browser too large: \(length) bytes"
            }
        }
    }

    /// What `Reader.append` saw in a chunk.
    struct AppendResult: Equatable {
        /// Whole messages, in the order they came in.
        var messages: [Data] = []
        /// Byte lengths of oversized frames that were discarded (one entry per skipped frame). Empty in the
        /// happy path; a non-empty list is defence-in-depth evidence of a browser-side bug or a malicious
        /// page, and the caller should log it.
        var skippedOversized: [Int] = []
    }

    /// `json` with its length in front, ready to write to stdout.
    static func frame(_ json: Data) throws(FrameError) -> Data {
        guard json.count <= maxOutgoingBytes else { throw .outgoingTooLarge(json.count) }
        var length = UInt32(json.count).littleEndian
        var framed = Data(bytes: &length, count: 4)
        framed.append(json)
        return framed
    }

    /// Collects stdin's chunks into whole messages. Oversized frames are skipped (the header plus every
    /// byte of their declared length) and reported via `AppendResult.skippedOversized`, so one bad message
    /// does not disconnect the whole profile.
    struct Reader {
        private var buffer = Data()
        /// When the start of an oversized frame has been consumed but its body has not fully arrived yet,
        /// how many more bytes to discard before resuming normal parsing.
        private var skipRemaining: Int = 0

        /// Adds a chunk; returns every message it completed and the sizes of every oversized frame it
        /// discarded, both in order.
        mutating func append(_ chunk: Data) -> AppendResult {
            buffer.append(chunk)
            var result = AppendResult()
            while true {
                if skipRemaining > 0 {
                    let takes = min(skipRemaining, buffer.count)
                    buffer = Data(buffer.dropFirst(takes))
                    skipRemaining -= takes
                    if skipRemaining > 0 { break }      // more bytes to come in a later chunk
                    continue
                }
                guard buffer.count >= 4 else { break }
                let length = Int(buffer.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) })
                if length > maxIncomingBytes {
                    result.skippedOversized.append(length)
                    buffer = Data(buffer.dropFirst(4))
                    let takes = min(length, buffer.count)
                    buffer = Data(buffer.dropFirst(takes))
                    if takes < length { skipRemaining = length - takes }
                    continue
                }
                guard buffer.count >= 4 + length else { break }  // the rest comes in a later chunk
                result.messages.append(buffer.subdata(in: buffer.startIndex + 4 ..< buffer.startIndex + 4 + length))
                buffer = Data(buffer.dropFirst(4 + length))
            }
            return result
        }

        /// Bytes received that don't make a whole message yet. Does not count the body of an oversized
        /// frame currently being discarded.
        var pendingByteCount: Int { buffer.count }
    }
}
