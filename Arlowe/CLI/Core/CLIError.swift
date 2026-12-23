/// A failure the tool reports itself, with the exit code it ends with (decision Q19):
/// `0` done · `1` failed · `2` not found / ambiguous (14.5) · `3` not running (`status` only) · `64` usage
/// (ArgumentParser's own).
enum CLIError: Error, Equatable {
    /// The app isn't running. Only `status` reports this: every other command starts the app instead.
    case notRunning
    /// The app was started but didn't answer, or couldn't be started at all.
    case couldNotStart(String)
    /// Anything else that went wrong after the arguments parsed.
    case failed(String)

    var exitCode: Int32 {
        switch self {
        case .notRunning: 3
        case .couldNotStart, .failed: 1
        }
    }

    /// The line for stderr. "isn't running" is an answer, not an error, so it has no "Error:" in front.
    var message: String {
        switch self {
        case .notRunning: "Arlowe Audio Router isn't running."
        case .couldNotStart(let reason): "Error: Couldn't start Arlowe Audio Router: \(reason)"
        case .failed(let reason): "Error: \(reason)"
        }
    }
}
