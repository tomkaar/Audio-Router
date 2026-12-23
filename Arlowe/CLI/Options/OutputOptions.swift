import ArgumentParser

/// `--json`, for the commands that show something (decision Q12).
struct OutputOptions: ParsableArguments {
    @Flag(help: "Print the app's JSON (the socket API's shapes) instead of a table.")
    var json = false
}
