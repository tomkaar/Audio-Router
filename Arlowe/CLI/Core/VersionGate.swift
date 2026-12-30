import ArloweContracts

/// Decision Q17: the tool doesn't check versions before each command (nothing gets slower), but when the app turns
/// out not to have a route the tool needs, it says why: the app is older than the tool.
///
/// `404 not_found` is the API's "no such route". The other 404s name what's missing (`device_not_found`,
/// `rule_not_found`…) and pass through unchanged.
enum VersionGate {
    static func explain(_ failure: APIClient.Failure, appVersion: String, cliVersion: String = CLIVersion.current)
        -> any Error {
        guard case .api(404, "not_found", _) = failure else { return failure }
        // Equal numbers: two local builds (every one is 0.1.0 until a release sets the version).
        let which = appVersion == cliVersion
            ? "a newer build of Arlowe Audio Router than the one running (\(appVersion))"
            : "a newer Arlowe Audio Router than the one running (\(appVersion); arlowe is \(cliVersion))"
        return CLIError.failed("This needs \(which). Update the app, or restart it if you just did.")
    }
}
