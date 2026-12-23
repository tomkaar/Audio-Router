import Foundation
import Testing
@testable import Arlowe

/// The link handling, run for real in a temp folder: the scripts with /bin/sh as this user (the app runs them as
/// root, which changes nothing but the permission to write /usr/local). The password dialog itself isn't tested.
struct CommandLineToolTests {
    /// A temp folder with two app copies (a tool and a zsh script in each) and `bin/` + `zsh/` for the links.
    struct Sandbox {
        let root = FileManager.default.temporaryDirectory.appending(path: "CommandLineToolTests-\(UUID().uuidString)")
        var link: String { root.appending(path: "bin/arlowe").path }
        var zshLink: String { root.appending(path: "zsh/site-functions/_arlowe").path }

        init() throws {
            for copy in ["Arlowe.app", "Other Copy/Arlowe.app"] {
                try write("#!/bin/sh\n", at: "\(copy)/Contents/Helpers/arlowe-cli")
                try write("#compdef arlowe\n", at: "\(copy)/Contents/Resources/Completions/_arlowe")
            }
        }

        func tool(_ copy: String = "Arlowe.app") -> String { root.appending(path: "\(copy)/Contents/Helpers/arlowe-cli").path }
        func zshScript(_ copy: String = "Arlowe.app") -> String {
            root.appending(path: "\(copy)/Contents/Resources/Completions/_arlowe").path
        }

        func write(_ text: String, at relativePath: String) throws {
            let url = root.appending(path: relativePath)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }

        func symlink(_ path: String, to destination: String) throws {
            try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                    withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: destination)
        }

        func destination(of path: String) -> String? { try? FileManager.default.destinationOfSymbolicLink(atPath: path) }

        /// Runs a script with /bin/sh: its exit status and stderr.
        func run(_ script: String) throws -> (status: Int32, errors: String) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", script]
            let errors = Pipe()
            process.standardError = errors
            try process.run()
            process.waitUntilExit()
            return (process.terminationStatus, String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
        }

        func install(_ copy: String = "Arlowe.app") throws -> (status: Int32, errors: String) {
            try run(CommandLineTool.installScript(toolPath: tool(copy), zshScriptPath: zshScript(copy),
                                                  linkPath: link, zshLinkPath: zshLink))
        }

        func uninstall() throws -> (status: Int32, errors: String) {
            try run(CommandLineTool.uninstallScript(linkPath: link, zshLinkPath: zshLink))
        }

