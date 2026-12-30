import ArloweContracts
import Foundation

/// `arlowe watch`: the status screen again for every state the app sends.
///
/// In a terminal each frame replaces the last (clear the screen, draw); in a pipe or a file the frames follow each
/// other, each under a line with its time, so the output reads as a log.
enum WatchView {
    static func frame(_ state: API.State, at time: Date, redraw: Bool, style: Style) -> String {
        let status = StatusView.lines(state, cliVersion: CLIVersion.current, style: style).joined(separator: "\n")
        let clock = time.formatted(Self.clock)
        if redraw {
            return clearScreen + status + "\n\n" + style.paint("Updated \(clock) · Ctrl-C to stop", .dim) + "\n"
        }
        return "--- \(clock)\n\(status)\n\n"
    }

    /// Cursor home, then erase the screen: the next frame draws in the same place.
    static let clearScreen = "\u{1B}[H\u{1B}[2J"

    /// 14:02:03, the same everywhere (not the user's locale: frames in a log should line up).
    private static let clock = Date.VerbatimFormatStyle(
        format: "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits)",
        timeZone: .current, calendar: Calendar(identifier: .gregorian)
    )
}
