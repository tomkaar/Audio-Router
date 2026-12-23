/// Colours and symbols, each only when wanted (see `Terminal.style`). Views ask the style instead of writing escape
/// codes or symbols themselves, so `Style.plain` gives exactly what a script reading a pipe gets.
struct Style: Equatable, Sendable {
    enum Paint: Equatable, Sendable {
        case none, bold, dim, green, yellow, red
    }

    var colors: Bool
    var symbols: Bool

    static let plain = Style(colors: false, symbols: false)

    func paint(_ text: String, _ paint: Paint) -> String {
        guard colors, !text.isEmpty else { return text }
        let code = switch paint {
        case .none: ""
        case .bold: "1"
        case .dim: "2"
        case .green: "32"
        case .yellow: "33"
        case .red: "31"
        }
        return code.isEmpty ? text : "\u{1B}[\(code)m\(text)\u{1B}[0m"
    }

    /// An empty cell or value.
    var none: String { symbols ? "–" : "-" }
    /// Between items on one line.
    var separator: String { symbols ? " · " : "; " }
    /// From an app to where it plays.
    var arrow: String { symbols ? "→" : "->" }
    var playing: String { symbols ? "▶ playing" : "playing" }
}
