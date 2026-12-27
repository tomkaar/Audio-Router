import Foundation

/// How the bridge to macOS's own "Now Playing" is started: /usr/bin/perl loads MediaRemoteBridge.dylib from the
/// app's Frameworks folder and calls its one function. What it prints is described in MediaRemoteBridge/Messages.swift.
///
/// **Why perl:** since macOS 15.4 only processes whose bundle ID starts with `com.apple.` get an answer. perl comes
/// with macOS, has such an ID, and loads libraries Apple didn't sign. It does nothing else. This is a loophole that
/// any macOS update may close, so nothing in the app may depend on it working.
enum MediaRemoteBridgeProcess {
    /// Load the library ($ARGV[0]), find the function, call it.
    private static let script = """
        use DynaLoader;
        my $library = DynaLoader::dl_load_file($ARGV[0], 0) or die DynaLoader::dl_error();
        my $function = DynaLoader::dl_find_symbol($library, "arlowe_bridge_stream") or die DynaLoader::dl_error();
        DynaLoader::dl_install_xsub("main::stream", $function);
        main::stream();
        """

    static var libraryURL: URL? {
        Bundle.main.privateFrameworksURL?.appending(path: "MediaRemoteBridge.dylib")
    }

    /// A process ready to run; the caller sets its pipes. It ends when its standard input is closed.
    static func make(libraryURL: URL) -> Process {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/perl")
        process.arguments = ["-e", script, libraryURL.path(percentEncoded: false)]
        process.environment = [:]  // e.g. PERL5OPT would make perl load other code
        return process
    }
}
