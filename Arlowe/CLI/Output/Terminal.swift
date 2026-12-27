import Foundation

/// Where output goes, and how it may look there.
enum Terminal {
    /// Data goes to stdout (`print`); everything else here, so `arlowe … --json | jq` only ever sees data.
    static func printError(_ line: String) {
        FileHandle.standardError.write(Data((escaped(line) + "\n").utf8))
    }

    /// Escape control characters in single-line terminal text before adding styling or line breaks.
    static func escaped(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.utf8.count)
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x00...0x1F, 0x7F...0x9F, 0x2028...0x2029:
                result += "\\u{\(String(scalar.value, radix: 16, uppercase: true))}"
            default:
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    /// How stdout may look (decision Q12): symbols only on a terminal, colours only on a terminal without `NO_COLOR`
    /// (https://no-color.org: any non-empty value). Piped into another command, output is plain.
    static var style: Style {
        let isTerminal = isatty(STDOUT_FILENO) == 1
        let noColor = !(ProcessInfo.processInfo.environment["NO_COLOR"] ?? "").isEmpty
        return Style(colors: isTerminal && !noColor, symbols: isTerminal)
    }
}
