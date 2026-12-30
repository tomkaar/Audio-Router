import ArloweCore
import Foundation
import Observation

/// "Install Command Line Tool…" in the ⋯ menu (decision Q14): links `/usr/local/bin/arlowe` to the tool inside this
/// app (`Contents/Helpers/arlowe-cli`), and zsh's completion folder to the script the build put next to it
/// (`Contents/Resources/Completions/_arlowe`, step 14.7).
///
/// **Links, not copies.** An update replaces the app, and with it the tool and its completions: the links keep
/// pointing at the new ones. That's also why it links *this* copy, like Launch at Login: install from the copy in
/// /Applications, not from an Xcode build (the menu says when it runs from a build folder).
///
/// **Admin rights.** /usr/local/bin is root's, so it asks for the password the standard way (`do shell script … with
/// administrator privileges`). That runs in `osascript`, a child process: the password dialog waits for the user,
/// and in the app it would freeze the panel meanwhile. No Apple Events are sent, so no entitlement or prompt.
///
/// **Only our links.** A file at either path that isn't a link to an Arlowe tool (another program called `arlowe`) is
/// left alone, by the menu and again by the script itself.
@MainActor
@Observable
final class CommandLineTool {
    enum Status: Equatable, Sendable {
        case notInstalled
        /// The link points at this copy's tool.
        case installed
        /// The link points at another copy's tool (another build, a moved app; maybe no longer there).
        case otherCopy(String)
        /// Another program (a file, or a link somewhere else): left alone.
        case notOurs
    }

    nonisolated static let linkPath = "/usr/local/bin/arlowe"
    /// In zsh's default `fpath` (Apple's zsh and Homebrew's). bash and fish: see web/content/docs/(guides)/terminal.mdx.
    nonisolated static let zshLinkPath = "/usr/local/share/zsh/site-functions/_arlowe"
    /// What every copy's tool path ends with; how a link is recognized as ours.
    nonisolated static let toolSuffix = "/Contents/Helpers/arlowe-cli"
    nonisolated static let zshScriptSuffix = "/Contents/Resources/Completions/_arlowe"

    private(set) var status: Status = .notInstalled
    /// An install or uninstall is running (the password dialog may be open).
    private(set) var isWorking = false
    /// Why the last install or uninstall failed; nil after a success or a cancel.
    private(set) var lastError: String?

    let toolPath: String
    let zshScriptPath: String

    init(bundle: Bundle = .main) {
        toolPath = bundle.bundleURL.appendingPathComponent("Contents/Helpers/arlowe-cli").path
        zshScriptPath = bundle.bundleURL.appendingPathComponent("Contents/Resources/Completions/_arlowe").path
        refresh()
    }

    /// The tool is in this build (a build without the CLI target, or a damaged copy, has nothing to link).
    var isAvailable: Bool { FileManager.default.isExecutableFile(atPath: toolPath) }

    /// Re-read the link: the user may have changed it in a terminal. When the panel opens, and after each change.
    func refresh() {
        let current = Self.status(at: Self.linkPath, toolPath: toolPath)
        if current != status { status = current }
    }

    func install() async {
        await runPrivileged(Self.installScript(toolPath: toolPath, zshScriptPath: zshScriptPath),
                            prompt: "Arlowe Audio Router wants to install the arlowe command in /usr/local/bin.",
                            action: "install")
    }

    func uninstall() async {
        await runPrivileged(Self.uninstallScript(), prompt: "Arlowe Audio Router wants to remove the arlowe command.",
                            action: "uninstall")
    }

