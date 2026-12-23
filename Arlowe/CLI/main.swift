// The command line tool's entry point. Everything else is in ArloweCommand and its subcommands.
//
// Alone in its own file on purpose: ArloweCLITests compiles the rest of CLI/ into the test bundle, and leaves out only
// this file (a second entry point there wouldn't build).
ArloweCommand.main()
