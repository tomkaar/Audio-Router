// The command line tool's entry point. Everything else is in ArloweCommand and its subcommands.
//
// Alone in its own file on purpose: ArloweCLITests compiles the rest of CLI/ into the test bundle, and leaves out only
// this file (a second entry point there wouldn't build).
//
// Why the hand-written dispatch instead of `await ArloweCommand.main()`: Swift 6's overload resolution picks the
// synchronous `main()` on `ParsableCommand` over the async one on `AsyncParsableCommand` even inside `await`, which
// hits ArgumentParser's `failAsyncPlatform` check at runtime. The same thing happens one level down: calling `.run()`
// on an `AsyncParsableCommand` value (concrete or existential) resolves to the sync default from `ParsableCommand`.
// Giving the async entry a different name (`runAsync()`) sidesteps the ambiguity.
//
// Async subcommands live in this switch: add a `case` per command and call its `runAsync()`. Sync subcommands keep
// their default `run()` and go through the `default` branch unchanged.
import ArgumentParser
import Foundation

do {
    let command = try await ArloweCommand.asyncParseAsRoot(nil)
    switch command {
    case let s as MCP.Serve:
        try await s.runAsync()
    default:
        var mutable = command
        try mutable.run()
    }
} catch {
    ArloweCommand.exit(withError: error)
}