    private func runPrivileged(_ script: String, prompt: String, action: String) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        switch await Self.runWithAdministratorPrivileges(script, prompt: prompt) {
        case .success:
            lastError = nil
            Log.app.info("Command line tool: \(action, privacy: .public) done (\(self.toolPath, privacy: .public))")
        case .failure(.canceled):
            lastError = nil
        case .failure(.failed(let message)):
            lastError = message
            Log.app.error("Command line tool: \(action, privacy: .public) failed: \(message, privacy: .public)")
        }
        refresh()
    }

    // MARK: Pure (tested in CommandLineToolTests)

    /// What is at `linkPath`, compared with this copy's `toolPath`. Doesn't follow the link: a link to a copy that
    /// is gone is still a link to another copy.
    nonisolated static func status(at linkPath: String, toolPath: String) -> Status {
        let fileManager = FileManager.default
        guard (try? fileManager.attributesOfItem(atPath: linkPath)) != nil else { return .notInstalled }
        guard var destination = try? fileManager.destinationOfSymbolicLink(atPath: linkPath) else { return .notOurs }
        if !destination.hasPrefix("/") {  // relative: from the link's folder
            destination = ((linkPath as NSString).deletingLastPathComponent as NSString).appendingPathComponent(destination)
        }
        destination = (destination as NSString).standardizingPath
        if destination == (toolPath as NSString).standardizingPath { return .installed }
        return destination.hasSuffix(toolSuffix) ? .otherCopy(destination) : .notOurs
    }

    /// Shell helpers for both scripts. `ours LINK SUFFIX`: a link whose target ends with SUFFIX (any copy of Arlowe).
    /// `free PATH`: nothing there, not even a broken link.
    nonisolated private static let helpers = """
        ours() { case "$(readlink "$1" 2>/dev/null || true)" in *"$2") return 0 ;; *) return 1 ;; esac; }
        free() { [ ! -e "$1" ] && [ ! -L "$1" ]; }
        """

    /// Links both paths, replacing only our own links. Fails (exit 1, a message on stderr) when `arlowe` is another
    /// program; a zsh `_arlowe` that isn't ours is skipped quietly (the command works without it).
    nonisolated static func installScript(toolPath: String, zshScriptPath: String, linkPath: String = linkPath,
                                          zshLinkPath: String = zshLinkPath) -> String {
        let (link, zsh) = (shellQuoted(linkPath), shellQuoted(zshLinkPath))
        return """
        set -e
        \(helpers)
        if ! free \(link) && ! ours \(link) \(shellQuoted(toolSuffix)); then
          echo "\(linkPath) is another program. Arlowe left it alone." >&2
          exit 1
        fi
        mkdir -p \(shellQuoted((linkPath as NSString).deletingLastPathComponent))
        ln -sfn \(shellQuoted(toolPath)) \(link)
        if free \(zsh) || ours \(zsh) \(shellQuoted(zshScriptSuffix)); then
          mkdir -p \(shellQuoted((zshLinkPath as NSString).deletingLastPathComponent))
          ln -sfn \(shellQuoted(zshScriptPath)) \(zsh)
        fi
        """
    }

    /// Removes both links if they're ours; anything else stays.
    nonisolated static func uninstallScript(linkPath: String = linkPath, zshLinkPath: String = zshLinkPath) -> String {
        let (link, zsh) = (shellQuoted(linkPath), shellQuoted(zshLinkPath))
        return """
        set -e
        \(helpers)
        if ours \(link) \(shellQuoted(toolSuffix)); then rm -f \(link); fi
        if ours \(zsh) \(shellQuoted(zshScriptSuffix)); then rm -f \(zsh); fi
        """
    }

    /// `it's` → `'it'\''s'`: one word for /bin/sh whatever it holds (an app folder may have spaces).
    nonisolated static func shellQuoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    // MARK: Running with the password dialog

    enum PrivilegedFailure: Error, Equatable {
        /// The user pressed Cancel in the password dialog.
        case canceled
        case failed(String)
    }

    /// Runs `script` as root via osascript. The script is passed as an argument, not written into the AppleScript,
    /// so nothing in it needs escaping twice.
    nonisolated static func runWithAdministratorPrivileges(
        _ script: String, prompt: String
    ) async -> Result<Void, PrivilegedFailure> {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = [
            "-e", "on run argv",
            "-e", "do shell script (item 1 of argv) with prompt (item 2 of argv) with administrator privileges",
            "-e", "end run",
            script, prompt,
        ]
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice

        let status: Int32? = await withCheckedContinuation { continuation in
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(returning: nil)
            }
        }
        guard let status else { return .failure(.failed("osascript couldn't be started")) }
        if status == 0 { return .success(()) }
        let output = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return .failure(failure(fromOsascriptError: output))
    }

    /// `0:85: execution error: /usr/local/bin/arlowe is another program. … (1)` → the message alone;
    /// `… User canceled. (-128)` → `.canceled`.
    nonisolated static func failure(fromOsascriptError output: String) -> PrivilegedFailure {
        var message = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if message.hasSuffix("(-128)") { return .canceled }
        if let range = message.range(of: "execution error: ") { message = String(message[range.upperBound...]) }
        if let number = message.range(of: #" \(-?\d+\)$"#, options: .regularExpression) {
            message.removeSubrange(number)
        }
        return .failed(message.isEmpty ? "the script failed" : message)
    }
}
