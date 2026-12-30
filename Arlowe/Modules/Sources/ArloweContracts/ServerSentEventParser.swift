import Foundation

/// Reads a Server-Sent Events stream (what `GET /v1/events` sends) as it arrives, in chunks that can end
/// anywhere, even inside a line or a UTF-8 character. `arlowe watch` reads one this way. The subset
/// the API uses: `event:` and `data:` lines, a blank line ends an event, lines starting with `:` are comments
/// (the server's keep-alives).
public struct ServerSentEventParser {
    public struct Event: Equatable, Sendable {
        public let name: String
        public let data: String
    }

    private var pending = Data()  // bytes after the last newline
    private var name = ""
    private var dataLines: [String] = []

    /// Adds a chunk; returns every event it completed, in order.
    mutating func append(_ chunk: Data) -> [Event] {
        pending.append(chunk)
        var events: [Event] = []
        while let newline = pending.firstIndex(of: UInt8(ascii: "\n")) {
            var line = String(decoding: pending[pending.startIndex..<newline], as: UTF8.self)
            pending = Data(pending[pending.index(after: newline)...])
            if line.hasSuffix("\r") { line.removeLast() }
            if let event = take(line) { events.append(event) }
        }
        return events
    }

    private mutating func take(_ line: String) -> Event? {
        if line.isEmpty {
            // End of an event: dispatched only if it had data, then reset.
            defer { name = ""; dataLines = [] }
            guard !dataLines.isEmpty else { return nil }
            return Event(name: name.isEmpty ? "message" : name, data: dataLines.joined(separator: "\n"))
        }
        if line.hasPrefix(":") { return nil }  // a comment
        let field: Substring
        var value: Substring
        if let colon = line.firstIndex(of: ":") {
            field = line[..<colon]
            value = line[line.index(after: colon)...]
            if value.hasPrefix(" ") { value = value.dropFirst() }
        } else {
            field = Substring(line)
            value = ""
        }
        switch field {
        case "event": name = String(value)
        case "data": dataLines.append(String(value))
        default: break  // id, retry: not used here
        }
        return nil
    }
}
