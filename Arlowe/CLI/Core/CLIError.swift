/// A failure the tool reports itself, with the exit code it ends with (decision Q19):
/// `0` done · `1` failed · `2` not found / ambiguous · `3` not running (`status`) or stopped (`watch`) · `64` usage
/// (ArgumentParser's own).
enum CLIError: Error, Equatable {
    /// The app isn't running. Only `status` reports this: every other command starts the app instead.
    case notRunning
    /// The app quit while `watch` was watching it.
    case stopped
    /// The app was started but didn't answer, or couldn't be started at all.
    case couldNotStart(String)
    /// Anything else that went wrong after the arguments parsed.
    case failed(String)
    /// A name that matches nothing (decision Q7). Nothing was changed.
    case notFound(String)
    /// A name that matches several things, or a command that needs to know which one (an app on several devices).
    /// Nothing was changed.
    case ambiguous(String)

    var exitCode: Int32 {
        switch self {
        case .notRunning, .stopped: 3
        case .couldNotStart, .failed: 1
        case .notFound, .ambiguous: 2
        }
    }

    /// The line for stderr. "isn't running" is an answer, not an error, so it has no "Error:" in front.
    var message: String {
        switch self {
        case .notRunning: "Arlowe Audio Router isn't running."
        case .stopped: "Arlowe Audio Router stopped."
        case .couldNotStart(let reason): "Error: Couldn't start Arlowe Audio Router: \(reason)"
        case .failed(let reason), .notFound(let reason), .ambiguous(let reason): "Error: \(reason)"
        }
    }
}