        func status() -> CommandLineTool.Status { CommandLineTool.status(at: link, toolPath: tool()) }
    }

    // MARK: Status

    @Test func statusTellsOursFromOtherCopiesAndOtherPrograms() throws {
        let sandbox = try Sandbox()
        #expect(sandbox.status() == .notInstalled)

        try sandbox.symlink(sandbox.link, to: sandbox.tool())
        #expect(sandbox.status() == .installed)

        try FileManager.default.removeItem(atPath: sandbox.link)
        try sandbox.symlink(sandbox.link, to: sandbox.tool("Other Copy/Arlowe.app"))
        #expect(sandbox.status() == .otherCopy(sandbox.tool("Other Copy/Arlowe.app")))

        try FileManager.default.removeItem(atPath: sandbox.link)
        try sandbox.write("#!/bin/sh\n", at: "bin/arlowe")
        #expect(sandbox.status() == .notOurs)
    }

    @Test func aLinkToACopyThatIsGoneIsStillAnotherCopy() throws {
        let sandbox = try Sandbox()
        let gone = "/nowhere/Arlowe.app/Contents/Helpers/arlowe-cli"
        try sandbox.symlink(sandbox.link, to: gone)
        #expect(sandbox.status() == .otherCopy(gone))
    }

    @Test func aRelativeLinkIsReadFromItsFolder() throws {
        let sandbox = try Sandbox()
        try sandbox.symlink(sandbox.link, to: "../Arlowe.app/Contents/Helpers/arlowe-cli")
        #expect(sandbox.status() == .installed)
    }

    @Test func aLinkToSomethingElseIsNotOurs() throws {
        let sandbox = try Sandbox()
        try sandbox.symlink(sandbox.link, to: "/opt/homebrew/bin/arlowe")
        #expect(sandbox.status() == .notOurs)
    }

    // MARK: Scripts

    @Test func installLinksTheToolAndTheZshScriptCreatingTheFolders() throws {
        let sandbox = try Sandbox()
        let result = try sandbox.install()
        #expect(result.status == 0, "\(result.errors)")
        #expect(sandbox.destination(of: sandbox.link) == sandbox.tool())
        #expect(sandbox.destination(of: sandbox.zshLink) == sandbox.zshScript())
        #expect(sandbox.status() == .installed)
    }

    @Test func installAgainMovesTheLinksToThisCopy() throws {
        let sandbox = try Sandbox()
        _ = try sandbox.install("Other Copy/Arlowe.app")
        let result = try sandbox.install()
        #expect(result.status == 0, "\(result.errors)")
        #expect(sandbox.destination(of: sandbox.link) == sandbox.tool())
        #expect(sandbox.destination(of: sandbox.zshLink) == sandbox.zshScript())
    }

    @Test func installLeavesAnotherProgramAloneAndSaysSo() throws {
        let sandbox = try Sandbox()
        try sandbox.write("#!/bin/sh\necho mine\n", at: "bin/arlowe")
        let result = try sandbox.install()
        #expect(result.status == 1)
        #expect(result.errors.contains("is another program"))
        #expect(sandbox.destination(of: sandbox.link) == nil)  // still the file
        #expect(sandbox.destination(of: sandbox.zshLink) == nil)  // stopped before
    }

    @Test func installSkipsAZshScriptThatIsNotOurs() throws {
        let sandbox = try Sandbox()
        try sandbox.write("#compdef arlowe\n# mine\n", at: "zsh/site-functions/_arlowe")
        let result = try sandbox.install()
        #expect(result.status == 0, "\(result.errors)")
        #expect(sandbox.destination(of: sandbox.link) == sandbox.tool())
        #expect(sandbox.destination(of: sandbox.zshLink) == nil)
    }

    @Test func uninstallRemovesOurLinksOnly() throws {
        let sandbox = try Sandbox()
        _ = try sandbox.install("Other Copy/Arlowe.app")  // any copy's links are ours
        #expect(try sandbox.uninstall().status == 0)
        #expect(sandbox.status() == .notInstalled)
        #expect(!FileManager.default.fileExists(atPath: sandbox.zshLink))

        try sandbox.write("#!/bin/sh\n", at: "bin/arlowe")
        #expect(try sandbox.uninstall().status == 0)
        #expect(sandbox.status() == .notOurs)  // left alone
    }

    @Test func pathsWithSpacesAndQuotesStayOneWord() throws {
        let sandbox = try Sandbox()
        try sandbox.write("#!/bin/sh\n", at: "Someone's Apps/Arlowe.app/Contents/Helpers/arlowe-cli")
        let result = try sandbox.install("Someone's Apps/Arlowe.app")
        #expect(result.status == 0, "\(result.errors)")
        #expect(sandbox.destination(of: sandbox.link) == sandbox.tool("Someone's Apps/Arlowe.app"))
        #expect(CommandLineTool.shellQuoted("it's") == #"'it'\''s'"#)
    }

    // MARK: osascript's errors

    @Test func osascriptErrorsBecomeTheMessageOrACancel() {
        #expect(CommandLineTool.failure(fromOsascriptError: "0:96: execution error: User canceled. (-128)\n") == .canceled)
        #expect(CommandLineTool.failure(fromOsascriptError:
            "0:96: execution error: /usr/local/bin/arlowe is another program. Arlowe left it alone. (1)\n")
            == .failed("/usr/local/bin/arlowe is another program. Arlowe left it alone."))
        #expect(CommandLineTool.failure(fromOsascriptError: "") == .failed("the script failed"))
    }
}
