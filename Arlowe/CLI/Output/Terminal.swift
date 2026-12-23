import Foundation

/// Where output goes, and how it may look there.
enum Terminal {
    /// Data goes to stdout (`print`); everything else here, so `arlowe … --json | jq` only ever sees data.
    static func printError(_ line: String) {
        FileHandle.standardError.write(Data((line + "\n").utf8))
    }

    /// How stdout may look (decision Q12): symbols only on a terminal, colours only on a terminal without `NO_COLOR`
    /// (https://no-color.org: any non-empty value). Piped into another command, output is plain.
    static var style: Style {
        let isTerminal = isatty(STDOUT_FILENO) == 1
        let noColor = !(ProcessInfo.processInfo.environment["NO_COLOR"] ?? "").isEmpty
        return Style(colors: isTerminal && !noColor, symbols: isTerminal)
    }
}
